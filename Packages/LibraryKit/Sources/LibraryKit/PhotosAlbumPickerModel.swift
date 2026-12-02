import Foundation
import Observation

/// Choosing an album in its hierarchy, by opening its folders or by typing part of its name: the
/// rows shown, which folders are open, and the row Return acts on, which the arrow keys move. The
/// view only draws it.
///
/// While nothing is typed, the hierarchy shows as the sidebar does, its folders closed until opened.
/// Typing cuts it down to the albums found (`PhotosAlbumSearch.tree(_:filteredBy:)`), every folder
/// left open for the time of the search, and highlights the best match; clearing the field puts the
/// folders back as they were, with the highlighted album shown in its own.
///
/// The albums are those of the hierarchy handed in: a search is short-lived, and doesn't follow the
/// changes made to the library while it is open.
@Observable
public final class PhotosAlbumPickerModel {
    /// A line of the list: an album or a folder, at its depth in the hierarchy.
    public struct Row: Hashable, Sendable, Identifiable {
        public enum Kind: Hashable, Sendable {
            case album(PhotosAlbum)
            /// `isEmpty` when it holds nothing to show: no disclosure then.
            case folder(title: String, isExpanded: Bool, isEmpty: Bool)
        }

        public let id: String
        public let kind: Kind
        /// The titles of the folders it is in, outermost first; empty at the top level.
        public let folders: [String]
        /// The folder it is in; nil at the top level.
        public let parentID: String?

        public var depth: Int {
            folders.count
        }

        public var title: String {
            switch kind {
            case let .album(album): album.title
            case let .folder(title, _, _): title
            }
        }
    }

    public var query = "" {
        didSet {
            if query != oldValue {
                refresh(wasSearching: Self.isSearch(oldValue))
            }
        }
    }

    /// The rows shown, top to bottom: the open folders' contents under them.
    public private(set) var rows: [Row] = []
    /// The row Return acts on: the best match while searching, until the arrow keys move it. Nil
    /// when nothing is shown.
    public private(set) var highlightedID: String?
    /// How many albums there are to choose from.
    public let albumCount: Int

    /// The whole hierarchy, without the album left out.
    private let tree: [PhotosAlbumNode]
    /// What the rows show: the whole hierarchy, or the part a search found.
    private var shownTree: [PhotosAlbumNode]
    private var expandedIDs: Set<String> = []
    /// The folders open before a search began, put back when it ends.
    private var browsingExpandedIDs: Set<String> = []
    private let search: PhotosAlbumSearch

    /// `excludedID` leaves one album out: the one on screen, which adding to makes no sense.
    public init(tree: [PhotosAlbumNode], excluding excludedID: PhotosAlbum.ID? = nil) {
        self.tree = Self.removing(excludedID, from: tree)
        shownTree = self.tree
        search = PhotosAlbumSearch(tree: tree, excluding: excludedID)
        albumCount = search.count
        rebuildRows()
        highlightedID = rows.first?.id
    }

    /// The album Return adds to; nil when a folder is highlighted, or nothing.
    public var highlighted: PhotosAlbum? {
        guard case let .album(album) = highlightedRow?.kind else { return nil }
        return album
    }

    /// Whether something is typed: the rows are then what it finds.
    public var isSearching: Bool {
        Self.isSearch(query)
    }

    /// Moves the highlight down (positive) or up the rows, stopping at both ends.
    public func moveHighlight(by offset: Int) {
        guard !rows.isEmpty else { return }
        guard let index = highlightedIndex else {
            highlightedID = rows.first?.id
            return
        }
        highlightedID = rows[min(max(index + offset, 0), rows.count - 1)].id
    }

    /// Highlights a row shown, as a click does.
    public func highlight(_ id: String) {
        if rows.contains(where: { $0.id == id }) {
            highlightedID = id
        }
    }

    /// The right arrow, as in an outline: opens the highlighted folder, or goes to its first row
    /// once it is open.
    public func expandHighlighted() {
        guard let index = highlightedIndex, case let .folder(_, isExpanded, isEmpty) = rows[index].kind, !isEmpty else { return }
        if isExpanded {
            highlightedID = rows[index + 1].id
        } else {
            setExpanded(rows[index].id, true)
        }
    }

    /// The left arrow, as in an outline: closes the highlighted folder, or goes to the folder the
    /// highlighted row is in.
    public func collapseHighlighted() {
        guard let row = highlightedRow else { return }
        if case .folder(_, true, false) = row.kind {
            setExpanded(row.id, false)
        } else if let parentID = row.parentID {
            highlightedID = parentID
        }
    }

    /// Return: the highlighted album, to add to; a highlighted folder opens or closes instead.
    public func activateHighlighted() -> PhotosAlbum? {
        if let album = highlighted {
            return album
        }
        if let row = highlightedRow {
            toggle(row.id)
        }
        return nil
    }

    /// Opens or closes a folder, highlighting it when that hides the highlighted row.
    public func toggle(_ folderID: String) {
        setExpanded(folderID, !expandedIDs.contains(folderID))
    }

    private var highlightedIndex: Int? {
        rows.firstIndex { $0.id == highlightedID }
    }

    private var highlightedRow: Row? {
        highlightedIndex.map { rows[$0] }
    }

    private func setExpanded(_ folderID: String, _ isExpanded: Bool) {
        if isExpanded {
            expandedIDs.insert(folderID)
        } else {
            expandedIDs.remove(folderID)
        }
        rebuildRows()
        if highlightedIndex == nil {
            highlightedID = folderID
        }
    }

    private func refresh(wasSearching: Bool) {
        if isSearching {
            if !wasSearching {
                browsingExpandedIDs = expandedIDs
            }
            shownTree = PhotosAlbumSearch.tree(tree, filteredBy: query)
            expandedIDs = PhotosAlbumSearch.folderIDs(in: shownTree)
            rebuildRows()
            highlightedID = search.matches(for: query).first?.id
        } else {
            shownTree = tree
            expandedIDs = browsingExpandedIDs.union(Self.folderIDs(holding: highlightedID, in: tree))
            rebuildRows()
            if highlightedIndex == nil {
                highlightedID = rows.first?.id
            }
        }
    }

    private func rebuildRows() {
        var rows: [Row] = []
        func add(_ nodes: [PhotosAlbumNode], in folders: [String], parentID: String?) {
            for node in nodes {
                switch node {
                case let .album(album):
                    rows.append(Row(id: album.id, kind: .album(album), folders: folders, parentID: parentID))
                case let .folder(id, title, children):
                    let isExpanded = expandedIDs.contains(id) && !children.isEmpty
                    rows.append(Row(id: id, kind: .folder(title: title, isExpanded: isExpanded, isEmpty: children.isEmpty),
                                    folders: folders, parentID: parentID))
                    if isExpanded {
                        add(children, in: folders + [title], parentID: id)
                    }
                }
            }
        }
        add(shownTree, in: [], parentID: nil)
        self.rows = rows
    }

    private static func isSearch(_ query: String) -> Bool {
        !SearchText.words(in: query).isEmpty
    }

    /// The folders a node is in, at any depth; none when it isn't in the tree.
    private static func folderIDs(holding id: String?, in tree: [PhotosAlbumNode]) -> Set<String> {
        guard let id else { return [] }
        func path(in nodes: [PhotosAlbumNode]) -> [String]? {
            for node in nodes {
                if node.id == id {
                    return []
                }
                if case let .folder(folderID, _, children) = node, let inner = path(in: children) {
                    return [folderID] + inner
                }
            }
            return nil
        }
        return Set(path(in: tree) ?? [])
    }

    private static func removing(_ albumID: PhotosAlbum.ID?, from tree: [PhotosAlbumNode]) -> [PhotosAlbumNode] {
        guard let albumID else { return tree }
        return tree.compactMap { node in
            switch node {
            case let .album(album): album.id == albumID ? nil : node
            case let .folder(id, title, children): .folder(id: id, title: title, children: removing(albumID, from: children))
            }
        }
    }
}
