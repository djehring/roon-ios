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
    // These must be on screen without scrolling past the cover.
    XCTAssertTrue(app.buttons["Play"].firstMatch.isHittable)
    XCTAssertTrue(app.buttons["Queue"].firstMatch.isHittable)
    XCTAssertTrue(app.buttons["1. So What"].isHittable)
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

  @MainActor func testRecentSearchRestoresTheVerifiedWorkAndOriginalMode() {
    let app = XCUIApplication()
    app.launchArguments = ["-roon-demo-store"]
    app.launchEnvironment["ROON_DISCOVERY_PREVIEW"] = "recent"
    app.launchEnvironment["ROON_SEARCH_PREVIEW_ID"] = UUID().uuidString
    app.launch()
    let query = app.buttons["Find recordings of Elgar’s Enigma Variations"]
    XCTAssertTrue(query.waitForExistence(timeout: 12))
    app.terminate()
    app.launchEnvironment["ROON_DISCOVERY_PREVIEW"] = nil
    app.launchEnvironment["ROON_SEARCH_PREVIEW_SEGMENT"] = "ai"
    app.launchEnvironment["ROON_SEARCH_PREVIEW_EMPTY"] = "1"
    app.launch()
    XCTAssertTrue(query.waitForExistence(timeout: 12))
    query.tap()
    XCTAssertTrue(app.buttons["Play Enigma Variations only"].waitForExistence(timeout: 3))
    XCTAssertTrue(app.buttons["Play album"].isEnabled)
    XCTAssertTrue(app.buttons["Search again"].exists)
    XCTAssertTrue(app.segmentedControls["discovery-mode"].buttons["Albums"].isSelected)
    XCTAssertFalse(app.staticTexts["discovery-loading"].exists)
    app.buttons["Details"].tap()
    XCTAssertTrue(app.buttons["5. Enigma: Theme"].waitForExistence(timeout: 4))
    app.buttons["Done"].tap()
    app.buttons["Clear search"].tap()
    XCTAssertTrue(query.waitForExistence(timeout: 3))
    app.buttons["Clear"].tap()
    XCTAssertFalse(query.exists)
  }

  @MainActor func testCanRefreshReopenedCatalogueResults() {
    let app = XCUIApplication()
    app.launchArguments = ["-roon-demo-store"]
    app.launchEnvironment["ROON_DISCOVERY_PREVIEW"] = "catalogue"
    app.launch()
    XCTAssertTrue(app.buttons["Go"].waitForExistence(timeout: 12))
    app.buttons["Go"].tap()
    let release = app.buttons["catalogue-release-Kind of Blue"]
    XCTAssertTrue(release.waitForExistence(timeout: 5))
    app.buttons["Clear search"].tap()
    let recent = app.buttons["Miles Davis"]
    XCTAssertTrue(recent.waitForExistence(timeout: 3))
    recent.tap()
    let refresh = app.buttons["Search again"]
    XCTAssertTrue(refresh.waitForExistence(timeout: 3))
    XCTAssertTrue(release.exists)
    refresh.tap()
    XCTAssertTrue(refresh.waitForNonExistence(timeout: 3))
    XCTAssertTrue(release.waitForExistence(timeout: 5))
  }
}
