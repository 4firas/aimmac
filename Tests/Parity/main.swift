import CoreGraphics
import Foundation

var count = 0
var largestDifference = 0.0

func compare(_ type: String, _ values: Double...) {
    count += 1
    guard let line = readLine() else { fatalError("Missing upstream result at row \(count)") }
    let fields = line.split(separator: " ")
    guard fields.count == values.count + 1, fields[0] == type else {
        fatalError("Unexpected upstream result at row \(count) • \(line)")
    }
    for (i, value) in values.enumerated() {
        let diff = abs(value - (Double(fields[i + 1]) ?? .nan))
        let tolerance = type != "T" && i < 2 ? 0.00001 : 0
        guard diff <= tolerance else {
            fatalError("Mismatch at row \(count) • upstream \(line) • native \(values)")
        }
        largestDifference = max(largestDifference, diff)
    }
}

func position(_ i: Int) -> CGPoint { CGPoint(x: i % 200 - 105, y: (i * 11 / 2) % 60 - 20) }

var s = AimSettings()
s.jitter = 0
s.emaEnabled = true
for path in [MovementPath.bezier, .exponential, .linear, .perlin] {
    var pointer = PointerMotion()
    s.movementPath = path
    for i in 0..<200 {
        let v = position(i)
        s.sensitivity = 0.01 + Double(i % 100) * 0.01
        let c = path.command(v, sensitivity: s.sensitivity)
        let m = pointer.step(error: v, measured: v, time: Double(i) * 0.02, settings: s)
        compare("M", c.x, c.y, m.x, m.y)
    }
}
for method in [PredictionMethod.kalman, .wise, .shalloe] {
    s.predictionMethod = method
    var model = MotionPredictor()
    for i in 0..<200 {
        let p = model.update(position(i), time: Double(i) * 0.02, settings: s)
        compare("P", p.x, p.y)
    }
}
for sticky in [true, false] {
    var selector = TargetSelector()
    for i in 0..<400 {
        var boxes = [Detection]()
        for j in 0..<6 where (i + j * 3) % 23 >= 3 {
            let x = (i * (j + 1) * 3 + j * 53) % 260 + 190
            let y = (i * 3 + j * 37) % 100 + 270
            boxes.append(Detection(rect: CGRect(x: x - 15, y: y - 30, width: 30, height: 60),
                                   confidence: (i + j) % 9 == 0 ? 0.32 : 0.80))
        }
        let t = Double(i) * 0.02
        _ = selector.expire(time: t, grace: 0.15, sticky: sticky)
        let result = selector.select(boxes, settings: s, time: t, sticky: sticky, fov: 640,
                                     crop: CGRect(x: 0, y: 0, width: 640, height: 640))
        compare("T", Double(result.target?.rect.midX ?? -1), Double(result.target?.rect.midY ?? -1), selector.hasLock ? 1 : 0)
    }
}
precondition(count == 2200 && readLine() == nil)
print("Matched \(count) upstream results. Maximum per-axis difference \(largestDifference) px.")
