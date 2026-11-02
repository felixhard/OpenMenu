import Foundation

/// Finds the cleanup categories that depend on what's installed: simulators, Docker
/// and old `node_modules`. Each comes with the tool that removes it properly, since
/// deleting their files directly would leave those tools in a broken state.
enum CleanupSources {

    static func discover(home: URL) -> [CleanupCategory] {
        var categories: [CleanupCategory] = []
        if let tool = SimulatorTool.locate() {
            categories += tool.runtimeCategories()
            categories.append(CleanupCategory(
                id: "simulator-data", name: "Simulator Apps & Data",
                systemImage: "iphone", risk: .yourData, action: .simulatorData,
                roots: [home.appendingPathComponent("Library/Developer/CoreSimulator/Devices")],
                selected: false))
        }
        if let docker = DockerTool.locate(), let category = docker.category() {
            categories.append(category)
        }
        let stale = NodeModules.stale(in: home)
        if !stale.isEmpty {
            categories.append(CleanupCategory(
                id: "node-modules", name: "Old node_modules",
                systemImage: "shippingbox", risk: .redownload, action: .items,
                roots: stale,
                detail: stale.count == 1
                    ? "1 project untouched for \(NodeModules.staleDays) days"
                    : "\(stale.count) projects untouched for \(NodeModules.staleDays) days",
                selected: false))
        }
        return categories
    }
}

// MARK: - Simulators

/// `simctl`, reached only when Xcode is really installed: running `xcrun` without
/// developer tools makes macOS offer to install them.
struct SimulatorTool {
    private static let xcrun = "/usr/bin/xcrun"

    static func locate() -> SimulatorTool? {
        guard let selected = Shell.run("/usr/bin/xcode-select", ["-p"], timeout: 5), selected.status == 0
        else { return nil }
        let developerDir = selected.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard FileManager.default.isExecutableFile(atPath: developerDir + "/usr/bin/simctl")
        else { return nil }
        return SimulatorTool()
    }

    struct Runtime: Equatable {
        let identifier: String
        let runtimeIdentifier: String
        let name: String
        let sizeBytes: Int64
        let lastUsed: Date?
    }

    struct Device: Equatable {
        let udid: String
        let runtimeIdentifier: String
        let isBooted: Bool
        let isAvailable: Bool
    }

    /// Parses `simctl runtime list -j`, leaving out runtimes macOS won't let us delete.
    static func parseRuntimes(_ json: Data) -> [Runtime] {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: [String: Any]]
        else { return [] }
        let dates = ISO8601DateFormatter()
        return root.values.compactMap { entry in
            guard entry["deletable"] as? Bool == true,
                  let identifier = entry["identifier"] as? String,
                  let runtime = entry["runtimeIdentifier"] as? String,
                  let version = entry["version"] as? String,
                  let size = (entry["sizeBytes"] as? NSNumber)?.int64Value
            else { return nil }
            // "com.apple.CoreSimulator.SimRuntime.iOS-26-5" names the platform.
            let platform = runtime.split(separator: ".").last?.split(separator: "-").first.map(String.init) ?? "Simulator"
            return Runtime(identifier: identifier, runtimeIdentifier: runtime,
                           name: "\(platform) \(version) Simulator", sizeBytes: size,
                           lastUsed: (entry["lastUsedAt"] as? String).flatMap(dates.date(from:)))
        }
        .sorted { $0.name < $1.name }
    }

    /// Parses `simctl list devices -j`.
    static func parseDevices(_ json: Data) -> [Device] {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let byRuntime = root["devices"] as? [String: [[String: Any]]]
        else { return [] }
        return byRuntime.flatMap { runtime, devices in
            devices.compactMap { device in
                guard let udid = device["udid"] as? String else { return nil }
                return Device(udid: udid, runtimeIdentifier: runtime,
                              isBooted: device["state"] as? String == "Booted",
                              isAvailable: device["isAvailable"] as? Bool ?? false)
            }
        }
    }

    func runtimeCategories() -> [CleanupCategory] {
        guard let result = simctl(["runtime", "list", "-j"]) else { return [] }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        return Self.parseRuntimes(Data(result.output.utf8)).map { runtime in
            CleanupCategory(
                id: "simulator-\(runtime.identifier)", name: runtime.name,
                systemImage: "iphone.gen3", risk: .redownload,
                action: .simulatorRuntime(identifier: runtime.identifier, runtime: runtime.runtimeIdentifier),
                sizeBytes: runtime.sizeBytes,
                detail: runtime.lastUsed.map { "Last used \(formatter.string(from: $0))" } ?? "Not used yet",
                selected: false)
        }
    }

    func devices() -> [Device] {
        guard let result = simctl(["list", "devices", "-j"]) else { return [] }
        return Self.parseDevices(Data(result.output.utf8))
    }

    /// Deletes a runtime unless a device is running on it, then drops the devices it stranded.
    func deleteRuntime(identifier: String, runtime: String) -> DiskCleaner.CategoryResult {
        var result = DiskCleaner.CategoryResult()
        if devices().contains(where: { $0.runtimeIdentifier == runtime && $0.isBooted }) {
            result.skippedInUse = 1
            return result
        }
        if simctl(["runtime", "delete", identifier], timeout: 120)?.status != 0 { result.failed = 1 }
        _ = simctl(["delete", "unavailable"], timeout: 60)
        return result
    }

    /// Wipes every shut-down device, keeping the devices themselves. Running ones are left alone.
    func eraseData() -> DiskCleaner.CategoryResult {
        var result = DiskCleaner.CategoryResult()
        for device in devices() where device.isAvailable {
            if device.isBooted {
                result.skippedInUse += 1
            } else if simctl(["erase", device.udid], timeout: 60)?.status != 0 {
                result.failed += 1
            }
        }
        _ = simctl(["delete", "unavailable"], timeout: 60)
        return result
    }

    private func simctl(_ arguments: [String], timeout: TimeInterval = 20) -> Shell.Result? {
        Shell.run(Self.xcrun, ["simctl"] + arguments, timeout: timeout)
    }
}

// MARK: - Docker

struct DockerTool {
    let path: String

    static func locate() -> DockerTool? {
        let candidates = ["/usr/local/bin/docker", "/opt/homebrew/bin/docker",
                          "/Applications/Docker.app/Contents/Resources/bin/docker"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }.map(DockerTool.init)
    }

    /// Docker can only measure itself while it's running, so a stopped daemon gets a
    /// row that says so instead of a misleading zero.
    func category() -> CleanupCategory? {
        var category = CleanupCategory(id: "docker", name: "Unused Docker Data",
                                       systemImage: "cube.box.fill", risk: .redownload,
                                       action: .dockerPrune, selected: false)
        guard let result = Shell.run(path, ["system", "df", "--format", "{{json .}}"], timeout: 10),
              result.status == 0
        else {
            category.detail = "Start Docker to measure"
            return category
        }
        category.sizeBytes = Self.reclaimableBytes(dfOutput: result.output)
        category.detail = "Images, containers and build cache"
        return category
    }

    /// Sums the reclaimable column of `docker system df`. Volumes are left out
    /// because a prune never touches them.
    static func reclaimableBytes(dfOutput: String) -> Int64 {
        var total: Int64 = 0
        for line in dfOutput.split(separator: "\n") {
            guard let row = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: String],
                  row["Type"] != "Local Volumes",
                  let reclaimable = row["Reclaimable"]?.split(separator: " ").first
            else { continue }
            total += parseSize(String(reclaimable))
        }
        return total
    }

    /// Reads Docker's decimal sizes, such as "1.2GB" or "512kB".
    static func parseSize(_ text: String) -> Int64 {
        let units: [(String, Double)] = [("TB", 1e12), ("GB", 1e9), ("MB", 1e6), ("kB", 1e3), ("B", 1)]
        for (suffix, scale) in units where text.hasSuffix(suffix) {
            return Int64((Double(text.dropLast(suffix.count)) ?? 0) * scale)
        }
        return 0
    }

    /// Removes stopped containers, unused images and build cache. Never volumes.
    func prune() -> DiskCleaner.CategoryResult {
        var result = DiskCleaner.CategoryResult()
        if Shell.run(path, ["system", "prune", "-af"], timeout: 300)?.status != 0 { result.failed = 1 }
        return result
    }
}

// MARK: - node_modules

enum NodeModules {
    static let staleDays = 90
    private static let searchFolders = ["git", "Developer", "Projects", "Code", "code", "src",
                                        "dev", "repos", "Sites", "work"]
    private static let maxDepth = 5

    /// `node_modules` of projects nothing has touched recently, in the usual code folders.
    static func stale(in home: URL, now: Date = Date()) -> [URL] {
        var found: [URL] = []
        for name in searchFolders {
            collect(in: home.appendingPathComponent(name), depth: 0, now: now, into: &found)
        }
        return found
    }

    private static func collect(in folder: URL, depth: Int, now: Date, into found: inout [URL]) {
        guard depth <= maxDepth else { return }
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { return }

        if let modules = children.first(where: { $0.lastPathComponent == "node_modules" }),
           isStale(project: folder, now: now) {
            found.append(modules)
        }
        for child in children where !child.lastPathComponent.hasPrefix(".") && child.lastPathComponent != "node_modules" {
            let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if values?.isDirectory == true, values?.isSymbolicLink != true {
                collect(in: child, depth: depth + 1, now: now, into: &found)
            }
        }
    }

    /// Whether every top-level entry in the project, including its `.git`, is older than
    /// the cutoff. `node_modules` itself doesn't count: installs aren't work on the project.
    static func isStale(project: URL, now: Date) -> Bool {
        let cutoff = now.addingTimeInterval(-Double(staleDays) * 86_400)
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: project, includingPropertiesForKeys: [.contentModificationDateKey]) else { return false }
        return children.allSatisfy { child in
            if child.lastPathComponent == "node_modules" { return true }
            let modified = try? child.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            guard let modified else { return false }
            return modified < cutoff
        }
    }
}
