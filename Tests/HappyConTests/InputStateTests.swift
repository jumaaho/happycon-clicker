import XCTest
@testable import HappyCon

final class InputStateTests: XCTestCase {
    func testHoldingButtonProducesOnlyOnePress() {
        var state = PressTracker()
        XCTAssertTrue(state.update("Y", pressed: true))
        XCTAssertFalse(state.update("Y", pressed: true))
        XCTAssertFalse(state.update("Y", pressed: false))
        XCTAssertTrue(state.update("Y", pressed: true))
    }
    func testIndependentButtonsAndReconnect() {
        var state = PressTracker()
        XCTAssertTrue(state.update("Y", pressed: true))
        XCTAssertTrue(state.update("A", pressed: true))
        state.reset()
        XCTAssertTrue(state.update("Y", pressed: true))
    }
    func testLearnedMappingsRoundTripAndIgnoreOtherButtons() throws {
        let mapping = Mapping(model: "Joy-Con (R)", previous: "Button X", next: "Button B")
        let decoded = try JSONDecoder().decode(Mapping.self, from: JSONEncoder().encode(mapping))
        XCTAssertEqual(decoded.model, mapping.model)
        XCTAssertEqual(decoded.action(for: "Button X"), .previous)
        XCTAssertEqual(decoded.action(for: "Button B"), .next)
        XCTAssertNil(decoded.action(for: "Button A"))
        XCTAssertEqual(SlideAction.previous.keyCode, 123)
        XCTAssertEqual(SlideAction.next.keyCode, 124)
    }
}
