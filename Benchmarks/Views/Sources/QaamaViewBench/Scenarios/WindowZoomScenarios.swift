import AppKit
import BenchKit
import Foundation
import LibraryKit
import SwiftUI

/// The library window zoomed and zoomed back (a double click in its title bar), on the grid of a
/// 74,000-photo library: how many frames the animation is made of, the longest wait between two
/// of them, and what is left to do once the window has its frame.
///
/// AppKit animates a zoom inside `zoom(_:)`, which only returns once the window has its new
/// frame: the whole animation is one turn of the run loop. What tells whether it stutters is the
/// time between two of its steps (`NSWindow.didResizeNotification`), which the display paces: on a
/// 60 Hz screen a step can't come sooner than 16.7 ms after the one before.
///
/// Measured at three places: where the grid is scrolled changes what a new width costs. At the top
/// nothing has to be kept in place; further down the same offset shows other photos at another
/// width, and the grid goes back to the ones it showed.
enum WindowZoomScenarios {
    static let smallSize = NSSize(width: 1100, height: 700)

    static var scenario: Scenario {
        Scenario("window-zoom") {
            var results: [BenchResult] = []
            let scale = "\(LibraryWindow.photoCount) photos over \(LibraryWindow.monthCount) months"
            for (place, row) in [("top", 0), ("middle", GridScenarios.middle), ("end", LibraryWindow.photoCount - 1)] {
                let library = LibraryWindow()
                _ = await library.open(size: smallSize)
                _ = await library.arrive(selection: [], grid: GridPlace(assetID: ScaleLibrarySource.id(row), row: row, top: nil, date: nil))
                library.window.putOnScreenInvisibly()
                await TurnMonitor.shared.settle(quiet: .milliseconds(300))
                let window = library.window.window
                let recorder = ResizeRecorder(window: window)

                var steps: [String: [Double]] = [:]
                var worst: [String: [Double]] = [:]
                var after: [String: [Double]] = [:]
                var shown: [String: String] = [:]
                var zoomed = window.frame.size
                for run in 0 ..< 6 {
                    let direction = run.isMultiple(of: 2) ? "in" : "out"
                    recorder.reset()
                    let start = TurnMonitor.now
                    let turns = await TurnMonitor.shared.measure(quiet: .milliseconds(300)) { window.zoom(nil) }
                    let gaps = recorder.gaps(from: start)
                    steps[direction, default: []].append(Double(gaps.count))
                    worst[direction, default: []].append(gaps.max() ?? 0)
                    after[direction, default: []].append(Self.settling(turns, animation: recorder.duration(from: start)))
                    shown[direction] = library.subtitle
                    if direction == "in" {
                        zoomed = window.frame.size
                    }
                }
                recorder.stop()

                // The same two frames without the animation, as Reduce Motion gives them.
                let origin = window.frame.origin
                for run in 0 ..< 6 {
                    let size = run.isMultiple(of: 2) ? zoomed : smallSize
                    let turns = await TurnMonitor.shared.measure(quiet: .milliseconds(300)) { window.setFrame(NSRect(origin: origin, size: size), display: true) }
                    after[run.isMultiple(of: 2) ? "instant-in" : "instant-out", default: []].append(turns.long)
                }
                library.window.putOffScreen()
                library.close()
                await TurnMonitor.shared.settle()

                let sizes = "\(Int(smallSize.width))x\(Int(smallSize.height)) and \(Int(zoomed.width))x\(Int(zoomed.height))"
                for direction in ["in", "out"] {
                    let detail = "\(scale); grid at its \(place), zoom(nil) \(direction) between \(sizes), window on screen at alpha 0.01"
                    results.append(BenchResult(name: "window-zoom/\(place)-\(direction).worst-step", samples: worst[direction] ?? [],
                                               detail: "\(detail); longest time between two steps of the animation"))
                    results.append(BenchResult(name: "window-zoom/\(place)-\(direction).steps", samples: steps[direction] ?? [],
                                               detail: "\(detail); steps of the animation, a number and not a time: more is smoother"))
                    results.append(BenchResult(name: "window-zoom/\(place)-\(direction).after", samples: after[direction] ?? [],
                                               detail: "\(detail); main thread busy once the window has its frame; then shows “\(shown[direction] ?? "")”"))
                    results.append(BenchResult(name: "window-zoom/\(place)-instant-\(direction)", samples: after["instant-\(direction)"] ?? [],
                                               detail: "\(scale); grid at its \(place), setFrame \(direction) between \(sizes) without animation; time in turns over \(Int(TurnMonitor.longTurn)) ms"))
                }
            }
            return results
        }
    }

    /// How long the main thread stays busy once the window has its frame: the turn `zoom(_:)` ran in
    /// goes on after the animation, with the rows made at the new size, and the long turns after it.
    private static func settling(_ turns: Turns, animation: Double) -> Double {
        max((turns.durations.first ?? 0) - animation, 0) + turns.durations.dropFirst().filter { $0 > TurnMonitor.longTurn }.reduce(0, +)
    }
}

/// When a window was resized, step by step.
private final class ResizeRecorder {
    private var times: [UInt64] = []
    private var observer: NSObjectProtocol?

    init(window: NSWindow) {
        observer = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: nil) { [unowned self] _ in
            MainActor.assumeIsolated { times.append(TurnMonitor.now) }
        }
    }

    func reset() {
        times = []
    }

    func stop() {
        observer.map(NotificationCenter.default.removeObserver)
        observer = nil
    }

    /// The time between two steps, the first one counted from `start`, in milliseconds.
    func gaps(from start: UInt64) -> [Double] {
        zip([start] + times, times).map { Double($1 - $0) / 1e6 }
    }

    /// From `start` to the last step, in milliseconds.
    func duration(from start: UInt64) -> Double {
        times.last.map { Double($0 - start) / 1e6 } ?? 0
    }
}
