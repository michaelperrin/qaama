import SwiftUI

/// First row of an inspector section that can be switched off: the section's title, the button
/// that resets the section when it holds something, and its switch. The section itself has no
/// header, the row stands for it: the title inside the card saves a header's height per section.
///
/// Off, the title takes the tertiary label color, as the labels of rows turned off do
/// (`dimmedWhenDisabled()`): down a column of cards, what is off is read from the titles, without
/// looking at each switch. The reset button shows only on a card that holds something, so it also
/// tells, down the column, which cards were touched; it stays clickable on a card switched off.
struct SectionSwitch: View {
    let title: LocalizedStringKey
    @Binding var isOn: Bool
    /// Nil when the section holds nothing to reset.
    let reset: (() -> Void)?

    init(_ title: LocalizedStringKey, isOn: Binding<Bool>, reset: (() -> Void)? = nil) {
        self.title = title
        _isOn = isOn
        self.reset = reset
    }

    var body: some View {
        LabeledContent {
            HStack(spacing: 8) {
                if let reset {
                    Button(action: reset) {
                        Label { Text("Reset \(Text(title))") } icon: { Image(systemName: "arrow.uturn.backward") }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help(Text("Reset \(Text(title))"))
                }
                Toggle(isOn: $isOn) { Text(title) }
                    .toggleStyle(.sunriseSwitch)
                    .labelsHidden()
                    .controlSize(.mini)
            }
        } label: {
            Text(title).fontWeight(.semibold)
                .foregroundStyle(isOn ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
        }
    }
}
