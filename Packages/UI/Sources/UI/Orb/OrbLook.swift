import Core
import Foundation
import simd

/// What a state looks like. Plain numbers, so that one look can flow into the next.
struct OrbLook: Equatable, Sendable {
    /// How fast the liquid moves.
    var flow: Float = 0.45
    /// Height of the lobes; 0 is a perfect ball.
    var lobes: Float = 0.7
    var scale: Float = 1
    /// Rings running outwards.
    var ripple: Float = 0
    var gloss: Float = 1
    var halo: Float = 1
    var coreLow = SIMD3<Float>(0.89, 0.38, 0.02)
    var coreHigh = SIMD3<Float>(0.97, 0.54, 0.08)
    var fold = SIMD3<Float>(0.44, 0.09, 0.005)
    var accent = SIMD3<Float>(0.98, 0.64, 0.10)

    /// Simple differences until the look of the states is chosen (ADR 0001).
    static func of(_ state: AppState) -> OrbLook {
        var look = OrbLook()
        switch state {
        case .idle: break
        case .listening:
            look.flow = 0.8
            look.lobes = 0.35
            look.scale = 1.05
            look.coreLow = [0.97, 0.52, 0.05]
            look.coreHigh = [1, 0.72, 0.20]
        case .thinking:
            look.flow = 2.6
            look.lobes = 1.3
            look.scale = 0.9
            look.fold = [0.26, 0.04, 0.03]
        case .working:
            look.flow = 1.5
            look.lobes = 1
            look.coreLow = [0.93, 0.26, 0.02]
            look.coreHigh = [1, 0.44, 0.08]
            look.fold = [0.36, 0.03, 0.01]
        case .speaking:
            look.flow = 0.7
            look.lobes = 0.15
            look.ripple = 1
            look.coreLow = [0.97, 0.50, 0.05]
            look.coreHigh = [1, 0.70, 0.18]
        case .paused:
            look.flow = 0
            look.lobes = 0.5
            look.scale = 0.9
            look.gloss = 0.45
            look.halo = 0
            look.coreLow = [0.46, 0.41, 0.36]
            look.coreHigh = [0.62, 0.57, 0.51]
            look.fold = [0.25, 0.21, 0.18]
            look.accent = [0.70, 0.65, 0.60]
        case .error:
            look.flow = 0.25
            look.lobes = 1.2
            look.scale = 0.95
            look.coreLow = [0.80, 0.08, 0.05]
            look.coreHigh = [0.96, 0.22, 0.12]
            look.fold = [0.22, 0, 0.01]
            look.accent = [1, 0.34, 0.20]
        case .done:
            look.flow = 0.3
            look.lobes = 0
            look.coreLow = [0.98, 0.64, 0.14]
            look.coreHigh = [1, 0.82, 0.36]
            look.fold = [0.70, 0.32, 0.04]
            look.accent = [1, 0.86, 0.50]
        }
        return look
    }

    /// Gallium cannot hear or work right now: at rest, without its color, but still alive.
    static let unable: OrbLook = {
        func gray(_ color: SIMD3<Float>) -> SIMD3<Float> {
            SIMD3(repeating: simd_dot(color, [0.2126, 0.7152, 0.0722]))
        }
        var look = of(.idle)
        (look.coreLow, look.coreHigh) = (gray(look.coreLow), gray(look.coreHigh))
        (look.fold, look.accent) = (gray(look.fold), gray(look.accent))
        look.halo = 0
        return look
    }()

    static func of(_ state: AppState, isUnable: Bool) -> OrbLook { isUnable ? unable : of(state) }

    func moved(to target: OrbLook, by share: Float) -> OrbLook {
        func step(_ path: WritableKeyPath<OrbLook, Float>, _ look: inout OrbLook) {
            look[keyPath: path] += (target[keyPath: path] - look[keyPath: path]) * share
        }
        var look = self
        for path in [\OrbLook.flow, \.lobes, \.scale, \.ripple, \.gloss, \.halo] { step(path, &look) }
        for path in [\OrbLook.coreLow, \.coreHigh, \.fold, \.accent] {
            look[keyPath: path] += (target[keyPath: path] - look[keyPath: path]) * share
        }
        return look
    }

    func isNear(_ other: OrbLook) -> Bool {
        abs(flow - other.flow) < 0.01 && abs(lobes - other.lobes) < 0.005 && abs(scale - other.scale) < 0.002
            && abs(ripple - other.ripple) < 0.01 && simd_distance(coreHigh, other.coreHigh) < 0.005
    }
}

/// Moves the orb from frame to frame.
struct OrbMotion: Sendable {
    /// The moment of the still picture.
    static let stillPhase: Float = 1.7

    private(set) var look: OrbLook
    private(set) var target: OrbLook
    /// Added up, because time multiplied by a changing speed would make the surface jump.
    private(set) var phase = OrbMotion.stillPhase
    private(set) var time: Float = 0
    private(set) var level: Float = 0
    private var state: AppState

    init(state: AppState, isUnable: Bool = false) {
        self.state = state
        look = .of(state, isUnable: isUnable)
        target = look
    }

    mutating func show(_ state: AppState, isUnable: Bool = false) {
        self.state = state
        target = .of(state, isUnable: isUnable)
    }

    /// - Parameter isStill: Reduce Motion. Color and shape still change, nothing moves by itself.
    mutating func advance(by seconds: Float, level newLevel: Float, isStill: Bool) {
        look = look.moved(to: target, by: 1 - exp(-seconds * (isStill ? 14 : 7)))
        // Up fast, down slowly, like a voice.
        let share = 1 - exp(-seconds * (newLevel > level ? 22 : 7))
        level += (min(max(newLevel, 0), 1) - level) * share
        guard !isStill else { return }
        phase += seconds * look.flow
        time += seconds
    }

    /// Whether the next frame would look the same.
    func isSettled(isStill: Bool) -> Bool {
        (isStill || target.flow == 0) && !followsVoice && look.isNear(target)
    }

    /// Whether the orb only waits, amber or gray, and has no change of look left to show.
    var isResting: Bool {
        !followsVoice && (target == .of(.idle) || target == .unable) && look.isNear(target)
    }

    private var followsVoice: Bool { state == .listening || state == .speaking }

    func uniforms(isStill: Bool, hasHalo: Bool) -> OrbUniforms {
        let y = phase * 0.54
        let x = sin(phase * 0.42) * 0.36
        let voice = followsVoice ? level : 0
        let breath = isStill || look.flow == 0 ? 0 : sin(time * 1.3) * 0.012
        let light = SIMD3<Float>(repeating: voice * 0.12)
        return OrbUniforms(
            rotationX: [cos(y), 0, sin(y), 0],
            rotationY: [sin(x) * sin(y), cos(x), -sin(x) * cos(y), 0],
            rotationZ: [-cos(x) * sin(y), sin(x), cos(x) * cos(y), 0],
            coreLow: SIMD4(look.coreLow + light, 1), coreHigh: SIMD4(look.coreHigh + light, 1),
            fold: SIMD4(look.fold, 1), accent: SIMD4(look.accent, 1),
            phase: phase, time: time, lobes: look.lobes + (isStill ? 0 : voice * 0.5),
            scale: look.scale + breath + (isStill ? 0 : voice * 0.10),
            ripple: look.ripple * (0.35 + 0.65 * voice), gloss: look.gloss, halo: hasHalo ? look.halo : 0)
    }
}

/// The memory layout of `Orb` in the shader.
struct OrbUniforms {
    var rotationX, rotationY, rotationZ: SIMD4<Float>
    var coreLow, coreHigh, fold, accent: SIMD4<Float>
    /// Edge length in pixels, set by the renderer.
    var size: Float = 0
    var phase, time, lobes: Float
    var scale, ripple, gloss, halo: Float
}
