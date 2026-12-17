// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OpenSkydive",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "OpenSkydiveCore", targets: ["OpenSkydiveCore"]),
        .executable(name: "OpenSkydive", targets: ["OpenSkydive"])
    ],
    targets: [
        .target(
            name: "OpenSkydiveCore",
            resources: [.copy("asr_worker.py")],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ScreenCaptureKit")
            ]
        ),
        .executableTarget(
            name: "OpenSkydive",
            dependencies: ["OpenSkydiveCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon")
            ]
        ),
        .testTarget(
            name: "OpenSkydiveTests",
            dependencies: ["OpenSkydiveCore"]
        )
    ]
)
