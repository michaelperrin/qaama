import AVFoundation
import Foundation
import UniformTypeIdentifiers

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
        do {
            return try await read(AVURLAsset(url: url))
        } catch {
            throw ReadError.unreadable(url)
        }
    }

    /// The same reading of a video already in hand: one a library gave rather than a file. Throws
    /// when it has no pictures or can't be read.
    public static func read(_ asset: AVAsset) async throws -> ImageMetadata {
        let (duration, items, creation) = try await asset.load(.duration, .metadata, .creationDate)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw CocoaError(.fileReadCorruptFile) }
        let (natural, transform, frameRate, dataRate, formats) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate,
                                                                                      .estimatedDataRate, .formatDescriptions)
        // A phone held upright records sideways and says so in the track's transform.
        let shown = natural.applying(transform)
        var metadata = ImageMetadata(pixelWidth: Int(abs(shown.width).rounded()), pixelHeight: Int(abs(shown.height).rounded()))
        metadata.duration = duration.isNumeric ? duration.seconds : nil
        metadata.frameRate = frameRate > 0 ? Double(frameRate) : nil
        metadata.bitRate = dataRate > 0 ? Double(dataRate) : nil
        metadata.videoCodec = formats.first.map { codecName($0.mediaSubType.rawValue) }
        metadata.videoKind = (asset as? AVURLAsset).flatMap { UTType(filenameExtension: $0.url.pathExtension)?.localizedDescription }
        metadata.captureDate = try? await creation?.load(.dateValue)
        metadata.cameraMake = await string(in: items, [.quickTimeMetadataMake, .commonIdentifierMake])
        metadata.cameraModel = await string(in: items, [.quickTimeMetadataModel, .commonIdentifierModel])
        metadata.lens = await string(in: items, [lensModel])
        metadata.location = await string(in: items, [.quickTimeMetadataLocationISO6709, .quickTimeUserDataLocationISO6709, .commonIdentifierLocation])
            .flatMap(location(fromISO6709:))
        return metadata
    }

    /// The lens a phone names in its videos; AVFoundation has no constant for the key.
    private static let lensModel = AVMetadataIdentifier(rawValue: "mdta/com.apple.quicktime.camera.lens_model")

    /// A codec as people call it, from the four characters a file names it by; those four
    /// characters themselves for one not listed here.
    static func codecName(_ code: FourCharCode) -> String {
        let characters = [24, 16, 8, 0].map { Character(UnicodeScalar(UInt8((code >> $0) & 0xFF))) }
        let fourCC = String(characters).trimmingCharacters(in: .whitespaces)
        switch fourCC {
        case "avc1", "avc3": return "H.264"
        case "hvc1", "hev1": return "HEVC"
        case "dvh1", "dvhe": return "Dolby Vision (HEVC)"
        case "av01": return "AV1"
        case "vp09": return "VP9"
        case "mp4v": return "MPEG-4"
        case "jpeg", "mjpa", "mjpb": return "Motion JPEG"
        case "apch", "apcn", "apcs", "apco", "ap4h", "ap4x", "aprn", "aprh": return "Apple ProRes"
        case "dvc", "dvcp", "dv5n", "dv5p": return "DV"
        default: return fourCC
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
