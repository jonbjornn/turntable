import XCTest

/// Goes through the viewer as a person would, and keeps a picture of every step.
@MainActor final class TourTests: XCTestCase {
    private var app = XCUIApplication()

    override func setUp() async throws { continueAfterFailure = false }

    private func keep(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["TURNTABLE_SHOTS_DIR"] else { return }
        // A model that was turned takes a moment to come to rest and draw its previews.
        Thread.sleep(forTimeInterval: 1.2)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }

    func testTour() {
        app.launch()
        app.buttons["Boom box"].tap()
        let clay = app.buttons["Clay"]
        XCTAssertTrue(clay.waitForExistence(timeout: 90), "the strip comes once the layers are made")
        let model = app.otherElements["3D model"].firstMatch
        XCTAssertEqual(model.value as? String, "Full")
        keep("01 full")

        clay.tap()
        XCTAssertEqual(model.value as? String, "Clay")
        keep("02 clay")
        app.buttons["Normals"].tap()
        keep("03 normals")

        app.buttons["Back side"].tap()
        keep("04 back")
        XCTAssertTrue(app.buttons["Back side"].isSelected)

        // A finger turns it, so it isn't seen straight on any more.
        let middle = model.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
        middle.press(forDuration: 0.05, thenDragTo: model.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.45)))
        keep("05 turned")
        XCTAssertFalse(app.buttons["Back side"].isSelected)

        // Held, a layer is only peeked at. Swiping the strip brings the rest of it along.
        app.buttons["Full"].tap()
        app.buttons["Normals"].press(forDuration: 1.5)
        XCTAssertEqual(model.value as? String, "Full", "letting go goes back")
        let strip = app.scrollViews.firstMatch
        if strip.exists { strip.swipeLeft() }
        app.buttons["Wireframe"].tap()
        XCTAssertEqual(model.value as? String, "Wireframe")
        keep("06 wireframe")
        app.buttons["UVs"].tap()
        keep("07 uvs")

        model.pinch(withScale: 3, velocity: 3)
        keep("08 zoomed in")
        middle.doubleTap()
        keep("09 all of it again")

        app.buttons["Light"].tap()
        app.buttons["Backdrop"].tap()
        app.buttons["Backdrop"].tap()
        if strip.exists { strip.swipeRight() }
        app.buttons["Full"].tap()
        keep("10 light backdrop")

        app.buttons["Maps and numbers"].tap()
        XCTAssertTrue(app.staticTexts["Triangles"].waitForExistence(timeout: 5))
        keep("11 maps and numbers")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Glow, '")).firstMatch.tap()
        XCTAssertTrue(app.buttons["Glow"].wait(for: \.isHittable, toEqual: true, timeout: 5), "the strip goes along")
        keep("12 a map's own layer")
        XCUIDevice.shared.orientation = .landscapeLeft
        keep("13 landscape")
        XCUIDevice.shared.orientation = .portrait
        app.buttons["Close"].tap()
        XCTAssertTrue(app.buttons["Open a File"].waitForExistence(timeout: 5))
    }

    func testObjects() {
        app.launch()
        app.buttons["Desk"].tap()
        let list = app.buttons["Objects"]
        XCTAssertTrue(list.waitForExistence(timeout: 90))
        list.tap()
        XCTAssertTrue(app.buttons["Hide Desk"].waitForExistence(timeout: 5), "what's inside the only object is listed right away")
        keep("20 objects")
        app.buttons["Hide Desk"].tap()
        XCTAssertTrue(app.buttons["Show Desk"].waitForExistence(timeout: 5))
        keep("21 without the desk")
        app.buttons["Hide Lamp"].press(forDuration: 0.8)
        XCTAssertTrue(app.buttons["Show Cup"].waitForExistence(timeout: 5), "only the lamp is left")
        keep("22 only the lamp")
        app.buttons["Show All"].tap()
        XCTAssertTrue(app.buttons["Hide Cup"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Show All"].exists)
        // A tap on the model finds what's there, and opens the list down to it.
        Thread.sleep(forTimeInterval: 1)
        app.buttons["Hide Ball"].press(forDuration: 0.8)
        Thread.sleep(forTimeInterval: 1)
        app.otherElements["3D model"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.33)).tap()
        XCTAssertTrue(app.buttons["Ball"].wait(for: \.isSelected, toEqual: true, timeout: 5))
        keep("23 found by a tap")
        app.buttons["Show All"].tap()
        app.buttons["Close Objects"].tap()
        app.buttons["Stats"].tap()
        keep("24 stats")
        XCUIDevice.shared.orientation = .landscapeLeft
        list.tap()
        keep("25 beside the model")
        XCUIDevice.shared.orientation = .portrait
        app.buttons["Close"].tap()
    }
}
