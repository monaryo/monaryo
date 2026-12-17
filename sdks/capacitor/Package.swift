// swift-tools-version: 6.0
import PackageDescription

// MonaryoSwift kaynakları sdks/swift'ten `npm run sync-native` ile ios/vendor altına aynalanır; hedef klasörün
// tamamını derler (1.1.0'daki CustomerCenter, imza doğrulama ve teklif dosyaları dahil).
// Ayna Swift 6 dil kipinde (kaynak paketle aynı), Capacitor köprüsü Swift 5 kipinde derlenir.
let package = Package(
    name: "MonaryoCapacitor",
    platforms: [.iOS(.v16)],
    products: [
        .library(
            name: "MonaryoCapacitor",
            targets: ["MonaryoCapacitorPlugin"])
    ],
    dependencies: [
        .package(name: "capacitor-ios", path: "example-app/ios/App/CapApp-SPM/symlinks/capacitor-ios")
    ],
    targets: [
        .target(
            name: "MonaryoSwift",
            path: "ios/vendor/MonaryoSwift",
            exclude: [".monaryo-mirror.json"],
            resources: [.copy("PrivacyInfo.xcprivacy")]),
        .target(
            name: "MonaryoCapacitorPlugin",
            dependencies: [
                "MonaryoSwift",
                .product(name: "Capacitor", package: "capacitor-ios")
            ],
            path: "ios/Sources/MonaryoCapacitorPlugin",
            swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(
            name: "MonaryoCapacitorPluginTests",
            dependencies: ["MonaryoCapacitorPlugin"],
            path: "ios/Tests/MonaryoCapacitorPluginTests",
            swiftSettings: [.swiftLanguageMode(.v5)])
    ]
)
