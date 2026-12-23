import Foundation
import LibraryKit

/// What can be done with the files of RAW photos that aren't worth keeping whole.
public nonisolated enum RAWFileCommand: CaseIterable, Hashable, Sendable {
    case convertToJPEG
    /// For a RAW + JPEG pair: the same as converting it, which keeps the camera's JPEG or, for an
    /// edited pair, makes one of the edit.
    case keepOnlyJPEG
    /// For a RAW + JPEG pair.
    case keepOnlyRAW

    /// The menu item, and the name of the undo.
    public var title: String {
        switch self {
        case .convertToJPEG: "Convert to JPEG"
        case .keepOnlyJPEG: "Keep Only JPEG"
        case .keepOnlyRAW: "Keep Only RAW"
        }
    }
}

/// Which of these commands suit some photos: one file of the two is kept when every RAW among them is
/// a RAW + JPEG pair, they are converted otherwise.
public nonisolated enum RAWFileChoice: Hashable, Sendable {
    case convert
    case keepOne(canKeepRAW: Bool)

    public func offers(_ command: RAWFileCommand) -> Bool {
        switch (self, command) {
        case (.convert, .convertToJPEG), (.keepOne, .keepOnlyJPEG): true
        case let (.keepOne(canKeepRAW), .keepOnlyRAW): canKeepRAW
        default: false
        }
    }

    /// Nil without any RAW among the photos. `isPair` tells what is known of each.
    public init?(_ assets: [LibraryAsset], isPair: (LibraryAsset) -> Bool) {
        let raws = Self.rawPhotos(of: assets)
        guard !raws.isEmpty else { return nil }
        self = raws.allSatisfy(isPair) ? .keepOne(canKeepRAW: raws.contains(where: Self.canKeepOnlyRAW)) : .convert
    }

    /// What a selection allows: its photos are only looked up when there are few enough of them to do
    /// so on every update of a menu; a larger one is taken to hold some RAW to convert.
    @MainActor
    public static func of(_ ids: Set<LibraryAsset.ID>, in source: any LibrarySource) -> RAWFileChoice? {
        guard ids.count <= AssetInfoModel.selectionLimit else { return .convert }
        return RAWFileChoice(ids.compactMap { source.asset(id: $0) }, isPair: source.isRAWPair)
    }

    /// The photos the commands are for, of a selection that may hold others.
    public static func rawPhotos(of assets: [LibraryAsset]) -> [LibraryAsset] {
        assets.filter { $0.isRAW && !$0.isVideo }
    }

    /// Whether the JPEG of this pair can go without changing what the photo shows. A pair Photos
    /// holds as one photo (no `pairedAssetID`) was edited on its JPEG: the edit can't be carried to the RAW.
    public static func canKeepOnlyRAW(_ pair: LibraryAsset) -> Bool {
        pair.pairedAssetID != nil || !pair.hasEdit
    }
}

/// A command on RAW files about to run: its photos, and what to ask before.
public struct RAWFileRequest {
    public let command: RAWFileCommand
    /// The photos the command changes; the others of the selection are left out.
    public let assets: [LibraryAsset]
    public let title: String
    public let message: String
    /// The button that confirms.
    public let action: String

    /// Looks up the files of each RAW; nil when the command is for none of the photos.
    public static func make(_ command: RAWFileCommand, for assets: [LibraryAsset], in source: any LibrarySource) async -> RAWFileRequest? {
        let raws = RAWFileChoice.rawPhotos(of: assets)
        return command == .keepOnlyRAW ? await keepingRAW(raws, in: source) : await makingJPEGs(command, of: raws, in: source)
    }

    private static func keepingRAW(_ raws: [LibraryAsset], in source: any LibrarySource) async -> RAWFileRequest? {
        var kept: [LibraryAsset] = []
        var skipped = 0
        for asset in raws where await source.resourceInfo(for: asset).hasJPEGTwin {
            if RAWFileChoice.canKeepOnlyRAW(asset) {
                kept.append(asset)
            } else {
                skipped += 1
            }
        }
        guard !kept.isEmpty else { return nil }
        var sentences = [source.keepRAWNotice(for: kept)]
        if skipped > 0 {
            sentences.append(skipped == 1 ? "1 edited pair is left as it is: its edit was made on the JPEG."
                : "\(skipped.formatted()) edited pairs are left as they are: their edits were made on the JPEG.")
        }
        return RAWFileRequest(command: .keepOnlyRAW, assets: kept, title: title("Keep only the RAW", kept.count),
                              message: sentences.joined(separator: " "), action: "Keep RAW")
    }

    private static func makingJPEGs(_ command: RAWFileCommand, of raws: [LibraryAsset], in source: any LibrarySource) async -> RAWFileRequest? {
        guard !raws.isEmpty else { return nil }
        // Pairs that keep the camera's JPEG, and pairs that get a new one in its place.
        var kept = 0, replaced = 0
        for asset in raws where await source.resourceInfo(for: asset).hasJPEGTwin {
            if !asset.hasEdit, await source.hasCameraJPEG(for: asset) {
                kept += 1
            } else {
                replaced += 1
            }
        }
        let isOne = raws.count == 1
        var sentences = [source.conversionNotice(for: raws)]
        if kept == raws.count {
            sentences.append(isOne ? "The camera’s JPEG is kept as it is." : "The camera’s JPEGs are kept as they are.")
        } else if kept > 0 {
            sentences.append("\(kept.formatted()) of them \(kept == 1 ? "keeps" : "keep") the camera’s JPEG as it is.")
        }
        if replaced > 0 {
            sentences.append(isOne ? "A new JPEG, edits included, replaces the camera’s."
                : "For \(replaced.formatted()) of them, a new JPEG, edits included, replaces the camera’s.")
        }
        if raws.contains(where: \.hasEdit) {
            sentences.append("Edits become part of the JPEG and can’t be changed afterwards.")
        }
        let isKeeping = command == .keepOnlyJPEG
        return RAWFileRequest(command: command, assets: raws,
                              title: isKeeping ? title("Keep only the JPEG", raws.count)
                                  : isOne ? "Convert this RAW photo to JPEG?" : "Convert \(raws.count.formatted()) RAW photos to JPEG?",
                              message: sentences.joined(separator: " "), action: isKeeping ? "Keep JPEG" : "Convert")
    }

    private static func title(_ verb: String, _ count: Int) -> String {
        count == 1 ? "\(verb) of this photo?" : "\(verb) of \(count.formatted()) photos?"
    }
}
