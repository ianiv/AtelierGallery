import XCTest

/// Filters the demo server's projects. Demo image `i` is rated `i % 6` and every 17th is a video, so Lira Portraits
/// (3,000 images) has 500 five-star images and 176 videos, and Moodboard (36) has two videos and no five-star video.
/// Menu rows carry no identifiers once they become system menu items, so they are found by label.
final class GridFilterUITests: XCTestCase {
  private static let lira = "TGlyYSBQb3J0cmFpdHM"
  private static let moodboard = "TW9vZGJvYXJk"

  @MainActor private func launch(_ arguments: [String]) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = ["-AGDemo", "YES", "-AGReset", "YES", "-AGColumns", "3"] + arguments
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

  /// Taps a menu row, opening the menu first if it isn't open.
  @MainActor private func choose(_ label: String, in app: XCUIApplication) {
    let row = app.buttons[label]
    if !row.exists {
      let filter = app.buttons["grid.filter"]
      XCTAssertTrue(filter.waitForExistence(timeout: 10))
      filter.tap()
      XCTAssertTrue(row.waitForExistence(timeout: 5))
    }
    row.tap()
  }

  @MainActor private func closeMenu(_ app: XCUIApplication) {
    guard app.buttons["Images and Videos"].exists else { return }
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.95)).tap()
    XCTAssertTrue(app.buttons["grid.filter"].waitForExistence(timeout: 5))
  }

  /// Waits for the subtitle's "N of total", shown once the whole project has loaded.
  @MainActor private func waitForCount(_ text: String, in app: XCUIApplication) {
    XCTAssertTrue(app.staticTexts[text].waitForExistence(timeout: 30), "No \(text) subtitle")
  }

  @MainActor private func visibleLabels(_ app: XCUIApplication) -> [String] {
    let labels = cells(app).allElementsBoundByIndex.filter { $0.frame.intersects(app.frame) }.map(\.label)
    XCTAssertFalse(labels.isEmpty, "No cells on screen")
    return labels
  }

  @MainActor func testFiveStarsShowsOnlyFiveStarImages() throws {
    let app = launch(["-AGRoute", "project:\(Self.lira)"])
    choose("5 stars", in: app)
    closeMenu(app)
    waitForCount("500 of 3,000", in: app)
    sleep(1)
    save("filters-grid-5-stars")
    for label in visibleLabels(app) {
      XCTAssertTrue(label.hasSuffix("rated 5 stars"), label)
    }
  }

  @MainActor func testSeveralRatingsShowOnlyThoseRatings() throws {
    let app = launch(["-AGRoute", "project:\(Self.lira)"])
    choose("4 stars", in: app)
    choose("5 stars", in: app)
    sleep(1)
    XCTAssertTrue(app.buttons["Images and Videos"].exists, "The menu closed after a second choice")
    save("filters-menu")
    closeMenu(app)
    waitForCount("1,000 of 3,000", in: app)
    let labels = visibleLabels(app)
    for label in labels {
      XCTAssertTrue(label.hasSuffix("rated 4 stars") || label.hasSuffix("rated 5 stars"), label)
    }
    XCTAssertTrue(labels.contains { $0.hasSuffix("rated 4 stars") })
    XCTAssertTrue(labels.contains { $0.hasSuffix("rated 5 stars") })
  }

  @MainActor func testVideosShowsOnlyVideos() throws {
    let app = launch(["-AGRoute", "project:\(Self.lira)"])
    choose("Videos", in: app)
    closeMenu(app)
    waitForCount("176 of 3,000", in: app)
    for label in visibleLabels(app) {
      XCTAssertTrue(label.hasPrefix("Video,"), label)
    }
  }

  @MainActor func testNothingMatchingShowsAnEmptyStateThatClearsTheFilter() throws {
    let app = launch(["-AGRoute", "project:\(Self.moodboard)"])
    XCTAssertTrue(cells(app).firstMatch.waitForExistence(timeout: 10))
    choose("5 stars", in: app)
    choose("Videos", in: app)
    closeMenu(app)
    XCTAssertTrue(app.staticTexts["No Matching Images"].waitForExistence(timeout: 10))
    sleep(1)
    save("filters-empty")

    app.buttons["grid.filter.clear"].tap()
    XCTAssertTrue(cells(app).firstMatch.waitForExistence(timeout: 5))
    XCTAssertTrue(app.staticTexts["36 images"].waitForExistence(timeout: 5))
  }

  @MainActor func testTheViewerSwipesOnlyThroughFilteredImages() throws {
    let app = launch(["-AGRoute", "project:\(Self.lira)"])
    choose("5 stars", in: app)
    closeMenu(app)
    waitForCount("500 of 3,000", in: app)
    cells(app).firstMatch.tap()
    let rating = app.descendants(matching: .any)["viewer.rating"].firstMatch
    XCTAssertTrue(app.staticTexts["1 of 500"].waitForExistence(timeout: 5))
    XCTAssertTrue(rating.waitForExistence(timeout: 5))
    XCTAssertEqual(rating.value as? String, "5 stars")

    let pager = app.descendants(matching: .any)["viewer.pager"].firstMatch
    for position in 2...3 {
      pager.swipeLeft()
      XCTAssertTrue(app.staticTexts["\(position) of 500"].waitForExistence(timeout: 5))
      sleep(1)
      XCTAssertEqual(rating.value as? String, "5 stars")
    }
  }

  @MainActor func testTheFilterCarriesIntoAnotherProject() throws {
    let app = launch(["-AGRoute", "project:\(Self.lira)"])
    choose("Videos", in: app)
    closeMenu(app)
    waitForCount("176 of 3,000", in: app)

    app.navigationBars.buttons.firstMatch.tap()
    let moodboard = app.descendants(matching: .any)["projects.row.\(Self.moodboard)"].firstMatch
    XCTAssertTrue(moodboard.waitForExistence(timeout: 5))
    moodboard.tap()
    waitForCount("2 of 36", in: app)
    let labels = visibleLabels(app)
    XCTAssertEqual(labels.count, 2)
    for label in labels {
      XCTAssertTrue(label.hasPrefix("Video,"), label)
    }
  }
}
