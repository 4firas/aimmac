import AimPlatform
import Foundation
import AimCore
import AimKit
import AimInference

/// The optional backup also lets preferences written by 0.1 decode unchanged.
struct SavedTuning: Codable, Equatable {
    let aim: AimSettings
    let glow: Bool
    let preview: Bool
    let config: String
    let model: String
    let backend: Backend
    var confirmedPair: [String]?
}

extension Preferences {
    static var baseM1: Bool {
        var size = 0
        let key = "machdep.cpu.brand_string"
        guard sysctlbyname(key, nil, &size, nil, 0) == 0, size > 0 else { return false }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname(key, &bytes, &size, nil, 0) == 0 else { return false }
        return String(cString: bytes) == "Apple M1"
    }

    var airMode: Bool { beforeAir != nil }
    var waitsForHold: Bool {
        airMode && !preview && !aim.constantTracking && !aim.collectData && (aim.aimAssist || aim.autoTrigger)
    }
    var liveFPS: Int {
        let cap = Int(aim.fpsLimit.rounded())
        return airMode ? (cap > 0 ? min(cap, 30) : 30) : cap
    }

    mutating func enableAir() {
        guard !airMode else { return }
        beforeAir = SavedTuning(aim: aim, glow: glow, preview: preview, config: config, model: model, backend: backend)
        aim.applyAirPreset()
        aim.suggestedModel = ""
        config = ""
        aim.enableModelSwitch = false
        preview = false
        glow = false
    }

    mutating func disableAir() {
        guard let saved = beforeAir else { return }
        let active = aim
        aim = saved.aim
        // Restoring a tuning profile must never re-enable input, recording or continuous movement.
        aim.aimAssist = active.aimAssist
        aim.autoTrigger = false
        aim.constantTracking = false
        aim.collectData = false
        aim.imageSize = active.imageSize
        if saved.model != model { aim.targetClass = active.targetClass }
        aim.fovSize = min(aim.fovSize, Double(active.imageSize))
        aim.dynamicFOVSize = min(aim.dynamicFOVSize, Double(active.imageSize))
        aim.themeColor = active.themeColor
        glow = saved.glow
        preview = saved.preview
        config = saved.config
        beforeAir = nil
    }

    func suggestedCap(_ result: Benchmark) -> Int {
        guard airMode else { return result.cap }
        // Leave headroom for the foreground app. Use the slower tail, not peak throughput.
        return min(30, max(1, Int(700 / max(1, result.p95))))
    }
}

extension Session {
    func setAirMode(_ enabled: Bool) {
        guard !live, !busy, fetching == nil, enabled != prefs.airMode else { return }
        let preferred = enabled ? Backend.coreML : prefs.beforeAir?.backend ?? prefs.backend
        var next = prefs
        let prior = prefs.beforeAir?.confirmedPair
        if enabled {
            next.enableAir()
            next.beforeAir?.confirmedPair = approvedPair
        } else {
            next.disableAir()
        }
        prefs = next
        if !enabled, let prior, prior == [prefs.config, suggestion, prefs.model] {
            approvedPair = prior
        }
        if prefs.backend != preferred, let file = modelURL {
            select(file, backend: preferred)
        }
        notify(enabled ? "Air mode on. Preview off, no jitter and up to 30 fps." : "Restored your previous tuning.")
    }

    var holdHint: String {
        "\(AimPlatform.InputBindings.label(prefs.bindings.aim)) or \(AimPlatform.InputBindings.label(prefs.bindings.secondary))"
    }
}
