import XCTest
@testable import AimCore

final class AimConfigTests: XCTestCase {
    func testPortableProfileRoundTrip() throws {
        var s = AimSettings()
        s.suggestedModel = "Test.onnx"
        s.alignment = .top
        s.movementPath = .perlin
        s.tracerPosition = .middle
        s.detectionArea = .mouse
        s.predictionMethod = .shalloe
        s.targetClass = "Tank"
        s.imageSize = 416
        s.fovStyle = .rectangle
        s.fovSize = 254
        s.fpsLimit = 45
        s.rescueRatio = 0.32
        s.stickyGrace = 210
        s.lockStrictness = 1.8
        s.nmsThreshold = 0.66
        s.sensitivity = 0.55
        s.triggerDelay = 0.12
        s.xOffset = -4
        s.yOffset = -30
        var decoded = AimSettings()
        try decoded.applyConfig(s.configData())
        XCTAssertEqual(decoded, s)
    }

    func testLegacyProfileAndPrecedence() throws {
        var s = AimSettings()
        s.fpsLimit = 173
        s.stickyGrace = 300
        try s.applyConfig(Data("""
        {"FOV Size":187, "FOV_Size":188, "AI_Min_Conf":32, "Mouse_Sens":0.4,
         "Movement Path":"Precision", "X_Offset": -4.5, "Lock Strictness": 99,
         "NMS IoU Threshold": 0.001, "Lock Rescue Confidence": -2, "AI Minimum Confidence": 17}
        """.utf8))
        XCTAssertEqual(s.fovSize, 187)
        XCTAssertEqual(s.minimumConfidence, 17)
        XCTAssertEqual(s.sensitivity, 0.4)
        XCTAssertEqual(s.xOffset, -4.5)
        XCTAssertEqual(s.fpsLimit, 0)
        XCTAssertEqual(s.stickyGrace, 150)
        XCTAssertEqual(s.nmsThreshold, 0.35)
        XCTAssertEqual(s.lockStrictness, 3.5)
        XCTAssertEqual(s.rescueRatio, 0.25)
        XCTAssertEqual(s.movementPath, .bezier)
    }

    func testImportIsAtomicAndCannotEnableInputOrRecording() throws {
        var s = AimSettings()
        s.fpsLimit = 60
        let saved = s
        for invalid in ["{}", "[]", "broken", #"{"AI FPS Limit": true}"#,
                        #"{"Image Size": "608.1"}"#, #"{"Movement Path":"Invalid"}"#,
                        #"{"AI Minimum Confidence":"NaN"}"#, #"{"FOV Size":21,"Mouse Jitter":null}"#] {
            XCTAssertThrowsError(try s.applyConfig(Data(invalid.utf8)))
            XCTAssertEqual(s, saved)
        }
        try s.applyConfig(Data("""
        {"Aim Assist": true, "Collect Data While Playing": true, "Auto Trigger": true, "FOV Size": 47}
        """.utf8))
        XCTAssertEqual(s.fovSize, 47)
        XCTAssertFalse(s.aimAssist || s.collectData || s.autoTrigger)
        s.aimAssist = true
        s.collectData = true
        XCTAssertEqual(try JSONDecoder().decode(AimSettings.self, from: JSONEncoder().encode(s)), s)
        let portable = try XCTUnwrap(try JSONSerialization.jsonObject(with: s.configData()) as? [String: Any])
        XCTAssertNil(portable["Aim Assist"])
        XCTAssertNil(portable["Collect Data While Playing"])
    }
}
