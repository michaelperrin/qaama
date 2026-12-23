import EditorKit
import LibraryKit
import SwiftUI

/// Convert to JPEG, Keep Only JPEG and Keep Only RAW, from the grid: set `request`, an alert says
/// what becomes of the files, then the command runs. A sheet shows the making of JPEGs
/// (`JPEGConversionModel`): it closes by itself when every photo is done, and stays to list the
/// failures otherwise.
struct RAWFileFlow: ViewModifier {
    @Binding var request: RAWFileRequest?
    let source: any LibrarySource
    let undoManager: UndoManager?
    /// Told the photos changed, whose identifiers may no longer be in the library.
    let onDone: ([LibraryAsset.ID]) -> Void
    let onError: (String) -> Void
    @State private var model: JPEGConversionModel?

    func body(content: Content) -> some View {
        content
            .alert(request?.title ?? "", isPresented: Binding(get: { request != nil }, set: {
                if !$0 {
                    request = nil
                }
            }), presenting: request) { asked in
                Button(asked.action) { run(asked) }
                    .keyboardShortcut(.defaultAction)
                Button("Cancel", role: .cancel) {}
            } message: { asked in
                Text(asked.message)
            }
            .sheet(isPresented: Binding(get: { model != nil }, set: {
                if !$0 {
                    model = nil
                }
            })) {
                if let model {
                    PhotoBatchView(title: title(of: model), summary: "\(model.convertedIDs.count) of \(model.assets.count) photos done.",
                                   completedCount: model.completedCount, count: model.assets.count, isFinished: model.isFinished,
                                   failures: model.failures, onStop: model.isReplacing ? nil : { model.cancel() }, onDone: { self.model = nil })
                        // Closed on its own, it would leave the photos to change with nothing said.
                        .interactiveDismissDisabled(!model.isFinished)
                }
            }
    }

    private func title(of model: JPEGConversionModel) -> String {
        let count = model.assets.count
        guard model.command == .convertToJPEG else { return count == 1 ? "Keeping Only the JPEG" : "Keeping Only the JPEG of \(count) Photos" }
        return count == 1 ? "Converting to JPEG" : "Converting \(count) Photos to JPEG"
    }

    private func run(_ asked: RAWFileRequest) {
        if asked.command == .keepOnlyRAW {
            keepOnlyRAW(asked.assets)
            return
        }
        let model = JPEGConversionModel(assets: asked.assets, source: source, command: asked.command)
        self.model = model
        Task {
            await model.run(undoManager: undoManager)
            onDone(model.convertedIDs)
            if model.failures.isEmpty {
                self.model = nil
            }
        }
    }

    /// Nothing to render: no sheet, as for a deletion or a copy.
    private func keepOnlyRAW(_ assets: [LibraryAsset]) {
        Task {
            do {
                let failures = try await source.keepOnlyRAW(assets, undoManager: undoManager)
                // A RAW made a new photo leaves its identifier behind; one still listed stays selected.
                onDone(assets.map(\.id).filter { failures[$0] == nil && source.index(of: $0) == nil })
                if let error = failures.values.first {
                    onError(failures.count == 1 ? error.localizedDescription
                        : "\(failures.count.formatted()) photos were left as they were. \(error.localizedDescription)")
                }
            } catch {
                onError(error.localizedDescription)
            }
        }
    }
}

/// The commands on RAW files, in the Image menu and in the grid's context menu.
struct RAWFileMenuItems: View {
    /// Nil without any RAW to act on.
    let choice: RAWFileChoice?
    /// The menu bar keeps every item, dimmed when it doesn't apply; a context menu shows those that do.
    let isMenuBar: Bool
    let run: (RAWFileCommand) -> Void

    var body: some View {
        ForEach(RAWFileCommand.allCases, id: \.self) { command in
            if isMenuBar || choice?.offers(command) == true {
                Button(command.title) { run(command) }
                    .disabled(choice?.offers(command) != true)
            }
        }
    }
}
