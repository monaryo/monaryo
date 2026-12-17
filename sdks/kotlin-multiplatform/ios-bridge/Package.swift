// swift-tools-version: 6.0
import PackageDescription

// Monaryo Kotlin Multiplatform SDK'sının iOS köprüsü. Kotlin tarafı (iosMain) bu paketin `@_cdecl` ile dışa açtığı
// `monaryo_kmp_set_callbacks`, `monaryo_kmp_set_flow_notifications_callback`, `monaryo_kmp_set_purchase_intent_callback` ve `monaryo_kmp_invoke` simgelerini cinterop ile çağırır; paket çağrıları MonaryoSwift'e
// (StoreKit 2) iletir. Uygulamanın Xcode hedefine `MonaryoKMPBridge` ürünü eklenmelidir.
let package = Package(
    name: "MonaryoKMPBridge",
    platforms: [
        .iOS(.v15),
        .macOS(.v12),
    ],
    products: [
        .library(name: "MonaryoKMPBridge", targets: ["MonaryoKMPBridge"]),
    ],
    dependencies: [
        // Aynı depodaki yerel Swift SDK'sı (sdks/swift).
        .package(name: "MonaryoSwift", path: "../../swift"),
    ],
    targets: [
        .target(
            name: "MonaryoKMPBridge",
            dependencies: [.product(name: "MonaryoSwift", package: "MonaryoSwift")],
            path: "Sources/MonaryoKMPBridge"
        ),
        .testTarget(
            name: "MonaryoKMPBridgeTests",
            dependencies: ["MonaryoKMPBridge", .product(name: "MonaryoSwift", package: "MonaryoSwift")],
            path: "Tests/MonaryoKMPBridgeTests"
        ),
    ],
    swiftLanguageModes: [.v6]
)
