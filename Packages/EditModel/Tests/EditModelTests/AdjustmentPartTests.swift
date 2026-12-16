@testable import EditModel
import Foundation
import Testing

struct AdjustmentPartTests {
    @Test func anEmptySetHasEveryPartUntouched() {
        let set = AdjustmentSet()
        #expect(AdjustmentPart.allCases.count == AdjustmentGroup.allCases.count + 3)
        #expect(AdjustmentPart.allCases.allSatisfy(set.isUntouched))
    }

    @Test func aGroupSwitchedOffIsTouchedEvenWithoutValues() {
        var set = AdjustmentSet()
        set.setEnabled(false, for: .light)
        #expect(!set.isUntouched(.group(.light)))
        set.reset(.group(.light))
        #expect(set == AdjustmentSet())
    }

    @Test func resettingAPartLeavesTheOthersAsTheyWere() {
        var set = AdjustmentSet(temperature: 0.3, exposure: 1, contrast: 0.2, vignette: Vignette(amount: -0.5), monochrome: Monochrome(),
                                lut: LUT(name: "Film"))
        set.curves = Curves(rgb: ToneCurve(points: [CurvePoint(x: 0, y: 0.1), CurvePoint(x: 1, y: 1)]))
        set.setEnabled(false, for: .whiteBalance)

        set.reset(.group(.light))
        #expect(set.isUntouched(.group(.light)) && set.exposure == nil && set.contrast == nil)
        #expect(set.temperature == 0.3 && !set.isEnabled(.whiteBalance) && set.curves != nil)

        set.reset(.group(.whiteBalance))
        #expect(set.temperature == nil && set.isEnabled(.whiteBalance))
        set.reset(.group(.curves))
        #expect(set.curves == nil)
        for part in [AdjustmentPart.monochrome, .lut, .vignette] {
            #expect(!set.isUntouched(part))
            set.reset(part)
            #expect(set.isUntouched(part))
        }
        #expect(set == AdjustmentSet())
    }

    @Test func removingAdjustmentsKeepsTheCropAndTheRetouches() {
        var recipe = EditRecipe(exposure: 1)
        recipe.layers.append(AdjustmentLayer(mask: Mask(.sky)))
        recipe.geometry = Geometry(angle: 0.1)
        recipe.retouches = [Retouch(points: [UnitPoint2D(x: 0.5, y: 0.5)], radius: 0.02)]
        #expect(recipe.hasAdjustments)

        let reset = recipe.withoutAdjustments
        #expect(!reset.hasAdjustments)
        #expect(reset.layers.count == 1 && reset.layers[0].id == recipe.layers[0].id)
        #expect(reset.geometry == recipe.geometry && reset.retouches == recipe.retouches)
        #expect(!EditRecipe.identity.hasAdjustments)
    }
}
