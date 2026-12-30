import XCTest
@testable import Turntable

final class OrbitTests: XCTestCase {
    func testAListBesideTheModelMovesItOver() {
        let plain = Framing(extent: SIMD3(1, 0.5, 0.5), width: 1000, height: 800), beside = Framing(extent: SIMD3(1, 0.5, 0.5), width: 1000, height: 800, trailing: 300)
        XCTAssertGreaterThan(beside.halfHeight, plain.halfHeight, "smaller, to fit what's left")
        let (half, center) = beside.shot(Orbit())
        XCTAssertEqual(center.x / (half * 2) * 800, -150, accuracy: 1e-9, "half of the list to the left")
        XCTAssertEqual(plain.shot(Orbit()).center.x, 0)
    }

    func testAFingerDraggedRightBringsTheRightSideOfTheScreenForward() {
        var orbit = Orbit()
        orbit.drag(SIMD2(100, 0))
        // The front goes right, so what comes into view is what was on the left of the screen: the model's right side.
        XCTAssertEqual(orbit.turn, -40, accuracy: 1e-9)
        orbit.drag(SIMD2(0, 50))
        XCTAssertEqual(orbit.tilt, 20, accuracy: 1e-9, "dragged down, its top comes into view")
        orbit.drag(SIMD2(0, 5000))
        XCTAssertEqual(orbit.tilt, Orbit.steepest)
    }

    func testZoomingKeepsWhatsUnderTheFingers() {
        var orbit = Orbit(shift: SIMD2(0.1, -0.05))
        let fingers = SIMD2(0.2, 0.3)
        // Where a part of the model is on the screen: its place at zoom 1, magnified, and moved.
        let part = (fingers - orbit.shift) / orbit.zoom
        for factor in [1.5, 1.7, 0.4, 3] {
            orbit.magnify(by: factor, around: fingers)
            let now = part * orbit.zoom + orbit.shift
            XCTAssertEqual(now.x, fingers.x, accuracy: 1e-9)
            XCTAssertEqual(now.y, fingers.y, accuracy: 1e-9)
        }
        orbit.magnify(by: 1000, around: fingers)
        XCTAssertEqual(orbit.zoom, Orbit.closest)
        orbit.magnify(by: 0.0001, around: .zero)
        XCTAssertEqual(orbit.zoom, Orbit.farthest)
        for bad in [0, -1, .nan, .infinity] { orbit.magnify(by: bad, around: .zero) }
        XCTAssertEqual(orbit.zoom, Orbit.farthest)
    }

    func testTravelTakesTheShorterWay() {
        XCTAssertEqual(Orbit(turn: 24).toward(Side.right.orbit, 0.5).turn, -33, accuracy: 1e-9)
        XCTAssertEqual(Orbit(turn: 350).toward(Side.front.orbit, 1).turn, 360, accuracy: 1e-9)
        // After many turns of its own, the front is still at most half a turn away.
        let far = Orbit(turn: 1234)
        for side in Side.allCases {
            let end = far.toward(side.orbit, 1)
            XCTAssertLessThanOrEqual(abs(end.turn - far.turn), 180)
            XCTAssertEqual((end.turn - side.orbit.turn).remainder(dividingBy: 360), 0, accuracy: 1e-6)
        }
    }

    func testTravelArrivesExactly() {
        var orbit = Orbit(turn: 200, tilt: -30, zoom: 7, shift: SIMD2(0.4, 0.2))
        var motion = Motion.travel(from: orbit, to: Side.left.orbit), frames = 0
        while motion.step(1 / 60, &orbit) { frames += 1 }
        XCTAssertEqual(orbit, Side.left.orbit)
        XCTAssertEqual(Double(frames) / 60, Motion.travelTime, accuracy: 0.05)
    }

    func testZoomingInKeepsTheSpotStillOnTheWay() {
        let start = Orbit(turn: 30), spot = SIMD2(0.2, 0.3)
        var end = start; end.magnify(by: 3, around: spot)
        for part in [0.1, 0.5, 0.9] {
            let now = start.toward(end, part), at = spot * now.zoom + now.shift
            XCTAssertEqual(at.x, spot.x, accuracy: 1e-9); XCTAssertEqual(at.y, spot.y, accuracy: 1e-9)
        }
    }

    func testCoastingIsTheSameAtAnyFrameRate() throws {
        func rest(_ rate: Double) throws -> Orbit {
            var orbit = Orbit(), motion = try XCTUnwrap(Motion.coast(SIMD2(900, 0))), frames = 0
            while motion.step(1 / rate, &orbit), frames < 10_000 { frames += 1 }
            XCTAssertLessThan(Double(frames) / rate, 3, "it comes to rest")
            return orbit
        }
        XCTAssertEqual(try rest(60).turn, try rest(120).turn, accuracy: 0.5)
        XCTAssertLessThan(try rest(60).turn, -80)
        XCTAssertNil(Motion.coast(SIMD2(10, 10)), "let go at rest, it stays where it is")
    }

    func testAModelFitsBetweenTheControlsAtEveryAngle() {
        for extent in [SIMD3(0.5, 1, 0.3), SIMD3(1, 0.2, 1), SIMD3(0.1, 0.1, 1), SIMD3(1, 1, 1)] {
            for (width, height) in [(402.0, 874.0), (1210, 834), (152, 168)] {
                let top = height > 500 ? 70.0 : 0, bottom = height > 500 ? 220.0 : 0
                let framing = Framing(extent: extent, width: width, height: height, top: top, bottom: bottom)
                let (half, center) = framing.shot(Orbit())
                for degrees in stride(from: 0.0, to: 360, by: 15) {
                    let a = degrees * .pi / 180
                    for corner in 0..<8 {
                        let sign = SIMD3(corner & 1 == 0 ? -1.0 : 1, corner & 2 == 0 ? -1 : 1, corner & 4 == 0 ? -1 : 1)
                        let at = sign * extent / 2
                        let right = at.x * cos(a) - at.z * sin(a), toward = at.x * sin(a) + at.z * cos(a)
                        let grown = Framing.distance / (Framing.distance - toward)
                        // From the middle of the screen, in points.
                        let px = (right + center.x) * grown / half * height / 2
                        let py = (at.y + center.y) * grown / half * height / 2
                        XCTAssertLessThanOrEqual(abs(px), width / 2 + 0.5)
                        // Up and down, the corners of the box around it may reach a little under the controls. Models are
                        // rarely that square.
                        XCTAssertLessThanOrEqual(py, height / 2 - top + height * 0.05)
                        XCTAssertGreaterThanOrEqual(py, -height / 2 + bottom - height * 0.05)
                    }
                }
            }
        }
    }

    func testAPreviewShowsAllOfItThenTheSpotZoomedInOn() {
        let extent = SIMD3(0.5, 1, 0.3)
        let large = Framing(extent: extent, width: 402, height: 874, top: 70, bottom: 220)
        let small = Framing(extent: extent, width: 66, height: 74)
        let whole = small.preview(of: Orbit(turn: 40, shift: SIMD2(0.1, 0.1)), in: large)
        XCTAssertEqual(whole.halfHeight, small.halfHeight)
        XCTAssertEqual(whole.center, .zero)
        // Zoomed in on the head: the preview's middle is what's in the middle of the space between the controls.
        var orbit = Orbit(); orbit.magnify(by: 8, around: SIMD2(0, 0.3))
        let close = small.preview(of: orbit, in: large)
        XCTAssertEqual(close.halfHeight, small.halfHeight / 8, accuracy: 1e-9)
        XCTAssertEqual(close.center.y, large.shot(orbit).center.y - large.lift * large.halfHeight / 4, accuracy: 1e-9)
        XCTAssertLessThan(close.center.y, -0.2, "the model's middle is well below the picture")
    }
}
