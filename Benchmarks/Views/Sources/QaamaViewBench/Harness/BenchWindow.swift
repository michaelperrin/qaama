import AppKit
import SwiftUI

/// A window for the app's views that never shows nor takes the focus: off screen, behind the other
/// windows, in an app without a Dock icon that never activates. The maintainer works meanwhile.
final class BenchWindow {
    static let offScreen = NSPoint(x: -20000, y: -20000)

    let window: NSWindow

    init(size: NSSize, toolbar: Bool = false, @ViewBuilder content: () -> some View) {
        let controller = NSHostingController(rootView: AnyView(content().frame(maxWidth: .infinity, maxHeight: .infinity)))
        // Toolbars, titles and inspectors of the SwiftUI views reach the window.
        controller.sceneBridgingOptions = [.all]
        var style: NSWindow.StyleMask = [.titled, .resizable, .closable, .miniaturizable]
        if toolbar {
            style.insert(.fullSizeContentView)
        }
        window = NSWindow(contentRect: NSRect(origin: Self.offScreen, size: size), styleMask: style, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        window.setContentSize(size)
        window.setFrameOrigin(Self.offScreen)
        window.orderBack(nil)
    }

    /// For what only runs on screen (the system's animations: a sidebar or an inspector that
    /// collapses): on the main screen, nearly transparent and letting clicks through. Still never
    /// activated, so it takes no focus.
    func putOnScreenInvisibly() {
        window.alphaValue = 0.01
        window.ignoresMouseEvents = true
        if let screen = NSScreen.main {
            window.setFrameOrigin(NSPoint(x: screen.visibleFrame.minX, y: screen.visibleFrame.minY))
        }
        window.orderFrontRegardless()
    }

    func putOffScreen() {
        window.setFrameOrigin(Self.offScreen)
        window.orderBack(nil)
        window.alphaValue = 1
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
