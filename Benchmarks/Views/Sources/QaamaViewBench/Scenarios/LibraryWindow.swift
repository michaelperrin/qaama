import AppKit
import LibraryKit
import Observation
import SwiftUI

/// The library window as the app builds it, minus the catalog: a sidebar, and the real
/// `LibraryContentView` (grid, toolbar, Info inspector) on a 74,000-photo library.
///
/// The probe can't click, so the window is driven through what the app itself uses: a selection
/// and a place in the grid are handed over as when Back brings a library back (`LibraryArrival`,
/// read when `listingIsCurrent` turns true), ⌘A and Escape go through the window's key equivalents,
/// the sidebar through its split view controller.
final class LibraryWindow {
    static let photoCount = 74000
    static let monthCount = 237

    let source: ScaleLibrarySource
    let control = LibraryWindowControl()
    private(set) var window: BenchWindow!

    /// With `unevenMonths`, months of very different sizes (see `ScaleLibrarySource`).
    init(unevenMonths: Bool = false) {
        source = ScaleLibrarySource(count: Self.photoCount, months: Self.monthCount, unevenMonths: unevenMonths)
    }

    /// Opens the window and tells how long it took to come up.
    func open(size: NSSize = NSSize(width: 1440, height: 900)) async -> Turns {
        await TurnMonitor.shared.measure(quiet: .milliseconds(300), timeout: .seconds(20)) {
            window = BenchWindow(size: size, toolbar: true) { LibraryWindowRoot(source: source, control: control) }
        }
    }

    func close() {
        window?.close()
        window = nil
    }

    /// Hands the content view a selection, and a place for its grid to go to, the way Back does.
    func arrive(selection: Set<LibraryAsset.ID>, grid: GridPlace? = nil) async -> Turns {
        await arrive(LibraryPlace(selection: selection, grid: grid))
    }

    /// Same with all that Back or Show in All Photos hands over, the filters included. `quiet` is
    /// how long nothing must happen for it to be over.
    func arrive(_ place: LibraryPlace, quiet: Duration? = nil) async -> Turns {
        control.listingIsCurrent = false
        await TurnMonitor.shared.settle()
        let hand = {
            self.control.arrival.expect(place, at: .photos)
            self.control.listingIsCurrent = true
        }
        guard let quiet else { return await TurnMonitor.shared.measure(hand) }
        return await TurnMonitor.shared.measure(quiet: quiet, timeout: .seconds(30), hand)
    }

    /// The window's subtitle: the dates on screen and the counts, to check where the grid is and
    /// what is selected.
    var subtitle: String {
        window.window.subtitle
    }

    /// The grid's scroll view: the one with the tallest content.
    var gridScrollView: NSScrollView? {
        window.all(NSScrollView.self).max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }
    }

    /// The controller of the window's split view, whose `toggleSidebar` is what the toolbar's button runs.
    var splitViewController: NSSplitViewController? {
        for split in window.all(NSSplitView.self) {
            var responder: NSResponder? = split
            while let next = responder {
                if let controller = next as? NSSplitViewController {
                    return controller
                }
                responder = next.nextResponder
            }
        }
        return nil
    }
}

/// What the bench changes in the window from outside.
@Observable
final class LibraryWindowControl {
    var listingIsCurrent = true
    @ObservationIgnored let arrival = LibraryArrival()
    @ObservationIgnored lazy var visits = LibraryVisits(albums: PhotosAlbumList(), location: .photos, currentAlbumID: nil, arrival: arrival,
                                                        back: nil, forward: nil, show: { _, _, _ in })
}

private struct LibraryWindowRoot: View {
    let source: ScaleLibrarySource
    let control: LibraryWindowControl
    @State private var filterPanels = LibraryFilterPanels()
    @State private var columnVisibility = NavigationSplitViewVisibility.all

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            List {
                Label("Photos", systemImage: "photo.on.rectangle")
                Label("Favorites", systemImage: "heart")
                Label("Recently Deleted", systemImage: "trash")
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 220)
        } detail: {
            ListingFlag(control: control) {
                LibraryContentView(source: source)
            }
            .environment(\.libraryVisits, control.visits)
        }
        .frame(minWidth: 900, minHeight: 550)
        .environment(filterPanels)
    }
}

/// The only view that reads the flag, so turning it changes nothing else.
private struct ListingFlag<Content: View>: View {
    let control: LibraryWindowControl
    @ViewBuilder var content: Content

    var body: some View {
        content.environment(\.listingIsCurrent, control.listingIsCurrent)
    }
}
