import Foundation
import ImageIO

/// Rewrites values in the ImageIO properties of a file about to be written: the corrections the user
/// made to what the original says. Pure dictionary work, the inverse of `ImageMetadataReader`.
public nonisolated enum ImageMetadataWriter {
    /// Applies a location correction: the GPS block of the file gives way to one holding only the
    /// place (its altitude, direction and the like belonged to the place replaced), or goes.
    public static func applying(_ correction: LocationCorrection, to properties: [CFString: Any]) -> [CFString: Any] {
        var properties = properties
        switch correction {
        case .removed:
            properties[kCGImagePropertyGPSDictionary] = nil
        case let .place(place):
            // Unsigned degrees and a hemisphere letter, as `ImageMetadataReader` reads them.
            properties[kCGImagePropertyGPSDictionary] = [
                kCGImagePropertyGPSLatitude: abs(place.latitude), kCGImagePropertyGPSLatitudeRef: place.latitude < 0 ? "S" : "N",
                kCGImagePropertyGPSLongitude: abs(place.longitude), kCGImagePropertyGPSLongitudeRef: place.longitude < 0 ? "W" : "E",
            ] as [CFString: Any]
        }
        return properties
    }

    /// Replaces the capture date. The time is spelled in the zone of the offset the properties already
    /// carry, so a photo keeps its local time; without one it is spelled in `fallback` and the offset
    /// is written too, which leaves no doubt about the instant. Sub-second tags go: they belonged to
    /// the date replaced.
    public static func settingCaptureDate(_ date: Date, in properties: [CFString: Any], fallback: TimeZone = .current) -> [CFString: Any] {
        var properties = properties
        var exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let zone = (exif[kCGImagePropertyExifOffsetTimeOriginal] as? String).flatMap(ExifDate.timeZone(fromOffset:)) ?? fallback
        let text = ExifDate.string(from: date, in: zone)
        let offset = ExifDate.offsetString(of: zone, at: date)
        exif[kCGImagePropertyExifDateTimeOriginal] = text
        exif[kCGImagePropertyExifDateTimeDigitized] = text
        exif[kCGImagePropertyExifOffsetTimeOriginal] = offset
        exif[kCGImagePropertyExifOffsetTimeDigitized] = offset
        exif[kCGImagePropertyExifSubsecTimeOriginal] = nil
        exif[kCGImagePropertyExifSubsecTimeDigitized] = nil
        properties[kCGImagePropertyExifDictionary] = exif

        // IPTC keeps its own copy of the capture date; left alone, it would contradict the EXIF one.
        if var iptc = properties[kCGImagePropertyIPTCDictionary] as? [CFString: Any],
           iptc[kCGImagePropertyIPTCDateCreated] != nil || iptc[kCGImagePropertyIPTCTimeCreated] != nil
        {
            let parts = text.split(separator: " ")
            iptc[kCGImagePropertyIPTCDateCreated] = parts[0].replacingOccurrences(of: ":", with: "")
            iptc[kCGImagePropertyIPTCTimeCreated] = parts[1].replacingOccurrences(of: ":", with: "") + offset.replacingOccurrences(of: ":", with: "")
            properties[kCGImagePropertyIPTCDictionary] = iptc
        }
        return properties
    }

    /// Names the author and the copyright holder, in the EXIF (TIFF `Artist`, `Copyright`) and IPTC
    /// (`By-line`, `Copyright Notice`) tags other applications read them from. A nil or blank value
    /// leaves what the properties already say.
    public static func settingCredits(author: String?, copyright: String?, in properties: [CFString: Any]) -> [CFString: Any] {
        let author = author?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let copyright = copyright?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !author.isEmpty || !copyright.isEmpty else { return properties }
        var properties = properties
        var tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        var iptc = properties[kCGImagePropertyIPTCDictionary] as? [CFString: Any] ?? [:]
        if !author.isEmpty {
            tiff[kCGImagePropertyTIFFArtist] = author
            iptc[kCGImagePropertyIPTCByline] = [author]
        }
        if !copyright.isEmpty {
            tiff[kCGImagePropertyTIFFCopyright] = copyright
            iptc[kCGImagePropertyIPTCCopyrightNotice] = copyright
        }
        properties[kCGImagePropertyTIFFDictionary] = tiff
        properties[kCGImagePropertyIPTCDictionary] = iptc
        return properties
    }
}
