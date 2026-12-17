import Foundation
// SPM'de MonaryoSwift ayrı hedeftir; CocoaPods'ta aynı modülde derlenir.
#if canImport(MonaryoSwift)
import MonaryoSwift
#endif
import UIKit

/// Modal sunumun yapılacağı denetleyiciyi verir (Capacitor'da `bridge.viewController`).
typealias PresenterProvider = @MainActor @Sendable () -> UIViewController?

/// `presentPaywall` / `presentCustomerCenter` sonucu.
enum PresentationOutcome: Sendable {
    case purchased(CustomerInfo)
    case restored(CustomerInfo)
    case cancelled
    case error(BridgeFailure)

    /// JS'teki `PresentationOutcome` değeri.
    var result: String {
        switch self {
        case .purchased: return "purchased"
        case .restored: return "restored"
        case .cancelled: return "cancelled"
        case .error: return "error"
        }
    }
}

/// MonaryoSwift'in UIKit denetleyicilerini (`PaywallViewController`, `CustomerCenterViewController`) modal gösterir
/// ve kullanıcının eylemini tek bir `PresentationOutcome` olarak bildirir.
@MainActor
enum PresentationCoordinator {
    static func presentPaywall(offering: Offering, presenter: PresenterProvider) async -> PresentationOutcome {
        await withCheckedContinuation { continuation in
            let session = PresentationSession { continuation.resume(returning: $0) }
            // onPurchaseCompleted verildiğinde denetleyici kendini kapatmaz; sonuç bildirilip burada kapatılır.
            let controller = PaywallViewController(
                offering: offering,
                onPurchaseCompleted: { info in session.close(with: .purchased(info)) },
                onRestoreCompleted: { info in session.close(with: .restored(info)) },
                onDismiss: { session.finish(.cancelled) }
            )
            session.userDismissalOutcome = { .cancelled }
            session.present(controller, from: presenter())
        }
    }

    /// Akışı (`FlowViewController`) tam ekran gösterir ve kapanınca sonucunu döndürür. Denetleyici akış bitince kendini
    /// kapatır ve sonucu kapandıktan sonra bir kez bildirir.
    static func presentFlow(_ flow: MonaryoFlow, options: FlowOptions, presenter: PresenterProvider) async throws -> FlowResult {
        guard let root = presenter() else {
            throw BridgeFailure(
                code: "presentation_unavailable",
                message: "Sunum yapılacak görünüm denetleyicisi yok (Capacitor bridge.viewController)."
            )
        }
        return try await withCheckedThrowingContinuation { continuation in
            let controller = FlowViewController(flow: flow, options: options) { result in
                continuation.resume(with: result)
            }
            PresentationSession.topmost(from: root).present(controller, animated: true)
        }
    }

    static func presentCustomerCenter(options: CustomerCenterOptions, presenter: PresenterProvider) async -> PresentationOutcome {
        await withCheckedContinuation { continuation in
            let session = PresentationSession { continuation.resume(returning: $0) }
            let controller = CustomerCenterViewController(
                options: options,
                onRestoreCompleted: { info in session.lastRestore = info },
                onDismiss: { session.finish(session.userDismissalOutcome()) }
            )
            session.userDismissalOutcome = { [weak session] in
                session?.lastRestore.map(PresentationOutcome.restored) ?? .cancelled
            }
            session.present(controller, from: presenter())
        }
    }
}

/// Tek bir modal sunumun durumu. Sonuç bir kez verilir; kapatma düğmesi, aşağı kaydırarak kapatma ve ekran
/// eylemleri aynı sonuçlandırıcıdan geçer. Denetleyicinin geri çağrıları oturumu tuttuğu için oturum ekran açık
/// kaldıkça yaşar.
@MainActor
final class PresentationSession: NSObject, UIAdaptivePresentationControllerDelegate {
    private var completion: ((PresentationOutcome) -> Void)?
    private weak var controller: UIViewController?
    /// Kullanıcı ekranı kapattığında (düğme ya da kaydırma) verilecek sonuç.
    var userDismissalOutcome: () -> PresentationOutcome = { .cancelled }
    /// Customer Center'da ekran açıkken yapılan son başarılı geri yükleme.
    var lastRestore: CustomerInfo?

    init(completion: @escaping (PresentationOutcome) -> Void) {
        self.completion = completion
    }

    func present(_ controller: UIViewController, from root: UIViewController?) {
        guard let presenter = root.map(Self.topmost) else {
            finish(.error(BridgeFailure(
                code: "presentation_unavailable",
                message: "Sunum yapılacak görünüm denetleyicisi yok (Capacitor bridge.viewController)."
            )))
            return
        }
        self.controller = controller
        controller.presentationController?.delegate = self
        presenter.present(controller, animated: true)
    }

    /// Sonucu bildirir ve denetleyiciyi kapatır.
    func close(with outcome: PresentationOutcome) {
        finish(outcome)
        if let controller, controller.presentingViewController != nil, !controller.isBeingDismissed {
            controller.dismiss(animated: true)
        }
    }

    func finish(_ outcome: PresentationOutcome) {
        guard let completion else { return }
        self.completion = nil
        completion(outcome)
    }

    // Aşağı kaydırarak kapatma (sayfa sunumu) kapatma düğmesiyle aynı sonucu verir.
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        finish(userDismissalOutcome())
    }

    /// Zaten bir denetleyici sunuluyorsa en üsttekinden sunulur.
    fileprivate static func topmost(from root: UIViewController) -> UIViewController {
        var top = root
        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }
}
