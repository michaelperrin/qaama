import Foundation

/// Cuts an outline down to what a search field above it finds: the albums of the Photos library
/// (Filter Albums), the folders on disk and their subfolders (Filter Folders).
///
/// Text is compared as in every other search (`SearchText`): without case or accents, by any part
/// of a word. A node is kept when it can be picked and every word typed is in its name or in the
/// name of a node it is in, so "2021 avril" finds the folder "Avril" of "2021"; and a node holding
/// a kept one is kept too, to show where it is. A name that answers keeps everything under it,
/// whose names are under it too.
public nonisolated enum OutlineSearch {
    /// The nodes answering `query`, in their order and in the nodes they are in, each rebuilt by
    /// `rebuilt` with the children kept (empty for a leaf, or a node kept for its own name whose
    /// children were all left out, which can't happen: they are under its name). The whole outline
    /// when nothing is typed. `above` is the name of what holds the outline, if it counts.
    public static func filter<Node>(_ nodes: [Node], by query: String, above: [String] = [], title: (Node) -> String,
                                    children: (Node) -> [Node]?, isPickable: (Node) -> Bool,
                                    rebuilt: (Node, [Node]) -> Node) -> [Node]
    {
        let words = SearchText.words(in: query)
        guard !words.isEmpty else { return nodes }
        func filter(_ nodes: [Node], in path: String) -> [Node] {
            nodes.compactMap { node in
                let own = path + SearchText.fold(title(node))
                let kept = children(node).map { filter($0, in: own + "\n") } ?? []
                guard !kept.isEmpty || isPickable(node) && words.allSatisfy(own.contains) else { return nil }
                return rebuilt(node, kept)
            }
        }
        return filter(nodes, in: above.map { SearchText.fold($0) + "\n" }.joined())
    }
}
