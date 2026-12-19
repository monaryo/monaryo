#if os(iOS)
import Flutter
#elseif os(macOS)
import FlutterMacOS
#endif
import Foundation
#if canImport(AdServices)
import AdServices
#endif
#if os(iOS)
import StoreKit
import UIKit
#endif

/// Apple Ads ilişkilendirme jetonunu Dart katmanına verir. Jeton yalnız Dart istediğinde üretilir ve günlüğe yazılmaz.
/// Ayrıca `com.monaryo.flutter/store_messages` kanalında App Store iletilerini bekletir ve gösterir (iOS 16+).
public final class MonaryoFlutterPlugin: NSObject, FlutterPlugin {
    public static func register(with registrar: FlutterPluginRegistrar) {
        #if os(iOS)
        let messenger = registrar.messenger()
        #else
        let messenger = registrar.messenger
        #endif
        let channel = FlutterMethodChannel(name: "com.monaryo.flutter/apple_ads", binaryMessenger: messenger)
        registrar.addMethodCallDelegate(MonaryoFlutterPlugin(), channel: channel)
        let messages = FlutterMethodChannel(name: "com.monaryo.flutter/store_messages", binaryMessenger: messenger)
        messages.setMethodCallHandler { call, result in
            Self.handleStoreMessages(call, result: result)
        }
    }

    /// `defer`: iletileri bekletmeye başlar; `show`: bekleyenleri gösterir ve gösterilen sayıyı döndürür.
    /// iOS 16 öncesinde ve macOS'ta bir şey yapılmaz (`show` 0 döner).
    private static func handleStoreMessages(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "defer", "show":
            break
        default:
            return result(FlutterMethodNotImplemented)
        }
        #if os(iOS)
        if #available(iOS 16.0, *) {
            Task { @MainActor in
                if call.method == "defer" {
                    FlutterStoreMessages.shared.startDeferring()
                    result(nil)
                } else {
                    result(FlutterStoreMessages.shared.show())
                }
            }
            return
        }
        #endif
        result(call.method == "show" ? 0 : nil)
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        guard call.method == "attributionToken" else { return result(FlutterMethodNotImplemented) }
        // AdServices jetonu eşzamanlı üretir; ana iş parçacığı bekletilmez.
        DispatchQueue.global(qos: .utility).async {
            let value = Self.attributionToken()
            DispatchQueue.main.async { result(value) }
        }
    }

    private static func attributionToken() -> Any {
        #if canImport(AdServices)
        if #available(iOS 14.3, macOS 11.1, *) {
            do {
                return try AAAttribution.attributionToken()
            } catch {
                return FlutterError(code: "\((error as NSError).code)", message: "AAAttributionError", details: nil)
            }
        }
        #endif
        return FlutterError(code: "unsupported", message: "AdServices bu sürümde yok.", details: nil)
    }
}

#if os(iOS)
/// `StoreKit.Message.messages` akışını dinleyip iletileri Dart istediği ana kadar bekletir (MonaryoSwift ile aynı davranış).
@available(iOS 16.0, *)
@MainActor
private final class FlutterStoreMessages {
    static let shared = FlutterStoreMessages()

    private var pending: [Message] = []
    private var listener: Task<Void, Never>?

    /// Birden çok çağrı tek dinleyici kurar; dinleyici varken StoreKit iletileri kendisi göstermez.
    func startDeferring() {
        guard listener == nil else { return }
        listener = Task { [weak self] in
            for await message in Message.messages {
                self?.pending.append(message)
            }
        }
    }

    /// Bekleyen iletileri sırayla gösterir; gösterilen sayıyı ya da hata döndürür.
    func show() -> Any {
        guard !pending.isEmpty else { return 0 }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive })
            ?? scenes.first(where: { $0.activationState == .foregroundInactive }) else {
            return FlutterError(
                code: "presentation_unavailable",
                message: "App Store iletisi için ön planda etkin bir pencere sahnesi bulunamadı.",
                details: nil
            )
        }
        var shown = 0
        for message in pending {
            do {
                try message.display(in: scene)
            } catch {
                return FlutterError(code: "store_error", message: String(describing: error), details: nil)
            }
            pending.removeAll { $0 == message }
            shown += 1
        }
        return shown
    }
}
#endif
