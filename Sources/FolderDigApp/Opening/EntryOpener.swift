// MARK: - EntryOpener.swift
// Opens files and folders chosen in the popup menu, and runs the commands of its context menu.

import AppKit

@MainActor
enum EntryOpener {
    /// Opens a file with its default app, or a folder in Finder.
    static func open(_ url: URL) {
        if !NSWorkspace.shared.open(url) {
            AppLog.lifecycle.error("Failed to open \(url.path, privacy: .private)")
        }
    }

    /// Opens a file or folder with the given app.
    static func open(_ url: URL, withApplicationAt app: URL) {
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if let error {
                let nsError = error as NSError
                AppLog.lifecycle.error("Failed to open with app (\(nsError.domain, privacy: .public) \(nsError.code, privacy: .public)): \(nsError.localizedDescription, privacy: .private)")
            }
        }
    }

    /// Opens a Terminal window whose working directory is the folder.
    static func openInTerminal(_ folder: URL) {
        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else {
            AppLog.lifecycle.error("Terminal was not found")
            return
        }
        open(folder, withApplicationAt: terminal)
    }

    /// Selects the item in a Finder window.
    static func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Opens Finder's Get Info window. There is no public API for it, so this asks Finder with
    /// Apple Events; the first use asks the user to allow folderDig to control Finder.
    static func showInfo(_ url: URL) {
        let path = url.path
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let source = """
        set theItem to POSIX file "\(path)" as alias
        tell application "Finder"
            activate
            open information window of theItem
        end tell
        """
        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error {
            // The message can contain the item's path, so only the error number is public.
            let number = (error[NSAppleScript.errorNumber] as? Int) ?? 0
            let message = (error[NSAppleScript.errorMessage] as? String) ?? ""
            AppLog.lifecycle.error("Get Info failed (\(number, privacy: .public)): \(message, privacy: .private)")
        }
    }

    /// Moves the item to the Trash, as Finder's Move to Trash does (no confirmation).
    static func moveToTrash(_ url: URL) {
        NSWorkspace.shared.recycle([url]) { _, error in
            if let error {
                let nsError = error as NSError
                AppLog.lifecycle.error("Move to Trash failed (\(nsError.domain, privacy: .public) \(nsError.code, privacy: .public)): \(nsError.localizedDescription, privacy: .private)")
            }
        }
    }
}
