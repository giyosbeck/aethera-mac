import CoreGraphics
import Foundation
import Metal
import OSLog

/// Draws the character: `VisiEngine.cells` through visi's shader, onto a layer's texture or into an image. One for the
/// whole app. The shader is compiled from its source the first time it is wanted (macOS keeps the result), so a build
/// needs no Metal toolchain.
final class VisiRenderer: Sendable {
    enum Failure: Error { case noMetal }

    /// The outline of one figure, as the shader reads it: 512 half-widths in three rows.
    final class Outline {
        fileprivate let texture: any MTLTexture
        fileprivate var version = 0
        fileprivate init(_ texture: any MTLTexture) { self.texture = texture }
    }

    static let format = MTLPixelFormat.bgra8Unorm
    static let colours = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let log = Logger(subsystem: "uz.aethera.mac", category: "face")

    let device: any MTLDevice
    private let queue: any MTLCommandQueue
    private let pipeline: any MTLRenderPipelineState

    /// Compiled once, off the main thread. Nil on a Mac without Metal: then there is no face, and nothing else changes.
    private static let compiled = Task.detached(priority: .userInitiated) { () -> VisiRenderer? in
        do { return try VisiRenderer() } catch {
            log.error("the face's shader didn't compile: \(error)")
            return nil
        }
    }
    static func shared() async -> VisiRenderer? { await compiled.value }

    init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw Failure.noMetal }
        let library = try device.makeLibrary(source: VisiShader.source, options: nil)
        let wanted = MTLRenderPipelineDescriptor()
        wanted.vertexFunction = library.makeFunction(name: "visiVertex")
        wanted.fragmentFunction = library.makeFunction(name: "visiFragment")
        wanted.colorAttachments[0].pixelFormat = Self.format
        (self.device, self.queue) = (device, queue)
        pipeline = try device.makeRenderPipelineState(descriptor: wanted)
    }

    func makeOutline() -> Outline? {
        let wanted = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r16Unorm, width: VisiHead.samples, height: 3, mipmapped: false)
        wanted.usage = .shaderRead
        return device.makeTexture(descriptor: wanted).map(Outline.init)
    }

    /// Draws one picture. The caller presents and commits.
    func draw(_ engine: VisiEngine, size: CGSize, scale: Double, framing: VisiFraming, outline: Outline, to target: any MTLTexture)
        -> (any MTLCommandBuffer)? {
        if outline.version != engine.outline {
            engine.figure.outline().values.withUnsafeBytes {
                outline.texture.replace(region: MTLRegionMake2D(0, 0, VisiHead.samples, 3), mipmapLevel: 0,
                                        withBytes: $0.baseAddress!, bytesPerRow: VisiHead.samples * 2)
            }
            outline.version = engine.outline
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor()
        pass.colorAttachments[0].storeAction = .store
        guard let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encoder.setRenderPipelineState(pipeline)
        engine.cells(size: size, scale: scale, framing: framing).withUnsafeBytes {
            encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 0)
        }
        encoder.setFragmentTexture(outline.texture, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return buffer
    }

    /// A picture of this moment, for screenshots and tests (`ImageRenderer` can't draw a Metal layer).
    func image(_ engine: VisiEngine, size: CGSize, scale: Double, framing: VisiFraming) -> CGImage? {
        let width = Int((size.width * scale).rounded()), height = Int((size.height * scale).rounded())
        let wanted = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.format, width: width, height: height, mipmapped: false)
        wanted.usage = [.renderTarget, .shaderRead]
        wanted.storageMode = .shared
        guard let target = device.makeTexture(descriptor: wanted), let outline = makeOutline(),
              let buffer = draw(engine, size: size, scale: scale, framing: framing, outline: outline, to: target) else { return nil }
        buffer.commit()
        buffer.waitUntilCompleted()
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        target.getBytes(&pixels, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        let layout = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        return CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                         space: Self.colours, bitmapInfo: layout)?.makeImage()
    }
}
