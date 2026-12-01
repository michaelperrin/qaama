import Foundation
@testable import HealingFill
import Testing

/// `FillPixels` against the plain loops `RetouchRenderer` used to run, on generated pixels.
struct FillPixelsTests {
    private let width = 37, height = 23

    /// Deterministic values in 0…1, some beyond (a RAW's highlights).
    private func values(_ count: Int, seed: UInt64) -> [Float] {
        var state = seed
        return (0 ..< count).map { _ in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Float(state >> 40) / Float(1 << 24) * 1.2
        }
    }

    /// A blob of set pixels, not touching the borders.
    private func hole() -> [UInt8] {
        (0 ..< width * height).map { index in
            let x = index % width, y = index / width
            return (x - 15) * (x - 15) + (y - 11) * (y - 11) < 40 || (x == 30 && y == 4) ? 1 : 0
        }
    }

    @Test func theBitmapDropsAlphaAndKeepsTheRest() {
        let rgba = values(width * height * 4, seed: 1)
        var reference = FillBitmap(width: width, height: height)
        for index in 0 ..< width * height {
            reference.rgb[index * 3] = rgba[index * 4]
            reference.rgb[index * 3 + 1] = rgba[index * 4 + 1]
            reference.rgb[index * 3 + 2] = rgba[index * 4 + 2]
        }
        #expect(FillPixels.bitmap(fromRGBA: rgba, width: width, height: height) == reference)
    }

    @Test func thresholdKeepsWhatIsAboveMidGray() {
        var mask: [UInt8] = (0 ... 255).map(UInt8.init)
        FillPixels.threshold(&mask)
        #expect(mask == (0 ... 255).map { $0 > 127 ? 1 : 0 })
    }

    @Test func tightBoundsHoldEverySetPixel() {
        #expect(FillPixels.tightBounds(of: hole(), width: width, height: height) == FillPixels.Rect(x: 9, y: 4, width: 22, height: 14))
        #expect(FillPixels.tightBounds(of: [UInt8](repeating: 0, count: 12), width: 4, height: 3) == nil)
        #expect(FillPixels.tightBounds(of: [0, 0, 0, 1], width: 2, height: 2) == FillPixels.Rect(x: 1, y: 1, width: 1, height: 1))
    }

    @Test func thePatchIsTheFilledRegionPremultiplied() throws {
        let filled = FillBitmap(width: width, height: height, rgb: values(width * height * 3, seed: 2))
        let mask = hole()
        let bounds = try #require(FillPixels.tightBounds(of: mask, width: width, height: height))
        var reference = [Float](repeating: 0, count: bounds.width * bounds.height * 4)
        for y in 0 ..< bounds.height {
            for x in 0 ..< bounds.width {
                let source = (bounds.y + y) * width + bounds.x + x
                guard mask[source] != 0 else { continue }
                let target = (y * bounds.width + x) * 4
                reference[target] = filled.rgb[source * 3]
                reference[target + 1] = filled.rgb[source * 3 + 1]
                reference[target + 2] = filled.rgb[source * 3 + 2]
                reference[target + 3] = 1
            }
        }
        #expect(FillPixels.patch(of: filled, hole: mask, in: bounds) == reference)
    }
}
