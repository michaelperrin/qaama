import LibraryKit
import SwiftUI

/// The sidebar's row of a card or a camera plugged in. A card has an eject button at the end of its
/// row, as a volume has in the Finder; every device has the command in its context menu.
struct SidebarDeviceRow: View {
    let device: CameraLibrarySource
    /// Told why the device couldn't be ejected; once ejected, its row leaves the sidebar.
    let onEjectFailure: (any Error) -> Void
    @State private var isEjecting = false

    var body: some View {
        HStack {
            Label(device.displayName, systemImage: device.kind.symbol)
                .help("Photos on “\(device.displayName)”, to import")
            if device.kind == .card {
                Spacer()
                Button("Eject", systemImage: "eject.fill", action: eject)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(canEject ? .secondary : .tertiary)
                    .disabled(!canEject)
                    .help(isImporting ? "“\(device.displayName)” can be ejected once the import is over" : "Eject “\(device.displayName)”")
            }
        }
        .contextMenu {
            Button("Eject", action: eject)
                .disabled(!canEject)
        }
    }

    /// Pulled out during an import, the card would leave it unfinished.
    private var isImporting: Bool {
        device.currentImport?.isFinished == false
    }

    private var canEject: Bool {
        !isImporting && !isEjecting
    }

    private func eject() {
        isEjecting = true
        Task {
            defer { isEjecting = false }
            do {
                try await device.eject()
            } catch {
                onEjectFailure(error)
            }
        }
    }
}

private extension CameraDeviceKind {
    var symbol: String {
        switch self {
        case .card: "sdcard"
        case .phone: "iphone"
        case .camera: "camera"
        }
    }
}
