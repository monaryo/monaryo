import Foundation
import MonaryoSwift

/// Yerel paywall ve Customer Center sunumunun sonucu (Kotlin'de `PaywallResult` / `CustomerCenterResult`).
enum MonaryoKMPPresentationOutcome: Sendable {
    case purchased(CustomerInfo)
    case restored(CustomerInfo)
    /// Paywall kullanıcı tarafından kapatıldı.
    case cancelled
    /// Customer Center geri yükleme olmadan kapatıldı.
    case dismissed
}

#if canImport(UIKit) && !os(watchOS)
import UIKit

/// MonaryoSwift'in UIKit denetleyicilerini uygulamanın en üstteki görünüm denetleyicisi üzerinde modal olarak gösterir.
@MainActor
enum MonaryoKMPPresenter {
    /// Paywall'u tam ekran gösterir (kaydırarak kapatılamaz); satın alma ya da geri yüklemede kendisi kapatılır.
    static func presentPaywall(offering: Offering) async throws -> MonaryoKMPPresentationOutcome {
        let host = try presentingController()
        return await withCheckedContinuation { continuation in
            let completion = Completion(continuation)
            let box = ControllerBox()
            let controller = PaywallViewController(
                offering: offering,
                onPurchaseCompleted: { info in
                    // Geri çağrı verildiğinde denetleyici kendini kapatmaz.
                    box.dismiss()
                    completion.finish(.purchased(info))
                },
                onRestoreCompleted: { info in
                    box.dismiss()
                    completion.finish(.restored(info))
                },
                onDismiss: {
                    completion.finish(.cancelled)
                }
            )
            box.controller = controller
            controller.modalPresentationStyle = .fullScreen
            host.present(controller, animated: true)
        }
    }

    /// Customer Center'ı sayfa olarak gösterir; Kapat düğmesiyle kapanır. Ekran açıkken geri yükleme yapıldıysa
    /// sonuç `restored` olur.
    static func presentCustomerCenter(options: CustomerCenterOptions) async throws -> MonaryoKMPPresentationOutcome {
        let host = try presentingController()
        return await withCheckedContinuation { continuation in
            let completion = Completion(continuation)
            let controller = CustomerCenterViewController(
                options: options,
                onRestoreCompleted: { info in completion.lastRestore = info },
                onDismiss: {
                    completion.finish(completion.lastRestore.map(MonaryoKMPPresentationOutcome.restored) ?? .dismissed)
                }
            )
            controller.modalPresentationStyle = .pageSheet
            // Kaydırarak kapatma `onDismiss`'i tetiklemediği için kapatma yalnız Kapat düğmesiyle yapılır.
            controller.isModalInPresentation = true
            host.present(controller, animated: true)
        }
    }

    /// Etkin pencere sahnesindeki anahtar pencerenin en üstte sunulan denetleyicisi.
    private static func presentingController() throws -> UIViewController {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let active = scenes.filter { $0.activationState == .foregroundActive }
        let windows = (active.isEmpty ? scenes : active).flatMap(\.windows)
        var top = (windows.first { $0.isKeyWindow } ?? windows.first)?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        guard let top else {
            throw MonaryoKMPFailure(code: "presentation_unavailable", message: "Sunum için etkin pencere bulunamadı.")
        }
        return top
    }

    /// Devamı yalnız bir kez sonuçlandırır (kapatma ve satın alma geri çağrıları ardışık gelebilir).
    @MainActor
    private final class Completion {
        /// Customer Center açıkken yapılan son geri yüklemenin sonucu.
        var lastRestore: CustomerInfo?
        private var continuation: CheckedContinuation<MonaryoKMPPresentationOutcome, Never>?

        init(_ continuation: CheckedContinuation<MonaryoKMPPresentationOutcome, Never>) {
            self.continuation = continuation
        }

        func finish(_ outcome: MonaryoKMPPresentationOutcome) {
            continuation?.resume(returning: outcome)
            continuation = nil
        }
    }

    /// Denetleyici oluşturulmadan tanımlanan geri çağrıların onu kapatabilmesi için zayıf başvuru.
    @MainActor
    private final class ControllerBox {
        weak var controller: UIViewController?

        func dismiss() {
            guard let controller, controller.presentingViewController != nil, !controller.isBeingDismissed else { return }
            controller.dismiss(animated: true)
        }
    }
}
#endif
