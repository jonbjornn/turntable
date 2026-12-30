#if canImport(RealityKit)
import Accelerate
import CoreGraphics
import Foundation
import GLTFKit2
import ImageIO
import simd

/// Why a file can't be shown, in words for the screen.
public enum ModelError: LocalizedError, Equatable, Sendable {
    case unreadable
    case needs(String)
    case nothingToShow

    public var errorDescription: String? {
        switch self {
        case .unreadable: "This file can't be read as a 3D model."
        case .needs(let what): "This model needs \(what), which the viewer can't read."
        case .nothingToShow: "There's no surface in this file to show."
        }
    }
}

/// A model as plain lists of numbers and pictures, with every part where it belongs. Reading it is the slow half of
/// opening a model and touches nothing of RealityKit, so it runs off the main thread.
struct ModelData: Sendable {
    /// Everything that has one material.
    struct Surface: Sendable {
        var material: Int
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        /// Places on the maps, counted up from the bottom as RealityKit does. glTF counts down from the top.
        var places: [SIMD2<Float>] = []
        /// Empty when the file has none. RealityKit then works them out.
        var tangents: [SIMD4<Float>] = []
        /// Painted points: linear red, green, blue and opacity. Empty when they aren't.
        var paint: [SIMD4<Float>] = []
        var triangles: [UInt32] = []
    }

    enum Cover: Sendable, Equatable { case opaque, cutout, blended }

    /// Maps are places in `pictures`.
    struct Material: Sendable {
        var color = SIMD4<Float>(repeating: 1)
        var colorMap: Int?
        var coverMap: Int?
        var cover = Cover.opaque
        var normalMap: Int?
        var normalStrength: Float = 1
        var roughness: Float = 1
        var metallic: Float = 1
        /// Roughness in green and metal in blue, as glTF packs them.
        var surfaceMap: Int?
        /// In red. Often the same picture as `surfaceMap`.
        var occlusionMap: Int?
        var glow = SIMD3<Float>.zero
        var glowMap: Int?
        /// Whether the maps go on past their edges.
        var repeats = true
        var isTwoSided = false
        var isUnlit = false
    }

    /// What a picture's numbers mean, which decides how RealityKit stores them.
    enum Role: Hashable, Sendable { case color, cutout(Float), cover, data, normals }

    struct Picture: Sendable { let image: CGImage, role: Role }

    private(set) var surfaces: [Surface] = []
    private(set) var materials: [Material] = []
    private(set) var pictures: [Picture] = []
    /// A small copy of each of the file's own pictures, by its number in `facts.maps`.
    private(set) var thumbnails: [Int: CGImage] = [:]
    private(set) var center = SIMD3<Float>.zero
    private(set) var facts = ModelFacts()

    /// Lets go of everything that's in RealityKit's hands by now.
    mutating func unload() {
        surfaces = []
        pictures = []
    }

    init(contentsOf url: URL) throws {
        guard let bytes = try? Data(contentsOf: url, options: .mappedIfSafe) else { throw ModelError.unreadable }
        try self.init(bytes, beside: url)
    }

    init(_ bytes: Data, beside url: URL? = nil) throws {
        let asset: GLTFAsset
        do {
            var options: [GLTFAssetLoadingOption: Any] = [.createNormalsIfAbsentKey: true]
            if let url { options[.assetDirectoryURLKey] = url.deletingLastPathComponent() }
            asset = try GLTFAsset(data: bytes, options: options)
        } catch let error as NSError {
            // GLTFKit2 says which extension it doesn't know only in its message.
            throw error.code == 1012 ? ModelError.needs("something newer") : ModelError.unreadable
        }
        if asset.extensionsRequired.contains("KHR_draco_mesh_compression") { throw ModelError.needs("Draco compression") }

        var reader = Reader(asset: asset)
        let roots = (asset.defaultScene ?? asset.scenes.first)?.nodes ?? asset.nodes.filter { $0.parent == nil }
        for node in roots { reader.place(node, in: matrix_identity_float4x4) }
        for node in roots { reader.gather(node) }
        surfaces = reader.surfaces.filter { !$0.triangles.isEmpty }
        guard !surfaces.isEmpty else { throw ModelError.nothingToShow }
        materials = reader.materials
        pictures = reader.pictures
        thumbnails = reader.thumbnails

        var low = SIMD3<Float>(repeating: .infinity), high = -low
        for surface in surfaces { for p in surface.positions { low = simd_min(low, p); high = simd_max(high, p) } }
        guard (high - low).max().isFinite else { throw ModelError.unreadable }
        center = (low + high) / 2

        facts.size = high - low
        facts.bytes = bytes.count
        facts.triangles = surfaces.reduce(0) { $0 + $1.triangles.count / 3 }
        facts.points = surfaces.reduce(0) { $0 + $1.positions.count }
        facts.materials = Set(surfaces.map(\.material)).count
        facts.maps = reader.maps
        facts.unreadableMaps = reader.unreadable
        facts.animations = asset.animations.enumerated().map { $1.name ?? "Animation \($0 + 1)" }
        facts.isRigged = reader.isRigged
        facts.hasPaintedPoints = surfaces.contains { !$0.paint.isEmpty }
        facts.hasTextureCoordinates = reader.hasPlaces
        facts.hasPlainColors = surfaces.contains {
            let c = materials[$0.material].color
            return SIMD3(c.x, c.y, c.z) != SIMD3(repeating: 1)
        }
        facts.generator = asset.generator
    }
}

/// Goes through a file once and collects what's drawn.
private struct Reader {
    let asset: GLTFAsset
    var surfaces: [ModelData.Surface] = []
    var materials: [ModelData.Material] = []
    var pictures: [ModelData.Picture] = []
    var thumbnails: [Int: CGImage] = [:]
    var maps: [ModelFacts.Map] = []
    var unreadable = 0
    var isRigged = false
    var hasPlaces = false

    /// Where every node ends up, for skeletons too, whose bones can be anywhere in the file.
    private var places: [UUID: simd_float4x4] = [:]
    private var surfaceOf: [UUID: Int] = [:]
    private var plain: Int?
    /// The number of each of the file's pictures in `maps`, or nil when it can't be read.
    private var mapOf: [UUID: Int?] = [:]
    private var decoded: [UUID: CGImage] = [:]
    private var pictureOf: [String: Int] = [:]

    init(asset: GLTFAsset) { self.asset = asset }

    mutating func place(_ node: GLTFNode, in parent: simd_float4x4) {
        let here = parent * node.matrix
        places[node.identifier] = here
        for child in node.childNodes { place(child, in: here) }
    }

    mutating func gather(_ node: GLTFNode) {
        if let mesh = node.mesh {
            let bones = node.skin.map(bones)
            if bones != nil { isRigged = true }
            for primitive in mesh.primitives {
                add(primitive, at: places[node.identifier] ?? matrix_identity_float4x4, bones: bones)
            }
        }
        for child in node.childNodes { gather(child) }
    }

    /// How each bone moves the points it holds, in the pose the file is saved in.
    private func bones(_ skin: GLTFSkin) -> [simd_float4x4] {
        let undo = Self.floats(skin.inverseBindMatrices, .matrix4)
        return skin.joints.enumerated().map { i, joint in
            let now = places[joint.identifier] ?? matrix_identity_float4x4
            guard undo.count >= (i + 1) * 16 else { return now }
            func column(_ c: Int) -> SIMD4<Float> { let o = i * 16 + c * 4; return SIMD4(undo[o], undo[o + 1], undo[o + 2], undo[o + 3]) }
            return now * simd_float4x4(column(0), column(1), column(2), column(3))
        }
    }

    private mutating func add(_ primitive: GLTFPrimitive, at place: simd_float4x4, bones: [simd_float4x4]?) {
        func numbers(_ name: String, _ kind: GLTFValueDimension) -> [Float] { Self.floats(primitive.attribute(forName: name)?.accessor, kind) }
        let at = numbers("POSITION", .vector3), count = at.count / 3
        var triangles = Self.triangles(primitive, points: count)
        guard count > 0, !triangles.isEmpty else { return }

        // Bones place a rigged model's points by themselves; the node it hangs on doesn't count.
        var moves: [simd_float4x4]?
        if let bones {
            let weights = numbers("WEIGHTS_0", .vector4), joints = Self.joints(primitive.attribute(forName: "JOINTS_0")?.accessor)
            if weights.count == count * 4, joints.count == count * 4 {
                moves = (0..<count).map { i in
                    var sum = simd_float4x4(), total: Float = 0
                    for k in 0..<4 where weights[i * 4 + k] > 0 && joints[i * 4 + k] < bones.count {
                        sum += bones[joints[i * 4 + k]] * weights[i * 4 + k]; total += weights[i * 4 + k]
                    }
                    return total > 0 ? sum * (1 / total) : place
                }
            }
        }
        if moves == nil, simd_determinant(place) < 0 {
            // Mirrored: the other side of each triangle is the outside now.
            for i in stride(from: 0, to: triangles.count, by: 3) { triangles.swapAt(i, i + 1) }
        }

        let index = surface(for: primitive.material)
        let first = surfaces[index].positions.count
        func turn(_ m: simd_float4x4) -> simd_float3x3 {
            simd_float3x3(SIMD3(m.columns.0.x, m.columns.0.y, m.columns.0.z), SIMD3(m.columns.1.x, m.columns.1.y, m.columns.1.z),
                          SIMD3(m.columns.2.x, m.columns.2.y, m.columns.2.z))
        }
        let facing = numbers("NORMAL", .vector3), along = numbers("TANGENT", .vector4)
        // Normals of something stretched unevenly don't stretch with it.
        let straight = simd_determinant(place) == 0 ? turn(place) : turn(place).inverse.transpose, flat = turn(place)
        let given = facing.count == count * 3, wound = along.count == count * 4
        surfaces[index].positions.reserveCapacity(first + count)
        surfaces[index].normals.reserveCapacity(first + count)
        for i in 0..<count {
            let m = moves?[i] ?? place, p = m * SIMD4(at[i * 3], at[i * 3 + 1], at[i * 3 + 2], 1)
            surfaces[index].positions.append(SIMD3(p.x, p.y, p.z))
            let n = given ? SIMD3(facing[i * 3], facing[i * 3 + 1], facing[i * 3 + 2]) : SIMD3<Float>(0, 0, 1)
            surfaces[index].normals.append(Self.unit((moves == nil ? straight : turn(m)) * n))
        }
        if wound, surfaces[index].tangents.count == first {
            for i in 0..<count {
                let t = Self.unit((moves.map { turn($0[i]) } ?? flat) * SIMD3(along[i * 4], along[i * 4 + 1], along[i * 4 + 2]))
                surfaces[index].tangents.append(SIMD4(t, along[i * 4 + 3]))
            }
        }

        let (set, bend) = texturePlace(primitive.material), uv = numbers("TEXCOORD_\(set)", .vector2)
        if uv.count == count * 2 {
            hasPlaces = true
            for i in 0..<count {
                let p = bend * SIMD4(uv[i * 2], uv[i * 2 + 1], 0, 1)
                surfaces[index].places.append(SIMD2(p.x, 1 - p.y))
            }
        } else {
            surfaces[index].places.append(contentsOf: repeatElement(.zero, count: count))
        }

        var paint = [SIMD4<Float>]()
        let three = numbers("COLOR_0", .vector3), four = three.isEmpty ? numbers("COLOR_0", .vector4) : []
        if three.count == count * 3 { paint = (0..<count).map { SIMD4(three[$0 * 3], three[$0 * 3 + 1], three[$0 * 3 + 2], 1) } }
        if four.count == count * 4 { paint = (0..<count).map { SIMD4(four[$0 * 4], four[$0 * 4 + 1], four[$0 * 4 + 2], four[$0 * 4 + 3]) } }
        if !paint.isEmpty || !surfaces[index].paint.isEmpty {
            // White where only some of the parts with this material are painted.
            surfaces[index].paint.append(contentsOf: repeatElement(SIMD4(repeating: 1), count: first - surfaces[index].paint.count))
            surfaces[index].paint.append(contentsOf: paint.isEmpty ? Array(repeating: SIMD4(repeating: 1), count: count) : paint)
        }

        let offset = UInt32(first)
        surfaces[index].triangles.append(contentsOf: offset == 0 ? triangles : triangles.map { $0 + offset })
        if surfaces[index].tangents.count != surfaces[index].positions.count { surfaces[index].tangents = [] }
    }

    private static func unit(_ v: SIMD3<Float>) -> SIMD3<Float> {
        let length = simd_length(v)
        return length > 0 && length.isFinite ? v / length : SIMD3(0, 0, 1)
    }

    // MARK: - Numbers

    /// An accessor's numbers as floats, or none when it isn't there or holds something else.
    private static func floats(_ accessor: GLTFAccessor?, _ kind: GLTFValueDimension) -> [Float] {
        guard let accessor, accessor.dimension == kind, accessor.componentType != .unsignedInt else { return [] }
        let data = GLTFTransformPackedDataToFloat(GLTFPackedDataForAccessor(accessor), accessor) as Data
        return data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }

    private static func whole(_ accessor: GLTFAccessor) -> [UInt32] {
        let data = GLTFPackedDataForAccessor(accessor) as Data
        return data.withUnsafeBytes { bytes in
            switch accessor.componentType {
            case .unsignedByte: bytes.map(UInt32.init)
            case .unsignedShort: bytes.bindMemory(to: UInt16.self).map(UInt32.init)
            case .unsignedInt: Array(bytes.bindMemory(to: UInt32.self))
            default: []
            }
        }
    }

    private static func joints(_ accessor: GLTFAccessor?) -> [Int] {
        guard let accessor, accessor.dimension == .vector4 else { return [] }
        return whole(accessor).map(Int.init)
    }

    /// The corners of its triangles, whichever way the file lists them. None for points and lines, or when one is missing.
    static func triangles(_ primitive: GLTFPrimitive, points: Int) -> [UInt32] {
        var order = primitive.indices.map(whole) ?? Array(0..<UInt32(points))
        guard let highest = order.max(), highest < points else { return [] }
        switch primitive.primitiveType {
        case .triangles:
            order.removeLast(order.count % 3)
            return order
        case .triangleStrip where order.count > 2:
            return (0..<(order.count - 2)).flatMap { $0 % 2 == 0 ? [order[$0], order[$0 + 1], order[$0 + 2]] : [order[$0 + 1], order[$0], order[$0 + 2]] }
        case .triangleFan where order.count > 2:
            return (1..<(order.count - 1)).flatMap { [order[0], order[$0], order[$0 + 1]] }
        default:
            return []
        }
    }

    // MARK: - Materials

    private mutating func surface(for material: GLTFMaterial?) -> Int {
        if let known = material.map({ surfaceOf[$0.identifier] }) ?? plain { return known }
        var made = ModelData.Material()
        if let material {
            made = read(material)
        } else {
            made.metallic = 0
        }
        materials.append(made)
        surfaces.append(.init(material: materials.count - 1))
        if let material { surfaceOf[material.identifier] = surfaces.count - 1 } else { plain = surfaces.count - 1 }
        return surfaces.count - 1
    }

    private static func firstMap(_ material: GLTFMaterial) -> GLTFTextureParams? {
        material.metallicRoughness?.baseColorTexture ?? material.normalTexture ?? material.metallicRoughness?.metallicRoughnessTexture
            ?? material.occlusionTexture ?? material.emissive?.emissiveTexture
    }

    /// Which set of texture coordinates a material uses, and how it moves them. Its color map decides for all its maps.
    private func texturePlace(_ material: GLTFMaterial?) -> (set: Int, bend: simd_float4x4) {
        guard let first = material.flatMap(Self.firstMap) else { return (0, matrix_identity_float4x4) }
        let moved = first.transform
        return (moved.map { $0.hasTexCoord ? Int($0.texCoord) : first.texCoord } ?? first.texCoord, moved?.matrix ?? matrix_identity_float4x4)
    }

    private mutating func read(_ material: GLTFMaterial) -> ModelData.Material {
        var made = ModelData.Material()
        made.isTwoSided = material.isDoubleSided
        made.isUnlit = material.isUnlit
        made.repeats = Self.firstMap(material)?.texture.sampler?.wrapS != .clampToEdge
        if let pbr = material.metallicRoughness {
            made.color = pbr.baseColorFactor
            made.roughness = pbr.roughnessFactor
            made.metallic = pbr.metallicFactor
            switch material.alphaMode {
            case .mask:
                made.cover = .cutout
                made.colorMap = picture(pbr.baseColorTexture, .cutout(material.alphaCutoff / max(0.001, pbr.baseColorFactor.w)), [.color])
            case .blend:
                made.cover = .blended
                made.colorMap = picture(pbr.baseColorTexture, .color, [.color])
                made.coverMap = picture(pbr.baseColorTexture, .cover, [])
            default:
                made.colorMap = picture(pbr.baseColorTexture, .color, [.color])
            }
            made.surfaceMap = picture(pbr.metallicRoughnessTexture, .data, [.roughness, .metallic])
        }
        made.occlusionMap = picture(material.occlusionTexture, .data, [.occlusion])
        made.normalMap = picture(material.normalTexture, .normals, [.normals])
        made.normalStrength = material.normalTexture?.scale ?? 1
        if let emissive = material.emissive {
            made.glow = emissive.emissiveFactor * emissive.emissiveStrength
            if made.glow.max() > 0 { made.glowMap = picture(emissive.emissiveTexture, .color, [.glow]) }
        }
        return made
    }

    // MARK: - Pictures

    /// The number of a texture's picture made ready for `role`. Each picture is unpacked once, however often it's used.
    private mutating func picture(_ params: GLTFTextureParams?, _ role: ModelData.Role, _ uses: [ModelFacts.Use]) -> Int? {
        guard let texture = params?.texture, let source = texture.webpSource ?? texture.source ?? texture.basisUSource else { return nil }
        let id = source.identifier
        if mapOf[id] == nil {
            if let image = Self.unpack(source) {
                mapOf[id] = .some(maps.count)
                decoded[id] = image
                thumbnails[maps.count] = Self.thumbnail(image)
                maps.append(.init(id: maps.count, uses: [], width: image.width, height: image.height))
            } else {
                mapOf[id] = .some(nil)
                unreadable += 1
            }
        }
        guard let number = mapOf[id] ?? nil, let image = decoded[id] else { return nil }
        for use in uses where !maps[number].uses.contains(use) { maps[number].uses.append(use) }
        let key = "\(number) \(role)"
        if let known = pictureOf[key] { return known }
        guard let ready = Self.ready(image, for: role) else { return nil }
        pictures.append(.init(image: ready, role: role))
        pictureOf[key] = pictures.count - 1
        return pictures.count - 1
    }

    /// Unpacks a picture right away. Left to itself, Core Graphics would wait until it's first drawn, on the main thread. One
    /// with opacity is left for `repainted`: unpacked right away on iOS, its colors come out darkened by it, and black where
    /// it's clear.
    private static func unpack(_ image: GLTFImage) -> CGImage? {
        guard let view = image.bufferView, let data = view.buffer.data, view.offset >= 0, view.length > 0, view.offset + view.length <= data.count
        else { return image.newCGImage()?.takeRetainedValue() }
        let bytes = Data(data.dropFirst(view.offset).prefix(view.length))
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil) else { return nil }
        let about = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let how = about?[kCGImagePropertyHasAlpha] as? Bool == true ? [kCGImageSourceShouldCache: false] : [kCGImageSourceShouldCacheImmediately: true]
        return CGImageSourceCreateImageAtIndex(source, 0, how as CFDictionary)
    }

    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    private static func ready(_ image: CGImage, for role: ModelData.Role) -> CGImage? {
        let clear = ![.none, .noneSkipLast, .noneSkipFirst].contains(image.alphaInfo)
        switch role {
        case .color where !clear, .data where !clear, .normals where !clear:
            // glTF says to go by the numbers and not by a color profile in the picture.
            guard image.colorSpace?.model == .rgb, image.bitsPerComponent == 8 else { return repainted(image) { _ in } }
            return image.copy(colorSpace: sRGB) ?? image
        case .color, .data, .normals:
            // Opacity would darken the colors under it, and nothing asked for it here.
            return repainted(image) { _ in }
        case .cutout(let limit):
            // In or out, with nothing half clear in between to darken the edges.
            let limit = UInt8(max(1, min(255, (limit * 255).rounded(.up))))
            return repainted(image, keepsOpacity: true) { $0.w = $0.w >= limit ? 255 : 0 }
        case .cover:
            return repainted(image) { $0 = SIMD4($0.w, $0.w, $0.w, 255) }
        }
    }

    /// The picture as eight-bit red, green, blue and opacity, with each point put through `change`.
    private static func repainted(_ image: CGImage, keepsOpacity: Bool = false, _ change: (inout SIMD4<UInt8>) -> Void) -> CGImage? {
        let plain = image.colorSpace?.model == .rgb ? image.copy(colorSpace: sRGB) ?? image : image
        guard var format = vImage_CGImageFormat(bitsPerComponent: 8, bitsPerPixel: 32, colorSpace: sRGB, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue)),
              let buffer = try? vImage_Buffer(cgImage: plain, format: format) else { return nil }
        defer { buffer.free() }
        for y in 0..<Int(buffer.height) {
            let row = (buffer.data + y * buffer.rowBytes).assumingMemoryBound(to: SIMD4<UInt8>.self)
            for x in 0..<Int(buffer.width) { change(&row[x]) }
        }
        if !keepsOpacity { format.bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue) }
        return try? buffer.createCGImage(format: format)
    }

    private static func thumbnail(_ image: CGImage) -> CGImage? {
        let side = 240.0, scale = min(1, side / Double(max(image.width, image.height)))
        let width = max(1, Int(Double(image.width) * scale)), height = max(1, Int(Double(image.height) * scale))
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        context?.interpolationQuality = .medium
        context?.draw(image.colorSpace?.model == .rgb ? image.copy(colorSpace: sRGB) ?? image : image,
                      in: CGRect(x: 0, y: 0, width: width, height: height))
        return context?.makeImage()
    }
}
#endif
