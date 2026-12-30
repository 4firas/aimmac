import AppKit
import XCTest
import AimKit
import AimCore
import AimInference
@testable import Aimmy

final class ModelChoiceTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: root.path) {
            try FileManager.default.removeItem(at: root)
        }
    }

    @MainActor private func makeSession() -> Session {
        _ = NSApplication.shared
        let session = Session(library: Library(root: root), defaults: nil, recommendsAir: false)
        session.prefs.backend = .cpu
        return session
    }

    @MainActor private func settle(_ session: Session) async throws {
        for _ in 0..<300 {
            if !session.busy && session.fetching == nil { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw AimError("Model selection timed out.")
    }

    @MainActor func testPinnedConfigCoverage() async throws {
        let session = makeSession()
        let entries = try XCTUnwrap(session.catalog).tree.filter { !$0.isModel }
        XCTAssertEqual(entries.count, 17)
        let absent = Set([
            "PUBG Mobile [V2] by Ricky.cfg",
            "Pixel Gun 3D [V3] [Semi-Blatant] by n1k0fr.cfg",
            "Phantom Forces [V2.7] [Semi-Blatant] by n1k0fr.cfg",
            "R6 by Crayon.cfg"
        ])
        for entry in entries {
            let name = try XCTUnwrap(session.suggestedName(forConfig: entry.name), entry.name)
            if let folder = ProcessInfo.processInfo.environment["AIMMY_CONFIGS_DIR"] {
                let bytes = try Data(contentsOf: URL(fileURLWithPath: folder).appendingPathComponent(entry.name))
                try entry.verify(bytes)
                var aim = AimSettings()
                try aim.applyConfig(bytes)
                XCTAssertEqual(name, Session.suggestedName(aim.suggestedModel), entry.name)
            }
            session.prefs.aim.suggestedModel = name
            let missing = absent.contains(entry.name)
            XCTAssertEqual(session.suggestedModelMissing(forConfig: entry.name), missing, entry.name)
            XCTAssertEqual(session.suggestedModelMissing, missing, entry.name)
            XCTAssertEqual(session.suggestedEntry == nil, missing, entry.name)
            if !missing { XCTAssertTrue(session.suggestedAlternatives.isEmpty) }
        }
        XCTAssertNil(session.suggestedName(forConfig: "My custom.cfg"))
        let payload = Data(#"{"sha":"0000000000000000000000000000000000000000","tree":[{"path":"configs/Everspace.cfg","sha":"1111111111111111111111111111111111111111"}]}"#.utf8)
        session.catalog = try Catalog.parse(payload)
        XCTAssertNil(session.suggestedName(forConfig: "Everspace.cfg"), "A changed config needs a fresh hint.")
    }

    @MainActor func testExplicitAliasesAndLiteralPriority() async throws {
        let session = makeSession()
        for (original, current) in [
            ("AIOv7.onnx", "AIO V7 (Humanoid Body) by natdog400.onnx"),
            ("R6 [V2] by Raccoon and Z1n3x.onnx", "R6V2_Raccoon_&_Z1n3x.onnx")
        ] {
            session.prefs.aim.suggestedModel = original + "  (Found in Downloadable Model menu)"
            XCTAssertEqual(session.suggestedEntry?.name, current)
            session.prefs.model = current
            XCTAssertFalse(session.modelMismatch)
            session.models = [root.appendingPathComponent(current)]
            XCTAssertEqual(session.suggestedFile?.lastPathComponent, current)
            XCTAssertFalse(session.modelMismatch)
            session.models.append(root.appendingPathComponent(original))
            XCTAssertEqual(session.suggestedFile?.lastPathComponent, original)
            XCTAssertTrue(session.modelMismatch, "An installed literal must take precedence over the active alias.")
            session.prefs.model = original
            XCTAssertFalse(session.modelMismatch)
            session.models.append(root.appendingPathComponent(original.lowercased()))
            session.prefs.aim.suggestedModel = original.uppercased()
            XCTAssertNil(session.suggestedFile)
            XCTAssertTrue(session.modelMismatch, "Ambiguous case variants require an explicit choice.")
            session.prefs.aim.suggestedModel = original.lowercased()
            XCTAssertEqual(session.suggestedFile?.lastPathComponent, original.lowercased())
            XCTAssertTrue(session.modelMismatch)
        }
        session.prefs.aim.suggestedModel = "R6 by Crayon and Z1n3x.onnx"
        XCTAssertTrue(session.modelMismatch)
        XCTAssertNil(session.suggestedFile)
        XCTAssertNil(session.suggestedEntry)
        session.prefs.aim.suggestedModel = "../AIOv10.onnx"
        XCTAssertNil(session.suggestedEntry)
        session.prefs.aim.suggestedModel = "N/A"
        XCTAssertFalse(session.modelMismatch || session.suggestedModelMissing)
        XCTAssertTrue(session.suggestedAlternatives.isEmpty)
    }

    @MainActor func testAlternativeRequiresExplicitSuccessfulSwitch() async throws {
        let session = makeSession()
        session.launch()
        try await settle(session)
        let original = try XCTUnwrap(session.detector)
        let library = session.library
        let good = library.models.appendingPathComponent("PhantomForces_Hamsta_v1_0_0.onnx")
        try FileManager.default.copyItem(at: library.bundled, to: good)
        let bad = try library.install(Data("invalid".utf8), name: "Phantom Forces [V3] by Veri.onnx")
        let cfg = try library.install(Data(#"{"Suggested Model":"Phantom Forces (4K) by valk.onnx","FOV Size":123}"#.utf8), name: "Legacy.cfg")
        session.useDownload(cfg)
        XCTAssertTrue(session.modelMismatch && session.suggestedModelMissing && session.reviewPair)
        XCTAssertEqual(session.suggestedAlternatives.map(\.name), [bad.lastPathComponent, good.lastPathComponent])
        let unrelated = try XCTUnwrap(session.catalog?.tree.first { $0.name == "Everspace.onnx" })
        session.chooseAlternative(unrelated)
        XCTAssertTrue(session.reviewPair)
        XCTAssertNil(session.fetching)
        XCTAssertFalse(session.loading)
        session.chooseAlternative(try XCTUnwrap(session.suggestedAlternatives.first))
        try await settle(session)
        XCTAssertNotNil(session.message)
        XCTAssertTrue(session.detector === original)
        XCTAssertNil(session.approvedPair)
        XCTAssertTrue(session.prefs.config.isEmpty)
        session.message = nil
        session.useDownload(cfg)
        session.chooseAlternative(try XCTUnwrap(session.suggestedAlternatives.last))
        try await settle(session)
        XCTAssertNil(session.message)
        XCTAssertEqual(session.prefs.model, good.lastPathComponent)
        XCTAssertEqual(session.prefs.config, cfg.lastPathComponent)
        XCTAssertEqual(session.prefs.aim.fovSize, 123)
        XCTAssertFalse(session.modelMismatch || session.reviewPair)
        XCTAssertNotNil(session.approvedPair)
        XCTAssertFalse(session.live)
        XCTAssertNil(session.pendingConfig)
        XCTAssertTrue(session.suggestedModelMissing)
        XCTAssertEqual(session.suggestedAlternatives.last?.name, "AIOv10.onnx")
        session.prefs.aim.suggestedModel = "PUBG Mobile [V2] by Ricky"
        XCTAssertTrue(session.modelMismatch)
        XCTAssertEqual(session.suggestedAlternatives.map(\.name), ["AIOv10.onnx"])
        session.chooseAlternative(try XCTUnwrap(session.suggestedAlternatives.first))
        try await settle(session)
        XCTAssertEqual(session.prefs.model, "AIOv10.onnx")
        XCTAssertFalse(session.modelMismatch)
        XCTAssertTrue(session.suggestedAlternatives.isEmpty)
    }
}
