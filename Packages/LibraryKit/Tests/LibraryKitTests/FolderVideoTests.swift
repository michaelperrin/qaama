import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import ImageIOKit
@testable import LibraryKit
import Testing
import UniformTypeIdentifiers

/// The videos of a folder: listed among its photos, read, counted, filtered and played.
@MainActor
struct FolderVideoTests {
    /// A one-second H.264 movie of gray frames, 64 × 48.
    private func writeMovie(to url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 48])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 48,
        ])
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0 ..< 10 {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 64, 48, kCVPixelFormatType_32BGRA, nil, &buffer)
            let pixels = try #require(buffer)
            CVPixelBufferLockBaseAddress(pixels, [])
            memset(CVPixelBufferGetBaseAddress(pixels), 128, CVPixelBufferGetDataSize(pixels))
            CVPixelBufferUnlockBaseAddress(pixels, [])
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(5))
            }
            #expect(adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10)))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: 10, timescale: 10))
        await writer.finishWriting()
        #expect(writer.status == .completed)
    }

    private func writeImage(to url: URL) {
        let context = CGContext(data: nil, width: 12, height: 6, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.fill(CGRect(x: 0, y: 0, width: 12, height: 6))
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        #expect(CGImageDestinationFinalize(destination))
    }

    private func makeFolder() async throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FolderVideoTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        writeImage(to: root.appendingPathComponent("a.png"))
        try await writeMovie(to: root.appendingPathComponent("clip.mov"))
        try Data("notes".utf8).write(to: root.appendingPathComponent("notes.txt"))
        return root
    }

    private func wait(until condition: @MainActor () -> Bool) async {
        for _ in 0 ..< 400 where !condition() {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test func aFolderListsItsVideosWithItsPhotosAndReadsThem() async throws {
        let root = try await makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try CatalogStore.inMemory()
        let source = FolderLibrarySource(folder: CatalogFolder(bookmark: Data(), displayName: "Source"), url: root, store: store,
                                         previewCache: PreviewCache(directory: root.appendingPathComponent(".previews")))
        await source.load()
        await wait { source.assets.count == 2 && source.assets.contains { $0.duration > 0 } }

        let video = try #require(source.assets.first { $0.isVideo })
        let photo = try #require(source.assets.first { !$0.isVideo })
        #expect(source.assets.count == 2)
        #expect(source.videoCount == 1)
        #expect(video.pixelWidth == 64 && video.pixelHeight == 48)
        #expect(abs(video.duration - 1) < 0.05)
        #expect(await source.resourceInfo(for: video).originalFileName == "clip.mov")
        #expect(await abs((source.details(for: video, allowingDownload: false).metadata?.duration ?? 0) - 1) < 0.05)

        // Played from its file, never edited; a photo has nothing to play.
        #expect(await source.playerItem(for: video) != nil)
        #expect(await source.playerItem(for: photo) == nil)
        await #expect(throws: LibrarySourceError.self) { try await source.editingInput(for: video) }

        // Rated like a photo, in a sidecar next to the file.
        try await source.setRating(4, for: video)
        await wait { source.asset(id: video.id)?.rating == 4 }
        #expect(try Sidecar.read(forImageAt: root.appendingPathComponent("clip.mov"))?.rating == 4)

        source.query.filters.mediaKind = .videos
        await wait { source.assets.count == 1 }
        #expect(source.assets.map(\.id) == [video.id])
        source.query.filters.mediaKind = .photos
        await wait { source.assets.first?.id == photo.id }
        #expect(source.assets.map(\.id) == [photo.id])
        #expect(source.videoCount == 0)
    }

    @Test func onlyVideosThatPlayAreListed() {
        #expect(ListedFile.isVideo(.quickTimeMovie))
        #expect(ListedFile.isVideo(.mpeg4Movie))
        #expect(!ListedFile.isVideo(.jpeg))
        #expect(!ListedFile.isVideo(.mp3), "a sound is no video")
        #expect(ListedFile.isListed(.png) && ListedFile.isListed(.quickTimeMovie) && !ListedFile.isListed(.plainText))
    }

    @Test func aVideoOfTheSameNameStaysOutOfARAWAndJPEGPair() {
        let folder = UUID()
        func item(_ path: String, isRAW: Bool = false, isVideo: Bool = false) -> CatalogItem {
            var item = CatalogItem(folderID: folder, relativePath: path, fileType: "", fileSize: 1, contentModified: .now, isRAW: isRAW)
            item.isVideo = isVideo
            return item
        }
        var items = [item("DSCF1.RAF", isRAW: true), item("DSCF1.JPG"), item("DSCF1.MOV", isVideo: true), item("IMG_2.HEIC"), item("IMG_2.MOV", isVideo: true)]
        FolderIndexer.pairRAWAndJPEG(&items)
        #expect(items[0].pairedItemID == items[1].id)
        #expect(items[1].pairedItemID == items[0].id)
        #expect(items[2].pairedItemID == nil)
        // A photo and the video of the same name stay two items.
        #expect(items[3].pairedItemID == nil && items[4].pairedItemID == nil)
    }

    @Test func droppedVideosAreCopiedIntoAFolderAndMadeVideosOfALibrary() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("FolderVideoTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let dropped = base.appendingPathComponent("Dropped"), destination = base.appendingPathComponent("Destination")
        try FileManager.default.createDirectory(at: dropped, withIntermediateDirectories: true)
        writeImage(to: dropped.appendingPathComponent("IMG_1.png"))
        try Data("movie".utf8).write(to: dropped.appendingPathComponent("IMG_1.mov"))
        try Data("notes".utf8).write(to: dropped.appendingPathComponent("notes.txt"))
        let files = ["IMG_1.png", "IMG_1.mov", "notes.txt"].map { dropped.appendingPathComponent($0) }

        let copied = PhotoFiles.copy(files, into: destination)
        #expect(copied.images.map(\.lastPathComponent).sorted() == ["IMG_1.mov", "IMG_1.png"])

        let photos = try DroppedPhotos.photos(from: files, staging: base.appendingPathComponent("Staging"))
        #expect(photos.map { $0.files.map(\.name) } == [["IMG_1.png"], ["IMG_1.mov"]])
        #expect(photos.map { $0.files.map(\.isMovie) } == [[false], [true]])
    }
}
