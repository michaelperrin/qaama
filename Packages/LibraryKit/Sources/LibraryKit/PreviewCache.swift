import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import OSLog
import UniformTypeIdentifiers

/// Disk cache of rendered previews for edited photos, so thumbnails show the real edit scaled down
/// instead of re-applying the recipe on a small image.
///
/// One JPEG per `Key` (the photo, its original's date and its recipe), long edge `maxPixelSize`, in
/// the app's Caches folder. Storing a new preview for an asset deletes its older ones. Thumbnails are
/// cut from the preview with ImageIO, which is fast and uses the embedded size hints.
public nonisolated struct PreviewCache: Sendable {
    public static let maxPixelSize = 2048

    /// What a preview depends on: the original's pixels and the recipe, nothing else the sidecar holds
    /// (a rating, a flag, keywords), so deciding on an edited photo never renders it again.
    public struct Key: Hashable, Sendable {
        public let assetID: String
        /// `<original's date in seconds>-<recipe digest>`: seconds are stable across file systems and
        /// launches, where sub-second precision isn't.
        let version: String

        /// `recipeDigest` is the sidecar's (`Sidecar.recipeDigest(of:)`).
        public init(assetID: String, originalModified: Date, recipeDigest: String) {
            self.assetID = assetID
            version = "\(Int(originalModified.timeIntervalSince1970))-\(recipeDigest)"
        }
    }

    private let directory: URL
    private let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "PreviewCache")

    /// Default location: `<Caches>/previews` in the app's container.
    public init(directory: URL? = nil) {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        self.directory = directory ?? base.appendingPathComponent("previews", isDirectory: true)
    }

    // MARK: - Lookup

    public func previewURL(for key: Key) -> URL? {
        let url = fileURL(for: key)
        return FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) ? url : nil
    }

    /// Thumbnail fitting `pixelSize`, cut from the cached preview, or nil when there is no preview.
    public func thumbnail(for key: Key, pixelSize: CGSize) -> CGImage? {
        guard let url = previewURL(for: key),
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(max(pixelSize.width, pixelSize.height)),
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    // MARK: - Storage

    /// Downscales a full-size rendered JPEG to the preview size and stores it under `key`. Older
    /// previews of the same asset are removed.
    public func store(renderedJPEG: Data, for key: Key) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        removePreviews(for: key.assetID)

        guard let source = CGImageSourceCreateWithData(renderedJPEG as CFData, nil) else { throw CacheError.unreadableRender }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Self.maxPixelSize,
        ]
        guard let preview = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw CacheError.unreadableRender }

        let url = fileURL(for: key)
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw CacheError.writeFailed(url)
        }
        CGImageDestinationAddImage(destination, preview, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CacheError.writeFailed(url) }
        logger.notice("Stored preview \(url.lastPathComponent, privacy: .public) (\(preview.width)x\(preview.height))")
    }

    /// Removes every preview of an asset, e.g. when its edit is reverted.
    public func removePreviews(for assetID: LibraryAsset.ID) {
        let prefix = Self.hash(assetID)
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for file in files where file.lastPathComponent.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    // MARK: - Keys

    public enum CacheError: Error, LocalizedError {
        case unreadableRender
        case writeFailed(URL)

        public var errorDescription: String? {
            switch self {
            case .unreadableRender: "The rendered photo couldn't be read to make its preview."
            case .writeFailed: "The preview couldn't be written to the cache."
            }
        }
    }

    /// `<sha256 of the asset id>-<version>.jpg`.
    func fileURL(for key: Key) -> URL {
        directory.appendingPathComponent("\(Self.hash(key.assetID))-\(key.version).jpg")
    }

    private static func hash(_ assetID: String) -> String {
        SHA256.hash(data: Data(assetID.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
