import EditModel
import EditorKit
import SwiftUI

/// The masks of the photo, in two cards: the list, which is all there is until a mask is chosen
/// (the whole photo, then each mask with the components it is made of under it; what adds a
/// mask and what shows the selected one on the canvas are at the end of the card's title), then
/// the few settings of the selected mask that the canvas can't set. Every change goes through the
/// model's recipe, so it is undoable like any adjustment.
///
/// What combines components (adding to a mask, subtracting from it) is in the menu of a line,
/// not in the cards: it is the rare case, and the list reads first as the masks there are.
///
/// A card of `AdjustmentsInspector` (see `CardReader`): given the masked layers, read from
/// `model.inspector` as it is made, so that its body reads nothing of the recipe and a slider of
/// the adjustments leaves it be.
struct MasksSection: View, Equatable {
    /// What the section shows of a masked layer; its adjustments are the other cards'.
    typealias Layer = InspectorState.MaskedLayer

    @Bindable var model: EditorModel
    let layers: [Layer]
    private nonisolated let identity: ObjectIdentifier
    /// The component chosen in the list, whose settings the second card shows; a mask made of one
    /// component needs none chosen.
    @State private var selectedComponentID: UUID?
    /// The mask whose line shows a field in place of its name.
    @State private var renamingLayerID: UUID?

    init(model: EditorModel) {
        _model = Bindable(model)
        layers = model.inspector.maskedLayers
        identity = ObjectIdentifier(model)
    }

    nonisolated static func == (lhs: MasksSection, rhs: MasksSection) -> Bool {
        lhs.identity == rhs.identity && lhs.layers == rhs.layers
    }

    /// The masked layer the sliders edit, if one is.
    private var selectedLayer: Layer? {
        layers.first { $0.id == model.selectedLayerID }
    }

    /// The kinds a menu offers, in groups: found in the photo, drawn on it, ranges of its tones.
    /// The scene classes and the brush come with them (`kindButtons`).
    private static let foundKinds: [MaskKind] = [.subject(instances: nil), .background, .people, .sky]
    private static let drawnKinds: [MaskKind] = [.linearGradient(LinearGradientMask()), .radialGradient(RadialGradientMask())]
    private static let rangeKinds: [MaskKind] = [.luminosity(LuminosityRange(low: 0.5, high: 1, softness: 0.2)), .color(ColorRange())]

    var body: some View {
        Section {
            VStack(spacing: 2) {
                MaskListRow(symbol: "photo", title: "Whole Photo", isSelected: selectedLayer == nil, select: { select(nil) }) {}
                ForEach(layers) { layer in
                    layerRows(layer)
                }
            }
            .listRowInsets(EdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6))
        } header: {
            HStack {
                Text("Masks")
                Spacer()
                if model.pendingMaskCount > 0 {
                    ProgressView().controlSize(.small).help("Computing masks…")
                }
                showMaskButton
                addMenu
            }
        }
        if let layer = selectedLayer, let mask = layer.mask {
            Section {
                settings(of: layer, mask: mask)
            }
        }
    }

    /// Shows the selected mask on the canvas, in red, with its handles (O): next to the title, as
    /// it is about the list's selection, whatever the mask.
    private var showMaskButton: some View {
        Toggle(isOn: $model.showsMaskOverlay) {
            Image(systemName: "eye").symbolVariant(model.showsMaskOverlay ? .fill : .none)
        }
        .toggleStyle(.button)
        .buttonStyle(.bordered)
        .buttonBorderShape(.circle)
        .controlSize(.small)
        .keyboardShortcut("o", modifiers: [])
        .disabled(selectedLayer == nil)
        .help("Show Mask (O)")
        .accessibilityLabel("Show Mask")
    }

    /// What adds a mask, at the end of the card's title: it stays where it is whatever the list
    /// holds and whichever mask is selected.
    private var addMenu: some View {
        Menu {
            kindButtons { model.addMaskLayer($0) } brush: {
                select(nil)
                model.startBrush()
            }
        } label: {
            Image(systemName: "plus")
        }
        .menuStyle(.button)
        .buttonStyle(.bordered)
        .buttonBorderShape(.circle)
        .controlSize(.small)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(!model.isOpen)
        .help("Add Mask")
        .accessibilityLabel("Add Mask")
    }

    // MARK: - Selection

    /// Chooses what the sliders edit, and in a mask the component whose settings are shown. The
    /// brush is put down unless its own component is the one chosen.
    private func select(_ layerID: UUID?, component: UUID? = nil) {
        if let tool = model.brushTool, tool.componentID != component {
            model.brushTool = nil
        }
        selectedComponentID = component
        if model.selectedLayerID != layerID {
            model.selectedLayerID = layerID
        }
    }

    /// The component of `mask` whose settings are shown: the one being painted, the one chosen in
    /// the list, or the only one there is.
    private func activeComponent(of mask: Mask) -> MaskComponent? {
        if let painted = mask.components.first(where: { $0.id == model.brushTool?.componentID }) {
            return painted
        }
        if let chosen = mask.components.first(where: { $0.id == selectedComponentID }) {
            return chosen
        }
        return mask.components.count == 1 ? mask.components.first : nil
    }

    // MARK: - List

    /// The line of a mask, and under it one line per component when it is made of several.
    @ViewBuilder
    private func layerRows(_ layer: Layer) -> some View {
        let isSelected = layer.id == selectedLayer?.id
        let components = layer.mask?.components ?? []
        let active = isSelected && components.count > 1 ? layer.mask.flatMap(activeComponent) : nil
        MaskListRow(symbol: components.first?.kind.symbolName ?? "circle.dashed", thumbnail: model.maskThumbnails[layer.id], title: layer.name,
                    isSelected: isSelected && active == nil,
                    isDimmed: !layer.isEnabled, select: { select(layer.id) },
                    rename: renamingLayerID == layer.id ? { rename(layer, to: $0) } : nil,
                    onDoubleClick: { renamingLayerID = layer.id },
                    onHover: { preview(EditorModel.MaskPreview(layerID: layer.id), isOn: $0) })
        {
            if isSelected {
                menuButton { layerMenu(layer) }
            }
            Toggle("Mask On", isOn: .snapshot(layer.isEnabled) { enabled in
                model.updateLayer(layer.id) { $0.isEnabled = enabled }
                model.commitChange()
            })
            .labelsHidden()
            .toggleStyle(.sunriseCheckbox)
        }
        .contextMenu { layerMenu(layer) }
        if components.count > 1 {
            ForEach(components) { component in
                MaskListRow(symbol: component.kind.symbolName, badge: component.operation.badgeSymbolName, title: component.kind.displayName,
                            isSelected: active?.id == component.id, isDimmed: !layer.isEnabled || !component.isEnabled, isNested: true,
                            select: { select(layer.id, component: component.id) },
                            onHover: { preview(EditorModel.MaskPreview(layerID: layer.id, componentID: component.id), isOn: $0) })
                {
                    if active?.id == component.id {
                        menuButton { componentMenu(component, of: layer) }
                    }
                    Toggle("Component On", isOn: .snapshot(component.isEnabled) { enabled in
                        model.updateMask(layer.id) { mask in
                            if let index = mask.components.firstIndex(where: { $0.id == component.id }) {
                                mask.components[index].isEnabled = enabled
                            }
                        }
                        model.commitChange()
                    })
                    .labelsHidden()
                    .toggleStyle(.sunriseCheckbox)
                    .disabled(!layer.isEnabled)
                }
                .contextMenu { componentMenu(component, of: layer) }
            }
        }
    }

    /// Shows on the canvas the mask or the component the pointer is on, for as long as it is.
    /// Leaving a line clears its own preview only: the next line may have set its own first.
    private func preview(_ preview: EditorModel.MaskPreview, isOn: Bool) {
        if isOn {
            model.maskPreview = preview
        } else if model.maskPreview == preview {
            model.maskPreview = nil
        }
    }

    /// Ends the renaming of a mask in its line: nil gives it up. An empty name, or the one the
    /// mask shows by itself, leaves it without a name of its own.
    private func rename(_ layer: Layer, to name: String?) {
        renamingLayerID = nil
        guard let name = name?.trimmingCharacters(in: .whitespaces) else { return }
        let custom = name.isEmpty || (layer.mask?.name == nil && name == layer.name) ? nil : name
        guard custom != layer.mask?.name else { return }
        model.updateMask(layer.id) { $0.name = custom }
        model.commitChange()
    }

    /// The menu of the selected line, as a button at its end; the same menu opens on a secondary click.
    private func menuButton(@ViewBuilder _ content: () -> some View) -> some View {
        Menu(content: content) {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More")
    }

    /// The kinds of mask, for a menu that adds one or combines one with a mask.
    @ViewBuilder
    private func kindButtons(_ add: @escaping (MaskKind) -> Void, brush: @escaping () -> Void) -> some View {
        ForEach(Self.foundKinds, id: \.self) { kind in
            Button(kind.displayName) { add(kind) }
        }
        Menu("Scene") {
            ForEach(SceneClasses.all, id: \.label) { entry in
                Button(entry.displayName) { add(.scene(classes: [entry.label])) }
            }
        }
        Divider()
        ForEach(Self.drawnKinds, id: \.self) { kind in
            Button(kind.displayName) { add(kind) }
        }
        Button("Brush", action: brush)
        Divider()
        ForEach(Self.rangeKinds, id: \.self) { kind in
            Button(kind.displayName) { add(kind) }
        }
    }

    @ViewBuilder
    private func layerMenu(_ layer: Layer) -> some View {
        combineMenu("Add to Mask", .add, layer)
        combineMenu("Subtract from Mask", .subtract, layer)
        combineMenu("Intersect Mask With", .intersect, layer)
        Divider()
        Toggle("Invert", isOn: .snapshot(layer.mask?.isInverted ?? false) { inverted in
            model.updateMask(layer.id) { $0.isInverted = inverted }
            model.commitChange()
        })
        Divider()
        Button("Rename") { renamingLayerID = layer.id }
        Button("Duplicate") { model.duplicateLayer(layer.id, inverted: false) }
        Button("Duplicate and Invert") { model.duplicateLayer(layer.id, inverted: true) }
        Divider()
        Button("Delete", role: .destructive) { model.removeLayer(layer.id) }
    }

    /// A submenu of the kinds of mask that combines the one chosen with the mask of `layer`.
    private func combineMenu(_ title: LocalizedStringKey, _ operation: MaskComponent.Operation, _ layer: Layer) -> some View {
        Menu(title) {
            kindButtons { kind in
                let id = model.addComponent(kind, operation: operation, toLayer: layer.id)
                select(layer.id, component: id)
            } brush: {
                select(layer.id)
                model.startBrush(operation: operation)
            }
        }
    }

    @ViewBuilder
    private func componentMenu(_ component: MaskComponent, of layer: Layer) -> some View {
        // The first component has nothing above it to take from.
        if layer.mask?.components.first?.id != component.id {
            Picker("Combine", selection: Binding<MaskComponent.Operation>.snapshot(component.operation) { operation in
                model.updateMask(layer.id) { mask in
                    if let index = mask.components.firstIndex(where: { $0.id == component.id }) {
                        mask.components[index].operation = operation
                    }
                }
                model.commitChange()
            }) {
                Text("Add").tag(MaskComponent.Operation.add)
                Text("Subtract").tag(MaskComponent.Operation.subtract)
                Text("Intersect").tag(MaskComponent.Operation.intersect)
            }
            .pickerStyle(.inline)
            Divider()
        }
        Button("Remove from Mask", role: .destructive) {
            if model.brushTool?.componentID == component.id {
                model.brushTool = nil
            }
            model.updateMask(layer.id) { $0.components.removeAll { $0.id == component.id } }
            model.commitChange()
        }
    }

    // MARK: - Selected mask

    /// The card of the selected mask, for what the canvas can't set: the settings of the component
    /// chosen in the list when it has some (a range, the brush), then how soft and how strong the
    /// mask is as a whole. A gradient is placed and softened by its handles.
    @ViewBuilder
    private func settings(of layer: Layer, mask: Mask) -> some View {
        if let component = activeComponent(of: mask) {
            if case let .brush(brush) = component.kind {
                brushControls(component, strokeCount: brush.strokes.count, layer: layer)
            } else if MaskComponentParameters.exist(for: component.kind) {
                SliderStack {
                    if mask.components.count > 1 {
                        componentTitle(component)
                    }
                    MaskComponentParameters(model: model, layerID: layer.id, component: component)
                }
            }
        }
        SliderStack {
            if Self.takesFeather(mask) {
                AdjustmentSlider(title: "Feather", value: maskValue(layer.id, mask, \.feather), range: 0 ... 1, onEditingEnded: model.commitChange)
            }
            // `Mask.density`, under the name everyone reads without knowing Photoshop's.
            AdjustmentSlider(title: "Opacity", value: maskValue(layer.id, mask, \.density), range: 0 ... 1, resetValue: 1, onEditingEnded: model.commitChange)
        }
    }

    /// Whether the Feather slider is offered: not for a mask made of gradients alone, whose own
    /// fade is set by their handles, unless it was already feathered (the value must stay in reach).
    private static func takesFeather(_ mask: Mask) -> Bool {
        mask.feather > 0 || mask.components.contains { component in
            switch component.kind {
            case .linearGradient, .radialGradient: false
            default: true
            }
        }
    }

    /// Says which component the settings under it are those of, in a mask made of several.
    private func componentTitle(_ component: MaskComponent) -> some View {
        Text(verbatim: component.kind.displayName)
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Brush

    /// A brush component: what starts painting it, and the brush itself while it is painted.
    private func brushControls(_ component: MaskComponent, strokeCount: Int, layer: Layer) -> some View {
        let isPainting = model.brushTool?.componentID == component.id
        return SliderStack {
            HStack {
                Text("Brush: \(strokeCount) strokes").font(.callout).foregroundStyle(.secondary)
                Spacer()
                if isPainting {
                    Button("Done") { model.brushTool = nil }
                } else {
                    Button("Paint") {
                        select(layer.id, component: component.id)
                        model.brushTool = EditorModel.BrushTool(componentID: component.id)
                        model.showsMaskOverlay = true
                    }
                }
            }
            .controlSize(.small)
            if isPainting {
                Picker("Brush Mode", selection: Binding(get: { model.brushTool?.erases ?? false }, set: { model.brushTool?.erases = $0 })) {
                    Image(systemName: "paintbrush.pointed").accessibilityLabel("Paint").tag(false)
                    Image(systemName: "eraser").accessibilityLabel("Erase").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                AdjustmentSlider(title: "Size", value: Binding(get: { model.brushTool?.radius ?? 0.03 }, set: { model.brushTool?.radius = $0 }),
                                 range: 0.002 ... 0.25, resetValue: 0.03)
                AdjustmentSlider(title: "Hardness", value: Binding(get: { model.brushTool?.hardness ?? 0.5 }, set: { model.brushTool?.hardness = $0 }),
                                 range: 0 ... 1, resetValue: 0.5)
                    .background { brushShortcuts }
            }
        }
    }

    /// The keys of the brush while it paints: [ and ] change its size, E toggles erasing.
    private var brushShortcuts: some View {
        Group {
            Button("") { model.brushTool?.radius = max(0.002, (model.brushTool?.radius ?? 0.03) / 1.25) }.keyboardShortcut("[", modifiers: [])
            Button("") { model.brushTool?.radius = min(0.25, (model.brushTool?.radius ?? 0.03) * 1.25) }.keyboardShortcut("]", modifiers: [])
            Button("") { model.brushTool?.erases.toggle() }.keyboardShortcut("e", modifiers: [])
        }
        .hidden()
    }

    private func maskValue(_ layerID: UUID, _ mask: Mask, _ keyPath: WritableKeyPath<Mask, Double>) -> Binding<Double> {
        .snapshot(mask[keyPath: keyPath]) { value in model.updateMask(layerID) { $0[keyPath: keyPath] = value } }
    }
}
