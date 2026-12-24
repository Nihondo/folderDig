// MARK: - FinderServiceProvider.swift
// Services menu entry ("Dig into Folder with folderDig") declared in Info.plist (NSServices).
// Opens the popup without modifier keys, and can take a keyboard shortcut.

import AppKit

@MainActor
final class FinderServiceProvider: NSObject {
    private let onFolder: @MainActor (URL) -> Void

    init(onFolder: @escaping @MainActor (URL) -> Void) {
        self.onFolder = onFolder
    }

    /// Selector `digFolder:userData:error:` matches `NSMessage = digFolder`.
    @objc func digFolder(
        _ pasteboard: NSPasteboard,
        userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        let urls = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] ?? []
        guard let folder = urls.first(where: { FolderLinkResolver.isContainer($0) }) else {
            error.pointee = String(localized: "Select a folder or a ZIP archive.") as NSString
            return
        }
        // Return to the requesting app first; the popup runs a modal tracking loop.
        let action = onFolder
        Task { @MainActor in action(folder) }
    }
}
