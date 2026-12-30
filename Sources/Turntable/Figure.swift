#if canImport(RealityKit)
import CoreText
import Foundation
import Metal
import RealityKit

#if canImport(UIKit)
import UIKit
private typealias PlatformColor = UIColor
#else
import AppKit
private typealias PlatformColor = NSColor
#endif

/// A model as RealityKit draws it: one copy for each layer, all sharing the same mesh, with one of them showing.
///
/// Changing the materials of a single copy would be simpler, but RealityKit then keeps a texture of the old material that
/// the new one has none of. Clay, after a layer with a normal map, came out with its bumps (seen on macOS 27.3).
@available(iOS 18, macOS 15, *)
@MainActor final class Figure {
    let facts: ModelFacts
    let thumbnails: [Int: CGImage]
    /// Holds the layers, centered and with their longest side 1.
    let root = Entity()
    /// Width, height and depth at that size.
    let extent: SIMD3<Double>
    private(set) var layers: [Layer: Entity] = [:]

    private var data: ModelData
    private let mesh: MeshResource
    /// The mesh's painted part, which needs its own to carry the paint, and the rest.
    private let painted: MeshResource?, unpainted: MeshResource?
    private let paintedMaterials: [Int], unpaintedMaterials: [Int]
    private var textures: [Int: TextureResource] = [:]
    private var white: TextureResource?, flat: TextureResource?
    private var lines: [ModelEntity] = []

    /// Makes the finished look, which is what a model opens with. `addLayers` makes the rest.
    init(_ data: ModelData) async throws {
        self.data = data
        facts = data.facts
        thumbnails = data.thumbnails
        let longest = max(data.facts.size.max(), .leastNormalMagnitude)
        extent = SIMD3<Double>(data.facts.size / longest)
        root.scale = SIMD3(repeating: 1 / longest)
        root.position = -data.center / longest

        let with = data.surfaces.filter { !$0.paint.isEmpty }, without = data.surfaces.filter { $0.paint.isEmpty }
        paintedMaterials = with.map(\.material)
        unpaintedMaterials = without.map(\.material)
        mesh = try await Self.mesh(data.surfaces)
        painted = with.isEmpty ? nil : try await Self.paintedMesh(with)
        unpainted = with.isEmpty ? mesh : without.isEmpty ? nil : try await Self.mesh(without)
        try await add(.full, unpainted: { try await self.finished($0) }, painted: { try await self.paint($0, lit: true) })
    }

    func addLayers() async throws {
        for layer in facts.layers where layer != .full {
            try Task.checkCancellation()
            switch layer {
            case .full: break
            case .clay: add(.clay) { Self.clay(twoSided: $0.isTwoSided) }
            case .color: try await add(.color, unpainted: { try await self.color($0) }, painted: { try await self.paint($0, lit: false) })
            case .normals: try await add(.normals) { try await self.normals($0) }
            case .roughness: try await add(.roughness) { try await self.channel($0.surfaceMap, SIMD4(0, 1, 0, 0), $0.roughness, $0) }
            case .metallic: try await add(.metallic) { try await self.channel($0.surfaceMap, SIMD4(0, 0, 1, 0), $0.metallic, $0) }
            case .occlusion: try await add(.occlusion) { try await self.channel($0.occlusionMap, SIMD4(1, 0, 0, 0), 1, $0) }
            case .glow: try await add(.glow) { try await self.glow($0) }
            case .wireframe: try await addWireframe()
            case .uvs: try await addPlaces()
            }
        }
        data.unload()
    }

    // MARK: - Layers

    private func add(_ layer: Layer, _ made: Entity) {
        made.name = layer.rawValue
        made.isEnabled = false
        root.addChild(made)
        layers[layer] = made
    }

    private func add(_ layer: Layer, _ make: (ModelData.Material) throws -> any Material) rethrows {
        add(layer, ModelEntity(mesh: mesh, materials: try data.surfaces.map { try make(data.materials[$0.material]) }))
    }

    private func add(_ layer: Layer, _ make: (ModelData.Material) async throws -> any Material) async throws {
        var materials = [any Material]()
        for surface in data.surfaces { materials.append(try await make(data.materials[surface.material])) }
        add(layer, ModelEntity(mesh: mesh, materials: materials))
    }

    private func add(_ layer: Layer, unpainted make: @escaping (ModelData.Material) async throws -> any Material,
                     painted makePainted: @escaping (ModelData.Material) async throws -> any Material) async throws {
        let both = Entity()
        for (mesh, which, make) in [(unpainted, unpaintedMaterials, make), (painted, paintedMaterials, makePainted)] {
            guard let mesh else { continue }
            var materials = [any Material]()
            for material in which { materials.append(try await make(data.materials[material])) }
            both.addChild(ModelEntity(mesh: mesh, materials: materials))
        }
        add(layer, both)
    }

    private func addWireframe() async throws {
        var under = UnlitMaterial(color: PlatformColor(white: 0.17, alpha: 1))
        under.faceCulling = .none
        let both = Entity()
        both.addChild(ModelEntity(mesh: mesh, materials: data.surfaces.map { _ in under }))
        var drawn = try await Self.compiled(Graph.lines)
        try drawn.setParameter(name: "lift", value: .float(facts.size.max() * 0.0008))
        drawn.triangleFillMode = .lines
        drawn.faceCulling = .none
        let mesh = ModelEntity(mesh: mesh, materials: data.surfaces.map { _ in drawn })
        both.addChild(mesh)
        lines = [mesh]
        add(.wireframe, both)
        setLines(1)
    }

    /// Lines closer together than a pixel would fill the model with their color. They fade into it instead, and come out as
    /// it's zoomed in on. `strength` runs from 0 to 1.
    func setLines(_ strength: Float) {
        let under = SIMD3<Float>(repeating: 0.024), line = SIMD3<Float>(1, 0.46, 0.085)
        let mixed = under + (line - under) * max(0, min(1, strength))
        for entity in lines {
            guard var materials = entity.model?.materials as? [ShaderGraphMaterial] else { continue }
            for i in materials.indices { try? materials[i].setParameter(name: "tint", value: .color(Self.light(mixed))) }
            entity.model?.materials = materials
        }
    }

    private func addPlaces() async throws {
        let picture = await Task.detached { Self.checker() }.value
        let texture = try await TextureResource(image: picture, options: .init(semantic: .color, compression: .none))
        add(.uvs) { _ in
            var material = UnlitMaterial()
            material.color = .init(tint: .white, texture: Self.sampled(texture, repeats: true))
            material.faceCulling = .none
            return material
        }
    }

    // MARK: - Materials

    private func finished(_ from: ModelData.Material) async throws -> any Material {
        if from.isUnlit {
            // Shown through the tone curve like everything on this layer, so it has to allow for it.
            return try await color(from, toneMapped: true)
        }
        var made = PhysicallyBasedMaterial()
        made.baseColor = .init(tint: Self.tint(from.color), texture: try await texture(from.colorMap).map { Self.sampled($0, repeats: from.repeats) })
        made.roughness = .init(scale: from.roughness, texture: try await texture(from.surfaceMap).map { Self.sampled($0, .green, repeats: from.repeats) })
        made.metallic = .init(scale: from.metallic, texture: try await texture(from.surfaceMap).map { Self.sampled($0, .blue, repeats: from.repeats) })
        made.normal = .init(texture: try await texture(from.normalMap).map { Self.sampled($0, repeats: from.repeats) })
        made.ambientOcclusion = .init(texture: try await texture(from.occlusionMap).map { Self.sampled($0, .red, repeats: from.repeats) })
        let brightest = from.glow.max()
        if brightest > 0 {
            // RealityKit adds a color to a map where glTF multiplies them, so with a map the color is black. A tint on the map
            // is lost, but not how bright it is.
            let map = try await texture(from.glowMap).map { Self.sampled($0, repeats: from.repeats) }
            made.emissiveColor = .init(color: map == nil ? Self.tint(from.glow / brightest) : .black, texture: map)
            made.emissiveIntensity = brightest
        }
        made.faceCulling = from.isTwoSided ? .none : .back
        switch from.cover {
        case .opaque: break
        case .cutout: made.opacityThreshold = 0.5
        case .blended:
            let cover = try await texture(from.coverMap).map { Self.sampled($0, .red, repeats: from.repeats) }
            made.blending = .transparent(opacity: .init(scale: from.color.w, texture: cover))
            // Where there's nothing, nothing reflects either.
            made.specular = .init(scale: made.specular.scale * from.color.w, texture: cover)
        }
        return made
    }

    private static func clay(twoSided: Bool) -> any Material {
        var made = PhysicallyBasedMaterial()
        made.baseColor = .init(tint: PlatformColor(red: 0.71, green: 0.68, blue: 0.64, alpha: 1))
        made.roughness = 0.65
        made.metallic = 0.0
        made.faceCulling = twoSided ? .none : .back
        return made
    }

    private func color(_ from: ModelData.Material, toneMapped: Bool = false) async throws -> any Material {
        var made = UnlitMaterial(applyPostProcessToneMap: !toneMapped)
        made.color = .init(tint: Self.tint(from.color), texture: try await texture(from.colorMap).map { Self.sampled($0, repeats: from.repeats) })
        made.faceCulling = from.isTwoSided ? .none : .back
        switch from.cover {
        case .opaque: break
        case .cutout: made.opacityThreshold = 0.5
        case .blended: made.blending = .transparent(opacity: .init(scale: from.color.w, texture: try await texture(from.coverMap).map { Self.sampled($0, .red, repeats: from.repeats) }))
        }
        return made
    }

    private func glow(_ from: ModelData.Material) async throws -> any Material {
        var made = UnlitMaterial()
        made.color = .init(tint: Self.tint(from.glow / max(1, from.glow.max())), texture: try await texture(from.glowMap).map { Self.sampled($0, repeats: from.repeats) })
        made.faceCulling = from.isTwoSided ? .none : .back
        return made
    }

    private func normals(_ from: ModelData.Material) async throws -> any Material {
        var made = try await Self.compiled(Graph.normals(repeats: from.repeats))
        let map = if let own = try await texture(from.normalMap) { own } else { try await flatNormals() }
        try made.setParameter(name: "map", value: .textureResource(map))
        try made.setParameter(name: "strength", value: .float(from.normalStrength))
        made.faceCulling = from.isTwoSided ? .none : .back
        return made
    }

    private func channel(_ map: Int?, _ pick: SIMD4<Float>, _ scale: Float, _ from: ModelData.Material) async throws -> any Material {
        var made = try await Self.compiled(Graph.channel(repeats: from.repeats))
        let map = if let own = try await texture(map) { own } else { try await whiteMap() }
        try made.setParameter(name: "map", value: .textureResource(map))
        try made.setParameter(name: "pick", value: .simd4Float(pick))
        try made.setParameter(name: "scale", value: .float(scale))
        made.faceCulling = from.isTwoSided ? .none : .back
        return made
    }

    private func paint(_ from: ModelData.Material, lit: Bool) async throws -> any Material {
        let isLit = lit && !from.isUnlit
        var made = try await Self.compiled(isLit ? Graph.litPaint(repeats: from.repeats) : Graph.paint(repeats: from.repeats))
        let map = if let own = try await texture(from.colorMap) { own } else { try await whiteMap() }
        try made.setParameter(name: "map", value: .textureResource(map))
        try made.setParameter(name: "tint", value: .color(Self.light(SIMD3(from.color.x, from.color.y, from.color.z))))
        if isLit {
            let surface = if let own = try await texture(from.surfaceMap) { own } else { try await whiteMap() }
            try made.setParameter(name: "surface", value: .textureResource(surface))
            try made.setParameter(name: "roughness", value: .float(from.roughness))
            try made.setParameter(name: "metallic", value: .float(from.metallic))
        }
        made.faceCulling = from.isTwoSided ? .none : .back
        return made
    }

    private static var graphs: [String: ShaderGraphMaterial] = [:]

    /// Compiling takes a moment the first time, so each graph is kept.
    private static func compiled(_ graph: String) async throws -> ShaderGraphMaterial {
        if let known = graphs[graph] { return known }
        let made = try await ShaderGraphMaterial(named: "/Root/Graph", from: Data(graph.utf8))
        graphs[graph] = made
        return made
    }

    // MARK: - Textures

    private func texture(_ number: Int?) async throws -> TextureResource? {
        guard let number else { return nil }
        if let known = textures[number] { return known }
        let picture = data.pictures[number]
        let semantic: TextureResource.Semantic = switch picture.role {
        case .color, .cutout: .color
        case .cover, .data: .raw
        case .normals: .normal
        }
        // Uncompressed: compressing would save memory but change the colors.
        let made = try await TextureResource(image: picture.image, options: .init(semantic: semantic, compression: .none))
        textures[number] = made
        return made
    }

    private func whiteMap() async throws -> TextureResource {
        if let white { return white }
        let made = try await Self.dot(red: 1, green: 1, blue: 1, .raw)
        white = made
        return made
    }

    private func flatNormals() async throws -> TextureResource {
        if let flat { return flat }
        let made = try await Self.dot(red: 128 / 255, green: 128 / 255, blue: 1, .normal)
        flat = made
        return made
    }

    private static func dot(red: CGFloat, green: CGFloat, blue: CGFloat, _ semantic: TextureResource.Semantic) async throws -> TextureResource {
        let context = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        return try await TextureResource(image: context.makeImage()!, options: .init(semantic: semantic, compression: .none))
    }

    /// With `channel`, a texture whose red is that channel, which is where RealityKit looks for a single value.
    private static func sampled(_ texture: TextureResource, _ channel: MTLTextureSwizzle? = nil, repeats: Bool) -> MaterialParameters.Texture {
        let how = MTLSamplerDescriptor()
        how.minFilter = .linear; how.magFilter = .linear; how.mipFilter = .linear
        how.sAddressMode = repeats ? .repeat : .clampToEdge; how.tAddressMode = how.sAddressMode
        how.maxAnisotropy = 8
        var made = MaterialParameters.Texture(texture, sampler: .init(how))
        if let channel { made.swizzle = .init(red: channel, green: channel, blue: channel, alpha: .one) }
        return made
    }

    /// Color factors in a file are amounts of light, not of paint on a screen.
    private static func light(_ linear: SIMD3<Float>) -> CGColor {
        CGColor(colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!, components: [CGFloat(linear.x), CGFloat(linear.y), CGFloat(linear.z), 1])!
    }

    private static func tint(_ linear: SIMD4<Float>) -> PlatformColor { tint(SIMD3(linear.x, linear.y, linear.z)) }

    private static func tint(_ linear: SIMD3<Float>) -> PlatformColor {
        #if canImport(UIKit)
        return UIColor(cgColor: light(linear))
        #else
        return NSColor(cgColor: light(linear)) ?? .white
        #endif
    }

    /// Numbered squares whose color says where on the maps they are.
    private nonisolated static func checker() -> CGImage {
        let side = 1024, cells = 16, cell = side / cells
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        for row in 0..<cells { for column in 0..<cells {
            let hue = Double(column) / Double(cells), light = 0.35 + 0.6 * Double(cells - row) / Double(cells), dim = (row + column) % 2 == 0 ? 1.0 : 0.62
            func part(_ shift: Double) -> CGFloat { (0.62 + 0.38 * cos((hue + shift) * 2 * .pi)) * light * dim }
            context.setFillColor(CGColor(srgbRed: part(0), green: part(-1.0 / 3), blue: part(-2.0 / 3), alpha: 1))
            let square = CGRect(x: column * cell, y: side - (row + 1) * cell, width: cell, height: cell)
            context.fill(square)
            let words = NSAttributedString(string: "\(UnicodeScalar(UInt8(65 + column)))\(row + 1)", attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica-Bold" as CFString, 22, nil),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: dim < 1 ? 1 : 0, alpha: 0.75),
            ])
            let line = CTLineCreateWithAttributedString(words), size = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
            context.textPosition = CGPoint(x: square.midX - size.width / 2, y: square.midY - 8)
            CTLineDraw(line, context)
        } }
        return context.makeImage()!
    }

    // MARK: - Meshes

    private nonisolated static func mesh(_ surfaces: [ModelData.Surface]) async throws -> MeshResource {
        try await MeshResource(from: surfaces.enumerated().map { index, surface in
            var made = MeshDescriptor(name: "Surface \(index)")
            made.positions = MeshBuffers.Positions(surface.positions)
            made.normals = MeshBuffers.Normals(surface.normals)
            made.textureCoordinates = MeshBuffers.TextureCoordinates(surface.places)
            if !surface.tangents.isEmpty {
                made.tangents = MeshBuffers.Tangents(surface.tangents.map { SIMD3($0.x, $0.y, $0.z) })
                made.bitangents = MeshBuffers.Tangents(zip(surface.normals, surface.tangents).map { simd_cross($0, SIMD3($1.x, $1.y, $1.z)) * $1.w })
            }
            made.primitives = .triangles(surface.triangles)
            made.materials = .allFaces(UInt32(index))
            return made
        })
    }

    /// Descriptions of a mesh have no room for painted points, but a low-level mesh does.
    private static func paintedMesh(_ surfaces: [ModelData.Surface]) async throws -> MeshResource {
        struct Point { var position: SIMD3<Float>, normal: SIMD3<Float>, paint: SIMD4<Float>, place: SIMD2<Float> }
        let (points, corners, parts) = await Task.detached {
            var points = [Point](), corners = [UInt32](), parts = [LowLevelMesh.Part]()
            // RealityKit's own colors are Display P3, and it takes these as they come.
            let wide = simd_float3x3(SIMD3(0.8224620, 0.0331942, 0.0170826), SIMD3(0.1775380, 0.9668058, 0.0723974), SIMD3(0, 0, 0.9105199))
            for (index, surface) in surfaces.enumerated() {
                let first = UInt32(points.count), start = corners.count
                var low = SIMD3<Float>(repeating: .infinity), high = -low
                for i in surface.positions.indices {
                    let paint = surface.paint[i], color = wide * SIMD3(paint.x, paint.y, paint.z)
                    points.append(Point(position: surface.positions[i], normal: surface.normals[i], paint: SIMD4(color, paint.w), place: surface.places[i]))
                    low = simd_min(low, surface.positions[i]); high = simd_max(high, surface.positions[i])
                }
                corners.append(contentsOf: surface.triangles.map { $0 + first })
                parts.append(.init(indexOffset: start * 4, indexCount: surface.triangles.count, topology: .triangle, materialIndex: index,
                                   bounds: BoundingBox(min: low, max: high)))
            }
            return (points, corners, parts)
        }.value
        let mesh = try LowLevelMesh(descriptor: .init(
            vertexCapacity: points.count,
            vertexAttributes: [
                .init(semantic: .position, format: .float3, offset: MemoryLayout<Point>.offset(of: \.position)!),
                .init(semantic: .normal, format: .float3, offset: MemoryLayout<Point>.offset(of: \.normal)!),
                .init(semantic: .color, format: .float4, offset: MemoryLayout<Point>.offset(of: \.paint)!),
                .init(semantic: .uv0, format: .float2, offset: MemoryLayout<Point>.offset(of: \.place)!),
            ],
            vertexLayouts: [.init(bufferIndex: 0, bufferStride: MemoryLayout<Point>.stride)],
            indexCapacity: corners.count, indexType: .uint32))
        points.withUnsafeBytes { from in mesh.replaceUnsafeMutableBytes(bufferIndex: 0) { $0.copyMemory(from: from) } }
        corners.withUnsafeBytes { from in mesh.replaceUnsafeMutableIndices { $0.copyMemory(from: from) } }
        mesh.parts.replaceAll(parts)
        return try await MeshResource(from: mesh)
    }
}
#endif
