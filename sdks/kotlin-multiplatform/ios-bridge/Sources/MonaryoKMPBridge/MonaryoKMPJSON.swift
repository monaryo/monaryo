import Foundation
import MonaryoSwift
import StoreKit

/// MonaryoSwift modellerini ortak Kotlin kodunun (`ModelParser.kt`) beklediği JSON biçimine çevirir.
/// Biçim Unity, React Native ve Capacitor köprüleriyle aynıdır.
enum MonaryoKMPJSON {
    /// Her çağrıda yeni kodlayıcı: paylaşılan değişken durum tutulmaz (Swift 6 eşzamanlılık güvenliği).
    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    static func string(from object: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object, options: [])
        guard let text = String(data: data, encoding: .utf8) else {
            throw MonaryoKMPFailure(code: "unexpected_response", message: "JSON metne çevrilemedi.")
        }
        return text
    }

    /// Sözleşme alan adlarıyla kodlanan modeli (cüzdan yanıtları) metne çevirir.
    static func contractString<T: Encodable>(_ value: T) throws -> String {
        String(decoding: try encoder.encode(value), as: UTF8.self)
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
        if product.isTestStoreProduct { productObject["isTestStoreProduct"] = true }
        if let period = product.product?.subscription?.subscriptionPeriod {
            productObject["subscriptionPeriod"] = isoDuration(period)
        }
        return ["identifier": package.identifier, "product": productObject]
    }

    static func purchaseResultString(_ result: PurchaseResult) throws -> String {
        try string(from: [
            "customerInfo": try customerInfoObject(result.customerInfo),
            "productIdentifier": result.productIdentifier,
            "transactionIdentifier": result.transactionIdentifier,
        ])
    }

    /// Ertelenen App Store satın alması: `{productIdentifier, winBackOfferIdentifier?}`.
    static func purchaseIntentString(_ intent: StorePurchaseIntent) throws -> String {
        var object: [String: Any] = ["productIdentifier": intent.productIdentifier]
        if let offer = intent.winBackOfferIdentifier { object["winBackOfferIdentifier"] = offer }
        return try string(from: object)
    }

    /// Teklifler sözleşme 3.8.1 biçiminde (`StoreOffer` Codable anahtarları) `{"offers": [...]}` olarak döner.
    static func offersString(_ offers: [StoreOffer]) throws -> String {
        try string(from: ["offers": try JSONSerialization.jsonObject(with: encoder.encode(offers))])
    }

    static func offer(from data: Data) throws -> StoreOffer {
        do {
            return try JSONDecoder().decode(StoreOffer.self, from: data)
        } catch {
            throw MonaryoKMPFailure(code: "validation_failed", message: "Teklif nesnesi çözülemedi: \(error.localizedDescription)")
        }
    }

    /// Kotlin'deki `CustomerCenterOptions` köprü nesnesini çözer; boş değerler yok sayılır.
    static func customerCenterOptions(from object: [String: Any]) -> CustomerCenterOptions {
        func text(_ key: String) -> String? {
            guard let value = object[key] as? String, !value.isEmpty else { return nil }
            return value
        }
        var strings: [String: String] = [:]
        for (key, value) in object["strings"] as? [String: Any] ?? [:] {
            if let value = value as? String { strings[key] = value }
        }
        return CustomerCenterOptions(
            supportEmail: text("supportEmail"),
            supportURL: text("supportUrl").flatMap(URL.init(string:)),
            localeOverride: text("localeOverride"),
            strings: strings
        )
    }

    static func presentationString(_ outcome: MonaryoKMPPresentationOutcome) throws -> String {
        switch outcome {
        case .purchased(let info):
            return try string(from: ["type": "purchased", "customerInfo": try customerInfoObject(info)])
        case .restored(let info):
            return try string(from: ["type": "restored", "customerInfo": try customerInfoObject(info)])
        case .cancelled:
            return try string(from: ["type": "cancelled"])
        case .dismissed:
            return try string(from: ["type": "dismissed"])
        }
    }

    /// Kapanan akışın sonucu: `{type: completed|dismissed, answers, lastScreenId}`.
    /// İndirilen akış: `{id, version, document}`.
    static func flowDocumentString(_ flow: MonaryoFlow) throws -> String {
        struct Payload: Encodable {
            let id: String
            let version: Int
            let document: JSONValue
        }
        let data = try JSONEncoder().encode(Payload(id: flow.id, version: flow.version, document: flow.rawDocument))
        return String(decoding: data, as: UTF8.self)
    }

    static func flowString(_ result: FlowResult) throws -> String {
        try string(from: ["type": result.status.rawValue, "answers": result.answers, "lastScreenId": result.lastScreenID])
    }

    /// StoreKit dönemini ISO 8601 süresine çevirir (ör. 1 yıl → `P1Y`).
    private static func isoDuration(_ period: Product.SubscriptionPeriod) -> String {
        switch period.unit {
        case .day: return "P\(period.value)D"
        case .week: return "P\(period.value)W"
        case .month: return "P\(period.value)M"
        case .year: return "P\(period.value)Y"
        @unknown default: return "P\(period.value)D"
        }
    }

    /// Kotlin'den gelen `{ anahtar: metin | null }` JSON'unu çözer.
    static func attributes(from json: String) throws -> [String: String?] {
        guard
            let data = json.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            throw MonaryoKMPFailure(code: "validation_failed", message: "Öznitelikler JSON nesnesi olmalıdır.")
        }
        var result: [String: String?] = [:]
        for (key, value) in object {
            switch value {
            case let text as String: result[key] = .some(text)
            case is NSNull: result[key] = .some(nil)
            default:
                throw MonaryoKMPFailure(
                    code: "validation_failed",
                    message: "Öznitelik değeri metin ya da null olmalıdır: \(key)",
                    fields: [key: "invalid_value"]
                )
            }
        }
        return result
    }
}
