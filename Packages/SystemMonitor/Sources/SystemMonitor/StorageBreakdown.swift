import Foundation

/// An accounting of the disk: what could be measured, and how much couldn't. The
/// remainder is what macOS folds into "System Data", so saying it out loud is the point.
public struct StorageBreakdown: Equatable {
    public struct Bucket: Identifiable, Equatable {
        public let name: String
        public let bytes: Int64
        public var id: String { name }
    }

    public let capacityBytes: Int64
    public let freeBytes: Int64
    public let buckets: [Bucket]
    /// In use, but in nothing OpenMenu is able to read.
    public let unexplainedBytes: Int64
    /// Counted as used, though macOS will give it back when something needs the room.
    public let purgeableBytes: Int64
    public let localSnapshots: Int

    /// What was measured on each part of the disk.
    struct Measured {
        var home: Int64 = 0
        var applications: Int64 = 0
        var shared: Int64 = 0
        var systemDownloads: Int64 = 0
    }

    static func make(layout: APFSLayout, measured: Measured, purgeableBytes: Int64,
                     localSnapshots: Int) -> StorageBreakdown {
        let buckets = [
            Bucket(name: "Your Home Folder", bytes: measured.home),
            Bucket(name: "Applications", bytes: measured.applications),
            Bucket(name: "Shared Files & Tools", bytes: measured.shared),
            Bucket(name: "macOS Downloads", bytes: measured.systemDownloads),
            Bucket(name: "macOS System", bytes: layout.otherVolumesBytes),
        ]
        let accounted = measured.home + measured.applications + measured.shared + measured.systemDownloads
        return StorageBreakdown(
            capacityBytes: layout.capacityBytes,
            freeBytes: layout.freeBytes,
            buckets: buckets.filter { $0.bytes > 0 },
            // Cloned files are counted once per copy, so the walk can overshoot.
            unexplainedBytes: max(0, layout.dataVolumeBytes - accounted),
            purgeableBytes: purgeableBytes,
            localSnapshots: localSnapshots)
    }
}

/// How the boot disk's APFS container is divided up, which needs no special access.
struct APFSLayout: Equatable {
    var capacityBytes: Int64
    var freeBytes: Int64
    var dataVolumeBytes: Int64
    /// System, Preboot, Recovery and VM.
    var otherVolumesBytes: Int64

    static func read() -> APFSLayout? {
        guard let info = Shell.run("/usr/sbin/diskutil", ["info", "-plist", "/"], timeout: 15),
              let list = Shell.run("/usr/sbin/diskutil", ["apfs", "list", "-plist"], timeout: 15),
              let reference = containerReference(info: Data(info.output.utf8))
        else { return nil }
        return parse(list: Data(list.output.utf8), container: reference)
    }

    static func containerReference(info: Data) -> String? {
        let plist = try? PropertyListSerialization.propertyList(from: info, format: nil) as? [String: Any]
        return plist?["APFSContainerReference"] as? String
    }

    static func parse(list: Data, container reference: String) -> APFSLayout? {
        guard let plist = try? PropertyListSerialization.propertyList(from: list, format: nil) as? [String: Any],
              let containers = plist["Containers"] as? [[String: Any]],
              let container = containers.first(where: { $0["ContainerReference"] as? String == reference }),
              let capacity = (container["CapacityCeiling"] as? NSNumber)?.int64Value,
              let free = (container["CapacityFree"] as? NSNumber)?.int64Value,
              let volumes = container["Volumes"] as? [[String: Any]]
        else { return nil }

        var layout = APFSLayout(capacityBytes: capacity, freeBytes: free, dataVolumeBytes: 0, otherVolumesBytes: 0)
        for volume in volumes {
            let used = (volume["CapacityInUse"] as? NSNumber)?.int64Value ?? 0
            if (volume["Roles"] as? [String])?.contains("Data") == true {
                layout.dataVolumeBytes += used
            } else {
                layout.otherVolumesBytes += used
            }
        }
        return layout
    }

    /// Counts the entries in `tmutil listlocalsnapshots /`.
    static func snapshotCount(tmutilOutput: String) -> Int {
        tmutilOutput.split(separator: "\n").filter { $0.hasPrefix("com.apple.") }.count
    }
}
