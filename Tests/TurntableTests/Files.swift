#if canImport(RealityKit)
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import simd

typealias Pixel = SIMD4<UInt8>

/// Writes GLB files small enough to know every point of.
struct GLB {
    struct Part {
        var positions: [SIMD3<Float>]
        var normals: [SIMD3<Float>]?
        /// As glTF has them: down from the top of the map.
        var places: [SIMD2<Float>]?
        var paint: [SIMD4<Float>]?
        var indices: [UInt32]?
        var shortIndices = false
        /// 4 is triangles, 5 a strip and 6 a fan.
        var mode = 4
        var material: Int?
        var joints: [SIMD4<UInt8>]?, weights: [SIMD4<Float>]?
    }

    var parts: [Part] = []
    var materials: [[String: Any]] = []
    var pictures: [Data] = []
    /// One for each part when empty.
    var nodes: [[String: Any]] = []
    var roots: [Int]?
    var extra: [String: Any] = [:]
    var bindings: [simd_float4x4] = []

    func data() -> Data {
        var body = Data(), views: [[String: Any]] = [], accessors: [[String: Any]] = []
        func add(_ bytes: Data) -> Int {
            views.append(["buffer": 0, "byteOffset": body.count, "byteLength": bytes.count])
            body.append(bytes)
            while body.count % 4 != 0 { body.append(0) }
            return views.count - 1
        }
        func floats(_ numbers: [Float], _ kind: String, _ width: Int, bounds: Bool = false) -> Int {
            var about: [String: Any] = ["bufferView": add(numbers.withUnsafeBytes { Data($0) }), "componentType": 5126, "count": numbers.count / width, "type": kind]
            if bounds {
                about["min"] = (0..<width).map { k in stride(from: k, to: numbers.count, by: width).map { Double(numbers[$0]) }.min()! }
                about["max"] = (0..<width).map { k in stride(from: k, to: numbers.count, by: width).map { Double(numbers[$0]) }.max()! }
            }
            accessors.append(about)
            return accessors.count - 1
        }
        let primitives = parts.map { part -> [String: Any] in
            var attributes = ["POSITION": floats(part.positions.flatMap { [$0.x, $0.y, $0.z] }, "VEC3", 3, bounds: true)]
            if let n = part.normals { attributes["NORMAL"] = floats(n.flatMap { [$0.x, $0.y, $0.z] }, "VEC3", 3) }
            if let p = part.places { attributes["TEXCOORD_0"] = floats(p.flatMap { [$0.x, $0.y] }, "VEC2", 2) }
            if let c = part.paint { attributes["COLOR_0"] = floats(c.flatMap { [$0.x, $0.y, $0.z, $0.w] }, "VEC4", 4) }
            if let w = part.weights { attributes["WEIGHTS_0"] = floats(w.flatMap { [$0.x, $0.y, $0.z, $0.w] }, "VEC4", 4) }
            if let j = part.joints {
                accessors.append(["bufferView": add(Data(j.flatMap { [$0.x, $0.y, $0.z, $0.w] })), "componentType": 5121, "count": j.count, "type": "VEC4"])
                attributes["JOINTS_0"] = accessors.count - 1
            }
            var made: [String: Any] = ["attributes": attributes, "mode": part.mode]
            if let i = part.indices {
                let bytes = part.shortIndices ? i.map(UInt16.init).withUnsafeBytes { Data($0) } : i.withUnsafeBytes { Data($0) }
                accessors.append(["bufferView": add(bytes), "componentType": part.shortIndices ? 5123 : 5125, "count": i.count, "type": "SCALAR"])
                made["indices"] = accessors.count - 1
            }
            if let m = part.material { made["material"] = m }
            return made
        }
        var json: [String: Any] = extra
        if !bindings.isEmpty {
            let all = bindings.flatMap { m in [m.columns.0, m.columns.1, m.columns.2, m.columns.3].flatMap { [$0.x, $0.y, $0.z, $0.w] } }
            var skin = (extra["skins"] as! [[String: Any]])[0]
            skin["inverseBindMatrices"] = floats(all, "MAT4", 16)
            json["skins"] = [skin]
        }
        let images = pictures.map { ["bufferView": add($0), "mimeType": "image/png"] as [String: Any] }
        json["asset"] = ["version": "2.0", "generator": "Turntable tests"]
        json["meshes"] = primitives.map { ["primitives": [$0]] }
        let nodes = nodes.isEmpty ? parts.indices.map { ["mesh": $0] } : nodes
        json["nodes"] = nodes
        json["scenes"] = [["nodes": roots ?? Array(nodes.indices)]]
        json["scene"] = 0
        json["bufferViews"] = views
        json["accessors"] = accessors
        if !materials.isEmpty { json["materials"] = materials }
        if !images.isEmpty {
            json["images"] = images
            json["textures"] = images.indices.map { ["source": $0, "sampler": 0] }
            json["samplers"] = [["magFilter": 9729, "minFilter": 9729, "wrapS": 33071, "wrapT": 33071]]
        }
        json["buffers"] = [["byteLength": body.count]]
        var head = try! JSONSerialization.data(withJSONObject: json)
        while head.count % 4 != 0 { head.append(0x20) }
        func word(_ n: Int) -> Data { withUnsafeBytes(of: UInt32(n).littleEndian) { Data($0) } }
        return Data("glTF".utf8) + word(2) + word(28 + head.count + body.count) + word(head.count) + Data("JSON".utf8) + head + word(body.count) + Data("BIN\0".utf8) + body
    }
}

extension GLB.Part {
    /// A flat square 1 wide that faces the viewer, with a map over all of it.
    static func square(material: Int? = 0, paint: SIMD4<Float>? = nil) -> GLB.Part {
        GLB.Part(positions: [SIMD3(-0.5, -0.5, 0), SIMD3(0.5, -0.5, 0), SIMD3(0.5, 0.5, 0), SIMD3(-0.5, 0.5, 0)], normals: Array(repeating: SIMD3(0, 0, 1), count: 4),
             places: [SIMD2(0, 1), SIMD2(1, 1), SIMD2(1, 0), SIMD2(0, 0)], paint: paint.map { Array(repeating: $0, count: 4) }, indices: [0, 1, 2, 0, 2, 3], material: material)
    }

    /// A ball with a dent for every wave, of about `triangles` triangles.
    static func ball(triangles: Int, waves: Float = 0) -> GLB.Part {
        let n = Int((Double(triangles) / 2).squareRoot()) + 1
        var part = GLB.Part(positions: [], normals: [], places: [], indices: [], material: 0)
        for y in 0..<n { for x in 0..<n {
            let u = Float(x) / Float(n - 1), v = Float(y) / Float(n - 1), a = u * 2 * .pi, b = v * .pi, r = 0.5 * (1 + 0.05 * sin(waves * a) * sin(waves * b))
            let out = SIMD3(sin(b) * sin(a), cos(b), sin(b) * cos(a))
            part.positions.append(out * r); part.normals!.append(out); part.places!.append(SIMD2(u, v))
        } }
        part.indices!.reserveCapacity((n - 1) * (n - 1) * 6)
        for y in 0..<(n - 1) { for x in 0..<(n - 1) {
            let i = UInt32(y * n + x), k = UInt32(n)
            part.indices!.append(contentsOf: [i, i + k, i + 1, i + 1, i + k, i + k + 1])
        } }
        return part
    }
}

enum Paint {
    static func image(_ width: Int, _ height: Int, opacity: Bool = false, _ color: (Int, Int) -> Pixel) -> CGImage {
        var all = [Pixel]()
        all.reserveCapacity(width * height)
        for y in 0..<height { for x in 0..<width { all.append(color(x, y)) } }
        let info = opacity ? CGImageAlphaInfo.last : .noneSkipLast
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: info.rawValue), provider: CGDataProvider(data: all.withUnsafeBytes { Data($0) } as CFData)!,
                       decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    static func png(_ image: CGImage) -> Data {
        let data = NSMutableData(), to = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(to, image, nil)
        CGImageDestinationFinalize(to)
        return data as Data
    }

    /// The colors a picture shows, as the numbers an sRGB file would have for them.
    static func pixels(_ image: CGImage) -> [Pixel] {
        var all = [Pixel](repeating: .zero, count: image.width * image.height)
        all.withUnsafeMutableBytes {
            let context = CGContext(data: $0.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return all
    }

    /// Several pictures side by side, for someone to look at.
    static func sheet(_ tiles: [CGImage], columns: Int) -> CGImage {
        let w = tiles[0].width, h = tiles[0].height, rows = (tiles.count + columns - 1) / columns
        let context = CGContext(data: nil, width: w * columns, height: h * rows, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        for (i, tile) in tiles.enumerated() { context.draw(tile, in: CGRect(x: i % columns * w, y: (rows - 1 - i / columns) * h, width: w, height: h)) }
        return context.makeImage()!
    }

    /// Kept only when the tests are run with a folder to keep them in.
    static func keep(_ image: CGImage, _ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["TURNTABLE_SHOTS_DIR"] else { return }
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try? png(image).write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }
}

func apart(_ a: Pixel, _ b: Pixel) -> Int { max(abs(Int(a.x) - Int(b.x)), abs(Int(a.y) - Int(b.y)), abs(Int(a.z) - Int(b.z))) }

/// How the screen shows an amount of light.
func shown(_ light: Float) -> UInt8 { UInt8(max(0, min(1, light <= 0.0031308 ? light * 12.92 : 1.055 * pow(light, 1 / 2.4) - 0.055)) * 255 + 0.5) }
#endif
