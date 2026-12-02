import CoreImage
import EditModel
@testable import EditorKit
import Foundation
import ImageIO
import ImageIOKit
import LibraryKit
import RenderEngine
import Testing
import UniformTypeIdentifiers

@MainActor
struct OutgoingPhotoFileTests {
    private func makeFolder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("OutgoingPhotoFileTests-\(UUID().uuidString)", isDirectory: true)
    }

    private func makeItem() -> ExportItem {
        let image = CIImage(color: CIColor(red: 0.3, green: 0.6, blue: 0.9)).cropped(to: CGRect(x: 0, y: 0, width: 400, height: 200))
        var recipe = EditRecipe()
        recipe.geometry = Geometry(crop: UnitRect(x: 0, y: 0, width: 0.5, height: 1))
        let input = ExportInput(image: image, recipe: recipe)
        return ExportItem(id: "a", name: { "DSCF0001" }, load: { input })
    }

    @Test func writesTheEditAsAFullSizeJPEGUnderTheOriginalName() async throws {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try await OutgoingPhotoFile.write(makeItem(), into: folder)
        #expect(url.lastPathComponent == "DSCF0001.jpg")
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        #expect(CGImageSourceGetType(source) as String? == "public.jpeg")
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        // The crop of the recipe applies: half of 400 px.
        #expect(properties[kCGImagePropertyPixelWidth] as? Int == 200)
        #expect(properties[kCGImagePropertyPixelHeight] as? Int == 200)
    }

    @Test func theFileCarriesTheCreditsSetInSettings() async throws {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let credits = ExportCredits(author: "Jane Doe", copyright: "© 2026 Jane Doe")
        let url = try await OutgoingPhotoFile.write(makeItem(), into: folder, credits: credits)
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let iptc = try #require(properties[kCGImagePropertyIPTCDictionary] as? [CFString: Any])
        #expect(iptc[kCGImagePropertyIPTCByline] as? [String] == ["Jane Doe"])
        #expect(iptc[kCGImagePropertyIPTCCopyrightNotice] as? String == "© 2026 Jane Doe")
    }

    @Test func photosOfTheSameNameGetFilesOfTheirOwn() async throws {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = try await OutgoingPhotoFile.write(makeItem(), into: folder)
        let second = try await OutgoingPhotoFile.write(makeItem(), into: folder)
        #expect(first != second)
        #expect(FileManager.default.fileExists(atPath: first.path) && FileManager.default.fileExists(atPath: second.path))
    }

    @Test func removesOnlyTheFilesOfOldDrags() throws {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let old = folder.appendingPathComponent("old"), recent = folder.appendingPathComponent("recent")
        for directory in [old, recent] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try FileManager.default.setAttributes([.creationDate: Date().addingTimeInterval(-2 * 3600)], ofItemAtPath: old.path)
        OutgoingPhotoFile.removeExpired(in: folder, now: Date())
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(FileManager.default.fileExists(atPath: recent.path))
    }

    /// A photo without an edit leaves as Photos lets it: its original, byte for byte when Settings
    /// has no credits, with them written around its untouched image data otherwise.
    @Test(arguments: [false, true])
    func aFolderPhotoWithoutAnEditIsItsOriginal(credited: Bool) async throws {
        let root = makeFolder()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = root.appendingPathComponent("Library"), drags = root.appendingPathComponent("Drags")
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        let original = library.appendingPathComponent("DSCF0002.jpg")
        let context = try #require(CGContext(data: nil, width: 24, height: 12, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.fill(CGRect(x: 0, y: 0, width: 24, height: 12))
        let destination = try #require(CGImageDestinationCreateWithURL(original as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        try CGImageDestinationAddImage(destination, #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))

        let source = try FolderLibrarySource(folder: CatalogFolder(bookmark: Data(), displayName: "Trip"), url: library, store: CatalogStore.inMemory(),
                                             previewCache: PreviewCache(directory: root.appendingPathComponent(".previews")))
        await source.load()
        for _ in 0 ..< 400 where source.assets.isEmpty || source.isScanning {
            try await Task.sleep(for: .milliseconds(5))
        }
        let asset = try #require(source.assets.first)
        #expect(!asset.hasEdit)
        let credits = credited ? ExportCredits(author: "Jane Doe", copyright: "© 2026 Jane Doe") : ExportCredits()
        let url = try await OutgoingPhotoFile.write(asset, of: source, into: drags, credits: credits)
        #expect(url.lastPathComponent == "DSCF0002.jpg")
        guard credited else {
            #expect(try Data(contentsOf: url) == Data(contentsOf: original))
            return
        }
        let header = try ImageMetadataReader.read(url)
        #expect(header.author == "Jane Doe" && header.copyright == "© 2026 Jane Doe")
        let pixels = { (url: URL) throws -> Data in
            let image = try #require(CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
            return try #require(image.dataProvider?.data as Data?)
        }
        #expect(try pixels(url) == pixels(original))
        #expect(try ImageMetadataReader.read(original).author == nil, "the library's file is left alone")
    }

    /// Shared from the editor, the photo leaves with the edit on screen, before it is saved.
    @Test func thePhotoOpenInTheEditorLeavesWithItsUnsavedEdit() async throws {
        let folder = makeFolder()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = folder.appendingPathComponent("IMG_0003.png")
        let context = try #require(CGContext(data: nil, width: 32, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 32, height: 16))
        let destination = try #require(CGImageDestinationCreateWithURL(original as CFURL, UTType.png.identifier as CFString, 1, nil))
        try CGImageDestinationAddImage(destination, #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))

        let model = EditorModel(assetID: "stub", source: StubSource(imageURL: original), renderer: nil)
        await model.open()
        #expect(OutgoingPhotoFile.fileName(for: model) == "IMG_0003.png")
        model.recipe.global.exposure = 1
        // A drag from the canvas names its file before it is written: the edit on screen counts.
        #expect(OutgoingPhotoFile.fileName(for: model) == "IMG_0003.jpg")
        let url = try await OutgoingPhotoFile.write(model, into: folder.appendingPathComponent("Out"))
        #expect(url.lastPathComponent == "IMG_0003.jpg")
        let image = try #require(CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        let pixel = try #require(image.dataProvider?.data as Data?)
        // A stop brighter than the original's middle gray.
        #expect(pixel[0] > 160)
    }

    /// The name the Finder is told when the drag starts is the one the file gets.
    @Test func theNameToldAheadMatchesTheFile() {
        let plain = LibraryAsset(id: "a", pixelWidth: 4, pixelHeight: 3, creationDate: nil, isFavorite: false)
        var edited = plain
        edited.hasEdit = true
        var raw = plain
        raw.isRAW = true
        #expect(OutgoingPhotoFile.fileName(for: plain, original: "IMG_4435.HEIC") == "IMG_4435.HEIC")
        #expect(OutgoingPhotoFile.fileName(for: edited, original: "IMG_4435.HEIC") == "IMG_4435.jpg")
        #expect(OutgoingPhotoFile.fileName(for: raw, original: "DSCF0001.RAF") == "DSCF0001.jpg")
    }
}
