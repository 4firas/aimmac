import COrt
import Foundation

/// Aimmy exports normally have shape [1, 4 + classes, boxes]. Older catalogue
/// files also include box-major tensors. Only infer a legacy raw grid when both
/// its anchor count and its warmup coordinates match the undecoded format.
struct Layout {
    let labels: [Int: String]
    let yolox: Bool
    let boxMajor: Bool
    let channels: Int
    let boxes: Int
    let width: Int
    let height: Int

    init(output: AimOutput, width: Int, height: Int, names: [Int: String]) throws {
        let rows = Int(output.rows), cols = Int(output.columns)
        let expected = (names.keys.max() ?? -1) + 5
        let major: Bool
        if !names.isEmpty, rows == expected || cols == expected {
            major = cols == expected
        } else if rows < 5 || cols < 5 {
            major = rows < 5
        } else {
            major = rows > cols
        }
        let channels = major ? cols : rows
        let boxes = major ? rows : cols
        guard (5...4100).contains(channels), (1...500_000).contains(boxes) else {
            throw DetectionError("Expected 4 box coordinates followed by class scores.")
        }
        let gridCount = [8, 16, 32].reduce(0) { $0 + (width / $1) * (height / $1) }
        var raw = false
        if major, channels >= 6, boxes == gridCount, names.isEmpty, let p = output.values {
            // A raw grid has cell-relative offsets and logarithmic widths and heights.
            let end = (boxes - 1) * channels
            if abs(p[end]) < 16, abs(p[end+1]) < 16 {
                raw = (0..<boxes).contains { p[$0 * channels + 2] < 0 || p[$0 * channels + 3] < 0 }
            }
        }
        let numClasses = channels - (raw ? 5 : 4)
        guard names.isEmpty || numClasses == expected - 4 else {
            throw DetectionError("Class metadata disagrees with the tensor. Use a raw YOLOv8 detection export.")
        }
        self.width = width
        self.height = height
        self.yolox = raw
        self.boxMajor = major
        self.channels = channels
        self.boxes = boxes
        self.labels = Dictionary(uniqueKeysWithValues: (0..<numClasses).map { id in
            (id, names[id] ?? (numClasses == 1 ? "Enemy" : "Class_\(id)"))
        })
    }

    /// Ultralytics writes Python dict literals, JSON maps or lists as ONNX metadata.
    static func names(_ text: String) -> [Int: String] {
        guard !text.isEmpty, text.utf8.count < 1_048_576 else { return [:] }
        if let array = try? JSONDecoder().decode([String].self, from: Data(text.utf8)), array.count <= 4096 {
            return Dictionary(uniqueKeysWithValues: array.enumerated().map { ($0, $1) })
        }
        let pattern = #"["']?([0-9]{1,4})["']?\s*:\s*(?:'((?:[^'\\]|\\.)*)'|"((?:[^"\\]|\\.)*)")"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [:] }
        let string = text as NSString
        var result = [Int: String]()
        for match in regex.matches(in: text, range: NSRange(location: 0, length: string.length)) {
            guard let id = Int(string.substring(with: match.range(at: 1))), (0..<4096).contains(id) else { continue }
            let range = match.range(at: 2).location == NSNotFound ? match.range(at: 3) : match.range(at: 2)
            let name = string.substring(with: range)
            result[id] = name.replacingOccurrences(of: "\\'", with: "'").replacingOccurrences(of: "\\\"", with: "\"")
        }
        return result
    }

    func decode(_ data: AimOutput, bounds: CGRect, confidence: Double, iou: Double, classID: Int?, clip: Bool) throws -> [ModelDetection] {
        guard data.rows == (boxMajor ? boxes : channels), data.columns == (boxMajor ? channels : boxes),
              data.scaledWidth > 0, data.scaledHeight > 0, let numbers = data.values else {
            throw DetectionError("The model changed its detection layout during inference.")
        }
        let boxStride = boxMajor ? channels : 1
        let channelStride = boxMajor ? 1 : boxes
        let classBase = yolox ? 5 : 4
        let candidates = classID.map { $0..<($0 + 1) } ?? (0..<labels.count)
        let xScale = bounds.width / Double(data.scaledWidth)
        let yScale = bounds.height / Double(data.scaledHeight)
        var result: [ModelDetection] = []
        for i in 0..<boxes {
            let p = numbers.advanced(by: i * boxStride)
            let obj = yolox ? p[4] : 1
            guard obj.isFinite, obj > 0, obj <= 1, obj >= Float(confidence) else { continue }
            var best = Float.zero, id = 0
            for c in candidates {
                let score = p[(classBase + c) * channelStride]
                if score > best && score <= 1 {
                    id = c
                    best = score
                }
            }
            best *= obj
            guard best > 0, best >= Float(confidence) else { continue }
            var x = Double(p[0]), y = Double(p[channelStride])
            var w = Double(p[channelStride * 2]), h = Double(p[channelStride * 3])
            if yolox {
                var index = i
                for stride in [8, 16, 32] {
                    let cols = width / stride
                    let count = cols * (height / stride)
                    if index < count {
                        x = (x + Double(index % cols)) * Double(stride)
                        y = (y + Double(index / cols)) * Double(stride)
                        w = exp(w) * Double(stride)
                        h = exp(h) * Double(stride)
                        break
                    }
                    index -= count
                }
            }
            guard x.isFinite, y.isFinite, w.isFinite, h.isFinite, w > 0, h > 0 else { continue }
            let raw = CGRect(x: (x - w / 2 - Double(data.padX)) * xScale,
                              y: (y - h / 2 - Double(data.padY)) * yScale,
                              width: w * xScale, height: h * yScale)
            let rect = clip ? raw.intersection(bounds) : raw
            guard !rect.isEmpty, rect.maxX.isFinite, rect.maxY.isFinite, rect.minX.isFinite, rect.minY.isFinite,
                  let label = labels[id] else { continue }
            result.append(ModelDetection(rect: rect, confidence: Double(best), classID: id, label: label))
            // Keep suppression and label generation bounded for malformed exports.
            // The explicit, unsuppressed still-image API may return all raw results.
            if result.count > 4096, iou < 1 || !clip {
                throw DetectionError("More than 4096 detections. Increase confidence or check the model format.")
            }
        }
        return iou < 1 ? Self.suppress(result, threshold: iou) : result
    }

    /// Same-class suppression. Stable score ranking breaks ties by detector order,
    /// then winners are returned in their original order for Aimmy's target selector.
    static func suppress(_ input: [ModelDetection], threshold: Double) -> [ModelDetection] {
        guard input.count > 1 else { return input }
        var winners = [Int]()
        for i in input.indices.sorted(by: { input[$0].confidence > input[$1].confidence }) {
            let a = input[i]
            if !winners.contains(where: { index in
                let b = input[index]
                guard b.classID == a.classID else { return false }
                let overlap = a.rect.intersection(b.rect)
                guard !overlap.isEmpty else { return false }
                let intersection = overlap.width * overlap.height
                let union = a.rect.width * a.rect.height + b.rect.width * b.rect.height - intersection
                return intersection >= union * threshold
            }) { winners.append(i) }
        }
        return winners.sorted().map { input[$0] }
    }
}
