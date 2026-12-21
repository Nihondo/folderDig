// MARK: - ItemContextMenu.swift
// Finder-like command menu for one file or folder. PopupMenuController attaches it as the
// submenu of a right-clicked popup item. Finder's own context menu cannot be shown from another
// app, so this offers the common commands: Open, Open With, Show in Finder, Get Info, Quick Look,
// Copy, Copy Path, Share and Move to Trash. The menu items target this object, so keep it alive
// while the menu can be used.

import AppKit

@MainActor
final class ItemContextMenu: NSObject {
    private let url: URL
    /// Kept alive with this object; its share menu item refers back to it.
    private var sharingPicker: NSSharingServicePicker?

    private static let iconSize = NSSize(width: 16, height: 16)

    init(url: URL) {
        self.url = url
    }

    func makeMenu() -> NSMenu {
        let menu = NSMenu(title: url.lastPathComponent)
        menu.autoenablesItems = false

        menu.addItem(item(String(localized: "Open"), #selector(open(_:))))
        menu.addItem(openWithItem())
        menu.addItem(.separator())
        menu.addItem(item(String(localized: "Show in Finder"), #selector(showInFinder(_:))))
        menu.addItem(item(String(localized: "Get Info"), #selector(getInfo(_:))))
        menu.addItem(item(String(localized: "Quick Look"), #selector(quickLook(_:))))
        menu.addItem(.separator())
        menu.addItem(item(String(localized: "Copy"), #selector(copy(_:))))
        menu.addItem(item(String(localized: "Copy Path"), #selector(copyPath(_:))))
        menu.addItem(.separator())
        let picker = NSSharingServicePicker(items: [url])
        sharingPicker = picker
        menu.addItem(picker.standardShareMenuItem)
        menu.addItem(.separator())
        menu.addItem(item(String(localized: "Move to Trash"), #selector(moveToTrash(_:))))
        return menu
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

        let defaultApp = NSWorkspace.shared.urlForApplication(toOpen: url)
        let otherApps = NSWorkspace.shared.urlsForApplications(toOpen: url)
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

    @objc private func open(_ sender: NSMenuItem) {
        EntryOpener.open(url)
    }

    @objc private func openWithApp(_ sender: NSMenuItem) {
        guard let app = sender.representedObject as? URL else { return }
        EntryOpener.open(url, withApplicationAt: app)
    }

    @objc private func showInFinder(_ sender: NSMenuItem) {
        EntryOpener.reveal(url)
    }

    @objc private func getInfo(_ sender: NSMenuItem) {
        EntryOpener.showInfo(url)
    }

    @objc private func quickLook(_ sender: NSMenuItem) {
        QuickLookPresenter.shared.show(url)
    }

    @objc private func copy(_ sender: NSMenuItem) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([url as NSURL])
    }

    @objc private func copyPath(_ sender: NSMenuItem) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(url.path, forType: .string)
    }

    @objc private func moveToTrash(_ sender: NSMenuItem) {
        EntryOpener.moveToTrash(url)
    }
}
