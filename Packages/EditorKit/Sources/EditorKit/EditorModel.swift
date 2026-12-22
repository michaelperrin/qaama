import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import EditModel
import Foundation
import ImageIOKit
import LibraryKit
import Observation
import OSLog
import RenderEngine

/// Everything the editor does, without the views: opens the original through the library source,
/// keeps the recipe and its undo history, renders the preview into the canvas, saves and exports.
///
/// There is no Save: every committed change is written through the source a moment later
/// (`autosaveDelay`), and at the latest when the model closes or the app quits (`EditorSaves`).
///
/// One instance per edited photo, so a photo never inherits state from the previous one. The canvas
/// can outlive it: an `EditorSession` hands the same renderer to each photo's model in turn, and
/// `close()` cuts a model off from it for good.
@Observable
public final class EditorModel {
    public let assetID: LibraryAsset.ID
    public let source: any LibrarySource
    /// The Metal canvas the preview is rendered into; nil when Metal is unavailable, in tests, and
    /// once the model is closed.
    public private(set) var renderer: CanvasRenderer?
    /// True once `close()` was called: the canvas may now belong to another photo, so nothing this
    /// model still has in flight (opening, mask computation) may draw.
    public private(set) var isClosed = false

    public private(set) var sourceImage: SourceImage?
    /// True while the canvas is given the source's proxy, a reduced copy, instead of the photo at
    /// full resolution (see `proxyServes`).
    public private(set) var showsProxy = false
    /// True once the user has stayed on the photo (`settle()`).
    @ObservationIgnored private var isSettled = false
    /// The original's file name, extension included, as the grid's Info panel shows it; nil until
    /// the photo is open, or when the source can't tell.
    public private(set) var fileName: String?
    /// File name without extension, for export suggestions.
    public private(set) var baseName = "Photo"
    /// The original file, when the source exposes one: exports copy its metadata.
    private var imageURL: URL?
    /// The recipe as the source last stored it.
    public private(set) var savedRecipe = EditRecipe.identity
    /// True while an edit is being written through the source.
    public private(set) var isSaving = false
    /// What went wrong last, to tell the user: why the photo couldn't be opened, or a change that
    /// couldn't be written or applied. Stays until `dismissError()`, even if a later write succeeds,
    /// so a message isn't taken away while it is being read.
    public private(set) var errorMessage: String?
    public private(set) var keywords: [String] = []
    /// False until the photo's keywords are read, or handed over (`seedInfo`): nothing to edit before.
    public private(set) var keywordsAreKnown = false
    /// True once the keywords were changed here: what was read before that no longer stands.
    @ObservationIgnored private var keywordsWereEdited = false
    public private(set) var undoStack: [EditRecipe] = []
    public private(set) var redoStack: [EditRecipe] = []
    /// The steps made since the photo was opened, oldest first, one per entry of `undoStack`:
    /// what the History tab lists, and where the Edit menu takes the names of its steps. Undoing
    /// a step takes it off the list.
    public private(set) var history: [EditHistoryEntry] = []
    /// The steps undone, one per entry of `redoStack`, for the redo to put back as they were.
    private var undoneHistory: [EditHistoryEntry] = []
    /// What was kept of the photo's history before it was opened, oldest first, down to the photo
    /// as the editor found it (`EditHistoryLog.starting`). Empty until the store has been read.
    public private(set) var keptHistory: [EditHistoryEntry] = []
    /// Where the history is kept from one session to the next; nil keeps none (tests, previews).
    @ObservationIgnored private let historyStore: EditHistoryStore?
    /// The reading of what was kept: a save waits for it, so it never writes over steps it hasn't read.
    @ObservationIgnored private var historyLoading: Task<Void, Never>?
    /// The snapshots of the photo, which the library keeps with it.
    public let snapshots: SnapshotList
    /// True while a copy of the photo is made from one of its versions.
    public private(set) var isDuplicating = false
    /// The version (step of the history, snapshot) the canvas shows in place of the recipe, while the
    /// pointer is on it. Like the LUT being tried, it stays out of what the views observe.
    @ObservationIgnored private var versionPreview: EditRecipe?

    /// The model masks and the retouch fills of a version that isn't the edit in place.
    private struct VersionParts {
        let recipe: EditRecipe
        let masks: [UUID: CIImage]
        let fills: [UUID: CIImage]
    }

    /// Those of the last versions shown: going over the list again doesn't compute them again.
    @ObservationIgnored private var versionParts: [VersionParts] = []
    private static let keptVersionParts = 4
    @ObservationIgnored private var versionPartsResolution: Task<Void, Never>?
    /// Header of the original (EXIF), read when the editor opens; nil when the source gives no file.
    private var header: ImageMetadata?
    /// The read of that header, for the export, which may be asked for before it has finished.
    @ObservationIgnored private var headerTask: Task<ImageMetadata?, Never>?
    /// What the Info tab shows: the header, with the capture date as the library holds it now, since
    /// the user may have corrected it.
    public var metadata: ImageMetadata? {
        guard var shown = header else { return nil }
        if let asset, let date = source.captureDate(for: asset) {
            shown.captureDate = date
        }
        return shown
    }

    /// Histogram of the current edit, refreshed shortly after each change.
    public private(set) var histogram: Histogram? {
        // A zone that is no longer clipped may lose its triangle under the pointer, which then
        // never says it left: the highlight would come back with the next clipped pixel.
        didSet { clippingHighlight.hovered.formIntersection(histogram?.clipping ?? []) }
    }

    /// The clipped zones tinted on the canvas, pure blacks in blue and pure whites in red: those
    /// switched on from the histogram's indicators, which stay while the photo is edited, and the
    /// one the pointer is over.
    public var clippingHighlight = ClippingHighlight() {
        didSet {
            if clippingHighlight.zones != oldValue.zones {
                renderPreview()
            }
        }
    }

    /// The hues of the photo as the color mixer of the edited layer receives it, before the mixer
    /// and what follows it (black and white, grain, vignette): what its ranges can act on.
    public private(set) var hueHistogram: HueHistogram?
    /// True when the recipe changes anything: there is something to compare with the original.
    public private(set) var isEdited = false

    /// While true the canvas shows the original instead of the edit (press-and-hold comparison).
    public var isShowingOriginal = false {
        didSet { renderPreview() }
    }

    /// While true the canvas shows the straightened image without its crop, under the crop frame.
    public private(set) var isCropping = false

    // MARK: - Layers and masks

    /// The masked layer the sliders edit; nil means the global layer.
    public var selectedLayerID: UUID? {
        didSet {
            inspector.update(recipe: recipe, selectedLayerID: selectedLayerID)
            renderPreview()
        }
    }

    /// What each card of the adjustments inspector shows, kept from `recipe` and `selectedLayerID`:
    /// the cards read it rather than the recipe, so a slider position invalidates only its card.
    public let inspector = InspectorState()

    /// Shows the selected layer's mask as a red tint on the canvas.
    public var showsMaskOverlay = false {
        didSet {
            if showsMaskOverlay {
                // The canvas goes to the mask, whose tint hides the colors to pick from.
                endPickingNeutralGray()
            }
            renderPreview()
        }
    }

    /// A mask, or one component of a mask, pointed at in the list of masks: the canvas shows it
    /// tinted for as long, whichever mask is selected and whether masks are shown or not.
    public struct MaskPreview: Hashable, Sendable {
        public var layerID: UUID
        /// Nil for the mask whole.
        public var componentID: UUID?

        public init(layerID: UUID, componentID: UUID? = nil) {
            self.layerID = layerID
            self.componentID = componentID
        }
    }

    /// What the pointer is on in the list of masks. Not observed: nothing shows it but the canvas.
    @ObservationIgnored public var maskPreview: MaskPreview? {
        didSet {
            if maskPreview != oldValue {
                renderPreview()
            }
        }
    }

    /// Each mask drawn small, by layer id, for the list of masks: made off the main actor once
    /// the masks settle, so a mask may be without one for a moment (a model-based one, until it
    /// is computed).
    public private(set) var maskThumbnails: [UUID: CGImage] = [:]
    @ObservationIgnored private var maskThumbnailTask: Task<Void, Never>?
    /// What the thumbnails were made from, or are being made from: a slider of the adjustments
    /// leaves it unchanged, and costs nothing.
    @ObservationIgnored private var maskThumbnailSource: MaskThumbnailSource?

    /// Everything the thumbnails of the masks depend on.
    private struct MaskThumbnailSource: Equatable {
        let masks: [UUID: Mask]
        let geometry: Geometry?
        /// Model-based masks arrive after the recipe that asks for them.
        let resolvedIDs: Set<UUID>
        /// The photo's pixels, which the ranges read: the proxy and the photo give the same.
        let photo: ObjectIdentifier
    }

    /// Makes the thumbnails of the masks again when what they show changed, once it settles.
    private func scheduleMaskThumbnails(of recipe: EditRecipe, sourceImage: SourceImage) {
        let source = sourceImage.proxy ?? sourceImage.image
        let masks = Dictionary(recipe.layers.dropFirst().compactMap { layer in layer.mask.map { (layer.id, $0) } }) { first, _ in first }
        let key = MaskThumbnailSource(masks: masks, geometry: recipe.geometry, resolvedIDs: Set(maskImages.keys), photo: ObjectIdentifier(sourceImage.image))
        guard key != maskThumbnailSource else { return }
        maskThumbnailSource = key
        maskThumbnailTask?.cancel()
        guard !masks.isEmpty else {
            if !maskThumbnails.isEmpty {
                maskThumbnails = [:]
            }
            return
        }
        let resolved = maskImages, geometry = recipe.geometry
        maskThumbnailTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            let thumbnails = await Task.detached(priority: .utility) {
                masks.compactMapValues { MaskThumbnail.render($0, source: source, geometry: geometry, resolved: resolved) }
            }.value
            guard !Task.isCancelled else { return }
            self?.maskThumbnails = thumbnails
        }
    }

    /// The brush being painted with, when a brush component is active on the selected layer.
    public struct BrushTool: Hashable, Sendable {
        public var componentID: UUID
        /// Radius as a fraction of the original's long edge.
        public var radius: Double = 0.03
        public var hardness: Double = 0.5
        public var erases = false

        public init(componentID: UUID, radius: Double = 0.03, hardness: Double = 0.5, erases: Bool = false) {
            self.componentID = componentID
            self.radius = radius
            self.hardness = hardness
            self.erases = erases
        }
    }

    public var brushTool: BrushTool?
    /// The stroke being painted. It stays out of `recipe` until the mouse goes up: every view that
    /// reads the recipe would otherwise be re-evaluated per point, which costs far more than the
    /// render itself. The preview merges it in through `previewRecipe`.
    @ObservationIgnored private var currentStroke: BrushMask.Stroke?
    /// Where the time of the stroke being painted goes; reported once the stroke ends.
    private var strokeTiming: (start: ContinuousClock.Instant, points: Int, model: Duration)?

    /// True while a masked layer is selected and shown: canvas gestures go to the mask, not to zoom/pan.
    /// Read from the inspector's editing target rather than the recipe: the canvas asks it, and
    /// would otherwise be built again at every slider position.
    public var isEditingMask: Bool {
        showsMaskOverlay && inspector.editingTarget.layerID != nil
    }

    /// Adds a brush component to the selected layer (or a new layer) and starts painting with it.
    public func startBrush(operation: MaskComponent.Operation = .add) {
        let component = MaskComponent(operation: operation, kind: .brush(BrushMask()))
        if let layer = selectedLayer {
            updateMask(layer.id) { $0.components.append(component) }
        } else {
            let layer = AdjustmentLayer(mask: Mask(components: [component]))
            recipe.layers.append(layer)
            selectedLayerID = layer.id
        }
        commitChange()
        brushTool = BrushTool(componentID: component.id)
        showsMaskOverlay = true
    }

    /// Paints with the brush tool; `point` is in the original's unit coordinates
    /// (`sourcePoint(fromDisplayed:)`), where brush strokes are described.
    public func beginStroke(at point: UnitPoint2D) {
        guard let tool = brushTool else { return }
        currentStroke = BrushMask.Stroke(points: [point], radius: tool.radius, hardness: tool.hardness, opacity: 1, erases: tool.erases)
        renderer?.resetDrawStats()
        strokeTiming = (.now, 1, .zero)
        renderPreview()
    }

    public func extendStroke(to point: UnitPoint2D) {
        guard currentStroke != nil else { return }
        let start = ContinuousClock.now
        currentStroke?.points.append(point)
        renderPreview()
        strokeTiming?.points += 1
        strokeTiming?.model += .now - start
    }

    /// Writes the stroke into the recipe, as one undoable change.
    public func endStroke() {
        guard let stroke = currentStroke else { return }
        currentStroke = nil
        recipe = recipe(adding: stroke)
        commitChange()
        if let timing = strokeTiming, let stats = renderer?.drawStats {
            let total = ContinuousClock.now - timing.start
            let ms = { (d: Duration) in Double(d.components.attoseconds) / 1e15 + Double(d.components.seconds) * 1000 }
            let points = max(timing.points, 1), frames = max(stats.frames, 1)
            logger.notice("Brush stroke: \(timing.points) points in \(ms(total), format: .fixed(precision: 0)) ms (\(ms(total) / Double(points), format: .fixed(precision: 1)) ms/point), model+graph \(ms(timing.model) / Double(points), format: .fixed(precision: 1)) ms/point, canvas \(stats.frames) frames, encode \(ms(stats.encode) / Double(frames), format: .fixed(precision: 1)) ms, completion \(ms(stats.completion) / Double(frames), format: .fixed(precision: 1)) ms")
        }
        strokeTiming = nil
    }

    /// The recipe with `stroke` appended to the brush component being painted.
    private func recipe(adding stroke: BrushMask.Stroke) -> EditRecipe {
        guard let tool = brushTool, let layerIndex = selectedLayerIndex, layerIndex > 0, var mask = recipe.layers[layerIndex].mask,
              let index = mask.components.firstIndex(where: { $0.id == tool.componentID }),
              case var .brush(brush) = mask.components[index].kind else { return recipe }
        brush.strokes.append(stroke)
        mask.components[index].kind = .brush(brush)
        var recipe = recipe
        recipe.layers[layerIndex].mask = mask
        return recipe
    }

    /// What the canvas shows: the recipe, plus the stroke being painted and the LUT being tried.
    private var previewRecipe: EditRecipe {
        if let versionPreview {
            return versionPreview
        }
        var shown = currentStroke.map { recipe(adding: $0) } ?? recipe
        if let lutPreview, shown.layers.indices.contains(selectedLayerIndex ?? 0) {
            let index = selectedLayerIndex ?? 0
            shown.layers[index].adjustments.lut = lutPreview.applied(to: shown.layers[index].adjustments.lut)
        }
        return shown
    }

    // MARK: - Retouch

    /// The retouch brush, while the retouch tool is on: dragging on the canvas paints what to remove.
    public struct RetouchTool: Hashable, Sendable {
        /// Radius as a fraction of the original's long edge.
        public var radius: Double

        public init(radius: Double = 0.02) {
            self.radius = min(max(radius, Retouch.radiusRange.lowerBound), Retouch.radiusRange.upperBound)
        }
    }

    public private(set) var retouchTool: RetouchTool?

    public var isRetouching: Bool {
        retouchTool != nil
    }

    /// Changes the brush size, kept within what the tool offers.
    public func setRetouchRadius(_ radius: Double) {
        guard isRetouching else { return }
        retouchTool = RetouchTool(radius: radius)
    }

    /// The stroke being painted, for the canvas to draw. It enters the recipe when the mouse goes up.
    public private(set) var retouchStroke: Retouch?
    /// What each retouch puts in place of what was painted out (`RetouchRenderer`), by retouch id.
    public private(set) var retouchFills: [UUID: CIImage] = [:]
    /// The retouches those fills were computed for, in order: each fill was computed on top of the
    /// ones before it, so it is only good for a list that starts the same way.
    private var filledRetouches: [Retouch] = []
    private var retouchResolution: Task<Void, Never>?
    /// The noise reduction of the original the fills were computed on: a fill copies the grain
    /// around it, so it is only good for the original decoded that way.
    @ObservationIgnored private var retouchDenoise: Denoise?
    /// The wait for the noise reduction to settle before the fills are computed again.
    @ObservationIgnored private var retouchRefresh: Task<Void, Never>?
    /// How long the noise reduction must stay as it is before the fills follow it.
    static let retouchRefreshDelay: Duration = .milliseconds(300)

    /// The fills that go with the current recipe, for a render that reuses them: none while they
    /// still belong to another noise reduction, and only the ones already computed again while
    /// they follow a new one. The render computes the rest itself.
    private var currentFills: [UUID: CIImage] {
        guard retouchDenoise == recipe.sourceDenoise else { return [:] }
        let filled = Set(filledRetouches.map(\.id))
        return retouchFills.filter { filled.contains($0.key) }
    }

    /// Retouches whose fill is still being computed: the canvas shows them as painted meanwhile.
    public var pendingRetouches: [Retouch] {
        recipe.retouches.filter { retouchFills[$0.id] == nil }
    }

    /// Turns the retouch tool on, leaving the crop tool and mask painting.
    public func beginRetouching(radius: Double = 0.02) {
        guard !isRetouching, isOpen else { return }
        endCropping()
        endPickingNeutralGray()
        brushTool = nil
        showsMaskOverlay = false
        retouchTool = RetouchTool(radius: radius)
    }

    public func endRetouching() {
        guard isRetouching else { return }
        retouchTool = nil
        retouchStroke = nil
    }

    /// Paints with the retouch brush; points are in the original's unit coordinates
    /// (`sourcePoint(fromDisplayed:)`).
    public func beginRetouchStroke(at point: UnitPoint2D) {
        guard let tool = retouchTool else { return }
        retouchStroke = Retouch(points: [point], radius: tool.radius)
    }

    public func extendRetouchStroke(to point: UnitPoint2D) {
        guard retouchStroke != nil, retouchStroke?.points.last != point else { return }
        retouchStroke?.points.append(point)
    }

    /// Writes the stroke into the recipe, as one undoable change; its fill follows in the background.
    public func endRetouchStroke() {
        guard let stroke = retouchStroke else { return }
        retouchStroke = nil
        recipe.retouches.append(stroke)
        commitChange(named: "Retouch")
    }

    /// Brings back everything that was painted out, as one undoable change.
    public func removeRetouches() {
        guard !recipe.retouches.isEmpty else { return }
        recipe.retouches.removeAll()
        commitChange(named: "Remove Retouches")
    }

    /// Maps a point of the displayed image (unit, origin top-left) to the original, where retouches
    /// are defined, undoing the crop, the straightening, the turns and the flip.
    public func sourcePoint(fromDisplayed point: UnitPoint2D) -> UnitPoint2D {
        let reference = referencePoint(fromDisplayed: point)
        guard let geometry = recipe.geometry, let size = sourceImage?.pixelSize else { return reference }
        return geometry.sourcePoint(fromReference: reference, width: size.width, height: size.height)
    }

    public func displayedPoint(fromSource point: UnitPoint2D) -> UnitPoint2D {
        guard let geometry = recipe.geometry, let size = sourceImage?.pixelSize else { return displayedPoint(fromReference: point) }
        return displayedPoint(fromReference: geometry.referencePoint(fromSource: point, width: size.width, height: size.height))
    }

    /// Computes, in the background and one at a time, the fills the recipe's retouches don't have
    /// yet, then re-renders. Fills computed for a list this one has diverged from are dropped from
    /// the point where they differ; those of retouches merely undone are kept for the redo.
    private func resolveRetouchesIfNeeded() {
        let retouches = recipe.retouches
        guard !retouches.isEmpty || !filledRetouches.isEmpty, !isClosed, let sourceImage else { return }
        let denoise = recipe.sourceDenoise
        if denoise != retouchDenoise {
            if filledRetouches.isEmpty, retouchResolution == nil {
                retouchDenoise = denoise
            } else {
                // The fills on screen copy the grain of an original decoded otherwise. They stay
                // there while the amounts move, and are computed again once the amounts settle.
                refreshRetouchesOnceDenoiseSettles()
                return
            }
        }
        let shared = zip(retouches, filledRetouches).prefix { $0 == $1 }.count
        if shared < min(retouches.count, filledRetouches.count) {
            for stale in filledRetouches[shared...] {
                retouchFills[stale.id] = nil
            }
            filledRetouches.removeSubrange(shared...)
        }
        guard retouchResolution == nil, filledRetouches.count < retouches.count else { return }
        let next = retouches[filledRetouches.count]
        let earlier = filledRetouches
        let base = RetouchRenderer.apply(earlier, fills: retouchFills, to: denoisedImage(of: sourceImage, for: recipe))
        // The canvas's context has the original decoded already: a RAW isn't decoded again.
        let context = renderer?.renderingContext
        retouchResolution = Task { [weak self] in
            let fill = await Task.detached(priority: .userInitiated) { RetouchRenderer.fill(next, in: base, context: context) }.value
            guard let self, !isClosed else { return }
            retouchResolution = nil
            // The list may have changed while this ran: the fill is kept only if it still follows
            // the same retouches, on the original decoded the same way.
            if filledRetouches == earlier, retouchDenoise == denoise, recipe.retouches.starts(with: earlier + [next]) {
                if fill == nil {
                    errorMessage = "There is nothing around that area to fill it with."
                }
                retouchFills[next.id] = fill ?? CIImage.empty()
                filledRetouches.append(next)
                renderPreview()
            }
            resolveRetouchesIfNeeded()
        }
    }

    /// Computes every fill again, in order, once the recipe's noise reduction has stayed the same
    /// for `retouchRefreshDelay`. The old fills stay on screen until each is replaced, so nothing
    /// that was painted out comes back meanwhile.
    private func refreshRetouchesOnceDenoiseSettles() {
        retouchRefresh?.cancel()
        retouchRefresh = Task { [weak self] in
            try? await Task.sleep(for: Self.retouchRefreshDelay)
            guard !Task.isCancelled, let self, !isClosed else { return }
            retouchRefresh = nil
            guard retouchDenoise != recipe.sourceDenoise else { return }
            retouchDenoise = recipe.sourceDenoise
            filledRetouches.removeAll()
            resolveRetouchesIfNeeded()
        }
    }

    // MARK: - Reference frame

    /// Maps a point of the displayed image (unit, origin top-left) to the reference frame, which is
    /// the straightened image before cropping. While cropping, the displayed image is the frame.
    public func referencePoint(fromDisplayed point: UnitPoint2D) -> UnitPoint2D {
        guard !isCropping, let crop = recipe.geometry?.crop, !crop.isFull else { return point }
        return UnitPoint2D(x: crop.x + point.x * crop.width, y: crop.y + point.y * crop.height)
    }

    public func displayedPoint(fromReference point: UnitPoint2D) -> UnitPoint2D {
        guard !isCropping, let crop = recipe.geometry?.crop, !crop.isFull else { return point }
        return UnitPoint2D(x: (point.x - crop.x) / crop.width, y: (point.y - crop.y) / crop.height)
    }

    /// Precomputed images of model-based mask components (subject, sky…), by component id.
    public private(set) var maskImages: [UUID: CIImage] = [:]
    /// Number of model-based components being computed; the UI shows a spinner while it is non-zero.
    public private(set) var pendingMaskCount = 0
    /// Geometry the current model-based masks were computed in; straightening changes invalidate them.
    private var maskReferenceGeometry: (angle: Double, turns: Int, flipped: Bool, vertical: Double, horizontal: Double)?
    private var maskResolution: Task<Void, Never>?
    /// What computes a model-based mask from the straightened image; Vision, or a fake in tests.
    @ObservationIgnored var resolveMask: @Sendable (MaskKind, CIImage) async throws -> CIImage? = ModelMasks.resolve(_:reference:)

    private var selectedLayerIndex: Int? {
        InspectorState.layerIndex(of: selectedLayerID, in: recipe)
    }

    /// The adjustments the inspector edits: the selected masked layer's, or the global layer's.
    public var adjustments: AdjustmentSet {
        get { selectedLayerIndex.map { recipe.layers[$0].adjustments } ?? recipe.global }
        set {
            if let index = selectedLayerIndex {
                recipe.layers[index].adjustments = newValue
            } else {
                recipe.global = newValue
            }
        }
    }

    /// What the sliders currently edit, for the banner above them.
    public var editingTargetName: String {
        inspector.editingTarget.name
    }

    public var selectedLayer: AdjustmentLayer? {
        selectedLayerIndex.map { recipe.layers[$0] }
    }

    /// Adds a layer masked by `kind`, selects it, and records one undo step. The mask is shown on
    /// the canvas: what a new mask covers is the first thing to check, and a gradient is placed
    /// with the handles shown with it.
    /// Adds a layer masked by `kind`; a gradient's place is read on the displayed image
    /// (`placedOnOriginal(_:)`).
    public func addMaskLayer(_ kind: MaskKind) {
        let layer = AdjustmentLayer(mask: Mask(placedOnOriginal(kind)))
        recipe.layers.append(layer)
        selectedLayerID = layer.id
        commitChange()
        showsMaskOverlay = true
    }

    public func removeLayer(_ id: UUID) {
        guard let index = recipe.layers.firstIndex(where: { $0.id == id }), index > 0 else { return }
        recipe.layers.remove(at: index)
        if selectedLayerID == id {
            selectedLayerID = nil
            brushTool = nil
        }
        commitChange()
    }

    public func duplicateLayer(_ id: UUID, inverted: Bool) {
        guard let index = recipe.layers.firstIndex(where: { $0.id == id }), index > 0 else { return }
        var copy = recipe.layers[index]
        copy.id = UUID()
        if var mask = copy.mask {
            mask.components = mask.components.map { component in
                var component = component
                component.id = UUID()
                return component
            }
            if inverted {
                mask.isInverted.toggle()
            }
            mask.name = (mask.name ?? mask.displayName) + (inverted ? " (inverted)" : " copy")
            copy.mask = mask
        }
        recipe.layers.insert(copy, at: index + 1)
        selectedLayerID = copy.id
        commitChange(named: inverted ? "Duplicate and Invert Mask" : "Duplicate Mask")
    }

    public func updateLayer(_ id: UUID, _ change: (inout AdjustmentLayer) -> Void) {
        guard let index = recipe.layers.firstIndex(where: { $0.id == id }), index > 0 else { return }
        change(&recipe.layers[index])
    }

    /// Edits the mask of a layer; call `commitChange()` when the gesture or action is done.
    public func updateMask(_ id: UUID, _ change: (inout Mask) -> Void) {
        updateLayer(id) { layer in
            var mask = layer.mask ?? Mask()
            change(&mask)
            layer.mask = mask
        }
    }

    /// Adds a component to the mask of a layer as one undo step, and shows the mask, as a new
    /// mask is. Gives the component's identifier, for the list to select it.
    @discardableResult
    public func addComponent(_ kind: MaskKind, operation: MaskComponent.Operation, toLayer id: UUID) -> UUID {
        let component = MaskComponent(operation: operation, kind: placedOnOriginal(kind))
        updateMask(id) { $0.components.append(component) }
        commitChange()
        showsMaskOverlay = true
        return component.id
    }

    /// A new gradient, whose place, size and direction are given on the displayed image, described
    /// on the original as drawn masks are: it then shows where it says once the photo is turned,
    /// straightened or cropped (a gradient running down the screen, not down the original).
    func placedOnOriginal(_ kind: MaskKind) -> MaskKind {
        switch kind {
        case var .linearGradient(gradient):
            gradient.start = sourcePoint(fromDisplayed: gradient.start)
            gradient.end = sourcePoint(fromDisplayed: gradient.end)
            return .linearGradient(gradient)
        case var .radialGradient(gradient):
            guard let size = sourceImage?.pixelSize, size.width > 0, size.height > 0 else { return kind }
            // The displayed image's axes at the center, in pixels of the original.
            let step = 0.01, displayed = gradient.center
            let center = sourcePoint(fromDisplayed: displayed)
            let across = sourcePoint(fromDisplayed: UnitPoint2D(x: displayed.x + step, y: displayed.y))
            let down = sourcePoint(fromDisplayed: UnitPoint2D(x: displayed.x, y: displayed.y + step))
            let acrossX = (across.x - center.x) * size.width / step, acrossY = (across.y - center.y) * size.height / step
            let downX = (down.x - center.x) * size.width / step, downY = (down.y - center.y) * size.height / step
            // The displayed long edge as a share of the original's, which radii are fractions of.
            let long = max(hypot(acrossX, acrossY), hypot(downX, downY)) / max(size.width, size.height)
            gradient.center = center
            gradient.radiusX *= long
            gradient.radiusY *= long
            gradient.angle += atan2(acrossY, acrossX) * 180 / .pi
            return .radialGradient(gradient)
        default:
            return kind
        }
    }

    /// The recipe's geometry, or a blank one to start from; writing an identity stores nil.
    public var geometry: Geometry {
        get { recipe.geometry ?? Geometry() }
        set { recipe.geometry = newValue.isIdentity && !isCropping ? nil : newValue }
    }

    public func beginCropping() {
        guard !isCropping else { return }
        endRetouching()
        endPickingNeutralGray()
        isCropping = true
        renderer?.zoom = 1
        renderer?.panOffset = .zero
        renderPreview()
    }

    public func endCropping() {
        guard isCropping else { return }
        isCropping = false
        if recipe.geometry?.isIdentity == true {
            recipe.geometry = nil
        }
        commitChange()
        renderPreview()
    }

    public func toggleCropping() {
        isCropping ? endCropping() : beginCropping()
    }

    /// Turns or mirrors the photo as it is seen, its crop frame with it.
    public func apply(_ change: GeometryChange) {
        guard isOpen else { return }
        geometry = geometry.applying(change)
        commitChange(named: change.actionName)
    }

    public func resetGeometry() {
        recipe.geometry = isCropping ? Geometry() : nil
        commitChange(named: "Reset Crop & Straighten")
    }

    // MARK: - Presets and clipboard

    /// Set when the user asks to save a preset (menu or inspector); the inspector shows the naming prompt.
    public var isNamingPreset = false

    public func requestPresetName() {
        guard isOpen, !adjustments.isIdentity else { return }
        isNamingPreset = true
    }

    /// Set when the user asks to sort the presets into folders (menu or inspector); the editor
    /// shows the sheet that does.
    public var isManagingPresets = false

    /// Replaces the adjustments of the layer being edited (the whole photo, or the selected mask)
    /// with a preset's; geometry and the other layers are untouched.
    public func apply(_ preset: Preset) {
        adjustments = preset.adjustments
        commitChange(named: "Apply Preset")
    }

    /// Copies the adjustments of the layer being edited.
    public func copyAdjustments(to clipboard: AdjustmentsClipboard = .shared) {
        clipboard.copy(adjustments)
    }

    /// Pastes the copied adjustments over the layer being edited, keeping the crop.
    public func pasteAdjustments(from clipboard: AdjustmentsClipboard = .shared) {
        guard let copied = clipboard.adjustments else { return }
        adjustments = copied
        commitChange(named: "Paste Adjustments")
    }

    // MARK: - Neutral gray

    /// True while the neutral gray picker is on: the next click on the photo sets the white balance
    /// of the layer being edited so that what is under it turns gray (`pickNeutralGray`).
    public private(set) var isPickingNeutralGray = false

    /// Turns the picker on, leaving the crop and retouch tools and mask painting.
    public func beginPickingNeutralGray() {
        guard !isPickingNeutralGray, isOpen else { return }
        endCropping()
        endRetouching()
        brushTool = nil
        showsMaskOverlay = false
        isPickingNeutralGray = true
    }

    public func endPickingNeutralGray() {
        guard isPickingNeutralGray else { return }
        isPickingNeutralGray = false
    }

    /// Half the side of the square a pick reads, as a fraction of the displayed image's long edge,
    /// when the canvas doesn't say: a dozen pixels of a 24 MP photo.
    public static let neutralGrayRadius = 0.001

    /// Sets the temperature and tint of the layer being edited so that the spot of the photo at
    /// `point` turns gray, as one undoable change, and turns the picker off. `point` is in the
    /// displayed image's unit coordinates (origin top-left), `radius` half the side of the square
    /// read around it, as a fraction of that image's long edge.
    ///
    /// The colors are read from what the layer's white balance receives: the original for the whole
    /// photo, what the layers before it made of it for a masked one. The reading is done off the
    /// main actor. A spot too dark to tell a cast from noise is refused with a message, and the
    /// picker stays on for another one.
    public func pickNeutralGray(at point: UnitPoint2D, radius: Double = EditorModel.neutralGrayRadius) async {
        guard isPickingNeutralGray, !isClosed, (0 ... 1).contains(point.x), (0 ... 1).contains(point.y),
              let (image, _, _) = whiteBalanceInput() else { return }
        let start = ContinuousClock.now
        let layerID = selectedLayerID
        let extent = image.extent
        // Core Image counts from the bottom.
        let center = CGPoint(x: extent.minX + point.x * extent.width, y: extent.maxY - point.y * extent.height)
        let reach = radius * max(extent.width, extent.height)
        let context = renderer?.renderingContext
        let setting = await Task.detached(priority: .userInitiated) {
            WhiteBalance.neutralizing(image, around: center, radius: reach, context: context)
        }.value
        // Left meanwhile, or on another layer now: the pick was for what is no longer asked.
        guard isPickingNeutralGray, !isClosed, selectedLayerID == layerID else { return }
        guard let setting else {
            errorMessage = "That spot is too dark to read a neutral gray from. Pick a lighter one."
            return
        }
        setWhiteBalance(setting, named: "Pick Neutral Gray")
        isPickingNeutralGray = false
        logger.notice("Picked a neutral gray of \(self.assetID, privacy: .public) in \((ContinuousClock.now - start).formatted(.units(allowed: [.milliseconds])), privacy: .public): temperature \(setting.temperature, privacy: .public), tint \(setting.tint, privacy: .public)")
    }

    /// Sets the temperature and tint of the layer being edited from the light the photo was taken
    /// under, estimated from the whole of it (`WhiteBalance.automatic`), as one undoable change.
    /// Turns the neutral gray picker off: the button was clicked in its place.
    ///
    /// Reads what the layer's white balance receives, as the picker does, and for a masked layer
    /// only what its mask holds. The estimate runs off the main actor. A photo with nothing to
    /// read the light from (all dark) is refused with a message.
    public func autoWhiteBalance() async {
        guard isOpen, !isClosed, let (image, reference, original) = whiteBalanceInput() else { return }
        endPickingNeutralGray()
        let start = ContinuousClock.now
        let layerID = selectedLayerID
        let mask = selectedLayerIndex.flatMap { $0 > 0 ? recipe.layers[$0].mask : nil }
            .flatMap { MaskRenderer.render($0, reference: reference, original: original, geometry: recipe.geometry, resolved: maskImages) }
            .map { mask in recipe.geometry.map { GeometryRenderer.crop(mask, with: $0) } ?? mask }
        let context = renderer?.renderingContext
        let setting = await Task.detached(priority: .userInitiated) {
            WhiteBalance.automatic(image, within: mask, context: context)
        }.value
        // Closed meanwhile, or on another layer now: the estimate was for what is no longer asked.
        guard !isClosed, selectedLayerID == layerID else { return }
        guard let setting else {
            errorMessage = "The photo is too dark to tell the color of its light."
            return
        }
        setWhiteBalance(setting, named: "Auto White Balance")
        logger.notice("Auto white balance of \(self.assetID, privacy: .public) in \((ContinuousClock.now - start).formatted(.units(allowed: [.milliseconds])), privacy: .public): temperature \(setting.temperature, privacy: .public), tint \(setting.tint, privacy: .public)")
    }

    /// What the white balance of the layer being edited works on, as the canvas shows it (proxy or
    /// full resolution, whose context holds it decoded), the straightened photo its masks are
    /// drawn on, and the extent of the photo before geometry, which drawn masks are described on.
    /// Nil before the photo is decoded.
    private func whiteBalanceInput() -> (image: CIImage, reference: CIImage, original: CGRect)? {
        guard let sourceImage else { return nil }
        let scale = showsProxy ? sourceImage.proxyScale ?? 1 : 1
        let source = showsProxy ? sourceImage.proxy ?? sourceImage.image : denoisedImage(of: sourceImage, for: recipe)
        let upstream = RenderPipeline.whiteBalanceUpstream(of: recipe, layerIndex: selectedLayerIndex ?? 0)
        let image = RenderPipeline.apply(upstream, to: source, geometry: recipe.geometry, masks: maskImages, fills: retouchFills, luts: luts, scale: scale)
        guard !image.extent.isInfinite else { return nil }
        let reference = recipe.geometry.map { GeometryRenderer.straighten(source, with: $0) } ?? source
        return (image, reference, source.extent)
    }

    /// Writes a white balance found for the layer being edited, switching its group back on (off,
    /// it would leave the setting without effect), as one undoable change named `name`.
    private func setWhiteBalance(_ setting: WhiteBalance.Setting, named name: String) {
        var balanced = adjustments
        balanced.temperature = setting.temperature == 0 ? nil : setting.temperature
        balanced.tint = setting.tint == 0 ? nil : setting.tint
        balanced.setEnabled(true, for: .whiteBalance)
        adjustments = balanced
        commitChange(named: name)
    }

    // MARK: - LUT

    /// What the LUT menu offers for the layer being edited: no table, or one of the library's.
    public enum LUTChoice: Hashable, Sendable {
        case none
        case table(String)

        /// The layer's LUT setting once this is chosen: a table is switched on and keeps the
        /// intensity already set; no table keeps the switch and the intensity for the next one.
        func applied(to current: LUT?) -> LUT? {
            switch self {
            case .none:
                guard var lut = current else { return nil }
                lut.name = nil
                return lut
            case let .table(name):
                var lut = current ?? LUT()
                lut.name = name
                lut.isEnabled = true
                return lut
            }
        }
    }

    /// The choice the pointer is on in the LUT menu: the canvas shows it in place of the layer's
    /// own, and the recipe is left alone. Like the stroke being painted, it stays out of what the
    /// views observe: trying a look redraws the canvas, not the inspector.
    @ObservationIgnored private var lutPreview: LUTChoice?

    /// Shows a choice of the LUT menu on the canvas without making it; nil goes back to the recipe.
    public func previewLUT(_ choice: LUTChoice?) {
        guard choice != lutPreview else { return }
        lutPreview = choice
        renderPreview()
    }

    /// Gives the layer being edited a table, or none, as one undoable change.
    public func chooseLUT(_ choice: LUTChoice) {
        let wasPreviewing = lutPreview != nil
        lutPreview = nil
        let chosen = choice.applied(to: adjustments.lut)
        if chosen != adjustments.lut {
            adjustments.lut = chosen
            commitChange(named: choice == .none ? "Remove LUT" : "Apply LUT")
        } else if wasPreviewing {
            // Nothing changed in the recipe, so nothing redrew the canvas without the preview.
            renderPreview()
        }
    }

    /// The original as last decoded for a recipe's noise reduction; see `denoisedImage(of:for:)`.
    @ObservationIgnored private var denoised: (denoise: Denoise, image: CIImage)?
    @ObservationIgnored private var histogramTask: Task<Void, Never>?
    /// The image whose histogram waits for the photo to settle, while the one handed over by
    /// `seedHistogram(_:)` stands for it; nil once computed, or without a seed.
    @ObservationIgnored private var pendingHistogramImage: CIImage?
    @ObservationIgnored private var hasHistogramSeed = false
    @ObservationIgnored private var hueHistogramTask: Task<Void, Never>?
    /// What the current hue histogram was computed from (or is being computed from), so moving the
    /// mixer's own sliders, which leaves it unchanged, costs nothing.
    @ObservationIgnored private var hueHistogramSource: HueHistogramSource?

    /// Everything the image entering the color mixer depends on.
    private struct HueHistogramSource: Equatable {
        let recipe: EditRecipe
        /// Masks and retouch fills arrive after the recipe that asks for them.
        let maskIDs: Set<UUID>
        let fillIDs: Set<UUID>
    }

    /// The edit being made. Sliders write here continuously; call `commitChange()` when a gesture
    /// ends so the undo history gets one entry per gesture, not one per pixel.
    public var recipe = EditRecipe.identity {
        didSet {
            // Whatever changed the edit, the canvas goes back to showing it.
            versionPreview = nil
            inspector.update(recipe: recipe, selectedLayerID: selectedLayerID)
            // Set only when it flips: what reads it (the toolbar's Compare, the menu) isn't
            // evaluated again at every position of a slider.
            if isEdited == recipe.isIdentity {
                isEdited = !recipe.isIdentity
            }
            renderPreview()
            resolveModelMasksIfNeeded()
            resolveRetouchesIfNeeded()
        }
    }

    /// The window's undo manager, so the Edit menu and its shortcuts drive the same history.
    /// Set by the view; registrations go both ways (menu → model, model → menu).
    @ObservationIgnored public var undoManager: UndoManager? {
        didSet { oldValue?.removeAllActions(withTarget: self) }
    }

    /// The recipe as of the last committed change: what undo goes back from, and what is saved.
    /// `recipe` runs ahead of it during a gesture, whose intermediate states are never written.
    private var checkpoint = EditRecipe.identity
    /// How long a committed change waits before it is saved: changes made in quick succession
    /// (arrow keys on a slider, a few clicks) are written once, and a render for Photos doesn't
    /// compete with the canvas while the user is still at it.
    @ObservationIgnored private let autosaveDelay: Duration
    /// The wait before the next save; cancelled by a newer change, which waits again.
    @ObservationIgnored private var scheduledSave: Task<Void, Never>?
    /// The save being written. Saves are one at a time, so an older recipe never lands last.
    @ObservationIgnored private var runningSave: Task<Void, Never>?
    private let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "EditorModel")

    /// What `open()` reads, when it was started ahead of time: an `EditorSession` prepares the
    /// photos next to the current one. The session then owns what the source holds for the edit,
    /// and releases it; without a preparation the model asks the source itself and releases on close.
    private let preparation: Task<PreparedPhoto, Error>?

    /// Where the tables named by the recipe are read from, for the canvas.
    private let luts: LUTLibrary

    public init(assetID: LibraryAsset.ID, source: any LibrarySource, renderer: CanvasRenderer? = CanvasRenderer(),
                preparation: Task<PreparedPhoto, Error>? = nil, luts: LUTLibrary = .shared, autosaveDelay: Duration = .seconds(1),
                saves: EditorSaves = .shared, history: EditHistoryStore? = nil)
    {
        self.assetID = assetID
        historyStore = history
        snapshots = SnapshotList.list(for: assetID, in: source)
        self.autosaveDelay = autosaveDelay
        self.source = source
        self.renderer = renderer
        self.preparation = preparation
        self.luts = luts
        saves.register(self)
        snapshots.onError = { [weak self] in self?.errorMessage = $0 }
    }

    // MARK: - Derived state

    /// Live copy of the asset, so ratings and flags follow library changes.
    public var asset: LibraryAsset? {
        source.asset(id: assetID)
    }

    public var isOpen: Bool {
        sourceImage != nil
    }

    /// True when the session is on a video: it plays in place of the canvas and nothing of it is
    /// edited, so the model never opens. Its name, its keywords and what the library stores about
    /// it (favorite, rating, date, place) are read and written as a photo's.
    public var isVideo: Bool {
        asset?.isVideo == true
    }

    /// True while a committed change isn't written yet: waiting, being written, or failed.
    var needsSaving: Bool {
        checkpoint != savedRecipe || runningSave != nil
    }

    /// True from a change until it is saved, and while a save failed.
    public var hasUnsavedChanges: Bool {
        recipe != savedRecipe
    }

    public var canExport: Bool {
        isOpen
    }

    public var canUndo: Bool {
        !undoStack.isEmpty
    }

    public var canRedo: Bool {
        !redoStack.isEmpty
    }

    // MARK: - Lifecycle

    /// Loads keywords, the saved recipe and the original, then renders the first preview.
    public func open() async {
        guard !isClosed else { return }
        guard let asset else {
            errorMessage = LibrarySourceError.assetUnavailable.localizedDescription
            return
        }
        guard !asset.isVideo else {
            await openVideo(asset)
            return
        }
        let start = ContinuousClock.now
        do {
            let photo = if let preparation {
                try await preparation.value
            } else {
                try await PreparedPhoto.prepare(asset, in: source)
            }
            guard !isClosed else {
                // Closed while the source was preparing the edit: release what it just handed over.
                if preparation == nil {
                    source.endEditing(asset)
                }
                return
            }
            // Unless they were handed over and changed while the photo was being prepared.
            if !keywordsWereEdited {
                keywords = photo.keywords
            }
            keywordsAreKnown = true
            imageURL = photo.input.imageURL
            // The source's name for the original: what the editing input points to may be a copy
            // under another name (a Photos edit).
            fileName = source.originalFileName(for: asset) ?? photo.input.imageURL?.lastPathComponent
            if let fileName {
                baseName = (fileName as NSString).deletingPathExtension
            }
            if let data = photo.input.recipeData {
                if let saved = try? EditRecipe(jsonData: data) {
                    recipe = saved
                    savedRecipe = saved
                } else {
                    // No backward compatibility while the format is young: start from the original.
                    errorMessage = "The saved edit uses an unsupported format; starting from the original."
                }
            }
            checkpoint = recipe
            loadHistory(openedAt: recipe)
            snapshots.load()
            sourceImage = photo.sourceImage
            // The canvas is the session's: from now on its zoom is about this photo.
            renderer?.viewportChanged = { [weak self] in self?.viewportChanged() }
            renderPreview()
            logger.notice("Opened \(self.assetID, privacy: .public) in \((ContinuousClock.now - start).formatted(.units(allowed: [.milliseconds])), privacy: .public)")
            resolveModelMasksIfNeeded()
            resolveRetouchesIfNeeded()
            headerTask = photo.metadata
            // A header handed over stays when the source gives no file to read one from.
            if let read = await photo.metadata?.value {
                header = read
            }
        } catch {
            errorMessage = error.localizedDescription
            // The canvas may still show the previous photo of the session: don't leave it there
            // under this photo's name.
            renderer?.image = nil
        }
    }

    /// What a video shows in the Info tab; the canvas is cleared, since the video plays over it.
    private func openVideo(_ asset: LibraryAsset) async {
        renderer?.image = nil
        fileName = source.originalFileName(for: asset)
        if let fileName {
            baseName = (fileName as NSString).deletingPathExtension
        }
        let read = await source.keywords(for: asset)
        guard !isClosed else { return }
        if !keywordsWereEdited {
            keywords = read
        }
        keywordsAreKnown = true
        // What the library tells of the file, as the grid's Info panel shows it.
        let details = await source.details(for: asset, allowingDownload: false)
        guard !isClosed else { return }
        if let metadata = details.metadata {
            header = metadata
        }
    }

    /// Saves what is left to save, releases what the source held for the edit and lets go of the
    /// canvas. Call when the editor goes away or moves to another photo; a closed model stays
    /// closed. The save goes on after this returns: whoever opens the photo again or releases it
    /// waits for `saveChanges()` first.
    public func close() {
        guard !isClosed else { return }
        // A change no gesture committed (a drag cut short by the next photo) is still the user's.
        commitChange()
        isClosed = true
        let final = Task { await saveChanges() }
        renderer = nil
        maskResolution?.cancel()
        maskThumbnailTask?.cancel()
        retouchResolution?.cancel()
        retouchRefresh?.cancel()
        histogramTask?.cancel()
        hueHistogramTask?.cancel()
        viewportSettling?.cancel()
        versionPartsResolution?.cancel()
        undoManager?.removeAllActions(withTarget: self)
        if preparation == nil, let asset, !asset.isVideo {
            let source = source
            Task {
                await final.value
                source.endEditing(asset)
            }
        }
    }

    /// Tells the model the user stays on the photo: the canvas gets its full resolution if the
    /// proxy doesn't serve. Until then it only ever gets the proxy, since a full decode keeps the
    /// GPU busy for a few hundred milliseconds, which stepping through photos must not queue up
    /// behind. The session calls it.
    public func settle() {
        guard !isSettled, !isClosed else { return }
        isSettled = true
        refreshPreviewLevel()
        holdProxyPixels()
        if let pending = pendingHistogramImage {
            scheduleHistogram(of: pending)
        }
    }

    /// Decodes the proxy into pixels of the model's own, unless the session already did when it
    /// read the photo ahead: the canvas goes back to the proxy each time the zoom moves, and must
    /// find it at once, which Core Image's cache doesn't promise once a full decode has filled it.
    private func holdProxyPixels() {
        guard let renderer, let sourceImage, !sourceImage.holdsProxyPixels, let proxy = sourceImage.proxy else { return }
        Task { [weak self] in
            guard let pixels = await renderer.rasterized(proxy), let self, !isClosed, let current = self.sourceImage, !current.holdsProxyPixels else { return }
            self.sourceImage = current.withProxy(pixels)
            if showsProxy {
                renderPreview()
            }
        }
    }

    /// How much the canvas may enlarge the proxy before the photo's own pixels are asked for: a
    /// window a little wider than the proxy is not worth a pipeline four times as heavy.
    static let proxyStretch: CGFloat = 1.1

    /// How long the zoom and the view must have stopped changing before the photo's own pixels are
    /// asked for.
    @ObservationIgnored var viewportSettleDelay: Duration = .milliseconds(250)
    /// True while the zoom or the size of the view is changing.
    @ObservationIgnored private var isViewportMoving = false
    @ObservationIgnored private var viewportSettling: Task<Void, Never>?

    /// Whether the proxy, rather than the photo at full resolution, is what the canvas should get
    /// for `recipe`: until the user stays on the photo, then unless the recipe asks for something
    /// worked out on the photo's own pixels (retouches, and noise reduction, which belongs to the
    /// decoding), for as long as the proxy holds enough pixels for the zoom, and while the zoom moves.
    private func proxyServes(_ recipe: EditRecipe, of sourceImage: SourceImage) -> Bool {
        guard let scale = sourceImage.proxyScale else { return false }
        guard isSettled else { return true }
        guard recipe.retouches.isEmpty, sourceImage.amounts(of: recipe.sourceDenoise) == sourceImage.defaultDenoise else { return false }
        guard let asked = renderer?.displayScale else { return true }
        if isViewportMoving {
            // Never the full resolution in the middle of a zoom, which would stop to decode it; and
            // below actual size the proxy even when the photo's pixels are there: the screen shows
            // more of them than it has itself, and the pipeline would run on them all. From actual
            // size up they are no more than the screen's, and the proxy would show blurred.
            return showsProxy || asked < 1
        }
        return asked <= scale * Self.proxyStretch
    }

    /// Renders again if what the canvas should get, proxy or full resolution, is no longer what it has.
    private func refreshPreviewLevel() {
        guard !isClosed, let sourceImage, proxyServes(previewRecipe, of: sourceImage) != showsProxy else { return }
        renderPreview()
    }

    /// The zoom or the size of the view changed. Every step of a zoom would otherwise run the whole
    /// pipeline on the photo's own pixels (and the first one decode them): while it moves below
    /// actual size, the canvas draws the proxy, enlarged if need be, and the full resolution
    /// comes once it stops.
    private func viewportChanged() {
        guard !isClosed, isSettled, sourceImage?.proxy != nil else { return }
        isViewportMoving = true
        refreshPreviewLevel()
        viewportSettling?.cancel()
        viewportSettling = Task { [weak self, viewportSettleDelay] in
            try? await Task.sleep(for: viewportSettleDelay)
            guard !Task.isCancelled, let self else { return }
            isViewportMoving = false
            refreshPreviewLevel()
        }
    }

    // MARK: - Recipe and history

    /// Records the current recipe as one undoable step, if it changed since the last checkpoint,
    /// named in the Edit menu after what changed (`EditActionName`).
    public func commitChange() {
        guard recipe != checkpoint else { return }
        commitChange(named: EditActionName.describing(from: checkpoint, to: recipe), values: EditActionName.amountChange(from: checkpoint, to: recipe))
    }

    /// Same, under the name the Edit menu shows after Undo and Redo.
    public func commitChange(named actionName: String) {
        commitChange(named: actionName, values: nil)
    }

    private func commitChange(named actionName: String, values: EditHistoryEntry.ValueChange?) {
        guard recipe != checkpoint else { return }
        undoStack.append(checkpoint)
        history.append(EditHistoryEntry(name: actionName, values: values, recipe: recipe))
        redoStack.removeAll()
        undoneHistory.removeAll()
        checkpoint = recipe
        registerUndo(named: actionName)
        scheduleSave()
    }

    /// Takes every edit away, crop and retouches included, as one undo step: the photo as it was
    /// shot. Saved, it removes the recipe.
    public func revertToOriginal() {
        selectedLayerID = nil
        recipe = .identity
        commitChange(named: EditActionName.revertToOriginal)
    }

    /// Takes away what the Adjustments tab set, on every layer, the masked layers with them; the
    /// crop and the retouches stay.
    public func resetAdjustments() {
        selectedLayerID = nil
        recipe = recipe.withoutAdjustments
        commitChange(named: EditActionName.resetAdjustments)
    }

    /// Brings one card of the layer being edited back to how a photo starts.
    public func reset(_ part: AdjustmentPart) {
        adjustments.reset(part)
        commitChange(named: EditActionName.reset(part))
    }

    /// Steps back one committed change. When the window has an undo manager, the Edit menu calls
    /// this through it; the inspector's button goes through the manager too so both stay in sync.
    public func undo() {
        guard let previous = undoStack.popLast() else { return }
        let entry = history.popLast()
        let name = entry?.name ?? EditActionName.several
        redoStack.append(recipe)
        if let entry {
            undoneHistory.append(entry)
        }
        recipe = previous
        checkpoint = previous
        // Registered while undoing, the manager files this as the matching redo.
        registerUndo(named: name, isRedo: true)
        scheduleSave()
    }

    public func redo() {
        guard let next = redoStack.popLast() else { return }
        // Back as it was, its date included: the step was made then, not now.
        let entry = undoneHistory.popLast() ?? EditHistoryEntry(name: EditActionName.several, recipe: next)
        let name = entry.name
        undoStack.append(recipe)
        history.append(entry)
        recipe = next
        checkpoint = next
        registerUndo(named: name)
        scheduleSave()
    }

    // MARK: - History

    /// The photo as the editor found it: the last of the steps kept, and where this session's start.
    public var openingEntry: EditHistoryEntry? {
        keptHistory.last
    }

    /// The step the photo is at: the last one made, or the photo as it was opened.
    public var currentHistoryEntry: EditHistoryEntry? {
        history.last ?? openingEntry
    }

    /// What the History tab lists, oldest first: the steps kept and this session's, those that
    /// moved the same setting in a row as one.
    public var historyLog: [EditHistoryEntry] {
        EditHistoryLog.merged(keptHistory + history)
    }

    private func historyEntry(_ id: EditHistoryEntry.ID) -> EditHistoryEntry? {
        history.first { $0.id == id } ?? keptHistory.first { $0.id == id }
    }

    /// Reads what was kept of the photo's history, without holding the opening for it: the steps
    /// of earlier sessions join the list when they arrive.
    private func loadHistory(openedAt opened: EditRecipe) {
        guard let historyStore else {
            keptHistory = EditHistoryLog.starting([], at: opened)
            return
        }
        let assetID = assetID
        historyLoading = Task { [weak self] in
            let kept = await historyStore.entries(for: assetID)
            self?.keptHistory = EditHistoryLog.starting(kept, at: opened)
        }
    }

    /// Writes the history as it stands. Called once an edit is saved: what is kept follows what
    /// the photo holds, steps undone since the last save included.
    private func saveHistory() async {
        guard let historyStore else { return }
        await historyLoading?.value
        await historyStore.write(keptHistory + history, for: assetID)
    }

    // MARK: - Versions: steps of the history and snapshots

    private func content(of version: EditVersion) -> (name: String, recipe: EditRecipe)? {
        switch version {
        case let .step(id): historyEntry(id).map { ($0.name, $0.recipe) }
        case let .snapshot(id): snapshots.snapshots.first { $0.id == id }.map { ($0.name, $0.recipe) }
        }
    }

    /// Brings the photo back to a version, as a new step: the ones made since stay in the history,
    /// and undo takes the photo back to where it was.
    public func revert(to version: EditVersion) {
        guard let (name, target) = content(of: version) else { return }
        // A change no gesture committed yet is a step of its own, not part of the way back.
        commitChange()
        recipe = target
        commitChange(named: EditActionName.revert(to: name))
    }

    /// Shows a version on the canvas without going back to it; nil shows the edit again.
    public func preview(_ version: EditVersion?) {
        let shown = version.flatMap(content)?.recipe
        // The step the photo is at is the edit itself.
        let preview = shown == recipe ? nil : shown
        guard preview != versionPreview else { return }
        versionPreview = preview
        renderPreview()
        resolveVersionParts()
    }

    /// Keeps a version, the edit in place by default, as a snapshot, and returns its identifier for
    /// the user to name it; nil when the photo's snapshots couldn't be read.
    @discardableResult
    public func createSnapshot(of version: EditVersion? = nil) -> EditSnapshot.ID? {
        guard snapshots.isReady else { return nil }
        commitChange()
        guard let kept = version.map({ content(of: $0)?.recipe }) ?? recipe else { return nil }
        let snapshot = EditSnapshot(name: EditSnapshot.nextName(after: snapshots.snapshots), recipe: kept)
        snapshots.perform(.add(snapshot), named: "New Snapshot", undoManager: undoManager)
        return snapshot.id
    }

    /// Names a snapshot; an empty name leaves the one it has.
    public func renameSnapshot(_ id: EditSnapshot.ID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        snapshots.perform(.rename(id, name), named: "Rename Snapshot", undoManager: undoManager)
    }

    public func deleteSnapshot(_ id: EditSnapshot.ID) {
        // The pointer is on it, and won't say it left a row that is gone.
        preview(nil)
        snapshots.perform(.remove(id), named: "Delete Snapshot", undoManager: undoManager)
    }

    /// Makes a copy of the photo in the library with a version as its edit. This photo stays as it is.
    public func duplicatePhoto(from version: EditVersion) async {
        guard !isDuplicating, let asset, let edit = content(of: version)?.recipe else { return }
        isDuplicating = true
        defer { isDuplicating = false }
        do {
            // The copy takes the photo's snapshots along: the last one made must be written.
            await snapshots.waitUntilIdle()
            let rendered = edit.isIdentity ? Data() : try await renderJPEG(of: edit)
            try await source.duplicate(asset, with: EditingOutput(recipeData: edit.jsonData(), renderedJPEG: rendered, isReset: edit.isIdentity),
                                       undoManager: undoManager)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Computes, in the background, the model masks and the retouch fills of the version shown, then
    /// renders it again: until then it shows with those of the edit in place, for what they share.
    private func resolveVersionParts() {
        versionPartsResolution?.cancel()
        guard let shown = versionPreview, let sourceImage, !versionParts.contains(where: { $0.recipe == shown }) else { return }
        let components = shown.layers.filter(\.isEnabled).flatMap { $0.mask?.components ?? [] }.filter(\.kind.needsModel)
        guard !components.isEmpty || !shown.retouches.isEmpty else { return }

        // What was computed for the edit in place serves for the same masks in the same frame, and
        // for the retouches both start with, filled on the same decoding of the photo.
        let current = recipe.layers.flatMap { $0.mask?.components ?? [] }
        let hasSameFrame = Self.maskFrame(of: shown.geometry) == Self.maskFrame(of: recipe.geometry)
        var masks = !hasSameFrame ? [:] : maskImages.filter { id, _ in
            components.first { $0.id == id }?.kind == current.first { $0.id == id }?.kind
        }
        let sharedCount = shown.sourceDenoise == retouchDenoise ? zip(shown.retouches, filledRetouches).prefix { $0 == $1 }.count : 0
        let sharedIDs = Set(shown.retouches.prefix(sharedCount).map(\.id))
        let sharedFills = retouchFills.filter { sharedIDs.contains($0.key) }

        let retouches = shown.retouches
        let image = sourceImage.image(denoise: shown.sourceDenoise)
        let reference = GeometryRenderer.straighten(sourceImage.proxy ?? sourceImage.image, with: shown.geometry ?? Geometry())
        let resolveMask = resolveMask
        versionPartsResolution = Task { [weak self] in
            let fills = retouches.isEmpty ? [:] : await Task.detached(priority: .userInitiated) {
                RetouchRenderer.resolveAll(retouches, image: image, existing: sharedFills)
            }.value
            for component in components where masks[component.id] == nil {
                guard !Task.isCancelled else { return }
                // A mask that can't be made is told when the version becomes the edit, not in passing.
                if let mask = try? await resolveMask(component.kind, reference) {
                    masks[component.id] = mask
                }
            }
            guard !Task.isCancelled, let self else { return }
            versionParts = (versionParts + [VersionParts(recipe: shown, masks: masks, fills: fills)]).suffix(Self.keptVersionParts)
            if versionPreview == shown {
                renderPreview()
            }
        }
    }

    /// What a model mask depends on besides the photo: the frame it was looked at in.
    private static func maskFrame(of geometry: Geometry?) -> Geometry {
        geometry?.withoutCrop ?? Geometry()
    }

    private func registerUndo(named actionName: String, isRedo: Bool = false) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { model in
            if isRedo {
                model.redo()
            } else {
                model.undo()
            }
        }
        undoManager.setActionName(actionName)
    }

    /// The original decoded with the recipe's noise reduction. The same image is handed out for as
    /// long as the amounts stay the same, so Core Image keeps it decoded while other sliders move;
    /// while they change, each position is a new image, which takes the place of the one before.
    private func denoisedImage(of sourceImage: SourceImage, for recipe: EditRecipe) -> CIImage {
        guard let denoise = recipe.sourceDenoise else { return sourceImage.image }
        if let denoised, denoised.denoise == denoise {
            return denoised.image
        }
        let image = sourceImage.image(denoise: denoise)
        denoised = (denoise, image)
        return image
    }

    private func renderPreview() {
        guard !isClosed, let sourceImage else { return }
        let recipe = previewRecipe
        // The proxy is shown as decoded by default: a recipe's noise reduction comes with the full
        // resolution. The pipeline is told its scale and gives what the photo would, reduced.
        let usesProxy = proxyServes(recipe, of: sourceImage)
        let scale = usesProxy ? sourceImage.proxyScale ?? 1 : 1
        let original = usesProxy ? sourceImage.proxy ?? sourceImage.image : sourceImage.image
        let source = usesProxy ? original : denoisedImage(of: sourceImage, for: recipe)
        // A source decoded with noise reduction changes at every position of its sliders: only the
        // decoded original and its proxy may have their retouched copy cached.
        let sourceIsStable = source === sourceImage.image || source === sourceImage.proxy
        // A version has masks and fills of its own.
        let parts = versionPreview.flatMap { version in versionParts.first { $0.recipe == version } }
        let masks = parts?.masks ?? maskImages, fills = parts?.fills ?? retouchFills
        let shown: CIImage = if isShowingOriginal {
            original
        } else if isCropping {
            // The crop tool frames the straightened image: show it whole, the frame does the cropping.
            RenderPipeline.apply(recipe, to: source, geometry: recipe.geometry?.withoutCrop, masks: masks, fills: fills, luts: luts, scale: scale,
                                 imageIsStable: sourceIsStable)
        } else {
            RenderPipeline.apply(recipe, to: source, geometry: recipe.geometry, masks: masks, fills: fills, luts: luts, scale: scale,
                                 imageIsStable: sourceIsStable)
        }
        if usesProxy != showsProxy {
            showsProxy = usesProxy
            logger.notice("Preview of \(self.assetID, privacy: .public) on \(usesProxy ? "the proxy" : "the full resolution", privacy: .public)")
        }
        renderer?.imageScale = scale
        let marked = ClippingOverlay.apply(clippingHighlight.zones, to: shown)
        // The mask tint and the thumbnails are about the masks being edited, not those of a version.
        let isVersion = versionPreview != nil
        renderer?.image = !isVersion && (showsMaskOverlay || maskPreview != nil) ? withMaskOverlay(marked, of: recipe, source: source) : marked
        if !isVersion {
            scheduleMaskThumbnails(of: recipe, sourceImage: sourceImage)
        }
        scheduleHistogram(of: shown)
        scheduleHueHistogram(of: recipe, source: source)
    }

    /// Computes, in the background, the model-based masks the recipe needs and doesn't have yet, then
    /// re-renders. Straightening, turning or correcting the perspective invalidates them: they were
    /// worked out on the straightened photo (drawn masks, described on the original, need nothing).
    private func resolveModelMasksIfNeeded() {
        guard let sourceImage else { return }
        let geometry = recipe.geometry ?? Geometry()
        let frame = (geometry.angle, geometry.quarterTurns, geometry.isFlippedHorizontally, geometry.verticalPerspective, geometry.horizontalPerspective)
        if let previous = maskReferenceGeometry, previous != frame {
            maskImages.removeAll()
            // A resolution in flight looks at the image in the old frame: its masks would land as
            // current, and nothing would compute them again.
            maskResolution?.cancel()
            maskResolution = nil
            pendingMaskCount = 0
        }
        maskReferenceGeometry = frame
        let missing = recipe.layers.flatMap { $0.mask?.components ?? [] }.filter { $0.kind.needsModel && maskImages[$0.id] == nil }
        guard !missing.isEmpty, maskResolution == nil else { return }
        // On the proxy when there is one: the models look at a much smaller copy anyway, and the
        // full resolution would be decoded for that alone.
        let reference = GeometryRenderer.straighten(sourceImage.proxy ?? sourceImage.image, with: geometry)
        let resolveMask = resolveMask
        pendingMaskCount = missing.count
        maskResolution = Task { [weak self] in
            for component in missing {
                do {
                    let image = try await resolveMask(component.kind, reference)
                    // Cancelled: the frame changed, and a newer resolution owns the masks.
                    guard !Task.isCancelled else { return }
                    if let image {
                        self?.maskImages[component.id] = image
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    self?.errorMessage = error.localizedDescription
                }
                self?.pendingMaskCount -= 1
            }
            guard let self, !Task.isCancelled else { return }
            maskResolution = nil
            renderPreview()
            // Components added meanwhile.
            resolveModelMasksIfNeeded()
        }
    }

    /// Red tint where the selected layer's mask selects, over the rendered image.
    /// The mask the canvas tints: what the pointer is on in the list of masks (a component alone
    /// shows what it selects by itself, whatever it then does to the mask), else the selected mask.
    private func shownMask(of recipe: EditRecipe) -> Mask? {
        // A line deleted under the pointer never says the pointer left: its mask is gone, not shown.
        if let maskPreview, let mask = recipe.layers.dropFirst().first(where: { $0.id == maskPreview.layerID })?.mask {
            guard let componentID = maskPreview.componentID else { return mask }
            if let component = mask.components.first(where: { $0.id == componentID }) {
                return Mask(components: [MaskComponent(id: component.id, kind: component.kind)])
            }
        }
        return showsMaskOverlay ? selectedLayerIndex.flatMap { recipe.layers[$0].mask } : nil
    }

    private func withMaskOverlay(_ image: CIImage, of recipe: EditRecipe, source: CIImage) -> CIImage {
        guard let mask = shownMask(of: recipe) else { return image }
        let geometry = isCropping ? recipe.geometry?.withoutCrop : recipe.geometry
        let reference = geometry.map { GeometryRenderer.straighten(source, with: $0) } ?? source
        guard var maskImage = MaskRenderer.render(mask, reference: reference, original: source.extent, geometry: geometry, resolved: maskImages) else { return image }
        if let geometry {
            maskImage = GeometryRenderer.crop(maskImage, with: geometry)
        }
        return MaskTint.apply(maskImage, to: image)
    }

    /// Shows `histogram` until the photo settles, in place of computing it as the photo opens: the
    /// histogram the grid's Info panel showed for the same photo and edit (computed on its
    /// thumbnail), handed over so that the opening, which decodes and renders the photo, isn't
    /// joined by a render of the whole edit for nothing. The edit's own replaces it once the photo
    /// settles, or at the first change before that. Call before `open()`.
    public func seedHistogram(_ histogram: Histogram) {
        self.histogram = histogram
        hasHistogramSeed = true
    }

    /// Shows in the Info tab, until the photo's own are read, what whoever opens the photo already
    /// knows of it: the grid's Info panel has its file name, its header and its keywords on screen,
    /// and the tab opened empty, then filled. Nil leaves what there is. Call before `open()`.
    public func seedInfo(fileName: String?, metadata: ImageMetadata?, keywords: [String]?) {
        if let fileName {
            self.fileName = fileName
        }
        if let metadata {
            header = metadata
        }
        if let keywords {
            self.keywords = keywords
            keywordsAreKnown = true
        }
    }

    /// Recomputes the histogram once the sliders settle: one computation per burst of changes.
    private func scheduleHistogram(of image: CIImage) {
        // The seed stands for the opened edit until the photo settles; a change ends it.
        if hasHistogramSeed, !isSettled, recipe == savedRecipe, !isShowingOriginal {
            pendingHistogramImage = image
            return
        }
        hasHistogramSeed = false
        pendingHistogramImage = nil
        histogramTask?.cancel()
        histogramTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            let computed = await Task.detached(priority: .utility) { HistogramComputer.compute(image) }.value
            guard !Task.isCancelled, let self else { return }
            histogram = computed
        }
    }

    /// Recomputes the hue histogram when what enters the color mixer changed, once the sliders
    /// settle. The proxy and the full resolution hold the same hues: either will do.
    private func scheduleHueHistogram(of recipe: EditRecipe, source: CIImage) {
        let upstream = RenderPipeline.colorMixerUpstream(of: recipe, layerIndex: selectedLayerIndex ?? 0)
        let key = HueHistogramSource(recipe: upstream, maskIDs: Set(maskImages.keys), fillIDs: Set(retouchFills.keys))
        guard key != hueHistogramSource else { return }
        hueHistogramSource = key
        let image = RenderPipeline.apply(upstream, to: source, geometry: upstream.geometry, masks: maskImages, fills: retouchFills)
        hueHistogramTask?.cancel()
        hueHistogramTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            let computed = await Task.detached(priority: .utility) { HueHistogramComputer.compute(image) }.value
            guard !Task.isCancelled else { return }
            self?.hueHistogram = computed
        }
    }

    // MARK: - Output

    /// Full-size JPEG of an edit (the current one by default), rendered off the main actor.
    public func renderJPEG(of edit: EditRecipe? = nil) async throws -> Data {
        guard let sourceImage else { throw LibrarySourceError.assetUnavailable }
        let edit = edit ?? recipe
        // The masks and fills at hand belong to the recipe on screen; another one has its own computed.
        let (masks, fills) = edit == recipe ? (maskImages, currentFills) : ([:], [:])
        return try await Task.detached(priority: .userInitiated) {
            try await ImageExporter.jpegData(for: EditRenderer.render(source: sourceImage, recipe: edit, masks: masks, fills: fills))
        }.value
    }

    /// Saves the last committed change once `autosaveDelay` has passed without another.
    private func scheduleSave() {
        scheduledSave?.cancel()
        guard isOpen, !isClosed else { return }
        let delay = autosaveDelay
        scheduledSave = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.saveChanges()
        }
    }

    /// Stores the last committed recipe through the source (sidecar or Photos), now, unless it is
    /// stored already; a neutral recipe reverts the photo. Waits for a save in flight first, so
    /// returning means every committed change is written (or failed, which the status says; the
    /// next change tries again). Safe to call any number of times, also once the model is closed.
    public func saveChanges() async {
        scheduledSave?.cancel()
        scheduledSave = nil
        while let running = runningSave {
            await running.value
        }
        guard let asset, sourceImage != nil, checkpoint != savedRecipe else { return }
        let edit = checkpoint
        // Cleared by the task itself, before anyone waiting on it resumes.
        let task = Task {
            await write(edit, for: asset)
            runningSave = nil
        }
        runningSave = task
        await task.value
    }

    private func write(_ edit: EditRecipe, for asset: LibraryAsset) async {
        isSaving = true
        defer { isSaving = false }
        let start = ContinuousClock.now
        do {
            let output = try await EditingOutput(recipeData: edit.jsonData(), renderedJPEG: renderJPEG(of: edit), isReset: edit.isIdentity)
            try await source.saveEdit(output, for: asset)
            savedRecipe = edit
            await saveHistory()
            logger.notice("Saved edit of \(self.assetID, privacy: .public) in \((ContinuousClock.now - start).formatted(.units(allowed: [.milliseconds])), privacy: .public)")
        } catch {
            errorMessage = error.localizedDescription
            logger.error("Couldn't save edit of \(self.assetID, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The open photo with its current edit, saved or not, for the export window.
    public func exportItem() -> ExportItem? {
        guard let sourceImage else { return nil }
        let input = ExportInput(source: sourceImage, recipe: recipe, masks: maskImages, fills: currentFills, metadataURL: imageURL)
        let name = baseName
        let headerTask = headerTask
        let source = source
        let asset = asset
        return ExportItem(id: assetID, name: { name }, load: {
            // A capture date or a location corrected in the library replaces the original's in the exported file.
            var input = input
            let header = await headerTask?.value
            input.captureDate = ExportItem.captureDateToWrite(library: asset.flatMap { source.captureDate(for: $0) }, file: header?.captureDate)
            input.location = asset.flatMap { LocationCorrection.between(file: header?.location, location: source.location(for: $0)) }
            return input
        })
    }

    // MARK: - Decisions

    // The decisions are the library's, not the edit's: they go through `MetadataEditing`, as in the
    // grid, whose undos are registered on the source and outlive this model, closed when the editor
    // moves to another photo.

    public func setFavorite(_ isFavorite: Bool) async {
        guard let asset else { return }
        await decide(.favorite(isFavorite), about: asset)
    }

    public func setRating(_ rating: Int) async {
        guard let asset else { return }
        await decide(.rating(rating), about: asset)
    }

    public func setFlag(_ flag: ItemFlag) async {
        guard let asset else { return }
        await decide(.flag(flag), about: asset)
    }

    public func setKeywords(_ keywords: [String]) async {
        guard let asset, self.keywords != keywords else { return }
        let previous = self.keywords
        // The bar answers at once; an undo or a redo tells the model too (`applied`).
        self.keywords = keywords
        keywordsWereEdited = true
        if await !decide(.keywords(keywords), about: asset) {
            self.keywords = previous
        }
    }

    /// The user has read the message.
    public func dismissError() {
        errorMessage = nil
    }

    /// Writes a decision about the open photo as an undoable step. Returns false when it couldn't be
    /// written.
    @discardableResult
    private func decide(_ decision: LibraryDecision, about asset: LibraryAsset) async -> Bool {
        do {
            try await MetadataEditing.apply([(asset, decision)], in: source, undoManager: undoManager) { [weak self] applied in
                self?.keywordsApplied(applied)
            }
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Keeps the keywords shown in step with an undo or a redo of the library's decisions.
    private func keywordsApplied(_ decisions: [(LibraryAsset, LibraryDecision)]) {
        for (asset, decision) in decisions where asset.id == assetID {
            if case let .keywords(keywords) = decision {
                self.keywords = keywords
            }
        }
    }
}
