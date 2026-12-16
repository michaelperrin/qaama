import SwiftUI

/// The app's own switch: on, its track is filled with the colors of the app's icon and website,
/// lavender, pink, then peach, the low sun rising from the bottom of the track.
///
/// Why not the system's switch: its fill is the accent, a neutral gray in this app, so on read like
/// off, gray on the gray of the inspector; and it takes one plain color, no gradient. The state of
/// a switch is what its color tells, and this is the one place the app shows its own colors. The
/// sizes are the system's (36 × 16 points at the mini size), so a row keeps its height.
///
/// What the system's switch does by itself is done here: no color in a window that isn't the
/// active one, dimmed when disabled, an outline with Increase Contrast, the knob still with Reduce
/// Motion, and a button underneath for the keyboard and its focus ring. VoiceOver is given a
/// plain system switch (`accessibilityRepresentation`), so it reads and toggles as any other.
struct SunriseSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        LabeledContent {
            Button {
                configuration.isOn.toggle()
            } label: {
                SunriseSwitch(isOn: configuration.isOn)
            }
            .buttonStyle(.plain)
            .contentShape(.focusEffect, Capsule())
        } label: {
            configuration.label
        }
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch)
        }
    }
}

extension ToggleStyle where Self == SunriseSwitchStyle {
    /// The app's switch, filled with its colors when on.
    static var sunriseSwitch: SunriseSwitchStyle {
        SunriseSwitchStyle()
    }
}

/// The drawing of the switch: a track and its knob.
private struct SunriseSwitch: View {
    let isOn: Bool

    @Environment(\.controlSize) private var controlSize
    @Environment(\.appearsActive) private var appearsActive
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        let metrics = Metrics(controlSize)
        Capsule()
            .fill(.primary.opacity(0.1))
            .overlay {
                if isOn {
                    if appearsActive {
                        Capsule().fill(SunriseGradient.fill(in: metrics.track))
                    } else {
                        // As the system's switch in a window behind: on is told by the knob alone.
                        Capsule().fill(.primary.opacity(0.08))
                    }
                }
            }
            .overlay {
                if contrast == .increased {
                    Capsule().strokeBorder(.primary.opacity(0.6), lineWidth: 1)
                }
            }
            .overlay(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(.white)
                    .shadow(color: .black.opacity(0.18), radius: 1, y: 0.5)
                    .frame(width: metrics.knob.width, height: metrics.knob.height)
                    .padding(metrics.inset)
            }
            .frame(width: metrics.track.width, height: metrics.track.height)
            .opacity(isEnabled ? 1 : 0.5)
            .animation(reducesMotion ? nil : .snappy(duration: 0.2), value: isOn)
    }

    /// The sizes of the system's switch, measured on its mini size and scaled for the others.
    private struct Metrics {
        let track: CGSize
        let knob: CGSize
        let inset: CGFloat

        init(_ controlSize: ControlSize) {
            let scale: CGFloat = switch controlSize {
            case .mini: 1
            case .small: 1.125
            default: 1.25
            }
            track = CGSize(width: 36 * scale, height: 16 * scale)
            knob = CGSize(width: 21 * scale, height: 13 * scale)
            inset = 1.5 * scale
        }
    }
}

/// The gradient of the app's colors, as the website draws it on its check marks
/// (`linear-gradient(165deg, …)` in `site/src/components/Comparison.astro`), with the same colors and
/// the peach sooner: on a track 16 points high the website's own stops leave it out of sight.
enum SunriseGradient {
    static let lavender = Color(.sRGB, red: 0xCD / 255, green: 0xB9 / 255, blue: 0xEA / 255)
    static let pink = Color(.sRGB, red: 0xF0 / 255, green: 0xB9 / 255, blue: 0xD2 / 255)
    static let peach = Color(.sRGB, red: 0xFD / 255, green: 0xD3 / 255, blue: 0xB3 / 255)

    /// Degrees as CSS counts them: 180 runs to the bottom, 90 to the right.
    static let angle = 165.0

    /// The gradient across a shape of a size. CSS draws its line through the center, as long as
    /// the box seen along it: the ends depend on the proportions of what is filled.
    static func fill(in size: CGSize) -> LinearGradient {
        let radians = angle * .pi / 180
        let dx = sin(radians), dy = -cos(radians)
        let half = (abs(size.width * dx) + abs(size.height * dy)) / 2
        return LinearGradient(
            stops: [.init(color: lavender, location: 0), .init(color: pink, location: 0.3), .init(color: peach, location: 0.75)],
            startPoint: UnitPoint(x: 0.5 - dx * half / size.width, y: 0.5 - dy * half / size.height),
            endPoint: UnitPoint(x: 0.5 + dx * half / size.width, y: 0.5 + dy * half / size.height)
        )
    }
}
