import SwiftUI

/// Grays the labels of disabled form rows in the tertiary label color, which the HIG keeps for
/// "text that describes an unavailable item". A grouped `Form` dims a disabled control but leaves
/// its label and any text beside it as they are, so options turned off by a switch above still
/// read as available (seen in a probe). Put it inside the `.disabled` it follows:
/// `.dimmedWhenDisabled().disabled(…)`.
struct DimmedWhenDisabled: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content.foregroundStyle(isEnabled ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
    }
}

extension View {
    func dimmedWhenDisabled() -> some View {
        modifier(DimmedWhenDisabled())
    }
}
