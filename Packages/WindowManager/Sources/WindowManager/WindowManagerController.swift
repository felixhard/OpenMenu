import AppKit
import ApplicationServices
import KeyboardShortcuts

/// Tiling manager. While a window is dragged into a corner (quadrant), a side-middle
/// (half) or the top edge (maximize), it shows a preview overlay and snaps on release.
/// Global shortcuts (see `WindowAction`) tile the focused window directly.
///
/// Driven on/off by the "Window Manager" toggle. Needs Accessibility (to read and
/// move other apps' windows), which the app already requires.
public final class WindowManagerController {
    public static let shared = WindowManagerController()

    private let overlay = SnapOverlay()
    private var monitor: Any?
    private var enabled = false

    // Per-drag gesture state.
    private var captured = false           // grabbed the dragged window yet?
    private var confirmed = false          // confirmed the window is actually moving?
    private var draggedWindow: AXUIElement?
    private var initialPosition: CGPoint?
    private var activeTarget: SnapTarget?

    /// Each tiled window's frame from before it was tiled, for `WindowAction.restore`.
    private var restoreFrames: [(window: AXUIElement, frame: CGRect)] = []
    private static let maxRestoreFrames = 50

    private init() {
        // Only ever touched from the main thread (app launch and settings changes).
        MainActor.assumeIsolated {
            for action in WindowAction.allCases {
                KeyboardShortcuts.onKeyDown(for: action.shortcutName) { [weak self] in
                    self?.perform(action)
                }
            }
            KeyboardShortcuts.disable(WindowAction.allCases.map(\.shortcutName))
        }
    }

    /// The macOS tiling options that are on, named as in Desktop & Dock. They fight
    /// with ours because both react to the same drag. Both default to on, so a key
    /// that was never written counts as on.
    public static var enabledNativeTilingOptions: [String] {
        let domain = "com.apple.WindowManager" as CFString
        // Re-read from disk: the user changes these in System Settings while we run.
        CFPreferencesAppSynchronize(domain)
        let options = [
            ("EnableTilingByEdgeDrag", "Drag windows to screen edges to tile"),
            ("EnableTopTilingByEdgeDrag", "Drag windows to menu bar to fill screen"),
        ]
        return options.compactMap { key, name in
            ((CFPreferencesCopyAppValue(key as CFString, domain) as? Bool) ?? true) ? name : nil
        }
    }

    public func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        enabled = on
        on ? startMonitoring() : stopMonitoring()
        let names = WindowAction.allCases.map(\.shortcutName)
        MainActor.assumeIsolated {
            on ? KeyboardShortcuts.enable(names) : KeyboardShortcuts.disable(names)
        }
    }

    private func startMonitoring() {
        monitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        ) { [weak self] event in
            self?.handle(event)
        }
    }

    private func stopMonitoring() {
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        overlay.hide()
        resetGesture()
    }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:    resetGesture()
        case .leftMouseDragged: handleDrag()
        case .leftMouseUp:      handleUp()
        default:                break
        }
    }

    private func handleDrag() {
        if !captured {
            captureWindow()
            captured = true
        }
        guard let window = draggedWindow else { return }

        // Only engage once the window has actually moved - avoids snapping during
        // text selection or other in-window drags.
        if !confirmed, let initial = initialPosition, let now = AXWindow.position(of: window) {
            if hypot(now.x - initial.x, now.y - initial.y) > 6 { confirmed = true }
        }
        guard confirmed else { return }

        updateTarget()
    }

    private func captureWindow() {
        guard let app = NSWorkspace.shared.frontmostApplication,
              let window = AXWindow.focusedWindow(pid: app.processIdentifier) else { return }
        draggedWindow = window
        initialPosition = AXWindow.position(of: window)
    }

    private func updateTarget() {
        let mouse = NSEvent.mouseLocation
        guard let screen = screen(containing: mouse) else { return }
        let newTarget = SnapGeometry.target(at: mouse, in: screen.visibleFrame)

        guard newTarget != activeTarget else { return }
        activeTarget = newTarget

        if let newTarget {
            overlay.show(target: newTarget, visibleFrame: screen.visibleFrame)
        } else {
            overlay.hide()
        }
    }

    private func handleUp() {
        defer {
            overlay.hide()
            resetGesture()
        }
        guard confirmed,
              let target = activeTarget,
              let window = draggedWindow,
              let screen = screen(containing: NSEvent.mouseLocation) else { return }

        // Record where the drag started: by now the window has followed the cursor.
        if let initialPosition, let frame = AXWindow.frame(of: window) {
            rememberFrame(CGRect(origin: initialPosition, size: frame.size), of: window)
        }
        apply(target.zone, to: window, on: screen)
    }

    // MARK: - Shortcuts

    private func perform(_ action: WindowAction) {
        guard let app = NSWorkspace.shared.frontmostApplication,
              let window = AXWindow.focusedWindow(pid: app.processIdentifier),
              let frame = AXWindow.frame(of: window) else {
            NSSound.beep()
            return
        }
        guard let zone = action.zone else {
            restore(window)
            return
        }
        let center = AXWindow.axRect(fromCocoa: frame)
        let screen = screen(containing: CGPoint(x: center.midX, y: center.midY))
        guard let screen else { return }
        rememberFrame(frame, of: window)
        apply(zone, to: window, on: screen)
    }

    private func apply(_ zone: SnapZone, to window: AXUIElement, on screen: NSScreen) {
        let cocoa = zone.cocoaFrame(in: screen.visibleFrame)
        AXWindow.setFrame(window, axRect: AXWindow.axRect(fromCocoa: cocoa))
    }

    /// Keeps the first frame only, so tiling twice still restores the original.
    private func rememberFrame(_ frame: CGRect, of window: AXUIElement) {
        guard !restoreFrames.contains(where: { CFEqual($0.window, window) }) else { return }
        restoreFrames.append((window, frame))
        if restoreFrames.count > Self.maxRestoreFrames { restoreFrames.removeFirst() }
    }

    private func restore(_ window: AXUIElement) {
        guard let index = restoreFrames.firstIndex(where: { CFEqual($0.window, window) }) else {
            NSSound.beep()
            return
        }
        AXWindow.setFrame(window, axRect: restoreFrames.remove(at: index).frame)
    }

    private func resetGesture() {
        captured = false
        confirmed = false
        draggedWindow = nil
        initialPosition = nil
        activeTarget = nil
    }

    private func screen(containing point: CGPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
    }
}
