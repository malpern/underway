import XCTest

final class PauseTests: XCTestCase {
    @MainActor
    func testLocalRecoveryWithNoMac() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["UNDERWAY_PAUSE_PREVIEW"] = "1"
        app.launch()
        defer { app.terminate() }
        let group = app.buttons["paused-group"]
        XCTAssertTrue(group.waitForExistence(timeout: 12))
        group.tap()
        let action = app.buttons["Handoff"].firstMatch
        XCTAssertTrue(action.waitForExistence(timeout: 3))
        action.tap()
        app.buttons["Prepare checkpoint on Mac"].tap()
        XCTAssertTrue(app.staticTexts["Check that your Mac is online and both apps are up to date."].waitForExistence(timeout: 3))
        app.buttons["Done"].tap()
        group.swipeLeft()
        app.buttons["Dismiss all 2"].tap()
        let undo = app.buttons["Undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 3))
        undo.tap()
        XCTAssertTrue(group.waitForExistence(timeout: 3))
        let image = XCTAttachment(screenshot: app.screenshot())
        image.lifetime = .keepAlways
        add(image)
        #else
        throw XCTSkip("Synthetic simulator data only")
        #endif
    }
}

extension PauseTests {
    @MainActor
    func testIsolatedPreviewRequiresAnExplicitRequest() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["UNDERWAY_PAUSE_PREVIEW"] = "1"
        app.launchEnvironment["ISOLATED_PREVIEW"] = "1"
        app.launch()
        defer { app.terminate() }
        let group = app.buttons["paused-group"]
        XCTAssertTrue(group.waitForExistence(timeout: 15))
        group.tap()
        app.buttons["Handoff"].firstMatch.tap()
        app.buttons["Review handoff"].tap()
        let request = app.switches["excerpt-0"].firstMatch
        XCTAssertTrue(request.waitForExistence(timeout: 5))
        let proceed = app.buttons["Request draft from Codex"]
        XCTAssertFalse(proceed.isEnabled)
        request.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        if !proceed.isHittable { app.swipeUp() }
        XCTAssertTrue(proceed.isEnabled)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.lifetime = .keepAlways
        add(capture)
        proceed.tap()
        XCTAssertTrue(app.staticTexts["Proposed change: multiply kilograms by 1000."].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        #else
        throw XCTSkip("Simulator fixtures only")
        #endif
    }
}

extension PauseTests {
    @MainActor
    func testApplyRequiresStopAndConfirmation() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        for key in ["UNDERWAY_PAUSE_PREVIEW", "ISOLATED_PREVIEW", "EDIT_PREVIEW"] {
            app.launchEnvironment[key] = "1"
        }
        app.launch()
        defer { app.terminate() }
        let group = app.buttons["paused-group"]
        XCTAssertTrue(group.waitForExistence(timeout: 15))
        group.tap()
        app.buttons["Handoff"].firstMatch.tap()
        let include = app.switches["preview-file"].firstMatch
        XCTAssertTrue(include.waitForExistence(timeout: 5))
        include.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        app.buttons["Review handoff"].tap()
        let project = app.buttons["Units"]
        XCTAssertTrue(project.waitForExistence(timeout: 5))
        project.tap()
        let request = app.switches["excerpt-0"].firstMatch
        XCTAssertTrue(request.waitForExistence(timeout: 5))
        request.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        let file = app.switches["excerpt-1"].firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 5))
        file.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        let proceed = app.buttons["Request draft from Codex"]
        if !proceed.isHittable { app.swipeUp() }
        proceed.tap()
        app.buttons["Review edit"].firstMatch.tap()
        let apply = app.buttons["Apply reviewed edit"]
        let stopped = app.switches["source-stopped"].firstMatch
        XCTAssertTrue(stopped.waitForExistence(timeout: 5))
        XCTAssertFalse(apply.isEnabled)
        if !stopped.isHittable { app.swipeUp() }
        stopped.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertTrue(apply.isEnabled)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.lifetime = .keepAlways
        add(capture)
        apply.tap()
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(stopped.exists)
        apply.tap()
        app.alerts.buttons["Replace file"].tap()
        XCTAssertTrue(app.buttons["Review next change"].waitForExistence(timeout: 5))
        #else
        throw XCTSkip("Synthetic fixture only")
        #endif
    }
}
