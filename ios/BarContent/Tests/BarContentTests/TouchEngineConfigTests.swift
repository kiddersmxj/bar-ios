import XCTest
@testable import BarContent

final class TouchEngineConfigTests: XCTestCase {
    func testUserWidgetPathTurnsTouchToMouseAndCapsOn() {
        let s = Dictionary(uniqueKeysWithValues: TouchEngineConfig.settings(userWidgets: true).map { ($0.key, $0.value) })
        XCTAssertEqual(s["TouchToMouse"], "1")
        XCTAssertEqual(s["TouchConfigCaps"], "1")
        XCTAssertEqual(s.count, 2)
    }

    func testOverlayPathTurnsBothOff() {
        let s = Dictionary(uniqueKeysWithValues: TouchEngineConfig.settings(userWidgets: false).map { ($0.key, $0.value) })
        XCTAssertEqual(s["TouchToMouse"], "0")
        XCTAssertEqual(s["TouchConfigCaps"], "0")
    }
}
