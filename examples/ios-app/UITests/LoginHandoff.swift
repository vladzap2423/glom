import XCTest

final class LoginHandoff: XCTestCase {
    private let app = XCUIApplication()

    private func begin(_ service: String, finish: Bool = false) {
        continueAfterFailure = false
        app.launchArguments = ["--login-fixtures", "-AppleLanguages", "(ru)"]
        if finish { app.launchArguments.append("--finish-pairing") }
        app.launch()
        let add = app.buttons["profiles.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
        app.buttons["profiles.add." + service].firstMatch.tap()
        // Never submit a number unless the isolated simulator fixture is active.
        XCTAssertTrue(app.staticTexts["auth.fixture"].waitForExistence(timeout: 5))
        let number = app.textFields["auth.phone"]
        XCTAssertTrue(number.waitForExistence(timeout: 5))
        number.tap()
        number.typeText("+12025550123")
        app.buttons["auth.phone.submit"].tap()
    }

    func testWhatsAppCopyAndResume() {
        begin("WhatsApp")
        let label = app.staticTexts["auth.whatsapp.pairingCode"]
        XCTAssertTrue(label.waitForExistence(timeout: 5))
        XCTAssertEqual(label.label, "DEMO-7X9A")
        let copy = app.buttons["auth.whatsapp.copy"]
        copy.tap()
        XCTAssertEqual(copy.label, "Код скопирован")
        XCUIDevice.shared.press(.home)
        sleep(4) // includes a simulated failed read-only poll
        app.activate()
        XCTAssertTrue(label.waitForExistence(timeout: 5))
        XCTAssertEqual(label.label, "DEMO-7X9A")
        XCTAssertTrue(copy.isEnabled)
        app.buttons["auth.cancel"].tap()
        XCTAssertTrue(app.textFields["auth.phone"].waitForExistence(timeout: 5))
        app.buttons["auth.close"].tap()
    }

    func testMaxInputAndNewAttempt() {
        begin("MAX")
        let field = app.secureTextFields["auth.max.code"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("123456")
        let submit = app.buttons["auth.max.code.submit"]
        XCTAssertTrue(submit.isEnabled)
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue(submit.isEnabled)
        let retry = app.buttons["auth.max.resend"]
        if !retry.isHittable { app.scrollViews.firstMatch.swipeUp() }
        retry.tap()
        let button = app.buttons["auth.max.retry.confirm"].firstMatch
        if button.waitForExistence(timeout: 2) { button.tap() }
        else { app.buttons["Запросить код заново"].firstMatch.tap() }
        XCTAssertTrue(app.staticTexts["auth.error"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["auth.error"].label.contains("MAX_LIMIT"))
        app.buttons["auth.close"].tap()
    }

    func testWhatsAppCompletesWhileAway() {
        begin("WhatsApp", finish: true)
        XCTAssertTrue(app.buttons["auth.whatsapp.copy"].waitForExistence(timeout: 5))
        XCUIDevice.shared.press(.home)
        sleep(4)
        app.activate()
        XCTAssertTrue(app.buttons["auth.done"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["auth.whatsapp.copy"].exists)
        app.buttons["auth.done"].tap()
    }

    func testMaxColdStartDoesNotReplay() {
        begin("MAX")
        XCTAssertTrue(app.secureTextFields["auth.max.code"].waitForExistence(timeout: 5))
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["auth.interrupted"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.textFields["auth.phone"].exists)
        XCTAssertFalse(app.secureTextFields["auth.max.code"].exists)
        app.buttons["auth.close"].tap()
    }
}
