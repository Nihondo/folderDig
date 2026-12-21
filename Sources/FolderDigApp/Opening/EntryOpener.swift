// MARK: - EntryOpener.swift
// Opens files and folders chosen in the popup menu.

import AppKit

@MainActor
enum EntryOpener {
    /// Opens a file with its default app, or a folder in Finder.
    static func open(_ url: URL) {
        if !NSWorkspace.shared.open(url) {
            AppLog.lifecycle.error("Failed to open \(url.path, privacy: .private)")
        }
    }

    /// Selects the item in a Finder window.
    static func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
