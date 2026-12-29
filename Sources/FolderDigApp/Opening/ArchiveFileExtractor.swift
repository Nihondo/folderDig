// MARK: - ArchiveFileExtractor.swift
// Extracts a file chosen inside a ZIP archive to a temporary folder, off the main thread, and hands
// its URL to the command that needs it. The archive itself is never changed.

import AppKit

/// A file inside a ZIP archive, as listed in the popup menu.
struct ArchiveFile: Sendable {
    let archive: ZipArchive
    let path: String
    let name: String
    let typeIdentifier: String?
}

@MainActor
enum ArchiveFileExtractor {
    private static var runningCount = 0

    /// The interactive instance must not quit while this is `true`.
    static var isExtracting: Bool {
        runningCount > 0
    }

    /// Extracts `file` and passes the extracted copy to `action`; shows an alert on failure.
    /// Copies to be opened are read-only, so that nobody edits a file that will be deleted.
    static func extract(_ file: ArchiveFile, isReadOnly: Bool = true, then action: @escaping @MainActor (URL) -> Void) {
        runningCount += 1
        Task {
            defer { runningCount -= 1 }
            do {
                let url = try await Task.detached(priority: .userInitiated) {
                    try extractCopy(of: file, isReadOnly: isReadOnly)
                }.value
                action(url)
            } catch {
                let nsError = error as NSError
                AppLog.lifecycle.error("Extraction failed (\(nsError.domain, privacy: .public) \(nsError.code, privacy: .public))")
                showFailure(of: file, error: error)
            }
        }
    }

    /// Extracts `file` while the popup is open. `completion` gets `nil` on failure, without an alert, and
    /// must pass the copy to `deletePreviewCopy(_:)` when it is no longer shown.
    static func extractForPreview(_ file: ArchiveFile, completion: @escaping @MainActor @Sendable (URL?) -> Void) {
        runningCount += 1
        Task.detached(priority: .userInitiated) {
            let url = try? extractCopy(of: file, isReadOnly: true)
            MainRunLoop.perform {
                runningCount -= 1
                completion(url)
            }
        }
    }

    static func deletePreviewCopy(_ url: URL) {
        // Each copy has a folder of its own.
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    private nonisolated static func extractCopy(of file: ArchiveFile, isReadOnly: Bool) throws -> URL {
        let folder = try TemporaryExtractions.makeFolder()
        return try file.archive.extractFile(at: file.path, into: folder, isReadOnly: isReadOnly)
    }

    private static func showFailure(of file: ArchiveFile, error: any Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "“\(file.name)” could not be extracted.")
        alert.informativeText = switch error as? ZipArchiveError {
        case .encrypted:
            String(localized: "It is protected with a password. Open the archive itself to extract it.")
        case .unsupportedCompression:
            String(localized: "Its compression method is not supported. Open the archive itself to extract it.")
        case .damaged, .notDownloaded:
            String(localized: "The archive is damaged or has changed.")
        case nil:
            error.localizedDescription
        }
        // Run from the run loop, not from a main-actor job, which would hold up all others.
        RunLoop.main.perform {
            MainActor.assumeIsolated {
                NSApp.activate()
                alert.runModal()
            }
        }
    }
}

/// Folders for extracted files, one per file. Old ones are deleted when a new one is made.
private enum TemporaryExtractions {
    private static let lifetime: TimeInterval = 24 * 60 * 60

    static func makeFolder() throws -> URL {
        let manager = FileManager.default
        let root = manager.temporaryDirectory
            .appendingPathComponent("\(SharedConstants.appBundleIdentifier).extracted", isDirectory: true)
        deleteOldFolders(in: root)
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        return folder
    }

    private static func deleteOldFolders(in root: URL) {
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.creationDateKey]
        )) ?? []
        for folder in folders {
            guard let date = (try? folder.resourceValues(forKeys: [.creationDateKey]))?.creationDate,
                  date.timeIntervalSinceNow < -lifetime
            else { continue }
            try? FileManager.default.removeItem(at: folder)
        }
    }
}
