import AppKit
import LibraryKit
import OSLog
import RenderEngine
import SwiftUI

/// The photo going between the grid and the editor of one library: the flight itself
/// (`PhotoFlightOverlay`, shared by both ways), what the editor tells of its canvas, and the way
/// back into the grid when the editor closes.
///
/// Going back: closing takes a picture of the canvas, shows it over the canvas and hides the canvas
/// itself (`begin`, `hidesCanvas`), so that the grid shows from the first frame of the flight: it
/// is under the editor, where it was. The photo flies to its cell when that cell is on screen,
/// which is left out of the grid meanwhile (`hiddenAssetID`). When the editor stepped to a photo
/// the grid doesn't show, the grid goes to it and tells where the cell is once it is laid out
/// (`cellDidLayout`) and has its thumbnail (`cellDidShow`). The editor itself is taken away in a
/// later turn of the main thread, while the photo flies (`LibraryContentView.closeEditor`).
/// Left before the canvas drew the photo (an original slow to come from iCloud), the thumbnail
/// that stands in for it flies back instead.
/// Only `hiddenAssetID` and `hidesCanvas` are observed: cells report here on every layout, and
/// only the photo's own cell counts.
@MainActor
@Observable
final class PhotoLanding {
    private static let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "PhotoLanding")
    /// The longer side of the picture taken of the canvas, in pixels: enough for a photo filling a
    /// large window, little enough to be made at once (5 to 7 ms measured).
    private static let maximumPixels: CGFloat = 2048
    /// How long the photo waits for its cell to tell where it is, then for its thumbnail.
    private static let cellWait = Duration.milliseconds(600)
    private static let thumbnailWait = Duration.milliseconds(400)
    /// The photo's fade into its cell, which shows the same picture underneath.
    private static let handOver = 0.1
    /// The corners of a thumbnail in the grid (`AssetThumbnailView`).
    static let cellCornerRadius: CGFloat = 6

    @ObservationIgnored let flight = PhotoFlightOverlay()
    /// Where the editor's canvas is in the window, as it last laid out: where the next photo opened
    /// is headed before the editor has laid out.
    @ObservationIgnored var canvasFrame: CGRect = .zero

    /// The photo the grid leaves out while it flies to its cell.
    private(set) var hiddenAssetID: LibraryAsset.ID?
    /// True from the moment the editor is asked to close until it is gone: its canvas shows
    /// nothing, and the grid under it, transparent until then, shows. Read only by the two modifiers
    /// that do so (`LeavingCanvas`, `HiddenUnderEditor`), so that it costs the main thread a few
    /// milliseconds, not the turn that removes the editor.
    private(set) var hidesCanvas = false
    @ObservationIgnored private var row: Int?
    @ObservationIgnored private var cellHasImage = false
    @ObservationIgnored private var cellFrame: CGRect?
    @ObservationIgnored private var watching: Task<Void, Never>?

    /// Takes a picture of the canvas, hides the canvas and starts the photo's way back to its
    /// cell, at `row` of the listing: towards `cell`, where the grid shows it now, or once the cell
    /// tells where it is. All of it shows at the end of this turn of the main thread, together.
    /// `opening` is what the photo was opened from while the canvas hasn't drawn it.
    /// False, with nothing left flying, when there is nothing to show of the photo, it is no longer
    /// listed, or there is no window to fly over.
    @discardableResult
    func begin(assetID: LibraryAsset.ID, row: Int?, renderer: CanvasRenderer?, opening: PhotoOpening?, displayScale: CGFloat,
               cell: CGRect?, in window: NSWindow?) -> Bool
    {
        end()
        guard let window, let row, canvasFrame.width > 0, canvasFrame.height > 0,
              let picture = opening.map(standIn) ?? canvasPicture(of: assetID, renderer: renderer, displayScale: displayScale)
        else {
            // The photo flown in from the grid may still be there, waiting for the canvas.
            flight.finish(fade: Self.handOver)
            return false
        }
        // No black behind the photo: the canvas goes at once, and what is behind is the grid.
        flight.begin(in: window, image: picture.image, from: picture.frame, backdrop: nil,
                     ends: PhotoFlightOverlay.Ends(cornerRadius: (0, Self.cellCornerRadius), endImage: picture.endImage, backdropFadesIn: false))
        hiddenAssetID = assetID
        hidesCanvas = true
        self.row = row
        if let cell {
            // The cell is there with its thumbnail: nothing to wait for but the flight.
            cellFrame = cell
            cellHasImage = true
            flight.fly(to: cell)
        }
        let closedAt = ContinuousClock.now
        watching = Task { [weak self] in await self?.land(closedAt: closedAt) }
        return true
    }

    /// What flies back: a picture, where it is in the window, and the one it turns into on its way.
    private struct Picture {
        let image: CGImage
        let frame: CGRect
        var endImage: CGImage?
    }

    /// What the canvas shows; nil when it shows nothing.
    private func canvasPicture(of assetID: LibraryAsset.ID, renderer: CanvasRenderer?, displayScale: CGFloat) -> Picture? {
        guard let renderer, let drawn = Self.photoRect(of: renderer, inViewOfSize: canvasFrame.size) else { return nil }
        let start = ContinuousClock.now
        let pixels = min(Self.maximumPixels, max(drawn.width, drawn.height) * displayScale)
        guard let image = renderer.snapshot(maxPixelSize: pixels) else { return nil }
        Self.logger.notice("Took the canvas of \(assetID, privacy: .public) at \(image.width)x\(image.height) in \((ContinuousClock.now - start).formatted(.units(allowed: [.milliseconds])), privacy: .public)")
        return Picture(image: image, frame: drawn.offsetBy(dx: canvasFrame.minX, dy: canvasFrame.minY))
    }

    /// The softened thumbnail shown until the canvas draws, which turns sharp again on its way.
    private func standIn(for opening: PhotoOpening) -> Picture {
        Picture(image: opening.softened ?? opening.image, frame: opening.landing(inCanvas: canvasFrame), endImage: opening.image)
    }

    /// The editor is gone, or another one opens: its canvas hides nothing any more.
    func canvasLeft() {
        hidesCanvas = false
    }

    /// Where the canvas draws the photo, in the canvas's points; the whole photo when it is zoomed in,
    /// as it would be drawn at Fit: what flies back is the whole photo.
    private static func photoRect(of renderer: CanvasRenderer, inViewOfSize size: CGSize) -> CGRect? {
        guard let rect = renderer.imageRect(inViewOfSize: size) else { return nil }
        guard renderer.zoom > 1 else { return rect }
        let fitted = CGSize(width: rect.width / renderer.zoom, height: rect.height / renderer.zoom)
        return CGRect(x: (size.width - fitted.width) / 2, y: (size.height - fitted.height) / 2, width: fitted.width, height: fitted.height)
    }

    /// The photo's rectangle in its cell, in the window (`frame(in: .global)`), as the cell lays out.
    func cellDidLayout(_ index: Int, photoFrame: CGRect) {
        guard index == row, hiddenAssetID != nil, photoFrame != cellFrame else { return }
        cellFrame = photoFrame
        flight.fly(to: photoFrame)
    }

    func cellDidShow(at index: Int) {
        guard index == row else { return }
        cellHasImage = true
    }

    /// Lets the photo fly to its cell, then hands over to the cell once it has its thumbnail. A cell
    /// that doesn't come (the photo is off the listing) lets the photo fade where it is.
    private func land(closedAt: ContinuousClock.Instant) async {
        let deadline = closedAt + Self.cellWait
        while cellFrame == nil, ContinuousClock.now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(10))
        }
        guard !Task.isCancelled else { return }
        guard cellFrame != nil else {
            Self.logger.notice("No cell for the photo after \(Self.cellWait.formatted(.units(allowed: [.milliseconds])), privacy: .public): fading")
            flight.finish(fade: Self.handOver)
            hiddenAssetID = nil
            return
        }
        Self.logger.notice("Cell of the photo in place \((ContinuousClock.now - closedAt).formatted(.units(allowed: [.milliseconds])), privacy: .public) after closing")
        await flight.waitUntilLanded()
        let landed = ContinuousClock.now
        while !cellHasImage, ContinuousClock.now - landed < Self.thumbnailWait, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(10))
        }
        guard !Task.isCancelled else { return }
        // The cell first, under the photo, which then fades into it.
        hiddenAssetID = nil
        flight.finish(fade: Self.handOver)
    }

    /// Forgets the way back under way: the cell shows itself again.
    func end() {
        watching?.cancel()
        watching = nil
        hiddenAssetID = nil
        row = nil
        cellHasImage = false
        cellFrame = nil
    }
}
