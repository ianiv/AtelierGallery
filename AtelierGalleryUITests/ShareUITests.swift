import XCTest

/// Shares originals from the demo server. Save Image needs photo library add access: grant it first with
/// `xcrun simctl privacy <device> grant photos-add ca.blogaholics.AtelierGallery`, or the test allows it when asked.
final class ShareUITests: XCTestCase {
  private static let project = "UG9ydHJhaXRz"
  private static var filename: NSPredicate {
    NSPredicate(format: "label BEGINSWITH 'Portraits ' AND label ENDSWITH '.png'")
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

  @MainActor private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
    app.descendants(matching: .any)[identifier]
  }

  @MainActor private func allowPhotosIfAsked() {
    let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Allow"]
    if allow.waitForExistence(timeout: 2) { allow.tap() }
  }

  @MainActor private func waitForLabel(_ element: XCUIElement, beginningWith prefix: String, timeout: TimeInterval) {
    expectation(for: NSPredicate(format: "label BEGINSWITH %@", prefix), evaluatedWith: element)
    waitForExpectations(timeout: timeout)
  }

  @MainActor private func shareButton(_ app: XCUIApplication) -> XCUIElement {
    let share = app.buttons["viewer.share"]
    XCTAssertTrue(share.waitForExistence(timeout: 10))
    XCTAssertTrue(share.isEnabled)
    sleep(1)
    return share
  }

  @MainActor private func closeShareSheet(_ app: XCUIApplication) {
    let sheet = app.otherElements["ActivityListView"]
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
    XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
  }

  @MainActor func testShareShowsProgressThenOpensTheSheet() throws {
    let app = launch(["-AGRoute", "viewer:\(Self.project)/12996", "-AGDemoOriginalTime", "6"])
    shareButton(app).tap()

    let status = element(app, "share.status")
    XCTAssertTrue(element(app, "share.progress").waitForExistence(timeout: 3))
    waitForLabel(status, beginningWith: "Mac is preparing the original", timeout: 3)
    XCTAssertTrue(app.buttons["share.cancel"].exists)
    XCTAssertFalse(element(app, "viewer.originalStatus").exists, "The capsule should hide while the modal is up")
    save("share-modal-preparing")
    waitForLabel(status, beginningWith: "Downloading ", timeout: 10)
    sleep(1)
    save("share-modal-downloading")

    let saveImage = app.cells["Save Image"]
    XCTAssertTrue(saveImage.waitForExistence(timeout: 20))
    XCTAssertFalse(element(app, "share.progress").exists, "The modal should be gone before the sheet opens")
    XCTAssertTrue(app.descendants(matching: .any).matching(Self.filename).firstMatch.exists, "The sheet should name the file")
    sleep(1)
    save("share-sheet-after-modal")

    saveImage.tap()
    allowPhotosIfAsked()
    XCTAssertTrue(app.otherElements["ActivityListView"].waitForNonExistence(timeout: 30))
    XCTAssertFalse(element(app, "viewer.originalError").exists)
    XCTAssertTrue(app.buttons["viewer.share"].isEnabled)
  }

  @MainActor func testCancelStopsTheShare() throws {
    let app = launch(["-AGRoute", "viewer:\(Self.project)/12996", "-AGDemoOriginalTime", "6"])
    shareButton(app).tap()
    let progress = element(app, "share.progress")
    XCTAssertTrue(progress.waitForExistence(timeout: 3))
    sleep(1)
    app.buttons["share.cancel"].tap()
    XCTAssertTrue(progress.waitForNonExistence(timeout: 5))

    XCTAssertFalse(app.otherElements["ActivityListView"].waitForExistence(timeout: 8), "Cancel shouldn't open the sheet")
    XCTAssertFalse(element(app, "viewer.originalStatus").exists)
    XCTAssertFalse(element(app, "viewer.originalError").exists)
    XCTAssertTrue(app.buttons["viewer.share"].isEnabled)
  }

  @MainActor func testBusyOriginalCountsDownThenShares() throws {
    let app = launch(["-AGRoute", "viewer:\(Self.project)/12996", "-AGDemoScenario", "busy-original"])
    shareButton(app).tap()
    XCTAssertTrue(element(app, "share.progress").waitForExistence(timeout: 3))
    XCTAssertTrue(app.cells["Save Image"].waitForExistence(timeout: 20))
    XCTAssertFalse(element(app, "share.progress").exists)
  }

  @MainActor func testBusyFailureOffersTryAgain() throws {
    let app = launch(["-AGRoute", "viewer:\(Self.project)/12996", "-AGDemoScenario", "busy"])
    shareButton(app).tap()
    waitForLabel(element(app, "share.status"), beginningWith: "Trying again in", timeout: 5)
    XCTAssertEqual(element(app, "share.title").label, "Mac Is Busy")
    save("share-modal-busy")
    let retry = app.buttons["share.retry"]
    XCTAssertTrue(retry.waitForExistence(timeout: 20))
    XCTAssertEqual(element(app, "share.title").label, "Mac Is Busy")
    XCTAssertFalse(element(app, "viewer.originalError").exists, "The banner should hide while the modal is up")
    sleep(1)
    save("share-modal-failed")

    retry.tap()
    waitForLabel(element(app, "share.status"), beginningWith: "Trying again in", timeout: 6)
    XCTAssertFalse(retry.exists)
    app.buttons["share.cancel"].tap()
    XCTAssertTrue(element(app, "share.progress").waitForNonExistence(timeout: 5))
    XCTAssertFalse(element(app, "viewer.originalError").waitForExistence(timeout: 2))
  }

  @MainActor func testSharingACachedOriginalSkipsTheModal() throws {
    let app = launch(["-AGRoute", "viewer:\(Self.project)/12996"])
    let share = shareButton(app)
    share.tap()
    XCTAssertTrue(app.cells["Save Image"].waitForExistence(timeout: 15))
    closeShareSheet(app)

    XCTAssertTrue(share.waitForEnabled(timeout: 5))
    share.tap()
    let progress = element(app, "share.progress")
    let start = Date.now
    XCTAssertTrue(app.cells["Save Image"].waitForExistence(timeout: 5))
    XCTAssertLessThan(Date.now.timeIntervalSince(start), 2)
    XCTAssertFalse(progress.exists)
  }

  @MainActor func testLongPressOffersTheOtherChoiceOnce() throws {
    let app = launch(["-AGRoute", "viewer:\(Self.project)/12996"])
    shareButton(app).press(forDuration: 1.2)
    let alternate = app.buttons["Share with Metadata"]
    XCTAssertTrue(alternate.waitForExistence(timeout: 5))
    sleep(1)
    save("share-context-menu")
    alternate.tap()
    XCTAssertTrue(app.cells["Save Image"].waitForExistence(timeout: 15))
    XCTAssertTrue(app.descendants(matching: .any).matching(Self.filename).firstMatch.exists)
  }

  @MainActor func testSettingChoosesWhetherToRemoveMetadata() throws {
    let app = launch([])
    let server = app.buttons["projects.server"]
    XCTAssertTrue(server.waitForExistence(timeout: 10))
    server.tap()
    let toggle = app.switches["settings.removeMetadata"]
    XCTAssertTrue(toggle.waitForExistence(timeout: 5))
    XCTAssertEqual(toggle.value as? String, "1", "Removing metadata should be on by default")
    let keep = app.staticTexts[
      "To keep metadata for one image or video, touch and hold Share and choose the “with Metadata” option."
    ]
    let remove = app.staticTexts[
      "To remove metadata for one image or video, touch and hold Share and choose the “without Metadata” option."
    ]
    XCTAssertTrue(keep.waitForExistence(timeout: 5))
    app.swipeUp()
    sleep(1)
    save("share-setting")

    toggle.switches.firstMatch.tap()
    XCTAssertTrue(remove.waitForExistence(timeout: 5))
    XCTAssertFalse(keep.exists)
    sleep(1)
    save("share-setting-off")
    toggle.switches.firstMatch.tap()
    XCTAssertTrue(keep.waitForExistence(timeout: 5))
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

  /// An older Mac that doesn't serve videos.
  @MainActor func testVideoSharesItsPosterFrame() throws {
    let app = launch(["-AGRoute", "viewer:\(Self.project)/12984", "-AGDemoScenario", "no-video"])
    let share = shareButton(app)
    XCTAssertEqual(share.label, "Share Poster Frame")
    share.tap()
    XCTAssertTrue(app.cells["Save Image"].waitForExistence(timeout: 15))
    let title = NSPredicate(format: "label BEGINSWITH 'Poster Frame · Portraits '")
    XCTAssertTrue(app.descendants(matching: .any).matching(title).firstMatch.exists)
    sleep(1)
    save("share-video-poster")
  }

  /// Leaving the app mid-download and coming back still ends in the share sheet.
  @MainActor func testShareResumesAfterTheAppReturns() throws {
    let app = launch(["-AGRoute", "viewer:\(Self.project)/12996", "-AGDemoOriginalTime", "4"])
    shareButton(app).tap()
    XCTAssertTrue(element(app, "share.progress").waitForExistence(timeout: 3))
    XCUIDevice.shared.press(.home)
    sleep(6)
    app.activate()
    XCTAssertTrue(app.cells["Save Image"].waitForExistence(timeout: 20))
    XCTAssertFalse(element(app, "share.progress").exists)
  }
}

extension XCUIElement {
  fileprivate func waitForEnabled(timeout: TimeInterval) -> Bool {
    let deadline = Date.now + timeout
    while Date.now < deadline {
      if exists, isEnabled { return true }
      Thread.sleep(forTimeInterval: 0.1)
    }
    return exists && isEnabled
  }
}
