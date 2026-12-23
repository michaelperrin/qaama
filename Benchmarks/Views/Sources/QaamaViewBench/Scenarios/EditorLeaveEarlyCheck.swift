import AppKit
import BenchKit
import Foundation
import LibraryKit

/// Checks that a photo whose original doesn't come (iCloud on a poor connection) can be left: the
/// thumbnail that stands in for it, drawn over the window (`PhotoFlightOverlay`), must go with the
/// editor. It once stayed over the grid until the app was quit (Michaël, 2026-12-23).
enum EditorLeaveEarlyCheck {
    enum Failure: LocalizedError {
        case notOpened
        case stillCovered(after: String)

        var errorDescription: String? {
            switch self {
            case .notOpened: "The double-click opened no photo"
            case let .stillCovered(moment): "The photo left while \(moment) stayed over the grid"
            }
        }
    }

    static var scenario: Scenario {
        Scenario("editor-leave-early") {
            let library = LibraryWindow()
            library.source.withholdsOriginals = true
            _ = await library.open()
            await TurnMonitor.shared.settle(quiet: .milliseconds(400))
            BenchApplication.lentKeyWindow = library.window.window
            defer { BenchApplication.lentKeyWindow = nil }

            // Left as the photo flies in, then once the indicator is over it.
            for (name, wait) in [("in flight", Duration.milliseconds(60)), ("waiting", .milliseconds(1800))] {
                doubleClick(in: library)
                try? await Task.sleep(for: wait)
                guard isCovered(library) else { throw Failure.notOpened }
                _ = library.window.sendKeyEquivalent("\u{1b}", keyCode: 53)
                try? await Task.sleep(for: .milliseconds(1500))
                guard !isCovered(library) else { throw Failure.stillCovered(after: name) }
            }
            return []
        }
    }

    /// The flying photo's window is the only child the library's window has.
    private static func isCovered(_ library: LibraryWindow) -> Bool {
        library.window.window.childWindows?.isEmpty == false
    }

    /// A double-click on a photo in the middle of the grid.
    private static func doubleClick(in library: LibraryWindow) {
        let window = library.window.window
        guard let grid = library.gridScrollView else { return }
        let frame = grid.convert(grid.bounds, to: nil)
        let point = NSPoint(x: frame.midX, y: frame.midY)
        for click in 1 ... 2 {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                     windowNumber: window.windowNumber, context: nil, eventNumber: click, clickCount: click, pressure: 1)
                else { continue }
                window.sendEvent(event)
            }
        }
    }
}
