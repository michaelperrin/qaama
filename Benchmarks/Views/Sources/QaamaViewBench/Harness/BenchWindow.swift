import AppKit
import SwiftUI

/// A window for the app's views that never shows nor takes the focus: off screen, in an app without
/// a Dock icon that never activates. The maintainer works meanwhile.
///
/// Off screen takes more than an origin: a window ordered in is brought back onto a screen, opaque
/// and in front of the other apps' windows, whatever `orderBack` says (seen on macOS 27.2,
/// 2026-12-10, with a watcher of the window server's list). AppKit does it to any window
/// (`constrainFrameRect`, which `UnconstrainedWindow` refuses), and the window of the library's
/// views is moved even so, which `init` places again. The window is also nearly transparent and
/// lets clicks through wherever it is, should a later system move it again; `init` then says so
/// on the standard error.
final class BenchWindow {
    static let offScreen = NSPoint(x: -20000, y: -20000)
    /// Shows nothing, and the system's animations still run in a window that is on a screen.
    static let invisibleAlpha: CGFloat = 0.01

    let window: NSWindow

    init(size: NSSize, toolbar: Bool = false, @ViewBuilder content: () -> some View) {
        let controller = NSHostingController(rootView: AnyView(content().frame(maxWidth: .infinity, maxHeight: .infinity)))
        // Toolbars, titles and inspectors of the SwiftUI views reach the window.
        controller.sceneBridgingOptions = [.all]
        var style: NSWindow.StyleMask = [.titled, .resizable, .closable, .miniaturizable]
        if toolbar {
            style.insert(.fullSizeContentView)
        }
        window = UnconstrainedWindow(contentRect: NSRect(origin: Self.offScreen, size: size), styleMask: style, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = Self.invisibleAlpha
        window.ignoresMouseEvents = true
        // No window scaling up or fading out on the maintainer's screen, should it get there.
        window.animationBehavior = .none
        window.contentViewController = controller
        window.setContentSize(size)
        window.setFrameOrigin(Self.offScreen)
        window.orderBack(nil)
        // Ordered in, the window of the library's views is still centered on the main screen and
        // made narrower than asked (1358 points for 1440 as for 1800, on a screen of 1800: the
        // scenarios were not measuring the window they describe). Asked again, both hold.
        window.setContentSize(size)
        window.setFrameOrigin(Self.offScreen)
        if NSScreen.screens.contains(where: { $0.frame.intersects(window.frame) }) {
            FileHandle.standardError.write(Data("BenchWindow: the system moved the window onto a screen, at \(window.frame.origin)\n".utf8))
        }
    }

    /// For what only runs on screen (the system's animations: a sidebar or an inspector that
    /// collapses): on the main screen, nearly transparent and letting clicks through. Still never
    /// activated, so it takes no focus.
    func putOnScreenInvisibly() {
        if let screen = NSScreen.main {
            window.setFrameOrigin(NSPoint(x: screen.visibleFrame.minX, y: screen.visibleFrame.minY))
        }
        window.orderFrontRegardless()
    }

    func putOffScreen() {
        window.setFrameOrigin(Self.offScreen)
        window.orderBack(nil)
    }

    func close() {
        window.orderOut(nil)
        window.contentViewController = nil
        window.close()
    }

    /// The first view of a class in the window, depth first.
    func find<T: NSView>(_: T.Type, in view: NSView? = nil) -> T? {
        let root = view ?? window.contentView?.superview ?? window.contentView
        guard let root else { return nil }
        if let match = root as? T {
            return match
        }
        for child in root.subviews {
            if let match = find(T.self, in: child) {
                return match
            }
        }
        return nil
    }

    /// Every view of a class in the window.
    func all<T: NSView>(_: T.Type, in view: NSView? = nil) -> [T] {
        let root = view ?? window.contentView?.superview ?? window.contentView
        guard let root else { return [] }
        return ((root as? T).map { [$0] } ?? []) + root.subviews.flatMap { all(T.self, in: $0) }
    }

    /// A key equivalent as the menu bar would hand it to the window (⌘A, Escape).
    @discardableResult
    func sendKeyEquivalent(_ characters: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags = []) -> Bool {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, characters: characters,
                                           charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode)
        else { return false }
        return window.performKeyEquivalent(with: event)
    }
}

/// A window the system leaves where it is put and as large as asked, off every screen included.
class UnconstrainedWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to _: NSScreen?) -> NSRect {
        frameRect
    }
}
