import XCTest
import SwiftUI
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
        let session = Session(library: Library(root: dir), defaults: nil)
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
