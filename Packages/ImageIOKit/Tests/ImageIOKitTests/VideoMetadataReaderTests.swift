import AVFoundation
import CoreVideo
import Foundation
@testable import ImageIOKit
import Testing
import UniformTypeIdentifiers

struct VideoMetadataReaderTests {
    /// Writes a short H.264 movie of gray frames, with the metadata a camera or a phone would add.
    private func makeMovie(at url: URL, width: Int = 64, height: Int = 48, frames: Int = 10, turned: Bool = false,
                           metadata: [(AVMetadataIdentifier, String)] = []) async throws
    {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ])
        if turned {
            input.transform = CGAffineTransform(rotationAngle: .pi / 2)
        }
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.metadata = metadata.map { identifier, value in
            let item = AVMutableMetadataItem()
            item.identifier = identifier
            item.value = value as NSString
            item.dataType = kCMMetadataBaseDataType_UTF8 as String
            return item
        }
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0 ..< frames {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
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
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frames), timescale: 10))
        await writer.finishWriting()
        #expect(writer.status == .completed, "\(writer.error?.localizedDescription ?? "")")
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VideoMetadataReaderTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func readsSizeDurationDatePlaceAndCamera() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("clip.mov")
        try await makeMovie(at: url, metadata: [
            (.quickTimeMetadataCreationDate, "2021-11-12T08:30:00+0100"),
            (.quickTimeMetadataLocationISO6709, "+48.8584+002.2945+035.000/"),
            (.quickTimeMetadataMake, "Apple"),
            (.quickTimeMetadataModel, "iPhone 13"),
        ])

        let metadata = try await VideoMetadataReader.read(url)
        #expect(metadata.pixelWidth == 64 && metadata.pixelHeight == 48)
        #expect(abs((metadata.duration ?? 0) - 1) < 0.05)
        #expect(metadata.captureDate == ISO8601DateFormatter().date(from: "2021-11-12T07:30:00Z"))
        #expect(metadata.location?.isAlmostEqual(to: GeoCoordinate(latitude: 48.8584, longitude: 2.2945)) == true)
        #expect(metadata.cameraMake == "Apple")
        #expect(metadata.cameraModel == "iPhone 13")
        // How it is encoded, as the Info panel tells it.
        #expect(metadata.videoCodec == "H.264")
        #expect(metadata.videoKind == UTType.quickTimeMovie.localizedDescription)
        #expect(abs((metadata.frameRate ?? 0) - 10) < 0.5)
        #expect((metadata.bitRate ?? 0) > 0)
    }

    @Test func namesCodecsAsPeopleDo() {
        func code(_ text: String) -> FourCharCode {
            text.utf8.reduce(0) { $0 << 8 | FourCharCode($1) }
        }
        #expect(VideoMetadataReader.codecName(code("avc1")) == "H.264")
        #expect(VideoMetadataReader.codecName(code("hvc1")) == "HEVC")
        #expect(VideoMetadataReader.codecName(code("apch")) == "Apple ProRes")
        // One not listed keeps the four characters the file names it by.
        #expect(VideoMetadataReader.codecName(code("xyz ")) == "xyz")
    }

    @Test func aVideoRecordedSidewaysTellsItsSizeAsItPlays() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("upright.mov")
        try await makeMovie(at: url, turned: true)

        let metadata = try await VideoMetadataReader.read(url)
        #expect(metadata.pixelWidth == 48 && metadata.pixelHeight == 64)
        #expect(metadata.location == nil)
        #expect(metadata.cameraModel == nil)
    }

    @Test func aFileThatIsNoVideoIsUnreadable() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("broken.mov")
        try Data("not a movie".utf8).write(to: url)
        await #expect(throws: VideoMetadataReader.ReadError.self) { try await VideoMetadataReader.read(url) }
    }

    @Test func readsPositionsAsVideosWriteThem() {
        #expect(VideoMetadataReader.location(fromISO6709: "+48.8584+002.2945+035.000/") == GeoCoordinate(latitude: 48.8584, longitude: 2.2945))
        #expect(VideoMetadataReader.location(fromISO6709: "-33.8688+151.2093/") == GeoCoordinate(latitude: -33.8688, longitude: 151.2093))
        #expect(VideoMetadataReader.location(fromISO6709: "+40.7128-074.0060/") == GeoCoordinate(latitude: 40.7128, longitude: -74.006))
        // No fix, out of range, or not a position.
        #expect(VideoMetadataReader.location(fromISO6709: "+00.0000+000.0000/") == nil)
        #expect(VideoMetadataReader.location(fromISO6709: "+95.0000+002.0000/") == nil)
        #expect(VideoMetadataReader.location(fromISO6709: "Paris") == nil)
    }
}
