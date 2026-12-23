import AppKit
import Metal
import OSLog
import QuartzCore

/// Draws orbs with Metal. One for the whole app.
@MainActor
final class OrbRenderer {
    /// Nil if Metal is not available; the orb is then a plain drop.
    static let shared: OrbRenderer? = {
        do { return try OrbRenderer() } catch {
            Logger(subsystem: "app.getgallium", category: "orb").error("no orb: \(String(describing: error))")
            return nil
        }
    }()

    private enum Failure: Error { case noDevice, noShader }

    let device: any MTLDevice
    private let queue: any MTLCommandQueue
    private let pipeline: any MTLRenderPipelineState

    private init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw Failure.noDevice
        }
        let library = try device.makeLibrary(source: OrbShader.source, options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "orbVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "orbFragment")
        descriptor.colorAttachments[0]?.pixelFormat = .bgra8Unorm
        self.device = device
        self.queue = queue
        pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
    }

    func draw(_ orb: OrbUniforms, on layer: CAMetalLayer) {
        guard let drawable = layer.nextDrawable(), let buffer = queue.makeCommandBuffer() else { return }
        encode(orb, into: drawable.texture, buffer)
        buffer.present(drawable)
        buffer.commit()
    }

    /// A still picture, for places that cannot show a Metal layer.
    func image(_ orb: OrbUniforms, pixels: Int) -> CGImage? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: pixels, height: pixels, mipmapped: false)
        descriptor.usage = .renderTarget
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor), let buffer = queue.makeCommandBuffer(),
            let space = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }
        encode(orb, into: texture, buffer)
        buffer.commit()
        buffer.waitUntilCompleted()
        let format = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard
            let context = CGContext(
                data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: pixels * 4, space: space,
                bitmapInfo: format), let data = context.data
        else { return nil }
        texture.getBytes(
            data, bytesPerRow: pixels * 4, from: MTLRegionMake2D(0, 0, pixels, pixels), mipmapLevel: 0)
        return context.makeImage()
    }

    private func encode(_ orb: OrbUniforms, into texture: any MTLTexture, _ buffer: any MTLCommandBuffer) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0]?.texture = texture
        pass.colorAttachments[0]?.loadAction = .clear
        pass.colorAttachments[0]?.storeAction = .store
        pass.colorAttachments[0]?.clearColor = MTLClearColorMake(0, 0, 0, 0)
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        var orb = orb
        orb.size = Float(texture.width)
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&orb, length: MemoryLayout<OrbUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }
}
