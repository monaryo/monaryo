// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "monaryo_flutter",
    platforms: [.iOS(.v13), .macOS(.v10_15)],
    products: [.library(name: "monaryo-flutter", targets: ["monaryo_flutter"])],
    dependencies: [],
    targets: [.target(name: "monaryo_flutter", dependencies: [])]
)
