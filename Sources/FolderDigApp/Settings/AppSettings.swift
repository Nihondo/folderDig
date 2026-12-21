// MARK: - AppSettings.swift
// UserDefaults keys, defaults and the ScanOptions derived from them.
// The settings UI binds to these keys with @AppStorage; the agent reads them on every request.

import Foundation

enum AppSettings {
    enum Key {
        static let popupMaxItemsPerFolder = "popupMaxItemsPerFolder"
        static let showsHiddenFiles = "showsHiddenFiles"
        static let foldersFirst = "foldersFirst"
        static let showsIcons = "showsIcons"
        static let modifierClickEnabled = "modifierClickEnabled"
        static let modifierClickKeys = "modifierClickKeys"
        /// Single-key setting of earlier versions; migrated by `migrateLegacyModifierSetting(in:)`.
        static let legacyModifierClickTrigger = "modifierClickTrigger"
    }

    enum Default {
        static let popupMaxItemsPerFolder = 500
        static let showsHiddenFiles = false
        static let foldersFirst = true
        static let showsIcons = true
        static let modifierClickEnabled = true
        static let modifierClickKeys = ModifierClickKeys.command
    }

    enum Range {
        static let popupMaxItemsPerFolder = 50...5000
    }

    static func registerDefaults(in defaults: UserDefaults = .standard) {
        defaults.register(defaults: [
            Key.popupMaxItemsPerFolder: Default.popupMaxItemsPerFolder,
            Key.showsHiddenFiles: Default.showsHiddenFiles,
            Key.foldersFirst: Default.foldersFirst,
            Key.showsIcons: Default.showsIcons,
            Key.modifierClickEnabled: Default.modifierClickEnabled,
            Key.modifierClickKeys: Default.modifierClickKeys.rawValue,
        ])
        migrateLegacyModifierSetting(in: defaults)
    }

    /// Replaces the single-key `modifierClickTrigger` of earlier versions with the enabled flag and key set.
    static func migrateLegacyModifierSetting(in defaults: UserDefaults = .standard) {
        guard let legacy = defaults.string(forKey: Key.legacyModifierClickTrigger) else { return }
        let migrated = ModifierClickKeys.migrated(fromLegacyTrigger: legacy)
        defaults.set(migrated.isEnabled, forKey: Key.modifierClickEnabled)
        defaults.set(migrated.keys.rawValue, forKey: Key.modifierClickKeys)
        defaults.removeObject(forKey: Key.legacyModifierClickTrigger)
    }

    /// Options for one level of the lazily loaded popup menu.
    static func popupScanOptions(from defaults: UserDefaults = .standard) -> ScanOptions {
        ScanOptions(
            showsHiddenFiles: defaults.bool(forKey: Key.showsHiddenFiles),
            foldersFirst: defaults.bool(forKey: Key.foldersFirst)
        )
    }

    static func popupMaxItemsPerFolder(from defaults: UserDefaults = .standard) -> Int {
        defaults.integer(forKey: Key.popupMaxItemsPerFolder).clamped(to: Range.popupMaxItemsPerFolder)
    }

    static func showsIcons(from defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: Key.showsIcons)
    }

    /// The keys for modifier-click, or `nil` when the feature is off or no key is chosen.
    static func modifierClickKeys(from defaults: UserDefaults = .standard) -> ModifierClickKeys? {
        guard defaults.bool(forKey: Key.modifierClickEnabled) else { return nil }
        let keys = ModifierClickKeys(rawValue: defaults.integer(forKey: Key.modifierClickKeys))
        return keys.isEmpty ? nil : keys
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
