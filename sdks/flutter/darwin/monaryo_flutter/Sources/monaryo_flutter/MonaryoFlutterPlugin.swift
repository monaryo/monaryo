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
/// Ayrıca `com.monaryo.flutter/store_messages` kanalında App Store iletilerini bekletir ve gösterir (iOS 16+),
/// `com.monaryo.flutter/refund` kanalında StoreKit 2 iade isteği ekranını açar (iOS 15+).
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
        // Customer Center iadesi (sözleşme 7.2): StoreKit'in uygulama içi iade ekranı.
        let refund = FlutterMethodChannel(name: "com.monaryo.flutter/refund", binaryMessenger: messenger)
        refund.setMethodCallHandler { call, result in
            Self.handleRefund(call, result: result)
        }
        // Uygulamadan web ödemesi (sözleşme 3.11.7): sayfayı uygulama içinde açar, kapanınca Dart'a `closed` gönderir.
        let web = FlutterMethodChannel(name: "com.monaryo.flutter/web_checkout", binaryMessenger: messenger)
        web.setMethodCallHandler { call, result in
            Task { @MainActor in FlutterWebCheckout.shared.handle(call, result: result, channel: web) }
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

    /// `beginRefundRequest`: `{productId, transactionId?}` ile işlemi bulur, iade ekranını açar ve
    /// `success` ya da `userCancelled` döndürür. iOS 15 öncesinde ve macOS'ta `unavailable` hatası döner;
    /// Dart katmanı bu durumda Apple'ın iade sayfasına düşer.
    private static func handleRefund(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        guard call.method == "beginRefundRequest" else { return result(FlutterMethodNotImplemented) }
        let arguments = call.arguments as? [String: Any]
        guard let productID = arguments?["productId"] as? String, !productID.isEmpty else {
            return result(FlutterError(code: "invalid_arguments", message: "productId zorunludur.", details: nil))
        }
        let transactionID = (arguments?["transactionId"] as? String).flatMap { UInt64($0) }
        #if os(iOS)
        if #available(iOS 15.0, *) {
            Task { @MainActor in
                result(await FlutterRefundRequest.begin(productID: productID, transactionID: transactionID))
            }
            return
        }
        #endif
        result(FlutterError(code: "unavailable", message: "İade ekranı bu sürümde yok.", details: nil))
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
/// StoreKit 2 iade isteği ekranı (MonaryoSwift `SystemStoreUI.beginRefundRequest` ile aynı davranış).
@available(iOS 15.0, *)
@MainActor
private enum FlutterRefundRequest {
    /// İşlemi kimliğiyle ya da ürünün bu cihazdaki son işlemiyle bulur ve ekranı ön plandaki sahnede açar.
    static func begin(productID: String, transactionID: UInt64?) async -> Any {
        guard let id = await resolveTransactionID(productID: productID, transactionID: transactionID) else {
            return FlutterError(
                code: "unavailable",
                message: "Ürünün App Store işlemi bu cihazda bulunamadı.",
                details: nil
            )
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive })
            ?? scenes.first(where: { $0.activationState == .foregroundInactive }) else {
            return FlutterError(
                code: "presentation_unavailable",
                message: "İade ekranı için ön planda etkin bir pencere sahnesi bulunamadı.",
                details: nil
            )
        }
        do {
            switch try await Transaction.beginRefundRequest(for: id, in: scene) {
            case .success: return "success"
            case .userCancelled: return "userCancelled"
            @unknown default: return "userCancelled"
            }
        } catch {
            return FlutterError(code: "store_error", message: String(describing: error), details: nil)
        }
    }

    private static func resolveTransactionID(productID: String, transactionID: UInt64?) async -> UInt64? {
        if let transactionID { return transactionID }
        guard let latest = await Transaction.latest(for: productID) else { return nil }
        switch latest {
        case .verified(let transaction), .unverified(let transaction, _):
            return transaction.id
        }
    }
}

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
