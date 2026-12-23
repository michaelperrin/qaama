import AppKit

/// The bench's application. It never activates, so no window of its own is ever key, and the photo
/// flying between the grid and the editor needs one to fly over: a scenario lends it.
final class BenchApplication: NSApplication {
    /// The window the app's views take for the key one; it gets no focus from it.
    weak static var lentKeyWindow: NSWindow?

    override var keyWindow: NSWindow? {
        Self.lentKeyWindow ?? super.keyWindow
    }
}
