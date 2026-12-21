import EditModel
import EditorKit
import LibraryKit
import SwiftUI
import UniformTypeIdentifiers

/// Non-destructive editor: Metal canvas on the left, adjustments on the right. Shown over the grid,
/// not in a sheet: a Metal layer doesn't display inside macOS 27 sheets.
///
/// All behavior lives in `EditorSession` and its `EditorModel`; the views only lay out its parts.
///
/// Three parts, which share `EditorPanelState`: the canvas (`EditorPane`), the inspector's column
/// (`EditorInspectorPane`) and the toolbar's items (`EditorToolbar`). This view puts them together
/// with an inspector and a toolbar of its own, for an editor shown by itself. The library's window
/// places them itself, in the inspector and the toolbar it shares with the grid, which stays in
/// place under the canvas (`LibraryContentView`).
///
/// The parts live as long as the session. Stepping to another photo with the arrow keys swaps the
/// session's model under them: the canvas, the toolbar and the inspector stay in
/// place and show the new photo, nothing is rebuilt. Always read the model from the session.
///
/// The photo comes first. The inspector's form takes about 150 ms to build and 60 ms to refill with
/// another photo's values, so it shows the session's settled photo, a moment behind: it is built
/// only once a photo has stayed on screen, and only if the column is shown; after that it stays
/// alive, hidden or not, and while photos go by it keeps the last photo it showed, dimmed.
struct EditorView: View {
    let session: EditorSession
    /// Duplicate and Delete for the photo on screen, in the canvas's context menu; nil leaves them out.
    var filing: PhotoFilingAction?
    /// The Location items for the photo on screen, in the canvas's context menu; nil (a library
    /// without locations) leaves them out.
    var location: LocationAction?
    /// Takes the photo on screen out of the album it is looked at in; nil outside an album.
    var removeFromAlbum: (() -> Void)?
    /// The thumbnail the photo was opened from, which grows into the canvas; nil opens it in place.
    var opening: PhotoOpening?
    /// Told where the canvas is, for the photo to fly back to the grid from there when the editor closes.
    var landing: PhotoLanding?

    @State private var panel = EditorPanelState()
    /// Hiding the inspector gives the whole window to the photo.
    @AppStorage(InspectorControls.visibilityKey) private var isInspectorVisible = true

    var body: some View {
        EditorPane(session: session, panel: panel, filing: filing, location: location, removeFromAlbum: removeFromAlbum,
                   opening: opening, landing: landing)
            // The system's inspector, the same floating panel as next to the grid and the map.
            // Hidden, the inspector stays alive (checked: its views survive), so showing it again
            // rebuilds nothing.
            .inspector(isPresented: $isInspectorVisible) {
                EditorInspectorPane(session: session, panel: panel)
            }
            .toolbar {
                EditorToolbar(session: session, panel: panel, isInspectorVisible: $isInspectorVisible)
            }
    }
}

/// What the editor's canvas, its inspector's column and its toolbar share for one stay in the editor.
@MainActor
@Observable
final class EditorPanelState {
    /// The tab last chosen from the start, not only once the views appear: the Info tab is shown at
    /// once while a photo opens, and must not be the Adjustments tab for a moment first.
    var inspectorTab = InspectorControls.openingTab
    /// True once the column has been shown in this stay: only then is the inspector worth building.
    var inspectorWasShown = false
    let presets = PresetStore()
    let luts = LUTStore()
    let cropRatios = CropRatioStore()

    /// The photo the inspector shows: the settled one, or while the first photo opens, that photo
    /// if the Info tab is on, which is light and shows what the grid's Info panel showed; the
    /// other tabs wait for the photo to settle.
    func inspectedModel(in session: EditorSession) -> EditorModel? {
        session.settledModel ?? (inspectorTab == .info ? session.model : nil)
    }
}

/// The inspector's column of the editor: the tabs of the photo the session has settled on.
struct EditorInspectorPane: View {
    let session: EditorSession
    @Bindable var panel: EditorPanelState

    var body: some View {
        let inspectedModel = panel.inspectedModel(in: session)
        // True while the inspector has not caught up with the photo on the canvas.
        let isBehind = inspectedModel !== session.model
        ZStack {
            if panel.inspectorWasShown, let inspectedModel {
                // Dimmed rather than disabled while it lags: disabling would redraw
                // every control, the very cost the lag is there to avoid.
                EditorInspector(model: inspectedModel, presets: panel.presets, luts: panel.luts, cropRatios: panel.cropRatios,
                                tab: $panel.inspectorTab)
                    .opacity(isBehind ? 0.35 : 1)
                    .allowsHitTesting(!isBehind)
            }
            if isBehind {
                ProgressView().controlSize(.small)
            }
        }
        .frame(maxHeight: .infinity)
        // A fixed width: the adjustments form is laid out for it (see AGENTS.md on the wobble).
        .inspectorColumnWidth(EditorInspector.width)
    }
}

/// The editor's items of the toolbar, after the Back button of whoever shows the editor.
struct EditorToolbar: ToolbarContent {
    let session: EditorSession
    @Bindable var panel: EditorPanelState
    @Binding var isInspectorVisible: Bool

    var body: some ToolbarContent {
        let model = session.model
        // A problem with the photo on screen, once it is open; why a photo couldn't be
        // opened is said by the canvas, in its place. In a group of its own, left of the
        // zoom slider.
        if model.isOpen, let message = model.errorMessage {
            ToolbarItem {
                EditorErrorButton(model: model, message: message)
            }
            ToolbarSpacer(.fixed)
        }
        // A video has neither zoom, edit to compare or share, turn nor tabs: its own controls
        // are the player's, and its Info tab is all the inspector shows.
        let isVideo = model.isVideo
        if !isVideo, let renderer = model.renderer {
            ToolbarItem {
                CanvasZoomSlider(renderer: renderer)
                    .disabled(!model.isOpen)
            }
        }
        // A spacer after the zoom slider: neighbors without one share a capsule, and these
        // buttons would sit inside the slider's.
        ToolbarSpacer(.fixed, placement: .primaryAction)
        // Only with something to compare: a photo without an edit is its original.
        if model.isEdited {
            ToolbarItem(placement: .primaryAction) {
                CompareButton(model: model)
            }
        }
        if !isVideo {
            ToolbarItem(placement: .primaryAction) {
                PhotoShareLink(photos: model.canExport ? [OutgoingPhoto.make(editing: model)] : [])
                    .help("Share the photo with its edit")
            }
        }
        if model.source.capabilities.contains(.favorite), let asset = model.asset {
            ToolbarItem(placement: .primaryAction) {
                FavoriteToolbarButton(isFavorite: asset.isFavorite) {
                    Task { await model.setFavorite(!asset.isFavorite) }
                }
            }
        }
        if model.source.capabilities.contains(.rating), let asset = model.asset {
            ToolbarItem(placement: .primaryAction) {
                RatingToolbarMenu(rating: asset.rating, hasRating: asset.rating > 0) { rating in
                    Task { await model.setRating(rating) }
                }
            }
        }
        if !isVideo {
            ToolbarItem(placement: .primaryAction) {
                RotateLeftButton { model.apply(.rotateLeft) }
                    .disabled(!model.isOpen)
            }
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        if isInspectorVisible, !isVideo {
            ToolbarItem(placement: .primaryAction) {
                InspectorTabPicker(selection: $panel.inspectorTab)
                    .disabled(!model.isOpen)
            }
        }
        // The inspector button stands alone at the far right, as in the grid.
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) {
            InspectorVisibilityToggle(isVisible: $isInspectorVisible)
        }
    }
}

/// The editor's canvas and everything of the editor that isn't its column or its toolbar: the
/// keys, the menu bar's commands, the context menu, the export.
struct EditorPane: View {
    let session: EditorSession
    @Bindable var panel: EditorPanelState
    var filing: PhotoFilingAction?
    var location: LocationAction?
    var removeFromAlbum: (() -> Void)?
    var opening: PhotoOpening?
    var landing: PhotoLanding?

    @State private var exportModel: ExportModel?
    @State private var originalsRequest: [LibraryAsset]?
    @AppStorage(InspectorControls.visibilityKey) private var isInspectorVisible = true
    @Environment(\.undoManager) private var undoManager
    /// Image › Location › Assign Location… opens the Info tab, where the place is chosen.
    @Environment(\.locationEditRequest) private var locationRequest

    private var model: EditorModel {
        session.model
    }

    /// The end of the photo's flight from the grid, when it was opened from there.
    private var handoff: PhotoOpeningHandoff? {
        guard let opening, let landing else { return nil }
        return PhotoOpeningHandoff(opening: opening, session: session, flight: landing.flight)
    }

    var body: some View {
        EditorCanvas(model: model)
            .frame(minWidth: 500, maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                landing?.canvasFrame = frame
                handoff?.canvasDidLayout(frame)
            }
            .task { await handoff?.run() }
            .contextMenu { photoMenu }
            .modifier(InspectorControls(model: model, tab: $panel.inspectorTab, isVisible: $isInspectorVisible))
            .modifier(ShowOriginalKey(session: session))
            .presetSheets(model: model, presets: panel.presets)
            .focusedSceneValue(\.editor, model)
            .focusedSceneValue(\.exportAction, model.canExport ? ExportAction(openExport) : nil)
            .focusedSceneValue(\.exportOriginalsAction, model.asset.map { asset in ExportAction { originalsRequest = [asset] } })
            .focusedSceneValue(\.shareAction, model.canExport ? ShareAction(photos: [OutgoingPhoto.make(editing: model)]) : nil)
            .focusedSceneValue(\.showInFinderAction, model.asset.flatMap(model.source.fileURL(for:)).map { url in
                ShowInFinderAction { FinderReveal.show([url]) }
            })
            .onChange(of: undoManager, initial: true) { _, manager in session.undoManager = manager }
            .onChange(of: locationRequest?.pending, initial: true) { _, pending in
                if pending != nil {
                    panel.inspectorTab = .info
                }
            }
            .background(navigationShortcuts)
            .onChange(of: isInspectorVisible, initial: true) { _, isVisible in
                if isVisible {
                    panel.inspectorWasShown = true
                }
            }
            // Moving to another photo restarts this task, and with it the wait before the photo settles.
            .task(id: model.assetID) { await session.followCurrentPhoto() }
            .onDisappear { session.close() }
            .modifier(OriginalExportFlow(request: $originalsRequest, source: model.source))
            .sheet(isPresented: Binding(get: { exportModel != nil }, set: {
                if !$0 {
                    exportModel = nil
                }
            })) {
                if let exportModel {
                    ExportView(model: exportModel) { self.exportModel = nil }
                }
            }
    }

    /// The left and right arrow keys step through the library, in the grid's order. Text fields
    /// keep their arrows: an unmodified shortcut only fires when nothing else used the key.
    private var navigationShortcuts: some View {
        Group {
            Button("") { navigate(by: -1) }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("") { navigate(by: 1) }.keyboardShortcut(.rightArrow, modifiers: [])
        }
        .hidden()
        .frame(width: 0, height: 0)
    }

    private func navigate(by offset: Int) {
        // The photo left saves what is left of its edits by itself.
        guard let destination = session.neighbor(offset: offset) else { return }
        session.show(destination)
    }

    /// What can be done with the photo itself, on a secondary click: the items of the Image menu
    /// that the grid's context menu has too, and the two that take the edit away. Only what
    /// applies is listed.
    @ViewBuilder
    private var photoMenu: some View {
        if let asset = model.asset {
            let capabilities = model.source.capabilities
            let model = model
            DecisionMenuItems(placement: .contextMenu, isFavorite: asset.isFavorite, rating: asset.rating, flag: asset.flag,
                              hasRating: asset.rating > 0, hasFlag: asset.flag != .none,
                              setFavorite: capabilities.contains(.favorite) ? { isFavorite in Task { await model.setFavorite(isFavorite) } } : nil,
                              setRating: capabilities.contains(.rating) ? { rating in Task { await model.setRating(rating) } } : nil,
                              setFlag: capabilities.contains(.flag) ? { flag in Task { await model.setFlag(flag) } } : nil)
            Divider()
        }
        if model.inspector.hasAdjustments {
            Button("Reset Adjustments") { model.resetAdjustments() }
        }
        if !model.inspector.isIdentity {
            Button("Revert to Original") { model.revertToOriginal() }
        }
        if model.inspector.hasAdjustments || !model.inspector.isIdentity {
            Divider()
        }
        if let location {
            Menu("Location") {
                LocationMenuItems(action: location)
            }
            Divider()
        }
        if let removeFromAlbum {
            Button("Remove from Album", action: removeFromAlbum)
        }
        if let duplicate = filing?.duplicate {
            Button(PhotoFilingAction.duplicateTitle(count: 1, noun: model.isVideo ? .video : .photo), action: duplicate)
        }
        if let delete = filing?.delete {
            Divider()
            Button(PhotoFilingAction.deleteTitle(count: 1, noun: model.isVideo ? .video : .photo), role: .destructive, action: delete)
        }
    }

    private func openExport() {
        guard let item = model.exportItem() else { return }
        exportModel = ExportModel(items: [item])
    }
}
