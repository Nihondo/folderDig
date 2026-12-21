// MARK: - ModifierClickKeys.swift

import CoreGraphics

/// Modifier keys that, held together during a right-click on a Finder folder, open the contents popup
/// instead of Finder's context menu. Stored in UserDefaults as `rawValue`.
struct ModifierClickKeys: OptionSet, Hashable, Sendable {
    let rawValue: Int

    static let control = ModifierClickKeys(rawValue: 1 << 0)
    static let option = ModifierClickKeys(rawValue: 1 << 1)
    static let shift = ModifierClickKeys(rawValue: 1 << 2)
    static let command = ModifierClickKeys(rawValue: 1 << 3)
    static let function = ModifierClickKeys(rawValue: 1 << 4)

    /// Single keys in Apple's display order (fn ⌃ ⌥ ⇧ ⌘).
    static let displayOrder: [ModifierClickKeys] = [.function, .control, .option, .shift, .command]

    /// Modifier flags considered when matching. Caps Lock, the numeric-pad flag and the like are ignored.
    private static let relevantFlags: CGEventFlags = [
        .maskSecondaryFn, .maskControl, .maskAlternate, .maskShift, .maskCommand,
    ]

    var cgFlags: CGEventFlags {
        var flags: CGEventFlags = []
        if contains(.control) { flags.insert(.maskControl) }
        if contains(.option) { flags.insert(.maskAlternate) }
        if contains(.shift) { flags.insert(.maskShift) }
        if contains(.command) { flags.insert(.maskCommand) }
        if contains(.function) { flags.insert(.maskSecondaryFn) }
        return flags
    }

    /// The modifier keys held in `flags`; empty for a click without modifiers.
    static func held(in flags: CGEventFlags) -> ModifierClickKeys {
        displayOrder.reduce(into: ModifierClickKeys()) { keys, key in
            if flags.contains(key.cgFlags) { keys.insert(key) }
        }
    }

    /// `true` when exactly these keys, and no other modifier, are held. An empty set never matches.
    func matches(_ flags: CGEventFlags) -> Bool {
        guard !isEmpty else { return false }
        return flags.intersection(Self.relevantFlags) == cgFlags
    }

    /// The keys as symbols in Apple's order, such as "⌃⌥⇧⌘" or "fn⌃".
    var displayString: String {
        Self.displayOrder.filter(contains).map(\.symbol).joined()
    }

    private var symbol: String {
        switch self {
        case .function: "fn"
        case .control: "⌃"
        case .option: "⌥"
        case .shift: "⇧"
        case .command: "⌘"
        default: ""
        }
    }

    /// Converts the single-key setting of earlier versions ("off", "command", "option", "shift").
    static func migrated(fromLegacyTrigger raw: String) -> (isEnabled: Bool, keys: ModifierClickKeys) {
        switch raw {
        case "off": (false, .command)
        case "option": (true, .option)
        case "shift": (true, .shift)
        default: (true, .command)
        }
    }
}
