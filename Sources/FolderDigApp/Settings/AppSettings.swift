// MARK: - AppSettings.swift
// UserDefaults keys, defaults and the ScanOptions derived from them.
// The settings UI binds to these keys with @AppStorage; the agent reads them on every request.

import Foundation

enum AppSettings {
    enum Key {
        static let popupMaxItemsPerFolder = "popupMaxItemsPerFolder"
        static let showsHiddenFiles = "showsHiddenFiles"
        static let foldersFirst = "foldersFirst"
        static let sortOrder = "sortOrder"
        static let showsDates = "showsDates"
        static let showsIcons = "showsIcons"
        static let showsOpenFolderItem = "showsOpenFolderItem"
        static let showsParentFolderItem = "showsParentFolderItem"
        static let showsImagePreviews = "showsImagePreviews"
        static let modifierClickEnabled = "modifierClickEnabled"
        static let modifierClickKeys = "modifierClickKeys"
        static let longPressEnabled = "longPressEnabled"
        static let longPressDuration = "longPressDuration"
        /// Single-key setting of earlier versions; migrated by `migrateLegacyModifierSetting(in:)`.
        static let legacyModifierClickTrigger = "modifierClickTrigger"
    }

    enum Default {
        static let popupMaxItemsPerFolder = 500
        static let showsHiddenFiles = false
        static let foldersFirst = true
        static let sortOrder = ListingSortOrder.name
        static let showsDates = true
        static let showsIcons = true
        static let showsOpenFolderItem = true
        static let showsParentFolderItem = false
        static let showsImagePreviews = false
        static let modifierClickEnabled = true
        static let modifierClickKeys = ModifierClickKeys.command
        static let longPressEnabled = false
        static let longPressDuration: TimeInterval = 0.5
    }

    enum Range {
        static let popupMaxItemsPerFolder = 50...5000
        static let longPressDuration: ClosedRange<TimeInterval> = 0.3...1.5
    }

    static func registerDefaults(in defaults: UserDefaults = .standard) {
        defaults.register(defaults: [
            Key.popupMaxItemsPerFolder: Default.popupMaxItemsPerFolder,
            Key.showsHiddenFiles: Default.showsHiddenFiles,
            Key.foldersFirst: Default.foldersFirst,
            Key.sortOrder: Default.sortOrder.rawValue,
            Key.showsDates: Default.showsDates,
            Key.showsIcons: Default.showsIcons,
            Key.showsOpenFolderItem: Default.showsOpenFolderItem,
            Key.showsParentFolderItem: Default.showsParentFolderItem,
            Key.showsImagePreviews: Default.showsImagePreviews,
            Key.modifierClickEnabled: Default.modifierClickEnabled,
            Key.modifierClickKeys: Default.modifierClickKeys.rawValue,
            Key.longPressEnabled: Default.longPressEnabled,
            Key.longPressDuration: Default.longPressDuration,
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
            foldersFirst: defaults.bool(forKey: Key.foldersFirst),
            sortOrder: defaults.string(forKey: Key.sortOrder).flatMap(ListingSortOrder.init) ?? Default.sortOrder
        )
    }

    static func popupMaxItemsPerFolder(from defaults: UserDefaults = .standard) -> Int {
        defaults.integer(forKey: Key.popupMaxItemsPerFolder).clamped(to: Range.popupMaxItemsPerFolder)
    }

    static func showsIcons(from defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: Key.showsIcons)
    }

    /// Whether items show the date they are sorted by. Nothing is shown when sorting by name.
    static func showsDates(from defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: Key.showsDates)
    }

    /// Whether each folder menu starts with `Open "<name>"` (and its Option alternate).
    static func showsOpenFolderItem(from defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: Key.showsOpenFolderItem)
    }

    /// Whether the popup starts with "..", whose submenu lists the parent folder.
    static func showsParentFolderItem(from defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: Key.showsParentFolderItem)
    }

    /// Whether an image is previewed as soon as the pointer rests on it, without pressing Space.
    static func showsImagePreviews(from defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: Key.showsImagePreviews)
    }

    /// How long the left button must be held on a Finder folder, or `nil` when long press is off.
    static func longPressDuration(from defaults: UserDefaults = .standard) -> TimeInterval? {
        guard defaults.bool(forKey: Key.longPressEnabled) else { return nil }
        return defaults.double(forKey: Key.longPressDuration).clamped(to: Range.longPressDuration)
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
