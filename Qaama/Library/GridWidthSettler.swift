import AppKit
import OSLog
import SwiftUI

/// Keeps the grid at the width it has while that width is being animated (a side column of the
/// window sliding in or out, the window zooming), and gives it its new width once, when the
/// animation has stopped.
///
/// A lazy grid of tens of thousands of photos in hundreds of months costs 60 to 110 ms to lay out
/// at a new width, in Release as in Debug: the time is SwiftUI's (measured with a probe, see
/// docs/PLAN.md). Laid out again at every frame of the sidebar's animation, it made the animation
/// stutter. Held, the grid stays still while the column moves, and makes its new rows once: at
/// the first frame when it gets wider (the column leaves, and uncovers a grid already in place),
/// at the end when it gets narrower (the column comes over a grid that still fills its place).
///
/// At rest the grid is pinned at the width it is offered, so the first frame of an animation
/// already leaves it alone: nothing announces that frame. What SwiftUI tells of a column's
/// visibility can't: measured with a probe, View › Hide Sidebar only changes the binding once the
/// animation is over.
///
/// A window resized by hand isn't waited out: the grid is let go for the time of the resize, and
/// follows as before. The edge of the sidebar dragged by hand is waited out like an animation.
///
/// A window that animates its own frame (zoomed from its title bar, its green button or the Window
/// menu, tiled) holds the grid whole, its height too, against its top leading corner, and gives it
/// its new size once, when the window has its frame. AppKit announces that animation as it does a
/// resize by hand, and the grid used to follow it: a zoom is a dozen steps of hundreds of points,
/// at each of which the lazy grid made its rows again (measured by the view benchmark with 74,000
/// photos, see docs/PLAN.md: 8 to 12 frames of 46 to 79 ms at the top of the library, 3 frames and
/// 2 to 3 s in its middle, where it made thousands of cells; held, 13 to 17 frames). Held in width
/// only, it still laid its rows out at every step, as its height changed.
@Observable
final class GridWidthSettler {
    private static let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "GridWidthSettler")

    /// What the window is doing to its own frame.
    private enum WindowResize {
        /// The user drags an edge of the window: the grid follows.
        case byHand
        /// The window goes to another frame by itself, since `began`: the grid is held.
        case animated(began: ContinuousClock.Instant)
    }

    /// The width the grid is pinned at; nil lets it take the width it is offered (the first
    /// layouts of a view, which the window makes at provisional sizes, and a resize by hand).
    private(set) var pinned: CGFloat?
    /// The height the grid is held at while the window animates its frame; nil the rest of the
    /// time, when the grid takes the height it is offered.
    private(set) var pinnedHeight: CGFloat?
    /// True when it is the leading edge that moves (the sidebar): the grid then keeps its trailing
    /// edge where it is, so it stays still on screen.
    private(set) var keepsTrailingEdge = false
    /// The size last offered to the grid.
    @ObservationIgnored private var offered: CGSize = .zero
    /// Until when the offered width is waited on; nil when it is the one the grid has.
    @ObservationIgnored private var quietUntil: ContinuousClock.Instant?
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private var windowResize: WindowResize?
    /// The width of the column on the trailing side when it is shown (the inspector); 0 without one.
    @ObservationIgnored var trailingColumnWidth: CGFloat = 0
    /// True while something covers the grid (the editor): once it has a width it keeps it whatever
    /// its place becomes, and its height too while the window is resized, and takes the size
    /// offered when it shows again. A grid nobody sees must not make its rows again at every step
    /// of a window being resized, nor when the editor's column comes and goes. Covering and
    /// uncovering change nothing by themselves: the grid is not laid out for them.
    @ObservationIgnored var isHeld = false {
        didSet {
            if oldValue, !isHeld {
                settle()
            }
        }
    }

    /// True when the grid stays as it is whatever it is offered.
    private var holdsSize: Bool {
        isHeld && pinned != nil
    }

    /// How long the width must have stayed the same to be taken as the one to lay the grid out at.
    private static let quietTime: Duration = .milliseconds(100)

    /// Tells where the grid's place in the window is now, as it changes.
    func placeChanged(from old: CGRect, to new: CGRect) {
        offered = new.size
        // Neither followed nor waited out: the end of the window's resize says when to settle.
        guard windowResize == nil, new.width != pinned, !holdsSize else { return }
        if let pinned {
            let leadingEdgeMoved = new.minX != old.minX
            if leadingEdgeMoved, !keepsTrailingEdge {
                keepsTrailingEdge = true
            }
            // The first frame of a column sliding away: the grid takes at once the width it will
            // have, under the column, which then uncovers photos already in place. Waiting for the
            // column to be gone left a blank band where it was, filled all at once (Michaël,
            // 2026-11-17). Not while a button is down: an edge dragged by hand may stop anywhere.
            // Nor when the height changed too: that is the window taking another frame at once
            // (zoomed with Reduce Motion), and the room a column would leave is not what it gains.
            if quietUntil == nil, new.width > pinned, new.height == old.height, NSEvent.pressedMouseButtons == 0 {
                // The sidebar leaves the room it took from the window's edge; the inspector, its width.
                let room = leadingEdgeMoved ? old.minX : trailingColumnWidth
                if room > 0 {
                    self.pinned = pinned + room
                }
            }
        }
        quietUntil = .now + Self.quietTime
        guard waiting == nil else { return }
        waiting = Task { [weak self] in
            while let until = self?.quietUntil, ContinuousClock.now < until {
                try? await Task.sleep(until: until)
            }
            self?.settle()
        }
    }

    /// The window starts changing its frame, by itself or with the user dragging one of its edges.
    func windowWillResize(byHand: Bool) {
        quietUntil = nil
        keepsTrailingEdge = false
        guard !holdsSize else {
            windowResize = byHand ? .byHand : .animated(began: .now)
            pinnedHeight = offered.height
            return
        }
        guard !byHand else {
            windowResize = .byHand
            pinned = nil
            return
        }
        windowResize = .animated(began: .now)
        guard offered.width > 0 else { return }
        if pinned == nil {
            pinned = offered.width
        }
        pinnedHeight = offered.height
    }

    /// The window has its frame.
    func windowDidResize() {
        if case let .animated(began) = windowResize {
            let duration = (ContinuousClock.now - began) / .milliseconds(1)
            Self.logger.notice("""
            Window animated to \(Int(self.offered.width), privacy: .public)x\(Int(self.offered.height), privacy: .public) \
            in \(Int(duration), privacy: .public) ms, the grid held at \
            \(Int(self.pinned ?? 0), privacy: .public)x\(Int(self.pinnedHeight ?? 0), privacy: .public)
            """)
        }
        windowResize = nil
        settle()
    }

    /// Whether the resize AppKit announces is the user dragging an edge of the window: a button is
    /// down, and it isn't the second press of a double click, which zooms from the title bar.
    static var liveResizeIsByHand: Bool {
        guard NSEvent.pressedMouseButtons != 0 else { return false }
        if let event = NSApp.currentEvent, event.type == .leftMouseDown, event.clickCount > 1 {
            return false
        }
        return true
    }

    private func settle() {
        waiting = nil
        quietUntil = nil
        guard windowResize == nil, offered.width > 0, !holdsSize else { return }
        keepsTrailingEdge = false
        if pinned != offered.width {
            Self.logger.notice("Grid width settled at \(Int(self.offered.width), privacy: .public), from \(self.pinned.map { "\(Int($0))" } ?? "free", privacy: .public)")
            pinned = offered.width
        }
        if pinnedHeight != nil {
            pinnedHeight = nil
        }
    }
}

/// Lays its content out at the width the settler holds, against the edge that isn't moving, and at
/// the height it holds while the window animates its frame, against the top.
///
/// With frames only: inside a container of our own (a `Layout`, a `GeometryReader`) the scroll view
/// loses the toolbar's soft edge, and photos show sharp under the window's title (seen with a probe).
struct SettledWidth<Content: View>: View {
    /// The width of the inspector next to the content, which it leaves to the content when hidden.
    var trailingColumnWidth: CGFloat = 0
    /// True while the content is covered: it keeps its size until it shows again (`GridWidthSettler.isHeld`).
    var isHeld = false
    @ViewBuilder let content: Content
    @State private var settler = GridWidthSettler()

    var body: some View {
        let edge = Alignment(horizontal: settler.keepsTrailingEdge ? .trailing : .leading, vertical: .top)
        let holdsHeight = settler.pinnedHeight != nil
        content
            .frame(width: settler.pinned, height: settler.pinnedHeight)
            // The pinned grid counts for nothing in the size of what follows: a frame with a maximum
            // alone grows to hold a wider grid, and a width getting smaller would go unseen.
            .frame(width: settler.pinned == nil ? nil : 0, height: holdsHeight ? 0 : nil, alignment: edge)
            .frame(maxWidth: .infinity, maxHeight: holdsHeight ? .infinity : nil, alignment: edge)
            // Known after the layout: the first frame of a hold may still keep the other edge.
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { old, new in settler.placeChanged(from: old, to: new) }
            .onChange(of: trailingColumnWidth, initial: true) { settler.trailingColumnWidth = trailingColumnWidth }
            .onChange(of: isHeld, initial: true) { settler.isHeld = isHeld }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.willStartLiveResizeNotification)) { _ in
                settler.windowWillResize(byHand: GridWidthSettler.liveResizeIsByHand)
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEndLiveResizeNotification)) { _ in settler.windowDidResize() }
    }
}
