import EditModel
import Foundation
@testable import RenderEngine
import Testing

/// The tables of `ColorGrid` (an optimized target running EditModel's formulas over the grid)
/// against the same tables built through the generic `ColorCube.data(transform:)`, color by color.
struct ColorCubeTests {
    /// Settings that exercise every branch: several ranges at once, both ends of each slider,
    /// shifts that wrap the hue around 0 and 360, a range set to zero but kept in the values.
    private static let settings: [HSL] = {
        var single = HSL()
        single[.blue] = HSLValue(hue: 0.4, saturation: 0.3)
        var wide = HSL()
        for (index, range) in HSL.ColorRange.allCases.enumerated() {
            let sign = index.isMultiple(of: 2) ? 1.0 : -1.0
            wide[range] = HSLValue(hue: sign, saturation: -sign * 0.7, luminance: sign * 0.9)
        }
        var reds = HSL()
        reds[.red] = HSLValue(hue: -1, saturation: 1, luminance: -1)
        reds[.magenta] = HSLValue(hue: 1, saturation: -1, luminance: 1)
        let kept = HSL(values: [:])
        var zero = kept
        zero.values[.green] = HSLValue()
        return [single, wide, reds, zero]
    }()

    @Test(arguments: settings)
    func theSelectiveColorCubeIsTheEvaluatorsColorForColor(_ hsl: HSL) {
        let evaluator = HSL.Evaluator(hsl)
        let reference = ColorCube.data { evaluator.apply(red: $0, green: $1, blue: $2) }
        #expect(ColorCube.data(for: hsl) == reference)
    }

    @Test(arguments: [ColorRange(), ColorRange(hue: 0, hueRange: 5, saturationMinimum: 0, softness: 1),
                      ColorRange(hue: 350, hueRange: 40, saturationMinimum: 0.6, softness: 0), ColorRange(hue: 120, hueRange: 180, saturationMinimum: 1, softness: 0.5)])
    func theColorMaskCubeIsTheRangesWeightColorForColor(_ range: ColorRange) {
        let dimension = MaskRenderer.colorCubeDimension
        let reference = ColorCube.data(dimension: dimension) { r, g, b in
            let (h, s, _) = HSL.rgbToHSL(r, g, b)
            let weight = range.weight(hue: h, saturation: s)
            return (weight, weight, weight)
        }
        #expect(ColorCube.data(for: range, dimension: dimension) == reference)
        // From the cache the second time, still the same.
        #expect(ColorCube.data(for: range, dimension: dimension) == reference)
    }
}
