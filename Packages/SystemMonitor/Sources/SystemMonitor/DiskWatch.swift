import Foundation
import Darwin

/// One reading of the disk's free space.
public struct DiskSample: Codable, Equatable {
    public let time: TimeInterval
    public let free: Int64

    public init(time: TimeInterval, free: Int64) {
        self.time = time
        self.free = free
    }
}

/// The process that wrote the most while the disk was filling up.
public struct DiskWriter: Equatable {
    public let name: String
    public let bytes: Int64
}

/// Something about the disk worth interrupting the user for.
public enum DiskAlert: Equatable {
    case fallingFast(bytesPerMinute: Int64, minutesToFull: Int, writer: DiskWriter?)
    case low(freeBytes: Int64)

    public var title: String {
        switch self {
        case .fallingFast: return "Disk filling up fast"
        case .low:         return "Disk almost full"
        }
    }

    public var message: String {
        switch self {
        case .fallingFast(let rate, let minutes, let writer):
            let pace = "Losing \(Self.size(rate)) per minute, about \(minutes) min until full."
            guard let writer else {
                return pace + " No visible app stands out, so it's probably a system process."
            }
            return pace + " Likely cause: \(writer.name), which wrote \(Self.size(writer.bytes)) recently."
        case .low(let free):
            return "Only \(Self.size(free)) left. Things can start failing soon."
        }
    }

    private static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// Alerts of one kind share a cooldown, even as their numbers change.
    var isFalling: Bool {
        if case .fallingFast = self { return true }
        return false
    }
}

/// Decides from recent samples whether the disk is in trouble.
enum DiskTrend {
    static let window: TimeInterval = 10 * 60
    static let minimumSpan: TimeInterval = 5 * 60
    /// A longer silence means the Mac slept, so what came before says nothing about now.
    static let maximumGap: TimeInterval = 3 * 60
    static let minimumBytesPerMinute: Double = 250_000_000
    /// A big download on a roomy disk isn't a problem; only warn if it's close to the end.
    static let maximumMinutesToFull = 60.0
    static let lowBytes: Int64 = 10_000_000_000

    struct Falling: Equatable {
        let bytesPerMinute: Int64
        let minutesToFull: Int
        let bytesLost: Int64
    }

    static func falling(_ samples: [DiskSample], now: TimeInterval) -> Falling? {
        var recent: [DiskSample] = []
        for sample in samples where sample.time >= now - window {
            if let last = recent.last, sample.time - last.time > maximumGap { recent.removeAll() }
            recent.append(sample)
        }
        guard let first = recent.first, let last = recent.last,
              last.time - first.time >= minimumSpan, last.free < first.free else { return nil }

        // Steady decline only: a single large write followed by nothing isn't a trend.
        let steps = zip(recent, recent.dropFirst())
        let falling = steps.filter { $1.free < $0.free }.count
        guard Double(falling) >= Double(recent.count - 1) * 0.8 else { return nil }

        let lost = first.free - last.free
        let perMinute = Double(lost) / ((last.time - first.time) / 60)
        guard perMinute >= minimumBytesPerMinute else { return nil }
        let minutesToFull = Double(max(last.free, 0)) / perMinute
        guard minutesToFull <= maximumMinutesToFull else { return nil }
        return Falling(bytesPerMinute: Int64(perMinute),
                       minutesToFull: Int(minutesToFull.rounded(.up)), bytesLost: lost)
    }

    static func isLow(_ free: Int64) -> Bool {
        free < lowBytes
    }
}

/// Limits how often the same kind of alert can interrupt the user.
struct DiskAlertGate {
    static let cooldown: TimeInterval = 30 * 60
    private var lastFired: [Bool: TimeInterval] = [:]

    mutating func shouldNotify(_ alert: DiskAlert, now: TimeInterval) -> Bool {
        if let last = lastFired[alert.isFalling], now - last < Self.cooldown { return false }
        lastFired[alert.isFalling] = now
        return true
    }
}

/// Adds up how much each process wrote, so an alert can name a likely cause. The
/// kernel only reports on this user's processes: root daemons never appear here.
struct DiskWriterTracker {
    private var previous: [Int32: UInt64] = [:]
    private var hasBaseline = false
    private var recent: [(time: TimeInterval, name: String, bytes: Int64)] = []

    /// A writer only counts if it accounts for a real share of the space that went missing.
    static let minimumShare = 0.25

    mutating func record(counters: [Int32: (written: UInt64, name: String)], now: TimeInterval) {
        for (pid, counter) in counters {
            // A process new since the last pass wrote all of its total in that time.
            let delta = counter.written &- (previous[pid] ?? 0)
            if hasBaseline, counter.written >= (previous[pid] ?? 0), delta > 0 {
                recent.append((now, counter.name, Int64(delta)))
            }
        }
        previous = counters.mapValues(\.written)
        hasBaseline = true
        recent.removeAll { $0.time < now - DiskTrend.window }
    }

    /// The biggest writer in the window, or nil if nobody explains `bytesLost`.
    func topWriter(explaining bytesLost: Int64) -> DiskWriter? {
        var totals: [String: Int64] = [:]
        for entry in recent { totals[entry.name, default: 0] += entry.bytes }
        guard let top = totals.max(by: { $0.value < $1.value }),
              Double(top.value) >= Double(bytesLost) * Self.minimumShare else { return nil }
        return DiskWriter(name: top.key, bytes: top.value)
    }

    /// An app's helpers report under the app's name; anything else under its binary name.
    static func displayName(executablePath path: String) -> String {
        let components = path.split(separator: "/")
        if let app = components.first(where: { $0.hasSuffix(".app") }) {
            return String(app.dropLast(".app".count))
        }
        return components.last.map(String.init) ?? "Unknown"
    }
}

/// Records free space once a minute and raises an alert if the disk is running out
/// or draining quickly. History is kept on disk so it survives a restart.
public final class DiskWatch: ObservableObject {

    @Published public private(set) var samples: [DiskSample] = []
    /// What's wrong right now, if anything. Clears itself once the disk recovers.
    @Published public private(set) var alert: DiskAlert?
    @Published public private(set) var isRunning = false

    /// Called on the main thread when an alert should interrupt the user.
    public var onNotify: ((DiskAlert) -> Void)?

    static let interval: TimeInterval = 60
    static let retention: TimeInterval = 48 * 60 * 60
    private static let saveEverySamples = 5

    private let queue = DispatchQueue(label: "com.openmenu.diskwatch", qos: .utility)
    private let storeURL: URL
    private var timer: Timer?
    // Touched only on `queue`.
    private var history: [DiskSample] = []
    private var tracker = DiskWriterTracker()
    private var gate = DiskAlertGate()
    private var unsaved = 0

    public init(directory: URL? = nil) {
        let base = directory ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("OpenMenu", isDirectory: true)
        storeURL = base.appendingPathComponent("disk-history.json")
    }

    public func start() {
        guard timer == nil else { return }
        isRunning = true
        let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in self?.tick() }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        queue.async { [weak self] in
            guard let self else { return }
            self.history = Self.load(from: self.storeURL)
            self.sample()
        }
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
        isRunning = false
        alert = nil
        queue.async { [weak self] in self?.save() }
    }

    private func tick() {
        queue.async { [weak self] in self?.sample() }
    }

    private func sample() {
        guard let free = Self.freeBytes() else { return }
        let now = Date().timeIntervalSince1970
        history.append(DiskSample(time: now, free: free))
        history.removeAll { $0.time < now - Self.retention }
        tracker.record(counters: Self.writeCounters(), now: now)

        let current = currentAlert(free: free, now: now)
        let notify = current.map { gate.shouldNotify($0, now: now) } ?? false

        unsaved += 1
        if unsaved >= Self.saveEverySamples { save() }

        let snapshot = history
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isRunning else { return }
            self.samples = snapshot
            self.alert = current
            if notify, let current { self.onNotify?(current) }
        }
    }

    private func currentAlert(free: Int64, now: TimeInterval) -> DiskAlert? {
        if let falling = DiskTrend.falling(history, now: now) {
            return .fallingFast(bytesPerMinute: falling.bytesPerMinute,
                                minutesToFull: falling.minutesToFull,
                                writer: tracker.topWriter(explaining: falling.bytesLost))
        }
        return DiskTrend.isLow(free) ? .low(freeBytes: free) : nil
    }

    // MARK: - Reading the system

    /// Space available for important work, the same figure as the Disk tab's ring, so
    /// data macOS can purge on demand doesn't trigger a false alarm.
    private static func freeBytes() -> Int64? {
        let values = try? URL(fileURLWithPath: "/")
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    private static func writeCounters() -> [Int32: (written: UInt64, name: String)] {
        var pids = [Int32](repeating: 0, count: 8192)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        guard count > 0 else { return [:] }

        var counters: [Int32: (written: UInt64, name: String)] = [:]
        for pid in pids.prefix(Int(count)) where pid > 0 {
            var usage = rusage_info_v4()
            let status = withUnsafeMutablePointer(to: &usage) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
                }
            }
            guard status == 0 else { continue } // another user's process
            var path = [CChar](repeating: 0, count: 4096)
            guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { continue }
            counters[pid] = (usage.ri_diskio_byteswritten,
                             DiskWriterTracker.displayName(executablePath: String(cString: path)))
        }
        return counters
    }

    // MARK: - Persistence

    private func save() {
        unsaved = 0
        guard let data = try? JSONEncoder().encode(history) else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: storeURL, options: .atomic)
    }

    static func load(from url: URL) -> [DiskSample] {
        guard let data = try? Data(contentsOf: url),
              let samples = try? JSONDecoder().decode([DiskSample].self, from: data) else { return [] }
        let cutoff = Date().timeIntervalSince1970 - retention
        return samples.filter { $0.time >= cutoff }
    }
}
