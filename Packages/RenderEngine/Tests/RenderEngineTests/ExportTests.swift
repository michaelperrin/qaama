import CoreImage
import EditModel
import Foundation
import ImageIO
import ImageIOKit
@testable import RenderEngine
import Testing
import UniformTypeIdentifiers

struct ExportTests {
    private let landscape = CGSize(width: 4000, height: 3000)

    @Test func sizesFollowTheChosenEdge() {
        #expect(ExportSize.original.outputSize(for: landscape) == landscape)
        #expect(ExportSize.width(2000).outputSize(for: landscape) == CGSize(width: 2000, height: 1500))
        #expect(ExportSize.height(600).outputSize(for: landscape) == CGSize(width: 800, height: 600))
        #expect(ExportSize.longEdge(1000).outputSize(for: landscape) == CGSize(width: 1000, height: 750))
        #expect(ExportSize.longEdge(1000).outputSize(for: CGSize(width: 3000, height: 4000)) == CGSize(width: 750, height: 1000))
        #expect(ExportSize.width(0).outputSize(for: landscape).width >= 1)
    }

    @Test func frameLayoutGrowsTheCanvasAndCentersThePhoto() {
        let photo = CGSize(width: 1000, height: 500)
        let even = ExportFrame(isEnabled: true, thickness: 0.05).layout(for: photo)
        #expect(even.canvas == CGSize(width: 1100, height: 600))
        #expect(even.photoOrigin == CGPoint(x: 50, y: 50))
        let square = ExportFrame(isEnabled: true, thickness: 0.05, aspectRatio: 1).layout(for: photo)
        #expect(square.canvas == CGSize(width: 1100, height: 1100))
        #expect(square.photoOrigin == CGPoint(x: 50, y: 300))
        #expect(ExportFrame(isEnabled: false, thickness: 0.2).layout(for: photo).canvas == photo)
        var settings = ExportSettings(size: .longEdge(550))
        settings.frame = ExportFrame(isEnabled: true, thickness: 0.05)
        #expect(settings.outputSize(for: photo) == CGSize(width: 550, height: 300))
    }

    @Test func frameRendersTheColorAroundRoundedCorners() {
        let context = CIContext(options: [.useSoftwareRenderer: true])
        func pixel(_ image: CIImage, _ x: Int, _ y: Int) -> (r: Double, g: Double, b: Double) {
            var p = [UInt8](repeating: 0, count: 4)
            context.render(image, toBitmap: &p, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            return (Double(p[0]) / 255, Double(p[1]) / 255, Double(p[2]) / 255)
        }
        let photo = CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: CGRect(x: 0, y: 0, width: 200, height: 100))
        let frame = ExportFrame(isEnabled: true, thickness: 0.1, cornerRadius: 0.3, color: ExportColor(red: 1, green: 0, blue: 0))
        let framed = FrameRenderer.apply(frame, to: photo)
        #expect(framed.extent == CGRect(x: 0, y: 0, width: 240, height: 140))
        #expect(pixel(framed, 5, 5).r > 0.9) // border
        #expect(pixel(framed, 120, 70).b > 0.9) // photo center
        #expect(pixel(framed, 21, 21).r > 0.9) // photo corner, rounded away
        #expect(pixel(framed, 120, 21).b > 0.9) // photo edge, kept
    }

    private func alpha(_ image: CIImage, _ x: Int, _ y: Int) -> Double {
        let context = CIContext(options: [.useSoftwareRenderer: true])
        var p = [UInt8](repeating: 0, count: 4)
        context.render(image, toBitmap: &p, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return Double(p[3]) / 255
    }

    @Test func textWatermarkIsPlacedAtItsAnchorAndCanTile() throws {
        let photo = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 400, height: 300))
        var watermark = ExportWatermark(isEnabled: true, kind: .text("QAAMA"), hasShadow: false, position: .bottomRight, size: 0.3, opacity: 1)
        let stamp = try #require(WatermarkRenderer.stamp(for: watermark, picture: nil))
        #expect(stamp.extent.width > stamp.extent.height)
        // The stamp is white text: some pixels are opaque, the corners are not.
        let placed = WatermarkRenderer.apply(watermark, to: photo, picture: nil)
        #expect(placed.extent == photo.extent)
        let context = CIContext(options: [.useSoftwareRenderer: true])
        func brightness(_ rect: CGRect) -> Double {
            let scaled = WatermarkRenderer.faded(placed.cropped(to: rect), to: 1)
            let average = CIFilter.areaAverage()
            average.inputImage = scaled
            average.extent = rect
            var p = [UInt8](repeating: 0, count: 4)
            context.render(average.outputImage!, toBitmap: &p, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            return Double(p[0]) / 255
        }
        #expect(brightness(CGRect(x: 260, y: 0, width: 140, height: 60)) > 0.05) // bottom right lit by the text
        #expect(brightness(CGRect(x: 0, y: 240, width: 140, height: 60)) < 0.01) // top left untouched
        watermark.isTiled = true
        let tiled = WatermarkRenderer.apply(watermark, to: photo, picture: nil)
        #expect(brightness(CGRect(x: 0, y: 240, width: 140, height: 60)) < 0.01)
        let tiledAverage = CIFilter.areaAverage()
        tiledAverage.inputImage = tiled
        tiledAverage.extent = CGRect(x: 0, y: 150, width: 400, height: 150)
        var p = [UInt8](repeating: 0, count: 4)
        try context.render(#require(tiledAverage.outputImage), toBitmap: &p, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        #expect(Double(p[0]) / 255 > 0.02) // the upper half now carries text too
    }

    @Test func imageWatermarkIsScaledToItsShareOfTheWidthAndFaded() {
        let photo = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 1000, height: 500))
        let picture = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: CGRect(x: 0, y: 0, width: 200, height: 100))
        let watermark = ExportWatermark(isEnabled: true, kind: .image("logo"), hasShadow: false, position: .topLeft, size: 0.2, opacity: 0.5)
        let placed = WatermarkRenderer.apply(watermark, to: photo, picture: picture)
        // 20 % of 1000 = 200 px wide, 100 px tall, 15 px from the top-left corner (3 % of 500).
        #expect(alpha(placed, 20, 480) == 1)
        let context = CIContext(options: [.useSoftwareRenderer: true])
        var p = [Float](repeating: 0, count: 4)
        context.render(placed, toBitmap: &p, rowBytes: 16, bounds: CGRect(x: 100, y: 440, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
        #expect(abs(p[0] - 0.5) < 0.05) // half white over black
        context.render(placed, toBitmap: &p, rowBytes: 16, bounds: CGRect(x: 230, y: 440, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
        #expect(p[0] < 0.01) // past the stamp's right edge
        #expect(WatermarkRenderer.apply(watermark, to: photo, picture: nil) === photo)
    }

    @Test func shadowIsDarkAndCrispJustBelowTheStamp() {
        let stamp = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: CGRect(x: 0, y: 0, width: 200, height: 100))
        let shadowed = WatermarkRenderer.withShadow(stamp)
        // Offset 4 px (4 % of 100), sigma 1.5: two pixels inside the shadow's bottom edge it is nearly
        // opaque and black, twelve pixels out it has faded away.
        #expect(alpha(shadowed, 100, -2) > 0.75)
        let context = CIContext(options: [.useSoftwareRenderer: true])
        var p = [Float](repeating: 0, count: 4)
        context.render(shadowed, toBitmap: &p, rowBytes: 16, bounds: CGRect(x: 100, y: -2, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
        #expect(p[0] < 0.05)
        #expect(alpha(shadowed, 100, -12) < 0.02)
        #expect(alpha(shadowed, 100, 50) == 1) // the stamp itself is untouched
    }

    @Test func namingSchemesBuildTheBaseName() {
        #expect(ExportNaming.original.fileName(original: "DSCF0001", index: 3) == "DSCF0001")
        let sequence = ExportNaming.sequence(prefix: "Trip-", start: 1, digits: 3)
        #expect(sequence.fileName(original: "DSCF0001", index: 0) == "Trip-001")
        #expect(sequence.fileName(original: "DSCF0001", index: 11) == "Trip-012")
        #expect(ExportNaming.sequence(prefix: "", start: 998, digits: 2).fileName(original: "x", index: 5) == "1003")
    }

    @Test func metadataPolicyStripsLocationOrEverything() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = folder.appendingPathComponent("original.jpg")
        let image = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: CGRect(x: 0, y: 0, width: 16, height: 16))
        try ExportRenderer.encode(image, settings: ExportSettings(format: .jpeg), metadata: [
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifFNumber: 4.0],
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 48.85, kCGImagePropertyGPSLatitudeRef: "N"],
        ]).write(to: original)
        let kept = try #require(ExportRenderer.metadata(of: original, policy: .keep))
        #expect(kept[kCGImagePropertyGPSDictionary] != nil && kept[kCGImagePropertyExifDictionary] != nil)
        let noLocation = try #require(ExportRenderer.metadata(of: original, policy: .stripLocation))
        #expect(noLocation[kCGImagePropertyGPSDictionary] == nil && noLocation[kCGImagePropertyExifDictionary] != nil)
        #expect(ExportRenderer.metadata(of: original, policy: .strip) == nil)
    }

    @Test func aCorrectedCaptureDateReplacesTheOriginalsInTheExportedFile() async throws {
        let image = CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 32, height: 16))
        let original = FileManager.default.temporaryDirectory.appendingPathComponent("export-date-\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: original) }
        try ExportRenderer.encode(image, settings: ExportSettings(format: .jpeg), metadata: [
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifDateTimeOriginal: "2020:01:01 00:00:00",
                kCGImagePropertyExifOffsetTimeOriginal: "+09:00",
                kCGImagePropertyExifLensModel: "XF35mmF2 R WR",
            ] as [CFString: Any],
        ]).write(to: original)
        let corrected = try #require(ISO8601DateFormatter().date(from: "2026-10-29T13:03:12Z"))
        let input = ExportInput(image: image, recipe: EditRecipe(), metadataURL: original, captureDate: corrected)

        // Read the exported bytes back, as another application would.
        let exported = try await ExportRenderer.export(input, settings: ExportSettings(format: .jpeg))
        let source = try #require(CGImageSourceCreateWithData(exported as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let exif = try #require(properties[kCGImagePropertyExifDictionary] as? [CFString: Any])
        #expect(exif[kCGImagePropertyExifDateTimeOriginal] as? String == "2026:10:29 22:03:12", "spelled in the original's +09:00")
        #expect(exif[kCGImagePropertyExifOffsetTimeOriginal] as? String == "+09:00")
        #expect(exif[kCGImagePropertyExifLensModel] as? String == "XF35mmF2 R WR")
        #expect(ImageMetadataReader.metadata(from: properties).captureDate == corrected)

        // Without a correction the original's date goes through; stripping the metadata strips the correction too.
        var untouched = input
        untouched.captureDate = nil
        let kept = try #require(ExportRenderer.metadata(for: untouched, policy: .keep)?[kCGImagePropertyExifDictionary] as? [CFString: Any])
        #expect(kept[kCGImagePropertyExifDateTimeOriginal] as? String == "2020:01:01 00:00:00")
        #expect(ExportRenderer.metadata(for: input, policy: .strip) == nil)
        // No file to take metadata from: the correction is written on its own.
        let alone = ExportInput(image: image, recipe: EditRecipe(), captureDate: corrected)
        #expect(ImageMetadataReader.metadata(from: ExportRenderer.metadata(for: alone, policy: .keep) ?? [:]).captureDate == corrected)
    }

    @Test func aCorrectedLocationReplacesTheOriginalsInTheExportedFile() async throws {
        let image = CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 32, height: 16))
        let original = FileManager.default.temporaryDirectory.appendingPathComponent("export-location-\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: original) }
        try ExportRenderer.encode(image, settings: ExportSettings(format: .jpeg), metadata: [
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifFNumber: 4.0],
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 48.8584, kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 2.2945, kCGImagePropertyGPSLongitudeRef: "E",
            ] as [CFString: Any],
        ]).write(to: original)
        let etretat = GeoCoordinate(latitude: 49.7073, longitude: 0.2036)
        let input = ExportInput(image: image, recipe: EditRecipe(), metadataURL: original, location: .place(etretat))

        // Read the exported bytes back, as another application would.
        let exported = try await ExportRenderer.export(input, settings: ExportSettings(format: .jpeg))
        let source = try #require(CGImageSourceCreateWithData(exported as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let written = try #require(ImageMetadataReader.metadata(from: properties).location)
        #expect(written.isAlmostEqual(to: etretat))
        #expect(properties[kCGImagePropertyExifDictionary] != nil)

        // A location removed in the library leaves the export without one.
        var removed = input
        removed.location = .removed
        #expect(ExportRenderer.metadata(for: removed, policy: .keep)?[kCGImagePropertyGPSDictionary] == nil)
        // Removing the location on export removes a corrected one too, and stripping strips everything.
        #expect(ExportRenderer.metadata(for: input, policy: .stripLocation)?[kCGImagePropertyGPSDictionary] == nil)
        #expect(ExportRenderer.metadata(for: input, policy: .strip) == nil)
        // No file to take metadata from: the correction is written on its own.
        let alone = ExportInput(image: image, recipe: EditRecipe(), location: .place(etretat))
        #expect(ImageMetadataReader.metadata(from: ExportRenderer.metadata(for: alone, policy: .keep) ?? [:]).location == etretat)
    }

    @Test(arguments: ExportFormat.allCases)
    func creditsAreWrittenWhateverThePolicy(format: ExportFormat) async throws {
        let image = CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 32, height: 16))
        let original = FileManager.default.temporaryDirectory.appendingPathComponent("export-credits-\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: original) }
        try ExportRenderer.encode(image, settings: ExportSettings(format: .jpeg), metadata: [
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "Test Camera", kCGImagePropertyTIFFArtist: "Someone Else"] as [CFString: Any],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifFNumber: 4.0],
        ]).write(to: original)
        let input = ExportInput(image: image, recipe: EditRecipe(), metadataURL: original)

        for policy in ExportMetadataPolicy.allCases {
            let settings = ExportSettings(format: format, metadata: policy, credits: ExportCredits(author: "  Jane Doe ", copyright: "© 2026 Jane Doe"))
            // Read the exported bytes back, as another application would.
            let exported = try await ExportRenderer.export(input, settings: settings)
            let source = try #require(CGImageSourceCreateWithData(exported as CFData, nil))
            let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
            let tiff = try #require(properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any], "\(policy)")
            #expect(tiff[kCGImagePropertyTIFFCopyright] as? String == "© 2026 Jane Doe", "\(policy)")
            // ImageIO's properties leave out the TIFF Artist of a block without a camera model
            // (exiftool finds it in IFD0); its metadata tree gives the author either way.
            let tree = try #require(CGImageSourceCopyMetadataAtIndex(source, 0, nil))
            let creator = try #require(CGImageMetadataCopyTagWithPath(tree, nil, "dc:creator" as CFString), "\(policy)")
            let creators = (CGImageMetadataTagCopyValue(creator) as? [CGImageMetadataTag])?.compactMap { CGImageMetadataTagCopyValue($0) as? String }
            #expect(creators == ["Jane Doe"], "\(policy)")
            // What the Info panel reads back.
            let read = ImageMetadataReader.metadata(from: properties)
            #expect(read.author == "Jane Doe" && read.copyright == "© 2026 Jane Doe", "\(policy)")
            #expect((tiff[kCGImagePropertyTIFFModel] != nil) == (policy != .strip), "\(policy)")
            if format == .jpeg {
                let iptc = try #require(properties[kCGImagePropertyIPTCDictionary] as? [CFString: Any], "\(policy)")
                #expect(iptc[kCGImagePropertyIPTCByline] as? [String] == ["Jane Doe"], "\(policy)")
                #expect(iptc[kCGImagePropertyIPTCCopyrightNotice] as? String == "© 2026 Jane Doe", "\(policy)")
            }
        }
    }

    @Test func blankCreditsLeaveWhatTheOriginalSays() throws {
        let original: [CFString: Any] = [kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFArtist: "Someone Else"] as [CFString: Any]]
        let blank = ImageMetadataWriter.settingCredits(author: " ", copyright: nil, in: original)
        #expect((blank[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFArtist] as? String == "Someone Else")
        #expect(blank[kCGImagePropertyIPTCDictionary] == nil)
        let copyrightOnly = ImageMetadataWriter.settingCredits(author: "", copyright: "© Jane", in: original)
        let tiff = try #require(copyrightOnly[kCGImagePropertyTIFFDictionary] as? [CFString: Any])
        #expect(tiff[kCGImagePropertyTIFFArtist] as? String == "Someone Else")
        #expect(tiff[kCGImagePropertyTIFFCopyright] as? String == "© Jane")
        // Nothing to write and nothing to keep: the export stays without metadata.
        let input = ExportInput(image: CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 4, height: 4)), recipe: EditRecipe())
        #expect(ExportRenderer.metadata(for: input, settings: ExportSettings(metadata: .strip)) == nil)
    }

    @Test func blankCreditsTakeTheFallbacks() {
        let defaults = ExportCredits(author: "Jane Doe", copyright: "© 2026 Jane Doe")
        #expect(ExportCredits().filling(from: defaults) == defaults)
        #expect(ExportCredits(author: "  ", copyright: "© Client").filling(from: defaults) == ExportCredits(author: "Jane Doe", copyright: "© Client"))
        #expect(defaults.filling(from: ExportCredits()) == defaults)
    }

    @Test func creditsTurnedOffWriteNothing() throws {
        let original: [CFString: Any] = [kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFCopyright: "© Someone Else"] as [CFString: Any]]
        let input = ExportInput(image: CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 4, height: 4)), recipe: EditRecipe())
        let off = ExportCredits(isEnabled: false, author: "Jane Doe", copyright: "© Jane").filling(from: ExportCredits(author: "Default"))
        #expect(!off.isEnabled, "filling keeps the switch")
        #expect(ExportRenderer.metadata(for: input, settings: ExportSettings(credits: off)) == nil)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("credits-off-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("original.jpg")
        try ExportRenderer.encode(input.source.image, settings: ExportSettings(), metadata: original).write(to: file)
        var withFile = input
        withFile.metadataURL = file
        // The original's own credits still go as the metadata policy says.
        let kept = ExportRenderer.metadata(for: withFile, settings: ExportSettings(credits: off))
        #expect((kept?[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFCopyright] as? String == "© Someone Else")
        #expect(kept?[kCGImagePropertyIPTCDictionary] == nil)
        #expect(ExportRenderer.metadata(for: withFile, settings: ExportSettings(metadata: .strip, credits: off)) == nil)
    }

    @Test func creditsSavedBeforeTheirSwitchAreOn() throws {
        let decoded = try JSONDecoder().decode(ExportCredits.self, from: Data(#"{"author":"Jane","copyright":"© Jane"}"#.utf8))
        #expect(decoded == ExportCredits(isEnabled: true, author: "Jane", copyright: "© Jane"))
    }

    @Test func settingsSavedBeforeCreditsStillDecode() throws {
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(ExportSettings(format: .heic))) as? [String: Any])
        json["credits"] = nil
        let decoded = try JSONDecoder().decode(ExportSettings.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(decoded == ExportSettings(format: .heic))
    }

    @Test func settingsRoundTripThroughJSON() throws {
        var settings = ExportSettings(format: .avif, quality: 0.7, size: .longEdge(2048))
        settings.frame = ExportFrame(isEnabled: true, thickness: 0.1, aspectRatio: 1.5, cornerRadius: 0.1, color: ExportColor(red: 0.2, green: 0.3, blue: 0.4))
        settings.watermark = ExportWatermark(isEnabled: true, kind: .image("logo.png"), position: .top, size: 0.3, opacity: 0.4, isTiled: true)
        settings.naming = .sequence(prefix: "Trip-", start: 1, digits: 3)
        settings.existingFiles = .overwrite
        settings.metadata = .stripLocation
        settings.credits = ExportCredits(isEnabled: false, author: "Jane Doe", copyright: "© 2026 Jane Doe")
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(ExportSettings.self, from: data) == settings)
        #expect(ExportSettings(quality: 2).quality == 1)
    }

    @Test func resizingProducesTheRequestedPixels() {
        let image = CIImage(color: CIColor(red: 0.2, green: 0.4, blue: 0.6)).cropped(to: CGRect(x: 10, y: 20, width: 400, height: 300))
        let resized = ExportRenderer.resize(image, to: .width(200))
        #expect(resized.extent == CGRect(x: 0, y: 0, width: 200, height: 150))
        #expect(ExportRenderer.resize(image, to: .original).extent == CGRect(x: 0, y: 0, width: 400, height: 300))
    }

    @Test(arguments: ExportFormat.allCases)
    func everyFormatEncodesAndReadsBack(format: ExportFormat) throws {
        let image = CIImage(color: CIColor(red: 0.9, green: 0.5, blue: 0.1)).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 48))
        let data = try ExportRenderer.encode(image, settings: ExportSettings(format: format, quality: 0.8))
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let type = try #require(CGImageSourceGetType(source) as String?)
        #expect(UTType(type)?.conforms(to: format.type) == true)
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect(properties[kCGImagePropertyPixelWidth] as? Int == 64)
        #expect(properties[kCGImagePropertyPixelHeight] as? Int == 48)
    }

    @Test func metadataIsCarriedOverWithTheOrientationReset() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // A rotated original with a camera model and a GPS block.
        let original = folder.appendingPathComponent("original.jpg")
        let image = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: CGRect(x: 0, y: 0, width: 32, height: 16))
        let originalData = try ExportRenderer.encode(image, settings: ExportSettings(format: .jpeg), metadata: [
            kCGImagePropertyOrientation: CGImagePropertyOrientation.right.rawValue,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "Test Camera", kCGImagePropertyTIFFOrientation: 6],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifFNumber: 2.8],
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 48.85, kCGImagePropertyGPSLatitudeRef: "N"],
        ])
        try originalData.write(to: original)

        let metadata = try #require(ExportRenderer.metadata(of: original))
        let exported = try ExportRenderer.encode(image, settings: ExportSettings(format: .jpeg), metadata: metadata)
        let source = try #require(CGImageSourceCreateWithData(exported as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect((properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFModel] as? String == "Test Camera")
        #expect((properties[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifFNumber] as? Double == 2.8)
        #expect((properties[kCGImagePropertyGPSDictionary] as? [CFString: Any])?[kCGImagePropertyGPSLatitude] as? Double == 48.85)
        #expect(properties[kCGImagePropertyOrientation] as? UInt32 == 1)
    }
}
