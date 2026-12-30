#if canImport(RealityKit)
import CoreGraphics
import Foundation
import Metal
import Observation

/// One model being looked at: opening it, what's chosen, and drawing it when something changes.
@available(iOS 18, macOS 15, *)
@MainActor @Observable final class Viewing {
    enum Phase: Equatable { case opening, open, failed(String) }

    private(set) var phase = Phase.opening
    private(set) var facts: ModelFacts?
    private(set) var previews: [Layer: CGImage] = [:]
    /// The file's own pictures, by their number in `facts.maps`.
    private(set) var maps: [Int: CGImage] = [:]

    var layer = Layer.full { didSet { changed() } }
    /// A layer looked at only while a finger is held on it.
    var peek: Layer? { didSet { changed() } }
    var light = Light.soft { didSet { changed(); refreshPreviews() } }
    var backdrop = Backdrop.gray { didSet { changed(); refreshPreviews() } }

    /// What's on the screen now.
    var shown: Layer { peek ?? layer }
    /// The side it's seen straight on from, once it's come to rest there.
    private(set) var side: Side?

    @ObservationIgnored var orbit = Orbit.start
    @ObservationIgnored private var motion: Motion?
    @ObservationIgnored private var stage: Stage?
    @ObservationIgnored private var framing = Framing(extent: SIMD3(1, 1, 1), width: 1, height: 1)
    @ObservationIgnored private var size = SIMD2<Double>.zero
    @ObservationIgnored private var covered = (top: 0.0, bottom: 0.0)
    @ObservationIgnored private var previewWork: Task<Void, Never>?
    /// Asks the view for another frame.
    @ObservationIgnored var wake: () -> Void = {}
    @ObservationIgnored var reducesMotion = false

    static let previewSize = (width: 64.0, height: 72.0)

    /// `portrait` gets a picture of the model once it's open, for whoever has none yet.
    func open(_ url: URL, portrait: ((CGImage) -> Void)? = nil) async {
        phase = .opening
        do {
            // RealityKit's first renderer holds the main thread for 0.4 seconds on an M1, and everything after it for 70 ms at
            // most. So it waits until the screen has slid in, while the file is read beside it.
            let slidIn = Task { try? await Task.sleep(for: .milliseconds(reducesMotion ? 0 : 400)) }
            let data = try await Task.detached(priority: .userInitiated) { try ModelData(contentsOf: url) }.value
            await slidIn.value
            let stage = try await Stage(), figure = try await Figure(data)
            try Task.checkCancellation()
            stage.show(figure)
            self.stage = stage
            frame()
            // The finished look is on the screen while the rest are still being made.
            phase = .open
            wake()
            try await figure.addLayers()
            facts = figure.facts
            maps = figure.thumbnails
            wake()
            refreshPreviews()
            if let portrait { portrait(try await stage.portrait(width: 600, height: 800)) }
        } catch is CancellationError {
        } catch {
            phase = .failed((error as? ModelError ?? .unreadable).localizedDescription)
        }
    }

    // MARK: - Drawing

    var device: (any MTLDevice)? { stage?.device }

    func fit(width: Double, height: Double, top: Double, bottom: Double) {
        guard width > 0, height > 0, SIMD2(width, height) != size || (top, bottom) != covered else { return }
        size = SIMD2(width, height)
        covered = (top, bottom)
        frame()
        wake()
    }

    private func frame() {
        guard let figure = stage?.figure, size.x > 0 else { return }
        framing = Framing(extent: figure.extent, width: size.x, height: size.y, top: covered.top, bottom: covered.bottom)
    }

    /// Draws the next frame, `seconds` after the last. False when nothing is moving, so that no more are needed.
    func draw(into texture: any MTLTexture, after seconds: Double, scheduled: @escaping @Sendable () -> Void) -> Bool {
        var moving = false
        if var going = motion {
            moving = going.step(min(seconds, 0.05), &orbit)
            motion = moving ? going : nil
            if !moving { refreshPreviews() }
        }
        guard let stage else { return false }
        let (half, center) = framing.shot(orbit)
        let look = Stage.Look(layer: shown, light: light, backdrop: backdrop, orbit: orbit, halfHeight: half, center: center, pixels: texture.height)
        do { try stage.draw(look, into: texture, scheduled: scheduled) } catch { return false }
        return moving
    }

    private func changed() { wake() }

    // MARK: - The strip

    /// Draws the strip's pictures again, from where the model is now. A moment later, in case it's about to move on.
    func refreshPreviews() {
        if motion == nil, side != Self.side(orbit) { side = Self.side(orbit) }
        previewWork?.cancel()
        previewWork = Task {
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled, let stage, let facts else { return }
            let small = Framing(extent: stage.figure?.extent ?? SIMD3(1, 1, 1), width: Self.previewSize.width, height: Self.previewSize.height)
            let (half, center) = small.preview(of: orbit, in: framing)
            for layer in facts.layers {
                let look = Stage.Look(layer: layer, light: light, backdrop: backdrop, orbit: orbit, halfHeight: half, center: center)
                guard let picture = try? await stage.picture(look, width: Int(Self.previewSize.width * 3), height: Int(Self.previewSize.height * 3)),
                      !Task.isCancelled else { return }
                previews[layer] = picture
            }
        }
    }

    // MARK: - Moving

    /// A finger came down: whatever was moving stops under it.
    func hold() {
        motion = nil
        if side != nil { side = nil }
        previewWork?.cancel()
    }

    func drag(_ points: SIMD2<Double>) { orbit.drag(points); wake() }

    func move(_ points: SIMD2<Double>) { orbit.move(points, height: size.y); wake() }

    /// `point` is in the view's own points, from its top left.
    func magnify(by factor: Double, around point: SIMD2<Double>) {
        guard size.y > 0 else { return }
        // From the middle of the space that the model is centered in.
        orbit.magnify(by: factor, around: SIMD2(point.x - size.x / 2, size.y / 2 - point.y) / size.y - SIMD2(0, framing.lift))
        wake()
    }

    /// The finger let go, at a speed in points a second.
    func release(_ speed: SIMD2<Double> = .zero) {
        motion = reducesMotion ? nil : Motion.coast(speed)
        if motion == nil { refreshPreviews() } else { wake() }
    }

    func go(to end: Orbit) {
        side = Self.side(end)
        if reducesMotion {
            motion = nil
            orbit = end
            refreshPreviews()
        } else {
            motion = .travel(from: orbit, to: end)
        }
        wake()
    }

    /// The side the model is seen straight on from, if it is.
    static func side(_ orbit: Orbit) -> Side? {
        Side.allCases.first { abs((orbit.turn - $0.orbit.turn).remainder(dividingBy: 360)) < 0.5 && abs(orbit.tilt) < 0.5 }
    }
}
#endif
