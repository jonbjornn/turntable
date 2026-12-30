/// One way of looking at a model: the finished look, or one part of it by itself.
public enum Layer: String, CaseIterable, Identifiable, Sendable {
    case full, clay, color, normals, roughness, metallic, occlusion, glow, wireframe, uvs

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .full: "Full"
        case .clay: "Clay"
        case .color: "Color"
        case .normals: "Normals"
        case .roughness: "Roughness"
        case .metallic: "Metallic"
        case .occlusion: "AO"
        case .glow: "Glow"
        case .wireframe: "Wireframe"
        case .uvs: "UVs"
        }
    }

    /// What it shows, for someone who doesn't know the word.
    public var meaning: String {
        switch self {
        case .full: "The finished look"
        case .clay: "The shape without its paint"
        case .color: "The paint without any light"
        case .normals: "Which way the surface faces"
        case .roughness: "Dark is glossy, light is matte"
        case .metallic: "Light is metal"
        case .occlusion: "Dark is where little light gets in"
        case .glow: "What shines by itself"
        case .wireframe: "The triangles it's made of"
        case .uvs: "How the maps wrap around it"
        }
    }

    /// Whether light falls on it. The rest show what's in the file as it is, so their colors skip the tone curve that a
    /// lit picture needs.
    var isLit: Bool { self == .full || self == .clay }
}

/// The light a model stands in. It stays with the camera, so it falls from the same side at every angle.
public enum Light: String, CaseIterable, Sendable {
    case soft, side, front

    public var name: String {
        switch self {
        case .soft: "Soft light"
        case .side: "Side light"
        case .front: "Front light"
        }
    }

    /// How bright the room around the model is, in stops.
    var room: Float {
        switch self {
        case .soft: 0
        case .side: -2.2
        case .front: -0.8
        }
    }

    /// How bright the lamp is, in lux, and where it stands: right, up and toward the camera.
    var lamp: (lux: Float, from: SIMD3<Float>) {
        switch self {
        case .soft: (1_600, SIMD3(-0.7, 0.9, 1))
        case .side: (5_200, SIMD3(-1.6, 0.5, 0.15))
        case .front: (2_600, SIMD3(0, 0.15, 1))
        }
    }
}

/// What's behind the model.
public enum Backdrop: String, CaseIterable, Sendable {
    case gray, dark, light

    public var name: String {
        switch self {
        case .gray: "Gray backdrop"
        case .dark: "Dark backdrop"
        case .light: "Light backdrop"
        }
    }

    /// Its shade on the screen, from 0 for black to 1 for white.
    public var shade: Double {
        switch self {
        case .gray: 0.29
        case .dark: 0.08
        case .light: 0.85
        }
    }
}

extension CaseIterable where Self: Equatable, AllCases == [Self] {
    /// The one after this, and the first after the last.
    var next: Self {
        let all = Self.allCases
        return all[((all.firstIndex(of: self) ?? 0) + 1) % all.count]
    }
}
