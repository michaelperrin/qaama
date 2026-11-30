import CoreTransferable
import EditorKit
import ImageIO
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

/// One photo dragged or shared out of the grid or the editor: a file (`OutgoingPhotoFile`: the
/// original, or a JPEG of the edit), written only when the receiving app asks for it, so a drag to an
/// album or one that is cancelled writes nothing. Inside Qaama it is also its identifier
/// (`PhotoDrag`, for the albums of the sidebar), which no other process sees: the Finder took it
/// for a file of its own (62 bytes of JSON named after the type), being the first it could write.
///
/// A share makes them on every update of the views that offer it, for the whole selection: nothing
/// is looked up until the file or the preview is asked for. A drag makes them when it starts, with
/// the file's name: the Finder names the file it promises before it exists, and without a name took
/// the type's ("image", with no extension).
nonisolated struct OutgoingPhoto: Transferable, Identifiable {
    let id: LibraryAsset.ID
    /// The name of the file, extension included, for a receiver that asks before it is written.
    var fileName: String?
    /// Writes the file; nil where the library can't give the photo's pixels (a camera).
    let file: (@MainActor @Sendable () async throws -> URL)?
    /// The image of the share sheet's preview.
    let thumbnail: PhotoThumbnail

    static var transferRepresentation: some TransferRepresentation {
        // `.image` rather than JPEG: an original may be HEIC or RAW. The file says what it is.
        FileRepresentation(exportedContentType: .image) { photo in
            guard let file = photo.file else { throw CocoaError(.fileNoSuchFile) }
            return try await SentTransferredFile(file())
        }
        .exportingCondition { $0.file != nil }
        .suggestedFileName { $0.fileName }
        DataRepresentation(exportedContentType: .qaamaPhotos) { photo in
            try JSONEncoder().encode(PhotoDrag(assetIDs: [photo.id]))
        }
        .visibility(.ownProcess)
    }

    /// The photo of `source` with that identifier.
    @MainActor
    static func make(id: LibraryAsset.ID, in source: any LibrarySource) -> OutgoingPhoto {
        let thumbnail = PhotoThumbnail {
            guard let asset = source.asset(id: id) else { return nil }
            return await source.thumbnail(for: asset, pixelSize: PhotoThumbnail.pixelSize)
        }
        guard source.capabilities.contains(.editing) else {
            return OutgoingPhoto(id: id, fileName: nil, file: nil, thumbnail: thumbnail)
        }
        return OutgoingPhoto(id: id, fileName: nil, file: {
            guard let asset = source.asset(id: id) else { throw LibrarySourceError.assetUnavailable }
            return try await OutgoingPhotoFile.write(asset, of: source)
        }, thumbnail: thumbnail)
    }

    /// The photo, named, for a drag: looks it up in `source`.
    @MainActor
    static func dragged(id: LibraryAsset.ID, in source: any LibrarySource) -> OutgoingPhoto {
        var photo = make(id: id, in: source)
        if let asset = source.asset(id: id), let original = source.originalFileName(for: asset) {
            photo.fileName = OutgoingPhotoFile.fileName(for: asset, original: original)
        }
        return photo
    }

    /// The photo open in the editor, with its edit as it is when the receiving app asks, saved or not.
    @MainActor
    static func make(editing editor: EditorModel) -> OutgoingPhoto {
        OutgoingPhoto(id: editor.assetID, fileName: nil, file: { try await OutgoingPhotoFile.write(editor) },
                      thumbnail: PhotoThumbnail {
                          guard let asset = editor.asset else { return nil }
                          return await editor.source.thumbnail(for: asset, pixelSize: PhotoThumbnail.pixelSize)
                      })
    }

    /// The photo open in the editor, named, for a drag from the canvas.
    @MainActor
    static func dragged(editing editor: EditorModel) -> OutgoingPhoto {
        var photo = make(editing: editor)
        photo.fileName = OutgoingPhotoFile.fileName(for: editor)
        return photo
    }
}

/// A photo's thumbnail as a PNG, loaded when the share sheet shows it.
nonisolated struct PhotoThumbnail: Transferable {
    static let pixelSize = CGSize(width: 256, height: 256)

    let load: @MainActor @Sendable () async -> CGImage?

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { thumbnail in
            guard let image = await thumbnail.load() else { throw CocoaError(.fileReadUnknown) }
            let data = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
                throw CocoaError(.fileWriteUnknown)
            }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
            return data as Data
        }
    }
}

/// The system's Share button and menu for photos: AirDrop, Mail, Messages, Notes and the rest.
struct PhotoShareLink: View {
    let photos: [OutgoingPhoto]

    var body: some View {
        ShareLink(items: photos) { photo in
            SharePreview(photos.count == 1 ? "1 Photo" : "\(photos.count) Photos", image: photo.thumbnail)
        } label: {
            Label("Share", systemImage: "square.and.arrow.up")
        }
        .disabled(photos.allSatisfy { $0.file == nil })
    }
}
