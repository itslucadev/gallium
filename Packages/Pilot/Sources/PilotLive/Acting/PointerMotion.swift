import CoreGraphics
import Foundation

/// How Gallium's pointer moves. It swings from one place to the next on a curve with its tip ahead, straightens up when
/// it arrives and rocks while the model thinks. Points as in `InputEvent`; angles in radians, clockwise from straight up.
struct PointerMotion {
    /// The usual tilt of a pointer.
    static let restingAngle = -38 * Double.pi / 180
    /// From this part of the way on it straightens up.
    private static let arrival = 0.86
    static let clickDuration = 0.42

    private struct Flight {
        let from: CGPoint
        let control1: CGPoint
        let control2: CGPoint
        let to: CGPoint
        let duration: Double
        var time = 0.0

        /// Easing in and out, so that it neither jerks away nor bumps into its target.
        var progress: Double {
            let part = min(1, time / duration)
            return part < 0.5 ? 4 * pow(part, 3) : 1 - pow(2 - 2 * part, 3) / 2
        }

        func point(at t: Double) -> CGPoint {
            let s = 1 - t
            let (a, b, c, d) = (s * s * s, 3 * s * s * t, 3 * s * t * t, t * t * t)
            return CGPoint(
                x: a * from.x + b * control1.x + c * control2.x + d * to.x,
                y: a * from.y + b * control1.y + c * control2.y + d * to.y)
        }
    }

    private(set) var position: CGPoint
    private(set) var angle = Self.restingAngle
    var isThinking = false { didSet { if isThinking != oldValue { thinkingTime = 0 } } }
    private var turning = 0.0
    private var heading = Self.restingAngle
    private var flight: Flight?
    private var thinkingTime = 0.0
    private var clickTime: Double?

    init(at position: CGPoint) { self.position = position }

    var isMoving: Bool { flight != nil }

    /// Nothing changes any more until somebody calls.
    var isSettled: Bool {
        flight == nil && clickTime == nil && !isThinking && abs(turning) < 0.01
            && abs(angle - Self.restingAngle) < 0.005
    }

    /// 0 to 1 while a click is shown.
    var click: Double? { clickTime.map { min(1, $0 / Self.clickDuration) } }
    /// The pointer dips when it clicks.
    var scale: Double { click.map { 1 - 0.24 * sin(min(1, $0 * 2) * .pi) } ?? 1 }
    /// Size of the glow around it, which breathes while the model thinks.
    var glow: Double { isThinking ? 1 + 0.2 * sin(thinkingTime * 3.5) : 1 }

    /// Far ways take longer, but nobody has to wait for the pointer.
    static func duration(for distance: Double) -> Double { min(0.375, 0.16 + distance / 5600) }

    mutating func fly(to target: CGPoint) {
        let (dx, dy) = (target.x - position.x, target.y - position.y)
        let distance = hypot(dx, dy)
        guard distance > 1 else {
            position = target
            flight = nil
            return
        }
        let (x, y) = (dx / distance, dy / distance)
        // It leaves the way it points and comes round to the target from the outside of that turn.
        let (tipX, tipY) = (sin(Self.restingAngle), -cos(Self.restingAngle))
        let side = x * tipY - y * tipX > 0 ? -1.0 : 1
        flight = Flight(
            from: position,
            control1: CGPoint(
                x: position.x + (tipX * 0.2 + x * 0.12) * distance, y: position.y + (tipY * 0.2 + y * 0.12) * distance),
            control2: CGPoint(
                x: target.x - (x * 0.28 + y * side * 0.22) * distance,
                y: target.y - (y * 0.28 - x * side * 0.22) * distance),
            to: target, duration: Self.duration(for: distance))
    }

    mutating func jump(to target: CGPoint) {
        position = target
        flight = nil
        angle = Self.restingAngle
        turning = 0
    }

    mutating func press() { clickTime = 0 }

    mutating func advance(by seconds: Double) {
        // A spring needs small steps to stay calm after a stall.
        var rest = min(max(seconds, 0), 1)
        while rest > 0 {
            let step = min(rest, 1.0 / 120)
            advanceOnce(by: step)
            rest -= step
        }
    }

    private mutating func advanceOnce(by seconds: Double) {
        if let time = clickTime { clickTime = time + seconds < Self.clickDuration ? time + seconds : nil }
        var aim = Self.restingAngle
        if var flight {
            flight.time += seconds
            let next = flight.point(at: flight.progress)
            let (dx, dy) = (next.x - position.x, next.y - position.y)
            if hypot(dx, dy) > 0.1 { heading = atan2(dx, -dy) }
            if flight.progress < Self.arrival { aim = heading }
            position = next
            self.flight = flight.time < flight.duration ? flight : nil
            if self.flight == nil { position = flight.to }
        } else if isThinking {
            thinkingTime += seconds
            aim += 0.24 * sin(thinkingTime * 7) * min(1, thinkingTime * 3)
        }
        // The short way round.
        let difference = remainder(aim - angle, 2 * .pi)
        turning += (difference * 1040 - turning * 44) * seconds
        angle = remainder(angle + turning * seconds, 2 * .pi)
    }
}
