import UIKit
import XCTest
@testable import MonaryoCapacitorPlugin
@testable import MonaryoSwift

/// Köprü çekirdeğinin Capacitor'dan bağımsız davranışları.
final class BridgeTests: XCTestCase {
    func testAttributesKeepNullValues() throws {
        let attributes = try BridgeJSON.attributes(from: #"{"$email":"ayse@example.com","plan_hint":null}"#)
        XCTAssertEqual(attributes["$email"], .some("ayse@example.com"))
        XCTAssertEqual(attributes["plan_hint"], .some(nil))
    }

    func testAttributesRejectNonStringValues() {
        XCTAssertThrowsError(try BridgeJSON.attributes(from: #"{"count":3}"#)) { error in
            XCTAssertEqual((error as? BridgeFailure)?.code, "validation_failed")
            XCTAssertEqual((error as? BridgeFailure)?.fields, ["count": "invalid_value"])
        }
        XCTAssertThrowsError(try BridgeJSON.attributes(from: "[]"))
    }

    func testServerErrorCarriesStatusTraceAndFields() {
        let server = MonaryoError.ServerError(
            status: 422, code: "validation_failed", detail: "appUserId eksik",
            fields: ["appUserId": "required"], traceId: "6a94"
        )
        let failure = MonaryoCapacitorBridge.failure(from: MonaryoError.server(server))
        XCTAssertEqual(failure.code, "validation_failed")
        XCTAssertEqual(failure.status, 422)
        XCTAssertEqual(failure.traceId, "6a94")
        XCTAssertEqual(failure.detail, "appUserId eksik")
        XCTAssertEqual(failure.fields, ["appUserId": "required"])
    }

    func testLocalErrorsKeepNativeCodes() {
        XCTAssertEqual(MonaryoCapacitorBridge.failure(from: MonaryoError.purchaseCancelled).code, "purchase_cancelled")
        XCTAssertEqual(MonaryoCapacitorBridge.failure(from: MonaryoError.paymentPending).code, "payment_pending")
        XCTAssertEqual(MonaryoCapacitorBridge.failure(from: CancellationError()).code, "unknown_error")
    }

    func testCallsBeforeConfigureAreRejected() {
        let bridge = MonaryoCapacitorBridge()
        let promise = RecordingPromise()
        bridge.getAppUserId(promise: promise)
        XCTAssertEqual(promise.failure?.code, "not_configured")
    }

    func testSecretKeyIsRejected() {
        let bridge = MonaryoCapacitorBridge()
        let promise = RecordingPromise()
        bridge.configure(apiKey: "msk_gizli_ornek", appUserId: nil, baseUrl: nil, promise: promise)
        XCTAssertEqual(promise.failure?.code, "invalid_configuration")
        XCTAssertNil(bridge.instance)
    }

    // MARK: - 1.1.0

    func testInvalidVerificationModeIsRejected() {
        let bridge = MonaryoCapacitorBridge()
        let promise = RecordingPromise()
        bridge.configure(apiKey: "mpk_ornek", appUserId: nil, baseUrl: nil, entitlementVerification: "strict", promise: promise)
        XCTAssertEqual(promise.failure?.code, "invalid_configuration")
        XCTAssertNil(bridge.instance)
    }

    func testClientErrorsKeepTheirCodes() {
        let failure = MonaryoCapacitorBridge.failure(
            from: MonaryoError.client(.init(code: .signatureVerificationFailed, message: "imza geçersiz"))
        )
        XCTAssertEqual(failure.code, "signature_verification_failed")
        XCTAssertEqual(failure.message, "imza geçersiz")
        XCTAssertEqual(
            MonaryoCapacitorBridge.failure(from: MonaryoError.client(.init(code: .offerNotSupported, message: "x"))).code,
            "offer_not_supported"
        )
    }

    func testTestStorePackageHasNoPrice() throws {
        let package = Package(
            identifier: "$annual",
            offeringIdentifier: "default",
            storeProduct: .testStore(productIdentifier: "com.acme.premium.annual", packageIdentifier: "$annual")
        )
        let object = BridgeJSON.packageObject(package)
        let product = try XCTUnwrap(object["product"] as? [String: Any])
        XCTAssertEqual(object["identifier"] as? String, "$annual")
        XCTAssertEqual(product["identifier"] as? String, "com.acme.premium.annual")
        XCTAssertEqual(product["title"] as? String, "com.acme.premium.annual")
        XCTAssertEqual(product["isTestStoreProduct"] as? Bool, true)
        XCTAssertEqual(product["priceString"] as? String, "")
        XCTAssertEqual(product["priceMicros"] as? Int64, 0)
        XCTAssertNil(product["currencyCode"])
        XCTAssertEqual(product["subscriptionPeriod"] as? String, "P1Y")
    }

    func testStorePackageKeepsPrice() throws {
        let package = Package(
            identifier: "$monthly",
            offeringIdentifier: "default",
            storeProduct: StoreProduct(
                productIdentifier: "com.acme.premium.monthly",
                localizedTitle: "Aylık",
                localizedDescription: "",
                price: 59.99,
                localizedPriceString: "₺59,99",
                currencyCode: "TRY",
                subscriptionPeriod: SubscriptionPeriodInfo(value: 1, unit: .month)
            )
        )
        let product = try XCTUnwrap(BridgeJSON.packageObject(package)["product"] as? [String: Any])
        XCTAssertEqual(product["isTestStoreProduct"] as? Bool, false)
        XCTAssertEqual(product["priceString"] as? String, "₺59,99")
        XCTAssertEqual(product["currencyCode"] as? String, "TRY")
        XCTAssertEqual(product["priceMicros"] as? Int64, 59_990_000)
        XCTAssertEqual(product["subscriptionPeriod"] as? String, "P1M")
    }

    func testOffersUseContractFieldNames() throws {
        let offer = StoreOffer(
            store: .apple, kind: .offerCode, productID: "com.acme.premium.annual", offerIdentifier: "SPRING",
            displayName: "Bahar", isEligible: true, code: "SPRING2026",
            redemptionURL: URL(string: "https://apps.apple.com/redeem?code=SPRING2026")
        )
        let json = try BridgeJSON.offersJSON([offer])
        let decoded = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]])
        XCTAssertEqual(decoded.first?["productId"] as? String, "com.acme.premium.annual")
        XCTAssertEqual(decoded.first?["eligible"] as? Bool, true)
        XCTAssertEqual(decoded.first?["kind"] as? String, "offer_code")
        XCTAssertEqual(decoded.first?["redemptionUrl"] as? String, "https://apps.apple.com/redeem?code=SPRING2026")
    }

    func testOfferReferenceMatchesByIdentity() {
        let offer = StoreOffer(store: .apple, kind: .promotional, productID: "p", offerIdentifier: "o", requiresSignature: true)
        XCTAssertTrue(OfferReference(store: "apple", kind: "promotional", productId: "p", offerIdentifier: "o").matches(offer))
        XCTAssertFalse(OfferReference(store: "google", kind: "promotional", productId: "p", offerIdentifier: "o").matches(offer))
        XCTAssertFalse(OfferReference(store: "apple", kind: "win_back", productId: "p", offerIdentifier: "o").matches(offer))
        XCTAssertFalse(OfferReference(store: "", kind: "", productId: "", offerIdentifier: "").matches(offer))
    }

    func testPresentationResultJSON() throws {
        let cancelled = try decode(BridgeJSON.presentationJSON(.cancelled))
        XCTAssertEqual(cancelled["result"] as? String, "cancelled")
        XCTAssertNil(cancelled["customerInfo"])

        var failure = BridgeFailure(code: "paywall_unavailable", message: "paywall yok")
        failure.status = 404
        let error = try decode(BridgeJSON.presentationJSON(.error(failure)))
        XCTAssertEqual(error["result"] as? String, "error")
        let body = try XCTUnwrap(error["error"] as? [String: Any])
        XCTAssertEqual(body["code"] as? String, "paywall_unavailable")
        XCTAssertEqual(body["message"] as? String, "paywall yok")
        XCTAssertEqual(body["status"] as? Int, 404)
    }

    func testPresentationOutcomeNames() {
        XCTAssertEqual(PresentationOutcome.cancelled.result, "cancelled")
        XCTAssertEqual(PresentationOutcome.error(BridgeFailure(code: "x", message: "y")).result, "error")
    }

    func testPresentationWithoutPresenterReportsError() async {
        let outcome = await MainActor.run { () -> PresentationOutcome? in
            var received: PresentationOutcome?
            let session = PresentationSession { received = $0 }
            session.present(UIViewController(), from: nil)
            return received
        }
        guard case .error(let failure)? = outcome else {
            return XCTFail("error sonucu bekleniyordu")
        }
        XCTAssertEqual(failure.code, "presentation_unavailable")
    }

    func testPresentationSessionFinishesOnce() async {
        let results = await MainActor.run { () -> [String] in
            var received: [String] = []
            let session = PresentationSession { received.append($0.result) }
            session.finish(.cancelled)
            session.close(with: .error(BridgeFailure(code: "x", message: "y")))
            return received
        }
        XCTAssertEqual(results, ["cancelled"])
    }

    func testCallsBeforeConfigureAreRejectedForNewMethods() {
        let bridge = MonaryoCapacitorBridge()
        let offers = RecordingPromise()
        bridge.getOffers(productId: nil, promise: offers)
        XCTAssertEqual(offers.failure?.code, "not_configured")
        let paywall = RecordingPromise()
        bridge.presentPaywall(offeringId: nil, presenter: { nil }, promise: paywall)
        XCTAssertEqual(paywall.failure?.code, "not_configured")
    }

    func testWalletRequestsAreDecodedAndResponsesKeepContractShape() throws {
        let spend = try BridgeJSON.request(
            BridgeJSON.SpendRequest.self,
            from: #"{"currency":"gems","amount":50,"reference":null,"idempotencyKey":"order-1"}"#
        )
        XCTAssertEqual(spend.amount, 50)
        XCTAssertNil(spend.reference)
        XCTAssertEqual(spend.idempotencyKey, "order-1")
        XCTAssertThrowsError(try BridgeJSON.request(BridgeJSON.SpendRequest.self, from: "{}")) { error in
            XCTAssertEqual((error as? BridgeFailure)?.code, "validation_failed")
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let response = #"""
        {"appUserId":"user_42","transaction":{"id":"t1","currency":"gems","amount":-50,"reason":"season_bonus",
        "balanceAfter":9007199254740993,"createdAt":"2026-12-12T09:31:00Z"},
        "balance":{"currency":"gems","balance":300}}
        """#
        let operation = try decoder.decode(WalletOperation.self, from: Data(response.utf8))
        let json = try decode(try BridgeJSON.contractString(operation))
        XCTAssertEqual((json["balance"] as? [String: Any])?["balance"] as? Int, 300)
        XCTAssertEqual(json["verification"] as? String, "notRequested")
        let transaction = try XCTUnwrap(json["transaction"] as? [String: Any])
        XCTAssertEqual(transaction["reason"] as? String, "season_bonus")
        XCTAssertEqual((transaction["balanceAfter"] as? NSNumber)?.int64Value, 9_007_199_254_740_993)
        XCTAssertEqual(transaction["createdAt"] as? String, "2026-12-12T09:31:00Z")
    }

    func testWalletCallsBeforeConfigureAreRejected() {
        let bridge = MonaryoCapacitorBridge()
        let promise = RecordingPromise()
        bridge.spendCurrency(requestJson: "{}", promise: promise)
        XCTAssertEqual(promise.failure?.code, "not_configured")
    }

    // MARK: - 1.3.0 (karşılama akışı)

    func testFlowResultKeepsStatusAnswersAndLastScreen() throws {
        let result = FlowResult(status: .completed, answers: ["goal": ["work"], "topics": ["notes", "habits"]], lastScreenID: "offer")
        let json = try decode(try BridgeJSON.flowJSON(result))
        XCTAssertEqual(json["status"] as? String, "completed")
        XCTAssertEqual(json["lastScreenId"] as? String, "offer")
        XCTAssertEqual(json["answers"] as? [String: [String]], ["goal": ["work"], "topics": ["notes", "habits"]])
        XCTAssertNil(json["error"])

        let dismissed = try decode(try BridgeJSON.flowJSON(FlowResult(status: .dismissed, answers: [:], lastScreenID: "welcome")))
        XCTAssertEqual(dismissed["status"] as? String, "dismissed")
        XCTAssertEqual((dismissed["answers"] as? [String: Any])?.isEmpty, true)
    }

    func testFlowErrorCarriesCodeAndStatus() throws {
        let server = MonaryoError.ServerError(status: 404, code: "flow_not_found", detail: "Akış yayında değil.", fields: [:], traceId: "t1")
        let json = try decode(try BridgeJSON.flowErrorJSON(MonaryoCapacitorBridge.failure(from: MonaryoError.server(server))))
        XCTAssertEqual(json["status"] as? String, "error")
        XCTAssertEqual((json["answers"] as? [String: Any])?.isEmpty, true)
        XCTAssertNil(json["lastScreenId"])
        let error = try XCTUnwrap(json["error"] as? [String: Any])
        XCTAssertEqual(error["code"] as? String, "flow_not_found")
        XCTAssertEqual(error["status"] as? Int, 404)
        XCTAssertEqual(error["traceId"] as? String, "t1")
    }

    func testGetFlowBeforeConfigureIsRejected() {
        let promise = RecordingPromise()
        MonaryoCapacitorBridge().getFlow(flowId: "onboarding", promise: promise)
        XCTAssertEqual(promise.failure?.code, "not_configured")
    }

    func testDownloadedFlowCarriesTheDocumentAsSent() throws {
        // Sözleşmedeki örnek belgeye tanınmayan bir alan eklenir: köprü belgeyi olduğu gibi JS'e verir.
        let example = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("contracts/examples/flow-v1.example.json")
        var document = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: example)) as? [String: Any])
        document["x-future"] = true
        let response = try JSONSerialization.data(withJSONObject: ["id": "onboarding", "version": 3, "document": document])
        let flow = try JSONDecoder().decode(MonaryoFlow.self, from: response)
        let json = try decode(try BridgeJSON.flowDocumentString(flow))
        XCTAssertEqual(json["id"] as? String, "onboarding")
        XCTAssertEqual(json["version"] as? Int, 3)
        XCTAssertEqual(json["document"] as? NSDictionary, document as NSDictionary)
    }

    func testStoreMessageCallsResolveWithoutConfiguration() {
        // Erteleme ve gösterme yapılandırma beklemez ve hata vermez.
        let bridge = MonaryoCapacitorBridge()
        let deferred = RecordingPromise()
        bridge.deferStoreMessages(promise: deferred)
        let shown = RecordingPromise()
        bridge.showInAppMessages(promise: shown)
        let deadline = Date().addingTimeInterval(2)
        while (deferred.value == nil || shown.value == nil) && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertNil(deferred.failure)
        XCTAssertEqual(deferred.value, BridgeValue.none)
        XCTAssertNil(shown.failure)
        XCTAssertEqual(shown.value, BridgeValue.none)
    }

    func testPresentFlowBeforeConfigureIsRejected() {
        let bridge = MonaryoCapacitorBridge()
        let promise = RecordingPromise()
        bridge.presentFlow(flowId: "onboarding", handlesNotifications: true, presenter: { nil }, promise: promise)
        XCTAssertEqual(promise.failure?.code, "not_configured")
    }

    func testFlowWithoutPresenterIsUnavailable() async throws {
        let flow = try Self.flow()
        do {
            _ = try await PresentationCoordinator.presentFlow(flow, options: FlowOptions(), presenter: { nil })
            XCTFail("presentation_unavailable bekleniyordu")
        } catch {
            XCTAssertEqual((error as? BridgeFailure)?.code, "presentation_unavailable")
        }
    }

    func testNotificationRequestIsAnsweredByTheApp() async {
        let bridge = MonaryoCapacitorBridge()
        // Dinleyen yoksa izin verilmemiş sayılır ve akış beklemez.
        let unanswered = await bridge.flowNotifications.request()
        XCTAssertFalse(unanswered)

        let requested = RequestLog()
        bridge.onFlowNotificationsRequested = { [bridge] requestId in
            requested.append(requestId)
            // Bilinmeyen kimlik yok sayılır; yalnız ilk yanıt geçerlidir.
            bridge.resolveFlowNotifications(requestId: "bilinmeyen", granted: false)
            bridge.resolveFlowNotifications(requestId: requestId, granted: true)
            bridge.resolveFlowNotifications(requestId: requestId, granted: false)
        }
        let granted = await bridge.flowNotifications.request()
        XCTAssertTrue(granted)
        XCTAssertEqual(requested.values.count, 1)
    }

    func testUnansweredNotificationRequestsAreReleased() async {
        let requests = FlowNotificationRequests()
        requests.handler = { _ in }
        async let pending = requests.request()
        // İstek kaydedilene kadar bekle, ardından akış kapanmış gibi bırak.
        try? await Task.sleep(nanoseconds: 50_000_000)
        requests.cancelAll()
        let granted = await pending
        XCTAssertFalse(granted)
    }

    // MARK: - 1.4.0

    func testStoreErrorsCarryFailureReasonAndStoreCode() {
        // StoreKit hatası `store_error` kodunu korur; neden ve ham mağaza kodu ayrı alanlardadır.
        let store = MonaryoCapacitorBridge.failure(
            from: StoreFailure(storeCode: "StoreKitError.networkError", detail: "Mağazaya ulaşılamadı.").error)
        XCTAssertEqual(store.code, "store_error")
        XCTAssertEqual(store.failureReason, "network_error")
        XCTAssertEqual(store.storeCode, "StoreKitError.networkError")

        let cancelled = MonaryoCapacitorBridge.failure(from: MonaryoError.purchaseCancelled)
        XCTAssertEqual(cancelled.code, "purchase_cancelled")
        XCTAssertEqual(cancelled.failureReason, "cancelled")
        XCTAssertNil(cancelled.storeCode)
        XCTAssertEqual(MonaryoCapacitorBridge.failure(from: MonaryoError.paymentPending).failureReason, "pending")
        XCTAssertEqual(
            MonaryoCapacitorBridge.failure(from: MonaryoError.productNotAvailable(productID: "com.acme.x")).failureReason,
            "product_not_available")

        // Mağaza dışı hatalarda alanlar boştur.
        let server = MonaryoCapacitorBridge.failure(
            from: MonaryoError.server(.init(status: 422, code: "validation_failed", detail: nil, fields: [:], traceId: nil)))
        XCTAssertNil(server.failureReason)
        XCTAssertNil(server.storeCode)
        XCTAssertNil(MonaryoCapacitorBridge.failure(from: CancellationError()).failureReason)
    }

    func testLogLevelNamesMapToNativeLevels() {
        XCTAssertEqual(BridgeJSON.logLevel(named: "none"), Monaryo.LogLevel.none)
        XCTAssertEqual(BridgeJSON.logLevel(named: "error"), .error)
        XCTAssertEqual(BridgeJSON.logLevel(named: "warn"), .warn)
        XCTAssertEqual(BridgeJSON.logLevel(named: "info"), .info)
        XCTAssertEqual(BridgeJSON.logLevel(named: "debug"), .debug)
        XCTAssertNil(BridgeJSON.logLevel(named: "verbose"))
    }

    func testSetLogLevelWorksBeforeConfigureAndRejectsUnknownLevels() {
        let previous = Monaryo.logLevel
        defer { Monaryo.logLevel = previous }
        let bridge = MonaryoCapacitorBridge()

        let accepted = RecordingPromise()
        bridge.setLogLevel(level: "debug", promise: accepted)
        XCTAssertEqual(accepted.value, BridgeValue.none)
        XCTAssertEqual(Monaryo.logLevel, .debug)

        let rejected = RecordingPromise()
        bridge.setLogLevel(level: "verbose", promise: rejected)
        XCTAssertEqual(rejected.failure?.code, "validation_failed")
        XCTAssertEqual(rejected.failure?.fields, ["level": "invalid_value"])
        let missing = RecordingPromise()
        bridge.setLogLevel(level: nil, promise: missing)
        XCTAssertEqual(missing.failure?.code, "validation_failed")
        XCTAssertEqual(Monaryo.logLevel, .debug)
    }

    func testSetPaywallVariablesBeforeConfigureIsRejected() {
        let promise = RecordingPromise()
        MonaryoCapacitorBridge().setPaywallVariables(variablesJson: "{\"plan\":\"pro\"}", promise: promise)
        XCTAssertEqual(promise.failure?.code, "not_configured")
    }

    func testRestoreAndPurchaseIntentBeforeConfigureAreRejected() {
        let bridge = MonaryoCapacitorBridge()
        let restore = RecordingPromise()
        bridge.restorePurchases(syncWithAppStore: true, promise: restore)
        XCTAssertEqual(restore.failure?.code, "not_configured")
        let intent = RecordingPromise()
        bridge.purchaseIntent(productIdentifier: "com.acme.premium.annual", promise: intent)
        XCTAssertEqual(intent.failure?.code, "not_configured")
    }

    func testPurchaseIntentEventCarriesRequestProductAndWinBackOffer() throws {
        let plain = BridgeJSON.purchaseIntentObject(Self.intent(), requestId: "req_1")
        XCTAssertEqual(plain["requestId"] as? String, "req_1")
        XCTAssertEqual(plain["productIdentifier"] as? String, "com.acme.premium.annual")
        XCTAssertTrue(plain["winBackOfferIdentifier"] is NSNull)
        // Olay JSON'a çevrilebilmelidir (NSNull → null).
        let json = try decode(try BridgeJSON.string(from: plain))
        XCTAssertTrue(json["winBackOfferIdentifier"] is NSNull)

        let winBack = BridgeJSON.purchaseIntentObject(Self.intent(winBack: "winback_1"), requestId: "req_2")
        XCTAssertEqual(winBack["winBackOfferIdentifier"] as? String, "winback_1")
    }

    func testPurchaseIntentWithoutListenerKeepsNativeDefault() async {
        let requests = PurchaseIntentRequests()
        let decision = await requests.decide(Self.intent())
        XCTAssertEqual(decision, .purchaseNow)
        XCTAssertNil(requests.deferredIntent("com.acme.premium.annual"))
    }

    func testPurchaseIntentDecisionComesFromTheApp() async throws {
        let bridge = MonaryoCapacitorBridge()
        let events = RequestLog()
        bridge.onPurchaseIntentRequested = { [bridge] json in
            events.append(json)
            guard
                let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
                let requestId = object["requestId"] as? String
            else { return }
            // Bilinmeyen kimlik yok sayılır; yalnız ilk yanıt geçerlidir.
            bridge.resolvePurchaseIntent(requestId: "bilinmeyen", decision: "purchaseNow")
            bridge.resolvePurchaseIntent(requestId: requestId, decision: "defer")
            bridge.resolvePurchaseIntent(requestId: requestId, decision: "purchaseNow")
        }
        let deferred = await bridge.purchaseIntents.decide(Self.intent(winBack: "winback_1"))
        XCTAssertEqual(deferred, .deferPurchase)
        XCTAssertEqual(events.values.count, 1)
        let event = try decode(try XCTUnwrap(events.values.first))
        XCTAssertEqual(event["productIdentifier"] as? String, "com.acme.premium.annual")
        XCTAssertEqual(event["winBackOfferIdentifier"] as? String, "winback_1")

        // Ertelenen niyet `purchaseIntent` için saklanır; bırakılınca kaybolur.
        let stored = try XCTUnwrap(bridge.purchaseIntents.deferredIntent("com.acme.premium.annual"))
        XCTAssertEqual(stored.winBackOfferIdentifier, "winback_1")
        bridge.purchaseIntents.forget("com.acme.premium.annual")
        XCTAssertNil(bridge.purchaseIntents.deferredIntent("com.acme.premium.annual"))
    }

    func testPurchaseNowDecisionDoesNotStoreTheIntent() async {
        let bridge = MonaryoCapacitorBridge()
        bridge.onPurchaseIntentRequested = { [bridge] json in
            guard
                let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
                let requestId = object["requestId"] as? String
            else { return }
            // `defer` dışındaki her değer yerel varsayılandır.
            bridge.resolvePurchaseIntent(requestId: requestId, decision: "later")
        }
        let decision = await bridge.purchaseIntents.decide(Self.intent())
        XCTAssertEqual(decision, .purchaseNow)
        XCTAssertNil(bridge.purchaseIntents.deferredIntent("com.acme.premium.annual"))
    }

    func testUnansweredPurchaseIntentsFallBackToPurchaseNow() async {
        let requests = PurchaseIntentRequests()
        requests.handler = { _ in }
        async let pending = requests.decide(Self.intent())
        // İstek kaydedilene kadar bekle, ardından eklenti kapanmış gibi bırak.
        try? await Task.sleep(nanoseconds: 50_000_000)
        requests.cancelAll()
        let decision = await pending
        XCTAssertEqual(decision, .purchaseNow)
        XCTAssertNil(requests.deferredIntent("com.acme.premium.annual"))
    }

    private static func intent(winBack: String? = nil) -> StorePurchaseIntent {
        StorePurchaseIntent(
            storeProduct: .testStore(productIdentifier: "com.acme.premium.annual", packageIdentifier: "$annual"),
            winBackOfferIdentifier: winBack)
    }

    /// Tek ekranlı en küçük akış.
    private static func flow() throws -> MonaryoFlow {
        let json = #"""
        {"flow":{"id":"onboarding","version":1,"document":{"schemaVersion":1,"defaultLocale":"tr",
        "strings":{"tr":{"flow.back":"Geri","flow.close":"Kapat","flow.skip":"Atla","start":"Başla"}},
        "theme":{"light":{"background":"#FFFFFF","surface":"#F3F5F9","text":"#0B1220","secondaryText":"#5B6474",
        "accent":"#4268EA","onAccent":"#FFFFFF","border":"#D9DEE7"},
        "dark":{"background":"#0B1220","surface":"#162033","text":"#F5F7FB","secondaryText":"#A3ADBF",
        "accent":"#6B8BFF","onAccent":"#0B1220","border":"#2A3650"},"cornerRadius":12},
        "screens":[{"id":"welcome","components":[{"type":"button","textKey":"start","action":{"type":"next"}}]}]}}}
        """#
        return try MonaryoCoding.makeAPIDecoder().decode(FlowResponse.self, from: Data(json.utf8)).flow
    }

    private func decode(_ json: String) throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }
}

private final class RequestLog: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []

    var values: [String] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func append(_ value: String) {
        lock.lock()
        stored.append(value)
        lock.unlock()
    }
}

private final class RecordingPromise: BridgePromise, @unchecked Sendable {
    private(set) var value: BridgeValue?
    private(set) var failure: BridgeFailure?

    func resolve(_ value: BridgeValue) { self.value = value }
    func reject(_ failure: BridgeFailure) { self.failure = failure }
}
