import SwiftUI
import AppKit
import SystemMonitor
import OpenMenuCore

/// The lower part of the Disk tab: scanning, the cleanup list, and the result of the
/// last clean. The clean button stays pinned below the scrolling list.
struct DiskTabView: View {
    @ObservedObject var cleaner: DiskCleaner
    @ObservedObject var analyzer: DiskAnalyzer
    @ObservedObject var watch: DiskWatch
    @Binding var confirming: Bool

    private enum Metric {
        static let cardRadius: CGFloat = 16
        static let hPad: CGFloat = 14
    }

    var body: some View {
        VStack(spacing: 8) {
            ScrollView {
                VStack(spacing: 8) {
                    if let alert = watch.alert {
                        alertCard(alert)
                            .background(GlassCard(cornerRadius: Metric.cardRadius))
                    }
                    if watch.isRunning {
                        FreeSpaceChart(samples: watch.samples)
                            .padding(.horizontal, Metric.hPad)
                            .padding(.vertical, 11)
                            .background(GlassCard(cornerRadius: Metric.cardRadius))
                    }
                    if let report = cleaner.lastReport {
                        reportCard(report)
                            .background(GlassCard(cornerRadius: Metric.cardRadius))
                    }
                    scanCard
                        .background(GlassCard(cornerRadius: Metric.cardRadius))
                    cleanupCard
                        .background(GlassCard(cornerRadius: Metric.cardRadius))
                    largestItemsCard
                        .background(GlassCard(cornerRadius: Metric.cardRadius))
                }
            }
            .scrollIndicators(.never)
            .frame(maxHeight: .infinity)

            actionArea
                .background(GlassCard(cornerRadius: Metric.cardRadius))
        }
    }

    // MARK: Alert

    private func alertCard(_ alert: DiskAlert) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14))
                .foregroundStyle(LiquidGlass.critical)
            VStack(alignment: .leading, spacing: 3) {
                Text(alert.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Text(alert.message)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.7))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Metric.hPad)
        .padding(.vertical, 11)
    }

    // MARK: Report

    private func reportCard(_ report: CleanReport) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(reportTitle(report))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer(minLength: 8)
                Button(action: { cleaner.dismissReport() }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.55))
                }
                .buttonStyle(.plain)
            }
            ForEach(reportLines(report), id: \.self) { line in
                Text(line)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Metric.hPad)
        .padding(.vertical, 11)
    }

    private func reportTitle(_ report: CleanReport) -> String {
        if report.abortedReason != nil { return "Nothing was removed" }
        return report.freedBytes > 0
            ? "Freed \(MonitorFormat.memoryBytes(UInt64(report.freedBytes)))"
            : "No space freed yet"
    }

    private func reportLines(_ report: CleanReport) -> [String] {
        if let reason = report.abortedReason { return [reason] }
        var lines: [String] = []
        if report.movedToTrashBytes > 0 {
            lines.append("\(MonitorFormat.memoryBytes(UInt64(report.movedToTrashBytes))) is in the Trash and frees up when you empty it.")
        }
        lines += report.skippedInUse.map { "\($0.category): \(itemCount($0.count)) in use, left alone." }
        lines += report.failed.map { "\($0.category): \(itemCount($0.count)) couldn't be removed." }
        return lines
    }

    private func itemCount(_ count: Int) -> String {
        count == 1 ? "1 item" : "\(count) items"
    }

    // MARK: Scan

    private var scanCard: some View {
        HStack(spacing: 9) {
            if cleaner.isScanning {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.8)
                Text("Scanning…")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.6))
            } else {
                Text(lastScanText)
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.6))
            }
            Spacer(minLength: 8)
            Button(action: { cleaner.scan() }) {
                Text(cleaner.lastScan == nil ? "Scan" : "Rescan")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(LiquidGlass.accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(LiquidGlass.accent.opacity(0.16)))
            }
            .buttonStyle(.plain)
            .disabled(cleaner.isScanning || cleaner.isCleaning)
        }
        .padding(.horizontal, Metric.hPad)
        .padding(.vertical, 11)
    }

    private var lastScanText: String {
        guard let date = cleaner.lastScan else { return "Last scan: never" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return "Last scan: " + formatter.localizedString(for: date, relativeTo: Date())
    }

    // MARK: Categories

    private var cleanupCard: some View {
        VStack(spacing: 0) {
            ForEach(CleanupRisk.allCases) { risk in
                let rows = cleaner.categories.filter { $0.risk == risk }
                if !rows.isEmpty {
                    Text(risk.title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.45))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Metric.hPad)
                        .padding(.top, 8)
                        .padding(.bottom, 2)
                    ForEach(rows) { category in
                        categoryRow(category)
                    }
                }
            }
        }
        .padding(.vertical, 6)
    }

    private func categoryRow(_ category: CleanupCategory) -> some View {
        HStack(spacing: 12) {
            Image(systemName: category.systemImage)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.8))
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill(.white.opacity(0.08)))
            VStack(alignment: .leading, spacing: 1) {
                Text(category.name)
                    .font(.system(size: 13))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(categoryDetail(category))
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(sizeText(category.sizeBytes))
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.85))
                .monospacedDigit()
            Image(systemName: category.selected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 16))
                .foregroundStyle(category.selected ? LiquidGlass.accent : Color.white.opacity(0.3))
        }
        .padding(.horizontal, Metric.hPad)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .onTapGesture {
            cleaner.toggle(category.id)
            confirming = false
        }
        .help(category.roots.map(\.path).joined(separator: "\n"))
    }

    private func categoryDetail(_ category: CleanupCategory) -> String {
        if cleaner.isScanning { return "Scanning…" }
        if category.accessDenied { return "Needs Full Disk Access" }
        if let detail = category.detail { return detail }
        return category.isAlwaysPermanent
            ? "\(category.fileCount) items, can't be undone"
            : "\(category.fileCount) items"
    }

    // MARK: Largest items

    private var largestItemsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("What's on This Disk")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white)
                    Text(analyzer.isAnalyzing ? "Looking through your files…" : "macOS may ask for folder access.")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.45))
                }
                Spacer(minLength: 8)
                if analyzer.isAnalyzing {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.8)
                } else {
                    Button(action: { analyzer.analyze() }) {
                        Text(analyzer.lastAnalysis == nil ? "Find" : "Refresh")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(LiquidGlass.accent)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(LiquidGlass.accent.opacity(0.16)))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, Metric.hPad)
            .padding(.vertical, 11)

            if let breakdown = analyzer.breakdown {
                breakdownView(breakdown)
            }

            if !analyzer.largestItems.isEmpty {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Largest Items")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.45))
                    Text("Yours to review. OpenMenu never removes these.")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.4))
                }
                .padding(.horizontal, Metric.hPad)
                .padding(.top, 10)
                .padding(.bottom, 2)
            }
            ForEach(analyzer.largestItems) { item in
                largeItemRow(item)
            }
        }
    }

    private func breakdownView(_ breakdown: StorageBreakdown) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            breakdownBar(breakdown)
                .padding(.bottom, 2)
            ForEach(Array(breakdown.buckets.enumerated()), id: \.element.id) { index, bucket in
                breakdownRow(bucket.name, bytes: bucket.bytes, color: bucketColor(index))
            }
            breakdownRow("Can't Be Seen", bytes: breakdown.unexplainedBytes, color: LiquidGlass.warning)
            breakdownRow("Free", bytes: breakdown.freeBytes, color: .white.opacity(0.14))
            Text(breakdownNote(breakdown))
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.45))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
        .padding(.horizontal, Metric.hPad)
        .padding(.bottom, 8)
    }

    private func breakdownBar(_ breakdown: StorageBreakdown) -> some View {
        let parts = breakdown.buckets.enumerated().map { (Double($1.bytes), bucketColor($0)) }
            + [(Double(breakdown.unexplainedBytes), LiquidGlass.warning)]
        let total = max(Double(breakdown.capacityBytes), 1)
        return GeometryReader { geometry in
            HStack(spacing: 1) {
                ForEach(parts.indices, id: \.self) { index in
                    Rectangle()
                        .fill(parts[index].1)
                        .frame(width: geometry.size.width * parts[index].0 / total)
                }
                Spacer(minLength: 0)
            }
        }
        .frame(height: 8)
        .background(Color.white.opacity(0.14))
        .clipShape(Capsule())
    }

    private func breakdownRow(_ name: String, bytes: Int64, color: Color) -> some View {
        HStack(spacing: 7) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(name)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.8))
            Spacer(minLength: 8)
            Text(sizeText(bytes))
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.8))
                .monospacedDigit()
        }
    }

    private func bucketColor(_ index: Int) -> Color {
        LiquidGlass.accent.opacity(1 - Double(index) * 0.17)
    }

    private func breakdownNote(_ breakdown: StorageBreakdown) -> String {
        var note = "Can't Be Seen is space in use that OpenMenu can't read: other apps' private data, root-only files and snapshots. macOS shows it as part of System Data."
        if breakdown.purgeableBytes > 0 {
            note += " macOS can reclaim \(sizeText(breakdown.purgeableBytes)) on demand."
        }
        if breakdown.localSnapshots > 0 {
            note += breakdown.localSnapshots == 1 ? " There is 1 local snapshot." : " There are \(breakdown.localSnapshots) local snapshots."
        }
        return note
    }

    private func largeItemRow(_ item: LargeItem) -> some View {
        Button(action: { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.url.lastPathComponent)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(1)
                    Text(displayFolder(of: item.url))
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.4))
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                Spacer(minLength: 8)
                Text(sizeText(item.bytes))
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.8))
                    .monospacedDigit()
                Image(systemName: "arrow.up.forward.square")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.4))
            }
            .padding(.horizontal, Metric.hPad)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show in Finder")
    }

    private func displayFolder(of url: URL) -> String {
        (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
    }

    // MARK: Clean action

    @ViewBuilder private var actionArea: some View {
        if let progress = cleaner.progress {
            cleaningProgress(progress)
        } else if confirming {
            confirmation
        } else {
            Button(action: { confirming = true }) {
                Text(cleanButtonLabel)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(Capsule().fill(cleanEnabled ? LiquidGlass.accent : Color.white.opacity(0.12)))
            }
            .buttonStyle(.plain)
            .disabled(!cleanEnabled)
            .padding(.horizontal, Metric.hPad)
            .padding(.vertical, 8)
        }
    }

    private func cleaningProgress(_ progress: CleanProgress) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Cleaning \(progress.name)…")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.7))
                .lineLimit(1)
            ProgressView(value: Double(progress.completed), total: Double(max(progress.total, 1)))
                .tint(LiquidGlass.accent)
        }
        .padding(.horizontal, Metric.hPad)
        .padding(.vertical, 12)
    }

    /// Inline confirm - kept inside the panel so it doesn't steal key focus (a
    /// popover/sheet would, and the panel auto-closes on focus loss).
    private var confirmation: some View {
        let plan = cleaner.plan
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(confirmationLines(plan), id: \.self) { line in
                Text(line)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.65))
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 6) {
                confirmButton("Cancel", fill: Color.white.opacity(0.12)) { confirming = false }
                if plan.modeMatters {
                    confirmButton("Trash", fill: LiquidGlass.accent) { clean(.moveToTrash) }
                    confirmButton("Delete Now", fill: LiquidGlass.critical) { clean(.deleteNow) }
                } else {
                    confirmButton("Continue", fill: LiquidGlass.critical) { clean(.moveToTrash) }
                }
            }
        }
        .padding(.horizontal, Metric.hPad)
        .padding(.vertical, 10)
    }

    private func confirmationLines(_ plan: CleanPlan) -> [String] {
        var lines: [String] = []
        if plan.modeMatters {
            let size = MonitorFormat.memoryBytes(UInt64(plan.modeDependentBytes))
            lines.append("Delete Now frees about \(size) right away. Trash can be undone, but frees nothing until you empty it.")
        }
        if !plan.alwaysTrashedNames.isEmpty {
            lines.append("Goes to the Trash either way: \(plan.alwaysTrashedNames.joined(separator: ", ")).")
        }
        if !plan.permanentNames.isEmpty {
            lines.append("Can't be undone: \(plan.permanentNames.joined(separator: ", ")).")
        }
        return lines
    }

    private func confirmButton(_ title: String, fill: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(Capsule().fill(fill))
        }
        .buttonStyle(.plain)
    }

    private func clean(_ mode: CleanMode) {
        confirming = false
        cleaner.cleanSelected(mode: mode)
    }

    private var cleanEnabled: Bool { !cleaner.isScanning && cleaner.totalSelectedBytes > 0 }

    private var cleanButtonLabel: String {
        if cleaner.isScanning { return "Calculating…" }
        let total = cleaner.totalSelectedBytes
        return total > 0 ? "Clean Up \(sizeText(total))" : "Nothing to clean"
    }

    private func sizeText(_ bytes: Int64) -> String {
        bytes <= 0 ? "-" : MonitorFormat.memoryBytes(UInt64(bytes))
    }
}

// MARK: - Free space history

/// Free space over the last day, so a sudden drain is visible at a glance. The line
/// breaks where there are no samples, which usually means the Mac was asleep.
private struct FreeSpaceChart: View {
    let samples: [DiskSample]

    private static let span: TimeInterval = 24 * 60 * 60
    private static let breakAfter: TimeInterval = 5 * 60
    private static let maxPoints = 300

    var body: some View {
        let now = Date().timeIntervalSince1970
        let visible = thinned(samples.filter { $0.time >= now - Self.span })
        let peak = max(visible.map(\.free).max() ?? 0, 1)

        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Free Space, Last 24 Hours")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.75))
                Spacer(minLength: 8)
                Text(MonitorFormat.axisBytes(Double(peak)))
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.45))
                    .monospacedDigit()
            }
            if visible.count < 2 {
                Text("Collecting data. Check back in a few minutes.")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.45))
                    .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
            } else {
                Canvas { context, size in
                    draw(visible, peak: peak, now: now, in: &context, size: size)
                }
                .frame(height: 54)
            }
        }
    }

    private func thinned(_ samples: [DiskSample]) -> [DiskSample] {
        let step = max(1, samples.count / Self.maxPoints)
        return stride(from: 0, to: samples.count, by: step).map { samples[$0] }
    }

    private func draw(_ samples: [DiskSample], peak: Int64, now: TimeInterval,
                      in context: inout GraphicsContext, size: CGSize) {
        var baseline = Path()
        baseline.move(to: CGPoint(x: 0, y: size.height - 0.5))
        baseline.addLine(to: CGPoint(x: size.width, y: size.height - 0.5))
        context.stroke(baseline, with: .color(.white.opacity(0.12)), lineWidth: 1)

        var line = Path()
        var previous: DiskSample?
        for sample in samples {
            let x = size.width * (1 - (now - sample.time) / Self.span)
            let y = (size.height - 2) * (1 - Double(sample.free) / Double(peak)) + 1
            let point = CGPoint(x: x, y: y)
            // Thinning can stretch the spacing, so allow for it before calling a gap.
            if let previous, sample.time - previous.time <= Self.breakAfter * 3 {
                line.addLine(to: point)
            } else {
                line.move(to: point)
            }
            previous = sample
        }
        context.stroke(line, with: .color(LiquidGlass.accent),
                       style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
    }
}
