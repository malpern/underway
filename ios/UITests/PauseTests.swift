import XCTest

final class PauseTests: XCTestCase {
    @MainActor
    func testResultGallery() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["UNDERWAY_PAUSE_PREVIEW"] = "1"
        app.launchEnvironment["UNDERWAY_GALLERY_PREVIEW"] = "1"
        app.launch()
        defer { app.terminate() }
        func capture(_ title: String) {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = title
            shot.lifetime = .keepAlways
            add(shot)
        }
        let button = app.buttons["See Result"]
        XCTAssertTrue(button.waitForExistence(timeout: 12))
        XCTAssertTrue(app.staticTexts["Air · iPhone 18 Pro · iOS 27.3"].exists)
        capture("Task")
        button.tap()
        XCTAssertTrue(app.staticTexts["1 of 2"].waitForExistence(timeout: 5))
        capture("Gallery")
        app.buttons["Feedback"].tap()
        let canvas = app.images["Mark screenshot"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 4))
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.6)).tap()
        XCTAssertTrue(app.buttons["Clear mark"].exists)
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.22)).press(forDuration: 0.1,
            thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.61, dy: 0.77)))
        let note = app.textFields["Add a note"]
        note.tap()
        note.typeText("Move this label up a little.")
        capture("Feedback")
        app.buttons["Send to Claude"].tap()
        XCTAssertTrue(app.staticTexts["Queued for agent"].waitForExistence(timeout: 4))
        app.buttons["Next screenshot"].tap()
        XCTAssertTrue(app.staticTexts["2 of 2"].waitForExistence(timeout: 4))
        app.buttons["Zoom in"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Zoom out"].firstMatch.waitForExistence(timeout: 3))
        app.buttons["Zoom out"].firstMatch.tap()
        app.buttons["Previous screenshot"].tap()
        XCTAssertTrue(app.staticTexts["1 of 2"].waitForExistence(timeout: 3))
        app.buttons["Done"].tap()
        XCTAssertTrue(button.waitForExistence(timeout: 3))
        #endif
    }


    @MainActor
    func testTimingStatus() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["UNDERWAY_PAUSE_PREVIEW"] = "1"
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["Options"].waitForExistence(timeout: 12))
        app.buttons["Options"].tap()
        app.buttons["Status"].tap()
        XCTAssertTrue(app.staticTexts["First visible result, 2 min · 3 samples"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Waiting for you, 27 sec · 1 sample"].exists)
        XCTAssertTrue(app.staticTexts["Recovery, No samples"].exists)
        let image = XCTAttachment(screenshot: app.screenshot())
        image.lifetime = .keepAlways
        add(image)
        #endif
    }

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
        app.buttons["Review draft"].tap()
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
        app.buttons["Review draft"].tap()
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

extension PauseTests {
    @MainActor
    func testOneTaskConsentAcrossFiles() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        for key in ["UNDERWAY_PAUSE_PREVIEW", "ISOLATED_PREVIEW", "TASK_PREVIEW"] {
            app.launchEnvironment[key] = "1"
        }
        app.launch()
        defer { app.terminate() }
        let group = app.buttons["paused-group"]
        XCTAssertTrue(group.waitForExistence(timeout: 15))
        group.tap()
        app.buttons["Handoff"].firstMatch.tap()
        let files = app.descendants(matching: .any)["task-files"].firstMatch
        XCTAssertTrue(files.waitForExistence(timeout: 5))
        files.tap()
        func toggle(_ id: String) {
            let control = app.switches[id].firstMatch
            XCTAssertTrue(control.waitForExistence(timeout: 5))
            if !control.isHittable { app.swipeUp() }
            control.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        }
        toggle("task-file-2")
        app.navigationBars["Included files"].buttons["BackButton"].tap()
        let proceed = app.buttons["task-continue"]
        if !proceed.isHittable { app.swipeUp() }
        XCTAssertFalse(app.switches["task-stopped"].exists)
        XCTAssertTrue(proceed.isEnabled)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.lifetime = .keepAlways
        add(capture)
        proceed.tap()
        XCTAssertTrue(app.staticTexts["Units.swift"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Checks.swift"].exists)
        #else
        throw XCTSkip("Simulator fixtures only")
        #endif
    }
}

extension PauseTests {
    @MainActor
    func testHandoffTimeUsesThePendingTask() throws {
        #if targetEnvironment(simulator)
        let app = XCUIApplication()
        for key in ["UNDERWAY_PAUSE_PREVIEW", "ISOLATED_PREVIEW", "HANDOFF_TIME_PREVIEW"] {
            app.launchEnvironment[key] = "1"
        }
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["Waiting for Codex · Step 1"].waitForExistence(timeout: 12))
        XCTAssertTrue(app.staticTexts["About 2 minutes left"].exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.lifetime = .keepAlways
        add(shot)
        #else
        throw XCTSkip("Simulator fixtures only")
        #endif
    }

    @MainActor
    func testTimeFitsInTheExistingRow() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        for size in ["UICTContentSizeCategoryL", "UICTContentSizeCategoryAccessibilityXL"] {
            app.launchArguments = ["-UIPreferredContentSizeCategoryName", size]
            app.launchEnvironment["UNDERWAY_PAUSE_PREVIEW"] = "1"
            app.launchEnvironment["UNDERWAY_TIME_PREVIEW"] = "1"
            app.launch()
            let row = app.descendants(matching: .any).matching(
                NSPredicate(format: "label CONTAINS %@", "About 5 minutes left")).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 12))
            XCTAssertTrue(row.isHittable)
            let capture = XCTAttachment(screenshot: app.screenshot())
            capture.lifetime = .keepAlways
            add(capture)
            app.terminate()
        }
        #else
        throw XCTSkip("Simulator fixtures only")
        #endif
    }
}

extension PauseTests {
    @MainActor
    func testOfferToConversation() throws {
        try continueConversation(reverse: false)
    }

    @MainActor
    func testReverseOfferToConversation() throws {
        try continueConversation(reverse: true)
    }

    @MainActor
    private func continueConversation(reverse: Bool) throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        for key in ["UNDERWAY_PAUSE_PREVIEW", "ISOLATED_PREVIEW", "CONTINUITY_PREVIEW", "TASK_PREVIEW"] {
            app.launchEnvironment[key] = "1"
        }
        if reverse {
            app.launchEnvironment["REVERSE_PREVIEW"] = "1"
            app.launchEnvironment["REOPEN_CHAT_PREVIEW"] = "1"
        }
        app.launch()
        defer { app.terminate() }
        func capture() {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.lifetime = .keepAlways
            add(shot)
        }
        let offer = app.buttons["capacity-offer"].firstMatch
        XCTAssertTrue(offer.waitForExistence(timeout: 15))
        capture()
        offer.tap()
        XCTAssertTrue(app.buttons["More options"].waitForExistence(timeout: 5))
        app.buttons["More options"].tap()
        app.buttons["Conversation only"].tap()
        if reverse {
            app.buttons["Done"].tap()
            offer.tap()
        }
        let excerpt = app.switches["excerpt-0"].firstMatch
        XCTAssertTrue(excerpt.waitForExistence(timeout: 5))
        let proceed = app.buttons["start-chat"]
        excerpt.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        if !proceed.exists || !proceed.isHittable { app.swipeUp() }
        XCTAssertEqual(proceed.label, reverse ? "Start chat with Claude" : "Start chat with Codex")
        XCTAssertFalse(app.buttons["task-continue"].exists)
        XCTAssertFalse(app.buttons[reverse ? "Request draft from Claude" : "Request draft from Codex"].exists)
        proceed.tap()
        if !app.buttons["Open conversation"].waitForExistence(timeout: 3) { app.swipeDown() }
        app.buttons["Open conversation"].tap()
        let field = app.descendants(matching: .any)["chat-note"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        let title = reverse ? "Claude · Units" : "Codex · Units"
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
        app.navigationBars[title].buttons.firstMatch.tap()
        app.buttons["Done"].tap()
        app.buttons["Options"].tap()
        app.buttons["Handoff conversations"].tap()
        let entry = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Units")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("How about three?")
        app.buttons["Send message"].tap()
        XCTAssertTrue(app.staticTexts["Three kilograms is 3000 grams."].waitForExistence(timeout: 5))
        capture()
        #else
        throw XCTSkip("Simulator fixtures only")
        #endif
    }
}

extension PauseTests {
    @MainActor
    func testRehearsalOpensBothDestinations() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        for key in ["UNDERWAY_PAUSE_PREVIEW", "ISOLATED_PREVIEW", "CONTINUITY_PREVIEW", "GROUP_PREVIEW"] {
            app.launchEnvironment[key] = "1"
        }
        app.launch()
        defer { app.terminate() }
        let group = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Handoffs available'")).firstMatch
        XCTAssertTrue(group.waitForExistence(timeout: 15))
        group.tap()
        let offers = app.buttons.matching(identifier: "capacity-offer")
        XCTAssertEqual(offers.count, 2)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.lifetime = .keepAlways
        add(shot)
        for index in 0...1 {
            let item = offers.element(boundBy: index)
            let direction = item.label.contains("Claude →") ? "Claude → Codex" : "Codex → Claude"
            item.tap()
            XCTAssertTrue(app.staticTexts[direction].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["Conversation only"].exists)
            app.buttons["Done"].tap()
        }
        #else
        throw XCTSkip("Simulator fixtures only")
        #endif
    }
}

extension PauseTests {
    @MainActor
    func testWholeTaskToCodexAndReply() throws {
        try exerciseTaskAndChat(reverse: false)
    }

    @MainActor
    func testWholeTaskToClaudeAndReply() throws {
        try exerciseTaskAndChat(reverse: true)
    }

    @MainActor
    func testExpiredTaskReview() throws {
        try exerciseTaskAndChat(reverse: false, expired: true)
    }

    @MainActor
    private func exerciseTaskAndChat(reverse: Bool, expired: Bool = false) throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        for key in ["UNDERWAY_PAUSE_PREVIEW", "ISOLATED_PREVIEW", "CONTINUITY_PREVIEW", "TASK_PREVIEW"] {
            app.launchEnvironment[key] = "1"
        }
        if expired { app.launchEnvironment["EXPIRED_PREVIEW"] = "1" }
        if reverse { app.launchEnvironment["EARLY_RECEIPT"] = "1" }
        if reverse { app.launchEnvironment["REVERSE_PREVIEW"] = "1" }
        app.launch()
        defer { app.terminate() }
        let destination = reverse ? "Claude" : "Codex"
        let offer = app.buttons["capacity-offer"].firstMatch
        XCTAssertTrue(offer.waitForExistence(timeout: 15))
        XCTAssertTrue(offer.label.contains("5%"))
        offer.tap()
        XCTAssertTrue(app.descendants(matching: .any)["task-files"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Review entire task"].exists)
        XCTAssertFalse(app.buttons["start-chat"].exists)
        let start = XCTAttachment(screenshot: app.screenshot())
        start.lifetime = .keepAlways
        add(start)
        if expired {
            let refresh = app.buttons["task-refresh"]
            for _ in 0..<3 where !refresh.isHittable { app.swipeUp() }
            XCTAssertTrue(refresh.waitForExistence(timeout: 4))
            XCTAssertFalse(app.buttons["task-continue"].isEnabled)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.lifetime = .keepAlways
            add(shot)
            refresh.tap()
            XCTAssertTrue(refresh.waitForNonExistence(timeout: 4))
        }
        let submit = app.buttons["task-continue"]
        XCTAssertFalse(app.switches["task-stopped"].exists)
        XCTAssertFalse(app.switches["task-excerpt-0"].exists)
        XCTAssertTrue(app.staticTexts["Shares context · Saves chat on Mac for 7 days"].exists)
        if !submit.isHittable { app.swipeUp() }
        XCTAssertTrue(submit.isEnabled)
        XCTAssertEqual(submit.label, "Hand off to \(destination)")
        submit.tap()
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertTrue(app.staticTexts["Continued in " + destination].waitForExistence(timeout: 4))
        if reverse {
            app.buttons["Open conversation"].tap()
        } else {
            let receipt = XCTAttachment(screenshot: app.screenshot())
            receipt.lifetime = .keepAlways
            add(receipt)
            XCTAssertTrue(app.navigationBars["Unit conversion"].waitForNonExistence(timeout: 8))
            XCTAssertFalse(offer.exists)
            app.buttons["Options"].tap()
            app.buttons["Handoff conversations"].tap()
            let entry = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Units")).firstMatch
            XCTAssertTrue(entry.waitForExistence(timeout: 5))
            entry.tap()
        }
        let title = destination + " · Units"
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Fixed conversion and coverage."].waitForExistence(timeout: 5))
        let field = app.descendants(matching: .any)["chat-note"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("How about three?")
        app.buttons["Send message"].tap()
        XCTAssertTrue(app.staticTexts["Three kilograms is 3000 grams."].waitForExistence(timeout: 5))
        let response = XCTAttachment(screenshot: app.screenshot())
        response.lifetime = .keepAlways
        add(response)
        #else
        throw XCTSkip("Simulator fixtures only")
        #endif
    }
}
