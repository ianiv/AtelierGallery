import XCTest

/// Pairs by hand with the demo server, which accepts only its own token.
final class ConnectUITests: XCTestCase {
  @MainActor private func save(_ name: String) {
    guard let directory = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] else { return }
    let url = URL(fileURLWithPath: directory).appendingPathComponent("\(name).png")
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
  }

  @MainActor func testRejectedTokenStaysForCorrection() throws {
    let app = XCUIApplication()
    app.launchArguments = ["-AGDemo", "YES", "-AGReset", "YES", "-AGRoute", "connect"]
    app.launch()

    let host = app.textFields["connect.host"]
    XCTAssertTrue(host.waitForExistence(timeout: 10))
    host.tap()
    host.typeText("demo.atelier.invalid")
    let token = app.textFields["connect.token"]
    token.tap()
    token.typeText("wrong")
    app.buttons["connect.submit"].tap()

    XCTAssertTrue(app.staticTexts["Token Not Accepted"].waitForExistence(timeout: 10))
    sleep(1)
    save("connect-rejected-token")
    XCTAssertEqual(token.value as? String, "Hidden", "VoiceOver shouldn't read the token while it is redacted")

    token.tap()
    sleep(1)
    XCTAssertEqual(token.value as? String, "wrong", "The rejected token should stay in the field")
    for _ in 0..<"wrong".count { token.typeText(XCUIKeyboardKey.delete.rawValue) }
    token.typeText("ZGVtbw")
    app.buttons["connect.submit"].tap()
    XCTAssertTrue(app.staticTexts["Lira Portraits"].waitForExistence(timeout: 10))
    sleep(3)
    save("connect-paired")
    XCTAssertFalse(app.staticTexts["Save Password?"].exists, "Pairing shouldn't offer to save the token as a password")
  }
}
