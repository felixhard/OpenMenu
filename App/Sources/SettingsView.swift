import SwiftUI
import WindowManager
import WindowSwitcher
import Clipboard
import OpenMenuCore
import KeyboardShortcuts

/// The Settings window: native grouped-form tabs (the glass aesthetic stays
/// exclusive to the menu bar panel and switcher).
struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        TabView {
            GeneralSettingsView()
                .tabItem { Label("General", systemImage: "gear") }
            WindowManagerSettingsView()
                .tabItem { Label("Window Manager", systemImage: "rectangle.split.2x2") }
            SwitcherSettingsView()
                .tabItem { Label("Switcher", systemImage: "square.on.square") }
            ClipboardSettingsView()
                .tabItem { Label("Clipboard", systemImage: "doc.on.clipboard") }
        }
        .frame(width: 520, height: 460)
    }
}

// MARK: - General

private struct GeneralSettingsView: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Toggle("Launch at login", isOn: $settings.launchAtLogin)
            }
            Section {
                Toggle("Warn when disk space runs low or falls quickly", isOn: $settings.diskWarnings)
            } footer: {
                Text("Checks free space once a minute and names the likely cause if it can. Root processes can't be seen, so some alerts can only say it's probably a system process.")
            }
            Section {
                LabeledContent("Version", value: Bundle.main.shortVersion)
                Text("OpenMenu, an open-source menu bar utility.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Window Manager

private struct WindowManagerSettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var nativeTilingOptions = WindowManagerController.enabledNativeTilingOptions

    var body: some View {
        Form {
            Section {
                Toggle("Enable window snapping and shortcuts", isOn: $settings.windowManager)
                if settings.windowManager && !nativeTilingOptions.isEmpty {
                    LabeledContent {
                        Button("Open Settings", action: openDesktopSettings)
                    } label: {
                        Label("macOS tiling is also on", systemImage: "exclamationmark.triangle.fill")
                        Text("Both react to the same drag. Under Windows in Desktop & Dock, turn off \(nativeTilingOptionList).")
                    }
                }
            }
            Section {
                paddingSlider("Padding between tiles", value: $settings.tileInnerGap)
                TilePreview(innerGap: settings.tileInnerGap)
            }
            Section("Shortcuts") {
                ForEach(WindowAction.allCases, id: \.self) { action in
                    KeyboardShortcuts.Recorder(action.title, name: action.shortcutName)
                }
            }
            Section {
                DisclosureGroup("Advanced") {
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent("Snap trigger area") {
                            Slider(value: $settings.snapTriggerScale, in: 0.5...2) {
                                EmptyView()
                            } minimumValueLabel: {
                                Text("Small")
                            } maximumValueLabel: {
                                Text("Large")
                            }
                            .controlSize(.small)
                            .frame(width: 240)
                        }
                        Text("How close to a corner or edge you must drag before a tile is offered.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
        // Follow changes made in System Settings while this window is open. Nothing
        // announces them, so check every couple of seconds.
        .task {
            while !Task.isCancelled {
                nativeTilingOptions = WindowManagerController.enabledNativeTilingOptions
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private var nativeTilingOptionList: String {
        nativeTilingOptions.map { "\"\($0)\"" }.joined(separator: " and ")
    }

    private func openDesktopSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension") else { return }
        NSWorkspace.shared.open(url)
    }

    private func paddingSlider(_ title: String, value: Binding<Double>) -> some View {
        LabeledContent(title) {
            HStack(spacing: 10) {
                Slider(value: value, in: 0...30, step: 1)
                    .controlSize(.small)
                    .frame(width: 200)
                Text("\(Int(value.wrappedValue)) pt")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 36, alignment: .trailing)
            }
        }
    }
}

/// Miniature 2×2 screen mock that redraws as the padding slider moves. Uses the
/// exact `SnapGeometry.applyGap` math (scaled down) so the preview is truthful.
private struct TilePreview: View {
    let innerGap: Double

    private static let quadrants = [
        CGRect(x: 0, y: 0, width: 0.5, height: 0.5),
        CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5),
        CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5),
        CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5),
    ]

    var body: some View {
        HStack {
            Spacer()
            screen
            Spacer()
        }
        .padding(.vertical, 4)
    }

    private var screen: some View {
        // Preview at ~1/6.3 of a 14" MacBook Pro screen (1512×982 pt).
        let size = CGSize(width: 240, height: 156)
        let scale = size.width / 1512
        let container = CGRect(origin: .zero, size: size)

        return ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .underPageBackgroundColor))
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.15), lineWidth: 1)

            ForEach(Array(Self.quadrants.enumerated()), id: \.offset) { _, unit in
                let base = CGRect(x: unit.minX * size.width, y: unit.minY * size.height,
                                  width: unit.width * size.width, height: unit.height * size.height)
                let frame = SnapGeometry.applyGap(to: base, in: container,
                                                  edge: 0,
                                                  inner: innerGap * scale)
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(Color.accentColor.opacity(0.35))
                    .overlay(
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(0.8), lineWidth: 1)
                    )
                    .frame(width: frame.width, height: frame.height)
                    .position(x: frame.midX, y: frame.midY)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .frame(width: size.width, height: size.height)
        .animation(.easeOut(duration: 0.12), value: innerGap)
    }
}

// MARK: - Switcher

private struct SwitcherSettingsView: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Picker("Shortcut", selection: $settings.switcherModifier) {
                    Text("⌘ Tab").tag(WindowSwitcherController.HotKeyModifier.command)
                    Text("⌥ Tab").tag(WindowSwitcherController.HotKeyModifier.option)
                    Text("Off").tag(WindowSwitcherController.HotKeyModifier.off)
                }
                .pickerStyle(.segmented)
                Text(shortcutCaption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("Show window titles", isOn: $settings.switcherShowsTitles)
            }
            .disabled(settings.switcherModifier == .off)
        }
        .formStyle(.grouped)
    }

    private var shortcutCaption: String {
        switch settings.switcherModifier {
        case .command:
            return "⌘ Tab replaces the system app switcher. Hold ⌘ and tap Tab to cycle "
                 + "(⇧ goes backwards); release ⌘ to switch, Esc to cancel."
        case .option:
            return "⌥ Tab leaves the system ⌘ Tab switcher untouched. Hold ⌥ and tap Tab "
                 + "to cycle (⇧ goes backwards); release ⌥ to switch, Esc to cancel."
        case .off:
            return "The window switcher is off, and macOS handles ⌘ Tab as usual."
        }
    }
}

// MARK: - Clipboard

private struct ClipboardSettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject private var store = ClipboardController.shared.store
    @State private var showingClearConfirmation = false

    var body: some View {
        Form {
            if store.isAccessDenied {
                Section {
                    LabeledContent {
                        Button("Open Privacy & Security", action: Permissions.openPrivacySettings)
                    } label: {
                        Label("macOS is blocking clipboard access", systemImage: "exclamationmark.triangle.fill")
                        Text("Nothing new is being saved until you allow OpenMenu to read the clipboard.")
                    }
                }
            }
            Section {
                Picker("History size", selection: $settings.clipboardMaxItems) {
                    ForEach([50, 200, 500, 1000], id: \.self) { count in
                        Text("\(count) items").tag(count)
                    }
                }
                Picker("Keep items for", selection: $settings.clipboardRetentionHours) {
                    Text("1 hour").tag(1.0)
                    Text("12 hours").tag(12.0)
                    Text("24 hours").tag(24.0)
                    Text("7 days").tag(24.0 * 7)
                    Text("Forever").tag(0.0)
                }
            }
            excludedAppsSection
            Section {
                KeyboardShortcuts.Recorder("Shortcut", name: .clipboardHistory)
                Button("Clear History…", role: .destructive) {
                    showingClearConfirmation = true
                }
                .confirmationDialog("Clear all clipboard history?",
                                    isPresented: $showingClearConfirmation) {
                    Button("Clear History", role: .destructive) {
                        ClipboardController.shared.store.clear()
                    }
                } message: {
                    Text("This removes every stored item, including images. It can't be undone.")
                }
            }
        }
        .formStyle(.grouped)
    }

    private var excludedAppsSection: some View {
        Section {
            ForEach(settings.clipboardExcludedApps, id: \.self) { bundleID in
                HStack {
                    Text(Self.displayName(for: bundleID))
                    Spacer()
                    Button("Remove", systemImage: "minus.circle") {
                        settings.clipboardExcludedApps.removeAll { $0 == bundleID }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                }
            }
            Button("Add App…", action: addExcludedApp)
        } header: {
            Text("Never record copies from")
        } footer: {
            Text("Password managers that mark their copies as concealed are always skipped.")
        }
    }

    private func addExcludedApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url,
              let bundleID = Bundle(url: url)?.bundleIdentifier,
              !settings.clipboardExcludedApps.contains(bundleID) else { return }
        settings.clipboardExcludedApps.append(bundleID)
    }

    private static func displayName(for bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return bundleID
        }
        return FileManager.default.displayName(atPath: url.path)
    }
}

private extension Bundle {
    var shortVersion: String {
        (infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.0"
    }
}
