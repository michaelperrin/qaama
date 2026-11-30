import CoreImage
import Foundation
@testable import RenderEngine
import Testing

struct ClippingOverlayTests {
    private let context = CIContext()

    /// Four 8 x 8 squares side by side: black, white, pure red (one channel blown out) and mid gray.
    private var squares: CIImage {
        let colors = [CIColor(red: 0, green: 0, blue: 0), CIColor(red: 1, green: 1, blue: 1),
                      CIColor(red: 1, green: 0, blue: 0), CIColor(red: 0.5, green: 0.5, blue: 0.5)]
        return colors.enumerated().reduce(CIImage.empty()) { image, square in
            CIImage(color: square.element).cropped(to: CGRect(x: square.offset * 8, y: 0, width: 8, height: 8)).composited(over: image)
        }
    }

    private func color(of image: CIImage, square: Int) -> [UInt8] {
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(image, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: square * 8 + 4, y: 4, width: 1, height: 1),
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return Array(pixel[0 ..< 3])
    }

    /// Equal within the rounding of one more pass through Core Image (0.5 lands on 127 or 128).
    private func same(_ first: [UInt8], _ second: [UInt8]) -> Bool {
        zip(first, second).allSatisfy { abs(Int($0) - Int($1)) <= 1 }
    }

    @Test func onlyPureBlackAndPureWhiteCount() {
        let image = squares
        #expect(ClippingOverlay.share(of: .shadows, in: image) == 0.25)
        #expect(ClippingOverlay.share(of: .highlights, in: image) == 0.25)
        #expect(ClippingOverlay.zones(in: image) == [.shadows, .highlights])

        let gray = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 8))
        #expect(ClippingOverlay.zones(in: gray).isEmpty)
        // Almost black and almost white still hold detail.
        let near = CIImage(color: CIColor(red: 0.02, green: 0.02, blue: 0.02)).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 8))
            .composited(over: CIImage(color: CIColor(red: 0.98, green: 0.98, blue: 0.98)).cropped(to: CGRect(x: 0, y: 0, width: 16, height: 8)))
        #expect(ClippingOverlay.zones(in: near).isEmpty)
        #expect(ClippingOverlay.zones(in: CIImage.empty()).isEmpty)
    }

    @Test func lightBeyondWhiteIsClipped() {
        // What an edit pushes past the display's white, in the extended range Core Image works in.
        let blown = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 8))
            .applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: 2])
        #expect(ClippingOverlay.zones(in: blown) == [.highlights])
    }

    @Test func tintsTheZonesAskedAndNothingElse() {
        let image = squares
        let original = (0 ..< 4).map { color(of: image, square: $0) }

        let untouched = ClippingOverlay.apply([], to: image)
        #expect((0 ..< 4).allSatisfy { same(color(of: untouched, square: $0), original[$0]) })

        let shadows = ClippingOverlay.apply(.shadows, to: image)
        let blue = color(of: shadows, square: 0)
        #expect(blue[2] > 200 && blue[0] < 100, "pure black turns blue")
        #expect((1 ..< 4).allSatisfy { same(color(of: shadows, square: $0), original[$0]) })

        let both = ClippingOverlay.apply([.shadows, .highlights], to: image)
        let red = color(of: both, square: 1)
        #expect(red[0] > 200 && red[2] < 100, "pure white turns red")
        #expect(color(of: both, square: 0) == blue)
        #expect(same(color(of: both, square: 2), original[2]), "a saturated color is not a clipped zone")
        #expect(same(color(of: both, square: 3), original[3]))
        #expect(both.extent == image.extent)
    }

    @Test func theHistogramTellsWhichZonesAreClipped() throws {
        #expect(try #require(HistogramComputer.compute(squares)).clipping == [.shadows, .highlights])
        let gray = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 8))
        #expect(try #require(HistogramComputer.compute(gray)).clipping.isEmpty)
    }
}
