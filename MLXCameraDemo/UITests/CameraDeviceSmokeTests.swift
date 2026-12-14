import XCTest

/// Run the CameraDeviceSmoke scheme on a physical iPhone, pointed at a well-lit scene.
/// The first run downloads the actual model. No canned answers or photo inputs are used.
@MainActor
final class CameraDeviceSmokeTests: XCTestCase {
  func testLiveCameraProducesAnAnswer() throws {
    #if targetEnvironment(simulator)
    throw XCTSkip("Real camera / MLX smoke test requires a physical iPhone.")
    #else
    let app = XCUIApplication()
    app.launch()
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    if springboard.alerts.firstMatch.waitForExistence(timeout: 5) {
      let allow = springboard.alerts.buttons.matching(NSPredicate(format: "label == 'Allow' OR label == 'OK'")).firstMatch
      if allow.exists { allow.tap() }
    }
    XCTAssertTrue(app.descendants(matching: .any)["liveCameraBadge"].waitForExistence(timeout: 30), "Camera did not start")
    XCTAssertTrue(app.staticTexts["modelReady"].waitForExistence(timeout: 600), "Model did not load")
    let ask = app.buttons["Live answers"]
    if !ask.isHittable { app.swipeUp() }
    ask.tap()
    XCTAssertTrue(app.staticTexts["answerText"].waitForExistence(timeout: 120), "No real VLM answer")
    app.buttons["Stop"].tap()
    let attachment = XCTAttachment(screenshot: app.screenshot())
    attachment.name = "Live camera answer"
    attachment.lifetime = .keepAlways
    add(attachment)
    // Relaunch exercises the saved-model path without a fresh network download.
    app.terminate()
    app.launch()
    XCTAssertTrue(app.staticTexts["modelReady"].waitForExistence(timeout: 60), "Cached model did not reload")
    #endif
  }
}
