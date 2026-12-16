import XCTest

/// Shares originals from the demo server. Save Image needs photo library add access: grant it first with
/// `xcrun simctl privacy <device> grant photos-add ca.blogaholics.AtelierGallery`, or the test allows it when asked.
final class ShareUITests: XCTestCase {
  private static let project = "TGlyYSBQb3J0cmFpdHM"

  @MainActor private func launch(_ arguments: [String]) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = ["-AGDemo", "YES", "-AGReset", "YES"] + arguments
    app.launch()
    return app
  }

  @MainActor private func save(_ name: String) {
    guard let directory = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] else { return }
    let url = URL(fileURLWithPath: directory).appendingPathComponent("\(name).png")
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
  }

  @MainActor private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
    app.descendants(matching: .any)[identifier]
  }

  @MainActor private func allowPhotosIfAsked() {
    let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Allow"]
    if allow.waitForExistence(timeout: 2) { allow.tap() }
  }

  @MainActor func testShareSavesTheOriginal() throws {
    let app = launch(["-AGRoute", "viewer:\(Self.project)/12996", "-AGDemoOriginalTime", "6"])
    let share = app.buttons["viewer.share"]
    XCTAssertTrue(share.waitForExistence(timeout: 10))
    XCTAssertTrue(share.isEnabled)
    sleep(1)
    save("share-control")

    share.tap()
    let saveImage = app.cells["Save Image"]
    XCTAssertTrue(saveImage.waitForExistence(timeout: 15))
    let filename = NSPredicate(format: "label BEGINSWITH 'Lira Portraits ' AND label ENDSWITH '.png'")
    XCTAssertTrue(app.descendants(matching: .any).matching(filename).firstMatch.exists, "The sheet should name the file")
    save("share-sheet")

    saveImage.tap()
    let status = element(app, "viewer.originalStatus")
    if status.waitForExistence(timeout: 3) {
      sleep(2)
      save("share-download-progress")
    }
    allowPhotosIfAsked()
    XCTAssertTrue(app.otherElements["ActivityListView"].waitForNonExistence(timeout: 30))
    XCTAssertTrue(status.waitForNonExistence(timeout: 5))
    XCTAssertFalse(element(app, "viewer.originalError").exists)
  }

  @MainActor func testBusyOriginalRetriesThenLoads() throws {
    let app = launch(["-AGRoute", "viewer:\(Self.project)/12996", "-AGDemoScenario", "busy-original"])
    let page = element(app, "viewer.page.12996")
    XCTAssertTrue(page.waitForExistence(timeout: 10))
    sleep(1)
    page.doubleTap()
    let status = element(app, "viewer.originalStatus")
    let busy = NSPredicate(format: "label BEGINSWITH 'Mac is busy'")
    XCTAssertTrue(status.waitForExistence(timeout: 5))
    expectation(for: busy, evaluatedWith: status)
    waitForExpectations(timeout: 5)
    save("share-busy-retrying")
    XCTAssertTrue(status.waitForNonExistence(timeout: 20))
    XCTAssertFalse(element(app, "viewer.originalError").exists)
  }

  @MainActor func testBusyGivesUpAndOffersRetry() throws {
    let app = launch(["-AGRoute", "viewer:\(Self.project)/12996", "-AGDemoScenario", "busy"])
    let page = element(app, "viewer.page.12996")
    XCTAssertTrue(page.waitForExistence(timeout: 10))
    sleep(1)
    page.doubleTap()
    let error = element(app, "viewer.originalError")
    XCTAssertTrue(error.waitForExistence(timeout: 20))
    XCTAssertTrue(app.staticTexts["Mac Is Busy"].exists)
    sleep(1)
    save("share-busy-error")

    app.buttons["banner.retry"].tap()
    XCTAssertTrue(element(app, "viewer.originalStatus").waitForExistence(timeout: 3))
    XCTAssertFalse(error.exists)
  }

  @MainActor func testTryAgainUpgradesTheZoomedImage() throws {
    let app = launch(["-AGRoute", "viewer:\(Self.project)/12996", "-AGDemoScenario", "flaky-original"])
    let page = element(app, "viewer.page.12996")
    XCTAssertTrue(page.waitForExistence(timeout: 10))
    sleep(1)
    page.doubleTap()
    let error = element(app, "viewer.originalError")
    XCTAssertTrue(error.waitForExistence(timeout: 20))

    app.buttons["banner.retry"].tap()
    let original = app.descendants(matching: .any).matching(NSPredicate(format: "value == 'Full resolution'"))
    XCTAssertTrue(original.firstMatch.waitForExistence(timeout: 15), "The zoomed page should switch to the original")
    save("share-retry-upgraded")
  }

  @MainActor func testVideoSharesItsPosterFrame() throws {
    let app = launch(["-AGRoute", "viewer:\(Self.project)/12984"])
    let share = app.buttons["viewer.share"]
    XCTAssertTrue(share.waitForExistence(timeout: 10))
    XCTAssertEqual(share.label, "Share Poster Frame")
    sleep(1)
    share.tap()
    XCTAssertTrue(app.cells["Save Image"].waitForExistence(timeout: 15))
    let title = NSPredicate(format: "label BEGINSWITH 'Poster Frame · Lira Portraits '")
    XCTAssertTrue(app.descendants(matching: .any).matching(title).firstMatch.exists)
    sleep(1)
    save("share-video-poster")
  }
}
