import CoreGraphics
import Foundation

extension MovementPath {
    func command(_ end: CGPoint, sensitivity: Double) -> CGPoint {
        let t = min(1, max(0, 1 - sensitivity))
        switch self {
        case .linear: return end * t
        case .bezier: return end * (t * t * (3 - 2 * t))
        case .exponential: return end * pow(t + 0.2, 3)
        case .perlin:
            // Only two horizontal slices of the original Perlin grid are sampled.
            // For x in [0, .5], endpoint slopes are (+1,+1) at y=0 and (-1,-1) at y=100.
            let x = t * 0.5
            let fade = x * x * x * (x * (x * 6 - 15) + 10)
            let noise = 20 * (x - fade)
            let perpendicular = end.length > 0 ? CGPoint(x: -end.y, y: end.x) * (1 / end.length) : .zero
            return end * t + perpendicular * noise - CGPoint(x: 0.3, y: 0.3) * noise
        }
    }
}

struct PointerMotion: Sendable {
    private struct Axis: Sendable {
        var filtered = 0.0
        var remainder = 0.0
        var direction = 0.0

        mutating func step(_ command: Double, error: Double, frames: Double, smoothing: Double, jitter: Int) -> Double {
            let magnitude = abs(error)
            guard magnitude > 0.5, magnitude.isFinite, command.isFinite else { self = Axis(); return 0 }
            let sign = error > 0 ? 1.0 : -1.0
            if direction != sign { self = Axis(direction: sign) }
            guard frames > 0 else { return 0 }

            // The observation fixes direction and maximum travel even if lead or noise crosses zero.
            let speed = min(magnitude, max(0, command * sign))
            if filtered == 0 || speed == 0 || smoothing >= 1 {
                filtered = speed
            } else {
                filtered += (1 - pow(1 - max(0, smoothing), frames)) * (speed - filtered)
            }
            let limit = floor(abs(filtered) / 2)
            let offset = min(limit, max(-limit, Double(jitter)))
            let adjusted = min(magnitude, max(0, filtered + sign * offset))
            let delta = frames == 1 ? adjusted : magnitude * (1 - pow(1 - adjusted / magnitude, frames))
            let desired = min(floor(magnitude + 0.5), max(1, 150 * frames), delta + remainder)
            let pixels = floor(desired)
            remainder = desired - pixels
            return pixels * sign
        }
    }

    private var previous: Double?
    private var x = Axis()
    private var y = Axis()
    private var pausedAt: Double?
    private var predictor = MotionPredictor()
    private var path: MovementPath?
    private var method: PredictionMethod?

    mutating func pause(time: Double) {
        pausedAt = time
    }

    mutating func step(error: CGPoint, measured: CGPoint, time: Double, settings s: AimSettings) -> CGPoint {
        let desiredMethod = s.predictions ? s.predictionMethod : nil
        // Don't replay several corrections at once after a stall. Allow two
        // requested frame intervals for intentionally low capture rates.
        let fps = s.fpsLimit.rounded()
        let maxGap = max(1.0 / 15, fps > 0 ? 2 / fps : 0)
        if method != desiredMethod || previous.map({ time > $0 + maxGap }) == true {
            self = Self()
        }
        if path != s.movementPath {
            previous = nil
            x = Axis()
            y = Axis()
            pausedAt = nil
        }
        method = desiredMethod
        path = s.movementPath
        let predicted = s.predictions ? predictor.update(measured, time: time, settings: s) : measured
        let command = s.movementPath.command(predicted, sensitivity: s.sensitivity)
        let frames = (pausedAt ?? previous).map { min(pausedAt == nil ? 4 : 1, max(0, (time - $0) * 60)) } ?? 1
        previous = time
        pausedAt = nil
        let smoothing = s.emaEnabled ? s.smoothing : 1
        let jitter = Int(min(15, max(0, s.jitter)))
        let dx = jitter > 0 ? Int.random(in: -jitter...jitter) : 0
        let dy = jitter > 0 ? Int.random(in: -jitter...jitter) : 0
        return CGPoint(x: x.step(command.x, error: error.x, frames: frames, smoothing: smoothing, jitter: dx),
                       y: y.step(command.y, error: error.y, frames: frames, smoothing: smoothing, jitter: dy))
    }
}

struct MotionPredictor: Sendable {
    private var last: Double?
    private var observed = CGPoint.zero
    private var prediction = CGPoint.zero
    private var changedX = 0.0
    private var changedY = 0.0
    private var point = CGPoint.zero
    private var velocity = CGPoint.zero
    private var pp = 1.0
    private var pv = 0.0
    private var vv = 10_000.0
    private var history: [(time: Double, point: CGPoint)] = []

    mutating func update(_ input: CGPoint, time: Double, settings s: AimSettings) -> CGPoint {
        if let previous = last {
            guard time > previous else { return prediction }
            let estimate = estimate(input, time: time, dt: time - previous, settings: s)
            prediction.x = Self.limit(input.x, observed.x, estimate.x, time, &changedX)
            prediction.y = Self.limit(input.y, observed.y, estimate.y, time, &changedY)
        } else {
            point = input
            changedX = time
            changedY = time
            prediction = input
            if s.predictionMethod == .shalloe { history.append((time, input)) }
        }
        last = time
        observed = input
        return prediction
    }

    private static func limit(_ current: Double, _ previous: Double, _ estimate: Double,
                              _ time: Double, _ changed: inout Double) -> Double {
        if current != previous {
            changed = time
            if (current - previous) * (estimate - current) < 0 { return current }
        } else if time - changed >= 0.033 {
            return current
        }
        return estimate
    }

    private mutating func estimate(_ input: CGPoint, time: Double, dt: Double, settings s: AimSettings) -> CGPoint {
        switch s.predictionMethod {
        case .kalman:
            // Constant velocity, white acceleration noise. Both axes share the same covariance.
            let noise = 24_000.0
            pp += dt * (2 * pv + dt * vv) + noise * dt * dt * dt / 3
            pv += dt * vv + noise * dt * dt / 2
            let positionGain = pp / (pp + 0.5)
            let velocityGain = pv / (pp + 0.5)
            point = point + velocity * dt
            let delta = input - point
            point = point + delta * positionGain
            velocity = velocity + delta * velocityGain
            velocity.x = min(5_000, max(-5_000, velocity.x))
            velocity.y = min(5_000, max(-5_000, velocity.y))
            vv += noise * dt - velocityGain * pv
            pp *= 1 - positionGain
            pv *= 1 - positionGain
            return point + velocity * s.kalmanLead
        case .wise:
            let alpha = 1 - pow(0.5, 60 * dt)
            let delta = (input - point) * alpha
            velocity = velocity + (delta * (1 / dt) - velocity) * alpha
            point = point + delta
            return point + velocity * s.wiseLead
        case .shalloe:
            while history.count > 1 && time - history[0].time > 5.0 / 60 { history.removeFirst() }
            let oldest = history.first
            history.append((time, input))
            guard let oldest else { return input }
            return input + (input - oldest.point) * (s.shalloeMultiplier / (60 * (time - oldest.time)))
        }
    }
}
