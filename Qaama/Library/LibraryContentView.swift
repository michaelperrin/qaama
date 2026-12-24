import EditModel
import EditorKit
import LibraryKit
import OSLog
import SwiftUI

/// Detail column of a library: the thumbnail grid or, for libraries that know where their photos
/// were taken, the map of them; both replaced by the editor while a photo is open. All keep the
/// window's inspector on their right (the system's, `inspector(isPresented:)`): the selected
/// photos' Info panel next to the grid and the map, the editor's tabs next to the canvas.
struct LibraryContentView: View {
    private static let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "LibraryContentView")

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
    /// What the editor's canvas, column and toolbar share: one for each stay, made with its session.
    @State private var editorPanel: EditorPanelState?
    /// Where the photo open in the editor was opened from in the grid; nil when it wasn't on screen.
    @State private var photoOpening: PhotoOpening?
    /// What the grid's cells show and where, for a photo opened to grow from its cell.
    @State private var gridOpenings = GridOpenings()
    /// The photo flying back from the editor into its cell of the grid.
    @State private var photoLanding = PhotoLanding()
    /// What the Info panel next to the grid shows: it goes to the editor with the photo opened, and
    /// comes back from it, so the column shows the same lines through both changes.
    @State private var infoModel = AssetInfoModel()
    /// The albums of the photos the column shows, for whichever panel is in it.
    @State private var albumsModel = AssetAlbumsModel()
    @Environment(\.displayScale) private var displayScale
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
    /// The command on RAW files to run once the user has confirmed.
    @State private var rawFileRequest: RAWFileRequest?
    /// The photos to move into a new folder once it is named, and the name typed.
    @State private var newFolder: NewFolderRequest?
    @State private var newFolderName = ""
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
            .environment(\.assetAlbumsModel, albumsModel)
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
            .modifier(SelectionCommands(selection: $selection, commands: commands))
            .deletionConfirmation($deletion, onConfirm: delete)
            .modifier(RAWFileFlow(request: $rawFileRequest, source: source, undoManager: undoManager,
                                  onDone: { selection.subtract($0) }, onError: { decisionError = $0 }))
            .newFolderDialog($newFolder, name: $newFolderName, onCreate: makeFolder)
            .focusedSceneValue(\.libraryDisplayAction, displayAction)
            .focusedSceneValue(\.pairedJPEGsAction, pairedJPEGsAction)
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

    /// What the menu bar's commands act on: the photo open in the editor, else `selected`, the
    /// selection as `SelectionCommands` read it. Asked from that modifier, so what is read here (the
    /// selection, the selected photos' ratings) updates the commands alone, not this whole view. The
    /// commands themselves read the selection when they run.
    private func commands(for selected: Set<LibraryAsset.ID>) -> LibraryCommandActions {
        LibraryCommandActions(adjustDate: adjustDateAction(selected), geometryChange: geometryChangeAction(selected),
                              decisions: decisionsAction(selected), location: locationAction(selected),
                              albums: albumsCommand(selected), filing: filingAction(selected), goToMonth: goToMonthAction,
                              wholeLibrary: wholeLibraryCommand(selected))
    }

    /// Image › Adjust Date & Time…: the photo open in the editor, else the grid's selection; nil
    /// (the command is disabled) when there is neither, or the source can't store a corrected date.
    /// The photos are looked up when the command runs, not on every update of the view.
    private func adjustDateAction(_ selected: Set<LibraryAsset.ID>) -> AdjustDateAction? {
        guard source.capabilities.contains(.captureDate) else { return nil }
        if let editorSession {
            return AdjustDateAction { adjustDate(of: [editorSession.model.asset].compactMap(\.self)) }
        }
        guard !selected.isEmpty else { return nil }
        return AdjustDateAction { adjustDate(of: source.unorderedAssets(withIDs: selection)) }
    }

    /// Image › Rotate and Flip, and the toolbar's Rotate Left, on the selection; nil without one, in
    /// a source that can't be edited, and in the editor, whose photo goes through its model.
    private func geometryChangeAction(_ selected: Set<LibraryAsset.ID>) -> GeometryChangeAction? {
        guard editorSession == nil, source.capabilities.contains(.editing), !selected.isEmpty else { return nil }
        return GeometryChangeAction { change in
            let assets = source.unorderedAssets(withIDs: selection)
            Task {
                do {
                    try await BatchEditing.apply(change, to: assets, in: source, undoManager: undoManager, history: .shared)
                } catch {
                    decisionError = error.localizedDescription
                }
            }
        }
    }

    /// The grid or the map, with the Info panel and the toolbar they share, and over them the
    /// editor's canvas while a photo is open.
    ///
    /// The grid stays in place under the editor, with its cells and where it is scrolled: closing
    /// the editor takes the canvas away and the grid is there. A grid made anew for each return
    /// held the main thread 1.3 to 1.8 s with 74,000 photos of the Photos library (400 to 600 cells
    /// made for the thirty on screen, their rows read from PhotoKit), while the photo flying back
    /// waited over nothing (see docs/PLAN.md). The window therefore has one inspector and one
    /// toolbar, whose content is the grid's or the editor's: two of each would be two columns.
    /// What the covered grid must not do meanwhile is its own business (`AssetGridView.isCovered`,
    /// `SettledWidth.isHeld`).
    ///
    /// Nothing here reads the selection or what changes with the listing (the photos, their months,
    /// the indexing): the views that show them read them for themselves (the notices, the subtitle,
    /// the Info panel, the month, Share and Rotate buttons, `SelectionCommands`). A notification of
    /// the library that changed nothing, which Photos sends every second or two while it syncs, and
    /// a click on a photo then update those views and the grid, not this body and its toolbar
    /// (measured by the view benchmark with 74,000 photos, in Release: such a notification went
    /// from 62 to 27 ms, 20 of which are the benchmark's own; Escape on one photo from 39 to 22 ms).
    private var content: some View {
        let showsMap = showsMap
        let isEditing = editorSession != nil
        return Group {
            Group {
                if showsMap {
                    PhotoMapView(source: source, model: map, selection: $selection, onOpen: showMapGroup)
                        .safeAreaInset(edge: .top, spacing: 0) {
                            MapIndexingNotice(source: source)
                        }
                } else {
                    // The grid waits for a side column to have slid in or out before taking its new
                    // width, and for the editor over it to have gone before taking any new size.
                    SettledWidth(trailingColumnWidth: EditorInspector.width, isHeld: isEditing) {
                        AssetGridView(source: source, selection: $selection, onOpen: openEditor,
                                      onAdjustDate: adjustDate, onLocation: runLocation, albums: albumsAction, onDuplicate: duplicate,
                                      onRAWFiles: askAboutRAWFiles, onNewFolder: askNewFolder, onDropFiles: dropFilesAction, onDelete: askToDelete, onRestore: restore,
                                      showWhole: wholeLibraryAction,
                                      navigator: navigator, place: gridPlace, openings: gridOpenings, landing: photoLanding,
                                      isCovered: isEditing)
                            .safeAreaInset(edge: .top, spacing: 0) {
                                GridNotice(source: source, notice: notice, deleteAll: deleteAllAction)
                            }
                    }
                }
            }
            // Without it the row settles at the grid's ideal width, one column of thumbnails.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .overlay {
            if let editorSession, let editorPanel {
                // The selection plays no part while a photo is open: none is read here.
                EditorPane(session: editorSession, panel: editorPanel, filing: filingAction([]), location: locationAction([]),
                           removeFromAlbum: albumsCommand([])?.action.remove.map { remove in { remove([]) } },
                           opening: photoOpening, landing: photoLanding)
                    .modifier(LeavingCanvas(landing: photoLanding))
                    // Escape puts the neutral gray picker down when it is in hand, and leaves the
                    // editor otherwise, as its Close button did. On a button of its own: the toolbar's
                    // must go back to the photos whatever the canvas is doing.
                    .background {
                        Button("") {
                            if editorSession.model.isPickingNeutralGray {
                                editorSession.model.endPickingNeutralGray()
                            } else {
                                closeEditor(editorSession)
                            }
                        }
                        .keyboardShortcut(.cancelAction)
                        .hidden()
                    }
            }
        }
        // The system's inspector: the same floating panel as the sidebar, which the map runs beneath.
        // One column for the grid and the editor: it stays put when a photo is opened or closed.
        // The Info form is light: unlike the editor's, nothing depends on it staying alive.
        .inspector(isPresented: $isInspectorVisible) {
            if let editorSession, let editorPanel {
                EditorInspectorPane(session: editorSession, panel: editorPanel)
            } else {
                SelectionInspector(source: source, selection: $selection, onAdjustDate: adjustDate, model: infoModel)
                    .inspectorColumnWidth(EditorInspector.width)
            }
        }
        .navigationTitle(title ?? source.displayName)
        // The grid's subtitle starts with the dates on screen, which change as it scrolls: set from
        // a view of its own, so scrolling doesn't run this body again.
        .background {
            if isEditing {
                Color.clear.navigationSubtitle("Editing")
            } else if showsMap {
                MapSubtitle(map: map, source: source, selection: $selection, showsOnlyMap: showsOnlyMap)
            } else {
                GridSubtitle(navigator: navigator, source: source, selection: $selection)
            }
        }
        .toolbar {
            if let editorSession, let editorPanel {
                // Icon-only toolbar buttons get the system's round Liquid Glass bezel.
                ToolbarItem(placement: .navigation) {
                    Button("Back", systemImage: "chevron.left") { closeEditor(editorSession) }
                        .help("Back to the photos")
                }
                EditorToolbar(session: editorSession, panel: editorPanel, isInspectorVisible: $isInspectorVisible)
            } else {
                libraryToolbar(showsMap: showsMap)
            }
        }
        // The search field is the grid's and the map's: on a view of its own, which goes while a
        // photo is open, where a modifier on the content would stay with the grid under the editor.
        .background {
            if !isEditing {
                Color.clear
                    .searchable(text: searchText, placement: .toolbar, prompt: "Search names and keywords")
                    .searchSuggestions {}
            }
        }
    }

    /// The toolbar next to the grid and the map.
    @ToolbarContentBuilder
    private func libraryToolbar(showsMap: Bool) -> some ToolbarContent {
        // Back leaves a group of the map for the map first, then goes to the library shown before.
        if visits != nil || isShowingMapGroup {
            HistoryToolbarItems(back: backAction, forward: forwardAction)
        }
        // Go to Month follows in their capsule, before the title, as View › Go to Month… follows
        // Back and Forward: dimmed next to the map, so the toolbar doesn't move from the grid to
        // the map. A capsule of its own was asked for, but the system gives none before the title
        // (see `HistoryToolbarItems`).
        ToolbarItem(placement: .navigation) {
            MonthButton(navigator: navigator, source: source, isShowingMap: showsMap)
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
                ThumbnailSizeSlider()
            }
            // In a capsule of its own (its drawn symbol gives it one): sharing the slider's, the
            // button let most clicks go nowhere in a narrow window, as one item with the slider
            // took none (macOS 27.2).
            ToolbarItem {
                ThumbnailFitToggle()
            }
        }
        LibraryQueryToolbar(source: source, panels: panels, presets: presetSaving, showsSort: !showsMap)
        if source.capabilities.contains(.editing) {
            // Share, Favorite, Rating and Rotate Left share a capsule, as in the editor.
            ToolbarSpacer(.fixed, placement: .primaryAction)
            ToolbarItem(placement: .primaryAction) {
                SelectionShareLink(source: source, selection: $selection)
            }
            if source.capabilities.contains(.favorite) {
                ToolbarItem(placement: .primaryAction) {
                    SelectionFavoriteButton(source: source, selection: $selection) { decide(.favorite($0)) }
                }
            }
            if source.capabilities.contains(.rating) {
                ToolbarItem(placement: .primaryAction) {
                    SelectionRatingMenu(source: source, selection: $selection) { decide(.rating($0)) }
                }
            }
            ToolbarItem(placement: .primaryAction) {
                SelectionRotateButton(selection: $selection) { geometryChangeAction(selection)?.run(.rotateLeft) }
            }
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) {
            InspectorVisibilityToggle(isVisible: $isInspectorVisible)
        }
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

    /// View › Show JPEG Twins of RAW Files; nil (the command is disabled) in the editor, whose photos
    /// must not change under it, and where no pair can be parted.
    private var pairedJPEGsAction: PairedJPEGsAction? {
        guard editorSession == nil, source.queryCapabilities.contains(.pairedJPEGs) else { return nil }
        return PairedJPEGsAction(isShown: source.query.includesPairedJPEGs) { source.query.includesPairedJPEGs = $0 }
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
    private func decisionsAction(_ selected: Set<LibraryAsset.ID>) -> DecisionsAction? {
        let capabilities = source.capabilities
        if let editorSession {
            let model = editorSession.model
            guard let asset = model.asset else { return nil }
            return DecisionsAction(isFavorite: asset.isFavorite, rating: asset.rating, flag: asset.flag,
                                   hasRating: asset.rating > 0, hasFlag: asset.flag != .none,
                                   setFavorite: capabilities.contains(.favorite) ? { isFavorite in Task { await model.setFavorite(isFavorite) } } : nil,
                                   setRating: capabilities.contains(.rating) ? { rating in Task { await model.setRating(rating) } } : nil,
                                   setFlag: capabilities.contains(.flag) ? { flag in Task { await model.setFlag(flag) } } : nil)
        }
        guard !selected.isEmpty else { return nil }
        let shown = selected.count <= AssetInfoModel.selectionLimit ? selected.compactMap { source.asset(id: $0) } : []
        let isTooLarge = shown.isEmpty
        return DecisionsAction(isFavorite: AssetInfoModel.shared(shown.map(\.isFavorite)),
                               rating: AssetInfoModel.shared(shown.map(\.rating)), flag: AssetInfoModel.shared(shown.map(\.flag)),
                               hasRating: isTooLarge || shown.contains { $0.rating > 0 },
                               hasFlag: isTooLarge || shown.contains { $0.flag != .none },
                               setFavorite: capabilities.contains(.favorite) ? { decide(.favorite($0)) } : nil,
                               setRating: capabilities.contains(.rating) ? { decide(.rating($0)) } : nil,
                               setFlag: capabilities.contains(.flag) ? { decide(.flag($0)) } : nil)
    }

    /// Image › Location: the photo open in the editor, else the grid's selection; nil when there is
    /// neither or the source stores no location. What the items can do is read only for a selection
    /// small enough to resolve on every update; Assign Location… needs the Info panel, which shows
    /// that many photos at most. The photos are listed when an item runs: after ⌘A, listing them on
    /// every update cost as much as the rest of it.
    private func locationAction(_ selected: Set<LibraryAsset.ID>) -> LocationAction? {
        let capabilities = source.capabilities
        guard capabilities.contains(.location) else { return nil }
        let editedID = editorSession?.model.assetID
        let count = editedID == nil ? selected.count : 1
        guard count > 0 else { return nil }
        let shown = count <= AssetInfoModel.selectionLimit ? (editedID.map { [$0] } ?? Array(selected)).compactMap { source.asset(id: $0) } : nil
        let canRemove = shown.map { $0.contains { source.location(for: $0) != nil } } ?? true
        let canRevert = capabilities.contains(.originalLocation) && (shown.map { $0.contains { source.originalLocation(for: $0) != nil } } ?? true)
        // Copying needs the photos to share one place, which only a selection read here can tell.
        let canCopy = shown.map { MetadataEditing.sharedLocation(of: $0, in: source) != nil } ?? false
        let canPaste = LocationClipboard.shared.canPaste
        let ids = { editorSession.map { [$0.model.assetID] } ?? Array(selection) }
        return LocationAction(assign: shown == nil ? nil : { runLocation(.assign, on: ids()) },
                              remove: canRemove ? { runLocation(.remove, on: ids()) } : nil,
                              revert: canRevert ? { runLocation(.revert, on: ids()) } : nil,
                              copy: canCopy ? { runLocation(.copy, on: ids()) } : nil,
                              paste: canPaste ? { runLocation(.paste, on: ids()) } : nil)
    }

    /// A Location item of the Image menu or of the context menu. Assigning shows the Info panel and
    /// has its Location section start editing, the photos selected; copying puts their shared place
    /// on the clipboard; the others write at once, as one undoable step.
    private func runLocation(_ command: LocationCommand, on ids: [LibraryAsset.ID]) {
        switch command {
        case .assign:
            if editorSession == nil {
                selection = Set(ids)
            }
            isInspectorVisible = true
            locationRequest.ask(for: ids)
        case .copy:
            MetadataEditing.copyLocation(of: source.unorderedAssets(withIDs: ids), in: source)
        case .remove, .revert, .paste:
            let assets = source.unorderedAssets(withIDs: ids)
            Task {
                do {
                    switch command {
                    case .remove: try await MetadataEditing.removeLocations(of: assets, in: source, undoManager: undoManager)
                    case .revert: try await MetadataEditing.revertLocations(of: assets, in: source, undoManager: undoManager)
                    default: try await MetadataEditing.pasteLocation(to: assets, in: source, undoManager: undoManager)
                    }
                } catch {
                    decisionError = error.localizedDescription
                }
            }
        }
    }

    /// Writes a decision to every selected photo, as one undoable step.
    private func decide(_ decision: LibraryDecision) {
        let assets = source.unorderedAssets(withIDs: selection)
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
    private func albumsCommand(_ selected: Set<LibraryAsset.ID>) -> AlbumsCommand? {
        guard var action = albumsAction else { return nil }
        if let editorSession {
            action.remove = albums?.current.map { album in { _ in removeOpenPhoto(of: editorSession, from: album) } }
            let id = editorSession.model.assetID
            return AlbumsCommand(action: action) { [id] }
        }
        guard !selected.isEmpty else { return nil }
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
    /// `leavesGrid` is false for an album other than the one on screen: the photos stay shown.
    private func remove(_ assetIDs: [LibraryAsset.ID], from album: PhotosAlbum, leavesGrid: Bool = true, then departure: (() -> Void)? = nil) {
        guard let albums, !assetIDs.isEmpty else { return }
        Task {
            do {
                let removed = try await albums.editor.remove(assetIDs, fromAlbum: album.id, undoManager: undoManager)
                // They leave the grid: a selection of photos no longer shown would still be acted on.
                if leavesGrid {
                    selection.subtract(assetIDs)
                }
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
        visits.map { visits in
            AlbumNavigation(list: visits.albums, currentID: visits.currentAlbumID, open: openAlbum,
                            remove: albums == nil ? nil : { album, ids in removeFromInfoPanel(ids, from: album) })
        }
    }

    /// Remove from Album in the Info panel's list of albums. Out of the album on screen, the photos
    /// leave the grid, and the photo open in the editor gives way to the next one, as with the Image
    /// menu; out of another album, nothing moves.
    private func removeFromInfoPanel(_ assetIDs: [LibraryAsset.ID], from album: PhotosAlbum) {
        guard album.id == albums?.current?.id else {
            remove(assetIDs, from: album, leavesGrid: false)
            return
        }
        if let editorSession, assetIDs == [editorSession.model.assetID] {
            removeOpenPhoto(of: editorSession, from: album)
        } else {
            remove(assetIDs, from: album)
        }
    }

    /// Leaves this library for an album, noting how it is left for the way back. The photo open
    /// in the editor saves what is left of its edits as the editor closes.
    private func openAlbum(_ id: PhotosAlbum.ID) {
        visits?.show(.photosAlbum(id), LibraryPlace(), currentPlace)
    }

    /// The filters, the selection, where the grid is scrolled and the photo open in the editor, as
    /// they are now.
    private var currentPlace: LibraryPlace {
        // Left before the grid went where it was asked to: that is still where it belongs.
        LibraryPlace(selection: selection, grid: showsMap ? nil : gridPlace.pending ?? gridPlace.read(),
                     editedAssetID: editorSession?.model.assetID, listing: .narrowed(panels.narrowing(of: source)), display: display)
    }

    private var panels: LibraryFilterPanels {
        filterPanels ?? ownFilterPanels
    }

    // MARK: - Show in All Photos

    /// Shows a photo among all those of its library, when this grid only shows a part of them: an
    /// album, a subdirectory, a preset, a period, or the library itself filtered. Nil elsewhere.
    /// Not told apart in the editor, which would give every cell of the grid under it a new menu.
    private var wholeLibraryAction: WholeLibraryAction? {
        guard let visits, let whole = visits.whole else { return nil }
        if case let .one(library) = whole.library, library == visits.location, !source.query.isNarrowed {
            return nil
        }
        return WholeLibraryAction(title: whole.title) { showInWholeLibrary($0, whole.library) }
    }

    private func wholeLibraryCommand(_ selected: Set<LibraryAsset.ID>) -> WholeLibraryCommand? {
        guard editorSession == nil, selected.count == 1, let id = selected.first, let action = wholeLibraryAction else { return nil }
        return WholeLibraryCommand(title: action.title) { action.run(id) }
    }

    private func showInWholeLibrary(_ id: LibraryAsset.ID, _ whole: WholeLibrary) {
        guard let visits, let asset = source.asset(id: id) else { return }
        let library: LibrarySelection? = if case let .one(library) = whole {
            library
        } else {
            source.wholeLibrary(of: asset)
        }
        guard let library else { return }
        // The JPEG of a pair, listed here because the twins are: hidden there, there would be nothing to show.
        let isTwin = !asset.isRAW && asset.pairedAssetID != nil
        // In the middle of the grid, for what surrounds it to show. Its row there isn't known yet.
        let place = LibraryPlace(selection: [id], grid: GridPlace(assetID: id, row: 0, top: nil, date: asset.creationDate),
                                 listing: .whole(showingPairedJPEGs: isTwin), display: .grid)
        Self.logger.notice("Showing \(id, privacy: .public) in its whole library")
        visits.show(library, place, currentPlace)
        if library == visits.location {
            putBack(place)
        }
    }

    /// Shows this library as a place describes. The grid goes there once the listing asked for is in
    /// (`AssetGridView.restorePlace`).
    private func putBack(_ place: LibraryPlace) {
        selection = place.selection
        if let display = place.display {
            self.display = display
        }
        // The grid goes where it was, under the editor too: it is there when the editor closes.
        gridPlace.pending = place.grid
        switch place.listing {
        case .unchanged: break
        case let .whole(showingPairedJPEGs): panels.showWhole(source, showingPairedJPEGs: showingPairedJPEGs)
        case let .narrowed(narrowing): panels.narrow(source, as: narrowing)
        }
        if let id = place.editedAssetID, source.asset(id: id) != nil {
            photoOpening = nil
            show(EditorSession(assetID: id, source: source, history: .shared))
        }
    }

    /// A step among the libraries as the window's Back and Forward take it, from this one.
    private func action(_ step: VisitStep?) -> BackAction? {
        step.map { step in
            BackAction(help: step.help) {
                if let place = step.go(currentPlace) {
                    putBack(place)
                }
            }
        }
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
        putBack(place)
        // An album come to through its link opens as the sidebar opens it: where it was left.
        if place.grid == nil, let location = visits?.location, let grid = visits?.arrival.placeLeft(at: location) {
            gridPlace.pending = grid
        }
    }

    /// View › Forward and the toolbar's button: only among libraries, so not from the editor nor
    /// from a group of the map, which Back leaves first.
    private var forwardAction: BackAction? {
        editorSession == nil && !isShowingMapGroup ? action(visits?.forward) : nil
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
        return action(visits?.back)
    }

    /// Nothing opens where photos can't be edited: a deleted photo is restored first.
    private func openEditor(_ id: LibraryAsset.ID) {
        guard source.capabilities.contains(.editing) else { return }
        photoLanding.end()
        photoLanding.canvasLeft()
        photoOpening = gridOpenings.opening(for: id).map(fly)
        let session = EditorSession(assetID: id, source: source, history: .shared)
        // The grid's Info panel already shows the photo: its histogram, which the editor shows
        // rather than computing it again while the photo opens, and its name, its header and its
        // keywords, which the Info tab shows from the start instead of opening empty.
        if infoModel.asset?.id == id {
            if let histogram = infoModel.histogram {
                session.model.seedHistogram(histogram)
            }
            session.model.seedInfo(fileName: infoModel.details?.fileName, metadata: infoModel.details?.metadata,
                                   keywords: infoModel.hasLoadedKeywords ? infoModel.keywords : nil)
        }
        // After the flight is committed: putting the editor over the grid holds the main thread
        // for a while (see `PhotoFlightOverlay`).
        show(session)
    }

    /// Puts the editor over the grid, for a new stay.
    private func show(_ session: EditorSession) {
        editorPanel = EditorPanelState()
        editorSession = session
    }

    /// Starts the photo's flight from its cell to where the editor's canvas was last laid out; the
    /// editor redirects it once laid out (`PhotoOpeningHandoff`). Returns the opening with its flight.
    private func fly(_ opening: PhotoOpening) -> PhotoOpening {
        guard let window = NSApp.keyWindow else { return opening }
        let canvas = photoLanding.canvasFrame
        var opening = opening
        opening.flight = photoLanding.flight.begin(in: window, image: opening.image, from: opening.frame, backdrop: canvas.isEmpty ? nil : canvas,
                                                   ends: PhotoFlightOverlay.Ends(cornerRadius: (PhotoLanding.cellCornerRadius, 0),
                                                                                 endImage: opening.softened,
                                                                                 backdropFadesIn: true))
        if !canvas.isEmpty {
            photoLanding.flight.fly(to: opening.landing(inCanvas: canvas))
            photoLanding.flight.commitNow()
        }
        return opening
    }

    // MARK: - Duplicating and deleting

    /// Image › Duplicate, Delete and Restore, and the same in the open photo's context menu: the
    /// photo open in the editor, else the selection; nil when there is neither, or the library can
    /// do none of them.
    private func filingAction(_ selected: Set<LibraryAsset.ID>) -> PhotoFilingAction? {
        let capabilities = source.capabilities
        guard !capabilities.isDisjoint(with: [.duplication, .deletion, .restoration, .moving]) else { return nil }
        let count: Int
        let noun: MediaNoun
        let targets: () -> [LibraryAsset.ID]
        if let editorSession {
            let id = editorSession.model.assetID
            (count, noun, targets) = (1, editorSession.model.isVideo ? .video : .photo, { [id] })
        } else if !selected.isEmpty {
            (count, noun, targets) = (selected.count, source.noun(of: selected), { Array(selection) })
        } else {
            return nil
        }
        return PhotoFilingAction(count: count, noun: noun,
                                 duplicate: capabilities.contains(.duplication) ? { duplicate(targets()) } : nil,
                                 delete: capabilities.contains(.deletion) ? { askToDelete(targets()) } : nil,
                                 restore: capabilities.contains(.restoration) ? { restore(targets()) } : nil,
                                 // The grid's alone: the photo open in the editor stays in its folder.
                                 newFolder: capabilities.contains(.moving) && editorSession == nil ? { askNewFolder(targets()) } : nil,
                                 rawFiles: rawFiles(selected), runOnRAWFiles: { askAboutRAWFiles($0, targets()) })
    }

    /// The commands on RAW files, for the grid's photos.
    private func rawFiles(_ selected: Set<LibraryAsset.ID>) -> RAWFileChoice? {
        guard editorSession == nil, source.capabilities.contains(.conversion), !selected.isEmpty else { return nil }
        return RAWFileChoice.of(selected, in: source)
    }

    private func askAboutRAWFiles(_ command: RAWFileCommand, _ assetIDs: [LibraryAsset.ID]) {
        let assets = source.assets(withIDs: assetIDs)
        Task { rawFileRequest = await RAWFileRequest.make(command, for: assets, in: source) }
    }

    /// Images dropped from another app on the grid of a folder: copied into the folder it shows, as
    /// one undoable step. Nil where the library takes no files.
    private var dropFilesAction: (([NSItemProvider]) -> Bool)? {
        guard source.capabilities.contains(.adding) else { return nil }
        return { providers in
            guard !providers.isEmpty else { return false }
            let path = source.query.folderPath ?? ""
            Task {
                let dropped = await DroppedImages.load(from: providers)
                defer { dropped.discard() }
                do {
                    try await source.add(dropped.files, toFolder: path, undoManager: undoManager)
                } catch {
                    decisionError = error.localizedDescription
                }
            }
            return true
        }
    }

    /// New Folder with Selection: asks the name of the folder to make in the one the grid shows.
    private func askNewFolder(_ assetIDs: [LibraryAsset.ID]) {
        guard !assetIDs.isEmpty, source.capabilities.contains(.moving) else { return }
        let path = source.query.folderPath ?? ""
        newFolderName = ""
        newFolder = NewFolderRequest(assetIDs: assetIDs, parentPath: path,
                                     parentName: path.isEmpty ? source.displayName : (path as NSString).lastPathComponent)
    }

    /// Makes the folder and moves the photos into it, as one undoable step. They stay in the grid,
    /// which lists the folders inside the one it shows.
    private func makeFolder(_ request: NewFolderRequest, named name: String) {
        Task {
            do {
                try await source.moveToNewFolder(request.assetIDs, named: name, in: request.parentPath, undoManager: undoManager)
            } catch {
                decisionError = error.localizedDescription
            }
        }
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
        askToDelete(source.unorderedAssets(withIDs: assetIDs))
    }

    /// Delete All, next to what Recently Deleted says of itself: every photo listed there, the
    /// filters in place included, is deleted from the Photos library. Nil in the other libraries.
    /// Whether there is anything to delete is read by `GridNotice`, which shows the button.
    private var deleteAllAction: (() -> Void)? {
        guard source.capabilities.contains(.restoration), source.capabilities.contains(.deletion) else { return nil }
        return {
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
                editorSession = nil
                photoOpening = nil
            }
        }
    }

    private func adjustDate(of assets: [LibraryAsset]) {
        guard !assets.isEmpty else { return }
        dateEdit = CaptureDateEditModel(assets: assets, source: source)
    }

    /// Returns to the grid, from the toolbar's Back button (or Escape) and View › Back.
    ///
    /// In two turns of the main thread. The first one is short: a picture of the canvas flies off
    /// towards the photo's cell and the canvas itself is hidden, so the grid, which is under it,
    /// shows from the first frame. The second one takes the editor away (its toolbar, its column:
    /// 0.3 to 0.5 s with 74,000 photos), while the render server moves the photo. In one turn, the
    /// grid only showed once the photo had landed (Michaël, 2026-12-10).
    private func closeEditor(_ session: EditorSession) {
        // Asked again while it leaves (Escape twice).
        guard !photoLanding.hidesCanvas else { return }
        let clock = ContinuousClock()
        let start = clock.now
        let id = session.model.assetID
        let row = source.index(of: id)
        // The grid is under the editor, where it was: the photo flies to its cell if it shows there.
        let cell = gridOpenings.opening(for: id)?.frame
        // Left before the canvas drew it: what stands in for the photo is still the thumbnail.
        let awaited = photoOpening.flatMap { $0.assetID == id && $0.flight != nil && session.drawnAssetID != id ? $0 : nil }
        let flies = photoLanding.begin(assetID: id, row: row, renderer: session.model.renderer, opening: awaited, displayScale: displayScale,
                                       cell: cell, in: NSApp.keyWindow)
        // The editor stepped to a photo the grid doesn't show: the grid goes to it.
        if cell == nil, let row {
            gridPlace.pending = GridPlace(assetID: id, row: row, top: nil)
        }
        let leave = {
            guard editorSession === session else { return }
            // Back in the grid, the photo last edited is the one selected, and the Info panel shows
            // of it what the editor's did.
            let model = session.model
            if model.isOpen, model.assetID == id, let asset = model.asset {
                infoModel.adopt(asset, details: AssetDetails(fileName: model.fileName, metadata: model.metadata),
                                keywords: model.keywords, histogram: model.histogram)
            }
            selection = [id]
            editorSession = nil
            photoOpening = nil
            photoLanding.canvasLeft()
            GridBuildMeter.shared.follow()
            let left = clock.now
            MainThreadTurn.afterThisTurn {
                let format = Duration.UnitsFormatStyle.units(allowed: [.milliseconds])
                Self.logger.notice("""
                Back in the grid \((clock.now - start).formatted(format), privacy: .public) after closing \(id, privacy: .public) \
                (row \(row ?? -1, privacy: .public), its cell \(cell == nil ? "off screen" : "on screen", privacy: .public), \
                the grid shown after \((left - start).formatted(format), privacy: .public)): \
                \(GridBuildMeter.shared.followed.description, privacy: .public)
                """)
            }
        }
        guard flies else { return leave() }
        // Once this turn has shown the grid and the photo taking off, in a turn of its own.
        MainThreadTurn.afterThisTurn {
            Task { leave() }
        }
    }

    private var searchText: Binding<String> {
        Binding(get: { source.query.searchText }, set: { source.query.searchText = $0 })
    }
}

/// Hides the editor's canvas from the moment the editor is asked to close: the grid under it shows
/// while the photo flies back, before the editor itself is gone. The only view that reads
/// `PhotoLanding.hidesCanvas`, so hiding the canvas updates nothing else.
private struct LeavingCanvas: ViewModifier {
    let landing: PhotoLanding

    func body(content: Content) -> some View {
        content
            .opacity(landing.hidesCanvas ? 0 : 1)
            .allowsHitTesting(!landing.hidesCanvas)
    }
}

/// What `SelectionCommands` publishes for the menu bar, as `LibraryContentView` makes it.
private struct LibraryCommandActions {
    var adjustDate: AdjustDateAction?
    var geometryChange: GeometryChangeAction?
    var decisions: DecisionsAction?
    var location: LocationAction?
    var albums: AlbumsCommand?
    var filing: PhotoFilingAction?
    var goToMonth: GoToMonthAction?
    var wholeLibrary: WholeLibraryCommand?
}

/// Publishes the menu bar's commands that depend on the selection or on the listing (ratings of the
/// selected photos, the months), from a modifier of its own: a modifier's body is updated apart
/// from the view it modifies, so a new selection or a notification of the library makes these
/// again without running the body of the whole window (toolbar, grid, inspector) with them.
private struct SelectionCommands: ViewModifier {
    @Binding var selection: Set<LibraryAsset.ID>
    let commands: (Set<LibraryAsset.ID>) -> LibraryCommandActions

    func body(content: Content) -> some View {
        let actions = commands(selection)
        content
            .focusedSceneValue(\.adjustDateAction, actions.adjustDate)
            .focusedSceneValue(\.geometryChangeAction, actions.geometryChange)
            .focusedSceneValue(\.decisionsAction, actions.decisions)
            .focusedSceneValue(\.locationAction, actions.location)
            .focusedSceneValue(\.albumsCommand, actions.albums)
            .focusedSceneValue(\.photoFilingAction, actions.filing)
            .focusedSceneValue(\.goToMonthAction, actions.goToMonth)
            .focusedSceneValue(\.wholeLibraryCommand, actions.wholeLibrary)
    }
}

/// The window's subtitle next to the grid: the dates of the photos on screen, as Photos shows them,
/// then the counts. A view of its own because the dates change while scrolling, and the counts with
/// the listing and the selection.
private struct GridSubtitle: View {
    let navigator: TimelineNavigator
    let source: any LibrarySource
    @Binding var selection: Set<LibraryAsset.ID>
    /// True while the library has been applying a filter, a search or a sort for a moment: the
    /// counts are still the earlier listing's.
    @State private var isApplying = false

    var body: some View {
        let details = details
        Color.clear
            .navigationSubtitle([navigator.visibleDates, details.isEmpty ? nil : details].compactMap(\.self).joined(separator: " · "))
            .settled(source.isApplyingQuery, into: $isApplying)
    }

    private var details: String {
        if isApplying {
            return source.query.isUnfiltered ? "Updating…" : "Filtering…"
        }
        guard !source.assets.isEmpty else { return source.query.isUnfiltered ? "" : "No matches" }
        var text = LibraryCounts.text(photos: source.assets.count - source.videoCount, videos: source.videoCount, matching: !source.query.isUnfiltered)
        if !selection.isEmpty {
            text += " · \(selection.count) selected"
        }
        if let progress = source.indexingProgress {
            text += " · indexing \(progress.fraction.formatted(.percent.precision(.fractionLength(0))))"
        }
        return text
    }
}

/// The window's subtitle next to the map: how many of the listed photos it shows, the others having
/// no position.
private struct MapSubtitle: View {
    let map: PhotoMapModel
    let source: any LibrarySource
    @Binding var selection: Set<LibraryAsset.ID>
    let showsOnlyMap: Bool

    var body: some View {
        Color.clear.navigationSubtitle(text)
    }

    private var text: String {
        guard let located = map.locatedCount else { return "" }
        // The map of every library lists nothing but the group opened from it: no total to compare with.
        var text = showsOnlyMap ? "\(located.formatted()) photos on the map" : "\(located.formatted()) of \(source.assets.count.formatted()) photos on the map"
        if !selection.isEmpty {
            text += " · \(selection.count.formatted()) selected"
        }
        return text
    }
}

/// The bar above the grid: how far the indexing is while it runs, else what the library says of
/// itself (Recently Deleted), with Delete All where it has one.
private struct GridNotice: View {
    let source: any LibrarySource
    let notice: String?
    let deleteAll: (() -> Void)?

    var body: some View {
        if let indexing = source.indexingNotice {
            IndexingNoticeView(notice: indexing, progress: source.indexingProgress)
        } else if let notice {
            IndexingNoticeView(notice: notice, progress: nil, action: deleteAll.map { run in
                IndexingNoticeView.Action(title: "Delete All", help: "Delete every photo listed here from the Photos library",
                                          isDisabled: source.assets.isEmpty, run: run)
            })
        }
    }
}

/// The bar above the map while the index that places the photos is being made.
private struct MapIndexingNotice: View {
    let source: any LibrarySource

    var body: some View {
        if source.indexingProgress != nil {
            IndexingNoticeView(notice: "Still indexing: the map will be complete when it finishes.", progress: source.indexingProgress)
        }
    }
}

/// The Info panel of the selection, which it reads for itself.
private struct SelectionInspector: View {
    let source: any LibrarySource
    @Binding var selection: Set<LibraryAsset.ID>
    let onAdjustDate: ([LibraryAsset]) -> Void
    let model: AssetInfoModel

    var body: some View {
        LibraryInspector(source: source, selection: selection, onAdjustDate: onAdjustDate, model: model)
    }
}

/// The toolbar's Share button, for the selected photos (`OutgoingPhotos`). A view of its own so it is
/// made again only when the selection changes: `ShareLink` goes through all of its items when it is
/// made, about 75 ms for 74,000 photos after ⌘A (measured by the view benchmark).
private struct SelectionShareLink: View {
    let source: any LibrarySource
    @Binding var selection: Set<LibraryAsset.ID>

    var body: some View {
        PhotoShareLink(photos: OutgoingPhotos(ids: selection, in: source))
            .help("Share the selected photos")
    }
}

/// The toolbar's Rotate Left, next to the grid: disabled without a selection.
private struct SelectionRotateButton: View {
    @Binding var selection: Set<LibraryAsset.ID>
    let rotate: () -> Void

    var body: some View {
        RotateLeftButton(action: rotate)
            .disabled(selection.isEmpty)
    }
}

/// The toolbar's Favorite, next to the grid: filled when every selected photo is a favorite, read
/// for a selection small enough to look up on every update (a larger one is made favorites), and
/// disabled without a selection. A view of its own, so the photos are read here only.
private struct SelectionFavoriteButton: View {
    let source: any LibrarySource
    @Binding var selection: Set<LibraryAsset.ID>
    let setFavorite: (Bool) -> Void

    var body: some View {
        let isFavorite = !selection.isEmpty && selection.count <= AssetInfoModel.selectionLimit
            && selection.allSatisfy { source.asset(id: $0)?.isFavorite == true }
        FavoriteToolbarButton(isFavorite: isFavorite) { setFavorite(!isFavorite) }
            .disabled(selection.isEmpty)
    }
}

/// The toolbar's Rating, next to the grid: filled when the selected photos share a rating, read for
/// a selection small enough to look up on every update (a larger one checks nothing, and offers
/// Remove Rating), and disabled without a selection. A view of its own, so the photos are read here only.
private struct SelectionRatingMenu: View {
    let source: any LibrarySource
    @Binding var selection: Set<LibraryAsset.ID>
    let setRating: (Int) -> Void

    var body: some View {
        let shown = selection.count <= AssetInfoModel.selectionLimit ? selection.compactMap { source.asset(id: $0)?.rating } : []
        let isTooLarge = shown.isEmpty && !selection.isEmpty
        RatingToolbarMenu(rating: AssetInfoModel.shared(shown), hasRating: isTooLarge || shown.contains { $0 > 0 },
                          setRating: setRating)
            .disabled(selection.isEmpty)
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
