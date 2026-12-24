import AppKit
import BenchKit
import Foundation
import ImageIO
import LibraryKit
import SwiftUI
import UniformTypeIdentifiers

/// Checks Show in All Photos and the way back in the app's whole window, on a generated folder: the
/// context menu of a photo in the folder filtered, then in one of its subfolders, each time with
/// the toolbar's Back and Forward. The photo must be selected and on screen among all the others,
/// and Back must bring the filters and the place in the grid back.
enum WholeLibraryCheck {
    struct Failure: LocalizedError {
        let errorDescription: String?

        init(_ what: String) {
            errorDescription = what
        }
    }

    private static let count = 400
    /// As many rows as the window shows, at most.
    private static let screenful = 80

    static var scenario: Scenario {
        Scenario("whole-library") {
            let base = FileManager.default.temporaryDirectory.appendingPathComponent("WholeLibraryCheck-\(UUID().uuidString)")
            let folderURL = base.appendingPathComponent("Voyages")
            defer { try? FileManager.default.removeItem(at: base) }
            try makePhotos(in: folderURL)
            let catalog = try LibraryCatalog(store: CatalogStore.inMemory(), previewCache: PreviewCache(directory: base.appendingPathComponent("Previews")))
            await catalog.load()
            let folder = try await catalog.addFolder(folderURL)
            await folder.load()
            try await wait("the headers to be read") { folder.assets.count == count && folder.timeline?.sections.count ?? 0 > 10 }

            // Never on Photos, which would ask for access: the window opens on the folder.
            let last = LastLibrary()
            let before = last.selection
            last.selection = .folder(folder.id)
            defer { last.selection = before }
            let window = BenchWindow(size: NSSize(width: 1300, height: 900), toolbar: true) {
                MainWindowView(catalog: catalog).environment(LibraryFilterPanels())
            }
            defer { window.close() }
            await TurnMonitor.shared.settle(quiet: .milliseconds(500))

            // In place: the folder filtered by a search.
            let title = "Show in “Voyages”"
            guard try contextMenu(in: window).items.allSatisfy({ $0.title != title }) else { throw Failure("Offered in the whole folder") }
            let first = try await search("IMG_1207", in: folder)
            try await show(title, in: window)
            try check(folder, window, shows: first, "in place")
            try await press("Back", in: window)
            guard folder.query.searchText == "IMG_1207", folder.assets.map(\.id) == [first] else { throw Failure("Back didn't bring the search back") }
            try await press("Forward", in: window)
            try check(folder, window, shows: first, "forward")
            try await press("Back", in: window)

            // From a subfolder, which shares its filters with the folder.
            folder.query.searchText = ""
            last.selection = .subfolder(folder.id, "2026")
            let other = BenchWindow(size: NSSize(width: 1300, height: 900), toolbar: true) {
                MainWindowView(catalog: catalog).environment(LibraryFilterPanels())
            }
            defer { other.close() }
            window.close()
            try await wait("the subfolder") { folder.listedFolderPath == "2026" }
            let second = try await search("IMG_1300", in: folder)
            try await show(title, in: other)
            guard folder.query.folderPath == nil else { throw Failure("Still in the subfolder") }
            try check(folder, other, shows: second, "from the subfolder")
            try await press("Back", in: other)
            guard folder.query.folderPath == "2026", folder.query.searchText == "IMG_1300", folder.assets.map(\.id) == [second] else {
                throw Failure("Back didn't bring the subfolder back: \(folder.query.folderPath ?? "none"), “\(folder.query.searchText)”, \(folder.assets.count) photos")
            }
            return []
        }
    }

    /// Filters the folder down to one photo, which is then the one under the pointer.
    private static func search(_ name: String, in folder: FolderLibrarySource) async throws -> LibraryAsset.ID {
        folder.query.searchText = name
        try await wait("the search") { !folder.isApplyingQuery && folder.assets.count == 1 }
        await TurnMonitor.shared.settle(quiet: .milliseconds(1200))
        return folder.assets[0].id
    }

    /// The library lists every photo, and the photo shown is on screen, selected.
    private static func check(_ folder: FolderLibrarySource, _ window: BenchWindow, shows shown: LibraryAsset.ID, _ step: String) throws {
        guard folder.assets.count == count else { throw Failure("\(step): \(folder.assets.count) photos listed") }
        guard let row = folder.index(of: shown) else { throw Failure("\(step): the photo isn't listed") }
        let top = try place(in: .folder(folder.id)).row
        guard top <= row, row < top + screenful else { throw Failure("\(step): the photo is at row \(row), the grid at \(top)") }
        guard window.window.subtitle.contains("1 selected") else { throw Failure("\(step): “\(window.window.subtitle)”") }
    }

    /// Where the grid is, as it keeps it for the next launch when the app is left.
    private static func place(in library: LibrarySelection) throws -> LastLibrary.Place {
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        guard let place = LastLibrary().place(in: library) else { throw Failure("The grid tells no place") }
        return place
    }

    private static func show(_ title: String, in window: BenchWindow) async throws {
        let menu = try contextMenu(in: window)
        let index = menu.indexOfItem(withTitle: title)
        guard index >= 0 else { throw Failure("Not in the menu: \(menu.items.map(\.title))") }
        menu.performActionForItem(at: index)
        await TurnMonitor.shared.settle(quiet: .milliseconds(1200))
    }

    /// The context menu of the first photo of the grid, without showing it.
    private static func contextMenu(in window: BenchWindow) throws -> NSMenu {
        guard let grid = window.all(NSScrollView.self).max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) else { throw Failure("No grid") }
        let frame = grid.convert(grid.bounds, to: nil)
        // Under the toolbar and the month's name, in the first thumbnail.
        let point = NSPoint(x: frame.minX + grid.contentInsets.left + 60, y: frame.maxY - grid.contentInsets.top - 110)
        guard let event = NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
        else { throw Failure("No event") }
        var view = window.window.contentView?.superview?.hitTest(point)
        while let current = view {
            if let menu = current.menu(for: event), !menu.items.isEmpty {
                return menu
            }
            view = current.superview
        }
        throw Failure("No context menu")
    }

    private static func press(_ label: String, in window: BenchWindow) async throws {
        guard let item = window.window.toolbar?.items.first(where: { $0.label == label }) else {
            throw Failure("No \(label) button: \(window.window.toolbar?.items.map(\.label) ?? [])")
        }
        // A button drawn by SwiftUI: clicked, as nothing presses it otherwise.
        guard let view = item.view else { throw Failure("\(label) has no view") }
        let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        BenchApplication.lentKeyWindow = window.window
        defer { BenchApplication.lentKeyWindow = nil }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
            else { continue }
            window.window.sendEvent(event)
        }
        await TurnMonitor.shared.settle(quiet: .milliseconds(1200))
    }

    private static func wait(_ what: String, until condition: () -> Bool) async throws {
        for _ in 0 ..< 1000 {
            if condition() {
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw Failure("Waited too long for \(what)")
    }

    /// A photo a day, half of them in a subfolder.
    private static func makePhotos(in folder: URL) throws {
        let subfolder = folder.appendingPathComponent("2026")
        try FileManager.default.createDirectory(at: subfolder, withIntermediateDirectories: true)
        guard let context = CGContext(data: nil, width: 60, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue), let image = context.makeImage() else { return }
        let format = DateFormatter()
        format.dateFormat = "yyyy:MM:dd HH:mm:ss"
        for index in 0 ..< count {
            let url = (index.isMultiple(of: 2) ? subfolder : folder).appendingPathComponent("IMG_\(1000 + index).jpg")
            guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { continue }
            let date = format.string(from: Date(timeIntervalSince1970: 1_790_000_000 - Double(index) * 86400))
            CGImageDestinationAddImage(destination, image, [kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: date]] as CFDictionary)
            CGImageDestinationFinalize(destination)
        }
    }
}
