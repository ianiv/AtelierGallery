import XCTest

/// Sets star ratings against the demo server. Demo image 12994 starts unrated; 12996 has four stars.
final class RatingUITests: XCTestCase {
  private static let project = "TGlyYSBQb3J0cmFpdHM"
  private static let unrated = "12994"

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

  /// Taps star `star` (1...5) of the viewer's rating control.
  @MainActor private func tapStar(_ star: Int, in control: XCUIElement) {
    let padding = 6.0
    let width = 36.0
    let x = (padding + width * (Double(star) - 0.5)) / (padding * 2 + width * 5)
    control.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5)).tap()
  }

  @MainActor private func waitForValue(_ element: XCUIElement, _ value: String, timeout: TimeInterval = 5) {
    expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: element)
    waitForExpectations(timeout: timeout)
  }

  @MainActor private func waitForLabel(_ element: XCUIElement, containing text: String, timeout: TimeInterval = 5) {
    expectation(for: NSPredicate(format: "label CONTAINS %@", text), evaluatedWith: element)
    waitForExpectations(timeout: timeout)
  }

  @MainActor private func openViewer(_ app: XCUIApplication, image: String) -> XCUIElement {
    let cell = app.buttons["grid.cell.\(image)"]
    XCTAssertTrue(cell.waitForExistence(timeout: 10))
    cell.tap()
    let rating = element(app, "viewer.rating")
    XCTAssertTrue(rating.waitForExistence(timeout: 5))
    sleep(1)
    return rating
  }

  /// Share and Info keep the viewer's 20 pt side margins, even on a 375 pt screen.
  @MainActor private func assertControlsKeepTheirMargins(_ app: XCUIApplication) {
    let width = app.frame.width
    XCTAssertGreaterThanOrEqual(app.buttons["viewer.share"].frame.minX, 20)
    XCTAssertLessThanOrEqual(app.buttons["viewer.info"].frame.maxX, width - 20)
  }

  @MainActor func testViewerStarsSetTheRatingShownInTheGrid() throws {
    let app = launch(["-AGRoute", "project:\(Self.project)", "-AGColumns", "3"])
    let rating = openViewer(app, image: Self.unrated)
    XCTAssertEqual(rating.value as? String, "Not rated")
    assertControlsKeepTheirMargins(app)

    tapStar(4, in: rating)
    waitForValue(rating, "4 stars")
    sleep(1)
    save("viewer-stars-\(Int(app.frame.width))pt")

    tapStar(4, in: rating)
    waitForValue(rating, "Not rated")
    tapStar(2, in: rating)
    waitForValue(rating, "2 stars")
    sleep(1)
    XCTAssertFalse(element(app, "rating.error").exists)

    app.navigationBars.buttons.firstMatch.tap()
    let cell = app.buttons["grid.cell.\(Self.unrated)"]
    XCTAssertTrue(cell.waitForExistence(timeout: 5))
    waitForLabel(cell, containing: "rated 2 stars")
    sleep(1)
    save("grid-badges")
  }

  @MainActor func testAVideosLabelSitsAboveTheStars() throws {
    let app = launch(["-AGRoute", "viewer:\(Self.project)/12984"])
    let rating = element(app, "viewer.rating").firstMatch
    let video = element(app, "viewer.videoInfo").firstMatch
    XCTAssertTrue(rating.waitForExistence(timeout: 10))
    XCTAssertTrue(video.waitForExistence(timeout: 5))
    sleep(1)
    XCTAssertLessThanOrEqual(video.frame.maxY, rating.frame.minY)
    XCTAssertGreaterThanOrEqual(rating.frame.minX, app.buttons["viewer.share"].frame.maxX)
    XCTAssertLessThanOrEqual(rating.frame.maxX, app.buttons["viewer.info"].frame.minX)
    assertControlsKeepTheirMargins(app)
    save("viewer-video-stars-\(Int(app.frame.width))pt")
  }

  /// Demo video 12984 has four stars.
  @MainActor func testSixColumnsKeepTheBadgesApart() throws {
    let app = launch(["-AGRoute", "project:\(Self.project)", "-AGColumns", "6", "-AGGridBadgeElements", "YES"])
    let cell = app.buttons["grid.cell.12984"]
    let rating = element(app, "grid.ratingBadge.12984").firstMatch
    let video = element(app, "grid.videoBadge.12984").firstMatch
    XCTAssertTrue(cell.waitForExistence(timeout: 10))
    XCTAssertTrue(rating.waitForExistence(timeout: 5))
    XCTAssertTrue(video.waitForExistence(timeout: 5))
    XCTAssertFalse(rating.frame.isEmpty)
    XCTAssertFalse(video.frame.isEmpty)
    XCTAssertFalse(rating.frame.intersects(video.frame), "\(rating.frame) overlaps \(video.frame)")
    XCTAssertTrue(cell.frame.contains(rating.frame))
    XCTAssertTrue(cell.frame.contains(video.frame))
    save("grid-badges-6-columns-\(Int(app.frame.width))pt")
  }

  @MainActor func testGridContextMenuSetsTheRating() throws {
    let app = launch(["-AGRoute", "project:\(Self.project)", "-AGColumns", "3"])
    let cell = app.buttons["grid.cell.\(Self.unrated)"]
    XCTAssertTrue(cell.waitForExistence(timeout: 10))
    sleep(1)
    cell.press(forDuration: 1.2)
    let three = app.buttons.matching(NSPredicate(format: "label == '3 stars' OR label == '★★★'")).firstMatch
    XCTAssertTrue(three.waitForExistence(timeout: 5))
    sleep(1)
    save("grid-context-menu")
    three.tap()
    waitForLabel(cell, containing: "rated 3 stars")
    sleep(1)

    cell.tap()
    let rating = element(app, "viewer.rating")
    XCTAssertTrue(rating.waitForExistence(timeout: 5))
    waitForValue(rating, "3 stars")
  }

  @MainActor func testNumberKeysRateUnlessTheInspectorIsOpen() throws {
    let app = launch(["-AGRoute", "project:\(Self.project)", "-AGColumns", "3"])
    let rating = openViewer(app, image: Self.unrated)
    app.typeKey("3", modifierFlags: [])
    waitForValue(rating, "3 stars")
    app.typeKey("0", modifierFlags: [])
    waitForValue(rating, "Not rated")

    app.buttons["viewer.info"].tap()
    XCTAssertTrue(element(app, "viewer.metadata").waitForExistence(timeout: 5))
    app.typeKey("5", modifierFlags: [])
    sleep(1)
    XCTAssertEqual(rating.exists ? rating.value as? String : "Not rated", "Not rated")
  }

  @MainActor func testAnOlderMacHidesTheStars() throws {
    let app = launch(["-AGRoute", "project:\(Self.project)", "-AGColumns", "3", "-AGDemoScenario", "no-rating"])
    let cell = app.buttons["grid.cell.12996"]
    XCTAssertTrue(cell.waitForExistence(timeout: 10))
    cell.tap()
    XCTAssertTrue(app.buttons["viewer.share"].waitForExistence(timeout: 5))
    sleep(2)
    XCTAssertFalse(element(app, "viewer.rating").exists)
    save("viewer-no-rating")

    app.navigationBars.buttons.firstMatch.tap()
    XCTAssertTrue(cell.waitForExistence(timeout: 5))
    sleep(1)
    cell.press(forDuration: 1.2)
    sleep(1)
    XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label == '3 stars' OR label == '★★★'")).firstMatch.exists)
  }

  @MainActor func testARefusedRatingRollsBackWithABanner() throws {
    let app = launch(["-AGRoute", "project:\(Self.project)", "-AGColumns", "3", "-AGDemoScenario", "rating-fails"])
    let rating = openViewer(app, image: Self.unrated)
    tapStar(4, in: rating)
    let banner = element(app, "rating.error")
    XCTAssertTrue(banner.waitForExistence(timeout: 5))
    waitForValue(rating, "Not rated")
    sleep(1)
    save("rating-failure-banner")

    app.buttons["banner.retry"].tap()
    sleep(2)
    XCTAssertTrue(banner.exists)
    XCTAssertEqual(rating.value as? String, "Not rated")
  }
}
