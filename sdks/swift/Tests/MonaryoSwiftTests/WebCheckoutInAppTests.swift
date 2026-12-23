import Foundation
import Testing
@testable import MonaryoSwift

@Suite("Uygulamadan web ödemesi (sözleşme 3.11.7)")
struct WebCheckoutInAppTests {
    @Test("Ayar kapalıysa, ülke listede değilse ya da mağaza ülkesi bilinmiyorsa sunulmaz")
    func countryRule() {
        let open = WebCheckoutInApp(enabled: true, countries: [])
        let limited = WebCheckoutInApp(enabled: true, countries: ["US", "GB"])
        #expect(StorefrontCountry.allows(nil, country: "USA") == false)
        #expect(StorefrontCountry.allows(.init(enabled: false, countries: []), country: "USA") == false)
        #expect(StorefrontCountry.allows(open, country: nil) == true)
        #expect(StorefrontCountry.allows(limited, country: "USA") == true)
        #expect(StorefrontCountry.allows(limited, country: "gbr") == true)
        #expect(StorefrontCountry.allows(limited, country: "US") == true)
        #expect(StorefrontCountry.allows(limited, country: "TUR") == false)
        #expect(StorefrontCountry.allows(limited, country: nil) == false)
        #expect(StorefrontCountry.alpha3To2["TUR"] == "TR")
    }

    @Test("Teklifler ayarı taşır; eski sunucuda kapalı sayılır")
    func decodesSetting() async throws {
        let ayar = #""webCheckout": { "inApp": { "enabled": true, "countries": ["US"] } }, "currentOfferingId""#
        let json = Fixtures.offeringsJSON.replacingOccurrences(of: #""currentOfferingId""#, with: ayar)
        let env = try makeEnvironment(appUserID: "user_42") { _ in .json(200, json) }
        let offerings = try await env.monaryo.offerings()
        #expect(offerings.webCheckoutInApp == WebCheckoutInApp(enabled: true, countries: ["US"]))

        let eski = try makeEnvironment(appUserID: "user_42") { _ in .json(200, Fixtures.offeringsJSON) }
        #expect(try await eski.monaryo.offerings().webCheckoutInApp == nil)
    }

    @Test("Web ürünü olmayan paket web ödemesiyle satılmaz")
    func requiresWebProduct() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in .json(200, Fixtures.offeringsJSON) }
        let package = try #require(try await env.monaryo.offerings().current?.annual)
        #expect(await env.monaryo.isWebPurchaseAvailable(package: package) == false)
        do {
            try await env.monaryo.purchaseOnWeb(package: package)
            Issue.record("hata bekleniyordu")
        } catch let error as MonaryoError {
            #expect(error.code == "store_not_available")
        }
    }

    /// Web ürünlü teklif ve hemen tamamlanan ödeme oturumu: sayfa açılmadan sonuç döner.
    private func couponEnvironment(checkout: @escaping @Sendable () -> HTTPResponse) throws -> TestEnvironment {
        let web = #""products": { "web": { "productId": "premium", "provider": "stripe", "priceMicros": 49990000, "currency": "USD", "period": "P1Y" } }, "#
        let offerings = Fixtures.offeringsJSON.replacingOccurrences(of: #""platformProductIds""#, with: web + #""platformProductIds""#)
        return try makeEnvironment(appUserID: "user_42") { request in
            if request.url.path.hasSuffix("/offerings") { return .json(200, offerings) }
            if request.url.path.hasSuffix("/checkouts") { return checkout() }
            return .json(200, Fixtures.subscriber(appUserID: "user_42"))
        }
    }

    private static let completedCheckout: HTTPResponse = {
        let subscriber = Fixtures.subscriber(appUserID: "user_42", premiumActive: true)
        let body = #"{ "checkout": { "id": "chk_1", "status": "completed", "url": null }, "# + subscriber.drop(while: { $0 != "{" }).dropFirst()
        return .json(201, String(body))
    }()

    private func checkoutBodies(_ env: TestEnvironment) -> [[String: Any]] {
        env.transport.requests.filter { $0.method == "POST" && $0.url.path.hasSuffix("/checkouts") }.map { jsonObject($0.body) }
    }

    @Test("Kupon kodu kırpılarak checkout gövdesine eklenir; boşsa ve verilmezse gönderilmez")
    func couponCodeInBody() async throws {
        let env = try couponEnvironment { Self.completedCheckout }
        let package = try #require(try await env.monaryo.offerings().current?.annual)
        let info = try await env.monaryo.purchaseOnWeb(package: package, couponCode: "  Yaz25 \n")
        #expect(info.isEntitlementActive("premium"))
        try await env.monaryo.purchaseOnWeb(package: package, couponCode: "   ")
        try await env.monaryo.purchaseOnWeb(package: package)
        let bodies = checkoutBodies(env)
        #expect(bodies.count == 3)
        #expect(bodies.first?["couponCode"] as? String == "Yaz25")
        #expect(bodies.first?["productId"] as? String == "premium")
        #expect(bodies.dropFirst().allSatisfy { $0.keys.contains("couponCode") == false })
    }

    @Test("Uygulanamayan kupon sunucunun coupon_ koduyla MonaryoError olarak döner")
    func couponError() async throws {
        let problem = #"{ "status": 422, "code": "coupon_expired", "title": "Unprocessable Entity", "detail": "Kuponun süresi doldu.", "trace_id": "t1" }"#
        let env = try couponEnvironment { .json(422, problem) }
        let package = try #require(try await env.monaryo.offerings().current?.annual)
        do {
            try await env.monaryo.purchaseOnWeb(package: package, couponCode: "ESKI")
            Issue.record("hata bekleniyordu")
        } catch let error as MonaryoError {
            #expect(error.code == "coupon_expired")
            #expect(error.status == 422)
        }
        #expect(checkoutBodies(env).count == 1)
    }
}
