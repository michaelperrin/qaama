import AppKit
import BenchKit
import Foundation
import LibraryKit
import SwiftUI

/// The order of a 74,000-photo library turned to the newest last, as Settings does, in the
/// library window: the grid goes to its end, where the newest photos now are. Once with the months
/// all known, once with those of the first rows only, as the Photos library publishes them for a
/// new listing (the end is then in one pending section of 73,000 rows).
enum OrderScenarios {
    static var scenario: Scenario {
        Scenario("order") {
            var results: [BenchResult] = []
            let scale = "\(LibraryWindow.photoCount) photos over \(LibraryWindow.monthCount) months"
            for late in [false, true] {
                let name = late ? "order/newest-last-dates-late" : "order/newest-last"
                let library = LibraryWindow()
                library.source.readsDatesLate = late
                _ = await library.open()
                var flip = TurnSeries(name, budget: nil, detail: "\(scale); order turned to the newest last, then back")
                for index in 0 ..< 4 {
                    await flip.append(TurnMonitor.shared.measure(quiet: .milliseconds(300), timeout: .seconds(20)) {
                        library.source.query.ascending = index.isMultiple(of: 2)
                    })
                    await TurnMonitor.shared.settle(quiet: .milliseconds(300), timeout: .seconds(5))
                    let clip = library.gridScrollView?.contentView
                    let bottom = clip.map { ($0.documentView?.frame.height ?? 0) - $0.bounds.maxY } ?? -1
                    flip.detail += "; \(index.isMultiple(of: 2) ? "last" : "first"): “\(library.subtitle)”, \(Int(bottom)) pt from the bottom"
                }
                results += flip.results
                library.close()
                await TurnMonitor.shared.settle()
            }
            return results
        }
    }
}
