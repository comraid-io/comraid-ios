import XCTest

/// `simctl` cannot grant notification permission, so this taps through the system prompt once.
/// The scenarios themselves are in `run`.
final class AllowNotificationsTests: XCTestCase {
  @MainActor
  func testAllowNotifications() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launch()
    app.tabBars.buttons["Account"].tap()
    app.buttons["Request permission"].tap()
    let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
    if allow.waitForExistence(timeout: 60) { allow.tap() }
    let allowed = app.staticTexts.matching(identifier: "Notifications allowed value").matching(
      NSPredicate(format: "label == 'yes'")
    ).firstMatch
    XCTAssertTrue(allowed.waitForExistence(timeout: 60), "notification permission was not granted")
  }
}
