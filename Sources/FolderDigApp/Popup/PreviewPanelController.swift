// MARK: - PreviewPanelController.swift
// Shows a preview of the highlighted file beside the open popup menu. Space turns it on and off;
// while it is on, it follows the highlighted file. Videos and sounds play at once; other files are a
// still picture. Optionally, images are shown without a key press once the pointer rests on them. The
// menu keeps all input, so the preview cannot be scrolled or paused; the Quick Look command
// (QuickLookPresenter) opens the full panel.

import AppKit
import QuickLookThumbnailing
import UniformTypeIdentifiers

@MainActor
final class PreviewPanelController {
    typealias Subject = ItemContextMenu.Subject

    private var subject: Subject?
    private weak var rootMenu: NSMenu?
    /// `true` after Space turned the preview on, until it is turned off or the popup closes.
    private var isFollowing = false
    private var timer: Timer?
    private var request: QLThumbnailGenerator.Request?
    /// Identifies the latest preview; results for an earlier one are dropped.
    private var generation = 0
    /// The latest copy of a file inside an archive. Only one is kept, so that looking through a large
    /// archive does not fill the disk.
    private var extractedCopy: (key: [UInt8], url: URL)?
    private var panel: PreviewPanel?
    private var player: PreviewMediaPlayer?

    private static let maxImageSize = CGSize(width: 480, height: 480)
    /// Sounds have only a cover or a generic picture.
    private static let maxSoundImageSize = CGSize(width: 240, height: 240)
    private static let iconSize = CGSize(width: 128, height: 128)
    /// Larger files inside archives show their icon only.
    private static let maxExtractedSize: UInt64 = 100 << 20
    /// Keeps files that the pointer only passes from being loaded.
    private static let followDelay: TimeInterval = 0.1
    private static let automaticDelay: TimeInterval = 0.3
    /// Keeps the pointer from setting off a sound on every file it passes.
    private static let mediaFollowDelay: TimeInterval = 0.3

    // MARK: Input from the popup

    /// The highlight moved to a file, or to something without a preview (`nil`).
    func highlight(_ newSubject: Subject?, in menu: NSMenu?) {
        rootMenu = menu
        guard newSubject?.previewKey != subject?.previewKey else { return }
        cancelLoading()
        subject = newSubject
        if let newSubject, isFollowing {
            load(newSubject, after: newSubject.isMedia ? Self.mediaFollowDelay : Self.followDelay)
            return
        }
        panel?.orderOut(nil)
        if let newSubject, AppSettings.showsImagePreviews(), newSubject.isImage {
            load(newSubject, after: Self.automaticDelay)
        }
    }

    /// Space was pressed. Returns `false` if there is no file to preview.
    func toggle() -> Bool {
        guard let subject else { return false }
        if isFollowing || panel?.isVisible == true {
            isFollowing = false
            cancelLoading()
            panel?.orderOut(nil)
        } else {
            isFollowing = true
            cancelLoading()
            load(subject)
        }
        return true
    }

    /// The popup closed.
    func close() {
        cancelLoading()
        panel?.orderOut(nil)
        subject = nil
        rootMenu = nil
        isFollowing = false
        keepCopy(nil)
    }

    // MARK: Loading

    private func load(_ subject: Subject, after delay: TimeInterval) {
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.load(subject)
            }
        }
        self.timer = timer
        // Common modes include the one menu tracking runs in.
        RunLoop.main.add(timer, forMode: .common)
    }

    /// Also stops the video or sound that is playing.
    private func cancelLoading() {
        generation += 1
        player?.stop()
        player = nil
        timer?.invalidate()
        timer = nil
        if let request {
            QLThumbnailGenerator.shared.cancel(request)
        }
        request = nil
    }

    private func load(_ subject: Subject) {
        switch subject {
        case .item(let url, _):
            if url.isCloudPlaceholder {
                showIcon(of: subject)
            } else {
                loadThumbnail(of: url, for: subject)
            }
        case .archiveFile(let file):
            if let extractedCopy, extractedCopy.key == subject.previewKey {
                loadThumbnail(of: extractedCopy.url, for: subject)
            } else if let size = file.archive.fileSize(at: file.path), size <= Self.maxExtractedSize {
                extract(file, for: subject)
            } else {
                showIcon(of: subject)
            }
        }
    }

    private func extract(_ file: ArchiveFile, for subject: Subject) {
        let current = generation
        ArchiveFileExtractor.extractForPreview(file) { [weak self] copy in
            guard let self, self.generation == current else {
                copy.map(ArchiveFileExtractor.deletePreviewCopy)
                return
            }
            guard let copy else {
                self.showIcon(of: subject)
                return
            }
            self.keepCopy((subject.previewKey, copy))
            self.loadThumbnail(of: copy, for: subject)
        }
    }

    /// Replaces the kept copy and deletes the previous one, which is no longer shown or played.
    private func keepCopy(_ copy: (key: [UInt8], url: URL)?) {
        if let extractedCopy {
            ArchiveFileExtractor.deletePreviewCopy(extractedCopy.url)
        }
        extractedCopy = copy
    }

    private func loadThumbnail(of url: URL, for subject: Subject) {
        let current = generation
        let scale = Self.pointerScreen?.backingScaleFactor ?? 2
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: subject.isSound ? Self.maxSoundImageSize : Self.maxImageSize,
            scale: scale,
            representationTypes: .thumbnail
        )
        self.request = request
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] thumbnail, _ in
            let image = thumbnail?.cgImage
            MainRunLoop.perform {
                guard let self, self.generation == current else { return }
                self.request = nil
                if let image {
                    let size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
                    self.show(NSImage(cgImage: image, size: size), name: subject.name)
                } else {
                    self.showIcon(of: subject)
                }
                if subject.isMedia {
                    self.play(url)
                }
            }
        }
    }

    private func showIcon(of subject: Subject) {
        show(subject.icon.resized(to: Self.iconSize), name: subject.name)
    }

    /// Plays the file in the panel, which already shows its picture. The picture stays if macOS
    /// cannot play the file.
    private func play(_ url: URL) {
        let current = generation
        PreviewMediaPlayer.load(url) { [weak self] media in
            guard let self, let media, self.generation == current, let panel = self.panel else { return }
            let player = PreviewMediaPlayer(media)
            self.player = player
            self.place(panel, size: panel.showPlayback(
                of: player.player,
                videoSize: media.videoSize.map { $0.scaledDown(toFit: Self.maxImageSize) },
                duration: media.duration
            ))
            player.play { [weak panel] time in
                panel?.updatePlayback(time: time)
            }
        }
    }

    // MARK: Panel

    private func show(_ image: NSImage, name: String) {
        let panel = panel ?? PreviewPanel()
        self.panel = panel
        place(panel, size: panel.setContent(image: image, name: name))
    }

    private func place(_ panel: PreviewPanel, size: CGSize) {
        guard let screen = Self.pointerScreen else { return }
        let pointer = NSEvent.mouseLocation
        panel.setFrame(
            PreviewPanelLayout.frame(
                size: size,
                menuSpan: menuSpan() ?? pointer.x...pointer.x,
                pointerY: pointer.y,
                screen: screen.visibleFrame
            ),
            display: true
        )
        panel.orderFrontRegardless()
    }

    private static var pointerScreen: NSScreen? {
        let pointer = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main
    }

    /// Horizontal extent of this app's open menus, or `nil` if their windows are not found.
    private func menuSpan() -> ClosedRange<CGFloat>? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let frames = list.compactMap { window -> CGRect? in
            guard window[kCGWindowOwnerPID as String] as? pid_t == getpid(),
                  window[kCGWindowLayer as String] as? Int == NSWindow.Level.popUpMenu.rawValue,
                  window[kCGWindowNumber as String] as? Int != panel?.windowNumber,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary
            else { return nil }
            return CGRect(dictionaryRepresentation: bounds)
        }
        // The list runs from front to back, so the root menu is last.
        guard let root = frames.last, let menuWidth = rootMenu?.size.width else { return nil }
        // On macOS 27 a menu's window has a wide transparent margin around the menu.
        let margin = max(0, (root.width - menuWidth) / 2)
        let minX = frames.map(\.minX).min()! + margin
        let maxX = frames.map(\.maxX).max()! - margin
        return minX <= maxX ? minX...maxX : nil
    }
}

private extension ItemContextMenu.Subject {
    /// Bytes, because an archive can hold names that differ only in their Unicode normalization, which
    /// equal strings would not tell apart.
    var previewKey: [UInt8] {
        switch self {
        case .item(let url, _): Array(url.path.utf8)
        case .archiveFile(let file): Array((file.archive.url.path + "\0" + file.path).utf8)
        }
    }

    var name: String {
        switch self {
        case .item(let url, _): FileManager.default.displayName(atPath: url.path)
        case .archiveFile(let file): file.name
        }
    }

    private var type: UTType? {
        switch self {
        case .item(let url, _): UTType(filenameExtension: url.pathExtension)
        case .archiveFile(let file): file.typeIdentifier.flatMap(UTType.init)
        }
    }

    var isImage: Bool {
        type?.conforms(to: .image) == true
    }

    var isSound: Bool {
        type?.conforms(to: .audio) == true
    }

    /// Videos and sounds. Playlists are neither, so a preview never loads what they point to.
    var isMedia: Bool {
        isSound || type?.conforms(to: .movie) == true
    }

    @MainActor var icon: NSImage {
        switch self {
        case .item(let url, _): NSWorkspace.shared.icon(forFile: url.path)
        case .archiveFile: NSWorkspace.shared.icon(for: type ?? .data)
        }
    }
}

private extension CGSize {
    func scaledDown(toFit limit: CGSize) -> CGSize {
        let scale = min(1, limit.width / width, limit.height / height)
        return CGSize(width: (width * scale).rounded(), height: (height * scale).rounded())
    }
}
