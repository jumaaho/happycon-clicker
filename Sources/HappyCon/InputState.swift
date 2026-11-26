import Foundation

/// Keyboard modifiers in the order they are pressed (and released in reverse).
struct Modifiers: OptionSet, Codable, Hashable {
    let rawValue: Int
    static let control = Modifiers(rawValue: 1 << 0)
    static let option = Modifiers(rawValue: 1 << 1)
    static let shift = Modifiers(rawValue: 1 << 2)
    static let command = Modifiers(rawValue: 1 << 3)
    static let function = Modifiers(rawValue: 1 << 4)

    /// Left-side virtual key code, CGEventFlags bits (generic mask + left-device bit) and display symbol.
    static let keys: [(modifier: Modifiers, keyCode: UInt16, flags: UInt64, symbol: String)] = [
        (.control, 59, 0x0004_0001, "⌃"),
        (.option, 58, 0x0008_0020, "⌥"),
        (.shift, 56, 0x0002_0002, "⇧"),
        (.command, 55, 0x0010_0008, "⌘"),
        (.function, 63, 0x0080_0000, "fn"),
    ]

    var eventFlags: UInt64 {
        let bits = Modifiers.keys.filter { contains($0.modifier) }.reduce(0) { $0 | $1.flags }
        return bits == 0 ? 0 : bits | 0x100 // NX_NONCOALESCEDMASK, present on real events
    }
    var symbols: String { Modifiers.keys.filter { contains($0.modifier) }.map(\.symbol).joined() }
}

/// One synthetic keyboard event. `modifierOnly` events are posted as flagsChanged.
struct KeyStroke: Equatable {
    let keyCode: UInt16
    let down: Bool
    let modifierOnly: Bool
    let flags: UInt64
}

struct Shortcut: Codable, Equatable {
    var modifiers: Modifiers
    /// nil means a modifier-only shortcut such as ⌃⌥.
    var keyCode: UInt16?
    var keyName: String?

    static let left = Shortcut(modifiers: [], keyCode: 123, keyName: "←")
    static let right = Shortcut(modifiers: [], keyCode: 124, keyName: "→")

    var isEmpty: Bool { modifiers.isEmpty && keyCode == nil }
    var description: String { modifiers.symbols + (keyName ?? "") }

    /// Modifiers down in order, then the key down.
    var pressStrokes: [KeyStroke] {
        var held: Modifiers = []
        var strokes: [KeyStroke] = []
        for m in Modifiers.keys where modifiers.contains(m.modifier) {
            held.insert(m.modifier)
            strokes.append(KeyStroke(keyCode: m.keyCode, down: true, modifierOnly: true, flags: held.eventFlags))
        }
        if let keyCode { strokes.append(KeyStroke(keyCode: keyCode, down: true, modifierOnly: false, flags: held.eventFlags)) }
        return strokes
    }

    /// The key up, then modifiers up in reverse order.
    var releaseStrokes: [KeyStroke] {
        var held = modifiers
        var strokes: [KeyStroke] = []
        if let keyCode { strokes.append(KeyStroke(keyCode: keyCode, down: false, modifierOnly: false, flags: held.eventFlags)) }
        for m in Modifiers.keys.reversed() where modifiers.contains(m.modifier) {
            held.remove(m.modifier)
            strokes.append(KeyStroke(keyCode: m.keyCode, down: false, modifierOnly: true, flags: held.eventFlags))
        }
        return strokes
    }

    var tapStrokes: [KeyStroke] { pressStrokes + releaseStrokes }

    /// Keys offered in the binding editor, by physical (ANSI/ISO) key position.
    static let pickerKeys: [(name: String, code: UInt16)] = {
        let letters: [(String, UInt16)] = [
            ("A", 0), ("B", 11), ("C", 8), ("D", 2), ("E", 14), ("F", 3), ("G", 5), ("H", 4), ("I", 34),
            ("J", 38), ("K", 40), ("L", 37), ("M", 46), ("N", 45), ("O", 31), ("P", 35), ("Q", 12), ("R", 15),
            ("S", 1), ("T", 17), ("U", 32), ("V", 9), ("W", 13), ("X", 7), ("Y", 16), ("Z", 6),
        ]
        let digits: [(String, UInt16)] = [
            ("0", 29), ("1", 18), ("2", 19), ("3", 20), ("4", 21), ("5", 23), ("6", 22), ("7", 26), ("8", 28), ("9", 25),
        ]
        let special: [(String, UInt16)] = [
            ("Space", 49), ("Return", 36), ("Tab", 48), ("Esc", 53), ("Delete", 51),
            ("←", 123), ("→", 124), ("↑", 126), ("↓", 125), ("Page Up", 116), ("Page Down", 121), ("Home", 115), ("End", 119),
        ]
        let fKeys: [(String, UInt16)] = [
            ("F1", 122), ("F2", 120), ("F3", 99), ("F4", 118), ("F5", 96), ("F6", 97),
            ("F7", 98), ("F8", 100), ("F9", 101), ("F10", 109), ("F11", 103), ("F12", 111),
        ]
        return (special + letters + digits + fKeys).map { (name: $0.0, code: $0.1) }
    }()
}

struct Binding: Codable, Equatable {
    var button: String
    var shortcut: Shortcut
    /// true: keys stay down while the button is held (push-to-talk). false: one tap per press.
    var hold: Bool
    var summary: String { "\(button) → \(shortcut.description)\(hold ? " (hold)" : "")" }
}

struct Profile: Codable, Equatable {
    var model: String
    var bindings: [Binding]

    func binding(for button: String) -> Binding? { bindings.first { $0.button == button } }

    /// Adds a binding, replacing any existing binding for the same button.
    mutating func set(_ binding: Binding) {
        if let i = bindings.firstIndex(where: { $0.button == binding.button }) { bindings[i] = binding }
        else { bindings.append(binding) }
    }

    mutating func remove(button: String) { bindings.removeAll { $0.button == button } }

    /// Replaces the slide clicker pair: removes any plain ←/→ bindings, then maps the two buttons.
    mutating func setSlides(previous: String, next: String) {
        bindings.removeAll { $0.shortcut == .left || $0.shortcut == .right }
        set(Binding(button: previous, shortcut: .left, hold: false))
        set(Binding(button: next, shortcut: .right, hold: false))
    }
}

/// Version 0.1 storage format, kept for migration.
struct LegacyMapping: Codable {
    let model: String
    let previous: String
    let next: String
    var profile: Profile {
        var p = Profile(model: model, bindings: [])
        p.setSlides(previous: previous, next: next)
        return p
    }
}

/// Reads the top buttons (R/ZR, L/ZL) from raw Joy-Con HID reports. Apple's GameController
/// does not expose them for a single Joy-Con, which it treats as a sideways mini gamepad.
enum JoyConHID {
    static let vendor = 0x057E
    static let leftProduct = 0x2006
    static let rightProduct = 0x2007

    /// Returns (button name, pressed) for the top buttons, or nil for unrelated reports.
    static func topButtons(product: Int, reportID: UInt32, report: [UInt8]) -> [(String, Bool)]? {
        guard product == leftProduct || product == rightProduct else { return nil }
        let isRight = product == rightProduct
        // IOKit normally includes the report ID as the first byte; tolerate either form.
        let base = report.first == UInt8(truncatingIfNeeded: reportID) ? 1 : 0
        let index: Int
        switch reportID {
        case 0x3F: index = base + 1 // simple HID mode: bit 6 = L/R, bit 7 = ZL/ZR
        case 0x21, 0x30, 0x31, 0x32, 0x33: index = base + (isRight ? 2 : 4) // full mode: per-side button byte
        default: return nil
        }
        guard report.count > index else { return nil }
        let byte = report[index]
        let names = isRight ? ("R", "ZR") : ("L", "ZL")
        return [(names.0, byte & 0x40 != 0), (names.1, byte & 0x80 != 0)]
    }
}

enum PressEdge { case pressed, released }

struct PressTracker {
    private var held: Set<String> = []
    mutating func update(_ button: String, pressed: Bool) -> PressEdge? {
        if pressed { return held.insert(button).inserted ? .pressed : nil }
        return held.remove(button) != nil ? .released : nil
    }
    mutating func reset() { held.removeAll() }
}
