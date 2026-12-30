// MARK: - PopupMenuController.swift
// Shows a real NSMenu at the mouse location whose folder submenus are filled lazily
// (NSMenuDelegate.menuNeedsUpdate), so any depth can be browsed. Opened by modifier-click
// and by the Services menu entry.
// Aliases and symbolic links to folders open as submenus of their target; loading is lazy,
// so a link cycle only goes as deep as the user browses.
// ZIP archives open as submenus too. Folders inside one can only be browsed; a file inside one is
// extracted to a temporary folder when it is opened.
// Optionally the popup starts with "..", whose submenu lists the parent folder. Only the first menu
// and the menus reached through ".." have it; elsewhere the parent is the menu to the left.
// Clicking a folder item itself opens the folder (Option: shows it in Finder). AppKit sends no
// action for items with submenus, so MenuClickWatcher reports the click and the highlighted
// item decides what was clicked.
// When a long press opened the popup, the button is still held: the menu gets no events for it,
// because the press belongs to Finder. `pointerDragged(to:)` feeds it pointer movements, and
// releasing chooses the item under the pointer.
// Space shows a preview of the highlighted file beside the menu (PreviewPanelController).
// Right-clicking (or ⌃-clicking) an item shows its commands (ItemContextMenu) as a submenu of
// that item, so the popup stays open. AppKit cannot track a second menu while one is open, but
// it does open a submenu that is attached to the highlighted item during tracking.
// The commands of a package, such as an app, include its contents as a further submenu. The items in it
// have commands too, so several command menus can be attached at once, each inside the one before.

import AppKit
import UniformTypeIdentifiers

@MainActor
final class PopupMenuController: NSObject, NSMenuDelegate {
    /// What a lazily filled menu lists.
    private enum Container {
        case folder(URL)
        case package(URL)
        case archive(URL)
        case archiveFolder(ZipArchive, path: String)
    }

    /// What the item of a Finder alias to a folder or ZIP archive stands for. Opening uses the target;
    /// everything else, such as Move to Trash, applies to the alias.
    private struct Alias {
        let url: URL
        let target: URL
    }

    /// What the ".." item stands for. Not a plain URL, so that the item gets no command menu.
    private struct ParentFolder {
        let url: URL
    }

    private let scanner: DirectoryScanner
    private var containerByMenu: [ObjectIdentifier: Container] = [:]
    private var populatedMenus: Set<ObjectIdentifier> = []
    /// The first menu and the menus reached through "..", which can start with "..".
    private var menusOfferingParent: Set<ObjectIdentifier> = []
    private var iconsByType: [String: NSImage] = [:]
    private(set) var isShowing = false
    private var rootMenu: NSMenu?
    /// The item under the pointer, as last reported by `menu(_:willHighlight:)`.
    private var highlightedItem: NSMenuItem?
    /// Opens an item with a submenu that was clicked during tracking; run after the menu has closed.
    private var clickAction: (() -> Void)?
    /// The items whose submenu is temporarily their command menu, with what to restore. Each item after
    /// the first is in the package contents that the command menu of the one before it shows.
    private var commandsAttachments: [(item: NSMenuItem, originalSubmenu: NSMenu?, commands: ItemContextMenu)] = []
    /// Command menus are kept until the popup closes: the menus of a package's contents are in them, and
    /// the `ObjectIdentifier` of a released menu could be given to a new one.
    private var commandMenus: [NSMenu] = []
    /// Pending until the pointer, with the button still held after a long press, has moved away from
    /// where the popup opened.
    private var heldPress = LongPressTracker(tolerance: heldPressTolerance)
    private let preview = PreviewPanelController()
    private lazy var clickWatcher = MenuClickWatcher(
        onRelease: { [weak self] flags in self?.handleRelease(flags: flags) },
        onSecondaryPress: { [weak self] in self?.handleSecondaryPress() ?? false },
        onSpace: { [weak self] in self?.preview.toggle() ?? false }
    )

    private static let iconSize = NSSize(width: 16, height: 16)
    /// Releasing within this distance leaves the menu open instead of choosing its first item.
    private static let heldPressTolerance: CGFloat = 8

    init(scanner: DirectoryScanner) {
        self.scanner = scanner
    }

    /// Pops up the menu for a folder or ZIP archive. Returns after the menu has been dismissed.
    func show(for folder: URL) {
        guard !isShowing else { return }
        isShowing = true
        defer {
            containerByMenu.removeAll()
            populatedMenus.removeAll()
            menusOfferingParent.removeAll()
            rootMenu = nil
            highlightedItem = nil
            clickAction = nil
            commandsAttachments.removeAll()
            commandMenus.removeAll()
            heldPress.cancel()
            preview.close()
            isShowing = false
        }

        let menu = makeMenu(for: container(at: folder), offersParent: true)
        rootMenu = menu
        if let location = CGEvent(source: nil)?.location {
            heldPress.begin(at: location)
        }
        NSApp.activate()
        AppLog.popup.debug("Popup for \(folder.path, privacy: .private)")
        clickWatcher.start()
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        clickWatcher.stop()

        clickAction?()
    }

    // MARK: NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        let id = ObjectIdentifier(menu)
        guard !populatedMenus.contains(id), let container = containerByMenu[id] else { return }
        populatedMenus.insert(id)
        switch container {
        case .folder(let url): populate(menu, withFolder: url)
        case .package(let url): populate(menu, withFolder: url, isPackage: true)
        case .archive(let url): populate(menu, withArchive: url)
        case .archiveFolder(let archive, let path): addEntries(of: path, in: archive, to: menu)
        }
    }

    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        if let attached = commandsAttachments.last?.item, let item, !Self.isItem(item, in: attached),
           !Self.item(item, leadsTo: attached.menu) {
            scheduleCommandsRestore()
        }
        if let item {
            highlightedItem = item
        } else if highlightedItem?.menu === menu {
            // The pointer left the item within its own menu. A submenu that opens reports `nil`
            // for itself; that must not clear its parent item.
            highlightedItem = nil
        }
        updatePreview()
    }

    // MARK: Preview

    private func updatePreview() {
        preview.highlight(highlightedItem.flatMap(previewSubject(of:)), in: rootMenu)
    }

    /// The file an item of a folder menu stands for. Items with a submenu have none, because the
    /// submenu (or the item's command menu) opens where the preview would be.
    private func previewSubject(of item: NSMenuItem) -> ItemContextMenu.Subject? {
        guard item.submenu == nil, let menu = item.menu, isFolderMenu(menu),
              let subject = commandSubject(of: item)
        else { return nil }
        // `Open "<name>"` and `N more items…` stand for the folder itself.
        if case .item(let url, _) = subject, FolderLinkResolver.isContainer(url) { return nil }
        return subject
    }

    // MARK: Long press held while browsing

    /// The pointer moved while the button that opened the popup is held. Menu tracking gets no events
    /// for that press, so post a mouse-moved event. It must go through the window server: with a real
    /// mouse, an event sent to this app only was ignored. The menu notices the release by itself: it
    /// runs the item under the pointer, or closes when there is none. Small movements are held back,
    /// so that releasing where the popup opened leaves it open instead of choosing its first item.
    func pointerDragged(to location: CGPoint) {
        guard isShowing, !heldPress.move(to: location) else { return }
        Self.postMouseMoved(to: location)
    }

    // MARK: Clicks on items with a submenu

    /// A mouse button was released during tracking. If it was over an item with a submenu (which
    /// has no action), close the menu and open the item afterwards. Folders inside an archive
    /// have no `representedObject`, so clicking one does nothing.
    private func handleRelease(flags: CGEventFlags) {
        guard let item = highlightedItem, item.submenu != nil else { return }
        if case .item(let url, let target) = commandSubject(of: item) {
            let reveals = flags.contains(.maskAlternate)
            clickAction = { reveals ? EntryOpener.reveal(url) : EntryOpener.open(target) }
        } else if let parent = item.representedObject as? ParentFolder {
            let reveals = flags.contains(.maskAlternate)
            clickAction = { reveals ? EntryOpener.reveal(parent.url) : EntryOpener.open(parent.url) }
        } else if let file = item.representedObject as? ArchiveFile {
            clickAction = { Self.open(file) }
        } else {
            return
        }
        rootMenu?.cancelTracking()
    }

    /// A secondary click during tracking. If it is over an item of a folder menu that stands for
    /// a file or folder (not a folder inside an archive), attach that item's command menu as its
    /// submenu and swallow the click.
    private func handleSecondaryPress() -> Bool {
        guard let item = highlightedItem, let subject = commandSubject(of: item),
              let menu = item.menu, isFolderMenu(menu)
        else { return false }
        restoreSubmenus(exceptLeadingTo: item)
        if commandsAttachments.last?.item === item {
            return true
        }

        let commands = ItemContextMenu(subject, packageContents: packageContentsMenu(for: subject))
        let commandMenu = commands.makeMenu()
        commandMenus.append(commandMenu)
        // Keeps `highlightedItem` following the pointer into the command menu, so that a click
        // on a command is not taken for a click on the item.
        commandMenu.delegate = self
        commandsAttachments.append((item, item.submenu, commands))
        item.submenu = commandMenu
        updatePreview()
        AppLog.popup.debug("Commands for \(item.title, privacy: .private)")
        // A replaced submenu opens at once; a new one on a file item opens on the next mouse
        // movement, so post one at the pointer's current location.
        RunLoop.main.perform(inModes: [.common]) {
            Self.postMouseMovedInPlace()
        }
        return true
    }

    /// `N more items…` and ".." have none: their titles do not say which folder they stand for, so
    /// commands such as Move to Trash would be dangerous there.
    private func commandSubject(of item: NSMenuItem) -> ItemContextMenu.Subject? {
        guard item.action != #selector(openRemainingItems(_:)) else { return nil }
        if let alias = item.representedObject as? Alias { return .item(alias.url, target: alias.target) }
        if let url = item.representedObject as? URL { return .item(url, target: url) }
        return (item.representedObject as? ArchiveFile).map { .archiveFile($0) }
    }

    /// Filled when it opens, like the submenu of a folder. `nil` if the subject is not a package.
    private func packageContentsMenu(for subject: ItemContextMenu.Subject) -> NSMenu? {
        guard case .item(let url, _) = subject, FolderLinkResolver.isPackage(url) else { return nil }
        return makeMenu(for: .package(url))
    }

    private func isFolderMenu(_ menu: NSMenu) -> Bool {
        containerByMenu[ObjectIdentifier(menu)] != nil
    }

    /// `true` if `menu` is a submenu of `item`, at any depth.
    private static func item(_ item: NSMenuItem, leadsTo menu: NSMenu?) -> Bool {
        var current = menu
        while let menu = current {
            if item.submenu === menu { return true }
            current = menu.supermenu
        }
        return false
    }

    /// `true` for the attached item itself and everything in its command menu, at any depth.
    private static func isItem(_ item: NSMenuItem, in attached: NSMenuItem) -> Bool {
        item === attached || Self.item(attached, leadsTo: item.menu)
    }

    /// Restores after the highlight has moved on, so the item's own submenu does not reopen. This goes
    /// by `highlightedItem`, because a closed submenu still names its old `NSMenu.highlightedItem`.
    private func scheduleCommandsRestore() {
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let item = self.highlightedItem {
                    self.restoreSubmenus(exceptLeadingTo: item)
                } else {
                    self.restoreLastSubmenu()
                }
            }
        }
    }

    /// Keeps the command menus that `item` is in, and that of `item` itself.
    private func restoreSubmenus(exceptLeadingTo item: NSMenuItem) {
        while let attached = commandsAttachments.last?.item, !Self.isItem(item, in: attached) {
            restoreLastSubmenu()
        }
    }

    private func restoreLastSubmenu() {
        guard let attachment = commandsAttachments.popLast() else { return }
        attachment.item.submenu = attachment.originalSubmenu
        updatePreview()
    }

    nonisolated private static func postMouseMovedInPlace() {
        guard let location = CGEvent(source: nil)?.location else { return }
        postMouseMoved(to: location)
    }

    /// `location`: global, top-left origin.
    nonisolated private static func postMouseMoved(to location: CGPoint) {
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: location, mouseButton: .left)?
            .post(tap: .cghidEventTap)
    }

    // MARK: Building

    private func container(at url: URL) -> Container {
        FolderLinkResolver.isZipArchive(url) ? .archive(url) : .folder(url)
    }

    private func makeMenu(for container: Container, offersParent: Bool = false) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        containerByMenu[ObjectIdentifier(menu)] = container
        if offersParent {
            menusOfferingParent.insert(ObjectIdentifier(menu))
        }
        return menu
    }

    /// Opening a package runs the app or opens the document, so its menu has no items that open it, and
    /// clicking a ".." that leads to one does nothing.
    private func populate(_ menu: NSMenu, withFolder folder: URL, isPackage: Bool = false) {
        let showsIcons = AppSettings.showsIcons()
        addHeader(to: menu, for: folder, showsIcons: showsIcons, canOpen: !isPackage)

        let options = AppSettings.popupScanOptions()
        let entries: [DirectoryEntry]
        do {
            entries = try scanner.listEntries(of: folder, options: options)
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
            let firstIndex = menu.numberOfItems
            let url = URL(fileURLWithPath: entry.path, isDirectory: entry.isFolder)
            if entry.isFolder {
                let item = NSMenuItem(title: entry.name, action: nil, keyEquivalent: "")
                item.setAlwaysVisibleImage(showsIcons ? icon(for: entry) : nil)
                item.representedObject = url
                item.submenu = makeMenu(for: .folder(url))
                menu.addItem(item)
            } else if FolderLinkResolver.isZipArchive(entry) {
                let item = NSMenuItem(title: entry.name, action: nil, keyEquivalent: "")
                item.setAlwaysVisibleImage(showsIcons ? icon(for: entry) : nil)
                item.representedObject = url
                item.submenu = makeMenu(for: .archive(url))
                menu.addItem(item)
            } else if let target = FolderLinkResolver.linkedContainer(of: entry) {
                let item = NSMenuItem(title: entry.name, action: nil, keyEquivalent: "")
                // The link's own icon carries the alias arrow.
                item.setAlwaysVisibleImage(
                    showsIcons ? NSWorkspace.shared.icon(forFile: entry.path).resized(to: Self.iconSize) : nil
                )
                item.representedObject = Alias(url: url, target: target)
                item.submenu = makeMenu(for: container(at: target))
                menu.addItem(item)
            } else {
                let item = actionItem(title: entry.name, url: url, action: #selector(openItem(_:)))
                item.setAlwaysVisibleImage(showsIcons ? icon(for: entry) : nil)
                menu.addItem(item)
                menu.addItem(alternateRevealItem(for: url))
            }
            showDate(of: entry, sortedBy: options.sortOrder, onItemsFrom: firstIndex, in: menu)
        }
        if entries.count > limit {
            let title = String(localized: "\(entries.count - limit) more items…")
            menu.addItem(.separator())
            menu.addItem(isPackage
                ? disabledItem(title)
                : actionItem(title: title, url: folder, action: #selector(openRemainingItems(_:))))
        }
    }

    private func populate(_ menu: NSMenu, withArchive url: URL) {
        addHeader(to: menu, for: url, showsIcons: AppSettings.showsIcons())
        do {
            addEntries(of: "", in: try ZipArchive(url: url), to: menu)
        } catch ZipArchiveError.notDownloaded {
            menu.addItem(disabledItem(String(localized: "Not Downloaded")))
        } catch {
            menu.addItem(disabledItem(String(localized: "Cannot Read Archive")))
        }
    }

    /// Lists one folder of an archive; "" is its top level.
    private func addEntries(of folder: String, in archive: ZipArchive, to menu: NSMenu) {
        let options = AppSettings.popupScanOptions()
        let entries = archive.listEntries(of: folder, options: options)
        if entries.isEmpty {
            menu.addItem(disabledItem(String(localized: "No Items")))
            return
        }
        let showsIcons = AppSettings.showsIcons()
        let limit = AppSettings.popupMaxItemsPerFolder()
        for entry in entries.prefix(limit) {
            let item: NSMenuItem
            if entry.isFolder {
                item = NSMenuItem(title: entry.name, action: nil, keyEquivalent: "")
                item.submenu = makeMenu(for: .archiveFolder(archive, path: entry.path))
            } else if entry.typeIdentifier == UTType.symbolicLink.identifier {
                // Its target is unknown until the whole archive is extracted.
                item = disabledItem(entry.name)
            } else {
                item = NSMenuItem(title: entry.name, action: #selector(openArchiveFile(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = ArchiveFile(
                    archive: archive, path: entry.path, name: entry.name, typeIdentifier: entry.typeIdentifier
                )
            }
            item.setAlwaysVisibleImage(showsIcons ? icon(for: entry) : nil)
            menu.addItem(item)
            showDate(of: entry, sortedBy: options.sortOrder, onItemsFrom: menu.numberOfItems - 1, in: menu)
        }
        if entries.count > limit {
            menu.addItem(.separator())
            menu.addItem(disabledItem(String(localized: "\(entries.count - limit) more items…")))
        }
    }

    /// Shows the date an entry is sorted by at the right of its items. The Option alternate gets it
    /// too, so that the menu keeps its width.
    private func showDate(
        of entry: DirectoryEntry, sortedBy order: ListingSortOrder, onItemsFrom firstIndex: Int, in menu: NSMenu
    ) {
        guard AppSettings.showsDates(), let date = DirectoryScanner.sortDate(of: entry, order: order) else { return }
        let text = ListingDateText.text(for: date)
        for index in firstIndex..<menu.numberOfItems {
            menu.item(at: index)?.badge = NSMenuItemBadge(string: text)
        }
    }

    /// The items above the listing that the settings ask for, followed by a separator if there are any.
    private func addHeader(to menu: NSMenu, for folder: URL, showsIcons: Bool, canOpen: Bool = true) {
        if AppSettings.showsParentFolderItem(), menusOfferingParent.contains(ObjectIdentifier(menu)),
           let parent = FolderLinkResolver.parentFolder(of: folder) {
            addParentItem(to: menu, for: parent, showsIcons: showsIcons)
        }
        if canOpen, AppSettings.showsOpenFolderItem() {
            addOpenFolderItem(to: menu, for: folder, showsIcons: showsIcons)
        }
        if menu.numberOfItems > 0 {
            menu.addItem(.separator())
        }
    }

    /// "..", with the parent folder as its submenu.
    private func addParentItem(to menu: NSMenu, for parent: URL, showsIcons: Bool) {
        let item = NSMenuItem(title: "..", action: nil, keyEquivalent: "")
        item.setAlwaysVisibleImage(
            showsIcons ? NSWorkspace.shared.icon(forFile: parent.path).resized(to: Self.iconSize) : nil
        )
        if FolderLinkResolver.isPackage(parent) {
            item.submenu = makeMenu(for: .package(parent), offersParent: true)
        } else {
            item.representedObject = ParentFolder(url: parent)
            item.submenu = makeMenu(for: .folder(parent), offersParent: true)
        }
        menu.addItem(item)
    }

    /// `Open "<name>"` and its Option alternate `Show "<name>" in Finder`.
    private func addOpenFolderItem(to menu: NSMenu, for folder: URL, showsIcons: Bool) {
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
        // The path of an entry in a ZIP archive is relative to the archive, not a file on disk.
        if entry.path.hasPrefix("/"), type.conforms(to: .package) || type.conforms(to: .application) {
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

    @objc private func openRemainingItems(_ sender: NSMenuItem) {
        openItem(sender)
    }

    @objc private func openArchiveFile(_ sender: NSMenuItem) {
        guard let file = sender.representedObject as? ArchiveFile else { return }
        Self.open(file)
    }

    private static func open(_ file: ArchiveFile) {
        ArchiveFileExtractor.extract(file) { EntryOpener.open($0) }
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
