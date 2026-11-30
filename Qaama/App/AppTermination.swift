import AppKit
import EditorKit
import OSLog

/// What the app finishes before it quits.
///
/// The drag pasteboard is emptied. A photo dragged out of Qaama leaves its file promised there,
/// written by the main actor when asked (`OutgoingPhoto`); on quitting, AppKit asks for every
/// promise still on it from the main thread and waits, so the main actor never runs and the app
/// hung ("Not responding", seen by Michaël after a drag to the Finder; sampled stuck in
/// `CFPasteboardResolveAllPromisedData` under `-[NSApplication terminate:]`). A finished drag needs
/// nothing more from it, and a file not yet taken would be lost with the app anyway.
///
/// The editor's last changes are written (`EditorSaves`): a change is saved a moment after it is
/// made, and a photo of the Photos library takes a full render. The app quits once they are, or
/// after `saveTimeout` if a save hangs (an original still coming from iCloud).
final class AppTermination: NSObject, NSApplicationDelegate {
    private static let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "AppTermination")
    private static let saveTimeout: Duration = .seconds(20)

    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        NSPasteboard(name: .drag).clearContents()
        Self.logger.notice("Drag pasteboard cleared before quitting")
        let saves = EditorSaves.shared
        guard saves.hasPending else { return .terminateNow }

        Self.logger.notice("Quitting once the editor's last changes are saved")
        var replied = false
        let reply = { (reason: String) in
            guard !replied else { return }
            replied = true
            Self.logger.notice("Quitting: \(reason, privacy: .public)")
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        // While AppKit waits for the reply, the main run loop still drains the main queue, so the
        // main actor runs the saves and their PhotoKit callbacks.
        Task {
            await saves.saveAll()
            reply("edits saved")
        }
        Task {
            try? await Task.sleep(for: Self.saveTimeout)
            reply("saving took too long")
        }
        return .terminateLater
    }
}
