import Foundation
import ImageIOKit
import UniformTypeIdentifiers

/// Where deleted files go: the system's Trash in the app, a folder in tests, which must leave the
/// user's Trash alone.
public nonisolated struct FileTrash: Sendable {
    /// Moves a file there and returns where it now is; nil when the system doesn't tell, and the
    /// file can't be put back.
    public var move: @Sendable (URL) throws -> URL?

    public init(move: @escaping @Sendable (URL) throws -> URL?) {
        self.move = move
    }

    /// The Trash of the volume the file is on. A sandboxed app can move a file there and back out of
    /// it for as long as it runs (checked with a sandboxed probe, see docs/PLAN.md).
    public static let system = FileTrash { url in
        var resulting: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        return resulting as URL?
    }

    /// A folder standing in for the Trash. As the Trash does, it renames a file whose name is taken.
    public static func folder(_ directory: URL) -> FileTrash {
        FileTrash { url in
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var destination = directory.appendingPathComponent(url.lastPathComponent)
            if FileManager.default.fileExists(atPath: destination.path(percentEncoded: false)) {
                destination = directory.appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)")
            }
            try FileManager.default.moveItem(at: url, to: destination)
            return destination
        }
    }
}

/// A file moved to the trash: where it was, and where it is now.
nonisolated struct TrashedFile: Hashable, Sendable {
    var original: URL
    var trashed: URL
}

/// A photo of another library on its way into a folder: its original files, written by that
/// library, and what it holds of the photo, for the sidecar of the copy.
nonisolated struct IncomingPhoto: Sendable {
    var files: [URL]
    var isFavorite = false
    var rating = 0
    var flag = ItemFlag.none
    var keywords: [String] = []
    var captureDate: Date?
    var location: GeoCoordinate?
    var recipeData: Data?
    var snapshotData: Data?
}

/// The edit the copy of a photo gets in place of the photo's own.
nonisolated struct CopiedEdit: Sendable {
    /// The image whose sidecar holds the edit: the one shown, of a pair.
    var image: URL
    /// Nil for a copy without any edit.
    var recipeData: Data?
}

/// A file moved, or to move, inside a library folder.
nonisolated struct FileMove: Hashable, Sendable {
    var from: URL
    var to: URL

    /// The same move the other way, what undoes it.
    var reversed: FileMove {
        FileMove(from: to, to: from)
    }
}

/// The files of the photos of a folder, handled as photos are: an image goes with its sidecar, and
/// a copy of a photo is a new photo with the same decisions. Every call blocks: run them off the
/// main actor.
nonisolated enum PhotoFiles {
    /// What a change to several files did: the images it went through for, the files it moved and the
    /// first failure. One file failing doesn't stop the others.
    struct Outcome: Sendable {
        /// The images moved or made, sidecars left out: one per photo.
        var images: [URL] = []
        /// Every file moved to the trash, sidecars included: what putting them back takes.
        var trashed: [TrashedFile] = []
        var firstError: (any Error)?
    }

    /// Moves images to the trash, each with its sidecar.
    static func trash(imagesAt urls: [URL], into trash: FileTrash) -> Outcome {
        var outcome = Outcome()
        for url in urls {
            do {
                let sidecar = Sidecar.url(for: url)
                let hasSidecar = FileManager.default.fileExists(atPath: sidecar.path(percentEncoded: false))
                if let trashed = try trash.move(url) {
                    outcome.trashed.append(TrashedFile(original: url, trashed: trashed))
                }
                outcome.images.append(url)
                // A sidecar left behind would only be an orphan; one that stays is no reason to fail.
                if hasSidecar, let trashed = try? trash.move(sidecar) {
                    outcome.trashed.append(TrashedFile(original: sidecar, trashed: trashed))
                }
            } catch {
                outcome.firstError = outcome.firstError ?? error
            }
        }
        return outcome
    }

    /// Moves files back from the trash to where they were. A file whose place was taken meanwhile
    /// stays in the trash.
    static func restore(_ files: [TrashedFile]) -> Outcome {
        var outcome = Outcome()
        for file in files {
            do {
                try FileManager.default.createDirectory(at: file.original.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: file.trashed, to: file.original)
                if !isSidecar(file.original) {
                    outcome.images.append(file.original)
                }
            } catch {
                outcome.firstError = outcome.firstError ?? error
            }
        }
        return outcome
    }

    /// Copies each photo next to itself. A photo is one image, or the images of a RAW + JPEG pair
    /// shown as one photo: they are copied under the same new name, so the copies pair up too.
    static func duplicate(_ photos: [[URL]], with edit: CopiedEdit? = nil) -> Outcome {
        var outcome = Outcome()
        for images in photos {
            do {
                try outcome.images.append(contentsOf: duplicate(images, with: edit))
            } catch {
                outcome.firstError = outcome.firstError ?? error
            }
        }
        return outcome
    }

    /// Copies the images of one photo, each with its sidecar, under the name the Finder gives a copy:
    /// "IMG_1 copy.jpg", then "IMG_1 copy 2.jpg". The copy's sidecar gets an identifier of its own: with
    /// the original's, the catalog would take one of the two files for the other. `edit` replaces the
    /// edit of the image it names.
    static func duplicate(_ images: [URL], with edit: CopiedEdit? = nil) throws -> [URL] {
        guard let first = images.first else { return [] }
        let stem = copyStem(for: images)
        var made: [URL] = []
        do {
            for image in images {
                let copy = first.deletingLastPathComponent().appendingPathComponent(stem).appendingPathExtension(image.pathExtension)
                try FileManager.default.copyItem(at: image, to: copy)
                made.append(copy)
                var sidecar = try Sidecar.read(forImageAt: image)
                if let edit, edit.image == image {
                    sidecar = sidecar ?? Sidecar()
                    sidecar?.recipeData = edit.recipeData
                }
                if var sidecar {
                    sidecar.id = UUID()
                    try sidecar.write(forImageAt: copy)
                }
            }
        } catch {
            // Half a copy is no copy.
            for copy in made {
                try? FileManager.default.removeItem(at: copy)
                try? FileManager.default.removeItem(at: Sidecar.url(for: copy))
            }
            throw error
        }
        return made
    }

    /// The first name of a copy that is free for every image of the photo.
    private static func copyStem(for images: [URL]) -> String {
        let directory = images[0].deletingLastPathComponent()
        let base = images[0].deletingPathExtension().lastPathComponent
        var number = 1
        while true {
            let stem = number == 1 ? "\(base) copy" : "\(base) copy \(number)"
            let isTaken = images.contains { image in
                let copy = directory.appendingPathComponent(stem).appendingPathExtension(image.pathExtension)
                return [copy, Sidecar.url(for: copy)].contains { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }
            }
            if !isTaken {
                return stem
            }
            number += 1
        }
    }

    /// Copies image files from elsewhere (dropped from the Finder or another app) into `directory`,
    /// as an import from a card does (`CameraImportFiles.placement`): a file of the same name and
    /// size there already isn't copied again, a name taken gives "IMG_1 2.jpg". Files that aren't
    /// images or videos that play are left out. Gives the copies made, one per file.
    static func copy(_ files: [URL], into directory: URL) -> Outcome {
        var outcome = Outcome()
        for file in files {
            do {
                let values = try file.resourceValues(forKeys: [.contentTypeKey, .fileSizeKey, .isRegularFileKey])
                guard values.isRegularFile == true, values.contentType.map(ListedFile.isListed) == true, case let .copy(destination) = CameraImportFiles.placement(name: file.lastPathComponent, byteSize: Int64(values.fileSize ?? 0),
                                                                                                                                                                   in: directory)
                else { continue }
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: file, to: destination)
                outcome.images.append(destination)
            } catch {
                outcome.firstError = outcome.firstError ?? error
            }
        }
        return outcome
    }

    /// Copies the files of a photo of another library into `directory`, with a sidecar of its own
    /// carrying what that library holds of it: the files under their own names, or all of them
    /// under the first name free for each ("IMG_1 2.RAF" with "IMG_1 2.JPG"), so a pair stays one;
    /// nothing when every file is there already with the same size. The sidecar goes with the photo
    /// the folder shows, the RAW of a pair; its date and place are corrections only where they
    /// differ from what the copied file says. Gives the files made.
    static func copy(_ photo: IncomingPhoto, into directory: URL) throws -> [URL] {
        guard !photo.files.isEmpty else { return [] }
        let sizes = photo.files.map { (try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0 }
        let allThere = zip(photo.files, sizes).allSatisfy { file, size in
            CameraImportFiles.placement(name: file.lastPathComponent, byteSize: size, in: directory) == .alreadyThere
        }
        guard !allThere else { return [] }
        let stem = freeStem(for: photo.files, in: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var made: [URL] = []
        do {
            for file in photo.files {
                let copy = directory.appendingPathComponent(stem).appendingPathExtension(file.pathExtension)
                try FileManager.default.copyItem(at: file, to: copy)
                made.append(copy)
            }
            let shown = made.first { (try? $0.resourceValues(forKeys: [.contentTypeKey]).contentType)?.conforms(to: .rawImage) == true } ?? made[0]
            let header = try? ImageMetadataReader.read(shown)
            var sidecar = Sidecar(id: UUID(), isFavorite: photo.isFavorite, rating: photo.rating, flag: photo.flag, keywords: photo.keywords,
                                  recipeData: photo.recipeData, snapshotData: photo.snapshotData)
            if let date = photo.captureDate, header?.captureDate.map({ abs($0.timeIntervalSince(date)) >= 1 }) ?? true {
                sidecar.captureDate = date
            }
            sidecar.location = LocationCorrection.between(file: header?.location, location: photo.location)
            if !sidecar.isEmpty {
                try sidecar.write(forImageAt: shown)
            }
        } catch {
            // Half a photo is no photo.
            for copy in made {
                try? FileManager.default.removeItem(at: copy)
                try? FileManager.default.removeItem(at: Sidecar.url(for: copy))
            }
            throw error
        }
        return made
    }

    /// The first name, the files' own or "IMG_1 2", free for every file of a photo in `directory`.
    private static func freeStem(for files: [URL], in directory: URL) -> String {
        let base = files[0].deletingPathExtension().lastPathComponent
        var number = 1
        while true {
            let stem = number == 1 ? base : "\(base) \(number)"
            let isTaken = files.contains { file in
                let copy = directory.appendingPathComponent(stem).appendingPathExtension(file.pathExtension)
                return [copy, Sidecar.url(for: copy)].contains { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }
            }
            if !isTaken {
                return stem
            }
            number += 1
        }
    }

    /// What moving photos did: the images of each photo that moved, from where to where, sidecars
    /// left out, and the first failure. One photo failing doesn't stop the others.
    struct MoveOutcome: Sendable {
        var moved: [[FileMove]] = []
        var firstError: (any Error)?
    }

    /// Moves photos, each image with its sidecar, after making `directory` when one is given. A photo
    /// is one image, or the images of a pair: it moves whole or not at all. Nothing is overwritten: a
    /// photo whose name is taken where it goes stays where it is.
    static func move(_ photos: [[FileMove]], creating directory: URL?) -> MoveOutcome {
        var outcome = MoveOutcome()
        if let directory {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            } catch {
                outcome.firstError = error
                return outcome
            }
        }
        for photo in photos {
            do {
                try move(photo)
                outcome.moved.append(photo)
            } catch {
                outcome.firstError = outcome.firstError ?? error
            }
        }
        return outcome
    }

    /// Moves the images of one photo with their sidecars, every file or none: half a pair moved would
    /// be two photos.
    private static func move(_ images: [FileMove]) throws {
        let files = images.flatMap { image in
            let sidecar = FileMove(from: Sidecar.url(for: image.from), to: Sidecar.url(for: image.to))
            return FileManager.default.fileExists(atPath: sidecar.from.path(percentEncoded: false)) ? [image, sidecar] : [image]
        }
        // Checked first, so a taken name leaves everything as it was. `moveItem` never overwrites either.
        if let taken = files.first(where: { FileManager.default.fileExists(atPath: $0.to.path(percentEncoded: false)) }) {
            throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: taken.to.path(percentEncoded: false)])
        }
        var done: [FileMove] = []
        do {
            for file in files {
                try FileManager.default.createDirectory(at: file.to.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: file.from, to: file.to)
                done.append(file)
            }
        } catch {
            for file in done.reversed() {
                try? FileManager.default.moveItem(at: file.to, to: file.from)
            }
            throw error
        }
    }

    /// Removes a directory Qaama made, once a move left it with nothing in it but what the Finder
    /// puts in any folder it shows (`.DS_Store`). A directory still holding anything else stays.
    static func removeIfEmpty(_ directory: URL) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false)),
              names.allSatisfy({ $0 == ".DS_Store" })
        else { return }
        try? FileManager.default.removeItem(at: directory)
    }

    static func isSidecar(_ url: URL) -> Bool {
        url.pathExtension == EditingFormat.sidecarExtension
    }
}
