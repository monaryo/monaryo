import Foundation
import MonaryoSwift
import StoreKit

/// Köprü çağrısının Kotlin'e dönecek başarılı sonucu (`{"value": …}`).
enum MonaryoKMPValue: Sendable, Equatable {
    case none
    case string(String)
    case bool(Bool)
}

/// Kotlin'e `{ code, message, status, traceId, detail, fields, failureReason, storeCode }` olarak dönecek hata.
struct MonaryoKMPFailure: Error, Sendable, Equatable {
    let code: String
    let message: String
    var status: Int?
    var traceId: String?
    var detail: String?
    var fields: [String: String] = [:]
    /// Mağaza kaynaklı hatanın platformdan bağımsız nedeni (sözleşme 7.5); mağaza dışı hatalarda `nil`.
    var failureReason: String?
    /// Mağazanın ham hata kodu (ör. `StoreKitError.networkError`); bilinmiyorsa `nil`.
    var storeCode: String?
}

/// Açık akışın yanıt bekleyen bildirim izni istekleri. İstek Kotlin'e geri çağrıyla gider, yanıt `resolve` ile gelir.
final class MonaryoKMPFlowNotificationRequests: @unchecked Sendable {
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

/// C arayüzünden bağımsız sonuçlandırıcı; testlerde sahte uygulamayla değiştirilir.
protocol MonaryoKMPPromise: Sendable {
    func resolve(_ value: MonaryoKMPValue)
    func reject(_ failure: MonaryoKMPFailure)
}

/// Kotlin Multiplatform katmanı ile MonaryoSwift arasındaki köprü çekirdeği (Unity ve Capacitor köprüleriyle aynı mantık).
///
/// Yapılandırılmış örneği, son teklifleri ve `customerInfoStream` dinleme görevini kilitle korur;
/// modelleri ortak Kotlin kodunun beklediği JSON biçimine (`MonaryoKMPJSON`) çevirir ve hataları tek tip koda ayırır.
final class MonaryoKMPCore: @unchecked Sendable {
    private let lock = NSLock()
    private var currentInstance: Monaryo?
    private var currentOfferings: Offerings?
    /// Yerleşimle okunan teklifler; geçerli teklif listesinin yerini almaz, yalnız paketlerin bulunması için tutulur.
    private var placementOfferings: [String: Offering] = [:]
    private var streamTask: Task<Void, Never>?
    private var handler: (@Sendable (String) -> Void)?
    private var purchaseIntentHandler: (@Sendable (String) -> Bool)?
    /// Ertelenen App Store satın almaları, ürün kimliğine göre. Başarılı satın almada ve yeniden yapılandırmada silinir.
    private var pendingPurchaseIntents: [String: StorePurchaseIntent] = [:]

    /// `CustomerInfo` değiştiğinde JSON metniyle çağrılır.
    var onCustomerInfo: (@Sendable (String) -> Void)? {
        get { locked { handler } }
        set { locked { handler = newValue } }
    }

    /// Ertelenen App Store satın alması `{productIdentifier, winBackOfferIdentifier}` JSON'uyla bildirilir. Dinleyen
    /// bildirimi aldıysa `true` döner; `false` ise niyet ertelenmez.
    var onPurchaseIntent: (@Sendable (String) -> Bool)? {
        get { locked { purchaseIntentHandler } }
        set { locked { purchaseIntentHandler = newValue } }
    }

    /// Açık akışın yanıt bekleyen bildirim izni istekleri.
    let flowNotifications = MonaryoKMPFlowNotificationRequests()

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
        promise: MonaryoKMPPromise
    ) {
        do {
            // Düzey yerel SDK başlatılmadan önce uygulanır; yapılandırma günlükleri de buna uyar.
            if let logLevel {
                guard let level = Self.logLevel(named: logLevel) else {
                    throw MonaryoError.invalidConfiguration(reason: "logLevel geçersiz: \(logLevel)")
                }
                Monaryo.logLevel = level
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
            // Önceki yapılandırmanın ertelediği niyetler yeni örnekle tamamlanamaz. Yeni örnek dinlemeye hemen
            // başlayabildiği için temizlik yapılandırmadan önce yapılır.
            locked { pendingPurchaseIntents = [:] }
            // Dinleyici yoksa işleyici verilmez: yerel varsayılan davranış (SDK hemen satın alır) korunur.
            var intentHandler: PurchaseIntentHandler?
            if handlesPurchaseIntents {
                intentHandler = { @Sendable [weak self] intent in self?.hold(intent) ?? .purchaseNow }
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

    // MARK: - Günlük düzeyi

    /// Köprü adından (`none|error|warn|info|debug`) yerel düzeyi bulur; tanınmıyorsa `nil`.
    static func logLevel(named name: String) -> Monaryo.LogLevel? {
        switch name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "none": return Monaryo.LogLevel.none
        case "error": return .error
        case "warn": return .warn
        case "info": return .info
        case "debug": return .debug
        default: return nil
        }
    }

    /// Yapılandırmadan bağımsızdır: düzey yerel SDK'da süreç genelinde tutulur.
    func setLogLevel(_ name: String, promise: MonaryoKMPPromise) {
        guard let level = Self.logLevel(named: name) else {
            promise.reject(MonaryoKMPFailure(code: "validation_failed", message: "level geçersiz: \(name)"))
            return
        }
        Monaryo.logLevel = level
        promise.resolve(.none)
    }

    // MARK: - App Store'dan başlatılan satın alma

    /// Niyeti saklar ve Kotlin'e bildirir. Karar Kotlin'den beklenmez: yerel işleyici yönetilen kodun yanıtını beklerken
    /// askıda kalmasın diye satın alma hemen ertelenir, uygulama hazır olunca `purchaseIntent` çağrısıyla başlatır.
    /// Dinleyen yoksa (geri çağrı bu arada kaldırıldıysa) niyet ertelenmez; SDK varsayılan olarak hemen satın alır.
    func hold(_ intent: StorePurchaseIntent) -> PurchaseIntentDecision {
        guard let notify = onPurchaseIntent, let json = try? MonaryoKMPJSON.purchaseIntentString(intent) else {
            return .purchaseNow
        }
        locked { pendingPurchaseIntents[intent.productIdentifier] = intent }
        guard notify(json) else {
            locked { pendingPurchaseIntents[intent.productIdentifier] = nil }
            return .purchaseNow
        }
        return .deferPurchase
    }

    /// Ertelenen App Store satın almasını başlatır. Niyet başarılı satın almaya dek saklanır; kullanıcı iptal ederse aynı
    /// ürün kimliğiyle yeniden denenebilir.
    func purchaseIntent(productIdentifier: String, promise: MonaryoKMPPromise) {
        run(promise) { [weak self] monaryo in
            guard let self else { throw CancellationError() }
            guard let intent = self.locked({ self.pendingPurchaseIntents[productIdentifier] }) else {
                throw MonaryoKMPFailure(
                    code: "product_not_available",
                    message: "Bu ürün için bekleyen App Store satın alması yok: \(productIdentifier)")
            }
            let result = try await monaryo.purchase(intent: intent)
            self.locked { self.pendingPurchaseIntents[productIdentifier] = nil }
            return .string(try MonaryoKMPJSON.purchaseResultString(result))
        }
    }

    func stopObserving() {
        locked {
            streamTask?.cancel()
            streamTask = nil
        }
    }

    // MARK: - Kimlik

    func getAppUserId(promise: MonaryoKMPPromise) {
        run(promise) { monaryo in .string(await monaryo.appUserID) }
    }

    func setPaywallVariables(_ variables: [String: String], promise: MonaryoKMPPromise) {
        run(promise) { monaryo in
            await monaryo.setPaywallVariables(variables)
            return .none
        }
    }

    func isAnonymous(promise: MonaryoKMPPromise) {
        run(promise) { monaryo in .bool(await monaryo.isAnonymous) }
    }

    func logIn(appUserId: String, promise: MonaryoKMPPromise) {
        run(promise) { monaryo in
            let result = try await monaryo.logIn(appUserId)
            return .string(try MonaryoKMPJSON.string(from: [
                "customerInfo": try MonaryoKMPJSON.customerInfoObject(result.customerInfo),
                "created": result.created,
            ]))
        }
    }

    func logOut(promise: MonaryoKMPPromise) {
        run(promise) { [weak self] monaryo in
            self?.store(offerings: nil)
            return .string(try MonaryoKMPJSON.string(from: try MonaryoKMPJSON.customerInfoObject(try await monaryo.logOut())))
        }
    }

    func redeemWebPurchase(codeOrUrl: String, promise: MonaryoKMPPromise) {
        run(promise) { monaryo in
            .string(try MonaryoKMPJSON.string(from: try MonaryoKMPJSON.customerInfoObject(try await monaryo.redeemWebPurchase(codeOrUrl))))
        }
    }

    func purchaseOnWeb(offeringIdentifier: String, packageIdentifier: String, couponCode: String?, promise: MonaryoKMPPromise) {
        run(promise) { [weak self] monaryo in
            guard let self else { throw CancellationError() }
            let package = try await self.resolvePackage(monaryo, offering: offeringIdentifier, identifier: packageIdentifier)
            return .string(try MonaryoKMPJSON.string(from: try MonaryoKMPJSON.customerInfoObject(try await monaryo.purchaseOnWeb(package: package, couponCode: couponCode))))
        }
    }

    func isWebPurchaseAvailable(offeringIdentifier: String, packageIdentifier: String, promise: MonaryoKMPPromise) {
        run(promise) { [weak self] monaryo in
            guard let self else { throw CancellationError() }
            let package = try await self.resolvePackage(monaryo, offering: offeringIdentifier, identifier: packageIdentifier)
            return .bool(await monaryo.isWebPurchaseAvailable(package: package))
        }
    }

    // MARK: - Abone bilgisi, teklifler, satın alma

    func getCustomerInfo(forceRefresh: Bool, promise: MonaryoKMPPromise) {
        run(promise) { monaryo in
            .string(try MonaryoKMPJSON.string(from: try MonaryoKMPJSON.customerInfoObject(try await monaryo.customerInfo(forceRefresh: forceRefresh))))
        }
    }

    func getOfferings(placement: String? = nil, promise: MonaryoKMPPromise) {
        run(promise) { [weak self] monaryo in
            let offerings = try await monaryo.offerings(placement: placement)
            self?.store(offerings: offerings, placement: placement)
            return .string(try MonaryoKMPJSON.string(from: try MonaryoKMPJSON.offeringsObject(offerings)))
        }
    }

    func purchasePackage(offeringIdentifier: String, packageIdentifier: String, promise: MonaryoKMPPromise) {
        run(promise) { [weak self] monaryo in
            guard let self else { throw CancellationError() }
            let package = try await self.resolvePackage(monaryo, offering: offeringIdentifier, identifier: packageIdentifier)
            return .string(try MonaryoKMPJSON.purchaseResultString(try await monaryo.purchase(package: package)))
        }
    }

    /// App Store'da plan değişimini abonelik grubu yönetir; Play'e özgü değişim kipi ve eski ürün burada kullanılmaz.
    func changeSubscription(offeringIdentifier: String, packageIdentifier: String, promise: MonaryoKMPPromise) {
        run(promise) { [weak self] monaryo in
            guard let self else { throw CancellationError() }
            let package = try await self.resolvePackage(monaryo, offering: offeringIdentifier, identifier: packageIdentifier)
            return .string(try MonaryoKMPJSON.purchaseResultString(try await monaryo.changeSubscription(to: package)))
        }
    }

    // MARK: - Gözlemci kipi

    func recordPurchase(transactionId: String?, productId: String?, presentedOfferingId: String?, promise: MonaryoKMPPromise) {
        run(promise) { monaryo in
            guard let transactionId, !transactionId.isEmpty else {
                throw MonaryoKMPFailure(code: "validation_failed", message: "iOS'ta recordPurchase transactionId ister.")
            }
            let info = try await monaryo.recordPurchase(
                transactionID: transactionId, productID: productId, presentedOfferingID: presentedOfferingId)
            return .string(try MonaryoKMPJSON.string(from: try MonaryoKMPJSON.customerInfoObject(info)))
        }
    }

    // MARK: - Mağaza teklifleri (sözleşme 3.8)

    func getOffers(productId: String?, promise: MonaryoKMPPromise) {
        run(promise) { monaryo in
            .string(try MonaryoKMPJSON.offersString(try await monaryo.offers(productID: productId)))
        }
    }

    /// `offerJson`, Kotlin'den gelen sözleşme biçimindeki teklif nesnesidir (`StoreOffer` Codable anahtarları).
    func purchasePackageWithOffer(offeringIdentifier: String, packageIdentifier: String, offerJson: Data, promise: MonaryoKMPPromise) {
        run(promise) { [weak self] monaryo in
            guard let self else { throw CancellationError() }
            let offer = try MonaryoKMPJSON.offer(from: offerJson)
            let package = try await self.resolvePackage(monaryo, offering: offeringIdentifier, identifier: packageIdentifier)
            return .string(try MonaryoKMPJSON.purchaseResultString(try await monaryo.purchase(package: package, offer: offer)))
        }
    }

    /// iOS'ta teklif kodu App Store kod kullanım ekranıyla girilir; teklif nesnesi gerekmez.
    func presentOfferCodeRedemption(promise: MonaryoKMPPromise) {
        run(promise) { monaryo in
            try await monaryo.presentOfferCodeRedeemSheet()
            return .none
        }
    }

    // MARK: - Yerel paywall ve Customer Center

    /// Teklifin paywall'unu tam ekran gösterir; sonuç `{type: purchased|restored|cancelled, customerInfo?}` olarak döner.
    func presentPaywall(offeringIdentifier: String?, placement: String? = nil, promise: MonaryoKMPPromise) {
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
                throw MonaryoKMPFailure(
                    code: "unsupported_paywall_schema",
                    message: "Paywall şema sürümü bu SDK'da desteklenmiyor: \(paywall.schemaVersion.map(String.init) ?? "bilinmiyor")")
            }
            // Paywall çizilemiyorsa (ör. paketlerin hiçbiri mağazada yok) yerel ekran hata görünümü açar ve kapatılınca
            // sonuç `cancelled` olur. Android'le aynı davranış için ekran açılmadan hata döndürülür.
            try Self.ensurePresentable { try offering.validatePaywall() }
            #if canImport(UIKit) && !os(watchOS)
            let outcome = try await MonaryoKMPPresenter.presentPaywall(offering: offering)
            return .string(try MonaryoKMPJSON.presentationString(outcome))
            #else
            throw MonaryoKMPFailure(code: "presentation_unavailable", message: "Bu platformda yerel paywall yok.")
            #endif
        }
    }

    // MARK: - App Store iletileri

    /// App Store iletilerini `showStoreMessages` çağrılana kadar bekletir (iOS 16+; öncesinde ve macOS'ta bir şey yapmaz).
    func deferStoreMessages(promise: MonaryoKMPPromise) {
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

    /// Bekletilen App Store iletilerini gösterir. Ortak kod sonucu beklemez; pencere yoksa hata yalnız günlüğe düşer.
    func showStoreMessages(promise: MonaryoKMPPromise) {
        #if os(iOS) || os(visionOS)
        if #available(iOS 16.0, *) {
            Task { @MainActor in
                do {
                    _ = try Monaryo.showStoreMessages()
                    promise.resolve(.none)
                } catch {
                    promise.reject(MonaryoKMPCore.failure(from: error))
                }
            }
            return
        }
        #endif
        promise.resolve(.none)
    }

    // MARK: - Karşılama akışı (sözleşme 7.4)

    /// Yayındaki akışı indirir; sonuç `{id, version, document}` olarak döner (belge sunucunun gönderdiği haliyle).
    func getFlow(flowId: String, promise: MonaryoKMPPromise) {
        run(promise) { monaryo in
            .string(try MonaryoKMPJSON.flowDocumentString(try await monaryo.getFlow(flowId)))
        }
    }

    /// Akışı indirir ve tam ekran gösterir; sonuç `{type: completed|dismissed, answers, lastScreenId}` olarak döner.
    /// İndirme ve gösterim hataları reddedilir; ortak kod bunları `FlowResult.Error` yapar. `handlesNotifications`
    /// doğruysa bildirim izni Kotlin'deki geri çağrıya bırakılır; değilse akış hemen sürer.
    func presentFlow(flowId: String, handlesNotifications: Bool, promise: MonaryoKMPPromise) {
        let requests = flowNotifications
        run(promise) { monaryo in
            // Akış izin beklenirken kapandıysa yanıtsız kalan istek bırakılır.
            defer { requests.cancelAll() }
            var options = FlowOptions()
            if handlesNotifications {
                options.onRequestNotifications = { await requests.request() }
            }
            return .string(try MonaryoKMPJSON.flowString(try await monaryo.presentFlow(flowId, options: options)))
        }
    }

    /// Kotlin'deki `onRequestNotifications` geri çağrısının sonucunu bekleyen akışa iletir.
    func resolveFlowNotifications(requestId: String, granted: Bool, promise: MonaryoKMPPromise) {
        flowNotifications.resolve(requestId, granted: granted)
        promise.resolve(.none)
    }

    /// Customer Center'ı gösterir; sonuç `{type: restored|dismissed, customerInfo?}` olarak döner.
    func presentCustomerCenter(optionsObject: [String: Any], promise: MonaryoKMPPromise) {
        let options = MonaryoKMPJSON.customerCenterOptions(from: optionsObject)
        run(promise) { _ in
            #if canImport(UIKit) && !os(watchOS)
            let outcome = try await MonaryoKMPPresenter.presentCustomerCenter(options: options)
            return .string(try MonaryoKMPJSON.presentationString(outcome))
            #else
            throw MonaryoKMPFailure(code: "presentation_unavailable", message: "Bu platformda Customer Center yok.")
            #endif
        }
    }

    /// `syncWithAppStore` doğruysa önce `AppStore.sync()` çağrılır (kullanıcıdan App Store parolası istenebilir).
    func restorePurchases(syncWithAppStore: Bool = false, promise: MonaryoKMPPromise) {
        run(promise) { monaryo in
            let info = try await monaryo.restorePurchases(syncWithAppStore: syncWithAppStore)
            return .string(try MonaryoKMPJSON.string(from: try MonaryoKMPJSON.customerInfoObject(info)))
        }
    }

    // MARK: - Oyun cüzdanı (sözleşme 3.10)

    func getWallet(promise: MonaryoKMPPromise) {
        run(promise) { monaryo in .string(try MonaryoKMPJSON.contractString(try await monaryo.wallet())) }
    }

    func getWalletTransactions(currency: String?, limit: Int?, cursor: String?, promise: MonaryoKMPPromise) {
        run(promise) { monaryo in
            .string(try MonaryoKMPJSON.contractString(
                try await monaryo.walletTransactions(currency: currency, limit: limit, cursor: cursor)))
        }
    }

    /// Anahtar ortak kodda üretilir; hata durumunda oradan okunur.
    func spendCurrency(currency: String, amount: Int64, reference: String?, idempotencyKey: String, promise: MonaryoKMPPromise) {
        run(promise) { monaryo in
            .string(try MonaryoKMPJSON.contractString(
                try await monaryo.spendCurrency(currency, amount: amount, reference: reference, idempotencyKey: idempotencyKey)))
        }
    }

    // MARK: - Öznitelikler

    /// Apple Ads ilişkilendirme jetonunu Monaryo'ya gönderir.
    func collectAppleAdsAttribution(promise: MonaryoKMPPromise) {
        run(promise) { monaryo in
            .string(try await monaryo.collectAppleAdsAttribution().rawValue)
        }
    }

    func setAttributes(attributesJson: String, promise: MonaryoKMPPromise) {
        run(promise) { monaryo in
            let attributes = try MonaryoKMPJSON.attributes(from: attributesJson)
            let result = try await monaryo.setAttributes(attributes)
            return .string(try MonaryoKMPJSON.string(from: [
                "updated": result.updated,
                "deleted": result.deleted,
                "ignored": result.ignored,
            ]))
        }
    }

    // MARK: - Hata eşleme

    /// Paywall'u olan bir teklifin çizilebilirliğini denetler. MonaryoSwift "mağazada hiç paket yok" durumunu da
    /// `paywall_unavailable` ile bildirir; paywall'un varlığı önceden denetlendiği için burada bu hata Android SDK'sının
    /// ayrı koduna (`paywall_no_packages`) çevrilir. Diğer hatalar (bozuk belge, desteklenmeyen şema) olduğu gibi kalır.
    static func ensurePresentable(_ validate: () throws -> Void) throws {
        do {
            try validate()
        } catch MonaryoError.paywallUnavailable(let reason) {
            throw MonaryoKMPFailure(code: "paywall_no_packages", message: reason)
        }
    }

    /// Hatayı ortak kodun beklediği `code`, ileti ve ek alanlara ayırır. Kodlar Kotlin katmanında
    /// (`MonaryoErrorCode.normalize`) tek tip kodlara çevrilir.
    static func failure(from error: Error) -> MonaryoKMPFailure {
        switch error {
        case let error as MonaryoKMPFailure:
            return error
        case let error as MonaryoError:
            var failure = MonaryoKMPFailure(code: error.code, message: error.errorDescription ?? error.code)
            failure.status = error.status
            failure.traceId = error.traceId
            if case .server(let server) = error, let detail = server.detail, !detail.isEmpty { failure.detail = detail }
            failure.fields = error.fields
            // `code` değişmez; mağaza hatalarının ayrımı bu iki alandadır (sözleşme 7.5).
            failure.failureReason = error.failureReason
            failure.storeCode = error.storeCode
            return failure
        case is CancellationError:
            return MonaryoKMPFailure(code: "unknown_error", message: "İşlem iptal edildi.")
        default:
            return MonaryoKMPFailure(code: "unknown_error", message: error.localizedDescription)
        }
    }

    // MARK: - İç işleyiş

    /// Yapılandırılmış örnekle işlemi arka planda çalıştırır ve sonucu bildirir.
    private func run(_ promise: MonaryoKMPPromise, operation: @escaping @Sendable (Monaryo) async throws -> MonaryoKMPValue) {
        guard let monaryo = instance else {
            promise.reject(MonaryoKMPFailure(code: "not_configured", message: "Önce Monaryo.configure çağrılmalıdır."))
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
                guard let self, let json = try? MonaryoKMPJSON.string(from: MonaryoKMPJSON.customerInfoObject(info)) else { continue }
                self.onCustomerInfo?(json)
            }
        }
        locked {
            streamTask?.cancel()
            streamTask = task
            currentInstance = instance
            currentOfferings = nil
            placementOfferings = [:]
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

    /// Paket Kotlin'den gelen ürün bilgisiyle değil, yerel teklif listesinden bulunur.
    private func resolvePackage(_ monaryo: Monaryo, offering: String, identifier: String) async throws -> Package {
        if let package = package(offering: offering, identifier: identifier) { return package }
        let offerings = try await monaryo.offerings()
        store(offerings: offerings)
        guard let package = offerings[offering]?.package(identifier: identifier) else {
            throw MonaryoKMPFailure(code: "product_not_available", message: "Paket bulunamadı: \(offering)/\(identifier)")
        }
        return package
    }

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }
}
