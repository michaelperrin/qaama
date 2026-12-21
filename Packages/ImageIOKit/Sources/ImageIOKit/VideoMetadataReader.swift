import AVFoundation
import Foundation

/// Reads what a video file says about itself with AVFoundation, as `ImageMetadataReader` does for
/// an image with ImageIO: its size as it plays, how long it plays, when and where it was shot and
/// with what. Nothing of the video is decoded (a few milliseconds per file).
public nonisolated enum VideoMetadataReader {
    public enum ReadError: Error, LocalizedError {
        case unreadable(URL)

        public var errorDescription: String? {
            switch self {
            case let .unreadable(url): "“\(url.lastPathComponent)” can't be read as a video."
            }
        }
    }

    public static func read(_ url: URL) async throws -> ImageMetadata {
        let asset = AVURLAsset(url: url)
        do {
            let (duration, items, creation) = try await asset.load(.duration, .metadata, .creationDate)
            guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw ReadError.unreadable(url) }
            let (natural, transform) = try await track.load(.naturalSize, .preferredTransform)
            // A phone held upright records sideways and says so in the track's transform.
            let shown = natural.applying(transform)
            var metadata = ImageMetadata(pixelWidth: Int(abs(shown.width).rounded()), pixelHeight: Int(abs(shown.height).rounded()))
            metadata.duration = duration.isNumeric ? duration.seconds : nil
            metadata.captureDate = try? await creation?.load(.dateValue)
            metadata.cameraMake = await string(in: items, [.quickTimeMetadataMake, .commonIdentifierMake])
            metadata.cameraModel = await string(in: items, [.quickTimeMetadataModel, .commonIdentifierModel])
            metadata.location = await string(in: items, [.quickTimeMetadataLocationISO6709, .quickTimeUserDataLocationISO6709, .commonIdentifierLocation])
                .flatMap(location(fromISO6709:))
            return metadata
        } catch let error as ReadError {
            throw error
        } catch {
            throw ReadError.unreadable(url)
        }
    }

    /// The first of these items the file holds, as text.
    private static func string(in items: [AVMetadataItem], _ identifiers: [AVMetadataIdentifier]) async -> String? {
        for identifier in identifiers {
            guard let item = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: identifier).first,
                  let value = try? await item.load(.stringValue)?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty
            else { continue }
            return value
        }
        return nil
    }

    /// A position as videos write it (ISO 6709, "+48.8584+002.2945+035.000/"): signed degrees of
    /// latitude then longitude, the altitude left aside. A position out of range, or exactly
    /// 0° / 0° (no fix), is no position, as for a photo.
    static func location(fromISO6709 text: String) -> GeoCoordinate? {
        guard let match = text.firstMatch(of: /^([+-]\d+(?:\.\d+)?)([+-]\d+(?:\.\d+)?)/),
              let latitude = Double(match.1), let longitude = Double(match.2),
              (-90 ... 90).contains(latitude), (-180 ... 180).contains(longitude), latitude != 0 || longitude != 0
        else { return nil }
        return GeoCoordinate(latitude: latitude, longitude: longitude)
    }
}
