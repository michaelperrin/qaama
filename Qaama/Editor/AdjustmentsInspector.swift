import EditModel
import EditorKit
import LibraryKit
import RenderEngine
import SwiftUI

/// The Adjustments tab: histogram, presets, masks, then the sliders of the layer being edited,
/// grouped as the engine applies them: light, then color.
///
/// Each card reads its own part of the model through a `CardReader`, so that a slider position
/// builds again only the card and the slider it changed, and a histogram landing only the
/// histogram: this body reads nothing that changes while a slider moves.
struct AdjustmentsInspector: View {
    let model: EditorModel
    let presets: PresetStore
    let luts: LUTStore

    var body: some View {
        Form {
            HistogramSection(model: model)
            CardReader { PresetsCard(model: model, presets: presets) }
            CardReader { MasksSection(model: model) }
            CardReader { EditingTargetCard(model: model) }
            CardReader {
                SliderGroupCard("White Balance", .whiteBalance, model: model, sliders: [
                    .init("Temperature", \.temperature, gradient: SliderGradients.temperature),
                    .init("Tint", \.tint, gradient: SliderGradients.tint),
                ])
            }
            CardReader {
                SliderGroupCard("Light", .light, model: model, sliders: [
                    .init("Exposure", \.exposure, unit: "EV"),
                    .init("Highlights", \.highlights),
                    .init("Shadows", \.shadows),
                    .init("Black Point", \.blackPoint),
                    .init("Contrast", \.contrast),
                ])
            }
            CardReader { CurvesCard(model: model) }
            CardReader {
                SliderGroupCard("Color", .color, model: model, sliders: [
                    .init("Vibrance", \.vibrance, gradient: SliderGradients.vibrance),
                    .init("Saturation", \.saturation, gradient: SliderGradients.saturation),
                ])
            }
            CardReader { ColorMixerCard(model: model) }
            CardReader { SliderGroupCard("Detail", .detail, model: model, sliders: [.init("Sharpness", \.sharpness)]) }
            // The noise is taken out of the whole original as it is decoded: there is none to set
            // on a masked layer.
            if model.selectedLayerID == nil {
                CardReader { DenoiseCard(model: model) }
            }
            CardReader { MonochromeCard(model: model) }
            CardReader { LUTSection(model: model, luts: luts) }
            CardReader {
                SliderGroupCard("Effects", .effects, model: model, sliders: [
                    .init("Texture", \.texture),
                    .init("Clarity", \.clarity),
                    .init("Dehaze", \.dehaze),
                    .init("Grain", \.grain),
                ])
            }
            CardReader { VignetteCard(model: model) }
            CardReader { HistoryCard(model: model) }
        }
        .formStyle(.grouped)
    }
}

/// The histogram, alone in its card: it is the only one to read it, so its landing after each
/// render builds nothing else again.
private struct HistogramSection: View {
    @Bindable var model: EditorModel

    var body: some View {
        Section {
            HistogramView(histogram: model.histogram, clippingHighlight: $model.clippingHighlight)
                .listRowInsets(EdgeInsets())
        }
    }
}

private struct PresetsCard: View, Equatable {
    let model: EditorModel
    let presets: PresetStore
    /// The global layer holds adjustments to save.
    let canSave: Bool
    private nonisolated let identities: [ObjectIdentifier]

    init(model: EditorModel, presets: PresetStore) {
        self.model = model
        self.presets = presets
        canSave = !model.recipe.global.isIdentity
        identities = [ObjectIdentifier(model), ObjectIdentifier(presets)]
    }

    var body: some View {
        Section("Presets") {
            HStack {
                Menu("Apply Preset") {
                    if presets.presets.isEmpty {
                        Text("No presets yet")
                    }
                    ForEach(presets.presets) { preset in
                        Button(preset.name) { model.apply(preset) }
                    }
                    if !presets.presets.isEmpty {
                        Divider()
                        Menu("Delete Preset") {
                            ForEach(presets.presets) { preset in
                                Button(preset.name, role: .destructive) { try? presets.delete(preset) }
                            }
                        }
                    }
                }
                .disabled(!model.isOpen)
                Spacer()
                Button("Save Preset…") { model.requestPresetName() }
                    .disabled(!canSave)
            }
            HStack {
                // Shortcuts live in the Image › Adjustments menu.
                Button("Copy Adjustments") { model.copyAdjustments() }
                    .disabled(!model.isOpen)
                Button("Paste Adjustments") { model.pasteAdjustments() }
                    .disabled(!model.isOpen || AdjustmentsClipboard.shared.adjustments == nil)
            }
            .controlSize(.small)
        }
    }

    nonisolated static func == (lhs: PresetsCard, rhs: PresetsCard) -> Bool {
        lhs.canSave == rhs.canSave && lhs.identities == rhs.identities
    }
}

/// What the sliders below edit: the whole photo or a masked layer.
private struct EditingTargetCard: View, Equatable {
    let name: String
    let isGlobal: Bool

    init(model: EditorModel) {
        name = model.editingTargetName
        isGlobal = model.selectedLayerID == nil
    }

    var body: some View {
        Section {
            Label("Editing: \(name)", systemImage: isGlobal ? "photo" : "circle.lefthalf.filled")
                .font(.callout.weight(.semibold))
                .foregroundStyle(isGlobal ? .secondary : Color.accentColor)
        }
    }
}

/// One group of single-value adjustments as a card: its title with the switch that turns the whole
/// group off, then its sliders, which stay in view when the group is off since their values are kept.
private struct SliderGroupCard: View, Equatable {
    /// One slider of the group, on an optional adjustment: absent reads as neutral.
    nonisolated struct Slider: Equatable {
        let title: LocalizedStringKey
        let keyPath: WritableKeyPath<AdjustmentSet, Double?> & Sendable
        var unit = ""
        var gradient: Gradient?

        init(_ title: LocalizedStringKey, _ keyPath: WritableKeyPath<AdjustmentSet, Double?> & Sendable, unit: String = "", gradient: Gradient? = nil) {
            self.title = title
            self.keyPath = keyPath
            self.unit = unit
            self.gradient = gradient
        }
    }

    let model: EditorModel
    let title: LocalizedStringKey
    let group: AdjustmentGroup
    let sliders: [Slider]
    let isEnabled: Bool
    /// The value of each slider, in order.
    let values: [Double]
    private nonisolated let identity: ObjectIdentifier

    init(_ title: LocalizedStringKey, _ group: AdjustmentGroup, model: EditorModel, sliders: [Slider]) {
        let adjustments = model.adjustments
        self.model = model
        self.title = title
        self.group = group
        self.sliders = sliders
        isEnabled = adjustments.isEnabled(group)
        values = sliders.map { adjustments[slider: $0.keyPath] }
        identity = ObjectIdentifier(model)
    }

    var body: some View {
        Section {
            SectionSwitch(title, group: group, isEnabled: isEnabled, model: model)
            SliderStack {
                ForEach(sliders.indices, id: \.self) { index in
                    let slider = sliders[index]
                    CardSlider(slider.title, model: model, keyPath: \AdjustmentSet.[slider: slider.keyPath], value: values[index],
                               range: AdjustmentSet.range(of: slider.keyPath), unit: slider.unit, gradient: slider.gradient)
                        .equatable()
                }
            }
            .disabled(!isEnabled)
        }
    }

    nonisolated static func == (lhs: SliderGroupCard, rhs: SliderGroupCard) -> Bool {
        lhs.identity == rhs.identity && lhs.title == rhs.title && lhs.group == rhs.group && lhs.sliders == rhs.sliders
            && lhs.isEnabled == rhs.isEnabled && lhs.values == rhs.values
    }
}

private extension SectionSwitch {
    /// The switch of a group of adjustments, which turns it off and keeps its values.
    init(_ title: LocalizedStringKey, group: AdjustmentGroup, isEnabled: Bool, model: EditorModel) {
        self.init(title, isOn: .snapshot(isEnabled) { isEnabled in
            model.adjustments.setEnabled(isEnabled, for: group)
            model.commitChange()
        })
    }
}

private struct CurvesCard: View, Equatable {
    let model: EditorModel
    let curves: Curves
    let isEnabled: Bool
    private nonisolated let identity: ObjectIdentifier

    init(model: EditorModel) {
        let adjustments = model.adjustments
        self.model = model
        curves = adjustments.curves ?? Curves()
        isEnabled = adjustments.isEnabled(.curves)
        identity = ObjectIdentifier(model)
    }

    var body: some View {
        Section {
            SectionSwitch("Curves", group: .curves, isEnabled: isEnabled, model: model)
            // Identity curves are stored as absent.
            CurveEditor(curves: .snapshot(curves) { model.adjustments.curves = $0.isIdentity ? nil : $0 }, onEditingEnded: model.commitChange)
                .opacity(isEnabled ? 1 : 0.5)
                .disabled(!isEnabled)
        }
    }

    nonisolated static func == (lhs: CurvesCard, rhs: CurvesCard) -> Bool {
        lhs.identity == rhs.identity && lhs.curves == rhs.curves && lhs.isEnabled == rhs.isEnabled
    }
}

private struct ColorMixerCard: View, Equatable {
    let model: EditorModel
    let hsl: HSL?
    let isEnabled: Bool
    private nonisolated let identity: ObjectIdentifier

    init(model: EditorModel) {
        let adjustments = model.adjustments
        self.model = model
        hsl = adjustments.hsl
        isEnabled = adjustments.isEnabled(.colorMixer)
        identity = ObjectIdentifier(model)
    }

    var body: some View {
        Section {
            SectionSwitch("Color Mixer", group: .colorMixer, isEnabled: isEnabled, model: model)
            ColorMixerControls(model: model, hsl: hsl)
                .disabled(!isEnabled)
        }
    }

    nonisolated static func == (lhs: ColorMixerCard, rhs: ColorMixerCard) -> Bool {
        lhs.identity == rhs.identity && lhs.hsl == rhs.hsl && lhs.isEnabled == rhs.isEnabled
    }
}

/// The noise reduction of the original. Its sliders stand at the photo's default until they are
/// moved, a double-click brings them back there, and an amount at its default is stored as absent.
private struct DenoiseCard: View, Equatable {
    let model: EditorModel
    let denoise: Denoise?
    /// What the photo is decoded with when nothing is asked: none, except for a RAW, which gets
    /// what its engine picks for the file.
    let standard: DenoiseAmounts
    let isEnabled: Bool
    private nonisolated let identity: ObjectIdentifier

    init(model: EditorModel) {
        let adjustments = model.adjustments
        self.model = model
        denoise = adjustments.denoise
        standard = model.sourceImage?.defaultDenoise ?? .none
        isEnabled = adjustments.isEnabled(.denoise)
        identity = ObjectIdentifier(model)
    }

    var body: some View {
        Section {
            SectionSwitch("Denoise", group: .denoise, isEnabled: isEnabled, model: model)
            SliderStack {
                slider("Luminance", \.luminance, standard: standard.luminance)
                slider("Color", \.color, standard: standard.color)
            }
            .disabled(!isEnabled)
        }
    }

    private func slider(_ title: LocalizedStringKey, _ keyPath: WritableKeyPath<Denoise, Double?> & Sendable, standard: Double) -> some View {
        CardSlider(title, model: model, keyPath: \AdjustmentSet.[denoise: keyPath, standard: standard],
                   value: denoise?[keyPath: keyPath] ?? standard, range: Denoise.range, resetValue: standard)
            .equatable()
    }

    nonisolated static func == (lhs: DenoiseCard, rhs: DenoiseCard) -> Bool {
        lhs.identity == rhs.identity && lhs.denoise == rhs.denoise && lhs.standard == rhs.standard && lhs.isEnabled == rhs.isEnabled
    }
}

/// Black and white: off until it is first switched on, with a neutral mix; switching it off
/// afterwards keeps the mix.
private struct MonochromeCard: View, Equatable {
    let model: EditorModel
    let monochrome: Monochrome?
    private nonisolated let identity: ObjectIdentifier

    init(model: EditorModel) {
        self.model = model
        monochrome = model.adjustments.monochrome
        identity = ObjectIdentifier(model)
    }

    var body: some View {
        Section {
            SectionSwitch("Black & White", isOn: .snapshot(monochrome?.isEnabled ?? false) { enabled in
                var monochrome = model.adjustments.monochrome ?? Monochrome()
                monochrome.isEnabled = enabled
                model.adjustments.monochrome = monochrome
                model.commitChange()
            })
            // Hidden until black and white is first switched on; afterwards its mix stays in view.
            if let monochrome {
                SliderStack {
                    slider("Red", \.red, monochrome, hue: 0)
                    slider("Green", \.green, monochrome, hue: 120)
                    slider("Blue", \.blue, monochrome, hue: 240)
                }
                .disabled(!monochrome.isEnabled)
            }
        }
    }

    /// A slider on one channel of the mix, its track in that channel's color.
    private func slider(_ title: LocalizedStringKey, _ keyPath: WritableKeyPath<Monochrome, Double> & Sendable, _ current: Monochrome,
                        hue: Double) -> some View
    {
        CardSlider(title, model: model, keyPath: \AdjustmentSet.[mix: keyPath], value: current[keyPath: keyPath], range: Monochrome.range,
                   gradient: SliderGradients.tone(hue: hue))
            .equatable()
    }

    nonisolated static func == (lhs: MonochromeCard, rhs: MonochromeCard) -> Bool {
        lhs.identity == rhs.identity && lhs.monochrome == rhs.monochrome
    }
}

/// The vignette: off until it is first switched on, which gives it its default settings; switching
/// it off afterwards keeps them.
private struct VignetteCard: View, Equatable {
    let model: EditorModel
    let vignette: Vignette?
    private nonisolated let identity: ObjectIdentifier

    init(model: EditorModel) {
        self.model = model
        vignette = model.adjustments.vignette
        identity = ObjectIdentifier(model)
    }

    var body: some View {
        Section {
            SectionSwitch("Vignette", isOn: .snapshot(vignette?.isEnabled ?? false) { enabled in
                var vignette = model.adjustments.vignette ?? Vignette()
                vignette.isEnabled = enabled
                model.adjustments.vignette = vignette
                model.commitChange()
            })
            // The sliders stay in view when the vignette is off: its settings are kept.
            SliderStack {
                slider("Amount", \.amount, range: Vignette.amountRange)
                slider("Midpoint", \.midpoint, range: Vignette.unitRange)
                slider("Feather", \.feather, range: Vignette.unitRange)
                slider("Roundness", \.roundness, range: Vignette.roundnessRange)
                // Highlights only resist a darkening vignette.
                slider("Highlights", \.highlights, range: Vignette.unitRange)
                    .disabled((vignette ?? Vignette()).amount >= 0)
            }
            .disabled(!(vignette?.isEnabled ?? false))
        }
    }

    /// A slider on one setting; a double-click brings back that setting's default.
    private func slider(_ title: LocalizedStringKey, _ keyPath: WritableKeyPath<Vignette, Double> & Sendable, range: ClosedRange<Double>) -> some View {
        CardSlider(title, model: model, keyPath: \AdjustmentSet.[vignette: keyPath], value: (vignette ?? Vignette())[keyPath: keyPath],
                   range: range, resetValue: Vignette()[keyPath: keyPath])
            .equatable()
    }

    nonisolated static func == (lhs: VignetteCard, rhs: VignetteCard) -> Bool {
        lhs.identity == rhs.identity && lhs.vignette == rhs.vignette
    }
}

/// Undo, Redo and Reset. The history is read here directly: it changes when a gesture ends, not
/// while it runs.
private struct HistoryCard: View, Equatable {
    let model: EditorModel
    let isIdentity: Bool
    private nonisolated let identity: ObjectIdentifier

    init(model: EditorModel) {
        self.model = model
        isIdentity = model.recipe.isIdentity
        identity = ObjectIdentifier(model)
    }

    var body: some View {
        Section {
            HStack {
                // Through the window's undo manager when there is one, so the Edit menu stays in step.
                Button("Undo") { model.undoManager?.undo() ?? model.undo() }
                    .disabled(!model.canUndo)
                Button("Redo") { model.undoManager?.redo() ?? model.redo() }
                    .disabled(!model.canRedo)
                Spacer()
                Button("Reset") { model.reset() }
                    .disabled(isIdentity)
            }
        }
    }

    nonisolated static func == (lhs: HistoryCard, rhs: HistoryCard) -> Bool {
        lhs.identity == rhs.identity && lhs.isIdentity == rhs.isIdentity
    }
}

/// Asks for a preset's name when the model requests one, from the inspector's button or the Image
/// menu. Attached to the whole column so it shows whichever tab is open.
private struct PresetNamingPrompt: ViewModifier {
    @Bindable var model: EditorModel
    let presets: PresetStore
    @State private var presetName = ""
    @State private var presetError: String?

    func body(content: Content) -> some View {
        content
            .alert("Save Preset", isPresented: $model.isNamingPreset) {
                TextField("Name", text: $presetName)
                Button("Save") {
                    do {
                        try presets.save(model.recipe.global, named: presetName)
                        presetName = ""
                    } catch {
                        presetError = error.localizedDescription
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The current adjustments will be saved under this name. Crop and straighten are not part of a preset.")
            }
            .alert("Couldn't Save Preset", isPresented: Binding(get: { presetError != nil }, set: {
                if !$0 {
                    presetError = nil
                }
            })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(presetError ?? "")
            }
    }
}

extension View {
    func presetNamingPrompt(model: EditorModel, presets: PresetStore) -> some View {
        modifier(PresetNamingPrompt(model: model, presets: presets))
    }
}

#Preview {
    AdjustmentsInspector(model: EditorModel(assetID: "sample-1", source: SampleLibrarySource(), renderer: nil), presets: PresetStore(),
                         luts: LUTStore())
        .frame(width: 260, height: 400)
}
