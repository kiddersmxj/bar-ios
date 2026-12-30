import XCTest
@testable import BarContent

final class WidgetConfigTests: XCTestCase {
    /// As BAR's tableSave writes it, after the Touch overlay 0.23 switched widgets off.
    static let config = """
    -- Widget Custom data and order, order = 0 disabled widget
    return {
    \tallowUserWidgets = true,
    \tdata = {
    \t\t["Attack Range GL4"] = {
    \t\t\tenabled = 0,
    \t\t},
    \t\tBuildETA = 0,
    \t\t["Some Widget"] = {
    \t\t\torder = {
    \t\t\t\tBuildETA = 0,
    \t\t\t},
    \t\t},
    \t},
    \torder = {
    \t\t["Attack Range GL4"] = 0,
    \t\tBuildETA = 0,
    \t\t["Commander Name Tags"] = 0,
    \t\t["Defense Range GL4"] = 12,
    \t\t["Sensor Ranges LOS"] = 0,
    \t\t["Sensor Ranges Radar"] = 0,
    \t},
    \treplaced = {},
    }
    """

    func testReenablesOnlyTheNamedOffEntriesInOrder() {
        let names = ["BuildETA", "Sensor Ranges Radar", "Sensor Ranges Sonar", "Defense Range GL4",
                     "Attack Range GL4", "Sensor Ranges LOS"]
        let (text, done) = WidgetConfig.reenable(Self.config, widgets: names)
        XCTAssertEqual(done, ["BuildETA", "Sensor Ranges Radar", "Attack Range GL4", "Sensor Ranges LOS"])
        // The player's own choices: Commander Name Tags off, Defense Range at its place.
        XCTAssertTrue(text.contains("\t\t[\"Commander Name Tags\"] = 0,"))
        XCTAssertTrue(text.contains("\t\t[\"Defense Range GL4\"] = 12,"))
        XCTAssertFalse(text.contains("[\"Sensor Ranges LOS\"] = 0"))
        XCTAssertFalse(text.contains("\t\t[\"Attack Range GL4\"] = 0,"))
        // Outside order nothing changes, BuildETA's data entry included.
        XCTAssertTrue(text.contains("\tdata = {\n\t\t[\"Attack Range GL4\"] = {\n\t\t\tenabled = 0,\n\t\t},\n\t\tBuildETA = 0,\n"))
        XCTAssertTrue(text.contains("\t\t\torder = {\n\t\t\t\tBuildETA = 0,\n\t\t\t},"))
        XCTAssertTrue(text.hasSuffix("\treplaced = {},\n}"))
        // Twice is the same as once.
        XCTAssertEqual(WidgetConfig.reenable(text, widgets: names).reenabled, [])
    }

    func testNoOrderTable() {
        let t = "return {\n\tallowUserWidgets = true,\n}\n"
        XCTAssertEqual(WidgetConfig.reenable(t, widgets: ["BuildETA"]).text, t)
    }
}
