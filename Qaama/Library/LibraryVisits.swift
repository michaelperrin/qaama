import LibraryKit
import SwiftUI

/// How a library's view was left through a link (an album named in its Info panel, Show in All
/// Photos): what puts it back as it was. Also how such a link has the library it leads to shown.
struct LibraryPlace {
    /// What the library lists.
    enum Listing {
        /// Whatever it lists by itself: its own filters stay.
        case unchanged
        /// Every photo, its filters switched off; the JPEG twins too when the photo looked for is one.
        case whole(showingPairedJPEGs: Bool)
        case narrowed(ListingNarrowing)
    }

    var selection: Set<LibraryAsset.ID> = []
    /// Where the grid was scrolled; nil when the map was shown.
    var grid: GridPlace?
    /// The photo open in the editor, if one was.
    var editedAssetID: LibraryAsset.ID?
    var listing = Listing.unchanged
    /// The grid or the map; nil leaves the one chosen.
    var display: LibraryDisplay?
}

/// A step back or forward among what the window showed, for the toolbar's buttons and the View
/// menu's Back and Forward.
struct BackAction {
    /// What going back leads to, as a sentence for the button's help.
    let help: String
    let go: () -> Void
}

/// A step back or forward among the libraries the window showed.
struct VisitStep {
    let help: String
    /// Takes the step, given how the library on screen is left. When the step stays in that
    /// library, shown another way, answers with the place its view is to put itself back in.
    let go: (LibraryPlace?) -> LibraryPlace?
}

/// Show in All Photos, of a photo in a grid that shows a part of its library.
struct WholeLibraryAction {
    /// Names where it leads.
    let title: String
    let run: (LibraryAsset.ID) -> Void
}

/// What View › Show in All Photos does in the key window: the photo selected in its grid. Absent
/// without exactly one, and where the grid already shows the whole library.
struct WholeLibraryCommand {
    let title: String
    let run: () -> Void
}

struct FocusedWholeLibraryKey: FocusedValueKey {
    typealias Value = WholeLibraryCommand
}

extension FocusedValues {
    var wholeLibraryCommand: WholeLibraryCommand? {
        get { self[FocusedWholeLibraryKey.self] }
        set { self[FocusedWholeLibraryKey.self] = newValue }
    }
}

/// The place a library's view is to be put back in when Back leads to it. Handed over once, to the
/// view shown for the library it was noted for.
final class LibraryArrival {
    private var expected: (location: LibrarySelection, place: LibraryPlace)?

    init() {}

    /// For a window that opens on the library the app was left on: its grid goes where it was.
    init(opening last: LastLibrary) {
        if let location = last.selection, let place = last.place(in: location) {
            expected = (location, LibraryPlace(grid: GridPlace(place)))
        }
    }

    func expect(_ place: LibraryPlace, at location: LibrarySelection) {
        expected = (location, place)
    }

    /// Forgets a place noted for another library than the one now shown.
    func moved(to location: LibrarySelection?) {
        if expected?.location != location {
            expected = nil
        }
    }

    func take() -> LibraryPlace? {
        defer { expected = nil }
        return expected?.place
    }

    /// Where the grid of each library shown in the window was scrolled when it was left for
    /// another, so that coming back to it finds the same photos. For as long as the window lives.
    private var left: [LibrarySelection: GridPlace] = [:]

    /// Notes where the grid of a library is as it is left; nil when it shows no grid (its map).
    func leave(_ place: GridPlace?, at location: LibrarySelection) {
        left[location] = place
    }

    func placeLeft(at location: LibrarySelection) -> GridPlace? {
        left[location]
    }
}

/// What the window gives the view of a library to leave it for an album and to come back.
struct LibraryVisits {
    /// The album hierarchy of the Photos library, as the sidebar shows it.
    let albums: PhotosAlbumList
    /// The sidebar's entry on screen, which the place the app is left at is kept for.
    let location: LibrarySelection?
    /// The album on screen; nil elsewhere.
    let currentAlbumID: PhotosAlbum.ID?
    let arrival: LibraryArrival
    /// To the library shown before this one; nil when it is the first.
    let back: VisitStep?
    /// To the library Back was used from; nil when there is none.
    let forward: VisitStep?
    /// The library holding every photo of this one, and the title of the command that goes there;
    /// nil where there is none.
    var whole: (library: WholeLibrary, title: String)?
    /// Shows a library as the first place says, in place of this one, which is left as the second
    /// describes. For this same library, only notes the step: its view shows the first place itself.
    let show: (LibrarySelection, LibraryPlace, _ leaving: LibraryPlace) -> Void
}

extension EnvironmentValues {
    /// Nil where there is no window to navigate (previews).
    @Entry var libraryVisits: LibraryVisits?
    /// False while the source still lists the photos of the library just left: a folder's source
    /// is the one of its subdirectories too, and answers a moment after one is chosen. A place in
    /// the grid is only worth going to in the listing it was noted in.
    @Entry var listingIsCurrent = true
}

struct FocusedBackKey: FocusedValueKey {
    typealias Value = BackAction
}

struct FocusedForwardKey: FocusedValueKey {
    typealias Value = BackAction
}

extension FocusedValues {
    /// What View › Back does in the key window: close the editor, leave a group of the map, or go
    /// back to the library shown before. Nil when there is nothing to go back to.
    var backAction: BackAction? {
        get { self[FocusedBackKey.self] }
        set { self[FocusedBackKey.self] = newValue }
    }

    /// What View › Forward does in the key window: go again to the library Back was used from. Nil
    /// when there is none, and in the editor or a group of the map, which Back leaves first.
    var forwardAction: BackAction? {
        get { self[FocusedForwardKey.self] }
        set { self[FocusedForwardKey.self] = newValue }
    }
}

/// The toolbar's Back and Forward, side by side as in the Finder, at the leading edge before the
/// window's title; each is dimmed when it leads nowhere.
///
/// Two plain items, which the system puts in one capsule: in a `ControlGroup`, a `.navigation`
/// item went after the title, by the slider, whenever the title has a subtitle (seen with a probe,
/// macOS 27.2). An item that follows them in `.navigation` joins their capsule: a `ToolbarSpacer`
/// there is ignored.
struct HistoryToolbarItems: ToolbarContent {
    let back: BackAction?
    let forward: BackAction?

    var body: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button("Back", systemImage: "chevron.left") { back?.go() }
                .help(back?.help ?? "Back")
                .disabled(back == nil)
        }
        ToolbarItem(placement: .navigation) {
            Button("Forward", systemImage: "chevron.right") { forward?.go() }
                .help(forward?.help ?? "Forward")
                .disabled(forward == nil)
        }
    }
}
