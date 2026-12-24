// Draws the three drops of the app icon with the light of the live orb, and the icon of the website.
//
//     swiftc -O design/icon/main.swift Packages/UI/Sources/UI/Orb/OrbShader.swift -o /tmp/gallium-icon
//     /tmp/gallium-icon App/AppIcon.icon/Assets website/public/icon.png
//
// Glass, shadows and the ground are set in App/AppIcon.icon with Icon Composer. macOS makes the light, dark, clear and
// tinted icon from it.

import AppKit
import Metal

struct U {
    var rx, ry, rz, low, high, fold, accent: SIMD4<Float>
    var size: Float = 0
    var phase, time, lobes, scale, ripple, gloss, halo: Float
}
let dev = MTLCreateSystemDefaultDevice()!
let queue = dev.makeCommandQueue()!
func rep(_ s: String, _ a: String, _ b: String) -> String {
    precondition(s.contains(a), a)
    return s.replacingOccurrences(of: a, with: b)
}
// See-through drop: clear in the middle, dense at the rim and in the lights.
let clear = rep(
    rep(
        OrbShader.source, "float cover = smoothstep(0.0, 0.09, facing);",
        "float cover = smoothstep(0.0, 0.09, facing); float light = max(pow(key, 26), pow(sheen, 22) * 0.6); float dense = clamp(0.70 + 0.30 * pow(grazing, 1.4) + light, 0.0, 1.0);"
    ), "alpha = max(alpha, cover);", "alpha = max(alpha, cover * dense);")
func pipe(_ src: String) -> MTLRenderPipelineState {
    let lib = try! dev.makeLibrary(source: src, options: nil)
    let d = MTLRenderPipelineDescriptor()
    d.vertexFunction = lib.makeFunction(name: "orbVertex")
    d.fragmentFunction = lib.makeFunction(name: "orbFragment")
    d.colorAttachments[0].pixelFormat = .bgra8Unorm
    return try! dev.makeRenderPipelineState(descriptor: d)
}
func render(_ p: MTLRenderPipelineState, _ u: U, _ n: Int = 1800) -> CGImage {
    let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: n, height: n, mipmapped: false)
    t.usage = .renderTarget
    t.storageMode = .shared
    let tex = dev.makeTexture(descriptor: t)!
    let b = queue.makeCommandBuffer()!
    let r = MTLRenderPassDescriptor()
    r.colorAttachments[0].texture = tex
    r.colorAttachments[0].loadAction = .clear
    r.colorAttachments[0].storeAction = .store
    r.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
    var u = u
    u.size = Float(n)
    let e = b.makeRenderCommandEncoder(descriptor: r)!
    e.setRenderPipelineState(p)
    e.setFragmentBytes(&u, length: MemoryLayout<U>.stride, index: 0)
    e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    e.endEncoding()
    b.commit()
    b.waitUntilCompleted()
    let c = CGContext(
        data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    tex.getBytes(c.data!, bytesPerRow: n * 4, from: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0)
    return c.makeImage()!
}
func orb(
    _ phase: Float, _ low: SIMD3<Float>, _ high: SIMD3<Float>, _ fold: SIMD3<Float>, _ accent: SIMD3<Float>,
    lobes: Float = 0.9, scale: Float = 1
) -> U {
    let y = phase * 0.54
    let x = sin(phase * 0.42) * 0.36
    return U(
        rx: [cos(y), 0, sin(y), 0], ry: [sin(x) * sin(y), cos(x), -sin(x) * cos(y), 0],
        rz: [-cos(x) * sin(y), sin(x), cos(x) * cos(y), 0], low: SIMD4(low, 1), high: SIMD4(high, 1),
        fold: SIMD4(fold, 1), accent: SIMD4(accent, 1), phase: phase, time: 0, lobes: lobes, scale: scale, ripple: 0,
        gloss: 1, halo: 0)
}
func canvas(_ size: Int) -> CGContext {
    let context = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.interpolationQuality = .high
    return context
}
func write(_ image: CGImage, _ file: String) {
    try! NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: URL(filePath: file))
}
/// Puts a drop on the 1024 canvas of the icon. Diameter and center in pixels, y downwards.
func placed(_ image: CGImage, _ diameter: CGFloat, _ x: CGFloat, _ y: CGFloat) -> CGImage {
    let context = canvas(1024)
    // The drop fills 59 % of the rendered picture.
    let side = diameter / 0.59
    context.draw(image, in: CGRect(x: x - side / 2, y: 1024 - y - side / 2, width: side, height: side))
    return context.makeImage()!
}
let out = CommandLine.arguments[1]
let tones = [
    orb(6.9, [1, 0.57, 0.05], [1, 0.69, 0.14], [0.90, 0.36, 0.01], [1, 0.80, 0.30], lobes: 0.45),
    orb(1.7, [0.98, 0.45, 0.02], [1, 0.58, 0.08], [0.66, 0.18, 0.0], [1, 0.68, 0.16], lobes: 0.5),
    orb(4.4, [0.90, 0.24, 0.01], [0.98, 0.36, 0.04], [0.44, 0.06, 0.0], [1, 0.50, 0.12], lobes: 0.5),
]
let place: [(CGFloat, CGFloat)] = [(398, 424), (626, 424), (512, 620)]
let see = pipe(clear)
let drops = (0..<3).map { placed(render(see, tones[$0]), $0 == 2 ? 530 : 505, place[$0].0, place[$0].1) }
for (i, drop) in drops.enumerated() { write(drop, "\(out)/drop\(i + 1).png") }

// The website shows the drops without a ground. The first one lies on top.
let whole = canvas(1024)
for drop in drops.reversed() { whole.draw(drop, in: CGRect(x: 0, y: 0, width: 1024, height: 1024)) }
let small = canvas(96)
small.draw(
    whole.makeImage()!.cropping(to: CGRect(x: 122, y: 130, width: 780, height: 780))!,
    in: CGRect(x: 0, y: 0, width: 96, height: 96))
write(small.makeImage()!, CommandLine.arguments[2])
