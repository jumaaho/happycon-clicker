import XCTest
@testable import HappyCon

final class InputStateTests: XCTestCase {
    func testHoldingButtonProducesOnePressAndOneRelease() {
        var state = PressTracker()
        XCTAssertEqual(state.update("Y", pressed: true), .pressed)
        XCTAssertNil(state.update("Y", pressed: true))
        XCTAssertEqual(state.update("Y", pressed: false), .released)
        XCTAssertNil(state.update("Y", pressed: false))
        XCTAssertEqual(state.update("Y", pressed: true), .pressed)
    }

    func testIndependentButtonsAndReconnect() {
        var state = PressTracker()
        XCTAssertEqual(state.update("Y", pressed: true), .pressed)
        XCTAssertEqual(state.update("A", pressed: true), .pressed)
        state.reset()
        XCTAssertEqual(state.update("Y", pressed: true), .pressed)
        XCTAssertNil(state.update("B", pressed: false))
    }

    func testProfileRoundTripsAndIgnoresUnboundButtons() throws {
        var profile = Profile(model: "Joy-Con (R)", bindings: [])
        profile.setSlides(previous: "Button X", next: "Button B")
        profile.set(Binding(button: "Right Trigger", shortcut: Shortcut(modifiers: [.control, .option]), hold: true))
        let decoded = try JSONDecoder().decode(Profile.self, from: JSONEncoder().encode(profile))
        XCTAssertEqual(decoded, profile)
        XCTAssertEqual(decoded.binding(for: "Button X")?.shortcut, .left)
        XCTAssertEqual(decoded.binding(for: "Button B")?.shortcut, .right)
        XCTAssertEqual(decoded.binding(for: "Right Trigger")?.hold, true)
        XCTAssertNil(decoded.binding(for: "Button A"))
    }

    func testSetReplacesAndSlidesSetupReplacesOldPair() {
        var profile = Profile(model: "m", bindings: [])
        profile.setSlides(previous: "X", next: "B")
        profile.set(Binding(button: "ZR", shortcut: Shortcut(modifiers: [.control, .option]), hold: true))
        profile.set(Binding(button: "ZR", shortcut: Shortcut(modifiers: [.command], keyCode: 40, keyName: "K"), hold: false))
        XCTAssertEqual(profile.bindings.count, 3)
        XCTAssertEqual(profile.binding(for: "ZR")?.shortcut.description, "⌘K")
        profile.setSlides(previous: "Y", next: "A")
        XCTAssertNil(profile.binding(for: "X"))
        XCTAssertNil(profile.binding(for: "B"))
        XCTAssertEqual(profile.binding(for: "Y")?.shortcut, .left)
        XCTAssertNotNil(profile.binding(for: "ZR"))
        profile.remove(button: "ZR")
        XCTAssertNil(profile.binding(for: "ZR"))
    }

    func testLegacyMappingMigrates() throws {
        let json = #"{"model":"Joy-Con (R)","previous":"Button X","next":"Button B"}"#.data(using: .utf8)!
        let profile = try JSONDecoder().decode(LegacyMapping.self, from: json).profile
        XCTAssertEqual(profile.model, "Joy-Con (R)")
        XCTAssertEqual(profile.binding(for: "Button X"), Binding(button: "Button X", shortcut: .left, hold: false))
        XCTAssertEqual(profile.binding(for: "Button B"), Binding(button: "Button B", shortcut: .right, hold: false))
    }

    func testPlainArrowTapIsKeyDownUpWithoutFlags() {
        XCTAssertEqual(Shortcut.left.tapStrokes, [
            KeyStroke(keyCode: 123, down: true, modifierOnly: false, flags: 0),
            KeyStroke(keyCode: 123, down: false, modifierOnly: false, flags: 0),
        ])
    }

    func testModifierOnlyHoldPressesInOrderAndReleasesInReverse() {
        let s = Shortcut(modifiers: [.control, .option])
        XCTAssertEqual(s.description, "⌃⌥")
        XCTAssertEqual(s.pressStrokes, [
            KeyStroke(keyCode: 59, down: true, modifierOnly: true, flags: 0x0004_0101),
            KeyStroke(keyCode: 58, down: true, modifierOnly: true, flags: 0x000C_0121),
        ])
        XCTAssertEqual(s.releaseStrokes, [
            KeyStroke(keyCode: 58, down: false, modifierOnly: true, flags: 0x0004_0101),
            KeyStroke(keyCode: 59, down: false, modifierOnly: true, flags: 0),
        ])
    }

    func testComboWrapsKeyInsideModifiers() {
        let s = Shortcut(modifiers: [.command, .shift], keyCode: 40, keyName: "K")
        XCTAssertEqual(s.description, "⇧⌘K")
        let strokes = s.tapStrokes
        XCTAssertEqual(strokes.map(\.keyCode), [56, 55, 40, 40, 55, 56])
        XCTAssertEqual(strokes.map(\.down), [true, true, true, false, false, false])
        XCTAssertEqual(strokes[2].flags, Modifiers([.shift, .command]).eventFlags)
        XCTAssertEqual(strokes.last?.flags, 0)
    }

    func testJoyConTopButtonsFromObservedReports() {
        let r = JoyConHID.rightProduct
        func pressed(_ report: [UInt8], id: UInt32 = 0x3F, product: Int = JoyConHID.rightProduct) -> [String] {
            (JoyConHID.topButtons(product: product, reportID: id, report: report) ?? []).filter(\.1).map(\.0)
        }
        // Bytes captured from a real Joy-Con (R) in simple HID mode.
        XCTAssertEqual(pressed([0x3F, 0x00, 0x80]), ["ZR"])
        XCTAssertEqual(pressed([0x3F, 0x00, 0x40]), ["R"])
        XCTAssertEqual(pressed([0x3F, 0x01, 0x00]), [])
        XCTAssertEqual(pressed([0x3F, 0x00, 0xC0], product: JoyConHID.leftProduct), ["L", "ZL"])
        // Full mode: right buttons in data byte 2, left in byte 4.
        XCTAssertEqual(pressed([0x30, 0, 0, 0x80, 0, 0], id: 0x30), ["ZR"])
        XCTAssertEqual(pressed([0x30, 0, 0, 0, 0, 0x40], id: 0x30, product: JoyConHID.leftProduct), ["L"])
        XCTAssertNil(JoyConHID.topButtons(product: 0x1234, reportID: 0x3F, report: [0x3F, 0, 0x80]))
        XCTAssertNil(JoyConHID.topButtons(product: r, reportID: 0x81, report: [0x81, 0, 0]))
        XCTAssertNil(JoyConHID.topButtons(product: r, reportID: 0x3F, report: [0x3F]))
    }

    func testPickerKeysAreUniqueAndIncludeArrows() {
        let keys = Shortcut.pickerKeys
        XCTAssertEqual(Set(keys.map(\.code)).count, keys.count)
        XCTAssertEqual(Set(keys.map(\.name)).count, keys.count)
        XCTAssertEqual(keys.first { $0.name == "←" }?.code, Shortcut.left.keyCode)
        XCTAssertEqual(keys.first { $0.name == "→" }?.code, Shortcut.right.keyCode)
        XCTAssertEqual(keys.first { $0.name == "K" }?.code, 40)
    }
}
