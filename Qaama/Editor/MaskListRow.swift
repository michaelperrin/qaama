import EditModel
import SwiftUI

/// One line of the list of masks: the whole photo, a mask, or one of the components a mask is
/// made of (`isNested`). The line selects on a click anywhere but on its trailing controls, and
/// the selected one is filled in gray: the accent is kept for what informs.
struct MaskListRow<Trailing: View>: View {
    let symbol: String
    /// The mask drawn small, which takes the symbol's place on the tile once it is made.
    var thumbnail: CGImage?
    /// Drawn on the icon's corner: how a component combines with those above it.
    var badge: String?
    let title: String
    let isSelected: Bool
    /// A mask that is switched off, as the title of a card that is off.
    var isDimmed = false
    var isNested = false
    let select: () -> Void
    /// Set while the line is renamed: the title becomes a field, which gives the name typed, or
    /// nil when the renaming is given up.
    var rename: ((String?) -> Void)?
    /// A double click on the line, which starts renaming it where it can be.
    var onDoubleClick: (() -> Void)?
    /// The pointer came over the line, or left it.
    var onHover: ((Bool) -> Void)?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 6) {
            if let rename {
                MaskIcon(symbol: symbol, thumbnail: thumbnail, badge: badge, size: isNested ? 18 : 26)
                MaskNameField(name: title, finish: rename)
            } else {
                Button(action: select) {
                    HStack(spacing: 8) {
                        MaskIcon(symbol: symbol, thumbnail: thumbnail, badge: badge, size: isNested ? 18 : 26)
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
                // Next to the button, not in its place: the first click still selects at once.
                .simultaneousGesture(TapGesture(count: 2).onEnded { onDoubleClick?() })
            }
            trailing
        }
        .padding(.leading, isNested ? 28 : 6)
        .padding(.trailing, 6)
        .frame(minHeight: isNested ? 24 : 32)
        .background(isSelected ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .onHover { onHover?($0) }
    }
}

/// The name of a mask being renamed in its line, as the Finder renames a file: the field takes the
/// keyboard with the name selected, Return or a click elsewhere keeps what was typed, Escape gives
/// it up.
private struct MaskNameField: View {
    let finish: (String?) -> Void
    @State private var name: String
    /// Escape takes the focus away too, which must not then keep the name.
    @State private var isFinished = false
    @FocusState private var isFocused: Bool

    init(name: String, finish: @escaping (String?) -> Void) {
        _name = State(initialValue: name)
        self.finish = finish
    }

    var body: some View {
        TextField("Name", text: $name)
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .focused($isFocused)
            .onAppear { isFocused = true }
            .onSubmit { end(with: name) }
            .onExitCommand { end(with: nil) }
            .onChange(of: isFocused) { _, focused in
                if !focused {
                    end(with: name)
                }
            }
    }

    private func end(with name: String?) {
        guard !isFinished else { return }
        isFinished = true
        finish(name)
    }
}

/// The tile at the start of a line of the list: the mask drawn small, or the symbol of its kind
/// (a component, the whole photo, a mask whose thumbnail isn't made yet).
private struct MaskIcon: View {
    let symbol: String
    let thumbnail: CGImage?
    let badge: String?
    let size: CGFloat

    var body: some View {
        let tile = RoundedRectangle(cornerRadius: size / 4)
        tile
            .fill(.quaternary)
            .frame(width: size, height: size)
            .overlay {
                if let thumbnail {
                    // Filled, not fitted: the tile is square, the mask reads from its middle.
                    Image(decorative: thumbnail, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: size, height: size)
                        .clipShape(tile)
                        // A mask that selects nothing is black: the edge still shows the tile.
                        .overlay(tile.strokeBorder(.primary.opacity(0.25), lineWidth: 0.5))
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: size / 2))
                        .foregroundStyle(.secondary)
                }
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
