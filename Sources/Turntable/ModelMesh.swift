#if canImport(RealityKit)
import Foundation
import Metal
import RealityKit
import simd

/// A model's points and triangles, as every layer draws them. An object is switched off by leaving its triangles out, which
/// loads nothing again and reaches all the layers at once.
@available(iOS 18, macOS 15, *)
@MainActor final class ModelMesh {
    let resource: MeshResource
    private let mesh: LowLevelMesh
    private let runs: [Run]
    /// Numbers for one point.
    private nonisolated let width: Int

    /// Triangles next to each other that belong to one object and have one material.
    private struct Run: Sendable {
        var object: Int, slot: Int, isTwoSided: Bool
        var corners: Range<Int>, points: Range<Int>
        var low: SIMD3<Float>, high: SIMD3<Float>
    }

    /// The surfaces of `data` at `chosen`, whose materials are then numbered from 0. Painted, each point has a color as well.
    init(_ data: ModelData, _ chosen: [Int], isPainted: Bool = false) async throws {
        let width = isPainted ? 18 : 14
        let (points, corners, runs) = await Task.detached { Self.laidOut(data, chosen, width) }.value
        var parts: [LowLevelMesh.Attribute] = []
        for (semantic, format, first) in [(.position, .float3, 0), (.normal, .float3, 3), (.tangent, .float3, 6), (.bitangent, .float3, 9), (.uv0, .float2, 12)] as [(LowLevelMesh.VertexSemantic, MTLVertexFormat, Int)] {
            parts.append(.init(semantic: semantic, format: format, offset: first * 4))
        }
        if isPainted { parts.append(.init(semantic: .color, format: .float4, offset: 14 * 4)) }
        let mesh = try LowLevelMesh(descriptor: .init(vertexCapacity: points.count / width, vertexAttributes: parts, vertexLayouts: [.init(bufferIndex: 0, bufferStride: width * 4)],
                                                      indexCapacity: corners.count, indexType: .uint32))
        points.withUnsafeBytes { from in mesh.replaceUnsafeMutableBytes(bufferIndex: 0) { $0.copyMemory(from: from) } }
        corners.withUnsafeBytes { from in mesh.replaceUnsafeMutableIndices { $0.copyMemory(from: from) } }
        mesh.parts.replaceAll(Self.parts(runs))
        self.mesh = mesh; self.runs = runs; self.width = width
        resource = try await MeshResource(from: mesh)
    }

    private nonisolated static func laidOut(_ data: ModelData, _ chosen: [Int], _ width: Int) -> ([Float], [UInt32], [Run]) {
        // RealityKit's own colors are Display P3, and it takes painted ones as they come.
        let wide = simd_float3x3(SIMD3(0.8224620, 0.0331942, 0.0170826), SIMD3(0.1775380, 0.9668058, 0.0723974), SIMD3(0, 0, 0.9105199))
        let total = chosen.reduce(0) { $0 + data.surfaces[$1].positions.count }
        var corners = [UInt32](), runs = [Run](), first = 0
        corners.reserveCapacity(chosen.reduce(0) { $0 + data.surfaces[$1].triangles.count })
        let points = [Float](unsafeUninitializedCapacity: total * width) { to, count in
            func put(_ v: SIMD3<Float>, _ at: Int) { to[at] = v.x; to[at + 1] = v.y; to[at + 2] = v.z }
            for (slot, index) in chosen.enumerated() {
                let surface = data.surfaces[index], isTwoSided = data.materials[surface.material].isTwoSided, start = corners.count
                for i in surface.positions.indices {
                    let n = surface.normals[i], t = surface.tangents.isEmpty ? SIMD4<Float>(1, 0, 0, 1) : surface.tangents[i]
                    let side = SIMD3(t.x, t.y, t.z), up = simd_cross(n, side) * t.w, at = (first + i) * width
                    put(surface.positions[i], at); put(n, at + 3); put(side, at + 6); put(up, at + 9)
                    to[at + 12] = surface.places[i].x; to[at + 13] = surface.places[i].y
                    guard width > 14 else { continue }
                    let paint = surface.paint[i], color = wide * SIMD3(paint.x, paint.y, paint.z)
                    to[at + 14] = color.x; to[at + 15] = color.y; to[at + 16] = color.z; to[at + 17] = paint.w
                }
                for corner in surface.triangles { corners.append(corner + UInt32(first)) }
                for piece in data.pieces where piece.surface == index {
                    runs.append(.init(object: piece.object, slot: slot, isTwoSided: isTwoSided, corners: start + piece.corners.lowerBound..<start + piece.corners.upperBound,
                                      points: first + piece.points.lowerBound..<first + piece.points.upperBound, low: piece.low, high: piece.high))
                }
                first += surface.positions.count
            }
            count = total * width
        }
        return (points, corners, runs)
    }

    /// Runs beside each other with one material are drawn as one, so a model with everything on costs what it did as a whole.
    private static func parts(_ runs: [Run]) -> [LowLevelMesh.Part] {
        var joined = [Run]()
        for run in runs {
            if let last = joined.last, last.slot == run.slot, last.corners.upperBound == run.corners.lowerBound {
                joined[joined.count - 1].corners = last.corners.lowerBound..<run.corners.upperBound
                joined[joined.count - 1].low = simd_min(last.low, run.low); joined[joined.count - 1].high = simd_max(last.high, run.high)
            } else { joined.append(run) }
        }
        return joined.map { .init(indexOffset: $0.corners.lowerBound * 4, indexCount: $0.corners.count, topology: .triangle, materialIndex: $0.slot, bounds: BoundingBox(min: $0.low, max: $0.high)) }
    }

    /// Leaves out the objects that aren't `on`, and says how many triangles and parts are drawn.
    @discardableResult func show(_ on: (Int) -> Bool) -> (triangles: Int, parts: Int) {
        let parts = Self.parts(runs.filter { on($0.object) })
        mesh.parts.replaceAll(parts)
        return (parts.reduce(0) { $0 + $1.indexCount / 3 }, parts.count)
    }

    /// The box around the objects that are `on`, or nil without any.
    func box(_ on: (Int) -> Bool) -> Fit? {
        let some = runs.filter { on($0.object) }
        guard let first = some.first else { return nil }
        let (low, high) = some.reduce((first.low, first.high)) { (simd_min($0.0, $1.low), simd_max($0.1, $1.high)) }
        return Fit(low: SIMD3<Double>(low), high: SIMD3<Double>(high))
    }

    /// The first object that's `on` which a line from `start` meets, in the file's own units.
    func object(from start: SIMD3<Float>, along way: SIMD3<Float>, _ on: (Int) -> Bool) -> Int? {
        var nearest = Float.infinity, found: Int?
        mesh.withUnsafeBytes(bufferIndex: 0) { bytes in mesh.withUnsafeIndices { places in
            let numbers = bytes.bindMemory(to: Float.self), corners = places.bindMemory(to: UInt32.self)
            func point(_ corner: Int) -> SIMD3<Float> { let i = Int(corners[corner]) * width; return SIMD3(numbers[i], numbers[i + 1], numbers[i + 2]) }
            for run in runs where on(run.object) {
                let one = (run.low - start) / way, other = (run.high - start) / way
                guard simd_max(simd_min(one, other), .zero).max() <= simd_max(one, other).min() else { continue }
                for i in stride(from: run.corners.lowerBound, to: run.corners.upperBound, by: 3) {
                    let a = point(i), ab = point(i + 1) - a, ac = point(i + 2) - a, p = simd_cross(way, ac), size = simd_dot(ab, p)
                    // Seen from behind, a one-sided triangle isn't there.
                    guard run.isTwoSided ? size != 0 : size > 0 else { continue }
                    let s = start - a, u = simd_dot(s, p) / size
                    guard u >= 0, u <= 1 else { continue }
                    let q = simd_cross(s, ab), v = simd_dot(way, q) / size, far = simd_dot(ac, q) / size
                    if v >= 0, u + v <= 1, far > 0, far < nearest { nearest = far; found = run.object }
                }
            }
        } }
        return found
    }

    /// Just the objects that are `on`, as a mesh of their own.
    func copy(_ on: (Int) -> Bool) async throws -> MeshResource? {
        var points = [SIMD3<Float>](), corners = [UInt32]()
        mesh.withUnsafeBytes(bufferIndex: 0) { bytes in mesh.withUnsafeIndices { places in
            let numbers = bytes.bindMemory(to: Float.self), all = places.bindMemory(to: UInt32.self)
            for run in runs where on(run.object) {
                let first = points.count
                for i in run.points { points.append(SIMD3(numbers[i * width], numbers[i * width + 1], numbers[i * width + 2])) }
                for i in run.corners { corners.append(all[i] - UInt32(run.points.lowerBound) + UInt32(first)) }
            }
        } }
        guard !corners.isEmpty else { return nil }
        var made = MeshDescriptor()
        made.positions = MeshBuffers.Positions(points)
        made.primitives = .triangles(corners)
        return try await MeshResource(from: [made])
    }
}
#endif
