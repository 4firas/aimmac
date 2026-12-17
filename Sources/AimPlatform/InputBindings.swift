import Foundation
import CoreGraphics

/// Names retain Aimmy’s defaults. Keyboard assignments are physical ANSI key positions.
public struct InputBindings: Equatable, Codable, Sendable {
    public var aim = "Right"
    public var secondary = "LMenu"
    public var dynamic = "Left"
    public var emergency = "Delete"
    public var modelSwitch = "OemPipe"
    public init() {}

    static let buttons = ["Left", "Right", "Middle", "XButton1", "XButton2"]
    static let keys: [Int64: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
        11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 18: "D1", 19: "D2",
        20: "D3", 21: "D4", 22: "D6", 23: "D5", 24: "OemPlus", 25: "D9", 26: "D7", 27: "OemMinus",
        28: "D8", 29: "D0", 30: "Oem6", 31: "O", 32: "U", 33: "Oem4", 34: "I", 35: "P",
        36: "Return", 37: "L", 38: "J", 39: "OemQuotes", 40: "K", 41: "Oem1", 42: "OemPipe",
        43: "OemComma", 44: "OemQuestion", 45: "N", 46: "M", 47: "OemPeriod", 48: "Tab", 49: "Space",
        50: "Oem3", 51: "Delete", 53: "Escape", 54: "RWin", 55: "LWin", 56: "LShiftKey",
        58: "LMenu", 59: "LControlKey", 60: "RShiftKey", 61: "RMenu", 62: "RControlKey",
        64: "F17", 79: "F18", 80: "F19", 90: "F20", 96: "F5", 97: "F6", 98: "F7", 99: "F3",
        100: "F8", 101: "F9", 103: "F11", 105: "F13", 106: "F16", 107: "F14", 109: "F10",
        111: "F12", 113: "F15", 115: "Home", 116: "PageUp", 117: "ForwardDelete", 118: "F4",
        119: "End", 120: "F2", 121: "PageDown", 122: "F1", 123: "LeftArrow", 124: "RightArrow",
        125: "DownArrow", 126: "UpArrow"
    ]

    private static let codes = Dictionary(uniqueKeysWithValues: keys.map { ($1, CGKeyCode($0)) })

    static func physicallyPressed(_ name: String) -> Bool {
        if let code = codes[name] { return CGEventSource.keyState(.hidSystemState, key: code) }
        if let index = buttons.firstIndex(of: name), let button = CGMouseButton(rawValue: UInt32(index)) {
            return CGEventSource.buttonState(.hidSystemState, button: button)
        }
        return false
    }

    private static let labels: [String: String] = [
        "Left": "Left mouse", "Right": "Right mouse", "Middle": "Middle mouse",
        "XButton1": "Mouse 4", "XButton2": "Mouse 5", "LMenu": "Left Option", "RMenu": "Right Option",
        "LControlKey": "Left Control", "RControlKey": "Right Control",
        "LShiftKey": "Left Shift", "RShiftKey": "Right Shift", "LWin": "Left Command", "RWin": "Right Command",
        "ForwardDelete": "Forward Delete", "LeftArrow": "Left arrow", "RightArrow": "Right arrow",
        "DownArrow": "Down arrow", "UpArrow": "Up arrow", "PageUp": "Page Up", "PageDown": "Page Down",
        "OemPipe": "Backslash", "OemQuotes": "'", "OemPlus": "=", "OemMinus": "-", "Oem1": ";",
        "OemPeriod": ".", "OemComma": ",", "OemQuestion": "/", "Oem3": "`", "Oem4": "[", "Oem6": "]"
    ]

    public static func label(_ key: String) -> String {
        if key.count == 2, key.hasPrefix("D"), key.last?.isNumber == true { return String(key.suffix(1)) }
        return labels[key] ?? key
    }

    public static let choices = buttons + keys.values.sorted {
        label($0).localizedStandardCompare(label($1)) == .orderedAscending
    }

    var valid: Bool {
        [aim, secondary, dynamic, emergency, modelSwitch].allSatisfy(Self.choices.contains)
    }
}

struct BindingState {
    enum Action: Equatable { case stop, switchModel, release, none }
    var bindings: InputBindings
    private(set) var held = Set<String>()
    private(set) var heldSince: Double = .infinity

    var aiming: Bool { held.contains(bindings.aim) || held.contains(bindings.secondary) }

    mutating func handle(_ key: String, pressed: Bool, now: Double) -> Action {
        // Only remember the configured keys. No text or key history is collected.
        if pressed && key == bindings.emergency { return .stop }
        if key != bindings.aim && key != bindings.secondary && key != bindings.dynamic &&
            key != bindings.modelSwitch && key != "Left" && key != "Right" { return .none }
        let wasAiming = aiming
        if pressed {
            guard held.insert(key).inserted else { return .none }
            if !wasAiming && aiming { heldSince = now }
            if key == bindings.modelSwitch { return .switchModel }
        } else {
            held.remove(key)
            if wasAiming && !aiming {
                heldSince = .infinity
                return .release
            }
        }
        return .none
    }

    func permits(frameTime: Double, now: Double, constant: Bool) -> Bool {
        // A late inference from a previous hold must never reach a subsequent one.
        (constant || (aiming && frameTime >= heldSince)) && now - frameTime < 0.25 && frameTime <= now
    }
}

/// A click is a 20 ms pulse. Spray is re-armed per eligible observation and expires
/// on a short watchdog so a stalled capture or inference cannot leave the button held.
struct TriggerState {
    enum Action: Equatable { case down, up, none }
    private(set) var active = false
    private(set) var deadline: Double = .infinity
    private var spray = false
    private var lastPulseEnd = -Double.infinity

    mutating func update(eligible: Bool, spray: Bool, delay: Double, now: Double) -> Action {
        if active {
            if now >= deadline || self.spray != spray || (spray && !eligible) { return release(now: now) }
            if spray { deadline = now + 0.25 }
            return .none
        }
        guard eligible, spray || now - lastPulseEnd >= max(0, delay) else { return .none }
        active = true
        self.spray = spray
        deadline = now + (spray ? 0.25 : 0.02)
        return .down
    }

    mutating func release(now: Double) -> Action {
        guard active else { return .none }
        if !spray { lastPulseEnd = now }
        active = false
        deadline = .infinity
        return .up
    }
}
