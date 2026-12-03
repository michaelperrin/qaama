import Foundation
import OSLog

/// The folders the user added, with the bookmark that is the only way back to each in the sandbox.
///
/// Kept in a JSON file of the app's Application Support folder: user data, which no folder on disk
/// says, unlike the catalog. The catalog can be erased and rebuilt from the folders and their
/// sidecars (a development build that meets a newer schema erased it once, folders included); this
/// list is what it is rebuilt from. The catalog keeps a row per folder too, which its items hang on
/// (`LibraryCatalog.load()` puts it back when it is gone).
public final class FolderList {
    private let fileURL: URL?
    /// The list when it is kept in memory (tests, previews); nil until something is saved.
    private var inMemory: [CatalogFolder]?
    private let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "FolderList")

    /// `fileURL` is where the list is kept; nil keeps it in memory.
    public init(fileURL: URL? = nil) {
        self.fileURL = fileURL
    }

    public static func defaultURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Folders.json")
    }

    /// The folders saved, in the order they were saved; nil when no list was ever saved, which is
    /// not the same as an empty one: the folders are then taken from the catalog, once. A file that
    /// can't be read gives nil too, and is left as it is until the next save.
    public func load() async -> [CatalogFolder]? {
        guard let fileURL else { return inMemory }
        let read = await Task.detached { () -> Result<[CatalogFolder]?, Error> in
            guard FileManager.default.fileExists(atPath: fileURL.path(percentEncoded: false)) else { return .success(nil) }
            return Result { try JSONDecoder().decode([CatalogFolder].self, from: Data(contentsOf: fileURL)) }
        }.value
        switch read {
        case let .success(folders):
            logger.notice("Loaded \(folders?.count ?? 0) folders")
            return folders
        case let .failure(error):
            logger.error("Couldn't read the folders: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Replaces the list. What only the catalog cares about (when a folder was last scanned) is left out.
    public func save(_ folders: [CatalogFolder]) async {
        let folders = folders.map { folder in
            var saved = folder
            saved.lastScan = nil
            return saved
        }
        guard let fileURL else {
            inMemory = folders
            return
        }
        let logger = logger
        await Task.detached {
            do {
                try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(folders).write(to: fileURL, options: .atomic)
            } catch {
                logger.error("Couldn't save the folders: \(error.localizedDescription, privacy: .public)")
            }
        }.value
    }
}
