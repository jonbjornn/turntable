#if canImport(RealityKit)
import XCTest
import simd
@testable import Turntable

final class ModelDataTests: XCTestCase {
    private func red(_ c: [Double] = [1, 0, 0, 1]) -> [String: Any] { ["pbrMetallicRoughness": ["baseColorFactor": c, "metallicFactor": 0]] }

    func testNumbers() throws {
        let picture = Paint.png(Paint.image(32, 16) { _, _ in Pixel(1, 2, 3, 255) })
        let material: [String: Any] = ["pbrMetallicRoughness": ["baseColorTexture": ["index": 0], "metallicRoughnessTexture": ["index": 1]], "occlusionTexture": ["index": 1]]
        let glb = GLB(parts: [.square(), .square()], materials: [material], pictures: [picture, picture], nodes: [["mesh": 0], ["mesh": 1, "translation": [2, 0, 0]]])
        let model = try ModelData(glb.data()), facts = model.facts
        XCTAssertEqual(facts.triangles, 4)
        XCTAssertEqual(facts.points, 8)
        XCTAssertEqual(facts.materials, 1)
        XCTAssertEqual(facts.size, SIMD3(3, 1, 0))
        XCTAssertEqual(model.center, SIMD3(1, 0, 0))
        XCTAssertEqual(facts.maps.map(\.name), ["Color", "AO, roughness, metallic"])
        XCTAssertEqual(facts.maps.map { [$0.width, $0.height] }, [[32, 16], [32, 16]])
        XCTAssertEqual(facts.generator, "Turntable tests")
        XCTAssertEqual(facts.layers, [.full, .clay, .color, .normals, .roughness, .metallic, .occlusion, .wireframe, .uvs])
        XCTAssertEqual(model.thumbnails.count, 2)
        XCTAssertEqual(model.surfaces.count, 1, "parts with the same material are drawn together")
        XCTAssertEqual(model.pictures.count, 2, "AO, roughness and metal share a picture")
        XCTAssertFalse(model.materials[0].repeats)
        XCTAssertEqual(model.surfaces[0].places[0], SIMD2(0, 0), "bottom left, counted from the bottom")
    }

    func testNodesPlaceTheirParts() throws {
        // A quarter turn about the vertical, twice as large, one to the right: inside another that lifts it.
        let half = 0.5.squareRoot()
        let glb = GLB(parts: [.square(material: nil)], nodes: [["children": [1], "translation": [0, 5, 0]], ["mesh": 0, "translation": [1, 0, 0], "rotation": [0, half, 0, half], "scale": [2, 2, 2]]], roots: [0])
        let surface = try ModelData(glb.data()).surfaces[0]
        for (point, place) in zip(surface.positions, [SIMD3<Float>(1, 4, 1), SIMD3(1, 4, -1), SIMD3(1, 6, -1), SIMD3(1, 6, 1)]) { XCTAssertLessThan(simd_distance(point, place), 1e-5) }
        XCTAssertLessThan(simd_distance(surface.normals[0], SIMD3(1, 0, 0)), 1e-5)
    }

    func testAMirroredPartKeepsItsOutsideOut() throws {
        let glb = GLB(parts: [.square(material: nil)], nodes: [["mesh": 0, "scale": [-1, 1, 1]]])
        let s = try ModelData(glb.data()).surfaces[0], p = s.triangles.prefix(3).map { s.positions[Int($0)] }
        XCTAssertGreaterThan(simd_cross(p[1] - p[0], p[2] - p[0]).z, 0)
        XCTAssertGreaterThan(s.normals[0].z, 0.99)
    }

    func testBonesHoldTheirPoints() throws {
        var part = GLB.Part.square(material: nil)
        // The two on the left hang on a bone that stays, the two on the right on one that has moved up since.
        part.joints = [SIMD4(0, 0, 0, 0), SIMD4(1, 0, 0, 0), SIMD4(1, 0, 0, 0), SIMD4(0, 0, 0, 0)]
        part.weights = Array(repeating: SIMD4(1, 0, 0, 0), count: 4)
        let glb = GLB(parts: [part], nodes: [["mesh": 0, "skin": 0, "translation": [100, 0, 0]], ["name": "Still"], ["name": "Up", "translation": [0, 3, 0]]],
                      extra: ["skins": [["joints": [1, 2]]]], bindings: [matrix_identity_float4x4, matrix_identity_float4x4])
        let model = try ModelData(glb.data())
        XCTAssertEqual(model.surfaces[0].positions, [SIMD3(-0.5, -0.5, 0), SIMD3(0.5, 2.5, 0), SIMD3(0.5, 3.5, 0), SIMD3(-0.5, 0.5, 0)], "and the node it's on doesn't move it")
        XCTAssertTrue(model.facts.isRigged)
    }

    func testEveryWayToListTriangles() throws {
        func triangles(_ part: GLB.Part) throws -> [UInt32] { try ModelData(GLB(parts: [part]).data()).surfaces[0].triangles }
        var part = GLB.Part.square(material: nil)
        XCTAssertEqual(try triangles(part), [0, 1, 2, 0, 2, 3])
        part.shortIndices = true
        XCTAssertEqual(try triangles(part), [0, 1, 2, 0, 2, 3])
        part.mode = 6; part.indices = [0, 1, 2, 3]
        XCTAssertEqual(try triangles(part), [0, 1, 2, 0, 2, 3])
        part.mode = 5; part.indices = [0, 1, 3, 2]
        XCTAssertEqual(try triangles(part), [0, 1, 3, 3, 1, 2])
        part.mode = 6; part.indices = nil
        XCTAssertEqual(try triangles(part), [0, 1, 2, 0, 2, 3])
    }

    func testMaterials() throws {
        let clear = Paint.png(Paint.image(4, 4, opacity: true) { x, _ in Pixel(200, 100, 50, UInt8(x * 80)) })
        var glass = red([1, 1, 1, 0.5]); glass["alphaMode"] = "BLEND"; glass["pbrMetallicRoughness"] = ["baseColorTexture": ["index": 0], "baseColorFactor": [1, 1, 1, 0.5]]
        var leaf = glass; leaf["alphaMode"] = "MASK"; leaf["alphaCutoff"] = 0.25
        let lamp: [String: Any] = ["emissiveFactor": [1, 0.5, 0], "doubleSided": true, "extensions": ["KHR_materials_emissive_strength": ["emissiveStrength": 4]]]
        let flat: [String: Any] = ["pbrMetallicRoughness": ["baseColorTexture": ["index": 0]], "extensions": ["KHR_materials_unlit": [String: Any]()]]
        let glb = GLB(parts: (0..<4).map { .square(material: $0) } + [.square(material: nil)], materials: [glass, leaf, lamp, flat], pictures: [clear],
                      extra: ["extensionsUsed": ["KHR_materials_emissive_strength", "KHR_materials_unlit"]])
        let model = try ModelData(glb.data())
        XCTAssertEqual(model.materials.map(\.cover), [.blended, .cutout, .opaque, .opaque, .opaque])
        XCTAssertEqual(model.materials[2].glow, SIMD3(4, 2, 0))
        XCTAssertEqual(model.materials.map(\.isTwoSided), [false, false, true, false, false])
        XCTAssertEqual(model.materials.map(\.isUnlit), [false, false, false, true, false])
        XCTAssertEqual(model.facts.maps.count, 1)
        // Its colors stay as they are where it's see-through; drawn the usual way, they'd be darker there. Only on iOS does a
        // completely clear point, as in the first column, lose its color before anyone can read it.
        let color = Paint.pixels(model.pictures[try XCTUnwrap(model.materials[3].colorMap)].image)
        XCTAssertLessThanOrEqual(color.indices.filter { $0 % 4 > 0 }.map { apart(color[$0], Pixel(200, 100, 50, 255)) }.max()!, 2)
        #if os(macOS)
        XCTAssertEqual(color[0], Pixel(200, 100, 50, 255))
        #endif
        let cover = Paint.pixels(model.pictures[try XCTUnwrap(model.materials[0].coverMap)].image)
        XCTAssertEqual(cover.prefix(4).map(\.x), [0, 80, 160, 240])
    }

    func testObjectsAreThoseInTheFile() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Desk", withExtension: "glb", subdirectory: "Models")), model = try ModelData(contentsOf: url)
        XCTAssertEqual(model.facts.objects.map { String(repeating: "-", count: $0.depth) + $0.name },
                       ["Scene", "-Desk", "--Legs", "---Leg 1", "---Leg 2", "---Leg 3", "---Leg 4", "-Lamp", "--Foot", "---Brass", "---Felt", "--Stem", "--Shade", "-Cup", "-Ball"])
        XCTAssertEqual(model.facts.objects.reduce(0) { $0 + $1.triangles }, model.facts.triangles)
        XCTAssertEqual(model.pieces.map(\.corners.count).reduce(0, +), model.facts.triangles * 3)
        // The four legs are one material's, one after the other, and each knows its place.
        let legs = model.pieces.filter { model.facts.objects[$0.object].name.hasPrefix("Leg ") }
        XCTAssertEqual(Set(legs.map(\.surface)).count, 1)
        XCTAssertEqual(legs.map { [$0.low.x < 0, $0.low.z < 0] }, [[true, false], [false, false], [false, true], [true, true]])
    }

    func testWrappersArentObjects() throws {
        // As Sketchfab writes them: wrapped three times, the name on the last wrapper, and a light that draws nothing.
        let nodes: [[String: Any]] = [["name": "Sketchfab_model", "children": [1]], ["name": "root", "children": [2]], ["name": "GLTF_SceneRootNode", "children": [3, 5, 6]],
                                      ["name": "Lens_1", "children": [4]], ["name": "Object_4", "mesh": 0], ["name": "Sun"], ["name": "Body", "mesh": 1]]
        let model = try ModelData(GLB(parts: [.square(material: nil), .square(material: nil)], nodes: nodes, roots: [0]).data())
        XCTAssertEqual(model.facts.objects.map(\.name), ["GLTF_SceneRootNode", "Lens_1", "Body"])
        XCTAssertEqual(model.facts.objects.map(\.inside), [nil, 0, 0])
    }

    func testFilesThatArentModels() throws {
        func problem(_ data: Data) -> ModelError? { do { _ = try ModelData(data); return nil } catch { return error as? ModelError } }
        XCTAssertEqual(problem(Data()), .unreadable)
        XCTAssertEqual(problem(Data("Not a model".utf8)), .unreadable)
        XCTAssertEqual(problem(GLB(parts: []).data()), .nothingToShow)
        var points = GLB.Part.square(material: nil); points.mode = 0
        XCTAssertEqual(problem(GLB(parts: [points]).data()), .nothingToShow)
        var broken = GLB.Part.square(material: nil); broken.indices = [0, 1, 99]
        XCTAssertEqual(problem(GLB(parts: [broken]).data()), .nothingToShow, "a corner that isn't there")
        let whole = GLB(parts: [.square(material: nil)]).data()
        for length in [5, 30, whole.count / 2, whole.count - 20] { XCTAssertNotNil(problem(whole.prefix(length)), "cut off after \(length) bytes") }
        XCTAssertThrowsError(try ModelData(contentsOf: URL(fileURLWithPath: "/nowhere.glb")))
        for error in [ModelError.unreadable, .needs("Draco compression"), .nothingToShow] { XCTAssertFalse(error.localizedDescription.isEmpty) }
    }

    func testAPictureThatCantBeReadIsCounted() throws {
        let material: [String: Any] = ["pbrMetallicRoughness": ["baseColorTexture": ["index": 0]]]
        let facts = try ModelData(GLB(parts: [.square()], materials: [material], pictures: [Data("nonsense".utf8)]).data()).facts
        XCTAssertEqual(facts.unreadableMaps, 1)
        XCTAssertTrue(facts.maps.isEmpty)
        XCTAssertTrue(facts.lines.contains { $0.name == "Unreadable maps" })
    }
}
#endif
