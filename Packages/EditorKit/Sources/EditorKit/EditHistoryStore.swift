import EditModel
import Foundation
import OSLog

/// The edit histories kept from one session to the next: one file per photo, named after the
/// photo's identifier, in a folder of the app's Application Support.
///
/// User data of this Mac, like the Photos trash: the history is no part of the edit (resetting a
/// photo removes its recipe, and that is when its history is wanted), and too heavy for the
/// sidecar, which is rewritten at every save and read by every scan. An actor: reads and writes
/// happen off the main actor, one at a time.
public actor EditHistoryStore {
    /// The app's. Models and batch edits are given it by the app; without a store nothing is kept
    /// (tests, previews).
    public static let shared = EditHistoryStore(directory: defaultDirectory())

    private let directory: URL
    private let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "EditHistoryStore")

    public init(directory: URL) {
        self.directory = directory
    }

    public static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("History", isDirectory: true)
    }

    /// The steps kept of a photo, oldest first; none when nothing was kept, or when the file is in
    /// a format no longer read (no backward compatibility while the recipe's is young).
    public func entries(for assetID: String) -> [EditHistoryEntry] {
        guard let data = try? Data(contentsOf: url(for: assetID)) else { return [] }
        do {
            return try Self.decode(data)
        } catch {
            logger.error("Unreadable history of \(assetID, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    /// Replaces what is kept of a photo by `entries`, merged and trimmed (`EditHistoryLog.kept`).
    public func write(_ entries: [EditHistoryEntry], for assetID: String) {
        let url = url(for: assetID)
        let kept = EditHistoryLog.kept(entries)
        do {
            guard !kept.isEmpty else {
                if FileManager.default.fileExists(atPath: url.path) {
                    try FileManager.default.removeItem(at: url)
                }
                return
            }
            let start = ContinuousClock.now
            let data = try Self.encode(kept)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            logger.notice("Wrote \(kept.count) steps of \(assetID, privacy: .public), \(data.count) bytes, in \((ContinuousClock.now - start).formatted(.units(allowed: [.milliseconds])), privacy: .public)")
        } catch {
            logger.error("Couldn't write the history of \(assetID, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Adds a step made outside the editor (pasted adjustments, a rotation from the grid), which
    /// took the photo from `previous` to the step's recipe.
    public func record(_ entry: EditHistoryEntry, after previous: EditRecipe, for assetID: String) {
        write(EditHistoryLog.starting(entries(for: assetID), at: previous, date: entry.date) + [entry], for: assetID)
    }

    /// Takes a step back out: the change it recorded was undone.
    public func remove(_ id: EditHistoryEntry.ID, for assetID: String) {
        let entries = entries(for: assetID)
        guard entries.contains(where: { $0.id == id }) else { return }
        write(entries.filter { $0.id != id }, for: assetID)
    }

    private func url(for assetID: String) -> URL {
        // Photos identifiers hold slashes.
        directory.appendingPathComponent(JSONFileFolder.fileSafe(assetID)).appendingPathExtension("history")
    }

    // MARK: - Format

    /// Compressed: what is left of a recipe once its paths are apart (`PathPooledDocument`) mostly
    /// repeats the recipe of the step before.
    static func encode(_ entries: [EditHistoryEntry]) throws -> Data {
        try (PathPooledDocument.data(for: entries) as NSData).compressed(using: .lzfse) as Data
    }

    static func decode(_ data: Data) throws -> [EditHistoryEntry] {
        try PathPooledDocument.entries(from: (data as NSData).decompressed(using: .lzfse) as Data)
    }
}
