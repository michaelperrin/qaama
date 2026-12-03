import CoreGraphics
import Foundation
import ImageIO
@testable import LibraryKit
import Testing
import UniformTypeIdentifiers

/// Image files dropped on the Photos library, made into the photos it creates.
struct DroppedPhotosTests {
    @Test func aRAWAndItsJPEGMakeOnePhotoAndTheFilesDroppedStay() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("DroppedPhotosTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let dropped = base.appendingPathComponent("Dropped"), other = base.appendingPathComponent("Other")
        for directory in [dropped, other] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        func image(_ url: URL) {
            let context = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(destination, context.makeImage()!, nil)
            CGImageDestinationFinalize(destination)
        }
        image(dropped.appendingPathComponent("DSCF1.jpg"))
        try Data([0x46, 0x55, 0x4A, 0x49]).write(to: dropped.appendingPathComponent("DSCF1.RAF"))
        image(dropped.appendingPathComponent("IMG_2.jpg"))
        image(other.appendingPathComponent("IMG_2.jpg"))
        try Data("notes".utf8).write(to: dropped.appendingPathComponent("notes.txt"))
        let files = ["DSCF1.RAF", "DSCF1.jpg", "IMG_2.jpg", "notes.txt"].map { dropped.appendingPathComponent($0) } + [other.appendingPathComponent("IMG_2.jpg")]

        let photos = try DroppedPhotos.photos(from: files, staging: base.appendingPathComponent("Staging"))

        #expect(photos.map { $0.files.map(\.name) } == [["DSCF1.RAF", "DSCF1.jpg"], ["IMG_2.jpg"], ["IMG_2.jpg"]])
        #expect(photos[0].files.map(\.isRAW) == [true, false])
        // Copies, each its own: the library takes them away, the files dropped stay.
        let copies = photos.flatMap(\.files).map(\.url)
        #expect(Set(copies).count == 4 && copies.allSatisfy { $0.path.hasPrefix(base.appendingPathComponent("Staging").path) })
        #expect(files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
    }
}
