// MARK: - FilePaster.swift
// "Paste Here": copies the files on the clipboard into a folder, off the main thread. Files are always
// copied, never moved, and nothing is replaced (FileCopier).

import AppKit

@MainActor
enum FilePaster {
    private static var runningCount = 0

    /// The interactive instance must not quit while this is `true`.
    static var isPasting: Bool {
        runningCount > 0
    }

    /// Looks at the types only. macOS can ask the user before an app reads what was copied elsewhere, so
    /// the contents are read only when the command is chosen.
    static var canPaste: Bool {
        NSPasteboard.general.availableType(from: [.fileURL]) != nil
    }

    static func paste(into folder: URL) {
        let objects = NSPasteboard.general.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]
        ) ?? []
        // Finder may put file reference URLs on the clipboard, which have no usable name.
        let sources = objects.compactMap { ($0 as? NSURL)?.filePathURL }
        guard !sources.isEmpty else {
            AppLog.lifecycle.error("Paste failed: no files could be read from the clipboard")
            showAlert(
                String(localized: "The clipboard could not be read."),
                String(localized: "Copy the files again. If this keeps happening, allow folderDig to paste from other apps in System Settings ▸ Privacy & Security.")
            )
            return
        }

        runningCount += 1
        Task {
            defer { runningCount -= 1 }
            let failures = await Task.detached(priority: .userInitiated) {
                copy(sources, into: folder)
            }.value
            if !failures.isEmpty {
                showFailures(failures)
            }
        }
    }

    private struct Failure: Sendable {
        let name: String
        let reason: String
    }

    private nonisolated static func copy(_ sources: [URL], into folder: URL) -> [Failure] {
        sources.compactMap { source in
            do {
                try FileCopier.copy(source, into: folder) { name, number in
                    number == 1
                        ? String(localized: "\(name) copy")
                        : String(localized: "\(name) copy \(number)")
                }
                return nil
            } catch {
                let nsError = error as NSError
                AppLog.lifecycle.error("Paste failed (\(nsError.domain, privacy: .public) \(nsError.code, privacy: .public))")
                let reason = error is FileCopierError
                    ? String(localized: "A folder cannot be pasted into itself.")
                    : error.localizedDescription
                return Failure(name: source.lastPathComponent, reason: reason)
            }
        }
    }

    private static func showFailures(_ failures: [Failure]) {
        if failures.count == 1 {
            showAlert(String(localized: "“\(failures[0].name)” could not be pasted."), failures[0].reason)
        } else {
            let listed = failures.prefix(5).map { "\($0.name): \($0.reason)" }
            showAlert(
                String(localized: "\(failures.count) items could not be pasted."),
                (listed + (failures.count > listed.count ? ["…"] : [])).joined(separator: "\n")
            )
        }
    }

    private static func showAlert(_ message: String, _ information: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = information
        // Run from the run loop, not from a main-actor job, which would hold up all others.
        RunLoop.main.perform {
            MainActor.assumeIsolated {
                NSApp.activate()
                alert.runModal()
            }
        }
    }
}
