import EditModel
import EditorKit
import LibraryKit
import SwiftUI
import UniformTypeIdentifiers

/// Non-destructive editor: Metal canvas on the left, adjustments on the right. Shown in place of the
/// grid, not in a sheet: a Metal layer doesn't display inside macOS 27 sheets.
///
/// All behavior lives in `EditorSession` and its `EditorModel`; this view only lays out its parts.
///
/// The view lives as long as the session. Stepping to another photo with the arrow keys swaps the
/// session's model under it: the canvas, the toolbar and the inspector stay in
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

    @State private var exportModel: ExportModel?
    @State private var originalsRequest: [LibraryAsset]?
    @State private var presets = PresetStore()
    @State private var luts = LUTStore()
    @State private var cropRatios = CropRatioStore()
    /// The tab last chosen from the start, not only once the view appears: the Info tab is shown at
    /// once while a photo opens, and must not be the Adjustments tab for a moment first.
    @State private var inspectorTab = InspectorControls.openingTab
    /// Hiding the inspector gives the whole window to the photo.
    @AppStorage(InspectorControls.visibilityKey) private var isInspectorVisible = true
    /// True once the column has been shown in this session: only then is the inspector worth building.
    @State private var inspectorWasShown = false
    @Environment(\.undoManager) private var undoManager
    /// Image › Location › Assign Location… opens the Info tab, where the place is chosen.
    @Environment(\.locationEditRequest) private var locationRequest

    private var model: EditorModel {
        session.model
    }

    /// The photo the inspector shows: the settled one, or while the first photo opens, that photo
    /// if the Info tab is on, which is light and shows what the grid's Info panel showed; the
    /// other tabs wait for the photo to settle.
    private var inspectedModel: EditorModel? {
        session.settledModel ?? (inspectorTab == .info ? model : nil)
    }

    /// True while the inspector has not caught up with the photo on the canvas.
    private var isInspectorBehind: Bool {
        inspectedModel !== model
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
            // The system's inspector, the same floating panel as next to the grid and the map:
            // the column doesn't change nature when a photo is opened. Hidden, the inspector
            // stays alive (checked: its views survive), so showing it again rebuilds nothing.
            .inspector(isPresented: $isInspectorVisible) {
                ZStack {
                    if inspectorWasShown, let inspectedModel {
                        // Dimmed rather than disabled while it lags: disabling would redraw
                        // every control, the very cost the lag is there to avoid.
                        EditorInspector(model: inspectedModel, presets: presets, luts: luts, cropRatios: cropRatios, tab: $inspectorTab)
                            .opacity(isInspectorBehind ? 0.35 : 1)
                            .allowsHitTesting(!isInspectorBehind)
                    }
                    if isInspectorBehind {
                        ProgressView().controlSize(.small)
                    }
                }
                .frame(maxHeight: .infinity)
                // A fixed width: the adjustments form is laid out for it (see AGENTS.md on the wobble).
                .inspectorColumnWidth(EditorInspector.width)
            }
            .toolbar {
                // A problem with the photo on screen, once it is open; why a photo couldn't be
                // opened is said by the canvas, in its place. In a group of its own, left of the
                // zoom slider.
                if model.isOpen, let message = model.errorMessage {
                    ToolbarItem {
                        EditorErrorButton(model: model, message: message)
                    }
                    ToolbarSpacer(.fixed)
                }
                if let renderer = model.renderer {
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
                ToolbarItem(placement: .primaryAction) {
                    PhotoShareLink(photos: model.canExport ? [OutgoingPhoto.make(editing: model)] : [])
                        .help("Share the photo with its edit")
                }
                if model.source.capabilities.contains(.favorite), let asset = model.asset {
                    ToolbarItem(placement: .primaryAction) {
                        FavoriteToolbarButton(isFavorite: asset.isFavorite) {
                            Task { await model.setFavorite(!asset.isFavorite) }
                        }
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    RotateLeftButton { model.apply(.rotateLeft) }
                        .disabled(!model.isOpen)
                }
                ToolbarSpacer(.fixed, placement: .primaryAction)
                if isInspectorVisible {
                    ToolbarItem(placement: .primaryAction) {
                        InspectorTabPicker(selection: $inspectorTab)
                            .disabled(!model.isOpen)
                    }
                }
                // The inspector button stands alone at the far right, as in the grid.
                ToolbarSpacer(.fixed, placement: .primaryAction)
                ToolbarItem(placement: .primaryAction) {
                    InspectorVisibilityToggle(isVisible: $isInspectorVisible)
                }
            }
            .modifier(InspectorControls(model: model, tab: $inspectorTab, isVisible: $isInspectorVisible))
            .modifier(ShowOriginalKey(session: session))
            .presetNamingPrompt(model: model, presets: presets)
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
                    inspectorTab = .info
                }
            }
            .background(navigationShortcuts)
            .onChange(of: isInspectorVisible, initial: true) { _, isVisible in
                if isVisible {
                    inspectorWasShown = true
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
    /// that the grid's context menu has too. Only what applies is listed.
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
            Button(PhotoFilingAction.duplicateTitle(count: 1), action: duplicate)
        }
        if let delete = filing?.delete {
            Divider()
            Button(PhotoFilingAction.deleteTitle(count: 1), role: .destructive, action: delete)
        }
    }

    private func openExport() {
        guard let item = model.exportItem() else { return }
        exportModel = ExportModel(items: [item])
    }
}
