import Foundation
import XCTest
import AimCore
@testable import AimKit

final class LibraryTests: XCTestCase {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var lib: Library { Library(root: root) }
    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
    }

    func testBundledModelAndCatalog() throws {
        let catalog = try Catalog.parse(Data(contentsOf: lib.catalog))
        XCTAssertEqual(catalog.tree.filter(\.isModel).count, 95)
        XCTAssertEqual(catalog.tree.filter { !$0.isModel }.count, 17)
        let aio = try XCTUnwrap(catalog.tree.first { $0.name == "AIOv10.onnx" })
        try aio.verify(Data(contentsOf: lib.bundled))
        XCTAssertThrowsError(try aio.verify(Data()))
    }

    func testConfigurationInstall() throws {
        try lib.prepare()
        var settings = AimSettings()
        settings.minimumConfidence = 69
        let bytes = try settings.configData()
        let file = try lib.install(bytes, name: "example.cfg")
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(lib.list(models: false).count, 1)
        for name in ["example.cfg", "../test.cfg", "models/foo.onnx", ".cfg", "foo.txt", "AIOv10.onnx"] {
            XCTAssertThrowsError(try lib.install(bytes, name: name))
        }
        XCTAssertThrowsError(try lib.install(Data("{}".utf8), name: "empty.cfg"))
    }

    func testLocalLibraryIgnoresFoldersAndReservedNames() throws {
        try lib.prepare()
        let fm = FileManager.default
        try fm.createDirectory(at: lib.models.appendingPathComponent("Folder.onnx"), withIntermediateDirectories: false)
        try Data([1]).write(to: lib.models.appendingPathComponent("aiov10.onnx"))
        try fm.createSymbolicLink(at: lib.models.appendingPathComponent("Alias.onnx"), withDestinationURL: lib.bundled)
        XCTAssertEqual(lib.list(models: true), [lib.bundled])
    }

    func testLiveCatalogDownload() async throws {
        guard ProcessInfo.processInfo.environment["AIMMY_NETWORK_TEST"] == "1" else {
            throw XCTSkip("Set AIMMY_NETWORK_TEST=1 to check the live GitHub catalog and a small download.")
        }
        try lib.prepare()
        let catalog = try await Catalog.latest()
        let item = try XCTUnwrap(catalog.tree.first { !$0.isModel })
        let file = try await catalog.download(item, to: lib)
        try item.verify(Data(contentsOf: file))
    }
}
