import Foundation
import AimCore
import AimKit

/// Preserve the requested image size, class and offsets until we know which model will use them.
struct ConfigChoice {
    let name: String
    let aim: AimSettings
    var useCurrentModel = false

    init(_ file: URL, preferences: Preferences) throws {
        name = file.lastPathComponent
        var settings = preferences.aim
        try settings.applyConfig(Data(contentsOf: file))
        if preferences.airMode {
            settings.fpsLimit = settings.fpsLimit > 0 ? min(30, settings.fpsLimit) : 30
        }
        aim = settings
    }

    func applying(to prefs: Preferences, size: Int, labels: [String]) -> Preferences {
        var next = prefs
        next.aim = aim
        next.aim.aimAssist = prefs.aim.aimAssist
        next.aim.constantTracking = prefs.aim.constantTracking
        next.aim.autoTrigger = prefs.aim.autoTrigger
        next.aim.collectData = prefs.aim.collectData
        next.aim.imageSize = size
        next.aim.fovSize = min(aim.fovSize, Double(size))
        next.aim.dynamicFOVSize = min(aim.dynamicFOVSize, Double(size))
        if !labels.contains(aim.targetClass) { next.aim.targetClass = "Best Confidence" }
        next.config = name
        return next
    }
}

extension Session {
    // Older upstream configs include a menu hint as part of the filename.
    // Only resolve suggestions against existing library and catalog entries.
    static func suggestedName(_ name: String) -> String {
        var result = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = "(Found in Downloadable Model menu)"
        if result.lowercased().hasSuffix(suffix.lowercased()) {
            result = String(result.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return result
    }
    private func modelKey(_ name: String) -> String {
        let key = Self.suggestedName(name).lowercased()
        return key.hasSuffix(".onnx") ? String(key.dropLast(5)) : key
    }
    var suggestion: String {
        Self.suggestedName(pendingConfig?.aim.suggestedModel ?? prefs.aim.suggestedModel)
    }
    var modelMismatch: Bool {
        let key = modelKey(suggestion)
        return !key.isEmpty && key != "n/a" && key != modelKey(prefs.model)
            && approvedPair != [pendingConfig?.name ?? prefs.config, key, prefs.model]
    }
    var suggestedFile: URL? {
        models.first { modelKey($0.lastPathComponent) == modelKey(suggestion) }
    }
    var suggestedEntry: Catalog.Entry? {
        catalog?.tree.first { $0.isModel && modelKey($0.name) == modelKey(suggestion) }
    }
    func keepModel() {
        let choice = pendingConfig
        pendingConfig = nil
        reviewPair = false
        if var choice {
            choice.useCurrentModel = true
            apply(choice)
        } else { approveActivePair() }
    }
    func approveActivePair() {
        approvedPair = [prefs.config, modelKey(prefs.aim.suggestedModel), prefs.model]
    }
    func useSuggestion() {
        guard !busy, !live, fetching == nil else { return }
        let choice = pendingConfig, file = suggestedFile, entry = suggestedEntry
        pendingConfig = nil
        reviewPair = false
        if let file { select(file, config: choice) }
        else if let entry { download(entry, config: choice) }
        else { page = .models }
    }
    func useDownload(_ file: URL, config: ConfigChoice? = nil) {
        reloadFiles()
        guard !busy, !live else {
            notify("Installed \(file.lastPathComponent). Load it from Installed when ready.")
            return
        }
        if file.pathExtension.lowercased() == "onnx" { select(file, config: config) }
        else { activate(file) }
    }
}
