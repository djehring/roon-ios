import XCTest

final class MusicDiscoveryUITests: XCTestCase {
  override func setUp() { super.setUp(); continueAfterFailure = false }

  @MainActor func testArtistListOpensTracksOnDemandAndReturnsToGrid() {
    let app = XCUIApplication()
    app.launchArguments = ["-roon-demo-store"]
    app.launchEnvironment["ROON_DISCOVERY_PREVIEW"] = "catalogue"
    app.launch()
    XCTAssertTrue(app.buttons["Go"].waitForExistence(timeout: 15))
    app.buttons["Go"].tap()
    let album = app.buttons["catalogue-release-Kind of Blue"]
    XCTAssertTrue(album.waitForExistence(timeout: 8))
    XCTAssertFalse(app.buttons["catalogue-release-Other"].exists)
    XCTAssertFalse(app.buttons["Queue Blue in Green"].exists)
    album.tap()
    XCTAssertTrue(app.buttons["Queue Blue in Green"].waitForExistence(timeout: 5))
    app.buttons["3. Blue in Green"].tap()
    assertTrackMenu(app)
    app.buttons["Add to Queue"].tap()
    XCTAssertTrue(app.buttons["Add to Queue"].waitForNonExistence(timeout: 5))
    XCTAssertTrue(app.buttons["3. Blue in Green"].wait(for: \.isEnabled, toEqual: true, timeout: 8))
    XCTAssertTrue(app.buttons["Queue Blue in Green"].exists)
    // On the unfolded Duo, Back sits outside the navigation bar.
    if app.buttons["BackButton"].exists {
      app.buttons["BackButton"].tap()
    } else {
      app.navigationBars.buttons.element(boundBy: 0).tap()
    }
    XCTAssertTrue(album.waitForExistence(timeout: 5))
    album.tap()
    let track = app.buttons["3. Blue in Green"]
    XCTAssertTrue(track.waitForExistence(timeout: 5))
    track.tap()
    app.buttons["Play From Here"].tap()
    XCTAssertTrue(app.descendants(matching: .any)["now-playing-screen"].firstMatch.waitForExistence(timeout: 8))
    XCTAssertTrue(app.staticTexts["Blue in Green"].firstMatch.exists)
  }

  @MainActor private func assertTrackMenu(_ app: XCUIApplication) {
    XCTAssertTrue(app.buttons["Play From Here"].waitForExistence(timeout: 4))
    XCTAssertTrue(app.buttons["Play This Track"].exists)
    XCTAssertTrue(app.buttons["Play Next"].exists)
    XCTAssertTrue(app.buttons["Add to Queue"].exists)
    XCTAssertFalse(app.descendants(matching: .any)["browse-playback-feedback"].firstMatch.exists)
  }

  @MainActor func testAlbumResultsAndCompleteWorkDetails() throws {
    let app = XCUIApplication()
    app.launchArguments = ["-roon-demo-store"]
    app.launchEnvironment["ROON_DISCOVERY_PREVIEW"] = "albums"
    app.launch()
    XCTAssertTrue(app.buttons["Play album"].waitForExistence(timeout: 15))
    XCTAssertTrue(app.buttons["Play Enigma Variations only"].exists)
    XCTAssertTrue(app.staticTexts["19 tracks"].exists)
    XCTAssertFalse(app.staticTexts["Release date unverified"].exists)
    XCTAssertTrue(app.segmentedControls["discovery-mode"].buttons["Auto"].isSelected)
    XCTAssertFalse(app.buttons["Play selected tracks"].exists)
    let screenshot = XCTAttachment(screenshot: app.screenshot())
    screenshot.name = "Verified album search on iPhone"
    screenshot.lifetime = .keepAlways
    add(screenshot)
    app.buttons["Details"].tap()
    XCTAssertTrue(app.staticTexts["Tracks in album order"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["1. Companion work 1"].exists)
    app.buttons["5. Enigma: Theme"].tap()
    assertTrackMenu(app)
    app.buttons["Play Next"].tap()
    XCTAssertTrue(app.buttons["Play Next"].waitForNonExistence(timeout: 5))
    XCTAssertTrue(app.buttons["5. Enigma: Theme"].wait(for: \.isEnabled, toEqual: true, timeout: 8))
    app.buttons["Done"].tap()
    app.segmentedControls["discovery-mode"].buttons["Tracks"].tap()
    XCTAssertFalse(app.buttons["Play album"].exists)
    XCTAssertTrue(app.staticTexts["Ask for some music"].exists)
  }

  @MainActor func testSearchingShowsQueryAndCanBeCancelled() throws {
    let app = XCUIApplication()
    app.launchArguments = ["-roon-demo-store"]
    app.launchEnvironment["ROON_DISCOVERY_PREVIEW"] = "searching"
    app.launch()
    let searching = app.staticTexts["discovery-loading"]
    XCTAssertTrue(searching.waitForExistence(timeout: 15))
    XCTAssertEqual(searching.label, "Searching for “UK top ten from this week in 1985”")
    let screenshot = XCTAttachment(screenshot: app.screenshot())
    screenshot.name = "AI search in progress"
    screenshot.lifetime = .keepAlways
    add(screenshot)
    app.buttons["discovery-cancel"].tap()
    XCTAssertTrue(app.staticTexts["Ask for some music"].waitForExistence(timeout: 5))
    XCTAssertFalse(searching.exists)
    XCTAssertEqual(app.textFields["discovery-query"].value as? String, "UK top ten from this week in 1985")
    XCTAssertTrue(app.buttons["Go"].isEnabled)
  }
}
