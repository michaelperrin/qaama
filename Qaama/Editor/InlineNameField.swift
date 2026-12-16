import SwiftUI

/// A name being renamed in its line (a mask, a preset or its folder), as the Finder renames a
/// file: the field takes the keyboard with the name selected, Return or a click elsewhere keeps
/// what was typed, Escape gives it up.
struct InlineNameField: View {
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
