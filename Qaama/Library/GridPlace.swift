import LibraryKit
import SwiftUI

/// Where a grid is scrolled, told by a photo and where it shows: what the grid that later takes its
/// place needs to open on the same photos.
struct GridPlace: Equatable {
    /// The photo, and the row it had: the row is where it most likely still is, the identifier
    /// finds it when the listing changed in between.
    var assetID: LibraryAsset.ID
    var row: Int
    /// How far the top of its thumbnail is under the top of the grid's visible area; nil to show
    /// the photo in the middle of it.
    var top: CGFloat?
    /// The photo's date, which finds the photos around it when it is no longer listed: for a place
    /// kept from one launch to the next.
    var date: Date?
}

extension GridPlace {
    /// The end of the listing, whatever photo is last when the grid gets there: where a listing
    /// with the newest photos last opens.
    static let end = GridPlace(assetID: "", row: .max, top: nil)

    var isEnd: Bool {
        self == .end
    }

    /// The first photo at the top, whatever photo it is when the grid gets there.
    static let start = GridPlace(assetID: "", row: 0, top: 0)

    /// The place the app was left at.
    init(_ last: LastLibrary.Place) {
        self.init(assetID: last.assetID, row: last.row, top: last.top.map { CGFloat($0) }, date: last.date)
    }

    /// The place to open `library` on next time.
    func kept(for library: LibrarySelection) -> LastLibrary.Place {
        LastLibrary.Place(library: library, assetID: assetID, row: row, top: top.map { Double($0) }, date: date)
    }
}

/// Keeps where a grid was for the grid that takes its place. A grid doesn't outlive what replaces
/// it (another library, the viewer of a card's photos), and one made anew starts at the top:
/// measured with a probe, a scroll view put back on screen is at offset 0. Under the editor the
/// library's grid stays where it is, and nothing is kept for it.
///
/// The grid on screen tells how to read its place (`read`) and takes `pending` once it can scroll.
@Observable
final class GridPlaceKeeper {
    /// Where the grid on screen is scrolled now; nil when it shows no photo.
    @ObservationIgnored var read: () -> GridPlace? = { nil }
    /// Where the grid was when the rows it shows last changed: what is left to tell once the grid
    /// is gone and `read` finds no thumbnail any more. Within a row of where it really was.
    @ObservationIgnored var last: GridPlace?
    /// Where the next grid opens, or the one on screen goes; the grid empties it when it has.
    var pending: GridPlace?
    /// Where the grid was when a viewer took its place. Kept apart from `pending`, which the grid
    /// still on screen would take at once.
    @ObservationIgnored private(set) var left: GridPlace?
    @ObservationIgnored private var openedID: LibraryAsset.ID?

    /// A viewer opens on a photo, in place of a grid that was at `place`.
    func open(_ id: LibraryAsset.ID, leavingGridAt place: GridPlace?) {
        left = place
        openedID = id
    }

    /// The viewer closes on a photo, at `row` of the listing: the grid comes back where it was, or
    /// around that photo when the viewer stepped to another one than it was opened on.
    func close(on id: LibraryAsset.ID, row: Int?) {
        if id != openedID, let row {
            pending = GridPlace(assetID: id, row: row, top: nil)
        } else {
            pending = left
        }
        left = nil
        openedID = nil
    }
}
