import AppKit
import Observation

/// What a drag over the sidebar is doing: the row it is over, and the wait before a closed row
/// opens (spring-loading).
///
/// An object rather than state of the sidebar, which never reads it in its body: set there as a
/// drag entered a row, the row's identifier had every row built again, which made the drop's
/// target under the pointer anew; SwiftUI then told it exited and entered again, every frame, and
/// a drop released in between was lost (seen in the log: no drop for a quick release).
@Observable
final class SidebarDropState {
    var targetID: String?
    @ObservationIgnored private var springLoading: (id: String, heldAt: CGPoint?, task: Task<Void, Never>)?
    /// Where the pointer is while a drag goes on; nil once the button is up. Replaced in a probe.
    @ObservationIgnored var pointer: () -> CGPoint? = {
        NSEvent.pressedMouseButtons & 1 == 0 ? nil : NSEvent.mouseLocation
    }

    /// Opens the row `id` once `delay` is over, unless the drag leaves it before (`stopWaiting`).
    ///
    /// Over a row that refuses the drag (`isRefused`: photos over a folder of albums), leaving can't
    /// be told that way: SwiftUI says the drag exited right after each time it entered, at every
    /// move, and nothing at all while the pointer rests (seen with a probe, macOS 27.3). The row is
    /// then entered again at every move over it, so the drag is still there when the pointer is where
    /// it last entered.
    func wait(for id: String, delay: Duration, isRefused: Bool, open: @escaping () -> Void) {
        let heldAt = isRefused ? pointer() : nil
        if isRefused, springLoading?.id == id {
            springLoading?.heldAt = heldAt
            return
        }
        springLoading?.task.cancel()
        let task = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            let heldAt = springLoading?.heldAt
            springLoading = nil
            guard let pointer = pointer() else { return }
            if isRefused {
                guard let heldAt, hypot(pointer.x - heldAt.x, pointer.y - heldAt.y) < 4 else { return }
            }
            open()
        }
        springLoading = (id, heldAt, task)
    }

    /// The drag left the row `id`: only that row's wait ends, as another may have been entered before.
    func stopWaiting(for id: String) {
        guard springLoading?.id == id else { return }
        springLoading?.task.cancel()
        springLoading = nil
    }

    /// The drag is over the row `id`: the wait of any other row ends.
    func stopWaiting(exceptFor id: String) {
        guard let waiting = springLoading?.id, waiting != id else { return }
        stopWaiting(for: waiting)
    }
}
