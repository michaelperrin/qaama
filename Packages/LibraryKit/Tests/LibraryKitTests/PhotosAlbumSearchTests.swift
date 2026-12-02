import Foundation
@testable import LibraryKit
import Testing

struct PhotosAlbumSearchTests {
    private static func album(_ title: String) -> PhotosAlbumNode {
        .album(PhotosAlbum(id: "album-\(title)", title: title, kind: .user, estimatedCount: 0))
    }

    private static func folder(_ title: String, _ children: [PhotosAlbumNode]) -> PhotosAlbumNode {
        .folder(id: "folder-\(title)", title: title, children: children)
    }

    /// Albums at the top level and two folders deep.
    private static let tree: [PhotosAlbumNode] = [
        folder("Voyages", [
            folder("Asie", [album("Japon 2024"), album("Viêt Nam")]),
            album("Islande"),
            album("Retour du Japon"),
        ]),
        folder("Famille", [album("Noël 2024"), album("Bajapur")]),
        album("Japonaiseries"),
        album("À trier"),
    ]

    private func titles(_ query: String, excluding excludedID: String? = nil) -> [String] {
        PhotosAlbumSearch(tree: Self.tree, excluding: excludedID).matches(for: query).map(\.album.title)
    }

    @Test func nothingTypedListsEveryAlbumByTitle() {
        #expect(titles("") == ["À trier", "Bajapur", "Islande", "Japon 2024", "Japonaiseries", "Noël 2024", "Retour du Japon", "Viêt Nam"])
        #expect(titles("   ") == titles(""))
        #expect(PhotosAlbumSearch(tree: Self.tree).count == 8)
    }

    @Test func findsAnyPartOfATitleInEveryFolderWithoutCaseOrAccents() {
        #expect(titles("LAND") == ["Islande"])
        #expect(titles("viet") == ["Viêt Nam"])
        #expect(titles("noel") == ["Noël 2024"])
        #expect(titles("a trier") == ["À trier"])
        #expect(titles("zzz").isEmpty)
    }

    @Test func bestMatchesComeFirst() {
        // Start of the title, then start of a word, then anywhere.
        #expect(titles("jap") == ["Japon 2024", "Japonaiseries", "Retour du Japon", "Bajapur"])
    }

    @Test func everyWordMustBeFoundInTheTitleOrAFolder() {
        #expect(titles("2024 japon") == ["Japon 2024"])
        #expect(titles("2024") == ["Japon 2024", "Noël 2024"])
        // The name of a folder finds the albums in it, at any depth, after the titles that match.
        #expect(titles("voyages") == ["Islande", "Japon 2024", "Retour du Japon", "Viêt Nam"])
        #expect(titles("asie jap") == ["Japon 2024"])
        #expect(titles("famille japon").isEmpty)
    }

    @Test func listsTheAlbumsAskedForWithTheirFolders() {
        let wanted: Set = ["album-Japon 2024", "album-À trier", "album-Bajapur", "album-gone"]
        let found = PhotosAlbumSearch.Match.all(in: Self.tree) { wanted.contains($0.id) }
        #expect(found.map(\.album.title) == ["À trier", "Bajapur", "Japon 2024"])
        #expect(found.map(\.folders) == [[], ["Famille"], ["Voyages", "Asie"]])
    }

    @MainActor @Test func aListGivenItsHierarchyKnowsEveryAlbumOfIt() {
        let list = PhotosAlbumList(tree: Self.tree)
        #expect(list.albums.count == 8 && list.album(id: "album-Islande")?.title == "Islande")
        #expect(!list.isLoaded, "never read from Photos: nothing to list again")
    }

    @Test func titleMatchesComeBeforeFolderMatches() {
        let tree = [Self.folder("Japon", [Self.album("Kyoto")]), Self.album("Tout le Japon")]
        #expect(PhotosAlbumSearch(tree: tree).matches(for: "japon").map(\.album.title) == ["Tout le Japon", "Kyoto"])
    }

    @Test func matchesSayWhichFoldersTheAlbumIsIn() throws {
        let search = PhotosAlbumSearch(tree: Self.tree)
        #expect(try #require(search.matches(for: "japon 2024").first).folders == ["Voyages", "Asie"])
        #expect(try #require(search.matches(for: "trier").first).folders.isEmpty)
    }

    @Test func albumsOfTheSameTitleAreToldApartByFolder() {
        let tree = [Self.folder("2023", [.album(PhotosAlbum(id: "b", title: "Noël", kind: .user, estimatedCount: 0))]),
                    Self.folder("2022", [.album(PhotosAlbum(id: "a", title: "Noël", kind: .user, estimatedCount: 0))])]
        let matches = PhotosAlbumSearch(tree: tree).matches(for: "noel")
        #expect(matches.map(\.id) == ["a", "b"])
        #expect(matches.map(\.folders) == [["2022"], ["2023"]])
    }

    @Test func leavesTheExcludedAlbumOut() {
        #expect(titles("jap", excluding: "album-Japon 2024") == ["Japonaiseries", "Retour du Japon", "Bajapur"])
        #expect(PhotosAlbumSearch(tree: Self.tree, excluding: "album-Japon 2024").count == 7)
    }

    /// The rows of a picker, indented by depth, an open folder marked with "v", a closed one with ">".
    @MainActor
    private func shown(_ model: PhotosAlbumPickerModel) -> [String] {
        model.rows.map { row in
            let indent = String(repeating: "  ", count: row.depth)
            switch row.kind {
            case .album: return indent + row.title
            case let .folder(_, isExpanded, _): return indent + (isExpanded ? "v " : "> ") + row.title
            }
        }
    }

    @MainActor
    @Test func pickerShowsTheHierarchyWithItsFoldersClosed() {
        let model = PhotosAlbumPickerModel(tree: Self.tree)
        #expect(model.albumCount == 8)
        #expect(shown(model) == ["> Voyages", "> Famille", "Japonaiseries", "À trier"])
        #expect(model.highlightedID == "folder-Voyages")
        #expect(model.highlighted == nil, "a folder is no album to add to")

        // Return on a folder opens it, the right arrow goes into it, then opens the next.
        #expect(model.activateHighlighted() == nil)
        #expect(shown(model) == ["v Voyages", "  > Asie", "  Islande", "  Retour du Japon", "> Famille", "Japonaiseries", "À trier"])
        model.expandHighlighted()
        #expect(model.highlightedID == "folder-Asie")
        model.expandHighlighted()
        model.moveHighlight(by: 1)
        #expect(model.highlighted?.title == "Japon 2024")
        #expect(model.activateHighlighted()?.title == "Japon 2024")

        // The left arrow goes up to the folder, then closes it.
        model.collapseHighlighted()
        #expect(model.highlightedID == "folder-Asie")
        model.collapseHighlighted()
        #expect(shown(model) == ["v Voyages", "  > Asie", "  Islande", "  Retour du Japon", "> Famille", "Japonaiseries", "À trier"])

        // Closing a folder from its disclosure, the highlight inside, highlights the folder.
        model.moveHighlight(by: 2)
        #expect(model.highlighted?.title == "Retour du Japon")
        model.toggle("folder-Voyages")
        #expect(model.highlightedID == "folder-Voyages")
        model.moveHighlight(by: -1)
        #expect(model.highlightedID == "folder-Voyages", "stops at the top")

        // A click highlights a row shown, never one hidden in a closed folder.
        model.highlight("album-Japonaiseries")
        #expect(model.highlighted?.title == "Japonaiseries")
        model.highlight("album-Islande")
        #expect(model.highlighted?.title == "Japonaiseries")
        model.highlight("folder-Voyages")
        model.moveHighlight(by: 10)
        #expect(model.highlighted?.title == "À trier", "stops at the bottom")
    }

    @MainActor
    @Test func pickerSearchOpensTheFoldersFoundAndHighlightsTheBestMatch() {
        let model = PhotosAlbumPickerModel(tree: Self.tree)
        model.toggle("folder-Famille")

        model.query = "jap"
        #expect(shown(model) == ["v Voyages", "  v Asie", "    Japon 2024", "  Retour du Japon", "v Famille", "  Bajapur", "Japonaiseries"])
        #expect(model.highlighted?.title == "Japon 2024")
        model.moveHighlight(by: 1)
        #expect(model.highlighted?.title == "Retour du Japon")

        // Typing more starts again from the best match.
        model.query = "japonai"
        #expect(shown(model) == ["Japonaiseries"])
        model.query = "japo"
        #expect(model.highlighted?.title == "Japon 2024")

        // Clearing puts the folders back as they were, and opens the highlighted album's.
        model.query = ""
        #expect(shown(model) == ["v Voyages", "  v Asie", "    Japon 2024", "    Viêt Nam", "  Islande", "  Retour du Japon",
                                 "v Famille", "  Noël 2024", "  Bajapur", "Japonaiseries", "À trier"])
        #expect(model.highlighted?.title == "Japon 2024")

        model.query = "zzz"
        #expect(model.rows.isEmpty)
        #expect(model.highlighted == nil)
        model.moveHighlight(by: 1)
        #expect(model.highlighted == nil)
    }

    @MainActor
    @Test func pickerLeavesTheAlbumOnScreenOut() {
        let model = PhotosAlbumPickerModel(tree: Self.tree, excluding: "album-Islande")
        #expect(model.albumCount == 7)
        model.toggle("folder-Voyages")
        #expect(!model.rows.contains { $0.id == "album-Islande" })
        model.query = "islande"
        #expect(model.rows.isEmpty)
    }

    @Test func theFoldersANewAlbumCanGoInComeInTheSidebarsOrderWithTheirDepth() {
        let tree = [
            Self.album("Loose"),
            Self.folder("Travels", [Self.album("Rome"), Self.folder("2024", [Self.album("Lisbon"), Self.folder("Summer", [])])]),
            Self.folder("Family", []),
        ]
        let folders = PhotosAlbumFolderChoice.all(in: tree)
        #expect(folders.map(\.title) == ["Travels", "2024", "Summer", "Family"])
        #expect(folders.map(\.depth) == [0, 1, 2, 0])
        #expect(folders[2].ancestors == ["Travels", "2024"])
        // An album is no place for an album; a library without folders offers none.
        #expect(PhotosAlbumFolderChoice.all(in: [Self.album("Loose")]).isEmpty)
    }

    /// The titles of a hierarchy as the sidebar lists them, a folder's followed by its own in brackets.
    private static func outline(_ nodes: [PhotosAlbumNode]) -> String {
        nodes.map { node in
            switch node {
            case let .album(album): album.title
            case let .folder(_, title, children): "\(title) [\(outline(children))]"
            }
        }.joined(separator: ", ")
    }

    private func filtered(_ query: String) -> String {
        Self.outline(PhotosAlbumSearch.tree(Self.tree, filteredBy: query))
    }

    @Test func filteringKeepsTheAlbumsFoundInTheirFoldersAndOrder() {
        #expect(filtered("") == Self.outline(Self.tree))
        #expect(filtered("  ") == Self.outline(Self.tree))
        #expect(filtered("japon") == "Voyages [Asie [Japon 2024], Retour du Japon], Japonaiseries")
        #expect(filtered("NOEL") == "Famille [Noël 2024]")
        #expect(filtered("zzz").isEmpty)
    }

    @Test func filteringByAFolderNameKeepsEverythingInIt() {
        #expect(filtered("asie") == "Voyages [Asie [Japon 2024, Viêt Nam]]")
        #expect(filtered("voyages jap") == "Voyages [Asie [Japon 2024], Retour du Japon]")
        // A word can't straddle a folder and the title.
        #expect(filtered("asiejapon").isEmpty)
    }

    @Test func filteringLeavesNoEmptyFolder() {
        let tree = [Self.folder("Empty", []), Self.folder("Travels", [Self.folder("2024", []), Self.album("Rome")])]
        #expect(Self.outline(PhotosAlbumSearch.tree(tree, filteredBy: "o")) == "Travels [Rome]")
        #expect(PhotosAlbumSearch.folderIDs(in: Self.tree) == ["folder-Voyages", "folder-Asie", "folder-Famille"])
    }
}
