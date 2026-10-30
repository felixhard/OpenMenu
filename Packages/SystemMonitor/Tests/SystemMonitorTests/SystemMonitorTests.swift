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

@Test func irreplaceableCategoriesAreNotSelectedByDefault() {
    let categories = DiskCleaner().categories
    #expect(categories.first { $0.id == "archives" }?.selected == false)
    #expect(categories.first { $0.id == "trash" }?.selected == false)
    #expect(categories.first { $0.id == "xcode" }?.roots.contains { $0.path.hasSuffix("Archives") } == false)
}

@Test func onlyTheTrashCategoryDeletesPermanently() {
    let permanent = DiskCleaner().categories.filter(\.deletesPermanently).map(\.id)
    #expect(permanent == ["trash"])
}

@Test func permanentCleanEmptiesRootButKeepsIt() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try Data("x".utf8).write(to: root.appendingPathComponent("a"))

    #expect(DiskCleaner.measure([root]).files == 1)
    DiskCleaner.clean(roots: [root], permanently: true)

    #expect(FileManager.default.fileExists(atPath: root.path))
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
}

@Test func missingRootMeasuresEmptyWithoutDenial() {
    let root = URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)")
    let result = DiskCleaner.measure([root])
    #expect(result.files == 0 && !result.accessDenied)
}
