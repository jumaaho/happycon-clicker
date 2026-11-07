import Foundation

enum SlideAction: String, Codable {
    case previous, next
    var keyCode: UInt16 { self == .previous ? 123 : 124 }
}

struct Mapping: Codable {
    let model: String
    let previous: String
    let next: String
    func action(for button: String) -> SlideAction? {
        if button == previous { return .previous }
        if button == next { return .next }
        return nil
    }
}

struct PressTracker {
    private var held: Set<String> = []
    mutating func update(_ button: String, pressed: Bool) -> Bool {
        if pressed { return held.insert(button).inserted }
        held.remove(button)
        return false
    }
    mutating func reset() { held.removeAll() }
}
