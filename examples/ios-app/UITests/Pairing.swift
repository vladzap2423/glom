import XCTest

final class Pairing: XCTestCase {
    func testCodes() {
        let app = XCUIApplication()
        app.launch()
        for service in ["MAX","WhatsApp"] {
            let add = app.buttons["profiles.add"]
            XCTAssertTrue(add.waitForExistence(timeout: 10))
            add.tap()
            app.buttons["profiles.add."+service].firstMatch.tap()
            let phone = app.textFields["auth.phone"]
            XCTAssertTrue(phone.waitForExistence(timeout: 10))
            phone.tap()
            phone.typeText("123")
            XCTAssertTrue(app.staticTexts["auth.phone.invalid"].waitForExistence(timeout: 3))
            XCTAssertFalse(app.buttons["auth.phone.submit"].isEnabled)
            app.buttons["auth.qr.start"].tap()
            XCTAssertTrue(app.images["auth.qr.code"].waitForExistence(timeout: 35))
            XCUIDevice.shared.press(.home)
            sleep(4)
            app.activate()
            if !app.images["auth.qr.code"].waitForExistence(timeout: 8) {
                if app.staticTexts["auth.error"].exists {
                    XCTFail(app.staticTexts["auth.error"].label)
                } else { XCTFail("No pending QR after foreground") }
                return
            }
            app.buttons["auth.cancel"].tap()
            XCTAssertTrue(phone.waitForExistence(timeout: 10))
            app.buttons["auth.close"].tap()
        }
        app.terminate()
        app.launch()
        for service in ["MAX","WhatsApp"] {
            XCTAssertTrue(app.buttons["profiles.open."+service].firstMatch.waitForExistence(timeout: 10))
        }
    }
}
