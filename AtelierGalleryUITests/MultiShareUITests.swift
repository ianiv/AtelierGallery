import XCTest

/// Selects several items in the Portraits grid and shares them. Demo image `i` has id 13000 - i, is rated `i % 6`, and
/// every 17th (index 16, 33, ...) is a video. Saving needs photo library add access: grant it first with
/// `xcrun simctl privacy <device> grant photos-add ca.blogaholics.AtelierGallery`, or the test allows it when asked.
final class MultiShareUITests: XCTestCase {
  private static let portraits = "UG9ydHJhaXRz"

  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor private func launch(_ arguments: [String] = []) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments =
      ["-AGDemo", "YES", "-AGReset", "YES", "-AGColumns", "3", "-AGRoute", "project:\(Self.portraits)"] + arguments
    app.launch()
    XCTAssertTrue(cell(app, 0).waitForExistence(timeout: 15))
    return app
  }

  @MainActor private func save(_ name: String) {
    guard let directory = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] else { return }
    let url = URL(fileURLWithPath: directory).appendingPathComponent("\(name).png")
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
  }

  @MainActor private func cell(_ app: XCUIApplication, _ index: Int) -> XCUIElement {
    app.buttons["grid.cell.\(13000 - index)"]
  }

  @MainActor private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
    app.descendants(matching: .any).matching(identifier: identifier).firstMatch
  }

  /// The share sheet's header, which isn't a static text of the app's own.
  @MainActor private func sheetHeader(_ app: XCUIApplication, _ title: String) -> XCUIElement {
    app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", title)).firstMatch
  }

  @MainActor private func startSelecting(_ app: XCUIApplication) {
    let select = app.buttons["grid.select"]
    XCTAssertTrue(select.waitForExistence(timeout: 10))
    select.tap()
    XCTAssertTrue(app.buttons["grid.selectDone"].waitForExistence(timeout: 5))
  }

  @MainActor private func select(_ indices: [Int], in app: XCUIApplication) {
    for index in indices {
      let target = cell(app, index)
      XCTAssertTrue(target.waitForExistence(timeout: 5))
      target.tap()
    }
  }

  @MainActor private func selectedCount(_ app: XCUIApplication) -> Int {
    app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'grid.cell.' AND selected == true")).count
  }

  @MainActor private func waitForTitle(_ title: String, in app: XCUIApplication) {
    XCTAssertTrue(app.navigationBars.staticTexts[title].waitForExistence(timeout: 5), "No \(title) title")
  }

  @MainActor private func waitForLabel(_ element: XCUIElement, beginningWith prefix: String, timeout: TimeInterval) {
    expectation(for: NSPredicate(format: "label BEGINSWITH %@", prefix), evaluatedWith: element)
    waitForExpectations(timeout: timeout)
  }

  @MainActor private func shareSheet(_ app: XCUIApplication) -> XCUIElement {
    app.otherElements["ActivityListView"]
  }

  @MainActor private func allowPhotosIfAsked() {
    let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Allow"].firstMatch
    if allow.waitForExistence(timeout: 2) { allow.tap() }
  }

  @MainActor func testSharesThreeSelectedImagesInOneSheet() throws {
    let app = launch(["-AGDemoOriginalTime", "4"])
    XCTAssertTrue(app.navigationBars.buttons["BackButton"].exists)
    startSelecting(app)
    waitForTitle("Select Items", in: app)
    XCTAssertFalse(app.navigationBars.buttons["BackButton"].exists, "Back is hidden while selecting")
    XCTAssertFalse(app.buttons["grid.share"].isEnabled)
    select([0, 1, 2], in: app)
    waitForTitle("3 Images Selected", in: app)
    XCTAssertTrue(app.staticTexts["Up to 5"].exists)
    XCTAssertEqual(selectedCount(app), 3)
    XCTAssertTrue(app.buttons["grid.deselectAll"].exists)
    XCTAssertFalse(element(app, "viewer.share").exists, "A tap while selecting doesn't open the viewer")
    sleep(1)
    save("multishare-selected-3")

    app.buttons["grid.share"].tap()
    XCTAssertTrue(element(app, "share.progress").waitForExistence(timeout: 3))
    save("multishare-progress-start")
    XCTAssertEqual(element(app, "share.title").label, "Getting 3 Images")
    XCTAssertTrue(element(app, "share.detail").label.hasPrefix("Mac is preparing 2 originals"))
    waitForLabel(element(app, "share.status"), beginningWith: "2 of 3 · ", timeout: 15)
    save("multishare-progress")

    let sheet = shareSheet(app)
    XCTAssertTrue(sheet.waitForExistence(timeout: 20))
    XCTAssertFalse(element(app, "share.progress").exists, "The modal should be gone before the sheet opens")
    XCTAssertTrue(sheetHeader(app, "3 Images").exists, "The sheet should be headed by what it shares")
    let saveItems = app.cells.matching(NSPredicate(format: "label BEGINSWITH 'Save 3'")).firstMatch
    XCTAssertTrue(saveItems.waitForExistence(timeout: 5), "The sheet should offer to save all three")
    sleep(1)
    save("multishare-sheet")

    saveItems.tap()
    allowPhotosIfAsked()
    XCTAssertTrue(sheet.waitForNonExistence(timeout: 30))
    XCTAssertTrue(app.buttons["grid.select"].waitForExistence(timeout: 5), "A completed share leaves selection mode")
    XCTAssertEqual(selectedCount(app), 0)
  }

  @MainActor func testASixthItemIsRefusedWithAHint() throws {
    let app = launch()
    startSelecting(app)
    select([0, 1, 2, 3, 4], in: app)
    waitForTitle("5 Images Selected", in: app)
    cell(app, 5).tap()
    XCTAssertTrue(element(app, "grid.selectLimit").waitForExistence(timeout: 2))
    XCTAssertFalse(cell(app, 5).isSelected)
    XCTAssertEqual(selectedCount(app), 5)
    save("multishare-limit")
    XCTAssertTrue(element(app, "grid.selectLimit").waitForNonExistence(timeout: 5), "The hint goes after a moment")

    cell(app, 0).tap()
    cell(app, 5).tap()
    XCTAssertTrue(cell(app, 5).isSelected)
    app.buttons["grid.deselectAll"].tap()
    waitForTitle("Select Items", in: app)
    XCTAssertEqual(selectedCount(app), 0)
  }

  @MainActor func testDraggingAcrossCellsSelectsThemAndStopsAtTheLimit() throws {
    let app = launch()
    startSelecting(app)
    cell(app, 0).press(forDuration: 0.05, thenDragTo: cell(app, 2), withVelocity: .slow, thenHoldForDuration: 0.2)
    waitForTitle("3 Images Selected", in: app)
    XCTAssertTrue(cell(app, 1).isSelected)

    cell(app, 3).press(forDuration: 0.05, thenDragTo: cell(app, 8), withVelocity: .slow, thenHoldForDuration: 0.2)
    waitForTitle("5 Images Selected", in: app)
    XCTAssertTrue(cell(app, 4).isSelected)
    XCTAssertFalse(cell(app, 5).isSelected)

    cell(app, 2).press(forDuration: 0.05, thenDragTo: cell(app, 0), withVelocity: .slow, thenHoldForDuration: 0.2)
    waitForTitle("2 Images Selected", in: app)
  }

  @MainActor func testDoneLeavesSelectionAndAVerticalDragStillScrolls() throws {
    let app = launch()
    startSelecting(app)
    select([0], in: app)
    XCTAssertEqual(app.keyboards.count, 0, "Selecting shows no keyboard")
    app.swipeUp()
    XCTAssertFalse(cell(app, 0).isHittable, "A vertical drag scrolls")
    waitForTitle("1 Image Selected", in: app)
    app.buttons["grid.selectDone"].tap()
    XCTAssertTrue(app.buttons["grid.select"].waitForExistence(timeout: 5))
    XCTAssertEqual(app.keyboards.count, 0)
    XCTAssertTrue(app.navigationBars.buttons["BackButton"].exists)
    XCTAssertEqual(selectedCount(app), 0)
    app.swipeDown()
    cell(app, 0).tap()
    XCTAssertTrue(element(app, "viewer.share").waitForExistence(timeout: 10), "A tap opens the viewer again")
  }

  @MainActor func testAVideoWaitsForItsEncodeThenShares() throws {
    let app = launch(["-AGDemoScenario", "video-slow"])
    startSelecting(app)
    let start = cell(app, 3).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -300)))
    select([15, 16], in: app)
    waitForTitle("2 Items Selected", in: app)
    app.buttons["grid.share"].tap()
    XCTAssertTrue(element(app, "share.progress").waitForExistence(timeout: 3))
    XCTAssertEqual(element(app, "share.title").label, "Getting 2 Items")
    waitForLabel(element(app, "share.detail"), beginningWith: "Mac is encoding a video", timeout: 10)
    save("multishare-video-encoding")
    XCTAssertTrue(shareSheet(app).waitForExistence(timeout: 60))
    XCTAssertTrue(sheetHeader(app, "1 Image and 1 Video").exists)
    sleep(1)
    save("multishare-sheet-mixed")
  }

  @MainActor func testAFailedItemSharesNothingUntilTryAgain() throws {
    let app = launch(["-AGDemoScenario", "batch-partial", "-AGDemoOriginalTime", "1"])
    startSelecting(app)
    select([0, 1, 2, 3], in: app)
    app.buttons["grid.share"].tap()
    let retry = app.buttons["share.retry"]
    XCTAssertTrue(retry.waitForExistence(timeout: 20))
    XCTAssertEqual(element(app, "share.title").label, "Couldn't Get 1 of 4")
    XCTAssertTrue(app.buttons["share.cancel"].exists)
    XCTAssertTrue(element(app, "share.status").label.hasPrefix("Atelier couldn't render this image."))
    XCTAssertFalse(shareSheet(app).exists, "Nothing is shared while an item is missing")
    XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Share '")).firstMatch.exists)
    sleep(1)
    save("multishare-failed")

    retry.tap()
    XCTAssertTrue(shareSheet(app).waitForExistence(timeout: 20))
    sleep(1)
    save("multishare-retry-sheet")
    XCTAssertTrue(sheetHeader(app, "4 Images").exists)
  }

  @MainActor func testCancelMidBatchOpensNoSheetAndKeepsTheSelection() throws {
    let app = launch(["-AGDemoOriginalTime", "6"])
    startSelecting(app)
    select([0, 1, 2], in: app)
    app.buttons["grid.share"].tap()
    let progress = element(app, "share.progress")
    XCTAssertTrue(progress.waitForExistence(timeout: 3))
    sleep(1)
    app.buttons["share.cancel"].tap()
    XCTAssertTrue(progress.waitForNonExistence(timeout: 5))
    XCTAssertFalse(shareSheet(app).waitForExistence(timeout: 8), "Cancel shouldn't open the sheet")
    waitForTitle("3 Images Selected", in: app)
    XCTAssertTrue(app.buttons["grid.share"].isEnabled)
  }

  @MainActor func testClosingTheSheetKeepsTheSelection() throws {
    let app = launch(["-AGDemoOriginalTime", "1"])
    startSelecting(app)
    select([0, 1], in: app)
    app.buttons["grid.share"].press(forDuration: 1.2)
    let alternate = app.buttons["Share 2 Images with Metadata"]
    XCTAssertTrue(alternate.waitForExistence(timeout: 5))
    sleep(1)
    save("multishare-share-menu")
    alternate.tap()
    let sheet = shareSheet(app)
    XCTAssertTrue(sheet.waitForExistence(timeout: 20))
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
    XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
    waitForTitle("2 Images Selected", in: app)
  }

  @MainActor func testAFilterDeselectsItemsItHides() throws {
    let app = launch()
    startSelecting(app)
    select([4, 5], in: app)
    waitForTitle("2 Images Selected", in: app)
    let filter = app.buttons["grid.filter"]
    filter.tap()
    let fiveStars = app.buttons["5 stars"]
    XCTAssertTrue(fiveStars.waitForExistence(timeout: 5))
    XCTAssertEqual(app.keyboards.count, 0)
    fiveStars.tap()
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.75)).tap()
    XCTAssertTrue(fiveStars.waitForNonExistence(timeout: 5), "The menu didn't close")
    waitForTitle("1 Image Selected", in: app)
    XCTAssertTrue(app.staticTexts["Up to 5 · ★5"].waitForExistence(timeout: 5))
    XCTAssertTrue(cell(app, 5).isSelected)
    XCTAssertEqual(selectedCount(app), 1, "A tap outside a menu only closes it")
  }

  /// Run on an iPad: the sheet is a popover, and closing it keeps the selection. XCUITest's Escape key never reaches
  /// the app, so Escape leaving selection mode is checked by hand.
  @MainActor func testIPadSharesFromAPopover() throws {
    guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("iPad only") }
    let app = launch(["-AGDemoOriginalTime", "1"])
    startSelecting(app)
    select([0, 1, 2], in: app)
    app.buttons["grid.share"].tap()
    XCTAssertTrue(shareSheet(app).waitForExistence(timeout: 20))
    sleep(1)
    save("multishare-ipad-popover")
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.2)).tap()
    XCTAssertTrue(shareSheet(app).waitForNonExistence(timeout: 10))
    waitForTitle("3 Images Selected", in: app)
    app.buttons["grid.selectDone"].tap()
    XCTAssertTrue(app.buttons["grid.select"].waitForExistence(timeout: 5))
  }
}
