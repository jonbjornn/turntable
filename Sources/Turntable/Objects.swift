import Foundation

/// One object in a file, or one of its materials where it has several.
public struct ModelObject: Sendable, Equatable, Identifiable {
    /// Its place in the list, where everything inside an object comes right after it.
    public let id: Int
    public var name: String
    /// The object it's inside of.
    public var inside: Int?
    public var depth: Int
    /// Its own triangles, without those of what's inside it.
    public var triangles: Int

    public init(id: Int, name: String, inside: Int? = nil, depth: Int = 0, triangles: Int = 0) {
        self.id = id; self.name = name; self.inside = inside; self.depth = depth; self.triangles = triangles
    }
}

/// Which of a model's objects are showing.
struct Showing: Sendable, Equatable {
    let objects: [ModelObject]
    /// Switched off, with everything inside.
    private var off: Set<Int> = []
    /// Only here for something inside it, with no shape of its own.
    private var bare: Set<Int> = []

    init(_ objects: [ModelObject]) { self.objects = objects }

    var isEverything: Bool { off.isEmpty && bare.isEmpty }

    /// Whether its own shape is drawn.
    func has(_ id: Int) -> Bool { !bare.contains(id) && !path(id).contains(where: off.contains) }

    /// The object, and everything it's inside of.
    func path(_ id: Int) -> [Int] { Array(sequence(first: id) { objects[$0].inside }) }

    func isInside(_ id: Int, _ other: Int) -> Bool { path(id).contains(other) }

    func hasInside(_ id: Int) -> Bool { id + 1 < objects.count && objects[id + 1].inside == id }

    /// Off, or on with everything it's inside of, which it couldn't show without.
    mutating func toggle(_ id: Int) {
        if bare.contains(id) { bare.remove(id) } else if has(id) { off.insert(id) } else { off.subtract(path(id)) }
    }

    /// Nothing but this, and what's inside it.
    mutating func only(_ id: Int) {
        let above = Set(path(id).dropFirst())
        off = Set(objects.map(\.id).filter { !isInside($0, id) && !above.contains($0) })
        bare = above
    }

    mutating func everything() { off = []; bare = [] }
}

/// What fills the view: everything, or what's showing of it.
struct Fit: Equatable, Sendable {
    /// In the file's own units.
    var center: SIMD3<Double>, longest: Double
    /// Width, height and depth when the longest of them is 1.
    var extent: SIMD3<Double>

    init(low: SIMD3<Double>, high: SIMD3<Double>) {
        let size = high - low
        center = (low + high) / 2
        longest = max(size.max(), .leastNormalMagnitude)
        extent = size / longest
    }

    /// On the way to `other`, with `part` from 0 to 1. Sizes go by their ratio, so it's as smooth at the small end.
    func toward(_ other: Fit, _ part: Double) -> Fit {
        var made = self
        made.center += (other.center - center) * part
        made.longest *= pow(other.longest / longest, part)
        made.extent += (other.extent - extent) * part
        return made
    }
}
