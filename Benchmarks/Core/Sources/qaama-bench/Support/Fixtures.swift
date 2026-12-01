import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Generated test material: photos with gradients, colored areas and grain, so caches and filters
/// behave as on real photos (a flat image compresses to nothing and every filter is cheap on it),
/// tiny JPEGs with EXIF dates for library scans, and a `.cube` look. Everything goes into a
/// temporary folder the scenario removes.
enum Fixtures {
    /// The 24 MP size of most current cameras; its proxy is half of it, 6 MP.
    static let photoSize = (width: 6000, height: 4000)

    private static let context = CIContext(options: [.cacheIntermediates: false, .name: "Qaama bench fixtures"])
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    static func temporaryFolder(_ label: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "qaama-bench-\(label)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A landscape-like picture: a sky gradient, a green and a red area, colored grain over all.
    static func photo(width: Int, height: Int, grain: Double = 0.12) throws -> CGImage {
        let w = CGFloat(width), h = CGFloat(height)
        let extent = CGRect(x: 0, y: 0, width: w, height: h)
        let sky = CIFilter.linearGradient()
        sky.point0 = CGPoint(x: 0, y: h)
        sky.point1 = CGPoint(x: w * 0.2, y: h * 0.35)
        sky.color0 = CIColor(red: 0.22, green: 0.42, blue: 0.86)
        sky.color1 = CIColor(red: 0.86, green: 0.62, blue: 0.42)
        var image = sky.outputImage!.cropped(to: extent)
        for (x, y, radius, color) in [(0.3, 0.3, 0.35, CIColor(red: 0.2, green: 0.6, blue: 0.2)),
                                      (0.72, 0.22, 0.2, CIColor(red: 0.82, green: 0.16, blue: 0.1)),
                                      (0.55, 0.75, 0.12, CIColor(red: 0.98, green: 0.96, blue: 0.9))]
        {
            let blob = CIFilter.radialGradient()
            blob.center = CGPoint(x: w * x, y: h * y)
            blob.radius0 = Float(h * radius * 0.4)
            blob.radius1 = Float(h * radius)
            blob.color0 = color
            blob.color1 = CIColor(red: 0, green: 0, blue: 0, alpha: 0)
            image = blob.outputImage!.cropped(to: extent).composited(over: image)
        }
        let noise = CIFilter.randomGenerator().outputImage!
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: grain, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: grain, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: grain, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: -grain / 2, y: -grain / 2, z: -grain / 2, w: 1),
            ])
            .cropped(to: extent)
        let grained = image.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: noise]).cropped(to: extent)
        guard let cgImage = context.createCGImage(grained, from: extent, format: .RGBA8, colorSpace: sRGB) else {
            throw BenchSetupError("Couldn't generate a \(width)x\(height) photo")
        }
        return cgImage
    }

    static func writeJPEG(_ image: CGImage, to url: URL, quality: Double = 0.9, properties: [CFString: Any] = [:]) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw BenchSetupError("Couldn't create \(url.lastPathComponent)")
        }
        var options = properties
        options[kCGImageDestinationLossyCompressionQuality] = quality
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw BenchSetupError("Couldn't write \(url.lastPathComponent)") }
    }

    /// A 24 MP JPEG photo in `folder`.
    static func photoFile(in folder: URL, name: String = "photo.jpg") throws -> URL {
        let url = folder.appending(path: name)
        try writeJPEG(photo(width: photoSize.width, height: photoSize.height), to: url)
        return url
    }

    /// `count` tiny JPEGs with EXIF capture dates a few hours apart going back in time, `perFolder`
    /// to a subdirectory, as a camera card lays them out.
    static func library(count: Int, in folder: URL, perFolder: Int = 500) throws {
        let image = try photo(width: 64, height: 48)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        formatter.timeZone = TimeZone(identifier: "Europe/Paris")
        let newest = Date(timeIntervalSince1970: 1_795_000_000)
        for index in 0 ..< count {
            let directory = folder.appending(path: String(format: "%03d", index / perFolder))
            if index % perFolder == 0 {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            let date = newest.addingTimeInterval(-Double(index) * 3 * 3600)
            let exif: [CFString: Any] = [
                kCGImagePropertyExifDateTimeOriginal: formatter.string(from: date),
                kCGImagePropertyExifOffsetTimeOriginal: "+01:00",
            ]
            try writeJPEG(image, to: directory.appending(path: String(format: "IMG_%05d.jpg", index)), quality: 0.7,
                          properties: [kCGImagePropertyExifDictionary: exif])
        }
    }

    /// A warm, slightly faded look as a 33-point `.cube` file.
    static func cubeFile(at url: URL, dimension: Int = 33) throws {
        var text = "TITLE \"Bench look\"\nLUT_3D_SIZE \(dimension)\n"
        text.reserveCapacity(dimension * dimension * dimension * 28)
        let step = Double(dimension - 1)
        for blue in 0 ..< dimension {
            for green in 0 ..< dimension {
                for red in 0 ..< dimension {
                    let r = Double(red) / step, g = Double(green) / step, b = Double(blue) / step
                    let out = (0.04 + 0.94 * pow(r, 0.92), 0.03 + 0.93 * pow(g, 0.97), 0.06 + 0.86 * pow(b, 1.05))
                    text += String(format: "%.6f %.6f %.6f\n", out.0, out.1, out.2)
                }
            }
        }
        try text.write(to: url, atomically: true, encoding: .utf8)
    }
}
