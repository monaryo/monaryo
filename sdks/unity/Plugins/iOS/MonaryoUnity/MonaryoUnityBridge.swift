import Foundation

// Unity C# katmanının (Runtime/Unity/IosBridge.cs) `[DllImport("__Internal")]` ile çağırdığı C arayüzü.
// Protokol Android köprüsüyle aynıdır: her çağrı `(requestId, method, argsJson)` olarak gelir, sonuç
// `(requestId, success, json)` olarak geri çağrıyla döner. Başarılı yük `{"value": metin | bool | null}`,
// hata yükü `{ code, message, status, traceId, detail, fields, failureReason, storeCode }` biçimindedir.
// Satın alma denemesi olaylarını (sözleşme 3.6.1) MonaryoSwift kendisi gönderir; köprü ayrıca olay üretmez.

/// Sonuç geri çağrısı: `(requestId, success (0/1), json)`. JSON işaretçisi yalnız çağrı süresince geçerlidir.
public typealias MonaryoUnityResultCallback = @convention(c) (Int32, Int32, UnsafePointer<CChar>?) -> Void
/// Olay geri çağrısı: `CustomerInfo` değişikliğinde ve App Store'dan başlatılan satın almada JSON, akışın bildirim izni
/// isteğinde istek kimliği taşır.
public typealias MonaryoUnityEventCallback = @convention(c) (UnsafePointer<CChar>?) -> Void

/// C geri çağrılarını ve köprü çekirdeğini tutan tekil nesne.
final class MonaryoUnityBridge: @unchecked Sendable {
    static let shared = MonaryoUnityBridge()

    private let lock = NSLock()
    private var resultCallback: MonaryoUnityResultCallback?
    private var eventCallback: MonaryoUnityEventCallback?
    private var flowNotificationsCallback: MonaryoUnityEventCallback?
    private var purchaseIntentCallback: MonaryoUnityEventCallback?
    let core = MonaryoUnityCore()

    private init() {
        core.onCustomerInfo = { json in
            MonaryoUnityBridge.shared.emit(json)
        }
    }

    /// Akışın bildirim izni isteklerini alacak geri çağrıyı kaydeder; `nil` kaydı kaldırır ve akış izni beklemeden sürer.
    func setFlowNotificationsCallback(_ callback: MonaryoUnityEventCallback?) {
        lock.lock()
        flowNotificationsCallback = callback
        lock.unlock()
        if callback == nil {
            core.onFlowNotificationsRequested = nil
        } else {
            core.onFlowNotificationsRequested = { requestId in
                MonaryoUnityBridge.shared.emitFlowNotifications(requestId)
            }
        }
    }

    /// App Store'dan başlatılan satın almaları alacak geri çağrıyı kaydeder; `nil` kaydı kaldırır. Kayıt yokken köprü
    /// satın almayı ertelemez, yerel SDK hemen satın alır.
    func setPurchaseIntentCallback(_ callback: MonaryoUnityEventCallback?) {
        lock.lock()
        purchaseIntentCallback = callback
        lock.unlock()
        if callback == nil {
            core.onPurchaseIntent = nil
        } else {
            core.onPurchaseIntent = { json in
                MonaryoUnityBridge.shared.emitPurchaseIntent(json)
            }
        }
    }

    func emitPurchaseIntent(_ json: String) {
        lock.lock()
        let callback = purchaseIntentCallback
        lock.unlock()
        json.withCString { pointer in callback?(pointer) }
    }

    func emitFlowNotifications(_ requestId: String) {
        lock.lock()
        let callback = flowNotificationsCallback
        lock.unlock()
        guard let callback else {
            // Geri çağrı bu arada kaldırıldıysa akış bekletilmez.
            core.flowNotifications.resolve(requestId, granted: false)
            return
        }
        requestId.withCString { pointer in callback(pointer) }
    }

    func setCallbacks(result: MonaryoUnityResultCallback?, event: MonaryoUnityEventCallback?) {
        lock.lock()
        resultCallback = result
        eventCallback = event
        lock.unlock()
    }

    func complete(requestId: Int32, success: Bool, json: String) {
        lock.lock()
        let callback = resultCallback
        lock.unlock()
        json.withCString { pointer in callback?(requestId, success ? 1 : 0, pointer) }
    }

    func emit(_ json: String) {
        lock.lock()
        let callback = eventCallback
        lock.unlock()
        json.withCString { pointer in callback?(pointer) }
    }

    /// Yöntem adına göre çekirdeğe yönlendirir.
    func invoke(requestId: Int32, method: String, argsJson: String) {
        let promise = MonaryoUnityCallbackPromise(requestId: requestId, bridge: self)
        guard let data = argsJson.data(using: .utf8),
              let args = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            promise.reject(MonaryoUnityFailure(code: "validation_failed", message: "Köprü argümanları JSON nesnesi değil."))
            return
        }
        switch method {
        case "configure":
            guard let apiKey = args.string("apiKey") else {
                promise.reject(MonaryoUnityFailure(code: "configuration_error", message: "apiKey zorunludur."))
                return
            }
            core.configure(
                apiKey: apiKey,
                appUserId: args.string("appUserId"),
                baseUrl: args.string("baseUrl"),
                entitlementVerification: args.string("entitlementVerification"),
                signingPublicKeys: (args["signingPublicKeys"] as? [Any])?.compactMap { $0 as? String },
                useTestStore: args["useTestStore"] as? Bool ?? false,
                observerMode: args["observerMode"] as? Bool ?? false,
                logLevel: args.string("logLevel"),
                handlesPurchaseIntents: args["handlesPurchaseIntents"] as? Bool ?? false,
                offlinePurchaseAccess: args["offlinePurchaseAccess"] as? Bool,
                promise: promise
            )
        case "setLogLevel":
            core.setLogLevel(args.string("logLevel"), promise: promise)
        case "getAppUserId":
            core.getAppUserId(promise: promise)
        case "isAnonymous":
            core.isAnonymous(promise: promise)
        case "getCustomerInfo":
            core.getCustomerInfo(forceRefresh: args["forceRefresh"] as? Bool ?? false, promise: promise)
        case "getOfferings":
            core.getOfferings(placement: args.string("placement"), promise: promise)
        case "purchasePackage":
            guard let offering = args.string("offeringIdentifier"), let package = args.string("packageIdentifier") else {
                promise.reject(MonaryoUnityFailure(code: "product_not_available", message: "offeringIdentifier ve packageIdentifier zorunludur."))
                return
            }
            core.purchasePackage(offeringIdentifier: offering, packageIdentifier: package, promise: promise)
        case "changeSubscription":
            guard let offering = args.string("offeringIdentifier"), let package = args.string("packageIdentifier") else {
                promise.reject(MonaryoUnityFailure(code: "product_not_available", message: "offeringIdentifier ve packageIdentifier zorunludur."))
                return
            }
            core.changeSubscription(offeringIdentifier: offering, packageIdentifier: package, promise: promise)
        case "recordPurchase":
            core.recordPurchase(
                transactionId: args.string("transactionId"),
                productId: args.string("productId"),
                presentedOfferingId: args.string("presentedOfferingId"),
                promise: promise
            )
        case "getOffers":
            core.getOffers(productId: args.string("productId"), promise: promise)
        case "purchasePackageWithOffer":
            guard let offering = args.string("offeringIdentifier"), let package = args.string("packageIdentifier"),
                  let offer = args["offer"] as? [String: Any],
                  let offerJson = try? JSONSerialization.data(withJSONObject: offer) else {
                promise.reject(MonaryoUnityFailure(
                    code: "validation_failed", message: "offeringIdentifier, packageIdentifier ve offer zorunludur."))
                return
            }
            core.purchasePackageWithOffer(offeringIdentifier: offering, packageIdentifier: package, offerJson: offerJson, promise: promise)
        case "presentOfferCodeRedemption":
            core.presentOfferCodeRedemption(promise: promise)
        case "presentPaywall":
            core.presentPaywall(
                offeringIdentifier: args.string("offeringIdentifier"), placement: args.string("placement"), promise: promise)
        case "presentCustomerCenter":
            core.presentCustomerCenter(optionsObject: args["options"] as? [String: Any] ?? [:], promise: promise)
        case "presentFlow":
            guard let flowId = args.string("flowId") else {
                promise.reject(MonaryoUnityFailure(code: "validation_failed", message: "flowId zorunludur."))
                return
            }
            core.presentFlow(flowId: flowId, handlesNotifications: args["handlesNotifications"] as? Bool ?? false, promise: promise)
        case "resolveFlowNotifications":
            guard let flowRequestId = args.string("requestId") else {
                promise.reject(MonaryoUnityFailure(code: "validation_failed", message: "requestId zorunludur."))
                return
            }
            core.resolveFlowNotifications(requestId: flowRequestId, granted: args["granted"] as? Bool ?? false, promise: promise)
        case "restorePurchases":
            // StoreKit 2'de geri yükleme `Transaction.currentEntitlements` üzerinden yapılır; `syncWithAppStore` önce
            // `AppStore.sync()` çağırır.
            core.restorePurchases(syncWithAppStore: args["syncWithAppStore"] as? Bool ?? false, promise: promise)
        case "syncPurchases":
            // Sessiz eşitleme aynı akıştır; kullanıcıya parola sorabilecek `AppStore.sync()` hiç çağrılmaz.
            core.restorePurchases(promise: promise)
        case "showInAppMessages":
            // iOS'ta `deferStoreMessages` ile bekletilen App Store iletileri gösterilir.
            core.showStoreMessages(promise: promise)
        case "deferStoreMessages":
            core.deferStoreMessages(promise: promise)
        case "getFlow":
            guard let flowId = args.string("flowId") else {
                promise.reject(MonaryoUnityFailure(code: "validation_failed", message: "flowId zorunludur."))
                return
            }
            core.getFlow(flowId: flowId, promise: promise)
        case "purchaseIntent":
            guard let productIdentifier = args.string("productIdentifier") else {
                promise.reject(MonaryoUnityFailure(code: "validation_failed", message: "productIdentifier zorunludur."))
                return
            }
            core.purchaseIntent(productIdentifier: productIdentifier, promise: promise)
        case "logIn":
            guard let appUserId = args.string("appUserId") else {
                promise.reject(MonaryoUnityFailure(code: "invalid_app_user_id", message: "appUserId zorunludur."))
                return
            }
            core.logIn(appUserId: appUserId, promise: promise)
        case "logOut":
            core.logOut(promise: promise)
        case "redeemWebPurchase":
            core.redeemWebPurchase(codeOrUrl: args.string("codeOrUrl") ?? "", promise: promise)
        case "purchaseOnWeb", "isWebPurchaseAvailable":
            guard let offering = args.string("offeringIdentifier"), let package = args.string("packageIdentifier") else {
                promise.reject(MonaryoUnityFailure(code: "product_not_available", message: "offeringIdentifier ve packageIdentifier zorunludur."))
                return
            }
            if method == "purchaseOnWeb" {
                core.purchaseOnWeb(
                    offeringIdentifier: offering,
                    packageIdentifier: package,
                    couponCode: args.string("couponCode"),
                    promise: promise
                )
            } else {
                core.isWebPurchaseAvailable(offeringIdentifier: offering, packageIdentifier: package, promise: promise)
            }
        case "getWallet":
            core.getWallet(promise: promise)
        case "getWalletTransactions":
            core.getWalletTransactions(
                currency: args.string("currency"),
                limit: (args["limit"] as? NSNumber)?.intValue,
                cursor: args.string("cursor"),
                promise: promise
            )
        case "spendCurrency":
            guard let currency = args.string("currency"), let amount = (args["amount"] as? NSNumber)?.int64Value,
                  let idempotencyKey = args.string("idempotencyKey") else {
                promise.reject(MonaryoUnityFailure(code: "validation_failed", message: "currency, amount ve idempotencyKey zorunludur."))
                return
            }
            core.spendCurrency(
                currency: currency,
                amount: amount,
                reference: args.string("reference"),
                idempotencyKey: idempotencyKey,
                promise: promise
            )
        case "collectAppleAdsAttribution":
            core.collectAppleAdsAttribution(promise: promise)
        case "setAttributes":
            guard let json = args.string("attributesJson") else {
                promise.reject(MonaryoUnityFailure(code: "validation_failed", message: "attributesJson zorunludur."))
                return
            }
            core.setAttributes(attributesJson: json, promise: promise)
        case "setPaywallVariables":
            guard let json = args.string("variablesJson") else {
                promise.reject(MonaryoUnityFailure(code: "validation_failed", message: "variablesJson zorunludur."))
                return
            }
            core.setPaywallVariables(variablesJson: json, promise: promise)
        default:
            promise.reject(MonaryoUnityFailure(code: "unknown_error", message: "Bilinmeyen köprü yöntemi: \(method)"))
        }
    }
}

/// Sonucu C geri çağrısına JSON olarak ileten sonuçlandırıcı.
struct MonaryoUnityCallbackPromise: MonaryoUnityPromise {
    let requestId: Int32
    let bridge: MonaryoUnityBridge

    func resolve(_ value: MonaryoUnityValue) {
        let payload: Any
        switch value {
        case .none: payload = NSNull()
        case .string(let text): payload = text
        case .bool(let flag): payload = flag
        }
        bridge.complete(requestId: requestId, success: true, json: Self.serialize(["value": payload]))
    }

    func reject(_ failure: MonaryoUnityFailure) {
        bridge.complete(requestId: requestId, success: false, json: Self.serialize(Self.payload(for: failure)))
    }

    static func payload(for failure: MonaryoUnityFailure) -> [String: Any] {
        var object: [String: Any] = ["code": failure.code, "message": failure.message]
        if let status = failure.status { object["status"] = status }
        if let traceId = failure.traceId { object["traceId"] = traceId }
        if let detail = failure.detail { object["detail"] = detail }
        if !failure.fields.isEmpty { object["fields"] = failure.fields }
        if let failureReason = failure.failureReason { object["failureReason"] = failureReason }
        if let storeCode = failure.storeCode { object["storeCode"] = storeCode }
        return object
    }

    static func serialize(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.fragmentsAllowed]),
              let text = String(data: data, encoding: .utf8) else {
            return "{\"code\":\"unexpected_response\",\"message\":\"Köprü yanıtı JSON'a çevrilemedi.\"}"
        }
        return text
    }
}

private extension Dictionary where Key == String, Value == Any {
    /// `null` ve metin olmayan değerleri `nil` sayar.
    func string(_ key: String) -> String? {
        self[key] as? String
    }
}

@_cdecl("monaryo_unity_set_callbacks")
public func monaryo_unity_set_callbacks(_ result: MonaryoUnityResultCallback?, _ event: MonaryoUnityEventCallback?) {
    MonaryoUnityBridge.shared.setCallbacks(result: result, event: event)
}

@_cdecl("monaryo_unity_set_flow_notifications_callback")
public func monaryo_unity_set_flow_notifications_callback(_ callback: MonaryoUnityEventCallback?) {
    MonaryoUnityBridge.shared.setFlowNotificationsCallback(callback)
}

@_cdecl("monaryo_unity_set_purchase_intent_callback")
public func monaryo_unity_set_purchase_intent_callback(_ callback: MonaryoUnityEventCallback?) {
    MonaryoUnityBridge.shared.setPurchaseIntentCallback(callback)
}

@_cdecl("monaryo_unity_invoke")
public func monaryo_unity_invoke(_ requestId: Int32, _ method: UnsafePointer<CChar>?, _ argsJson: UnsafePointer<CChar>?) {
    // İşaretçiler yalnız çağrı süresince geçerlidir; metinler hemen kopyalanır.
    let methodName = method.map { String(cString: $0) } ?? ""
    let args = argsJson.map { String(cString: $0) } ?? "{}"
    MonaryoUnityBridge.shared.invoke(requestId: requestId, method: methodName, argsJson: args)
}
