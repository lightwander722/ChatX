// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ChatX",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "ChatX", targets: ["ChatX"])],
    targets: [.executableTarget(name: "ChatX", resources: [.copy("Transcript")])]
)
