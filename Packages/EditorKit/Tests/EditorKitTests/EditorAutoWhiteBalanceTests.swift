import CoreGraphics
import CoreImage
import EditModel
@testable import EditorKit
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@MainActor
struct EditorAutoWhiteBalanceTests {
    /// A 160 × 120 photo seen in the shade: a bluish gray on the left half, the same gray 1.8 times
    /// as light (in linear light) on the right, or `fill` everywhere when given.
    private func makeImage(fill: (r: UInt8, g: UInt8, b: UInt8)? = nil) throws -> URL {
        let width = 160, height = 120
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for row in 0 ..< height {
            for column in 0 ..< width {
                let i = (row * width + column) * 4
                let color = fill ?? (column < width / 2 ? (140, 160, 185) : (183, 208, 240))
                bytes[i] = color.r; bytes[i + 1] = color.g; bytes[i + 2] = color.b
            }
        }
        let provider = try #require(CGDataProvider(data: Data(bytes) as CFData))
        let image = try #require(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                         space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                         provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("auto-wb-\(UUID().uuidString).png")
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

    /// The widest gap between the channels of the edit's render, in the middle of the gray half.
    private func castOfTheGray(in model: EditorModel) async throws -> Int {
        let jpeg = try await model.renderJPEG()
        let source = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try #require(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(image, in: CGRect(x: -40, y: -CGFloat(image.height - 1 - 60), width: CGFloat(image.width), height: CGFloat(image.height)))
        return Int(pixel[0 ... 2].max()!) - Int(pixel[0 ... 2].min()!)
    }

    @Test func autoBalancesThePhotoAsOneNamedUndoableChange() async throws {
        let url = try makeImage()
        defer { try? FileManager.default.removeItem(at: url) }
        let model = await openModel(at: url)
        let undoManager = UndoManager()
        model.undoManager = undoManager
        #expect(try await castOfTheGray(in: model) > 40)

        await model.autoWhiteBalance()

        let balance = model.recipe.global
        #expect(try #require(balance.temperature) > 0.1, "a bluish photo is warmed up")
        #expect(try await castOfTheGray(in: model) <= 4)
        #expect(model.undoStack == [.identity] && model.errorMessage == nil)
        #expect(undoManager.undoActionName == "Auto White Balance")
        model.undo()
        #expect(model.recipe == .identity)
        model.redo()
        #expect(model.recipe.global == balance)
        model.close()
    }

    @Test func autoSwitchesTheWhiteBalanceBackOnAndLeavesThePicker() async throws {
        let url = try makeImage()
        defer { try? FileManager.default.removeItem(at: url) }
        let model = await openModel(at: url)
        model.adjustments.setEnabled(false, for: .whiteBalance)
        model.commitChange()
        model.beginPickingNeutralGray()

        await model.autoWhiteBalance()

        #expect(!model.isPickingNeutralGray)
        #expect(model.recipe.global.isEnabled(.whiteBalance))
        #expect(try await castOfTheGray(in: model) <= 4)
        model.close()
    }

    @Test func aPhotoTooDarkIsRefused() async throws {
        let url = try makeImage(fill: (3, 2, 4))
        defer { try? FileManager.default.removeItem(at: url) }
        let model = await openModel(at: url)
        await model.autoWhiteBalance()
        #expect(model.recipe == .identity && model.undoStack.isEmpty)
        #expect(model.errorMessage != nil)
        model.close()
    }

    @Test func onAMaskedLayerAutoBalancesWhatThatLayerReceives() async throws {
        let url = try makeImage()
        defer { try? FileManager.default.removeItem(at: url) }
        let model = await openModel(at: url)
        // The whole photo made far too warm, then a layer over all of it.
        model.recipe.global.temperature = 1
        model.addMaskLayer(.linearGradient(LinearGradientMask(start: UnitPoint2D(x: 0.5, y: 2), end: UnitPoint2D(x: 0.5, y: 3))))
        let layerID = try #require(model.selectedLayerID)

        await model.autoWhiteBalance()

        #expect(model.recipe.global.temperature == 1, "the whole photo's balance is left alone")
        let layer = try #require(model.recipe.layers.first { $0.id == layerID })
        // Read after the global layer, the photo is orange: the layer cools it back.
        #expect(try #require(layer.adjustments.temperature) < -0.1)
        model.close()
    }
}
