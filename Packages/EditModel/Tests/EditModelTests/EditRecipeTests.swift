@testable import EditModel
import Foundation
import simd
import Testing

struct EditRecipeTests {
    @Test func defaultRecipeIsIdentity() {
        #expect(EditRecipe().isIdentity)
        #expect(EditRecipe(exposure: 0.5).layers.count == 1)
        #expect(!EditRecipe(exposure: 0.5).isIdentity)
        var disabled = EditRecipe(exposure: 0.5)
        disabled.layers[0].isEnabled = false
        #expect(disabled.isIdentity)
    }

    @Test func clampsAndNormalizesValues() {
        let set = AdjustmentSet(exposure: 10, contrast: -5, saturation: 0)
        #expect(set.exposure == 3 && set.contrast == -1)
        #expect(set.saturation == nil, "a neutral value is stored as absent")
        #expect(AdjustmentSet(exposure: 0) == AdjustmentSet())
        #expect(AdjustmentSet(temperature: 4).temperature == 1)
        #expect(AdjustmentSet.all.count == 16)
        #expect(AdjustmentSet(grain: -1).grain == nil, "grain has no negative side")
        #expect(AdjustmentSet.range(of: \.exposure) == -3 ... 3 && AdjustmentSet.range(of: \.shadows) == -1 ... 1)
    }

    @Test func newAdjustmentsRoundTripAndCountTowardIdentity() throws {
        let set = AdjustmentSet(temperature: 0.3, tint: -0.2, highlights: -0.5, shadows: 0.4, vibrance: 0.6)
        #expect(!set.isIdentity)
        let recipe = EditRecipe(adjustments: set)
        let reloaded = try EditRecipe(jsonData: recipe.jsonData())
        #expect(reloaded.global == set)
        #expect(try String(decoding: recipe.jsonData(), as: UTF8.self).contains("\"highlights\":-0.5"))
    }

    @Test func roundTripsThroughJSON() throws {
        var recipe = EditRecipe(exposure: 1.25, contrast: -0.3)
        var skyMask = Mask(.sky)
        skyMask.isInverted = true
        recipe.layers.append(AdjustmentLayer(mask: skyMask, adjustments: AdjustmentSet(saturation: 0.4)))
        let data = try recipe.jsonData()
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("\"version\":2") && text.contains("\"layers\":["))
        #expect(text.contains("\"exposure\":1.25") && !text.contains("saturation\":0,"))
        #expect(text.contains("\"sky\""))

        let reloaded = try EditRecipe(jsonData: data)
        #expect(reloaded == recipe)
        #expect(reloaded.global.exposure == 1.25)
        #expect(reloaded.layers[1].mask?.components.first?.kind == .sky)
    }

    @Test func globalLayerIsEditableInPlace() {
        var recipe = EditRecipe()
        recipe.global.exposure = 2
        #expect(recipe.layers[0].adjustments.exposure == 2)
        recipe.layers = []
        recipe.global.contrast = 0.5
        #expect(recipe.layers.count == 1 && recipe.global.contrast == 0.5)
    }

    @Test func rejectsOtherVersions() {
        let newer = Data(#"{"version":99,"layers":[]}"#.utf8)
        #expect(throws: EditRecipe.DecodingError.unsupportedVersion(99)) { try EditRecipe(jsonData: newer) }
        let old = Data(#"{"version":1,"exposure":0.5,"contrast":0,"saturation":0}"#.utf8)
        #expect(throws: EditRecipe.DecodingError.unsupportedVersion(1)) { try EditRecipe(jsonData: old) }
        let missing = Data(#"{"layers":[]}"#.utf8)
        #expect(throws: EditRecipe.DecodingError.unsupportedVersion(0)) { try EditRecipe(jsonData: missing) }
    }

    @Test func readingClampsOutOfRangeValues() throws {
        let data = Data(#"{"version":2,"layers":[{"id":"6F0E6C5A-0000-4000-8000-000000000000","isEnabled":true,"adjustments":{"exposure":40}}]}"#.utf8)
        #expect(try EditRecipe(jsonData: data).global.exposure == 3)
    }
}

struct GeometryTests {
    @Test func identityAndClamping() {
        #expect(Geometry().isIdentity)
        let geometry = Geometry(angle: 90, quarterTurns: 5, crop: UnitRect(x: 0.9, y: -1, width: 0.5, height: 3))
        #expect(geometry.angle == 45 && geometry.quarterTurns == 1)
        #expect(geometry.crop == UnitRect(x: 0.5, y: 0, width: 0.5, height: 1))
        #expect(!geometry.isIdentity && geometry.withoutCrop.crop.isFull)
    }

    @Test func inscribedScale() {
        #expect(Geometry.inscribedScale(width: 300, height: 200, degrees: 0) == 1)
        let square = Geometry.inscribedScale(width: 100, height: 100, degrees: 45)
        #expect(abs(square - 1 / 2.0.squareRoot()) < 0.0001)
        let landscape = Geometry.inscribedScale(width: 300, height: 200, degrees: 10)
        #expect(landscape < 1 && landscape > 0.8)
        #expect(Geometry.inscribedScale(width: 300, height: 200, degrees: -10) == landscape)
    }

    @Test func geometryRoundTripsAndCountsTowardIdentity() throws {
        var recipe = EditRecipe()
        #expect(recipe.isIdentity)
        recipe.geometry = Geometry(angle: 2.5, crop: UnitRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8), aspectRatio: 1.5)
        #expect(!recipe.isIdentity)
        let reloaded = try EditRecipe(jsonData: recipe.jsonData())
        #expect(reloaded.geometry == recipe.geometry)
        recipe.geometry = Geometry()
        #expect(try EditRecipe(jsonData: recipe.jsonData()).geometry == nil, "an identity geometry is dropped on read")
    }
}

struct PerspectiveTests {
    private let sizes = [(300.0, 200.0), (200.0, 300.0), (400.0, 400.0)]

    @Test func perspectiveRoundTripsAndIsLeftOutWhenNone() throws {
        var recipe = EditRecipe()
        recipe.geometry = Geometry(verticalPerspective: -30, horizontalPerspective: 12.5)
        #expect(!recipe.isIdentity && recipe.geometry?.hasPerspective == true)
        #expect(try EditRecipe(jsonData: recipe.jsonData()).geometry == recipe.geometry)
        #expect(Geometry(verticalPerspective: -250).verticalPerspective == -100)
        // A geometry without perspective is written as it was before perspective existed, and read back.
        recipe.geometry = Geometry(angle: 3)
        let json = try String(decoding: recipe.jsonData(), as: UTF8.self)
        #expect(!json.contains("Perspective"))
        let old = Data(#"{"version":\#(EditRecipe.currentVersion),"layers":[],"geometry":{"angle":3,"quarterTurns":0,"isFlippedHorizontally":false,"crop":{"x":0,"y":0,"width":1,"height":1}}}"#.utf8)
        #expect(try EditRecipe(jsonData: old).geometry == Geometry(angle: 3))
    }

    @Test func negativeVerticalWidensTheTopAndNegativeHorizontalTheLeft() {
        let up = Geometry(verticalPerspective: -50).referenceFrame(width: 300, height: 200).corners
        #expect(up[1].x - up[0].x > up[2].x - up[3].x)
        let down = Geometry(verticalPerspective: 50).referenceFrame(width: 300, height: 200).corners
        #expect(down[1].x - down[0].x < down[2].x - down[3].x)
        let left = Geometry(horizontalPerspective: -50).referenceFrame(width: 300, height: 200).corners
        #expect(left[3].y - left[0].y > left[2].y - left[1].y)
    }

    @Test func theKeptRectangleIsTheLargestInsideTheCorrectedImage() {
        let geometries = [Geometry(verticalPerspective: -60), Geometry(horizontalPerspective: 35), Geometry(angle: 6, verticalPerspective: 40, horizontalPerspective: -25),
                          Geometry(angle: -20, verticalPerspective: 100, horizontalPerspective: 100)]
        for geometry in geometries {
            for (width, height) in sizes {
                let frame = geometry.referenceFrame(width: width, height: height)
                #expect(frame.scale > 0.2 && frame.scale <= 1, "never more pixels than the photo has, \(geometry) \(width)×\(height)")
                #expect(fits(frame, scale: frame.scale * 0.999), "\(geometry) \(width)×\(height)")
                #expect(!fits(frame, scale: frame.scale * 1.01), "nothing larger fits, \(geometry)")
            }
        }
        // A symmetric correction keeps a frame on its axis of symmetry.
        #expect(abs(Geometry(verticalPerspective: -60).referenceFrame(width: 300, height: 200).center.x) < 1e-6)
        #expect(abs(Geometry(horizontalPerspective: 40).referenceFrame(width: 300, height: 200).center.y) < 1e-6)
    }

    @Test func withoutPerspectiveTheLinearProgramFindsTheCenteredStraightenedFrame() {
        let frame = Geometry(angle: 12).referenceFrame(width: 300, height: 200)
        let (center, scale) = ReferenceFrame.largestRectangle(inside: frame.corners, width: 300, height: 200)
        #expect(abs(scale - Geometry.inscribedScale(width: 300, height: 200, degrees: 12)) < 1e-9)
        #expect(simd_length(center) < 1e-6)
    }

    @Test func pointsMapBackAndTheCenterStays() {
        let points = [UnitPoint2D(x: 0.2, y: 0.1), UnitPoint2D(x: 0.5, y: 0.5), UnitPoint2D(x: 0.9, y: 0.7)]
        for geometry in [Geometry(verticalPerspective: -45), Geometry(angle: -7, quarterTurns: 3, isFlippedHorizontally: true, verticalPerspective: 30, horizontalPerspective: -60)] {
            for point in points {
                let there = geometry.referencePoint(fromSource: point, width: 300, height: 200)
                let back = geometry.sourcePoint(fromReference: there, width: 300, height: 200)
                #expect(abs(back.x - point.x) < 1e-9 && abs(back.y - point.y) < 1e-9)
            }
        }
        // The kept frame's corners are inside the photo.
        let geometry = Geometry(verticalPerspective: -45, horizontalPerspective: 20)
        for corner in [UnitPoint2D(x: 0, y: 0), UnitPoint2D(x: 1, y: 0), UnitPoint2D(x: 1, y: 1), UnitPoint2D(x: 0, y: 1)] {
            let source = geometry.sourcePoint(fromReference: corner, width: 300, height: 200)
            #expect((-1e-9 ... 1 + 1e-9).contains(source.x) && (-1e-9 ... 1 + 1e-9).contains(source.y))
        }
    }

    @Test func theProxyGetsTheSameFrameReduced() {
        let geometry = Geometry(angle: 4, verticalPerspective: -50, horizontalPerspective: 15)
        let full = geometry.referenceFrame(width: 6000, height: 4000), half = geometry.referenceFrame(width: 3000, height: 2000)
        #expect(abs(full.scale - half.scale) < 1e-9 && simd_length(full.center / 2 - half.center) < 1e-6)
    }

    /// Whether the frame's rectangle, at that scale, is inside the corrected image.
    private func fits(_ frame: ReferenceFrame, scale: Double) -> Bool {
        let half = SIMD2(frame.width, frame.height) * scale / 2
        let corners = [SIMD2(-1.0, -1.0), SIMD2(1, -1), SIMD2(1, 1), SIMD2(-1, 1)].map { frame.center + $0 * half }
        let quad = frame.corners
        let orientation = cross(quad[1] - quad[0], quad[2] - quad[1])
        return corners.allSatisfy { point in
            quad.indices.allSatisfy { index in
                cross(quad[(index + 1) % 4] - quad[index], point - quad[index]) * orientation >= -1e-9
            }
        }
    }

    private func cross(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double {
        a.x * b.y - a.y * b.x
    }
}

struct VignetteTests {
    @Test func switchingOnGivesAVisibleSoftVignette() {
        let vignette = Vignette()
        #expect(vignette.isEnabled && vignette.amount < 0 && !vignette.isNeutral)
        #expect(vignette.midpoint == 0.5 && vignette.feather == 0.5 && vignette.roundness == 0 && vignette.highlights == 0)
    }

    @Test func clampsItsValues() {
        let vignette = Vignette(amount: -4, midpoint: 3, feather: -1, roundness: 2, highlights: 5)
        #expect(vignette.amount == -1 && vignette.midpoint == 1 && vignette.feather == 0)
        #expect(vignette.roundness == 1 && vignette.highlights == 1)
        var edited = Vignette()
        edited.feather = 7
        #expect(edited.clamped.feather == 1)
    }

    @Test func countsTowardIdentityOnlyWhenItShows() {
        var set = AdjustmentSet(vignette: Vignette())
        #expect(!set.isIdentity)
        set.vignette?.isEnabled = false
        #expect(set.isIdentity, "switched off, the settings stay but the photo is unchanged")
        #expect(set.vignette?.amount == Vignette().amount)
        set.vignette = Vignette(amount: 0, midpoint: 0.2, feather: 0.9)
        #expect(set.isIdentity, "the shape alone changes nothing")
        set.vignette?.amount = 0.2
        #expect(!set.isIdentity)
    }

    @Test func roundTripsAndIsClampedWhenRead() throws {
        let vignette = Vignette(isEnabled: false, amount: -0.7, midpoint: 0.13, feather: 0.53, roundness: -0.14, highlights: 0.3)
        let recipe = EditRecipe(adjustments: AdjustmentSet(exposure: 1, vignette: vignette))
        let reloaded = try EditRecipe(jsonData: recipe.jsonData())
        #expect(reloaded.global.vignette == vignette)

        let json = #"{"version":2,"layers":[{"id":"00000000-0000-0000-0000-000000000001","isEnabled":true,"adjustments":{"vignette":{"isEnabled":true,"amount":-9,"midpoint":0.5,"feather":3,"roundness":0,"highlights":0}}}]}"#
        let read = try EditRecipe(jsonData: Data(json.utf8))
        #expect(read.global.vignette == Vignette(amount: -1, feather: 1))
    }
}

struct SelectiveClarityTests {
    @Test func countsTowardIdentityOnlyWithAnAmount() {
        var set = AdjustmentSet(selectiveClarity: SelectiveClarity())
        #expect(set.selectiveClarity == nil && set.isIdentity, "without an amount it is stored as absent")
        set.selectiveClarity = SelectiveClarity(highlights: .init(clarity: 0.4))
        #expect(!set.isIdentity)
        set.setEnabled(false, for: .selectiveClarity)
        #expect(set.isIdentity && set.effective.selectiveClarity == nil, "switched off, the photo is unchanged")
        #expect(set.selectiveClarity?.highlights.clarity == 0.4, "and the amounts stay")
    }

    @Test func eachTonalRangeKeepsItsOwnAmounts() {
        var selective = SelectiveClarity()
        #expect(selective.isNeutral)
        selective[.shadows].texture = 0.5
        selective[.highlights] = .init(texture: -0.2, clarity: 0.7)
        #expect(selective.shadows == .init(texture: 0.5) && selective.midtones.isNeutral && selective[.highlights].clarity == 0.7)
        #expect(!selective.isNeutral)
    }

    @Test func roundTripsAndIsClampedWhenRead() throws {
        let selective = SelectiveClarity(shadows: .init(texture: 0.3, clarity: -0.6), midtones: .init(clarity: 0.25), highlights: .init(texture: -1))
        let recipe = EditRecipe(adjustments: AdjustmentSet(exposure: 1, selectiveClarity: selective))
        #expect(try EditRecipe(jsonData: recipe.jsonData()).global.selectiveClarity == selective)
        #expect(SelectiveClarity.Amounts(texture: 4, clarity: -3) == .init(texture: 1, clarity: -1))

        let json = #"{"version":2,"layers":[{"id":"00000000-0000-0000-0000-000000000001","isEnabled":true,"adjustments":{"selectiveClarity":{"shadows":{"texture":5,"clarity":0},"midtones":{"texture":0,"clarity":-7},"highlights":{"texture":0,"clarity":0}}}}]}"#
        let read = try EditRecipe(jsonData: Data(json.utf8))
        #expect(read.global.selectiveClarity == SelectiveClarity(shadows: .init(texture: 1), midtones: .init(clarity: -1)))
    }
}

struct MonochromeTests {
    @Test func weightsStayNormalized() {
        let neutral = Monochrome().weights
        #expect(abs(neutral.red + neutral.green + neutral.blue - 1) < 0.0001)
        #expect(abs(neutral.green - 0.7152) < 0.0001)
        let redFilter = Monochrome(red: 1, blue: -1).weights
        #expect(redFilter.red > neutral.red && redFilter.blue < 0.0001)
        #expect(abs(redFilter.red + redFilter.green + redFilter.blue - 1) < 0.0001)
        #expect(Monochrome(red: 5).red == 1)
    }

    @Test func monochromeCountsTowardIdentityAndRoundTrips() throws {
        var set = AdjustmentSet()
        set.monochrome = Monochrome()
        #expect(!set.isIdentity, "turning black and white on is an edit even with a neutral mix")
        let reloaded = try EditRecipe(jsonData: EditRecipe(adjustments: set).jsonData())
        #expect(reloaded.global.monochrome == Monochrome())
        #expect(AdjustmentSet(grain: 2).grain == 1 && AdjustmentSet(grain: -1).grain == nil)
    }

    @Test func lutCountsTowardIdentityOnlyWithATableAndSomeIntensity() {
        var set = AdjustmentSet()
        set.lut = LUT()
        #expect(set.isIdentity, "a switch on without a table changes nothing")
        set.lut?.name = "Film"
        #expect(!set.isIdentity)
        set.lut?.intensity = 0
        #expect(set.isIdentity)
        set.lut?.intensity = 0.5
        set.lut?.isEnabled = false
        #expect(set.isIdentity, "switched off, the table is kept but not applied")
        #expect(LUT(name: "Film", intensity: 3).intensity == 1 && LUT(name: "Film", intensity: -1).intensity == 0)
    }

    @Test func lutRoundTripsAndIsDroppedWithoutATable() throws {
        let lut = LUT(isEnabled: false, name: "Kodak 2383", intensity: 0.6)
        let reloaded = try EditRecipe(jsonData: EditRecipe(adjustments: AdjustmentSet(exposure: 1, lut: lut)).jsonData())
        #expect(reloaded.global.lut == lut)
        #expect(AdjustmentSet(lut: LUT()).lut == nil, "a switch left on without a table is stored as absent")
        let json = #"{"version":2,"layers":[{"id":"00000000-0000-0000-0000-000000000001","isEnabled":true,"adjustments":{"lut":{"isEnabled":true,"name":"Film","intensity":7}}}]}"#
        #expect(try EditRecipe(jsonData: Data(json.utf8)).global.lut == LUT(name: "Film"))
    }

    @Test func monochromeSwitchedOffKeepsItsMix() throws {
        var set = AdjustmentSet(monochrome: Monochrome(red: 0.5, blue: -0.25))
        set.monochrome?.isEnabled = false
        #expect(set.isIdentity, "black and white switched off leaves the photo in color")
        let reloaded = try EditRecipe(jsonData: EditRecipe(adjustments: AdjustmentSet(exposure: 1, monochrome: set.monochrome)).jsonData())
        #expect(reloaded.global.monochrome == Monochrome(isEnabled: false, red: 0.5, blue: -0.25))
    }

    @Test func monochromeWrittenBeforeItsSwitchReadsAsOn() throws {
        let json = #"{"version":2,"layers":[{"id":"00000000-0000-0000-0000-000000000001","isEnabled":true,"adjustments":{"monochrome":{"red":0.5,"green":0,"blue":0}}}]}"#
        #expect(try EditRecipe(jsonData: Data(json.utf8)).global.monochrome == Monochrome(red: 0.5))
    }
}

struct AdjustmentGroupTests {
    @Test func everyGroupIsOnUntilSwitchedOff() {
        let set = AdjustmentSet(exposure: 1)
        #expect(AdjustmentGroup.allCases.allSatisfy(set.isEnabled))
        #expect(set.effective == set)
    }

    @Test func switchingAGroupOffKeepsItsValuesAndStopsApplyingThem() {
        var set = AdjustmentSet(temperature: 0.3, exposure: 1, contrast: 0.2, saturation: -0.4)
        set.setEnabled(false, for: .light)
        #expect(!set.isEnabled(.light) && set.isEnabled(.color))
        #expect(set.exposure == 1 && set.contrast == 0.2, "the values stay in the recipe")
        let applied = set.effective
        #expect(applied.exposure == nil && applied.contrast == nil)
        #expect(applied.temperature == 0.3 && applied.saturation == -0.4, "the other groups still apply")
        set.setEnabled(true, for: .light)
        #expect(set == AdjustmentSet(temperature: 0.3, exposure: 1, contrast: 0.2, saturation: -0.4), "back on, nothing was lost")
    }

    @Test func everyAdjustmentBelongsToOneGroup() {
        // A value outside every group could never be switched off.
        var set = AdjustmentSet(temperature: 0.1, tint: 0.1, exposure: 0.1, brightness: 0.1, highlights: 0.1, shadows: 0.1, whites: 0.1,
                                blackPoint: 0.1, contrast: 0.1,
                                vibrance: 0.1, saturation: 0.1, sharpness: 0.1, denoise: Denoise(luminance: 0.1), texture: 0.1,
                                clarity: 0.1, dehaze: 0.1, grain: 0.1)
        set.curves = Curves(rgb: ToneCurve(points: [CurvePoint(x: 0, y: 0.2), CurvePoint(x: 1, y: 1)]))
        set.hsl = HSL(values: [.red: HSLValue(saturation: 0.5)])
        set.selectiveClarity = SelectiveClarity(midtones: .init(texture: 0.1))
        #expect(!set.isIdentity)
        for group in AdjustmentGroup.allCases {
            set.setEnabled(false, for: group)
        }
        #expect(set.isIdentity, "with every group off the photo is untouched")
        #expect(AdjustmentSet.all.allSatisfy { set[keyPath: $0] == 0.1 } && set.curves != nil && set.hsl != nil && set.denoise != nil
            && set.selectiveClarity != nil)
    }

    @Test func switchesRoundTripInOneOrder() throws {
        var first = AdjustmentSet(exposure: 1, saturation: 0.5)
        first.setEnabled(false, for: .color)
        first.setEnabled(false, for: .whiteBalance)
        var second = AdjustmentSet(exposure: 1, saturation: 0.5)
        second.setEnabled(false, for: .whiteBalance)
        second.setEnabled(false, for: .color)
        #expect(first == second, "the order of the clicks does not make two documents")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        #expect(try encoder.encode(first) == encoder.encode(second))
        let reloaded = try EditRecipe(jsonData: EditRecipe(adjustments: first).jsonData())
        #expect(reloaded.global == first && !reloaded.global.isEnabled(.color) && reloaded.global.saturation == 0.5)
    }

    @Test func documentsThatSwitchNothingOffDoNotMentionTheSwitches() throws {
        var set = AdjustmentSet(exposure: 1)
        set.setEnabled(false, for: .light)
        set.setEnabled(true, for: .light)
        let json = try String(decoding: EditRecipe(adjustments: set).jsonData(), as: UTF8.self)
        #expect(!json.contains("disabledGroups"))
    }

    @Test func switchesReadFromDiskAreNormalized() throws {
        let json = #"{"version":2,"layers":[{"id":"00000000-0000-0000-0000-000000000001","isEnabled":true,"adjustments":{"exposure":1,"saturation":0.5,"disabledGroups":["color","light","color"]}}]}"#
        var expected = AdjustmentSet(exposure: 1, saturation: 0.5)
        expected.setEnabled(false, for: .light)
        expected.setEnabled(false, for: .color)
        #expect(try EditRecipe(jsonData: Data(json.utf8)).global == expected)
    }
}

struct HSLTests {
    @Test func colorSpaceConversionsRoundTrip() {
        let (h, s, l) = HSL.rgbToHSL(0.8, 0.2, 0.2)
        #expect(abs(h) < 0.001 && s > 0.5 && abs(l - 0.5) < 0.001)
        let back = HSL.hslToRGB(h, s, l)
        #expect(abs(back.red - 0.8) < 0.001 && abs(back.green - 0.2) < 0.001)
        let gray = HSL.rgbToHSL(0.4, 0.4, 0.4)
        #expect(gray.1 == 0)
    }

    @Test func theStripGivesEveryRangeTheSameWidth() {
        for (index, range) in HSL.ColorRange.allCases.enumerated() {
            #expect(abs(HSL.hue(atStripPosition: Double(index) + 0.5) - range.hue) < 0.0001, "each range sits in the middle of its cell")
        }
        #expect(abs(HSL.hue(atStripPosition: 1) - 15) < 0.0001, "halfway between red and orange")
        #expect(abs(HSL.hue(atStripPosition: 3) - 90) < 0.0001, "halfway between yellow and green")
        // The strip is cut halfway between magenta (315°) and red (360°), and wraps.
        #expect(abs(HSL.hue(atStripPosition: 0) - 337.5) < 0.0001 && abs(HSL.hue(atStripPosition: 8) - 337.5) < 0.0001)
        #expect(abs(HSL.hue(atStripPosition: 0.25) - 348.75) < 0.0001)
    }

    @Test func weightsBlendBetweenNeighbors() {
        let onRed = HSL.weights(forHue: 0)
        #expect(abs((onRed[.red] ?? 0) - 1) < 0.001 && onRed[.orange] == nil)
        let between = HSL.weights(forHue: 15)
        #expect((between[.red] ?? 0) > 0.4 && (between[.orange] ?? 0) > 0.4 && between[.yellow] == nil)
        let magentaSide = HSL.weights(forHue: 340)
        #expect((magentaSide[.magenta] ?? 0) > 0 && (magentaSide[.red] ?? 0) > 0, "the wheel wraps around")
    }

    @Test func adjustsOnlyTheTargetedRange() {
        var hsl = HSL()
        hsl[.red] = HSLValue(saturation: -1)
        let red = hsl.apply(red: 0.8, green: 0.2, blue: 0.2)
        #expect(abs(red.red - red.green) < 0.01, "red loses its saturation")
        let green = hsl.apply(red: 0.2, green: 0.8, blue: 0.2)
        #expect(abs(green.green - 0.8) < 0.001, "green is untouched")
        hsl = HSL()
        hsl[.red] = HSLValue(hue: 1)
        let shifted = hsl.apply(red: 0.8, green: 0.2, blue: 0.2)
        #expect(shifted.green > 0.2 + 0.1 && abs(shifted.blue - 0.2) < 0.01, "red turns toward orange")
        hsl = HSL()
        hsl[.blue] = HSLValue(luminance: 1)
        let brighter = hsl.apply(red: 0.2, green: 0.2, blue: 0.8)
        #expect(brighter.blue + brighter.red > 1.0)
        #expect(hsl.apply(red: 0.5, green: 0.5, blue: 0.5) == (0.5, 0.5, 0.5), "gray is left alone")
    }

    @Test func hslCountsTowardIdentityAndRoundTrips() throws {
        var set = AdjustmentSet()
        set.hsl = HSL()
        set.clamp()
        #expect(set.hsl == nil && set.isIdentity)
        var hsl = HSL()
        hsl[.aqua] = HSLValue(hue: 0.3, saturation: 0.2)
        set.hsl = hsl
        #expect(!set.isIdentity)
        let reloaded = try EditRecipe(jsonData: EditRecipe(adjustments: set).jsonData())
        #expect(reloaded.global.hsl == hsl)
    }
}

struct ToneCurveTests {
    @Test func identityPassesInputsThrough() {
        let curve = ToneCurve()
        #expect(curve.isIdentity)
        #expect(abs(curve.evaluate(0.3) - 0.3) < 0.0001)
        #expect(curve.samples(count: 3) == [0, 0.5, 1])
    }

    @Test func interpolatesMonotonicallyThroughPoints() {
        var curve = ToneCurve()
        curve.insert(CurvePoint(x: 0.5, y: 0.7))
        #expect(!curve.isIdentity && curve.points.count == 3)
        #expect(abs(curve.evaluate(0.5) - 0.7) < 0.0001)
        #expect(curve.evaluate(0.25) > 0.25 && curve.evaluate(0.25) < 0.7)
        let samples = curve.samples(count: 64)
        #expect(zip(samples, samples.dropFirst()).allSatisfy { $0 <= $1 + 0.0001 }, "no overshoot between points")
    }

    @Test func editingKeepsEndPointsAndSpacing() {
        var curve = ToneCurve()
        let index = curve.insert(CurvePoint(x: 0.4, y: 0.5))
        curve.move(index, to: CurvePoint(x: 0.99, y: 0.9))
        #expect(curve.points[index].x <= 1 - ToneCurve.minimumSpacing)
        curve.move(0, to: CurvePoint(x: 0.5, y: 0.2))
        #expect(curve.points[0] == CurvePoint(x: 0, y: 0.2), "end points only move vertically")
        curve.remove(at: 0)
        #expect(curve.points.count == 3, "end points can't be removed")
        curve.remove(at: index)
        #expect(curve.points.count == 2)
        #expect(ToneCurve(points: [CurvePoint(x: 0.5, y: 0.5)]).points.count == 3, "missing end points are added")
    }

    @Test func curvesComposeAndCountTowardIdentity() throws {
        var curves = Curves()
        #expect(curves.isIdentity)
        curves.rgb.insert(CurvePoint(x: 0.5, y: 0.6))
        curves.red.insert(CurvePoint(x: 0.5, y: 0.4))
        let tables = curves.lookupTables(count: 3)
        #expect(abs(tables.green[1] - 0.6) < 0.0001)
        #expect(tables.red[1] < tables.green[1], "the red curve applies after the RGB curve")
        var set = AdjustmentSet()
        set.curves = curves
        #expect(!set.isIdentity)
        let reloaded = try EditRecipe(jsonData: EditRecipe(adjustments: set).jsonData())
        #expect(reloaded.global.curves == curves)
        set.curves = Curves()
        set.clamp()
        #expect(set.curves == nil, "identity curves are dropped")
    }
}

struct MaskTests {
    @Test func kindsRoundTripThroughJSON() throws {
        let kinds: [MaskKind] = [
            .subject(instances: [0, 2]), .background, .people, .sky, .scene(classes: ["grass", "road"]),
            .luminosity(LuminosityRange(low: 0.2, high: 0.8, softness: 0.1)),
            .color(ColorRange(hue: 200, hueRange: 25, saturationMinimum: 0.3, softness: 0.2)),
            .linearGradient(LinearGradientMask()),
            .radialGradient(RadialGradientMask(center: UnitPoint2D(x: 0.3, y: 0.4), radiusX: 0.2, radiusY: 0.1, angle: 15, softness: 0.4)),
            .brush(BrushMask(strokes: [BrushMask.Stroke(points: [UnitPoint2D(x: 0.1, y: 0.1), UnitPoint2D(x: 0.2, y: 0.2)], radius: 0.05)])),
        ]
        var mask = Mask(name: "Test", components: kinds.map { MaskComponent(kind: $0) }, feather: 0.2, density: 0.8)
        mask.components[1].operation = .subtract
        var recipe = EditRecipe()
        recipe.layers.append(AdjustmentLayer(mask: mask, adjustments: AdjustmentSet(exposure: 0.5)))
        let reloaded = try EditRecipe(jsonData: recipe.jsonData())
        #expect(reloaded.layers[1].mask == mask)
        #expect(reloaded.maskedLayers.count == 1)
        #expect(mask.displayName == "Test" && Mask(.sky).displayName == "Sky" && Mask(.scene(classes: ["grass"])).displayName == "Grass")
        #expect(MaskKind.sky.needsModel && !MaskKind.background.needsModel == false && !MaskKind.linearGradient(LinearGradientMask()).needsModel)
    }

    @Test func aComponentWrittenBeforeItsSwitchIsOn() throws {
        let written = try JSONEncoder().encode(MaskComponent(kind: .sky, isEnabled: false))
        #expect(try !JSONDecoder().decode(MaskComponent.self, from: written).isEnabled)
        var fields = try #require(JSONSerialization.jsonObject(with: written) as? [String: Any])
        fields["isEnabled"] = nil
        let older = try JSONDecoder().decode(MaskComponent.self, from: JSONSerialization.data(withJSONObject: fields))
        #expect(older.isEnabled)
    }

    @Test func emptyMaskedLayersDontCountAsEdits() {
        var recipe = EditRecipe()
        recipe.layers.append(AdjustmentLayer(mask: Mask(), adjustments: AdjustmentSet(exposure: 1)))
        #expect(recipe.isIdentity, "a layer whose mask selects nothing changes nothing")
        recipe.layers[1].mask = Mask(.linearGradient(LinearGradientMask()))
        #expect(!recipe.isIdentity)
    }

    @Test func rangeWeightsRampSoftly() {
        let tones = LuminosityRange(low: 0.4, high: 0.6, softness: 0.2)
        #expect(tones.weight(0.5) == 1 && abs(tones.weight(0.3) - 0.5) < 0.0001 && tones.weight(0.1) == 0)
        let blues = ColorRange(hue: 210, hueRange: 30, saturationMinimum: 0.2, softness: 0.5)
        #expect(blues.weight(hue: 220, saturation: 0.8) == 1)
        #expect(blues.weight(hue: 30, saturation: 0.8) == 0, "orange is far from blue")
        #expect(blues.weight(hue: 210, saturation: 0) == 0, "gray doesn't count")
        #expect(ColorRange(hue: -10).hue == 350)
    }

    @Test func retouchesRoundTripAndCountAsEdits() throws {
        var recipe = EditRecipe()
        let plain = try recipe.jsonData()
        #expect(!String(decoding: plain, as: UTF8.self).contains("retouches"), "a photo without retouches keeps the document it had")
        #expect(try EditRecipe(jsonData: plain).retouches.isEmpty)
        recipe.retouches.append(Retouch(points: [UnitPoint2D(x: 0.2, y: 0.3), UnitPoint2D(x: 0.25, y: 0.3)], radius: 0.02))
        #expect(!recipe.isIdentity)
        let reloaded = try EditRecipe(jsonData: recipe.jsonData())
        #expect(reloaded == recipe)
        #expect(reloaded.retouches[0].algorithm == Retouch.currentAlgorithm)
    }

    @Test func geometryMapsPointsBetweenTheOriginalAndTheReferenceFrame() {
        let point = UnitPoint2D(x: 0.2, y: 0.1)
        func mapped(_ geometry: Geometry) -> UnitPoint2D {
            geometry.referencePoint(fromSource: point, width: 300, height: 200)
        }
        #expect(mapped(Geometry()) == point)
        #expect(mapped(Geometry(isFlippedHorizontally: true)) == UnitPoint2D(x: 0.8, y: 0.1))
        // A quarter turn clockwise sends the top-left corner to the top right.
        #expect(mapped(Geometry(quarterTurns: 1)) == UnitPoint2D(x: 0.9, y: 0.2))
        #expect(Geometry(quarterTurns: 1).referencePoint(fromSource: UnitPoint2D(x: 0, y: 0), width: 300, height: 200) == UnitPoint2D(x: 1, y: 0))
        // Straightening turns around the center, which stays put, and trims: points move outward.
        let straightened = Geometry(angle: 10)
        #expect(straightened.referencePoint(fromSource: UnitPoint2D(x: 0.5, y: 0.5), width: 300, height: 200) == UnitPoint2D(x: 0.5, y: 0.5))
        let right = straightened.referencePoint(fromSource: UnitPoint2D(x: 0.75, y: 0.5), width: 300, height: 200)
        #expect(right.x > 0.75 && right.y > 0.5, "clockwise: what was right of the center goes down")
        for geometry in [Geometry(angle: 10), Geometry(angle: -7, quarterTurns: 3, isFlippedHorizontally: true), Geometry(quarterTurns: 2)] {
            let there = geometry.referencePoint(fromSource: point, width: 300, height: 200)
            let back = geometry.sourcePoint(fromReference: there, width: 300, height: 200)
            #expect(abs(back.x - point.x) < 1e-9 && abs(back.y - point.y) < 1e-9)
        }
    }
}

struct GeometryChangeTests {
    /// Where each change sends a point of the picture as it is seen.
    private func moved(_ point: UnitPoint2D, by change: GeometryChange) -> UnitPoint2D {
        switch change {
        case .rotateRight: UnitPoint2D(x: 1 - point.y, y: point.x)
        case .rotateLeft: UnitPoint2D(x: point.y, y: 1 - point.x)
        case .flipHorizontal: UnitPoint2D(x: 1 - point.x, y: point.y)
        case .flipVertical: UnitPoint2D(x: point.x, y: 1 - point.y)
        }
    }

    private func close(_ a: UnitPoint2D, _ b: UnitPoint2D) -> Bool {
        abs(a.x - b.x) < 1e-9 && abs(a.y - b.y) < 1e-9
    }

    private let geometries = [
        Geometry(),
        Geometry(quarterTurns: 1),
        Geometry(angle: 10),
        Geometry(angle: -7, quarterTurns: 3, isFlippedHorizontally: true, crop: UnitRect(x: 0.1, y: 0.2, width: 0.5, height: 0.3), aspectRatio: 2.5),
        Geometry(angle: 4, quarterTurns: 2, crop: UnitRect(x: 0.3, y: 0, width: 0.6, height: 0.9)),
        Geometry(isFlippedHorizontally: true, crop: UnitRect(x: 0, y: 0.5, width: 0.4, height: 0.5)),
        Geometry(verticalPerspective: -40),
        Geometry(angle: 5, quarterTurns: 1, isFlippedHorizontally: true, verticalPerspective: 25, horizontalPerspective: -60,
                 crop: UnitRect(x: 0.1, y: 0.1, width: 0.7, height: 0.5), aspectRatio: 1.4),
        Geometry(angle: -3, quarterTurns: 2, horizontalPerspective: 80),
    ]

    @Test func thePictureTurnsOrMirrorsAsSeen() {
        let points = [UnitPoint2D(x: 0.2, y: 0.1), UnitPoint2D(x: 0.5, y: 0.5), UnitPoint2D(x: 0.9, y: 0.65)]
        for geometry in geometries {
            for change in GeometryChange.allCases {
                let changed = geometry.applying(change)
                // A quarter turn swaps the sides the straightening is measured in; the picture is the same.
                for point in points {
                    let before = geometry.referencePoint(fromSource: point, width: 300, height: 200)
                    let after = changed.referencePoint(fromSource: point, width: 300, height: 200)
                    #expect(close(after, moved(before, by: change)), "\(change) of \(geometry)")
                }
            }
        }
    }

    @Test func theCropFrameFollowsThePicture() {
        for geometry in geometries {
            for change in GeometryChange.allCases {
                let crop = geometry.crop, changed = geometry.applying(change).crop
                let corners = [moved(UnitPoint2D(x: crop.x, y: crop.y), by: change), moved(UnitPoint2D(x: crop.maxX, y: crop.maxY), by: change)]
                #expect(abs(changed.x - min(corners[0].x, corners[1].x)) < 1e-9 && abs(changed.maxX - max(corners[0].x, corners[1].x)) < 1e-9)
                #expect(abs(changed.y - min(corners[0].y, corners[1].y)) < 1e-9 && abs(changed.maxY - max(corners[0].y, corners[1].y)) < 1e-9)
            }
        }
    }

    @Test func aLockedAspectRatioTurnsWithThePicture() {
        let locked = Geometry(aspectRatio: 1.5)
        #expect(locked.applying(.rotateRight).aspectRatio == 1 / 1.5)
        #expect(locked.applying(.rotateLeft).aspectRatio == 1 / 1.5)
        #expect(locked.applying(.flipHorizontal).aspectRatio == 1.5)
        #expect(locked.applying(.flipVertical).aspectRatio == 1.5)
        #expect(Geometry().applying(.rotateRight).aspectRatio == nil)
    }

    @Test func changesUndoEachOther() {
        for geometry in geometries {
            let crop = geometry.crop
            func same(_ other: Geometry) -> Bool {
                other.angle == geometry.angle && other.quarterTurns == geometry.quarterTurns
                    && other.isFlippedHorizontally == geometry.isFlippedHorizontally
                    && other.verticalPerspective == geometry.verticalPerspective
                    && other.horizontalPerspective == geometry.horizontalPerspective
                    && abs(other.crop.x - crop.x) < 1e-9 && abs(other.crop.y - crop.y) < 1e-9
                    && abs(other.crop.width - crop.width) < 1e-9 && abs(other.crop.height - crop.height) < 1e-9
            }
            #expect(same(geometry.applying(.rotateRight).applying(.rotateLeft)))
            #expect(same(geometry.applying(.flipHorizontal).applying(.flipHorizontal)))
            #expect(same(geometry.applying(.flipVertical).applying(.flipVertical)))
            #expect(same(geometry.applying(.rotateRight).applying(.rotateRight).applying(.rotateRight).applying(.rotateRight)))
        }
        // An untouched photo is untouched again, exactly: its recipe goes away.
        #expect(Geometry().applying(.rotateRight).applying(.rotateLeft).isIdentity)
        #expect(Geometry().applying(.flipVertical).applying(.flipVertical).isIdentity)
    }
}

struct DenoiseTests {
    @Test func zeroIsASettingAndAbsentIsTheDefault() throws {
        // A RAW gets some noise reduction by default: asking for none is an edit.
        let none = AdjustmentSet(denoise: Denoise(luminance: 0, color: 0))
        #expect(none.denoise == Denoise(luminance: 0, color: 0) && !none.isIdentity)
        #expect(AdjustmentSet(denoise: Denoise()).denoise == nil, "both amounts left alone is nothing to keep")
        #expect(AdjustmentSet(denoise: Denoise()).isIdentity)
        #expect(AdjustmentSet(denoise: Denoise(luminance: 4, color: -1)).denoise == Denoise(luminance: 1, color: 0))
        let recipe = EditRecipe(adjustments: AdjustmentSet(denoise: Denoise(color: 0)))
        let reloaded = try EditRecipe(jsonData: recipe.jsonData())
        #expect(reloaded.global.denoise == Denoise(color: 0))
        #expect(try String(decoding: recipe.jsonData(), as: UTF8.self).contains("\"denoise\":{\"color\":0}"))
    }

    @Test func theSourceIsDenoisedByTheGlobalLayerOnly() {
        let denoise = Denoise(luminance: 0.6)
        var recipe = EditRecipe(adjustments: AdjustmentSet(exposure: 1, denoise: denoise))
        recipe.layers.append(AdjustmentLayer(mask: Mask(.sky), adjustments: AdjustmentSet(denoise: Denoise(luminance: 1))))
        #expect(recipe.sourceDenoise == denoise)
        recipe.global.setEnabled(false, for: .denoise)
        #expect(recipe.sourceDenoise == nil && recipe.global.denoise == denoise, "switched off, the amounts are kept")
        recipe.global.setEnabled(true, for: .denoise)
        recipe.layers[0].isEnabled = false
        #expect(recipe.sourceDenoise == nil)
        #expect(EditRecipe().sourceDenoise == nil)
    }
}
