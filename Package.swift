// swift-tools-version: 5.10
import Foundation
import PackageDescription

let ortLib = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Vendor/ort/lib").path
let package = Package(
    name: "AimmyMac",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Aimmy", targets: ["Aimmy"]),
        .executable(name: "aimmy-cli", targets: ["AimCLI"])
    ],
    targets: [
        .target(name: "COrt", cxxSettings: [.headerSearchPath("../../Vendor/ort/include")],
                linkerSettings: [.linkedLibrary("onnxruntime"), .linkedFramework("Accelerate"),
                    .unsafeFlags(["-L", ortLib, "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
                                  "-Xlinker", "-rpath", "-Xlinker", ortLib])]),
        .target(name: "AimInference", dependencies: ["COrt"]),
        .target(name: "AimCore"),
        .target(name: "AimPlatform"),
        .target(name: "AimKit", dependencies: ["AimInference", "AimCore"]),
        .target(name: "AimLive", dependencies: ["AimPlatform", "AimInference", "AimCore", "AimKit"]),
        .executableTarget(name: "Aimmy", dependencies: ["AimLive", "AimInference", "AimCore", "AimPlatform", "AimKit"]),
        .executableTarget(name: "AimCLI", dependencies: ["AimInference", "AimCore", "AimKit"]),
        .testTarget(name: "AimInferenceTests", dependencies: ["AimInference"]),
        .testTarget(name: "AimCoreTests", dependencies: ["AimCore"]),
        .testTarget(name: "AimPlatformTests", dependencies: ["AimPlatform"]),
        .testTarget(name: "AimLiveTests", dependencies: ["AimLive"]),
        .testTarget(name: "AimmyTests", dependencies: ["Aimmy"]),
        .testTarget(name: "AimKitTests", dependencies: ["AimKit"])
    ],
    cxxLanguageStandard: .cxx17
)
