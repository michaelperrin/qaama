import Foundation
import RenderEngine

/// The 24 MP photo most scenarios share, generated and decoded once per run, with a LUT library
/// holding one generated look. `main.swift` removes its folder when the run ends.
final class PhotoFixture {
    let folder: URL
    let url: URL
    let source: SourceImage
    let luts: LUTLibrary
    let lutName: String

    private static var current: PhotoFixture?

    static func shared() throws -> PhotoFixture {
        if let current {
            return current
        }
        let fixture = try PhotoFixture()
        current = fixture
        return fixture
    }

    static func cleanUp() {
        if let current {
            try? FileManager.default.removeItem(at: current.folder)
        }
        current = nil
    }

    private init() throws {
        folder = try Fixtures.temporaryFolder("photo")
        url = try Fixtures.photoFile(in: folder)
        source = try SourceImageLoader.load(.file(url))
        let cube = folder.appending(path: "Bench look.cube")
        try Fixtures.cubeFile(at: cube)
        luts = LUTLibrary(directory: folder.appending(path: "LUTs"))
        lutName = try luts.importFile(at: cube)
    }
}
