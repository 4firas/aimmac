import ApplicationServices

/// Read-only preflights are separate from user-initiated TCC requests.
public enum PlatformPermissions {
    public static var screen: Bool { CGPreflightScreenCaptureAccess() }
    public static var accessibility: Bool { AXIsProcessTrusted() }
    public static var inputMonitoring: Bool { CGPreflightListenEventAccess() }

    @discardableResult public static func requestScreen() -> Bool { CGRequestScreenCaptureAccess() }
    @discardableResult public static func requestInputMonitoring() -> Bool { CGRequestListenEventAccess() }
    @discardableResult public static func requestAccessibility() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }
}
