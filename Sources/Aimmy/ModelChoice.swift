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

    /// An already applied config may need a new model after the old file disappears.
    init(active preferences: Preferences) {
        name = preferences.config
        aim = preferences.aim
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

private enum ModelHints {
    // Original "Suggested Model" fields from the pinned configs, minus the old menu hint.
    // Use blob IDs so a refreshed config with the same filename never inherits a stale hint.
    static let suggestions = [
        "c061abe25e90290941ccd5bd73d6e5c3781e9d62": "Apex Legends [V3] by Dudes Banned.onnx",
        "d4249afa743b9d29c56547b23d2a2030b4e6d1d8": "Apex Legends (20k) by brock.onnx",
        "622f31da5922adc93783cc1dd102a55c61a0c35f": "Arsenal [Red Outline] (1.2K) by Themida.onnx",
        "a72963634cecdcaea18248d9dbbd76c2b829211d": "Bad Business (30K) by apraxo",
        "ea6b37725ddb35e0c4aa3bcb27ca14ed764f4bbe": "Combat Master (3.5K) Djayson.onnx",
        "1e4178ec272bd84d3f602e36e6ba91ce11ff145d": "Da Hood [V3] by Ironicrevenge.onnx",
        "6506123dc9f9b19a32f53f982376d49d023f4b03": "Da Hood [V3] by Ironicrevenge.onnx",
        "f450673e5873108d91d1ab98789e392db52157ad": "AIOv7.onnx",
        "002d505b26a3992decf7c43d7eac7d8fecbad297": "Everspace.onnx",
        "34040bac9cc5e0ce51bcfb7360edcedcbf498aae": "Everspace2.onnx",
        "a8dc35ccf1be2c98f68625470c8c9a321e557207": "Basic Fortnite Model by vanishLLC and natdog400.onnx",
        "7cbac389927e68cacc49ba625317d97384200e6a": "PUBG Mobile [V2] by Ricky",
        "294167b1c2d38c77bd427aa1b7bab9f656f23dbe": "Phantom Forces (4K) by valk.onnx",
        "0b7cf65367c693ab1a66b40bcfc81d3d809bc76e": "AIO V2 (Humanoid Body) by natdog400.onnx",
        "058869c44544637cd84c264b617fddbf3759a806": "R6 [V2] by Raccoon and Z1n3x.onnx",
        "d51d672b480e5635c01c7668f11f503579951738": "R6 [V2] by Raccoon and Z1n3x.onnx",
        "81e52f444822033211e621c834e55b4252b83595": "R6 by Crayon and Z1n3x.onnx",
    ]

    // Two historical spelling variations. Preserve version and all named authors.
    // Never infer identity from a game title or a partial match.
    static let aliases = [
        "aiov7": "aio v7 (humanoid body) by natdog400",
        "r6 [v2] by raccoon and z1n3x": "r6v2_raccoon_&_z1n3x"
    ]

    // These are different models. Surface them only after an explicit user choice.
    static let alternatives = [
        "phantom forces (4k) by valk": ["Phantom Forces [V3] by Veri.onnx", "PhantomForces_Hamsta_v1_0_0.onnx"],
        "aio v2 (humanoid body) by natdog400": ["AIO V7 (Humanoid Body) by natdog400.onnx"],
        "r6 by crayon and z1n3x": ["R6V2_Raccoon_&_Z1n3x.onnx", "R6 [V2] by lazy.onnx",
                                   "R6s by LhoutzX.onnx", "1.5kR6.onnx"]
    ]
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
    private func literalKey(_ name: String) -> String {
        let key = Self.suggestedName(name).lowercased()
        return key.hasSuffix(".onnx") ? String(key.dropLast(5)) : key
    }
    private func modelKey(_ name: String) -> String {
        let key = literalKey(name)
        return ModelHints.aliases[key] ?? key
    }

    // Exact filenames take precedence even if the library also contains a known alias.
    private func resolve<T>(_ name: String, in values: [T], filename: (T) -> String) -> T? {
        let key = literalKey(name)
        guard !key.isEmpty, key != "n/a" else { return nil }
        if let exact = values.first(where: { filename($0) == name }) { return exact }
        let canonical = ModelHints.aliases[key] ?? key
        let matches = values.filter { modelKey(filename($0)) == canonical }
        let literal = matches.filter { literalKey(filename($0)) == key }
        let candidates = literal.isEmpty ? matches : literal
        return candidates.count == 1 ? candidates.first : nil
    }
    private var modelEntries: [Catalog.Entry] { catalog?.tree.filter(\.isModel) ?? [] }

    func suggestedName(forConfig filename: String) -> String? {
        guard let item = catalog?.tree.first(where: { !$0.isModel && $0.name == filename }) else { return nil }
        return ModelHints.suggestions[item.sha]
    }
    func suggestedModelMissing(forConfig filename: String) -> Bool {
        guard let name = suggestedName(forConfig: filename) else { return false }
        return resolve(name, in: models, filename: \.lastPathComponent) == nil &&
            resolve(name, in: modelEntries, filename: \.name) == nil
    }

    var suggestion: String {
        Self.suggestedName(pendingConfig?.aim.suggestedModel ?? prefs.aim.suggestedModel)
    }
    var modelMismatch: Bool {
        let name = suggestion
        let key = modelKey(name)
        guard !key.isEmpty, key != "n/a",
              approvedPair != [pendingConfig?.name ?? prefs.config, name, prefs.model] else { return false }
        if let file = suggestedFile { return file.lastPathComponent != prefs.model }
        // An unresolved collision in the local library is never a name match.
        if key != modelKey(prefs.model) { return true }
        return models.contains { modelKey($0.lastPathComponent) == key }
    }
    var suggestedFile: URL? { resolve(suggestion, in: models, filename: \.lastPathComponent) }
    var suggestedEntry: Catalog.Entry? { resolve(suggestion, in: modelEntries, filename: \.name) }
    var suggestedModelMissing: Bool {
        let key = modelKey(suggestion)
        return !key.isEmpty && key != "n/a" && suggestedFile == nil && suggestedEntry == nil
    }
    var suggestedAlternatives: [Catalog.Entry] {
        guard suggestedModelMissing else { return [] }
        let options = ModelHints.alternatives[modelKey(suggestion)] ?? []
        let entries = modelEntries
        return (options + [library.bundled.lastPathComponent]).compactMap { name in
            guard detector == nil || modelKey(name) != modelKey(prefs.model) else { return nil }
            return entries.first { $0.name == name }
        }
    }
    func chooseAlternative(_ item: Catalog.Entry) {
        guard !busy, !live, fetching == nil, item.valid,
              suggestedAlternatives.contains(where: { $0.path == item.path && $0.sha == item.sha }) else { return }
        var choice = pendingConfig ?? ConfigChoice(active: prefs)
        choice.useCurrentModel = true
        pendingConfig = nil
        reviewPair = false
        if let file = resolve(item.name, in: models, filename: \.lastPathComponent) {
            select(file, config: choice)
        } else {
            download(item, config: choice)
        }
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
        approvedPair = [prefs.config, Self.suggestedName(prefs.aim.suggestedModel), prefs.model]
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
