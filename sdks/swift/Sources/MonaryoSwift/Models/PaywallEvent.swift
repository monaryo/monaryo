import Foundation

/// Paywall olay türleri (sözleşme 3.6).
public enum PaywallEventType: String, Sendable, Codable {
    /// Paywall ekranda göründü.
    case impression = "paywall_impression"
    /// Kullanıcı satın almadan kapattı.
    case close = "paywall_close"
    /// CTA ile mağaza satın alma akışı başladı; `packageId` zorunlu.
    case purchaseStarted = "purchase_started"
    /// Çıkış anketinde bir seçenek seçildi (SDK 1.5.0); `surveyOption` zorunlu.
    case surveyResponse = "paywall_survey_response"
}

/// Paywall katmanının ürettiği, henüz kimlik/zaman/kullanıcı eklenmemiş olay.
struct PaywallEventDraft: Sendable, Equatable {
    let type: PaywallEventType
    let offeringId: String
    let paywallId: String
    let paywallVersion: Int?
    let experimentId: String?
    let variant: String?
    let packageId: String?
    let placement: String?
    /// Olay çıkış teklifi ekranından geliyorsa `true`.
    let exitOffer: Bool
    /// Yalnız `paywall_survey_response` olayında: seçilen anket seçeneğinin kimliği.
    let surveyOption: String?

    init(
        type: PaywallEventType,
        offering: Offering,
        paywall: PaywallInfo,
        packageId: String? = nil,
        exitOffer: Bool = false,
        surveyOption: String? = nil
    ) {
        self.type = type
        self.offeringId = offering.identifier
        self.paywallId = paywall.id
        self.paywallVersion = paywall.version
        self.experimentId = paywall.experimentId
        self.variant = paywall.variant
        self.packageId = packageId
        self.placement = paywall.placement
        self.exitOffer = exitOffer
        self.surveyOption = surveyOption
    }
}
