import SwiftUI

/// One labelled slider of the inspector, with its value and a double-click reset (on the track or
/// on the label).
///
/// The value is read by two small views only, the number and the thumb, and neither takes part in
/// the layout: the number is drawn over a hidden copy of the widest one, the thumb is moved by an
/// offset. A binding whose getter reads observed state (as `CardSlider`'s does) thus redraws those
/// two at each position, while the slider and the Form around it are neither evaluated nor laid
/// out again, which in a Form as long as the inspector's costs most of a frame.
struct AdjustmentSlider: View {
    let title: LocalizedStringKey
    @Binding var value: Double
    let range: ClosedRange<Double>
    var unit: String = ""
    /// What a double-click brings the slider back to.
    var resetValue: Double = 0
    /// Painted on the track when the slider acts on color; see `SliderGradients`.
    var gradient: Gradient?
    /// Symbols at the two ends of the track, when what each end does is a shape (the perspective).
    var ends: SliderEnds?
    /// Called when a drag ends, so the owner can record one undo step per gesture.
    var onEditingEnded: () -> Void = {}
    /// Text does not dim by itself in a disabled section (a vignette switched off).
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack {
                Text(title)
                    .foregroundStyle(isEnabled ? .primary : .secondary)
                Spacer()
                SliderValueLabel(value: .constant(widestValue), unit: unit, resetValue: resetValue)
                    .hidden()
                    .overlay(alignment: .trailing) {
                        SliderValueLabel(value: $value, unit: unit, resetValue: resetValue)
                            .fixedSize()
                    }
            }
            .font(.callout)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                value = resetValue
                onEditingEnded()
            }
            if let ends {
                HStack(spacing: 6) {
                    ends.image(at: .leading)
                    track
                    ends.image(at: .trailing)
                }
            } else {
                track
            }
        }
        // VoiceOver and keyboard users get the system slider the track stands for, in a view of its
        // own: the system slider reads its value as it is made.
        .accessibilityRepresentation {
            AccessibleSlider(title: title, value: committedValue, range: range)
        }
    }

    private var track: some View {
        SliderTrack(value: $value, range: range, gradient: gradient, resetValue: resetValue, onEditingEnded: onEditingEnded)
    }

    /// The value written widest: digits are all as wide, so the end of the range with a sign.
    private var widestValue: Double {
        abs(range.upperBound) >= abs(range.lowerBound) ? range.upperBound : range.lowerBound
    }

    /// The value as the accessible slider moves it: each increment, from VoiceOver or the keyboard,
    /// is a step of its own, which no end of a drag would commit (the system slider doesn't call
    /// `onEditingChanged` for them).
    private var committedValue: Binding<Double> {
        Binding(get: { value }, set: { newValue in
            value = newValue
            onEditingEnded()
        })
    }
}

/// The system slider an `AdjustmentSlider` stands for, to VoiceOver and the keyboard.
private struct AccessibleSlider: View {
    let title: LocalizedStringKey
    @Binding var value: Double
    let range: ClosedRange<Double>

    var body: some View {
        Slider(value: $value, in: range) { Text(title) }
    }
}

/// What the two ends of a slider do, drawn as one system symbol: as it is at the trailing end, and
/// mirrored at the leading end, which does the opposite.
struct SliderEnds {
    let symbol: String
    /// The axis the leading end's symbol is mirrored across: `.vertical` turns it upside down.
    let mirroredAcross: Axis

    func image(at edge: HorizontalEdge) -> some View {
        let mirrored = edge == .leading
        return Image(systemName: symbol)
            .font(.callout)
            .foregroundStyle(.secondary)
            // The same width at both ends and on every slider: the tracks line up.
            .frame(width: 18)
            .scaleEffect(x: mirrored && mirroredAcross == .horizontal ? -1 : 1, y: mirrored && mirroredAcross == .vertical ? -1 : 1)
            .accessibilityHidden(true)
    }
}

/// The value of a slider and its unit. A value that was moved stands out from the ones left alone.
private struct SliderValueLabel: View {
    @Binding var value: Double
    let unit: String
    let resetValue: Double
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack {
            Text(value, format: .number.precision(.fractionLength(2)).sign(strategy: .always(includingZero: false)))
                .monospacedDigit()
            if !unit.isEmpty {
                Text(unit)
            }
        }
        .foregroundStyle(isEnabled && value != resetValue ? .primary : .secondary)
    }
}

/// The sliders of one inspector section, stacked in a single row of the Form: as rows of their own,
/// each would add the Form's padding and a separator, and the section would be half as tall again.
struct SliderStack<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 6) {
            content
        }
    }
}
