import EditModel
import Foundation

/// The 3D lookup tables RenderEngine builds per color setting: the selective color cube (33³
/// colors, rebuilt when a color mixer slider moves) and the color range mask cube (17³ colors).
///
/// In a target of its own, always compiled with optimization (see `Package.swift`), as EditModel
/// is: each table evaluates its formula for tens of thousands of colors on the main actor, 21 ms
/// unoptimized against about 1 ms optimized for the selective color one. The formulas are
/// EditModel's (`HSL.Evaluator`, `ColorRange.weight`); this target only runs the loop over the grid.
///
/// Tables are RGBA floats, red changing fastest, as CIColorCubeWithColorSpace reads them.
package enum ColorGrid {
    /// The table of a selective color setting.
    package static func selectiveColor(_ evaluator: HSL.Evaluator, dimension: Int) -> Data {
        table(dimension: dimension) { red, green, blue in
            let output = evaluator.apply(red: red, green: green, blue: blue)
            return (output.red, output.green, output.blue)
        }
    }

    /// The table of a color range mask: every color maps to its gray weight.
    package static func colorRange(_ range: ColorRange, dimension: Int) -> Data {
        table(dimension: dimension) { red, green, blue in
            let (hue, saturation, _) = HSL.rgbToHSL(red, green, blue)
            let weight = range.weight(hue: hue, saturation: saturation)
            return (weight, weight, weight)
        }
    }

    /// Every color of a grid through `transform`, clamped to 0…1. Inlined into its callers, so the
    /// transform is too.
    @inline(__always)
    private static func table(dimension: Int, _ transform: (Double, Double, Double) -> (Double, Double, Double)) -> Data {
        let total = dimension * dimension * dimension * 4
        var floats = [Float32](repeating: 0, count: total)
        let step = Double(dimension - 1)
        floats.withUnsafeMutableBufferPointer { buffer in
            var offset = 0
            for blue in 0 ..< dimension {
                for green in 0 ..< dimension {
                    for red in 0 ..< dimension {
                        let output = transform(Double(red) / step, Double(green) / step, Double(blue) / step)
                        buffer[offset] = Float32(clamped(output.0))
                        buffer[offset + 1] = Float32(clamped(output.1))
                        buffer[offset + 2] = Float32(clamped(output.2))
                        buffer[offset + 3] = 1
                        offset += 4
                    }
                }
            }
        }
        return floats.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    @inline(__always)
    private static func clamped(_ value: Double) -> Double {
        min(max(value, 0), 1)
    }
}
