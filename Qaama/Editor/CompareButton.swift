import AppKit
import EditorKit
import SwiftUI

/// The toolbar's Compare button: the canvas shows the original for as long as it is held down.
/// The press is a gesture over a button with no action, so a click alone does nothing.
struct CompareButton: View {
    let model: EditorModel

    var body: some View {
        Button {} label: {
            Label("Compare", systemImage: model.isShowingOriginal ? "square.filled.on.square" : "square.on.square")
        }
        .disabled(!model.isOpen)
        .help("Hold to see the original")
        .onLongPressGesture(minimumDuration: 0, pressing: { pressing in model.isShowingOriginal = pressing }, perform: {})
    }
}

/// The release of M, which View › Show Original doesn't see: a menu item answers a key's press,
/// not its release. Held, M shows the original as in Photos; let go, the edit comes back. The
/// key's release is read from the window's events as they pass, without taking them. Leaving the
/// app with the key down brings the edit back too, as its release would go to another app.
struct ShowOriginalKey: ViewModifier {
    let session: EditorSession

    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyUp) { [session] event in
                    if event.charactersIgnoringModifiers?.lowercased() == "m" {
                        Self.release(session.model)
                    }
                    return event
                }
            }
            .onDisappear {
                if let monitor {
                    NSEvent.removeMonitor(monitor)
                }
                monitor = nil
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
                Self.release(session.model)
            }
    }

    private static func release(_ model: EditorModel) {
        // Set only when on: setting it renders the canvas again.
        if model.isShowingOriginal {
            model.isShowingOriginal = false
        }
    }
}
