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
}
