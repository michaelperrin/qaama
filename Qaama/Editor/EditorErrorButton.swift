import EditorKit
import SwiftUI

/// What went wrong with the photo open, said without stopping the work: a warning sign in the
/// toolbar, which bounces as it appears, and a popover with the message on a click. Neither an
/// alert, which interrupts for something the next change retries, nor a notification, which the
/// system doesn't show while the app is in front and the guidelines keep for other uses. The sign
/// stays until the user dismisses the message.
struct EditorErrorButton: View {
    let model: EditorModel
    let message: String

    @State private var isShowingMessage = false

    var body: some View {
        Button {
            isShowingMessage.toggle()
        } label: {
            Label("Problem", systemImage: "exclamationmark.triangle.fill")
                .symbolRenderingMode(.multicolor)
        }
        .symbolEffect(.bounce, value: message)
        .help(message)
        .popover(isPresented: $isShowingMessage, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 12) {
                Text(message)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Dismiss") {
                    isShowingMessage = false
                    model.dismissError()
                }
                .keyboardShortcut(.defaultAction)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding()
            .frame(width: 280)
        }
    }
}
