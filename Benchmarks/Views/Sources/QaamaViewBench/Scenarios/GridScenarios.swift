import AppKit
import BenchKit
import EditorKit
import Foundation
import LibraryKit
import SwiftUI

/// The grid of a 74,000-photo library over 237 months, in the library window: what each common
/// action costs the main thread, measured as its longest run-loop turn (a hitch) and the time
/// spent in turns over a frame.
enum GridScenarios {
    static let middle = LibraryWindow.photoCount / 2

    static var scenario: Scenario {
        Scenario("grid") {
            var results: [BenchResult] = []
            let scale = "\(LibraryWindow.photoCount) photos over \(LibraryWindow.monthCount) months"

            // First display: a new window each time.
            var first = TurnSeries("grid/first-display", budget: nil, detail: "\(scale); window 1440x900 until idle")
            for _ in 0 ..< 3 {
                let library = LibraryWindow()
                await first.append(library.open())
                library.close()
                await TurnMonitor.shared.settle()
            }
            results += first.results

            let library = LibraryWindow()
            _ = await library.open()
            defer { library.close() }

            // Jumps between the top and the middle, as Back or Go to Month… do.
            var jump = TurnSeries("grid/jump-to-middle", detail: "\(scale); scrollPosition to row \(middle) and back to 0, the app's own path")
            for index in 0 ..< 6 {
                let row = index.isMultiple(of: 2) ? middle : 0
                await jump.append(library.arrive(selection: [], grid: GridPlace(assetID: ScaleLibrarySource.id(row), row: row, top: nil, date: nil)))
            }
            // Left in the middle, where selecting cost the most (docs/PLAN.md).
            _ = await library.arrive(selection: [], grid: GridPlace(assetID: ScaleLibrarySource.id(middle), row: middle, top: nil, date: nil))
            let shown = library.subtitle
            jump.detail += "; ended on “\(shown)”"
            results += jump.results

            // Scrolling in the middle, a trackpad's steps one frame apart.
            if let scrollView = library.gridScrollView {
                let clip = scrollView.contentView
                var steps: [Double] = []
                let turns = await TurnMonitor.shared.measureFrames(60, interval: .milliseconds(16)) { _ in
                    clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: clip.bounds.origin.y + 40))
                    scrollView.reflectScrolledClipView(clip)
                }
                steps = turns.durations.filter { $0 > 1 }
                results.append(BenchResult(name: "grid/scroll-60-frames", samples: steps.isEmpty ? [0] : steps, budget: 16,
                                           detail: "\(scale); 60 steps of 40 pt at 60 Hz from the middle; every main-thread turn over 1 ms; busy \(String(format: "%.0f", turns.busy)) ms"))
            } else {
                print("grid/scroll: no scroll view found")
            }

            // One photo selected, then another, near the middle.
            var selectOne = TurnSeries("grid/select-one", detail: "\(scale); a single photo selected in the middle of the grid, then another")
            for index in 0 ..< 10 {
                await selectOne.append(library.arrive(selection: [ScaleLibrarySource.id(middle + index)]))
            }
            results += selectOne.results

            // The handover alone, the selection left as it is: what the two lines above owe to the
            // way the bench sets the selection rather than to the selection.
            var handover = TurnSeries("grid/handover-unchanged", detail: "\(scale); the same photo handed over again (the bench's own cost)")
            for _ in 0 ..< 10 {
                await handover.append(library.arrive(selection: [ScaleLibrarySource.id(middle + 9)]))
            }
            results += handover.results

            // Escape, through the window's key equivalent: a selection change with no handover.
            var clear = TurnSeries("grid/clear-selection", detail: "\(scale); Escape with one photo selected in the middle")
            for index in 0 ..< 6 {
                _ = await library.arrive(selection: [ScaleLibrarySource.id(middle + index)])
                var handled = false
                await clear.append(TurnMonitor.shared.measure { handled = library.window.sendKeyEquivalent("\u{1b}", keyCode: 53) })
                if !handled || library.subtitle.contains("selected") {
                    print("grid/clear-selection: Escape not handled (\(handled), subtitle “\(library.subtitle)”)")
                    break
                }
            }
            if clear.runs.count == 6 {
                results += clear.results
            }
            _ = await library.arrive(selection: [ScaleLibrarySource.id(middle + 9)])

            // A menu closing: every visible cell is given a new `menuGeneration`.
            var menu = TurnSeries("grid/menu-closed", detail: "\(scale); NSMenu.didEndTrackingNotification with one photo selected")
            for _ in 0 ..< 10 {
                await menu.append(TurnMonitor.shared.measure {
                    NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: NSMenu())
                })
            }
            results += menu.results

            // A change notification of the library that changed nothing.
            var notify = TurnSeries("grid/source-unchanged", detail: "\(scale); new collection and timeline, same rows, one photo selected")
            for _ in 0 ..< 10 {
                await notify.append(TurnMonitor.shared.measure { library.source.publish() })
            }
            results += notify.results

            // ⌘A, through the window's key equivalent like the menu bar's, then back to one photo.
            var selectAll = TurnSeries("grid/select-all", detail: "\(scale); ⌘A, which builds Set(source.assets.map(\\.id))")
            var oneAfterAll = TurnSeries("grid/select-one-after-all", detail: "\(scale); from every photo selected to one")
            var reached = true
            for index in 0 ..< 3 {
                var handled = false
                await selectAll.append(TurnMonitor.shared.measure {
                    handled = library.window.sendKeyEquivalent("a", keyCode: 0, modifiers: .command)
                })
                if !handled || !library.subtitle.contains("\(LibraryWindow.photoCount) selected") {
                    reached = false
                    print("grid/select-all: ⌘A not handled (\(handled), subtitle “\(library.subtitle)”)")
                    break
                }
                await oneAfterAll.append(library.arrive(selection: [ScaleLibrarySource.id(middle + index)]))
            }
            if reached {
                results += selectAll.results + oneAfterAll.results
            }
            // The cost of the expression alone, for comparison.
            results.append(Bench.measure("grid/select-all-set-only", iterations: 5, warmup: 1,
                                         detail: "\(scale); Set(source.assets.map(\\.id)) alone, no view")
            { _ in
                _ = Set(library.source.assets.map(\.id))
                })
            // What `source-unchanged` owes to the bench's own notification (the months of 74,000
            // photos built again), on a library no view shows.
            let unshown = ScaleLibrarySource(count: LibraryWindow.photoCount, months: LibraryWindow.monthCount)
            results.append(Bench.measure("grid/source-publish-only", iterations: 5, warmup: 1,
                                         detail: "\(scale); ScaleLibrarySource.publish() alone, no view")
            { _ in
                unshown.publish()
                })

            // The sidebar hidden and shown: only runs on screen (the system's animation).
            _ = await library.arrive(selection: [ScaleLibrarySource.id(middle)])
            if let split = library.splitViewController {
                library.window.putOnScreenInvisibly()
                await TurnMonitor.shared.settle(quiet: .milliseconds(300))
                var sidebar = TurnSeries("grid/toggle-sidebar", detail: "\(scale); toggleSidebar, window on screen at alpha 0.01, until the animation ends")
                for _ in 0 ..< 6 {
                    await sidebar.append(TurnMonitor.shared.measure(quiet: .milliseconds(200)) { split.toggleSidebar(nil) })
                }
                library.window.putOffScreen()
                results += sidebar.results
            } else {
                print("grid/toggle-sidebar: no split view controller found")
            }
            return results
        }
    }
}
