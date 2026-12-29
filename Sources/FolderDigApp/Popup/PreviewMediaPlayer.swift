// MARK: - PreviewMediaPlayer.swift
// Plays one video or sound for the preview beside the popup menu. It uses run loop timers and
// `MainRunLoop` instead of the main queue, which may be blocked while the menu is open.

import AVFoundation

@MainActor
final class PreviewMediaPlayer {
    /// What the preview needs to know about a file before it plays.
    struct Media: Sendable {
        let asset: AVURLAsset
        let duration: TimeInterval
        /// `nil` for sounds.
        let videoSize: CGSize?
    }

    let player: AVPlayer
    private var timer: Timer?

    private static let updateInterval: TimeInterval = 0.1

    init(_ media: Media) {
        player = AVPlayer(playerItem: AVPlayerItem(asset: media.asset))
    }

    /// Reads the file in the background. `completion` gets `nil` if macOS cannot play it.
    static func load(_ url: URL, completion: @escaping @MainActor @Sendable (Media?) -> Void) {
        Task.detached(priority: .userInitiated) {
            let media = await media(at: url)
            MainRunLoop.perform { completion(media) }
        }
    }

    private nonisolated static func media(at url: URL) async -> Media? {
        // The file may come from anywhere: do not follow references to media data in other files.
        let asset = AVURLAsset(url: url, options: [
            AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue,
        ])
        guard let (isPlayable, duration) = try? await asset.load(.isPlayable, .duration),
              isPlayable, duration.seconds.isFinite, duration.seconds > 0
        else { return nil }
        return Media(asset: asset, duration: duration.seconds, videoSize: await videoSize(of: asset))
    }

    private nonisolated static func videoSize(of asset: AVURLAsset) async -> CGSize? {
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (size, transform) = try? await track.load(.naturalSize, .preferredTransform)
        else { return nil }
        // The transform turns videos recorded in portrait orientation.
        let frame = CGRect(origin: .zero, size: size).applying(transform)
        return frame.width >= 1 && frame.height >= 1 ? frame.size : nil
    }

    /// Plays the file once and reports the position while it does.
    func play(onProgress: @escaping @MainActor (TimeInterval) -> Void) {
        let timer = Timer(timeInterval: Self.updateInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                onProgress(self.player.currentTime().seconds)
            }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
        player.play()
    }

    /// Stops for good and lets go of the file.
    func stop() {
        timer?.invalidate()
        timer = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
    }
}
