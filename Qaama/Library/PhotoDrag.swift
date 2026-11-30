import CoreTransferable
import EditorKit
import LibraryKit
import SwiftUI
import UniformTypeIdentifiers

nonisolated extension UTType {
    /// Photos dragged inside Qaama, by identifier; declared in Info.plist.
    static let qaamaPhotos = UTType(exportedAs: "fr.michaelperrin.qaama.photos")
}

/// What an album of the sidebar takes from a drag: photos by identifier, which mean nothing outside
/// Qaama. A drag of several photos brings one per photo.
nonisolated struct PhotoDrag: Codable, Transferable {
    let assetIDs: [LibraryAsset.ID]

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .qaamaPhotos)
    }
}

/// One photo dragged from the grid. Inside Qaama it is its identifier (`PhotoDrag`, for the albums);
/// outside, a file (`DraggedPhotoFile`: the original, or a JPEG of the edit), written only when the app it is dropped on asks
/// for it, so a drag to an album or one that is cancelled renders nothing.
nonisolated struct DraggedPhoto: Transferable, Identifiable {
    let id: LibraryAsset.ID
    /// Writes the file; nil where the library can't give the photo's pixels (a camera).
    let file: (@MainActor @Sendable () async throws -> URL)?

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .qaamaPhotos) { photo in
            try JSONEncoder().encode(PhotoDrag(assetIDs: [photo.id]))
        }
        // `.image` rather than JPEG: an original may be HEIC or RAW. The file says what it is.
        FileRepresentation(exportedContentType: .image) { photo in
            guard let file = photo.file else { throw CocoaError(.fileNoSuchFile) }
            return try await SentTransferredFile(file())
        }
        .exportingCondition { $0.file != nil }
    }

    /// The photo of `source` with that identifier, ready to be dragged.
    @MainActor
    static func make(id: LibraryAsset.ID, in source: any LibrarySource) -> DraggedPhoto {
        guard source.capabilities.contains(.editing), let asset = source.asset(id: id) else {
            return DraggedPhoto(id: id, file: nil)
        }
        return DraggedPhoto(id: id) { try await DraggedPhotoFile.write(asset, of: source) }
    }
}
