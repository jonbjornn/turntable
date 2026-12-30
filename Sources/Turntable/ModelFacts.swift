import Foundation

/// What there is to see in a model, in numbers.
public struct ModelFacts: Sendable, Equatable {
    /// What a map is used for.
    public enum Use: String, CaseIterable, Sendable {
        case color, normals, occlusion, roughness, metallic, glow

        public var name: String { layer.name }

        /// The layer that shows it.
        public var layer: Layer {
            switch self {
            case .color: .color
            case .normals: .normals
            case .occlusion: .occlusion
            case .roughness: .roughness
            case .metallic: .metallic
            case .glow: .glow
            }
        }
    }

    /// One picture in the file. Several uses can share one: AO, roughness and metal usually do.
    public struct Map: Sendable, Equatable, Identifiable {
        public let id: Int
        public var uses: [Use]
        public var width: Int
        public var height: Int

        public init(id: Int, uses: [Use], width: Int, height: Int) {
            self.id = id; self.uses = uses; self.width = width; self.height = height
        }

        /// "Color", or "AO, roughness, metallic".
        public var name: String {
            let names = Use.allCases.filter(uses.contains).map(\.name)
            return names.enumerated().map { $0.offset == 0 || $0.element == "AO" ? $0.element : $0.element.lowercased() }
                .joined(separator: ", ")
        }
    }

    public var triangles = 0
    /// Points as the file stores them. One on a seam counts twice, which is why there are more than you'd expect.
    public var points = 0
    public var materials = 0
    /// What it's made of, as the tree in the file has it. One object is no list to speak of.
    public var objects: [ModelObject] = []
    public var maps: [Map] = []
    /// Width, height and depth in the file's own units, which glTF calls meters.
    public var size = SIMD3<Float>.zero
    public var bytes = 0
    public var animations: [String] = []
    public var isRigged = false
    public var hasPaintedPoints = false
    public var hasTextureCoordinates = false
    /// Whether any material has a color of its own, beside or instead of a map.
    public var hasPlainColors = false
    /// Maps the file has that couldn't be read.
    public var unreadableMaps = 0
    /// What wrote the file, such as ComfyUI or Blender.
    public var generator: String?

    public init() {}

    /// The layers worth showing: a map the file doesn't have is left out.
    public var layers: [Layer] {
        let used = Set(maps.flatMap(\.uses))
        return Layer.allCases.filter {
            switch $0 {
            case .full, .clay, .normals, .wireframe: true
            case .color: used.contains(.color) || hasPaintedPoints || hasPlainColors
            case .roughness: used.contains(.roughness)
            case .metallic: used.contains(.metallic)
            case .occlusion: used.contains(.occlusion)
            case .glow: used.contains(.glow)
            case .uvs: hasTextureCoordinates
            }
        }
    }

    /// The numbers worth reading, each with its name.
    public var lines: [(name: String, value: String)] {
        var lines = [("Triangles", Self.count(triangles)), ("Points", Self.count(points))]
        if materials > 1 { lines.append(("Materials", Self.count(materials))) }
        lines.append(("Size", Self.dimensions(size)))
        if bytes > 0 { lines.append(("File", Self.fileSize(bytes))) }
        if isRigged { lines.append(("Skeleton", "Yes")) }
        if !animations.isEmpty { lines.append(("Animations", Self.count(animations.count))) }
        if unreadableMaps > 0 { lines.append(("Unreadable maps", Self.count(unreadableMaps))) }
        if let generator, !generator.isEmpty { lines.append(("Made with", generator)) }
        return lines
    }

    /// "698,562".
    static func count(_ n: Int) -> String {
        var digits = String(abs(n)), out = ""
        while digits.count > 3 { out = "," + digits.suffix(3) + out; digits.removeLast(3) }
        return (n < 0 ? "-" : "") + digits + out
    }

    /// "50.7 MB".
    static func fileSize(_ bytes: Int) -> String {
        bytes < 1_000_000 ? "\(max(1, bytes / 1000)) KB" : String(format: "%.1f MB", Double(bytes) / 1_000_000)
    }

    /// "0.53 × 1.00 × 0.31 m", or in centimeters or millimeters when it's small.
    static func dimensions(_ size: SIMD3<Float>) -> String {
        let longest = size.max(), all = [size.x, size.y, size.z]
        let (scale, unit, format): (Float, String, String) = longest >= 1 || longest <= 0 ? (1, "m", "%.2f")
            : longest >= 0.1 ? (100, "cm", "%.0f") : (1000, "mm", "%.0f")
        return all.map { String(format: format, Double($0 * scale)) }.joined(separator: " × ") + " " + unit
    }
}
