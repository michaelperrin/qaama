import AppKit
import EditModel
import EditorKit
import RenderEngine
import SwiftUI

/// The neutral gray picker on the canvas: a click on the photo sets the white balance so that the
/// spot under it turns gray (`EditorModel.pickNeutralGray`). The pointer is a pipette, and the
/// square the pick reads is drawn at its tip. Dragging or scrolling with two fingers moves around
/// the zoomed photo and pinching zooms, as without the picker: only a click picks.
struct NeutralGrayOverlay: View {
    let model: EditorModel
    let renderer: CanvasRenderer

    @State private var cursor: CGPoint?
    /// The pan when the drag under way began; nil between drags.
    @State private var panAtDragStart: CGPoint?

    /// Half the side of the square read under the pointer, in points: wide enough to average the
    /// grain at any zoom, small enough to aim at a detail. Zooming in reads fewer pixels of the photo.
    private static let reach: CGFloat = 4

    var body: some View {
        GeometryReader { proxy in
            let imageRect = renderer.imageRect(inViewOfSize: proxy.size) ?? CGRect(origin: .zero, size: proxy.size)
            ZStack {
                Color.clear
                // Only over the photo: there is nothing to read from the black around it.
                if let cursor, imageRect.contains(cursor) {
                    Rectangle()
                        .strokeBorder(.white, lineWidth: 1)
                        .background(Rectangle().strokeBorder(.black.opacity(0.5), lineWidth: 2).padding(-1))
                        .frame(width: Self.reach * 2, height: Self.reach * 2)
                        .position(cursor)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case let .active(location): cursor = location
                case .ended: cursor = nil
                }
            }
            .pointerStyle(PipettePointer.style)
            .onTapGesture { location in pick(at: location, imageRect: imageRect) }
            .simultaneousGesture(pan)
            .canvasPinchZoom(renderer)
            .canvasScrollPan(renderer)
        }
        .clipped()
    }

    private func pick(at location: CGPoint, imageRect: CGRect) {
        guard imageRect.width > 0, imageRect.height > 0 else { return }
        let point = UnitPoint2D(x: (location.x - imageRect.minX) / imageRect.width, y: (location.y - imageRect.minY) / imageRect.height)
        let radius = Self.reach / max(imageRect.width, imageRect.height)
        Task { await model.pickNeutralGray(at: point, radius: radius) }
    }

    private var pan: some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { value in
                cursor = value.location
                let start = panAtDragStart ?? renderer.panOffset
                panAtDragStart = start
                renderer.panOffset = CGPoint(x: start.x + value.translation.width, y: start.y + value.translation.height)
            }
            .onEnded { _ in panAtDragStart = nil }
    }
}

/// The pointer of the neutral gray picker: a pipette whose tip is where the click lands. The system
/// has no such pointer; this one is the SF Symbol in white with a dark edge, so it shows on a light
/// photo as on a dark one.
private enum PipettePointer {
    static let style = PointerStyle.image(Image(nsImage: image), hotSpot: UnitPoint(x: 0.13, y: 0.87))

    private static let size = NSSize(width: 22, height: 22)

    private static let image: NSImage = {
        guard let glyph = symbol(.white), let edge = symbol(.black) else { return NSImage(size: size) }
        // Drawn on demand, so at the resolution of whichever screen the pointer is on.
        return NSImage(size: size, flipped: false) { rect in
            let frame = NSRect(x: (rect.width - glyph.size.width) / 2, y: (rect.height - glyph.size.height) / 2,
                               width: glyph.size.width, height: glyph.size.height)
            // The edge: the glyph in black, a point away all around.
            for angle in stride(from: 0.0, to: 2 * Double.pi, by: Double.pi / 4) {
                edge.draw(in: frame.offsetBy(dx: cos(angle), dy: sin(angle)), from: .zero, operation: .sourceOver, fraction: 0.85)
            }
            glyph.draw(in: frame)
            return true
        }
    }()

    private static func symbol(_ color: NSColor) -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        return NSImage(systemSymbolName: "eyedropper", accessibilityDescription: nil)?.withSymbolConfiguration(configuration)
    }
}
