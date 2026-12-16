import AppKit
import BenchKit
import EditModel
import EditorKit
import Foundation
import LibraryKit
import RenderEngine
import SwiftUI

/// Checks that the adjustments inspector never shows a stale value: after each change made to the
/// model (a drag, a switch, undo, another layer, another photo), the inspector that lived through
/// it must draw exactly what a new inspector on the same model draws. The inspector skips the
/// parts whose inputs didn't change (`CardReader`); a part that reads something it isn't given
/// would stay behind, and this is where it would show. Pixels, compared whole: the window is
/// tall enough for the whole Form.
///
/// With `QAAMA_BENCH_SNAPSHOTS` set to a folder, each state is also written there as a PNG, to
/// compare two versions of the inspector by eye or byte for byte.
enum InspectorDisplayCheck {
    static let size = NSSize(width: EditorInspector.width, height: 3400)

    static var scenario: Scenario {
        Scenario("editor-display") {
            let folder = FileManager.default.temporaryDirectory.appending(path: "qaama-view-bench-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: folder) }
            let luts = LUTLibrary(directory: folder.appending(path: "LUTs"))
            let presets = PresetStore(directory: folder.appending(path: "Presets"))
            let store = LUTStore(library: luts)
            let source = ScaleLibrarySource(count: 3, months: 1, imageWidth: 1200, imageHeight: 800)
            let snapshots = ProcessInfo.processInfo.environment["QAAMA_BENCH_SNAPSHOTS"].map { URL(filePath: $0) }
            if let snapshots {
                try FileManager.default.createDirectory(at: snapshots, withIntermediateDirectories: true)
            }

            let first = try await open(ScaleLibrarySource.id(0), source: source, luts: luts)
            let second = try await open(ScaleLibrarySource.id(1), source: source, luts: luts)
            defer {
                first.close()
                second.close()
            }
            let shown = Shown(model: first)
            let live = TallWindow(size: size) { ShownInspector(shown: shown, presets: presets, luts: store) }
            defer { live.close() }
            await TurnMonitor.shared.settle(quiet: .milliseconds(300))

            var checked: [String] = []
            @MainActor func check(_ state: String, _ change: () -> Void) async throws {
                change()
                await TurnMonitor.shared.settle(quiet: .milliseconds(300))
                let model = shown.model
                let fresh = TallWindow(size: size) { AdjustmentsInspector(model: model, presets: presets, luts: store) }
                defer { fresh.close() }
                await TurnMonitor.shared.settle(quiet: .milliseconds(300))
                // A switch turned off by the model keeps its knob on the right in a capture (its
                // animation doesn't run here, in the old inspector as in the new one): switches are
                // compared by state, and left out of the pixels.
                let switches = (switches(in: live), switches(in: fresh))
                guard switches.0.map(\.state) == switches.1.map(\.state) else {
                    throw DisplayError.stale(state, "the switches: \(switches.0.map(\.state.rawValue)) instead of \(switches.1.map(\.state.rawValue))")
                }
                (switches.0 + switches.1).forEach { $0.isHidden = true }
                defer { switches.0.forEach { $0.isHidden = false } }
                let lived = try image(of: live), expected = try image(of: fresh)
                if let snapshots {
                    try png(lived).write(to: snapshots.appending(path: "\(checked.count)-\(state).png"))
                }
                guard pixels(lived) == pixels(expected) else {
                    let directory = FileManager.default.temporaryDirectory.appending(path: "qaama-display-\(UUID().uuidString)")
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    try png(lived).write(to: directory.appending(path: "lived.png"))
                    try png(expected).write(to: directory.appending(path: "fresh.png"))
                    throw DisplayError.stale(state, "both images in \(directory.path(percentEncoded: false))")
                }
                checked.append(state)
            }

            try await check("opened") {}
            try await check("exposure-dragged") {
                for index in 1 ... 12 {
                    first.adjustments.exposure = 0.05 * Double(index)
                }
                first.commitChange()
            }
            try await check("light-off") {
                first.adjustments.setEnabled(false, for: .light)
                first.commitChange()
            }
            try await check("curves") {
                var curves = Curves()
                _ = curves.rgb.insert(CurvePoint(x: 0.4, y: 0.6))
                first.adjustments.curves = curves
                first.commitChange()
            }
            try await check("color-mixer") {
                var hsl = HSL()
                hsl[.red] = HSLValue(hue: 0.3, saturation: -0.2, luminance: 0.1)
                first.adjustments.hsl = hsl
                first.commitChange()
            }
            try await check("denoise") {
                first.adjustments.denoise = Denoise(luminance: 0.4)
                first.commitChange()
            }
            try await check("selective-clarity") {
                first.adjustments.selectiveClarity = SelectiveClarity(midtones: .init(texture: 0.4, clarity: -0.2))
                first.commitChange()
            }
            try await check("selective-clarity-off") {
                first.adjustments.setEnabled(false, for: .selectiveClarity)
                first.commitChange()
            }
            try await check("black-and-white") {
                first.adjustments.monochrome = Monochrome(isEnabled: true, red: 0.3)
                first.commitChange()
            }
            try await check("vignette") {
                first.adjustments.vignette = Vignette(amount: 0.3)
                first.commitChange()
            }
            try await check("lut") {
                first.adjustments.lut = LUT(isEnabled: true, intensity: 0.4)
                first.commitChange()
            }
            try await check("undo") {
                first.undo()
                first.undo()
            }
            try await check("redo") { first.redo() }
            try await check("mask-layer") { first.addMaskLayer(.linearGradient(LinearGradientMask())) }
            try await check("mask-layer-exposure") {
                first.adjustments.exposure = -0.7
                first.commitChange()
            }
            try await check("mask-feather") {
                if let id = first.selectedLayerID {
                    first.updateMask(id) { $0.feather = 0.8 }
                    first.commitChange()
                }
            }
            try await check("mask-component") {
                if let id = first.selectedLayerID {
                    first.addComponent(.luminosity(LuminosityRange(low: 0.5, high: 1, softness: 0.2)), operation: .subtract, toLayer: id)
                }
            }
            try await check("second-mask") { first.addMaskLayer(.radialGradient(RadialGradientMask())) }
            try await check("mask-off") {
                if let id = first.selectedLayerID {
                    first.updateLayer(id) { $0.isEnabled = false }
                    first.commitChange()
                }
            }
            try await check("whole-photo") { first.selectedLayerID = nil }
            try await check("other-photo") { shown.model = second }
            try await check("back-to-first") { shown.model = first }
            try await check("card-reset") { first.reset(.vignette) }
            try await check("adjustments-reset") { first.resetAdjustments() }
            try await check("revert") {
                first.adjustments.exposure = 0.5
                first.commitChange()
                first.revertToOriginal()
            }
            print("editor-display: \(checked.count) states, each drawn as a new inspector draws it")
            return []
        }
    }

    private static func open(_ id: LibraryAsset.ID, source: ScaleLibrarySource, luts: LUTLibrary) async throws -> EditorModel {
        let model = EditorModel(assetID: id, source: source, renderer: CanvasRenderer(), luts: luts)
        await model.open()
        guard model.isOpen else { throw BenchError.notOpened(model.errorMessage ?? "") }
        return model
    }

    /// The window's pixels, as the screen would show them.
    private static func image(of window: TallWindow) throws -> NSBitmapImageRep {
        guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            throw BenchError.notReached("the inspector's view")
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }

    private static func switches(in window: NSWindow) -> [NSSwitch] {
        func all(in view: NSView) -> [NSSwitch] {
            ((view as? NSSwitch).map { [$0] } ?? []) + view.subviews.flatMap { all(in: $0) }
        }
        return window.contentView.map { all(in: $0) } ?? []
    }

    private static func pixels(_ rep: NSBitmapImageRep) -> Data {
        rep.bitmapData.map { Data(bytes: $0, count: rep.bytesPerRow * rep.pixelsHigh) } ?? Data()
    }

    private static func png(_ rep: NSBitmapImageRep) throws -> Data {
        guard let data = rep.representation(using: .png, properties: [:]) else { throw BenchError.notReached("a PNG of the inspector") }
        return data
    }

    enum DisplayError: LocalizedError {
        case stale(String, String)

        var errorDescription: String? {
            switch self {
            case let .stale(state, what): "after \(state), the inspector doesn't draw what a new one draws; \(what)"
            }
        }
    }
}

/// The photo the inspector shows, which the check changes as going to the next photo does.
@Observable
private final class Shown {
    var model: EditorModel

    init(model: EditorModel) {
        self.model = model
    }
}

/// The inspector on whichever model is shown, kept alive across the change as the editor keeps it.
private struct ShownInspector: View {
    let shown: Shown
    let presets: PresetStore
    let luts: LUTStore

    var body: some View {
        AdjustmentsInspector(model: shown.model, presets: presets, luts: luts)
    }
}

/// A window as tall as asked: a window is otherwise held to the screen's height, and the Form
/// would scroll out of the picture. On the screen but nearly transparent, letting clicks through
/// and never activated, as `BenchWindow.putOnScreenInvisibly()` does: off screen, a switch that is
/// turned off keeps drawing its knob on the right (its animation never runs), in the old
/// inspector as in the new one.
private final class TallWindow: UnconstrainedWindow {
    init(size: NSSize, @ViewBuilder content: () -> some View) {
        let origin = NSScreen.main.map { NSPoint(x: $0.visibleFrame.minX, y: $0.visibleFrame.maxY - size.height) } ?? BenchWindow.offScreen
        super.init(contentRect: NSRect(origin: origin, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        alphaValue = BenchWindow.invisibleAlpha
        ignoresMouseEvents = true
        contentViewController = NSHostingController(rootView: content().frame(maxWidth: .infinity, maxHeight: .infinity))
        setContentSize(size)
        setFrameOrigin(origin)
        orderFrontRegardless()
    }

    override func close() {
        orderOut(nil)
        contentViewController = nil
        super.close()
    }
}
