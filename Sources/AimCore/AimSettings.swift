import CoreGraphics
import Foundation

public enum MovementPath: String, CaseIterable, Codable, Sendable {
    case bezier = "Cubic Bezier", exponential = "Exponential", linear = "Linear", perlin = "Perlin Noise"
}

public enum PredictionMethod: String, CaseIterable, Codable, Sendable {
    case kalman = "Kalman Filter", shalloe = "Shall0e's Prediction", wise = "wisethef0x's EMA Prediction"
}

public enum DetectionArea: String, CaseIterable, Codable, Sendable {
    case center = "Closest to Center Screen", mouse = "Closest to Mouse"
}

public enum AimAlignment: String, CaseIterable, Codable, Sendable {
    case center = "Center", top = "Top", bottom = "Bottom"
}

public enum TracerPosition: String, CaseIterable, Codable, Sendable {
    case top = "Top", middle = "Middle", bottom = "Bottom"
}

public enum FOVStyle: String, CaseIterable, Codable, Sendable {
    case circle = "Circle", rectangle = "Rectangle"
}

/// Native preferences are Codable. Aimmy .cfg files contain sliders, menus and a suggested model.
public struct AimSettings: Codable, Equatable, Sendable {
    public init() {}

    public var imageSize = 640
    public var suggestedModel = ""
    public var fpsLimit = 0.0
    public var fovSize = 640.0
    public var dynamicFOVSize = 200.0
    public var sensitivity = 0.80
    public var jitter = 4.0
    public var stickyThreshold = 50.0
    public var stickyGrace = 150.0 // milliseconds
    public var lockStrictness = 2.0
    public var rescueRatio = 0.50
    public var nmsThreshold = 0.55
    public var yOffset = 0.0
    public var yPercent = 50.0
    public var xOffset = 0.0
    public var xPercent = 50.0
    public var smoothing = 0.50
    public var kalmanLead = 0.10
    public var wiseLead = 0.15
    public var shalloeMultiplier = 3.0
    public var triggerDelay = 0.10 // seconds
    public var minimumConfidence = 45.0 // percent
    public var fontSize = 20.0
    public var cornerRadius = 0.0
    public var borderThickness = 1.0
    public var opacity = 1.0

    public var aimAssist = false
    public var stickyAim = false
    public var constantTracking = false
    public var predictions = false
    public var emaEnabled = false
    public var enableModelSwitch = true
    public var autoTrigger = false
    public var showFOV = false
    public var dynamicFOV = false
    public var thirdPerson = false
    public var showDetectedPlayer = false
    public var cursorCheck = false
    public var sprayMode = false
    public var showConfidence = false
    public var showTracers = false
    public var collectData = false
    public var autoLabel = false
    public var percentX = false
    public var percentY = false

    public var predictionMethod = PredictionMethod.kalman
    public var detectionArea = DetectionArea.center
    public var alignment = AimAlignment.center
    public var tracerPosition = TracerPosition.bottom
    public var movementPath = MovementPath.bezier
    public var fovStyle = FOVStyle.circle
    public var targetClass = "Best Confidence"
    public var fovColor = "#8080FF"
    public var detectedColor = "#00FFFF"
    public var themeColor = "#722ED1"

    /// Opt-in, low-load starting point. Keep the current model, target class,
    /// overlays, third-person mask and the user's explicit hold-to-assist choice.
    public mutating func applyAirPreset() {
        fpsLimit = 30
        detectionArea = .center
        fovSize = min(200, Double(imageSize))
        dynamicFOV = false
        minimumConfidence = 55
        nmsThreshold = 0.55
        stickyAim = true
        stickyThreshold = 30
        stickyGrace = 120
        lockStrictness = 1.6
        rescueRatio = 0.85

        alignment = .center
        percentX = false
        percentY = false
        xOffset = 0
        yOffset = 0
        movementPath = .bezier
        sensitivity = 0.88
        jitter = 0
        emaEnabled = true
        smoothing = 0.35
        predictions = false

        constantTracking = false
        autoTrigger = false
        sprayMode = false
        collectData = false
        autoLabel = false
    }

    /// Minimum inference threshold. The selector enforces the full threshold for new locks.
    public var decodeFloor: Double { minimumConfidence / 100 * (stickyAim ? rescueRatio : 1) }

    public var mask: CGRect? {
        let half = imageSize / 2
        return thirdPerson ? CGRect(x: 0, y: imageSize - half, width: half, height: half) : nil
    }

    public func effectiveFOV(dynamicHeld: Bool) -> Double {
        min(Double(imageSize), max(0, dynamicHeld && dynamicFOV ? dynamicFOVSize : fovSize))
    }
}
