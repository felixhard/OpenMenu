import Foundation

/// How much it costs to get a category back, which decides its default selection.
public enum CleanupRisk: Int, CaseIterable, Identifiable {
    case rebuilds, redownload, yourData

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .rebuilds:   return "Rebuilds itself"
        case .redownload: return "Needs a re-download"
        case .yourData:   return "Your data"
        }
    }
}

/// What cleaning a category actually does.
public enum CleanupAction: Equatable {
    /// Removes the contents of each root, keeping the roots.
    case contents
    /// Removes each root itself.
    case items
    /// Empties the Trash in place. Permanent by definition.
    case emptyTrash
    /// Deletes one simulator runtime through `simctl`.
    case simulatorRuntime(identifier: String, runtime: String)
    /// Wipes the apps and data on every simulator through `simctl`.
    case simulatorData
    /// Removes unused images, stopped containers and build cache through `docker`.
    case dockerPrune
}

/// Where removed files go.
public enum CleanMode {
    /// Recoverable, but on the same disk: frees nothing until the Trash is emptied.
    case moveToTrash
    /// Frees the space immediately and can't be undone.
    case deleteNow
}

/// A removable-files category shown in the Disk tab.
public struct CleanupCategory: Identifiable, Equatable {
    public let id: String
    public let name: String
    public let systemImage: String
    public let risk: CleanupRisk
    public var action: CleanupAction = .contents
    public var roots: [URL] = []
    public var sizeBytes: Int64 = 0
    public var fileCount = 0
    /// Replaces the file count under the name, for rows that aren't sized by files.
    public var detail: String?
    public var selected: Bool
    /// A root exists but macOS refused to list it, so the size above is incomplete.
    public var accessDenied = false

    /// Where this category's files go under `mode`. Your own data always goes to the
    /// Trash, and the Trash itself can only be emptied.
    public func removal(under mode: CleanMode) -> CleanMode {
        switch action {
        case .contents, .items: return risk == .yourData ? .moveToTrash : mode
        default:                return .deleteNow
        }
    }

    /// Removal can't be undone no matter which mode is picked.
    public var isAlwaysPermanent: Bool { action != .contents && action != .items }
}

/// What a clean of the current selection would do, for the confirmation step.
public struct CleanPlan: Equatable {
    /// Files whose destination depends on the mode the user picks.
    public var modeDependentBytes: Int64 = 0
    /// Your-data categories that go to the Trash under either mode.
    public var alwaysTrashedNames: [String] = []
    /// Categories that can't be undone under either mode.
    public var permanentNames: [String] = []

    /// Whether offering both Move to Trash and Delete Now would change anything.
    public var modeMatters: Bool { modeDependentBytes > 0 }
}

/// Live progress of a running clean.
public struct CleanProgress: Equatable {
    public let completed: Int
    public let total: Int
    public let name: String
}

/// What a clean really did. `freedBytes` is measured from the disk rather than taken
/// from the scan, because cloned files and other apps' writes make estimates unreliable.
public struct CleanReport: Equatable {
    public struct Note: Equatable {
        public let category: String
        public let count: Int
    }

    /// Change in the volume's free space across the clean. Never negative.
    public var freedBytes: Int64 = 0
    /// Moved to the Trash, so still on disk until it's emptied.
    public var movedToTrashBytes: Int64 = 0
    public var skippedInUse: [Note] = []
    public var failed: [Note] = []
    /// The clean didn't run at all; nothing was touched.
    public var abortedReason: String?
}

/// Scans a curated set of directories for removable files and removes them on
/// request. Nothing outside that list is ever touched, nothing a running process is
/// using is removed, and nothing is selected unless it rebuilds itself.
///
/// Scanning and cleaning run on a background queue; results publish on the main thread.
public final class DiskCleaner: ObservableObject {

    @Published public private(set) var categories: [CleanupCategory]
    @Published public private(set) var isScanning = false
    @Published public private(set) var lastScan: Date?
    @Published public private(set) var progress: CleanProgress?
    @Published public private(set) var lastReport: CleanReport?

    public var isCleaning: Bool { progress != nil }

    private let home: URL
    private let queue = DispatchQueue(label: "com.openmenu.diskcleaner", qos: .utility)

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
        categories = Self.standardCategories(home: home)
    }

    static func standardCategories(home: URL) -> [CleanupCategory] {
        func path(_ p: String) -> URL { home.appendingPathComponent(p) }
        return [
            CleanupCategory(id: "caches", name: "User Caches", systemImage: "shippingbox.fill",
                            risk: .rebuilds, roots: [path("Library/Caches")], selected: true),
            CleanupCategory(id: "logs", name: "Logs", systemImage: "doc.text.fill",
                            risk: .rebuilds, roots: [path("Library/Logs")], selected: true),
            CleanupCategory(id: "xcode", name: "Xcode Build Data", systemImage: "hammer.fill",
                            risk: .rebuilds,
                            roots: [path("Library/Developer/Xcode/DerivedData"),
                                    path("Library/Developer/Xcode/iOS DeviceSupport"),
                                    path("Library/Developer/CoreSimulator/Caches")],
                            selected: true),
            CleanupCategory(id: "packages", name: "Package Manager Caches", systemImage: "cube.fill",
                            risk: .rebuilds,
                            roots: [path(".npm/_cacache"), path(".npm/_logs"), path(".npm/_npx"),
                                    path("Library/pnpm/store"), path(".bun/install/cache"),
                                    path(".gradle/caches"), path(".cargo/registry/cache")],
                            selected: true),
            CleanupCategory(id: "models", name: "AI Models", systemImage: "brain",
                            risk: .yourData,
                            roots: [path(".ollama/models"), path(".lmstudio/models"),
                                    path(".cache/huggingface/hub")],
                            selected: false),
            // Archives hold the dSYMs of shipped builds, which can't be regenerated.
            CleanupCategory(id: "archives", name: "Xcode Archives", systemImage: "archivebox.fill",
                            risk: .yourData, roots: [path("Library/Developer/Xcode/Archives")],
                            selected: false),
            CleanupCategory(id: "trash", name: "Trash", systemImage: "trash.fill",
                            risk: .yourData, action: .emptyTrash, roots: [path(".Trash")],
                            selected: false),
        ]
    }

    public var totalSelectedBytes: Int64 {
        categories.filter(\.selected).reduce(0) { $0 + $1.sizeBytes }
    }

    public func toggle(_ id: String) {
        guard !isCleaning, let index = categories.firstIndex(where: { $0.id == id }) else { return }
        categories[index].selected.toggle()
    }

    public func dismissReport() {
        lastReport = nil
    }

    /// What cleaning the current selection would do.
    public var plan: CleanPlan {
        Self.plan(for: categories.filter { $0.selected && $0.sizeBytes > 0 })
    }

    static func plan(for selection: [CleanupCategory]) -> CleanPlan {
        var plan = CleanPlan()
        for category in selection {
            if category.isAlwaysPermanent {
                plan.permanentNames.append(category.name)
            } else if category.removal(under: .deleteNow) == .moveToTrash {
                plan.alwaysTrashedNames.append(category.name)
            } else {
                plan.modeDependentBytes += category.sizeBytes
            }
        }
        return plan
    }

    /// Measures every category's size in the background.
    public func scan() {
        guard !isScanning, !isCleaning else { return }
        isScanning = true
        let current = categories
        let home = home

        queue.async { [weak self] in
            let measured = Self.measured(current, home: home)
            DispatchQueue.main.async {
                guard let self else { return }
                self.categories = measured
                self.lastScan = Date()
                self.isScanning = false
            }
        }
    }

    private static let alwaysListed: Set<String> = ["caches", "logs", "trash"]

    /// Fresh sizes for the categories, keeping the user's selection.
    static func measured(_ current: [CleanupCategory], home: URL) -> [CleanupCategory] {
        var result = standardCategories(home: home) + CleanupSources.discover(home: home)
        for index in result.indices {
            if let previous = current.first(where: { $0.id == result[index].id }) {
                result[index].selected = previous.selected
            }
            guard !result[index].roots.isEmpty else { continue } // sized by its own tool
            let m = measure(result[index].roots)
            result[index].sizeBytes = m.bytes
            result[index].fileCount = m.files
            result[index].accessDenied = m.accessDenied
        }
        // Tools this Mac doesn't use shouldn't take up rows.
        return result.filter { category in
            alwaysListed.contains(category.id) || category.sizeBytes > 0
                || category.accessDenied || category.detail != nil
        }
    }

    /// Removes the selected categories, then publishes a report of what really happened.
    public func cleanSelected(mode: CleanMode) {
        guard !isCleaning, !isScanning else { return }
        let targets = categories.filter { $0.selected && $0.sizeBytes > 0 }
        guard let first = targets.first else { return }
        lastReport = nil
        progress = CleanProgress(completed: 0, total: targets.count, name: first.name)
        let home = home

        queue.async { [weak self] in
            let before = Self.volumeFreeBytes(home: home)
            var report = CleanReport()

            if let openFiles = OpenFiles.current() {
                for (index, category) in targets.enumerated() {
                    DispatchQueue.main.async {
                        self?.progress = CleanProgress(completed: index, total: targets.count, name: category.name)
                    }
                    let result = Self.clean(category, mode: mode, home: home, openFiles: openFiles)
                    report.movedToTrashBytes += result.movedToTrashBytes
                    if result.skippedInUse > 0 {
                        report.skippedInUse.append(.init(category: category.name, count: result.skippedInUse))
                    }
                    if result.failed > 0 {
                        report.failed.append(.init(category: category.name, count: result.failed))
                    }
                }
            } else {
                report.abortedReason = "Couldn't check which files are in use, so nothing was removed."
            }

            // Give APFS a moment to return freed blocks before measuring.
            Thread.sleep(forTimeInterval: 1.5)
            report.freedBytes = max(0, Self.volumeFreeBytes(home: home) - before)

            DispatchQueue.main.async {
                guard let self else { return }
                self.progress = nil
                self.lastReport = report
                self.scan()
            }
        }
    }

    struct CategoryResult: Equatable {
        var movedToTrashBytes: Int64 = 0
        var skippedInUse = 0
        var failed = 0
    }

    /// Removes one category, skipping what's in use and anything the safety check refuses.
    static func clean(_ category: CleanupCategory, mode: CleanMode, home: URL,
                      openFiles: OpenFiles) -> CategoryResult {
        switch category.action {
        case .simulatorRuntime(let identifier, let runtime):
            return SimulatorTool.locate()?.deleteRuntime(identifier: identifier, runtime: runtime)
                ?? CategoryResult(failed: 1)
        case .simulatorData:
            return SimulatorTool.locate()?.eraseData() ?? CategoryResult(failed: 1)
        case .dockerPrune:
            return DockerTool.locate()?.prune() ?? CategoryResult(failed: 1)
        case .contents, .items, .emptyTrash:
            break
        }

        var result = CategoryResult()
        let fm = FileManager.default
        let destination = category.removal(under: mode)

        for root in category.roots {
            let items = category.action == .items
                ? [root]
                : (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
            for item in items {
                guard CleanupSafety.allows(item, home: home) else {
                    result.failed += 1
                    continue
                }
                if openFiles.isInUse(item) {
                    result.skippedInUse += 1
                    continue
                }
                do {
                    switch destination {
                    case .deleteNow:
                        try fm.removeItem(at: item)
                    case .moveToTrash:
                        let size = measure([item]).bytes
                        try fm.trashItem(at: item, resultingItemURL: nil)
                        result.movedToTrashBytes += size
                    }
                } catch {
                    result.failed += 1
                }
            }
        }
        return result
    }

    /// Real free space, not counting what macOS could purge on demand.
    private static func volumeFreeBytes(home: URL) -> Int64 {
        let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        return Int64(values?.volumeAvailableCapacity ?? 0)
    }

    struct Measurement {
        var bytes: Int64 = 0
        var files = 0
        var accessDenied = false
    }

    /// Total allocated size and regular-file count under the given roots. A root may
    /// also be a single file.
    static func measure(_ roots: [URL]) -> Measurement {
        let fm = FileManager.default
        var result = Measurement()
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey]

        for root in roots {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: root.path, isDirectory: &isDir) else { continue }
            guard isDir.boolValue else {
                let values = try? root.resourceValues(forKeys: Set(keys))
                result.bytes += Int64(values?.totalFileAllocatedSize ?? 0)
                result.files += 1
                continue
            }
            // The enumerator swallows permission errors, so probe the root directly.
            if (try? fm.contentsOfDirectory(atPath: root.path)) == nil {
                result.accessDenied = true
                continue
            }
            guard let enumerator = fm.enumerator(
                at: root, includingPropertiesForKeys: keys,
                options: [], errorHandler: { _, _ in true }) else { continue }

            for case let url as URL in enumerator {
                guard let values = try? url.resourceValues(forKeys: Set(keys)),
                      values.isRegularFile == true else { continue }
                result.bytes += Int64(values.totalFileAllocatedSize ?? 0)
                result.files += 1
            }
        }
        return result
    }
}
