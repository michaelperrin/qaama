import Foundation
import UniformTypeIdentifiers

/// Image and video files from elsewhere (dropped from the Finder or another app) made into the photos a
/// library of its own creates (Apple Photos), as the files of a card are: a RAW and the JPEG of the
/// same name in the same folder become one photo, as a camera's pair is in Photos. Every call
/// blocks: run it off the main actor.
nonisolated enum DroppedPhotos {
    /// The photos of `files`, each file copied into `staging` first: the library takes its files
    /// away (`shouldMoveFile`), and the files dropped must stay where they are. Files that are
    /// neither images nor videos that play are left out; the order of the files is kept.
    static func photos(from files: [URL], staging: URL) throws -> [ImportedPhoto] {
        var groups: [String: [(url: URL, isRAW: Bool, isVideo: Bool)]] = [:]
        var order: [String] = []
        for file in files {
            guard let type = try? file.resourceValues(forKeys: [.contentTypeKey]).contentType, ListedFile.isListed(type) else { continue }
            // A video is a photo of its own, whatever image shares its name.
            let isVideo = ListedFile.isVideo(type)
            let key = isVideo ? file.path(percentEncoded: false).lowercased() : file.deletingPathExtension().path(percentEncoded: false).lowercased()
            if groups[key] == nil {
                order.append(key)
            }
            groups[key, default: []].append((file, type.conforms(to: .rawImage), isVideo))
        }
        var photos: [ImportedPhoto] = []
        for key in order {
            let group = groups[key] ?? []
            let isPair = group.count == 2 && group.contains { $0.isRAW } && group.contains { !$0.isRAW }
            let made = isPair ? [group] : group.map { [$0] }
            for files in made {
                try photos.append(ImportedPhoto(files: files.map { file in
                    // Each file in a folder of its own: two files dropped may have the same name.
                    let copy = staging.appendingPathComponent(UUID().uuidString, isDirectory: true).appendingPathComponent(file.url.lastPathComponent)
                    try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: file.url, to: copy)
                    return ImportedPhoto.File(url: copy, name: file.url.lastPathComponent, isRAW: file.isRAW, isMovie: file.isVideo)
                }))
            }
        }
        return photos
    }
}
