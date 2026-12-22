import EditorKit
import LibraryKit
import SwiftUI

/// The History tab: the snapshots of the photo (versions the user named), then the steps made on
/// it, in this session and the ones before, newest first and day by day, down to where its history
/// starts. Pointing at a version shows it on the canvas; clicking it brings the photo back to it, as
/// a new step at the top, so nothing made since is lost.
struct HistoryInspector: View {
    let model: EditorModel

    /// The version under the pointer.
    @State private var hovered: EditVersion?
    /// Where the pointer last was over the list, in the window.
    @State private var pointer: CGPoint?
    /// Where the pointer was when a version was clicked. The click adds a step at the top, which
    /// slides another one under a pointer that hasn't moved: that one is not being pointed at,
    /// and showing it would hide what the click just did.
    @State private var clickPoint: CGPoint?
    /// The snapshot whose line shows a field in place of its name.
    @State private var renamingID: EditSnapshot.ID?

    /// How long the pointer stays on a version before the canvas shows it: crossing the list to
    /// reach one doesn't render every version on the way.
    private static let previewDelay = Duration.milliseconds(120)

    var body: some View {
        Form {
            snapshotSection
            ForEach(days) { day in
                Section(day.title) {
                    ForEach(day.steps) { step in
                        row(for: step)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .task(id: hovered) {
            try? await Task.sleep(for: Self.previewDelay)
            guard !Task.isCancelled else { return }
            model.preview(hovered)
        }
        .onDisappear { model.preview(nil) }
    }

    // MARK: - Snapshots

    private var snapshotSection: some View {
        Section {
            if model.snapshots.snapshots.isEmpty {
                Text("Keep the photo as it is now under a name, to come back to it later.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(model.snapshots.snapshots.reversed()) { snapshot in
                row(for: snapshot)
            }
        } header: {
            HStack {
                Text("Snapshots")
                Spacer()
                if model.isDuplicating {
                    ProgressView().controlSize(.small).help("Duplicating the photo…")
                }
                Button {
                    createSnapshot()
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.circle)
                .controlSize(.small)
                .disabled(!model.snapshots.isReady)
                .help("New Snapshot")
                .accessibilityLabel("New Snapshot")
            }
        }
    }

    /// Made under a name of its own, which the line then lets the user change at once.
    private func createSnapshot(of version: EditVersion? = nil) {
        renamingID = model.createSnapshot(of: version)
    }

    private func row(for snapshot: EditSnapshot) -> some View {
        let version = EditVersion.snapshot(snapshot.id)
        // One view per row, renamed or not.
        return ZStack {
            if renamingID == snapshot.id {
                InlineNameField(name: snapshot.name) { name in
                    renamingID = nil
                    if let name {
                        model.renameSnapshot(snapshot.id, to: name)
                    }
                }
            } else {
                VersionRow(title: snapshot.name, detail: snapshot.date.formatted(.dateTime.day().month().hour().minute()),
                           help: "Go back to this snapshot") { revert(to: version) }
            }
        }
        .modifier(hover(over: version))
        .contextMenu {
            Button("Rename") { renamingID = snapshot.id }
            duplicateButton(from: version)
            Divider()
            Button("Delete Snapshot", role: .destructive) {
                hovered = nil
                model.deleteSnapshot(snapshot.id)
            }
        }
    }

    // MARK: - Steps

    private func row(for step: HistoryStep) -> some View {
        let version = EditVersion.step(step.id)
        return VersionRow(title: step.name, detail: step.amounts, time: step.date.formatted(.dateTime.hour().minute()), isCurrent: step.isCurrent,
                          help: "Go back to this step") { revert(to: version) }
            .modifier(hover(over: version))
            .contextMenu {
                Button("New Snapshot from This Step") { createSnapshot(of: version) }
                    .disabled(!model.snapshots.isReady)
                duplicateButton(from: version)
            }
    }

    // MARK: - Any version

    private func revert(to version: EditVersion) {
        clickPoint = pointer
        hovered = nil
        model.revert(to: version)
    }

    private func duplicateButton(from version: EditVersion) -> some View {
        Button("Duplicate Photo from This Version") {
            Task { await model.duplicatePhoto(from: version) }
        }
        .disabled(model.isDuplicating)
    }

    private func hover(over version: EditVersion) -> VersionHover {
        VersionHover(isHovered: hovered == version) { phase in
            switch phase {
            case let .active(location):
                pointer = location
                guard location != clickPoint else { return }
                clickPoint = nil
                hovered = version
            case .ended:
                if hovered == version {
                    hovered = nil
                }
            }
        }
    }

    /// Newest first, a section per day.
    private var days: [HistoryDay] {
        let currentID = model.currentHistoryEntry?.id
        let steps = model.historyLog.reversed().map {
            HistoryStep(id: $0.id, name: $0.name, values: $0.values, date: $0.date, isCurrent: $0.id == currentID)
        }
        return HistoryDay.grouping(steps)
    }
}

/// The steps of one day, under its name.
struct HistoryDay: Identifiable, Equatable {
    /// The day's first instant.
    let id: Date
    let steps: [HistoryStep]

    var title: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(id) {
            return String(localized: "Today")
        }
        if calendar.isDateInYesterday(id) {
            return String(localized: "Yesterday")
        }
        return id.formatted(date: .abbreviated, time: .omitted)
    }

    /// Steps sorted newest first, cut where the day changes.
    static func grouping(_ steps: [HistoryStep], calendar: Calendar = .current) -> [HistoryDay] {
        var days: [(Date, [HistoryStep])] = []
        for step in steps {
            let day = calendar.startOfDay(for: step.date)
            if days.last?.0 == day {
                days[days.count - 1].1.append(step)
            } else {
                days.append((day, [step]))
            }
        }
        return days.map { HistoryDay(id: $0.0, steps: $0.1) }
    }
}

/// What a row of the History tab shows of a step: plain values, so a row is only drawn again when
/// its own step changes.
struct HistoryStep: Identifiable, Equatable {
    let id: EditHistoryEntry.ID
    let name: String
    /// The amount before and after, for a step that moved one slider.
    let values: EditHistoryEntry.ValueChange?
    let date: Date
    /// True for the step the photo is at.
    let isCurrent: Bool

    /// Written as the sliders write their amounts.
    var amounts: String? {
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(2)).sign(strategy: .always(includingZero: false))
        return values.map { "\($0.from.formatted(format)) → \($0.to.formatted(format))" }
    }
}

/// Follows the pointer over a line of the tab, and marks the line it is on.
private struct VersionHover: ViewModifier {
    let isHovered: Bool
    let onPhase: (HoverPhase) -> Void

    func body(content: Content) -> some View {
        content
            .onContinuousHover(coordinateSpace: .global, perform: onPhase)
            .listRowBackground(isHovered ? Color.primary.opacity(0.08) : nil)
    }
}

/// One version: its name and when it was made. The whole row is the button that goes back to it.
private struct VersionRow: View {
    let title: String
    var detail: String?
    /// At the end of the line; a snapshot has its date under its name, which needs the width.
    var time: String?
    /// True for the step the photo is at.
    var isCurrent = false
    let help: LocalizedStringKey
    let revert: () -> Void

    var body: some View {
        Button(action: revert) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: title)
                        .fontWeight(isCurrent ? .semibold : .regular)
                        .lineLimit(1)
                    if let detail {
                        Text(verbatim: detail)
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let time {
                    Text(verbatim: time)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
            }
            .font(.callout)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isCurrent ? "" : help)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

#Preview {
    HistoryInspector(model: EditorModel(assetID: "sample-1", source: SampleLibrarySource(), renderer: nil))
        .frame(width: EditorInspector.width, height: 400)
}
