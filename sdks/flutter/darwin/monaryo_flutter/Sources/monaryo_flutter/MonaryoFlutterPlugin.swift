#if os(iOS)
import Flutter
#elseif os(macOS)
import FlutterMacOS
#endif
import Foundation
#if canImport(AdServices)
import AdServices
#endif

/// Apple Ads ilişkilendirme jetonunu Dart katmanına verir. Jeton yalnız Dart istediğinde üretilir ve günlüğe yazılmaz.
public final class MonaryoFlutterPlugin: NSObject, FlutterPlugin {
    public static func register(with registrar: FlutterPluginRegistrar) {
        #if os(iOS)
        let messenger = registrar.messenger()
        #else
        let messenger = registrar.messenger
        #endif
        let channel = FlutterMethodChannel(name: "com.monaryo.flutter/apple_ads", binaryMessenger: messenger)
        registrar.addMethodCallDelegate(MonaryoFlutterPlugin(), channel: channel)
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
