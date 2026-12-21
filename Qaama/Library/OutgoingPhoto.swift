import CoreTransferable
import EditorKit
import ImageIO
import LibraryKit
import OSLog
import SwiftUI
import UniformTypeIdentifiers

nonisolated extension UTType {
    /// Photos dragged inside Qaama, by identifier; declared in Info.plist.
    static let qaamaPhotos = UTType(exportedAs: "fr.michaelperrin.qaama.photos")
}

/// What says, on the pasteboard, that photos of Qaama are dragged: photos by identifier, which
/// mean nothing outside Qaama. A drag of several photos brings one per photo. A drop inside the app
/// reads the identifiers from `InAppPhotoDrag`, never from the pasteboard (see there).
nonisolated struct PhotoDrag: Codable, Transferable {
    let assetIDs: [LibraryAsset.ID]

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .qaamaPhotos)
    }
}

/// The photos of the drag under way, by identifier, set when a drag starts in the grid or the
/// editor: what a drop on the sidebar (an album, a folder) takes.
///
/// Not read from the pasteboard: asking SwiftUI for the drop's items (`dropDestination(for:)`)
/// made AppKit resolve the photo's file too, a promise written on the main actor, which was
/// waiting for the drop: the app hung (`NSItemProvider.loadURLSynchronously`, seen with `sample`
/// on a drop onto a folder). A drop that says it carries `UTType.qaamaPhotos` comes from this
/// app, whose last drag is this one.
@MainActor
enum InAppPhotoDrag {
    static var assetIDs: [LibraryAsset.ID] = []
    /// The library the photos are dragged from, which writes their files when a drop copies them
    /// into another, and tells whether the drop moves them (within a folder) or copies them.
    static var source: (any LibrarySource)?

    /// The photos dragged, as `source` lists them.
    static var assets: [LibraryAsset] {
        source?.assets(withIDs: assetIDs) ?? []
    }

    /// The drag starts with these photos of `source`.
    static func start(_ ids: [LibraryAsset.ID], of source: any LibrarySource) {
        assetIDs = ids
        self.source = source
    }
}

/// Takes the photos dragged inside the app (`InAppPhotoDrag`), checking only the types the drag
/// announces, without reading any of its items; and, where `takeFiles` is given (a folder), image
/// files dragged from another app (the Finder, a browser), whose items are read then: they are
/// written by that app, not on this one's main actor.
struct PhotoDrop: DropDelegate {
    /// What the row stands for, for the log.
    let target: String
    /// For photos of the app, asked as they are dragged over (`InAppPhotoDrag` says where they come
    /// from): copy, shown by the pointer's "+", move within a folder, `.forbidden` where they can't
    /// go. Files from elsewhere are always copied.
    let operation: () -> DropOperation
    let isTargeted: (Bool) -> Void
    /// Takes the app's own photos; returns whether the drop was taken. Nil where they can't be
    /// dropped (the grid they come from), which then refuses them without reading anything.
    let perform: (([LibraryAsset.ID]) -> Bool)?
    /// Takes the items of a drop from another app, whose images are in `DroppedImages`; returns
    /// whether it was taken. Nil where only the app's own photos can be dropped.
    var takeFiles: (([NSItemProvider]) -> Bool)?
    private static let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "PhotoDrop")

    /// What a drop from another app is read as.
    static let fileTypes: [UTType] = [.fileURL, .image]
    /// The app's own photos and images from another app.
    static let allTypes: [UTType] = [.qaamaPhotos] + fileTypes

    /// The types to give `onDrop(of:delegate:)` for this delegate.
    var types: [UTType] {
        (perform == nil ? [] : [.qaamaPhotos]) + (takeFiles == nil ? [] : Self.fileTypes)
    }

    private func isFromApp(_ info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.qaamaPhotos])
    }

    func validateDrop(info: DropInfo) -> Bool {
        let isValid = isFromApp(info) ? perform != nil : takeFiles != nil && info.hasItemsConforming(to: Self.fileTypes)
        Self.logger.debug("Validate drop on \(target, privacy: .public): \(isValid)")
        return isValid
    }

    func dropEntered(info _: DropInfo) {
        Self.logger.debug("Drop entered \(target, privacy: .public)")
        isTargeted(true)
    }

    func dropExited(info _: DropInfo) {
        Self.logger.debug("Drop exited \(target, privacy: .public)")
        isTargeted(false)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: isFromApp(info) ? operation() : .copy)
    }

    func performDrop(info: DropInfo) -> Bool {
        isTargeted(false)
        // The app's own photos first: their items are never read (see `InAppPhotoDrag`).
        if isFromApp(info) {
            guard let perform else { return false }
            let taken = perform(InAppPhotoDrag.assetIDs)
            Self.logger.notice("Drop of \(InAppPhotoDrag.assetIDs.count) photos on \(target, privacy: .public): \(taken ? "taken" : "refused", privacy: .public)")
            return taken
        }
        guard let takeFiles else { return false }
        let providers = info.itemProviders(for: Self.fileTypes)
        Self.logger.notice("Drop of \(providers.count) items from another app on \(target, privacy: .public)")
        return takeFiles(providers)
    }
}

/// One photo dragged or shared out of the grid or the editor: a file (`OutgoingPhotoFile`: the
/// original, or a JPEG of the edit), written only when the receiving app asks for it, so a drag to an
/// album or one that is cancelled writes nothing. Inside Qaama it is also its identifier
/// (`PhotoDrag`, for the albums of the sidebar), which no other process sees: the Finder took it
/// for a file of its own (62 bytes of JSON named after the type), being the first it could write.
///
/// A share makes them as it asks for them (`OutgoingPhotos`), and nothing is looked up until the
/// file or the preview is asked for. A drag makes them when it starts, with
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
    /// A video leaves as a movie, not as an image: an app that only takes images must not be handed one.
    var isVideo = false

    static var transferRepresentation: some TransferRepresentation {
        // `.image` rather than JPEG: an original may be HEIC or RAW. The file says what it is.
        FileRepresentation(exportedContentType: .image) { photo in
            guard let file = photo.file else { throw CocoaError(.fileNoSuchFile) }
            return try await SentTransferredFile(file())
        }
        .exportingCondition { $0.file != nil && !$0.isVideo }
        .suggestedFileName { $0.fileName }
        // `.movie` likewise: QuickTime, MPEG-4 or another, as the file says.
        FileRepresentation(exportedContentType: .movie) { photo in
            guard let file = photo.file else { throw CocoaError(.fileNoSuchFile) }
            return try await SentTransferredFile(file())
        }
        .exportingCondition { $0.file != nil && $0.isVideo }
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
        }, thumbnail: thumbnail, isVideo: source.asset(id: id)?.isVideo == true)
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
        InAppPhotoDrag.start([editor.assetID], of: editor.source)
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

/// Photos to send out, each made when it is asked for. File › Share is offered for the whole
/// selection on every update of the grid: made in advance, the photos of 74,000 selected (⌘A) cost
/// 8 ms per update (measured by the view benchmark), for a share seldom made. A `ShareLink` still
/// asks for every one when it is made (see `SelectionShareLink`).
struct OutgoingPhotos: @MainActor RandomAccessCollection {
    let count: Int
    /// False when none can be written as a file (the photos of a camera): Share is disabled.
    let canSend: Bool
    private let photo: (Int) -> OutgoingPhoto

    init(_ photos: [OutgoingPhoto]) {
        count = photos.count
        canSend = photos.contains { $0.file != nil }
        photo = { photos[$0] }
    }

    /// The photos of `source` with these identifiers, in the set's order. Whether they can be sent is
    /// the library's to say: `OutgoingPhoto.make` gives a file to the photos of a library that edits.
    init(ids: Set<LibraryAsset.ID>, in source: any LibrarySource) {
        count = ids.count
        canSend = !ids.isEmpty && source.capabilities.contains(.editing)
        let list = IdentifierList(ids)
        photo = { OutgoingPhoto.make(id: list.ids[$0], in: source) }
    }

    var startIndex: Int {
        0
    }

    var endIndex: Int {
        count
    }

    subscript(position: Int) -> OutgoingPhoto {
        photo(position)
    }

    /// A set's identifiers in an array, made the first time one is asked for.
    private final class IdentifierList {
        private let set: Set<LibraryAsset.ID>
        lazy var ids = Array(set)

        init(_ set: Set<LibraryAsset.ID>) {
            self.set = set
        }
    }
}

/// The system's Share button and menu for photos: AirDrop, Mail, Messages, Notes and the rest.
struct PhotoShareLink: View {
    let photos: OutgoingPhotos

    init(photos: OutgoingPhotos) {
        self.photos = photos
    }

    init(photos: [OutgoingPhoto]) {
        self.photos = OutgoingPhotos(photos)
    }

    var body: some View {
        ShareLink(items: photos) { photo in
            SharePreview(photos.count == 1 ? "1 Photo" : "\(photos.count) Photos", image: photo.thumbnail)
        } label: {
            Label("Share", systemImage: "square.and.arrow.up")
        }
        .disabled(!photos.canSend)
    }
}
