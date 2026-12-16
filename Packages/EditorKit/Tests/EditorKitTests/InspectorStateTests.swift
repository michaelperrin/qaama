import CoreGraphics
import EditModel
@testable import EditorKit
import Foundation
import ImageIO
import LibraryKit
import Observation
import Testing
import UniformTypeIdentifiers

/// Whether an observation fired. Written from `withObservationTracking`'s `onChange`, which is
/// `@Sendable` but runs synchronously on the thread that changes the property: the main actor here.
private final class Fired: @unchecked Sendable {
    var value = false
}

@MainActor
struct InspectorStateTests {
    private func makeImage() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("inspector-\(UUID().uuidString).png")
        let context = CGContext(data: nil, width: 32, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 32, height: 16))
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    /// Every property of `model.inspector` is what it would be if worked out from the model's
    /// recipe and selection now, as a new inspector does, and what the model's own reading of the
    /// recipe says (so a mistake shared by the initializer and the update would show too).
    private func expectCurrent(_ model: EditorModel, _ step: String, sourceLocation: SourceLocation = #_sourceLocation) {
        let state = model.inspector
        let fresh = InspectorState(recipe: model.recipe, selectedLayerID: model.selectedLayerID)
        let adjustments = model.adjustments
        func check(_ same: Bool, _ what: String) {
            #expect(same, "\(step): \(what)", sourceLocation: sourceLocation)
        }
        check(state.switches == fresh.switches, "switches")
        check(state.monochromeSwitch == fresh.monochromeSwitch, "black and white switch")
        check(state.vignetteSwitch == fresh.vignetteSwitch && state.vignetteDarkens == fresh.vignetteDarkens, "vignette switch")
        check(state.lutChoice == fresh.lutChoice, "LUT choice")
        check(state.colorMixerRanges == fresh.colorMixerRanges, "mixer ranges")
        check(state.maskedLayers == fresh.maskedLayers, "masked layers")
        check(state.editingTarget == fresh.editingTarget, "editing target")
        check(state.canSavePreset == fresh.canSavePreset && state.isIdentity == fresh.isIdentity, "preset and revert")
        check(state.touched == fresh.touched && state.hasAdjustments == fresh.hasAdjustments && state.hasAdjustments == model.recipe.hasAdjustments,
              "resets")
        for part in AdjustmentPart.allCases {
            check(state.touched.contains(part) == !adjustments.isUntouched(part), "reset of \(part)")
        }
        check(state.whiteBalance == fresh.whiteBalance && state.light == fresh.light && state.color == fresh.color && state.detail == fresh.detail
            && state.effects == fresh.effects, "slider values")
        check(state.curves == fresh.curves && state.colorMixer == fresh.colorMixer && state.denoise == fresh.denoise, "curves, mixer, denoise")
        check(state.selectiveClarity == fresh.selectiveClarity && state.selectiveClarity == adjustments.selectiveClarity, "selective clarity")
        check(state.monochrome == fresh.monochrome && state.vignette == fresh.vignette && state.lut == fresh.lut, "black and white, vignette, LUT")

        for group in AdjustmentGroup.allCases {
            check(state.switches.isEnabled(group) == adjustments.isEnabled(group), "switch of \(group)")
            for keyPath in group.values {
                check(state.sliderValues(of: group)?[keyPath] == adjustments[keyPath: keyPath] ?? 0, "\(keyPath)")
            }
        }
        check(state.curves == adjustments.curves && state.colorMixer == adjustments.hsl && state.denoise == adjustments.denoise, "own values")
        check(state.monochrome == adjustments.monochrome && state.vignette == adjustments.vignette && state.lut == adjustments.lut, "own effects")
        check(state.monochromeSwitch == adjustments.monochrome?.isEnabled, "own black and white switch")
        check(state.vignetteSwitch == (adjustments.vignette?.isEnabled ?? false), "own vignette switch")
        check(state.vignetteDarkens == ((adjustments.vignette ?? Vignette()).amount < 0), "own vignette highlights")
        check(state.lutChoice.name == adjustments.lut?.name && state.lutChoice.isEnabled == (adjustments.lut?.isEnabled ?? false), "own LUT")
        check(state.colorMixerRanges == adjustments.hsl.map { Set($0.values.keys) }, "own mixer ranges")
        check(state.maskedLayers.map(\.id) == model.recipe.maskedLayers.map(\.id), "layer ids")
        check(state.editingTarget.name == model.editingTargetName && state.editingTarget.isGlobal == (model.selectedLayer == nil), "own target")
        check(state.canSavePreset == !model.adjustments.isIdentity && state.isIdentity == model.recipe.isIdentity, "own preset and reset")
    }

    @Test func everyKindOfChangeKeepsTheInspectorCurrent() async throws {
        let url = try makeImage()
        defer { try? FileManager.default.removeItem(at: url) }
        var saved = EditRecipe(exposure: 0.5)
        saved.layers.append(AdjustmentLayer(mask: Mask(.radialGradient(RadialGradientMask())), adjustments: AdjustmentSet(contrast: 0.3)))
        let source = try StubSource(imageURL: url, recipeData: saved.jsonData(), count: 2)
        let model = EditorModel(assetID: "stub", source: source, renderer: nil)
        defer { model.close() }
        expectCurrent(model, "new")
        await model.open()
        #expect(model.inspector.light[\.exposure] == 0.5 && model.inspector.maskedLayers.count == 1)
        expectCurrent(model, "opened")

        for index in 1 ... 5 {
            model.adjustments.exposure = 0.1 * Double(index)
            expectCurrent(model, "exposure tick \(index)")
        }
        model.commitChange()
        model.adjustments.setEnabled(false, for: .light)
        model.commitChange()
        expectCurrent(model, "light off")
        var curves = Curves()
        _ = curves.rgb.insert(CurvePoint(x: 0.4, y: 0.6))
        model.adjustments.curves = curves
        model.adjustments.setEnabled(false, for: .curves)
        expectCurrent(model, "curves")
        var hsl = HSL()
        hsl[.red] = HSLValue(hue: 0.3)
        model.adjustments.hsl = hsl
        model.adjustments.denoise = Denoise(luminance: 0.4)
        model.adjustments.selectiveClarity = SelectiveClarity(shadows: .init(texture: 0.4), highlights: .init(clarity: -0.2))
        model.adjustments.monochrome = Monochrome(isEnabled: true, red: 0.3)
        model.adjustments.vignette = Vignette(amount: 0.3)
        model.adjustments.lut = LUT(isEnabled: true, name: "Look", intensity: 0.4)
        model.adjustments.temperature = 0.2
        model.adjustments.sharpness = 0.4
        model.adjustments.grain = 0.1
        model.adjustments.saturation = -0.2
        model.commitChange()
        expectCurrent(model, "every card")

        model.undo()
        expectCurrent(model, "undo")
        model.redo()
        expectCurrent(model, "redo")

        let layerID = model.recipe.layers[1].id
        model.selectedLayerID = layerID
        #expect(model.inspector.light[\.contrast] == 0.3 && model.inspector.editingTarget.name == "Radial Gradient")
        expectCurrent(model, "masked layer selected")
        model.adjustments.exposure = -0.7
        expectCurrent(model, "masked layer exposure")
        model.updateMask(layerID) { $0.feather = 0.8 }
        expectCurrent(model, "feather")
        model.updateMask(layerID) { $0.name = "Sky" }
        #expect(model.inspector.editingTarget.name == "Sky")
        expectCurrent(model, "renamed")
        model.updateLayer(layerID) { $0.isEnabled = false }
        model.commitChange()
        expectCurrent(model, "layer off")

        model.addMaskLayer(.linearGradient(LinearGradientMask()))
        expectCurrent(model, "mask added")
        let added = try #require(model.selectedLayerID)
        // Undone while selected: the selection names a layer that is gone, and the sliders edit the
        // global layer.
        model.undo()
        #expect(model.selectedLayerID == added && model.inspector.editingTarget.isGlobal)
        expectCurrent(model, "selected layer undone")
        model.redo()
        expectCurrent(model, "selected layer redone")
        model.duplicateLayer(layerID, inverted: true)
        expectCurrent(model, "duplicated")
        model.removeLayer(layerID)
        expectCurrent(model, "removed")
        model.startBrush()
        model.beginStroke(at: UnitPoint2D(x: 0.2, y: 0.2))
        model.extendStroke(to: UnitPoint2D(x: 0.4, y: 0.4))
        model.endStroke()
        expectCurrent(model, "brushed")
        model.selectedLayerID = nil
        expectCurrent(model, "whole photo")

        model.apply(Preset(name: "Warm", adjustments: AdjustmentSet(temperature: 0.6)))
        expectCurrent(model, "preset")
        let clipboard = AdjustmentsClipboard()
        clipboard.copy(AdjustmentSet(exposure: -1, vignette: Vignette(amount: -0.4)))
        model.pasteAdjustments(from: clipboard)
        expectCurrent(model, "pasted")
        model.apply(.rotateLeft)
        expectCurrent(model, "turned")
        model.reset(.group(.light))
        expectCurrent(model, "card reset")
        model.resetAdjustments()
        #expect(!model.inspector.hasAdjustments && model.inspector.maskedLayers.isEmpty && !model.inspector.isIdentity)
        expectCurrent(model, "adjustments reset")
        model.revertToOriginal()
        #expect(model.inspector.isIdentity && !model.inspector.canSavePreset && model.inspector.maskedLayers.isEmpty)
        expectCurrent(model, "reverted")

        // The next photo, in the same inspector, comes with its own cards.
        let other = EditorModel(assetID: "stub-1", source: source, renderer: nil)
        defer { other.close() }
        await other.open()
        expectCurrent(other, "other photo")
    }

    /// Whether `change` fires the observation of what `read` reads.
    private func fires(_ read: @escaping () -> Void, when change: () -> Void) -> Bool {
        let fired = Fired()
        withObservationTracking(read) { fired.value = true }
        change()
        return fired.value
    }

    @Test func aSliderTickInvalidatesItsOwnValuesOnly() {
        let model = EditorModel(assetID: "sample-0", source: SampleLibrarySource(count: 1), renderer: nil)
        model.adjustments.exposure = 0.2
        model.addMaskLayer(.linearGradient(LinearGradientMask()))
        model.selectedLayerID = nil
        model.commitChange()
        let state = model.inspector
        let tick = { model.adjustments.exposure = (model.adjustments.exposure ?? 0) + 0.05 }

        #expect(fires({ _ = state.light }, when: tick))
        let others: [(String, () -> Void)] = [
            ("switches", { _ = state.switches }), ("black and white switch", { _ = state.monochromeSwitch }),
            ("vignette switch", { _ = state.vignetteSwitch }), ("vignette highlights", { _ = state.vignetteDarkens }),
            ("LUT choice", { _ = state.lutChoice }), ("mixer ranges", { _ = state.colorMixerRanges }),
            ("masked layers", { _ = state.maskedLayers }), ("editing target", { _ = state.editingTarget }),
            ("preset", { _ = state.canSavePreset }), ("revert", { _ = state.isIdentity }),
            ("touched", { _ = state.touched }), ("adjustments", { _ = state.hasAdjustments }),
            ("white balance", { _ = state.whiteBalance }), ("color", { _ = state.color }), ("detail", { _ = state.detail }),
            ("effects", { _ = state.effects }), ("curves", { _ = state.curves }), ("mixer", { _ = state.colorMixer }),
            ("denoise", { _ = state.denoise }), ("selective clarity", { _ = state.selectiveClarity }),
            ("black and white", { _ = state.monochrome }), ("vignette", { _ = state.vignette }),
            ("LUT", { _ = state.lut }),
        ]
        for (name, read) in others {
            #expect(!fires(read, when: tick), "a tick on Exposure invalidates \(name)")
        }
        // A change that leaves the adjustments as they were doesn't touch their cards.
        #expect(!fires {
            _ = state.light
        } when: {
            model.recipe.layers[1].mask?.feather = 0.4
        })
        #expect(fires {
            _ = state.maskedLayers
        } when: {
            model.recipe.layers[1].mask?.feather = 0.6
        })
        // Nor does selecting a layer whose cards show the same.
        #expect(fires {
            _ = state.editingTarget
        } when: {
            model.selectedLayerID = model.recipe.layers[1].id
        })
        #expect(!fires {
            _ = state.vignette
        } when: {
            model.selectedLayerID = nil
        })
        // A slider of the mixer moves its values, not the ranges its card shows, once moved.
        model.adjustments.hsl = HSL(values: [.red: HSLValue(hue: 0.1)])
        #expect(fires {
            _ = state.colorMixer
        } when: {
            model.adjustments.hsl = HSL(values: [.red: HSLValue(hue: 0.2)])
        })
        #expect(!fires {
            _ = state.colorMixerRanges
        } when: {
            model.adjustments.hsl = HSL(values: [.red: HSLValue(hue: 0.3)])
        })
        #expect(fires {
            _ = state.colorMixerRanges
        } when: {
            model.adjustments.hsl = HSL(values: [.red: HSLValue(hue: 0.3), .blue: HSLValue(hue: 0.1)])
        })
        // The vignette's amount reaches its card only where it crosses zero.
        model.adjustments.vignette = Vignette(amount: -0.2)
        #expect(!fires {
            _ = state.vignetteDarkens
        } when: {
            model.adjustments.vignette = Vignette(amount: -0.4)
        })
        #expect(fires {
            _ = state.vignetteDarkens
        } when: {
            model.adjustments.vignette = Vignette(amount: 0.4)
        })
        // The first adjustment makes the recipe one to reset and to save as a preset.
        let blank = EditorModel(assetID: "sample-0", source: SampleLibrarySource(count: 1), renderer: nil)
        #expect(fires {
            _ = blank.inspector.isIdentity
        } when: {
            blank.adjustments.exposure = 0.1
        })
        #expect(!fires {
            _ = blank.inspector.isIdentity
        } when: {
            blank.adjustments.exposure = 0.2
        })
    }
}
