import Foundation
import OSLog
import UniformTypeIdentifiers

/// The images of a drop from another app, as files: the files themselves where the drag gives their
/// location (the Finder), else copies made in a temporary folder of the app's own, which the drag's
/// app writes when asked (a browser, Photos), and which `discard()` removes once they are copied in.
struct DroppedImages {
    let files: [URL]
    /// Where the copies were made, if any were.
    let staging: URL?
    private static let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "DroppedImages")

    /// Reads every item, one after the other; an item that gives neither a file nor an image is left out.
    static func load(from providers: [NSItemProvider]) async -> DroppedImages {
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("Dropped-\(UUID().uuidString)", isDirectory: true)
        var files: [URL] = []
        var staged = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                if let url = await fileURL(from: provider) {
                    files.append(url)
                }
            } else if let copy = await imageCopy(from: provider, in: staging) {
                files.append(copy)
                staged = true
            }
        }
        logger.notice("Read \(files.count) files of \(providers.count) dropped items")
        return DroppedImages(files: files, staging: staged ? staging : nil)
    }

    /// Removes the copies made for the drop.
    func discard() {
        if let staging {
            try? FileManager.default.removeItem(at: staging)
        }
    }

    private static func fileURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: URL.self) { url, error in
                if let error {
                    logger.error("A dropped file couldn't be read: \(error.localizedDescription, privacy: .public)")
                }
                continuation.resume(returning: url)
            }
        }
    }

    /// The item's image, copied into `staging`: the file the system hands over lasts only as long
    /// as its completion handler.
    private static func imageCopy(from provider: NSItemProvider, in staging: URL) async -> URL? {
        guard let type = provider.registeredTypeIdentifiers.compactMap(UTType.init).first(where: { $0.conforms(to: .image) }) else { return nil }
        let suggested = provider.suggestedName
        return await withCheckedContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, error in
                guard let url else {
                    logger.error("A dropped image couldn't be read: \(error?.localizedDescription ?? "no file", privacy: .public)")
                    continuation.resume(returning: nil)
                    return
                }
                var name = url.lastPathComponent
                if let suggested, !suggested.isEmpty {
                    name = (suggested as NSString).pathExtension.isEmpty
                        ? suggested + "." + (url.pathExtension.isEmpty ? type.preferredFilenameExtension ?? "jpg" : url.pathExtension)
                        : suggested
                }
                // Each copy in a folder of its own: two images may come with the same name.
                let copy = staging.appendingPathComponent(UUID().uuidString, isDirectory: true).appendingPathComponent(name)
                do {
                    try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: url, to: copy)
                    continuation.resume(returning: copy)
                } catch {
                    logger.error("A dropped image couldn't be copied: \(error.localizedDescription, privacy: .public)")
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}
