import Foundation
import LibraryKit
import OSLog
import RenderEngine

/// The file a photo dragged out of Qaama becomes (to the Finder, a message, a mail), as Photos does:
/// the original, untouched, when the photo has no edit and isn't a RAW; else its edit (a RAW's
/// default development without one) rendered at full size as a JPEG, metadata and the library's corrections kept, under the original's name. Fixed settings
/// rather than the export window's: those may hold a frame, a watermark or a reduced size the user
/// would not expect on a drag.
///
/// Each file goes into a folder of its own under `folder`, so two photos of the same name never
/// meet; the receiving app copies it, and folders older than `lifetime` are removed when the next
/// one is written.
public nonisolated enum DraggedPhotoFile {
    private static let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "DraggedPhotoFile")

    /// JPEG at the export's default quality, the photo's full size, every metadata kept.
    public static let settings = ExportSettings(format: .jpeg, size: .original, metadata: .keep)

    /// Where dragged files wait for the app that takes them.
    public static let defaultFolder = FileManager.default.temporaryDirectory.appendingPathComponent("Dragged Photos", isDirectory: true)

    /// How long a file is kept for the app that receives it to copy it.
    static let lifetime: Duration = .seconds(3600)

    /// The file for a photo of `source`: its render when it has an edit or is a RAW (which few apps
    /// read; Photos gives a JPEG of an unedited RAW too), else its original.
    @MainActor
    public static func write(_ asset: LibraryAsset, of source: any LibrarySource, into folder: URL = defaultFolder) async throws -> URL {
        if asset.hasEdit || asset.isRAW {
            return try await write(ExportItem.make(for: asset, in: source), into: folder)
        }
        let directory = try await Task.detached { try makeDirectory(in: folder) }.value
        let url = try await source.writeOriginal(of: asset, into: directory)
        logger.notice("Wrote the original of a dragged photo, \(url.lastPathComponent, privacy: .public)")
        return url
    }

    /// Renders and writes the photo; returns the file's URL.
    @MainActor
    public static func write(_ item: ExportItem, into folder: URL = defaultFolder) async throws -> URL {
        let clock = ContinuousClock()
        let start = clock.now
        let name = await item.name()
        let input = try await item.load()
        let data = try await Task.detached(priority: .userInitiated) { try await ExportRenderer.export(input, settings: settings) }.value
        let url = try await Task.detached(priority: .userInitiated) {
            let url = try makeDirectory(in: folder).appendingPathComponent("\(name).\(settings.format.fileExtension)")
            try data.write(to: url, options: .withoutOverwriting)
            return url
        }.value
        logger.notice("Wrote dragged photo \(url.lastPathComponent, privacy: .public), \(data.count) bytes, in \(clock.now - start, privacy: .public)")
        return url
    }

    /// A new folder for one file, after removing those of old drags.
    private static func makeDirectory(in folder: URL) throws -> URL {
        removeExpired(in: folder, now: Date())
        let directory = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// Removes the folders of earlier drags written more than `lifetime` before `now`.
    static func removeExpired(in folder: URL, now: Date) {
        let manager = FileManager.default
        guard let entries = try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey]) else { return }
        let limit = now.addingTimeInterval(-Double(lifetime.components.seconds))
        for entry in entries {
            guard let created = try? entry.resourceValues(forKeys: [.creationDateKey]).creationDate, created < limit else { continue }
            try? manager.removeItem(at: entry)
        }
    }
}
