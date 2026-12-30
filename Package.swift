// swift-tools-version: 6.0
import PackageDescription

// The viewer needs RealityKit, so it builds for iPhone, iPad and Mac. On Linux only the parts without it do (the
// camera's math, the layers and the numbers), which is enough to run their tests there in seconds.
#if os(Linux)
let packages: [Package.Dependency] = []
let reader: [Target.Dependency] = []
#else
let packages: [Package.Dependency] = [
    // Version 0.5.17, by its commit: a tag can be moved, and this decides which binary ends up in an app.
    .package(url: "https://github.com/warrenm/GLTFKit2", revision: "4edf3d10d5e82d4247702e99c5dc9d472387d293"),
]
let reader: [Target.Dependency] = [.product(name: "GLTFKit2", package: "GLTFKit2")]
#endif

let package = Package(
    name: "turntable",
    // Everything public needs iOS 18 or macOS 15. The package builds from iOS 17 so that an app can start there and
    // offer 3D only where it works.
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "Turntable", targets: ["Turntable"])],
    dependencies: packages,
    targets: [
        .target(name: "Turntable", dependencies: reader),
        .testTarget(name: "TurntableTests", dependencies: ["Turntable"], resources: [.copy("Models")]),
    ]
)
