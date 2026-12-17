import CoreImage
import CoreImage.CIFilterBuiltins
import EditModel
import Foundation
import Synchronization

/// Brightness and whites: one curve of the tones that raises or lowers the midtones (brightness)
/// and moves the white end (whites), black always staying black.
///
/// Not `CIColorControls.brightness`, which adds the same amount to every pixel: black turns gray
/// and white clips, the brightness of old editors, of little use on a photo. The curve is drawn on
/// display values (sRGB encoded), where midtones are what the eye sees as such, and read on each
/// pixel's brightest channel; the three channels are then multiplied by one gain, that channel's
/// value after the curve over its value before. Colors keep their hue and saturation, and the
/// curve never pushes a channel past white: a saturated sky whose blue is already at the top stays
/// as it is, where a curve per channel would wash it out to white.
///
/// The gain is a function of one value, sampled into a table that `CIColorCurves` reads in linear
/// light, built once per setting and kept for the last few (`gains(brightness:whites:)`). Values
/// above white (HDR, a RAW's headroom) take the gain of white, which is 1 unless the whites are
/// lowered: what the curve leaves alone at white, it leaves alone above.
nonisolated enum BrightnessAndWhites {
    /// How far middle gray (0.5 in display values) moves at the end of the brightness slider: to 0.8
    /// (about 1.5 stops brighter) or to 0.2.
    static let brightnessReach = 0.3
    /// Share of the display range the white end moves at the end of the whites slider: at +1, what
    /// was at 0.75 becomes white; at -1, white becomes 0.75.
    static let whitesSpan = 0.25
    /// Power of the whites curve's term c·x^p: the higher, the more it keeps to the brightest tones.
    static let whitesFalloff = 3.0
    /// Samples of the gain table, evenly spread over linear values 0…1: a step of 0.0002 keeps the
    /// shadows, where the gain changes fastest, smooth.
    static let samples = 4096

    static func apply(brightness: Double, whites: Double, to image: CIImage) -> CIImage {
        guard brightness != 0 || whites != 0, let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB),
              let lookup = CIFilter(name: "CIColorCurves") else { return image }
        let brightest = CIFilter.maximumComponent()
        brightest.inputImage = image
        lookup.setValue(brightest.outputImage, forKey: kCIInputImageKey)
        lookup.setValue(gains(brightness: brightness, whites: whites), forKey: "inputCurvesData")
        lookup.setValue(CIVector(x: 0, y: 1), forKey: "inputCurvesDomain")
        // Linear, so the table is indexed and read in the same values the gain multiplies.
        lookup.setValue(space, forKey: "inputColorSpace")
        guard let gain = lookup.outputImage else { return image }
        let multiply = CIFilter.multiplyCompositing()
        multiply.inputImage = gain
        multiply.backgroundImage = image
        return multiply.outputImage ?? image
    }

    // MARK: The curve, on display values 0…1

    static func curve(_ value: Double, brightness: Double, whites: Double) -> Double {
        whitesCurve(brightnessCurve(value, brightness), whites)
    }

    /// Schlick's bias, x / ((1/t − 2)(1 − x) + 1), which takes middle gray to t ("Fast Alternatives
    /// to Perlin's Bias and Gain Functions", 1994). Increasing whatever t, so the slider can go far
    /// without folding the highlights, as a bulge x + a·x(1 − x) does past a = 1; its inverse is the
    /// same curve with 1 − t, so darker undoes brighter; and its slope at black, t / (1 − t), stays
    /// finite, so the deepest shadows are neither blown up into noise nor crushed.
    static func brightnessCurve(_ value: Double, _ amount: Double) -> Double {
        guard amount != 0 else { return value }
        let middle = 0.5 + amount * brightnessReach
        return value / ((1 / middle - 2) * (1 - value) + 1)
    }

    /// x + c·x^p: little below the midtones, the white end moved by c. Raised, it reaches white
    /// before the end and clips there; lowered, its slope stays positive (1 − p·span), so the
    /// brightest tones are compressed, never folded.
    static func whitesCurve(_ value: Double, _ amount: Double) -> Double {
        guard amount != 0 else { return value }
        let coefficient: Double
        if amount > 0 {
            let white = 1 - amount * whitesSpan
            coefficient = (1 - white) / pow(white, whitesFalloff)
        } else {
            coefficient = amount * whitesSpan
        }
        return min(value + coefficient * pow(value, whitesFalloff), 1)
    }

    // MARK: The gain table

    /// RGB float samples of the gain for linear values 0…1 of the brightest channel, kept for the
    /// last few settings: moving another slider or undoing shouldn't build it again, and the
    /// preview, the histogram and the export share it.
    static func gains(brightness: Double, whites: Double) -> Data {
        let key = Setting(brightness: brightness, whites: whites)
        if let cached = cache.withLock({ $0.first { $0.key == key }?.data }) {
            return cached
        }
        var floats = [Float32](repeating: 0, count: samples * 3)
        let last = Double(samples - 1)
        for index in 0 ..< samples {
            // Black itself has no ratio: the gain just above it, which the slope at black gives.
            let linear = max(Double(index) / last, 1e-6)
            let gain = Float32(decoded(curve(encoded(linear), brightness: brightness, whites: whites)) / linear)
            floats[index * 3] = gain
            floats[index * 3 + 1] = gain
            floats[index * 3 + 2] = gain
        }
        let built = floats.withUnsafeBufferPointer { Data(buffer: $0) }
        cache.withLock { entries in
            entries.insert((key, built), at: 0)
            if entries.count > 4 {
                entries.removeLast()
            }
        }
        return built
    }

    private struct Setting: Equatable {
        let brightness: Double
        let whites: Double
    }

    private static let cache = Mutex<[(key: Setting, data: Data)]>([])

    /// The sRGB transfer function, linear light to display value, and back.
    static func encoded(_ linear: Double) -> Double {
        linear <= 0.003_130_8 ? linear * 12.92 : 1.055 * pow(linear, 1 / 2.4) - 0.055
    }

    static func decoded(_ display: Double) -> Double {
        display <= 0.040_45 ? display / 12.92 : pow((display + 0.055) / 1.055, 2.4)
    }
}
