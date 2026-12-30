import Foundation

/// A small shader, written in the text RealityKit reads shader graphs from and compiled on the device. That keeps Metal
/// files out of the package, which would need Xcode's Metal toolchain on every Mac that builds an app with it.
///
/// Nothing in the text is checked before it runs: a node or a type that RealityKit doesn't know fails the whole graph. And a
/// graph has to be complete before it's asked for its text: in `g.flat(g.node(…))` the node would come too late.
struct Graph {
    /// What goes into a node: another one's result, or a fixed value.
    enum Wire: ExpressibleByStringLiteral {
        case from(String), fixed(String)
        init(stringLiteral value: String) { self = .fixed(value) }
    }

    private var inputs: [String] = []
    private var nodes: [String] = []

    /// A value that can be set from outside.
    mutating func input(_ type: String, _ name: String, _ value: String? = nil) -> Wire {
        inputs.append("\(type) inputs:\(name)" + (value.map { " = \($0)" } ?? ""))
        return .from("/Root/Graph.inputs:\(name)")
    }

    /// A MaterialX node. Each input is named with its type, as in "float3 in1".
    mutating func node(_ id: String, _ out: String, _ inputs: KeyValuePairs<String, Wire> = [:]) -> Wire {
        let name = "N\(nodes.count)"
        nodes.append(Self.shader(name, id, "\(out) outputs:out", inputs))
        return .from("/Root/Graph/\(name).outputs:out")
    }

    private static func shader(_ name: String, _ id: String, _ outputs: String, _ inputs: KeyValuePairs<String, Wire>) -> String {
        let lines = inputs.map { input, wire in
            let parts = input.split(separator: " ")
            switch wire {
            case .from(let path): return "\(parts[0]) inputs:\(parts[1]).connect = <\(path)>"
            case .fixed(let value): return "\(parts[0]) inputs:\(parts[1]) = \(value)"
            }
        }
        return "def Shader \"\(name)\"\n{\nuniform token info:id = \"\(id)\"\n\(lines.joined(separator: "\n"))\n\(outputs)\n}"
    }

    /// The finished text. `surface` is the node that says how the surface looks, `vertex` one that moves its points.
    func text(surface: (id: String, inputs: KeyValuePairs<String, Wire>), vertex: KeyValuePairs<String, Wire>? = nil) -> String {
        var ends = ["token outputs:mtlx:surface.connect = </Root/Graph/Surface.outputs:out>"], last = [Self.shader("Surface", surface.id, "token outputs:out", surface.inputs)]
        if let vertex {
            ends.append("token outputs:realitykit:vertex.connect = </Root/Graph/Vertex.outputs:out>")
            last.append(Self.shader("Vertex", "ND_realitykit_geometrymodifier_vertexshader", "token outputs:out", vertex))
        }
        return """
        #usda 1.0
        (
            defaultPrim = "Root"
            metersPerUnit = 1
            upAxis = "Y"
        )
        def Xform "Root"
        {
        def Material "Graph"
        {
        \((inputs + ends + nodes + last).joined(separator: "\n"))
        }
        }
        """
    }

    private func flat(_ color: Wire, vertex: KeyValuePairs<String, Wire>? = nil) -> String {
        // The camera's tone curve is off for these layers. Told not to expect one, the material would undo it anyway.
        text(surface: ("ND_realitykit_unlit_surfaceshader", ["color3f color": color, "bool applyPostProcessToneMap": "1"]), vertex: vertex)
    }

    // MARK: - Steps the graphs share

    /// A point's place on the maps. RealityKit counts up from the bottom, but this node counts down from the top.
    private mutating func place() -> Wire {
        let up = node("ND_texcoord_vector2", "float2")
        let turned = node("ND_multiply_vector2", "float2", ["float2 in1": up, "float2 in2": "(1, -1)"])
        return node("ND_add_vector2", "float2", ["float2 in1": turned, "float2 in2": "(0, 1)"])
    }

    /// What a map holds at a place, as four numbers or as a color.
    private mutating func texture(_ map: Wire, at place: Wire, repeats: Bool, color: Bool = false) -> Wire {
        let edge: Wire = repeats ? "\"repeat\"" : "\"clamp_to_edge\""
        return node(color ? "ND_RealityKitTexture2D_color3" : "ND_RealityKitTexture2D_vector4", color ? "color3f" : "float4",
                    ["asset file": map, "float2 texcoord": place, "string u_wrap_mode": edge, "string v_wrap_mode": edge, "int max_anisotropy": "8"])
    }

    private mutating func part(_ picked: String, of four: Wire) -> Wire {
        node("ND_dotproduct_vector4", "float", ["float4 in1": four, "float4 in2": .fixed(picked)])
    }

    /// Light that the screen shows as `value` of the way from black to white, so a map looks as it does in a picture viewer.
    private mutating func shown(_ value: Wire) -> Wire {
        let low = node("ND_divide_float", "float", ["float in1": value, "float in2": "12.92"])
        let raised = node("ND_add_float", "float", ["float in1": value, "float in2": "0.055"])
        let scaled = node("ND_divide_float", "float", ["float in1": raised, "float in2": "1.055"])
        let high = node("ND_power_float", "float", ["float in1": scaled, "float in2": "2.4"])
        return node("ND_ifgreater_float", "float", ["float value1": value, "float value2": "0.04045", "float in1": high, "float in2": low])
    }

    /// An sRGB color in Display P3, which is how RealityKit counts. It converts maps and tints by itself, but takes what a
    /// graph works out as it comes.
    private mutating func wide(red: Wire, green: Wire, blue: Wire) -> Wire {
        let color = node("ND_combine3_vector3", "float3", ["float in1": red, "float in2": green, "float in3": blue])
        let r = node("ND_dotproduct_vector3", "float", ["float3 in1": color, "float3 in2": "(0.8224620, 0.1775380, 0)"])
        let g = node("ND_dotproduct_vector3", "float", ["float3 in1": color, "float3 in2": "(0.0331942, 0.9668058, 0)"])
        let b = node("ND_dotproduct_vector3", "float", ["float3 in1": color, "float3 in2": "(0.0170826, 0.0723974, 0.9105199)"])
        return node("ND_combine3_color3", "color3f", ["float in1": r, "float in2": g, "float in3": b])
    }

    /// A normal map's direction, from numbers between 0 and 1. In the file's green, up is up.
    private mutating func direction(_ texel: Wire, strength: Wire) -> (x: Wire, y: Wire, z: Wire) {
        func axis(_ graph: inout Graph, _ picked: String, _ strength: Wire?) -> Wire {
            let stored = graph.part(picked, of: texel)
            let doubled = graph.node("ND_multiply_float", "float", ["float in1": stored, "float in2": "2"])
            let signed = graph.node("ND_subtract_float", "float", ["float in1": doubled, "float in2": "1"])
            return strength.map { graph.node("ND_multiply_float", "float", ["float in1": signed, "float in2": $0]) } ?? signed
        }
        return (axis(&self, "(1, 0, 0, 0)", strength), axis(&self, "(0, 1, 0, 0)", strength), axis(&self, "(0, 0, 1, 0)", nil))
    }

    // MARK: - The graphs

    /// One channel of a map, as gray.
    static func channel(repeats: Bool) -> String {
        var g = Graph()
        let map = g.input("asset", "map"), pick = g.input("float4", "pick", "(1, 0, 0, 0)"), scale = g.input("float", "scale", "1")
        let place = g.place(), texel = g.texture(map, at: place, repeats: repeats)
        let stored = g.node("ND_dotproduct_vector4", "float", ["float4 in1": texel, "float4 in2": pick])
        let value = g.node("ND_multiply_float", "float", ["float in1": stored, "float in2": scale])
        let light = g.shown(value)
        let gray = g.node("ND_combine3_color3", "color3f", ["float in1": light, "float in2": light, "float in3": light])
        return g.flat(gray)
    }

    /// Which way the surface faces, the normal map included: red to the right, green up, blue toward the viewer. The model
    /// turns and the camera doesn't, so the world's directions are the screen's.
    static func normals(repeats: Bool) -> String {
        var g = Graph()
        let map = g.input("asset", "map"), strength = g.input("float", "strength", "1")
        let place = g.place(), texel = g.texture(map, at: place, repeats: repeats), bent = g.direction(texel, strength: strength)
        func along(_ id: String, _ amount: Wire) -> Wire {
            let axis = g.node(id, "float3", ["string space": "\"world\""])
            return g.node("ND_multiply_vector3FA", "float3", ["float3 in1": axis, "float in2": amount])
        }
        let across = along("ND_tangent_vector3", bent.x), up = along("ND_bitangent_vector3", bent.y), out = along("ND_normal_vector3", bent.z)
        let both = g.node("ND_add_vector3", "float3", ["float3 in1": across, "float3 in2": up])
        let all = g.node("ND_add_vector3", "float3", ["float3 in1": both, "float3 in2": out])
        let one = g.node("ND_normalize_vector3", "float3", ["float3 in": all])
        let half = g.node("ND_multiply_vector3FA", "float3", ["float3 in1": one, "float in2": "0.5"])
        let value = g.node("ND_add_vector3FA", "float3", ["float3 in1": half, "float in2": "0.5"])
        func light(_ axis: String) -> Wire {
            g.shown(g.node("ND_dotproduct_vector3", "float", ["float3 in1": value, "float3 in2": .fixed(axis)]))
        }
        let r = light("(1, 0, 0)"), gr = light("(0, 1, 0)"), b = light("(0, 0, 1)")
        let color = g.wide(red: r, green: gr, blue: b)
        return g.flat(color)
    }

    /// The mesh's lines, a hair off the surface so that they don't sink into it.
    static let lines: String = {
        var g = Graph()
        let tint = g.input("color3f", "tint", "(1, 0.6, 0.2)"), lift = g.input("float", "lift", "0.001")
        let out = g.node("ND_normal_vector3", "float3", ["string space": "\"object\""])
        let raised = g.node("ND_multiply_vector3FA", "float3", ["float3 in1": out, "float in2": lift])
        return g.flat(tint, vertex: ["float3 modelPositionOffset": raised])
    }()

    /// Painted points, times the color map if there's one too. Nothing else.
    static func paint(repeats: Bool) -> String {
        var g = Graph()
        let color = g.painted(repeats: repeats)
        return g.flat(color)
    }

    /// The same, lit like any other material.
    static func litPaint(repeats: Bool) -> String {
        var g = Graph()
        let color = g.painted(repeats: repeats), surface = g.input("asset", "surface"), roughness = g.input("float", "roughness", "1"), metallic = g.input("float", "metallic", "0")
        let place = g.place(), texel = g.texture(surface, at: place, repeats: repeats)
        let green = g.part("(0, 1, 0, 0)", of: texel), blue = g.part("(0, 0, 1, 0)", of: texel)
        let rough = g.node("ND_multiply_float", "float", ["float in1": green, "float in2": roughness])
        let metal = g.node("ND_multiply_float", "float", ["float in1": blue, "float in2": metallic])
        return g.text(surface: ("ND_realitykit_pbr_surfaceshader", ["color3f baseColor": color, "float roughness": rough, "float metallic": metal]))
    }

    private mutating func painted(repeats: Bool) -> Wire {
        let map = input("asset", "map"), tint = input("color3f", "tint", "(1, 1, 1)")
        let spot = place(), texel = texture(map, at: spot, repeats: repeats, color: true)
        let paint = node("ND_geomcolor_color3", "color3f")
        let both = node("ND_multiply_color3", "color3f", ["color3f in1": paint, "color3f in2": texel])
        return node("ND_multiply_color3", "color3f", ["color3f in1": both, "color3f in2": tint])
    }
}
