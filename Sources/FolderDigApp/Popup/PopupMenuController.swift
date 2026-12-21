// MARK: - PopupMenuController.swift
// Shows a real NSMenu at the mouse location whose folder submenus are filled lazily
// (NSMenuDelegate.menuNeedsUpdate), so any depth can be browsed. Opened by modifier-click
// and by the Services menu entry.
// Aliases and symbolic links to folders open as submenus of their target; loading is lazy,
// so a link cycle only goes as deep as the user browses.
// Clicking a folder item itself opens the folder (Option: shows it in Finder). AppKit sends no
// action for items with submenus, so MenuClickWatcher reports the click and the highlighted
// item decides what was clicked.

import AppKit
import UniformTypeIdentifiers

@MainActor
final class PopupMenuController: NSObject, NSMenuDelegate {
    private let scanner: DirectoryScanner
    private var folderByMenu: [ObjectIdentifier: URL] = [:]
    private var populatedMenus: Set<ObjectIdentifier> = []
    private var iconsByType: [String: NSImage] = [:]
    private(set) var isShowing = false
    private var rootMenu: NSMenu?
    /// The item under the pointer, as last reported by `menu(_:willHighlight:)`.
    private var highlightedItem: NSMenuItem?
    /// A folder item clicked during tracking; opened after the menu has closed.
    private var clickedFolder: (url: URL, reveals: Bool)?
    private lazy var clickWatcher = MenuClickWatcher { [weak self] flags in
        self?.handleRelease(flags: flags)
    }

    private static let iconSize = NSSize(width: 16, height: 16)

    init(scanner: DirectoryScanner) {
        self.scanner = scanner
    }

    /// Pops up the menu for `folder`. Returns after the menu has been dismissed.
    func show(for folder: URL) {
        guard !isShowing else { return }
        isShowing = true
        defer {
            folderByMenu.removeAll()
            populatedMenus.removeAll()
            rootMenu = nil
            highlightedItem = nil
            clickedFolder = nil
            isShowing = false
        }

        let menu = makeFolderMenu(for: folder)
        rootMenu = menu
        NSApp.activate()
        AppLog.popup.debug("Popup for \(folder.path, privacy: .private)")
        clickWatcher.start()
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        clickWatcher.stop()

        if let clickedFolder {
            if clickedFolder.reveals {
                EntryOpener.reveal(clickedFolder.url)
            } else {
                EntryOpener.open(clickedFolder.url)
            }
        }
    }

    // MARK: NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        let id = ObjectIdentifier(menu)
        guard !populatedMenus.contains(id), let folder = folderByMenu[id] else { return }
        populatedMenus.insert(id)
        populate(menu, with: folder)
    }

    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        if let item {
            highlightedItem = item
        } else if highlightedItem?.menu === menu {
            // The pointer left the item within its own menu. A submenu that opens reports `nil`
            // for itself; that must not clear its parent item.
            highlightedItem = nil
        }
    }

    // MARK: Clicks on folder items

    /// A mouse button was released during tracking. If it was over a folder item (which has a
    /// submenu and therefore no action), close the menu and open that folder afterwards.
    private func handleRelease(flags: CGEventFlags) {
        guard let item = highlightedItem, item.submenu != nil,
              let url = item.representedObject as? URL
        else { return }
        clickedFolder = (url, flags.contains(.maskAlternate))
        rootMenu?.cancelTracking()
    }

    // MARK: Building

    private func makeFolderMenu(for folder: URL) -> NSMenu {
        let menu = NSMenu(title: folder.lastPathComponent)
        menu.autoenablesItems = false
        menu.delegate = self
        folderByMenu[ObjectIdentifier(menu)] = folder
        return menu
    }

    private func populate(_ menu: NSMenu, with folder: URL) {
        let showsIcons = AppSettings.showsIcons()
        let folderName = DirectoryScanner.displayName(of: folder)

        let openFolder = actionItem(
            title: String(localized: "Open “\(folderName)”"),
            url: folder,
            action: #selector(openItem(_:))
        )
        openFolder.setAlwaysVisibleImage(
            showsIcons ? NSWorkspace.shared.icon(forFile: folder.path).resized(to: Self.iconSize) : nil
        )
        menu.addItem(openFolder)
        menu.addItem(alternateRevealItem(for: folder))
        menu.addItem(.separator())

        let entries: [DirectoryEntry]
        do {
            entries = try scanner.listEntries(of: folder, options: AppSettings.popupScanOptions())
        } catch {
            menu.addItem(disabledItem(String(localized: "Cannot Read Folder")))
            return
        }
        if entries.isEmpty {
            menu.addItem(disabledItem(String(localized: "No Items")))
            return
        }

        let limit = AppSettings.popupMaxItemsPerFolder()
        for entry in entries.prefix(limit) {
            let url = URL(fileURLWithPath: entry.path, isDirectory: entry.isFolder)
            if entry.isFolder {
                let item = NSMenuItem(title: entry.name, action: nil, keyEquivalent: "")
                item.setAlwaysVisibleImage(showsIcons ? icon(for: entry) : nil)
                item.representedObject = url
                item.submenu = makeFolderMenu(for: url)
                menu.addItem(item)
            } else if let target = FolderLinkResolver.linkedFolder(of: entry) {
                let item = NSMenuItem(title: entry.name, action: nil, keyEquivalent: "")
                // The link's own icon carries the alias arrow.
                item.setAlwaysVisibleImage(
                    showsIcons ? NSWorkspace.shared.icon(forFile: entry.path).resized(to: Self.iconSize) : nil
                )
                item.representedObject = target
                item.submenu = makeFolderMenu(for: target)
                menu.addItem(item)
            } else {
                let item = actionItem(title: entry.name, url: url, action: #selector(openItem(_:)))
                item.setAlwaysVisibleImage(showsIcons ? icon(for: entry) : nil)
                menu.addItem(item)
                menu.addItem(alternateRevealItem(for: url))
            }
        }
        if entries.count > limit {
            menu.addItem(.separator())
            menu.addItem(actionItem(
                title: String(localized: "\(entries.count - limit) more items…"),
                url: folder,
                action: #selector(openItem(_:))
            ))
        }
    }

    private func actionItem(title: String, url: URL, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = url
        return item
    }

    /// Option-key alternate of the preceding item: reveal in Finder instead of opening.
    private func alternateRevealItem(for url: URL) -> NSMenuItem {
        let item = actionItem(
            title: String(localized: "Show “\(url.lastPathComponent)” in Finder"),
            url: url,
            action: #selector(revealItem(_:))
        )
        item.isAlternate = true
        item.keyEquivalentModifierMask = .option
        return item
    }

    private func disabledItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    /// Per-file icons for bundles (apps keep their own icon); cached per-type icons otherwise.
    private func icon(for entry: DirectoryEntry) -> NSImage {
        let type = entry.typeIdentifier.flatMap(UTType.init) ?? (entry.isFolder ? .folder : .data)
        if type.conforms(to: .package) || type.conforms(to: .application) {
            return NSWorkspace.shared.icon(forFile: entry.path).resized(to: Self.iconSize)
        }
        if let cached = iconsByType[type.identifier] {
            return cached
        }
        let image = NSWorkspace.shared.icon(for: type).resized(to: Self.iconSize)
        iconsByType[type.identifier] = image
        return image
    }

    // MARK: Actions

    @objc private func openItem(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        EntryOpener.open(url)
    }

    @objc private func revealItem(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        EntryOpener.reveal(url)
    }
}

extension NSImage {
    /// Returns a copy drawn at `size` so that shared icon instances are not mutated.
    func resized(to size: NSSize) -> NSImage {
        guard let copy = self.copy() as? NSImage else { return self }
        copy.size = size
        return copy
    }
}
