import Foundation
import StoreKit
import UIKit

/// React Native Turbo Module'ü (MonaryoReactNative.mm) ile MonaryoSwift arasındaki köprü.
///
/// Bütün iş MonaryoSwift'te yapılır (önbellek, anonim kimlik, StoreKit 2, doğrulama, `Transaction.updates`).
/// Bu sınıf yalnız çağrıları iletir, modelleri JS'in beklediği JSON biçimine çevirir ve hataları
/// `reject(code, message, NSError(userInfo: status, traceId, detail, fields))` biçiminde döndürür.
@objc(MonaryoRNBridge)
public final class MonaryoRNBridge: NSObject, @unchecked Sendable {
    public typealias Resolve = (Any?) -> Void
    public typealias Reject = (String, String, NSError?) -> Void

    private let state = BridgeState()

    /// `CustomerInfo` değiştiğinde JSON metniyle çağrılır; Turbo Module bunu JS olayına çevirir.
    @objc public var customerInfoHandler: ((String) -> Void)? {
        get { state.handler }
        set { state.handler = newValue }
    }

    /// Açık akış bildirim izni istediğinde istek kimliğiyle çağrılır; Turbo Module bunu JS olayına çevirir. Yanıt
    /// `resolveFlowNotifications` ile gelir.
    @objc public var flowNotificationsHandler: ((String) -> Void)? {
        get { state.flowNotifications.handler }
        set { state.flowNotifications.handler = newValue }
    }

    /// App Store'dan başlatılan satın almada `{ requestId, productIdentifier, winBackOfferIdentifier }` JSON'uyla çağrılır;
    /// Turbo Module bunu JS olayına çevirir. Karar `resolvePurchaseIntent` ile gelir.
    @objc public var purchaseIntentHandler: ((String) -> Void)? {
        get { state.purchaseIntents.handler }
        set { state.purchaseIntents.handler = newValue }
    }

    deinit {
        state.stopObserving()
        state.flowNotifications.cancelAll()
        state.purchaseIntents.cancelAll()
    }

    // MARK: - Yapılandırma

    @objc public func configure(
        apiKey: String,
        appUserId: String?,
        baseUrl: String?,
        entitlementVerification: String,
        signingPublicKeys: [String],
        useTestStore: Bool,
        observerMode: Bool,
        handlesPurchaseIntents: Bool,
        offlinePurchaseAccess: NSNumber?,
        resolve: @escaping Resolve,
        reject: @escaping Reject
    ) {
        let promise = Promise(resolve: resolve, reject: reject)
        do {
            let url: URL
            if let baseUrl {
                guard let parsed = URL(string: baseUrl) else {
                    throw MonaryoError.invalidConfiguration(reason: "baseUrl geçerli bir adres değil.")
                }
                url = parsed
            } else {
                url = Monaryo.defaultBaseURL
            }
            guard let verificationMode = EntitlementVerificationMode(rawValue: entitlementVerification) else {
                throw MonaryoError.invalidConfiguration(reason: "entitlementVerification geçersiz: \(entitlementVerification)")
            }
            // JS dinleyicisi yoksa işleyici verilmez: yerel SDK satın almayı kendisi tamamlar (varsayılan davranış).
            let intentHandler: PurchaseIntentHandler?
            if handlesPurchaseIntents {
                let intents = state.purchaseIntents
                intentHandler = { intent in await intents.decide(intent) }
            } else {
                intentHandler = nil
            }
            let instance = try Monaryo.configure(
                apiKey: apiKey,
                appUserID: appUserId,
                baseURL: url,
                entitlementVerification: verificationMode,
                // Boş liste "gömülü anahtar yok" demektir; anahtarlar /sdk/v1/keys ile alınır.
                signingPublicKeys: signingPublicKeys.isEmpty ? nil : signingPublicKeys,
                useTestStore: useTestStore,
                observerMode: observerMode,
                offlinePurchaseAccess: offlinePurchaseAccess?.boolValue,
                purchaseIntentHandler: intentHandler
            )
            state.replace(instance: instance) { [weak self] info in
                guard let self, let json = try? BridgeJSON.string(from: BridgeJSON.customerInfoObject(info)) else { return }
                self.state.handler?(json)
            }
            promise.resolve(nil)
        } catch {
            promise.reject(error)
        }
    }

    @objc public var isConfigured: Bool {
        state.instance != nil
    }

    /// `Monaryo.logLevel` değerini ayarlar; `configure` çağrısından önce de kullanılabilir.
    @objc public func setLogLevel(level: String, resolve: @escaping Resolve, reject: @escaping Reject) {
        let promise = Promise(resolve: resolve, reject: reject)
        guard let logLevel = BridgeJSON.logLevel(named: level) else {
            promise.reject(BridgeError(code: "validation_failed", message: "Geçersiz günlük düzeyi: \(level)"))
            return
        }
        Monaryo.logLevel = logLevel
        promise.resolve(nil)
    }

    // MARK: - Kimlik

    @objc public func getAppUserId(resolve: @escaping Resolve, reject: @escaping Reject) {
        run(resolve, reject) { monaryo in await monaryo.appUserID }
    }

    @objc public func isAnonymous(resolve: @escaping Resolve, reject: @escaping Reject) {
        run(resolve, reject) { monaryo in NSNumber(value: await monaryo.isAnonymous) }
    }

    @objc(logInWithAppUserId:resolve:reject:)
    public func logIn(appUserId: String, resolve: @escaping Resolve, reject: @escaping Reject) {
        run(resolve, reject) { monaryo in
            let result = try await monaryo.logIn(appUserId)
            return try BridgeJSON.string(from: [
                "customerInfo": try BridgeJSON.customerInfoObject(result.customerInfo),
                "created": result.created,
            ])
        }
    }

    @objc public func logOut(resolve: @escaping Resolve, reject: @escaping Reject) {
        run(resolve, reject) { [state] monaryo in
            state.clearOfferings()
            return try BridgeJSON.string(from: try BridgeJSON.customerInfoObject(try await monaryo.logOut()))
        }
    }

    @objc(redeemWebPurchaseWithCodeOrUrl:resolve:reject:)
    public func redeemWebPurchase(codeOrUrl: String, resolve: @escaping Resolve, reject: @escaping Reject) {
        run(resolve, reject) { monaryo in
            try BridgeJSON.string(from: try BridgeJSON.customerInfoObject(try await monaryo.redeemWebPurchase(codeOrUrl)))
        }
    }

    @objc(purchaseOnWebWithOfferingIdentifier:packageIdentifier:couponCode:resolve:reject:)
    public func purchaseOnWeb(
        offeringIdentifier: String,
        packageIdentifier: String,
        couponCode: String?,
        resolve: @escaping Resolve,
        reject: @escaping Reject
    ) {
        run(resolve, reject) { [state] monaryo in
            let package = try await state.resolvePackage(monaryo, offering: offeringIdentifier, identifier: packageIdentifier)
            let info = try await monaryo.purchaseOnWeb(package: package, couponCode: couponCode)
            return try BridgeJSON.string(from: try BridgeJSON.customerInfoObject(info))
        }
    }

    @objc(isWebPurchaseAvailableWithOfferingIdentifier:packageIdentifier:resolve:reject:)
    public func isWebPurchaseAvailable(offeringIdentifier: String, packageIdentifier: String, resolve: @escaping Resolve, reject: @escaping Reject) {
        run(resolve, reject) { [state] monaryo in
            let package = try await state.resolvePackage(monaryo, offering: offeringIdentifier, identifier: packageIdentifier)
            return NSNumber(value: await monaryo.isWebPurchaseAvailable(package: package))
        }
    }

    // MARK: - Abone bilgisi, teklifler, satın alma

    @objc public func getCustomerInfo(forceRefresh: Bool, resolve: @escaping Resolve, reject: @escaping Reject) {
        run(resolve, reject) { monaryo in
            try BridgeJSON.string(from: try BridgeJSON.customerInfoObject(try await monaryo.customerInfo(forceRefresh: forceRefresh)))
        }
    }

    @objc public func getOfferings(placement: String?, resolve: @escaping Resolve, reject: @escaping Reject) {
        run(resolve, reject) { [state] monaryo in
            let offerings = try await monaryo.offerings(placement: placement)
            state.store(offerings: offerings, placement: placement)
            return try BridgeJSON.string(from: try BridgeJSON.offeringsObject(offerings))
        }
    }

    @objc public func purchasePackage(
        offeringIdentifier: String,
        packageIdentifier: String,
        offerJson: String?,
        resolve: @escaping Resolve,
        reject: @escaping Reject
    ) {
        run(resolve, reject) { [state] monaryo in
            let offer = try offerJson.map(BridgeJSON.offer(from:))
            let package = try await state.resolvePackage(monaryo, offering: offeringIdentifier, identifier: packageIdentifier)
            let result: PurchaseResult
            if let offer {
                result = try await monaryo.purchase(package: package, offer: offer)
            } else {
                result = try await monaryo.purchase(package: package)
            }
            return try BridgeJSON.purchaseResultString(result)
        }
    }

    /// App Store'da plan değişimini abonelik grubu yönetir; Play'e özgü değişim kipi ve eski ürün burada kullanılmaz.
    @objc public func changeSubscription(
        offeringIdentifier: String,
        packageIdentifier: String,
        resolve: @escaping Resolve,
        reject: @escaping Reject
    ) {
        run(resolve, reject) { [state] monaryo in
            let package = try await state.resolvePackage(monaryo, offering: offeringIdentifier, identifier: packageIdentifier)
            return try BridgeJSON.purchaseResultString(try await monaryo.changeSubscription(to: package))
        }
    }

    /// Gözlemci kipinde uygulamanın kendi satın almasını bildirir.
    @objc public func recordPurchase(requestJson: String, resolve: @escaping Resolve, reject: @escaping Reject) {
        run(resolve, reject) { monaryo in
            let request = try BridgeJSON.request(BridgeJSON.RecordPurchaseRequest.self, from: requestJson, what: "Satın alma kaydı")
            guard let transactionId = request.transactionId, !transactionId.isEmpty else {
                throw BridgeError(code: "validation_failed", message: "iOS'ta recordPurchase transactionId ister.")
            }
            let info = try await monaryo.recordPurchase(
                transactionID: transactionId, productID: request.productId, presentedOfferingID: request.presentedOfferingId)
            return try BridgeJSON.string(from: try BridgeJSON.customerInfoObject(info))
        }
    }

    /// `syncWithAppStore` doğruysa önce `AppStore.sync()` çağrılır (kullanıcıdan parola istenebilir).
    @objc public func restorePurchases(syncWithAppStore: Bool, resolve: @escaping Resolve, reject: @escaping Reject) {
        run(resolve, reject) { monaryo in
            let info = try await monaryo.restorePurchases(syncWithAppStore: syncWithAppStore)
            return try BridgeJSON.string(from: try BridgeJSON.customerInfoObject(info))
        }
    }

    /// `deferStoreMessages` ile bekletilen App Store iletilerini gösterir (iOS 16+); bekleyen ileti yoksa bir şey yapmaz.
    @objc public func showInAppMessages(resolve: @escaping Resolve, reject: @escaping Reject) {
        let promise = Promise(resolve: resolve, reject: reject)
        if #available(iOS 16.0, *) {
            Task { @MainActor in
                do {
                    _ = try Monaryo.showStoreMessages()
                    promise.resolve(nil)
                } catch {
                    promise.reject(error)
                }
            }
        } else {
            promise.resolve(nil)
        }
    }

    /// App Store iletilerini `showInAppMessages` çağrılana kadar bekletir (iOS 16+; öncesinde bir şey yapmaz).
    @objc public func deferStoreMessages(resolve: @escaping Resolve, reject: @escaping Reject) {
        let promise = Promise(resolve: resolve, reject: reject)
        if #available(iOS 16.0, *) {
            Task { @MainActor in
                Monaryo.deferStoreMessages()
                promise.resolve(nil)
            }
        } else {
            promise.resolve(nil)
        }
    }

    // MARK: - App Store'dan başlatılan satın alma

    /// JS'teki `onPurchaseIntent` dinleyicisinin kararını bekleyen yerel SDK'ya iletir.
    @objc public func resolvePurchaseIntent(requestId: String, decision: String) {
        state.purchaseIntents.resolve(requestId, decision: decision == "defer" ? .deferPurchase : .purchaseNow)
    }

    /// Ertelenen App Store satın almasını başlatır; başarıyla tamamlanınca niyet bırakılır.
    @objc public func purchaseIntent(productIdentifier: String, resolve: @escaping Resolve, reject: @escaping Reject) {
        run(resolve, reject) { [state] monaryo in
            guard let intent = state.purchaseIntents.deferredIntent(productIdentifier) else {
                throw BridgeError(
                    code: "product_not_available",
                    message: "Bu ürün için ertelenmiş App Store satın alması yok: \(productIdentifier)")
            }
            let result = try await monaryo.purchase(intent: intent)
            state.purchaseIntents.forget(productIdentifier)
            return try BridgeJSON.purchaseResultString(result)
        }
    }

    // MARK: - Teklifler (sözleşme 3.8)

    @objc public func getOffers(productId: String?, resolve: @escaping Resolve, reject: @escaping Reject) {
        run(resolve, reject) { monaryo in
            let offers = try await monaryo.offers(productID: productId)
            return try BridgeJSON.string(from: ["offers": offers.map(BridgeJSON.offerObject)])
        }
    }

    /// App Store teklif kodu ekranını gösterir. iOS'ta teklif bilgisi gerekmez; `offerJson` yalnız
    /// biçim denetimi için çözülür (Google teklifi verilirse `offer_not_supported`).
    @objc public func presentOfferCodeRedemption(offerJson: String?, resolve: @escaping Resolve, reject: @escaping Reject) {
        run(resolve, reject) { monaryo in
            if let offerJson {
                let offer = try BridgeJSON.offer(from: offerJson)
                guard offer.store == .apple, offer.kind == .offerCode else {
                    throw BridgeError(code: "offer_not_supported", message: "iOS'ta yalnız Apple teklif kodu (offer_code) kullanılabilir.")
                }
            }
            try await monaryo.presentOfferCodeRedeemSheet()
            return NSNull()
        }
    }

    // MARK: - Hazır ekranlar (paywall, Customer Center)

    /// Teklifin paywall'unu en üstteki görünüm denetleyicisinden tam ekran modal gösterir. Ekran kapanınca
    /// `{ result, customerInfo?, error? }` JSON'uyla çözülür; gösterim hataları da `error` sonucu olarak döner.
    @objc public func presentPaywall(
        offeringIdentifier: String?,
        placement: String?,
        resolve: @escaping Resolve,
        reject: @escaping Reject
    ) {
        runPresentation(resolve, reject) { [state] monaryo in
            guard !monaryo.observerMode else { throw MonaryoError.observerModeActive }
            let offerings = try await monaryo.offerings(placement: placement)
            state.store(offerings: offerings, placement: placement)
            let offering: Offering? = offeringIdentifier.map { offerings[$0] } ?? offerings.current
            guard let offering else {
                let name = offeringIdentifier.map { "'\($0)' teklifi" } ?? "Geçerli (current) teklif"
                throw MonaryoError.paywallUnavailable(reason: "\(name) bulunamadı.")
            }
            try offering.validatePaywall()
            return try await PresentationCoordinator.presentPaywall(offering: offering)
        }
    }

    /// Customer Center'ı en üstteki görünüm denetleyicisinden modal gösterir.
    @objc public func presentCustomerCenter(optionsJson: String, resolve: @escaping Resolve, reject: @escaping Reject) {
        runPresentation(resolve, reject) { _ in
            let options = try BridgeJSON.customerCenterOptions(from: optionsJson)
            return try await PresentationCoordinator.presentCustomerCenter(options: options)
        }
    }

    // MARK: - Karşılama akışı (sözleşme 7.4)

    /// Akışı indirir ve en üstteki görünüm denetleyicisinden tam ekran gösterir. Akış kapanınca
    /// `{ status, answers, lastScreenId }` JSON'uyla çözülür; indirme ve gösterim hataları `status: "error"` olarak döner.
    /// `handlesNotifications` doğruysa bildirim izni JS'teki geri çağrıya bırakılır; değilse akış hemen sürer.
    @objc public func presentFlow(
        flowId: String,
        handlesNotifications: Bool,
        resolve: @escaping Resolve,
        reject: @escaping Reject
    ) {
        run(resolve, reject) { [state] monaryo in
            var options = FlowOptions()
            if handlesNotifications {
                options.onRequestNotifications = { await state.flowNotifications.request() }
            }
            let object: [String: Any]
            do {
                object = BridgeJSON.flowObject(try await monaryo.presentFlow(flowId, options: options))
            } catch {
                object = BridgeJSON.flowErrorObject(error)
            }
            // Akış izin beklenirken kapandıysa yanıtsız kalan istek bırakılır.
            state.flowNotifications.cancelAll()
            return try BridgeJSON.string(from: object)
        }
    }

    /// Yayındaki akışı indirir; `{ id, version, document }` JSON'uyla çözülür (belge sunucunun gönderdiği haliyle).
    @objc public func getFlow(flowId: String, resolve: @escaping Resolve, reject: @escaping Reject) {
        run(resolve, reject) { monaryo in
            try BridgeJSON.flowDocumentString(try await monaryo.getFlow(flowId))
        }
    }

    /// JS'teki `onRequestNotifications` geri çağrısının sonucunu bekleyen akışa iletir.
    @objc public func resolveFlowNotifications(requestId: String, granted: Bool) {
        state.flowNotifications.resolve(requestId, granted: granted)
    }

    // MARK: - Oyun cüzdanı (sözleşme 3.10)

    @objc public func getWallet(resolve: @escaping Resolve, reject: @escaping Reject) {
        run(resolve, reject) { monaryo in try BridgeJSON.contractString(try await monaryo.wallet()) }
    }

    @objc public func getWalletTransactions(queryJson: String, resolve: @escaping Resolve, reject: @escaping Reject) {
        run(resolve, reject) { monaryo in
            let query = try BridgeJSON.request(BridgeJSON.WalletQuery.self, from: queryJson)
            return try BridgeJSON.contractString(
                try await monaryo.walletTransactions(currency: query.currency, limit: query.limit, cursor: query.cursor))
        }
    }

    @objc public func spendCurrency(requestJson: String, resolve: @escaping Resolve, reject: @escaping Reject) {
        run(resolve, reject) { monaryo in
            let request = try BridgeJSON.request(BridgeJSON.SpendRequest.self, from: requestJson)
            return try BridgeJSON.contractString(try await monaryo.spendCurrency(
                request.currency, amount: request.amount, reference: request.reference, idempotencyKey: request.idempotencyKey))
        }
    }

    // MARK: - Öznitelikler

    @objc public func setAttributes(attributesJson: String, resolve: @escaping Resolve, reject: @escaping Reject) {
        run(resolve, reject) { monaryo in
            let attributes = try BridgeJSON.attributes(from: attributesJson)
            let result = try await monaryo.setAttributes(attributes)
            return try BridgeJSON.string(from: [
                "updated": result.updated,
                "deleted": result.deleted,
                "ignored": result.ignored,
            ])
        }
    }

    /// Apple Ads ilişkilendirme jetonunu Monaryo'ya gönderir.
    @objc public func collectAppleAdsAttribution(resolve: @escaping Resolve, reject: @escaping Reject) {
        run(resolve, reject) { monaryo in
            try await monaryo.collectAppleAdsAttribution().rawValue
        }
    }

    /// Paywall metinlerindeki `{{custom.ad}}` değerleri; ad ve uzunluk denetimi yerel SDK'dadır.
    @objc public func setPaywallVariables(variablesJson: String, resolve: @escaping Resolve, reject: @escaping Reject) {
        run(resolve, reject) { monaryo in
            monaryo.setPaywallVariables(try BridgeJSON.attributes(from: variablesJson).compactMapValues { $0 })
            return NSNull()
        }
    }

    // MARK: - İç işleyiş

    /// Hazır ekran işlemi: yapılandırılmamış SDK dışındaki bütün hatalar promise'i reddetmez, `error`
    /// sonucuyla çözer (JS tarafı tek tip `PresentationResult` bekler).
    private func runPresentation(
        _ resolve: @escaping Resolve,
        _ reject: @escaping Reject,
        operation: @escaping @Sendable (Monaryo) async throws -> PresentationOutcome
    ) {
        run(resolve, reject) { monaryo in
            let outcome: PresentationOutcome
            do {
                outcome = try await operation(monaryo)
            } catch {
                outcome = .failed(error)
            }
            return try BridgeJSON.string(from: try BridgeJSON.presentationObject(outcome))
        }
    }

    /// Yapılandırılmış örnekle işlemi arka planda çalıştırır ve promise'i sonuçlandırır.
    private func run(
        _ resolve: @escaping Resolve,
        _ reject: @escaping Reject,
        operation: @escaping @Sendable (Monaryo) async throws -> any Sendable
    ) {
        let promise = Promise(resolve: resolve, reject: reject)
        guard let monaryo = state.instance else {
            promise.reject(BridgeError(code: "not_configured", message: "Önce Monaryo.configure({ apiKey }) çağrılmalıdır."))
            return
        }
        Task {
            do {
                promise.resolve(try await operation(monaryo))
            } catch {
                promise.reject(error)
            }
        }
    }
}

// MARK: - Yardımcı tipler

/// Köprünün kendi ürettiği hatalar (ör. yapılandırılmamış SDK, bulunamayan paket).
struct BridgeError: Error {
    let code: String
    let message: String
}

/// React Native promise blokları; Swift eşzamanlılık denetimi için kutulanır. RN blokları iş parçacığı
/// güvenlidir ve yalnız bir kez çağrılır.
final class Promise: @unchecked Sendable {
    private let resolveBlock: MonaryoRNBridge.Resolve
    private let rejectBlock: MonaryoRNBridge.Reject

    init(resolve: @escaping MonaryoRNBridge.Resolve, reject: @escaping MonaryoRNBridge.Reject) {
        resolveBlock = resolve
        rejectBlock = reject
    }

    func resolve(_ value: Any?) {
        resolveBlock(value)
    }

    func reject(_ error: Error) {
        let (code, message, userInfo) = Self.describe(error)
        rejectBlock(code, message, NSError(domain: "com.monaryo.reactnative", code: 0, userInfo: userInfo))
    }

    /// Hatayı JS'in beklediği `code`, ileti ve `userInfo` alanlarına ayırır.
    static func describe(_ error: Error) -> (code: String, message: String, userInfo: [String: Any]) {
        var userInfo: [String: Any] = [:]
        switch error {
        case let error as MonaryoError:
            userInfo["code"] = error.code
            if let status = error.status { userInfo["status"] = status }
            if let traceId = error.traceId { userInfo["traceId"] = traceId }
            if case .server(let server) = error, let detail = server.detail, !detail.isEmpty { userInfo["detail"] = detail }
            if !error.fields.isEmpty { userInfo["fields"] = error.fields }
            // Mağaza kaynaklı hatanın nedeni ve ham mağaza kodu (sözleşme 7.5); `code` değişmez.
            if let failureReason = error.failureReason { userInfo["failureReason"] = failureReason }
            if let storeCode = error.storeCode { userInfo["storeCode"] = storeCode }
            let message = error.errorDescription ?? error.code
            userInfo[NSLocalizedDescriptionKey] = message
            return (error.code, message, userInfo)
        case let error as BridgeError:
            userInfo["code"] = error.code
            userInfo[NSLocalizedDescriptionKey] = error.message
            return (error.code, error.message, userInfo)
        case is CancellationError:
            let message = "İşlem iptal edildi."
            userInfo["code"] = "unknown_error"
            userInfo[NSLocalizedDescriptionKey] = message
            return ("unknown_error", message, userInfo)
        default:
            let message = error.localizedDescription
            userInfo["code"] = "unknown_error"
            userInfo[NSLocalizedDescriptionKey] = message
            return ("unknown_error", message, userInfo)
        }
    }
}

/// Açık akışın yanıt bekleyen bildirim izni istekleri. İstek JS'e olayla gider, yanıt `resolve` ile gelir.
final class FlowNotificationRequests: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: [String: CheckedContinuation<Bool, Never>] = [:]
    private var currentHandler: ((String) -> Void)?

    var handler: ((String) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return currentHandler
        }
        set {
            lock.lock()
            currentHandler = newValue
            lock.unlock()
        }
    }

    /// İzni uygulamaya sorar; dinleyen yoksa izin verilmemiş sayılır ve akış sürer.
    func request() async -> Bool {
        guard let handler else { return false }
        let requestId = UUID().uuidString
        return await withCheckedContinuation { continuation in
            store(continuation, for: requestId)
            handler(requestId)
        }
    }

    func resolve(_ requestId: String, granted: Bool) {
        lock.lock()
        let continuation = pending.removeValue(forKey: requestId)
        lock.unlock()
        continuation?.resume(returning: granted)
    }

    /// Yanıtsız kalan istekleri izin verilmemiş olarak kapatır.
    func cancelAll() {
        lock.lock()
        let waiting = pending.values
        pending = [:]
        lock.unlock()
        for continuation in waiting { continuation.resume(returning: false) }
    }

    private func store(_ continuation: CheckedContinuation<Bool, Never>, for requestId: String) {
        lock.lock()
        pending[requestId] = continuation
        lock.unlock()
    }
}

/// App Store'dan başlatılan satın almaların (`StorePurchaseIntent`) JS kararını bekleyen istekleri ve ertelenen niyetler.
/// İstek JS'e olayla gider, karar `resolve` ile gelir.
final class PurchaseIntentRequests: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: [String: CheckedContinuation<PurchaseIntentDecision, Never>] = [:]
    /// Ürün kimliği → uygulamanın ertelediği niyet; `purchaseIntent(productIdentifier:)` ile satın alınana dek tutulur.
    private var deferred: [String: StorePurchaseIntent] = [:]
    private var currentHandler: ((String) -> Void)?

    var handler: ((String) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return currentHandler
        }
        set {
            lock.lock()
            currentHandler = newValue
            lock.unlock()
        }
    }

    /// Kararı uygulamaya sorar; dinleyen yoksa yerel varsayılan uygulanır (hemen satın al). Ertelenen niyet saklanır.
    func decide(_ intent: StorePurchaseIntent) async -> PurchaseIntentDecision {
        let requestId = UUID().uuidString
        guard let handler, let json = try? BridgeJSON.string(from: BridgeJSON.purchaseIntentObject(intent, requestId: requestId)) else {
            return .purchaseNow
        }
        let decision = await withCheckedContinuation { continuation in
            store(continuation, for: requestId)
            handler(json)
        }
        if decision == .deferPurchase { remember(intent) }
        return decision
    }

    private func remember(_ intent: StorePurchaseIntent) {
        lock.lock()
        deferred[intent.productIdentifier] = intent
        lock.unlock()
    }

    func resolve(_ requestId: String, decision: PurchaseIntentDecision) {
        lock.lock()
        let continuation = pending.removeValue(forKey: requestId)
        lock.unlock()
        continuation?.resume(returning: decision)
    }

    /// Yanıtsız kalan istekleri yerel varsayılanla (hemen satın al) kapatır.
    func cancelAll() {
        lock.lock()
        let waiting = pending.values
        pending = [:]
        lock.unlock()
        for continuation in waiting { continuation.resume(returning: .purchaseNow) }
    }

    func deferredIntent(_ productIdentifier: String) -> StorePurchaseIntent? {
        lock.lock()
        defer { lock.unlock() }
        return deferred[productIdentifier]
    }

    func forget(_ productIdentifier: String) {
        lock.lock()
        deferred[productIdentifier] = nil
        lock.unlock()
    }

    private func store(_ continuation: CheckedContinuation<PurchaseIntentDecision, Never>, for requestId: String) {
        lock.lock()
        pending[requestId] = continuation
        lock.unlock()
    }
}

/// Yapılandırılmış örneği, son teklifleri ve `customerInfoStream` dinleme görevini kilitle korur.
private final class BridgeState: @unchecked Sendable {
    let flowNotifications = FlowNotificationRequests()
    let purchaseIntents = PurchaseIntentRequests()
    private let lock = NSLock()
    private var currentInstance: Monaryo?
    private var currentOfferings: Offerings?
    /// Yerleşimle okunan teklifler; geçerli teklif listesinin yerini almaz, yalnız paketlerin bulunması için tutulur.
    private var placementOfferings: [String: Offering] = [:]
    private var streamTask: Task<Void, Never>?
    private var currentHandler: ((String) -> Void)?

    var instance: Monaryo? {
        lock.lock()
        defer { lock.unlock() }
        return currentInstance
    }

    var handler: ((String) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return currentHandler
        }
        set {
            lock.lock()
            currentHandler = newValue
            lock.unlock()
        }
    }

    /// Yeni örneğe geçer; önceki dinleme görevini kapatır ve yenisini başlatır.
    func replace(instance: Monaryo, onUpdate: @escaping @Sendable (CustomerInfo) -> Void) {
        let stream = instance.customerInfoStream
        let task = Task {
            for await info in stream {
                onUpdate(info)
            }
        }
        lock.lock()
        streamTask?.cancel()
        streamTask = task
        currentInstance = instance
        currentOfferings = nil
        placementOfferings = [:]
        lock.unlock()
    }

    func stopObserving() {
        lock.lock()
        streamTask?.cancel()
        streamTask = nil
        lock.unlock()
    }

    func store(offerings: Offerings, placement: String? = nil) {
        lock.lock()
        if placement == nil {
            currentOfferings = offerings
        } else {
            placementOfferings.merge(offerings.all) { _, latest in latest }
        }
        lock.unlock()
    }

    func clearOfferings() {
        lock.lock()
        currentOfferings = nil
        placementOfferings = [:]
        lock.unlock()
    }

    func package(offering: String, identifier: String) -> Package? {
        lock.lock()
        defer { lock.unlock() }
        return (currentOfferings?[offering] ?? placementOfferings[offering])?.package(identifier: identifier)
    }

    /// Paket JS'ten gelen ürün kimliğiyle değil, yerel teklif listesinden bulunur.
    func resolvePackage(_ monaryo: Monaryo, offering: String, identifier: String) async throws -> Package {
        if let package = package(offering: offering, identifier: identifier) { return package }
        let offerings = try await monaryo.offerings()
        store(offerings: offerings)
        guard let package = offerings[offering]?.package(identifier: identifier) else {
            throw BridgeError(code: "product_not_available", message: "Paket bulunamadı: \(offering)/\(identifier)")
        }
        return package
    }
}

/// MonaryoSwift modellerini JS katmanının (`src/parse.ts`) beklediği JSON biçimine çevirir.
enum BridgeJSON {
    /// Her çağrıda yeni kodlayıcı: paylaşılan değişken durum tutulmaz (Swift 6 eşzamanlılık güvenliği).
    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    static func string(from object: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object, options: [])
        guard let text = String(data: data, encoding: .utf8) else {
            throw BridgeError(code: "unexpected_response", message: "JSON metne çevrilemedi.")
        }
        return text
    }

    /// Sözleşme alan adlarıyla kodlanan modeli (cüzdan yanıtları) metne çevirir.
    static func contractString<T: Encodable>(_ value: T) throws -> String {
        String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    /// İndirilen akış: `{ id, version, document }`.
    static func flowDocumentString(_ flow: MonaryoFlow) throws -> String {
        struct Payload: Encodable {
            let id: String
            let version: Int
            let document: JSONValue
        }
        return try contractString(Payload(id: flow.id, version: flow.version, document: flow.rawDocument))
    }

    /// JS'ten gelen cüzdan geçmişi süzgeçleri; verilmeyen alan `nil` olur.
    struct WalletQuery: Decodable {
        let currency: String?
        let limit: Int?
        let cursor: String?
    }

    /// JS'ten gelen harcama isteği. `idempotencyKey` JS katmanında üretilir; hata durumunda oradan okunur.
    struct SpendRequest: Decodable {
        let currency: String
        let amount: Int64
        let reference: String?
        let idempotencyKey: String
    }

    /// JS'ten gelen gözlemci kipi kaydı; `purchaseToken` ve `isSubscription` yalnız Android'de kullanılır.
    struct RecordPurchaseRequest: Decodable {
        let productId: String
        let transactionId: String?
        let presentedOfferingId: String?
    }

    static func purchaseResultString(_ result: PurchaseResult) throws -> String {
        try string(from: [
            "customerInfo": try customerInfoObject(result.customerInfo),
            "productIdentifier": result.productIdentifier,
            "transactionIdentifier": result.transactionIdentifier,
        ])
    }

    static func request<T: Decodable>(_ type: T.Type, from json: String, what: String = "Cüzdan isteği") throws -> T {
        do {
            return try JSONDecoder().decode(type, from: Data(json.utf8))
        } catch {
            throw BridgeError(code: "validation_failed", message: "\(what) çözülemedi.")
        }
    }

    /// `CustomerInfo` sözleşmedeki alan adlarıyla (`appUserId`, `productId` …) kodlanır.
    static func customerInfoObject(_ info: CustomerInfo) throws -> Any {
        try JSONSerialization.jsonObject(with: encoder.encode(info))
    }

    static func offeringsObject(_ offerings: Offerings) throws -> [String: Any] {
        // Sözlük sırası korunmadığı için geçerli teklif başta, diğerleri kimliğe göre sıralı verilir.
        let ordered = offerings.all.values.sorted { lhs, rhs in
            if lhs.identifier == offerings.current?.identifier { return true }
            if rhs.identifier == offerings.current?.identifier { return false }
            return lhs.identifier < rhs.identifier
        }
        var result: [String: Any] = ["offerings": try ordered.map(offeringObject)]
        if let current = offerings.current?.identifier { result["currentOfferingId"] = current }
        return result
    }

    private static func offeringObject(_ offering: Offering) throws -> [String: Any] {
        [
            "identifier": offering.identifier,
            "description": offering.serverDescription,
            "metadata": try JSONSerialization.jsonObject(with: encoder.encode(offering.metadata)),
            "availablePackages": offering.availablePackages.map(packageObject),
        ]
    }

    private static func packageObject(_ package: Package) -> [String: Any] {
        let product = package.storeProduct
        var productObject: [String: Any] = [
            "identifier": product.productIdentifier,
            "title": product.localizedTitle,
            "description": product.localizedDescription,
            "price": NSDecimalNumber(decimal: product.price).doubleValue,
            "priceString": product.localizedPriceString,
            "priceMicros": product.priceMicros,
        ]
        if let currency = product.currencyCode { productObject["currencyCode"] = currency }
        // Test Store ürünlerinde StoreKit `Product` yoktur; dönem paket kimliğinden türetilmiş olarak gelir.
        if let period = product.subscriptionPeriod {
            productObject["subscriptionPeriod"] = isoDuration(period)
        }
        productObject["isTestStoreProduct"] = product.isTestStoreProduct
        return ["identifier": package.identifier, "product": productObject]
    }

    /// Abonelik dönemini ISO 8601 süresine çevirir (ör. 1 yıl → `P1Y`).
    private static func isoDuration(_ period: SubscriptionPeriodInfo) -> String {
        switch period.unit {
        case .day: return "P\(period.value)D"
        case .week: return "P\(period.value)W"
        case .month: return "P\(period.value)M"
        case .year: return "P\(period.value)Y"
        }
    }

    // MARK: Teklifler

    /// `StoreOffer` JS biçimi (`src/types.ts` `StoreOffer`).
    static func offerObject(_ offer: StoreOffer) -> [String: Any] {
        [
            "store": offer.store.rawValue,
            "kind": offer.kind.rawValue,
            "productId": offer.productID,
            "offerIdentifier": offer.offerIdentifier,
            "displayName": offer.displayName,
            "isEligible": offer.isEligible,
            "requiresSignature": offer.requiresSignature,
            "code": offer.code ?? NSNull(),
            "redemptionUrl": offer.redemptionURL?.absoluteString ?? NSNull(),
        ]
    }

    /// JS'ten gelen teklif JSON'unu çözer. Uygunluk ve imza sunucuda yeniden denetlenir.
    static func offer(from json: String) throws -> StoreOffer {
        let object = try jsonObject(json, what: "Teklif")
        guard
            let kind = object["kind"] as? String, !kind.isEmpty,
            let productID = object["productId"] as? String, !productID.isEmpty,
            let offerIdentifier = object["offerIdentifier"] as? String, !offerIdentifier.isEmpty
        else {
            throw BridgeError(code: "validation_failed", message: "Teklif kind, productId ve offerIdentifier alanlarını içermelidir.")
        }
        let redemptionURL = (object["redemptionUrl"] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }
        return StoreOffer(
            store: (object["store"] as? String).flatMap(Store.init(rawValue:)) ?? .unknown,
            kind: StoreOffer.Kind(rawValue: kind),
            productID: productID,
            offerIdentifier: offerIdentifier,
            displayName: object["displayName"] as? String ?? "",
            isEligible: object["isEligible"] as? Bool ?? false,
            requiresSignature: object["requiresSignature"] as? Bool ?? false,
            code: object["code"] as? String,
            redemptionURL: redemptionURL
        )
    }

    // MARK: Hazır ekranlar

    static func customerCenterOptions(from json: String) throws -> CustomerCenterOptions {
        let object = try jsonObject(json, what: "Customer Center seçenekleri")
        var strings: [String: String] = [:]
        if let raw = object["strings"] as? [String: Any] {
            for (key, value) in raw {
                if let text = value as? String { strings[key] = text }
            }
        }
        return CustomerCenterOptions(
            supportEmail: object["supportEmail"] as? String,
            supportURL: (object["supportUrl"] as? String).flatMap(URL.init(string:)),
            localeOverride: object["locale"] as? String,
            strings: strings
        )
    }

    static func presentationObject(_ outcome: PresentationOutcome) throws -> [String: Any] {
        switch outcome {
        case .purchased(let info):
            return ["result": "purchased", "customerInfo": try customerInfoObject(info)]
        case .restored(let info):
            return ["result": "restored", "customerInfo": try customerInfoObject(info)]
        case .cancelled:
            return ["result": "cancelled"]
        case .failed(let error):
            let description = Promise.describe(error)
            var errorObject: [String: Any] = ["code": description.code, "message": description.message]
            if let status = description.userInfo["status"] { errorObject["status"] = status }
            if let traceId = description.userInfo["traceId"] { errorObject["traceId"] = traceId }
            return ["result": "error", "error": errorObject]
        }
    }

    // MARK: Günlük düzeyi ve App Store'dan başlatılan satın alma

    /// JS'teki düzey adını (`none`, `error`, `warn`, `info`, `debug`) `Monaryo.LogLevel` değerine çevirir.
    static func logLevel(named name: String) -> Monaryo.LogLevel? {
        switch name {
        case "none": return Monaryo.LogLevel.none
        case "error": return .error
        case "warn": return .warn
        case "info": return .info
        case "debug": return .debug
        default: return nil
        }
    }

    /// JS'e giden `onPurchaseIntent` olayı.
    static func purchaseIntentObject(_ intent: StorePurchaseIntent, requestId: String) -> [String: Any] {
        [
            "requestId": requestId,
            "productIdentifier": intent.productIdentifier,
            "winBackOfferIdentifier": intent.winBackOfferIdentifier ?? NSNull(),
        ]
    }

    // MARK: Karşılama akışı

    static func flowObject(_ result: FlowResult) -> [String: Any] {
        ["status": result.status.rawValue, "answers": result.answers, "lastScreenId": result.lastScreenID]
    }

    /// Akış indirilemediğinde ya da açılamadığında dönen `{ status: "error", answers: {}, error: { code, message } }`.
    static func flowErrorObject(_ error: any Error) -> [String: Any] {
        let description = Promise.describe(error)
        var errorObject: [String: Any] = ["code": description.code, "message": description.message]
        if let status = description.userInfo["status"] { errorObject["status"] = status }
        if let traceId = description.userInfo["traceId"] { errorObject["traceId"] = traceId }
        return ["status": "error", "answers": [String: [String]](), "error": errorObject]
    }

    private static func jsonObject(_ json: String, what: String) throws -> [String: Any] {
        guard
            let data = json.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            throw BridgeError(code: "validation_failed", message: "\(what) JSON nesnesi olmalıdır.")
        }
        return object
    }

    /// JS'ten gelen `{ anahtar: metin | null }` JSON'unu çözer.
    static func attributes(from json: String) throws -> [String: String?] {
        guard
            let data = json.data(using: .utf8),
            let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            throw BridgeError(code: "validation_failed", message: "Öznitelikler JSON nesnesi olmalıdır.")
        }
        var result: [String: String?] = [:]
        for (key, value) in object {
            switch value {
            case let text as String: result[key] = .some(text)
            case is NSNull: result[key] = .some(nil)
            default: throw BridgeError(code: "validation_failed", message: "Öznitelik değeri metin ya da null olmalıdır: \(key)")
            }
        }
        return result
    }
}
