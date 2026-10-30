import KeyboardShortcuts

/// A window command with a global, user-recordable shortcut.
public enum WindowAction: String, CaseIterable {
    case leftHalf, rightHalf, topHalf, bottomHalf
    case topLeft, topRight, bottomLeft, bottomRight
    case leftThird, centerThird, rightThird
    case maximize, restore

    public var title: String {
        switch self {
        case .leftHalf:    return "Left Half"
        case .rightHalf:   return "Right Half"
        case .topHalf:     return "Top Half"
        case .bottomHalf:  return "Bottom Half"
        case .topLeft:     return "Top Left"
        case .topRight:    return "Top Right"
        case .bottomLeft:  return "Bottom Left"
        case .bottomRight: return "Bottom Right"
        case .leftThird:   return "Left Third"
        case .centerThird: return "Center Third"
        case .rightThird:  return "Right Third"
        case .maximize:    return "Maximize"
        case .restore:     return "Restore"
        }
    }

    /// The tile to move to; `nil` for `restore`, which has no tile.
    var zone: SnapZone? {
        switch self {
        case .leftHalf:    return .left
        case .rightHalf:   return .right
        case .topHalf:     return .top
        case .bottomHalf:  return .bottom
        case .topLeft:     return .topLeft
        case .topRight:    return .topRight
        case .bottomLeft:  return .bottomLeft
        case .bottomRight: return .bottomRight
        case .leftThird:   return .leftThird
        case .centerThird: return .centerThird
        case .rightThird:  return .rightThird
        case .maximize:    return .maximize
        case .restore:     return nil
        }
    }

    public var shortcutName: KeyboardShortcuts.Name {
        KeyboardShortcuts.Name("window_" + rawValue, initial: defaultShortcut)
    }

    private var defaultShortcut: KeyboardShortcuts.Shortcut {
        let key: KeyboardShortcuts.Key
        switch self {
        case .leftHalf:    key = .leftArrow
        case .rightHalf:   key = .rightArrow
        case .topHalf:     key = .upArrow
        case .bottomHalf:  key = .downArrow
        case .topLeft:     key = .u
        case .topRight:    key = .i
        case .bottomLeft:  key = .j
        case .bottomRight: key = .k
        case .leftThird:   key = .d
        case .centerThird: key = .f
        case .rightThird:  key = .g
        case .maximize:    key = .return
        case .restore:     key = .delete
        }
        return KeyboardShortcuts.Shortcut(key, modifiers: [.control, .option])
    }
}
