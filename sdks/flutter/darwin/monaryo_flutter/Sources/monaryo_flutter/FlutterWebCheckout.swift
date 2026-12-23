#if os(iOS)
import Flutter
import SafariServices
import UIKit
#elseif os(macOS)
import AppKit
import FlutterMacOS
#endif
import Foundation

/// Web ödeme sayfasını gösterir (sözleşme 3.11.7). iOS'ta `SFSafariViewController`; kullanıcı kapatınca kanala `closed`
/// gönderilir. macOS'ta varsayılan tarayıcı açılır (kapanış bilinmez; Dart durumu sorarak bekler).
@MainActor
final class FlutterWebCheckout: NSObject {
    static let shared = FlutterWebCheckout()

    private weak var channel: FlutterMethodChannel?
    #if os(iOS)
    private var controller: SFSafariViewController?
    #endif

    func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult, channel: FlutterMethodChannel) {
        self.channel = channel
        switch call.method {
        case "open":
            guard let args = call.arguments as? [String: Any], let raw = args["url"] as? String,
                  let url = URL(string: raw), url.scheme == "https" else {
                return result(false)
            }
            result(open(url))
        case "dismiss":
            dismiss()
            result(nil)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func open(_ url: URL) -> Bool {
        #if os(iOS)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first,
              var top = (scene.keyWindow ?? scene.windows.first { !$0.isHidden })?.rootViewController else { return false }
        while let next = top.presentedViewController { top = next }
        let safari = SFSafariViewController(url: url)
        safari.delegate = self
        safari.dismissButtonStyle = .close
        controller = safari
        top.present(safari, animated: true)
        return true
        #elseif os(macOS)
        return NSWorkspace.shared.open(url)
        #endif
    }

    private func dismiss() {
        #if os(iOS)
        controller?.dismiss(animated: true)
        controller = nil
        #endif
    }
}

#if os(iOS)
extension FlutterWebCheckout: SFSafariViewControllerDelegate {
    nonisolated func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
        Task { @MainActor in
            self.controller = nil
            self.channel?.invokeMethod("closed", arguments: nil)
        }
    }
}
#endif
