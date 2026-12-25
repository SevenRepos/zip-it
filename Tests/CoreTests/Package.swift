// swift-tools-version:5.9
// Tests for Shared/ only. The iOS build (project.yml) never looks here.
import PackageDescription

var targets: [Target] = []
var coreDependencies: [Target.Dependency] = []

#if os(Linux)
targets += [
    .systemLibrary(name: "zlib", path: "Sources/zlib"),
    .systemLibrary(name: "CLzma", path: "Sources/CLzma"),
    // Stand-in for Apple's Compression framework (xz only) so the same
    // stream loops the app ships are exercised on Linux.
    .target(name: "Compression", dependencies: ["CLzma"]),
]
coreDependencies += ["zlib", "Compression"]
#endif

targets += [
    .target(name: "ZipItCore", dependencies: coreDependencies),
    .testTarget(name: "ZipItCoreTests", dependencies: ["ZipItCore"]),
]

let package = Package(name: "CoreTests", platforms: [.macOS(.v13)], targets: targets)
