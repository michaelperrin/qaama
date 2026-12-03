@testable import LibraryKit
import Testing

/// Filter Folders: every folder can be picked, so one answering keeps its place even with nothing
/// under it, and the name of the library folder counts as a folder above.
struct OutlineSearchTests {
    private static let tree = FolderNode.tree(fromFilePaths: [
        "2021/04/a.jpg", "2021/11/b.jpg", "2021/2021-11-10/c.jpg", "2021-04-04/d.jpg", "test/e.jpg", "Été/Écosse/f.jpg",
    ])

    private func outline(_ query: String, above: [String] = ["Jonna"]) -> String {
        func describe(_ nodes: [FolderNode]) -> String {
            nodes.map { $0.children.isEmpty ? $0.name : "\($0.name) [\(describe($0.children))]" }.joined(separator: ", ")
        }
        return describe(OutlineSearch.filter(Self.tree, by: query, above: above, title: \.name, children: \.children, isPickable: { _ in true },
                                             rebuilt: { node, kept in FolderNode(path: node.path, children: kept) }))
    }

    @Test func aFolderIsFoundByItsNameOrTheNamesAboveIt() {
        #expect(outline("") == "2021 [04, 11, 2021-11-10], 2021-04-04, Été [Écosse], test")
        #expect(outline("11") == "2021 [11, 2021-11-10]")
        #expect(outline("2021 04") == "2021 [04], 2021-04-04")
        #expect(outline("ecosse") == "Été [Écosse]")
        #expect(outline("ete") == "Été [Écosse]", "a name that answers keeps everything under it")
        #expect(outline("jonna 11") == "2021 [11, 2021-11-10]", "the library folder's name counts")
        #expect(outline("lapland").isEmpty)
    }
}
