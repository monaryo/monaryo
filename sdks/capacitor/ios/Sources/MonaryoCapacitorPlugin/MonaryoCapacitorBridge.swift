import Foundation
// SPM'de MonaryoSwift ayrı hedeftir; CocoaPods'ta aynı modülde derlenir.
#if canImport(MonaryoSwift)
import MonaryoSwift
#endif
import StoreKit

/// Köprü çağrısının JS'e dönecek başarılı sonucu.
enum BridgeValue: Sendable, Equatable {
    case none
    case string(String)
    case bool(Bool)
}

/// JS'ten gelen teklif kimliği. Teklif bu kimlikle yerel `offers` listesinden yeniden bulunur; uygunluk ve
/// kod bilgisi JS'ten kabul edilmez.
struct OfferReference: Sendable, Equatable {
    let store: String
    let kind: String
    let productId: String
    let offerIdentifier: String

    func matches(_ offer: StoreOffer) -> Bool {
        offer.store.rawValue == store && offer.kind.rawValue == kind
            && offer.productID == productId && offer.offerIdentifier == offerIdentifier
    }
}

/// JS'e `call.reject(message, code, nil, data)` ile dönecek hata.
struct BridgeFailure: Error, Sendable, Equatable {
    let code: String
    let message: String
    var status: Int?
    var traceId: String?
    var detail: String?
    var fields: [String: String] = [:]
    /// Mağaza kaynaklı hatanın nedeni (sözleşme 7.5); `code` değişmez.
    var failureReason: String?
    /// Mağazanın ham hata kodu.
    var storeCode: String?
}

/// Açık akışın yanıt bekleyen bildirim izni istekleri. İstek JS'e olayla gider, yanıt `resolve` ile gelir.
final class FlowNotificationRequests: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: [String: CheckedContinuation<Bool, Never>] = [:]
    private var currentHandler: (@Sendable (String) -> Void)?

    var handler: (@Sendable (String) -> Void)? {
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
        let waiting = Array(pending.values)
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
    private var currentHandler: (@Sendable (String) -> Void)?

    var handler: (@Sendable (String) -> Void)? {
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

    func resolve(_ requestId: String, decision: PurchaseIntentDecision) {
        lock.lock()
        let continuation = pending.removeValue(forKey: requestId)
        lock.unlock()
        continuation?.resume(returning: decision)
    }

    /// Yanıtsız kalan istekleri yerel varsayılanla (hemen satın al) kapatır.
    func cancelAll() {
        lock.lock()
        let waiting = Array(pending.values)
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

    private func remember(_ intent: StorePurchaseIntent) {
        lock.lock()
        deferred[intent.productIdentifier] = intent
        lock.unlock()
    }

    private func store(_ continuation: CheckedContinuation<PurchaseIntentDecision, Never>, for requestId: String) {
        lock.lock()
        pending[requestId] = continuation
        lock.unlock()
    }
}

/// Capacitor'dan bağımsız sonuçlandırıcı; testlerde sahte uygulamayla değiştirilir.
protocol BridgePromise: Sendable {
    func resolve(_ value: BridgeValue)
    func reject(_ failure: BridgeFailure)
}

/// Capacitor eklentisi ile MonaryoSwift arasındaki, Capacitor'a bağlı olmayan köprü çekirdeği.
///
/// Yapılandırılmış örneği, son teklifleri (offerings ve offers) ve `customerInfoStream` dinleme görevini kilitle korur;
/// modelleri JS'in beklediği JSON biçimine (`BridgeJSON`) çevirir ve hataları tek tip koda ayırır.
final class MonaryoCapacitorBridge: @unchecked Sendable {
    private let lock = NSLock()
    private var currentInstance: Monaryo?
    private var currentOfferings: Offerings?
    /// Yerleşimle okunan teklifler; geçerli teklif listesinin yerini almaz, yalnız paketlerin bulunması için tutulur.
    private var placementOfferings: [String: Offering] = [:]
    private var currentOffers: [StoreOffer] = []
    private var streamTask: Task<Void, Never>?
    private var handler: (@Sendable (String) -> Void)?

    /// `CustomerInfo` değiştiğinde JSON metniyle çağrılır.
    var onCustomerInfo: (@Sendable (String) -> Void)? {
        get { locked { handler } }
        set { locked { handler = newValue } }
    }

    /// Açık akışın yanıt bekleyen bildirim izni istekleri.
    let flowNotifications = FlowNotificationRequests()

    /// Açık akış bildirim izni istediğinde istek kimliğiyle çağrılır; yanıt `resolveFlowNotifications` ile gelir.
    var onFlowNotificationsRequested: (@Sendable (String) -> Void)? {
        get { flowNotifications.handler }
        set { flowNotifications.handler = newValue }
    }

    /// App Store'dan başlatılan satın almaların karar bekleyen istekleri ve ertelenen niyetler.
    let purchaseIntents = PurchaseIntentRequests()

    /// App Store'dan başlatılan satın almada `{ requestId, productIdentifier, winBackOfferIdentifier }` JSON'uyla çağrılır;
    /// karar `resolvePurchaseIntent` ile gelir.
    var onPurchaseIntentRequested: (@Sendable (String) -> Void)? {
        get { purchaseIntents.handler }
        set { purchaseIntents.handler = newValue }
    }

    var instance: Monaryo? {
        locked { currentInstance }
    }

    deinit {
        streamTask?.cancel()
        flowNotifications.cancelAll()
        purchaseIntents.cancelAll()
    }

    // MARK: - Yapılandırma

    func configure(
        apiKey: String,
        appUserId: String?,
        baseUrl: String?,
        entitlementVerification: String? = nil,
        signingPublicKeys: [String] = [],
        useTestStore: Bool = false,
        observerMode: Bool = false,
        offlinePurchaseAccess: Bool? = nil,
        handlesPurchaseIntents: Bool = false,
        promise: BridgePromise
    ) {
        do {
            let mode: EntitlementVerificationMode
            if let entitlementVerification {
                guard let parsed = EntitlementVerificationMode(rawValue: entitlementVerification) else {
                    throw MonaryoError.invalidConfiguration(reason: "entitlementVerification geçersiz: \(entitlementVerification)")
                }
                mode = parsed
            } else {
                mode = .informational
            }
            let url: URL
            if let baseUrl {
                guard let parsed = URL(string: baseUrl) else {
                    throw MonaryoError.invalidConfiguration(reason: "baseUrl geçerli bir adres değil.")
                }
                url = parsed
            } else {
                url = Monaryo.defaultBaseURL
            }
            // JS dinleyicisi yoksa işleyici verilmez: yerel SDK satın almayı kendisi tamamlar (varsayılan davranış).
            let intentHandler: PurchaseIntentHandler?
            if handlesPurchaseIntents {
                let intents = purchaseIntents
                intentHandler = { intent in await intents.decide(intent) }
            } else {
                intentHandler = nil
            }
            let instance = try Monaryo.configure(
                apiKey: apiKey,
                appUserID: appUserId,
                baseURL: url,
                entitlementVerification: mode,
                // Boş liste "gömülü anahtar yok" demektir; anahtarlar /sdk/v1/keys ile alınır.
                signingPublicKeys: signingPublicKeys.isEmpty ? nil : signingPublicKeys,
                useTestStore: useTestStore,
                observerMode: observerMode,
                offlinePurchaseAccess: offlinePurchaseAccess,
                purchaseIntentHandler: intentHandler
            )
            replace(instance: instance)
            promise.resolve(.none)
        } catch {
            promise.reject(Self.failure(from: error))
        }
    }

    func stopObserving() {
        locked {
            streamTask?.cancel()
            streamTask = nil
        }
    }

    /// `Monaryo.logLevel` değerini ayarlar; `configure` çağrısından önce de kullanılabilir.
    func setLogLevel(level: String?, promise: BridgePromise) {
        guard let level, let logLevel = BridgeJSON.logLevel(named: level) else {
            promise.reject(BridgeFailure(
                code: "validation_failed", message: "Geçersiz günlük düzeyi: \(level ?? "nil")", fields: ["level": "invalid_value"]))
            return
        }
        Monaryo.logLevel = logLevel
        promise.resolve(.none)
    }

    // MARK: - Kimlik

    func getAppUserId(promise: BridgePromise) {
        run(promise) { monaryo in .string(await monaryo.appUserID) }
    }

    func isAnonymous(promise: BridgePromise) {
        run(promise) { monaryo in .bool(await monaryo.isAnonymous) }
    }

    func logIn(appUserId: String, promise: BridgePromise) {
        run(promise) { monaryo in
            let result = try await monaryo.logIn(appUserId)
            return .string(try BridgeJSON.string(from: [
                "customerInfo": try BridgeJSON.customerInfoObject(result.customerInfo),
                "created": result.created,
            ]))
        }
    }

    func logOut(promise: BridgePromise) {
        run(promise) { [weak self] monaryo in
            self?.store(offerings: nil)
            self?.store(offers: [])
            return .string(try BridgeJSON.string(from: try BridgeJSON.customerInfoObject(try await monaryo.logOut())))
        }
    }

    func redeemWebPurchase(codeOrUrl: String, promise: BridgePromise) {
        run(promise) { monaryo in
            .string(try BridgeJSON.string(from: try BridgeJSON.customerInfoObject(try await monaryo.redeemWebPurchase(codeOrUrl))))
        }
    }

    func purchaseOnWeb(offeringIdentifier: String, packageIdentifier: String, couponCode: String?, promise: BridgePromise) {
        run(promise) { [weak self] monaryo in
            guard let self else { throw CancellationError() }
            let package = try await self.resolvePackage(monaryo, offering: offeringIdentifier, identifier: packageIdentifier)
            let info = try await monaryo.purchaseOnWeb(package: package, couponCode: couponCode)
            return .string(try BridgeJSON.string(from: try BridgeJSON.customerInfoObject(info)))
        }
    }

    func isWebPurchaseAvailable(offeringIdentifier: String, packageIdentifier: String, promise: BridgePromise) {
        run(promise) { [weak self] monaryo in
            guard let self else { throw CancellationError() }
            let package = try await self.resolvePackage(monaryo, offering: offeringIdentifier, identifier: packageIdentifier)
            return .bool(await monaryo.isWebPurchaseAvailable(package: package))
        }
    }

    // MARK: - Abone bilgisi, teklifler, satın alma

    func getCustomerInfo(forceRefresh: Bool, promise: BridgePromise) {
        run(promise) { monaryo in
            .string(try BridgeJSON.string(from: try BridgeJSON.customerInfoObject(try await monaryo.customerInfo(forceRefresh: forceRefresh))))
        }
    }

    func getOfferings(placement: String? = nil, promise: BridgePromise) {
        run(promise) { [weak self] monaryo in
            let offerings = try await monaryo.offerings(placement: placement)
            self?.store(offerings: offerings, placement: placement)
            return .string(try BridgeJSON.string(from: try BridgeJSON.offeringsObject(offerings)))
        }
    }

    func purchasePackage(offeringIdentifier: String, packageIdentifier: String, offer reference: OfferReference? = nil, promise: BridgePromise) {
        run(promise) { [weak self] monaryo in
            guard let self else { throw CancellationError() }
            let package = try await self.resolvePackage(monaryo, offering: offeringIdentifier, identifier: packageIdentifier)
            let result: PurchaseResult
            if let reference {
                let offer = try await self.offer(matching: reference, monaryo: monaryo)
                result = try await monaryo.purchase(package: package, offer: offer)
            } else {
                result = try await monaryo.purchase(package: package)
            }
            return .string(try Self.purchaseResultString(result))
        }
    }

    /// App Store'da plan değişimini abonelik grubu yönetir; Play'e özgü değişim kipi ve eski ürün burada kullanılmaz.
    func changeSubscription(offeringIdentifier: String, packageIdentifier: String, promise: BridgePromise) {
        run(promise) { [weak self] monaryo in
            guard let self else { throw CancellationError() }
            let package = try await self.resolvePackage(monaryo, offering: offeringIdentifier, identifier: packageIdentifier)
            return .string(try Self.purchaseResultString(try await monaryo.changeSubscription(to: package)))
        }
    }

    private static func purchaseResultString(_ result: PurchaseResult) throws -> String {
        try BridgeJSON.string(from: [
            "customerInfo": try BridgeJSON.customerInfoObject(result.customerInfo),
            "productIdentifier": result.productIdentifier,
            "transactionIdentifier": result.transactionIdentifier,
        ])
    }

    /// Gözlemci kipinde uygulamanın kendi satın almasını bildirir.
    func recordPurchase(transactionId: String?, productId: String?, presentedOfferingId: String?, promise: BridgePromise) {
        run(promise) { monaryo in
            guard let transactionId, !transactionId.isEmpty else {
                throw BridgeFailure(code: "validation_failed", message: "iOS'ta recordPurchase transactionId ister.")
            }
            let info = try await monaryo.recordPurchase(
                transactionID: transactionId, productID: productId, presentedOfferingID: presentedOfferingId)
            return .string(try BridgeJSON.string(from: try BridgeJSON.customerInfoObject(info)))
        }
    }

    /// `syncWithAppStore` doğruysa önce `AppStore.sync()` çağrılır (kullanıcıdan parola istenebilir).
    func restorePurchases(syncWithAppStore: Bool = false, promise: BridgePromise) {
        run(promise) { monaryo in
            let info = try await monaryo.restorePurchases(syncWithAppStore: syncWithAppStore)
            return .string(try BridgeJSON.string(from: try BridgeJSON.customerInfoObject(info)))
        }
    }

    /// Play'in uygulama içi iletilerinin iOS karşılığı yoktur; çağrı bir şey yapmadan çözülür.
    /// `deferStoreMessages` ile bekletilen App Store iletilerini gösterir (iOS 16+); bekleyen ileti yoksa bir şey yapmaz.
    func showInAppMessages(promise: BridgePromise) {
        #if os(iOS) || os(visionOS)
        if #available(iOS 16.0, *) {
            Task { @MainActor in
                do {
                    _ = try Monaryo.showStoreMessages()
                    promise.resolve(.none)
                } catch {
                    promise.reject(Self.failure(from: error))
                }
            }
            return
        }
        #endif
        promise.resolve(.none)
    }

    /// App Store iletilerini `showInAppMessages` çağrılana kadar bekletir (iOS 16+; öncesinde bir şey yapmaz).
    func deferStoreMessages(promise: BridgePromise) {
        #if os(iOS) || os(visionOS)
        if #available(iOS 16.0, *) {
            Task { @MainActor in
                Monaryo.deferStoreMessages()
                promise.resolve(.none)
            }
            return
        }
        #endif
        promise.resolve(.none)
    }

    // MARK: - App Store'dan başlatılan satın alma

    /// JS'teki `onPurchaseIntent` dinleyicisinin kararını bekleyen yerel SDK'ya iletir; `defer` dışındaki her değer
    /// yerel varsayılandır (hemen satın al).
    func resolvePurchaseIntent(requestId: String, decision: String?) {
        purchaseIntents.resolve(requestId, decision: decision == "defer" ? .deferPurchase : .purchaseNow)
    }

    /// Ertelenen App Store satın almasını başlatır; başarıyla tamamlanınca niyet bırakılır.
    func purchaseIntent(productIdentifier: String, promise: BridgePromise) {
        let intents = purchaseIntents
        run(promise) { monaryo in
            guard let intent = intents.deferredIntent(productIdentifier) else {
                throw BridgeFailure(
                    code: "product_not_available",
                    message: "Bu ürün için ertelenmiş App Store satın alması yok: \(productIdentifier)")
            }
            let result = try await monaryo.purchase(intent: intent)
            intents.forget(productIdentifier)
            return .string(try Self.purchaseResultString(result))
        }
    }

    // MARK: - Teklifler (sözleşme 3.8)

    func getOffers(productId: String?, promise: BridgePromise) {
        run(promise) { [weak self] monaryo in
            let offers = try await monaryo.offers(productID: productId)
            self?.store(offers: offers)
            return .string(try BridgeJSON.offersJSON(offers))
        }
    }

    /// App Store teklif kodu ekranını gösterir. Teklif verildiyse önce kimliğiyle doğrulanır: Apple dışı teklif
    /// iOS'ta kullanılamaz (`offer_not_supported`).
    func presentOfferCodeRedemption(offer reference: OfferReference?, promise: BridgePromise) {
        run(promise) { [weak self] monaryo in
            if let reference {
                guard let self else { throw CancellationError() }
                let offer = try await self.offer(matching: reference, monaryo: monaryo)
                guard offer.store == .apple else {
                    throw MonaryoError.client(.init(code: .offerNotSupported, message: "iOS'ta yalnız Apple teklif kodları kullanılabilir."))
                }
            }
            try await monaryo.presentOfferCodeRedeemSheet()
            return .none
        }
    }

    // MARK: - Hazır ekranlar

    /// Teklifin paywall'unu modal gösterir. Ekran gösterilemezse (teklif ya da paywall yok, sunum yapılacak
    /// denetleyici yok, ağ hatası) çağrı reddedilmez; `{ result: "error", error }` döner.
    func presentPaywall(offeringId: String?, placement: String? = nil, presenter: @escaping PresenterProvider, promise: BridgePromise) {
        run(promise) { [weak self] monaryo in
            let outcome: PresentationOutcome
            do {
                guard let self else { throw CancellationError() }
                let offering = try await self.offering(identifier: offeringId, placement: placement, monaryo: monaryo)
                try offering.validatePaywall()
                outcome = await PresentationCoordinator.presentPaywall(offering: offering, presenter: presenter)
            } catch {
                outcome = .error(Self.failure(from: error))
            }
            return .string(try BridgeJSON.presentationJSON(outcome))
        }
    }

    /// Customer Center'ı modal gösterir; kapanışta ekran açıkken geri yükleme yapıldıysa `restored`, aksi halde
    /// `cancelled` döner.
    func presentCustomerCenter(options: CustomerCenterOptions, presenter: @escaping PresenterProvider, promise: BridgePromise) {
        run(promise) { _ in
            let outcome = await PresentationCoordinator.presentCustomerCenter(options: options, presenter: presenter)
            return .string(try BridgeJSON.presentationJSON(outcome))
        }
    }

    // MARK: - Karşılama akışı (sözleşme 7.4)

    /// Akışı indirir ve tam ekran modal gösterir. Akış kapanınca `{ status, answers, lastScreenId }` döner; akış
    /// indirilemez ya da gösterilemezse çağrı reddedilmez, `{ status: "error", error }` döner.
    /// `handlesNotifications` doğruysa bildirim izni JS'teki geri çağrıya bırakılır; değilse akış hemen sürer.
    /// Yayındaki akışı indirir; `{ id, version, document }` (belge sunucunun gönderdiği haliyle).
    func getFlow(flowId: String, promise: BridgePromise) {
        run(promise) { monaryo in
            .string(try BridgeJSON.flowDocumentString(try await monaryo.getFlow(flowId)))
        }
    }

    func presentFlow(flowId: String, handlesNotifications: Bool, presenter: @escaping PresenterProvider, promise: BridgePromise) {
        let requests = flowNotifications
        run(promise) { monaryo in
            let json: String
            do {
                let flow = try await monaryo.getFlow(flowId)
                var options = FlowOptions()
                if handlesNotifications {
                    options.onRequestNotifications = { await requests.request() }
                }
                json = try BridgeJSON.flowJSON(try await PresentationCoordinator.presentFlow(flow, options: options, presenter: presenter))
            } catch {
                json = try BridgeJSON.flowErrorJSON(Self.failure(from: error))
            }
            // Akış izin beklenirken kapandıysa yanıtsız kalan istek bırakılır.
            requests.cancelAll()
            return .string(json)
        }
    }

    /// JS'teki `onRequestNotifications` geri çağrısının sonucunu bekleyen akışa iletir.
    func resolveFlowNotifications(requestId: String, granted: Bool) {
        flowNotifications.resolve(requestId, granted: granted)
    }

    // MARK: - Oyun cüzdanı (sözleşme 3.10)

    func getWallet(promise: BridgePromise) {
        run(promise) { monaryo in .string(try BridgeJSON.contractString(try await monaryo.wallet())) }
    }

    func getWalletTransactions(queryJson: String, promise: BridgePromise) {
        run(promise) { monaryo in
            let query = try BridgeJSON.request(BridgeJSON.WalletQuery.self, from: queryJson)
            return .string(try BridgeJSON.contractString(
                try await monaryo.walletTransactions(currency: query.currency, limit: query.limit, cursor: query.cursor)))
        }
    }

    func spendCurrency(requestJson: String, promise: BridgePromise) {
        run(promise) { monaryo in
            let request = try BridgeJSON.request(BridgeJSON.SpendRequest.self, from: requestJson)
            return .string(try BridgeJSON.contractString(try await monaryo.spendCurrency(
                request.currency, amount: request.amount, reference: request.reference, idempotencyKey: request.idempotencyKey)))
        }
    }

    // MARK: - Öznitelikler

    func setAttributes(attributesJson: String, promise: BridgePromise) {
        run(promise) { monaryo in
            let attributes = try BridgeJSON.attributes(from: attributesJson)
            let result = try await monaryo.setAttributes(attributes)
            return .string(try BridgeJSON.string(from: [
                "updated": result.updated,
                "deleted": result.deleted,
                "ignored": result.ignored,
            ]))
        }
    }

    /// Apple Ads ilişkilendirme jetonunu Monaryo'ya gönderir.
    func collectAppleAdsAttribution(promise: BridgePromise) {
        run(promise) { monaryo in
            .string(try await monaryo.collectAppleAdsAttribution().rawValue)
        }
    }

    /// Paywall metinlerindeki `{{custom.ad}}` değerleri; ad ve uzunluk denetimi yerel SDK'dadır.
    func setPaywallVariables(variablesJson: String, promise: BridgePromise) {
        run(promise) { monaryo in
            monaryo.setPaywallVariables(try BridgeJSON.attributes(from: variablesJson).compactMapValues { $0 })
            return .none
        }
    }

    // MARK: - Hata eşleme

    /// Hatayı JS'in beklediği `code`, ileti ve ek alanlara ayırır. Kodlar JS katmanında
    /// (`src/errors.ts`) tek tip kodlara çevrilir.
    static func failure(from error: Error) -> BridgeFailure {
        switch error {
        case let error as BridgeFailure:
            return error
        case let error as MonaryoError:
            var failure: BridgeFailure
            if case .client(let client) = error {
                failure = BridgeFailure(code: client.code.rawValue, message: client.message)
            } else {
                failure = BridgeFailure(code: error.code, message: error.errorDescription ?? error.code)
            }
            failure.status = error.status
            failure.traceId = error.traceId
            if case .server(let server) = error, let detail = server.detail, !detail.isEmpty { failure.detail = detail }
            failure.fields = error.fields
            // Mağaza kaynaklı hatanın nedeni ve ham mağaza kodu (sözleşme 7.5); `code` değişmez.
            failure.failureReason = error.failureReason
            failure.storeCode = error.storeCode
            return failure
        case is CancellationError:
            return BridgeFailure(code: "unknown_error", message: "İşlem iptal edildi.")
        default:
            return BridgeFailure(code: "unknown_error", message: error.localizedDescription)
        }
    }

    // MARK: - İç işleyiş

    /// Yapılandırılmış örnekle işlemi arka planda çalıştırır ve sonucu bildirir.
    private func run(_ promise: BridgePromise, operation: @escaping @Sendable (Monaryo) async throws -> BridgeValue) {
        guard let monaryo = instance else {
            promise.reject(BridgeFailure(code: "not_configured", message: "Önce Monaryo.configure({ apiKey }) çağrılmalıdır."))
            return
        }
        Task {
            do {
                promise.resolve(try await operation(monaryo))
            } catch {
                promise.reject(Self.failure(from: error))
            }
        }
    }

    /// Yeni örneğe geçer; önceki dinleme görevini kapatır ve yenisini başlatır.
    private func replace(instance: Monaryo) {
        let stream = instance.customerInfoStream
        let task = Task { [weak self] in
            for await info in stream {
                guard let self, let json = try? BridgeJSON.string(from: BridgeJSON.customerInfoObject(info)) else { continue }
                self.onCustomerInfo?(json)
            }
        }
        locked {
            streamTask?.cancel()
            streamTask = task
            currentInstance = instance
            currentOfferings = nil
            placementOfferings = [:]
            currentOffers = []
        }
    }

    private func store(offerings: Offerings?, placement: String? = nil) {
        locked {
            if placement != nil, let offerings {
                placementOfferings.merge(offerings.all) { _, latest in latest }
            } else {
                currentOfferings = offerings
                if offerings == nil { placementOfferings = [:] }
            }
        }
    }

    private func store(offers: [StoreOffer]) {
        locked { currentOffers = offers }
    }

    /// Teklifi önce son `getOffers` listesinde, bulunamazsa ürünün tekliflerini yeniden okuyarak arar.
    private func offer(matching reference: OfferReference, monaryo: Monaryo) async throws -> StoreOffer {
        if let cached = locked({ currentOffers.first(where: reference.matches) }) { return cached }
        let fresh = try await monaryo.offers(productID: reference.productId)
        guard let offer = fresh.first(where: reference.matches) else {
            throw BridgeFailure(code: "offer_not_found", message: "Teklif bulunamadı: \(reference.productId)/\(reference.offerIdentifier)")
        }
        return offer
    }

    /// İstenen (ya da geçerli) teklifi önce son listeden, yoksa sunucudan okur. Yerleşimin teklifi hep SDK'dan okunur.
    private func offering(identifier: String?, placement: String?, monaryo: Monaryo) async throws -> Offering {
        guard !monaryo.observerMode else { throw MonaryoError.observerModeActive }
        var offerings = placement == nil ? locked { currentOfferings } : nil
        if offerings == nil || (identifier != nil && offerings?[identifier!] == nil) {
            let fresh = try await monaryo.offerings(placement: placement)
            store(offerings: fresh, placement: placement)
            offerings = fresh
        }
        let offering = identifier.map { offerings?[$0] } ?? offerings?.current
        guard let offering else {
            let reason = identifier.map { "'\($0)' teklifi bulunamadı." } ?? "Geçerli (current) teklif yok."
            throw MonaryoError.paywallUnavailable(reason: reason)
        }
        return offering
    }

    private func package(offering: String, identifier: String) -> Package? {
        locked { (currentOfferings?[offering] ?? placementOfferings[offering])?.package(identifier: identifier) }
    }

    /// Paket JS'ten gelen ürün kimliğiyle değil, yerel teklif listesinden bulunur.
    private func resolvePackage(_ monaryo: Monaryo, offering: String, identifier: String) async throws -> Package {
        if let package = package(offering: offering, identifier: identifier) { return package }
        let offerings = try await monaryo.offerings()
        store(offerings: offerings)
        guard let package = offerings[offering]?.package(identifier: identifier) else {
            throw BridgeFailure(code: "product_not_available", message: "Paket bulunamadı: \(offering)/\(identifier)")
        }
        return package
    }

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }
}
