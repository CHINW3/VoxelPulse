// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "VoxelPulse",
    platforms: [.macOS("14.4")],
    targets: [
        .executableTarget(
            name: "VoxelPulse",
            path: "Sources/VoxelPulse",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Accelerate"),
                .linkedFramework("ServiceManagement"),
            ]
        )
    ]
)
