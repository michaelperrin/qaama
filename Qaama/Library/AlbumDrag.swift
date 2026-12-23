import CoreTransferable
import SwiftUI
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

/// What is dragged in the sidebar, kept when its drag starts: what a drop on a row takes, without
/// reading the pasteboard, as `InAppPhotoDrag` does for photos.
@MainActor
enum InAppSidebarDrag {
    private(set) static var album: AlbumDrag?
    private(set) static var keyword: KeywordDrag?

    /// The drag starts with this album or folder; to be called by the payload of `draggable`, which
    /// SwiftUI asks for then and not before.
    static func start(_ drag: AlbumDrag) -> AlbumDrag {
        album = drag
        return drag
    }

    /// The drag starts with this keyword.
    static func start(_ drag: KeywordDrag) -> KeywordDrag {
        keyword = drag
        return drag
    }
}

/// Takes an album, a folder of albums or a keyword dropped on a row of the sidebar, and refuses the
/// app's photos, which these rows can't hold.
///
/// Not `dropDestination(for:)`, which hung the app as soon as photos were dragged over such a row,
/// even on their way to an album: SwiftUI, not finding the row's type in the drag, looks whether the
/// drag's file is of that type (`DropInfo.hasItemsConforming`), so reads its URL, a promise written
/// on the main actor, which was waiting for it (`NSItemProvider.loadURLSynchronously`, seen with
/// `sample`, macOS 27.3). A row that also announces the photos' type is told of them at once, and
/// their file is never looked at. Any row photos can be dragged over must announce it.
struct SidebarItemDrop: DropDelegate {
    /// The type of what the row takes: `.qaamaAlbum` or `.qaamaKeyword`.
    let type: UTType
    /// Whether something the row takes is over it.
    let isTargeted: (Bool) -> Void
    /// Photos, which the row refuses, are over it: a folder of albums opens for them, to let them
    /// reach an album inside it. Called again at every move over the row; SwiftUI doesn't say when
    /// they really leave (see `SidebarDropState.wait`).
    var photosEntered: () -> Void = {}
    /// Takes what `InAppSidebarDrag` holds; returns whether the drop moves anything.
    let perform: () -> Bool

    /// The types to give `onDrop(of:delegate:)` for this delegate.
    var types: [UTType] {
        [type, .qaamaPhotos]
    }

    /// Asks for the photos' type, never for the row's own: a drag of photos doesn't hold that one,
    /// and asking for it is what reads their file.
    private func holdsPhotos(_ info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.qaamaPhotos])
    }

    /// Photos too, which are refused as they are held over and dropped: SwiftUI says nothing more of
    /// a drag that isn't valid, not even that it entered the row.
    func validateDrop(info _: DropInfo) -> Bool {
        true
    }

    func dropEntered(info: DropInfo) {
        if holdsPhotos(info) {
            photosEntered()
        } else {
            isTargeted(true)
        }
    }

    /// Not told for photos: refused, they are said to leave while they are still there.
    func dropExited(info: DropInfo) {
        if !holdsPhotos(info) {
            isTargeted(false)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: holdsPhotos(info) ? .forbidden : .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        isTargeted(false)
        return !holdsPhotos(info) && perform()
    }
}
