import CoreImage
import Foundation
@testable import RenderEngine
import Testing

struct BrightnessAndWhitesTests {
    private let steps = (0 ... 200).map { Double($0) / 200 }

    @Test func theCurvesKeepTheirEndsAndNeverFold() {
        for brightness in [-1.0, -0.4, 0.4, 1] {
            #expect(BrightnessAndWhites.curve(0, brightness: brightness, whites: 0) == 0)
            #expect(abs(BrightnessAndWhites.curve(1, brightness: brightness, whites: 0) - 1) < 1e-9)
        }
        for brightness in [-1.0, 0, 1] {
            for whites in [-1.0, 0, 1] {
                let values = steps.map { BrightnessAndWhites.curve($0, brightness: brightness, whites: whites) }
                #expect(zip(values, values.dropFirst()).allSatisfy { $0 <= $1 }, "monotonic at \(brightness), \(whites)")
            }
        }
    }

    @Test func brightnessTakesMiddleGrayWhereItSays() {
        let reach = BrightnessAndWhites.brightnessReach
        #expect(abs(BrightnessAndWhites.brightnessCurve(0.5, 1) - (0.5 + reach)) < 1e-9)
        #expect(abs(BrightnessAndWhites.brightnessCurve(0.5, -1) - (0.5 - reach)) < 1e-9)
    }

    @Test func darkerUndoesBrighter() {
        for value in steps {
            let there = BrightnessAndWhites.brightnessCurve(value, 0.7)
            #expect(abs(BrightnessAndWhites.brightnessCurve(there, -0.7) - value) < 1e-9)
        }
    }

    @Test func whitesMoveTheWhiteEnd() {
        let span = BrightnessAndWhites.whitesSpan
        #expect(abs(BrightnessAndWhites.whitesCurve(1 - span, 1) - 1) < 1e-9, "raised: what was below white reaches it")
        #expect(BrightnessAndWhites.whitesCurve(0.9, 1) == 1, "and above it, clips")
        #expect(abs(BrightnessAndWhites.whitesCurve(1, -1) - (1 - span)) < 1e-9, "lowered: white comes down")
        #expect(abs(BrightnessAndWhites.whitesCurve(0.2, 1) - 0.2) < 0.02, "the shadows barely move")
    }

    @Test func aboveWhiteTheGainIsWhites() throws {
        let linear = try #require(CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
        let context = CIContext(options: [.useSoftwareRenderer: true])
        func render(_ value: Double, brightness: Double, whites: Double) throws -> Float {
            let image = try CIImage(color: #require(CIColor(red: value, green: value / 2, blue: 0, colorSpace: linear)))
                .cropped(to: CGRect(x: 0, y: 0, width: 1, height: 1))
            var pixel = [Float](repeating: 0, count: 4)
            context.render(BrightnessAndWhites.apply(brightness: brightness, whites: whites, to: image), toBitmap: &pixel, rowBytes: 16,
                           bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: linear)
            #expect(abs(pixel[1] / pixel[0] - 0.5) < 0.01, "one gain for every channel")
            return pixel[0]
        }
        #expect(try abs(render(2, brightness: 1, whites: 0) - 2) < 0.01, "brightness leaves an HDR value where it was")
        #expect(try abs(render(2, brightness: 0, whites: 1) - 2) < 0.01, "and so do raised whites")
        let lowered = try render(2, brightness: 0, whites: -1)
        let white = BrightnessAndWhites.decoded(1 - BrightnessAndWhites.whitesSpan)
        #expect(abs(Double(lowered) - 2 * white) < 0.02, "lowered whites bring it down as much as white")
    }
}
