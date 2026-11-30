import CoreImage
import EditModel
@testable import EditorKit
import Foundation
import ImageIO
import LibraryKit
import RenderEngine
import Testing
import UniformTypeIdentifiers

@MainActor
struct DraggedPhotoFileTests {
    private func makeFolder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("DraggedPhotoFileTests-\(UUID().uuidString)", isDirectory: true)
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
        let url = try await DraggedPhotoFile.write(makeItem(), into: folder)
        #expect(url.lastPathComponent == "DSCF0001.jpg")
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        #expect(CGImageSourceGetType(source) as String? == "public.jpeg")
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        // The crop of the recipe applies: half of 400 px.
        #expect(properties[kCGImagePropertyPixelWidth] as? Int == 200)
        #expect(properties[kCGImagePropertyPixelHeight] as? Int == 200)
    }

    @Test func photosOfTheSameNameGetFilesOfTheirOwn() async throws {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = try await DraggedPhotoFile.write(makeItem(), into: folder)
        let second = try await DraggedPhotoFile.write(makeItem(), into: folder)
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
        DraggedPhotoFile.removeExpired(in: folder, now: Date())
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(FileManager.default.fileExists(atPath: recent.path))
    }

    /// A photo without an edit leaves as Photos lets it: its original, byte for byte.
    @Test func aFolderPhotoWithoutAnEditIsItsOriginal() async throws {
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
        let url = try await DraggedPhotoFile.write(asset, of: source, into: drags)
        #expect(url.lastPathComponent == "DSCF0002.jpg")
        #expect(try Data(contentsOf: url) == Data(contentsOf: original))
    }
}
