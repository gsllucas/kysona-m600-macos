// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "KysonaM600",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "KysonaM600", targets: ["KysonaM600"]),
        .executable(name: "kysona-hwtest", targets: ["kysona-hwtest"]),
        .library(name: "KysonaCore", targets: ["KysonaCore"]),
    ],
    targets: [
        .target(
            name: "KysonaCore",
            resources: [.copy("Resources")],
            linkerSettings: [.linkedFramework("IOKit")]
        ),
        .executableTarget(
            name: "KysonaM600",
            dependencies: ["KysonaCore"],
            linkerSettings: [.linkedFramework("ServiceManagement")]
        ),
        .executableTarget(name: "kysona-hwtest", dependencies: ["KysonaCore"]),
        .testTarget(name: "KysonaCoreTests", dependencies: ["KysonaCore"]),
    ]
)
