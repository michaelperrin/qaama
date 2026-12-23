import Foundation
import ImageIOKit

/// A RAW photo about to be replaced by a JPEG (`LibrarySource.convertToJPEG`).
public nonisolated struct JPEGConversion: Sendable {
    public var asset: LibraryAsset
    /// The JPEG that takes the RAW's place, edit included, under the name it is to have: a
    /// temporary file. Nil keeps the JPEG the camera shot with the RAW, as it is.
    public var rendered: URL?

    public init(asset: LibraryAsset, rendered: URL?) {
        self.asset = asset
        self.rendered = rendered
    }
}

/// What a conversion couldn't do, by photo, filled in by the step that makes it: a step only
/// returns what reverts it (`UndoableSteps`).
final class JPEGConversionReport {
    var failures: [LibraryAsset.ID: any Error] = [:]
}

/// The files of a RAW of a folder about to be replaced by a JPEG.
nonisolated struct RAWFileConversion: Sendable {
    var assetID: LibraryAsset.ID
    var raw: URL
    /// The image shot with the RAW, and its identifier in the catalog.
    var twin: URL?
    var twinID: UUID?
    /// The JPEG to put in their place; nil keeps the twin.
    var rendered: URL?
}

/// Files to move to the trash and others to take back out of it, for one photo: what undoes a
/// conversion and, the other way round, makes it again.
nonisolated struct FileExchange: Hashable, Sendable {
    /// Images, which take their sidecar along, and sidecars alone; a sidecar that is gone is passed over.
    var removing: [URL]
    var restoring: [TrashedFile]
}

nonisolated extension PhotoFiles {
    /// Replaces a RAW by its JPEG and returns the exchange that reverts it. The RAW leaves last, once
    /// the JPEG is in place with its decisions, and a failure puts everything back as it was.
    static func convert(_ photo: RAWFileConversion, into trash: FileTrash) throws -> FileExchange {
        // A sidecar that can't be read stops the conversion: what it says would be lost.
        let decisions = try Sidecar.read(forImageAt: photo.raw)
        var trashed: [TrashedFile] = []
        var made: [URL] = []
        do {
            if let rendered = photo.rendered {
                if let twin = photo.twin {
                    trashed += try moveToTrash(twin, trash)
                }
                let jpeg = freeURL(for: rendered.lastPathComponent, in: photo.raw.deletingLastPathComponent())
                made.append(jpeg)
                try FileManager.default.copyItem(at: rendered, to: jpeg)
                try Sidecar.converted(from: decisions, over: nil, id: photo.twinID ?? UUID(), jpeg: jpeg).write(forImageAt: jpeg)
            } else if let twin = photo.twin {
                let own = try Sidecar.read(forImageAt: twin)
                let merged = Sidecar.converted(from: decisions, over: own, id: photo.twinID ?? UUID(), jpeg: twin)
                if merged != own, !(own == nil && merged.isEmpty) {
                    let sidecar = Sidecar.url(for: twin)
                    trashed += try moveToTrash(sidecar, trash)
                    made.append(sidecar)
                    try merged.write(forImageAt: twin)
                }
            } else {
                throw CocoaError(.fileNoSuchFile)
            }
            trashed += try moveToTrash(photo.raw, trash)
        } catch {
            for url in made {
                try? FileManager.default.removeItem(at: url)
                if !isSidecar(url) {
                    try? FileManager.default.removeItem(at: Sidecar.url(for: url))
                }
            }
            putBack(trashed)
            throw error
        }
        return FileExchange(removing: made, restoring: trashed)
    }

    /// Makes an exchange and returns the one that reverts it; all of it or nothing. It fails before
    /// moving anything when a file is no longer in the trash (emptied): the photo would be left
    /// without any file.
    static func exchange(_ exchange: FileExchange, into trash: FileTrash) throws -> FileExchange {
        if let gone = exchange.restoring.first(where: { !exists($0.trashed) }) {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: gone.original.path(percentEncoded: false)])
        }
        var removed: [TrashedFile] = []
        var restored: [TrashedFile] = []
        do {
            for url in exchange.removing {
                removed += try moveToTrash(url, trash)
            }
            for file in exchange.restoring {
                try FileManager.default.moveItem(at: file.trashed, to: file.original)
                restored.append(file)
            }
        } catch {
            for file in restored.reversed() {
                try? FileManager.default.moveItem(at: file.original, to: file.trashed)
            }
            putBack(removed)
            throw error
        }
        return FileExchange(removing: exchange.restoring.map(\.original), restoring: removed)
    }

    /// Moves an image with its sidecar, or a sidecar alone, which may be gone.
    private static func moveToTrash(_ url: URL, _ trash: FileTrash) throws -> [TrashedFile] {
        if isSidecar(url), !exists(url) {
            return []
        }
        var trashed: [TrashedFile] = []
        do {
            if let place = try trash.move(url) {
                trashed.append(TrashedFile(original: url, trashed: place))
            }
            let sidecar = Sidecar.url(for: url)
            if !isSidecar(url), exists(sidecar), let place = try trash.move(sidecar) {
                trashed.append(TrashedFile(original: sidecar, trashed: place))
            }
        } catch {
            putBack(trashed)
            throw error
        }
        return trashed
    }

    private static func putBack(_ files: [TrashedFile]) {
        for file in files {
            try? FileManager.default.moveItem(at: file.trashed, to: file.original)
        }
    }

    private static func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    /// Where a file of this name can go in `directory`: "IMG_1.jpg", else "IMG_1 2.jpg".
    private static func freeURL(for name: String, in directory: URL) -> URL {
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var url = directory.appendingPathComponent(name)
        var number = 2
        while exists(url) || exists(Sidecar.url(for: url)) {
            url = directory.appendingPathComponent("\(base) \(number)").appendingPathExtension(ext)
            number += 1
        }
        return url
    }
}

nonisolated extension Sidecar {
    /// What the JPEG that replaces a RAW keeps of it: every decision, those the JPEG had of its own
    /// (`own`) staying where the RAW had none. Not the edit nor its snapshots, which were made for the
    /// RAW: the JPEG's pixels have the edit. The date and the place are corrections only where the
    /// JPEG's header says something else.
    static func converted(from raw: Sidecar?, over own: Sidecar?, id: UUID, jpeg: URL) -> Sidecar {
        var sidecar = own ?? Sidecar(id: id)
        guard let raw else { return sidecar }
        sidecar.isFavorite = raw.isFavorite || sidecar.isFavorite
        sidecar.rating = raw.rating > 0 ? raw.rating : sidecar.rating
        sidecar.flag = raw.flag != .none ? raw.flag : sidecar.flag
        sidecar.keywords = raw.keywords + sidecar.keywords.filter { !raw.keywords.contains($0) }
        guard raw.captureDate != nil || raw.location != nil else { return sidecar }
        let header = try? ImageMetadataReader.read(jpeg)
        if let date = raw.captureDate {
            let isInFile = header?.captureDate.map { abs($0.timeIntervalSince(date)) < 1 } ?? false
            sidecar.captureDate = isInFile ? nil : date
        }
        if let location = raw.location {
            sidecar.location = LocationCorrection.between(file: header?.location, location: location.location)
        }
        return sidecar
    }
}
