// Feasibility probe: can the camera settings (camera, lens, aperture, shutter speed, ISO) of a Photos
// library be read without downloading originals from iCloud, from what Photos keeps on this Mac?
// See README.md. Not part of the app. Every request below forbids network access.

import Foundation
import ImageIO
import os
import Photos
import UniformTypeIdentifiers

// MARK: - Output

func say(_ text: String) {
    print(text)
    fflush(stdout)
}

func milliseconds(_ duration: Duration) -> Double {
    Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
}

// MARK: - Arguments

var count = 300
var verbose = false
var arguments = CommandLine.arguments.dropFirst().makeIterator()
while let argument = arguments.next() {
    switch argument {
    case "--count": count = Int(arguments.next() ?? "") ?? count
    case "--verbose": verbose = true
    default: say("unknown argument \(argument)"); exit(1)
    }
}

// MARK: - Camera settings in a header

/// What the filters would need, read from encoded image data. Nil fields are missing from the header.
struct CameraSettings: CustomStringConvertible {
    var model: String?
    var lens: String?
    var aperture: Double?
    var exposure: Double?
    var iso: Int?
    var pixelWidth = 0

    /// True when at least one of the exposure values is there: a header that kept the EXIF.
    var hasExposure: Bool { aperture != nil || exposure != nil || iso != nil }

    var description: String {
        let parts: [String] = [
            model ?? "-", lens ?? "-",
            aperture.map { String(format: "f/%.1f", $0) } ?? "-",
            exposure.map { $0 < 1 ? "1/\(Int((1 / $0).rounded())) s" : String(format: "%.1f s", $0) } ?? "-",
            iso.map { "ISO \($0)" } ?? "-",
            "\(pixelWidth) px",
        ]
        return parts.joined(separator: " | ")
    }

    init?(data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { return nil }
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let aux = properties[kCGImagePropertyExifAuxDictionary] as? [CFString: Any] ?? [:]
        model = tiff[kCGImagePropertyTIFFModel] as? String
        lens = exif[kCGImagePropertyExifLensModel] as? String ?? aux[kCGImagePropertyExifAuxLensModel] as? String
        aperture = exif[kCGImagePropertyExifFNumber] as? Double
        exposure = exif[kCGImagePropertyExifExposureTime] as? Double
        iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [Int])?.first
        pixelWidth = properties[kCGImagePropertyPixelWidth] as? Int ?? 0
    }
}

// MARK: - Requests, network forbidden

/// One way of asking Photos for image data, and what came back.
struct Outcome {
    var settings: CameraSettings?
    var bytes = 0
    var time: Double = 0
    var inCloud = false
    var error: String?
}

/// `PHImageManager.requestImageDataAndOrientation`: the image Photos would show, in full.
func imageData(for asset: PHAsset, version: PHImageRequestOptionsVersion, delivery: PHImageRequestOptionsDeliveryMode) -> Outcome {
    let options = PHImageRequestOptions()
    options.isNetworkAccessAllowed = false
    options.isSynchronous = true
    options.version = version
    options.deliveryMode = delivery
    options.progressHandler = { progress, error, _, _ in say("!! image progress \(progress)\(error.map { " error \(($0 as NSError).code)" } ?? "")") }
    var outcome = Outcome()
    let clock = ContinuousClock()
    let start = clock.now
    PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, info in
        if let data {
            outcome.bytes = data.count
            outcome.settings = CameraSettings(data: data)
        }
        outcome.inCloud = (info?[PHImageResultIsInCloudKey] as? Bool) ?? false
        if let error = info?[PHImageErrorKey] as? Error {
            outcome.error = (error as NSError).localizedDescription
        }
    }
    outcome.time = milliseconds(clock.now - start)
    return outcome
}

/// `PHAssetResourceManager.requestData` on one resource, stopped after the first chunks: a header
/// is at the start of the file, so an index would never need more.
func resourceHeader(_ resource: PHAssetResource) async -> Outcome {
    let options = PHAssetResourceRequestOptions()
    options.isNetworkAccessAllowed = false
    options.progressHandler = { progress in say("!! resource progress \(progress)") }
    let manager = PHAssetResourceManager.default()
    let clock = ContinuousClock()
    let start = clock.now
    let collected = OSAllocatedUnfairLock(initialState: (data: Data(), id: PHAssetResourceDataRequestID(0)))
    let error: String? = await withCheckedContinuation { continuation in
        let id = manager.requestData(for: resource, options: options, dataReceivedHandler: { chunk in
            let enough = collected.withLock { state -> Bool in
                state.data.append(chunk)
                return state.data.count >= 256 * 1024
            }
            if enough {
                manager.cancelDataRequest(collected.withLock { $0.id })
            }
        }, completionHandler: { error in
            let nsError = error as NSError?
            // Cancelling once the header is in reports an error; that one is a success here.
            let cancelled = nsError?.domain == NSCocoaErrorDomain && nsError?.code == NSUserCancelledError
            continuation.resume(returning: cancelled ? nil : nsError.map { "\($0.domain) \($0.code): \($0.localizedDescription)" })
        })
        collected.withLock { $0.id = id }
    }
    let data = collected.withLock { $0.data }
    var outcome = Outcome(bytes: data.count, time: milliseconds(clock.now - start), error: error)
    if !data.isEmpty {
        outcome.settings = CameraSettings(data: data)
    }
    return outcome
}

func resourceTypeName(_ type: PHAssetResourceType) -> String {
    switch type {
    case .photo: "photo"
    case .fullSizePhoto: "fullSizePhoto"
    case .alternatePhoto: "alternatePhoto"
    case .adjustmentBasePhoto: "adjustmentBasePhoto"
    case .adjustmentData: "adjustmentData"
    case .photoProxy: "photoProxy"
    case .video, .fullSizeVideo, .pairedVideo, .fullSizePairedVideo, .adjustmentBasePairedVideo, .adjustmentBaseVideo: "video"
    case .audio: "audio"
    @unknown default: "type \(type.rawValue)"
    }
}

// MARK: - Tally

/// Counts for one way of asking, over the sample.
struct Tally {
    var answered = 0
    var withExposure = 0
    var withLens = 0
    var inCloud = 0
    var errors: [String: Int] = [:]
    var times: [Double] = []
    var bytes: [Int] = []
    var widths: [Int] = []

    mutating func add(_ outcome: Outcome) {
        if outcome.bytes > 0 {
            answered += 1
            times.append(outcome.time)
            bytes.append(outcome.bytes)
            widths.append(outcome.settings?.pixelWidth ?? 0)
        }
        if outcome.settings?.hasExposure == true { withExposure += 1 }
        if outcome.settings?.lens != nil { withLens += 1 }
        if outcome.inCloud { inCloud += 1 }
        if let error = outcome.error, outcome.bytes == 0 { errors[error, default: 0] += 1 }
    }

    func median<T: Comparable>(_ values: [T]) -> T? {
        values.isEmpty ? nil : values.sorted()[values.count / 2]
    }

    func report(_ name: String, of total: Int) {
        say("\n\(name)")
        say("  data returned: \(answered)/\(total), with exposure values: \(withExposure), with a lens: \(withLens), said in iCloud: \(inCloud)")
        if let time = median(times), let size = median(bytes), let width = median(widths) {
            say(String(format: "  median: %.1f ms, %.0f kB, %d px wide; slowest %.0f ms", time, Double(size) / 1000, width, times.max() ?? 0))
        }
        for (error, count) in errors.sorted(by: { $0.value > $1.value }).prefix(4) {
            say("  \(count)× \(error)")
        }
    }
}

// MARK: - Run

let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
guard status == .authorized || status == .limited else {
    say("Photos access not granted (status \(status.rawValue))")
    exit(1)
}

let fetchOptions = PHFetchOptions()
fetchOptions.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
let all = PHAsset.fetchAssets(with: fetchOptions)
let step = max(1, all.count / count)
var sample: [PHAsset] = []
var index = 0
while index < all.count, sample.count < count {
    sample.append(all.object(at: index))
    index += step
}
say("\(all.count) photos in the library, \(sample.count) spread over every date")

var tallies: [String: Tally] = [:]
let ways = ["image current/fast", "image current/high", "image original/high"]
var resourceTallies: [String: Tally] = [:]
var resourceTotals: [String: Int] = [:]

for (position, asset) in sample.enumerated() {
    let outcomes = [
        imageData(for: asset, version: .current, delivery: .fastFormat),
        imageData(for: asset, version: .current, delivery: .highQualityFormat),
        imageData(for: asset, version: .original, delivery: .highQualityFormat),
    ]
    for (way, outcome) in zip(ways, outcomes) {
        tallies[way, default: Tally()].add(outcome)
    }
    var line = "\(position) \(asset.creationDate.map { String(describing: $0).prefix(10) } ?? "no date") \(asset.contentType.preferredFilenameExtension ?? asset.contentType.identifier)\(asset.hasAdjustments ? " edited" : "")"
    for resource in PHAssetResource.assetResources(for: asset) where resource.type != .adjustmentData {
        let name = resourceTypeName(resource.type)
        resourceTotals[name, default: 0] += 1
        let outcome = await resourceHeader(resource)
        resourceTallies[name, default: Tally()].add(outcome)
        line += "\n    resource \(name): \(outcome.bytes > 0 ? outcome.settings?.description ?? "no header" : "none (\(outcome.error ?? "-"))")"
    }
    if verbose {
        for (way, outcome) in zip(ways, outcomes) {
            line += "\n    \(way): \(outcome.bytes > 0 ? outcome.settings?.description ?? "no header" : "none\(outcome.inCloud ? ", in iCloud" : "") (\(outcome.error ?? "-"))")"
        }
        say(line)
    } else if position % 50 == 0 {
        say("\(position)…")
    }
}

for way in ways {
    tallies[way]?.report(way, of: sample.count)
}
for (name, total) in resourceTotals.sorted(by: { $0.key < $1.key }) {
    resourceTallies[name]?.report("resource \(name), first 256 kB", of: total)
}
