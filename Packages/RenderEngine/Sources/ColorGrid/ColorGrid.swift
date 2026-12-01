import Foundation

/// The 3D lookup tables RenderEngine builds per color setting: the selective color cube (33³
/// colors, rebuilt when a color mixer slider moves) and the color range mask cube (17³ colors).
///
/// In a target of its own, always compiled with optimization (see `Package.swift`): each table
/// evaluates its formula for tens of thousands of colors on the main actor, 21 ms unoptimized
/// against about 1 ms optimized for the selective color one. Pure Swift, no actor isolation, no
/// dependency: the formulas repeat those of EditModel (`HSL.Evaluator`, `ColorRange.weight`),
/// which are compiled without optimization in Debug, and RenderEngine's tests check that both
/// give the same tables.
///
/// Tables are RGBA floats, red changing fastest, as CIColorCubeWithColorSpace reads them.
package enum ColorGrid {
    /// A selective color setting, flattened: one entry per hue range, in the order of `centers`.
    package struct SelectiveColor: Sendable {
        /// Center hue of each range, in degrees, increasing.
        package var centers: [Double]
        /// Hue shift of each range, in degrees.
        package var hueShifts: [Double]
        package var saturationShifts: [Double]
        package var luminanceShifts: [Double]
        /// Indices of the ranges that carry a value; the others are skipped.
        package var active: [Int]

        package init(centers: [Double], hueShifts: [Double], saturationShifts: [Double], luminanceShifts: [Double], active: [Int]) {
            precondition(hueShifts.count == centers.count && saturationShifts.count == centers.count && luminanceShifts.count == centers.count)
            self.centers = centers
            self.hueShifts = hueShifts
            self.saturationShifts = saturationShifts
            self.luminanceShifts = luminanceShifts
            self.active = active
        }
    }

    /// A color range mask: a hue window with soft edges, above a minimum saturation.
    package struct HueWindow: Sendable {
        /// Center hue, 0…360 degrees.
        package var hue: Double
        /// Half-width of the window, in degrees.
        package var hueRange: Double
        package var saturationMinimum: Double
        /// Width of the ramps, 0…1 of the window and of the saturation axis.
        package var softness: Double

        package init(hue: Double, hueRange: Double, saturationMinimum: Double, softness: Double) {
            self.hue = hue
            self.hueRange = hueRange
            self.saturationMinimum = saturationMinimum
            self.softness = softness
        }
    }

    /// The table of a selective color setting.
    package static func selectiveColor(_ setting: SelectiveColor, dimension: Int) -> Data {
        let count = setting.centers.count
        // Gap to the next center, going clockwise, for each range.
        var gaps = [Double](repeating: 0, count: count)
        for index in 0 ..< count {
            var gap = setting.centers[(index + 1) % count] - setting.centers[index]
            if gap < 0 {
                gap += 360
            }
            gaps[index] = gap
        }
        return setting.centers.withUnsafeBufferPointer { centers in
            gaps.withUnsafeBufferPointer { gaps in
                setting.hueShifts.withUnsafeBufferPointer { hues in
                    setting.saturationShifts.withUnsafeBufferPointer { saturations in
                        setting.luminanceShifts.withUnsafeBufferPointer { luminances in
                            setting.active.withUnsafeBufferPointer { active in
                                table(dimension: dimension) { red, green, blue in
                                    adjust(red, green, blue, centers: centers, gaps: gaps, hues: hues, saturations: saturations,
                                           luminances: luminances, active: active)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// The table of a color range mask: every color maps to its gray weight.
    package static func hueWindow(_ window: HueWindow, dimension: Int) -> Data {
        table(dimension: dimension) { red, green, blue in
            let (hue, saturation, _) = rgbToHSL(red, green, blue)
            let weight = window.weight(hue: hue, saturation: saturation)
            return (weight, weight, weight)
        }
    }

    // MARK: - Tables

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

    // MARK: - Selective color

    /// `HSL.Evaluator.apply`, step for step.
    @inline(__always)
    private static func adjust(_ red: Double, _ green: Double, _ blue: Double, centers: UnsafeBufferPointer<Double>, gaps: UnsafeBufferPointer<Double>,
                               hues: UnsafeBufferPointer<Double>, saturations: UnsafeBufferPointer<Double>,
                               luminances: UnsafeBufferPointer<Double>, active: UnsafeBufferPointer<Int>) -> (Double, Double, Double)
    {
        guard !active.isEmpty else { return (red, green, blue) }
        var (h, s, l) = rgbToHSL(red, green, blue)
        guard s > 0.001 else { return (red, green, blue) }
        var hueShift = 0.0, saturationShift = 0.0, luminanceShift = 0.0
        let count = centers.count
        for index in active {
            var distance = h - centers[index]
            if distance > 180 {
                distance -= 360
            } else if distance < -180 {
                distance += 360
            }
            let halfWidth = distance >= 0 ? gaps[index] : gaps[(index + count - 1) % count]
            let t = abs(distance) / halfWidth
            guard t < 1 else { continue }
            let weight = 1 - (3 * t * t - 2 * t * t * t)
            hueShift += weight * hues[index]
            saturationShift += weight * saturations[index]
            luminanceShift += weight * luminances[index]
        }
        // Gray-ish pixels respond less: the shifts fade out with the saturation.
        let influence = s < 0.5 ? s * 2 : 1
        h += hueShift * influence
        if h >= 360 {
            h -= 360
        } else if h < 0 {
            h += 360
        }
        s *= 1 + saturationShift * influence
        if s > 1 {
            s = 1
        } else if s < 0 {
            s = 0
        }
        l += luminanceShift * influence * 0.25 * (1 - abs(2 * l - 1) * 0.5)
        if l > 1 {
            l = 1
        } else if l < 0 {
            l = 0
        }
        return hslToRGB(h, s, l)
    }

    // MARK: - Conversions

    /// `HSL.rgbToHSL`: hue in degrees, saturation and lightness 0…1.
    @inline(__always)
    package static func rgbToHSL(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let maximum = max(r, g, b), minimum = min(r, g, b)
        let l = (maximum + minimum) / 2
        let delta = maximum - minimum
        guard delta > 0.00001 else { return (0, 0, l) }
        let s = l > 0.5 ? delta / (2 - maximum - minimum) : delta / (maximum + minimum)
        var h: Double = if maximum == r {
            (g - b) / delta + (g < b ? 6 : 0)
        } else if maximum == g {
            (b - r) / delta + 2
        } else {
            (r - g) / delta + 4
        }
        h *= 60
        return (h, s, l)
    }

    /// `HSL.hslToRGB`.
    @inline(__always)
    package static func hslToRGB(_ h: Double, _ s: Double, _ l: Double) -> (Double, Double, Double) {
        guard s > 0 else { return (l, l, l) }
        let q = l < 0.5 ? l * (1 + s) : l + s - l * s
        let p = 2 * l - q
        let hue = h / 360
        return (channel(hue + 1 / 3, p, q), channel(hue, p, q), channel(hue - 1 / 3, p, q))
    }

    @inline(__always)
    private static func channel(_ t: Double, _ p: Double, _ q: Double) -> Double {
        var t = t
        if t < 0 {
            t += 1
        }
        if t > 1 {
            t -= 1
        }
        if t < 1 / 6 {
            return p + (q - p) * 6 * t
        }
        if t < 1 / 2 {
            return q
        }
        if t < 2 / 3 {
            return p + (q - p) * (2 / 3 - t) * 6
        }
        return p
    }
}

extension ColorGrid.HueWindow {
    /// `ColorRange.weight(hue:saturation:)`.
    @inline(__always)
    func weight(hue: Double, saturation: Double) -> Double {
        var distance = abs(hue - self.hue).truncatingRemainder(dividingBy: 360)
        if distance > 180 {
            distance = 360 - distance
        }
        let hueRamp = max(hueRange * softness, 0.0001)
        let hueWeight = distance <= hueRange ? 1 : max(0, 1 - (distance - hueRange) / hueRamp)
        // The saturation ramp sits below the minimum, so a gray pixel is never selected.
        let saturationRamp = max(saturationMinimum * softness, 0.0001)
        let saturationWeight = saturation >= saturationMinimum ? 1 : max(0, 1 - (saturationMinimum - saturation) / saturationRamp)
        return hueWeight * saturationWeight
    }
}
