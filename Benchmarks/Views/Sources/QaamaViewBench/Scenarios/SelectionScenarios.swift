import BenchKit
import EditorKit
import Foundation
import LibraryKit

/// What the selection costs each update of the library window once it holds the most photos the
/// Info panel details (`AssetInfoModel.selectionLimit`, 50): the audit found the same selection
/// read four or five times per update, and `OutgoingPhoto` built for all of it twice (the toolbar's
/// Share button, the Share command). Compared with one photo selected, in the same window.
enum SelectionScenarios {
    static let limit = AssetInfoModel.selectionLimit

    static var scenario: Scenario {
        Scenario("selection") {
            var results: [BenchResult] = []
            let scale = "\(LibraryWindow.photoCount) photos"
            let middle = GridScenarios.middle
            let library = LibraryWindow()
            _ = await library.open()
            defer { library.close() }
            _ = await library.arrive(selection: [], grid: GridPlace(assetID: ScaleLibrarySource.id(middle), row: middle, top: nil, date: nil))

            let fifty = Set((0 ..< limit).map { ScaleLibrarySource.id(middle + $0) })
            for (count, selection) in [(1, Set([ScaleLibrarySource.id(middle)])), (limit, fifty)] {
                _ = await library.arrive(selection: selection)
                var notify = TurnSeries("selection/source-unchanged-\(count)", detail: "\(scale); \(count) selected; a library notification that changed nothing")
                for _ in 0 ..< 10 {
                    await notify.append(TurnMonitor.shared.measure { library.source.publish() })
                }
                results += notify.results
            }

            // The selection itself changing by one photo, around 50.
            var change = TurnSeries("selection/change-around-\(limit)", detail: "\(scale); \(limit) then \(limit + 1) photos selected in turn")
            for index in 0 ..< 10 {
                var selection = fifty
                if index.isMultiple(of: 2) {
                    selection.insert(ScaleLibrarySource.id(middle + limit))
                }
                await change.append(library.arrive(selection: selection))
            }
            results += change.results

            // The pieces on their own, without views.
            let source = library.source
            results.append(Bench.measure("selection/outgoing-photos-\(limit)", iterations: 50, detail: "OutgoingPhoto.make for \(limit) photos, no view") { _ in
                _ = fifty.map { OutgoingPhoto.make(id: $0, in: source) }
            })
            let everything = Set(source.assets.map(\.id))
            results.append(Bench.measure("selection/outgoing-photos-all", iterations: 5, warmup: 1,
                                         detail: "OutgoingPhoto.make for every one of \(everything.count) photos (after ⌘A), no view; the window does it twice per update")
            { _ in
                _ = everything.map { OutgoingPhoto.make(id: $0, in: source) }
                })
            results.append(Bench.measure("selection/lookups-\(limit)x5", iterations: 50, detail: "source.asset(id:) for \(limit) photos, five times, no view") { _ in
                for _ in 0 ..< 5 {
                    _ = fifty.compactMap { source.asset(id: $0) }
                }
            })
            return results
        }
    }
}
