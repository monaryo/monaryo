import Capacitor
import Foundation
// SPM'de MonaryoSwift ayrı hedeftir; CocoaPods'ta aynı modülde derlenir.
#if canImport(MonaryoSwift)
import MonaryoSwift
#endif
import UIKit

/// Monaryo Capacitor eklentisinin iOS yüzü.
///
/// Bütün iş MonaryoSwift'te yapılır (önbellek, anonim kimlik, StoreKit 2, doğrulama, `Transaction.updates`).
/// Bu sınıf yalnız Capacitor çağrılarını `MonaryoCapacitorBridge`'e iletir; JS katmanı (`src/parse.ts`)
/// yanıtları `{ value: <JSON metni> }` biçiminde bekler.
@objc(MonaryoPlugin)
public class MonaryoPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "MonaryoPlugin"
    public let jsName = "Monaryo"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "configure", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "getAppUserId", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "isAnonymous", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "getCustomerInfo", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "getOfferings", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "purchasePackage", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "changeSubscription", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "recordPurchase", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "restorePurchases", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "syncPurchases", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "logIn", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "logOut", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "redeemWebPurchase", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "purchaseOnWeb", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "isWebPurchaseAvailable", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "setAttributes", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "collectAppleAdsAttribution", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "setPaywallVariables", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "getWallet", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "getWalletTransactions", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "spendCurrency", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "getOffers", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "presentOfferCodeRedemption", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "presentPaywall", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "presentCustomerCenter", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "presentFlow", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "getFlow", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "resolveFlowNotifications", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "setLogLevel", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "showInAppMessages", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "deferStoreMessages", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "resolvePurchaseIntent", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "purchaseIntent", returnType: CAPPluginReturnPromise),
    ]

    /// Olay adı; JS tarafındaki `CUSTOMER_INFO_EVENT` ile aynıdır.
    static let customerInfoEvent = "customerInfoUpdated"
    /// Olay adı; JS tarafındaki `FLOW_NOTIFICATIONS_EVENT` ile aynıdır.
    static let flowNotificationsEvent = "flowNotificationsRequested"
    /// Olay adı; JS tarafındaki `PURCHASE_INTENT_EVENT` ile aynıdır.
    static let purchaseIntentEvent = "purchaseIntentRequested"

    private let bridgeCore = MonaryoCapacitorBridge()

    override public func load() {
        let emitter = EventEmitter(plugin: self)
        bridgeCore.onCustomerInfo = { json in
            emitter.emit(json)
        }
        bridgeCore.onFlowNotificationsRequested = { requestId in
            emitter.emit(requestId, event: MonaryoPlugin.flowNotificationsEvent)
        }
        bridgeCore.onPurchaseIntentRequested = { json in
            // Niyet uygulama açılırken gelebilir; JS dinleyicisi henüz bağlanmadıysa olay saklanır ve bağlanınca iletilir.
            emitter.emit(json, event: MonaryoPlugin.purchaseIntentEvent, retainUntilConsumed: true)
        }
    }

    deinit {
        bridgeCore.stopObserving()
        bridgeCore.flowNotifications.cancelAll()
        bridgeCore.purchaseIntents.cancelAll()
    }

    // `consumableProductIds` Android'e özgüdür; StoreKit 2'de tüketilebilir ürün işlem tamamlanınca tüketilir.
    @objc func configure(_ call: CAPPluginCall) {
        guard let apiKey = call.getString("apiKey") else {
            call.reject("apiKey zorunludur.", "configuration_error", nil, ["code": "configuration_error"])
            return
        }
        let keys = (call.getArray("signingPublicKeys") ?? []).compactMap { $0 as? String }
        bridgeCore.configure(
            apiKey: apiKey,
            appUserId: call.getString("appUserId"),
            baseUrl: call.getString("baseUrl"),
            entitlementVerification: call.getString("entitlementVerification"),
            signingPublicKeys: keys,
            useTestStore: call.getBool("useTestStore") ?? false,
            observerMode: call.getBool("observerMode") ?? false,
            offlinePurchaseAccess: call.getBool("offlinePurchaseAccess"),
            handlesPurchaseIntents: call.getBool("handlesPurchaseIntents") ?? false,
            promise: CallPromise(call)
        )
    }

    @objc func getAppUserId(_ call: CAPPluginCall) {
        bridgeCore.getAppUserId(promise: CallPromise(call))
    }

    @objc func isAnonymous(_ call: CAPPluginCall) {
        bridgeCore.isAnonymous(promise: CallPromise(call))
    }

    @objc func getCustomerInfo(_ call: CAPPluginCall) {
        bridgeCore.getCustomerInfo(forceRefresh: call.getBool("forceRefresh") ?? false, promise: CallPromise(call))
    }

    @objc func getOfferings(_ call: CAPPluginCall) {
        bridgeCore.getOfferings(placement: call.getString("placement"), promise: CallPromise(call))
    }

    @objc func purchasePackage(_ call: CAPPluginCall) {
        guard let offering = call.getString("offeringIdentifier"), let package = call.getString("packageIdentifier") else {
            call.reject("offeringIdentifier ve packageIdentifier zorunludur.", "product_not_available", nil, ["code": "product_not_available"])
            return
        }
        bridgeCore.purchasePackage(
            offeringIdentifier: offering,
            packageIdentifier: package,
            offer: Self.offerReference(call.getObject("offer")),
            promise: CallPromise(call)
        )
    }

    @objc func changeSubscription(_ call: CAPPluginCall) {
        guard let offering = call.getString("offeringIdentifier"), let package = call.getString("packageIdentifier") else {
            call.reject("offeringIdentifier ve packageIdentifier zorunludur.", "product_not_available", nil, ["code": "product_not_available"])
            return
        }
        bridgeCore.changeSubscription(offeringIdentifier: offering, packageIdentifier: package, promise: CallPromise(call))
    }

    @objc func recordPurchase(_ call: CAPPluginCall) {
        bridgeCore.recordPurchase(
            transactionId: call.getString("transactionId"),
            productId: call.getString("productId"),
            presentedOfferingId: call.getString("presentedOfferingId"),
            promise: CallPromise(call)
        )
    }

    @objc func getOffers(_ call: CAPPluginCall) {
        bridgeCore.getOffers(productId: call.getString("productId"), promise: CallPromise(call))
    }

    @objc func presentOfferCodeRedemption(_ call: CAPPluginCall) {
        bridgeCore.presentOfferCodeRedemption(offer: Self.offerReference(call.getObject("offer")), promise: CallPromise(call))
    }

    @objc func presentPaywall(_ call: CAPPluginCall) {
        bridgeCore.presentPaywall(
            offeringId: call.getString("offeringId"),
            placement: call.getString("placement"),
            presenter: presenter(),
            promise: CallPromise(call)
        )
    }

    @objc func presentCustomerCenter(_ call: CAPPluginCall) {
        let options = CustomerCenterOptions(
            supportEmail: call.getString("supportEmail"),
            supportURL: call.getString("supportUrl").flatMap(URL.init(string:)),
            localeOverride: call.getString("locale")
        )
        bridgeCore.presentCustomerCenter(options: options, presenter: presenter(), promise: CallPromise(call))
    }

    @objc func presentFlow(_ call: CAPPluginCall) {
        guard let flowId = call.getString("flowId") else {
            call.reject("flowId zorunludur.", "validation_failed", nil, ["code": "validation_failed"])
            return
        }
        bridgeCore.presentFlow(
            flowId: flowId,
            handlesNotifications: call.getBool("handlesNotifications") ?? false,
            presenter: presenter(),
            promise: CallPromise(call)
        )
    }

    @objc func getFlow(_ call: CAPPluginCall) {
        guard let flowId = call.getString("flowId") else {
            call.reject("flowId zorunludur.", "validation_failed", nil, ["code": "validation_failed"])
            return
        }
        bridgeCore.getFlow(flowId: flowId, promise: CallPromise(call))
    }

    @objc func resolveFlowNotifications(_ call: CAPPluginCall) {
        guard let requestId = call.getString("requestId") else {
            call.reject("requestId zorunludur.", "validation_failed", nil, ["code": "validation_failed"])
            return
        }
        bridgeCore.resolveFlowNotifications(requestId: requestId, granted: call.getBool("granted") ?? false)
        call.resolve()
    }

    /// Modal sunumlar Capacitor'ın kök görünüm denetleyicisinden yapılır; eklentiye zayıf başvuru tutulur.
    private func presenter() -> PresenterProvider {
        { [weak self] in self?.bridge?.viewController }
    }

    /// JS'teki `NativeOfferReference` nesnesini çözer. Eksik alanlı kimlik hiçbir teklifle eşleşmez ve
    /// `offer_not_found` ile sonuçlanır (teklifsiz satın almaya düşülmez).
    static func offerReference(_ object: JSObject?) -> OfferReference? {
        guard let object else { return nil }
        return OfferReference(
            store: object["store"] as? String ?? "",
            kind: object["kind"] as? String ?? "",
            productId: object["productId"] as? String ?? "",
            offerIdentifier: object["offerIdentifier"] as? String ?? ""
        )
    }

    @objc func restorePurchases(_ call: CAPPluginCall) {
        bridgeCore.restorePurchases(syncWithAppStore: call.getBool("syncWithAppStore") ?? false, promise: CallPromise(call))
    }

    @objc func setLogLevel(_ call: CAPPluginCall) {
        bridgeCore.setLogLevel(level: call.getString("level"), promise: CallPromise(call))
    }

    @objc func showInAppMessages(_ call: CAPPluginCall) {
        bridgeCore.showInAppMessages(promise: CallPromise(call))
    }

    @objc func deferStoreMessages(_ call: CAPPluginCall) {
        bridgeCore.deferStoreMessages(promise: CallPromise(call))
    }

    @objc func resolvePurchaseIntent(_ call: CAPPluginCall) {
        guard let requestId = call.getString("requestId") else {
            call.reject("requestId zorunludur.", "validation_failed", nil, ["code": "validation_failed"])
            return
        }
        bridgeCore.resolvePurchaseIntent(requestId: requestId, decision: call.getString("decision"))
        call.resolve()
    }

    @objc func purchaseIntent(_ call: CAPPluginCall) {
        guard let productIdentifier = call.getString("productIdentifier") else {
            call.reject("productIdentifier zorunludur.", "validation_failed", nil, ["code": "validation_failed"])
            return
        }
        bridgeCore.purchaseIntent(productIdentifier: productIdentifier, promise: CallPromise(call))
    }

    @objc func syncPurchases(_ call: CAPPluginCall) {
        // StoreKit 2'de geri yükleme kullanıcıya arayüz göstermez; sessiz eşitleme aynı akıştır.
        bridgeCore.restorePurchases(promise: CallPromise(call))
    }

    @objc func logIn(_ call: CAPPluginCall) {
        guard let appUserId = call.getString("appUserId") else {
            call.reject("appUserId zorunludur.", "invalid_app_user_id", nil, ["code": "invalid_app_user_id"])
            return
        }
        bridgeCore.logIn(appUserId: appUserId, promise: CallPromise(call))
    }

    @objc func logOut(_ call: CAPPluginCall) {
        bridgeCore.logOut(promise: CallPromise(call))
    }

    @objc func redeemWebPurchase(_ call: CAPPluginCall) {
        bridgeCore.redeemWebPurchase(codeOrUrl: call.getString("codeOrUrl") ?? "", promise: CallPromise(call))
    }

    @objc func purchaseOnWeb(_ call: CAPPluginCall) {
        guard let offering = call.getString("offeringIdentifier"), let package = call.getString("packageIdentifier") else {
            call.reject("offeringIdentifier ve packageIdentifier zorunludur.", "product_not_available", nil, ["code": "product_not_available"])
            return
        }
        bridgeCore.purchaseOnWeb(
            offeringIdentifier: offering,
            packageIdentifier: package,
            couponCode: call.getString("couponCode"),
            promise: CallPromise(call)
        )
    }

    @objc func isWebPurchaseAvailable(_ call: CAPPluginCall) {
        guard let offering = call.getString("offeringIdentifier"), let package = call.getString("packageIdentifier") else {
            call.reject("offeringIdentifier ve packageIdentifier zorunludur.", "product_not_available", nil, ["code": "product_not_available"])
            return
        }
        bridgeCore.isWebPurchaseAvailable(offeringIdentifier: offering, packageIdentifier: package, promise: CallPromise(call))
    }

    @objc func getWallet(_ call: CAPPluginCall) {
        bridgeCore.getWallet(promise: CallPromise(call))
    }

    @objc func getWalletTransactions(_ call: CAPPluginCall) {
        bridgeCore.getWalletTransactions(queryJson: call.getString("queryJson") ?? "", promise: CallPromise(call))
    }

    @objc func spendCurrency(_ call: CAPPluginCall) {
        bridgeCore.spendCurrency(requestJson: call.getString("requestJson") ?? "", promise: CallPromise(call))
    }

    @objc func setAttributes(_ call: CAPPluginCall) {
        guard let json = call.getString("attributesJson") else {
            call.reject("attributesJson zorunludur.", "validation_failed", nil, ["code": "validation_failed"])
            return
        }
        bridgeCore.setAttributes(attributesJson: json, promise: CallPromise(call))
    }

    @objc func collectAppleAdsAttribution(_ call: CAPPluginCall) {
        bridgeCore.collectAppleAdsAttribution(promise: CallPromise(call))
    }

    @objc func setPaywallVariables(_ call: CAPPluginCall) {
        guard let json = call.getString("variablesJson") else {
            call.reject("variablesJson zorunludur.", "validation_failed", nil, ["code": "validation_failed"])
            return
        }
        bridgeCore.setPaywallVariables(variablesJson: json, promise: CallPromise(call))
    }
}

/// `CAPPluginCall` sonuçlandırıcısı. Capacitor çağrıları iş parçacığı güvenlidir ve bir kez sonuçlanır;
/// Swift eşzamanlılık denetimi için kutulanır.
final class CallPromise: BridgePromise, @unchecked Sendable {
    private let call: CAPPluginCall

    init(_ call: CAPPluginCall) {
        self.call = call
    }

    func resolve(_ value: BridgeValue) {
        switch value {
        case .none: call.resolve()
        case .string(let text): call.resolve(["value": text])
        case .bool(let flag): call.resolve(["value": flag])
        }
    }

    func reject(_ failure: BridgeFailure) {
        var data: [String: Any] = ["code": failure.code]
        if let status = failure.status { data["status"] = status }
        if let traceId = failure.traceId { data["traceId"] = traceId }
        if let detail = failure.detail { data["detail"] = detail }
        if !failure.fields.isEmpty { data["fields"] = failure.fields }
        if let failureReason = failure.failureReason { data["failureReason"] = failureReason }
        if let storeCode = failure.storeCode { data["storeCode"] = storeCode }
        call.reject(failure.message, failure.code, nil, data)
    }
}

/// Yerel bildirimleri (`CustomerInfo`, akışın bildirim izni isteği, satın alma niyeti) JS olayına çevirir; eklentiye
/// zayıf başvuru tutar.
private final class EventEmitter: @unchecked Sendable {
    private weak var plugin: CAPPlugin?

    init(plugin: CAPPlugin) {
        self.plugin = plugin
    }

    func emit(_ value: String, event: String = MonaryoPlugin.customerInfoEvent, retainUntilConsumed: Bool = false) {
        plugin?.notifyListeners(event, data: ["value": value], retainUntilConsumed: retainUntilConsumed)
    }
}
