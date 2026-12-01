import Foundation

/// The passes over every pixel of a retouch's work area around `PatchFill`: getting the pixels and
/// the painted region in, and the filled region out. Up to 6 million pixels each, so they live in
/// this optimized target too (seconds unoptimized for a large stroke, see `Package.swift`).
package enum FillPixels {
    /// A rectangle of pixels, rows from the top.
    package struct Rect: Equatable, Sendable {
        package var x: Int
        package var y: Int
        package var width: Int
        package var height: Int

        package init(x: Int, y: Int, width: Int, height: Int) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }
    }

    /// RGBA floats (four per pixel, alpha dropped) as the bitmap the fill works on.
    package static func bitmap(fromRGBA rgba: [Float], width: Int, height: Int) -> FillBitmap {
        let count = width * height
        precondition(rgba.count >= count * 4)
        var rgb = [Float](repeating: 0, count: count * 3)
        rgba.withUnsafeBufferPointer { source in
            rgb.withUnsafeMutableBufferPointer { target in
                for index in 0 ..< count {
                    target[index * 3] = source[index * 4]
                    target[index * 3 + 1] = source[index * 4 + 1]
                    target[index * 3 + 2] = source[index * 4 + 2]
                }
            }
        }
        return FillBitmap(width: width, height: height, rgb: rgb)
    }

    /// A gray mask drawn by Core Graphics turned into the fill's: 1 above mid-gray, 0 elsewhere.
    package static func threshold(_ mask: inout [UInt8]) {
        mask.withUnsafeMutableBufferPointer { buffer in
            for index in buffer.indices {
                buffer[index] = buffer[index] > 127 ? 1 : 0
            }
        }
    }

    /// The smallest rectangle holding every set pixel of a mask; nil for an empty one.
    package static func tightBounds(of mask: [UInt8], width: Int, height: Int) -> Rect? {
        precondition(mask.count >= width * height)
        var minX = width, minY = height, maxX = -1, maxY = -1
        mask.withUnsafeBufferPointer { buffer in
            for y in 0 ..< height {
                let row = y * width
                for x in 0 ..< width where buffer[row + x] != 0 {
                    if x < minX {
                        minX = x
                    }
                    if x > maxX {
                        maxX = x
                    }
                    if y < minY {
                        minY = y
                    }
                    if y > maxY {
                        maxY = y
                    }
                }
            }
        }
        return maxX < 0 ? nil : Rect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    /// The part of `filled` inside `bounds` as premultiplied RGBA floats: opaque where `hole` is
    /// set, transparent elsewhere. `hole` is the size of `filled`.
    package static func patch(of filled: FillBitmap, hole: [UInt8], in bounds: Rect) -> [Float] {
        let holeWidth = filled.width
        precondition(hole.count == filled.width * filled.height)
        precondition(bounds.x >= 0 && bounds.y >= 0 && bounds.x + bounds.width <= filled.width && bounds.y + bounds.height <= filled.height)
        var patch = [Float](repeating: 0, count: bounds.width * bounds.height * 4)
        filled.rgb.withUnsafeBufferPointer { rgb in
            hole.withUnsafeBufferPointer { hole in
                patch.withUnsafeMutableBufferPointer { patch in
                    for y in 0 ..< bounds.height {
                        for x in 0 ..< bounds.width {
                            let source = (bounds.y + y) * holeWidth + bounds.x + x
                            guard hole[source] != 0 else { continue }
                            let target = (y * bounds.width + x) * 4
                            patch[target] = rgb[source * 3]
                            patch[target + 1] = rgb[source * 3 + 1]
                            patch[target + 2] = rgb[source * 3 + 2]
                            patch[target + 3] = 1
                        }
                    }
                }
            }
        }
        return patch
    }
}
