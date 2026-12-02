import BenchKit
import EditorKit
import Foundation
import LibraryKit
import Observation
import SwiftUI

/// What going from the grid to the editor and back costs the main thread, in the real library
/// window: every turn counts, as each one longer than a frame holds up the animations that run
/// meanwhile (the photo growing out of its thumbnail, and shrinking back into it).
///
/// The editor is opened the way Back brings a library back with a photo open in it
/// (`LibraryPlace.editedAssetID`): the same swap of the grid for the editor as a double-click,
/// without the thumbnail flying (the probe can't click a cell). Escape closes it, as in the app.
enum EditorOpenScenarios {
    static let runs = 5

    static var scenario: Scenario {
        Scenario("editor-open") {
            let library = LibraryWindow()
            _ = await library.open()
            let row = 300
            let id = ScaleLibrarySource.id(row)
            let place = GridPlace(assetID: id, row: row, top: nil, date: nil)
            _ = await library.arrive(selection: [], grid: place)

            let scale = "\(LibraryWindow.photoCount) photos, window 1440x900"
            var open = TurnSeries("editor-open/open", budget: nil, detail: "\(scale); from the grid to the editor, until idle (settling included)")
            var close = TurnSeries("editor-open/close", budget: nil, detail: "\(scale); Escape, from the editor to the grid, until idle")
            var openFirst: [Double] = []
            var closeFirst: [Double] = []
            var openTurns: [String] = []
            var closeTurns: [String] = []
            var subtitles: Set<String> = []
            for _ in 0 ..< runs {
                library.control.listingIsCurrent = false
                await TurnMonitor.shared.settle()
                let opened = await TurnMonitor.shared.measure(quiet: .milliseconds(400), timeout: .seconds(10)) {
                    library.control.arrival.expect(LibraryPlace(selection: [], grid: place, editedAssetID: id), at: .photos)
                    library.control.listingIsCurrent = true
                }
                subtitles.insert(library.subtitle)
                open.append(opened)
                openFirst.append(opened.durations.first ?? 0)
                openTurns.append(describe(opened))

                let closed = await TurnMonitor.shared.measure(quiet: .milliseconds(400), timeout: .seconds(10)) {
                    _ = library.window.sendKeyEquivalent("\u{1b}", keyCode: 53)
                }
                close.append(closed)
                closeFirst.append(closed.durations.first ?? 0)
                closeTurns.append(describe(closed))
            }
            let parts = await partsResults(source: library.source)
            // Left open, off screen: closing a library window the editor was opened in crashes the
            // probe (in `LibraryContentView.browser`, an executor check during the window's last
            // layout), before this change as after it. See docs/PLAN.md.
            return open.results + close.results + parts + [
                BenchResult(name: "editor-open/open-first-turn", samples: openFirst, budget: nil,
                            detail: "the turn that swaps the grid for the editor; subtitle seen: \(subtitles.sorted()); turns over 4 ms per run: \(openTurns.joined(separator: " | "))"),
                BenchResult(name: "editor-open/close-first-turn", samples: closeFirst, budget: nil,
                            detail: "the turn that swaps the editor for the grid; turns over 4 ms per run: \(closeTurns.joined(separator: " | "))"),
            ]
        }
    }

    /// The two halves of the swap apart, each shown and taken away in a window of its own: the
    /// editor alone (a new session each time, as a double-click makes), and the grid alone on the
    /// same library. The swap costs about the sum of what goes and what comes.
    private static func partsResults(source: ScaleLibrarySource) async -> [BenchResult] {
        let stage = Stage()
        let window = BenchWindow(size: NSSize(width: 1440, height: 900), toolbar: true) { StageView(stage: stage, source: source) }
        await TurnMonitor.shared.settle(quiet: .milliseconds(300))
        var editorIn = TurnSeries("editor-open/editor-alone-in", budget: nil, detail: "EditorView 1440x900 shown in place of nothing; first turn per run")
        var editorOut = TurnSeries("editor-open/editor-alone-out", budget: nil, detail: "EditorView taken away")
        var gridIn = TurnSeries("editor-open/grid-alone-in", budget: nil, detail: "AssetGridView on \(LibraryWindow.photoCount) photos shown in place of nothing")
        var gridOut = TurnSeries("editor-open/grid-alone-out", budget: nil, detail: "AssetGridView taken away")
        var firsts: [String: [Double]] = [:]
        func record(_ name: String, _ series: inout TurnSeries, _ turns: Turns) {
            series.append(turns)
            firsts[name, default: []].append(turns.durations.first ?? 0)
        }
        for _ in 0 ..< runs {
            await record("editor-in", &editorIn, TurnMonitor.shared.measure(quiet: .milliseconds(100)) {
                stage.session = EditorSession(assetID: ScaleLibrarySource.id(300), source: source)
            })
            await TurnMonitor.shared.settle(quiet: .milliseconds(400))
            await record("editor-out", &editorOut, TurnMonitor.shared.measure { stage.session = nil })
            await record("grid-in", &gridIn, TurnMonitor.shared.measure { stage.showsGrid = true })
            await TurnMonitor.shared.settle(quiet: .milliseconds(300))
            await record("grid-out", &gridOut, TurnMonitor.shared.measure { stage.showsGrid = false })
        }
        window.close()
        return [editorIn, editorOut, gridIn, gridOut].flatMap(\.results) + firsts.sorted { $0.key < $1.key }.map { name, samples in
            BenchResult(name: "editor-open/first-turn-\(name)", samples: samples, budget: nil, detail: "first turn of the change")
        }
    }

    /// The turns that did real work, in order, in milliseconds.
    private static func describe(_ turns: Turns) -> String {
        turns.durations.filter { $0 > 4 }.map { String(format: "%.0f", $0) }.joined(separator: " ")
    }
}

/// What the parts' window shows: the editor of `session`, the grid, or nothing.
@Observable
private final class Stage {
    var session: EditorSession?
    var showsGrid = false
}

private struct StageView: View {
    let stage: Stage
    let source: ScaleLibrarySource

    var body: some View {
        ZStack {
            if let session = stage.session {
                EditorView(session: session)
            } else if stage.showsGrid {
                AssetGridView(source: source, selection: .constant([]), onOpen: { _ in })
            } else {
                Color.clear
            }
        }
    }
}
