import Foundation
import CryptoKit
import AimCore

public struct AimError: LocalizedError {
    public let errorDescription: String?
    public init(_ text: String) { errorDescription = text }
}

public struct Catalog: Codable, Sendable {
    public struct Entry: Codable, Identifiable, Sendable {
        public let path: String
        public let sha: String
        public var id: String { path }
        public var name: String { String(path.split(separator: "/").last ?? "") }
        public var isModel: Bool { path.hasPrefix("models/") }
        public var valid: Bool {
            let kind = isModel ? "models/" : "configs/"
            return path == kind + name && !name.hasPrefix(".") && !name.contains("\\")
                && name.hasSuffix(isModel ? ".onnx" : ".cfg") && Catalog.isHash(sha)
        }
        public func verify(_ bytes: Data) throws {
            // Git's blob identity, including the length prefix, comes from the selected tree.
            var hash = Insecure.SHA1()
            hash.update(data: Data("blob \(bytes.count)\0".utf8))
            hash.update(data: bytes)
            guard valid, hash.finalize().map({ String(format: "%02x", $0) }).joined() == sha else {
                throw AimError("The downloaded file did not match the selected GitHub revision.")
            }
        }
    }
    public let sha: String
    public let tree: [Entry]
    static func isHash(_ value: String) -> Bool {
        value.utf8.count == 40 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
    public static func parse(_ data: Data) throws -> Self {
        let raw = try JSONDecoder().decode(Catalog.self, from: data)
        var paths = Set<String>()
        let entries = raw.tree.filter { $0.valid && paths.insert($0.path).inserted }
        guard isHash(raw.sha), !entries.isEmpty else { throw AimError("No models or configurations in this catalog.") }
        return Self(sha: raw.sha, tree: entries)
    }
    private static func fetch(_ url: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw AimError("GitHub returned HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0). Try again later.")
        }
        return data
    }
    public static func latest() async throws -> Self {
        // A Git tree SHA is distinct from a commit SHA. Use a commit for both URLs.
        struct Commit: Decodable { let sha: String }
        let root = "https://api.github.com/repos/Babyhamsta/Aimmy"
        let commit = try await fetch(URL(string: root + "/commits/HEAD")!)
        let sha = try JSONDecoder().decode(Commit.self, from: commit).sha
        guard isHash(sha) else { throw AimError("Invalid upstream revision.") }
        let listing = try await fetch(URL(string: root + "/git/trees/\(sha)?recursive=1")!)
        return Self(sha: sha, tree: try parse(listing).tree)
    }
    public func download(_ entry: Entry, to library: Library) async throws -> URL {
        guard Self.isHash(sha), entry.valid, tree.contains(where: { $0.path == entry.path && $0.sha == entry.sha }) else {
            throw AimError("This file is not in the catalog.")
        }
        let url = URL(string: "https://raw.githubusercontent.com/Babyhamsta/Aimmy/\(sha)/")!
            .appendingPathComponent(entry.path)
        let data = try await Self.fetch(url)
        try entry.verify(data)
        return try library.install(data, name: entry.name)
    }
}

public struct Library: Sendable {
    public let root: URL
    public let resources: URL
    public var models: URL { root.appendingPathComponent("models") }
    public var configs: URL { root.appendingPathComponent("configs") }
    public var images: URL { root.appendingPathComponent("images") }
    public var labels: URL { root.appendingPathComponent("labels") }
    public var bundled: URL { resources.appendingPathComponent("AIOv10.onnx") }
    public var catalog: URL { resources.appendingPathComponent("Catalog.json") }
    public init(root: URL? = nil, resources: URL? = nil) {
        self.root = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AimmyMac", isDirectory: true)
        let bundle = Bundle.main.executableURL?.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources")
        if let resources { self.resources = resources }
        else if let bundle, FileManager.default.fileExists(atPath: bundle.appendingPathComponent("Catalog.json").path) {
            self.resources = bundle
        } else {
            self.resources = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources")
        }
    }
    public func prepare() throws {
        for url in [models, configs, images, labels] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }
    public func list(models isModel: Bool) -> [URL] {
        let paths = (try? FileManager.default.contentsOfDirectory(at: isModel ? models : configs,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])) ?? []
        var result = paths.filter { url in
            guard url.pathExtension.lowercased() == (isModel ? "onnx" : "cfg"),
                  url.lastPathComponent.caseInsensitiveCompare(bundled.lastPathComponent) != .orderedSame,
                  let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            else { return false }
            return info.isRegularFile == true && info.isSymbolicLink != true
        }
        if isModel && FileManager.default.fileExists(atPath: bundled.path) { result.append(bundled) }
        return result.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
    public func install(_ data: Data, name: String) throws -> URL {
        let ext = (name as NSString).pathExtension.lowercased()
        guard !name.hasPrefix("."), !name.contains("/"), !name.contains("\\"), ["cfg", "onnx"].contains(ext),
              name.lowercased() != bundled.lastPathComponent.lowercased(), !data.isEmpty else {
            throw AimError("Choose a .cfg or .onnx file with a unique filename. AIOv10.onnx is bundled.")
        }
        if ext == "cfg" {
            var settings = AimSettings()
            try settings.applyConfig(data)
        }
        let url = (ext == "cfg" ? configs : models).appendingPathComponent(name)
        try data.write(to: url, options: .withoutOverwriting)
        return url
    }
}
