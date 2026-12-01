import AppKit
import BenchKit
import Foundation
import LibraryKit
import Observation
import SwiftUI

/// The grid alone (`AssetGridView`), without the library window around it (toolbar, Info
/// inspector, `LibraryContentView`'s commands): what of the window's cost is the grid's own.
/// Its selection is a binding the bench holds, so no handover is needed.
enum GridOnlyScenarios {
    static var scenario: Scenario {
        Scenario("grid-only") {
            var results: [BenchResult] = []
            let scale = "\(LibraryWindow.photoCount) photos over \(LibraryWindow.monthCount) months, AssetGridView alone"
            let middle = GridScenarios.middle
            let source = ScaleLibrarySource(count: LibraryWindow.photoCount, months: LibraryWindow.monthCount)
            let state = GridOnlyState()
            let place = GridPlaceKeeper()
            var window: BenchWindow!
            _ = await TurnMonitor.shared.measure(quiet: .milliseconds(300), timeout: .seconds(20)) {
                window = BenchWindow(size: NSSize(width: 1160, height: 900)) {
                    GridOnlyRoot(source: source, state: state, navigator: TimelineNavigator(), place: place)
                }
            }
            defer { window.close() }
            _ = await TurnMonitor.shared.measure { place.pending = GridPlace(assetID: ScaleLibrarySource.id(middle), row: middle, top: nil, date: nil) }

            var selectOne = TurnSeries("grid-only/select-one", detail: "\(scale); a single photo selected in the middle, then another")
            for index in 0 ..< 10 {
                await selectOne.append(TurnMonitor.shared.measure { state.selection = [ScaleLibrarySource.id(middle + index)] })
            }
            results += selectOne.results

            var clear = TurnSeries("grid-only/clear-selection", detail: "\(scale); Escape with one photo selected in the middle")
            for index in 0 ..< 6 {
                _ = await TurnMonitor.shared.measure { state.selection = [ScaleLibrarySource.id(middle + index)] }
                await clear.append(TurnMonitor.shared.measure { window.sendKeyEquivalent("\u{1b}", keyCode: 53) })
                guard state.selection.isEmpty else {
                    print("grid-only/clear-selection: Escape not handled")
                    break
                }
            }
            if clear.runs.count == 6 {
                results += clear.results
            }
            _ = await TurnMonitor.shared.measure { state.selection = [ScaleLibrarySource.id(middle)] }

            var notify = TurnSeries("grid-only/source-unchanged", detail: "\(scale); new collection and timeline, same rows, one photo selected")
            for _ in 0 ..< 10 {
                await notify.append(TurnMonitor.shared.measure { source.publish() })
            }
            results += notify.results

            var menu = TurnSeries("grid-only/menu-closed", detail: "\(scale); NSMenu.didEndTrackingNotification")
            for _ in 0 ..< 10 {
                await menu.append(TurnMonitor.shared.measure {
                    NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: NSMenu())
                })
            }
            results += menu.results

            var selectAll = TurnSeries("grid-only/select-all", detail: "\(scale); ⌘A")
            for index in 0 ..< 3 {
                await selectAll.append(TurnMonitor.shared.measure { window.sendKeyEquivalent("a", keyCode: 0, modifiers: .command) })
                guard state.selection.count == LibraryWindow.photoCount else {
                    print("grid-only/select-all: ⌘A not handled")
                    break
                }
                _ = await TurnMonitor.shared.measure { state.selection = [ScaleLibrarySource.id(middle + index)] }
            }
            if selectAll.runs.count == 3 {
                results += selectAll.results
            }

            // The Info inspector alone, on the same library, for its share of a selection change.
            let info = GridOnlyState()
            let infoWindow = BenchWindow(size: NSSize(width: EditorInspector.width, height: 900)) { InfoOnlyRoot(source: source, state: info) }
            defer { infoWindow.close() }
            await TurnMonitor.shared.settle(quiet: .milliseconds(300))
            var infoSelect = TurnSeries("info-only/select-one", detail: "LibraryInspector alone, 280x900; one photo selected, then another")
            for index in 0 ..< 10 {
                await infoSelect.append(TurnMonitor.shared.measure(quiet: .milliseconds(150)) { info.selection = [ScaleLibrarySource.id(middle + index)] })
            }
            results += infoSelect.results
            var infoFifty = TurnSeries("info-only/select-50", detail: "LibraryInspector alone, 280x900; 50 photos selected, then 50 others")
            for index in 0 ..< 6 {
                let first = middle + (index % 2) * 50
                await infoFifty.append(TurnMonitor.shared.measure(quiet: .milliseconds(150)) {
                    info.selection = Set((first ..< first + 50).map(ScaleLibrarySource.id))
                })
            }
            results += infoFifty.results
            return results
        }
    }
}

@Observable
final class GridOnlyState {
    var selection: Set<LibraryAsset.ID> = []
}

private struct GridOnlyRoot: View {
    let source: ScaleLibrarySource
    @Bindable var state: GridOnlyState
    let navigator: TimelineNavigator
    let place: GridPlaceKeeper

    var body: some View {
        AssetGridView(source: source, selection: $state.selection, onOpen: { _ in }, navigator: navigator, place: place)
    }
}

private struct InfoOnlyRoot: View {
    let source: ScaleLibrarySource
    let state: GridOnlyState

    var body: some View {
        LibraryInspector(source: source, selection: state.selection)
    }
}
