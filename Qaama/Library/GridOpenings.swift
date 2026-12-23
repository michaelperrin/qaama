import CoreGraphics
import LibraryKit
import RenderEngine

/// A photo opened from the grid: the thumbnail its cell showed and where that thumbnail was in the
/// window. The editor grows it from there to the photo's place (`PhotoOpeningOverlay`).
struct PhotoOpening {
    let assetID: LibraryAsset.ID
    let image: CGImage
    /// The photo's rectangle as the cell drew it, in SwiftUI's global space (the window).
    let frame: CGRect
    /// When the photo was asked for, to log how long the editor took to show up.
    let askedAt: ContinuousClock.Instant
    /// The flight that takes the thumbnail to the canvas; nil until it takes off.
    var flight: PhotoFlightOverlay.FlightID?

    /// The thumbnail as the editor shows it while the original decodes.
    var softened: CGImage? {
        PhotoFlightOverlay.softened(image, radius: Double(max(image.width, image.height)) / 150)
    }

    /// Where a canvas laid out at `canvas` draws the photo at Fit, which a photo opens at: the
    /// thumbnail's shape (the edited photo's), centered.
    func landing(inCanvas canvas: CGRect) -> CGRect {
        let imageSize = CGSize(width: image.width, height: image.height)
        let scale = CanvasRenderer.fitScale(imageSize: imageSize, in: canvas.size)
        let fitted = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(x: canvas.midX - fitted.width / 2, y: canvas.midY - fitted.height / 2, width: fitted.width, height: fitted.height)
    }
}

/// The photos the grid has on screen, with the thumbnail each cell shows and where it is in the
/// window: what a photo opened from the grid starts from (`opening(for:)`). Filled by the cells
/// as they lay out, load and go: a plain object, which a scroll must not turn into a grid update.
/// It holds only what the cells hold already, and nothing once the grid is gone.
@MainActor
final class GridOpenings {
    private struct Cell {
        /// The cell that last laid out at this row: one that went may tell so after another took
        /// its row (see `GridCellPlace`).
        var owner: GridCellPlace.ID?
        var assetID: LibraryAsset.ID?
        var image: CGImage?
        var frame: CGRect?
    }

    /// By row of the listing: a cell keeps its row while it changes photo (the listing changed).
    private var cells: [Int: Cell] = [:]

    func cellDidLayout(_ index: Int, photoFrame: CGRect, cell: GridCellPlace.ID) {
        cells[index, default: Cell()].frame = photoFrame
        cells[index]?.owner = cell
    }

    func cellDidShow(_ image: CGImage, of assetID: LibraryAsset.ID, at index: Int) {
        cells[index, default: Cell()].assetID = assetID
        cells[index]?.image = image
    }

    func cellDidDisappear(_ index: Int, cell: GridCellPlace.ID) {
        guard cells[index]?.owner == cell else { return }
        cells[index] = nil
    }

    /// Where the photo starts from when it is opened; nil when it isn't on screen with its thumbnail.
    func opening(for assetID: LibraryAsset.ID) -> PhotoOpening? {
        guard let cell = cells.values.first(where: { $0.assetID == assetID }),
              let image = cell.image, let frame = cell.frame, frame.width > 0, frame.height > 0 else { return nil }
        return PhotoOpening(assetID: assetID, image: image, frame: frame, askedAt: .now)
    }
}
