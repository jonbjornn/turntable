import XCTest
@testable import Turntable

final class ObjectsTests: XCTestCase {
    // A table with a lamp on it, which is a foot and a shade, and a cup beside it.
    private let objects = [ModelObject(id: 0, name: "Table", triangles: 60), ModelObject(id: 1, name: "Lamp", inside: 0, depth: 1), ModelObject(id: 2, name: "Foot", inside: 1, depth: 2, triangles: 20),
                           ModelObject(id: 3, name: "Shade", inside: 1, depth: 2, triangles: 30), ModelObject(id: 4, name: "Cup", triangles: 40)]
    private func shown(_ showing: Showing) -> [String] { objects.filter { showing.has($0.id) }.map(\.name) }

    func testSwitching() {
        var showing = Showing(objects)
        XCTAssertTrue(showing.isEverything)
        showing.toggle(1)
        XCTAssertEqual(shown(showing), ["Table", "Cup"], "what's inside goes with it")
        showing.toggle(0)
        XCTAssertEqual(shown(showing), ["Cup"])
        showing.toggle(3)
        XCTAssertEqual(shown(showing), ["Table", "Lamp", "Foot", "Shade", "Cup"], "something inside brings back what it's inside of")
        XCTAssertTrue(showing.isEverything)
    }

    func testOnlyOne() {
        var showing = Showing(objects)
        showing.only(3)
        XCTAssertEqual(shown(showing), ["Shade"], "without the shapes it's inside of")
        XCTAssertFalse(showing.isEverything)
        showing.toggle(0)
        XCTAssertEqual(shown(showing), ["Table", "Shade"])
        showing.toggle(4)
        XCTAssertEqual(shown(showing), ["Table", "Shade", "Cup"])
        showing.only(1)
        XCTAssertEqual(shown(showing), ["Lamp", "Foot", "Shade"])
        showing.everything()
        XCTAssertTrue(showing.isEverything)
        XCTAssertEqual(objects.map { showing.hasInside($0.id) }, [true, true, false, false, false])
    }

    func testFittingGoesSmoothly() {
        let all = Fit(low: SIMD3(-20, 0, -10), high: SIMD3(20, 8, 10)), one = Fit(low: SIMD3(5, 0, 1), high: SIMD3(6, 2, 2))
        XCTAssertEqual(all.extent, SIMD3(1, 0.2, 0.5))
        XCTAssertEqual(all.toward(one, 0).longest, 40, accuracy: 1e-9)
        let end = all.toward(one, 1)
        for (a, b) in [(end.center, one.center), (end.extent, one.extent)] { for k in 0..<3 { XCTAssertEqual(a[k], b[k], accuracy: 1e-9) } }
        XCTAssertEqual(end.longest, one.longest, accuracy: 1e-9)
        XCTAssertEqual(all.toward(one, 0.5).longest, (40.0 * 2).squareRoot(), accuracy: 1e-9, "halfway is the same step again")
    }
}
