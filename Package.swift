// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PhotoSelect",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "PhotoSelect", targets: ["PhotoSelect"])],
    targets: [
        .target(name: "PhotoSelection"),
        .executableTarget(
            name: "PhotoSelect", dependencies: ["PhotoSelection"],
            resources: [.copy("Resources/PhotoSelect.icns")]
        ),
        .testTarget(name: "PhotoSelectionTests", dependencies: ["PhotoSelection"]),
    ]
)
