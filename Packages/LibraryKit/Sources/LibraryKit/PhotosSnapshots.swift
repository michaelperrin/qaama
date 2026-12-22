import Foundation
import OSLog

/// The snapshots of the photos of the Photos library: a JSON file per photo in a folder of the
/// app's Application Support. User data of this Mac: a folder photo holds its snapshots in its
/// sidecar, and nothing in the Photos library can hold them (the adjustment data is the edit in
/// place, limited in size, and goes with it when the photo is reverted).
///
/// What a file holds is EditorKit's to know, as for a recipe. An actor: reads and writes happen off
/// the main actor, one at a time.
actor PhotosSnapshots {
    static let shared = PhotosSnapshots(directory: defaultDirectory())

    private let directory: URL
    private let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "PhotosSnapshots")

    init(directory: URL) {
        self.directory = directory
    }

    static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Snapshots", isDirectory: true)
    }

    /// Nil when the photo has none; throws when it has some that can't be read, which must not pass
    /// for none: they would be written over.
    func data(for assetID: String) throws -> Data? {
        let url = url(for: assetID)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return nil }
        return try Data(contentsOf: url)
    }

    /// Replaces the snapshots of a photo; nil removes them.
    func write(_ data: Data?, for assetID: String) throws {
        let url = url(for: assetID)
        if let data {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } else if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: url)
        }
    }

    /// Gives a copy of a photo the snapshots of the original. A failure leaves the copy without.
    func copy(from assetID: String, to copyID: String) {
        do {
            guard let data = try data(for: assetID) else { return }
            try write(data, for: copyID)
        } catch {
            logger.error("Snapshots of \(assetID, privacy: .public) not copied: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func url(for assetID: String) -> URL {
        // Photos identifiers hold slashes.
        directory.appendingPathComponent(assetID.replacingOccurrences(of: "/", with: "-")).appendingPathExtension("json")
    }
}
