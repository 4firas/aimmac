import CoreGraphics
import Foundation

/// Keep one engine per live stream, on the inference queue. Reset after a model/display change.
public struct AimEngine: Sendable {
    // Keep untrusted or unusually dense output from stalling input release on the UI thread.
    private static let maximumCandidates = 4096
    private static let maximumTargets = 128
    private var selector = TargetSelector()
    private var motion = PointerMotion()
    private var active = false
    private var sticky = false
    private var time: Double?

    public init() {}
    public mutating func reset() { self = Self() }

    /// 'time' is monotonic seconds. Rectangles, cursor, movement and points use model pixels.
    /// 'origin' is the crop's top left in global pixel coordinates, needed for pointer-following crops.
    public mutating func process(_ detections: [Detection], settings s: AimSettings,
                                 time: Double, held: Bool = false, dynamicHeld: Bool = false,
                                 cursor: CGPoint? = nil, origin: CGPoint = .zero, visible: CGRect? = nil) -> AimFrame {
        let fov = s.effectiveFOV(dynamicHeld: dynamicHeld)
        guard time.isFinite, self.time.map({ $0 < time }) ?? true else {
            return AimFrame(target: nil, detections: [], point: nil, movement: .zero, trigger: false,
                            locked: selector.hasLock, fov: fov, overloaded: false)
        }
        guard detections.count <= Self.maximumCandidates else { return overload(fov: fov) }
        let active = held || s.constantTracking
        let sticky = active && s.stickyAim
        if active != self.active || self.sticky != sticky { reset() }
        self.active = active
        self.sticky = sticky
        self.time = time
        if selector.expire(time: time, grace: s.stickyGrace / 1_000, sticky: sticky) { motion = PointerMotion() }

        let floor = sticky && selector.hasLock ? s.decodeFloor : s.minimumConfidence / 100
        let valid = Detection.filter(detections, bounds: s.bounds(visible), minimum: floor, threshold: s.nmsThreshold,
                                     targetClass: s.targetClass, clip: false, limit: Self.maximumTargets)
        guard valid.count <= Self.maximumTargets else { return overload(fov: fov) }
        let crop = CGRect(origin: origin, size: CGSize(width: s.imageSize, height: s.imageSize))
        let selection = selector.select(valid, settings: s, time: time, sticky: sticky, fov: fov, crop: crop)
        if selection.changed { motion = PointerMotion() }
        var movement = CGPoint.zero
        let target = selection.target
        let point = target.map { s.aimPoint($0.rect) }
        if let point, active && s.aimAssist {
            let observed = point - CGPoint(x: crop.width / 2, y: crop.height / 2)
            movement = motion.step(error: observed, measured: observed + selection.adjustment, time: time, settings: s)
        } else if sticky && selector.hasLock && s.aimAssist {
            motion.pause(time: time)
        } else {
            motion = PointerMotion()
        }
        let cursorInside = cursor.flatMap { target?.rect.contains($0) } ?? false
        let trigger = s.autoTrigger && held && !s.constantTracking && target != nil && (!s.cursorCheck || cursorInside)
        return AimFrame(target: target, detections: valid, point: point, movement: movement,
                        trigger: trigger, locked: selector.hasLock, fov: fov, overloaded: false)
    }

    private mutating func overload(fov: Double) -> AimFrame {
        reset()
        return AimFrame(target: nil, detections: [], point: nil, movement: .zero,
                        trigger: false, locked: false, fov: fov, overloaded: true)
    }

    /// YOLO text format. Supply the full best-class output before target-class filtering.
    public static func trainingLabels(_ detections: [Detection], settings s: AimSettings, visible: CGRect? = nil) -> String {
        let size = Double(s.imageSize)
        let boxes = Detection.filter(detections, bounds: s.bounds(visible), minimum: s.minimumConfidence / 100,
                                     threshold: s.nmsThreshold, targetClass: "Best Confidence", clip: true)
        return boxes.map { box in
            let r = box.rect
            return "\(box.classID) \(r.midX / size) \(r.midY / size) \(r.width / size) \(r.height / size)\n"
        }.joined()
    }
}
