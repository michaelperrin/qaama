import CoreImage
import CoreImage.CIFilterBuiltins
import simd

/// The white balance of a layer: what its temperature and tint do to an image, and which of them
/// turn a color of the photo gray (the neutral gray picker).
///
/// Both go through `CITemperatureAndTint`, whose effect on a color is a matrix Core Image keeps to
/// itself. The picker therefore asks the filter rather than a formula of ours: it looks for the
/// setting whose render of the picked color is gray, so what it finds is right for the pipeline
/// whatever the filter does.
public nonisolated enum WhiteBalance {
    /// A position of the two sliders, each from -1 to +1.
    public struct Setting: Hashable, Sendable {
        public var temperature: Double
        public var tint: Double

        public init(temperature: Double, tint: Double) {
            self.temperature = temperature
            self.tint = tint
        }
    }

    /// Kelvin covered by the full temperature slider on either side of neutral.
    static let temperatureSpan = 2500.0
    /// Tint units of CITemperatureAndTint covered by the full tint slider.
    static let tintSpan = 100.0

    /// `image` warmer (+) or cooler (-), and more magenta (+) or greener (-).
    static func apply(temperature: Double, tint: Double, to image: CIImage) -> CIImage {
        guard temperature != 0 || tint != 0 else { return image }
        let balance = CIFilter.temperatureAndTint()
        balance.inputImage = image
        balance.neutral = CIVector(x: 6500, y: 0)
        // Moving the target away from neutral shifts the image the other way: a lower target
        // temperature makes the image warmer, which is what the slider promises.
        balance.targetNeutral = CIVector(x: 6500 - temperature * temperatureSpan, y: -tint * tintSpan)
        return balance.outputImage ?? image
    }

    // MARK: - Neutral gray

    /// The setting that turns gray what `image` shows around `point`: the average of a square of
    /// `radius` pixels on each side of it, so the grain of one pixel doesn't decide. `image` is
    /// what the white balance is applied to, in its own coordinates.
    ///
    /// When the sliders can't go that far (they stop at -1 and +1), the nearest setting they reach.
    /// Nil outside the image, and where it is too dark to tell a color cast from noise.
    ///
    /// Renders a few pixels: call it off the main actor. `context` is one that already holds the
    /// image decoded (the canvas's), or the square is decoded again for the occasion.
    public static func neutralizing(_ image: CIImage, around point: CGPoint, radius: CGFloat, context: CIContext? = nil) -> Setting? {
        color(of: image, around: point, radius: radius, context: context ?? Self.context).flatMap(neutralizing)
    }

    /// The average color around a point, in the working space (linear light, values above one kept).
    static func color(of image: CIImage, around point: CGPoint, radius: CGFloat, context: CIContext) -> SIMD3<Double>? {
        let extent = image.extent
        guard !extent.isInfinite, extent.contains(point) else { return nil }
        let reach = max(radius, 0.5)
        let square = CGRect(x: point.x - reach, y: point.y - reach, width: reach * 2, height: reach * 2).integral.intersection(extent)
        guard !square.isNull, square.width >= 1, square.height >= 1 else { return nil }
        let average = CIFilter.areaAverage()
        average.inputImage = image
        average.extent = square
        guard let output = average.outputImage else { return nil }
        let pixel = read(output, with: context)
        // Rendered premultiplied: a photo is opaque, an image that isn't there has no color.
        guard pixel.w > 0 else { return nil }
        return SIMD3(Double(pixel.x), Double(pixel.y), Double(pixel.z)) / Double(pixel.w)
    }

    /// The setting that turns `color` (linear, in the working space) gray, or the nearest one the
    /// sliders reach. Nil for a color too dark to tell its cast.
    ///
    /// Newton's method on the cast left by a setting, as the filter renders it: three renders of
    /// one pixel per step (the setting, and one a little further along each slider), a few steps.
    /// Measured: 0.4 ms per render and 4 ms for a search; 6 to 9 ms for a whole pick on 24 MP,
    /// reading the square included, once the photo is decoded.
    static func neutralizing(_ color: SIMD3<Double>) -> Setting? {
        guard color.max() >= darkestReadable, let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB),
              let picked = CIColor(red: color.x, green: color.y, blue: color.z, alpha: 1, colorSpace: linear) else { return nil }
        let pixel = CIImage(color: picked).cropped(to: unitPixel)

        // How far from gray `setting` leaves the color: red and blue against green, as shares of
        // its lightness. Nil when nothing is left of it to measure.
        func cast(at setting: SIMD2<Double>) -> SIMD2<Double>? {
            let rendered = read(apply(temperature: setting.x, tint: setting.y, to: pixel), with: context)
            let mean = Double(rendered.x + rendered.y + rendered.z) / 3
            guard mean > 0 else { return nil }
            return SIMD2(Double(rendered.x - rendered.y), Double(rendered.z - rendered.y)) / mean
        }

        var setting = SIMD2<Double>(0, 0)
        var best: (setting: SIMD2<Double>, cast: Double)?
        for _ in 0 ..< maximumSteps {
            guard let left = cast(at: setting) else { break }
            if best.map({ simd_length(left) < $0.cast }) ?? true {
                best = (setting, simd_length(left))
            }
            guard simd_length(left) > castTolerance,
                  let warmer = cast(at: setting + SIMD2(probe, 0)), let pinker = cast(at: setting + SIMD2(0, probe)) else { break }
            // How the cast moves along each slider, then the move that would cancel it.
            let alongTemperature = (warmer - left) / probe, alongTint = (pinker - left) / probe
            let determinant = alongTemperature.x * alongTint.y - alongTint.x * alongTemperature.y
            guard abs(determinant) > 1e-9 else { break }
            let move = SIMD2(alongTint.x * left.y - left.x * alongTint.y, left.x * alongTemperature.y - alongTemperature.x * left.y) / determinant
            // Held within the sliders at each step: past their ends the search would settle on a
            // setting the recipe can't hold.
            let next = simd_clamp(setting + move, SIMD2(repeating: -1), SIMD2(repeating: 1))
            guard simd_distance(next, setting) > settingTolerance else { break }
            setting = next
        }
        guard let best else { return nil }
        return Setting(temperature: rounded(best.setting.x), tint: rounded(best.setting.y))
    }

    /// Under this, in linear light (about 4 % of white on screen), a color is mostly noise.
    static let darkestReadable = 0.003
    /// Cast, as a share of the lightness, under which a color is gray: no step is worth it.
    private static let castTolerance = 0.0005
    /// Change of setting under which a step moved nothing.
    private static let settingTolerance = 0.0001
    /// How far along a slider the cast is measured again, to tell how it moves. Well past a
    /// hundredth: the filter leaves the image alone for a setting within that of neutral (measured:
    /// nothing at 0.01, the expected shift from 0.02 on), and a slope measured there would be flat.
    private static let probe = 0.05
    /// A search settles in four or five steps; one that hasn't by then is going nowhere.
    private static let maximumSteps = 12

    /// Thousandths of a slider: finer than the eye tells, and a recipe without sixteen digits.
    private static func rounded(_ value: Double) -> Double {
        (value * 1000).rounded() / 1000
    }

    private static let unitPixel = CGRect(x: 0, y: 0, width: 1, height: 1)
    private static let context = CIContext(options: [.cacheIntermediates: false, .name: "Qaama white balance"])

    /// The pixel at the origin of `image`, in the working space.
    private static func read(_ image: CIImage, with context: CIContext) -> SIMD4<Float> {
        var pixel = [Float](repeating: 0, count: 4)
        context.render(image, toBitmap: &pixel, rowBytes: 4 * MemoryLayout<Float>.size, bounds: unitPixel, format: .RGBAf, colorSpace: nil)
        return SIMD4(pixel[0], pixel[1], pixel[2], pixel[3])
    }
}
