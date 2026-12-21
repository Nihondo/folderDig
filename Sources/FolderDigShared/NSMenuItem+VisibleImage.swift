// MARK: - NSMenuItem+VisibleImage.swift
// Since macOS 27, AppKit decides whether menu item images are shown and typically hides them
// (see NSMenuItem.h, `preferredImageVisibility`). File icons are part of folderDig's content,
// so items with an icon ask for `.visible` explicitly.

import AppKit

extension NSMenuItem {
    /// Sets `image` and, on macOS 27 and later, requests that it is always shown.
    func setAlwaysVisibleImage(_ image: NSImage?) {
        self.image = image
        if #available(macOS 27.0, *) {
            preferredImageVisibility = image == nil ? .automatic : .visible
        }
    }
}
