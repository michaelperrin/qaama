import CoreImage
import Foundation
import Metal

/// What `CanvasRenderer.draw(in:)` does, into a texture of our own: a Metal `CIContext` caching
/// intermediates as the canvas's does, the image fitted to the texture over black, sRGB,
/// premultiplied. A draw returns once the GPU has finished, so its duration is the latency of one
/// slider position. (`CanvasRenderer.render(_:into:commandBuffer:pointScale:)` is internal.)
final class OffscreenCanvas {
    let device: MTLDevice
    let context: CIContext
    private let queue: MTLCommandQueue
    private let texture: MTLTexture
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    var size: CGSize {
        CGSize(width: texture.width, height: texture.height)
    }

    init(width: Int, height: Int) throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw BenchSetupError("No Metal device") }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite, .renderTarget]
        descriptor.storageMode = .private
        guard let texture = device.makeTexture(descriptor: descriptor) else { throw BenchSetupError("No texture") }
        self.device = device
        self.queue = queue
        self.texture = texture
        context = CIContext(mtlCommandQueue: queue, options: [.cacheIntermediates: true, .name: "Qaama bench canvas"])
    }

    /// Renders `image` fitted to the texture and waits for the GPU.
    func draw(_ image: CIImage) throws {
        let bounds = CGRect(origin: .zero, size: size)
        let extent = image.extent
        let scale = min(bounds.width / extent.width, bounds.height / extent.height)
        let placed = image
            .transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(translationX: (bounds.width - extent.width * scale) / 2, y: (bounds.height - extent.height * scale) / 2))
        let composed = placed.composited(over: CIImage(color: .black).cropped(to: bounds))
        guard let commandBuffer = queue.makeCommandBuffer() else { throw BenchSetupError("No command buffer") }
        let destination = CIRenderDestination(mtlTexture: texture, commandBuffer: commandBuffer)
        destination.colorSpace = colorSpace
        destination.alphaMode = .premultiplied
        try context.startTask(toRender: composed, from: bounds, to: destination, at: .zero)
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        if let error = commandBuffer.error {
            throw error
        }
    }
}
