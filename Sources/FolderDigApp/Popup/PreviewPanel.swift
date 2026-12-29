// MARK: - PreviewPanel.swift

import AppKit
import AVFoundation

/// A panel with a picture or video, the file name and, during playback, the position. It never takes
/// the focus or the mouse, so the menu keeps tracking.
final class PreviewPanel: NSPanel {
    private let imageView = NSImageView()
    private let playerView = PlayerView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let progressBar = NSProgressIndicator()
    private let elapsedLabel = NSTextField(labelWithString: "")
    private let durationLabel = NSTextField(labelWithString: "")
    private var duration: TimeInterval = 0

    private static let padding: CGFloat = 12
    private static let labelHeight: CGFloat = 18
    private static let minContentWidth: CGFloat = 160
    private static let minPlaybackWidth: CGFloat = 240
    private static let timeWidth: CGFloat = 52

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
        progressBar.isIndeterminate = false
        progressBar.controlSize = .small
        progressBar.minValue = 0
        for label in [elapsedLabel, durationLabel] {
            label.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
            label.textColor = .secondaryLabelColor
        }
        durationLabel.alignment = .right
        for view in [imageView, playerView, nameLabel, progressBar, elapsedLabel, durationLabel] {
            background.addSubview(view)
        }
        contentView = background
    }

    /// Shows a still picture and returns the size the panel needs for it.
    func setContent(image: NSImage, name: String) -> CGSize {
        imageView.image = image
        nameLabel.stringValue = name
        playerView.playerLayer.player = nil
        return layOut(contentSize: image.size, showsPlayback: false)
    }

    /// Adds the position and, for a video (`videoSize`), the moving picture to the current content.
    /// Returns the size the panel needs.
    func showPlayback(of player: AVPlayer, videoSize: CGSize?, duration: TimeInterval) -> CGSize {
        self.duration = duration
        progressBar.maxValue = duration
        durationLabel.stringValue = timeText(duration)
        updatePlayback(time: 0)
        // The still picture stays behind the video until its first frame is ready.
        playerView.playerLayer.player = videoSize == nil ? nil : player
        return layOut(contentSize: videoSize ?? imageView.image?.size ?? .zero, showsPlayback: true)
    }

    /// The player reports NaN while it has no valid position; formatting that would crash.
    func updatePlayback(time: TimeInterval) {
        guard time.isFinite else { return }
        let time = min(max(time, 0), duration)
        progressBar.doubleValue = time
        elapsedLabel.stringValue = timeText(time)
    }

    private func layOut(contentSize: CGSize, showsPlayback: Bool) -> CGSize {
        let padding = Self.padding, labelHeight = Self.labelHeight, timeWidth = Self.timeWidth
        let width = max(contentSize.width, showsPlayback ? Self.minPlaybackWidth : Self.minContentWidth)
        var y = padding
        for view in [progressBar, elapsedLabel, durationLabel] {
            view.isHidden = !showsPlayback
        }
        if showsPlayback {
            elapsedLabel.frame = CGRect(x: padding, y: y, width: timeWidth, height: labelHeight)
            durationLabel.frame = CGRect(
                x: padding + width - timeWidth, y: y, width: timeWidth, height: labelHeight
            )
            progressBar.frame = CGRect(
                x: padding + timeWidth, y: y, width: width - timeWidth * 2, height: labelHeight
            )
            y += labelHeight + padding / 2
        }
        nameLabel.frame = CGRect(x: padding, y: y, width: width, height: labelHeight)
        y += labelHeight + padding
        imageView.frame = CGRect(x: padding, y: y, width: width, height: contentSize.height)
        playerView.frame = imageView.frame
        return CGSize(width: width + padding * 2, height: y + contentSize.height + padding)
    }

    private func timeText(_ time: TimeInterval) -> String {
        Duration.seconds(time.rounded(.down)).formatted(
            .time(pattern: duration >= 3600 ? .hourMinuteSecond : .minuteSecond)
        )
    }
}

private final class PlayerView: NSView {
    let playerLayer = AVPlayerLayer()

    init() {
        super.init(frame: .zero)
        layer = playerLayer
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }
}
