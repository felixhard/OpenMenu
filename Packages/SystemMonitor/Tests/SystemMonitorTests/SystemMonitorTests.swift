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
