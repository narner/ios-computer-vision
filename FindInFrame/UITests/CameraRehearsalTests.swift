import XCTest

/// Run on a physical iPhone: this exercises the real camera without asserting scene content.
@MainActor
final class CameraRehearsalTests: XCTestCase {
  func testCaptureAndResumeRepeatedly() {
    let app = XCUIApplication()
    app.launch()
    let permission = app.alerts.buttons["Allow"]
    if permission.waitForExistence(timeout: 2) { permission.tap() }
    let tapMode = app.buttons["Tap"]
    let drawMode = app.buttons["Draw outline"]
    for _ in 0..<3 {
      waitUntilEnabled(drawMode)
      drawMode.tap()
      XCTAssertTrue(app.staticTexts["Draw around an object"].waitForExistence(timeout: 20))
      waitUntilEnabled(tapMode)
      tapMode.tap()
      app.buttons["Live camera"].tap()
      XCUIDevice.shared.press(.home)
      app.activate()
      waitUntilEnabled(drawMode)
      XCTAssertTrue(app.staticTexts["Tap an object to cut it out"].waitForExistence(timeout: 10))
    }
    let attachment = XCTAttachment(screenshot: app.screenshot())
    attachment.name = "Camera after three capture and resume cycles"
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  private func waitUntilEnabled(_ element: XCUIElement) {
    let predicate = NSPredicate { _, _ in element.exists && element.isEnabled }
    let expectation = XCTNSPredicateExpectation(predicate: predicate, object: nil)
    XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 30), .completed)
  }
}
