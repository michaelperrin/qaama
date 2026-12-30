import MetalKit
import OSLog
import RenderEngine
import SwiftUI

/// Hosts the renderer's Metal view in SwiftUI and adds zoom (pinch) and pan (drag) gestures.
///
/// At Fit or below, where there is nothing to pan to, a drag takes the photo out of Qaama instead, as
/// from the grid: `draggedPhoto` makes it when the drag starts.
struct MetalCanvasView: View {
    let renderer: CanvasRenderer
    /// The photo a drag from the canvas carries; nil where the photo can't leave (nothing open).
    let draggedPhoto: (() -> OutgoingPhoto)?

    private static let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "MetalCanvasView")

    /// The pan when the drag under way began; nil between drags. Read from the renderer at that
    /// moment rather than remembered, because the session resets the viewport when the photo changes.
    @State private var panAtGestureStart: CGPoint?

    var body: some View {
        MetalViewRepresentable(renderer: renderer)
            // Inside an overlay, so that the Metal view keeps its identity whatever the zoom.
            .overlay { photoDragSurface }
            .canvasPinchZoom(renderer)
            // Off while the photo fits: the surface's drag takes the photo instead.
            .simultaneousGesture(drag, including: dragsPhoto ? .subviews : .all)
            .onTapGesture(count: 2) { resetViewport() }
            .help(dragsPhoto ? "Pinch to zoom, drag the photo out of Qaama" : "Pinch to zoom, drag or scroll with two fingers to pan, double-click to fit")
    }

    /// True while the whole photo is in view and can be dragged out.
    private var dragsPhoto: Bool {
        draggedPhoto != nil && renderer.zoom <= 1
    }

    /// A clear surface over the photo alone, not the black around it, which a drag from takes the photo.
    /// Always there and only hit-tested while the photo fits: a surface removed when the zoom moved
    /// past Fit still started drags out of Qaama.
    private var photoDragSurface: some View {
        GeometryReader { proxy in
            let rect = renderer.imageRect(inViewOfSize: proxy.size) ?? .zero
            Color.clear
                .contentShape(Rectangle())
                .frame(width: rect.width, height: rect.height)
                .draggable(photoForDrag()) { CanvasDragPreview(renderer: renderer) }
                .position(x: rect.midX, y: rect.midY)
        }
        .allowsHitTesting(dragsPhoto)
    }

    private func photoForDrag() -> OutgoingPhoto {
        Self.logger.notice("Drag from the canvas at zoom \(renderer.zoom, privacy: .public), photo dragged: \(dragsPhoto, privacy: .public)")
        // Without a photo the surface takes no hit, so this placeholder never leaves.
        return draggedPhoto?() ?? OutgoingPhoto(id: "", fileName: nil, file: nil, thumbnail: PhotoThumbnail { nil })
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                let start = panAtGestureStart ?? renderer.panOffset
                panAtGestureStart = start
                renderer.panOffset = CGPoint(x: start.x + value.translation.width, y: start.y + value.translation.height)
            }
            .onEnded { _ in panAtGestureStart = nil }
    }

    private func resetViewport() {
        renderer.zoom = 1
        renderer.panOffset = .zero
    }
}

/// Pinch to zoom the canvas, for the canvas itself and for the overlays that cover it.
private struct CanvasPinchZoom: ViewModifier {
    let renderer: CanvasRenderer
    /// The zoom when the pinch under way began; nil between pinches. Read from the renderer at that
    /// moment rather than remembered, because the session resets the viewport when the photo changes.
    @State private var zoomAtGestureStart: CGFloat?

    func body(content: Content) -> some View {
        content.simultaneousGesture(
            MagnifyGesture()
                .onChanged { value in
                    let start = zoomAtGestureStart ?? renderer.zoom
                    zoomAtGestureStart = start
                    renderer.setZoom(start * value.magnification)
                }
                .onEnded { _ in zoomAtGestureStart = nil }
        )
    }
}

extension View {
    func canvasPinchZoom(_ renderer: CanvasRenderer) -> some View {
        modifier(CanvasPinchZoom(renderer: renderer))
    }

    /// Two-finger scroll to pan the zoomed photo, for the overlays that cover the canvas: they take
    /// the scroll events before the view of the canvas that pans with them.
    func canvasScrollPan(_ renderer: CanvasRenderer) -> some View {
        #if canImport(AppKit)
        overlay { ScrollPanRepresentable(renderer: renderer) }
        #else
        self
        #endif
    }
}

#if canImport(AppKit)
private struct MetalViewRepresentable: NSViewRepresentable {
    let renderer: CanvasRenderer

    func makeNSView(context _: Context) -> CanvasScrollView {
        CanvasScrollView(renderer: renderer)
    }

    func updateNSView(_: CanvasScrollView, context _: Context) {}
}

/// Holds the Metal view and pans the zoomed photo with a two-finger scroll on the trackpad (or a
/// mouse's wheel), which SwiftUI offers no gesture for: the Metal view doesn't take scroll events,
/// so they come up the responder chain to this view.
final class CanvasScrollView: NSView {
    private let renderer: CanvasRenderer

    init(renderer: CanvasRenderer) {
        self.renderer = renderer
        super.init(frame: .zero)
        let metalView = renderer.makeView()
        metalView.autoresizingMask = [.width, .height]
        metalView.frame = bounds
        addSubview(metalView)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func scrollWheel(with event: NSEvent) {
        if !renderer.pan(scrolling: event) {
            super.scrollWheel(with: event)
        }
    }
}

private struct ScrollPanRepresentable: NSViewRepresentable {
    let renderer: CanvasRenderer

    func makeNSView(context _: Context) -> ScrollPanView {
        ScrollPanView(renderer: renderer)
    }

    func updateNSView(_ view: ScrollPanView, context _: Context) {
        view.renderer = renderer
    }
}

/// Lies over an overlay of the canvas and takes nothing but scroll events: for any other event it
/// isn't there, so the overlay's own gestures, hover and pointer work as without it. Behind the
/// overlay it would get nothing, SwiftUI answering the hit test for the whole overlay itself.
private final class ScrollPanView: NSView {
    var renderer: CanvasRenderer

    init(renderer: CanvasRenderer) {
        self.renderer = renderer
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        NSApp.currentEvent?.type == .scrollWheel ? super.hitTest(point) : nil
    }

    override func scrollWheel(with event: NSEvent) {
        if !renderer.pan(scrolling: event) {
            super.scrollWheel(with: event)
        }
    }
}

private extension CanvasRenderer {
    /// Points per line of a mouse's wheel, which counts in lines rather than points.
    private static let pointsPerLine: CGFloat = 10

    /// Pans the zoomed photo with a scroll; false at Fit or below, where there is nothing to pan to.
    func pan(scrolling event: NSEvent) -> Bool {
        guard zoom > 1 else { return false }
        // The deltas already follow the user's scrolling direction: the photo moves with the fingers.
        let factor = event.hasPreciseScrollingDeltas ? 1 : Self.pointsPerLine
        pan(by: CGSize(width: event.scrollingDeltaX * factor, height: event.scrollingDeltaY * factor))
        return true
    }
}
#else
private struct MetalViewRepresentable: UIViewRepresentable {
    let renderer: CanvasRenderer

    func makeUIView(context _: Context) -> MTKView {
        renderer.makeView()
    }

    func updateUIView(_: MTKView, context _: Context) {}
}
#endif

/// The photo as it is on screen, small, under the pointer during a drag out of the canvas. A view
/// of its own, so the snapshot is rendered when the drag shows it: `draggable` builds its preview
/// with the surface, which is evaluated again at every new image of the canvas, and a snapshot
/// there rendered the photo on the main thread at every slider position.
private struct CanvasDragPreview: View {
    let renderer: CanvasRenderer
    @Environment(\.displayScale) private var displayScale

    /// Points of the image's longer side.
    private static let side: CGFloat = 256

    var body: some View {
        if let image = renderer.snapshot(maxPixelSize: Self.side * displayScale) {
            Image(decorative: image, scale: displayScale)
        }
    }
}
