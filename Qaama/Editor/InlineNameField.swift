import SwiftUI

/// A name being renamed in its line (a mask, a preset or its folder), as the Finder renames a
/// file: the field takes the keyboard with the name selected, Return or a click elsewhere keeps
/// what was typed, Escape gives it up.
///
/// The keyboard is asked for after a moment, and asked again until the field has it: started from
/// a context menu, the field appears while the menu is still closing, and the list it is in takes
/// the keyboard back as it closes (seen in the sidebar: the field stood without the keyboard, and a
/// click in it, which the list's rows don't let a field take, ended the renaming). Losing the
/// keyboard ends the renaming only once the field had it, and not in its first half second, when
/// it is still the menu closing: the field asks for the keyboard again then.
struct InlineNameField: View {
    let finish: (String?) -> Void
    @State private var name: String
    /// Escape takes the focus away too, which must not then keep the name.
    @State private var isFinished = false
    @State private var hadFocus = false
    @State private var appeared = ContinuousClock.now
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
            .task {
                appeared = .now
                for _ in 0 ..< 10 where !hadFocus {
                    try? await Task.sleep(for: .milliseconds(50))
                    isFocused = true
                }
            }
            .onSubmit { end(with: name) }
            .onExitCommand { end(with: nil) }
            .onChange(of: isFocused) { _, focused in
                if focused {
                    hadFocus = true
                } else if hadFocus {
                    if ContinuousClock.now - appeared < .milliseconds(500) {
                        isFocused = true
                    } else {
                        end(with: name)
                    }
                }
            }
    }

    private func end(with name: String?) {
        guard !isFinished else { return }
        isFinished = true
        finish(name)
    }
}
