import XCTest
@testable import Turntable

final class ModelFactsTests: XCTestCase {
    func testOnlyWhatTheFileHasIsALayer() {
        var facts = ModelFacts()
        XCTAssertEqual(facts.layers, [.full, .clay, .normals, .wireframe])
        facts.maps = [.init(id: 0, uses: [.color], width: 4096, height: 4096)]
        facts.hasTextureCoordinates = true
        XCTAssertEqual(facts.layers, [.full, .clay, .color, .normals, .wireframe, .uvs])
        facts.maps += [.init(id: 1, uses: [.roughness, .metallic, .occlusion], width: 2048, height: 2048),
                       .init(id: 2, uses: [.glow], width: 64, height: 64)]
        XCTAssertEqual(facts.layers, Layer.allCases)
        var painted = ModelFacts(); painted.hasPaintedPoints = true
        XCTAssertTrue(painted.layers.contains(.color))
        var plain = ModelFacts(); plain.hasPlainColors = true
        XCTAssertTrue(plain.layers.contains(.color))
    }

    func testNames() {
        XCTAssertEqual(ModelFacts.Map(id: 1, uses: [.metallic, .occlusion, .roughness], width: 1, height: 1).name, "AO, roughness, metallic")
        XCTAssertEqual(ModelFacts.Map(id: 1, uses: [.color], width: 1, height: 1).name, "Color")
        for layer in Layer.allCases { XCTAssertFalse(layer.name.isEmpty || layer.meaning.isEmpty) }
        XCTAssertEqual(Backdrop.light.next, .gray)
        XCTAssertEqual(Light.soft.next, .side)
    }

    func testNumbers() {
        XCTAssertEqual(ModelFacts.count(0), "0")
        XCTAssertEqual(ModelFacts.count(999), "999")
        XCTAssertEqual(ModelFacts.count(698_562), "698,562")
        XCTAssertEqual(ModelFacts.count(1_002_003), "1,002,003")
        XCTAssertEqual(ModelFacts.fileSize(51_387_572), "51.4 MB")
        XCTAssertEqual(ModelFacts.fileSize(656), "1 KB")
        XCTAssertEqual(ModelFacts.dimensions(SIMD3(0.53, 1, 0.31)), "0.53 × 1.00 × 0.31 m")
        XCTAssertEqual(ModelFacts.dimensions(SIMD3(0.2, 0.25, 0.1)), "20 × 25 × 10 cm")
        XCTAssertEqual(ModelFacts.dimensions(SIMD3(0.02, 0.019, 0.021)), "20 × 19 × 21 mm")
    }
}
