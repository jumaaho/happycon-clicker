// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "HappyCon",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "HappyCon", targets: ["HappyCon"])],
    targets: [.executableTarget(name: "HappyCon"), .testTarget(name: "HappyConTests", dependencies: ["HappyCon"])]
)
