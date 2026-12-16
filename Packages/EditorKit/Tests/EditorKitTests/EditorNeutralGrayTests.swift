import CoreGraphics
import CoreImage
import EditModel
@testable import EditorKit
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@MainActor
struct EditorNeutralGrayTests {
    /// A 160 × 120 photo: a gray seen in the shade, bluish, on the left half, near black on the right.
    private func makeImage() throws -> URL {
        let width = 160, height = 120
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for row in 0 ..< height {
            for column in 0 ..< width {
                let i = (row * width + column) * 4
                if column < width / 2 {
                    bytes[i] = 140; bytes[i + 1] = 160; bytes[i + 2] = 185
                } else {
                    bytes[i] = 3; bytes[i + 1] = 2; bytes[i + 2] = 4
                }
            }
        }
        let provider = try #require(CGDataProvider(data: Data(bytes) as CFData))
        let image = try #require(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                         space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                         provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("neutral-\(UUID().uuidString).png")
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    private func openModel(at url: URL) async -> EditorModel {
        let model = EditorModel(assetID: "stub", source: StubSource(imageURL: url), renderer: nil)
        await model.open()
        return model
    }

    /// The middle of the bluish gray, and of the near black, in the displayed image.
    private let gray = UnitPoint2D(x: 0.25, y: 0.5)
    private let dark = UnitPoint2D(x: 0.75, y: 0.5)

    /// The color of the JPEG's pixel at (`x`, `y`) from the top-left.
    private func color(in jpeg: Data, x: Int, y: Int) throws -> (r: Int, g: Int, b: Int) {
        let source = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try #require(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(image, in: CGRect(x: -CGFloat(x), y: -CGFloat(image.height - 1 - y), width: CGFloat(image.width), height: CGFloat(image.height)))
        return (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
    }

    /// The widest gap between the channels of the edit's render, in the middle of the gray half.
    private func castOfTheGray(in model: EditorModel) async throws -> Int {
        let rendered = try await color(in: model.renderJPEG(), x: 40, y: 60)
        return max(rendered.r, rendered.g, rendered.b) - min(rendered.r, rendered.g, rendered.b)
    }

    @Test func aPickTurnsTheSpotGrayAsOneUndoableChangeAndLeavesThePicker() async throws {
        let url = try makeImage()
        defer { try? FileManager.default.removeItem(at: url) }
        let model = await openModel(at: url)
        #expect(try await castOfTheGray(in: model) > 40)

        model.beginPickingNeutralGray()
        #expect(model.isPickingNeutralGray)
        await model.pickNeutralGray(at: gray)

        #expect(!model.isPickingNeutralGray, "one pick, as a color picker gives one color")
        let balance = model.recipe.global
        // A bluish gray is warmed up.
        #expect(try #require(balance.temperature) > 0.1)
        #expect(try await castOfTheGray(in: model) <= 3)
        #expect(model.undoStack == [.identity] && model.errorMessage == nil)

        model.undo()
        #expect(model.recipe == .identity)
        model.redo()
        #expect(model.recipe.global == balance)
        model.close()
    }

    @Test func theUndoIsNamedInTheEditMenu() async throws {
        let url = try makeImage()
        defer { try? FileManager.default.removeItem(at: url) }
        let model = await openModel(at: url)
        let undoManager = UndoManager()
        model.undoManager = undoManager
        model.beginPickingNeutralGray()
        await model.pickNeutralGray(at: gray)
        #expect(undoManager.undoActionName == "Pick Neutral Gray")
        model.close()
    }

    @Test func aSpotTooDarkIsRefusedAndThePickerStaysOn() async throws {
        let url = try makeImage()
        defer { try? FileManager.default.removeItem(at: url) }
        let model = await openModel(at: url)
        model.beginPickingNeutralGray()
        await model.pickNeutralGray(at: dark)
        #expect(model.recipe == .identity && model.undoStack.isEmpty)
        #expect(model.errorMessage != nil)
        #expect(model.isPickingNeutralGray, "for another spot")
        model.close()
    }

    @Test func nothingIsPickedOutsideThePhotoOrWithoutThePicker() async throws {
        let url = try makeImage()
        defer { try? FileManager.default.removeItem(at: url) }
        let model = await openModel(at: url)
        await model.pickNeutralGray(at: gray)
        #expect(model.recipe == .identity, "the picker is off")

        model.beginPickingNeutralGray()
        await model.pickNeutralGray(at: UnitPoint2D(x: 1.2, y: 0.5))
        #expect(model.recipe == .identity && model.errorMessage == nil && model.isPickingNeutralGray)
        model.close()
    }

    @Test func masksGetAThumbnailOnceTheySettle() async throws {
        let url = try makeImage()
        defer { try? FileManager.default.removeItem(at: url) }
        let model = await openModel(at: url)
        model.addMaskLayer(.linearGradient(LinearGradientMask()))
        let layerID = try #require(model.selectedLayerID)
        await eventually { model.maskThumbnails[layerID] != nil }
        let first = try #require(model.maskThumbnails[layerID])

        // A slider of the adjustments leaves the thumbnails as they are; the mask moved makes another.
        model.adjustments.exposure = 0.5
        model.commitChange()
        try await Task.sleep(for: .milliseconds(200))
        #expect(model.maskThumbnails[layerID] === first)
        model.updateMask(layerID) { $0.isInverted = true }
        model.commitChange()
        await eventually { model.maskThumbnails[layerID] !== first }
        #expect(model.maskThumbnails[layerID] != nil && model.maskThumbnails[layerID] !== first)

        model.removeLayer(layerID)
        #expect(model.maskThumbnails.isEmpty)
        model.close()
    }

    @Test func aPickOnAMaskedLayerBalancesWhatThatLayerReceives() async throws {
        let url = try makeImage()
        defer { try? FileManager.default.removeItem(at: url) }
        let model = await openModel(at: url)
        // The whole photo made far too warm, then a layer over all of it.
        model.recipe.global.temperature = 1
        model.addMaskLayer(.linearGradient(LinearGradientMask(start: UnitPoint2D(x: 0.5, y: 2), end: UnitPoint2D(x: 0.5, y: 3))))
        let layerID = try #require(model.selectedLayerID)
        #expect(try await castOfTheGray(in: model) > 20)

        model.beginPickingNeutralGray()
        await model.pickNeutralGray(at: gray)

        #expect(model.recipe.global.temperature == 1 && model.recipe.global.tint == nil, "the whole photo's balance is left alone")
        let layer = try #require(model.recipe.layers.first { $0.id == layerID })
        // Read after the global layer, the gray is orange: the layer cools it back.
        #expect(try #require(layer.adjustments.temperature) < -0.1)
        #expect(model.selectedLayerID == layerID)
    }

    @Test func aPickSwitchesTheWhiteBalanceBackOn() async throws {
        let url = try makeImage()
        defer { try? FileManager.default.removeItem(at: url) }
        let model = await openModel(at: url)
        model.adjustments.setEnabled(false, for: .whiteBalance)
        model.commitChange()
        model.beginPickingNeutralGray()
        await model.pickNeutralGray(at: gray)
        #expect(model.recipe.global.isEnabled(.whiteBalance))
        #expect(try await castOfTheGray(in: model) <= 3)
        model.close()
    }

    @Test func thePickerAndTheOtherToolsOfTheCanvasEndEachOther() async throws {
        let url = try makeImage()
        defer { try? FileManager.default.removeItem(at: url) }
        let model = await openModel(at: url)

        model.beginCropping()
        model.beginPickingNeutralGray()
        #expect(model.isPickingNeutralGray && !model.isCropping)
        model.beginCropping()
        #expect(!model.isPickingNeutralGray && model.isCropping)

        model.beginRetouching()
        model.beginPickingNeutralGray()
        #expect(model.isPickingNeutralGray && !model.isRetouching)
        model.beginRetouching()
        #expect(!model.isPickingNeutralGray && model.isRetouching)
        model.endRetouching()

        // Painting a mask shows it in red over the photo: no color to pick from.
        model.beginPickingNeutralGray()
        model.startBrush()
        #expect(!model.isPickingNeutralGray && model.showsMaskOverlay)
        model.beginPickingNeutralGray()
        #expect(model.isPickingNeutralGray && !model.showsMaskOverlay && model.brushTool == nil)
        model.close()
    }

    @Test func aPickAnsweredAfterThePickerWasLeftIsDropped() async throws {
        let url = try makeImage()
        defer { try? FileManager.default.removeItem(at: url) }
        let model = await openModel(at: url)
        model.beginPickingNeutralGray()
        async let pick: Void = model.pickNeutralGray(at: gray)
        model.endPickingNeutralGray()
        await pick
        #expect(model.recipe == .identity)
        model.close()
    }
}
