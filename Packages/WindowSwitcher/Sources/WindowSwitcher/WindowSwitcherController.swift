import AppKit
import SwiftUI
import OpenMenuCore
import os

/// Orchestrates the window switcher: owns the hotkey tap and the floating panel,
/// runs the press/cycle/release state machine, and activates the chosen window.
///
/// The tap runs on its own thread and only decides what to do with each key (see
/// `SwitcherKeyHandler`); the resulting actions hop to the main queue in order, so
/// all published state still changes on the main thread. Listing and activating
/// windows talks to other apps and can block, so it never runs on the main thread.
public final class WindowSwitcherController: ObservableObject {

    /// The modifier held with Tab to invoke the switcher.
    public enum HotKeyModifier: String, CaseIterable {
        case command, option, off

        /// The flag that must be held with Tab; `nil` when the switcher is off.
        var flag: CGEventFlags? {
            switch self {
            case .command: return .maskCommand
            case .option:  return .maskAlternate
            case .off:     return nil
            }
        }
    }

    @Published public private(set) var windows: [WindowInfo] = []
    @Published public private(set) var selectedIndex: Int = 0
    @Published public private(set) var isActive: Bool = false

    /// Which modifier triggers the switcher (⌘ replaces the system switcher).
    public var hotKeyModifier: HotKeyModifier = .command {
        didSet {
            keyHandler.withLock { $0.modifier = hotKeyModifier.flag }
            if hotKeyModifier == .off && isActive { cancel() }
        }
    }
    /// Whether rows show the window title beneath the app name.
    @Published public var showsWindowTitles: Bool = true

    private let tap = HotKeyTap()
    private let keyHandler = OSAllocatedUnfairLock(initialState: SwitcherKeyHandler())
    private let enumerationQueue = DispatchQueue(label: "com.openmenu.switcher", qos: .userInteractive)
    /// Identifies the current session, so a slow listing can't touch a later one.
    private var session = 0
    private var isLoading = false
    /// Tab presses and the release that arrived while the list was still loading.
    private var pendingSteps = 0
    private var pendingCommit = false
    private var panel: SwitcherPanel?
    private var hosting: NSHostingController<SwitcherView>?
    private var accessibilityTimer: Timer?

    public init() {}

    /// Wires up the hotkey handler and tries to install the tap. Safe to call
    /// before Accessibility is granted - installation simply no-ops until then.
    /// Pass `promptForAccessibilityIfNeeded: false` when something else (the
    /// onboarding flow) owns the permission prompt; polling still runs.
    public func start(promptForAccessibilityIfNeeded: Bool = true) {
        // Bound how long one unresponsive app can hold up an Accessibility call.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.25)
        tap.onEvent = { [weak self] type, keyCode, flags in
            guard let self else { return false }
            let (action, swallow) = self.keyHandler.withLock {
                $0.handle(type: type, keyCode: keyCode, flags: flags)
            }
            if let action { DispatchQueue.main.async { self.perform(action) } }
            return swallow
        }
        tap.onReenabled = { [weak self] in
            guard let self else { return }
            let held = CGEventSource.flagsState(.combinedSessionState)
            let action = self.keyHandler.withLock { $0.tapReenabled(flags: held) }
            if let action { DispatchQueue.main.async { self.perform(action) } }
        }
        if !installTapIfPossible() {
            // Not trusted yet: prompt once, then poll so the shortcut activates
            // as soon as the user grants Accessibility - no relaunch required.
            if promptForAccessibilityIfNeeded {
                Permissions.ensureAccessibility(prompt: true)
            }
            let timer = Timer(timeInterval: 2, repeats: true) { [weak self] timer in
                guard let self else { timer.invalidate(); return }
                if self.installTapIfPossible() { timer.invalidate() }
            }
            RunLoop.main.add(timer, forMode: .common)
            accessibilityTimer = timer
        }
    }

    /// Installs the tap if Accessibility is granted. Returns whether it's active.
    @discardableResult
    public func installTapIfPossible() -> Bool {
        guard Permissions.isAccessibilityTrusted else { return false }
        return tap.install()
    }

    /// Whether the global shortcut is currently live.
    public var isHotKeyActive: Bool { tap.isInstalled }

    // MARK: - Event handling

    private func perform(_ action: SwitcherKeyHandler.Action) {
        switch action {
        case .advance(let delta):
            if !isActive { begin() }
            advance(by: delta)
        case .commit:
            commit()
        case .cancel:
            cancel()
        }
    }

    // MARK: - State machine

    private func begin() {
        session += 1
        let current = session
        windows = []
        selectedIndex = 0
        pendingSteps = 0
        pendingCommit = false
        isLoading = true
        isActive = true
        enumerationQueue.async { [weak self] in
            let result = WindowEnumerator.currentWindows()
            DispatchQueue.main.async { self?.finishLoading(result, session: current) }
        }
    }

    private func finishLoading(_ result: [WindowInfo], session finished: Int) {
        guard finished == session, isActive else { return }
        isLoading = false
        windows = result
        let steps = pendingSteps
        pendingSteps = 0
        advance(by: steps)
        if pendingCommit {
            // A quick tap-and-release: switch without ever flashing the panel.
            commit()
        } else {
            showPanel()
        }
    }

    private func advance(by delta: Int) {
        if isLoading {
            pendingSteps += delta
            return
        }
        guard !windows.isEmpty else { return }
        let count = windows.count
        selectedIndex = ((selectedIndex + delta) % count + count) % count
    }

    func choose(_ window: WindowInfo) {
        guard isActive, let index = windows.firstIndex(where: { $0.id == window.id }) else { return }
        keyHandler.withLock { $0.endSession() }
        selectedIndex = index
        commit()
    }

    private func commit() {
        guard isActive else { return }
        if isLoading {
            pendingCommit = true
            return
        }
        defer {
            hidePanel()
            isActive = false
        }
        guard windows.indices.contains(selectedIndex) else { return }
        let window = windows[selectedIndex]
        enumerationQueue.async { WindowActivator.activate(window) }
    }

    private func cancel() {
        session += 1
        isLoading = false
        hidePanel()
        isActive = false
    }

    // MARK: - Panel

    private func showPanel() {
        let panel = panel ?? makePanel()
        self.panel = panel

        let size = SwitcherLayout.panelSize(windowCount: windows.count)
        panel.setContentSize(size)

        let screen = screenWithMouse()
        let frame = screen.frame
        let origin = CGPoint(
            x: frame.midX - size.width / 2,
            y: frame.midY - size.height / 2
        )
        panel.setFrameOrigin(origin)
        panel.orderFrontRegardless()
    }

    private func hidePanel() {
        panel?.orderOut(nil)
    }

    private func screenWithMouse() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) }
            ?? NSScreen.main
            ?? NSScreen.screens[0]
    }

    private func makePanel() -> SwitcherPanel {
        let panel = SwitcherPanel()
        let hosting = NSHostingController(rootView: SwitcherView(model: self))
        hosting.sizingOptions = []
        panel.contentViewController = hosting
        self.hosting = hosting
        return panel
    }
}
