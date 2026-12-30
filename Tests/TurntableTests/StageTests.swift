#if canImport(RealityKit)
import XCTest
import simd
@testable import Turntable

/// Draws models and looks at what came out.
@available(iOS 18, macOS 15, *)
@MainActor final class StageTests: XCTestCase {
    private func opened(_ data: Data) async throws -> Stage {
        let model = try await Task.detached { try ModelData(data) }.value
        let stage = try await Stage(), figure = try await Figure(model)
        try await figure.addLayers()
        XCTAssertEqual(Set(figure.layers.keys), Set(model.facts.layers))
        stage.show(figure)
        return stage
    }

    /// Straight on, with a square 1 wide filling the picture.
    private func filled(_ layer: Layer, _ side: Orbit = Orbit(), half: Double = 0.5, light: Light = .soft) -> Stage.Look {
        .init(layer: layer, light: light, orbit: side, halfHeight: half)
    }

    private func textured(_ picture: CGImage, extra: [String: Any] = [:], paint: SIMD4<Float>? = nil) -> GLB {
        var material: [String: Any] = ["pbrMetallicRoughness": ["baseColorTexture": ["index": 0], "metallicFactor": 0]]
        for (key, value) in extra { material[key] = value }
        return GLB(parts: [.square(paint: paint)], materials: [material], pictures: [Paint.png(picture)])
    }

    func testTheColorLayerShowsTheFilesColors() async throws {
        // Every corner of what a screen can show, and a spread of what's in between.
        var colors = [Pixel(255, 0, 0, 255), Pixel(0, 255, 0, 255), Pixel(0, 0, 255, 255), Pixel(255, 255, 0, 255), Pixel(0, 255, 255, 255), Pixel(255, 0, 255, 255), Pixel(255, 255, 255, 255), Pixel(0, 0, 0, 255)]
        var seed: UInt32 = 7
        while colors.count < 64 { seed = seed &* 1_664_525 &+ 1_013_904_223; colors.append(Pixel(UInt8(seed >> 24), UInt8(seed >> 16 & 255), UInt8(seed >> 8 & 255), 255)) }
        let picture = Paint.image(256, 256) { colors[$1 / 32 * 8 + $0 / 32] }
        let stage = try await opened(textured(picture).data())
        for backdrop in Backdrop.allCases {
            var look = filled(.color); look.backdrop = backdrop
            let drawn = Paint.pixels(try await stage.picture(look, width: 512, height: 512))
            let worst = colors.indices.map { apart(drawn[($0 / 8 * 64 + 32) * 512 + $0 % 8 * 64 + 32], colors[$0]) }.max()!
            XCTAssertLessThanOrEqual(worst, 4, "of 255")
        }
    }

    func testBackdropsAreTheShadeTheySay() async throws {
        let stage = try await opened(GLB(parts: [.square(material: nil)]).data())
        for backdrop in Backdrop.allCases { for layer in [Layer.full, .normals] {
            var look = filled(layer, half: 5); look.backdrop = backdrop
            let corner = Paint.pixels(try await stage.picture(look, width: 64, height: 64))[0], shade = UInt8(backdrop.shade * 255 + 0.5)
            XCTAssertLessThanOrEqual(apart(corner, Pixel(shade, shade, shade, 255)), 3, "\(backdrop) behind \(layer)")
        } }
    }

    func testMapsLookAsTheyDoInAPictureViewer() async throws {
        let packed = Paint.image(256, 256) { x, y in Pixel(UInt8(y / 32 * 36), UInt8(x / 32 * 36), UInt8(255 - x / 32 * 36), 255) }
        let glb = GLB(parts: [.square()], materials: [["pbrMetallicRoughness": ["metallicRoughnessTexture": ["index": 0]], "occlusionTexture": ["index": 0]]], pictures: [Paint.png(packed)])
        let stage = try await opened(glb.data())
        for (layer, at) in [(Layer.roughness, { (i: Int) in (i, 3) }), (.metallic, { (i: Int) in (i, 3) }), (.occlusion, { (i: Int) in (3, i) })] {
            let drawn = Paint.pixels(try await stage.picture(filled(layer), width: 256, height: 256))
            for i in 0..<8 {
                let (x, y) = at(i), stored = layer == .metallic ? 255 - i * 36 : i * 36
                XCTAssertLessThanOrEqual(apart(drawn[(y * 32 + 16) * 256 + x * 32 + 16], Pixel(repeating: UInt8(stored))), 3, "\(layer) \(i)")
            }
        }
    }

    func testEachSideShowsTheModelsOwn() async throws {
        // A box with its front red, its own left side green, its back blue and its right side white. Its top is black.
        let faces: [(out: SIMD3<Float>, color: [Double])] = [([0, 0, 1], [1, 0, 0, 1]), ([1, 0, 0], [0, 1, 0, 1]), ([0, 0, -1], [0, 0, 1, 1]), ([-1, 0, 0], [1, 1, 1, 1]), ([0, 1, 0], [0, 0, 0, 1])]
        let parts = faces.enumerated().map { i, face in
            let up: SIMD3<Float> = face.out.y == 0 ? [0, 1, 0] : [0, 0, -1], across = simd_cross(up, face.out)
            return GLB.Part(positions: [-across - up, across - up, across + up, up - across].map { ($0 + face.out) / 2 }, normals: Array(repeating: face.out, count: 4), indices: [0, 1, 2, 0, 2, 3], material: i)
        }
        let stage = try await opened(GLB(parts: parts, materials: faces.map { ["pbrMetallicRoughness": ["baseColorFactor": $0.color]] }).data())
        func middle(_ orbit: Orbit) async throws -> Pixel { Paint.pixels(try await stage.picture(filled(.color, orbit, half: 1), width: 64, height: 64))[32 * 64 + 32] }
        for (side, color) in [(Side.front, Pixel(255, 0, 0, 255)), (.left, Pixel(0, 255, 0, 255)), (.back, Pixel(0, 0, 255, 255)), (.right, Pixel(255, 255, 255, 255))] {
            let seen = try await middle(side.orbit)
            XCTAssertLessThanOrEqual(apart(seen, color), 4, side.name)
        }
        let above = try await middle(Orbit(tilt: 88))
        XCTAssertLessThanOrEqual(apart(above, Pixel(0, 0, 0, 255)), 4, "tilted, its top comes into view")
        // Moved up and to the right by a quarter of the picture, a small box is where it should be.
        var moved = filled(.color, half: 2); moved.center = SIMD2(1, 1)
        let pixels = Paint.pixels(try await stage.picture(moved, width: 64, height: 64))
        XCTAssertLessThanOrEqual(apart(pixels[16 * 64 + 48], Pixel(255, 0, 0, 255)), 4)
        XCTAssertGreaterThan(apart(pixels[48 * 64 + 16], Pixel(255, 0, 0, 255)), 60)
    }

    func testNormalsPointTheRightWay() async throws {
        // A dome in the middle of a flat map: its top faces up and its right side to the right.
        let dome = Paint.image(256, 256) { x, y in
            let a = Double(x - 128) / 100, b = Double(128 - y) / 100, r = a * a + b * b
            guard r < 1 else { return Pixel(128, 128, 255, 255) }
            return Pixel(UInt8(127.5 + 127.5 * a), UInt8(127.5 + 127.5 * b), UInt8(127.5 + 127.5 * (1 - r).squareRoot()), 255)
        }
        let stage = try await opened(GLB(parts: [.square()], materials: [["normalTexture": ["index": 0]]], pictures: [Paint.png(dome)]).data())
        let seen = Paint.pixels(try await stage.picture(filled(.normals), width: 256, height: 256))
        XCTAssertLessThanOrEqual(apart(seen[4 * 256 + 4], Pixel(128, 128, 255, 255)), 3, "flat")
        XCTAssertLessThanOrEqual(apart(seen[53 * 256 + 128], Pixel(128, 223, 212, 255)), 8, "up")
        XCTAssertLessThanOrEqual(apart(seen[128 * 256 + 203], Pixel(223, 128, 212, 255)), 8, "right")
        // Light from above falls on the upper half in the finished look too.
        var look = filled(.full); look.light = .soft
        let lit = Paint.pixels(try await stage.picture(look, width: 256, height: 256))
        XCTAssertGreaterThan(Int(lit[60 * 256 + 128].x), Int(lit[196 * 256 + 128].x) + 20)
        // Turned, a flat surface faces the other way: toward the left of the screen when its left side comes into view.
        let plain = try await opened(GLB(parts: [.square(material: nil)]).data())
        let turned = Paint.pixels(try await plain.picture(filled(.normals, Orbit(turn: 45), half: 0.2), width: 64, height: 64))[32 * 64 + 32]
        XCTAssertLessThanOrEqual(apart(turned, Pixel(37, 128, 218, 255)), 4)
    }

    func testClayHasNothingOfTheLayerBefore() async throws {
        let bumps = Paint.image(64, 64) { x, y in Pixel(UInt8(128 + 100 * sin(Double(x))), UInt8(128 + 100 * sin(Double(y))), 200, 255) }
        let bumped = try await opened(GLB(parts: [.square()], materials: [["normalTexture": ["index": 0], "pbrMetallicRoughness": ["baseColorTexture": ["index": 0]]]], pictures: [Paint.png(bumps)]).data())
        let plain = try await opened(GLB(parts: [.square(material: nil)]).data())
        for layer in [Layer.full, .color, .normals, .uvs, .wireframe] { _ = try await bumped.picture(filled(layer), width: 64, height: 64) }
        let after = Paint.pixels(try await bumped.picture(filled(.clay, half: 0.3), width: 64, height: 64)), alone = Paint.pixels(try await plain.picture(filled(.clay, half: 0.3), width: 64, height: 64))
        XCTAssertLessThanOrEqual(zip(after, alone).map(apart).max()!, 2)
    }

    func testLayersDrawnTogetherStayApart() async throws {
        // Asked for all at once, as the strip does, every picture is of its own layer.
        let picture = Paint.image(8, 8) { _, _ in Pixel(250, 40, 10, 255) }
        let stage = try await opened(textured(picture).data())
        let paint = filled(.color), directions = filled(.normals)
        async let color = stage.picture(paint, width: 32, height: 32)
        async let normals = stage.picture(directions, width: 32, height: 32)
        async let again = stage.picture(paint, width: 32, height: 32)
        let seen = try await [color, normals, again].map { Paint.pixels($0)[16 * 32 + 16] }
        XCTAssertLessThanOrEqual(apart(seen[0], Pixel(250, 40, 10, 255)), 4)
        XCTAssertLessThanOrEqual(apart(seen[1], Pixel(128, 128, 255, 255)), 4)
        XCTAssertLessThanOrEqual(apart(seen[2], Pixel(250, 40, 10, 255)), 4)
    }

    func testPaintedPoints() async throws {
        let paint = SIMD4<Float>(0.5, 0.1, 0.02, 1), stage = try await opened(GLB(parts: [.square(material: nil, paint: paint)]).data())
        let seen = Paint.pixels(try await stage.picture(filled(.color), width: 64, height: 64))[32 * 64 + 32], own = Pixel(shown(0.5), shown(0.1), shown(0.02), 255)
        XCTAssertLessThanOrEqual(apart(seen, own), 4, "\(seen) for \(own)")
        let lit = Paint.pixels(try await stage.picture(filled(.full), width: 64, height: 64))[32 * 64 + 32]
        XCTAssertGreaterThan(Int(lit.x), Int(lit.y) + 40, "it's still that color in the light")
        // With a map as well, the two are multiplied.
        let half = try await opened(textured(Paint.image(8, 8) { _, _ in Pixel(188, 188, 188, 255) }, paint: paint).data())
        let both = Paint.pixels(try await half.picture(filled(.color), width: 64, height: 64))[32 * 64 + 32]
        XCTAssertLessThanOrEqual(apart(both, Pixel(shown(0.251), shown(0.0502), shown(0.01), 255)), 5)
    }

    func testObjectsGoInEveryLayer() async throws {
        // Two squares of one material side by side, 0.4 and 0.4 of the width, with a gap between them.
        let nodes: [[String: Any]] = [["mesh": 0, "name": "Left", "translation": [-0.75, 0, 0]], ["mesh": 1, "name": "Right", "translation": [0.75, 0, 0]]]
        let stage = try await opened(GLB(parts: [.square(), .square()], materials: [["pbrMetallicRoughness": ["baseColorFactor": [0.8, 0.1, 0.1, 1]]]], nodes: nodes).data()), figure = try XCTUnwrap(stage.figure)
        XCTAssertEqual(figure.facts.objects.map(\.name), ["Left", "Right"])
        let gray = UInt8(Backdrop.gray.shade * 255 + 0.5), backdrop = Pixel(gray, gray, gray, 255)
        /// Whether each of them is there.
        func seen(_ layer: Layer) async throws -> [Bool] {
            let pixels = Paint.pixels(try await stage.picture(filled(layer), width: 64, height: 64))
            return [13, 51].map { x in (28..<37).contains { y in apart(pixels[y * 64 + x], backdrop) > 6 } }
        }
        var showing = Showing(figure.facts.objects)
        for layer in figure.facts.layers { let all = try await seen(layer); XCTAssertEqual(all, [true, true], "\(layer)") }
        XCTAssertEqual(figure.drawn.parts, 1, "as one while both are there")
        showing.toggle(0)
        figure.show(showing)
        for layer in figure.facts.layers { let one = try await seen(layer); XCTAssertEqual(one, [false, true], "\(layer)") }
        XCTAssertEqual(figure.drawn.triangles, 2)
        // Only what's showing is found, and only where it is.
        let look = filled(.color)
        XCTAssertNil(stage.object(at: SIMD2(-0.3, 0), in: look, showing))
        XCTAssertEqual(stage.object(at: SIMD2(0.3, 0), in: look, showing), 1)
        XCTAssertNil(stage.object(at: SIMD2(0, 0), in: look, showing))
        XCTAssertNil(stage.object(at: SIMD2(-0.3, 0), in: filled(.color, Side.back.orbit), showing), "it has no back")
        // Fitted to the one, it's in the middle and fills the picture.
        figure.fit = try XCTUnwrap(figure.fit(to: showing))
        XCTAssertEqual(figure.fit.longest, 1, accuracy: 1e-6)
        let close = Paint.pixels(try await stage.picture(filled(.clay), width: 64, height: 64))
        XCTAssertGreaterThan(apart(close[5 * 64 + 5], backdrop), 6)
        XCTAssertEqual(stage.object(at: SIMD2(-0.4, 0.4), in: look, showing), 1)
        showing.everything()
        figure.show(showing)
        XCTAssertEqual(figure.drawn.triangles, 4)
        // Picked out, an object lights up through what's in front of it, and only while it's asked to.
        try await figure.pickOut { $0 == 1 }
        var lit = filled(.clay); let before = Paint.pixels(try await stage.picture(lit, width: 64, height: 64))[32 * 64 + 32]
        lit.glint = 1
        let glowing = Paint.pixels(try await stage.picture(lit, width: 64, height: 64))[32 * 64 + 32], after = Paint.pixels(try await stage.picture(filled(.clay), width: 64, height: 64))[32 * 64 + 32]
        XCTAssertGreaterThan(apart(glowing, before), 25)
        XCTAssertLessThanOrEqual(apart(after, before), 1)
    }

    func testObjectsOfASample() async throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Desk", withExtension: "glb", subdirectory: "Models"))
        let stage = try await opened(try Data(contentsOf: url)), figure = try XCTUnwrap(stage.figure), objects = figure.facts.objects
        var showing = Showing(objects), tiles = [CGImage]()
        func tile() async throws { let (half, center) = Framing(extent: figure.fit.extent, width: 420, height: 420).shot(.start); tiles.append(try await stage.picture(.init(halfHeight: half, center: center), width: 420, height: 420)) }
        try await tile()
        for name in ["Desk", "Lamp", "Shade", "Cup"] {
            showing.only(try XCTUnwrap(objects.first { $0.name == name }).id)
            figure.show(showing)
            figure.fit = try XCTUnwrap(figure.fit(to: showing))
            try await tile()
        }
        Paint.keep(Paint.sheet(tiles, columns: 5), "objects")
    }

    func testCutoutsAndGlass() async throws {
        // The left half is clear. Its color is green, which must not show anywhere.
        let leaf = Paint.image(64, 64, opacity: true) { x, _ in x < 32 ? Pixel(0, 255, 0, 0) : Pixel(200, 0, 0, 255) }
        for (mode, extra) in [("MASK", ["alphaMode": "MASK"]), ("BLEND", ["alphaMode": "BLEND"])] {
            let stage = try await opened(textured(leaf, extra: extra).data())
            for layer in [Layer.color, .full] {
                let seen = Paint.pixels(try await stage.picture(filled(layer), width: 64, height: 64)), gray = UInt8(Backdrop.gray.shade * 255 + 0.5)
                XCTAssertLessThanOrEqual(apart(seen[32 * 64 + 12], Pixel(gray, gray, gray, 255)), 4, "\(mode) \(layer)")
                XCTAssertGreaterThan(Int(seen[32 * 64 + 52].x), Int(seen[32 * 64 + 52].y) + 80, "\(mode) \(layer)")
            }
        }
        // Without either, a file means its colors to be opaque.
        let solid = try await opened(textured(Paint.image(8, 8, opacity: true) { _, _ in Pixel(20, 200, 90, 100) }).data())
        let seen = Paint.pixels(try await solid.picture(filled(.color), width: 64, height: 64))[32 * 64 + 12]
        XCTAssertLessThanOrEqual(apart(seen, Pixel(20, 200, 90, 255)), 4)
    }

    func testEveryLayerOfASampleModel() async throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "BoomBox", withExtension: "glb", subdirectory: "Models"))
        let stage = try await opened(try Data(contentsOf: url)), figure = try XCTUnwrap(stage.figure)
        XCTAssertEqual(figure.facts.layers, Layer.allCases)
        let framing = Framing(extent: figure.fit.extent, width: 420, height: 420), (half, center) = framing.shot(.start)
        var tiles = [CGImage]()
        for layer in Layer.allCases { tiles.append(try await stage.picture(.init(layer: layer, halfHeight: half, center: center), width: 420, height: 420)) }
        Paint.keep(Paint.sheet(tiles, columns: 5), "layers")
        for (i, tile) in tiles.enumerated() { for other in tiles[..<i] {
            XCTAssertGreaterThan(zip(Paint.pixels(tile), Paint.pixels(other)).filter { apart($0, $1) > 12 }.count, 1500, "\(Layer.allCases[i]) looks like another layer")
        } }
        var rooms = [CGImage]()
        for light in Light.allCases { for layer in [Layer.full, .clay] { rooms.append(try await stage.picture(.init(layer: layer, light: light, halfHeight: half, center: center), width: 420, height: 420)) } }
        for side in Side.allCases { rooms.append(try await stage.picture(.init(orbit: side.orbit, halfHeight: half, center: center), width: 420, height: 420)) }
        for backdrop in [Backdrop.dark, .light] { rooms.append(try await stage.picture(.init(backdrop: backdrop, halfHeight: half, center: center), width: 420, height: 420)) }
        Paint.keep(Paint.sheet(rooms, columns: 6), "lights")
        let portrait = try await stage.portrait(width: 300, height: 400)
        XCTAssertEqual([portrait.width, portrait.height], [300, 400])
        Paint.keep(portrait, "portrait")
    }

    func testAModelOf700000Triangles() async throws {
        let color = Paint.png(Paint.image(4096, 4096) { x, y in Pixel(UInt8(x >> 4), UInt8(y >> 4), (x / 64 + y / 64) % 2 == 0 ? 200 : 60, 255) })
        let file = await Task.detached { GLB(parts: [.ball(triangles: 700_000, waves: 9)], materials: [["pbrMetallicRoughness": ["baseColorTexture": ["index": 0], "metallicFactor": 0]]], pictures: [color]).data() }.value
        func seconds(_ since: ContinuousClock.Instant) -> Double { Double((ContinuousClock.now - since) / .milliseconds(1)) / 1000 }
        let hold = Hold(), watch = Task { await hold.watch() }, start = ContinuousClock.now
        let data = try await Task.detached { try ModelData(file) }.value, read = seconds(start)
        let stage = try await Stage(), figure = try await Figure(data), made = seconds(start)
        stage.show(figure)
        let framing = Framing(extent: figure.fit.extent, width: 402, height: 874), (half, center) = framing.shot(.start)
        _ = try await stage.picture(.init(halfHeight: half, center: center), width: 1206, height: 2622)
        let shown = seconds(start)
        try await figure.addLayers()
        let all = seconds(start)
        watch.cancel()
        let small = Framing(extent: figure.fit.extent, width: 66, height: 74), strip = ContinuousClock.now
        var tiles = [CGImage]()
        for layer in figure.facts.layers { tiles.append(try await stage.picture(.init(layer: layer, halfHeight: small.halfHeight), width: 198, height: 222)) }
        print(String(format: "A %.0f MB file of %d triangles: read in %.2f s, ready in %.2f, on screen in %.2f, all layers in %.2f; main thread held at most %.0f ms; %d previews in %.0f ms",
                     Double(file.count) / 1e6, data.facts.triangles, read, made, shown, all, hold.longest * 1000, tiles.count, seconds(strip) * 1000))
        Paint.keep(Paint.sheet(tiles, columns: tiles.count), "previews")
        XCTAssertEqual(data.facts.triangles, 698_562, accuracy: 3000)
        XCTAssertLessThan(all, 60)
    }

    /// How long the main thread is kept from doing anything else, which is what a frozen screen is.
    @MainActor private final class Hold {
        private(set) var longest = 0.0

        func watch() async {
            var last = ContinuousClock.now
            while !Task.isCancelled {
                longest = max(longest, Double((ContinuousClock.now - last) / .milliseconds(1)) / 1000)
                last = .now
                try? await Task.sleep(for: .milliseconds(2))
            }
        }
    }
}
#endif
