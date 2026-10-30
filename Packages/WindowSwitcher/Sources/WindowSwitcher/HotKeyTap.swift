import CoreGraphics
import Foundation

/// A session-level `CGEvent` tap that lets OpenMenu intercept the switcher
/// shortcut (e.g. ⌘-Tab) system-wide and decide whether to swallow each event.
///
/// Requires Accessibility permission; `install()` returns `false` if the tap
/// can't be created (the usual cause being a missing grant).
///
/// Every key press on the system waits for this tap's callback, so it runs on its
/// own thread: a busy main thread must never be able to delay the user's typing.
/// `onEvent` and `onReenabled` are therefore called off the main thread.
public final class HotKeyTap {

    /// Returns `true` to swallow the event (stop it reaching other apps).
    public var onEvent: ((CGEventType, Int64, CGEventFlags) -> Bool)?
    /// Called after the system disabled the tap and it was re-enabled. Events may
    /// have been missed in between.
    public var onReenabled: (() -> Void)?

    private var eventTap: CFMachPort?
    private var runLoop: CFRunLoop?

    public init() {}

    @discardableResult
    public func install() -> Bool {
        guard eventTap == nil else { return true }

        let mask = (1 << CGEventType.keyDown.rawValue)
                 | (1 << CGEventType.keyUp.rawValue)
                 | (1 << CGEventType.flagsChanged.rawValue)

        let refcon = Unmanaged.passUnretained(self).toOpaque()

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let tap = Unmanaged<HotKeyTap>.fromOpaque(refcon).takeUnretainedValue()
                return tap.handle(type: type, event: event)
            },
            userInfo: refcon
        ) else {
            return false
        }

        self.eventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [weak self] in
            self?.runLoop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "OpenMenu.HotKeyTap"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        return true
    }

    public func uninstall() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let runLoop { CFRunLoopStop(runLoop) }
        eventTap = nil
        runLoop = nil
    }

    public var isInstalled: Bool { eventTap != nil }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // The system disables a tap that takes too long; re-enable and pass through.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
            onReenabled?()
            return Unmanaged.passUnretained(event)
        }

        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let swallow = onEvent?(type, keyCode, event.flags) ?? false
        return swallow ? nil : Unmanaged.passUnretained(event)
    }
}
