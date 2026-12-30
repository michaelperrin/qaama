import AppKit
import SwiftUI

/// What the window shows on the first launch: where the photos are, asked before anything asks for
/// access to the Photos library, which those who only keep folders are then never asked for.
struct WelcomeView: View {
    let usePhotos: () -> Void
    let addFolder: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label {
                Text("Welcome to Qaama")
            } icon: {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 96, height: 96)
            }
        } description: {
            Text("Where are your photos? You can use both, and change your mind in Settings.")
        } actions: {
            HStack(spacing: 12) {
                Button("Use Apple Photos", action: usePhotos)
                    .help("macOS then asks you to give Qaama access to your Photos library")
                Button("Add a Folder…", action: addFolder)
                    .help("Qaama then leaves your Photos library alone, until you turn it on in Settings")
            }
            .controlSize(.large)
        }
    }
}

#Preview {
    WelcomeView(usePhotos: {}, addFolder: {})
        .frame(width: 700, height: 500)
}
