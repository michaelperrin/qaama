import EditModel
import EditorKit
import LibraryKit
import RenderEngine
import SwiftUI

/// The Adjustments tab: histogram, masks, presets, then the sliders of the layer being edited,
/// grouped as the engine applies them: light, then color.
///
/// Each card reads what it lays out from `model.inspector` through a `CardReader`, and its sliders
/// read their values there themselves, so that a slider position redraws only that slider's number
/// and thumb (and the other sliders of its card, which share its values), and a histogram landing
/// only the histogram: this body reads nothing that changes while a slider moves.
struct AdjustmentsInspector: View {
    let model: EditorModel
    let presets: PresetStore
    let luts: LUTStore

    var body: some View {
        Form {
            HistogramSection(model: model)
            // Above the presets: a preset, like every card below, goes to the mask chosen here.
            CardReader { MasksSection(model: model) }
            CardReader { PresetsCard(model: model, presets: presets) }
            // The list of masks may be scrolled away: the sliders say when they edit a mask.
            if !model.inspector.editingTarget.isGlobal {
                CardReader { EditingTargetCard(model: model) }
            }
            CardReader { WhiteBalanceCard(model: model) }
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
            CardReader { SelectiveClarityCard(model: model) }
            CardReader { VignetteCard(model: model) }
        }
        .formStyle(.grouped)
    }
}

/// The histogram, alone in its card: it is the only one to read it, so its landing after each
/// render builds nothing else again. Read by a view drawn over a frame of the histogram's height,
/// which lays the card out alone: a new histogram redraws itself, and the Form isn't laid out again.
private struct HistogramSection: View {
    let model: EditorModel

    var body: some View {
        Section {
            Color.clear
                .frame(height: HistogramView.height)
                .overlay { HistogramReader(model: model) }
                .listRowInsets(EdgeInsets())
        }
    }
}

/// The histogram of the edit and its clipping indicators, as the model has them now.
private struct HistogramReader: View {
    @Bindable var model: EditorModel

    var body: some View {
        HistogramView(histogram: model.histogram, clippingHighlight: $model.clippingHighlight)
    }
}

private struct PresetsCard: View, Equatable {
    let model: EditorModel
    let presets: PresetStore
    /// The layer being edited holds adjustments to save.
    let canSave: Bool
    private nonisolated let identities: [ObjectIdentifier]

    init(model: EditorModel, presets: PresetStore) {
        self.model = model
        self.presets = presets
        canSave = model.inspector.canSavePreset
        identities = [ObjectIdentifier(model), ObjectIdentifier(presets)]
    }

    var body: some View {
        Section("Presets") {
            HStack {
                Menu("Apply Preset") {
                    // Folders first, as the Finder can keep them, each a submenu of its presets.
                    ForEach(presets.folders, id: \.self) { folder in
                        Menu(folder) {
                            let held = presets.presets(in: folder)
                            if held.isEmpty {
                                Text("No Presets")
                            }
                            ForEach(held) { preset in
                                Button(preset.name) { model.apply(preset) }
                            }
                        }
                    }
                    let loose = presets.presets(in: nil)
                    if !presets.folders.isEmpty, !loose.isEmpty {
                        Divider()
                    }
                    if presets.presets.isEmpty, presets.folders.isEmpty {
                        Text("No presets yet")
                    }
                    ForEach(loose) { preset in
                        Button(preset.name) { model.apply(preset) }
                    }
                    Divider()
                    Button("Manage Presets…") { model.isManagingPresets = true }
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

/// Says that the sliders below edit a masked layer; nothing is shown for the whole photo.
private struct EditingTargetCard: View, Equatable {
    let target: InspectorState.EditingTarget

    init(model: EditorModel) {
        target = model.inspector.editingTarget
    }

    var body: some View {
        Section {
            Label("Editing Mask: \(target.name)", systemImage: "circle.lefthalf.filled")
                .font(.callout.weight(.semibold))
                .foregroundStyle(Color.accentColor)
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
    /// The card holds something to reset.
    let isTouched: Bool
    private nonisolated let identity: ObjectIdentifier

    init(_ title: LocalizedStringKey, _ group: AdjustmentGroup, model: EditorModel, sliders: [Slider]) {
        self.model = model
        self.title = title
        self.group = group
        self.sliders = sliders
        isEnabled = model.inspector.switches.isEnabled(group)
        isTouched = model.inspector.touched.contains(.group(group))
        identity = ObjectIdentifier(model)
    }

    var body: some View {
        Section {
            SectionSwitch(title, group: group, isEnabled: isEnabled, isTouched: isTouched, model: model)
            SliderStack {
                ForEach(sliders.indices, id: \.self) { index in
                    CardSlider(sliders[index], of: group, model: model)
                        .equatable()
                }
            }
            .disabled(!isEnabled)
        }
    }

    nonisolated static func == (lhs: SliderGroupCard, rhs: SliderGroupCard) -> Bool {
        // The title and the sliders are those of the group, fixed by the inspector: comparing the group
        // compares them, and they can't be read here, off the main actor (not Sendable).
        lhs.identity == rhs.identity && lhs.group == rhs.group && lhs.isEnabled == rhs.isEnabled && lhs.isTouched == rhs.isTouched
    }
}

private extension CardSlider {
    /// A slider on one single-value adjustment of a group, which reads it from the group's values.
    init(_ slider: SliderGroupCard.Slider, of group: AdjustmentGroup, model: EditorModel) {
        let keyPath = slider.keyPath
        self.init(slider.title, model: model, keyPath: \AdjustmentSet.[slider: keyPath],
                  read: { [model] in model.inspector.sliderValues(of: group)?[keyPath] ?? 0 },
                  range: AdjustmentSet.range(of: keyPath), unit: slider.unit, gradient: slider.gradient)
    }
}

/// The white balance: the picker that sets it from a spot of the photo that should be gray, then
/// its two sliders. Whether the picker is on is the card's to lay out: it changes with a click.
private struct WhiteBalanceCard: View, Equatable {
    let model: EditorModel
    let isEnabled: Bool
    /// The card holds something to reset.
    let isTouched: Bool
    let isPicking: Bool
    private nonisolated let identity: ObjectIdentifier

    init(model: EditorModel) {
        self.model = model
        isEnabled = model.inspector.switches.isEnabled(.whiteBalance)
        isTouched = model.inspector.touched.contains(.group(.whiteBalance))
        isPicking = model.isPickingNeutralGray
        identity = ObjectIdentifier(model)
    }

    var body: some View {
        Section {
            SectionSwitch("White Balance", group: .whiteBalance, isEnabled: isEnabled, isTouched: isTouched, model: model)
            SliderStack {
                NeutralGrayRow(isPicking: .snapshot(isPicking) { isPicking in
                    if isPicking {
                        model.beginPickingNeutralGray()
                    } else {
                        model.endPickingNeutralGray()
                    }
                }, auto: { Task { await model.autoWhiteBalance() } })
                CardSlider(.init("Temperature", \.temperature, gradient: SliderGradients.temperature), of: .whiteBalance, model: model)
                    .equatable()
                CardSlider(.init("Tint", \.tint, gradient: SliderGradients.tint), of: .whiteBalance, model: model)
                    .equatable()
            }
            .disabled(!isEnabled)
        }
    }

    nonisolated static func == (lhs: WhiteBalanceCard, rhs: WhiteBalanceCard) -> Bool {
        lhs.identity == rhs.identity && lhs.isEnabled == rhs.isEnabled && lhs.isTouched == rhs.isTouched && lhs.isPicking == rhs.isPicking
    }
}

/// The row that sets the two sliders below from the photo: Auto, from the light estimated over the
/// whole photo, and the neutral gray picker, whose button stays pressed until a spot of the photo
/// is clicked, or it is clicked again. Laid out as a slider's title is.
private struct NeutralGrayRow: View {
    @Binding var isPicking: Bool
    let auto: () -> Void
    /// Text does not dim by itself in a disabled section (the white balance switched off).
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack {
            Text("Neutral Gray")
                .font(.callout)
                .foregroundStyle(isEnabled ? .primary : .secondary)
            Spacer()
            Button("Auto", action: auto)
                .controlSize(.small)
                .help("Set the temperature and the tint from the color of the light, estimated over the whole photo")
            Toggle(isOn: $isPicking) {
                Label("Pick Neutral Gray", systemImage: "eyedropper")
            }
            .toggleStyle(.button)
            .labelStyle(.iconOnly)
            .controlSize(.small)
            .help("Click a spot of the photo that should be gray: the temperature and the tint follow")
        }
    }
}

private extension SectionSwitch {
    /// The switch of a group of adjustments, which turns it off and keeps its values, and the
    /// button that resets the group when `isTouched`.
    init(_ title: LocalizedStringKey, group: AdjustmentGroup, isEnabled: Bool, isTouched: Bool, model: EditorModel) {
        self.init(title, isOn: .snapshot(isEnabled) { isEnabled in
            model.adjustments.setEnabled(isEnabled, for: group)
            model.commitChange()
        }, reset: isTouched ? { model.reset(.group(group)) } : nil)
    }
}

/// The curves: the editor is the card's whole content, so the card reads them.
private struct CurvesCard: View, Equatable {
    let model: EditorModel
    let curves: Curves
    let isEnabled: Bool
    /// The card holds something to reset.
    let isTouched: Bool
    private nonisolated let identity: ObjectIdentifier

    init(model: EditorModel) {
        self.model = model
        curves = model.inspector.curves ?? Curves()
        isEnabled = model.inspector.switches.isEnabled(.curves)
        isTouched = model.inspector.touched.contains(.group(.curves))
        identity = ObjectIdentifier(model)
    }

    var body: some View {
        Section {
            SectionSwitch("Curves", group: .curves, isEnabled: isEnabled, isTouched: isTouched, model: model)
            // Identity curves are stored as absent.
            CurveEditor(curves: .snapshot(curves) { model.adjustments.curves = $0.isIdentity ? nil : $0 }, onEditingEnded: model.commitChange)
                .opacity(isEnabled ? 1 : 0.5)
                .disabled(!isEnabled)
        }
    }

    nonisolated static func == (lhs: CurvesCard, rhs: CurvesCard) -> Bool {
        lhs.identity == rhs.identity && lhs.curves == rhs.curves && lhs.isEnabled == rhs.isEnabled && lhs.isTouched == rhs.isTouched
    }
}

private struct ColorMixerCard: View, Equatable {
    let model: EditorModel
    /// The ranges the mixer moved; nil when it is neutral.
    let ranges: Set<HSL.ColorRange>?
    let isEnabled: Bool
    /// The card holds something to reset.
    let isTouched: Bool
    private nonisolated let identity: ObjectIdentifier

    init(model: EditorModel) {
        self.model = model
        ranges = model.inspector.colorMixerRanges
        isEnabled = model.inspector.switches.isEnabled(.colorMixer)
        isTouched = model.inspector.touched.contains(.group(.colorMixer))
        identity = ObjectIdentifier(model)
    }

    var body: some View {
        Section {
            SectionSwitch("Color Mixer", group: .colorMixer, isEnabled: isEnabled, isTouched: isTouched, model: model)
            ColorMixerControls(model: model, ranges: ranges)
                .disabled(!isEnabled)
        }
    }

    nonisolated static func == (lhs: ColorMixerCard, rhs: ColorMixerCard) -> Bool {
        lhs.identity == rhs.identity && lhs.ranges == rhs.ranges && lhs.isEnabled == rhs.isEnabled && lhs.isTouched == rhs.isTouched
    }
}

/// The noise reduction of the original. Its sliders stand at the photo's default until they are
/// moved, a double-click brings them back there, and an amount at its default is stored as absent.
private struct DenoiseCard: View, Equatable {
    let model: EditorModel
    /// What the photo is decoded with when nothing is asked: none, except for a RAW, which gets
    /// what its engine picks for the file.
    let standard: DenoiseAmounts
    let isEnabled: Bool
    /// The card holds something to reset.
    let isTouched: Bool
    private nonisolated let identity: ObjectIdentifier

    init(model: EditorModel) {
        self.model = model
        standard = model.sourceImage?.defaultDenoise ?? .none
        isEnabled = model.inspector.switches.isEnabled(.denoise)
        isTouched = model.inspector.touched.contains(.group(.denoise))
        identity = ObjectIdentifier(model)
    }

    var body: some View {
        Section {
            SectionSwitch("Denoise", group: .denoise, isEnabled: isEnabled, isTouched: isTouched, model: model)
            SliderStack {
                slider("Luminance", \.luminance, standard: standard.luminance)
                slider("Color", \.color, standard: standard.color)
            }
            .disabled(!isEnabled)
        }
    }

    private func slider(_ title: LocalizedStringKey, _ keyPath: WritableKeyPath<Denoise, Double?> & Sendable, standard: Double) -> some View {
        CardSlider(title, model: model, keyPath: \AdjustmentSet.[denoise: keyPath, standard: standard],
                   read: { [model] in model.inspector.denoise?[keyPath: keyPath] ?? standard }, range: Denoise.range, resetValue: standard)
            .equatable()
    }

    nonisolated static func == (lhs: DenoiseCard, rhs: DenoiseCard) -> Bool {
        lhs.identity == rhs.identity && lhs.standard == rhs.standard && lhs.isEnabled == rhs.isEnabled && lhs.isTouched == rhs.isTouched
    }
}

/// Black and white: off until it is first switched on, with a neutral mix; switching it off
/// afterwards keeps the mix.
private struct MonochromeCard: View, Equatable {
    let model: EditorModel
    /// Nil until black and white is first switched on.
    let isOn: Bool?
    let isTouched: Bool
    private nonisolated let identity: ObjectIdentifier

    init(model: EditorModel) {
        self.model = model
        isOn = model.inspector.monochromeSwitch
        isTouched = model.inspector.touched.contains(.monochrome)
        identity = ObjectIdentifier(model)
    }

    var body: some View {
        Section {
            SectionSwitch("Black & White", isOn: .snapshot(isOn ?? false) { enabled in
                var monochrome = model.adjustments.monochrome ?? Monochrome()
                monochrome.isEnabled = enabled
                model.adjustments.monochrome = monochrome
                model.commitChange()
            }, reset: isTouched ? { model.reset(.monochrome) } : nil)
            // Hidden until black and white is first switched on; afterwards its mix stays in view.
            if let isOn {
                SliderStack {
                    slider("Red", \.red, hue: 0)
                    slider("Green", \.green, hue: 120)
                    slider("Blue", \.blue, hue: 240)
                }
                .disabled(!isOn)
            }
        }
    }

    /// A slider on one channel of the mix, its track in that channel's color.
    private func slider(_ title: LocalizedStringKey, _ keyPath: WritableKeyPath<Monochrome, Double> & Sendable, hue: Double) -> some View {
        CardSlider(title, model: model, keyPath: \AdjustmentSet.[mix: keyPath],
                   read: { [model] in (model.inspector.monochrome ?? Monochrome())[keyPath: keyPath] }, range: Monochrome.range,
                   gradient: SliderGradients.tone(hue: hue))
            .equatable()
    }

    nonisolated static func == (lhs: MonochromeCard, rhs: MonochromeCard) -> Bool {
        lhs.identity == rhs.identity && lhs.isOn == rhs.isOn && lhs.isTouched == rhs.isTouched
    }
}

/// Texture and clarity per tonal range. Only its switch is the card's: the amounts are read by the
/// sliders, and the range they show is the controls' own.
private struct SelectiveClarityCard: View, Equatable {
    let model: EditorModel
    let isEnabled: Bool
    /// The card holds something to reset.
    let isTouched: Bool
    private nonisolated let identity: ObjectIdentifier

    init(model: EditorModel) {
        self.model = model
        isEnabled = model.inspector.switches.isEnabled(.selectiveClarity)
        isTouched = model.inspector.touched.contains(.group(.selectiveClarity))
        identity = ObjectIdentifier(model)
    }

    var body: some View {
        Section {
            SectionSwitch("Selective Clarity", group: .selectiveClarity, isEnabled: isEnabled, isTouched: isTouched, model: model)
            SelectiveClarityControls(model: model)
                .disabled(!isEnabled)
        }
    }

    nonisolated static func == (lhs: SelectiveClarityCard, rhs: SelectiveClarityCard) -> Bool {
        lhs.identity == rhs.identity && lhs.isEnabled == rhs.isEnabled && lhs.isTouched == rhs.isTouched
    }
}

/// The tonal range picked, and its texture and clarity. One range shows at a time; the other two
/// keep their amounts.
private struct SelectiveClarityControls: View {
    let model: EditorModel
    @State private var range = SelectiveClarity.TonalRange.midtones

    var body: some View {
        VStack(spacing: 8) {
            Picker("Tonal Range", selection: $range) {
                Text("Shadows").tag(SelectiveClarity.TonalRange.shadows)
                Text("Midtones").tag(SelectiveClarity.TonalRange.midtones)
                Text("Highlights").tag(SelectiveClarity.TonalRange.highlights)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            // Segmented controls ask for their labels' natural width; let the column win.
            .frame(maxWidth: .infinity)
            SliderStack {
                slider("Texture", \.texture)
                slider("Clarity", \.clarity)
            }
        }
    }

    /// A slider on one amount of the picked range.
    private func slider(_ title: LocalizedStringKey, _ keyPath: WritableKeyPath<SelectiveClarity.Amounts, Double> & Sendable) -> some View {
        CardSlider(title, model: model, keyPath: \AdjustmentSet.[selectiveClarity: range, keyPath],
                   read: { [model, range] in (model.inspector.selectiveClarity ?? SelectiveClarity())[range][keyPath: keyPath] },
                   range: SelectiveClarity.Amounts.range)
            .equatable()
    }
}

/// The vignette: off until it is first switched on, which gives it its default settings; switching
/// it off afterwards keeps them.
private struct VignetteCard: View, Equatable {
    let model: EditorModel
    let isOn: Bool
    let isTouched: Bool
    /// Highlights only resist a darkening vignette.
    let darkens: Bool
    private nonisolated let identity: ObjectIdentifier

    init(model: EditorModel) {
        self.model = model
        isOn = model.inspector.vignetteSwitch
        isTouched = model.inspector.touched.contains(.vignette)
        darkens = model.inspector.vignetteDarkens
        identity = ObjectIdentifier(model)
    }

    var body: some View {
        Section {
            SectionSwitch("Vignette", isOn: .snapshot(isOn) { enabled in
                var vignette = model.adjustments.vignette ?? Vignette()
                vignette.isEnabled = enabled
                model.adjustments.vignette = vignette
                model.commitChange()
            }, reset: isTouched ? { model.reset(.vignette) } : nil)
            // The sliders stay in view when the vignette is off: its settings are kept.
            SliderStack {
                slider("Amount", \.amount, range: Vignette.amountRange)
                slider("Midpoint", \.midpoint, range: Vignette.unitRange)
                slider("Feather", \.feather, range: Vignette.unitRange)
                slider("Roundness", \.roundness, range: Vignette.roundnessRange)
                slider("Highlights", \.highlights, range: Vignette.unitRange)
                    .disabled(!darkens)
            }
            .disabled(!isOn)
        }
    }

    /// A slider on one setting; a double-click brings back that setting's default.
    private func slider(_ title: LocalizedStringKey, _ keyPath: WritableKeyPath<Vignette, Double> & Sendable, range: ClosedRange<Double>) -> some View {
        CardSlider(title, model: model, keyPath: \AdjustmentSet.[vignette: keyPath],
                   read: { [model] in (model.inspector.vignette ?? Vignette())[keyPath: keyPath] }, range: range,
                   resetValue: Vignette()[keyPath: keyPath])
            .equatable()
    }

    nonisolated static func == (lhs: VignetteCard, rhs: VignetteCard) -> Bool {
        lhs.identity == rhs.identity && lhs.isOn == rhs.isOn && lhs.isTouched == rhs.isTouched && lhs.darkens == rhs.darkens
    }
}

/// Asks for a preset's name, and the folder to save it in, when the model requests one, from the
/// inspector's button or the Image menu; and shows the sheet that sorts the presets into folders.
/// Attached to the whole column so they show whichever tab is open.
private struct PresetSheets: ViewModifier {
    @Bindable var model: EditorModel
    let presets: PresetStore
    /// Where the last preset went: the next one is offered the same folder.
    @State private var lastFolder: String?

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $model.isNamingPreset) {
                SavePresetSheet(presets: presets, folder: presets.folders.contains(lastFolder ?? "") ? lastFolder : nil) { name, folder in
                    try presets.save(model.adjustments, named: name, in: folder)
                    lastFolder = folder
                    model.isNamingPreset = false
                } onCancel: {
                    model.isNamingPreset = false
                }
            }
            .sheet(isPresented: $model.isManagingPresets) {
                PresetManagerSheet(presets: presets) { model.isManagingPresets = false }
            }
    }
}

/// Asks for the name of a new preset and the folder to save it in.
private struct SavePresetSheet: View {
    let presets: PresetStore
    /// Saves under the name typed, in the folder chosen (nil: outside the folders); what it throws
    /// is shown in the sheet.
    let save: (String, String?) throws -> Void
    let onCancel: () -> Void

    @State private var name = ""
    @State private var folder: String?
    @State private var error: String?
    @FocusState private var isNameFocused: Bool

    init(presets: PresetStore, folder: String?, save: @escaping (String, String?) throws -> Void, onCancel: @escaping () -> Void) {
        self.presets = presets
        self.save = save
        self.onCancel = onCancel
        _folder = State(initialValue: folder)
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Name", text: $name)
                        .focused($isNameFocused)
                        .onSubmit(saveTyped)
                    if !presets.folders.isEmpty {
                        Picker("Folder", selection: $folder) {
                            Text("None").tag(String?.none)
                            Divider()
                            ForEach(presets.folders, id: \.self) { Text($0).tag(Optional($0)) }
                        }
                    }
                } header: {
                    Text("Save Preset")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("The current adjustments will be saved under this name. Crop and straighten are not part of a preset.")
                            .foregroundStyle(.secondary)
                        if let error {
                            Text(error).foregroundStyle(.red)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: saveTyped)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 400)
        .onAppear { isNameFocused = true }
    }

    private func saveTyped() {
        do {
            try save(name, folder)
        } catch {
            self.error = error.localizedDescription
        }
    }
}

extension View {
    func presetSheets(model: EditorModel, presets: PresetStore) -> some View {
        modifier(PresetSheets(model: model, presets: presets))
    }
}

#Preview {
    AdjustmentsInspector(model: EditorModel(assetID: "sample-1", source: SampleLibrarySource(), renderer: nil), presets: PresetStore(),
                         luts: LUTStore())
        .frame(width: 260, height: 400)
}
