import CoreGraphics
import Foundation
import ImageIO
@testable import LibraryKit
import Testing
import UniformTypeIdentifiers

/// All Files: every photo of every folder added, a folder added later included.
@MainActor
struct AllFilesTests {
    private func makeFolder(_ name: String, images: [String], in base: URL) throws -> URL {
        let folder = base.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for image in images {
            let context = CGContext(data: nil, width: 8, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            let destination = CGImageDestinationCreateWithURL(folder.appendingPathComponent(image) as CFURL, UTType.png.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(destination, context.makeImage()!, nil)
            CGImageDestinationFinalize(destination)
        }
        return folder
    }

    private func wait(until condition: @MainActor () -> Bool) async {
        for _ in 0 ..< 400 where !condition() {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test func aFolderAddedLaterShowsInAllFiles() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("AllFilesTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let first = try makeFolder("Jonna", images: ["a.png", "b.png"], in: base)
        let second = try makeFolder("Desktop", images: ["c.png"], in: base)
        let catalog = try LibraryCatalog(store: CatalogStore.inMemory(), previewCache: PreviewCache(directory: base.appendingPathComponent("Previews")))
        await catalog.load()
        try await catalog.addFolder(first)
        await catalog.allFiles.load()
        await wait { catalog.allFiles.assets.count == 2 }
        #expect(catalog.allFiles.assets.count == 2)

        // Added once All Files is open, and listed (scanned) by opening it, as a click in the sidebar does.
        let added = try await catalog.addFolder(second)
        await added.load()
        await wait { catalog.allFiles.assets.count == 3 }
        #expect(catalog.allFiles.assets.count == 3)

        // Later on, as when All Files is shown again: a change of query weaves again.
        catalog.allFiles.query.searchText = ""
        catalog.allFiles.query.ascending.toggle()
        await wait { false }
        #expect(catalog.allFiles.assets.count == 3, "still every folder")
    }

    /// A grid sent to a photo as the filters are lifted looks its row up once the library says it
    /// is done: the row must then be the whole listing's.
    @Test func aQueryIsAppliedOnceItsListingIsWoven() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("AllFilesTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let folder = try makeFolder("Jonna", images: ["a.png", "b.png", "c.png"], in: base)
        let catalog = try LibraryCatalog(store: CatalogStore.inMemory(), previewCache: PreviewCache(directory: base.appendingPathComponent("Previews")))
        await catalog.load()
        let source = try await catalog.addFolder(folder)
        let all = catalog.allFiles
        await all.load()
        await wait { all.assets.count == 3 && !all.isApplyingQuery }
        let photo = try #require(all.assets.last)
        #expect(all.wholeLibrary(of: photo) == .folder(source.id))

        for (search, count) in [("nothing", 0), ("", 3)] {
            all.query.searchText = search
            #expect(all.isApplyingQuery)
            for _ in 0 ..< 2000 where all.isApplyingQuery {
                try await Task.sleep(for: .milliseconds(1))
            }
            #expect(!all.isApplyingQuery && all.assets.count == count)
        }
        #expect(all.index(of: photo.id) == 2)
    }

    @Test func eachPartOfALibraryKnowsItsWhole() async throws {
        let catalog = try LibraryCatalog(store: CatalogStore.inMemory())
        await catalog.load()
        let folder = UUID()
        let preset = try #require(catalog.filterPresets.add(named: "Best", library: .folder(id: folder, path: "2026"), settings: LibraryFilterSettings(), undoManager: nil))
        #expect(catalog.wholeLibrary(of: .photos) == .one(.photos))
        #expect(catalog.wholeLibrary(of: .photosAlbum("album")) == .one(.photos))
        #expect(catalog.wholeLibrary(of: .subfolder(folder, "2026")) == .one(.folder(folder)))
        #expect(catalog.wholeLibrary(of: .filterPreset(preset.id)) == .one(.folder(folder)))
        #expect(catalog.wholeLibrary(of: .allFiles) == .one(.allFiles))
        #expect(catalog.wholeLibrary(of: .keyword("Lapland")) == .ofEachPhoto)
        #expect(catalog.wholeLibrary(of: .filterPreset(UUID())) == nil)
        #expect(catalog.wholeLibrary(of: .recentlyDeleted) == nil && catalog.wholeLibrary(of: .device("card")) == nil)
        let photo = SampleLibrarySource(count: 1).assets[0]
        #expect(catalog.photos.wholeLibrary(of: photo) == .photos && catalog.recentlyDeleted.wholeLibrary(of: photo) == nil)
    }
}
