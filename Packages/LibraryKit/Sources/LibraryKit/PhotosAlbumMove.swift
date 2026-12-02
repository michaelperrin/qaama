import Foundation

/// An album or a folder moved to another place among the albums, as the sidebar asks for it: dropped
/// between two rows of a folder, or on the row of a folder.
public nonisolated struct PhotosAlbumMove: Hashable, Sendable {
    /// The album or folder moved.
    public let id: String
    /// Whether it is a folder, for the name of the undo.
    public let isFolder: Bool
    /// Where it goes.
    public let place: PhotosAlbumPlace

    public init(id: String, isFolder: Bool, place: PhotosAlbumPlace) {
        self.id = id
        self.isFolder = isFolder
        self.place = place
    }

    /// The move made by dropping an album or a folder in another folder (nil: the top level) of
    /// `tree`: at `index` among the rows that folder shows, or on the folder's row (`index` nil),
    /// which puts it last. Nil when the drop would change nothing, when a folder would go inside
    /// itself, or when either isn't in the tree any more.
    public static func dropping(_ id: String, into folderID: String?, at index: Int?, in tree: [PhotosAlbumNode]) -> Self? {
        guard let (node, current) = locate(id, in: tree, folderID: nil) else { return nil }
        guard let siblings = children(of: folderID, in: tree) else { return nil }
        if let folderID, folderID == id || node.contains(folderID) {
            return nil
        }
        let place: PhotosAlbumPlace
        if let index {
            // The row it is dropped before; not itself, which leaves it where it is.
            let next = siblings.dropFirst(max(index, 0)).first { $0.id != id }?.id
            place = PhotosAlbumPlace(folderID: folderID, nextID: next)
        } else {
            // Dropped on the folder that already holds it: it stays where it is in it.
            guard current.folderID != folderID else { return nil }
            place = PhotosAlbumPlace(folderID: folderID, nextID: nil)
        }
        guard place != current else { return nil }
        return Self(id: id, isFolder: node.children != nil, place: place)
    }

    /// A node and its place, searched for in `nodes`, which `folderID` holds.
    private static func locate(_ id: String, in nodes: [PhotosAlbumNode], folderID: String?) -> (PhotosAlbumNode, PhotosAlbumPlace)? {
        for (index, node) in nodes.enumerated() {
            if node.id == id {
                return (node, PhotosAlbumPlace(folderID: folderID, nextID: nodes.dropFirst(index + 1).first?.id))
            }
            if let children = node.children, let found = locate(id, in: children, folderID: node.id) {
                return found
            }
        }
        return nil
    }

    /// What a folder holds; the top level for nil, and nil for a folder that isn't in the tree.
    private static func children(of folderID: String?, in nodes: [PhotosAlbumNode]) -> [PhotosAlbumNode]? {
        guard let folderID else { return nodes }
        for node in nodes {
            guard let children = node.children else { continue }
            if node.id == folderID {
                return children
            }
            if let found = self.children(of: folderID, in: children) {
                return found
            }
        }
        return nil
    }
}

extension PhotosAlbumNode {
    /// Whether this folder holds the album or folder `id`, at any depth.
    nonisolated func contains(_ id: String) -> Bool {
        children?.contains { $0.id == id || $0.contains(id) } ?? false
    }
}
