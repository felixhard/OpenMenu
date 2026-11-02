import Testing
import Foundation
import Darwin
@testable import SystemMonitor

@Test func machTicksConvertWithAppleSiliconTimebase() {
    // 24 MHz: one second of CPU time is 24M ticks.
    let timebase = mach_timebase_info_data_t(numer: 125, denom: 3)
    #expect(ProcessSampler.nanoseconds(fromMachTicks: 24_000_000, timebase: timebase) == 1_000_000_000)
}

@Test func machTicksAreNanosecondsOnIntelTimebase() {
    let timebase = mach_timebase_info_data_t(numer: 1, denom: 1)
    #expect(ProcessSampler.nanoseconds(fromMachTicks: 123, timebase: timebase) == 123)
}

@Test func onlyCategoriesThatRebuildAreSelectedByDefault() {
    for category in DiskCleaner().categories {
        #expect(category.selected == (category.risk == .rebuilds), "\(category.id)")
    }
    let xcode = DiskCleaner().categories.first { $0.id == "xcode" }
    #expect(xcode?.roots.contains { $0.path.hasSuffix("Archives") } == false)
}

@Test func yourDataGoesToTrashEvenUnderDeleteNow() {
    let archives = CleanupCategory(id: "a", name: "A", systemImage: "", risk: .yourData, selected: true)
    #expect(archives.removal(under: .deleteNow) == .moveToTrash)
    let caches = CleanupCategory(id: "c", name: "C", systemImage: "", risk: .rebuilds, selected: true)
    #expect(caches.removal(under: .deleteNow) == .deleteNow)
    #expect(caches.removal(under: .moveToTrash) == .moveToTrash)
}

@Test func planSeparatesWhatTheModeCanChange() {
    let selection = [
        CleanupCategory(id: "c", name: "Caches", systemImage: "", risk: .rebuilds, sizeBytes: 100, selected: true),
        CleanupCategory(id: "a", name: "Archives", systemImage: "", risk: .yourData, sizeBytes: 50, selected: true),
        CleanupCategory(id: "t", name: "Trash", systemImage: "", risk: .yourData, action: .emptyTrash, sizeBytes: 9, selected: true),
    ]
    let plan = DiskCleaner.plan(for: selection)
    #expect(plan.modeDependentBytes == 100 && plan.modeMatters)
    #expect(plan.alwaysTrashedNames == ["Archives"])
    #expect(plan.permanentNames == ["Trash"])
    #expect(!DiskCleaner.plan(for: [selection[2]]).modeMatters)
}

private func makeHome() throws -> URL {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    return home.resolvingSymlinksInPath()
}

private func makeCache(in home: URL, files: [String]) throws -> CleanupCategory {
    let root = home.appendingPathComponent("cache")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    for file in files { try Data("x".utf8).write(to: root.appendingPathComponent(file)) }
    return CleanupCategory(id: "c", name: "C", systemImage: "", risk: .rebuilds, roots: [root], selected: true)
}

@Test func deleteNowEmptiesRootButKeepsIt() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let category = try makeCache(in: home, files: ["a"])
    #expect(DiskCleaner.measure(category.roots).files == 1)

    let result = DiskCleaner.clean(category, mode: .deleteNow, home: home,
                                   openFiles: OpenFiles(lsofOutput: "", commandLines: ""))

    #expect(result == .init())
    #expect(FileManager.default.fileExists(atPath: category.roots[0].path))
    #expect(try FileManager.default.contentsOfDirectory(atPath: category.roots[0].path).isEmpty)
}

@Test func itemsInUseAreLeftAlone() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let category = try makeCache(in: home, files: ["open", "script", "free"])
    let root = category.roots[0]
    let openFiles = OpenFiles(
        lsofOutput: "p123\nfcwd\nn\(root.path)/open\n",
        commandLines: "node \(root.path)/script --flag\n")

    let result = DiskCleaner.clean(category, mode: .deleteNow, home: home, openFiles: openFiles)

    #expect(result.skippedInUse == 2)
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() == ["open", "script"])
}

@Test func aFileOpenInsideAFolderMarksTheFolderInUse() {
    let openFiles = OpenFiles(lsofOutput: "n/Users/x/cache/app/deep/file.db\n", commandLines: "")
    #expect(openFiles.isInUse(URL(fileURLWithPath: "/Users/x/cache/app")))
    #expect(!openFiles.isInUse(URL(fileURLWithPath: "/Users/x/cache/other")))
}

@Test func safetyOnlyAllowsPathsInsideHome() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    #expect(CleanupSafety.allows(home.appendingPathComponent("Library/Caches/x"), home: home))
    #expect(!CleanupSafety.allows(home, home: home))
    #expect(!CleanupSafety.allows(URL(fileURLWithPath: "/etc/hosts"), home: home))
    #expect(!CleanupSafety.allows(home.appendingPathComponent("Documents"), home: home))
    #expect(!CleanupSafety.allows(home.appendingPathComponent(".ssh"), home: home))

    // A cache folder symlinked out of home must not be followed.
    let outside = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: outside) }
    let link = home.appendingPathComponent("link")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
    #expect(!CleanupSafety.allows(link.appendingPathComponent("file"), home: home))
    // Removing the link itself only removes the link.
    #expect(CleanupSafety.allows(link, home: home))
}

@Test func missingRootMeasuresEmptyWithoutDenial() {
    let root = URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)")
    let result = DiskCleaner.measure([root])
    #expect(result.files == 0 && !result.accessDenied)
}

@Test func simulatorRuntimesParseAndSkipUndeletable() throws {
    let json = """
    {"A": {"deletable": true, "identifier": "A", "runtimeIdentifier": "com.apple.CoreSimulator.SimRuntime.iOS-26-5",
           "version": "26.5", "sizeBytes": 8494282293, "lastUsedAt": "2026-05-16T13:16:36Z"},
     "B": {"deletable": false, "identifier": "B", "runtimeIdentifier": "com.apple.CoreSimulator.SimRuntime.iOS-18-0",
           "version": "18.0", "sizeBytes": 1}}
    """
    let runtimes = SimulatorTool.parseRuntimes(Data(json.utf8))
    #expect(runtimes.count == 1)
    #expect(runtimes.first?.name == "iOS 26.5 Simulator")
    #expect(runtimes.first?.sizeBytes == 8_494_282_293)
    #expect(runtimes.first?.lastUsed != nil)
}

@Test func simulatorDevicesParse() {
    let json = """
    {"devices": {"rt": [{"udid": "1", "state": "Booted", "isAvailable": true},
                        {"udid": "2", "state": "Shutdown", "isAvailable": false}]}}
    """
    let devices = SimulatorTool.parseDevices(Data(json.utf8)).sorted { $0.udid < $1.udid }
    #expect(devices.map(\.isBooted) == [true, false])
    #expect(devices.map(\.isAvailable) == [true, false])
    #expect(devices[0].runtimeIdentifier == "rt")
}

@Test func dockerReclaimableLeavesOutVolumes() {
    let output = """
    {"Type":"Images","Reclaimable":"1.5GB (50%)"}
    {"Type":"Containers","Reclaimable":"512kB (100%)"}
    {"Type":"Local Volumes","Reclaimable":"9GB (90%)"}
    {"Type":"Build Cache","Reclaimable":"0B"}
    """
    #expect(DockerTool.reclaimableBytes(dfOutput: output) == 1_500_512_000)
}

@Test func commandCategoriesAreAlwaysPermanent() {
    let docker = CleanupCategory(id: "d", name: "D", systemImage: "", risk: .redownload,
                                 action: .dockerPrune, selected: false)
    #expect(docker.isAlwaysPermanent)
    #expect(docker.removal(under: .moveToTrash) == .deleteNow)
    let modules = CleanupCategory(id: "n", name: "N", systemImage: "", risk: .redownload,
                                  action: .items, selected: false)
    #expect(!modules.isAlwaysPermanent)
    #expect(modules.removal(under: .moveToTrash) == .moveToTrash)
}

@Test func itemsActionRemovesTheRootItself() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let modules = home.appendingPathComponent("project/node_modules")
    try FileManager.default.createDirectory(at: modules, withIntermediateDirectories: true)
    try Data("x".utf8).write(to: modules.appendingPathComponent("pkg"))
    let category = CleanupCategory(id: "n", name: "N", systemImage: "", risk: .redownload,
                                   action: .items, roots: [modules], selected: true)

    _ = DiskCleaner.clean(category, mode: .deleteNow, home: home,
                          openFiles: OpenFiles(lsofOutput: "", commandLines: ""))

    #expect(!FileManager.default.fileExists(atPath: modules.path))
    #expect(FileManager.default.fileExists(atPath: modules.deletingLastPathComponent().path))
}

@Test func staleProjectsAreFoundAndActiveOnesAreNot() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let fm = FileManager.default
    let old = Date().addingTimeInterval(-200 * 86_400)
    for name in ["old", "active"] {
        let project = home.appendingPathComponent("git/\(name)")
        try fm.createDirectory(at: project.appendingPathComponent("node_modules/pkg"), withIntermediateDirectories: true)
        let manifest = project.appendingPathComponent("package.json")
        try Data("{}".utf8).write(to: manifest)
        if name == "old" { try fm.setAttributes([.modificationDate: old], ofItemAtPath: manifest.path) }
    }
    #expect(NodeModules.stale(in: home).map { $0.deletingLastPathComponent().lastPathComponent } == ["old"])
}

@Test func largestItemsPreferTheDeepestBigEntry() {
    var collector = LargeItemCollector(root: "/h")
    collector.add(filePath: "/h/.npm/_cacache/a", bytes: 400_000_000)
    collector.add(filePath: "/h/.npm/_cacache/b", bytes: 400_000_000)
    collector.add(filePath: "/h/.npm/_cacache/c", bytes: 400_000_000)
    collector.add(filePath: "/h/.npm/small", bytes: 1_000)
    collector.add(filePath: "/h/movie.mov", bytes: 700_000_000)
    collector.add(filePath: "/h/tiny", bytes: 10)
    let items = collector.largest(limit: 10)
    #expect(items.map(\.url.path) == ["/h/.npm/_cacache", "/h/movie.mov"])
    #expect(items[0].bytes == 1_200_000_000)
}

@Test func largestItemsTreatAppsAsOneItem() {
    var collector = LargeItemCollector(root: "/h")
    collector.add(filePath: "/h/Big.app/Contents/Resources/huge.bin", bytes: 2_000_000_000)
    #expect(collector.largest(limit: 10).map(\.url.path) == ["/h/Big.app"])
}

/// One sample a minute for `minutes`, ending at `now`.
private func samples(from start: Double, perMinute: Double, minutes: Int, now: TimeInterval = 100_000) -> [DiskSample] {
    (0...minutes).map { minute in
        DiskSample(time: now - Double((minutes - minute) * 60),
                   free: Int64(start + perMinute * Double(minute)))
    }
}

@Test func thisMorningsDrainWouldHaveAlerted() throws {
    // 3.7 GB a minute with about 100 GB left, the real numbers that prompted this.
    let falling = try #require(DiskTrend.falling(samples(from: 137e9, perMinute: -3.7e9, minutes: 10), now: 100_000))
    #expect(falling.minutesToFull == 28)
    #expect((3_600_000_000...3_800_000_000).contains(falling.bytesPerMinute))
}

@Test func bigDownloadOnARoomyDiskDoesNotAlert() {
    #expect(DiskTrend.falling(samples(from: 500e9, perMinute: -2e9, minutes: 10), now: 100_000) == nil)
}

@Test func slowLeakDoesNotAlert() {
    #expect(DiskTrend.falling(samples(from: 8e9, perMinute: -50e6, minutes: 10), now: 100_000) == nil)
}

@Test func spaceComingBackDoesNotAlert() {
    #expect(DiskTrend.falling(samples(from: 5e9, perMinute: 20e9, minutes: 10), now: 100_000) == nil)
}

@Test func oneBigWriteIsNotATrend() {
    var flat = samples(from: 40e9, perMinute: 0, minutes: 10)
    flat[10] = DiskSample(time: flat[10].time, free: 20_000_000_000)
    #expect(DiskTrend.falling(flat, now: 100_000) == nil)
}

@Test func tooLittleHistoryDoesNotAlert() {
    #expect(DiskTrend.falling(samples(from: 40e9, perMinute: -5e9, minutes: 3), now: 100_000) == nil)
}

@Test func sleepGapResetsTheTrend() {
    // Fell steadily, slept, and only two minutes have passed since waking.
    let now: TimeInterval = 100_000
    let before = (0...3).map { DiskSample(time: now - 590 + Double($0 * 60), free: Int64(50e9 - Double($0) * 5e9)) }
    let after = (0...2).map { DiskSample(time: now - 120 + Double($0 * 60), free: Int64(30e9 - Double($0) * 5e9)) }
    #expect(DiskTrend.falling(before + after, now: now) == nil)
}

@Test func lowDiskThreshold() {
    #expect(DiskTrend.isLow(9_000_000_000))
    #expect(!DiskTrend.isLow(11_000_000_000))
}

@Test func gateLimitsRepeatsPerKindButNotAcrossKinds() {
    var gate = DiskAlertGate()
    let low = DiskAlert.low(freeBytes: 1)
    let fast = DiskAlert.fallingFast(bytesPerMinute: 1, minutesToFull: 1, writer: nil)
    let first = gate.shouldNotify(low, now: 0)
    let repeated = gate.shouldNotify(.low(freeBytes: 2), now: 60)
    let otherKind = gate.shouldNotify(fast, now: 60)
    let afterCooldown = gate.shouldNotify(low, now: DiskAlertGate.cooldown + 1)
    #expect(first && !repeated && otherKind && afterCooldown)
}

@Test func writerTrackerNamesTheCauseOnlyWhenItExplainsTheLoss() {
    var tracker = DiskWriterTracker()
    tracker.record(counters: [1: (1_000, "Steam"), 2: (5_000, "Notes")], now: 0)
    tracker.record(counters: [1: (10_001_000, "Steam"), 2: (5_100, "Notes")], now: 60)
    #expect(tracker.topWriter(explaining: 20_000_000)?.name == "Steam")
    #expect(tracker.topWriter(explaining: 100_000_000) == nil)
}

@Test func writerTrackerIgnoresLifetimeTotalsOnFirstPass() {
    var tracker = DiskWriterTracker()
    tracker.record(counters: [1: (99_000_000_000, "Old")], now: 0)
    #expect(tracker.topWriter(explaining: 1) == nil)
}

@Test func writerNamesUseTheOwningApp() {
    #expect(DiskWriterTracker.displayName(
        executablePath: "/Applications/Steam.app/Contents/Frameworks/Steam Helper.app/Contents/MacOS/Steam Helper") == "Steam")
    #expect(DiskWriterTracker.displayName(executablePath: "/usr/bin/node") == "node")
}

@Test func alertMessageAdmitsWhenTheCauseIsUnknown() {
    let alert = DiskAlert.fallingFast(bytesPerMinute: 3_700_000_000, minutesToFull: 12, writer: nil)
    #expect(alert.message.contains("12 min"))
    #expect(alert.message.contains("system process"))
}

@Test func historySurvivesASaveAndDropsOldSamples() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let now = Date().timeIntervalSince1970
    let stored = [DiskSample(time: now - DiskWatch.retention - 60, free: 1), DiskSample(time: now, free: 2)]
    try JSONEncoder().encode(stored).write(to: url)
    #expect(DiskWatch.load(from: url).map(\.free) == [2])
}

private func plist(_ object: Any) throws -> Data {
    try PropertyListSerialization.data(fromPropertyList: object, format: .xml, options: 0)
}

@Test func apfsLayoutReadsTheBootContainerOnly() throws {
    let list = try plist(["Containers": [
        ["ContainerReference": "disk1", "CapacityCeiling": 5, "CapacityFree": 4,
         "Volumes": [["Roles": ["Preboot"], "CapacityInUse": 1]]],
        ["ContainerReference": "disk3", "CapacityCeiling": 500, "CapacityFree": 100,
         "Volumes": [["Roles": ["Data"], "CapacityInUse": 350],
                     ["Roles": ["System"], "CapacityInUse": 30],
                     ["Roles": ["VM"], "CapacityInUse": 20]]],
    ]])
    #expect(APFSLayout.parse(list: list, container: "disk3") == APFSLayout(
        capacityBytes: 500, freeBytes: 100, dataVolumeBytes: 350, otherVolumesBytes: 50))
    #expect(APFSLayout.parse(list: list, container: "disk9") == nil)
    #expect(APFSLayout.containerReference(info: try plist(["APFSContainerReference": "disk3"])) == "disk3")
}

@Test func breakdownReportsWhatItCouldNotSee() {
    let layout = APFSLayout(capacityBytes: 500, freeBytes: 100, dataVolumeBytes: 350, otherVolumesBytes: 50)
    let measured = StorageBreakdown.Measured(home: 150, applications: 20, shared: 10, systemDownloads: 0)
    let breakdown = StorageBreakdown.make(layout: layout, measured: measured, purgeableBytes: 7, localSnapshots: 2)
    #expect(breakdown.unexplainedBytes == 170)
    #expect(!breakdown.buckets.contains { $0.name == "macOS Downloads" })
    #expect(breakdown.buckets.last?.bytes == 50)
}

@Test func breakdownNeverReportsNegativeUnexplainedSpace() {
    // Clones are counted per copy, so a walk can add up to more than the volume holds.
    let layout = APFSLayout(capacityBytes: 500, freeBytes: 100, dataVolumeBytes: 100, otherVolumesBytes: 0)
    let breakdown = StorageBreakdown.make(layout: layout, measured: .init(home: 300),
                                          purgeableBytes: 0, localSnapshots: 0)
    #expect(breakdown.unexplainedBytes == 0)
}

@Test func snapshotsAreCounted() {
    let output = """
    Snapshots for disk /:
    com.apple.TimeMachine.2026-11-02-100000.local
    com.apple.os.update-ABC
    """
    #expect(APFSLayout.snapshotCount(tmutilOutput: output) == 2)
    #expect(APFSLayout.snapshotCount(tmutilOutput: "No snapshots for disk3s1") == 0)
}
