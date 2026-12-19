import Foundation
@testable import MonaryoSwift
import XCTest
@testable import MonaryoKMPBridge

/// Sonucu bellekte tutan sahte sonuçlandırıcı.
private final class RecordingPromise: MonaryoKMPPromise, @unchecked Sendable {
    private let lock = NSLock()
    private var storedValue: MonaryoKMPValue?
    private var storedFailure: MonaryoKMPFailure?

    var value: MonaryoKMPValue? { lock.withLock { storedValue } }
    var failure: MonaryoKMPFailure? { lock.withLock { storedFailure } }

    func resolve(_ value: MonaryoKMPValue) { lock.withLock { storedValue = value } }
    func reject(_ failure: MonaryoKMPFailure) { lock.withLock { storedFailure = failure } }
}

/// C geri çağrısına gelen son sonucu tutar (C işlev işaretçisi durum yakalayamaz).
private final class CallbackRecorder: @unchecked Sendable {
    static let shared = CallbackRecorder()
    private let lock = NSLock()
    private var results: [Int32: (success: Bool, json: String)] = [:]

    func record(_ requestId: Int32, _ success: Bool, _ json: String) { lock.withLock { results[requestId] = (success, json) } }
    func result(_ requestId: Int32) -> (success: Bool, json: String)? { lock.withLock { results[requestId] } }
}

/// Akışın bildirim izni isteği geri çağrısına gelen istek kimliklerini tutar.
private final class FlowRequestRecorder: @unchecked Sendable {
    static let shared = FlowRequestRecorder()
    private let lock = NSLock()
    private var requestIds: [String] = []

    func record(_ requestId: String) { lock.withLock { requestIds.append(requestId) } }
    func reset() { lock.withLock { requestIds = [] } }
    var all: [String] { lock.withLock { requestIds } }
}

/// App Store satın alma niyeti geri çağrısına gelen JSON'ları tutar.
private final class PurchaseIntentRecorder: @unchecked Sendable {
    static let shared = PurchaseIntentRecorder()
    private let lock = NSLock()
    private var payloads: [String] = []

    func record(_ json: String) { lock.withLock { payloads.append(json) } }
    func reset() { lock.withLock { payloads = [] } }
    var all: [String] { lock.withLock { payloads } }
}

final class MonaryoKMPBridgeTests: XCTestCase {
    func testAttributesDecodeTextAndNull() throws {
        let attributes = try MonaryoKMPJSON.attributes(from: #"{"$email":"a@example.com","plan":null}"#)
        XCTAssertEqual(attributes["$email"], .some("a@example.com"))
        XCTAssertEqual(attributes["plan"], .some(nil))
    }

    func testAttributesRejectNonTextValue() {
        XCTAssertThrowsError(try MonaryoKMPJSON.attributes(from: #"{"level":3}"#)) { error in
            let failure = error as? MonaryoKMPFailure
            XCTAssertEqual(failure?.code, "validation_failed")
            XCTAssertEqual(failure?.fields, ["level": "invalid_value"])
        }
    }

    func testCustomerCenterOptionsIgnoreEmptyValues() {
        let options = MonaryoKMPJSON.customerCenterOptions(from: [
            "supportEmail": "destek@example.com",
            "supportUrl": "",
            "localeOverride": "tr",
            "strings": ["title": "Aboneliğim", "bad": 3],
        ])
        XCTAssertEqual(options.supportEmail, "destek@example.com")
        XCTAssertNil(options.supportURL)
        XCTAssertEqual(options.localeOverride, "tr")
        XCTAssertEqual(options.strings, ["title": "Aboneliğim"])
    }

    func testFailurePayloadCarriesOptionalFields() {
        var failure = MonaryoKMPFailure(code: "rate_limited", message: "Yavaşlayın")
        failure.status = 429
        failure.traceId = "trace-1"
        let payload = MonaryoKMPCallbackPromise.payload(for: failure)
        XCTAssertEqual(payload["code"] as? String, "rate_limited")
        XCTAssertEqual(payload["status"] as? Int, 429)
        XCTAssertEqual(payload["traceId"] as? String, "trace-1")
        XCTAssertNil(payload["fields"])
    }

    func testCoreRejectsCallsBeforeConfigure() {
        let promise = RecordingPromise()
        MonaryoKMPCore().getAppUserId(promise: promise)
        XCTAssertEqual(promise.failure?.code, "not_configured")
        XCTAssertNil(promise.value)
    }

    func testUnpresentablePaywallMapsToNoPackages() {
        XCTAssertThrowsError(
            try MonaryoKMPCore.ensurePresentable { throw MonaryoError.paywallUnavailable(reason: "paket yok") }
        ) { error in
            XCTAssertEqual(error as? MonaryoKMPFailure, MonaryoKMPFailure(code: "paywall_no_packages", message: "paket yok"))
        }
    }

    func testInvalidPaywallKeepsNativeCode() {
        XCTAssertThrowsError(
            try MonaryoKMPCore.ensurePresentable { throw MonaryoError.invalidPaywall(reason: "bozuk belge") }
        ) { error in
            XCTAssertEqual(MonaryoKMPCore.failure(from: error).code, "invalid_paywall")
        }
        XCTAssertNoThrow(try MonaryoKMPCore.ensurePresentable {})
    }

    func testCoreRejectsSecretKey() {
        let promise = RecordingPromise()
        // ÖRNEK anahtar: gerçek değildir; yalnız `msk_` önekinin reddedildiğini sınar.
        MonaryoKMPCore().configure(apiKey: "msk_ornek_anahtar", appUserId: nil, baseUrl: nil, promise: promise)
        XCTAssertNotNil(promise.failure)
        XCTAssertNil(promise.value)
    }

    func testCInterfaceReportsUnknownMethodThroughCallback() {
        monaryo_kmp_set_callbacks({ requestId, success, json in
            CallbackRecorder.shared.record(requestId, success != 0, json.map { String(cString: $0) } ?? "")
        }, nil)
        "noSuchMethod".withCString { method in
            "{}".withCString { args in monaryo_kmp_invoke(7001, method, args) }
        }
        let result = CallbackRecorder.shared.result(7001)
        XCTAssertEqual(result?.success, false)
        XCTAssertTrue(result?.json.contains("unknown_error") == true)
        monaryo_kmp_set_callbacks(nil, nil)
    }

    func testCInterfaceValidatesSpendArguments() {
        monaryo_kmp_set_callbacks({ requestId, success, json in
            CallbackRecorder.shared.record(requestId, success != 0, json.map { String(cString: $0) } ?? "")
        }, nil)
        "spendCurrency".withCString { method in
            #"{"currency":"gems"}"#.withCString { args in monaryo_kmp_invoke(7003, method, args) }
            #"{"currency":"gems","amount":50,"idempotencyKey":"order-1"}"#.withCString { args in monaryo_kmp_invoke(7004, method, args) }
        }
        XCTAssertTrue(CallbackRecorder.shared.result(7003)?.json.contains("validation_failed") == true)
        XCTAssertTrue(CallbackRecorder.shared.result(7004)?.json.contains("not_configured") == true)
        monaryo_kmp_set_callbacks(nil, nil)
    }

    func testWalletKeepsContractShape() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let response = #"{"appUserId":"user_42","balances":[{"currency":"gems","name":"Gems","balance":9007199254740993,"updatedAt":null}]}"#
        let wallet = try decoder.decode(Wallet.self, from: Data(response.utf8))
        let text = try MonaryoKMPJSON.contractString(wallet)
        XCTAssertTrue(text.contains("9007199254740993"), text)
        XCTAssertTrue(text.contains(#""verification":"notRequested""#), text)
    }

    func testCInterfaceRejectsNonObjectArguments() {
        monaryo_kmp_set_callbacks({ requestId, success, json in
            CallbackRecorder.shared.record(requestId, success != 0, json.map { String(cString: $0) } ?? "")
        }, nil)
        "getOfferings".withCString { method in
            "[1,2]".withCString { args in monaryo_kmp_invoke(7002, method, args) }
        }
        let result = CallbackRecorder.shared.result(7002)
        XCTAssertEqual(result?.success, false)
        XCTAssertTrue(result?.json.contains("validation_failed") == true)
        monaryo_kmp_set_callbacks(nil, nil)
    }

    // MARK: - 1.3.0 (karşılama akışı)

    func testFlowResultKeepsTypeAnswersAndLastScreen() throws {
        let result = FlowResult(status: .completed, answers: ["goal": ["work"], "topics": ["notes", "habits"]], lastScreenID: "offer")
        let object = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(try MonaryoKMPJSON.flowString(result).utf8)) as? [String: Any])
        XCTAssertEqual(object["type"] as? String, "completed")
        XCTAssertEqual(object["lastScreenId"] as? String, "offer")
        XCTAssertEqual(object["answers"] as? [String: [String]], ["goal": ["work"], "topics": ["notes", "habits"]])

        let dismissed = try MonaryoKMPJSON.flowString(FlowResult(status: .dismissed, answers: [:], lastScreenID: "welcome"))
        XCTAssertTrue(dismissed.contains(#""type":"dismissed""#), dismissed)
    }

    func testCoreRejectsFlowBeforeConfigure() {
        let promise = RecordingPromise()
        MonaryoKMPCore().presentFlow(flowId: "onboarding", handlesNotifications: true, promise: promise)
        XCTAssertEqual(promise.failure?.code, "not_configured")
        let download = RecordingPromise()
        MonaryoKMPCore().getFlow(flowId: "onboarding", promise: download)
        XCTAssertEqual(download.failure?.code, "not_configured")
    }

    func testDownloadedFlowCarriesTheDocumentAsSent() throws {
        // Sözleşmedeki örnek belgeye tanınmayan bir alan eklenir: ortak kod belgeyi olduğu gibi uygulamaya verir.
        let example = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("contracts/examples/flow-v1.example.json")
        var document = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: example)) as? [String: Any])
        document["x-future"] = true
        let response = try JSONSerialization.data(withJSONObject: ["id": "onboarding", "version": 3, "document": document])
        let flow = try JSONDecoder().decode(MonaryoFlow.self, from: response)
        let json = try MonaryoKMPJSON.flowDocumentString(flow)
        let decoded = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(decoded["id"] as? String, "onboarding")
        XCTAssertEqual(decoded["version"] as? Int, 3)
        XCTAssertEqual(decoded["document"] as? NSDictionary, document as NSDictionary)
    }

    func testStoreMessageCallsResolveWithoutConfiguration() {
        // Erteleme ve gösterme yapılandırma beklemez ve hata vermez (macOS'ta ve iOS 16 öncesinde bir şey yapmaz).
        let defer_ = RecordingPromise()
        MonaryoKMPCore().deferStoreMessages(promise: defer_)
        let show = RecordingPromise()
        MonaryoKMPCore().showStoreMessages(promise: show)
        let deadline = Date().addingTimeInterval(2)
        while (defer_.value == nil || show.value == nil) && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertNil(defer_.failure)
        XCTAssertEqual(defer_.value, MonaryoKMPValue.none)
        XCTAssertNil(show.failure)
        XCTAssertEqual(show.value, MonaryoKMPValue.none)
    }

    func testFlowNotFoundKeepsCodeAndStatus() {
        let server = MonaryoError.ServerError(status: 404, code: "flow_not_found", detail: "Akış yayında değil.", fields: [:], traceId: "t1")
        let failure = MonaryoKMPCore.failure(from: MonaryoError.server(server))
        XCTAssertEqual(failure.code, "flow_not_found")
        XCTAssertEqual(failure.status, 404)
        XCTAssertEqual(failure.traceId, "t1")
    }

    func testCInterfaceValidatesFlowArguments() {
        monaryo_kmp_set_callbacks({ requestId, success, json in
            CallbackRecorder.shared.record(requestId, success != 0, json.map { String(cString: $0) } ?? "")
        }, nil)
        "presentFlow".withCString { method in
            "{}".withCString { args in monaryo_kmp_invoke(7101, method, args) }
            #"{"flowId":"onboarding","handlesNotifications":true}"#.withCString { args in monaryo_kmp_invoke(7102, method, args) }
        }
        "resolveFlowNotifications".withCString { method in
            #"{"granted":true}"#.withCString { args in monaryo_kmp_invoke(7103, method, args) }
            // Bilinmeyen istek kimliği yok sayılır; çağrı yine başarıyla sonuçlanır.
            #"{"requestId":"bilinmeyen","granted":true}"#.withCString { args in monaryo_kmp_invoke(7104, method, args) }
        }
        XCTAssertTrue(CallbackRecorder.shared.result(7101)?.json.contains("validation_failed") == true)
        XCTAssertTrue(CallbackRecorder.shared.result(7102)?.json.contains("not_configured") == true)
        XCTAssertTrue(CallbackRecorder.shared.result(7103)?.json.contains("validation_failed") == true)
        XCTAssertEqual(CallbackRecorder.shared.result(7104)?.success, true)
        monaryo_kmp_set_callbacks(nil, nil)
    }

    func testNotificationRequestIsAnsweredThroughCInterface() async throws {
        let requests = MonaryoKMPChannel.shared.core.flowNotifications
        // Geri çağrı kayıtlı değilken izin verilmemiş sayılır ve akış beklemez.
        monaryo_kmp_set_flow_notifications_callback(nil)
        let unanswered = await requests.request()
        XCTAssertFalse(unanswered)

        FlowRequestRecorder.shared.reset()
        monaryo_kmp_set_callbacks({ requestId, success, json in
            CallbackRecorder.shared.record(requestId, success != 0, json.map { String(cString: $0) } ?? "")
        }, nil)
        monaryo_kmp_set_flow_notifications_callback { requestId in
            FlowRequestRecorder.shared.record(requestId.map { String(cString: $0) } ?? "")
        }
        async let pending = requests.request()
        var requestId: String?
        for _ in 0..<200 where requestId == nil {
            try await Task.sleep(nanoseconds: 5_000_000)
            requestId = FlowRequestRecorder.shared.all.first
        }
        let id = try XCTUnwrap(requestId)
        let args = try XCTUnwrap(String(data: try JSONSerialization.data(withJSONObject: ["requestId": id, "granted": true]), encoding: .utf8))
        "resolveFlowNotifications".withCString { method in
            args.withCString { pointer in monaryo_kmp_invoke(7105, method, pointer) }
        }
        let granted = await pending
        XCTAssertTrue(granted)
        XCTAssertEqual(CallbackRecorder.shared.result(7105)?.success, true)
        XCTAssertEqual(FlowRequestRecorder.shared.all.count, 1)

        monaryo_kmp_set_flow_notifications_callback(nil)
        monaryo_kmp_set_callbacks(nil, nil)
    }

    func testUnansweredNotificationRequestsAreReleased() async throws {
        let requests = MonaryoKMPFlowNotificationRequests()
        requests.handler = { _ in }
        async let pending = requests.request()
        // İstek kaydedilene kadar bekle, ardından akış kapanmış gibi bırak.
        try await Task.sleep(nanoseconds: 50_000_000)
        requests.cancelAll()
        let granted = await pending
        XCTAssertFalse(granted)
    }

    // MARK: - 1.4.0 (hata nedenleri, günlük düzeyi, geri yükleme seçeneği, App Store niyeti)

    func testStoreFailureCarriesReasonAndStoreCode() {
        let store = MonaryoKMPCore.failure(from: MonaryoError.store(description: "[StoreKitError.networkError] Mağazaya ulaşılamadı."))
        // `code` değişmez; ayrım ek alanlardadır.
        XCTAssertEqual(store.code, "store_error")
        XCTAssertEqual(store.failureReason, MonaryoError.FailureReason.networkError)
        XCTAssertEqual(store.storeCode, "StoreKitError.networkError")
        let payload = MonaryoKMPCallbackPromise.payload(for: store)
        XCTAssertEqual(payload["failureReason"] as? String, "network_error")
        XCTAssertEqual(payload["storeCode"] as? String, "StoreKitError.networkError")

        let cancelled = MonaryoKMPCore.failure(from: MonaryoError.purchaseCancelled)
        XCTAssertEqual(cancelled.code, "purchase_cancelled")
        XCTAssertEqual(cancelled.failureReason, "cancelled")
        XCTAssertNil(cancelled.storeCode)
        XCTAssertEqual(MonaryoKMPCore.failure(from: MonaryoError.paymentPending).failureReason, "pending")

        // Mağaza dışı hatada alanlar yüke hiç yazılmaz.
        let configuration = MonaryoKMPCore.failure(from: MonaryoError.invalidConfiguration(reason: "x"))
        XCTAssertNil(configuration.failureReason)
        let plain = MonaryoKMPCallbackPromise.payload(for: configuration)
        XCTAssertNil(plain["failureReason"])
        XCTAssertNil(plain["storeCode"])
    }

    func testLogLevelNamesMapToNativeLevels() {
        XCTAssertEqual(MonaryoKMPCore.logLevel(named: "none"), Monaryo.LogLevel.none)
        XCTAssertEqual(MonaryoKMPCore.logLevel(named: "error"), .error)
        XCTAssertEqual(MonaryoKMPCore.logLevel(named: "warn"), .warn)
        XCTAssertEqual(MonaryoKMPCore.logLevel(named: "info"), .info)
        XCTAssertEqual(MonaryoKMPCore.logLevel(named: " Debug "), .debug)
        XCTAssertTrue(MonaryoKMPCore.logLevel(named: "verbose") == nil)
    }

    func testCInterfaceSetsLogLevelWithoutConfigure() {
        let previous = Monaryo.logLevel
        defer { Monaryo.logLevel = previous }
        monaryo_kmp_set_callbacks({ requestId, success, json in
            CallbackRecorder.shared.record(requestId, success != 0, json.map { String(cString: $0) } ?? "")
        }, nil)
        "setLogLevel".withCString { method in
            #"{"level":"debug"}"#.withCString { args in monaryo_kmp_invoke(7201, method, args) }
        }
        XCTAssertEqual(CallbackRecorder.shared.result(7201)?.success, true)
        XCTAssertEqual(Monaryo.logLevel, .debug)
        "setLogLevel".withCString { method in
            #"{"level":"verbose"}"#.withCString { args in monaryo_kmp_invoke(7202, method, args) }
            "{}".withCString { args in monaryo_kmp_invoke(7203, method, args) }
        }
        XCTAssertTrue(CallbackRecorder.shared.result(7202)?.json.contains("validation_failed") == true)
        XCTAssertTrue(CallbackRecorder.shared.result(7203)?.json.contains("validation_failed") == true)
        // Geçersiz düzey var olan ayarı değiştirmez.
        XCTAssertEqual(Monaryo.logLevel, .debug)
        // Play'e özgü çağrı iOS'ta sessizce başarıyla döner.
        "showInAppMessages".withCString { method in
            "{}".withCString { args in monaryo_kmp_invoke(7204, method, args) }
        }
        XCTAssertEqual(CallbackRecorder.shared.result(7204)?.success, true)
        monaryo_kmp_set_callbacks(nil, nil)
    }

    func testConfigureRejectsUnknownLogLevel() {
        let previous = Monaryo.logLevel
        defer { Monaryo.logLevel = previous }
        let promise = RecordingPromise()
        // ÖRNEK anahtar: gerçek değildir. Düzey doğrulaması yerel SDK başlatılmadan önce yapılır.
        MonaryoKMPCore().configure(apiKey: "mpk_ornek_anahtar", appUserId: nil, baseUrl: nil, logLevel: "verbose", promise: promise)
        XCTAssertEqual(promise.failure?.code, "invalid_configuration")
        XCTAssertEqual(Monaryo.logLevel, previous)
    }

    func testCInterfaceValidatesRestoreAndPurchaseIntentArguments() {
        monaryo_kmp_set_callbacks({ requestId, success, json in
            CallbackRecorder.shared.record(requestId, success != 0, json.map { String(cString: $0) } ?? "")
        }, nil)
        "restorePurchases".withCString { method in
            #"{"syncWithAppStore":true}"#.withCString { args in monaryo_kmp_invoke(7211, method, args) }
        }
        "purchaseIntent".withCString { method in
            "{}".withCString { args in monaryo_kmp_invoke(7212, method, args) }
            #"{"productIdentifier":"com.example.premium.annual"}"#.withCString { args in monaryo_kmp_invoke(7213, method, args) }
        }
        XCTAssertTrue(CallbackRecorder.shared.result(7211)?.json.contains("not_configured") == true)
        XCTAssertTrue(CallbackRecorder.shared.result(7212)?.json.contains("validation_failed") == true)
        XCTAssertTrue(CallbackRecorder.shared.result(7213)?.json.contains("not_configured") == true)
        monaryo_kmp_set_callbacks(nil, nil)
    }

    private func sampleIntent(winBack: String? = nil) -> StorePurchaseIntent {
        let product = StoreProduct(
            productIdentifier: "com.example.premium.annual", localizedTitle: "Yıllık", localizedDescription: "",
            price: 599.99, localizedPriceString: "₺599,99", currencyCode: "TRY")
        return StorePurchaseIntent(storeProduct: product, winBackOfferIdentifier: winBack)
    }

    func testPurchaseIntentIsDeferredOnlyWhenSomeoneListens() throws {
        let core = MonaryoKMPChannel.shared.core
        // Dinleyen yokken niyet ertelenmez: yerel SDK varsayılan olarak satın almayı hemen tamamlar.
        monaryo_kmp_set_purchase_intent_callback(nil)
        XCTAssertEqual(core.hold(sampleIntent()), .purchaseNow)

        PurchaseIntentRecorder.shared.reset()
        monaryo_kmp_set_purchase_intent_callback { json in
            PurchaseIntentRecorder.shared.record(json.map { String(cString: $0) } ?? "")
        }
        XCTAssertEqual(core.hold(sampleIntent(winBack: "winback50")), .deferPurchase)
        let payload = try XCTUnwrap(PurchaseIntentRecorder.shared.all.first)
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any])
        XCTAssertEqual(object["productIdentifier"] as? String, "com.example.premium.annual")
        XCTAssertEqual(object["winBackOfferIdentifier"] as? String, "winback50")
        XCTAssertEqual(PurchaseIntentRecorder.shared.all.count, 1)

        // Win-back teklifi yoksa alan hiç gönderilmez.
        let plain = try MonaryoKMPJSON.purchaseIntentString(sampleIntent())
        XCTAssertFalse(plain.contains("winBackOfferIdentifier"), plain)

        // Geri çağrı kaldırılınca yeniden varsayılan davranışa dönülür.
        monaryo_kmp_set_purchase_intent_callback(nil)
        XCTAssertEqual(core.hold(sampleIntent()), .purchaseNow)
        XCTAssertEqual(PurchaseIntentRecorder.shared.all.count, 1)
    }
}
