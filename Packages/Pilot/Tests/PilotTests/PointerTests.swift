import CoreGraphics
import Testing

@testable import PilotLive

struct PointerTests {
    private func fly(to target: CGPoint, each: (PointerMotion) -> Void = { _ in }) -> PointerMotion {
        var motion = PointerMotion(at: CGPoint(x: 500, y: 40))
        motion.fly(to: target)
        for _ in 0..<200 where motion.isMoving {
            motion.advance(by: 1 / 120)
            each(motion)
        }
        return motion
    }

    @Test(arguments: [CGPoint(x: 900, y: 700), CGPoint(x: 20, y: 60), CGPoint(x: 500, y: 0), CGPoint(x: 501, y: 42)])
    func arrivesExactlyAndSoon(_ target: CGPoint) {
        let motion = fly(to: target)
        #expect(!motion.isMoving)
        #expect(motion.position == target)
        #expect(PointerMotion.duration(for: 5000) <= 0.375)
    }

    @Test func swingsOnACurveWithItsTipAhead() {
        var farthest = 0.0
        var angles: [Double] = []
        _ = fly(to: CGPoint(x: 500, y: 640)) {
            farthest = max(farthest, abs($0.position.x - 500))
            angles.append(abs($0.angle))
        }
        #expect(farthest > 20 && farthest < 200)
        // Straight down, half a turn from the top.
        #expect(angles.contains { $0 > 2.4 })
    }

    @Test func straightensUpAndComesToRest() {
        var motion = fly(to: CGPoint(x: 900, y: 700))
        motion.press()
        #expect(!motion.isSettled)
        motion.advance(by: 1)
        #expect(motion.isSettled && motion.click == nil && motion.scale == 1)
        #expect(abs(motion.angle - PointerMotion.restingAngle) < 0.01)
    }

    @Test func rocksWhileTheModelThinksWithoutLeavingItsPlace() {
        var motion = fly(to: CGPoint(x: 900, y: 700))
        motion.isThinking = true
        var angles: [Double] = []
        for _ in 0..<240 {
            motion.advance(by: 1 / 120)
            angles.append(motion.angle - PointerMotion.restingAngle)
        }
        #expect((angles.max() ?? 0) > 0.08 && (angles.min() ?? 0) < -0.08)
        #expect(angles.allSatisfy { abs($0) < 0.5 })
        #expect(motion.position == CGPoint(x: 900, y: 700))
        #expect(!motion.isSettled)
        motion.isThinking = false
        motion.advance(by: 1)
        #expect(motion.isSettled)
    }
}

/// Draws into memory only.
@MainActor @Test func theTipPointsUpToTheLeft() throws {
    let view = PointerCanvas(frame: CGRect(x: 0, y: 0, width: 96, height: 96))
    view.show(PointerMotion(at: .zero))
    var pixels = [UInt8](repeating: 0, count: 96 * 96 * 4)
    let isSolid = try pixels.withUnsafeMutableBytes { buffer in
        let context = try #require(
            CGContext(
                data: buffer.baseAddress, width: 96, height: 96, bitsPerComponent: 8, bytesPerRow: 96 * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        try #require(view.layer).render(in: context)
        // Rows from the top; the tip is in the middle.
        return { (x: Int, y: Int) in buffer[(y * 96 + x) * 4 + 3] > 240 }(56, 58)
            && !{ (x: Int, y: Int) in buffer[(y * 96 + x) * 4 + 3] > 240 }(56, 38)
    }
    #expect(isSolid)
}
