import EditModel
import Foundation
import ImageIOKit
import LibraryKit
import OSLog
import RenderEngine

/// The file a photo dragged or shared out of Qaama becomes (to the Finder, a message, a mail), as
/// Photos does: the original, untouched, when the photo has no edit and isn't a RAW; else its edit
/// (a RAW's default development without one) rendered at full size as a JPEG, metadata and the
/// library's corrections kept, under the original's name. Fixed settings rather than the export
/// window's: those may hold a frame, a watermark or a reduced size the user would not expect here.
/// Every file carries the credits set in Settings (`DefaultCredits`): a rendered one in its
/// encoding, an original rewritten around its untouched image data
/// (`ImageMetadataWriter.writeCredits`). Without credits, or in a format that can't take them so,
/// an original leaves byte for byte.
///
/// Each file goes into a folder of its own under `folder`, so two photos of the same name never
/// meet; the receiving app copies it, and folders older than `lifetime` are removed when the next
/// one is written.
public nonisolated enum OutgoingPhotoFile {
    private static let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "OutgoingPhotoFile")

    /// JPEG at the export's default quality, the photo's full size, every metadata kept.
    public static let settings = ExportSettings(format: .jpeg, size: .original, metadata: .keep)

    /// Where dragged files wait for the app that takes them.
    public static let defaultFolder = FileManager.default.temporaryDirectory.appendingPathComponent("Outgoing Photos", isDirectory: true)

    /// How long a file is kept for the app that receives it to copy it.
    static let lifetime: Duration = .seconds(3600)

    /// Whether the photo leaves rendered, as a JPEG, rather than as its original.
    /// Never a video: it leaves as its original, whatever edit Photos holds for it.
    public static func isRendered(_ asset: LibraryAsset) -> Bool {
        !asset.isVideo && (asset.hasEdit || asset.isRAW)
    }

    /// Whether the photo open in the editor leaves rendered: its edit on screen counts, saved or not.
    @MainActor
    public static func isRendered(_ editor: EditorModel) -> Bool {
        !editor.recipe.isIdentity || editor.asset?.isRAW == true
    }

    /// The name of the file `write(_:of:)` writes for a photo whose original is `original`.
    public static func fileName(for asset: LibraryAsset, original: String) -> String {
        fileName(original: original, rendered: isRendered(asset))
    }

    /// The name of the file `write(_:)` writes for the photo open in the editor; nil when the library
    /// can't tell its original's.
    @MainActor
    public static func fileName(for editor: EditorModel) -> String? {
        guard let asset = editor.asset, let original = editor.source.originalFileName(for: asset) else { return nil }
        return fileName(original: original, rendered: isRendered(editor))
    }

    private static func fileName(original: String, rendered: Bool) -> String {
        guard rendered else { return original }
        return "\((original as NSString).deletingPathExtension).\(settings.format.fileExtension)"
    }

    /// The file for a photo of `source`: its render when it has an edit or is a RAW (which few apps
    /// read; Photos gives a JPEG of an unedited RAW too), else its original.
    @MainActor
    public static func write(_ asset: LibraryAsset, of source: any LibrarySource, into folder: URL = defaultFolder,
                             credits: ExportCredits = DefaultCredits.read()) async throws -> URL
    {
        if isRendered(asset) {
            return try await write(ExportItem.make(for: asset, in: source), into: folder, credits: credits)
        }
        let directory = try await Task.detached { try makeDirectory(in: folder) }.value
        let url = try await source.writeOriginal(of: asset, into: directory)
        await credit(url, with: credits)
        return url
    }

    /// The file for the photo open in the editor, with its edit as it is now, saved or not (as the
    /// export takes it): the original when there is none and it isn't a RAW.
    @MainActor
    public static func write(_ editor: EditorModel, into folder: URL = defaultFolder, credits: ExportCredits = DefaultCredits.read()) async throws -> URL {
        if !isRendered(editor), let asset = editor.asset {
            let directory = try await Task.detached { try makeDirectory(in: folder) }.value
            let url = try await editor.source.writeOriginal(of: asset, into: directory)
            await credit(url, with: credits)
            return url
        }
        guard let item = editor.exportItem() else { throw LibrarySourceError.assetUnavailable }
        return try await write(item, into: folder, credits: credits)
    }

    /// Writes the credits into the copy of an original, its image data untouched.
    private static func credit(_ url: URL, with credits: ExportCredits) async {
        let credited = await Task.detached(priority: .userInitiated) {
            ImageMetadataWriter.writeCredits(author: credits.author, copyright: credits.copyright, toFileAt: url)
        }.value
        logger.notice("Wrote the original of a dragged photo, \(url.lastPathComponent, privacy: .public)\(credited ? ", credited" : "", privacy: .public)")
    }

    /// Renders and writes the photo with `credits` in its metadata; returns the file's URL.
    @MainActor
    public static func write(_ item: ExportItem, into folder: URL = defaultFolder, credits: ExportCredits = DefaultCredits.read()) async throws -> URL {
        let clock = ContinuousClock()
        let start = clock.now
        let name = await item.name()
        let input = try await item.load()
        var credited = Self.settings
        credited.credits = credits
        let settings = credited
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
