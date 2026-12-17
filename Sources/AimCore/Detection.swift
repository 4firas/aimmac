import CoreGraphics
import Foundation

/// A box in top-left, y-down pixel coordinates within the model input.
public struct Detection: Equatable, Sendable {
    public var rect: CGRect
    public var confidence: Double
    public var classID: Int
    public var className: String

    public init(rect: CGRect, confidence: Double, classID: Int = 0, className: String = "Enemy") {
        self.rect = rect
        self.confidence = confidence
        self.classID = classID
        self.className = className
    }
}

public struct AimFrame: Equatable, Sendable {
    public let target: Detection?
    public let detections: [Detection]
    public let point: CGPoint?
    public let movement: CGPoint
    public let trigger: Bool
    public let locked: Bool
    public let fov: Double
    public let overloaded: Bool
}

extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }

    func iou(_ other: CGRect) -> Double {
        let w = min(maxX, other.maxX) - max(minX, other.minX)
        let h = min(maxY, other.maxY) - max(minY, other.minY)
        guard w > 0, h > 0 else { return 0 }
        let intersection = w * h
        return intersection / (width * height + other.width * other.height - intersection)
    }
}

extension CGPoint {
    static func + (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }
    static func - (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x - b.x, y: a.y - b.y) }
    static func * (a: CGPoint, k: Double) -> CGPoint { CGPoint(x: a.x * k, y: a.y * k) }
    var length: Double { hypot(x, y) }
}

extension Detection {
    func translated(_ offset: CGPoint) -> Self {
        var result = self
        result.rect = rect.offsetBy(dx: offset.x, dy: offset.y)
        return result
    }

    /// Preserve detector order after suppression, including ties between equal scores.
    static func filter(_ input: [Self], bounds: CGRect, minimum: Double, threshold: Double,
                       targetClass: String, clip: Bool, limit: Int? = nil) -> [Self] {
        guard !bounds.isEmpty else { return [] }
        var candidates = [(Int, Self)]()
        for (i, box) in input.enumerated() {
            let rect = box.rect
            guard box.classID >= 0, box.confidence.isFinite, box.confidence > 0, Float(box.confidence) >= Float(minimum),
                  targetClass == "Best Confidence" || targetClass == box.className,
                  rect.size.width > 0, rect.size.height > 0, rect.maxX.isFinite, rect.maxY.isFinite,
                  rect.minX.isFinite, rect.minY.isFinite else { continue }
            if clip {
                var clipped = box
                clipped.rect = rect.intersection(bounds)
                if !clipped.rect.isEmpty { candidates.append((i, clipped)) }
            } else if rect.midX >= bounds.minX && rect.midX <= bounds.maxX &&
                      rect.midY >= bounds.minY && rect.midY <= bounds.maxY {
                candidates.append((i, box))
            }
        }
        candidates.sort { $0.1.confidence > $1.1.confidence }
        var kept = [(Int, Self)]()
        for (index, box) in candidates {
            let suppressed = kept.contains { _, other in
                other.classID == box.classID && other.rect.iou(box.rect) >= threshold
            }
            if !suppressed {
                kept.append((index, box))
                if let limit, kept.count > limit { break }
            }
        }
        return kept.sorted { $0.0 < $1.0 }.map { $0.1 }
    }
}

extension AimSettings {
    public func aimPoint(_ rect: CGRect) -> CGPoint {
        let x = percentX ? rect.minX + rect.width * xPercent / 100 : rect.midX + xOffset
        let fraction = percentY ? 1 - yPercent / 100 : (alignment == .center ? 0.5 : alignment == .bottom ? 1 : 0)
        return CGPoint(x: x, y: rect.minY + rect.height * fraction + yOffset)
    }

    func bounds(_ visible: CGRect?) -> CGRect {
        let image = CGRect(x: 0, y: 0, width: imageSize, height: imageSize)
        return visible.map { image.intersection($0) } ?? image
    }
}
