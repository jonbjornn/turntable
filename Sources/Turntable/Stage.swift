#if canImport(RealityKit)
import CoreGraphics
import Foundation
import Metal
import RealityKit

/// The camera, the light and the model, drawn into any texture: the screen, a preview or a thumbnail. All three come from
/// here, so what's tested on a Mac without a screen is what an app shows.
///
/// RealityKit draws in Display P3. Whoever shows or saves what's drawn has to say so, or its reds and greens come out dull.
@available(iOS 18, macOS 15, *)
@MainActor final class Stage {
    /// One look at the model.
    struct Look: Equatable {
        var layer = Layer.full
        var light = Light.soft
        var backdrop = Backdrop.gray
        var orbit = Orbit.start
        /// Half of what's visible from top to bottom, and where the model's middle is, both at the model.
        var halfHeight = 0.6
        var center = SIMD2<Double>.zero
        /// Pixels from top to bottom, which decides how strongly the mesh's lines are drawn.
        var pixels = 1000
        /// How much the object that was picked out lights up, from 0 to 1.
        var glint = 0.0
    }

    nonisolated static let format = MTLPixelFormat.bgra8Unorm_srgb
    nonisolated static let colorSpace = CGColorSpace(name: CGColorSpace.displayP3)!

    let device: any MTLDevice
    private(set) var figure: Figure?

    private let queue: any MTLCommandQueue
    private let renderer: RealityRenderer
    private let table = Entity(), camera = PerspectiveCamera(), lamp = DirectionalLight()

    init() async throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw ModelError.needs("Metal") }
        self.device = device
        self.queue = queue
        renderer = try RealityRenderer()
        renderer.entities.append(table)
        renderer.entities.append(camera)
        renderer.entities.append(lamp)
        renderer.activeCamera = camera
        renderer.cameraSettings.antialiasing = .multisample4X
        camera.camera.near = 0.5
        camera.camera.far = 20
        renderer.lighting.resource = try await Self.room()
    }

    func show(_ figure: Figure) {
        self.figure?.root.removeFromParent()
        self.figure = figure
        table.addChild(figure.root)
    }

    /// Draws `look`. What the model looks like is settled when this returns, so the next look can follow right away, but the
    /// texture isn't ready until `completed`.
    func draw(_ look: Look, into texture: any MTLTexture, scheduled: (@Sendable () -> Void)? = nil, completed: (@Sendable () -> Void)? = nil) throws {
        let layer = figure?.layers[look.layer] == nil ? .full : look.layer
        for (which, entity) in figure?.layers ?? [:] where entity.isEnabled != (which == layer) { entity.isEnabled = which == layer }
        if layer == .wireframe { figure?.setLines(lineStrength(look)) }
        figure?.lightUp(look.glint)

        // The camera is at the origin and looks away from the viewer.
        let way = Self.rotation(look.orbit)
        table.orientation = simd_quatf(vector: SIMD4<Float>(way.vector))
        table.position = SIMD3(Float(look.center.x), Float(look.center.y), Float(-Framing.distance))
        camera.camera.fieldOfViewInDegrees = Float(2 * atan(look.halfHeight / Framing.distance) * 180 / .pi)

        // Clay is for judging shape, which light from one side brings out and light from everywhere hides.
        let (lux, from) = look.light.lamp, isClay = layer == .clay
        lamp.light.intensity = isClay ? lux * 1.6 : lux
        lamp.look(at: .zero, from: from, relativeTo: nil)
        renderer.lighting.intensityExponent = isClay ? look.light.room - 1.2 : look.light.room
        renderer.cameraSettings.isToneMappingEnabled = layer.isLit
        renderer.cameraSettings.colorBackground = .color(CGColor(srgbRed: look.backdrop.shade, green: look.backdrop.shade, blue: look.backdrop.shade, alpha: 1))

        let output = try RealityRenderer.CameraOutput(.singleProjection(colorTexture: texture))
        try renderer.updateAndRender(deltaTime: 0, cameraOutput: output, whenScheduled: scheduled.map { done in { @Sendable _ in done() } },
                                     onComplete: completed.map { done in { @Sendable _ in done() } })
    }

    static func rotation(_ orbit: Orbit) -> simd_quatd {
        simd_quatd(angle: orbit.tilt * .pi / 180, axis: SIMD3(1, 0, 0)) * simd_quatd(angle: -orbit.turn * .pi / 180, axis: SIMD3(0, 1, 0))
    }

    /// The object drawn at a place in the picture, counted from its middle in heights of it, to the right and up.
    func object(at place: SIMD2<Double>, in look: Look, _ showing: Showing) -> Int? {
        let back = Self.rotation(look.orbit).inverse, table = SIMD3(look.center.x, look.center.y, -Framing.distance)
        let spot = SIMD3(place.x * 2 * look.halfHeight, place.y * 2 * look.halfHeight, -Framing.distance)
        return figure?.object(from: back.act(-table), along: back.act(spot), showing)
    }

    /// Lines a few pixels apart are drawn in full, and ones that would touch are mixed into the surface.
    private func lineStrength(_ look: Look) -> Float {
        guard let figure, figure.drawn.triangles > 0 else { return 1 }
        // About half of its triangles are in front, spread over about half of the box around it.
        let height = Double(look.pixels) / (2 * look.halfHeight), area = max(0.01, figure.fit.extent.x * figure.fit.extent.y / 2) * height * height
        let side = (area * 2 / Double(figure.drawn.triangles) * 2).squareRoot()
        return Float(min(1, max(0.22, side / 7)))
    }

    func texture(width: Int, height: Int) throws -> any MTLTexture {
        let what = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.format, width: width, height: height, mipmapped: false)
        what.usage = [.renderTarget, .shaderRead]
        what.storageMode = .private
        guard let made = device.makeTexture(descriptor: what) else { throw ModelError.needs("more memory") }
        return made
    }

    /// Draws `look` as a picture of its own.
    func picture(_ look: Look, width: Int, height: Int) async throws -> CGImage {
        let canvas = try texture(width: width, height: height)
        var look = look
        look.pixels = height
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            do { try draw(look, into: canvas, completed: { done.resume() }) } catch { done.resume(throwing: error) }
        }
        return try await read(canvas)
    }

    /// The finished look from where a model is first shown, filling the picture: a stand-in for it in a grid or a list.
    func portrait(width: Int, height: Int) async throws -> CGImage {
        let framing = Framing(extent: figure?.fit.extent ?? SIMD3(1, 1, 1), width: Double(width), height: Double(height)), (half, center) = framing.shot(.start)
        return try await picture(.init(halfHeight: half, center: center), width: width, height: height)
    }

    private func read(_ texture: any MTLTexture) async throws -> CGImage {
        let row = (texture.width * 4 + 255) / 256 * 256, size = row * texture.height
        guard let buffer = device.makeBuffer(length: size, options: .storageModeShared), let commands = queue.makeCommandBuffer(),
              let copy = commands.makeBlitCommandEncoder() else { throw ModelError.needs("more memory") }
        copy.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: texture.width, height: texture.height, depth: 1),
                  to: buffer, destinationOffset: 0, destinationBytesPerRow: row, destinationBytesPerImage: size)
        copy.endEncoding()
        await withCheckedContinuation { done in
            commands.addCompletedHandler { _ in done.resume() }
            commands.commit()
        }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue).union(.byteOrder32Little)
        guard let provider = CGDataProvider(data: Data(bytes: buffer.contents(), count: size) as CFData),
              let image = CGImage(width: texture.width, height: texture.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row, space: Self.colorSpace,
                                  bitmapInfo: info, provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { throw ModelError.needs("more memory") }
        return image
    }

    // MARK: - The room

    private static var madeRoom: EnvironmentResource?

    private static func room() async throws -> EnvironmentResource {
        if let madeRoom { return madeRoom }
        let picture = await Task.detached { paintRoom() }.value
        let made = try await EnvironmentResource(equirectangular: picture, withName: "Turntable studio")
        madeRoom = made
        return made
    }

    /// A photo studio, all around: a dim floor, a bright ceiling and four tall lamps between the corners of the view, some of
    /// them many times brighter than white. It's the same every quarter turn.
    private nonisolated static func paintRoom() -> CGImage {
        let width = 512, height = 256
        func smooth(_ low: Float, _ high: Float, _ x: Float) -> Float { let t = max(0, min(1, (x - low) / (high - low))); return t * t * (3 - 2 * t) }
        var light = [SIMD4<Float>]()
        light.reserveCapacity(width * height)
        for y in 0..<height {
            // Degrees above the horizon.
            let up = 90 - (Float(y) + 0.5) / Float(height) * 180
            for x in 0..<width {
                let around = (Float(x) + 0.5) / Float(width) * 360
                let fromLamp = abs(around.truncatingRemainder(dividingBy: 90) - 45)
                let lamp = (1 - smooth(12, 17, fromLamp)) * smooth(2, 8, up) * (1 - smooth(48, 54, up))
                let ceiling = smooth(62, 74, up)
                let shade = 0.16 + 0.34 * smooth(-60, 40, up) + 4.5 * lamp + 2.2 * ceiling
                light.append(SIMD4(shade, shade, shade, 1))
            }
        }
        let info = CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        return CGImage(width: width, height: height, bitsPerComponent: 32, bitsPerPixel: 128, bytesPerRow: width * 16, space: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: info), provider: CGDataProvider(data: light.withUnsafeBytes { Data($0) } as CFData)!, decode: nil,
                       shouldInterpolate: false, intent: .defaultIntent)!
    }
}
#endif
