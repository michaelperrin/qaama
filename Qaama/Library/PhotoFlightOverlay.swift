import AppKit
import CoreImage
import OSLog
import QuartzCore
import SwiftUI

/// A photo flying between the grid and the editor, drawn by Core Animation in a transparent window
/// over the library's window: the render server moves it, not the main thread, so it keeps moving
/// while the main thread swaps the grid for the editor or back (200 to 400 ms of a single turn with
/// 74,000 photos, mostly the toolbar made anew: see docs/PLAN.md). A SwiftUI animation stood still
/// for as long.
///
/// The caller starts the flight (`begin`), commits it at once (`begin` flushes the transaction),
/// then makes the heavy change. The destination can be given then, or later, and given again
/// each time it moves (`fly(to:)`): the editor's canvas goes through provisional layouts, the
/// grid scrolls to the photo. Each change of destination is blended into the motion under way
/// (additive animations), so the photo never jumps.
///
/// Rectangles are in SwiftUI's global space of the library's window (top-left origin), as views
/// report them with `frame(in: .global)`.
@MainActor
final class PhotoFlightOverlay {
    /// How the photo looks at both ends: its corners and how soft it is.
    struct Ends {
        var cornerRadius: (start: CGFloat, end: CGFloat)
        /// The picture the photo shows once there, faded in during the flight (a softened copy).
        var endImage: CGImage?
        /// The black of the editor's canvas around the photo fades in with the flight (opening).
        /// Closing has none: the canvas is hidden as the flight starts, over the grid.
        var backdropFadesIn: Bool
    }

    private static let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "PhotoFlightOverlay")
    /// Short and decelerating, for the app to feel quick.
    static let duration: Double = 0.24
    private static let timing = CAMediaTimingFunction(controlPoints: 0.2, 0, 0, 1)

    private var window: NSWindow?
    private weak var parent: NSWindow?
    private let root = CALayer()
    private let backdrop = CALayer()
    private let photo = CALayer()
    private var ends = Ends(cornerRadius: (0, 0), endImage: nil, backdropFadesIn: false)
    private var progress: NSView?
    /// Where the photo is headed, in the window's own points (bottom-left origin); nil until known.
    private var target: CGRect?
    private var landsAt: ContinuousClock.Instant?
    /// The destination the render server last had, as of the end of a turn or `commitNow()`.
    private var committedTarget: CGRect?
    private var landingWaiters: [CheckedContinuation<Void, Never>] = []
    /// Bumped by every flight, so that what is left of the previous one leaves this one be.
    private var generation = 0

    /// One flight among those the overlay makes in turn (see `generation`).
    typealias FlightID = Int

    /// The flight under way; nil between two.
    var current: FlightID? {
        isFlying ? generation : nil
    }

    /// True between `begin` and `finish`.
    var isFlying: Bool {
        window != nil
    }

    /// Shows `image` at `from`, with the canvas's black over `backdrop`, over `parent`, and commits
    /// it now: the main thread may be held up right after. Whoever begins a flight sees to its end:
    /// the photo stays over the window until `finish`.
    @discardableResult
    func begin(in parent: NSWindow, image: CGImage, from: CGRect, backdrop backdropRect: CGRect?, ends: Ends) -> FlightID {
        finishNow()
        generation += 1
        self.parent = parent
        self.ends = ends
        target = nil
        committedTarget = nil
        landsAt = nil
        let window = makeWindow(over: parent)
        self.window = window

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.frame = CGRect(origin: .zero, size: parent.frame.size)
        root.opacity = 1
        root.removeAllAnimations()
        backdrop.backgroundColor = CGColor(gray: 0, alpha: 1)
        backdrop.frame = backdropRect.map(windowRect) ?? .zero
        backdrop.opacity = ends.backdropFadesIn ? 0 : 1
        backdrop.removeAllAnimations()
        photo.contents = image
        photo.contentsScale = parent.backingScaleFactor
        photo.contentsGravity = .resizeAspectFill
        photo.masksToBounds = true
        photo.frame = windowRect(from)
        photo.cornerRadius = ends.cornerRadius.start
        photo.removeAllAnimations()
        CATransaction.commit()
        CATransaction.flush()
        return generation
    }

    /// Sends the photo to `destination`, or redirects it there. The first call starts the flight.
    ///
    /// The layer's own position and size are the destination at once; what moves is the gap left
    /// to cover, added on top and dying away over a flight. A change of destination adds another
    /// gap, from the previous destination to the new one: the two blend, and the photo bends
    /// towards the new place instead of jumping.
    func fly(to destination: CGRect) {
        guard isFlying else { return }
        let rect = windowRect(destination)
        guard rect.width > 0, rect.height > 0, rect != target else { return }
        let previous = target ?? photo.frame
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        photo.position = CGPoint(x: rect.midX, y: rect.midY)
        photo.bounds = CGRect(origin: .zero, size: rect.size)
        photo.add(additive("position", from: NSValue(point: CGPoint(x: previous.midX - rect.midX, y: previous.midY - rect.midY)),
                           to: NSValue(point: .zero)), forKey: nil)
        photo.add(additive("bounds.size", from: NSValue(size: CGSize(width: previous.width - rect.width, height: previous.height - rect.height)),
                           to: NSValue(size: .zero)), forKey: nil)
        if target == nil {
            landsAt = .now + .seconds(Self.duration)
        }
        // What was set here starts when the transaction is committed: at the end of this turn of
        // the main thread, which may be the long one that swaps the views. Once it is over, a
        // destination that ended the turn elsewhere than where the photo was last sent takes a
        // whole flight from then. One that came back to it (a provisional layout, then the real
        // one, the same as foreseen) changes nothing: its gaps cancel out.
        let flight = generation
        Task { [weak self] in
            guard let self, generation == flight else { return }
            if target != committedTarget {
                landsAt = max(landsAt ?? .now, .now + .seconds(Self.duration))
            }
            committedTarget = target
        }
        if target == nil {
            photo.cornerRadius = ends.cornerRadius.end
            photo.add(basic("cornerRadius", from: ends.cornerRadius.start, to: ends.cornerRadius.end), forKey: "corners")
            if let endImage = ends.endImage {
                let from = photo.contents
                photo.contents = endImage
                photo.add(basic("contents", from: from, to: endImage), forKey: "contents")
            }
            if ends.backdropFadesIn {
                backdrop.add(basic("opacity", from: backdrop.opacity, to: Float(1)), forKey: "opacity")
                backdrop.opacity = 1
            }
            scheduleLanding()
        }
        target = rect
        CATransaction.commit()
    }

    /// Hands what was set up so far to the render server now, rather than at the end of this turn
    /// of the main thread: for a flight started right before a change that holds the thread up.
    /// Not from inside a layout pass.
    func commitNow() {
        CATransaction.flush()
        committedTarget = target
    }

    /// Moves the canvas's black to `rect` (its final place once the editor has laid out).
    func moveBackdrop(to rect: CGRect) {
        guard isFlying else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdrop.frame = windowRect(rect)
        CATransaction.commit()
    }

    /// Returns once the photo has reached its destination (or the flight ended).
    func waitUntilLanded() async {
        guard isFlying, !hasLanded else { return }
        await withCheckedContinuation { landingWaiters.append($0) }
    }

    var hasLanded: Bool {
        landsAt.map { ContinuousClock.now >= $0 } ?? false
    }

    /// Shows the system's indicator over the photo, for an original slow to come (iCloud).
    func showProgress(_ title: LocalizedStringKey) {
        guard let window, progress == nil, let target else { return }
        let view = NSHostingView(rootView: ProgressView(title).tint(.white).foregroundStyle(.white).fixedSize())
        let size = view.fittingSize
        view.frame = CGRect(x: target.midX - size.width / 2, y: target.midY - size.height / 2, width: size.width, height: size.height)
        window.contentView?.addSubview(view)
        progress = view
    }

    /// Fades the photo out over `fade` seconds (0 takes it away at once), then removes the window.
    func finish(fade: Double) {
        guard isFlying else { return }
        guard fade > 0 else {
            finishNow()
            return
        }
        let flight = generation
        CATransaction.begin()
        root.add(basic("opacity", from: Float(1), to: Float(0), duration: fade, timing: CAMediaTimingFunction(name: .easeOut)), forKey: "fade")
        root.opacity = 0
        CATransaction.commit()
        CATransaction.flush()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(fade))
            guard let self, generation == flight else { return }
            finishNow()
        }
    }

    private func finishNow() {
        progress?.removeFromSuperview()
        progress = nil
        if let window {
            parent?.removeChildWindow(window)
            window.orderOut(nil)
        }
        window = nil
        resumeWaiters()
    }

    private func scheduleLanding() {
        let flight = generation
        Task { [weak self] in
            // A change of destination pushes the landing back: wait again until the latest one.
            while let self, generation == flight, let landsAt, ContinuousClock.now < landsAt {
                try? await Task.sleep(until: landsAt, clock: .continuous)
            }
            guard let self, generation == flight else { return }
            resumeWaiters()
        }
    }

    private func resumeWaiters() {
        let waiters = landingWaiters
        landingWaiters = []
        for waiter in waiters {
            waiter.resume()
        }
    }

    // MARK: - Window and geometry

    /// A borderless, transparent window over the whole of `parent`, that takes neither clicks nor
    /// the focus, and moves with it.
    private func makeWindow(over parent: NSWindow) -> NSWindow {
        let window = NSWindow(contentRect: parent.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.animationBehavior = .none
        let content = NSView(frame: CGRect(origin: .zero, size: parent.frame.size))
        content.wantsLayer = true
        content.layer?.addSublayer(root)
        if root.sublayers == nil {
            root.addSublayer(backdrop)
            root.addSublayer(photo)
        }
        window.contentView = content
        window.setFrame(parent.frame, display: false)
        parent.addChildWindow(window, ordered: .above)
        return window
    }

    /// A rectangle of SwiftUI's global space (top-left origin, the window's content) in the
    /// overlay's points (bottom-left origin, the whole window).
    private func windowRect(_ rect: CGRect) -> CGRect {
        guard let content = parent?.contentView else { return rect }
        return content.convert(rect, to: nil)
    }

    /// An animation of a flight's length and curve, unless told otherwise.
    private func basic(_ keyPath: String, from: Any?, to: Any?, duration: Double? = nil, timing: CAMediaTimingFunction? = nil) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration ?? Self.duration
        animation.timingFunction = timing ?? Self.timing
        return animation
    }

    private func additive(_ keyPath: String, from: Any, to: Any) -> CABasicAnimation {
        let animation = basic(keyPath, from: from, to: to)
        animation.isAdditive = true
        return animation
    }
}

extension PhotoFlightOverlay {
    /// A softened copy of `image`, for the photo to look on its way while the original decodes.
    /// Blurred with its edges held, so they stay those of the photo. A few milliseconds for a thumbnail.
    static func softened(_ image: CGImage, radius: Double) -> CGImage? {
        let input = CIImage(cgImage: image)
        let output = input.clampedToExtent()
            .applyingGaussianBlur(sigma: radius)
            .cropped(to: input.extent)
        return softeningContext.createCGImage(output, from: input.extent)
    }

    private static let softeningContext = CIContext()
}
