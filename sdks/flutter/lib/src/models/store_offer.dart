import 'customer_info.dart';
import 'json.dart';

/// Teklif türü (sözleşme 3.8).
enum StoreOfferKind {
  /// Apple promosyon teklifi; sunucu imzası gerekir.
  promotional,

  /// Apple StoreKit 2 win-back teklifi (iOS 18+).
  winBack,

  /// Apple teklif kodu ya da Google promosyon kodu; satın alma değil,
  /// kod kullanma akışıdır.
  offerCode,

  /// Google Play temel plan teklifi.
  developerOffer,

  /// SDK'nın bu sürümünün tanımadığı bir tür (ileriye uyum).
  unknown;

  /// Sözleşmedeki değerden çözer.
  static StoreOfferKind parse(String? value) => switch (value) {
    'promotional' => StoreOfferKind.promotional,
    'win_back' => StoreOfferKind.winBack,
    'offer_code' => StoreOfferKind.offerCode,
    'developer_offer' => StoreOfferKind.developerOffer,
    _ => StoreOfferKind.unknown,
  };
}

/// `GET /sdk/v1/offers` yanıtındaki tek teklif.
class StoreOffer {
  /// Yeni bir [StoreOffer] oluşturur.
  const StoreOffer({
    required this.store,
    required this.kind,
    required this.rawKind,
    required this.productId,
    required this.offerIdentifier,
    required this.displayName,
    required this.isEligible,
    required this.requiresSignature,
    this.code,
    this.redemptionUrl,
  });

  /// JSON'dan çözer.
  factory StoreOffer.fromJson(Map<String, dynamic> json) {
    final String rawKind = Json.stringOrNull(json, 'kind') ?? '';
    return StoreOffer(
      store: Store.parse(Json.stringOrNull(json, 'store')),
      kind: StoreOfferKind.parse(rawKind),
      rawKind: rawKind,
      productId: Json.string(json, 'productId'),
      offerIdentifier: Json.string(json, 'offerIdentifier'),
      displayName: Json.stringOrNull(json, 'displayName') ?? '',
      isEligible: Json.boolean(json, 'eligible'),
      requiresSignature: Json.boolean(json, 'requiresSignature'),
      code: Json.stringOrNull(json, 'code'),
      redemptionUrl: Json.stringOrNull(json, 'redemptionUrl'),
    );
  }

  /// Teklifin mağazası (`apple`, `google`).
  final Store store;

  /// Teklif türü.
  final StoreOfferKind kind;

  /// Sunucudan gelen ham tür değeri (tanınmayan türler için).
  final String rawKind;

  /// Mağaza ürün kimliği (Google'da temel plan eki olmadan).
  final String productId;

  /// Mağazadaki teklif kimliği (Apple offer id, Google offerId).
  final String offerIdentifier;

  /// Konsolda tanımlanan görünen ad.
  final String displayName;

  /// Abone teklif için uygunsa `true` (JSON `eligible`). Win-back için
  /// nihai kararı StoreKit verir; bu alan bilgilendiricidir.
  final bool isEligible;

  /// Satın almadan önce sunucu imzası gerekiyorsa `true`.
  final bool requiresSignature;

  /// Teklif kodu; yalnız uygun aboneye ve `offerCode` türünde gelir.
  final String? code;

  /// Kod kullanma adresi; yalnız uygun aboneye ve `offerCode` türünde gelir.
  final String? redemptionUrl;
}

/// `POST /sdk/v1/offers/sign` yanıtı: Apple promosyon teklifi imzası.
class PromotionalOfferSignature {
  /// Yeni bir [PromotionalOfferSignature] oluşturur.
  const PromotionalOfferSignature({
    required this.keyIdentifier,
    required this.productId,
    required this.offerIdentifier,
    required this.nonce,
    required this.timestamp,
    required this.signature,
    this.jws,
    this.expiresAt,
  });

  /// JSON'dan çözer.
  factory PromotionalOfferSignature.fromJson(Map<String, dynamic> json) =>
      PromotionalOfferSignature(
        keyIdentifier: Json.string(json, 'keyIdentifier'),
        productId: Json.string(json, 'productId'),
        offerIdentifier: Json.string(json, 'offerIdentifier'),
        nonce: Json.string(json, 'nonce'),
        timestamp: Json.intOrNull(json, 'timestamp') ?? 0,
        signature: Json.string(json, 'signature'),
        jws: Json.stringOrNull(json, 'jws'),
        expiresAt: Json.dateOrNull(json, 'expiresAt'),
      );

  /// App Store Connect In-App Purchase anahtar kimliği.
  final String keyIdentifier;

  /// Ürün kimliği.
  final String productId;

  /// Teklif kimliği.
  final String offerIdentifier;

  /// İmzadaki nonce (UUID).
  final String nonce;

  /// İmza zamanı (Unix ms).
  final int timestamp;

  /// ECDSA P-256 imzası (DER, standart base64).
  final String signature;

  /// ES256 compact JWS (StoreKit 2, iOS 17.4+).
  final String? jws;

  /// İmzanın geçerlilik sonu.
  final DateTime? expiresAt;
}
