import BenchKit
import CoreImage
import EditModel
import Foundation
import ImageIO
import RenderEngine

/// Scenario 6: a full-size JPEG export through `ExportRenderer.export`, and `ImageExporter`
/// called again and again as the previews and the saves for Photos do, against the same encode
/// through one shared context (what the audit suggests: `ImageExporter` makes a context per call).
enum ExportScenarios {
    static var all: [Scenario] {
        [Scenario("export") { try await run() }]
    }

    static func run() async throws -> [BenchResult] {
        let fixture = try PhotoFixture.shared()
        var adjustments = AdjustmentSet(exposure: 0.3, contrast: 0.2, clarity: 0.3)
        var hsl = HSL()
        hsl[.blue] = HSLValue(hue: 0.2, saturation: 0.2)
        adjustments.hsl = hsl
        let input = ExportInput(source: fixture.source, recipe: EditRecipe(adjustments: adjustments), metadataURL: fixture.url)
        let full = try await Measure.run("export/jpeg-24mp", iterations: 3, warmup: 1,
                                         detail: "ExportRenderer.export, original size, JPEG 0.92, exposure + contrast + clarity + HSL")
        { _ in
            _ = try await Task.detached(priority: .userInitiated) { try await ExportRenderer.export(input, settings: ExportSettings()) }.value
        }

        // A preview-sized image held in memory, so decoding is out of what is measured.
        let picture = try CIImage(cgImage: Fixtures.photo(width: 2048, height: 1365)).applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: 0.3])
        let perCall = try Bench.measure("export/image-exporter-2048", iterations: 20, warmup: 1,
                                        detail: "ImageExporter.jpegData on a 2048x1365 image: a new CIContext per call")
        { _ in
            _ = try ImageExporter.jpegData(for: picture)
        }
        let shared = CIContext(options: [.cacheIntermediates: false])
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        let options: [CIImageRepresentationOption: Any] = [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.92]
        let reused = try Bench.measure("export/shared-context-2048", iterations: 20, warmup: 1,
                                       detail: "the same encode through one CIContext kept between calls (comparison for the audit)")
        { _ in
            guard shared.jpegRepresentation(of: picture, colorSpace: sRGB, options: options) != nil else { throw BenchSetupError("No JPEG") }
        }
        return [full, perCall, reused]
    }
}
