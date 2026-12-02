import CoreTransferable
import UniformTypeIdentifiers

nonisolated extension UTType {
    /// An album or a folder of albums dragged in the sidebar, by identifier; declared in Info.plist.
    static let qaamaAlbum = UTType(exportedAs: "fr.michaelperrin.qaama.album")
    /// A keyword dragged in the sidebar, by name; declared in Info.plist.
    static let qaamaKeyword = UTType(exportedAs: "fr.michaelperrin.qaama.keyword")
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

/// A keyword dragged under Keywords in the sidebar to put it under another, by name. Only Qaama sees
/// it, as for albums.
nonisolated struct KeywordDrag: Codable, Transferable {
    let name: String

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .qaamaKeyword)
            .visibility(.ownProcess)
    }
}
