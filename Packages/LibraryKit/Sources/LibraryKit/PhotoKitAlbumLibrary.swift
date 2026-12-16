import Foundation
import os
import OSLog
import Photos

/// Album management in the Apple Photos library, through PhotoKit change requests. Albums are lists of
/// references: none of this touches a photo or its original.
public nonisolated struct PhotoKitAlbumLibrary: PhotosAlbumLibrary {
    private static let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "PhotoKitAlbumLibrary")

    public init() {}

    public func createAlbum(_ content: PhotosAlbumContent) async throws -> String {
        let folder = try content.folderID.map { try Self.folder($0, allowing: .addContent) }
        let assets = Self.assets(content.assetIDs)
        // The identifier is only known inside the change block, which PhotoKit runs on its own queue.
        let created = OSAllocatedUnfairLock<String?>(initialState: nil)
        try await Self.perform {
            let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: content.title)
            if !assets.isEmpty {
                request.addAssets(assets as NSArray)
            }
            let placeholder = request.placeholderForCreatedAssetCollection
            if let folder {
                PHCollectionListChangeRequest(for: folder)?.addChildCollections([placeholder] as NSArray)
            }
            created.withLock { $0 = placeholder.localIdentifier }
        }
        guard let id = created.withLock({ $0 }) else { throw PhotosAlbumError.changeFailed("no album was created") }
        Self.logger.notice("Created album \(id, privacy: .public) with \(assets.count) photos")
        return id
    }

    public func createFolder(titled title: String, inFolder parentID: String?) async throws -> String {
        let parent = try parentID.map { try Self.folder($0, allowing: .addContent) }
        let created = OSAllocatedUnfairLock<String?>(initialState: nil)
        try await Self.perform {
            let request = PHCollectionListChangeRequest.creationRequestForCollectionList(withTitle: title)
            let placeholder = request.placeholderForCreatedCollectionList
            if let parent {
                PHCollectionListChangeRequest(for: parent)?.addChildCollections([placeholder] as NSArray)
            }
            created.withLock { $0 = placeholder.localIdentifier }
        }
        guard let id = created.withLock({ $0 }) else { throw PhotosAlbumError.changeFailed("no folder was created") }
        Self.logger.notice("Created album folder \(id, privacy: .public)")
        return id
    }

    public func albumContent(id: String) async throws -> PhotosAlbumContent {
        let album = try Self.album(id)
        return PhotosAlbumContent(title: album.localizedTitle ?? "Album", folderID: Self.parentFolder(of: album)?.localIdentifier,
                                  assetIDs: Self.memberIDs(of: album))
    }

    public func deleteAlbum(id: String) async throws {
        let album = try Self.album(id, allowing: .delete)
        try await Self.perform {
            PHAssetCollectionChangeRequest.deleteAssetCollections([album] as NSArray)
        }
        Self.logger.notice("Deleted album \(id, privacy: .public)")
    }

    public func deleteFolder(id: String) async throws {
        let folder = try Self.folder(id, allowing: .delete)
        // Photos deletes a folder with everything in it: only an empty one goes.
        guard PHCollection.fetchCollections(in: folder, options: nil).count == 0 else { throw PhotosAlbumError.folderNotEmpty }
        try await Self.perform {
            PHCollectionListChangeRequest.deleteCollectionLists([folder] as NSArray)
        }
        Self.logger.notice("Deleted album folder \(id, privacy: .public)")
    }

    public func rename(_ id: String, to title: String) async throws -> String {
        let collection = try Self.collection(id)
        guard collection.canPerform(.rename) else { throw PhotosAlbumError.notAllowed(collection.localizedTitle ?? "Album") }
        let previous = collection.localizedTitle ?? ""
        guard previous != title else { return previous }
        // PhotoKit runs the change block once, on its own queue: a single hand-over.
        let handOver = UncheckedSendable(collection)
        try await Self.performRequest {
            switch handOver.value {
            case let album as PHAssetCollection:
                guard let request = PHAssetCollectionChangeRequest(for: album) else { return false }
                request.title = title
            case let folder as PHCollectionList:
                guard let request = PHCollectionListChangeRequest(for: folder) else { return false }
                request.title = title
            default:
                return false
            }
            return true
        }
        Self.logger.notice("Renamed \(id, privacy: .public)")
        return previous
    }

    public func folderSnapshot(id: String) async throws -> PhotosAlbumFolderSnapshot {
        let folder = try Self.folder(id, allowing: .delete)
        let parent = Self.parentFolder(of: folder)
        let siblings = Self.identifiers(of: Self.children(of: parent))
        let next = siblings.firstIndex(of: id).flatMap { siblings.dropFirst($0 + 1).first }
        return try PhotosAlbumFolderSnapshot(content: Self.content(of: folder, in: folder),
                                             place: PhotosAlbumPlace(folderID: parent?.localIdentifier, nextID: next))
    }

    public func deleteFolderAndContents(id: String) async throws {
        let folder = try Self.folder(id, allowing: .delete)
        var albums: [PHAssetCollection] = [], folders: [PHCollectionList] = [folder]
        Self.collect(in: folder, albums: &albums, folders: &folders)
        // Everything named, not only the folder: what Photos does with the albums of a folder deleted
        // alone isn't documented, and an album left behind would come back twice after an undo.
        // PhotoKit runs the change block once, on its own queue: a single hand-over.
        let handOver = UncheckedSendable((albums, folders))
        try await Self.perform {
            let (albums, folders) = handOver.value
            if !albums.isEmpty {
                PHAssetCollectionChangeRequest.deleteAssetCollections(albums as NSArray)
            }
            PHCollectionListChangeRequest.deleteCollectionLists(folders as NSArray)
        }
        Self.logger.notice("Deleted album folder \(id, privacy: .public) with \(albums.count) albums and \(folders.count - 1) folders")
    }

    public func restoreFolder(_ content: PhotosAlbumFolderContent, inFolder parentID: String?) async throws -> [String: String] {
        let parent = try parentID.map { try Self.folder($0, allowing: .addContent) }
        let created = OSAllocatedUnfairLock<[String: String]>(initialState: [:])
        let handOver = UncheckedSendable(parent)
        // One change for the whole tree: a creation request takes the placeholders of what goes in it.
        try await Self.perform {
            func create(_ folder: PhotosAlbumFolderContent) -> PHObjectPlaceholder {
                let request = PHCollectionListChangeRequest.creationRequestForCollectionList(withTitle: folder.title)
                var children: [PHObjectPlaceholder] = []
                for child in folder.children {
                    switch child {
                    case let .album(id, title, assetIDs):
                        let album = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
                        let assets = Self.assets(assetIDs)
                        if !assets.isEmpty {
                            album.addAssets(assets as NSArray)
                        }
                        let placeholder = album.placeholderForCreatedAssetCollection
                        created.withLock { $0[id] = placeholder.localIdentifier }
                        children.append(placeholder)
                    case let .folder(inner):
                        children.append(create(inner))
                    }
                }
                if !children.isEmpty {
                    request.addChildCollections(children as NSArray)
                }
                let placeholder = request.placeholderForCreatedCollectionList
                created.withLock { $0[folder.id] = placeholder.localIdentifier }
                return placeholder
            }
            let root = create(content)
            if let parent = handOver.value {
                PHCollectionListChangeRequest(for: parent)?.addChildCollections([root] as NSArray)
            }
        }
        let ids = created.withLock { $0 }
        guard ids[content.id] != nil else { throw PhotosAlbumError.changeFailed("no folder was created") }
        Self.logger.notice("Created album folder \(ids[content.id] ?? "", privacy: .public) again with \(content.albumCount) albums")
        return ids
    }

    public func add(_ assetIDs: [String], toAlbum id: String) async throws -> [String] {
        let album = try Self.album(id, allowing: .addContent)
        let members = Set(Self.memberIDs(of: album))
        let added = Self.assets(assetIDs.filter { !members.contains($0) })
        guard !added.isEmpty else { return [] }
        try await Self.perform {
            PHAssetCollectionChangeRequest(for: album)?.addAssets(added as NSArray)
        }
        Self.logger.notice("Added \(added.count) photos to album \(id, privacy: .public)")
        return added.map(\.localIdentifier)
    }

    public func remove(_ assetIDs: [String], fromAlbum id: String) async throws -> [String] {
        let album = try Self.album(id, allowing: .removeContent)
        let members = Set(Self.memberIDs(of: album))
        let removed = Self.assets(assetIDs.filter { members.contains($0) })
        guard !removed.isEmpty else { return [] }
        try await Self.perform {
            PHAssetCollectionChangeRequest(for: album)?.removeAssets(removed as NSArray)
        }
        Self.logger.notice("Removed \(removed.count) photos from album \(id, privacy: .public)")
        return removed.map(\.localIdentifier)
    }

    public func move(_ id: String, to place: PhotosAlbumPlace) async throws -> PhotosAlbumPlace {
        let collection = try Self.collection(id)
        let oldParent = Self.parentFolder(of: collection)
        let oldChildren = Self.children(of: oldParent)
        let oldIDs = Self.identifiers(of: oldChildren)
        guard let oldIndex = oldIDs.firstIndex(of: id) else { throw PhotosAlbumError.albumUnavailable }
        let previous = PhotosAlbumPlace(folderID: oldParent?.localIdentifier, nextID: oldIDs.dropFirst(oldIndex + 1).first)

        let newParent = try place.folderID.map { try Self.folder($0, allowing: .addContent) }
        // Photos would refuse it too, but without saying why.
        var ancestor = newParent
        while let folder = ancestor {
            guard folder.localIdentifier != id else { throw PhotosAlbumError.folderIntoItself }
            ancestor = Self.parentFolder(of: folder)
        }

        if newParent?.localIdentifier == oldParent?.localIdentifier {
            try Self.check(oldParent, allowing: .rearrangeContent)
            // A neighbor that isn't in the folder (any more) leaves the move for the end.
            let index = place.nextID.flatMap { oldIDs.firstIndex(of: $0) } ?? oldIDs.count
            guard index != oldIndex, index != oldIndex + 1 else { return previous }
            // The destination counts once the collection is out of the list (PhotoKit's rule).
            let destination = index > oldIndex ? index - 1 : index
            // PhotoKit runs the change block once, on its own queue: a single hand-over.
            let children = UncheckedSendable(oldChildren), parent = UncheckedSendable(oldParent)
            try await Self.performRequest {
                Self.changeRequest(for: parent.value, children: children.value)
                    .map { $0.moveChildCollections(at: IndexSet(integer: oldIndex), to: destination) } != nil
            }
        } else {
            try Self.check(oldParent, allowing: .removeContent)
            try Self.check(newParent, allowing: .addContent)
            let newChildren = Self.children(of: newParent)
            let newIDs = Self.identifiers(of: newChildren)
            let index = place.nextID.flatMap { newIDs.firstIndex(of: $0) } ?? newIDs.count
            // A collection has one parent: joining the new one takes it out of the old one. It isn't
            // asked to leave the old one as well: the root folder refuses `removeContent` (seen on a
            // real library), and both requests in one change would leave it without a parent if
            // Photos applied the removal last.
            // PhotoKit runs the change block once, on its own queue: a single hand-over.
            let handOver = UncheckedSendable((collection, newParent, newChildren))
            try await Self.performRequest {
                let (collection, newParent, newChildren) = handOver.value
                return Self.changeRequest(for: newParent, children: newChildren)
                    .map { $0.insertChildCollections([collection] as NSArray, at: IndexSet(integer: index)) } != nil
            }
        }
        let now = Self.parentFolder(of: collection)?.localIdentifier
        guard now == place.folderID else {
            Self.logger.error("Moving \(id, privacy: .public) left it in \(now ?? "the top level", privacy: .public)")
            throw PhotosAlbumError.changeFailed("the album stayed where it was")
        }
        Self.logger.notice("Moved \(id, privacy: .public) into \(now ?? "the top level", privacy: .public), before \(place.nextID ?? "nothing", privacy: .public)")
        return previous
    }

    // MARK: - Private

    /// Runs a change block (on PhotoKit's own queue) and reports its failure as an album error.
    private static func perform(_ changes: @escaping @Sendable () -> Void) async throws {
        do {
            try await PHPhotoLibrary.shared().performChanges(changes)
        } catch {
            logger.error("Album change failed: \(error.localizedDescription, privacy: .public)")
            throw PhotosAlbumError.changeFailed(error.localizedDescription)
        }
    }

    /// Runs a change block that makes one change request, and reports a request PhotoKit didn't give
    /// (nil when the folder refuses the change) as a failure rather than a change silently not made.
    private static func performRequest(_ request: @escaping @Sendable () -> Bool) async throws {
        let made = OSAllocatedUnfairLock(initialState: false)
        try await perform {
            let isMade = request()
            made.withLock { $0 = isMade }
        }
        guard made.withLock({ $0 }) else {
            logger.error("Photos gave no change request")
            throw PhotosAlbumError.changeFailed("Photos refused the change")
        }
    }

    /// The album behind an identifier, checked for the operation about to be asked of it: a change
    /// request for an album that refuses it is nil, and the change would silently do nothing.
    private static func album(_ id: String, allowing operation: PHCollectionEditOperation? = nil) throws -> PHAssetCollection {
        guard let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject else {
            throw PhotosAlbumError.albumUnavailable
        }
        if let operation, !album.canPerform(operation) {
            throw PhotosAlbumError.notAllowed(album.localizedTitle ?? "Album")
        }
        return album
    }

    private static func folder(_ id: String, allowing operation: PHCollectionEditOperation) throws -> PHCollectionList {
        guard let folder = PHCollectionList.fetchCollectionLists(withLocalIdentifiers: [id], options: nil).firstObject else {
            throw PhotosAlbumError.folderUnavailable
        }
        guard folder.canPerform(operation) else {
            throw PhotosAlbumError.notAllowed(folder.localizedTitle ?? "Folder")
        }
        return folder
    }

    /// An album or a folder of albums.
    private static func collection(_ id: String) throws -> PHCollection {
        if let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject {
            return album
        }
        if let folder = PHCollectionList.fetchCollectionLists(withLocalIdentifiers: [id], options: nil).firstObject {
            return folder
        }
        throw PhotosAlbumError.albumUnavailable
    }

    /// What a folder holds, at any depth; `root` is the folder deleted, named when a smart album
    /// makes it impossible to bring back.
    private static func content(of folder: PHCollectionList, in root: PHCollectionList) throws -> PhotosAlbumFolderContent {
        var children: [PhotosAlbumFolderContent.Child] = []
        var failure: PhotosAlbumError?
        PHCollection.fetchCollections(in: folder, options: nil).enumerateObjects { collection, _, stop in
            do {
                if let album = collection as? PHAssetCollection {
                    // A smart album keeps rules PhotoKit can't write: created again, it would be a plain album.
                    guard album.assetCollectionType == .album else {
                        throw PhotosAlbumError.cannotRestore(folder: root.localizedTitle ?? "Folder", album: album.localizedTitle ?? "Album")
                    }
                    children.append(.album(id: album.localIdentifier, title: album.localizedTitle ?? "Album", assetIDs: memberIDs(of: album)))
                } else if let inner = collection as? PHCollectionList {
                    try children.append(.folder(content(of: inner, in: root)))
                }
            } catch {
                failure = error as? PhotosAlbumError ?? .changeFailed(error.localizedDescription)
                stop.pointee = true
            }
        }
        if let failure {
            throw failure
        }
        return PhotosAlbumFolderContent(id: folder.localIdentifier, title: folder.localizedTitle ?? "Folder", children: children)
    }

    /// Every album and folder inside a folder, at any depth.
    private static func collect(in folder: PHCollectionList, albums: inout [PHAssetCollection], folders: inout [PHCollectionList]) {
        var inner: [PHCollectionList] = [], found: [PHAssetCollection] = []
        PHCollection.fetchCollections(in: folder, options: nil).enumerateObjects { collection, _, _ in
            if let album = collection as? PHAssetCollection {
                found.append(album)
            } else if let list = collection as? PHCollectionList {
                inner.append(list)
            }
        }
        albums += found
        for list in inner {
            folders.append(list)
            collect(in: list, albums: &albums, folders: &folders)
        }
    }

    /// The user folder holding a collection; nil at the top level. The library's root folder, which
    /// holds the top level, and the other lists a collection may belong to don't count.
    private static func parentFolder(of collection: PHCollection) -> PHCollectionList? {
        var parent: PHCollectionList?
        PHCollectionList.fetchCollectionListsContaining(collection, options: nil).enumerateObjects { list, _, stop in
            if list.collectionListType == .folder, list.collectionListSubtype != .rootFolder {
                parent = list
                stop.pointee = true
            }
        }
        return parent
    }

    /// What a folder holds, or the top level, in the user's order.
    private static func children(of folder: PHCollectionList?) -> PHFetchResult<PHCollection> {
        folder.map { PHCollection.fetchCollections(in: $0, options: nil) } ?? PHCollection.fetchTopLevelUserCollections(with: nil)
    }

    private static func identifiers(of collections: PHFetchResult<PHCollection>) -> [String] {
        var ids: [String] = []
        collections.enumerateObjects { collection, _, _ in
            ids.append(collection.localIdentifier)
        }
        return ids
    }

    /// A request on what a folder, or the top level, holds, by index in `children`; only inside a change block.
    private static func changeRequest(for folder: PHCollectionList?, children: PHFetchResult<PHCollection>) -> PHCollectionListChangeRequest? {
        if let folder {
            return PHCollectionListChangeRequest(for: folder, childCollections: children)
        }
        return PHCollectionListChangeRequest(forTopLevelCollectionListUserCollections: children)
    }

    /// Checks that a user folder allows a change, to name it when it doesn't (a synced folder). The top
    /// level isn't checked: its root folder refuses `removeContent` though albums leave it, and the
    /// request for it is documented to add, remove and rearrange; `performRequest` tells a refusal.
    private static func check(_ folder: PHCollectionList?, allowing operation: PHCollectionEditOperation) throws {
        if let folder, !folder.canPerform(operation) {
            throw PhotosAlbumError.notAllowed(folder.localizedTitle ?? "Folder")
        }
    }

    /// The assets behind identifiers, in the order given; a fetch by identifier promises no order.
    private static func assets(_ ids: [String]) -> [PHAsset] {
        guard !ids.isEmpty else { return [] }
        var byID: [String: PHAsset] = [:]
        PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).enumerateObjects { asset, _, _ in
            byID[asset.localIdentifier] = asset
        }
        return ids.compactMap { byID.removeValue(forKey: $0) }
    }

    /// The photos of an album in the album's own order.
    private static func memberIDs(of album: PHAssetCollection) -> [String] {
        var ids: [String] = []
        PHAsset.fetchAssets(in: album, options: nil).enumerateObjects { asset, _, _ in
            ids.append(asset.localIdentifier)
        }
        return ids
    }
}
