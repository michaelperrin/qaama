import RenderEngine
import SwiftUI

/// Three translucent channel histograms drawn as bars with Canvas; cheap enough to redraw on every change.
///
/// Where `clippingHighlight` is given, the editor, a triangle shows in a top corner when the photo
/// holds pure blacks (left) or pure whites (right): pointing at one tints those pixels on the
/// canvas and a click keeps them tinted while the photo is edited; the triangle of a zone kept
/// tinted stays, framed, when nothing is clipped any more, to switch it off. Without it (the
/// grid's inspector, where there is no canvas to tint) the histogram shows no triangle.
struct HistogramView: View {
    let histogram: Histogram?
    var clippingHighlight: Binding<ClippingHighlight>?
    /// Width of the clipping indicators at both edges, in points.
    private static let wallWidth: CGFloat = 5
    static let height: CGFloat = 90

    var body: some View {
        Canvas { context, size in
            guard let histogram else { return }
            let channels = [(histogram.red, Color.red), (histogram.green, Color.green), (histogram.blue, Color.blue)]
            for (channel, color) in channels {
                context.fill(path(for: channel, in: size), with: .color(color.opacity(0.45)))
            }
            // Clipped shadows and highlights: the first and last bins, drawn as wide opaque walls so a
            // blown-out channel reads at a glance instead of hiding in a one-pixel column.
            for (channel, color) in channels {
                if let first = channel.first, first > 0 {
                    context.fill(Path(CGRect(x: 0, y: size.height * (1 - CGFloat(first)), width: Self.wallWidth, height: size.height * CGFloat(first))), with: .color(color.opacity(0.9)))
                }
                if let last = channel.last, last > 0 {
                    context.fill(Path(CGRect(x: size.width - Self.wallWidth, y: size.height * (1 - CGFloat(last)), width: Self.wallWidth, height: size.height * CGFloat(last))), with: .color(color.opacity(0.9)))
                }
            }
        }
        .background(.black.opacity(0.85), in: .rect(cornerRadius: 6))
        .frame(height: Self.height)
        .overlay {
            if histogram == nil {
                Text("No histogram").font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityLabel("Histogram")
        .overlay(alignment: .topLeading) { indicator(for: .shadows) }
        .overlay(alignment: .topTrailing) { indicator(for: .highlights) }
        // Leaving the inspector's tab under the pointer ends no hover.
        .onDisappear { clippingHighlight?.wrappedValue.hovered = [] }
    }

    @ViewBuilder private func indicator(for zone: ClippingZones) -> some View {
        if let clippingHighlight {
            let isClipped = histogram?.clipping.contains(zone) == true
            let isPinned = clippingHighlight.wrappedValue.pinned.contains(zone)
            if isClipped || isPinned {
                ClippingIndicator(
                    isShadows: zone == .shadows, isClipped: isClipped, isPinned: isPinned,
                    isHighlighting: clippingHighlight.wrappedValue.zones.contains(zone),
                    onHover: { isOver in
                        if isOver {
                            clippingHighlight.wrappedValue.hovered.insert(zone)
                        } else {
                            clippingHighlight.wrappedValue.hovered.remove(zone)
                        }
                    },
                    onToggle: { clippingHighlight.wrappedValue.pinned.formSymmetricDifference(zone) }
                )
            }
        }
    }

    /// One bar per bin, so a single clipped bin at either edge still shows as a wall.
    private func path(for bins: [Float], in size: CGSize) -> Path {
        var path = Path()
        guard !bins.isEmpty else { return path }
        let step = size.width / CGFloat(bins.count)
        for (index, value) in bins.enumerated() where value > 0 {
            let height = max(1, size.height * CGFloat(value))
            path.addRect(CGRect(x: CGFloat(index) * step, y: size.height - height, width: step, height: height))
        }
        return path
    }
}

/// The triangle of one clipped zone, in a corner of the editor's histogram, as a button: pointing
/// at it shows the zone on the canvas, a click keeps it shown.
private struct ClippingIndicator: View {
    let isShadows: Bool
    /// False when the triangle only stays to switch the zone off: dimmed.
    let isClipped: Bool
    let isPinned: Bool
    /// True while its zone is tinted on the canvas.
    let isHighlighting: Bool
    let onHover: (Bool) -> Void
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) { triangle }
            .buttonStyle(.plain)
            .onHover(perform: onHover)
            .help(help)
            .accessibilityLabel(label)
            .accessibilityAddTraits(isPinned ? .isSelected : [])
    }

    private var triangle: some View {
        Image(systemName: "triangle.fill")
            .font(.system(size: 7))
            .foregroundStyle(.white.opacity(!isClipped ? 0.3 : isHighlighting ? 1 : 0.6))
            .frame(width: 14, height: 12)
            .overlay {
                if isPinned {
                    RoundedRectangle(cornerRadius: 2.5).strokeBorder(.white.opacity(0.8), lineWidth: 1)
                }
            }
            .padding(3)
            .contentShape(.rect)
    }

    private var label: String {
        isShadows ? "Clipped shadows" : "Clipped highlights"
    }

    private var help: String {
        let areas = isShadows ? "pure black areas" : "pure white areas"
        // J is View › Show Clipping, which switches both triangles.
        return isPinned ? "Stop showing \(areas) on the photo (J for both ends)"
            : "Click to keep showing \(areas) on the photo (J for both ends)"
    }
}

#Preview {
    HistogramView(histogram: Histogram(
        red: (0 ..< 256).map { Float(exp(-pow(Double($0 - 100) / 40, 2))) },
        green: (0 ..< 256).map { Float(exp(-pow(Double($0 - 128) / 50, 2))) },
        blue: (0 ..< 256).map { Float(exp(-pow(Double($0 - 160) / 30, 2))) },
        clipping: [.shadows, .highlights]
    ))
    .padding()
    .frame(width: 260)
}
