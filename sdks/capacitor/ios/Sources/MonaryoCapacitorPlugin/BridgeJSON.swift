import Foundation
// SPM'de MonaryoSwift ayrı hedeftir; CocoaPods'ta aynı modülde derlenir.
#if canImport(MonaryoSwift)
import MonaryoSwift
#endif
import StoreKit

/// MonaryoSwift modellerini JS katmanının (`src/parse.ts`) beklediği JSON biçimine çevirir.
/// Biçim, React Native ve Unity köprüleriyle aynıdır.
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
            throw BridgeFailure(code: "unexpected_response", message: "JSON metne çevrilemedi.")
        }
        return text
    }

    /// Sözleşme alan adlarıyla kodlanan modeli (cüzdan yanıtları) metne çevirir.
    static func contractString<T: Encodable>(_ value: T) throws -> String {
        String(decoding: try encoder.encode(value), as: UTF8.self)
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

    static func request<T: Decodable>(_ type: T.Type, from json: String) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: Data(json.utf8))
        } catch {
            throw BridgeFailure(code: "validation_failed", message: "Cüzdan isteği çözülemedi.")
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

    /// Test Store ürününde (sözleşme 3.9) fiyat yoktur: fiyat alanları `0`/boş, `isTestStoreProduct` `true` yazılır.
    static func packageObject(_ package: Package) -> [String: Any] {
        let product = package.storeProduct
        let price: Double = product.hasPrice ? NSDecimalNumber(decimal: product.price).doubleValue : 0
        let priceMicros: Int64 = product.hasPrice ? product.priceMicros : 0
        var productObject: [String: Any] = [
            "identifier": product.productIdentifier,
            "title": product.localizedTitle,
            "description": product.localizedDescription,
            "price": price,
            "priceString": product.hasPrice ? product.localizedPriceString : "",
            "priceMicros": priceMicros,
            "isTestStoreProduct": product.isTestStoreProduct,
        ]
        if product.hasPrice, let currency = product.currencyCode { productObject["currencyCode"] = currency }
        // Dönem StoreKit ürününden ya da (Test Store'da) paket kimliğinden türetilmiş bilgiden gelir.
        if let period = product.subscriptionPeriod {
            productObject["subscriptionPeriod"] = isoDuration(period)
        }
        return ["identifier": package.identifier, "product": productObject]
    }

    /// Abonelik dönemini ISO 8601 süresine çevirir (ör. 1 yıl → `P1Y`).
    static func isoDuration(_ period: SubscriptionPeriodInfo) -> String {
        switch period.unit {
        case .day: return "P\(period.value)D"
        case .week: return "P\(period.value)W"
        case .month: return "P\(period.value)M"
        case .year: return "P\(period.value)Y"
        }
    }

    /// Teklifler sözleşme 3.8.1 biçiminde (`eligible`, `productId`, `redemptionUrl`) kodlanır.
    static func offersJSON(_ offers: [StoreOffer]) throws -> String {
        let data = try encoder.encode(offers)
        guard let text = String(data: data, encoding: .utf8) else {
            throw BridgeFailure(code: "unexpected_response", message: "Teklifler metne çevrilemedi.")
        }
        return text
    }

    /// Modal sunum sonucu: `{ result, customerInfo?, error? }`.
    static func presentationJSON(_ outcome: PresentationOutcome) throws -> String {
        var object: [String: Any] = ["result": outcome.result]
        switch outcome {
        case .purchased(let info), .restored(let info):
            object["customerInfo"] = try customerInfoObject(info)
        case .cancelled:
            break
        case .error(let failure):
            var error: [String: Any] = ["code": failure.code, "message": failure.message]
            if let status = failure.status { error["status"] = status }
            if let traceId = failure.traceId { error["traceId"] = traceId }
            if let detail = failure.detail { error["detail"] = detail }
            if !failure.fields.isEmpty { error["fields"] = failure.fields }
            object["error"] = error
        }
        return try string(from: object)
    }

    /// Kapanan akışın sonucu: `{ status, answers, lastScreenId }`.
    /// İndirilen akış: `{ id, version, document }`.
    static func flowDocumentString(_ flow: MonaryoFlow) throws -> String {
        struct Payload: Encodable {
            let id: String
            let version: Int
            let document: JSONValue
        }
        return try contractString(Payload(id: flow.id, version: flow.version, document: flow.rawDocument))
    }

    static func flowJSON(_ result: FlowResult) throws -> String {
        try string(from: ["status": result.status.rawValue, "answers": result.answers, "lastScreenId": result.lastScreenID])
    }

    /// Akış indirilemediğinde ya da açılamadığında dönen `{ status: "error", answers: {}, error }`.
    static func flowErrorJSON(_ failure: BridgeFailure) throws -> String {
        var error: [String: Any] = ["code": failure.code, "message": failure.message]
        if let status = failure.status { error["status"] = status }
        if let traceId = failure.traceId { error["traceId"] = traceId }
        if let detail = failure.detail { error["detail"] = detail }
        if !failure.fields.isEmpty { error["fields"] = failure.fields }
        return try string(from: ["status": "error", "answers": [String: [String]](), "error": error])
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

    /// JS'e giden `purchaseIntentRequested` olayı.
    static func purchaseIntentObject(_ intent: StorePurchaseIntent, requestId: String) -> [String: Any] {
        [
            "requestId": requestId,
            "productIdentifier": intent.productIdentifier,
            "winBackOfferIdentifier": intent.winBackOfferIdentifier ?? NSNull(),
        ]
    }

    /// JS'ten gelen `{ anahtar: metin | null }` JSON'unu çözer.
    static func attributes(from json: String) throws -> [String: String?] {
        guard
            let data = json.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            throw BridgeFailure(code: "validation_failed", message: "Öznitelikler JSON nesnesi olmalıdır.")
        }
        var result: [String: String?] = [:]
        for (key, value) in object {
            switch value {
            case let text as String: result[key] = .some(text)
            case is NSNull: result[key] = .some(nil)
            default:
                throw BridgeFailure(
                    code: "validation_failed",
                    message: "Öznitelik değeri metin ya da null olmalıdır: \(key)",
                    fields: [key: "invalid_value"]
                )
            }
        }
        return result
    }
}
