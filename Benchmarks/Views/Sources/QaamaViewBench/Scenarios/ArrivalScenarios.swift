import AppKit
import BenchKit
import Foundation
import LibraryKit
import SwiftUI

/// The grid and the months of a library that reads them after its rows, as the Photos library
/// publishes them: the rows at once, the months of the first thousand with them, every month a
/// second and a half later.
///
/// A grid opened on a place kept from the last launch goes there before the months are in, and
/// must still show the same photos once they are: the names of some 200 months then come in
/// above, and the same offset would show photos hundreds of rows away (seen 2026-12-10: 800 rows
/// at each launch). And a grid already in place must stay there when the library lists again.
enum ArrivalScenarios {
    static var scenario: Scenario {
        Scenario("arrival") {
            var drifts: [Double] = []
            var seen: [String] = []
            var arrive = TurnSeries("arrival/kept-place", budget: nil, detail: "\(LibraryWindow.photoCount) photos, months read 1.5 s after the rows; the window opened on a place kept, until idle")
            for row in [61267, 30011, 5003] {
                // A launch: the library lists, months late, and the window opens on its place meanwhile.
                let library = LibraryWindow(unevenMonths: true)
                let source = library.source
                source.readsDatesLate = true
                source.query.ascending = true
                source.publish()
                let place = GridPlace(assetID: source.assets[row].id, row: row, top: 130, date: nil)
                library.control.arrival.expect(LibraryPlace(selection: [], grid: place), at: .photos)
                await arrive.append(library.open(size: NSSize(width: 1400, height: 1052)))
                let before = dates(in: library.subtitle)
                try? await Task.sleep(for: .seconds(2.2))
                await TurnMonitor.shared.settle(quiet: .milliseconds(300))
                let after = dates(in: library.subtitle)
                drifts.append(firstDay(of: before) == firstDay(of: after) ? 0 : 1)
                seen.append("row \(row): “\(before)” then “\(after)”")
                library.close()
                await TurnMonitor.shared.settle()
            }
            let relisted = await relistNearTheEnd()
            let searched = await newQueryFarDown()
            let whole = await shownWhole()
            return arrive.results + relisted + searched + whole + [
                BenchResult(name: "arrival/kept-place-moved", samples: drifts, budget: 0.5,
                            detail: "1 when the first photo on screen is of another day once the months are in, not milliseconds; \(seen.joined(separator: "; "))"),
            ]
        }
    }

    /// The library listed again under a grid a few hundred photos from its end, where the
    /// maintainer's was when the app was killed (2026-12-10): the months go, in one section of
    /// 73,000 rows, and come back. Left to itself the lazy grid laid that whole section out to
    /// find where it was, every time; it must stay on its photos, for a few hundred cells.
    private static func relistNearTheEnd() async -> [BenchResult] {
        let library = LibraryWindow(unevenMonths: true)
        let source = library.source
        source.query.ascending = true
        _ = await library.open(size: NSSize(width: 1400, height: 1052))
        let row = source.assets.count - 394
        _ = await library.arrive(selection: [], grid: GridPlace(assetID: source.assets[row].id, row: row, top: 130, date: nil))
        await TurnMonitor.shared.settle(quiet: .milliseconds(500))
        source.readsDatesLate = true
        var relist = TurnSeries("arrival/relisted-near-the-end", budget: nil,
                                detail: "\(LibraryWindow.photoCount) photos, the grid \(source.assets.count - row) rows from the end; listed again, months 1.5 s late, until idle")
        var cells: [Double] = []
        var moved: [Double] = []
        var seen: [String] = []
        for _ in 0 ..< 3 {
            let before = dates(in: library.subtitle)
            GridBuildMeter.shared.follow()
            await relist.append(TurnMonitor.shared.measure(quiet: .milliseconds(2200), timeout: .seconds(60)) { source.publish() })
            let after = dates(in: library.subtitle)
            cells.append(Double(GridBuildMeter.shared.followed.cells))
            moved.append(firstDay(of: before) == firstDay(of: after) ? 0 : 1)
            seen.append("“\(before)” then “\(after)”")
        }
        library.close()
        await TurnMonitor.shared.settle()
        return relist.results + [
            BenchResult(name: "arrival/relisted-near-the-end-cells", samples: cells, budget: 6000,
                        detail: "cells the grid made while the months went and came back, not milliseconds"),
            BenchResult(name: "arrival/relisted-near-the-end-moved", samples: moved, budget: 0.5,
                        detail: "1 when the first photo on screen is of another day afterwards, not milliseconds; \(seen.joined(separator: "; "))"),
        ]
    }

    /// Another query (a search) asked for while the grid is far down a library listed newest
    /// first: the new listing opens at its start, as any listing does, whatever the offset was.
    private static func newQueryFarDown() async -> [BenchResult] {
        let library = LibraryWindow(unevenMonths: true)
        let source = library.source
        _ = await library.open(size: NSSize(width: 1400, height: 1052))
        await TurnMonitor.shared.settle(quiet: .milliseconds(500))
        // Where a library opens: the top of its listing.
        let top = library.gridScrollView?.contentView.bounds.minY ?? 0
        let row = source.assets.count - 394
        _ = await library.arrive(selection: [], grid: GridPlace(assetID: source.assets[row].id, row: row, top: 130, date: nil))
        await TurnMonitor.shared.settle(quiet: .milliseconds(500))
        let before = dates(in: library.subtitle)
        source.readsDatesLate = true
        GridBuildMeter.shared.follow()
        var search = TurnSeries("arrival/new-query-far-down", budget: nil,
                                detail: "\(LibraryWindow.photoCount) photos newest first, the grid \(source.assets.count - row) rows from the end; a search typed, until idle")
        await search.append(TurnMonitor.shared.measure(quiet: .milliseconds(2200), timeout: .seconds(60)) { source.query.searchText = "a" })
        let after = dates(in: library.subtitle)
        let scrolled = (library.gridScrollView?.contentView.bounds.minY ?? .infinity) - top
        library.close()
        await TurnMonitor.shared.settle()
        return search.results + [
            BenchResult(name: "arrival/new-query-far-down-cells", samples: [Double(GridBuildMeter.shared.followed.cells)], budget: 6000,
                        detail: "cells the grid made for the new listing, not milliseconds"),
            // Within the grid's own margin: a grid sent to its top edge sits 12 points from where a
            // library opens (seen here, not looked into).
            BenchResult(name: "arrival/new-query-far-down-offset", samples: [abs(scrolled)], budget: 20,
                        detail: "how far the grid is afterwards from where the library opened, in points, not milliseconds; it showed “\(before)”, then “\(after)”"),
        ]
    }

    /// Show in All Photos from the library filtered, then Back: the grid must be around the photo
    /// among all the others, where it would be had it been sent there without any filter, then back
    /// where it was among the filtered ones. Rows of the two listings are nothing alike, and the
    /// new one comes a moment after the query, its months later still.
    private static func shownWhole() async -> [BenchResult] {
        let library = LibraryWindow(unevenMonths: true)
        let source = library.source
        _ = await library.open(size: NSSize(width: 1400, height: 1052))
        let row = 40000
        let id = source.assets[row].id
        let target = GridPlace(assetID: id, row: row, top: nil)
        _ = await library.arrive(selection: [], grid: target)
        await TurnMonitor.shared.settle(quiet: .milliseconds(500))
        let expected = dates(in: library.subtitle)

        source.query.filters.rating = RatingFilter(.atLeast, 4)
        let narrowing = LibraryFilterPanels().narrowing(of: source)
        let kept = GridPlace(assetID: source.assets[row / 10].id, row: row / 10, top: 130)
        _ = await library.arrive(selection: [id], grid: kept)
        await TurnMonitor.shared.settle(quiet: .milliseconds(500))
        let filtered = dates(in: library.subtitle)

        source.readsDatesLate = true
        var there = TurnSeries("arrival/shown-whole", budget: nil, detail: "a photo of 7,400 filtered ones shown among all \(LibraryWindow.photoCount), until idle")
        var back = TurnSeries("arrival/shown-whole-back", budget: nil, detail: "Back to the filtered ones, until idle")
        var moved: [Double] = []
        var cells: [Double] = []
        var seen: [String] = []
        for _ in 0 ..< 3 {
            GridBuildMeter.shared.follow()
            await there.append(library.arrive(LibraryPlace(selection: [id], grid: GridPlace(assetID: id, row: 0, top: nil), listing: .whole(showingPairedJPEGs: false)),
                                              quiet: .milliseconds(1800)))
            let whole = dates(in: library.subtitle)
            await back.append(library.arrive(LibraryPlace(selection: [id], grid: kept, listing: .narrowed(narrowing)), quiet: .milliseconds(1800)))
            let returned = dates(in: library.subtitle)
            cells.append(Double(GridBuildMeter.shared.followed.cells))
            moved.append(whole == expected && returned == filtered ? 0 : 1)
            seen.append("“\(whole)” then “\(returned)”")
        }
        library.close()
        await TurnMonitor.shared.settle()
        return there.results + back.results + [
            BenchResult(name: "arrival/shown-whole-cells", samples: cells, budget: 6000, detail: "cells the grid made there and back, not milliseconds"),
            BenchResult(name: "arrival/shown-whole-moved", samples: moved, budget: 0.5,
                        detail: "1 when the grid isn't on “\(expected)” then on “\(filtered)”, not milliseconds; \(seen.joined(separator: "; "))"),
        ]
    }

    /// The day of the first photo on screen: where the grid is. The last one also depends on how
    /// many rows fit under it, which the months' names change.
    private static func firstDay(of dates: String) -> String {
        String(dates.split(separator: "–").first ?? "").trimmingCharacters(in: .whitespaces)
    }

    /// The dates on screen, as the window's subtitle starts with them.
    private static func dates(in subtitle: String) -> String {
        String(subtitle.split(separator: "·").first ?? "").trimmingCharacters(in: .whitespaces)
    }
}
