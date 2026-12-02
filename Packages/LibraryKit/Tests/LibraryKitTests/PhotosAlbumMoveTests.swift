@testable import LibraryKit
import Testing

struct PhotosAlbumMoveTests {
    private static func album(_ id: String) -> PhotosAlbumNode {
        .album(PhotosAlbum(id: id, title: id, kind: .user, estimatedCount: 0))
    }

    /// Trips holds a, b, c and the folder Iceland (holding d); e is at the top level, with the empty folder Empty.
    private let tree: [PhotosAlbumNode] = [
        .folder(id: "trips", title: "Trips", children: [album("a"), album("b"), album("c"),
                                                        .folder(id: "iceland", title: "Iceland", children: [album("d")])]),
        album("e"),
        .folder(id: "empty", title: "Empty", children: []),
    ]

    @Test func aDropBetweenTwoRowsGoesBeforeTheLowerOne() {
        let up = PhotosAlbumMove.dropping("c", into: "trips", at: 0, in: tree)
        #expect(up == PhotosAlbumMove(id: "c", isFolder: false, place: PhotosAlbumPlace(folderID: "trips", nextID: "a")))
        let down = PhotosAlbumMove.dropping("a", into: "trips", at: 3, in: tree)
        #expect(down?.place == PhotosAlbumPlace(folderID: "trips", nextID: "iceland"))
        let last = PhotosAlbumMove.dropping("a", into: "trips", at: 4, in: tree)
        #expect(last?.place == PhotosAlbumPlace(folderID: "trips", nextID: nil))
    }

    @Test func aDropRightAboveOrBelowItselfChangesNothing() {
        #expect(PhotosAlbumMove.dropping("b", into: "trips", at: 1, in: tree) == nil)
        #expect(PhotosAlbumMove.dropping("b", into: "trips", at: 2, in: tree) == nil)
        #expect(PhotosAlbumMove.dropping("e", into: nil, at: 2, in: tree) == nil)
    }

    @Test func aDropBetweenRowsOfAnotherFolderMovesItThere() {
        let out = PhotosAlbumMove.dropping("d", into: nil, at: 1, in: tree)
        #expect(out?.place == PhotosAlbumPlace(folderID: nil, nextID: "e"))
        let folder = PhotosAlbumMove.dropping("iceland", into: nil, at: 3, in: tree)
        #expect(folder == PhotosAlbumMove(id: "iceland", isFolder: true, place: PhotosAlbumPlace(folderID: nil, nextID: nil)))
    }

    @Test func aDropOnAFolderPutsItLastThereUnlessItIsAlreadyIn() {
        #expect(PhotosAlbumMove.dropping("e", into: "empty", at: nil, in: tree)?.place == PhotosAlbumPlace(folderID: "empty", nextID: nil))
        #expect(PhotosAlbumMove.dropping("a", into: "iceland", at: nil, in: tree)?.place == PhotosAlbumPlace(folderID: "iceland", nextID: nil))
        #expect(PhotosAlbumMove.dropping("a", into: "trips", at: nil, in: tree) == nil, "already in it: it keeps its place")
        #expect(PhotosAlbumMove.dropping("d", into: nil, at: nil, in: tree)?.place == PhotosAlbumPlace(folderID: nil, nextID: nil),
                "the Albums row stands for the top level")
    }

    @Test func aFolderNeverGoesInsideItself() {
        #expect(PhotosAlbumMove.dropping("trips", into: "trips", at: nil, in: tree) == nil)
        #expect(PhotosAlbumMove.dropping("trips", into: "iceland", at: 0, in: tree) == nil)
        #expect(PhotosAlbumMove.dropping("iceland", into: "trips", at: 0, in: tree)?.isFolder == true)
    }

    @Test func aDropOnSomethingNoLongerListedIsIgnored() {
        #expect(PhotosAlbumMove.dropping("gone", into: nil, at: 0, in: tree) == nil)
        #expect(PhotosAlbumMove.dropping("a", into: "gone", at: 0, in: tree) == nil)
    }
}
