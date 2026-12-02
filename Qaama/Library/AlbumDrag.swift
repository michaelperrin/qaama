import CoreTransferable
import UniformTypeIdentifiers

nonisolated extension UTType {
    /// An album or a folder of albums dragged in the sidebar, by identifier; declared in Info.plist.
    static let qaamaAlbum = UTType(exportedAs: "fr.michaelperrin.qaama.album")
}

/// An album or a folder of albums of the Photos library dragged in the sidebar to move it, by
/// identifier. Only Qaama sees it: the Finder would make a file of it.
nonisolated struct AlbumDrag: Codable, Transferable {
    let id: String

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .qaamaAlbum)
            .visibility(.ownProcess)
    }
}
