import Foundation
import UIKit

/// Hazır ekranın (paywall, Customer Center) kapanış sonucu.
enum PresentationOutcome: Sendable {
    case purchased(CustomerInfo)
    case restored(CustomerInfo)
    case cancelled
    case failed(any Error)
}

/// MonaryoSwift'in hazır ekranlarını React Native uygulamasının en üstteki görünüm denetleyicisinden modal
/// olarak gösterir ve ekran kapanana kadar bekler.
@MainActor
enum PresentationCoordinator {
    /// Paywall'u tam ekran gösterir (Android `Monaryo.presentPaywall` ile aynı davranış). Satın alma ya da geri
    /// yükleme tamamlanınca ekran kapanır; satın alma hatası paywall açıkken gösterilir.
    static func presentPaywall(offering: Offering) async throws -> PresentationOutcome {
        let presenter = try topViewController()
        return await withCheckedContinuation { continuation in
            let session = PresentationSession(continuation: continuation)
            let controller = PaywallViewController(
                offering: offering,
                onPurchaseCompleted: { info in session.dismissAndFinish(.purchased(info)) },
                onRestoreCompleted: { info in session.dismissAndFinish(.restored(info)) },
                onDismiss: { session.finish(.cancelled) }
            )
            // Tam ekran: kaydırarak kapatma yoktur, kapanış yalnız paywall'un kendi düğmesiyle olur.
            controller.modalPresentationStyle = .fullScreen
            session.present(controller, from: presenter)
        }
    }

    /// Customer Center'ı sayfa olarak gösterir. Kapanınca ekran açıkken geri yükleme yapıldıysa `restored`,
    /// değilse `cancelled` döner. Kaydırarak kapatma da desteklenir.
    static func presentCustomerCenter(options: CustomerCenterOptions) async throws -> PresentationOutcome {
        let presenter = try topViewController()
        return await withCheckedContinuation { continuation in
            let session = PresentationSession(continuation: continuation)
            let controller = CustomerCenterViewController(
                options: options,
                onRestoreCompleted: { info in session.restoredInfo = info },
                onDismiss: { session.finishDismissed() }
            )
            session.present(controller, from: presenter)
        }
    }

    /// Etkin sahnenin anahtar penceresinden başlayarak en üstte sunulan görünüm denetleyicisini bulur.
    private static func topViewController() throws -> UIViewController {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        let window = scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first
        guard var controller = window?.rootViewController else {
            throw MonaryoError.client(.init(code: .presentationUnavailable, message: "Ekranı göstermek için etkin bir pencere bulunamadı."))
        }
        while let presented = controller.presentedViewController, !presented.isBeingDismissed {
            controller = presented
        }
        return controller
    }
}

/// Tek bir sunumun durumu: sonucu bir kez bildirir ve kaydırarak kapatmayı yakalar.
@MainActor
private final class PresentationSession: NSObject, UIAdaptivePresentationControllerDelegate {
    private var continuation: CheckedContinuation<PresentationOutcome, Never>?
    private weak var controller: UIViewController?
    /// Customer Center açıkken yapılan son geri yüklemenin sonucu.
    var restoredInfo: CustomerInfo?
    /// Oturum, ekran kapanana kadar denetleyicinin geri çağrılarıyla tutulur; döngü sonuç bildirilince kırılır.
    private var retainedSelf: PresentationSession?

    init(continuation: CheckedContinuation<PresentationOutcome, Never>) {
        self.continuation = continuation
        super.init()
        retainedSelf = self
    }

    func present(_ controller: UIViewController, from presenter: UIViewController) {
        self.controller = controller
        controller.presentationController?.delegate = self
        presenter.present(controller, animated: true)
    }

    /// Denetleyiciyi kapatır, ardından sonucu bildirir.
    func dismissAndFinish(_ outcome: PresentationOutcome) {
        guard continuation != nil else { return }
        if let controller, controller.presentingViewController != nil, !controller.isBeingDismissed {
            controller.dismiss(animated: true) { [self] in finish(outcome) }
        } else {
            finish(outcome)
        }
    }

    /// Kullanıcı ekranı kapattı: açıkken geri yükleme yapıldıysa `restored`, değilse `cancelled`.
    func finishDismissed() {
        finish(restoredInfo.map(PresentationOutcome.restored) ?? .cancelled)
    }

    func finish(_ outcome: PresentationOutcome) {
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(returning: outcome)
        retainedSelf = nil
    }

    // Kaydırarak kapatma: denetleyicinin kendi `onDismiss` geri çağrısı çalışmaz.
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        finishDismissed()
    }
}
