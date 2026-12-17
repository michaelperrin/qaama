import BenchKit
import EditModel
import EditorKit
import Foundation
import LibraryKit
import RenderEngine
import SwiftUI

/// The adjustments inspector taken apart: the Exposure slider in a Form whose body, like the
/// inspector's, reads the adjustments (so every piece in it is built again at each position), plus
/// one real piece of the inspector at a time. The difference with the slider alone is what that
/// piece costs per position when the whole Form is evaluated again. The probe can't count `body`
/// evaluations without touching the app's views; this says where the time goes instead.
enum InspectorPieces {
    static let ticks = 20

    enum Piece: String, CaseIterable {
        case none, histogram, masks, curves, colorMixer = "color-mixer", lut, sliders
    }

    static func results(source _: ScaleLibrarySource, luts: LUTLibrary, open: () async throws -> EditorModel) async throws -> [BenchResult] {
        var results: [BenchResult] = []
        let store = LUTStore(library: luts)
        for piece in Piece.allCases {
            let model = try await open()
            let window = BenchWindow(size: NSSize(width: EditorInspector.width, height: 900)) { PieceForm(model: model, piece: piece, luts: store) }
            await TurnMonitor.shared.settle(quiet: .milliseconds(200))
            var own: [Double] = []
            for index in 0 ..< ticks {
                let turns = await TurnMonitor.shared.measure(quiet: .milliseconds(150)) {
                    let value = 0.025 * Double(index + 1)
                    model.adjustments.exposure = value
                }
                own.append(turns.durations.first ?? 0)
            }
            results.append(BenchResult(name: "editor/piece-\(piece.rawValue).tick", samples: own, budget: 16,
                                       detail: "Exposure moved \(ticks) times; Form rebuilt at each position with the slider and \(piece == .none ? "nothing else" : "the real \(piece.rawValue) piece")"))
            window.close()
            model.close()
        }
        return results
    }
}

private struct PieceForm: View {
    @Bindable var model: EditorModel
    let piece: InspectorPieces.Piece
    let luts: LUTStore

    var body: some View {
        // As `AdjustmentsInspector.body` does (switches, monochrome, vignette): every position
        // evaluates this body again.
        let _ = model.adjustments
        Form {
            Section {
                slider("Exposure", \.exposure)
            }
            switch piece {
            case .none:
                EmptyView()
            case .histogram:
                Section {
                    HistogramView(histogram: model.histogram, clippingHighlight: $model.clippingHighlight)
                        .listRowInsets(EdgeInsets())
                }
            case .masks:
                MasksSection(model: model)
            case .curves:
                Section {
                    CurveEditor(curves: Binding(get: { model.adjustments.curves ?? Curves() }, set: { model.adjustments.curves = $0.isIdentity ? nil : $0 }),
                                onEditingEnded: model.commitChange)
                }
            case .colorMixer:
                Section {
                    ColorMixerControls(model: model, ranges: model.adjustments.hsl.map { Set($0.values.keys) })
                }
            case .lut:
                LUTSection(model: model, luts: luts)
            case .sliders:
                // The other sliders of the inspector's groups, bound the same way.
                Section {
                    SliderStack {
                        slider("Temperature", \.temperature)
                        slider("Tint", \.tint)
                        slider("Brightness", \.brightness)
                        slider("Highlights", \.highlights)
                        slider("Shadows", \.shadows)
                        slider("Whites", \.whites)
                        slider("Black Point", \.blackPoint)
                        slider("Contrast", \.contrast)
                    }
                }
                Section {
                    SliderStack {
                        slider("Vibrance", \.vibrance)
                        slider("Saturation", \.saturation)
                        slider("Sharpness", \.sharpness)
                    }
                }
                Section {
                    SliderStack {
                        slider("Texture", \.texture)
                        slider("Clarity", \.clarity)
                        slider("Dehaze", \.dehaze)
                        slider("Grain", \.grain)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func slider(_ title: LocalizedStringKey, _ keyPath: WritableKeyPath<AdjustmentSet, Double?>) -> some View {
        AdjustmentSlider(title: title, value: Binding(get: { model.adjustments[keyPath: keyPath] ?? 0 },
                                                      set: { model.adjustments[keyPath: keyPath] = $0 == 0 ? nil : $0 }),
                         range: AdjustmentSet.range(of: keyPath), onEditingEnded: model.commitChange)
    }
}
