import XCTest
final class ZZShots: XCTestCase {
    func shot(_ n: String) { try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "/private/tmp/claude-501/s/807712376692/scratchpad/\(n).png")) }
    func testShots() {
        let app = XCUIApplication(); app.launchArguments = ["-resetStore"]; app.launch()
        let next = app.buttons["setup.next"]; XCTAssertTrue(next.waitForExistence(timeout: 15)); next.tap()
        app.buttons["watch.samsung"].tap(); sleep(1); shot("setup")
        app.terminate(); app.launchArguments = ["-resetStore", "-seedDemo"]; app.launch()
        let gear = app.buttons.matching(NSPredicate(format: "label == 'Settings'")).firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 15)); gear.tap()
        let d = app.buttons["settings.devices"]; XCTAssertTrue(d.waitForExistence(timeout: 5)); shot("menu"); d.tap()
        XCTAssertTrue(app.buttons["watch.garmin"].waitForExistence(timeout: 5)); sleep(1); shot("devices")
    }
}
