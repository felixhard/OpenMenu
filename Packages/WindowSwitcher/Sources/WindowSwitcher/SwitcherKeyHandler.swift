import CoreGraphics

/// Decides what each key event means for the switcher. Runs on the event tap's
/// thread, so it only tracks its own small state and never touches the UI or other
/// apps: the caller performs the returned action elsewhere.
struct SwitcherKeyHandler {
    enum Action: Equatable {
        case advance(Int)
        case commit
        case cancel
    }

    // Carbon virtual key codes.
    private static let tabKey: Int64 = 48
    private static let escapeKey: Int64 = 53

    /// The flag held with Tab; `nil` turns the switcher off.
    var modifier: CGEventFlags? = .maskCommand
    private(set) var isActive = false

    mutating func endSession() {
        isActive = false
    }

    /// Returns the action to perform, and whether to swallow the event.
    mutating func handle(type: CGEventType, keyCode: Int64, flags: CGEventFlags) -> (action: Action?, swallow: Bool) {
        guard let modifier else {
            isActive = false
            return (nil, false)
        }
        let held = flags.contains(modifier)

        switch type {
        case .keyDown where keyCode == Self.tabKey && held:
            isActive = true
            // Swallow Tab so the system switcher never appears.
            return (.advance(flags.contains(.maskShift) ? -1 : 1), true)

        case .keyDown where keyCode == Self.escapeKey && isActive:
            isActive = false
            return (.cancel, true)

        // Key events double-check the modifier, in case its release was missed.
        case .flagsChanged where isActive && !held,
             .keyDown where isActive && !held:
            isActive = false
            return (.commit, false)

        default:
            return (nil, false)
        }
    }

    /// The system disabled the tap for a while, so a release may have been missed.
    /// If so, don't guess at the user's intent: close without switching.
    mutating func tapReenabled(flags: CGEventFlags) -> Action? {
        guard isActive, let modifier, !flags.contains(modifier) else { return nil }
        isActive = false
        return .cancel
    }
}
