// MARK: - ItemContextMenu.swift
// Finder-like command menu for one file or folder. PopupMenuController attaches it as the
// submenu of a right-clicked popup item. Finder's own context menu cannot be shown from another
// app, so this offers the common commands: Open, Open With, Show in Finder, Show Package Contents
// (packages only, a submenu that PopupMenuController fills), Open in Terminal
// (folders only), Get Info, Quick Look, Copy, Copy Path, Paste Here (folders only), Share and Move to
// Trash. A file inside a ZIP archive offers the commands that
// work on an extracted copy: Open, Open With, Quick Look and Copy. The menu items target this object, so keep it alive
// while the menu can be used.

import AppKit
import UniformTypeIdentifiers

@MainActor
final class ItemContextMenu: NSObject {
    enum Subject {
        /// `target` is what opening the item shows: the original folder or ZIP archive of an alias, and
        /// the item itself otherwise. Commands that manage the item, such as Move to Trash, must
        /// use the item, never the target.
        case item(URL, target: URL)
        case archiveFile(ArchiveFile)
    }

    private let subject: Subject
    /// Lists the package that the subject is, or `nil` if it is none.
    private let packageContents: NSMenu?
    /// Kept alive with this object; its share menu item refers back to it.
    private var sharingPicker: NSSharingServicePicker?

    private static let iconSize = NSSize(width: 16, height: 16)

    init(_ subject: Subject, packageContents: NSMenu? = nil) {
        self.subject = subject
        self.packageContents = packageContents
    }

    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        switch subject {
        case .item(let url, let target): addItemCommands(to: menu, for: url, target: target)
        case .archiveFile: addArchiveFileCommands(to: menu)
        }
        return menu
    }

    private func addArchiveFileCommands(to menu: NSMenu) {
        menu.addItem(item(String(localized: "Open"), #selector(open(_:))))
        menu.addItem(openWithItem())
        menu.addItem(.separator())
        menu.addItem(item(String(localized: "Quick Look"), #selector(quickLook(_:))))
        menu.addItem(.separator())
        menu.addItem(item(String(localized: "Copy"), #selector(copy(_:))))
    }

    private func addItemCommands(to menu: NSMenu, for url: URL, target: URL) {
        menu.addItem(item(String(localized: "Open"), #selector(open(_:))))
        menu.addItem(openWithItem())
        menu.addItem(.separator())
        menu.addItem(item(String(localized: "Show in Finder"), #selector(showInFinder(_:))))
        if let packageContents {
            let contentsItem = NSMenuItem(title: String(localized: "Show Package Contents"), action: nil, keyEquivalent: "")
            contentsItem.submenu = packageContents
            menu.addItem(contentsItem)
        }
        if FolderLinkResolver.isFolder(target.path) {
            menu.addItem(item(String(localized: "Open in Terminal"), #selector(openInTerminal(_:))))
        }
        menu.addItem(item(String(localized: "Get Info"), #selector(getInfo(_:))))
        menu.addItem(item(String(localized: "Quick Look"), #selector(quickLook(_:))))
        menu.addItem(.separator())
        menu.addItem(item(String(localized: "Copy"), #selector(copy(_:))))
        menu.addItem(item(String(localized: "Copy Path"), #selector(copyPath(_:))))
        if FolderLinkResolver.isFolder(target.path) {
            let pasteItem = item(String(localized: "Paste Here"), #selector(paste(_:)))
            pasteItem.isEnabled = FilePaster.canPaste
            menu.addItem(pasteItem)
        }
        menu.addItem(.separator())
        let picker = NSSharingServicePicker(items: [url])
        sharingPicker = picker
        menu.addItem(picker.standardShareMenuItem)
        menu.addItem(.separator())
        menu.addItem(item(String(localized: "Move to Trash"), #selector(moveToTrash(_:))))
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    /// "Open With" submenu: the default app first, then the other apps sorted by name.
    private func openWithItem() -> NSMenuItem {
        let parent = NSMenuItem(title: String(localized: "Open With"), action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        submenu.autoenablesItems = false

        let (defaultApp, apps) = applications()
        let otherApps = apps
            .filter { $0.standardizedFileURL != defaultApp?.standardizedFileURL }
            .map { (url: $0, name: Self.displayName(ofApp: $0)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        if let defaultApp {
            let name = Self.displayName(ofApp: defaultApp)
            submenu.addItem(appItem(String(localized: "\(name) (default)"), app: defaultApp))
            if !otherApps.isEmpty {
                submenu.addItem(.separator())
            }
        }
        for app in otherApps {
            submenu.addItem(appItem(app.name, app: app.url))
        }
        if submenu.items.isEmpty {
            let none = NSMenuItem(title: String(localized: "No Applications"), action: nil, keyEquivalent: "")
            none.isEnabled = false
            submenu.addItem(none)
        }
        parent.submenu = submenu
        return parent
    }

    private func applications() -> (default: URL?, all: [URL]) {
        let workspace = NSWorkspace.shared
        switch subject {
        case .item(_, let target):
            return (workspace.urlForApplication(toOpen: target), workspace.urlsForApplications(toOpen: target))
        case .archiveFile(let file):
            guard let type = file.typeIdentifier.flatMap(UTType.init) else { return (nil, []) }
            return (workspace.urlForApplication(toOpen: type), workspace.urlsForApplications(toOpen: type))
        }
    }

    private func appItem(_ title: String, app: URL) -> NSMenuItem {
        let item = item(title, #selector(openWithApp(_:)))
        item.representedObject = app
        item.setAlwaysVisibleImage(NSWorkspace.shared.icon(forFile: app.path).resized(to: Self.iconSize))
        return item
    }

    private static func displayName(ofApp app: URL) -> String {
        FileManager.default.displayName(atPath: app.path)
    }

    // MARK: Actions

    /// Passes what the item opens to `action`; a file inside an archive is extracted first.
    private func withURL(isReadOnly: Bool = true, _ action: @escaping @MainActor (URL) -> Void) {
        switch subject {
        case .item(_, let target): action(target)
        case .archiveFile(let file): ArchiveFileExtractor.extract(file, isReadOnly: isReadOnly, then: action)
        }
    }

    /// The item on disk, or `nil` for a file inside an archive.
    private var itemURL: URL? {
        guard case .item(let url, _) = subject else { return nil }
        return url
    }

    @objc private func open(_ sender: NSMenuItem) {
        withURL { EntryOpener.open($0) }
    }

    @objc private func openWithApp(_ sender: NSMenuItem) {
        guard let app = sender.representedObject as? URL else { return }
        withURL { EntryOpener.open($0, withApplicationAt: app) }
    }

    @objc private func showInFinder(_ sender: NSMenuItem) {
        guard let itemURL else { return }
        EntryOpener.reveal(itemURL)
    }

    @objc private func openInTerminal(_ sender: NSMenuItem) {
        withURL { EntryOpener.openInTerminal($0) }
    }

    @objc private func getInfo(_ sender: NSMenuItem) {
        guard let itemURL else { return }
        EntryOpener.showInfo(itemURL)
    }

    @objc private func quickLook(_ sender: NSMenuItem) {
        withURL { QuickLookPresenter.shared.show($0) }
    }

    @objc private func copy(_ sender: NSMenuItem) {
        // Pasting in Finder keeps the permissions, so the copy must be writable.
        switch subject {
        case .item(let url, _): Self.copyToPasteboard(url)
        case .archiveFile: withURL(isReadOnly: false, Self.copyToPasteboard)
        }
    }

    private static func copyToPasteboard(_ url: URL) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([url as NSURL])
    }

    @objc private func copyPath(_ sender: NSMenuItem) {
        guard let itemURL else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(itemURL.path, forType: .string)
    }

    /// Into the original folder, for an alias: the submenu lists that folder.
    @objc private func paste(_ sender: NSMenuItem) {
        guard case .item(_, let target) = subject else { return }
        FilePaster.paste(into: target)
    }

    @objc private func moveToTrash(_ sender: NSMenuItem) {
        guard let itemURL else { return }
        EntryOpener.moveToTrash(itemURL)
    }
}
