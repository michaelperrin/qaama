import AppKit
import EditorKit
import LibraryKit
import OSLog
import SwiftUI

/// Thumbnail grid shared by every library source, with multiple selection: click selects, ⌘-click
/// toggles, ⇧-click extends from the last click, double-click opens the editor. The arrow keys move
/// the selection, ⇧ with them extends it. A drag that starts where there is no photo draws a
/// rectangle that selects the thumbnails it touches (`GridMarquee`).
///
/// Each cell is an `AssetGridCell` with inputs that only change when the photo or the selection does,
/// and its actions on one object that stays the same (`actions`): the grid is rebuilt on every change
/// of the library (every second or two while Photos is analyzing or syncing), and a context menu that
/// is open must not notice. See `AssetGridCell`.
///
/// When the source knows the months of its photos (`LibrarySource.timeline`, photos sorted by capture
/// date), the grid is cut into one section per month, each under its name. The headers scroll with
/// the photos: a first version pinned the header of the month on screen under the toolbar, as a bar,
/// which sat badly there (Michaël, 2026-11-10); the dates on screen are told in the window's subtitle
/// instead. Sections are identified by their month and cells by their row and their section
/// (`GridRowID`): a photo added elsewhere in the same month leaves the thumbnails on screen as they
/// are, and a row that passes to another month is a new cell. Measured with a probe (docs/PLAN.md): among 74,000 cells in 125 sections, a jump to a far
/// row lands in 25 ms, to the point.
struct AssetGridView: View {
    private static let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "AssetGridView")

    let source: any LibrarySource
    @Binding var selection: Set<LibraryAsset.ID>
    let onOpen: (LibraryAsset.ID) -> Void
    /// Opens the Adjust Date & Time dialog for these photos; nil leaves the command out.
    var onAdjustDate: (([LibraryAsset]) -> Void)?
    /// Runs a Location item of the context menu for these photos; nil leaves the items out.
    var onLocation: ((LocationCommand, [LibraryAsset.ID]) -> Void)?
    /// Filing in albums: its items in the context menu; thumbnails dragged to an album of the
    /// sidebar are filed there. Nil for libraries without albums.
    var albums: AlbumsAction?
    /// Copies these photos in the library; nil leaves the command out.
    var onDuplicate: (([LibraryAsset.ID]) -> Void)?
    /// Runs a command on the files of the RAW photos among these, after confirmation; nil leaves them out.
    var onRAWFiles: ((RAWFileCommand, [LibraryAsset.ID]) -> Void)?
    /// Asks a name, then moves these photos into a new folder; nil leaves the command out.
    var onNewFolder: (([LibraryAsset.ID]) -> Void)?
    /// Takes the items of images dropped from another app on the grid (the folder shown copies
    /// them in); returns whether the drop was taken. Nil where nothing can be dropped.
    var onDropFiles: (([NSItemProvider]) -> Bool)?
    /// Deletes these photos, after confirmation; nil leaves the command out.
    var onDelete: (([LibraryAsset.ID]) -> Void)?
    /// Puts these deleted photos back in the library; nil leaves the command out.
    var onRestore: (([LibraryAsset.ID]) -> Void)?
    /// Shows a photo in its whole library, of which this grid shows a part; nil leaves the command out.
    var showWhole: WholeLibraryAction?
    /// Told which month is at the top, and asked to scroll to another; nil for a grid without the toolbar's month button.
    var navigator: TimelineNavigator?
    /// Told how to read where this grid is scrolled, and where to scroll it when it takes the place
    /// of another; nil for a grid that always starts at the top.
    var place: GridPlaceKeeper?
    /// Told what each cell on screen shows and where, for a photo opened to grow from its cell; nil
    /// where nothing opens that way.
    var openings: GridOpenings?
    /// The photo flying back from the editor into its cell, told where the cell is; nil where the
    /// editor doesn't close that way.
    var landing: PhotoLanding?
    /// True while the editor is shown over the grid, which stays in place under it, as it is, for
    /// the editor to close on: it then takes no key, no click and no focus, publishes nothing to the
    /// menu bar, doesn't update for the menus that open in the editor, and draws nothing
    /// (`HiddenUnderEditor`).
    var isCovered = false

    /// Thumbnail size and shape, from the toolbar's slider and the View menu; kept across launches.
    @AppStorage(GridDisplay.thumbnailSideKey) private var thumbnailSide = GridDisplay.defaultSide
    @AppStorage(GridDisplay.thumbnailFitKey) private var thumbnailFit = ThumbnailFit.fill
    /// Index of the last plain click, where a ⇧-click range starts.
    @State private var anchorIndex: Int?
    /// Index of the photo last clicked or moved to, where the arrow keys move from.
    @State private var cursorIndex: Int?
    /// The grid takes the keyboard focus when a photo is clicked, as a collection view becomes first
    /// responder: otherwise the sidebar's list keeps it and the arrow keys change the library.
    @FocusState private var isFocused: Bool
    @State private var batchError: String?
    @State private var exportModel: ExportModel?
    /// The photos whose originals are being exported, while the folder is chosen.
    @State private var originalsRequest: [LibraryAsset]?
    @State private var actions = AssetGridActions()
    /// Bumped when a menu opens, so the one rebuild SwiftUI makes of an open menu's items at the first
    /// update of the window happens right then, before a submenu could be open. See `AssetGridCell`.
    @State private var menuNudge = 0
    /// Bumped when a menu closes, and given to every cell: see `selectPhotoOfOpeningMenu`.
    @State private var menuGeneration = 0
    /// Where the grid is scrolled and how wide it is, for keeping the top row in place while zooming.
    /// A plain object: it changes on every scroll frame and must not rebuild the grid.
    @State private var viewport = GridViewport()
    @State private var marquee = GridMarquee()
    /// Whether images from another app are dragged over the grid, for its tint alone.
    @State private var drops = GridDropState()
    /// The height of the visible area, which the content fills at least: the rectangle of selection
    /// can then start below the last row.
    @State private var visibleHeight: CGFloat = 0
    @State private var scrollPosition = ScrollPosition()
    /// The thumbnail size when a pinch began; nil between pinches.
    @State private var pinchBaseSide: Double?
    @Environment(\.undoManager) private var undoManager
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let _ = menuNudge
        let _ = updateActions()
        let canPaste = AdjustmentsClipboard.shared.adjustments != nil
        let canAdjustDate = onAdjustDate != nil && source.capabilities.contains(.captureDate)
        let location = onLocation == nil || !source.capabilities.contains(.location) ? nil
            : AssetGridCell.LocationState(canRevert: source.capabilities.contains(.originalLocation),
                                          canPaste: LocationClipboard.shared.canPaste)
        let canShowInFinder = source.hasFileURLs
        let canDuplicate = onDuplicate != nil && source.capabilities.contains(.duplication)
        let canChangeRAWFiles = onRAWFiles != nil && source.capabilities.contains(.conversion)
        let selectionRAWFiles = canChangeRAWFiles && selection.count > 1 ? RAWFileChoice.of(selection, in: source) : nil
        let canMoveToNewFolder = onNewFolder != nil && source.capabilities.contains(.moving)
        let canDelete = onDelete != nil && source.capabilities.contains(.deletion)
        let canRestore = onRestore != nil && source.capabilities.contains(.restoration)
        let canEdit = source.capabilities.contains(.editing)
        let albumState = albums.map(AssetGridCell.AlbumState.init)
        // What the selected photos share, read once per update: a cell reads only its own row.
        let selectionDecisions = sharedDecisions()
        let selectionNoun = source.noun(of: selection)
        let side = CGFloat(thumbnailSide)
        let timeline = sections
        let _ = followVisibleRows(in: timeline)
        let _ = tellPlace()
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: side), spacing: GridViewport.spacing)], spacing: GridViewport.spacing) {
                ForEach(timeline.sections) { section in
                    Section {
                        // Iterate indices, not elements: ForEach over elements walks the whole collection to compute
                        // identities, which is far too slow for a lazily computed library of tens of thousands of rows.
                        ForEach(GridSectionRows(section), id: \.self) { cell in
                            let index = cell.row
                            // A cell reads the listing, so it is asked again when the listing changes, and
                            // that can come before the months above are: with the row it had, which a
                            // listing that just shrank (a subfolder opened, a filter set) no longer has.
                            // The check is inside a ZStack so that every row is exactly one view. With the
                            // `if` alone a row is zero or one view, the grid can't tell where a row is
                            // without building every row above it, and did so at each update: measured
                            // with 74,000 photos, 124 ms to select a photo in the middle of the grid
                            // against 13 ms, and up to 500 ms per step of a change of width against 42 ms.
                            ZStack {
                                if source.assets.indices.contains(index) {
                                    // Counted: a grid that makes far more cells than it shows tells the log.
                                    let asset = GridBuildMeter.shared.read(index) { source.assets[index] }
                                    AssetGridCell(asset: asset, index: index, side: side, fit: thumbnailFit, isSelected: selection.contains(asset.id),
                                                  menu: AssetGridCell.MenuState(count: actsOnSelection(asset) ? selection.count : 1,
                                                                                noun: actsOnSelection(asset) ? selectionNoun : MediaNoun([asset]), canEdit: canEdit,
                                                                                canPaste: canPaste, canAdjustDate: canAdjustDate, location: location,
                                                                                canShowInFinder: canShowInFinder, canDuplicate: canDuplicate,
                                                                                canChangeRAWFiles: canChangeRAWFiles,
                                                                                selectionRAWFiles: actsOnSelection(asset) ? selectionRAWFiles : nil,
                                                                                canMoveToNewFolder: canMoveToNewFolder,
                                                                                canDelete: canDelete, canRestore: canRestore, showWholeTitle: showWhole?.title, albums: albumState,
                                                                                decisions: selectionDecisions.map { decisionState(of: asset, sharing: $0) },
                                                                                generation: menuGeneration),
                                                  source: source, actions: actions)
                                        .equatable()
                                }
                            }
                        }
                    } header: {
                        if source.timeline != nil, let title = MonthFormat.title(section.id) {
                            GridSectionHeader(title: title, count: section.range.count)
                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewport.headerHeight = $0 }
                        }
                    }
                }
            }
            .padding(GridViewport.padding)
            .scrollTargetLayout()
            // The photos are made when the drag starts, not on every update of the grid.
            .dragContainer(for: OutgoingPhoto.self) { ids in draggedPhotos(ids) }
            .dragContainerSelection(Array(selection))
            .frame(minHeight: visibleHeight, alignment: .top)
            // The whole content, below the last row too; alongside the cells' gestures, the
            // rectangle tells for itself whether a press is on a photo (see `GridMarquee`).
            .contentShape(.rect)
            .simultaneousGesture(marqueeGesture)
            .overlay(alignment: .topLeading) { GridMarqueeRectangle(marquee: marquee) }
            // Inside the scroll view, as the content is: around it, the scroll view would lose the
            // toolbar's soft edge. The content is at least as tall as the view, so it takes a drop
            // anywhere; the tint reads the drop alone (`GridDropState`), so that nothing of the
            // grid is built again while a drag goes over it.
            .overlay { GridDropHighlight(drops: drops) }
            // Under the editor the grid takes no drop, by refusing it: leaving the action out would
            // make this content another view (`GridFileDrop` has it or not), so another grid, which
            // SwiftUI then builds whole looking for the row it was scrolled to (seen 2026-12-10:
            // 38,000 cells and 10 to 20 s for each photo opened or closed).
            .modifier(GridFileDrop(drops: drops, takeFiles: onDropFiles.map { take in { [isCovered] providers in !isCovered && take(providers) } }))
            .modifier(HiddenUnderEditor(isCovered: isCovered, landing: landing))
            .coordinateSpace(.named(GridMarquee.space))
        }
        .scrollPosition($scrollPosition)
        .focusable(!isCovered)
        .focused($isFocused)
        .focusEffectDisabled()
        // Through `actions`: while a key is held, SwiftUI calls the handler of the first press
        // again, whose `selection` binding still holds the value of that moment, so every repeat
        // moved from the same photo (seen with a probe).
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            actions.move(GridMove(press.key), press.modifiers.contains(.shift))
            return .handled
        }
        // Shown with a photo selected (a library come back to): the arrow keys go on from it.
        .onAppear {
            if !selection.isEmpty, !isCovered {
                isFocused = true
            }
        }
        // Under the editor the keys are the editor's; back from it, the photo just edited is
        // selected, and the arrow keys go on from it.
        .onChange(of: isCovered) { _, isCovered in
            isFocused = !isCovered && !selection.isEmpty
        }
        .allowsHitTesting(!isCovered)
        .accessibilityHidden(isCovered)
        .onScrollGeometryChange(for: ScrollGeometry.self) { $0 } action: { _, geometry in
            marquee.update(geometry)
            let height = max(geometry.visibleRect.height - geometry.contentInsets.top - geometry.contentInsets.bottom, 0)
            if height != visibleHeight {
                visibleHeight = height
            }
            let held = viewport.update(geometry)
            // The first report is when the grid can scroll; the later ones find a listing that came late.
            // A place the grid was asked to open at comes before the one it holds while its width changes.
            guard !restorePlace() else { return }
            if viewport.rowsChanged, openAwaitedListing() {
                return
            }
            if viewport.isPinnedToEnd, viewport.rowsChanged, source.query.listsNewestLast {
                // At the end, it stays there as the rows change: a listing that came late, a photo added.
                scroll(to: .end)
            } else if let held, source.assets.indices.contains(held.row) {
                scrollTo(row: held.row, anchor: viewport.anchor(forCellTop: held.top, side: thumbnailSide))
            }
        }
        // A scroll of the user's own leaves the end; the grid's own scrolls go through no phase but `animating`.
        .onScrollPhaseChange { _, phase in
            viewport.isUserScrolling = phase == .tracking || phase == .interacting || phase == .decelerating
            if viewport.isUserScrolling {
                viewport.isPinnedToEnd = false
                viewport.leavePlace()
            }
        }
        // Another listing (a filter, a search, a sort, a subdirectory) opens where a listing does:
        // at its start, or at its end when the newest photos are there; a place the grid was asked
        // to go to comes first. Left at its offset, the grid showed photos of the new listing that
        // nothing had chosen, and near its end it was where a lazy grid loses its place when the
        // months come in (decided with Michaël, 2026-12-10). Not before the new listing is in: see
        // `GridViewport.awaitListing(opensAt:)`.
        .onChange(of: source.query) { _, new in
            guard place?.pending == nil else {
                // On its way to a photo of the new listing: no longer at the end of this one.
                viewport.isPinnedToEnd = false
                return
            }
            // It went there already: a library that lists at once was done before this was told.
            guard !viewport.takeOpening(for: new) else { return }
            viewport.awaitListing(opensAt: new.listsNewestLast ? .end : .start)
            Task {
                // A listing that comes back with the same rows changes neither its months nor its
                // height: the rows are the same ones, which the grid can go to safely.
                try? await Task.sleep(for: GridViewport.listingPatience)
                openAwaitedListing()
            }
        }
        // The listing asked for is in: the one sign that doesn't depend on what it holds.
        .onChange(of: source.isApplyingQuery) {
            if place?.pending == nil {
                openAwaitedListing()
            } else {
                restorePlace()
            }
        }
        .onChange(of: place?.pending) { restorePlace() }
        .onChange(of: navigator?.jump) { _, jump in
            // The first row of the month goes under its header, which then sits at the top of the grid.
            guard let jump, source.assets.indices.contains(jump.row) else { return }
            viewport.leavePlace()
            scrollTo(row: jump.row, anchor: viewport.anchor(underHeaderForSide: thumbnailSide))
        }
        // The months can change under a grid that doesn't move: the dates read late, a photo added.
        .onChange(of: source.timeline, initial: true) { old, new in
            reportVisible(rows: viewport.visibleRows, in: sections)
            if !openAwaitedListing() {
                alignWithMonths(wereComplete: old?.isComplete, areComplete: new?.isComplete)
            }
        }
        // Pinching the trackpad zooms the grid, as in Photos; the scroll gesture is a distinct event.
        .simultaneousGesture(MagnifyGesture()
            .onChanged { value in
                if pinchBaseSide == nil {
                    pinchBaseSide = thumbnailSide
                    // The photo under the pointer stays under it for the whole pinch.
                    viewport.beginPinch(at: value.startLocation)
                }
                let base = pinchBaseSide ?? thumbnailSide
                thumbnailSide = min(max(base * value.magnification, GridDisplay.sideRange.lowerBound), GridDisplay.sideRange.upperBound)
            }
            .onEnded { _ in
                pinchBaseSide = nil
                viewport.endPinch()
            })
        .onChange(of: thumbnailSide) { _, newSide in
            // Whatever changed the size (pinch, slider, menu), one photo stays where it is: the one
            // under the pointer for a pinch, the one at the center of the view otherwise.
            if let target = viewport.target(forSide: newSide) {
                scrollTo(row: target.item, anchor: target.anchor)
            }
        }
        // Not under the editor: every menu opened there (a pop-up of the inspector) would update the grid.
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { _ in
            guard !isCovered else { return }
            menuNudge += 1
            selectPhotoOfOpeningMenu()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didEndTrackingNotification)) { _ in
            guard !isCovered else { return }
            menuGeneration += 1
        }
        // View › Zoom In, Zoom Out and the thumbnail shape act on this grid while it is shown; under
        // the editor these commands are the editor's, and the grid publishes none.
        .focusedSceneValue(\.hasAssetGrid, isCovered ? nil : true)
        .focusedSceneValue(\.exportAction, isCovered || !canEdit || !selectionHasPhotos ? nil : ExportAction { export(source.assets(withIDs: selection)) })
        .focusedSceneValue(\.exportOriginalsAction, isCovered || selection.isEmpty || !canEdit ? nil
            : ExportAction { originalsRequest = source.assets(withIDs: selection) })
        .focusedSceneValue(\.shareAction, isCovered || selection.isEmpty || !canEdit ? nil
            : ShareAction(photos: OutgoingPhotos(ids: selection, in: source)))
        .focusedSceneValue(\.showInFinderAction, canShowInFinder && !selection.isEmpty && !isCovered ? ShowInFinderAction { showInFinder(selection) } : nil)
        .modifier(OriginalExportFlow(request: $originalsRequest, source: source))
        .sheet(isPresented: Binding(get: { exportModel != nil }, set: {
            if !$0 {
                exportModel = nil
            }
        })) {
            if let exportModel {
                ExportView(model: exportModel) { self.exportModel = nil }
            }
        }
        .background {
            // Keyboard: Escape clears the selection, ⌘A selects every photo shown.
            // Not under the editor, where Escape closes it and ⌘A is a text field's.
            Group {
                Button("") { selection.removeAll() }.keyboardShortcut(.cancelAction)
                Button("") { selection = Set(source.assets.map(\.id)) }.keyboardShortcut("a")
            }
            .hidden()
            .disabled(isCovered)
        }
        .alert("Adjustments", isPresented: Binding(get: { batchError != nil }, set: {
            if !$0 {
                batchError = nil
            }
        })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(batchError ?? "")
        }
        .overlay {
            if source.assets.isEmpty {
                ContentUnavailableView("No Photos", systemImage: "photo.on.rectangle",
                                       description: Text("This library doesn't contain any images."))
            }
        }
    }

    /// The rectangle of selection, from a press where no photo is drawn.
    private var marqueeGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(GridMarquee.space))
            .onChanged { value in marqueeChanged(start: value.startLocation, location: value.location) }
            .onEnded { _ in marqueeEnded() }
    }

    private func marqueeChanged(start: CGPoint, location: CGPoint) {
        isFocused = true
        marquee.dragChanged(start: start, location: location, selection: selection)
    }

    private func marqueeEnded() {
        // A click beside the photos selects none, as in the Finder; with ⌘ or ⇧ it keeps the selection.
        if marquee.dragEnded(), NSEvent.modifierFlags.isDisjoint(with: [.command, .shift]) {
            selection.removeAll()
        }
    }

    /// The sections to lay the rows out in: the source's months made to cover exactly the rows listed
    /// now, or all the rows as one section without a header when the source has no timeline.
    private var sections: DateTimeline {
        let count = source.assets.count
        return viewport.months(listed: source.timeline ?? .undated(count: count), for: source.query, isCurrent: !source.isApplyingQuery)
            .fitted(to: count)
    }

    /// Scrolls to a row of the listing: cells are identified by their row and their section
    /// (`GridRowID`), so the section is looked up first.
    private func scrollTo(row: Int, anchor: UnitPoint) {
        guard let id = sections.rowID(row) else { return }
        viewport.isPinnedToEnd = false
        scrollPosition.scrollTo(id: id, anchor: anchor)
    }

    /// Has the viewport tell which rows are on screen, as the grid scrolls. Not a state change: a
    /// plain object, pointed at this version of the sections.
    private func followVisibleRows(in timeline: DateTimeline) {
        if source.timeline == nil {
            viewport.headerHeight = 0
        }
        viewport.onVisibleRowsChange = { rows in
            reportVisible(rows: rows, in: timeline)
            // Kept for when the grid is gone; none while no row shows, as when it goes.
            if rows != nil, let place, let read = place.read() {
                place.last = read
            }
        }
    }

    /// Tells the navigator the month at the top of the grid and the dates of the photos on screen,
    /// from the first to the last row showing. Only when the photos are sorted by date: in any other
    /// order the photos on screen aren't a period.
    private func reportVisible(rows: ClosedRange<Int>?, in timeline: DateTimeline) {
        guard let navigator else { return }
        guard source.timeline != nil, let rows, source.assets.indices.contains(rows.upperBound) else {
            navigator.gridShows(section: nil, dates: nil)
            return
        }
        let dates = [source.assets[rows.lowerBound].creationDate, source.assets[rows.upperBound].creationDate].compactMap(\.self)
        navigator.gridShows(section: timeline.section(containing: rows.lowerBound)?.id,
                            dates: dates.min().flatMap { first in dates.max().map { first ... $0 } })
    }

    /// Has the keeper read where this grid is scrolled: the first thumbnail showing whole, and how
    /// far under the top. Not a state change: a plain closure, pointed at this version of the grid.
    private func tellPlace() {
        guard let place else { return }
        let viewport = viewport
        place.read = {
            guard let cell = viewport.topCell, source.assets.indices.contains(cell.row) else { return nil }
            let asset = source.assets[cell.row]
            return GridPlace(assetID: asset.id, row: cell.row, top: cell.top, date: asset.creationDate)
        }
    }

    /// Scrolls to the place kept for this grid, once it has a size and photos to show, and again
    /// while that size settles (see `GridViewport.arrive(at:)`).
    /// A grid with no place to go opens at the top, or at its end when the newest photos are there.
    @discardableResult
    private func restorePlace() -> Bool {
        guard viewport.hasSize, !source.assets.isEmpty else { return false }
        if let place, let wanted = place.pending {
            // A place in the listing asked for, which isn't in: its row is another photo's here, and
            // a scroll to it could leave the grid on a row the new listing doesn't have (see
            // `GridViewport.awaitListing(opensAt:)`). Asked again once it is.
            guard !source.isApplyingQuery else { return false }
            place.pending = nil
            viewport.noteOpening(for: source.query)
            viewport.hasOpened = true
            viewport.arrive(at: wanted, monthsArePending: source.timeline?.isComplete == false)
            scroll(to: wanted)
            return true
        }
        if !viewport.hasOpened {
            viewport.hasOpened = true
            if source.query.listsNewestLast {
                viewport.arrive(at: .end, monthsArePending: false)
                scroll(to: .end)
                return true
            }
        }
        if let wanted = viewport.placeToAlignAgain() {
            scroll(to: wanted)
            return true
        }
        return false
    }

    /// Keeps the grid on its photos when the months of its rows come in: a source that reads them
    /// in the background lists its rows first, in one section without a month (the Photos library:
    /// a second and a half for 74,000 photos), then every month. The names of some 200 months then
    /// come in above, and the same offset shows photos 800 rows away: seen at every launch
    /// (Michaël, 2026-12-10).
    ///
    /// The grid is sent to the place it opened at, when it opened without its months; otherwise to
    /// the thumbnail it showed first, unless the user is scrolling: they are on their way elsewhere.
    /// (Months read again for the listing in place don't get here: the grid keeps those it has,
    /// see `GridViewport.months`.)
    private func alignWithMonths(wereComplete: Bool?, areComplete: Bool?) {
        guard areComplete == true, viewport.hasSize, !source.assets.isEmpty else {
            // Sorted another way: no months to wait for.
            if areComplete == nil {
                viewport.leavePlace()
            }
            return
        }
        if let wanted = viewport.takePlaceAwaitingMonths() {
            viewport.arrive(at: wanted, monthsArePending: false)
            scroll(to: wanted)
        } else if wereComplete == false, !viewport.isPinnedToEnd, !viewport.isUserScrolling,
                  let top = viewport.settledCell, source.assets.indices.contains(top.row)
        {
            if top.row == 0 {
                // At the start of the listing: its top edge, above the name of the first month.
                note(scrollTo: 0, as: "the start, its months are in")
                scrollPosition.scrollTo(edge: .top)
            } else {
                note(scrollTo: top.row, as: "its months are in")
                scrollTo(row: top.row, anchor: viewport.anchor(forCellTop: top.top, side: thumbnailSide))
            }
        }
    }

    /// Goes to the start or the end of a listing the grid was waiting for, once it is in.
    @discardableResult
    private func openAwaitedListing() -> Bool {
        // Not while the source still lists the query before: the height of the content also changes
        // by itself, as the grid's estimates of its rows settle after it opened or changed width, and
        // a grid sent to the end of the old listing held a row the new one doesn't have.
        guard viewport.hasSize, !source.assets.isEmpty, !source.isApplyingQuery, let wanted = viewport.takeAwaitedListing() else { return false }
        viewport.arrive(at: wanted, monthsArePending: false)
        scroll(to: wanted)
        return true
    }

    private func scroll(to wanted: GridPlace) {
        guard !source.assets.isEmpty else { return }
        if wanted.isEnd {
            note(scrollTo: source.assets.count - 1, as: "the end")
            scrollTo(row: source.assets.count - 1, anchor: UnitPoint(x: 0, y: 1))
            viewport.isPinnedToEnd = true
            return
        }
        if wanted == .start {
            // The top edge, above the first month's header.
            note(scrollTo: 0, as: "the start")
            viewport.isPinnedToEnd = false
            scrollPosition.scrollTo(edge: .top)
            return
        }
        // The listing may have changed since: the photo is looked for, then the photos of its date
        // when it is gone (a place kept from another launch), then its old row is settled for.
        let stillThere = source.assets.indices.contains(wanted.row) && source.assets[wanted.row].id == wanted.assetID
        let row = stillThere ? wanted.row : source.index(of: wanted.assetID) ?? rowByDate(of: wanted) ?? min(wanted.row, source.assets.count - 1)
        note(scrollTo: row, as: stillThere ? "a place kept" : "a place kept, its photo looked for")
        scrollTo(row: row, anchor: wanted.top.map { viewport.anchor(forCellTop: $0, side: thumbnailSide) } ?? .center)
    }

    /// Tells the log where the grid sends itself, and the meter, which tells it again if the grid
    /// then walks there (`GridBuildMeter`). A few times per arrival: not for the arrow keys or a zoom.
    private func note(scrollTo row: Int, as reason: String) {
        let size = viewport.size
        let description = "row \(row) of \(source.assets.count) (\(reason)), \(viewport.columns(forSide: thumbnailSide)) columns in \(Int(size.width))x\(Int(size.height))"
        GridBuildMeter.shared.noteScroll(description)
        Self.logger.notice("Going to \(description, privacy: .public)")
    }

    /// The row of the photos taken around the one a place names, when the listing is by date.
    private func rowByDate(of wanted: GridPlace) -> Int? {
        guard let date = wanted.date, let timeline = source.timeline else { return nil }
        let assets = source.assets
        return timeline.fitted(to: assets.count).row(nearest: date) { assets[$0].creationDate }
    }

    /// Points the cells' actions at this version of the grid. Not a state change: a plain object.
    private func updateActions() {
        actions.open = onOpen
        actions.click = { id, index in click(id, at: index, modifiers: NSEvent.modifierFlags) }
        actions.move = { move, extending in moveSelection(move, extending: extending) }
        let pixels = GridDisplay.requestPixels(forSide: CGFloat(thumbnailSide), displayScale: displayScale)
        let fit = thumbnailFit
        actions.appear = { index in source.prefetchThumbnails(around: index, pixelSize: pixels, fit: fit) }
        let viewport = viewport
        let openings = openings
        let landing = landing
        actions.layout = { index, frame, photoInWindow, cell in
            viewport.cellDidLayout(index, frame: frame, cell: cell)
            openings?.cellDidLayout(index, photoFrame: photoInWindow, cell: cell)
            landing?.cellDidLayout(index, photoFrame: photoInWindow)
        }
        actions.landing = landing
        actions.show = { index, id, image in
            openings?.cellDidShow(image, of: id, at: index)
            landing?.cellDidShow(at: index)
        }
        let marquee = marquee
        // Where photos can't be dragged anywhere (neither to an album nor out as files: a device), a
        // drag from a photo draws the rectangle. Same rule as the cells' `GridDragItem`.
        marquee.startsOnPhotos = albums == nil && !source.capabilities.contains(.editing)
        actions.contentLayout = { index, frame, cell in marquee.cellDidLayout(index, frame: frame, cell: cell) }
        actions.disappear = { index, cell in
            viewport.cellDidDisappear(index, cell: cell)
            marquee.cellDidDisappear(index, cell: cell)
            openings?.cellDidDisappear(index, cell: cell)
        }
        marquee.assetID = { [source] index in source.assets.indices.contains(index) ? source.assets[index].id : nil }
        marquee.scroll = { y in scrollPosition.scrollTo(y: y) }
        marquee.select = { ids, rows in
            if ids != selection {
                selection = ids
            }
            if let rows {
                anchorIndex = rows.lowerBound
                cursorIndex = rows.upperBound
            }
        }
        actions.copyAdjustments = { asset in run { try await BatchEditing.copyAdjustments(of: asset, from: source) } }
        actions.pasteAdjustments = { asset in
            run { try await BatchEditing.pasteAdjustments(to: targets(for: asset), in: source, undoManager: undoManager, history: .shared) }
        }
        actions.adjustDate = { asset in onAdjustDate?(targets(for: asset)) }
        // Copied from the photo clicked, as its adjustments are; given to every photo the menu acts on.
        actions.location = { command, asset in onLocation?(command, command == .copy ? [asset.id] : targetIDs(for: asset)) }
        actions.export = { asset in export(targets(for: asset)) }
        actions.exportOriginals = { asset in originalsRequest = targets(for: asset) }
        actions.showInFinder = { asset in showInFinder(Set(targetIDs(for: asset))) }
        actions.showWhole = { asset in showWhole?.run(asset.id) }
        actions.duplicate = { asset in onDuplicate?(targetIDs(for: asset)) }
        actions.rawFiles = { command, asset in onRAWFiles?(command, targetIDs(for: asset)) }
        actions.newFolder = { asset in onNewFolder?(targetIDs(for: asset)) }
        actions.delete = { asset in onDelete?(targetIDs(for: asset)) }
        actions.restore = { asset in onRestore?(targetIDs(for: asset)) }
        actions.decide = { decision, asset in
            run { try await MetadataEditing.apply(targets(for: asset).map { ($0, decision) }, in: source, undoManager: undoManager) }
        }
        actions.toggleFavorite = { asset in
            run { try await MetadataEditing.apply([(asset, .favorite(!asset.isFavorite))], in: source, undoManager: undoManager) }
        }
        actions.targetIDs = targetIDs(for:)
        actions.albums = albums
    }

    // MARK: - Selection

    private func click(_ id: LibraryAsset.ID, at index: Int, modifiers: NSEvent.ModifierFlags) {
        isFocused = true
        cursorIndex = index
        if modifiers.contains(.command) {
            toggle(id, at: index)
        } else if modifiers.contains(.shift) {
            extend(to: index)
        } else {
            select(id, at: index)
        }
    }

    private func select(_ id: LibraryAsset.ID, at index: Int) {
        selection = [id]
        anchorIndex = index
    }

    private func toggle(_ id: LibraryAsset.ID, at index: Int) {
        if selection.contains(id) {
            selection.remove(id)
        } else {
            selection.insert(id)
            anchorIndex = index
        }
    }

    /// A secondary click on a photo outside the selection selects that photo, as in Photos and the
    /// Finder: the menu then acts on what shows as selected, and the Info panel tells about the
    /// same photo. A click on a selected photo keeps the selection, which the menu acts on.
    ///
    /// SwiftUI has no word for "this view's context menu is opening". The cell's menu tells when it
    /// is built (`ContextMenuOpening`), and a menu that starts being tracked right then is that one;
    /// the selection changes in the update the grid makes at that moment anyway (`menuNudge`).
    /// SwiftUI only builds a menu again when its content changed: every cell is given a new
    /// `menuGeneration` once a menu has closed, so the next one to open tells again.
    private func selectPhotoOfOpeningMenu() {
        guard let opening = actions.takeMenuOpening(), !selection.contains(opening.id),
              source.assets.indices.contains(opening.index), source.assets[opening.index].id == opening.id else { return }
        select(opening.id, at: opening.index)
    }

    private func extend(to index: Int) {
        selection.formUnion(ids(between: anchorIndex ?? index, and: index))
    }

    private func ids(between first: Int, and last: Int) -> [LibraryAsset.ID] {
        let assets = source.assets
        return (min(first, last) ... max(first, last)).compactMap { assets.indices.contains($0) ? assets[$0].id : nil }
    }

    /// Moves the selection to the photo next to the one last clicked or moved to, in the grid's rows
    /// and months, and scrolls it into view. With ⇧, the selection runs from the anchor to that
    /// photo, growing or shrinking as in a list. Without a selection, the first photo on screen is
    /// selected.
    private func moveSelection(_ move: GridMove, extending: Bool) {
        let assets = source.assets
        guard !assets.isEmpty else { return }
        guard let from = keyboardPosition() else {
            let first = viewport.visibleRows?.lowerBound ?? 0
            if assets.indices.contains(first) {
                select(assets[first].id, at: first)
                cursorIndex = first
            }
            return
        }
        let timeline = sections
        guard let to = timeline.row(from: from, moving: move, columns: viewport.columns(forSide: thumbnailSide)),
              assets.indices.contains(to) else { return }
        if extending {
            let anchor = anchorIndex.flatMap { assets.indices.contains($0) ? $0 : nil } ?? from
            anchorIndex = anchor
            selection = Set(ids(between: anchor, and: to))
        } else {
            select(assets[to].id, at: to)
        }
        cursorIndex = to
        guard !viewport.showsWhole(to) else { return }
        viewport.leavePlace()
        // A row that starts its month shows with the month's name above it.
        let startsSection = timeline.section(containing: to).map { to - $0.range.lowerBound < viewport.columns(forSide: thumbnailSide) } ?? false
        let anchor: UnitPoint = switch move {
        case .up, .left: startsSection && source.timeline != nil ? viewport.anchor(underHeaderForSide: thumbnailSide) : .top
        case .down, .right: .bottom
        }
        scrollTo(row: to, anchor: anchor)
    }

    /// Where the arrow keys move from: the photo last clicked or moved to while it stays selected,
    /// else a selected photo, for a selection made elsewhere (the Info panel, the map).
    private func keyboardPosition() -> Int? {
        let assets = source.assets
        if let cursorIndex, assets.indices.contains(cursorIndex), selection.contains(assets[cursorIndex].id) {
            return cursorIndex
        }
        return selection.first.flatMap(source.index(of:))
    }

    /// The photos a context menu acts on: the whole selection when the clicked photo is part of it,
    /// in the grid's order (an export numbers its files in that order).
    /// Resolved only when the action runs: SwiftUI may build menu content for every visible tile, and
    /// walking a 74,000-photo collection there froze the grid on each click.
    private func showInFinder(_ ids: Set<LibraryAsset.ID>) {
        FinderReveal.show(source.fileURLs(for: source.assets(withIDs: ids)))
    }

    private func targets(for asset: LibraryAsset) -> [LibraryAsset] {
        guard actsOnSelection(asset) else { return [asset] }
        return source.assets(withIDs: selection)
    }

    /// The same photos by identifier, for what needs nothing else: no lookup, whatever the selection's size.
    private func targetIDs(for asset: LibraryAsset) -> [LibraryAsset.ID] {
        selection.contains(asset.id) ? Array(selection) : [asset.id]
    }

    /// The decision rows of the context menus as the selected photos share them: nil values when they
    /// differ, or when the selection is too large to look up on every update. Nil where the library
    /// stores no favorite, rating nor flag.
    private func sharedDecisions() -> AssetGridCell.DecisionState? {
        let canFavorite = source.capabilities.contains(.favorite)
        let canRate = source.capabilities.contains(.rating)
        let canFlag = source.capabilities.contains(.flag)
        guard canFavorite || canRate || canFlag else { return nil }
        // Too many to look up: Favorite (not Unfavorite), Remove Rating and Remove Flag are offered, in case.
        var state = AssetGridCell.DecisionState(isFavorite: nil, rating: nil, flag: nil, hasRating: true, hasFlag: true,
                                                canFavorite: canFavorite, canRate: canRate, canFlag: canFlag)
        if selection.count > 1, selection.count <= AssetInfoModel.selectionLimit {
            let assets = selection.compactMap { source.asset(id: $0) }
            state.isFavorite = AssetInfoModel.shared(assets.map(\.isFavorite))
            state.rating = AssetInfoModel.shared(assets.map(\.rating))
            state.flag = AssetInfoModel.shared(assets.map(\.flag))
            state.hasRating = assets.contains { $0.rating > 0 }
            state.hasFlag = assets.contains { $0.flag != .none }
        }
        return state
    }

    /// The rating rows of a photo's context menu: the selection's when the menu acts on it, else the photo's own.
    private func decisionState(of asset: LibraryAsset, sharing shared: AssetGridCell.DecisionState) -> AssetGridCell.DecisionState {
        guard !actsOnSelection(asset) else { return shared }
        var state = shared
        state.isFavorite = asset.isFavorite
        state.rating = asset.rating
        state.flag = asset.flag
        state.hasRating = asset.rating > 0
        state.hasFlag = asset.flag != .none
        return state
    }

    private func actsOnSelection(_ asset: LibraryAsset) -> Bool {
        selection.contains(asset.id) && selection.count > 1
    }

    /// The photos of a drag that starts, named: Photos tells a name in a few milliseconds per photo,
    /// measured here.
    private func draggedPhotos(_ ids: [LibraryAsset.ID]) -> [OutgoingPhoto] {
        let clock = ContinuousClock()
        let start = clock.now
        InAppPhotoDrag.start(ids, of: source)
        let photos = ids.map { OutgoingPhoto.dragged(id: $0, in: source) }
        Self.logger.notice("Drag of \(photos.count) photos prepared in \(clock.now - start, privacy: .public)")
        return photos
    }

    /// False when the selection holds videos only, or nothing: File › Export has nothing to render,
    /// and is dimmed rather than left to do nothing.
    private var selectionHasPhotos: Bool {
        !selection.isEmpty && source.noun(of: selection) != .video
    }

    /// The export renders photos: the videos of a selection are left out of it.
    private func export(_ assets: [LibraryAsset]) {
        let photos = assets.filter { !$0.isVideo }
        guard !photos.isEmpty else { return }
        exportModel = ExportModel(items: photos.map { ExportItem.make(for: $0, in: source) }, skippedVideoCount: assets.count - photos.count)
    }
}

private extension AssetGridView {
    /// Runs a grid action and shows its error, if any.
    func run(_ action: @escaping () async throws -> Void) {
        Task {
            do {
                try await action()
            } catch {
                batchError = error.localizedDescription
            }
        }
    }
}

/// Draws nothing of the grid while the editor covers it: the window's toolbar blurs whatever runs
/// under it, and the canvas stops below the toolbar, so the thumbnails showed through it with a photo
/// open. The grid is only made transparent: its cells and where it is scrolled stay as they are.
///
/// It shows again in the turn that hides the canvas, as the photo starts flying back
/// (`PhotoLanding.hidesCanvas`), not in the later one that takes the editor away. That is read here,
/// in a modifier of its own, so it updates nothing else of the grid. Always applied, whatever it is
/// given, for the grid to stay the same view; and inside the scroll view, which would lose the
/// toolbar's soft edge with something around it.
private struct HiddenUnderEditor: ViewModifier {
    let isCovered: Bool
    let landing: PhotoLanding?

    func body(content: Content) -> some View {
        content.opacity(isCovered && landing?.hidesCanvas != true ? 0 : 1)
    }
}

/// The grid's scroll offset and size as last reported, and the arithmetic of its rows: `LazyVGrid`
/// with adaptive columns puts `floor((width + spacing) / (minimum + spacing))` cells per row, every
/// row is a thumbnail (its square plus the 2-point selection padding) and the row spacing high, and
/// the columns share the width left (measured with a probe, see docs/PLAN.md).
///
/// While the size changes, one photo is kept where it is on screen: the one under the pointer for a
/// pinch, the one at the center of the view for the slider and the menu. It is fixed once, at the
/// first change of a continuous zoom, and every offset is derived from it: the offset reported runs
/// an update behind the one the grid asked for, and reading it back at each step made the error
/// compound (a visible scroll while zooming). The anchor is dropped when the user scrolls, that is
/// when the offset reported isn't the one asked for; never during a pinch.
/// The grid's visible area and the on-screen frames of its visible cells, and from them the photo to
/// keep in place while the thumbnail size changes: the one under the pointer for a pinch, the one at
/// the center of the view for the slider and the menu.
///
/// The photo is fixed once, at the first change of a continuous zoom, then positioned by identity with
/// `ScrollPosition.scrollTo(id:anchor:)`, never by a computed offset: `LazyVGrid` keeps estimated
/// heights for the rows it hasn't laid out again, which converge over a second after a change of size
/// (measured with a probe, see docs/PLAN.md), so an offset computed from uniform rows lands anywhere.
/// The anchor is dropped when the pinch ends, or when the slider or the menu haven't moved for a
/// moment; a scroll by the user in between then starts from where they are.
@MainActor
final class GridViewport {
    static let padding: CGFloat = 12
    static let spacing: CGFloat = 8

    /// The last months the grid was given whole, and the query they were listed for.
    private var monthsInPlace: (timeline: DateTimeline, query: LibraryQuery)?

    /// The months to lay the rows out in: those the source lists, unless it is reading them again
    /// for the listing in place (the same query, a few photos apart), when the ones in place stay
    /// until the new ones are whole.
    ///
    /// A source that reads its months in the background shows its rows without them meanwhile, all
    /// in one section. Right for a listing that is new; under a grid that is somewhere in the
    /// listing in place, every section it shows is replaced by that one of 73,000 rows, and a few
    /// hundred rows from the end the lazy grid laid them all out to find its place: the app was
    /// killed (the view benchmark's `arrival` scenario, 2026-12-10). Cutting that section in pieces
    /// didn't help and made opening the grid take seconds; sending the grid to its first thumbnail
    /// as the months change held four times out of five.
    func months(listed: DateTimeline, for query: LibraryQuery, isCurrent: Bool) -> DateTimeline {
        guard listed.isComplete else {
            if let monthsInPlace, monthsInPlace.query == query, isCurrent {
                return monthsInPlace.timeline
            }
            return listed
        }
        // Not while the source still shows the listing of the query before: these are its months.
        if isCurrent {
            monthsInPlace = (listed, query)
        }
        return listed
    }

    /// Changes closer together than this belong to one zoom, and keep its anchor.
    private static let zoomGap: Duration = .milliseconds(400)

    /// A photo and where it is on screen: its index, the anchored point's distance from the top of the
    /// visible area, and where that point is inside the cell, as a fraction of its height.
    private struct Anchor {
        var item: Int
        var pointY: CGFloat
        var fractionInCell: CGFloat
    }

    /// The scroll view's container: the part of it not under the toolbar or a banner. Its top left
    /// corner is the origin of the cells' frames, of the pinch's location and of
    /// `scrollTo(id:anchor:)`'s alignment, and where section headers pin (measured with a probe in
    /// a real window: a first cell reported at y = 50 sits 50 points under the toolbar, and the
    /// container is the window's height less the toolbar's).
    private var containerSize: CGSize = .zero
    /// Frames of the cells on screen, in the scroll view's coordinate space.
    private var frames: [Int: CGRect] = [:]
    private var owners: [Int: GridCellPlace.ID] = [:]
    private var anchor: Anchor?
    private var isPinching = false
    private var lastZoom: ContinuousClock.Instant?

    /// Height of the month headers, each above the first row of its month; 0 when the grid has none.
    var headerHeight: CGFloat = 0
    /// True once the grid went to the place it opens at, or found none to go to.
    var hasOpened = false
    /// True while the grid is at the end of a listing with the newest photos last, put there by
    /// itself: it then follows the end as the rows change, until the user scrolls or the grid is
    /// sent elsewhere.
    var isPinnedToEnd = false
    /// True while the user scrolls, their fingers on it or not yet stopped: not the grid's own scrolls.
    var isUserScrolling = false
    /// True when the last report of the scroll view found the content's height changed: rows came
    /// or went.
    private(set) var rowsChanged = false
    /// Where to go once the listing asked for is in: its start or its end.
    private var awaitedListing: GridPlace?
    /// How long a new listing is waited for before the grid goes anyway.
    static let listingPatience: Duration = .seconds(1)

    /// Notes where the grid goes once the listing of a new query is in: the source no longer applies
    /// the query (`LibrarySource.isApplyingQuery`), and then its rows or its months change, or a
    /// moment goes by (`takeAwaitedListing()`). Not at once: until then the grid shows the old
    /// listing, and a scroll to one of its rows leaves `ScrollPosition` holding that row's
    /// identifier. When the new listing keeps the row's section but not the row (the order turned:
    /// March 2007 now at the top, the row 73,999 in the months still unread), the lazy grid built
    /// every cell looking for it, and the app was killed for want of memory (seen 2026-12-02,
    /// reproduced by the view benchmark's `order` scenario). Nor on a change of the content's
    /// height alone, which was taken for the new listing: a grid that just opened still corrects
    /// its estimates, and went to the end of the old listing (the same scenario, one run in five,
    /// found 2026-12-10).
    func awaitListing(opensAt place: GridPlace) {
        awaitedListing = place
        isPinnedToEnd = false
    }

    func takeAwaitedListing() -> GridPlace? {
        defer { awaitedListing = nil }
        return awaitedListing
    }

    /// The query whose listing the grid was last sent to a place in, until the query changes.
    private var openedQuery: LibraryQuery?

    func noteOpening(for query: LibraryQuery) {
        openedQuery = query
    }

    /// Whether the grid already went to a place in the listing of this new query.
    func takeOpening(for query: LibraryQuery) -> Bool {
        defer { openedQuery = nil }
        return openedQuery == query
    }

    /// The first and the last row showing; nil when no cell is on screen.
    private(set) var visibleRows: ClosedRange<Int>?
    /// Called when `visibleRows` changes: a few times a second while scrolling, not on every frame.
    var onVisibleRowsChange: (ClosedRange<Int>?) -> Void = { _ in }
    private var visibleRowsAreOutdated = false

    /// Where the grid was last seen scrolled while its width stayed the same: read once the cells
    /// have reported their frames (`updateVisibleRows`), which the scroll view's own report precedes.
    private var settled: (row: Int, top: CGFloat)?
    /// The first thumbnail showing whole when the grid last stood still, and how far under the top.
    var settledCell: (row: Int, top: CGFloat)? {
        settled
    }

    /// The thumbnail kept where it is while the width changes, and when the width last changed.
    private var held: (row: Int, top: CGFloat)?
    private var lastResize: ContinuousClock.Instant?
    /// The height of the grid's content as last reported, and how many reports came since the
    /// width last changed.
    private var contentHeight: CGFloat = 0
    private var reportsSinceResize = Int.max / 2
    /// Changes of width closer together than this belong to one resize (the sidebar sliding, the
    /// window's edge being dragged), and keep the same thumbnail in place.
    private static let resizeGap: Duration = .milliseconds(400)

    /// Takes the scroll view's geometry as it changes. While the width of the visible area changes,
    /// answers with the thumbnail to put back where it was each time the rows were made anew: more
    /// or fewer columns make other rows, and the same offset would show other photos (hiding the
    /// sidebar scrolled to older ones). The thumbnail is the one that was first before the resize
    /// began, for the whole of it: reading it again between two steps would take a grid that has
    /// not caught up yet.
    ///
    /// The rows are known to have changed by the height of the content: between two widths that
    /// hold as many columns it stays the same, and so does what the grid shows. Aligning at every
    /// step of the sidebar's animation cost as much again as the layout itself (measured with a
    /// probe, see docs/PLAN.md); aligning once at the first step lost the place at the next change
    /// of columns.
    func update(_ geometry: ScrollGeometry) -> (row: Int, top: CGFloat)? {
        let previous = containerSize
        containerSize = geometry.containerSize
        rowsChanged = geometry.contentSize.height != contentHeight
        contentHeight = geometry.contentSize.height
        guard previous.width > 0, previous.width != containerSize.width else {
            if !isResizing {
                held = nil
            }
            // The new height can come one report after the new width.
            defer { reportsSinceResize += 1 }
            return rowsChanged && reportsSinceResize < 2 ? held : nil
        }
        if !isResizing || held == nil {
            held = settled
        }
        lastResize = .now
        reportsSinceResize = 0
        return rowsChanged ? held : nil
    }

    private var isResizing: Bool {
        lastResize.map { ContinuousClock.now - $0 < Self.resizeGap } ?? false
    }

    /// The place the grid was last asked to open at, the size of the visible area it was aligned
    /// in, and until when it is worth aligning again.
    private var arrival: (place: GridPlace, size: CGSize, until: ContinuousClock.Instant)?
    /// How long after a grid opened at a place its size may still be settling.
    private static let settlingTime: Duration = .seconds(1)

    /// Notes that the grid was just scrolled to `place`. A window lays its columns out in several
    /// passes when a library's view appears (measured with a probe: a visible area of 100 × 100,
    /// then 24 wide, then the real one), and a scroll made in a provisional size is lost: the place
    /// is aligned again each time the size changes, for a moment.
    ///
    /// With `monthsArePending`, the months of the rows aren't all read yet: the place is kept for
    /// when they are (`takePlaceAwaitingMonths()`), unless the grid is taken elsewhere meanwhile.
    func arrive(at place: GridPlace, monthsArePending: Bool) {
        arrival = (place, containerSize, .now + Self.settlingTime)
        placeAwaitingMonths = monthsArePending && !place.isEnd && place != .start ? place : nil
    }

    /// The place the grid opened at before the months of its rows were read, to go back to once
    /// they are; nil when it opened with its months, or was taken elsewhere since.
    private var placeAwaitingMonths: GridPlace?

    func takePlaceAwaitingMonths() -> GridPlace? {
        defer { placeAwaitingMonths = nil }
        return placeAwaitingMonths
    }

    /// The user scrolls, or the grid goes to another row for them (an arrow key, a month picked):
    /// it is no longer at the place it opened at.
    func leavePlace() {
        placeAwaitingMonths = nil
    }

    /// The place to scroll to again, when the visible area changed size since it was last aligned.
    func placeToAlignAgain() -> GridPlace? {
        guard let current = arrival else { return nil }
        guard ContinuousClock.now < current.until else {
            arrival = nil
            return nil
        }
        guard hasSize, current.size != containerSize else { return nil }
        arrival?.size = containerSize
        return current.place
    }

    /// How many thumbnails a row holds when they are `side` wide: the arithmetic of `LazyVGrid`'s
    /// adaptive columns, in the width the padding leaves.
    func columns(forSide side: Double) -> Int {
        let width = containerSize.width - 2 * Self.padding
        return max(Int(((width + Self.spacing) / (side + Self.spacing)).rounded(.down)), 1)
    }

    /// True when the cell is laid out and shows whole in the visible area.
    func showsWhole(_ index: Int) -> Bool {
        guard let frame = frames[index] else { return false }
        return frame.minY >= 0 && frame.maxY <= containerSize.height
    }

    /// False until the scroll view has reported its size: nothing can be aligned in it before.
    var hasSize: Bool {
        containerSize.height > 0
    }

    /// The scroll view's container as last reported, for the log.
    var size: CGSize {
        containerSize
    }

    /// The first thumbnail showing whole, and how far its top is under the top of the visible area:
    /// what tells where the grid is scrolled. The first one showing at all when none shows whole
    /// (thumbnails taller than the window); nil when no cell is on screen.
    var topCell: (row: Int, top: CGFloat)? {
        var whole: (row: Int, top: CGFloat)?
        var cut: (row: Int, top: CGFloat)?
        for (index, frame) in frames where frame.maxY > 0 && frame.minY < containerSize.height {
            if frame.minY >= 0 {
                if index < whole?.row ?? .max {
                    whole = (index, frame.minY)
                }
            } else if index < cut?.row ?? .max {
                cut = (index, frame.minY)
            }
        }
        return whole ?? cut
    }

    func cellDidLayout(_ index: Int, frame: CGRect, cell: GridCellPlace.ID) {
        frames[index] = frame
        owners[index] = cell
        setNeedsVisibleRows()
    }

    /// Only the cell that told the frame takes it away: the one leaving a row is told gone after
    /// the one taking that row has told its frame (see `GridCellPlace`).
    func cellDidDisappear(_ index: Int, cell: GridCellPlace.ID) {
        guard owners[index] == cell else { return }
        frames[index] = nil
        owners[index] = nil
        setNeedsVisibleRows()
    }

    /// Every cell on screen reports its frame on each scroll frame: the rows showing are worked out
    /// once they all have, at the next turn of the main actor, rather than once per cell.
    private func setNeedsVisibleRows() {
        guard !visibleRowsAreOutdated else { return }
        visibleRowsAreOutdated = true
        Task { [weak self] in self?.updateVisibleRows() }
    }

    private func updateVisibleRows() {
        visibleRowsAreOutdated = false
        if !isResizing {
            settled = topCell
        }
        var first: Int?
        var last: Int?
        // The grid keeps a few cells beyond its edges: only those crossing the visible area count.
        for (index, frame) in frames where frame.maxY > 0 && frame.minY < containerSize.height {
            first = min(first ?? index, index)
            last = max(last ?? index, index)
        }
        let rows = first.flatMap { first in last.map { first ... $0 } }
        guard rows != visibleRows else { return }
        visibleRows = rows
        onVisibleRowsChange(rows)
    }

    /// How to align a row with the visible area so it shows right under its header, when the row is
    /// the first of its section: the header then sits at the very top of the grid.
    func anchor(underHeaderForSide side: Double) -> UnitPoint {
        unitPoint(forCellTop: headerHeight + Self.spacing, side: side)
    }

    /// `location` is the pointer in the scroll view's coordinate space.
    func beginPinch(at location: CGPoint) {
        anchor = makeAnchor(at: location)
        isPinching = true
    }

    func endPinch() {
        isPinching = false
        anchor = nil
    }

    /// The cell to scroll to, and how to align it with the visible area, so the anchored point stays
    /// put once thumbnails are `side` wide; nil when no cell is on screen.
    func target(forSide side: Double) -> (item: Int, anchor: UnitPoint)? {
        let now = ContinuousClock.now
        if !isPinching, let lastZoom, now - lastZoom > Self.zoomGap {
            anchor = nil
        }
        lastZoom = now
        guard let anchor = anchor ?? makeAnchor(at: CGPoint(x: containerSize.width / 2, y: containerSize.height / 2)) else { return nil }
        self.anchor = anchor
        let top = anchor.pointY - anchor.fractionInCell * (side + 4)
        return (anchor.item, unitPoint(forCellTop: top, side: side))
    }

    /// How to align a cell with the visible area so its top is `top` points under the top of it:
    /// where `topCell` found it.
    func anchor(forCellTop top: CGFloat, side: Double) -> UnitPoint {
        unitPoint(forCellTop: top, side: side)
    }

    /// The alignment that puts the top of a cell `top` points under the top of the visible area, once
    /// thumbnails are `side` wide.
    private func unitPoint(forCellTop top: CGFloat, side: Double) -> UnitPoint {
        let cellHeight = side + 4
        // A unit point u aligns the cell's point at u of its height with the container's point at u of
        // its height, so the cell's top lands at u * (container - cell).
        let room = containerSize.height - cellHeight
        return UnitPoint(x: 0, y: room > 0 ? min(max(top / room, 0), 1) : 0)
    }

    /// The cell under `point`, or the nearest one when the point is between cells.
    private func makeAnchor(at point: CGPoint) -> Anchor? {
        guard let (item, frame) = frames.min(by: { Self.distance(from: point, to: $0.value) < Self.distance(from: point, to: $1.value) }) else {
            return nil
        }
        return Anchor(item: item, pointY: point.y, fractionInCell: (point.y - frame.minY) / frame.height)
    }

    private static func distance(from point: CGPoint, to frame: CGRect) -> CGFloat {
        let dx = max(frame.minX - point.x, 0, point.x - frame.maxX)
        let dy = max(frame.minY - point.y, 0, point.y - frame.maxY)
        return dx * dx + dy * dy
    }
}

/// What a cell asks of its grid. One object, the same from one update to the next, where closures
/// passed to the cell would be new ones each time and make every cell look changed.
@MainActor
final class AssetGridActions {
    var open: (LibraryAsset.ID) -> Void = { _ in }
    var click: (LibraryAsset.ID, Int) -> Void = { _, _ in }
    /// An arrow key, and whether ⇧ is held.
    var move: (GridMove, Bool) -> Void = { _, _ in }
    var appear: (Int) -> Void = { _ in }
    /// The cell of a row left the screen; with the cell's identity, as for the frames below.
    var disappear: (Int, GridCellPlace.ID) -> Void = { _, _ in }
    /// The cell's frame in the scroll view's coordinate space, and its photo's in the window,
    /// whenever they change.
    var layout: (Int, CGRect, CGRect, GridCellPlace.ID) -> Void = { _, _, _, _ in }
    /// The cell at this row shows these pixels of this photo.
    var show: (Int, LibraryAsset.ID, CGImage) -> Void = { _, _, _ in }
    /// The photo flying back from the editor, whose cell stays hidden until it has landed.
    var landing: PhotoLanding?
    /// The photo's frame in the grid's content, which scrolling doesn't change (`GridMarquee.space`).
    var contentLayout: (Int, CGRect, GridCellPlace.ID) -> Void = { _, _, _ in }
    var copyAdjustments: (LibraryAsset) -> Void = { _ in }
    var pasteAdjustments: (LibraryAsset) -> Void = { _ in }
    var adjustDate: (LibraryAsset) -> Void = { _ in }
    var location: (LocationCommand, LibraryAsset) -> Void = { _, _ in }
    var export: (LibraryAsset) -> Void = { _ in }
    var exportOriginals: (LibraryAsset) -> Void = { _ in }
    var showInFinder: (LibraryAsset) -> Void = { _ in }
    /// The photo clicked alone, whatever is selected: there is one place to go to.
    var showWhole: (LibraryAsset) -> Void = { _ in }
    var duplicate: (LibraryAsset) -> Void = { _ in }
    var rawFiles: (RAWFileCommand, LibraryAsset) -> Void = { _, _ in }
    var newFolder: (LibraryAsset) -> Void = { _ in }
    var delete: (LibraryAsset) -> Void = { _ in }
    var restore: (LibraryAsset) -> Void = { _ in }
    /// Writes a favorite, a rating or a flag to the photos the menu acts on.
    var decide: (LibraryDecision, LibraryAsset) -> Void = { _, _ in }
    /// The heart on a photo: that photo alone, selected or not, as in Photos.
    var toggleFavorite: (LibraryAsset) -> Void = { _ in }
    /// The photos a context menu acts on, by identifier: the selection when the photo is part of it.
    var targetIDs: (LibraryAsset) -> [LibraryAsset.ID] = { [$0.id] }
    var albums: AlbumsAction?

    /// The photo whose context menu was last built, and when.
    private var menuOpening: (id: LibraryAsset.ID, index: Int, at: ContinuousClock.Instant)?
    /// A menu is tracked right after it is built: one built longer ago than this isn't the menu
    /// that is opening now (the menu bar, a pop-up button).
    private static let menuOpeningDelay = Duration.milliseconds(500)

    /// Called while the context menu of a photo is being built for display.
    func menuIsOpening(for id: LibraryAsset.ID, at index: Int) {
        menuOpening = (id, index, .now)
    }

    /// The photo whose context menu is opening now, if any; asked once per menu.
    func takeMenuOpening() -> (id: LibraryAsset.ID, index: Int)? {
        defer { menuOpening = nil }
        guard let menuOpening, ContinuousClock.now - menuOpening.at < Self.menuOpeningDelay else { return nil }
        return (menuOpening.id, menuOpening.index)
    }
}

/// Tells when the context menu it is placed in is built for display. SwiftUI runs a context menu's
/// closure for every tile on every update of the grid, but evaluates the body of a view inside it
/// only when the menu opens, and then only if what it holds changed since it last did (measured
/// with a probe, see docs/PLAN.md): that body is the one place that knows a menu is opening, and
/// for which photo. It must hold items of the menu: a view that adds none is never evaluated.
private struct ContextMenuOpening<Items: View>: View {
    let report: () -> Void
    @ViewBuilder let items: Items

    var body: some View {
        // Not a state change: the report goes to a plain object.
        let _ = report()
        items
    }
}

/// One thumbnail of the grid with its gestures, its context menu and its drag source.
///
/// Equatable, with inputs that only change when the photo, the selection, the zoom or what the menu
/// offers does: an update of the view holding a context menu makes SwiftUI replace every item of the open
/// menu, which closes the submenu the pointer is in (Add to Album), while the menu itself stays.
/// Measured with a probe: the items are replaced on every update of that view, whatever the content;
/// with the content unchanged, only once, at the first update of the window after the menu opened,
/// which the grid triggers itself as soon as a menu opens (`menuNudge`).
struct AssetGridCell: View, Equatable {
    /// What the context menu shows, beyond the photo itself.
    nonisolated struct MenuState: Equatable {
        /// The photos the menu acts on: the selection when the photo is part of it, else 1.
        var count: Int
        /// What they are, for the items that name them: photos, videos or both.
        var noun = MediaNoun.photo
        /// The photos can be opened in the editor, take adjustments and be exported: not those
        /// still on a card.
        var canEdit: Bool
        var canPaste: Bool
        var canAdjustDate: Bool
        /// Nil where the library stores no location: the Location submenu is left out.
        var location: LocationState?
        /// The photo is a file of a folder, which the Finder can show.
        var canShowInFinder: Bool
        var canDuplicate: Bool
        var canChangeRAWFiles: Bool
        /// The commands on RAW files the selection allows, when the menu acts on it.
        var selectionRAWFiles: RAWFileChoice?
        /// The photos are files of a folder, which can go into a new folder made inside it.
        var canMoveToNewFolder: Bool
        var canDelete: Bool
        /// The photos are deleted ones, which can be put back in the library.
        var canRestore: Bool
        /// The title of Show in All Photos; nil where the grid shows the whole library.
        var showWholeTitle: String?
        var albums: AlbumState?
        /// Nil where the library stores no favorite, rating nor flag: the rows are left out.
        var decisions: DecisionState?
        /// Changes after each menu closed, so the menu is built anew the next time it opens.
        var generation = 0
    }

    /// What the Location submenu offers.
    nonisolated struct LocationState: Equatable {
        /// The library keeps the original location apart, to go back to.
        var canRevert: Bool
        /// The pasteboard holds text, which may be a location to paste.
        var canPaste: Bool
    }

    /// What the favorite, rating and flag rows show and offer.
    nonisolated struct DecisionState: Equatable {
        /// True when every photo acted on is a favorite; nil when they differ, or too many are selected to tell.
        var isFavorite: Bool?
        /// The rating of the photos acted on; nil when they differ, or too many are selected to tell.
        var rating: Int?
        var flag: ItemFlag?
        /// Some photo acted on has a rating, or a flag: Remove Rating and Remove Flag are offered.
        var hasRating: Bool
        var hasFlag: Bool
        var canFavorite: Bool
        var canRate: Bool
        var canFlag: Bool
    }

    /// The album items depend on these; the closures of `AlbumsAction` are read from `actions`.
    nonisolated struct AlbumState: Equatable {
        var currentAlbumID: PhotosAlbum.ID?
        var lastAlbum: PhotosAlbum?
        var canRemove: Bool

        @MainActor init(_ albums: AlbumsAction) {
            currentAlbumID = albums.currentAlbumID
            lastAlbum = albums.lastAlbum
            canRemove = albums.remove != nil
        }
    }

    let asset: LibraryAsset
    let index: Int
    let side: CGFloat
    let fit: ThumbnailFit
    let isSelected: Bool
    let menu: MenuState
    let source: any LibrarySource
    let actions: AssetGridActions
    /// The source and the actions count by identity, which can be compared off the main actor.
    private nonisolated let identities: [ObjectIdentifier]
    /// Not read by `body`: where the cell is, to tell it again when it comes back on screen.
    @State private var place = GridCellPlace()
    /// The photo last found to hold a RAW and its JPEG: Photos only tells once the thumbnail asked.
    @State private var pairID: LibraryAsset.ID?
    /// The pointer is over the photo: its heart shows, to make it a favorite.
    @State private var isHovered = false

    init(asset: LibraryAsset, index: Int, side: CGFloat, fit: ThumbnailFit, isSelected: Bool, menu: MenuState,
         source: any LibrarySource, actions: AssetGridActions)
    {
        self.asset = asset
        self.index = index
        self.side = side
        self.fit = fit
        self.isSelected = isSelected
        self.menu = menu
        self.source = source
        self.actions = actions
        identities = [ObjectIdentifier(source), ObjectIdentifier(actions)]
    }

    var body: some View {
        AssetThumbnailView(asset: asset, source: source, side: side, fit: fit, isSelected: isSelected, leavesFavoriteToCell: showsHeart,
                           onShow: { [actions, index, id = asset.id] image in actions.show(index, id, image) },
                           onResources: { [id = asset.id] resources in
                               let pair = resources.isRAW && resources.hasJPEGTwin ? id : nil
                               if pair != pairID {
                                   pairID = pair
                               }
                           })
                           .gesture(TapGesture(count: 2).onEnded { actions.open(asset.id) })
                           // One tap gesture, dispatched on the modifiers held at the time: a plain TapGesture
                           // also fires on modified clicks, so stacking modified variants would double up.
                           .simultaneousGesture(TapGesture().onEnded { actions.click(asset.id, index) })
                           .contextMenu { contextMenu }
                           // To an album of the sidebar, or out of Qaama as a file; with the selection when the photo is
                           // part of it (the grid's `dragContainer`).
                           .modifier(GridDragItem(id: asset.id, isEnabled: menu.canEdit || menu.albums != nil))
                           // Over the gestures, not under them: a click on the heart is the button's alone, and
                           // neither selects the photo nor opens it.
                           .overlay { heart }
                           // Observed by every cell on screen, but it changes only as the editor closes, and back.
                           .opacity(actions.landing?.hiddenAssetID == asset.id ? 0 : 1)
                           .onAppear {
                               actions.appear(index)
                               // Back on screen where it was: its frame didn't change, so nothing else tells it.
                               tellContentFrame()
                           }
                           .onDisappear { actions.disappear(index, place.id) }
                           // Where the cell is on screen, for the grid to know which photo is under the pointer.
                           // And where its photo is in the window, which a photo opened from the cell grows from:
                           // read with the other frame, so it adds no call while scrolling.
                           .onGeometryChange(for: CellFrames.self) { CellFrames(inScrollView: $0.frame(in: .scrollView), inWindow: $0.frame(in: .global)) } action: { frames in
                               actions.layout(index, frames.inScrollView, CenteredRectangle.rect(of: photoSize, in: frames.inWindow), place.id)
                           }
                           // Where the photo is in the grid's content, for the rectangle of selection.
                           .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(GridMarquee.space)) } action: { square in
                               place.square = square
                               tellContentFrame()
                           }
                           // Another photo in the same square (the listing changed under the cell).
                           .onChange(of: photoSize) { tellContentFrame() }
                           // Only the photo answers the pointer, not the square around it: measured with a probe, a
                           // cell otherwise took presses well beyond its photo, unevenly from row to row.
                           .contentShape(CenteredRectangle(size: photoSize))
                           .onHover { isHovered = $0 }
    }

    /// The commands on RAW files for this photo alone. The source isn't asked: a cell that read it
    /// would be refreshed apart from the grid.
    private var ownRAWFiles: RAWFileChoice? {
        RAWFileChoice([asset]) { $0.pairedAssetID != nil || pairID == $0.id }
    }

    /// A favorite's heart, and the empty one of the photo under the pointer, where the thumbnail draws
    /// its marks: the photo's bottom leading corner. Only where the library stores favorites.
    private var showsHeart: Bool {
        menu.decisions?.canFavorite == true && (asset.isFavorite || isHovered)
    }

    private var heart: some View {
        ZStack(alignment: .bottomLeading) {
            Color.clear
                .allowsHitTesting(false)
            if showsHeart {
                FavoriteHeartButton(isFavorite: asset.isFavorite) { actions.toggleFavorite(asset) }
                    .padding(AssetThumbnailView.marksPadding)
            }
        }
        // The thumbnail's marks are laid out around the photo and its selection ring.
        .frame(width: photoSize.width + 2 * SelectionRing.width, height: photoSize.height + 2 * SelectionRing.width)
    }

    private func tellContentFrame() {
        guard let square = place.square else { return }
        actions.contentLayout(index, CenteredRectangle.rect(of: photoSize, in: square), place.id)
    }

    /// The photo drawn inside the square of the cell.
    private var photoSize: CGSize {
        fit.displaySize(inSquare: side, aspectRatio: asset.aspectRatio)
    }

    @ViewBuilder
    private var contextMenu: some View {
        if menu.canEdit {
            ContextMenuOpening(report: { actions.menuIsOpening(for: asset.id, at: index) }) {
                Button(asset.isVideo ? "Open" : "Open in Editor") { actions.open(asset.id) }
            }
        }
        if let title = menu.showWholeTitle {
            Button(title) { actions.showWhole(asset) }
        }
        if menu.canShowInFinder {
            Button("Show in Finder") { actions.showInFinder(asset) }
        }
        // A video takes no adjustments, and those pasted to a selection skip its videos.
        if menu.canEdit, !asset.isVideo {
            Divider()
            Button("Copy Adjustments") { actions.copyAdjustments(asset) }
                .disabled(!asset.hasEdit)
            Button(menu.count > 1 ? "Paste Adjustments to \(menu.count) Photos" : "Paste Adjustments") { actions.pasteAdjustments(asset) }
                .disabled(!menu.canPaste)
        }
        if menu.canAdjustDate || menu.location != nil {
            Divider()
        }
        if menu.canAdjustDate {
            Button(menu.count > 1 ? "Adjust Date & Time of \(menu.count) \(menu.noun.title(count: menu.count))…" : "Adjust Date & Time…") { actions.adjustDate(asset) }
        }
        if let location = menu.location {
            // Whether the photos have a location to remove or revert isn't read here: the menu is
            // built for every thumbnail on every update. The items do nothing to photos they don't concern.
            Menu("Location") {
                Button("Assign Location…") { actions.location(.assign, asset) }
                    // The Info panel, where the place is chosen, shows that many photos at most.
                    .disabled(menu.count > AssetInfoModel.selectionLimit)
                Button("Remove Location") { actions.location(.remove, asset) }
                if location.canRevert {
                    Button("Revert to Original Location") { actions.location(.revert, asset) }
                }
                Divider()
                Button("Copy Location") { actions.location(.copy, asset) }
                    .disabled(asset.location == nil)
                Button(menu.count > 1 ? "Paste Location to \(menu.count) \(menu.noun.title(count: menu.count))" : "Paste Location") { actions.location(.paste, asset) }
                    .disabled(!location.canPaste)
            }
        }
        if menu.albums != nil {
            Divider()
            AlbumMenuItems(albums: actions.albums, placement: .contextMenu(count: menu.count, noun: menu.noun)) { actions.targetIDs(asset) }
        }
        if let decisions = menu.decisions {
            Divider()
            DecisionMenuItems(placement: .contextMenu, isFavorite: decisions.isFavorite, rating: decisions.rating, flag: decisions.flag,
                              hasRating: decisions.hasRating, hasFlag: decisions.hasFlag,
                              setFavorite: decisions.canFavorite ? { actions.decide(.favorite($0), asset) } : nil,
                              setRating: decisions.canRate ? { actions.decide(.rating($0), asset) } : nil,
                              setFlag: decisions.canFlag ? { actions.decide(.flag($0), asset) } : nil)
        }
        if menu.canDuplicate || menu.canMoveToNewFolder || menu.canEdit {
            Divider()
        }
        if menu.canDuplicate {
            Button(PhotoFilingAction.duplicateTitle(count: menu.count, noun: menu.noun)) { actions.duplicate(asset) }
        }
        // For the RAW photos of a selection, whose other photos are left as they are.
        if menu.canChangeRAWFiles {
            RAWFileMenuItems(choice: menu.count > 1 ? menu.selectionRAWFiles : ownRAWFiles, isMenuBar: false) { actions.rawFiles($0, asset) }
        }
        if menu.canMoveToNewFolder {
            Button(PhotoFilingAction.newFolderTitle) { actions.newFolder(asset) }
        }
        if menu.canEdit, !asset.isVideo {
            Button(menu.count > 1 ? "Export \(menu.count) Photos…" : "Export…") { actions.export(asset) }
        }
        if menu.canEdit {
            Button(menu.count > 1 ? "Export \(menu.count) Unmodified Originals…" : "Export Unmodified Original…") { actions.exportOriginals(asset) }
        }
        if menu.canDelete {
            // Last and apart, as what destroys is in a context menu.
            if menu.canEdit {
                Divider()
                Button(PhotoFilingAction.deleteTitle(count: menu.count, noun: menu.noun), role: .destructive) { actions.delete(asset) }
            } else {
                // The only items of the photos of a device and of the deleted ones: they are the
                // ones that tell the menu opens.
                ContextMenuOpening(report: { actions.menuIsOpening(for: asset.id, at: index) }) {
                    if menu.canRestore {
                        Button(PhotoFilingAction.restoreTitle(count: menu.count, noun: menu.noun)) { actions.restore(asset) }
                        Divider()
                    }
                    Button(PhotoFilingAction.deleteTitle(count: menu.count, noun: menu.noun), role: .destructive) { actions.delete(asset) }
                }
            }
        }
    }

    nonisolated static func == (lhs: AssetGridCell, rhs: AssetGridCell) -> Bool {
        lhs.asset == rhs.asset && lhs.index == rhs.index && lhs.side == rhs.side && lhs.fit == rhs.fit
            && lhs.isSelected == rhs.isSelected && lhs.menu == rhs.menu && lhs.identities == rhs.identities
    }
}

/// Lets a cell be dragged, where the photo can go somewhere: what is dragged comes from the grid's
/// `dragContainer`.
struct GridDragItem: ViewModifier {
    let id: LibraryAsset.ID
    let isEnabled: Bool

    func body(content: Content) -> some View {
        if isEnabled {
            content.draggable(containerItemID: id)
        } else {
            content
        }
    }
}

/// A rectangle of a given size at the center of the frame it is drawn in: the photo inside the
/// square of its cell.
/// A cell's frame in the scroll view's coordinate space and in the window, read together.
nonisolated struct CellFrames: Equatable {
    var inScrollView: CGRect
    var inWindow: CGRect
}

nonisolated struct CenteredRectangle: Shape {
    let size: CGSize

    func path(in rect: CGRect) -> Path {
        Path(Self.rect(of: size, in: rect))
    }

    static func rect(of size: CGSize, in rect: CGRect) -> CGRect {
        CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height)
    }
}

/// The header of a month in the grid: its name and how many photos it holds here, as a plain
/// title above its first row.
struct GridSectionHeader: View {
    let title: String
    let count: Int

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.title3.weight(.semibold))
            Text("^[\(count) photo](inflect: true)")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .padding(.top, 10)
        .padding(.bottom, 2)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

#Preview("Sample library") {
    @Previewable @State var selection: Set<LibraryAsset.ID> = ["sample-1", "sample-2"]
    AssetGridView(source: SampleLibrarySource(), selection: $selection) { _ in }
        .frame(width: 720, height: 500)
}

#Preview("Months") {
    @Previewable @State var selection: Set<LibraryAsset.ID> = []
    AssetGridView(source: SampleLibrarySource(count: 60, daysApart: 4), selection: $selection) { _ in }
        .frame(width: 720, height: 500)
}

#Preview("Empty") {
    @Previewable @State var selection: Set<LibraryAsset.ID> = []
    AssetGridView(source: SampleLibrarySource(count: 0), selection: $selection) { _ in }
        .frame(width: 400, height: 300)
}

private extension GridMove {
    /// The move of an arrow key; only arrow keys are handed to the grid's key handler.
    init(_ key: KeyEquivalent) {
        self = switch key {
        case .leftArrow: .left
        case .rightArrow: .right
        case .upArrow: .up
        default: .down
        }
    }
}

/// Whether images from another app are dragged over the grid: read by its tint alone
/// (`GridDropHighlight`), never by the grid's body, which a drag would otherwise build again at
/// every row it crosses.
@Observable
final class GridDropState {
    var isTargeted = false
}

/// A line of the accent color around the grid while images from another app are dragged over it,
/// as the Finder marks a window that takes a drop.
private struct GridDropHighlight: View {
    let drops: GridDropState

    var body: some View {
        RoundedRectangle(cornerRadius: 6)
            .strokeBorder(Color.accentColor, lineWidth: drops.isTargeted ? 3 : 0)
            .allowsHitTesting(false)
    }
}

/// Takes images dropped from another app on the grid, where `takeFiles` is given; the grid's own
/// photos are refused without reading anything (`PhotoDrop`).
private struct GridFileDrop: ViewModifier {
    let drops: GridDropState
    let takeFiles: (([NSItemProvider]) -> Bool)?

    func body(content: Content) -> some View {
        if let takeFiles {
            let drop = PhotoDrop(target: "grid", operation: { .copy }, isTargeted: { drops.isTargeted = $0 }, perform: nil, takeFiles: takeFiles)
            content.onDrop(of: drop.types, delegate: drop)
        } else {
            content
        }
    }
}
