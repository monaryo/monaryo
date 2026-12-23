import Foundation
// Unity'de MonaryoSwift kaynakları UnityFramework hedefinde aynı modülde derlenir; ayrı modül olarak da kullanılabilir.
#if canImport(MonaryoSwift)
import MonaryoSwift
#endif
import StoreKit

/// Köprü çağrısının C#'a dönecek başarılı sonucu (`{"value": …}`).
enum MonaryoUnityValue: Sendable, Equatable {
    case none
    case string(String)
    case bool(Bool)
}

/// C#'a `{ code, message, status, traceId, detail, fields, failureReason, storeCode }` olarak dönecek hata.
struct MonaryoUnityFailure: Error, Sendable, Equatable {
    let code: String
    let message: String
    var status: Int?
    var traceId: String?
    var detail: String?
    var fields: [String: String] = [:]
    /// Mağaza kaynaklı hatanın tek tip nedeni (sözleşme 7.5); mağaza hatası değilse `nil`.
    var failureReason: String?
    /// Mağazanın ham hata kodu (ör. `StoreKitError.networkError`).
    var storeCode: String?
}

/// Açık akışın yanıt bekleyen bildirim izni istekleri. İstek C#'a geri çağrıyla gider, yanıt `resolve` ile gelir.
final class MonaryoUnityFlowNotificationRequests: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: [String: CheckedContinuation<Bool, Never>] = [:]
    private var currentHandler: (@Sendable (String) -> Void)?

    var handler: (@Sendable (String) -> Void)? {
        get { lock.withLock { currentHandler } }
        set { lock.withLock { currentHandler = newValue } }
    }

    /// İzni uygulamaya sorar; dinleyen yoksa izin verilmemiş sayılır ve akış sürer.
    func request() async -> Bool {
        guard let handler else { return false }
        let requestId = UUID().uuidString
        return await withCheckedContinuation { continuation in
            lock.withLock { pending[requestId] = continuation }
            handler(requestId)
        }
    }

    func resolve(_ requestId: String, granted: Bool) {
        lock.withLock { pending.removeValue(forKey: requestId) }?.resume(returning: granted)
    }

    /// Yanıtsız kalan istekleri izin verilmemiş olarak kapatır.
    func cancelAll() {
        let waiting = lock.withLock { () -> [CheckedContinuation<Bool, Never>] in
            let values = Array(pending.values)
            pending = [:]
            return values
        }
        for continuation in waiting { continuation.resume(returning: false) }
    }
}

/// Unity'den bağımsız sonuçlandırıcı; testlerde sahte uygulamayla değiştirilir.
protocol MonaryoUnityPromise: Sendable {
    func resolve(_ value: MonaryoUnityValue)
    func reject(_ failure: MonaryoUnityFailure)
}

/// Unity C# katmanı ile MonaryoSwift arasındaki köprü çekirdeği (Capacitor köprüsüyle aynı mantık).
///
/// Yapılandırılmış örneği, son teklifleri ve `customerInfoStream` dinleme görevini kilitle korur;
/// modelleri C#'ın beklediği JSON biçimine (`MonaryoUnityJSON`) çevirir ve hataları tek tip koda ayırır.
final class MonaryoUnityCore: @unchecked Sendable {
    private let lock = NSLock()
    private var currentInstance: Monaryo?
    private var currentOfferings: Offerings?
    /// Yerleşimle okunan teklifler; geçerli teklif listesinin yerini almaz, yalnız paketlerin bulunması için tutulur.
    private var placementOfferings: [String: Offering] = [:]
    private var streamTask: Task<Void, Never>?
    private var handler: (@Sendable (String) -> Void)?
    /// App Store'dan başlatılan ve uygulamaya bırakılan satın almalar, ürün kimliğiyle. Başarılı satın almaya ya da
    /// yeniden yapılandırmaya dek tutulur.
    private var pendingIntents: [String: StorePurchaseIntent] = [:]
    private var intentHandler: (@Sendable (String) -> Void)?

    /// `CustomerInfo` değiştiğinde JSON metniyle çağrılır.
    var onCustomerInfo: (@Sendable (String) -> Void)? {
        get { locked { handler } }
        set { locked { handler = newValue } }
    }

    /// App Store'dan başlatılan satın alma ertelendiğinde `{ productIdentifier, winBackOfferIdentifier }` JSON'uyla çağrılır.
    var onPurchaseIntent: (@Sendable (String) -> Void)? {
        get { locked { intentHandler } }
        set { locked { intentHandler = newValue } }
    }

    /// Açık akışın yanıt bekleyen bildirim izni istekleri.
    let flowNotifications = MonaryoUnityFlowNotificationRequests()

    /// Açık akış bildirim izni istediğinde istek kimliğiyle çağrılır; yanıt `resolveFlowNotifications` ile gelir.
    var onFlowNotificationsRequested: (@Sendable (String) -> Void)? {
        get { flowNotifications.handler }
        set { flowNotifications.handler = newValue }
    }

    var instance: Monaryo? {
        locked { currentInstance }
    }

    deinit {
        streamTask?.cancel()
        flowNotifications.cancelAll()
    }

    // MARK: - Yapılandırma

    func configure(
        apiKey: String,
        appUserId: String?,
        baseUrl: String?,
        entitlementVerification: String? = nil,
        signingPublicKeys: [String]? = nil,
        useTestStore: Bool = false,
        observerMode: Bool = false,
        logLevel: String? = nil,
        handlesPurchaseIntents: Bool = false,
        offlinePurchaseAccess: Bool? = nil,
        promise: MonaryoUnityPromise
    ) {
        do {
            if let logLevel {
                guard let level = Self.logLevel(from: logLevel) else {
                    throw MonaryoError.invalidConfiguration(reason: "logLevel geçersiz: \(logLevel)")
                }
                Monaryo.logLevel = level
            }
            // Uygulama dinleyici vermediyse işleyici hiç kaydedilmez: yerel SDK'nın varsayılanı (hemen satın alma) geçerlidir.
            var intentHandler: PurchaseIntentHandler?
            if handlesPurchaseIntents {
                intentHandler = { [weak self] intent in
                    // Karar yönetilen koddan beklenmez: C# tarafı (oyun döngüsü) duraklamış olabilir ve App Store
                    // bekletilemez. Niyet saklanır, olay olarak bildirilir ve satın alma ertelenir; uygulama
                    // `purchaseIntent` ile tamamlar.
                    guard let self, self.deferIntent(intent) else { return .purchaseNow }
                    return .deferPurchase
                }
            }
            var verification = EntitlementVerificationMode.informational
            if let entitlementVerification {
                guard let mode = EntitlementVerificationMode(rawValue: entitlementVerification) else {
                    throw MonaryoError.invalidConfiguration(reason: "entitlementVerification geçersiz: \(entitlementVerification)")
                }
                verification = mode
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
            let instance = try Monaryo.configure(
                apiKey: apiKey,
                appUserID: appUserId,
                baseURL: url,
                entitlementVerification: verification,
                signingPublicKeys: signingPublicKeys.flatMap { $0.isEmpty ? nil : $0 },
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

    /// Yerel SDK'nın günlük düzeyini değiştirir (`none`, `error`, `warn`, `info`, `debug`).
    func setLogLevel(_ value: String?, promise: MonaryoUnityPromise) {
        guard let value, let level = Self.logLevel(from: value) else {
            promise.reject(MonaryoUnityFailure(code: "validation_failed", message: "logLevel geçersiz: \(value ?? "nil")"))
            return
        }
        Monaryo.logLevel = level
        promise.resolve(.none)
    }

    /// Köprü değerini yerel düzeye çevirir; bilinmeyen değerde `nil`.
    static func logLevel(from value: String) -> Monaryo.LogLevel? {
        switch value {
        // `.none` burada Optional'ın değil, düzeyin değeridir; bu yüzden tam adıyla yazılır.
        case "none": return Monaryo.LogLevel.none
        case "error": return Monaryo.LogLevel.error
        case "warn": return Monaryo.LogLevel.warn
        case "info": return Monaryo.LogLevel.info
        case "debug": return Monaryo.LogLevel.debug
        default: return nil
        }
    }

    func stopObserving() {
        locked {
            streamTask?.cancel()
            streamTask = nil
        }
    }

    // MARK: - Kimlik

    func getAppUserId(promise: MonaryoUnityPromise) {
        run(promise) { monaryo in .string(await monaryo.appUserID) }
    }

    func isAnonymous(promise: MonaryoUnityPromise) {
        run(promise) { monaryo in .bool(await monaryo.isAnonymous) }
    }

    func logIn(appUserId: String, promise: MonaryoUnityPromise) {
        run(promise) { monaryo in
            let result = try await monaryo.logIn(appUserId)
            return .string(try MonaryoUnityJSON.string(from: [
                "customerInfo": try MonaryoUnityJSON.customerInfoObject(result.customerInfo),
                "created": result.created,
            ]))
        }
    }

    func logOut(promise: MonaryoUnityPromise) {
        run(promise) { [weak self] monaryo in
            self?.store(offerings: nil)
            return .string(try MonaryoUnityJSON.string(from: try MonaryoUnityJSON.customerInfoObject(try await monaryo.logOut())))
        }
    }

    func redeemWebPurchase(codeOrUrl: String, promise: MonaryoUnityPromise) {
        run(promise) { monaryo in
            .string(try MonaryoUnityJSON.string(from: try MonaryoUnityJSON.customerInfoObject(try await monaryo.redeemWebPurchase(codeOrUrl))))
        }
    }

    func purchaseOnWeb(offeringIdentifier: String, packageIdentifier: String, couponCode: String?, promise: MonaryoUnityPromise) {
        run(promise) { [weak self] monaryo in
            guard let self else { throw CancellationError() }
            let package = try await self.resolvePackage(monaryo, offering: offeringIdentifier, identifier: packageIdentifier)
            let info = try await monaryo.purchaseOnWeb(package: package, couponCode: couponCode)
            return .string(try MonaryoUnityJSON.string(from: try MonaryoUnityJSON.customerInfoObject(info)))
        }
    }

    func isWebPurchaseAvailable(offeringIdentifier: String, packageIdentifier: String, promise: MonaryoUnityPromise) {
        run(promise) { [weak self] monaryo in
            guard let self else { throw CancellationError() }
            let package = try await self.resolvePackage(monaryo, offering: offeringIdentifier, identifier: packageIdentifier)
            return .bool(await monaryo.isWebPurchaseAvailable(package: package))
        }
    }

    // MARK: - Abone bilgisi, teklifler, satın alma

    func getCustomerInfo(forceRefresh: Bool, promise: MonaryoUnityPromise) {
        run(promise) { monaryo in
            .string(try MonaryoUnityJSON.string(from: try MonaryoUnityJSON.customerInfoObject(try await monaryo.customerInfo(forceRefresh: forceRefresh))))
        }
    }

    func getOfferings(placement: String? = nil, promise: MonaryoUnityPromise) {
        run(promise) { [weak self] monaryo in
            let offerings = try await monaryo.offerings(placement: placement)
            self?.store(offerings: offerings, placement: placement)
            return .string(try MonaryoUnityJSON.string(from: try MonaryoUnityJSON.offeringsObject(offerings)))
        }
    }

    func purchasePackage(offeringIdentifier: String, packageIdentifier: String, promise: MonaryoUnityPromise) {
        run(promise) { [weak self] monaryo in
            guard let self else { throw CancellationError() }
            let package = try await self.resolvePackage(monaryo, offering: offeringIdentifier, identifier: packageIdentifier)
            return .string(try MonaryoUnityJSON.purchaseResultString(try await monaryo.purchase(package: package)))
        }
    }

    /// App Store'da plan değişimini abonelik grubu yönetir; Play'e özgü değişim kipi ve eski ürün burada kullanılmaz.
    func changeSubscription(offeringIdentifier: String, packageIdentifier: String, promise: MonaryoUnityPromise) {
        run(promise) { [weak self] monaryo in
            guard let self else { throw CancellationError() }
            let package = try await self.resolvePackage(monaryo, offering: offeringIdentifier, identifier: packageIdentifier)
            return .string(try MonaryoUnityJSON.purchaseResultString(try await monaryo.changeSubscription(to: package)))
        }
    }

    // MARK: - Gözlemci kipi

    func recordPurchase(transactionId: String?, productId: String?, presentedOfferingId: String?, promise: MonaryoUnityPromise) {
        run(promise) { monaryo in
            guard let transactionId, !transactionId.isEmpty else {
                throw MonaryoUnityFailure(code: "validation_failed", message: "iOS'ta recordPurchase transactionId ister.")
            }
            let info = try await monaryo.recordPurchase(
                transactionID: transactionId, productID: productId, presentedOfferingID: presentedOfferingId)
            return .string(try MonaryoUnityJSON.string(from: try MonaryoUnityJSON.customerInfoObject(info)))
        }
    }

    // MARK: - Mağaza teklifleri (sözleşme 3.8)

    func getOffers(productId: String?, promise: MonaryoUnityPromise) {
        run(promise) { monaryo in
            .string(try MonaryoUnityJSON.offersString(try await monaryo.offers(productID: productId)))
        }
    }

    /// `offerObject`, C#'tan gelen sözleşme biçimindeki teklif nesnesidir (`StoreOffer` Codable anahtarları).
    func purchasePackageWithOffer(offeringIdentifier: String, packageIdentifier: String, offerJson: Data, promise: MonaryoUnityPromise) {
        run(promise) { [weak self] monaryo in
            guard let self else { throw CancellationError() }
            let offer = try MonaryoUnityJSON.offer(from: offerJson)
            let package = try await self.resolvePackage(monaryo, offering: offeringIdentifier, identifier: packageIdentifier)
            return .string(try MonaryoUnityJSON.purchaseResultString(try await monaryo.purchase(package: package, offer: offer)))
        }
    }

    /// iOS'ta teklif kodu App Store kod kullanım ekranıyla girilir; teklif nesnesi gerekmez.
    func presentOfferCodeRedemption(promise: MonaryoUnityPromise) {
        run(promise) { monaryo in
            try await monaryo.presentOfferCodeRedeemSheet()
            return .none
        }
    }

    // MARK: - Yerel paywall ve Customer Center

    /// Teklifin paywall'unu tam ekran gösterir; sonuç `{type: purchased|restored|cancelled, customerInfo?}` olarak döner.
    func presentPaywall(offeringIdentifier: String?, placement: String? = nil, promise: MonaryoUnityPromise) {
        run(promise) { [weak self] monaryo in
            guard !monaryo.observerMode else { throw MonaryoError.observerModeActive }
            let offerings = try await monaryo.offerings(placement: placement)
            self?.store(offerings: offerings, placement: placement)
            let offering = offeringIdentifier.map { offerings[$0] } ?? offerings.current
            guard let offering else {
                throw MonaryoError.paywallUnavailable(
                    reason: offeringIdentifier.map { "Teklif bulunamadı: \($0)" } ?? "Geçerli (current) teklif yok.")
            }
            guard let paywall = offering.paywall else {
                throw MonaryoError.paywallUnavailable(reason: "'\(offering.identifier)' teklifine bağlı yayınlanmış paywall yok.")
            }
            guard paywall.isSupported else {
                throw MonaryoUnityFailure(
                    code: "unsupported_paywall_schema",
                    message: "Paywall şema sürümü bu SDK'da desteklenmiyor: \(paywall.schemaVersion.map(String.init) ?? "bilinmiyor")")
            }
            #if canImport(UIKit) && !os(watchOS)
            let outcome = try await MonaryoUnityPresenter.presentPaywall(offering: offering)
            return .string(try MonaryoUnityJSON.presentationString(outcome))
            #else
            throw MonaryoUnityFailure(code: "presentation_unavailable", message: "Bu platformda yerel paywall yok.")
            #endif
        }
    }

    /// Customer Center'ı gösterir; sonuç `{type: restored|dismissed, customerInfo?}` olarak döner.
    func presentCustomerCenter(optionsObject: [String: Any], promise: MonaryoUnityPromise) {
        let options = MonaryoUnityJSON.customerCenterOptions(from: optionsObject)
        run(promise) { _ in
            #if canImport(UIKit) && !os(watchOS)
            let outcome = try await MonaryoUnityPresenter.presentCustomerCenter(options: options)
            return .string(try MonaryoUnityJSON.presentationString(outcome))
            #else
            throw MonaryoUnityFailure(code: "presentation_unavailable", message: "Bu platformda Customer Center yok.")
            #endif
        }
    }

    // MARK: - Karşılama akışı (sözleşme 7.4)

    /// Akışı indirir ve tam ekran gösterir; sonuç `{type: completed|dismissed, answers, lastScreenId}` olarak döner.
    /// İndirme ve gösterim hataları reddedilir; C# katmanı bunları `FlowResultType.Error` yapar. `handlesNotifications`
    /// doğruysa bildirim izni C#'taki geri çağrıya bırakılır; değilse akış hemen sürer.
    /// Yayındaki akışı indirir; `{ id, version, document }` (belge sunucunun gönderdiği haliyle).
    func getFlow(flowId: String, promise: MonaryoUnityPromise) {
        run(promise) { monaryo in
            .string(try MonaryoUnityJSON.flowDocumentString(try await monaryo.getFlow(flowId)))
        }
    }

    /// `deferStoreMessages` ile bekletilen App Store iletilerini gösterir (iOS 16+); hata C# tarafında yalnız günlüğe yazılır.
    func showStoreMessages(promise: MonaryoUnityPromise) {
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
    func deferStoreMessages(promise: MonaryoUnityPromise) {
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

    func presentFlow(flowId: String, handlesNotifications: Bool, promise: MonaryoUnityPromise) {
        let requests = flowNotifications
        run(promise) { monaryo in
            // Akış izin beklenirken kapandıysa yanıtsız kalan istek bırakılır.
            defer { requests.cancelAll() }
            var options = FlowOptions()
            if handlesNotifications {
                options.onRequestNotifications = { await requests.request() }
            }
            return .string(try MonaryoUnityJSON.flowString(try await monaryo.presentFlow(flowId, options: options)))
        }
    }

    /// C#'taki `OnRequestNotifications` geri çağrısının sonucunu bekleyen akışa iletir.
    func resolveFlowNotifications(requestId: String, granted: Bool, promise: MonaryoUnityPromise) {
        flowNotifications.resolve(requestId, granted: granted)
        promise.resolve(.none)
    }

    /// `syncWithAppStore` doğruysa önce `AppStore.sync()` çağrılır; kullanıcıdan App Store parolası istenebilir.
    func restorePurchases(syncWithAppStore: Bool = false, promise: MonaryoUnityPromise) {
        run(promise) { monaryo in
            let info = try await monaryo.restorePurchases(syncWithAppStore: syncWithAppStore)
            return .string(try MonaryoUnityJSON.string(from: try MonaryoUnityJSON.customerInfoObject(info)))
        }
    }

    // MARK: - App Store'dan başlatılan satın alma

    /// Niyeti saklar ve uygulamaya bildirir. Bildirilecek dinleyici yoksa `false` döner; satın alma o durumda ertelenmez.
    private func deferIntent(_ intent: StorePurchaseIntent) -> Bool {
        guard let notify = onPurchaseIntent else { return false }
        let object: [String: Any] = [
            "productIdentifier": intent.productIdentifier,
            "winBackOfferIdentifier": intent.winBackOfferIdentifier ?? NSNull(),
        ]
        guard let json = try? MonaryoUnityJSON.string(from: object) else { return false }
        locked { pendingIntents[intent.productIdentifier] = intent }
        notify(json)
        return true
    }

    /// Ertelenen satın almayı tamamlar (`Monaryo.purchase(intent:)`). Olayları ve doğrulamayı yerel SDK yürütür.
    func purchaseIntent(productIdentifier: String, promise: MonaryoUnityPromise) {
        run(promise) { [weak self] monaryo in
            guard let self, let intent = self.locked({ self.pendingIntents[productIdentifier] }) else {
                var failure = MonaryoUnityFailure(
                    code: "product_not_available", message: "Bekleyen App Store satın alması yok: \(productIdentifier)")
                failure.failureReason = "product_not_available"
                throw failure
            }
            let result = try await monaryo.purchase(intent: intent)
            // Niyet yalnız başarılı satın almada bırakılır; iptal ya da hatada uygulama aynı niyeti yeniden deneyebilir.
            self.locked { self.pendingIntents[productIdentifier] = nil }
            return .string(try MonaryoUnityJSON.purchaseResultString(result))
        }
    }

    // MARK: - Oyun cüzdanı (sözleşme 3.10)

    func getWallet(promise: MonaryoUnityPromise) {
        run(promise) { monaryo in .string(try MonaryoUnityJSON.contractString(try await monaryo.wallet())) }
    }

    func getWalletTransactions(currency: String?, limit: Int?, cursor: String?, promise: MonaryoUnityPromise) {
        run(promise) { monaryo in
            .string(try MonaryoUnityJSON.contractString(
                try await monaryo.walletTransactions(currency: currency, limit: limit, cursor: cursor)))
        }
    }

    /// Anahtar C# katmanında üretilir; hata durumunda oradan okunur.
    func spendCurrency(currency: String, amount: Int64, reference: String?, idempotencyKey: String, promise: MonaryoUnityPromise) {
        run(promise) { monaryo in
            .string(try MonaryoUnityJSON.contractString(
                try await monaryo.spendCurrency(currency, amount: amount, reference: reference, idempotencyKey: idempotencyKey)))
        }
    }

    // MARK: - Öznitelikler

    /// Apple Ads ilişkilendirme jetonunu Monaryo'ya gönderir.
    func collectAppleAdsAttribution(promise: MonaryoUnityPromise) {
        run(promise) { monaryo in
            .string(try await monaryo.collectAppleAdsAttribution().rawValue)
        }
    }

    func setAttributes(attributesJson: String, promise: MonaryoUnityPromise) {
        run(promise) { monaryo in
            let attributes = try MonaryoUnityJSON.attributes(from: attributesJson)
            let result = try await monaryo.setAttributes(attributes)
            return .string(try MonaryoUnityJSON.string(from: [
                "updated": result.updated,
                "deleted": result.deleted,
                "ignored": result.ignored,
            ]))
        }
    }

    /// Paywall metinlerindeki `{{custom.ad}}` değerleri; ad ve uzunluk denetimi yerel SDK'dadır.
    func setPaywallVariables(variablesJson: String, promise: MonaryoUnityPromise) {
        run(promise) { monaryo in
            monaryo.setPaywallVariables(try MonaryoUnityJSON.attributes(from: variablesJson).compactMapValues { $0 })
            return .none
        }
    }

    // MARK: - Hata eşleme

    /// Hatayı C#'ın beklediği `code`, ileti ve ek alanlara ayırır. Kodlar C# katmanında
    /// (`MonaryoErrorCode.Normalize`) tek tip kodlara çevrilir.
    static func failure(from error: Error) -> MonaryoUnityFailure {
        switch error {
        case let error as MonaryoUnityFailure:
            return error
        case let error as MonaryoError:
            var failure = MonaryoUnityFailure(code: error.code, message: error.errorDescription ?? error.code)
            failure.status = error.status
            failure.traceId = error.traceId
            if case .server(let server) = error, let detail = server.detail, !detail.isEmpty { failure.detail = detail }
            failure.fields = error.fields
            failure.failureReason = error.failureReason
            failure.storeCode = error.storeCode
            return failure
        case is CancellationError:
            return MonaryoUnityFailure(code: "unknown_error", message: "İşlem iptal edildi.")
        default:
            return MonaryoUnityFailure(code: "unknown_error", message: error.localizedDescription)
        }
    }

    // MARK: - İç işleyiş

    /// Yapılandırılmış örnekle işlemi arka planda çalıştırır ve sonucu bildirir.
    private func run(_ promise: MonaryoUnityPromise, operation: @escaping @Sendable (Monaryo) async throws -> MonaryoUnityValue) {
        guard let monaryo = instance else {
            promise.reject(MonaryoUnityFailure(code: "not_configured", message: "Önce Monaryo.Configure çağrılmalıdır."))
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
                guard let self, let json = try? MonaryoUnityJSON.string(from: MonaryoUnityJSON.customerInfoObject(info)) else { continue }
                self.onCustomerInfo?(json)
            }
        }
        locked {
            streamTask?.cancel()
            streamTask = task
            currentInstance = instance
            currentOfferings = nil
            placementOfferings = [:]
            // Önceki örneğin ertelediği niyetler yeni örnekle tamamlanamaz.
            pendingIntents = [:]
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

    private func package(offering: String, identifier: String) -> Package? {
        locked { (currentOfferings?[offering] ?? placementOfferings[offering])?.package(identifier: identifier) }
    }

    /// Paket C#'tan gelen ürün kimliğiyle değil, yerel teklif listesinden bulunur.
    private func resolvePackage(_ monaryo: Monaryo, offering: String, identifier: String) async throws -> Package {
        if let package = package(offering: offering, identifier: identifier) { return package }
        let offerings = try await monaryo.offerings()
        store(offerings: offerings)
        guard let package = offerings[offering]?.package(identifier: identifier) else {
            throw MonaryoUnityFailure(code: "product_not_available", message: "Paket bulunamadı: \(offering)/\(identifier)")
        }
        return package
    }

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }
}
