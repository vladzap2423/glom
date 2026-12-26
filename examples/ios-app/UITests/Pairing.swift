import XCTest

final class Pairing: XCTestCase {
    func testOfflineProfiles() {
        let app = XCUIApplication()
        app.launch()

        func addProfile(_ service: String) {
            let add = app.buttons["profiles.add"]
            XCTAssertTrue(add.waitForExistence(timeout: 10))
            add.tap()

            let identified = app.buttons["profiles.add.\(service)"].firstMatch
            if identified.waitForExistence(timeout: 3) {
                identified.tap()
            } else {
                app.buttons[service].firstMatch.tap()
            }
        }

        addProfile("MAX")
        let phone = app.textFields["auth.phone"]
        XCTAssertTrue(phone.waitForExistence(timeout: 10))
        phone.tap()
        phone.typeText("123")
        XCTAssertTrue(app.staticTexts["auth.phone.invalid"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["auth.phone.submit"].isEnabled)
        app.buttons["auth.close"].tap()

        addProfile("WhatsApp")
        XCTAssertTrue(phone.waitForExistence(timeout: 10))
        phone.tap()
        phone.typeText("123")
        XCTAssertTrue(app.staticTexts["auth.phone.invalid"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["auth.phone.submit"].isEnabled)
        app.buttons["auth.close"].tap()

        addProfile("MAX")
        XCTAssertTrue(phone.waitForExistence(timeout: 10))
        phone.tap()
        phone.typeText("123")
        XCTAssertTrue(app.staticTexts["auth.phone.invalid"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["auth.phone.submit"].isEnabled)
        app.buttons["auth.close"].tap()

        app.terminate()
        app.launch()
        let maxProfiles = app.buttons.matching(identifier: "profiles.open.MAX")
        XCTAssertTrue(maxProfiles.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(maxProfiles.count, 2)
        XCTAssertTrue(app.buttons["profiles.open.WhatsApp"].firstMatch.waitForExistence(timeout: 10))
    }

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

final class InboxFlows: XCTestCase {
    func testBeaconPreviewAndConversation() {
        let app = XCUIApplication()
        app.launchArguments = ["--preview", "-AppleLanguages", "(ru)"]
        app.launch()
        let beacon = app.tabBars.buttons["Маяк"]
        XCTAssertTrue(beacon.waitForExistence(timeout: 10))
        beacon.tap()
        let first = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Алиса Белова")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        first.tap()
        XCTAssertTrue(app.staticTexts["Билеты у меня"].waitForExistence(timeout: 5))
        let open = app.buttons["Открыть чат"]
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        open.tap()
        XCTAssertTrue(app.navigationBars["Алиса Белова"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["0:12"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["[Голосовое сообщение]"].exists)
    }
}
