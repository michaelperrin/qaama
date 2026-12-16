import SwiftUI

/// The app's own checkbox, for what is switched on or off line by line in a list (the masks of a
/// photo): a rounded square of the system's size, filled when on with the colors of the app's
/// switch (`SunriseGradient`) under a dark check mark.
///
/// Why not the system's checkbox: as for the switch (`SunriseSwitchStyle`), its fill is the accent,
/// a neutral gray here, and what applies to the photo is told across the inspector by the app's
/// colors. Why not the switch: a list of lines takes a checkbox on the Mac, and a switch per line
/// weighs more than the names it stands next to.
///
/// What the system's checkbox does by itself is done here: no color in a window that isn't the
/// active one, dimmed when disabled, a stronger outline with Increase Contrast, and a button
/// underneath for the keyboard and its focus ring. VoiceOver is given a plain system checkbox
/// (`accessibilityRepresentation`), so it reads and toggles as any other.
struct SunriseCheckboxStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        LabeledContent {
            Button {
                configuration.isOn.toggle()
            } label: {
                SunriseCheckbox(isOn: configuration.isOn)
            }
            .buttonStyle(.plain)
            .contentShape(.focusEffect, RoundedRectangle(cornerRadius: SunriseCheckbox.cornerRadius))
        } label: {
            configuration.label
        }
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.checkbox)
        }
    }
}

extension ToggleStyle where Self == SunriseCheckboxStyle {
    /// The app's checkbox, filled with its colors when on.
    static var sunriseCheckbox: SunriseCheckboxStyle {
        SunriseCheckboxStyle()
    }
}

/// The drawing of the checkbox: its box and, when on, its check mark.
private struct SunriseCheckbox: View {
    let isOn: Bool

    /// The system's checkbox at its regular size.
    static let side: CGFloat = 14
    static let cornerRadius: CGFloat = 3.5

    @Environment(\.appearsActive) private var appearsActive
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let box = RoundedRectangle(cornerRadius: Self.cornerRadius)
        let showsColors = isOn && appearsActive
        box
            .fill(.primary.opacity(isOn ? 0.2 : 0.08))
            .overlay {
                if showsColors {
                    box.fill(SunriseGradient.fill(in: CGSize(width: Self.side, height: Self.side)))
                }
            }
            .overlay {
                // Off, the box is told by its outline; on, the fill tells it, unless more contrast is asked.
                if !isOn || contrast == .increased {
                    box.strokeBorder(.primary.opacity(contrast == .increased ? 0.6 : 0.25), lineWidth: 1)
                }
            }
            .overlay {
                if isOn {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        // Dark on the pastel fill in both appearances; the label's color without it.
                        .foregroundStyle(showsColors ? AnyShapeStyle(.black.opacity(0.7)) : AnyShapeStyle(.primary))
                }
            }
            .frame(width: Self.side, height: Self.side)
            .opacity(isEnabled ? 1 : 0.5)
    }
}
