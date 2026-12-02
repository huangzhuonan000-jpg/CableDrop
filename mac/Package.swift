// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CableDrop",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "cabledrop", targets: ["cabledrop"])],
    targets: [
        .executableTarget(
            name: "cabledrop", path: ".",
            exclude: ["Tests", "Bundle"],
            resources: [.process("Sources/CableDropCore/en.lproj"), .process("Sources/CableDropCore/zh-Hans.lproj")]
        ),
        .testTarget(name: "CableDropTests", dependencies: ["cabledrop"], path: "Tests", exclude: ["test_scripts.py"])
    ]
)
