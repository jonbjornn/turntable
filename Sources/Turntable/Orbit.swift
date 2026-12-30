import Foundation

/// How far the model is turned, how close it is and where it is on the screen.
///
/// The camera and the lights stand still and the model turns, as on a turntable. So the light always falls from the same
/// side of the picture, whichever side of the model is in front.
public struct Orbit: Equatable, Sendable {
    /// Degrees around the model: 0 shows its front, 90 its own left side, 180 its back and 270 its right side.
    public var turn: Double
    /// Degrees above it. Below is negative.
    public var tilt: Double
    /// How many times larger than when all of it fits. It magnifies as a lens does, so the camera never ends up inside.
    public var zoom: Double
    /// How far it's moved on the screen, right and up, in heights of the screen.
    public var shift: SIMD2<Double>

    public init(turn: Double = 0, tilt: Double = 0, zoom: Double = 1, shift: SIMD2<Double> = .zero) {
        self.turn = turn; self.tilt = tilt; self.zoom = zoom; self.shift = shift
    }

    /// How a model is first shown: from the front and a little to the side, so that it has depth.
    public static let start = Orbit(turn: 24, tilt: 6)

    static let closest = 40.0, farthest = 0.5, steepest = 88.0
    /// Degrees for each point a finger moves.
    static let turnPerPoint = 0.4

    /// One finger: the surface follows it.
    mutating func drag(_ points: SIMD2<Double>) {
        turn -= points.x * Self.turnPerPoint
        tilt = min(Self.steepest, max(-Self.steepest, tilt + points.y * Self.turnPerPoint))
    }

    /// Two fingers: the picture follows them. `points` runs right and down, as touches do.
    mutating func move(_ points: SIMD2<Double>, height: Double) {
        guard height > 0 else { return }
        shift += SIMD2(points.x, -points.y) / height
    }

    /// Zooms while what's at `point` stays there: right and up from the middle, in heights of the screen.
    mutating func magnify(by factor: Double, around point: SIMD2<Double>) {
        guard factor.isFinite, factor > 0 else { return }
        let new = min(Self.closest, max(Self.farthest, zoom * factor))
        shift = point + (shift - point) * (new / zoom)
        zoom = new
    }

    /// Part of the way to another place, turning the shorter way around.
    func toward(_ end: Orbit, _ part: Double) -> Orbit {
        var way = (end.turn - turn).truncatingRemainder(dividingBy: 360)
        if way > 180 { way -= 360 }
        if way < -180 { way += 360 }
        // It moves as far as it has grown, so what's zoomed in on stays where it is on the way.
        let size = zoom * pow(end.zoom / zoom, part), grown = abs(end.zoom - zoom) < 1e-6 ? part : (size - zoom) / (end.zoom - zoom)
        return Orbit(turn: turn + way * part, tilt: tilt + (end.tilt - tilt) * part, zoom: size, shift: shift + (end.shift - shift) * grown)
    }
}

/// A side to look at straight on, as character sheets show it. Left and right are the model's own.
public enum Side: String, CaseIterable, Sendable {
    case front, left, back, right

    public var name: String { rawValue.capitalized }

    public var orbit: Orbit {
        switch self {
        case .front: Orbit(turn: 0)
        case .left: Orbit(turn: 90)
        case .back: Orbit(turn: 180)
        case .right: Orbit(turn: 270)
        }
    }
}

/// What keeps a model moving by itself: letting go of it, or being on the way to a side.
struct Motion: Equatable, Sendable {
    private enum Kind: Equatable, Sendable {
        /// Points a second, as the finger left it.
        case coasting(SIMD2<Double>)
        case traveling(from: Orbit, to: Orbit, elapsed: Double)
    }

    static let travelTime = 0.5
    /// How long a coasting model takes to lose about two thirds of its speed.
    private static let glide = 0.3
    private static let slowest = 6.0

    private var kind: Kind

    /// Nil when it was let go too slowly to go on.
    static func coast(_ speed: SIMD2<Double>) -> Motion? {
        length(speed) > 40 ? Motion(kind: .coasting(speed)) : nil
    }

    static func travel(from: Orbit, to: Orbit) -> Motion { Motion(kind: .traveling(from: from, to: to, elapsed: 0)) }

    /// Moves the model on by `seconds`. False once it's there or has come to rest.
    mutating func step(_ seconds: Double, _ orbit: inout Orbit) -> Bool {
        switch kind {
        case .coasting(let speed):
            // The way a slowing thing covers in this time, whatever the frame rate.
            let left = exp(-seconds / Self.glide)
            orbit.drag(speed * Self.glide * (1 - left))
            kind = .coasting(speed * left)
            return length(speed * left) > Self.slowest
        case .traveling(let from, let to, let elapsed):
            let now = elapsed + seconds, part = min(1, now / Self.travelTime)
            orbit = from.toward(to, 1 - pow(1 - part, 3))
            guard part < 1 else { orbit = to; return false }
            kind = .traveling(from: from, to: to, elapsed: now)
            return true
        }
    }

    private static func length(_ v: SIMD2<Double>) -> Double { (v.x * v.x + v.y * v.y).squareRoot() }
    private func length(_ v: SIMD2<Double>) -> Double { Self.length(v) }
}

/// How a model fits a picture. Lengths are in the model's own scale, where its longest side is 1.
struct Framing: Equatable, Sendable {
    /// From the camera to the middle of the model. Far enough that the shape isn't bent, so a side can be laid over flat
    /// art, and near enough that it still looks solid.
    static let distance = 3.6

    /// Half of what's visible from top to bottom at the model, before zooming.
    var halfHeight: Double
    /// How far above the middle of the picture the model sits, in heights of the picture.
    var lift: Double
    /// How far to the left of the middle, in the same measure.
    var slide: Double
    /// Width over height.
    var aspect: Double

    /// Fits a model of `extent` between controls that cover the top, the bottom and the right, whatever way it's turned.
    init(extent: SIMD3<Double>, width: Double, height: Double, top: Double = 0, bottom: Double = 0, trailing: Double = 0) {
        let height = max(1, height), width = max(1, width)
        aspect = width / height
        let free = max(0.25, (height - top - bottom) / height), wide = max(0.25, (width - trailing) / width)
        // As wide as it gets while it turns. What's nearer than the middle looks a little larger.
        let across = (extent.x * extent.x + extent.z * extent.z).squareRoot(), near = across / 2 / Self.distance
        halfHeight = max(extent.y * 0.52 / (1 - near / 2) / free, across * 0.505 / (1 - near * near).squareRoot() / aspect / wide)
        lift = (bottom - top) / 2 / height
        slide = trailing / 2 / height
    }

    /// What a camera at the origin, looking away from the viewer, needs to draw `orbit`: half of the height it sees at the
    /// model, and where the model's middle is.
    func shot(_ orbit: Orbit) -> (halfHeight: Double, center: SIMD2<Double>) {
        let half = halfHeight / orbit.zoom
        return (half, SIMD2(orbit.shift.x - slide, orbit.shift.y + lift) * (half * 2))
    }

    /// The same look in a smaller picture of its own shape: all of the model, and once it's zoomed in on, the spot that's
    /// in the middle of `large`, as many times larger.
    func preview(of orbit: Orbit, in large: Framing) -> (halfHeight: Double, center: SIMD2<Double>) {
        let zoom = max(1, orbit.zoom)
        let middle = orbit.shift * (large.halfHeight / orbit.zoom * 2)
        return (halfHeight / zoom, middle * min(1, zoom - 1))
    }
}
