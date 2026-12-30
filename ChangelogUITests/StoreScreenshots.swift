import XCTest

/// The App Store's screenshots, of a fictional account on the Release Notes
/// dev server, never a real one. `scripts/store-screenshots.sh` makes the
/// account and runs this; without its token the test skips, so the test
/// cycle passes it by.
final class StoreScreenshots: XCTestCase {
  override func setUp() { continueAfterFailure = false }

  @MainActor func testStoreScreenshots() throws {
    let environment = ProcessInfo.processInfo.environment
    guard let token = environment["CHANGELOG_STORE_TOKEN"], !token.isEmpty else {
      throw XCTSkip("No store account: run scripts/store-screenshots.sh.")
    }
    let server = environment["CHANGELOG_DEV_URL"] ?? "http://localhost:8790"
    guard let host = URL(string: server)?.host(), ["localhost", "127.0.0.1"].contains(host) else {
      throw XCTSkip("CHANGELOG_DEV_URL must be this Mac's dev server.")
    }
    let app = XCUIApplication()
    app.launchEnvironment["CHANGELOG_DEV_TOKEN"] = token
    app.launchEnvironment["CHANGELOG_DEV_URL"] = server
    app.launch()
    wait(for: app.buttons["Commit"], "signed in to the dev server", 30)

    // Log, with a line being written. It is never sent.
    let field = app.textViews["Note"].exists ? app.textViews["Note"] : app.textFields["Note"]
    field.tap()
    field.typeText("First day back on the bike. #outside")
    // The keyboard down, so Commit shows.
    for _ in 0..<3 where app.keyboards.count > 0 { app.collectionViews.firstMatch.swipeDown() }
    keep(app, "1-log")

    app.tabBars.buttons["Notes"].tap()
    let porch = words("Coffee on the porch", in: app)
    wait(for: porch, "today's notes read", 30)
    keep(app, "2-notes")

    // Earlier days are rows; the one with a file has the photo.
    let list = app.collectionViews.firstMatch
    let day = list.buttons.matching(NSPredicate(format: "label CONTAINS '1 file'")).firstMatch
    for _ in 0..<6 where !(day.exists && day.isHittable) { list.swipeUp(velocity: .slow) }
    wait(for: day, "the day with the photo", 15)
    day.tap()
    let lake = app.collectionViews.firstMatch.buttons.matching(NSPredicate(format: "label CONTAINS 'Up at the lake'")).firstMatch
    wait(for: lake, "the day opens with its note", 15)
    lake.tap()
    let photo = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Photo' AND value == 'Showing'")).firstMatch
    wait(for: photo, "the photo shows", 15)
    keep(app, "3-note")

    app.tabBars.buttons["Upcoming"].tap()
    wait(for: words("A week away", in: app), "the trip", 15)
    keep(app, "4-upcoming")

    app.tabBars.buttons["Activity"].tap()
    wait(for: app.buttons["Map"], "Activity", 15)
    app.buttons["Map"].tap()
    let ring = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'The library'")).firstMatch
    wait(for: ring, "the check-ins are on the map", 20)
    // Apple's map tiles come over the network, after the pins.
    sleep(6)
    keep(app, "5-map")
  }

  @MainActor private func words(_ text: String, in app: XCUIApplication) -> XCUIElement {
    app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
  }

  @MainActor private func wait(for element: XCUIElement, _ what: String, _ seconds: TimeInterval) {
    XCTAssertTrue(element.waitForExistence(timeout: seconds), "Expected: \(what)")
  }

  @MainActor private func keep(_ app: XCUIApplication, _ name: String) {
    // What moves (the keyboard, a push) comes to rest first.
    sleep(2)
    let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    shot.name = name
    shot.lifetime = .keepAlways
    add(shot)
  }
}
