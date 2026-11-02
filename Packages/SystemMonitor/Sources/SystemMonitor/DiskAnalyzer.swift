import Foundation

/// A big file or folder. Shown so the user can decide; never removed by OpenMenu.
public struct LargeItem: Identifiable, Equatable {
    public let url: URL
    public let bytes: Int64
    public var id: String { url.path }
}

/// Keeps running totals during a walk and picks the most specific big items.
///
/// A folder only appears when nothing listed sits inside it, so the list points at
/// `~/.npm/_cacache` rather than at `~/.npm` and `~/.npm/_cacache` both.
struct LargeItemCollector {
    static let minFolderBytes: Int64 = 1_000_000_000
    static let minFileBytes: Int64 = 500_000_000
    /// How deep below the root folders are totalled.
    static let maxDepth = 5
    /// Treated as one item: their insides aren't something to pick through.
    private static let opaqueNames: Set<String> = ["node_modules", ".git"]
    private static let opaqueSuffixes = [".app", ".photoslibrary", ".bundle", ".xcarchive"]

    let root: String
    private var folders: [String: Int64] = [:]
    private var files: [String: Int64] = [:]

    init(root: String) {
        self.root = root
    }

    mutating func add(filePath: String, bytes: Int64) {
        guard filePath.hasPrefix(root + "/") else { return }
        var folder = root
        var insideOpaque = false
        let components = filePath.dropFirst(root.count + 1).split(separator: "/")
        for component in components.dropLast().prefix(Self.maxDepth) {
            folder += "/" + component
            folders[folder, default: 0] += bytes
            if Self.isOpaque(component) {
                insideOpaque = true
                break
            }
        }
        if !insideOpaque, bytes >= Self.minFileBytes {
            files[filePath] = bytes
        }
    }

    private static func isOpaque(_ name: Substring) -> Bool {
        opaqueNames.contains(String(name)) || opaqueSuffixes.contains { name.hasSuffix($0) }
    }

    func largest(limit: Int) -> [LargeItem] {
        var candidates = files
        for (path, bytes) in folders where bytes >= Self.minFolderBytes {
            candidates[path] = bytes
        }
        // A candidate's ancestors are dropped: the deeper entry is the actionable one.
        var ancestors: Set<String> = []
        for path in candidates.keys {
            var current = (path as NSString).deletingLastPathComponent
            while current.count > root.count {
                ancestors.insert(current)
                current = (current as NSString).deletingLastPathComponent
            }
        }
        return candidates
            .filter { !ancestors.contains($0.key) }
            .sorted { $0.value > $1.value }
            .prefix(limit)
            .map { LargeItem(url: URL(fileURLWithPath: $0.key), bytes: $0.value) }
    }
}

/// Walks the disk on demand to find what's really taking up space. It's a slower,
/// separate step from a cleanup scan, and it can trigger macOS's folder access prompts.
public final class DiskAnalyzer: ObservableObject {

    @Published public private(set) var largestItems: [LargeItem] = []
    @Published public private(set) var isAnalyzing = false
    @Published public private(set) var lastAnalysis: Date?

    private let home: URL
    private let queue = DispatchQueue(label: "com.openmenu.diskanalyzer", qos: .utility)

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
    }

    public func analyze() {
        guard !isAnalyzing else { return }
        isAnalyzing = true
        let home = home

        queue.async { [weak self] in
            var collector = LargeItemCollector(root: home.path)
            Self.walk(home, excluding: Self.privateFolders(home: home)) { path, bytes in
                collector.add(filePath: path, bytes: bytes)
            }
            let items = collector.largest(limit: 12)
            DispatchQueue.main.async {
                guard let self else { return }
                self.largestItems = items
                self.lastAnalysis = Date()
                self.isAnalyzing = false
            }
        }
    }

    /// Other apps' private data. Reading it would raise a stream of macOS prompts.
    static func privateFolders(home: URL) -> Set<String> {
        let library = ["Containers", "Group Containers", "Daemon Containers", "Mail", "Messages",
                       "Safari", "Cookies", "Calendars", "Reminders", "HomeKit", "Biome",
                       "Accounts", "IdentityServices", "Sharing", "Suggestions", "Metadata",
                       "PersonalizationPortrait", "IntelligencePlatform", "DuetExpertCenter",
                       "Application Support/AddressBook", "Application Support/CallHistoryDB",
                       "Application Support/MobileSync", "Application Support/Knowledge",
                       "Application Support/com.apple.TCC"]
        return Set(library.map { home.appendingPathComponent("Library/\($0)").path })
    }

    /// Calls `visit` with each regular file's path and allocated size, never following links.
    static func walk(_ root: URL, excluding excluded: Set<String>, visit: (String, Int64) -> Void) {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: Array(keys),
            options: [], errorHandler: { _, _ in true }) else { return }

        for case let url as URL in enumerator {
            if excluded.contains(url.path) {
                enumerator.skipDescendants()
                continue
            }
            guard let values = try? url.resourceValues(forKeys: keys),
                  values.isRegularFile == true else { continue }
            visit(url.path, Int64(values.totalFileAllocatedSize ?? 0))
        }
    }
}
