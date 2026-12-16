import Foundation
@testable import LibraryKit

/// Albums and folders in memory, standing in for PhotoKit. Like Photos, it never gives an identifier
/// twice: an album created again is a new one.
actor FakeAlbumLibrary: PhotosAlbumLibrary {
    private(set) var albums: [String: PhotosAlbumContent] = [:]
    /// Folders by identifier, with their parent's.
    private(set) var folders: [String: (title: String, parentID: String?)] = [:]
    /// What each folder holds (nil: the top level), in the user's order.
    private var order: [String?: [String]] = [:]
    private var counter = 0
    /// Every change made, in order, to check that undos and redos don't overtake each other.
    private(set) var journal: [String] = []

    private func nextID(_ prefix: String) -> String {
        counter += 1
        return "\(prefix)-\(counter)"
    }

    /// The only album with this title; nil when there is none or several.
    func albumID(titled title: String) -> String? {
        let matches = albums.filter { $0.value.title == title }
        return matches.count == 1 ? matches.first?.key : nil
    }

    func assetIDs(inAlbum id: String) -> [String]? {
        albums[id]?.assetIDs
    }

    /// The albums and folders a folder holds (nil: the top level), in order.
    func children(of folderID: String?) -> [String] {
        order[folderID] ?? []
    }

    private func parent(of id: String) -> String?? {
        if let album = albums[id] {
            return .some(album.folderID)
        }
        if let folder = folders[id] {
            return .some(folder.parentID)
        }
        return nil
    }

    // MARK: - PhotosAlbumLibrary

    func createAlbum(_ content: PhotosAlbumContent) throws -> String {
        if let folderID = content.folderID, folders[folderID] == nil {
            throw PhotosAlbumError.folderUnavailable
        }
        let id = nextID("album")
        albums[id] = content
        order[content.folderID, default: []].append(id)
        journal.append("create \(id)")
        return id
    }

    func createFolder(titled title: String, inFolder parentID: String?) throws -> String {
        if let parentID, folders[parentID] == nil {
            throw PhotosAlbumError.folderUnavailable
        }
        let id = nextID("folder")
        folders[id] = (title, parentID)
        order[parentID, default: []].append(id)
        journal.append("create \(id)")
        return id
    }

    func albumContent(id: String) throws -> PhotosAlbumContent {
        guard let content = albums[id] else { throw PhotosAlbumError.albumUnavailable }
        return content
    }

    func deleteAlbum(id: String) throws {
        guard let content = albums.removeValue(forKey: id) else { throw PhotosAlbumError.albumUnavailable }
        order[content.folderID]?.removeAll { $0 == id }
        journal.append("delete \(id)")
    }

    func deleteFolder(id: String) throws {
        guard let folder = folders[id] else { throw PhotosAlbumError.folderUnavailable }
        let isEmpty = !albums.values.contains { $0.folderID == id } && !folders.values.contains { $0.parentID == id }
        guard isEmpty else { throw PhotosAlbumError.folderNotEmpty }
        folders[id] = nil
        order[folder.parentID]?.removeAll { $0 == id }
        order[id] = nil
        journal.append("delete \(id)")
    }

    func rename(_ id: String, to title: String) throws -> String {
        let previous: String
        if let album = albums[id] {
            previous = album.title
            albums[id]?.title = title
        } else if let folder = folders[id] {
            previous = folder.title
            folders[id]?.title = title
        } else {
            throw PhotosAlbumError.albumUnavailable
        }
        journal.append("rename \(id)")
        return previous
    }

    func add(_ assetIDs: [String], toAlbum id: String) throws -> [String] {
        guard var content = albums[id] else { throw PhotosAlbumError.albumUnavailable }
        let added = assetIDs.filter { !content.assetIDs.contains($0) }
        content.assetIDs += added
        albums[id] = content
        journal.append("add \(added.count) to \(id)")
        return added
    }

    func remove(_ assetIDs: [String], fromAlbum id: String) throws -> [String] {
        guard var content = albums[id] else { throw PhotosAlbumError.albumUnavailable }
        let removed = assetIDs.filter { content.assetIDs.contains($0) }
        content.assetIDs.removeAll { removed.contains($0) }
        albums[id] = content
        journal.append("remove \(removed.count) from \(id)")
        return removed
    }

    func move(_ id: String, to place: PhotosAlbumPlace) throws -> PhotosAlbumPlace {
        guard case let .some(oldParent) = parent(of: id) else { throw PhotosAlbumError.albumUnavailable }
        if let folderID = place.folderID, folders[folderID] == nil {
            throw PhotosAlbumError.folderUnavailable
        }
        var ancestor = place.folderID
        while let folder = ancestor {
            guard folder != id else { throw PhotosAlbumError.folderIntoItself }
            ancestor = folders[folder]?.parentID
        }
        var siblings = order[oldParent] ?? []
        guard let oldIndex = siblings.firstIndex(of: id) else { throw PhotosAlbumError.albumUnavailable }
        let previous = PhotosAlbumPlace(folderID: oldParent, nextID: siblings.dropFirst(oldIndex + 1).first)
        siblings.remove(at: oldIndex)
        order[oldParent] = siblings
        var destination = order[place.folderID] ?? []
        let index = place.nextID.flatMap { destination.firstIndex(of: $0) } ?? destination.count
        destination.insert(id, at: index)
        order[place.folderID] = destination
        if albums[id] != nil {
            albums[id]?.folderID = place.folderID
        } else {
            folders[id]?.parentID = place.folderID
        }
        journal.append("move \(id)")
        return previous
    }
}
