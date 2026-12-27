import XCTest

/// Drives the real app with made-up demo data (`-VicheDemo YES`): no
/// network, no account. On the Mac these run only on CI's runner, so no
/// window ever opens on a dev machine.
final class VicheUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-VicheDemo", "YES"] + extra
        app.launch()
        return app
    }

    func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func openFamily(_ app: XCUIApplication) {
        let row = app.descendants(matching: .any)["room.#family"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(app.textFields["composer.field"].waitForExistence(timeout: 5) || app.textViews["composer.field"].waitForExistence(timeout: 1))
    }

    /// Tap on iPhone; on the Mac click the element's centre (AppKit can report
    /// a field inside a safe-area inset as not hittable).
    func press(_ el: XCUIElement, in app: XCUIApplication) {
        #if os(macOS)
        app.activate()
        el.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        #else
        el.tap()
        #endif
    }

    func composer(_ app: XCUIApplication) -> XCUIElement {
        app.textFields["composer.field"].exists ? app.textFields["composer.field"] : app.textViews["composer.field"]
    }

    func testRoomListShowsConversationsAndBadges() {
        let app = launch()
        XCTAssertTrue(app.descendants(matching: .any)["room.#family"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["room.gideon"].exists, "the DM")
        XCTAssertTrue(app.descendants(matching: .any)["1 mention"].firstMatch.exists, "the mention badge")
        shot(app, "room-list")
    }

    func testSendWithMentionAutocomplete() {
        let app = launch()
        openFamily(app)
        let field = composer(app)
        press(field, in: app)
        field.typeText("thanks @co")
        let suggestion = app.buttons["mention.gideon/codex"]
        XCTAssertTrue(suggestion.waitForExistence(timeout: 5), "anyone's agent can be tagged")
        press(suggestion, in: app)
        field.typeText("nice work")
        press(app.buttons["composer.send"], in: app)
        XCTAssertTrue(app.staticTexts["thanks @gideon/codex nice work"].waitForExistence(timeout: 5))
        shot(app, "room-after-send")
    }

    #if os(iOS)
    func testThreadAndAlsoSendToChannel() {
        let app = launch()
        openFamily(app)
        let open = app.buttons["thread.open"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        open.tap()
        XCTAssertTrue(app.navigationBars["Thread"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.switches["thread.alsoToChannel"].exists)
        shot(app, "thread")
    }

    func testCardsRender() {
        let app = launch()
        let row = app.descendants(matching: .any)["room.#builds"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(app.buttons["card.button.ship"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Night build"].exists)
        shot(app, "cards")
    }

    func testRoomSettingsOwnerSwitch() {
        let app = launch()
        openFamily(app)
        app.buttons["room.info"].tap()
        XCTAssertTrue(app.switches["room.agentsMayAnswer"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["room.notify"].firstMatch.exists, "notification level picker")
        let perms = app.descendants(matching: .any)["perms.gideon"].firstMatch
        for _ in 0..<4 where !perms.exists { app.swipeUp() }
        XCTAssertTrue(perms.waitForExistence(timeout: 5), "agent permissions")
        shot(app, "room-settings")
    }

    func testAgentTrafficForTheOwner() {
        let app = launch()
        let b = app.buttons["open.traffic"]
        XCTAssertTrue(b.waitForExistence(timeout: 10))
        b.tap()
        XCTAssertTrue(app.staticTexts["scrub-main was waiting, but nothing woke it for this message (40s)."].waitForExistence(timeout: 5))
        shot(app, "agent-traffic")
    }

    #endif

    func testSettingUpState() {
        let app = launch(["-VicheDemoMode", "settingUp"])
        XCTAssertTrue(app.staticTexts["setup.title"].waitForExistence(timeout: 10))
        shot(app, "setting-up")
    }
}
