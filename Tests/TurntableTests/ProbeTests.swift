#if canImport(RealityKit)
import Metal
import RealityKit
import XCTest
@testable import Turntable

/// Temporary: why a graph with a map draws nothing on a virtual Mac.
@available(iOS 18, macOS 15, *)
@MainActor final class ProbeTests: XCTestCase {
    func testWhatThisChipDrawsOfAMap() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let families = [MTLGPUFamily.apple1, .apple2, .apple3, .apple4, .apple5, .apple6, .apple7, .apple8, .apple9, .mac2, .common3, .metal3].filter(device.supportsFamily).map(\.rawValue)
        print("PROBE", device.name, "families", families, "argument buffers", device.argumentBuffersSupport.rawValue, "memory", device.recommendedMaxWorkingSetSize / 1_000_000)
        let renderer = try RealityRenderer(), camera = PerspectiveCamera(), queue = try XCTUnwrap(device.makeCommandQueue())
        renderer.entities.append(camera); renderer.activeCamera = camera
        camera.camera.fieldOfViewInDegrees = 30; camera.position.z = 2
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(CGColor(srgbRed: 0.3, green: 0.3, blue: 0.3, alpha: 1))
        let picture = Paint.image(64, 64) { _, _ in Pixel(10, 200, 30, 255) }
        let map = try await TextureResource(image: picture, options: .init(semantic: .raw, compression: .none))
        func middle() async throws -> UInt8 {
            let what = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 64, height: 64, mipmapped: false)
            what.usage = [.renderTarget, .shaderRead]; what.storageMode = .private
            let texture = device.makeTexture(descriptor: what)!, output = try RealityRenderer.CameraOutput(.singleProjection(colorTexture: texture))
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
                do { try renderer.updateAndRender(deltaTime: 0.016, cameraOutput: output, onComplete: { _ in done.resume() }) } catch { done.resume(throwing: error) }
            }
            let buffer = device.makeBuffer(length: 256 * 64)!, commands = queue.makeCommandBuffer()!, copy = commands.makeBlitCommandEncoder()!
            copy.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: 64, height: 64, depth: 1), to: buffer, destinationOffset: 0, destinationBytesPerRow: 256, destinationBytesPerImage: 256 * 64)
            copy.endEncoding()
            await withCheckedContinuation { done in commands.addCompletedHandler { _ in done.resume() }; commands.commit() }
            return buffer.contents().load(fromByteOffset: 32 * 256 + 32 * 4 + 1, as: UInt8.self)
        }
        let whole = Graph.channel(repeats: false), narrow = whole.replacingOccurrences(of: "int inputs:max_anisotropy = 8\n", with: "")
        let bare = narrow.replacingOccurrences(of: "string inputs:u_wrap_mode = \"clamp_to_edge\"\nstring inputs:v_wrap_mode = \"clamp_to_edge\"\n", with: "")
        XCTAssertNotEqual(whole, narrow); XCTAssertNotEqual(narrow, bare)
        for (name, text) in [("bare", bare), ("wrap", narrow), ("wrap and anisotropy", whole)] {
            var material = try await ShaderGraphMaterial(named: "/Root/Graph", from: Data(text.utf8))
            try material.setParameter(name: "map", value: .textureResource(map))
            try material.setParameter(name: "pick", value: .simd4Float(SIMD4(0, 1, 0, 0)))
            let square = ModelEntity(mesh: .generatePlane(width: 1, height: 1), materials: [material])
            renderer.entities.append(square)
            var seen = [UInt8]()
            for wait in [0, 100, 300, 1000, 2000] { try await Task.sleep(for: .milliseconds(wait)); seen.append(try await middle()) }
            print("PROBE", name, "wants 200, backdrop is 77:", seen)
            square.isEnabled = false
        }
    }
}
#endif
