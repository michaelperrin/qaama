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

    /// Titles of albums that stand for smart albums, which a folder snapshot refuses.
    private(set) var smartAlbumIDs: Set<String> = []

    func markSmart(_ id: String) {
        smartAlbumIDs.insert(id)
    }

    func folderSnapshot(id: String) throws -> PhotosAlbumFolderSnapshot {
        guard let folder = folders[id] else { throw PhotosAlbumError.folderUnavailable }
        let siblings = order[folder.parentID] ?? []
        let next = siblings.firstIndex(of: id).flatMap { siblings.dropFirst($0 + 1).first }
        return try PhotosAlbumFolderSnapshot(content: content(of: id, root: folder.title), place: PhotosAlbumPlace(folderID: folder.parentID, nextID: next))
    }

    private func content(of id: String, root: String) throws -> PhotosAlbumFolderContent {
        let children: [PhotosAlbumFolderContent.Child] = try (order[id] ?? []).map { child in
            if let album = albums[child] {
                guard !smartAlbumIDs.contains(child) else { throw PhotosAlbumError.cannotRestore(folder: root, album: album.title) }
                return .album(id: child, title: album.title, assetIDs: album.assetIDs)
            }
            return try .folder(content(of: child, root: root))
        }
        return PhotosAlbumFolderContent(id: id, title: folders[id]?.title ?? "", children: children)
    }

    func deleteFolderAndContents(id: String) throws {
        guard let folder = folders[id] else { throw PhotosAlbumError.folderUnavailable }
        func remove(_ id: String) {
            for child in order[id] ?? [] {
                if albums.removeValue(forKey: child) == nil {
                    remove(child)
                }
            }
            order[id] = nil
            folders[id] = nil
        }
        remove(id)
        order[folder.parentID]?.removeAll { $0 == id }
        journal.append("delete tree \(id)")
    }

    func restoreFolder(_ content: PhotosAlbumFolderContent, inFolder parentID: String?) throws -> [String: String] {
        if let parentID, folders[parentID] == nil {
            throw PhotosAlbumError.folderUnavailable
        }
        var ids: [String: String] = [:]
        func create(_ folder: PhotosAlbumFolderContent, in parent: String?) {
            let id = nextID("folder")
            ids[folder.id] = id
            folders[id] = (folder.title, parent)
            order[parent, default: []].append(id)
            for child in folder.children {
                switch child {
                case let .album(old, title, assetIDs):
                    let album = nextID("album")
                    ids[old] = album
                    albums[album] = PhotosAlbumContent(title: title, folderID: id, assetIDs: assetIDs)
                    order[id, default: []].append(album)
                case let .folder(inner):
                    create(inner, in: id)
                }
            }
        }
        create(content, in: parentID)
        journal.append("restore tree \(ids[content.id] ?? "")")
        return ids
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
