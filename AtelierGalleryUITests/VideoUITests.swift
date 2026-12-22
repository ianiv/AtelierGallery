import XCTest

/// Plays and shares videos from the demo server, whose video 12984 is prepared for a few seconds before it downloads.
/// Screenshots go to `SCREENSHOT_DIR` when it is set.
final class VideoUITests: XCTestCase {
  private static let project = "UG9ydHJhaXRz"
  private static let video = "12984"
  private static var route: String { "viewer:\(project)/\(video)" }

  @MainActor private func launch(_ arguments: [String], reset: Bool = true) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = ["-AGDemo", "YES", "-AGReset", reset ? "YES" : "NO"] + arguments
    app.launch()
    return app
  }

  @MainActor private func save(_ name: String) {
    guard let directory = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] else { return }
    let url = URL(fileURLWithPath: directory).appendingPathComponent("\(name).png")
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
  }

  @MainActor private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
    app.descendants(matching: .any)[identifier].firstMatch
  }

  @MainActor private func wait(_ element: XCUIElement, _ format: String, _ value: String, timeout: TimeInterval) {
    expectation(for: NSPredicate(format: format, value), evaluatedWith: element)
    waitForExpectations(timeout: timeout)
  }

  @MainActor private func playButton(_ app: XCUIApplication) -> XCUIElement {
    let play = app.buttons["video.play"]
    XCTAssertTrue(play.waitForExistence(timeout: 10))
    XCTAssertEqual(play.label, "Play video")
    return play
  }

  /// Plays the video and waits for it to be playing; returns the playback state element.
  @MainActor private func play(_ app: XCUIApplication) -> XCUIElement {
    playButton(app).tap()
    let state = element(app, "video.state")
    XCTAssertTrue(state.waitForExistence(timeout: 30))
    wait(state, "value BEGINSWITH %@", "Playing", timeout: 10)
    return state
  }

  @MainActor func testPlayPreparesDownloadsThenPlaysWithoutAutoplay() throws {
    let app = launch(["-AGRoute", Self.route, "-AGDemoScenario", "video-slow"])
    let play = playButton(app)
    sleep(2)
    XCTAssertFalse(element(app, "video.status").exists, "Nothing should load before Play")
    XCTAssertFalse(element(app, "video.state").exists, "The video must not play by itself")
    save("video-poster")

    play.tap()
    let status = element(app, "video.status")
    XCTAssertTrue(status.waitForExistence(timeout: 3))
    wait(status, "value BEGINSWITH %@", "Mac is preparing video", timeout: 3)
    XCTAssertTrue(app.buttons["video.cancel"].exists)
    sleep(1)
    save("video-preparing")
    wait(status, "value BEGINSWITH %@", "Downloading", timeout: 20)
    save("video-downloading")

    let state = element(app, "video.state")
    XCTAssertTrue(state.waitForExistence(timeout: 15))
    wait(state, "value BEGINSWITH %@", "Playing", timeout: 10)
    XCTAssertFalse(status.exists)
    sleep(1)
    save("video-playing")
  }

  @MainActor func testCancelWhilePreparingReturnsToThePoster() throws {
    let app = launch(["-AGRoute", Self.route, "-AGDemoScenario", "video-slow"])
    playButton(app).tap()
    XCTAssertTrue(app.buttons["video.cancel"].waitForExistence(timeout: 3))
    app.buttons["video.cancel"].tap()
    XCTAssertTrue(app.buttons["video.play"].waitForExistence(timeout: 3))
    XCTAssertFalse(element(app, "video.status").exists)
    XCTAssertFalse(element(app, "video.state").exists)
  }

  @MainActor func testSwipingAwayStopsThePlayer() throws {
    let app = launch(["-AGRoute", Self.route, "-AGDemoOriginalTime", "0"])
    _ = play(app)
    let pager = element(app, "viewer.pager")
    pager.swipeLeft()
    XCTAssertTrue(element(app, "viewer.page.12983").waitForExistence(timeout: 5))
    XCTAssertTrue(element(app, "video.state").waitForNonExistence(timeout: 5), "Leaving the page should release the player")
    pager.swipeRight()
    XCTAssertTrue(app.buttons["video.play"].waitForExistence(timeout: 5), "Coming back should show the poster, not play")
    XCTAssertFalse(element(app, "video.state").exists)
  }

  /// The simulator's own mute button does nothing, so `-AGDemoToggleMute` flips the player's mute the way it would.
  @MainActor func testMuteIsRememberedAcrossLaunches() throws {
    var app = launch(["-AGRoute", Self.route, "-AGDemoOriginalTime", "0", "-AGDemoToggleMute", "YES"])
    var state = play(app)
    sleep(1)
    let muted = (state.value as? String)?.hasSuffix(", muted") == true
    let expected = muted ? "muted" : "sound on"

    app.terminate()
    app = launch(["-AGRoute", Self.route], reset: false)
    state = play(app)
    wait(state, "value ENDSWITH %@", expected, timeout: 5)

    app.terminate()
    app = launch(["-AGRoute", Self.route, "-AGDemoToggleMute", "YES"], reset: false)
    state = play(app)
    wait(state, "value ENDSWITH %@", muted ? "sound on" : "muted", timeout: 5)
  }

  @MainActor func testShareVideoShowsProgressThenOpensTheSheet() throws {
    let app = launch(["-AGRoute", Self.route, "-AGDemoScenario", "video-slow"])
    let share = app.buttons["viewer.share"]
    XCTAssertTrue(share.waitForExistence(timeout: 10))
    XCTAssertEqual(share.label, "Share Video")
    sleep(1)
    share.tap()

    let status = element(app, "share.status")
    XCTAssertTrue(element(app, "share.progress").waitForExistence(timeout: 3))
    wait(status, "label BEGINSWITH %@", "Mac is preparing video", timeout: 3)
    XCTAssertEqual(element(app, "share.title").label, "Getting Video")
    sleep(1)
    save("video-share-preparing")
    wait(status, "label BEGINSWITH %@", "Downloading", timeout: 20)

    let saveVideo = app.cells["Save Video"]
    XCTAssertTrue(saveVideo.waitForExistence(timeout: 30))
    XCTAssertFalse(element(app, "share.progress").exists)
    let filename = NSPredicate(format: "label BEGINSWITH 'Portraits ' AND label ENDSWITH '.mp4'")
    XCTAssertTrue(app.descendants(matching: .any).matching(filename).firstMatch.exists, "The sheet should name the file")
    sleep(1)
    save("video-share-sheet")

    saveVideo.tap()
    let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Allow"].firstMatch
    if allow.waitForExistence(timeout: 2) { allow.tap() }
    XCTAssertTrue(app.otherElements["ActivityListView"].waitForNonExistence(timeout: 30))
    XCTAssertTrue(app.buttons["viewer.share"].isEnabled)
  }

  @MainActor func testLongPressOffersTheOtherChoiceForVideos() throws {
    let app = launch(["-AGRoute", Self.route])
    let share = app.buttons["viewer.share"]
    XCTAssertTrue(share.waitForExistence(timeout: 10))
    sleep(1)
    share.press(forDuration: 1.2)
    XCTAssertTrue(app.buttons["Share Video with Metadata"].waitForExistence(timeout: 5))
  }

  @MainActor func testOlderMacShowsNoPlayButton() throws {
    let app = launch(["-AGRoute", Self.route, "-AGDemoScenario", "no-video"])
    XCTAssertTrue(element(app, "viewer.page.\(Self.video)").waitForExistence(timeout: 10))
    let share = app.buttons["viewer.share"]
    XCTAssertTrue(share.waitForExistence(timeout: 5))
    sleep(2)
    XCTAssertFalse(app.buttons["video.play"].exists)
    XCTAssertEqual(share.label, "Share Poster Frame")
  }
}
