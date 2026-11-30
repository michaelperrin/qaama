import EditModel
import EditorKit
import LibraryKit
import SwiftUI

/// Detail column of a library: the thumbnail grid or, for libraries that know where their photos
/// were taken, the map of them; both replaced by the editor while a photo is open. All keep the
/// window's inspector on their right (the system's, `inspector(isPresented:)`): the selected
/// photos' Info panel next to the grid and the map, the editor's tabs next to the canvas.
struct LibraryContentView: View {
    let source: any LibrarySource
    /// The albums the photos can be filed in; nil for libraries without albums (folders).
    var albums: AlbumFiling?
    /// The window's maps, so this library's map is found as it was left when the sidebar comes back
    /// to it; nil (previews) keeps one for as long as this view lives.
    var maps: PhotoMapModels?
    /// True for the map of every library: there is no grid to switch to, only that of a group
    /// opened from the map.
    var showsOnlyMap = false
    /// A sentence to show above the grid for as long as this library is: what Recently Deleted is.
    var notice: String?
    /// The stay in the editor, from opening a photo to closing; it moves from photo to photo by itself.
    @State private var editorSession: EditorSession?
    @State private var selection: Set<LibraryAsset.ID> = []
    /// One setting for the grid and the editor, so the column stays put when a photo is opened.
    @AppStorage(InspectorControls.visibilityKey) private var isInspectorVisible = true
    /// The Adjust Date & Time dialog, opened from the Image menu, the grid's context menu or the Info panel.
    @State private var dateEdit: CaptureDateEditModel?
    /// Image › Location › Assign Location… and the context menu's, for the Info panel to take.
    @State private var locationRequest = LocationEditRequest()
    /// What went wrong with a rating or a flag set from the Image menu, or with an album change.
    @State private var decisionError: String?
    /// The name being asked for a new album made from photos.
    @State private var albumDialog: AlbumDialog?
    /// The search for the album to add photos to, opened from the Add to Album menus.
    @State private var albumSearch: AlbumSearchRequest?
    /// The photos to delete once the user has confirmed, in libraries that need it asked.
    @State private var deletion: DeletionRequest?
    /// The month at the top of the grid and the jumps asked from the toolbar's month button.
    @State private var navigator = TimelineNavigator()
    /// Grid or map, for every library that has a map.
    @AppStorage(LibraryDisplay.key) private var display = LibraryDisplay.grid
    @State private var ownMaps = PhotoMapModels()
    /// The app's Filter panels, so this library's panel is found as it was left; nil (previews)
    /// keeps them for as long as this view lives.
    @Environment(LibraryFilterPanels.self) private var filterPanels: LibraryFilterPanels?
    @State private var ownFilterPanels = LibraryFilterPanels()
    /// Saves the Filter panel's settings as a preset of this library and updates the preset on screen, where the window can.
    @Environment(\.filterPresetSaving) private var presetSaving
    /// The window's title when it isn't the library's name: the preset the library is shown for.
    @Environment(\.libraryTitle) private var title
    /// Where the grid is scrolled, for the grid that comes back after the editor or after Back.
    @State private var gridPlace = GridPlaceKeeper()
    @Environment(\.undoManager) private var undoManager
    /// The way to the albums named in the Info panels, and back.
    @Environment(\.libraryVisits) private var visits
    @Environment(\.listingIsCurrent) private var listingIsCurrent

    var body: some View {
        content
            .environment(\.albumNavigation, albumNavigation)
            .environment(\.locationEditRequest, locationRequest)
            .onAppear(perform: arrive)
            // A folder's view stays for its subdirectories: the grid goes where it was in the one
            // come to once its photos are listed, and the place in the one left is noted first.
            .onChange(of: listingIsCurrent) { arrive() }
            .onChange(of: visits?.location) { before, _ in leave(before) }
            // The library this view was last drawn for: by the time it goes, the window is on another.
            .onDisappear { [location = visits?.location] in leave(location) }
            // Where the grid is scrolled is kept for the next launch when the app is left: on
            // quitting, and each time it goes to the background, should it never quit properly.
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in keepPlace() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in keepPlace() }
            .focusedSceneValue(\.backAction, backAction)
            .focusedSceneValue(\.forwardAction, forwardAction)
            // View › Show Inspector acts on this window, grid or editor.
            .focusedSceneValue(\.hasInspector, true)
            .focusedSceneValue(\.adjustDateAction, adjustDateAction)
            .focusedSceneValue(\.geometryChangeAction, geometryChangeAction)
            .focusedSceneValue(\.decisionsAction, decisionsAction)
            .focusedSceneValue(\.locationAction, locationAction)
            .focusedSceneValue(\.albumsCommand, albumsCommand)
            .focusedSceneValue(\.photoFilingAction, filingAction)
            .deletionConfirmation($deletion, onConfirm: delete)
            .focusedSceneValue(\.goToMonthAction, goToMonthAction)
            .focusedSceneValue(\.libraryDisplayAction, displayAction)
            .albumDialogs($albumDialog, editor: albums?.editor, error: $decisionError)
            .alert("Couldn't Update the Photos", isPresented: Binding(get: { decisionError != nil }, set: {
                if !$0 {
                    decisionError = nil
                }
            })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(decisionError ?? "")
            }
            // Above both the grid and the editor: the Image menu opens it from either.
            .sheet(item: $dateEdit) { model in
                CaptureDateEditView(model: model, undoManager: undoManager) { dateEdit = nil }
            }
            .sheet(item: $albumSearch) { request in
                AlbumSearchView(model: request.model, photoCount: request.assetIDs.count, onPick: { album in
                    // Return can ask twice, through the field and through the Add button.
                    guard albumSearch?.id == request.id else { return }
                    albumSearch = nil
                    add(request.assetIDs, to: album)
                }, onCancel: { albumSearch = nil })
            }
    }

    /// Image › Adjust Date & Time…: the photo open in the editor, else the grid's selection; nil
    /// (the command is disabled) when there is neither, or the source can't store a corrected date.
    /// The photos are looked up when the command runs, not on every update of the view.
    private var adjustDateAction: AdjustDateAction? {
        guard source.capabilities.contains(.captureDate) else { return nil }
        if let editorSession {
            return AdjustDateAction { adjustDate(of: [editorSession.model.asset].compactMap(\.self)) }
        }
        guard !selection.isEmpty else { return nil }
        return AdjustDateAction { adjustDate(of: selection.compactMap { source.asset(id: $0) }) }
    }

    /// Image › Rotate and Flip, and the toolbar's Rotate Left, on the selection; nil without one, in
    /// a source that can't be edited, and in the editor, whose photo goes through its model.
    private var geometryChangeAction: GeometryChangeAction? {
        guard editorSession == nil, source.capabilities.contains(.editing), !selection.isEmpty else { return nil }
        return GeometryChangeAction { change in
            let assets = selection.compactMap { source.asset(id: $0) }
            Task {
                do {
                    try await BatchEditing.apply(change, to: assets, in: source, undoManager: undoManager)
                } catch {
                    decisionError = error.localizedDescription
                }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let editorSession {
            EditorView(session: editorSession, filing: filingAction, removeFromAlbum: albumsCommand?.action.remove.map { remove in { remove([]) } })
                .navigationTitle(title ?? source.displayName)
                .navigationSubtitle("Editing")
                .toolbar {
                    // Icon-only toolbar buttons get the system's round Liquid Glass bezel.
                    ToolbarItem(placement: .navigation) {
                        Button("Back", systemImage: "chevron.left") { closeEditor(editorSession) }
                            // Escape leaves the editor, as its Close button did.
                            .keyboardShortcut(.cancelAction)
                            .help("Back to the photos")
                    }
                }
        } else {
            browser
        }
    }

    /// The grid or the map, with the Info panel and the toolbar they share.
    private var browser: some View {
        let showsMap = showsMap
        return Group {
            Group {
                if showsMap {
                    PhotoMapView(source: source, model: map, selection: $selection, onOpen: showMapGroup)
                        .safeAreaInset(edge: .top, spacing: 0) {
                            if source.indexingProgress != nil {
                                IndexingNoticeView(notice: "Still indexing: the map will be complete when it finishes.", progress: source.indexingProgress)
                            }
                        }
                } else {
                    // The grid waits for a side column to have slid in or out before taking its new width.
                    SettledWidth(trailingColumnWidth: EditorInspector.width) {
                        AssetGridView(source: source, selection: $selection, onOpen: openEditor,
                                      onAdjustDate: adjustDate, onLocation: runLocation, albums: albumsAction, onDuplicate: duplicate,
                                      onDelete: askToDelete, onRestore: restore,
                                      navigator: navigator, place: gridPlace)
                            .safeAreaInset(edge: .top, spacing: 0) {
                                if let indexing = source.indexingNotice {
                                    IndexingNoticeView(notice: indexing, progress: source.indexingProgress)
                                } else if let notice {
                                    IndexingNoticeView(notice: notice, progress: nil, action: deleteAllAction)
                                }
                            }
                    }
                }
            }
            // Without it the row settles at the grid's ideal width, one column of thumbnails.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // The system's inspector: the same floating panel as the sidebar, which the map runs beneath.
        // The Info form is light: unlike the editor's, nothing depends on it staying alive.
        .inspector(isPresented: $isInspectorVisible) {
            LibraryInspector(source: source, selection: selection, onAdjustDate: adjustDate)
                .inspectorColumnWidth(EditorInspector.width)
        }
        .navigationTitle(title ?? source.displayName)
        // The grid's subtitle starts with the dates on screen, which change as it scrolls: set from
        // a view of its own, so scrolling doesn't run this body again.
        .background {
            if showsMap {
                Color.clear.navigationSubtitle(mapSubtitle)
            } else {
                GridSubtitle(navigator: navigator, details: subtitle)
            }
        }
        .toolbar {
            // Back leaves a group of the map for the map first, then goes to the library shown before.
            if visits != nil || isShowingMapGroup {
                ToolbarItem(placement: .navigation) {
                    HistoryButtons(back: backAction, forward: forwardAction)
                }
            }
            if source.hasPlaces, !showsOnlyMap {
                ToolbarItem {
                    LibraryDisplayPicker(display: Binding(get: { showsMap ? .map : .grid }, set: show))
                }
            }
            if showsMap {
                ToolbarItem {
                    SatelliteToggle()
                }
            } else {
                ToolbarItem {
                    MonthButton(navigator: navigator, timeline: source.timeline)
                }
                ToolbarItem {
                    ThumbnailSizeSlider()
                }
                ToolbarItem {
                    ThumbnailFitToggle()
                }
            }
            LibraryQueryToolbar(source: source, panels: filterPanels ?? ownFilterPanels, presets: presetSaving, showsSort: !showsMap)
            if source.capabilities.contains(.editing) {
                // Share and Rotate Left share a capsule, as in Photos and in the editor.
                ToolbarSpacer(.fixed, placement: .primaryAction)
                ToolbarItem(placement: .primaryAction) {
                    PhotoShareLink(photos: selection.map { OutgoingPhoto.make(id: $0, in: source) })
                        .help("Share the selected photos")
                }
                ToolbarItem(placement: .primaryAction) {
                    RotateLeftButton { geometryChangeAction?.run(.rotateLeft) }
                        .disabled(geometryChangeAction == nil)
                }
            }
            ToolbarSpacer(.fixed, placement: .primaryAction)
            ToolbarItem(placement: .primaryAction) {
                InspectorVisibilityToggle(isVisible: $isInspectorVisible)
            }
        }
        .searchable(text: searchText, placement: .toolbar, prompt: "Search names and keywords")
        .searchSuggestions {}
    }

    /// The map's photos and where it was left; loaded when the map first shows.
    private var map: PhotoMapModel {
        (maps ?? ownMaps).model(for: source)
    }

    /// The map takes the grid's place when it is asked for and the library has one; a group of the
    /// map being looked at shows in the grid.
    private var showsMap: Bool {
        (showsOnlyMap || display == .map && source.hasPlaces) && !isShowingMapGroup
    }

    /// True while the grid lists the photos of a group opened from the map. Read from the query,
    /// which outlives this view: coming back to the library later still offers the way back.
    private var isShowingMapGroup: Bool {
        source.query.onlyAssetIDs != nil
    }

    /// A double click on a group of the map: the grid lists its photos, until Back.
    private func showMapGroup(_ assetIDs: [LibraryAsset.ID]) {
        guard !assetIDs.isEmpty else { return }
        selection = []
        source.query.onlyAssetIDs = Set(assetIDs)
    }

    /// The toolbar's switch and the View menu. Either way, a group of the map is no longer looked at.
    private func show(_ display: LibraryDisplay) {
        self.display = display
        if isShowingMapGroup {
            source.query.onlyAssetIDs = nil
        }
    }

    /// View › as Grid and as Map; nil (the commands are disabled) in the editor and without a map.
    private var displayAction: LibraryDisplayAction? {
        guard editorSession == nil, source.hasPlaces, !showsOnlyMap else { return nil }
        return LibraryDisplayAction(current: showsMap ? .map : .grid, show: show)
    }

    /// View › Go to Month…: opens the month picker of the grid; nil (the command is disabled) in the
    /// editor, and while the months aren't known (another sort order, dates still being read).
    private var goToMonthAction: GoToMonthAction? {
        guard editorSession == nil, let timeline = source.timeline, timeline.isComplete, !timeline.sections.isEmpty else { return nil }
        return GoToMonthAction { navigator.isPickerPresented = true }
    }

    /// Image › Rating and Image › Flag: the photo open in the editor, else the grid's selection; nil
    /// when there is neither. In the grid the current values are only read for a selection small
    /// enough to resolve on every update; the photos to write are looked up when a command runs.
    private var decisionsAction: DecisionsAction? {
        let capabilities = source.capabilities
        if let editorSession {
            let model = editorSession.model
            guard let asset = model.asset else { return nil }
            return DecisionsAction(rating: asset.rating, flag: asset.flag, hasRating: asset.rating > 0, hasFlag: asset.flag != .none,
                                   setRating: capabilities.contains(.rating) ? { rating in Task { await model.setRating(rating) } } : nil,
                                   setFlag: capabilities.contains(.flag) ? { flag in Task { await model.setFlag(flag) } } : nil)
        }
        guard !selection.isEmpty else { return nil }
        let shown = selection.count <= AssetInfoModel.selectionLimit ? selection.compactMap { source.asset(id: $0) } : []
        let isTooLarge = shown.isEmpty
        return DecisionsAction(rating: AssetInfoModel.shared(shown.map(\.rating)), flag: AssetInfoModel.shared(shown.map(\.flag)),
                               hasRating: isTooLarge || shown.contains { $0.rating > 0 },
                               hasFlag: isTooLarge || shown.contains { $0.flag != .none },
                               setRating: capabilities.contains(.rating) ? { decide(.rating($0)) } : nil,
                               setFlag: capabilities.contains(.flag) ? { decide(.flag($0)) } : nil)
    }

    /// Image › Location: the photo open in the editor, else the grid's selection; nil when there is
    /// neither or the source stores no location. What the items can do is read only for a selection
    /// small enough to resolve on every update; Assign Location… needs the Info panel, which shows
    /// that many photos at most.
    private var locationAction: LocationAction? {
        let capabilities = source.capabilities
        guard capabilities.contains(.location) else { return nil }
        let ids = editorSession.map { [$0.model.assetID] } ?? Array(selection)
        guard !ids.isEmpty else { return nil }
        let shown = ids.count <= AssetInfoModel.selectionLimit ? ids.compactMap { source.asset(id: $0) } : nil
        let canRemove = shown.map { $0.contains { source.location(for: $0) != nil } } ?? true
        let canRevert = capabilities.contains(.originalLocation) && (shown.map { $0.contains { source.originalLocation(for: $0) != nil } } ?? true)
        return LocationAction(assign: shown == nil ? nil : { runLocation(.assign, on: ids) },
                              remove: canRemove ? { runLocation(.remove, on: ids) } : nil,
                              revert: canRevert ? { runLocation(.revert, on: ids) } : nil)
    }

    /// A Location item of the Image menu or of the context menu. Assigning shows the Info panel and
    /// has its Location section start editing, the photos selected; the others write at once, as one
    /// undoable step.
    private func runLocation(_ command: LocationCommand, on ids: [LibraryAsset.ID]) {
        switch command {
        case .assign:
            if editorSession == nil {
                selection = Set(ids)
            }
            isInspectorVisible = true
            locationRequest.ask(for: ids)
        case .remove, .revert:
            let assets = ids.compactMap { source.asset(id: $0) }
            Task {
                do {
                    if command == .remove {
                        try await MetadataEditing.removeLocations(of: assets, in: source, undoManager: undoManager)
                    } else {
                        try await MetadataEditing.revertLocations(of: assets, in: source, undoManager: undoManager)
                    }
                } catch {
                    decisionError = error.localizedDescription
                }
            }
        }
    }

    /// Writes a decision to every selected photo, as one undoable step.
    private func decide(_ decision: LibraryDecision) {
        let assets = selection.compactMap { source.asset(id: $0) }
        Task {
            do {
                try await MetadataEditing.apply(assets.map { ($0, decision) }, in: source, undoManager: undoManager)
            } catch {
                decisionError = error.localizedDescription
            }
        }
    }

    /// Filing in albums, for the grid's context menu and the Image menu; nil without albums.
    private var albumsAction: AlbumsAction? {
        guard let albums else { return nil }
        let last = albums.editor.lastAlbumID.flatMap { albums.list.album(id: $0) }
        return AlbumsAction(list: albums.list, currentAlbumID: albums.current?.id,
                            lastAlbum: last?.id == albums.current?.id ? nil : last,
                            add: { album, ids in add(ids, to: album) },
                            search: { ids in searchAlbum(for: ids) },
                            create: { ids in albumDialog = .newAlbum(folderID: nil, assetIDs: ids) },
                            remove: albums.current.map { album in { ids in remove(ids, from: album) } })
    }

    /// Image › Add to Album and its neighbors: the photo open in the editor, else the grid's
    /// selection; nil when there is neither. Taken out of the album it is being stepped through in,
    /// the open photo gives way to the next one.
    private var albumsCommand: AlbumsCommand? {
        guard var action = albumsAction else { return nil }
        if let editorSession {
            action.remove = albums?.current.map { album in { _ in removeOpenPhoto(of: editorSession, from: album) } }
            let id = editorSession.model.assetID
            return AlbumsCommand(action: action) { [id] }
        }
        guard !selection.isEmpty else { return nil }
        return AlbumsCommand(action: action) { Array(selection) }
    }

    /// Opens the search by name among the albums as they are now, the one on screen left out.
    private func searchAlbum(for assetIDs: [LibraryAsset.ID]) {
        guard let albums, !assetIDs.isEmpty else { return }
        albumSearch = AlbumSearchRequest(assetIDs: assetIDs, model: PhotosAlbumPickerModel(tree: albums.list.tree, excluding: albums.current?.id))
    }

    private func add(_ assetIDs: [LibraryAsset.ID], to album: PhotosAlbum) {
        guard let albums, !assetIDs.isEmpty else { return }
        Task {
            do {
                try await albums.editor.add(assetIDs, toAlbum: album.id, undoManager: undoManager)
            } catch {
                decisionError = error.localizedDescription
            }
        }
    }

    /// `departure` is run once photos were removed: what the editor does when its photo was one.
    private func remove(_ assetIDs: [LibraryAsset.ID], from album: PhotosAlbum, then departure: (() -> Void)? = nil) {
        guard let albums, !assetIDs.isEmpty else { return }
        Task {
            do {
                let removed = try await albums.editor.remove(assetIDs, fromAlbum: album.id, undoManager: undoManager)
                // They leave the grid: a selection of photos no longer shown would still be acted on.
                selection.subtract(assetIDs)
                if removed > 0 {
                    departure?()
                }
            } catch {
                decisionError = error.localizedDescription
            }
        }
    }

    /// Takes the photo open in the editor out of the album, then shows the next one.
    private func removeOpenPhoto(of session: EditorSession, from album: PhotosAlbum) {
        remove([session.model.assetID], from: album, then: departure(from: session))
    }

    // MARK: - Albums of the Info panel, and back

    /// What the Info panels name the albums of a photo with, and go to one through.
    private var albumNavigation: AlbumNavigation? {
        visits.map { AlbumNavigation(list: $0.albums, currentID: $0.currentAlbumID, open: openAlbum) }
    }

    /// Leaves this library for an album, noting how it is left for the way back. The photo open
    /// in the editor saves what is left of its edits as the editor closes.
    private func openAlbum(_ id: PhotosAlbum.ID) {
        visits?.open(id, currentPlace)
    }

    /// The selection, where the grid is scrolled and the photo open in the editor, as they are now.
    private var currentPlace: LibraryPlace {
        if let editorSession {
            return LibraryPlace(selection: selection, grid: gridPlace.left, editedAssetID: editorSession.model.assetID)
        }
        return LibraryPlace(selection: selection, grid: showsMap ? nil : gridPlace.read())
    }

    /// Keeps where the grid is scrolled for the app to open on it again (`LastLibrary`).
    private func keepPlace() {
        guard let location = visits?.location else { return }
        if let place = gridPlaceToKeep {
            LastLibrary().keep(place.kept(for: location))
        } else {
            LastLibrary().forgetPlace(in: location)
        }
    }

    /// Where the grid is, for the next time this library shows; nil when it shows none (the map,
    /// a group opened from it).
    private var gridPlaceToKeep: GridPlace? {
        if editorSession != nil {
            return gridPlace.left
        }
        if showsMap || isShowingMapGroup {
            return nil
        }
        // Left before the grid went where it was asked to: that is still where it belongs.
        return gridPlace.pending ?? gridPlace.read() ?? gridPlace.last
    }

    /// Notes where the grid is as this library is left for another one of the sidebar.
    private func leave(_ location: LibrarySelection?) {
        guard let location else { return }
        visits?.arrival.leave(gridPlaceToKeep, at: location)
        gridPlace.last = nil
    }

    /// Puts this library back as it was left, when Back led to it or when the app opens on it; its
    /// grid alone when it is come back to from the sidebar.
    private func arrive() {
        guard listingIsCurrent else { return }
        guard let place = visits?.arrival.take() else {
            if let location = visits?.location, let grid = visits?.arrival.placeLeft(at: location) {
                gridPlace.pending = grid
            }
            return
        }
        selection = place.selection
        if let id = place.editedAssetID, source.asset(id: id) != nil {
            gridPlace.open(id, leavingGridAt: place.grid)
            editorSession = EditorSession(assetID: id, source: source)
        } else {
            gridPlace.pending = place.grid
        }
    }

    /// View › Forward and the toolbar's button: only among libraries, so not from the editor nor
    /// from a group of the map, which Back leaves first.
    private var forwardAction: BackAction? {
        editorSession == nil && !isShowingMapGroup ? visits?.forward : nil
    }

    /// View › Back: what the Back button on screen does. The editor's closes it, the one of a group
    /// of the map shows the map again, and from a library's own view it goes to the library shown
    /// before.
    private var backAction: BackAction? {
        if let editorSession {
            return BackAction(help: "Back to the photos") { closeEditor(editorSession) }
        }
        if isShowingMapGroup {
            return BackAction(help: "Back to the map") { source.query.onlyAssetIDs = nil }
        }
        return visits?.back
    }

    /// Nothing opens where photos can't be edited: a deleted photo is restored first.
    private func openEditor(_ id: LibraryAsset.ID) {
        guard source.capabilities.contains(.editing) else { return }
        gridPlace.open(id, leavingGridAt: gridPlace.read())
        editorSession = EditorSession(assetID: id, source: source)
    }

    // MARK: - Duplicating and deleting

    /// Image › Duplicate, Delete and Restore, and the same in the open photo's context menu: the
    /// photo open in the editor, else the selection; nil when there is neither, or the library can
    /// do none of them.
    private var filingAction: PhotoFilingAction? {
        let capabilities = source.capabilities
        guard !capabilities.isDisjoint(with: [.duplication, .deletion, .restoration]) else { return nil }
        let count: Int
        let targets: () -> [LibraryAsset.ID]
        if let editorSession {
            let id = editorSession.model.assetID
            (count, targets) = (1, { [id] })
        } else if !selection.isEmpty {
            (count, targets) = (selection.count, { Array(selection) })
        } else {
            return nil
        }
        return PhotoFilingAction(count: count,
                                 duplicate: capabilities.contains(.duplication) ? { duplicate(targets()) } : nil,
                                 delete: capabilities.contains(.deletion) ? { askToDelete(targets()) } : nil,
                                 restore: capabilities.contains(.restoration) ? { restore(targets()) } : nil)
    }

    /// Puts deleted photos back in the library, as one undoable step.
    private func restore(_ assetIDs: [LibraryAsset.ID]) {
        let assets = source.assets(withIDs: assetIDs)
        guard !assets.isEmpty else { return }
        Task {
            do {
                try await source.restore(assets, undoManager: undoManager)
                // They leave the grid: a selection of photos no longer shown would still be acted on.
                selection.subtract(assetIDs)
            } catch {
                decisionError = error.localizedDescription
            }
        }
    }

    /// Copies photos in the library, as one undoable step. The copy of an edited photo carries the
    /// edit as it was last saved.
    private func duplicate(_ assetIDs: [LibraryAsset.ID]) {
        let assets = source.assets(withIDs: assetIDs)
        guard !assets.isEmpty else { return }
        Task {
            do {
                try await source.duplicate(assets, undoManager: undoManager)
            } catch {
                decisionError = error.localizedDescription
            }
        }
    }

    /// Deletes photos once it is confirmed: by this window's alert, or by the system's own where
    /// the library has one (Photos), which a second question before it would only double.
    private func askToDelete(_ assetIDs: [LibraryAsset.ID]) {
        askToDelete(assetIDs.compactMap { source.asset(id: $0) })
    }

    /// Delete All, next to what Recently Deleted says of itself: every photo listed there, the
    /// filters in place included, is deleted from the Photos library. Nil in the other libraries.
    private var deleteAllAction: IndexingNoticeView.Action? {
        guard source.capabilities.contains(.restoration), source.capabilities.contains(.deletion) else { return nil }
        return IndexingNoticeView.Action(title: "Delete All", help: "Delete every photo listed here from the Photos library",
                                         isDisabled: source.assets.isEmpty)
        {
            // The rows themselves: looking each photo up by identifier would take a request apiece.
            askToDelete(Array(source.assets))
        }
    }

    private func askToDelete(_ assets: [LibraryAsset]) {
        guard !assets.isEmpty else { return }
        if let notice = source.deletionNotice(for: assets) {
            deletion = DeletionRequest(assets: assets, notice: notice)
        } else {
            delete(assets)
        }
    }

    /// Deletes photos, as one step (undoable where the library can put a photo back). The photo
    /// open in the editor gives way to the next one.
    private func delete(_ assets: [LibraryAsset]) {
        let ids = assets.map(\.id)
        let departure = editorSession.flatMap { session in ids.contains(session.model.assetID) ? departure(from: session) : nil }
        let edited = departure != nil ? editorSession?.model : nil
        Task {
            do {
                // Its last change written first: it goes to the Trash with it, and comes back with it.
                await edited?.saveChanges()
                // False: the user said no to the system's question.
                guard try await source.delete(assets, undoManager: undoManager) else { return }
                selection.subtract(ids)
                departure?()
            } catch {
                decisionError = error.localizedDescription
            }
        }
    }

    /// What the editor does once its photo has left the listing (deleted, or taken out of the
    /// album): show the photo that followed it, else the one before, else go back to the grid.
    /// Asked before the change, while the photo still has neighbors.
    private func departure(from session: EditorSession) -> () -> Void {
        let id = session.model.assetID
        let next = session.neighbor(offset: 1) ?? session.neighbor(offset: -1)
        return {
            // The user moved on by themselves while the change was being made.
            guard editorSession === session, session.model.assetID == id else { return }
            if let next {
                session.show(next)
            } else {
                selection = []
                gridPlace.close(on: id, row: nil)
                editorSession = nil
            }
        }
    }

    private func adjustDate(of assets: [LibraryAsset]) {
        guard !assets.isEmpty else { return }
        dateEdit = CaptureDateEditModel(assets: assets, source: source)
    }

    /// Returns to the grid, from the toolbar's Back button (or Escape) and View › Back.
    private func closeEditor(_ session: EditorSession) {
        // Back in the grid, the photo last edited is the one selected, and the grid is where it was.
        let id = session.model.assetID
        selection = [id]
        gridPlace.close(on: id, row: source.index(of: id))
        editorSession = nil
    }

    private var searchText: Binding<String> {
        Binding(get: { source.query.searchText }, set: { source.query.searchText = $0 })
    }

    /// Next to the map: how many of the listed photos it shows, the others having no position.
    private var mapSubtitle: String {
        guard let located = map.locatedCount else { return "" }
        // The map of every library lists nothing but the group opened from it: no total to compare with.
        var text = showsOnlyMap ? "\(located.formatted()) photos on the map" : "\(located.formatted()) of \(source.assets.count.formatted()) photos on the map"
        if !selection.isEmpty {
            text += " · \(selection.count.formatted()) selected"
        }
        return text
    }

    private var subtitle: String {
        guard !source.assets.isEmpty else { return source.query.isUnfiltered ? "" : "No matches" }
        var text = source.query.isUnfiltered ? "\(source.assets.count) photos" : "\(source.assets.count) matching photos"
        if !selection.isEmpty {
            text += " · \(selection.count) selected"
        }
        if let progress = source.indexingProgress {
            text += " · indexing \(progress.fraction.formatted(.percent.precision(.fractionLength(0))))"
        }
        return text
    }
}

/// The window's subtitle next to the grid: the dates of the photos on screen, as Photos shows them,
/// then the counts. A view of its own because the dates change while scrolling.
private struct GridSubtitle: View {
    let navigator: TimelineNavigator
    let details: String

    var body: some View {
        Color.clear
            .navigationSubtitle([navigator.visibleDates, details.isEmpty ? nil : details].compactMap(\.self).joined(separator: " · "))
    }
}

/// What a Photos library gives its grid to file photos in albums.
struct AlbumFiling {
    let list: PhotosAlbumList
    let editor: PhotosAlbumEditor
    /// The album on screen when photos can be removed from it; nil in the whole library and in Favorites.
    let current: PhotosAlbum?
}

#Preview("Grid then editor") {
    LibraryContentView(source: SampleLibrarySource())
        .frame(width: 900, height: 600)
}
