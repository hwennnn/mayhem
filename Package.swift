// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Mayhem",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "MayhemCore", targets: ["MayhemCore"]),
        .executable(name: "mayhem-sim", targets: ["mayhem-sim"]),
        .executable(name: "Mayhem", targets: ["Mayhem"]),
    ],
    targets: [
        .target(
            name: "MayhemCore",
            resources: [.process("Resources")]
        ),
        .executableTarget(
            name: "mayhem-sim",
            dependencies: ["MayhemCore"]
        ),
        .executableTarget(
            name: "Mayhem",
            dependencies: ["MayhemCore"]
        ),
        .testTarget(
            name: "MayhemTests",
            dependencies: ["Mayhem", "MayhemCore"]
        ),
        .testTarget(
            name: "MayhemCoreTests",
            dependencies: ["MayhemCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
