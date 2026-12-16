import Foundation

/// A subfolder of a folder on disk renamed, by its path from the folder's root before and after:
/// what names a subfolder by its path (a selection, an open row of the sidebar) follows it with
/// `path(after:)`. Each rename is a new value, so the same one undone and redone is told every time.
public nonisolated struct FolderRename: Hashable, Sendable {
    public let folderID: UUID
    public let from: String
    public let to: String
    private let serial = UUID()

    public init(folderID: UUID, from: String, to: String) {
        self.folderID = folderID
        self.from = from
        self.to = to
    }

    /// Where a subfolder of the same folder is after the rename: the renamed one, or one inside it,
    /// gets the new path; any other keeps its own.
    public func path(after path: String) -> String {
        if path == from {
            return to
        }
        if path.hasPrefix(from + "/") {
            return to + path.dropFirst(from.count)
        }
        return path
    }

    /// The selection after the rename: a subfolder of this folder follows it, anything else is left as it is.
    public func selection(after selection: LibrarySelection) -> LibrarySelection {
        if case let .subfolder(id, path) = selection, id == folderID {
            return .subfolder(id, self.path(after: path))
        }
        return selection
    }
}
