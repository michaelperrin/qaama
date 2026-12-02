import Foundation
import ImageIO
import UniformTypeIdentifiers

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

    /// Writes the author and the copyright into the image file at `url` without decoding or
    /// encoding a pixel: ImageIO copies the image data as it is and rewrites the metadata around it,
    /// everything else kept (EXIF, GPS, IPTC, XMP). A blank value leaves what the file says. Returns
    /// false, the file left as it was, when there is nothing to write or the format isn't JPEG or
    /// HEIF: ImageIO can't do it for AVIF or RAW files, and in a PNG or a TIFF it leaves the EXIF
    /// Artist or Copyright as they were, so the file would contradict itself. Blocking I/O: call it
    /// off the main actor.
    @discardableResult
    public static func writeCredits(author: String?, copyright: String?, toFileAt url: URL) -> Bool {
        let author = author?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let copyright = copyright?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !author.isEmpty || !copyright.isEmpty,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let type = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }),
              [UTType.jpeg, .heic, .heif].contains(where: { type.conforms(to: $0) })
        else { return false }

        // The file's own metadata with the credits set, written in place of it: merging left the
        // EXIF Artist of a HEIC as it was. Each tag is removed before it is set again: a value set
        // on the file's own `dc:rights` keeps its type, a list of languages, which crashes ImageIO.
        // Nor does it go through `CGImageMetadataSetValueMatchingImageProperty`, whose `dc:creator`
        // crashes the HEIC writer too.
        let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil).flatMap { CGImageMetadataCreateMutableCopy($0) } ?? CGImageMetadataCreateMutable()
        if !author.isEmpty {
            set("tiff:Artist", to: author as CFString, in: metadata)
            // A tag typed as an ordered list: an array set as a plain value comes out empty.
            if let creator = CGImageMetadataTagCreate(kCGImageMetadataNamespaceDublinCore, kCGImageMetadataPrefixDublinCore, "creator" as CFString,
                                                      .arrayOrdered, [author] as CFArray)
            {
                CGImageMetadataRemoveTagWithPath(metadata, nil, "dc:creator" as CFString)
                CGImageMetadataSetTagWithPath(metadata, nil, "dc:creator" as CFString, creator)
            }
        }
        if !copyright.isEmpty {
            set("tiff:Copyright", to: copyright as CFString, in: metadata)
            set("dc:rights", to: copyright as CFString, in: metadata)
        }

        let temporary = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).\(url.pathExtension)")
        guard let destination = CGImageDestinationCreateWithURL(temporary as CFURL, type.identifier as CFString, 1, nil) else { return false }
        let options: [CFString: Any] = [kCGImageDestinationMetadata: metadata, kCGImageDestinationMergeMetadata: false]
        guard CGImageDestinationCopyImageSource(destination, source, options as CFDictionary, nil),
              (try? FileManager.default.replaceItemAt(url, withItemAt: temporary)) != nil
        else {
            try? FileManager.default.removeItem(at: temporary)
            return false
        }
        return true
    }

    private static func set(_ path: String, to value: CFTypeRef, in metadata: CGMutableImageMetadata) {
        CGImageMetadataRemoveTagWithPath(metadata, nil, path as CFString)
        CGImageMetadataSetValueWithPath(metadata, nil, path as CFString, value)
    }
}
