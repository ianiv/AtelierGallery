import XCTest

/// Drives the demo server's 3,000-image project. Screenshots go to `SCREENSHOT_DIR` when it is set
/// (pass `TEST_RUNNER_SCREENSHOT_DIR` to xcodebuild).
final class GridViewerUITests: XCTestCase {
  private static let project = "TGlyYSBQb3J0cmFpdHM"

  /// Demo tensor ids fall from 13000 as the index rises from 0.
  @MainActor private func index(of identifier: String) -> Int? {
    Int(identifier.dropFirst("grid.cell.".count)).map { 13_000 - $0 }
  }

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

  @MainActor private func cells(_ app: XCUIApplication) -> XCUIElementQuery {
    app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'grid.cell.'"))
  }

  @MainActor func testGridPagesPastImage1000() throws {
    let app = launch(["-AGRoute", "project:\(Self.project)", "-AGColumns", "3", "-AGDemoLatency", "0.2"])
    let grid = app.descendants(matching: .any)["grid.scroll"]
    XCTAssertTrue(grid.waitForExistence(timeout: 10))
    save("grid-large-project")

    let start = Date()
    var deepest = 0
    var swipes = 0
    while deepest <= 1050, swipes < 200 {
      grid.swipeUp(velocity: .fast)
      swipes += 1
      if let identifier = cells(app).allElementsBoundByIndex.last?.identifier, let index = index(of: identifier) {
        deepest = max(deepest, index)
      }
      XCTAssertFalse(app.descendants(matching: .any)["banner.status"].exists, "Paging reported an error")
    }
    let elapsed = Date().timeIntervalSince(start)
    print("PERF reached index \(deepest) after \(swipes) swipes in \(String(format: "%.1f", elapsed)) s")
    XCTAssertGreaterThan(deepest, 1000)
    save("grid-past-1000")
  }

  @MainActor func testScrollHitches() throws {
    let app = launch(["-AGRoute", "project:\(Self.project)", "-AGColumns", "3", "-AGDemoLatency", "0.2"])
    let grid = app.descendants(matching: .any)["grid.scroll"]
    XCTAssertTrue(grid.waitForExistence(timeout: 10))
    let options = XCTMeasureOptions()
    options.iterationCount = 5
    measure(metrics: [XCTOSSignpostMetric.scrollingAndDecelerationMetric], options: options) {
      grid.swipeUp(velocity: .fast)
    }
  }

  @MainActor func testColumnsAndPinch() throws {
    var app = launch(["-AGRoute", "project:\(Self.project)", "-AGColumns", "2"])
    XCTAssertTrue(cells(app).firstMatch.waitForExistence(timeout: 10))
    sleep(1)
    save("grid-2-columns")
    let twoColumnWidth = cells(app).firstMatch.frame.width

    app = launch(["-AGRoute", "project:\(Self.project)", "-AGColumns", "5"])
    XCTAssertTrue(cells(app).firstMatch.waitForExistence(timeout: 10))
    sleep(1)
    save("grid-5-columns")
    let fiveColumnWidth = cells(app).firstMatch.frame.width
    XCTAssertLessThan(fiveColumnWidth, twoColumnWidth / 2)

    app.descendants(matching: .any)["grid.scroll"].pinch(withScale: 2.2, velocity: 1)
    save("grid-during-pinch-reload")
    sleep(1)
    save("grid-after-pinch")
    let pinchedWidth = cells(app).firstMatch.frame.width
    print("PERF pinch out: cell width \(fiveColumnWidth) -> \(pinchedWidth)")
    XCTAssertGreaterThan(pinchedWidth, fiveColumnWidth)
  }

  @MainActor func testViewer() throws {
    let app = launch(["-AGRoute", "project:\(Self.project)", "-AGColumns", "3"])
    let cell = app.buttons["grid.cell.12996"]
    XCTAssertTrue(cell.waitForExistence(timeout: 10))
    cell.tap()
    let page = app.descendants(matching: .any)["viewer.page.12996"]
    XCTAssertTrue(page.waitForExistence(timeout: 5))
    sleep(2)
    save("viewer-chrome")
    XCTAssertTrue(app.buttons["viewer.info"].exists)
    XCTAssertTrue(app.buttons["viewer.share"].isEnabled)

    page.tap()
    sleep(2)
    XCTAssertFalse(app.buttons["viewer.info"].exists)
    save("viewer-chrome-hidden")

    page.doubleTap()
    sleep(2)
    save("viewer-zoomed")
    app.swipeLeft()
    sleep(1)
    XCTAssertTrue(app.descendants(matching: .any)["viewer.page.12996"].exists, "Zoomed viewer should not page")

    page.doubleTap()
    sleep(1)
    page.tap()
    XCTAssertTrue(app.buttons["viewer.info"].waitForExistence(timeout: 3))
    app.buttons["viewer.info"].tap()
    sleep(2)
    save("viewer-inspector")
    XCTAssertTrue(app.descendants(matching: .any)["viewer.metadata"].exists)
    app.descendants(matching: .any)["viewer.metadata"].swipeDown(velocity: .fast)
    sleep(1)
    XCTAssertFalse(app.descendants(matching: .any)["viewer.metadata"].exists)
    XCTAssertTrue(app.descendants(matching: .any)["viewer.page.12996"].exists, "Closing the inspector left the viewer")

    for _ in 0..<30 {
      app.swipeLeft()
    }
    sleep(1)
    save("viewer-after-paging")
    XCTAssertTrue(app.navigationBars.staticTexts["35 of 3,000"].exists)
    app.navigationBars.buttons.firstMatch.tap()
    sleep(2)
    save("grid-after-viewer")
    XCTAssertTrue(app.buttons["grid.cell.12966"].isHittable)
  }

  @MainActor func testOriginalUpgradeShowsProgress() throws {
    let app = launch(["-AGRoute", "viewer:\(Self.project)/12996", "-AGDemoOriginalSeconds", "8"])
    let page = app.descendants(matching: .any)["viewer.page.12996"]
    XCTAssertTrue(page.waitForExistence(timeout: 10))
    sleep(1)
    page.doubleTap()
    let ring = app.descendants(matching: .any)["viewer.upgradeProgress"]
    XCTAssertTrue(ring.waitForExistence(timeout: 3))
    save("viewer-upgrade-progress-start")
    sleep(2)
    save("viewer-upgrade-progress")

    page.doubleTap()
    sleep(1)
    app.swipeLeft()
    XCTAssertTrue(app.descendants(matching: .any)["viewer.page.12995"].waitForExistence(timeout: 3))
    XCTAssertTrue(ring.waitForNonExistence(timeout: 3), "Paging away should cancel the upgrade")
  }

  @MainActor func testViewerOfflineOffersRetry() throws {
    let app = launch([
      "-AGRoute", "viewer:\(Self.project)/12996", "-AGDemoScenario", "pages-offline", "-AGDemoLatency", "1",
    ])
    let retry = app.buttons["viewer.retry"]
    XCTAssertTrue(retry.waitForExistence(timeout: 10))
    sleep(1)
    save("viewer-missing-retry")
    retry.tap()
    XCTAssertTrue(retry.waitForNonExistence(timeout: 5), "Try Again should start loading again")
    XCTAssertTrue(retry.waitForExistence(timeout: 10), "The failure should offer Try Again again")
  }

  @MainActor func testVideoItem() throws {
    let app = launch(["-AGRoute", "viewer:\(Self.project)/12984"])
    XCTAssertTrue(app.descendants(matching: .any)["viewer.page.12984"].waitForExistence(timeout: 10))
    sleep(2)
    XCTAssertTrue(app.descendants(matching: .any)["viewer.videoInfo"].exists)
    save("viewer-video")
  }

  @MainActor func testDeepLinkFarIntoTheProject() throws {
    let app = launch(["-AGRoute", "viewer:\(Self.project)/10500"])
    XCTAssertTrue(app.descendants(matching: .any)["viewer.page.10500"].waitForExistence(timeout: 15))
    XCTAssertTrue(app.navigationBars.staticTexts["2,501 of 3,000"].waitForExistence(timeout: 5))
  }

  @MainActor func testGridVideoBadgeAndIPad() throws {
    let app = launch(["-AGRoute", "project:\(Self.project)", "-AGColumns", "3"])
    XCTAssertTrue(cells(app).firstMatch.waitForExistence(timeout: 10))
    app.descendants(matching: .any)["grid.scroll"].swipeUp(velocity: .slow)
    sleep(2)
    let isPad = UIDevice.current.userInterfaceIdiom == .pad
    save(isPad ? "ipad-grid" : "grid-video-badge")
    guard isPad else { return }
    cells(app).element(boundBy: 20).tap()
    XCTAssertTrue(app.buttons["viewer.info"].waitForExistence(timeout: 5))
    app.buttons["viewer.info"].tap()
    sleep(2)
    save("ipad-inspector")
  }
}
