import XCTest
import SwiftUI
import AimCore
import AimPlatform
import AimKit
import AimInference
@testable import Aimmy

final class AppTests: XCTestCase {
    @MainActor
    func testModelLifecycleAndOffscreenRendering() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let session = Session(library: Library(root: dir), defaults: nil, recommendsAir: false)
        session.prefs.backend = .cpu
        XCTAssertFalse(session.live || session.needsOutput || session.prefs.aim.collectData)
        session.launch()
        try await settle(session)
        XCTAssertNil(session.message)
        XCTAssertEqual(session.info?.width, 640)
        XCTAssertEqual(session.info?.backend, .cpu)
        XCTAssertEqual(session.info?.outputShape, [1, 5, 8400])
        XCTAssertEqual(session.prefs.model, "AIOv10.onnx")
        let env = ProcessInfo.processInfo.environment
        if let folder = env["AIMMY_RENDER_DIR"] {
            let destination = URL(fileURLWithPath: folder, isDirectory: true)
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            for page in Page.allCases {
                session.page = page
                try await render(session, to: destination.appendingPathComponent(page.rawValue + ".png"))
            }
            session.page = .monitor
            try await render(session, to: destination.appendingPathComponent("Minimum.png"),
                             view: AnyView(Shell(session: session).frame(width: 946, height: 642)))
            try await render(session, to: destination.appendingPathComponent("ConfigCatalog.png"),
                             view: AnyView(LibraryView(session: session, isModel: false, browser: true)
                                .environment(\.colorScheme, .dark).background(Color(white: 0.075))))
            try await render(session, to: destination.appendingPathComponent("Catalog.png"),
                             view: AnyView(LibraryView(session: session, isModel: true, browser: true)
                                .environment(\.colorScheme, .dark).background(Color(white: 0.075))))
        }
        session.page = .monitor
        if let file = env["AIMMY_TEST_IMAGE"] {
            session.runStill(URL(fileURLWithPath: file))
            try await settle(session)
            XCTAssertNotNil(session.preview)
            XCTAssertFalse(session.live)
            if let folder = env["AIMMY_RENDER_DIR"] {
                try await render(session, to: URL(fileURLWithPath: folder).appendingPathComponent("Detection.png"))
            }
        }
        session.clearImage()
        session.start(expectedDisplay: UInt32.max)
        XCTAssertFalse(session.live)
        XCTAssertNotNil(session.message)
        session.message = nil
        session.prefs.aim.autoTrigger = true
        session.prefs.aim.constantTracking = true
        session.start()
        XCTAssertFalse(session.live)
        XCTAssertNotNil(session.message)
        session.prefs.aim.autoTrigger = false
        session.prefs.aim.collectData = true
        session.message = nil
        session.start()
        XCTAssertFalse(session.live)
        XCTAssertNotNil(session.message)
        session.message = nil
        session.prefs.aim.collectData = false
        session.prefs.aim.constantTracking = false
        session.benchmark()
        try await settle(session)
        XCTAssertEqual(session.results.count, 1)
        let row = try XCTUnwrap(session.results.first)
        XCTAssertGreaterThan(row.fps, 0)
        session.use(row)
        XCTAssertEqual(session.prefs.aim.fpsLimit, Double(row.cap))
        var config = session.prefs.aim
        config.minimumConfidence = 72
        config.imageSize = 320
        let file = try session.library.install(config.configData(), name: "test.cfg")
        session.activate(file)
        XCTAssertEqual(session.prefs.aim.minimumConfidence, 72)
        XCTAssertEqual(session.prefs.aim.imageSize, 640)
        session.select(dir.appendingPathComponent("missing.onnx"))
        try await settle(session)
        XCTAssertNotNil(session.message)
        XCTAssertNotNil(session.detector)
        XCTAssertEqual(session.prefs.model, "AIOv10.onnx")
        XCTAssertFalse(session.live)
        session.message = nil
        session.reset()
        try await settle(session)
        XCTAssertEqual(session.info?.backend, session.prefs.backend)
        XCTAssertEqual(session.info?.width, session.prefs.aim.imageSize)
        XCTAssertEqual(session.prefs.model, session.library.bundled.lastPathComponent)
        session.stop()
    }

    @MainActor
    func testAirModeDefaultsAndLegacyUpgrade() async throws {
        _ = NSApplication.shared
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let library = Library(root: dir)
        let domain = "AimmyTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let fresh = Session(library: library, defaults: defaults, recommendsAir: true)
        XCTAssertTrue(fresh.prefs.airMode)
        XCTAssertEqual(fresh.prefs.liveFPS, 30)
        XCTAssertFalse(fresh.prefs.preview || fresh.prefs.glow || fresh.needsOutput)
        XCTAssertFalse(fresh.prefs.waitsForHold)
        fresh.prefs.aim.aimAssist = true
        XCTAssertTrue(fresh.prefs.waitsForHold)
        fresh.prefs.aim.showDetectedPlayer = true
        XCTAssertTrue(fresh.prefs.waitsForHold)
        fresh.prefs.aim.constantTracking = true
        XCTAssertFalse(fresh.prefs.waitsForHold)
        fresh.prefs.aim.constantTracking = false
        fresh.prefs.aim.collectData = true
        XCTAssertFalse(fresh.prefs.waitsForHold)
        fresh.prefs.aim.collectData = false
        fresh.prefs.preview = true
        XCTAssertFalse(fresh.prefs.waitsForHold)
        fresh.prefs.aim.fpsLimit = 144
        XCTAssertEqual(fresh.prefs.liveFPS, 30)
        fresh.prefs.aim.fpsLimit = 18
        XCTAssertEqual(fresh.prefs.liveFPS, 18)
        let restored = Session(library: library, defaults: defaults, recommendsAir: false)
        XCTAssertTrue(restored.prefs.airMode)
        XCTAssertFalse(restored.needsOutput)
        var legacy = Preferences()
        legacy.aim.jitter = 9
        legacy.aim.fpsLimit = 90
        legacy.aim.autoTrigger = true
        let bytes = try JSONEncoder().encode(legacy)
        XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("beforeAir"))
        defaults.set(bytes, forKey: "preferences1")
        let upgraded = Session(library: library, defaults: defaults, recommendsAir: true)
        XCTAssertFalse(upgraded.prefs.airMode)
        XCTAssertEqual(upgraded.prefs.aim.jitter, 9)
        XCTAssertFalse(upgraded.needsOutput)
        upgraded.prefs.aim.collectData = true
        upgraded.prefs.aim.autoTrigger = true
        upgraded.setAirMode(true)
        XCTAssertEqual(upgraded.prefs.aim.jitter, 0)
        XCTAssertFalse(upgraded.needsOutput || upgraded.prefs.aim.collectData)
        upgraded.setAirMode(false)
        XCTAssertEqual(upgraded.prefs.liveFPS, 90)
        XCTAssertTrue(upgraded.prefs.preview)
        XCTAssertEqual(upgraded.prefs.aim.jitter, 9)
        XCTAssertFalse(upgraded.needsOutput || upgraded.prefs.aim.collectData)
    }

    @MainActor
    func testInstallAndUseAndMismatchRequiresChoice() async throws {
        _ = NSApplication.shared
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let library = Library(root: dir)
        let domain = "AimmyTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let session = Session(library: library, defaults: defaults, recommendsAir: true)
        session.launch()
        try await settle(session)
        XCTAssertEqual(session.info?.backend, .coreML)
        let other = try library.install(Data(contentsOf: library.bundled), name: "Other test model.onnx")
        let previous = session.detector
        session.useDownload(other)
        XCTAssertEqual(session.loadingName, other.lastPathComponent)
        XCTAssertEqual(session.prefs.model, library.bundled.lastPathComponent)
        try await settle(session)
        XCTAssertFalse(session.detector === previous)
        XCTAssertEqual(session.prefs.model, other.lastPathComponent)
        XCTAssertEqual(session.info?.backend, session.prefs.backend)
        XCTAssertEqual(session.modelURL?.resolvingSymlinksInPath(), other.resolvingSymlinksInPath())
        let currentDetector = session.detector
        let broken = try library.install(Data("invalid".utf8), name: "Invalid.onnx")
        session.useDownload(broken)
        try await settle(session)
        XCTAssertTrue(session.detector === currentDetector)
        XCTAssertEqual(session.prefs.model, other.lastPathComponent)
        XCTAssertNotNil(session.message)
        session.message = nil
        let config = try library.install(Data(#"{"Suggested Model":"aiov10","AI FPS Limit":100}"#.utf8), name: "Example.cfg")
        session.useDownload(config)
        XCTAssertTrue(session.modelMismatch && session.reviewPair)
        XCTAssertNil(session.configs.first(where: { $0.lastPathComponent == session.prefs.config }))
        session.reviewPair = false
        session.start()
        XCTAssertFalse(session.live)
        XCTAssertTrue(session.reviewPair)
        session.keepModel()
        XCTAssertFalse(session.modelMismatch || session.reviewPair)
        XCTAssertEqual(session.prefs.aim.fpsLimit, 30)
        XCTAssertEqual(session.prefs.config, "Example.cfg")
        let next = Session(library: library, defaults: defaults, recommendsAir: true)
        XCTAssertEqual(next.prefs.model, other.lastPathComponent)
        XCTAssertFalse(next.modelMismatch, "Explicit choice should survive a permission restart")
        next.prefs.aim.suggestedModel = "A different file.onnx"
        XCTAssertTrue(next.modelMismatch)
        next.prefs.aim.suggestedModel = "aiov10"
        XCTAssertTrue(next.modelMismatch)
        XCTAssertEqual(next.suggestedFile, library.bundled)
        next.useSuggestion()
        try await settle(next)
        XCTAssertEqual(next.prefs.model, library.bundled.lastPathComponent)
        XCTAssertFalse(next.modelMismatch || next.reviewPair)
        let legacy = try library.install(Data(#"{"Suggested Model":"Arsenal [Red Outline] (1.2K) by Themida.onnx  (Found in Downloadable Model menu)","Target Class":"Player","FOV Size":910}"#.utf8), name: "Legacy.cfg")
        next.useDownload(legacy)
        XCTAssertEqual(next.suggestedEntry?.name, "Arsenal [Red Outline] (1.2K) by Themida.onnx")
        let pending = try XCTUnwrap(next.pendingConfig)
        let selected = pending.applying(to: next.prefs, size: 992, labels: ["Player"])
        XCTAssertEqual(selected.aim.targetClass, "Player")
        XCTAssertEqual(selected.aim.fovSize, 910)
        XCTAssertEqual(next.prefs.config, "Example.cfg")
        let unknown = try library.install(Data(#"{"Suggested Model":"../../missing.onnx"}"#.utf8), name: "Unknown.cfg")
        next.useDownload(unknown)
        XCTAssertNil(next.suggestedFile)
        XCTAssertNil(next.suggestedEntry)
        next.useSuggestion()
        XCTAssertEqual(next.page, .models)
        XCTAssertNil(next.fetching)
        XCTAssertNil(next.pendingConfig)
        XCTAssertFalse(next.reviewPair)
        try FileManager.default.removeItem(at: other)
        session.reloadFiles()
        XCTAssertNil(session.detector)
        XCTAssertNotNil(session.message)
        XCTAssertFalse(session.live)
    }

    @MainActor
    func testExplicitModelChoiceSurvivesAsyncResize() async throws {
        _ = NSApplication.shared
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let library = Library(root: dir)
        let session = Session(library: library, defaults: nil, recommendsAir: false)
        session.prefs.backend = .cpu
        // The tiny dynamic RGB graph used by DetectorTests.
        let bytes = try XCTUnwrap(Data(base64Encoded: "CAg66wEKIAoGcGl4ZWxzEgNhdmciEUdsb2JhbEF2ZXJhZ2VQb29sChMKA2F2ZxIDcmdiIgdGbGF0dGVuCicKA2JveAoDcmdiEgZzY29yZXMiBkNvbmNhdCoLCgRheGlzGAGgAQIKJQoGc2NvcmVzEgNvdXQiCVVuc3F1ZWV6ZSoLCgRheGVzQAKgAQcSBHRlc3QqHQgBCAQQAUIDYm94ShAAAABAAAAAQAAAgEAAAIBAWiIKBnBpeGVscxIYChYIARISCgIIAQoCCAMKAxIBaAoDEgF3YhkKA291dBISChAIARIMCgIIAQoCCAcKAggBQgIQC3IqCgVuYW1lcxIhezA6ICdyZWQnLCAxOiAnZ3JlZW4nLCAyOiAnYmx1ZSd9"))
        let file = try library.install(bytes, name: "Dynamic.onnx")
        session.useDownload(file)
        try await settle(session)
        XCTAssertEqual(session.info?.dynamic, true)
        let cfg = try library.install(Data(#"{"Suggested Model":"other.onnx","Image Size":"320","Target Class":"red"}"#.utf8), name: "Resize.cfg")
        session.useDownload(cfg)
        XCTAssertTrue(session.reviewPair)
        XCTAssertFalse(session.loading)
        XCTAssertEqual(session.info?.width, 640)
        session.keepModel()
        try await settle(session)
        XCTAssertEqual(session.prefs.model, file.lastPathComponent)
        XCTAssertEqual(session.info?.width, 320)
        XCTAssertEqual(session.prefs.aim.targetClass, "red")
        XCTAssertFalse(session.reviewPair || session.modelMismatch)
        XCTAssertNil(session.message)
    }

    @MainActor
    func testAirPreviewStates() async throws {
        guard let folder = ProcessInfo.processInfo.environment["AIMMY_RENDER_DIR"] else { return }
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let destination = URL(fileURLWithPath: folder, isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let session = Session(library: Library(root: dir), defaults: nil, recommendsAir: true)
        session.launch()
        try await settle(session)
        try await render(session, to: destination.appendingPathComponent("Air.png"))
        session.prefs.aim.aimAssist = true
        session.prefs.aim.suggestedModel = "Example model.onnx"
        session.allowed = []
        try await render(session, to: destination.appendingPathComponent("Mismatch.png"),
                         view: AnyView(Shell(session: session).frame(width: 946, height: 642)))
        let appPath = URL(fileURLWithPath: "/Applications/Aimmy.app")
        let copy = AppLocation(url: appPath, otherCopies: [], version: "0.2.1")
        let panel = AnyView(AccessPanel(session: session, location: copy, expanded: true).padding(20)
            .frame(width: 800, height: 660).environment(\.colorScheme, .dark).background(Color(white: 0.075)))
        try await render(session, to: destination.appendingPathComponent("Access.png"), view: panel)
        session.prefs.aim.suggestedModel = "Phantom Forces (4K) by valk.onnx"
        try await render(session, to: destination.appendingPathComponent("Choices.png"),
                         view: AnyView(ModelResolutionView(session: session).environment(\.colorScheme, .dark)
                            .background(Color(white: 0.075))))
        session.prefs.aim.suggestedModel = ""
        session.live = true
        session.waiting = true
        session.hotkeys = true
        try await render(session, to: destination.appendingPathComponent("Waiting.png"))
        session.stop()
    }

    @MainActor
    func testAccessRecoveryAndAirPreset() async throws {
        _ = NSApplication.shared
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let s = Session(library: Library(root: dir), defaults: nil, recommendsAir: false)
        s.updateAccess([.screen])
        XCTAssertTrue(s.missing.isEmpty)
        s.prefs.aim.aimAssist = true
        XCTAssertEqual(s.missing, [.keys, .pointer])
        s.updateAccess([.screen, .keys, .pointer])
        XCTAssertTrue(s.missing.isEmpty)
        s.prefs.aim.suggestedModel = "Removed.onnx"
        s.prefs.config = "Legacy.cfg"
        XCTAssertTrue(s.modelMismatch)
        s.setAirMode(true)
        XCTAssertFalse(s.modelMismatch)
        XCTAssertTrue(s.prefs.config.isEmpty)
        s.setAirMode(false)
        XCTAssertTrue(s.modelMismatch)
        XCTAssertEqual(s.prefs.config, "Legacy.cfg")
        s.keepModel()
        XCTAssertFalse(s.modelMismatch)
        s.setAirMode(true)
        s.setAirMode(false)
        XCTAssertFalse(s.modelMismatch)
        XCTAssertEqual(s.prefs.config, "Legacy.cfg")
        s.live = true
        s.updateAccess([.screen, .keys])
        XCTAssertFalse(s.live)
        XCTAssertEqual(s.page, .settings)
        XCTAssertNotNil(s.accessProblem)
        XCTAssertTrue(Session.canProbe(selected: 42, active: 42, grants: [.screen]))
        XCTAssertFalse(Session.canProbe(selected: 42, active: 1, grants: [.screen]))
        XCTAssertFalse(Session.canProbe(selected: 42, active: 42, grants: [.keys, .pointer]))
        XCTAssertFalse(Session.canProbe(selected: 0, active: 0, grants: [.screen]))
        let probe = ScreenCapture()
        s.screenProbe = probe
        s.checkingDisplay = true
        s.finishProbe(ScreenCapture(), result: "Late reply")
        XCTAssertTrue(s.checkingDisplay)
        XCTAssertNil(s.screenTestResult)
        s.finishProbe(probe, result: "One frame", success: true)
        try await settle(s)
        XCTAssertEqual(s.screenTestResult, "One frame")
        XCTAssertNotNil(s.accessProblem)
        s.finishProbe(probe, result: "Late error")
        XCTAssertEqual(s.screenTestResult, "One frame")
        for path in ["/private/var/AppTranslocation/id/d/Aimmy.app", "/Downloads/Aimmy.app", "/Applications/Aimmy Backup.abc/Aimmy.app"] {
            XCTAssertTrue(AppLocation(url: URL(fileURLWithPath: path), otherCopies: [], version: "test").temporary)
        }
        XCTAssertFalse(AppLocation(url: URL(fileURLWithPath: "/Applications/Aimmy.app"), otherCopies: [], version: "test").temporary)
    }

    @MainActor private func settle(_ session: Session) async throws {
        for _ in 0..<600 {
            if !session.busy { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw AimError("Model operation timed out.")
    }

    @MainActor private func render(_ session: Session, to url: URL, view: AnyView? = nil) async throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1036, height: 702), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        defer { window.close() }
        let host = NSHostingView(rootView: view ?? AnyView(Shell(session: session)))
        window.contentView = host
        host.frame = window.contentView!.bounds
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(130))
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
    }
}
