import SwiftUI

/// First row of an inspector section that can be switched off: the section's title and its switch.
/// The section itself has no header, the row stands for it: the title inside the card saves a
/// header's height per section.
///
/// Off, the title takes the tertiary label color, as the labels of rows turned off do
/// (`dimmedWhenDisabled()`): down a column of cards, what is off is read from the titles, without
/// looking at each switch.
struct SectionSwitch: View {
    let title: LocalizedStringKey
    @Binding var isOn: Bool

    init(_ title: LocalizedStringKey, isOn: Binding<Bool>) {
        self.title = title
        _isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(title).fontWeight(.semibold)
                .foregroundStyle(isOn ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
        }
        .toggleStyle(.sunriseSwitch)
        .controlSize(.mini)
    }
}
