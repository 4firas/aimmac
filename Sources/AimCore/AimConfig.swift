import Foundation

extension AimSettings {
    private typealias Slider = (name: String, path: WritableKeyPath<Self, Double>, range: ClosedRange<Double>, aliases: [String])
    private static let sliders: [Slider] = [
        ("AI FPS Limit", \.fpsLimit, 0...240, []),
        ("FOV Size", \.fovSize, 10...4096, ["FOV_Size"]),
        ("Dynamic FOV Size", \.dynamicFOVSize, 10...4096, []),
        ("Mouse Sensitivity (+/-)", \.sensitivity, 0.01...1, ["Mouse Sensitivity", "Mouse_Sens", "Mouse_Sensitivity"]),
        ("Mouse Jitter", \.jitter, 0...15, ["Mouse_Jitter"]),
        ("Sticky Aim Threshold", \.stickyThreshold, 0...100, []),
        ("Sticky Aim Grace", \.stickyGrace, 0...500, []),
        ("Lock Strictness", \.lockStrictness, 1.2...3.5, []),
        ("Lock Rescue Confidence", \.rescueRatio, 0.25...1, []),
        ("NMS IoU Threshold", \.nmsThreshold, 0.35...0.75, []),
        ("Y Offset (Up/Down)", \.yOffset, -150...150, ["Y_Offset"]),
        ("X Offset (Left/Right)", \.xOffset, -150...150, ["X_Offset"]),
        ("Y Offset (%)", \.yPercent, 0...100, []),
        ("X Offset (%)", \.xPercent, 0...100, []),
        ("EMA Smoothening", \.smoothing, 0.01...1, []),
        ("Kalman Lead Time", \.kalmanLead, 0.02...0.30, []),
        ("WiseTheFox Lead Time", \.wiseLead, 0.02...0.30, []),
        ("Shalloe Lead Multiplier", \.shalloeMultiplier, 1...10, []),
        ("Auto Trigger Delay", \.triggerDelay, 0.01...1, ["Trigger_Delay", "Auto_Trigger_Delay"]),
        ("AI Minimum Confidence", \.minimumConfidence, 1...100, ["AI_Min_Conf", "AI_Minimum_Confidence"]),
        ("AI Confidence Font Size", \.fontSize, 1...30, []),
        ("Corner Radius", \.cornerRadius, 0...100, []),
        ("Border Thickness", \.borderThickness, 0.1...10, []),
        ("Opacity", \.opacity, 0...1, []),
    ]

    private struct ConfigError: LocalizedError {
        var field: String?
        var errorDescription: String? {
            field.map { "Invalid Aimmy setting “\($0)”." } ?? "This file has no recognised Aimmy settings."
        }
    }

    /// Load the portable subset only. A downloaded profile cannot activate input or data collection.
    public mutating func applyConfig(_ data: Data) throws {
        guard let values = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ConfigError() }
        var next = self
        let defaults = Self()
        next.fpsLimit = defaults.fpsLimit
        next.stickyGrace = defaults.stickyGrace
        next.lockStrictness = defaults.lockStrictness
        next.rescueRatio = defaults.rescueRatio
        next.nmsThreshold = defaults.nmsThreshold
        var found = false

        func number(_ value: Any, _ key: String) throws -> Double {
            if let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite {
                return n.doubleValue
            }
            if let string = value as? String, let n = Double(string), n.isFinite { return n }
            throw ConfigError(field: key)
        }

        for slider in Self.sliders {
            guard let key = ([slider.name] + slider.aliases).first(where: { values[$0] != nil }),
                  let value = values[key] else { continue }
            next[keyPath: slider.path] = min(slider.range.upperBound, max(slider.range.lowerBound, try number(value, key)))
            found = true
        }

        func text(_ key: String) throws -> String? {
            guard let value = values[key] else { return nil }
            guard let string = value as? String else { throw ConfigError(field: key) }
            found = true
            return string
        }

        func choice<T: RawRepresentable>(_ key: String, _ fallback: T) throws -> T where T.RawValue == String {
            guard let name = try text(key) else { return fallback }
            guard let item = T(rawValue: name) else { throw ConfigError(field: key) }
            return item
        }

        next.suggestedModel = try text("Suggested Model") ?? text("Suggested_Model") ?? ""
        next.targetClass = try text("Target Class") ?? targetClass
        next.predictionMethod = try choice("Prediction Method", predictionMethod)
        next.detectionArea = try choice("Detection Area Type", detectionArea)
        next.alignment = try choice("Aiming Boundaries Alignment", alignment)
        next.tracerPosition = try choice("Tracer Position", tracerPosition)
        next.fovStyle = try choice("FOV Style", fovStyle)
        if let path = try text("Movement Path"), ["Adaptive", "Precision", "Smooth Acceleration"].contains(path) {
            next.movementPath = .bezier
        } else {
            next.movementPath = try choice("Movement Path", movementPath)
        }
        if let rawSize = values["Image Size"] {
            let size = try number(rawSize, "Image Size")
            guard (32...4096).contains(size), size.truncatingRemainder(dividingBy: 32) == 0 else {
                throw ConfigError(field: "Image Size")
            }
            next.imageSize = Int(size)
            found = true
        }
        guard found else { throw ConfigError() }
        self = next
    }

    public func configData() throws -> Data {
        var values: [String: Any] = [
            "Suggested Model": suggestedModel,
            "Target Class": targetClass,
            "Image Size": String(imageSize),
            "Prediction Method": predictionMethod.rawValue,
            "Detection Area Type": detectionArea.rawValue,
            "Aiming Boundaries Alignment": alignment.rawValue,
            "Tracer Position": tracerPosition.rawValue,
            "FOV Style": fovStyle.rawValue,
            "Movement Path": movementPath.rawValue,
        ]
        for slider in Self.sliders { values[slider.name] = self[keyPath: slider.path] }
        return try JSONSerialization.data(withJSONObject: values, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }
}
