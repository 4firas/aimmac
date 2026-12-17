import Foundation
import CoreGraphics
import AimInference
import AimKit

let usage = """
aimmy-cli inspect [--model FILE]
aimmy-cli detect IMAGE [--model FILE] [--confidence 0.45] [--iou 0.55] [--class ID] [--out boxes.png]
aimmy-cli benchmark [--model FILE] [--frames 30]
All commands accept --backend cpu|coreml and --size 640 for dynamic models.
The default model is the bundled AIOv10. Output is JSON. Boxes use top-left pixels after orientation and resizing the longest edge to at most 8192 px.
"""

func run(_ args: [String]) throws {
    guard let command = args.first, !["help", "--help", "-h"].contains(command) else { print(usage); return }
    guard ["inspect", "detect", "benchmark"].contains(command) else { throw AimError(usage) }
    var rest = args.dropFirst()
    var image: URL?
    if command == "detect" {
        guard let input = rest.popFirst(), !input.hasPrefix("--") else { throw AimError(usage) }
        image = URL(fileURLWithPath: input)
    }
    var options = ["--backend", "--model", "--size"]
    if command == "detect" { options += ["--confidence", "--iou", "--class", "--out"] }
    if command == "benchmark" { options += ["--frames"] }
    var flags = [String: String]()
    while let key = rest.popFirst() {
        guard options.contains(key), let value = rest.popFirst(), !value.hasPrefix("--"), flags[key] == nil
        else { throw AimError("Invalid or missing argument for \(key).\n\(usage)") }
        flags[key] = value
    }
    guard let backend = Backend.allCases.first(where: { $0.rawValue.lowercased() == (flags["--backend"] ?? "cpu").lowercased() }),
          let size = Int(flags["--size"] ?? "640"), (32...4096).contains(size), size % 32 == 0,
          let confidence = Double(flags["--confidence"] ?? "0.45"), (0...1).contains(confidence),
          let iou = Double(flags["--iou"] ?? "0.55"), (0...1).contains(iou),
          let frames = Int(flags["--frames"] ?? "30"), (1...10000).contains(frames),
          let classID = Int(flags["--class"] ?? "0"), classID >= 0
    else { throw AimError("Invalid option value.\n\(usage)") }
    let url = flags["--model"].map { URL(fileURLWithPath: $0) } ?? Library().bundled
    let detector = try Detector(model: url, backend: backend, imageSize: size)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    func output<T: Encodable>(_ object: T) throws { print(String(decoding: try encoder.encode(object), as: UTF8.self)) }
    if command == "inspect" { try output(detector.info) }
    if command == "benchmark" { try output(Benchmark.measure(detector, frames: frames)) }
    if let image {
        let input = try Images.load(image)
        let boxes = try detector.detect(input, confidence: confidence, iou: iou,
                                        classID: flags["--class"] == nil ? nil : classID)
        if let path = flags["--out"] {
            let out = URL(fileURLWithPath: path)
            guard out.pathExtension.lowercased() == "png", !FileManager.default.fileExists(atPath: path) else {
                throw AimError("Choose an unused .png path for --out.")
            }
            try Images.save(Images.draw(input, boxes: boxes), to: out)
        }
        struct Box: Encodable {
            let label: String
            let classID: Int
            let confidence, x, y, width, height: Double
        }
        struct Result: Encodable {
            let model: String
            let width, height: Int
            let detections: [Box]
        }
        try output(Result(model: url.lastPathComponent, width: input.width, height: input.height,
                          detections: boxes.map {
            Box(label: $0.label, classID: $0.classID, confidence: $0.confidence,
                x: $0.rect.minX, y: $0.rect.minY, width: $0.rect.width, height: $0.rect.height)
        }))
    }
}
do { try run(Array(CommandLine.arguments.dropFirst())) }
catch {
    FileHandle.standardError.write(Data(("aimmy-cli: " + error.localizedDescription + "\n").utf8))
    exit(1)
}
