import AVKit
import LibraryKit
import OSLog
import SwiftUI

/// A video of the library, played where the editor's canvas shows a photo: stepping through the
/// library with the arrow keys goes through photos and videos alike. For looking only: nothing of
/// a video is edited.
///
/// The video's thumbnail shows until the player has something to draw, as a photo's does while it
/// is decoded. The video doesn't start by itself: the space bar or the player's button plays it,
/// so going through a library with the arrow keys stays silent.
struct VideoViewer: View {
    let source: any LibrarySource
    let asset: LibraryAsset

    @State private var playback = VideoPlayback()
    @State private var poster: CGImage?
    @State private var viewSize = CGSize.zero
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        ZStack {
            Color.black
            if let poster, !playback.isReady {
                Image(decorative: poster, scale: displayScale)
                    .resizable()
                    .scaledToFit()
            }
            QuietPlayerView(player: playback.player)
                .opacity(playback.isReady ? 1 : 0)
            if let failure = playback.failure {
                ContentUnavailableView("Couldn't Play the Video", systemImage: "exclamationmark.triangle", description: Text(failure))
                    .environment(\.colorScheme, .dark)
            } else if !playback.isReady {
                ProgressView()
                    .controlSize(.small)
                    .padding(8)
                    .background(.regularMaterial, in: .circle)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(16)
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { viewSize = $0 }
        .background(playShortcut)
        .task(id: asset.id) { await playback.show(asset, in: source) }
        // Apart from the player's task: the thumbnail must not wait for the video, nor the video for it.
        .task(id: asset.id) {
            poster = nil
            let side = max(viewSize.width, viewSize.height, 640) * displayScale
            let image = await source.thumbnail(for: asset, pixelSize: CGSize(width: side, height: side), fit: .fit)
            if !Task.isCancelled {
                poster = image
            }
        }
        .onDisappear { playback.stop() }
    }

    /// The space bar plays and pauses, as in Photos and Quick Look. A shortcut of the view rather
    /// than the player's own key: the player never takes the focus (`QuietPlayerView`).
    private var playShortcut: some View {
        Button("") { playback.togglePlaying() }
            .keyboardShortcut(.space, modifiers: [])
            .hidden()
            .frame(width: 0, height: 0)
    }
}

/// The player of the video on screen and how far it is from showing it. One player for the stay:
/// stepping to another video replaces its item.
@MainActor
@Observable
final class VideoPlayback {
    @ObservationIgnored let player = AVPlayer()
    /// True once the player can draw the video on screen.
    private(set) var isReady = false
    /// Why the video can't be played, to show in its place.
    private(set) var failure: String?

    @ObservationIgnored private var observation: NSKeyValueObservation?
    /// The number of the video asked for last: an answer about an earlier one is dropped.
    @ObservationIgnored private var generation = 0
    private let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "VideoPlayback")

    /// Asks the source for the video and hands it to the player, paused at its start.
    func show(_ asset: LibraryAsset, in source: any LibrarySource) async {
        stop()
        let asked = generation
        let start = ContinuousClock.now
        let item = await source.playerItem(for: asset)
        guard asked == generation, !Task.isCancelled else { return }
        guard let item else {
            failure = "The library didn't give the video."
            return
        }
        // Key-value observing calls back on the thread the value changed on.
        observation = item.observe(\.status, options: [.initial, .new]) { @Sendable [weak self] item, _ in
            let status = item.status
            let reason = item.error?.localizedDescription
            Task { @MainActor in self?.statusChanged(to: status, reason: reason, generation: asked, since: start) }
        }
        player.replaceCurrentItem(with: item)
    }

    func togglePlaying() {
        guard isReady else { return }
        if player.timeControlStatus == .paused {
            // Played to its end, a video plays again from its start.
            if let item = player.currentItem, item.duration.isNumeric, item.currentTime() >= item.duration {
                player.seek(to: .zero)
            }
            player.play()
        } else {
            player.pause()
        }
    }

    /// Stops the video and lets go of it.
    func stop() {
        generation += 1
        observation = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        isReady = false
        failure = nil
    }

    private func statusChanged(to status: AVPlayerItem.Status, reason: String?, generation asked: Int, since start: ContinuousClock.Instant) {
        guard asked == generation else { return }
        switch status {
        case .readyToPlay:
            guard !isReady else { return }
            isReady = true
            logger.notice("Video ready to play in \((ContinuousClock.now - start).formatted(.units(allowed: [.milliseconds])), privacy: .public)")
        case .failed:
            failure = reason ?? "The video can't be read."
            logger.error("Video failed: \(reason ?? "no reason given", privacy: .public)")
        default:
            break
        }
    }
}

/// AVKit's player view with its controls, which never takes the keyboard: the arrow keys go on
/// stepping through the library and the space bar is the viewer's. SwiftUI's `VideoPlayer` makes
/// the same view but lets it become the first responder at a click, after which it keeps the keys.
private struct QuietPlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context _: Context) -> AVPlayerView {
        let view = KeylessPlayerView()
        view.controlsStyle = .floating
        view.videoGravity = .resizeAspect
        view.showsFullScreenToggleButton = false
        view.allowsPictureInPicturePlayback = false
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context _: Context) {
        if view.player !== player {
            view.player = player
        }
    }

    private final class KeylessPlayerView: AVPlayerView {
        override var acceptsFirstResponder: Bool {
            false
        }
    }
}
