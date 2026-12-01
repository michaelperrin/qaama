import CoreImage
import Foundation

/// The extents of the nodes of `image`'s graph marked `insertingIntermediate(cache: true)`, read
/// from Core Image's description of the graph (one node per line, "intermediate-cached … extent=[x y
/// width height]"): what a render of it adds to a context's cache of intermediates.
func cachedIntermediateExtents(in image: CIImage) throws -> [CGRect] {
    let pattern = try NSRegularExpression(pattern: #"intermediate-cached.*?extent=\[(-?[\d.]+) (-?[\d.]+) ([\d.]+) ([\d.]+)\]"#)
    return image.debugDescription.split(separator: "\n").compactMap { line in
        let line = String(line)
        guard let match = pattern.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { return nil }
        let values = (1 ... 4).compactMap { Range(match.range(at: $0), in: line).flatMap { Double(line[$0]) } }
        guard values.count == 4 else { return nil }
        return CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
    }
}
