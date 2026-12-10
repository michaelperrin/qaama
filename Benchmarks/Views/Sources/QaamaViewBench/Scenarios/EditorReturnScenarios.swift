import AppKit
import BenchKit
import Foundation
import LibraryKit
import SwiftUI

/// Back from the editor to the grid where the maintainer's library was when the app was killed in a
/// layout that made every cell (2026-12-10, docs/PLAN.md): the oldest photos first, months of very
/// different sizes, the grid a few hundred photos from the end, three photos deleted there, then a
/// photo opened from the grid and closed.
///
/// Measured: the turn that swaps the editor for the grid, which the photo flying back waits for,
/// and how many cells the grid made anew for it (`GridBuildMeter`), where a screen holds a few
/// dozen. A grid that walks to its place instead of jumping shows as thousands of cells, long
/// before it shows as a turn that never ends.
enum EditorReturnScenarios {
    static let runs = 5
    /// The window and the thumbnails the maintainer had.
    private static let windowSize = NSSize(width: 1800, height: 1052)
    private static let thumbnailSide = 207.25
    /// More cells than this for one return is a grid walking: 20 times what the return makes.
    private static let cellBudget = 6000.0

    static var scenario: Scenario {
        Scenario("editor-return") {
            let side = UserDefaults.standard.object(forKey: GridDisplay.thumbnailSideKey)
            UserDefaults.standard.set(thumbnailSide, forKey: GridDisplay.thumbnailSideKey)
            defer { UserDefaults.standard.set(side, forKey: GridDisplay.thumbnailSideKey) }

            let library = LibraryWindow(unevenMonths: true)
            let source = library.source
            source.query.ascending = true
            _ = await library.open(size: windowSize)
            let row = source.assets.count - 394
            _ = await library.arrive(selection: [], grid: place(at: row, in: source))
            await TurnMonitor.shared.settle(quiet: .milliseconds(400))
            let shown = library.subtitle

            // Photos next to the ones on screen deleted one after the other; the months follow late.
            for _ in 0 ..< 3 {
                _ = await TurnMonitor.shared.measure(quiet: .milliseconds(300)) { source.remove(listedRow: row + 3) }
                try? await Task.sleep(for: .seconds(2))
            }

            let scale = "\(LibraryWindow.photoCount) photos, oldest first, months of 1 to 1,600, row \(row), window \(Int(windowSize.width))x\(Int(windowSize.height))"
            var close = TurnSeries("editor-return/close", budget: nil, detail: "\(scale); Escape, from the editor to the grid, until idle")
            var notified = TurnSeries("editor-return/notification-while-editing", budget: nil,
                                      detail: "\(scale); a change of the Photos library that changed no row, while a photo is open over the grid")
            var cells: [Double] = []
            var subtitles: Set<String> = []
            for _ in 0 ..< runs {
                // Opened on the photo next to the first one on screen, as a double-click does.
                let kept = place(at: row, in: source)
                library.control.listingIsCurrent = false
                await TurnMonitor.shared.settle()
                _ = await TurnMonitor.shared.measure(quiet: .milliseconds(400), timeout: .seconds(10)) {
                    library.control.arrival.expect(LibraryPlace(selection: [], grid: kept, editedAssetID: source.assets[row + 1].id), at: .photos)
                    library.control.listingIsCurrent = true
                }
                // What the grid kept under the editor costs while a photo is edited: Photos tells of
                // a change every second or two while it syncs, and after each edit saved.
                await TurnMonitor.shared.settle(quiet: .milliseconds(300))
                await notified.append(TurnMonitor.shared.measure(quiet: .milliseconds(200)) { source.publish() })
                GridBuildMeter.shared.follow()
                await close.append(TurnMonitor.shared.measure(quiet: .milliseconds(400), timeout: .seconds(60)) {
                    _ = library.window.sendKeyEquivalent("\u{1b}", keyCode: 53)
                })
                cells.append(Double(GridBuildMeter.shared.followed.cells))
                subtitles.insert(library.subtitle)
            }
            // Left open, off screen: see `EditorOpenScenarios`.
            return close.results + notified.results + [
                BenchResult(name: "editor-return/close-cells", samples: cells, budget: cellBudget,
                            detail: "cells the grid made per return, not milliseconds; the grid showed “\(shown)” before, and after: \(subtitles.sorted())"),
            ]
        }
    }

    /// Where the grid is when `row` is the first thumbnail showing whole, under a month's name.
    private static func place(at row: Int, in source: ScaleLibrarySource) -> GridPlace {
        GridPlace(assetID: source.assets[row].id, row: row, top: 130, date: nil)
    }
}
