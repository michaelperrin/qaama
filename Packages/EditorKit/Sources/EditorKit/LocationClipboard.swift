import Foundation
import ImageIOKit
import Observation
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

/// The text of a pasteboard, as `LocationClipboard` uses it: the system's in the app, one in memory
/// in tests.
struct TextPasteboard {
    /// The text on the pasteboard, if any. On the system's, reading what another app put there can
    /// ask the user's permission unless the user is pasting: read only for a paste.
    var read: () -> String?
    /// Replaces what the pasteboard holds with this text.
    var write: (String) -> Void
    /// Whether the pasteboard holds text, told by its types without reading it: no permission asked.
    var hasText: () -> Bool
    /// Changes whenever anything (this app or another) puts something on the pasteboard.
    var changeCount: () -> Int

    /// The system's general pasteboard, which other apps read and write.
    static var general: TextPasteboard {
        #if canImport(AppKit)
        TextPasteboard(read: { NSPasteboard.general.string(forType: .string) },
                       write: { text in
                           NSPasteboard.general.clearContents()
                           NSPasteboard.general.setString(text, forType: .string)
                       },
                       hasText: { NSPasteboard.general.availableType(from: [.string]) != nil },
                       changeCount: { NSPasteboard.general.changeCount })
        #elseif canImport(UIKit)
        TextPasteboard(read: { UIPasteboard.general.string }, write: { UIPasteboard.general.string = $0 },
                       hasText: { UIPasteboard.general.hasStrings }, changeCount: { UIPasteboard.general.changeCount })
        #endif
    }

    /// A pasteboard of its own, which only its holder sees.
    static func memory() -> TextPasteboard {
        final class Storage {
            var text: String?
            var count = 0
        }
        let storage = Storage()
        return TextPasteboard(read: { storage.text }, write: { text in
            storage.text = text
            storage.count += 1
        }, hasText: { storage.text != nil }, changeCount: { storage.count })
    }
}

/// The location to paste, held on the system pasteboard as text (`CoordinateText`): Copy Location
/// writes the place there, so that another app can take it, and Paste Location reads coordinates or a
/// map's link copied elsewhere.
///
/// What another app copied is read only when the user pastes: macOS asks the user's permission for
/// any other reading of the general pasteboard (since 15.4). Until then, `canPaste` only says the
/// pasteboard holds text, which its types tell without reading it; whether that text is a place is
/// learned on pasting (`LocationPasteError` when it isn't). It is checked again when the app becomes
/// active and when a menu opens, as nothing tells an app that the pasteboard changed.
@Observable
public final class LocationClipboard {
    public static let shared: LocationClipboard = {
        let clipboard = LocationClipboard(pasteboard: .general)
        clipboard.refreshOnActivation()
        return clipboard
    }()

    /// True when the pasteboard holds text, which may be a place: Paste Location is offered.
    public private(set) var canPaste = false

    @ObservationIgnored private let pasteboard: TextPasteboard
    /// The pasteboard's change count when last checked: what hasn't changed isn't checked again.
    @ObservationIgnored private var checkedCount: Int?
    /// The place copied here, with the change count it put on the pasteboard: as long as nothing
    /// else was copied, a paste needs no reading.
    @ObservationIgnored private var copied: (location: GeoCoordinate, count: Int)?

    init(pasteboard: TextPasteboard = .memory()) {
        self.pasteboard = pasteboard
        refresh()
    }

    /// Puts this place on the pasteboard, in place of whatever it held.
    public func copy(_ location: GeoCoordinate) {
        pasteboard.write(CoordinateText.string(for: location))
        let count = pasteboard.changeCount()
        copied = (location, count)
        checkedCount = count
        canPaste = true
    }

    /// Checks again, without reading it, whether the pasteboard holds text, if anything was put on it
    /// since the last check.
    public func refresh() {
        let count = pasteboard.changeCount()
        guard count != checkedCount else { return }
        checkedCount = count
        let hasText = pasteboard.hasText()
        if hasText != canPaste {
            canPaste = hasText
        }
    }

    /// The place on the pasteboard, reading it if another app put it there: call it for a paste the
    /// user asked for, and nothing else. Nil when the pasteboard holds no place.
    public func pastedLocation() -> GeoCoordinate? {
        refresh()
        if let copied, copied.count == pasteboard.changeCount() {
            return copied.location
        }
        return pasteboard.read().flatMap(CoordinateText.coordinate(in:))
    }

    /// Another app may have copied something while this one wasn't active; a text field of this one
    /// may have, before a menu opens. Both are cheap to check: `refresh` reads nothing.
    private func refreshOnActivation() {
        #if canImport(AppKit)
        let center = NotificationCenter.default
        for name in [NSApplication.didBecomeActiveNotification, NSMenu.didBeginTrackingNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
        #elseif canImport(UIKit)
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        #endif
    }
}

/// Why Paste Location wrote nothing, worded for the user.
public enum LocationPasteError: Error, LocalizedError {
    /// The pasteboard holds something other than a place.
    case noLocation

    public var errorDescription: String? {
        "The clipboard holds no location. Copy a photo’s location, or coordinates such as “48.8584, 2.2945” or a link from Maps."
    }
}
