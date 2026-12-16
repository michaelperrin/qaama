import EditModel
import SwiftUI

/// One line of the list of masks: the whole photo, a mask, or one of the components a mask is
/// made of (`isNested`). The line selects on a click anywhere but on its trailing controls, and
/// the selected one is filled in gray: the accent is kept for what informs.
struct MaskListRow<Trailing: View>: View {
    let symbol: String
    /// Drawn on the icon's corner: how a component combines with those above it.
    var badge: String?
    let title: String
    let isSelected: Bool
    /// A mask that is switched off, as the title of a card that is off.
    var isDimmed = false
    var isNested = false
    let select: () -> Void
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 6) {
            Button(action: select) {
                HStack(spacing: 8) {
                    MaskIcon(symbol: symbol, badge: badge, size: isNested ? 18 : 22)
                    Text(verbatim: title)
                        .font(isNested ? .callout : .body)
                        .foregroundStyle(isDimmed ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            trailing
        }
        .padding(.leading, isNested ? 28 : 6)
        .padding(.trailing, 6)
        .frame(minHeight: isNested ? 24 : 28)
        .background(isSelected ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
    }
}

/// The symbol of a kind of mask on a small tile, as the icon of a line of the list.
private struct MaskIcon: View {
    let symbol: String
    let badge: String?
    let size: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: size / 4)
            .fill(.quaternary)
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: size / 2))
                    .foregroundStyle(.secondary)
            }
            .overlay(alignment: .bottomTrailing) {
                if let badge {
                    Image(systemName: badge)
                        .font(.system(size: 9))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .gray)
                        .offset(x: 3, y: 3)
                }
            }
            .accessibilityHidden(true)
    }
}

extension MaskKind {
    /// The SF Symbol that stands for this kind in the list of masks.
    var symbolName: String {
        switch self {
        case .subject: "person.and.background.dotted"
        case .background: "person.and.background.striped.horizontal"
        case .people: "person.2"
        case .sky: "cloud.sun"
        case .scene: "mountain.2"
        case .luminosity: "sun.max"
        case .color: "swatchpalette"
        case .linearGradient: "square.tophalf.filled"
        case .radialGradient: "smallcircle.filled.circle"
        case .brush: "paintbrush.pointed"
        }
    }
}

extension MaskComponent.Operation {
    /// The badge of a component that takes away from the ones above it; none for one that adds.
    var badgeSymbolName: String? {
        switch self {
        case .add: nil
        case .subtract: "minus.circle.fill"
        case .intersect: "multiply.circle.fill"
        }
    }
}
