import EditorKit
import OSLog
import SwiftUI

/// The end of a photo's flight from the grid into the editor (`PhotoFlightOverlay`): the editor
/// tells where its canvas is as it lays out, for the photo to land where the canvas will draw it
/// (`canvasDidLayout`), and once the photo has landed and the canvas has drawn it, the flying
/// copy fades into the canvas (`run`).
///
/// Meanwhile the session doesn't settle: settling builds the adjustments inspector (about 150 ms
/// of the main actor), which would hold up the fade.
@MainActor
struct PhotoOpeningHandoff {
    let opening: PhotoOpening
    let session: EditorSession
    let flight: PhotoFlightOverlay

    private static let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "PhotoOpeningHandoff")
    private static let fade = 0.12
    /// After this long without the photo, the indicator joins the softened thumbnail.
    private static let progressDelay = Duration.seconds(1)

    /// Sends the photo to its place in the canvas, laid out at `canvas` (the window's points).
    func canvasDidLayout(_ canvas: CGRect) {
        guard isUnderWay, canvas.width > 0, canvas.height > 0 else { return }
        flight.fly(to: opening.landing(inCanvas: canvas))
        flight.moveBackdrop(to: canvas)
    }

    /// Waits for the photo to land and the canvas to draw it, then lets the canvas show. Call from
    /// a task of the editor's view: leaving the editor cancels it, which takes the flying copy away
    /// too, unless it is on its way back to the grid by then (another flight, `PhotoLanding`'s).
    func run() async {
        session.holdsSettling = true
        defer { session.holdsSettling = false }
        await flight.waitUntilLanded()
        let landed = ContinuousClock.now
        Self.logger.notice("Landed \(opening.assetID, privacy: .public) \((landed - opening.askedAt).formatted(.units(allowed: [.milliseconds])), privacy: .public) after it was asked for")
        while !isOver, !Task.isCancelled, isUnderWay {
            if ContinuousClock.now - landed > Self.progressDelay {
                flight.showProgress("Opening original…")
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        guard isUnderWay else { return }
        flight.finish(fade: Self.fade)
    }

    /// True while the overlay shows this opening, not a flight begun since.
    private var isUnderWay: Bool {
        opening.flight != nil && flight.current == opening.flight
    }

    /// True once the canvas has drawn the photo (or failed to open it), or shows another photo.
    private var isOver: Bool {
        session.drawnAssetID == opening.assetID || session.model.assetID != opening.assetID
    }
}
