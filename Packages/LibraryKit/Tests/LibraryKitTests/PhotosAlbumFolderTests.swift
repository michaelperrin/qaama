@testable import LibraryKit
import Testing

@MainActor
struct PhotosAlbumFolderTests {
    private let list = PhotosAlbumList(tree: [
        .folder(id: "travels", title: "Travels", children: [
            .folder(id: "asia", title: "Asia", children: [.album(PhotosAlbum(id: "japan", title: "Japan", kind: .user, estimatedCount: 0))]),
            .album(PhotosAlbum(id: "iceland", title: "Iceland", kind: .user, estimatedCount: 0)),
        ]),
        .album(PhotosAlbum(id: "portfolio", title: "Portfolio", kind: .user, estimatedCount: 0)),
    ])

    @Test func findsAFolderAtAnyDepthButNoAlbum() {
        #expect(list.folder(id: "travels") == PhotosAlbumFolder(id: "travels", title: "Travels"))
        #expect(list.folder(id: "asia") == PhotosAlbumFolder(id: "asia", title: "Asia"))
        #expect(list.folder(id: "japan") == nil)
        #expect(list.folder(id: "gone") == nil)
    }

    @Test func aFolderIsOnlyLookedAtAndEdited() {
        let source = PhotosLibrarySource(folder: PhotosAlbumFolder(id: "travels", title: "Travels"))
        #expect(source.displayName == "Travels")
        #expect(source.capabilities == [.editing])
        #expect(source.album == nil)
    }
}
