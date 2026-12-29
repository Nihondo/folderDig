// MARK: - PreviewPanelController.swift
// Shows a still preview of the highlighted file beside the open popup menu. Space turns it on and off;
// while it is on, it follows the highlighted file. Optionally, images are shown without a key press
// once the pointer rests on them. The menu keeps all input, so the preview cannot be scrolled; the
// Quick Look command (QuickLookPresenter) opens the full panel.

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
    /// Copies of files inside archives, kept until the popup closes.
    private var extractedCopies: [String: URL] = [:]
    private var panel: PreviewPanel?

    private static let maxImageSize = CGSize(width: 480, height: 480)
    private static let iconSize = CGSize(width: 128, height: 128)
    /// Larger files inside archives show their icon only.
    private static let maxExtractedSize: UInt64 = 100 << 20
    /// Keeps files that the pointer only passes from being loaded.
    private static let followDelay: TimeInterval = 0.1
    private static let automaticDelay: TimeInterval = 0.3

    // MARK: Input from the popup

    /// The highlight moved to a file, or to something without a preview (`nil`).
    func highlight(_ newSubject: Subject?, in menu: NSMenu?) {
        rootMenu = menu
        guard newSubject?.previewKey != subject?.previewKey else { return }
        cancelLoading()
        subject = newSubject
        if let newSubject, isFollowing {
            load(newSubject, after: Self.followDelay)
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
        extractedCopies.values.forEach(ArchiveFileExtractor.deletePreviewCopy)
        extractedCopies.removeAll()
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

    private func cancelLoading() {
        generation += 1
        timer?.invalidate()
        timer = nil
        if let request {
            QLThumbnailGenerator.shared.cancel(request)
        }
        request = nil
    }

    private func load(_ subject: Subject) {
        switch subject {
        case .item(let url):
            if url.isCloudPlaceholder {
                showIcon(of: subject)
            } else {
                loadThumbnail(of: url, for: subject)
            }
        case .archiveFile(let file):
            if let copy = extractedCopies[subject.previewKey] {
                loadThumbnail(of: copy, for: subject)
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
            self.extractedCopies[subject.previewKey] = copy
            self.loadThumbnail(of: copy, for: subject)
        }
    }

    private func loadThumbnail(of url: URL, for subject: Subject) {
        let current = generation
        let scale = Self.pointerScreen?.backingScaleFactor ?? 2
        let request = QLThumbnailGenerator.Request(
            fileAt: url, size: Self.maxImageSize, scale: scale, representationTypes: .thumbnail
        )
        self.request = request
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] thumbnail, _ in
            let image = thumbnail?.cgImage
            MainRunLoop.perform {
                guard let self, self.generation == current else { return }
                self.request = nil
                guard let image else {
                    self.showIcon(of: subject)
                    return
                }
                let size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
                self.show(NSImage(cgImage: image, size: size), name: subject.name)
            }
        }
    }

    private func showIcon(of subject: Subject) {
        show(subject.icon.resized(to: Self.iconSize), name: subject.name)
    }

    // MARK: Panel

    private func show(_ image: NSImage, name: String) {
        guard let screen = Self.pointerScreen else { return }
        let panel = panel ?? PreviewPanel()
        self.panel = panel
        let size = panel.setContent(image: image, name: name)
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
    var previewKey: String {
        switch self {
        case .item(let url): url.path
        case .archiveFile(let file): file.archive.url.path + "\0" + file.path
        }
    }

    var name: String {
        switch self {
        case .item(let url): FileManager.default.displayName(atPath: url.path)
        case .archiveFile(let file): file.name
        }
    }

    private var type: UTType? {
        switch self {
        case .item(let url): UTType(filenameExtension: url.pathExtension)
        case .archiveFile(let file): file.typeIdentifier.flatMap(UTType.init)
        }
    }

    var isImage: Bool {
        type?.conforms(to: .image) == true
    }

    @MainActor var icon: NSImage {
        switch self {
        case .item(let url): NSWorkspace.shared.icon(forFile: url.path)
        case .archiveFile: NSWorkspace.shared.icon(for: type ?? .data)
        }
    }
}

/// A panel with an image and a file name. It never takes the focus or the mouse, so the menu keeps tracking.
private final class PreviewPanel: NSPanel {
    private let imageView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")

    private static let padding: CGFloat = 12
    private static let labelHeight: CGFloat = 18
    private static let minContentWidth: CGFloat = 160

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = .popUpMenu
        ignoresMouseEvents = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let background = NSVisualEffectView()
        background.material = .menu
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 12
        background.layer?.masksToBounds = true
        imageView.imageScaling = .scaleProportionallyDown
        nameLabel.alignment = .center
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.font = .menuFont(ofSize: 0)
        background.addSubview(imageView)
        background.addSubview(nameLabel)
        contentView = background
    }

    /// Lays out the content and returns the size the panel needs for it.
    func setContent(image: NSImage, name: String) -> CGSize {
        imageView.image = image
        nameLabel.stringValue = name
        let padding = Self.padding
        let width = max(image.size.width, Self.minContentWidth)
        nameLabel.frame = CGRect(x: padding, y: padding, width: width, height: Self.labelHeight)
        imageView.frame = CGRect(
            x: padding, y: padding * 2 + Self.labelHeight, width: width, height: image.size.height
        )
        return CGSize(width: width + padding * 2, height: image.size.height + Self.labelHeight + padding * 3)
    }
}
