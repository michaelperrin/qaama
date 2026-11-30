import AppKit
import OSLog

/// Empties the drag pasteboard before the app quits. A photo dragged out of Qaama leaves its file
/// promised there, written by the main actor when asked (`OutgoingPhoto`); on quitting, AppKit asks
/// for every promise still on it from the main thread and waits, so the main actor never runs and
/// the app hung ("Not responding", seen by Michaël after a drag to the Finder; sampled stuck in
/// `CFPasteboardResolveAllPromisedData` under `-[NSApplication terminate:]`). A finished drag needs
/// nothing more from it, and a file not yet taken would be lost with the app anyway.
final class AppTermination: NSObject, NSApplicationDelegate {
    private static let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "AppTermination")

    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        NSPasteboard(name: .drag).clearContents()
        Self.logger.notice("Drag pasteboard cleared before quitting")
        return .terminateNow
    }
}
