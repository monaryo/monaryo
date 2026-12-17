import 'package:in_app_purchase_platform_interface/in_app_purchase_platform_interface.dart';

import '../models/store_offer.dart';
import 'replacement_mode.dart';

/// SDK'nın çalıştığı platform.
enum MonaryoPlatform {
  /// iOS (App Store, StoreKit 2).
  ios,

  /// Android (Google Play Billing).
  android,

  /// Flutter web (web ödemesi, sözleşme 3.11).
  web,

  /// macOS'ta web ödemesi. Mac App Store satın almaları [ios] ile çalışır.
  macos,

  /// Windows (web ödemesi).
  windows,

  /// Linux (web ödemesi).
  linux;

  /// `X-Monaryo-Platform` başlığındaki değer.
  String get headerValue => name;

  /// `POST /sdk/v1/purchases` gövdesindeki `store` değeri; web ödemesi
  /// kullanılan platformlarda `web`.
  String get storeName => switch (this) {
    MonaryoPlatform.ios => 'apple',
    MonaryoPlatform.android => 'google',
    _ => 'web',
  };
}

/// Mağaza işleminin durumu.
enum StoreTransactionStatus {
  /// Ödeme onay bekliyor.
  pending,

  /// Satın alma tamamlandı.
  purchased,

  /// Geri yükleme ile gelen işlem.
  restored,

  /// Kullanıcı iptal etti.
  canceled,

  /// Mağaza hata döndürdü.
  error,
}

/// Mağazadan gelen bir işlemin platformdan bağımsız temsili.
class StoreTransaction {
  /// Yeni bir [StoreTransaction] oluşturur.
  const StoreTransaction({
    required this.productId,
    required this.status,
    this.transactionId,
    this.signedTransaction,
    this.purchaseToken,
    this.receiptId,
    this.amazonUserId,
    this.isSubscription = false,
    this.isFinished = false,
    this.errorCode,
    this.errorMessage,
    this.failureReason,
    this.storeCode,
    this.raw,
    this.isDeviceVerified = false,
    this.purchasedAt,
    this.accountToken,
  });

  /// Mağaza ürün kimliği. Google'da taban plan kimliği içermez.
  /// Android iptal/hata bildirimlerinde boş olabilir.
  final String productId;

  /// İşlem durumu.
  final StoreTransactionStatus status;

  /// Mağaza işlem kimliği (Apple transaction id / Google order id).
  final String? transactionId;

  /// Apple: StoreKit 2 `Transaction.jwsRepresentation`.
  final String? signedTransaction;

  /// Google: `Purchase.purchaseToken`.
  final String? purchaseToken;

  /// Amazon: `Receipt.getReceiptId()`.
  final String? receiptId;

  /// Amazon: makbuzla aynı yanıttaki `UserData.getUserId()`.
  final String? amazonUserId;

  /// Google ve Amazon: ürün abonelik mi.
  final bool isSubscription;

  /// Mağaza işlemi zaten tamamlanmış (Apple: finish edilmiş,
  /// Google: onaylanmış) sayıyor mu.
  final bool isFinished;

  /// Mağaza hata kodu.
  final String? errorCode;

  /// Mağaza hata mesajı.
  final String? errorMessage;

  /// Hatanın ya da iptalin nedeni (`MonaryoFailureReason`, sözleşme 7.5);
  /// mağaza katmanı ayırt edemediyse `null`.
  final String? failureReason;

  /// Mağazanın ham hata kodu (ör. `SERVICE_UNAVAILABLE(2)`); kişisel veri ve
  /// hata iletisi taşımaz.
  final String? storeCode;

  /// Mağaza katmanına ait özgün nesne (ör. `PurchaseDetails`).
  final Object? raw;

  /// Mağaza işlemi cihazda doğruladı mı: Apple'da StoreKit doğrulaması
  /// `verified`, Google'da `PURCHASED` durumu. Yalnız böyle işlemler sunucuya
  /// ulaşılamazken geçici hak açabilir (sözleşme 7.7).
  final bool isDeviceVerified;

  /// Google: Play'in bildirdiği satın alma zamanı.
  final DateTime? purchasedAt;

  /// Google: satın almaya yazılan `obfuscatedAccountId`.
  final String? accountToken;

  /// Aynı işlemi tekilleştirmek için kullanılan anahtar.
  String get dedupeKey =>
      purchaseToken ??
      receiptId ??
      transactionId ??
      signedTransaction ??
      '$productId#${status.name}';
}

/// Mağaza katmanının soyut arayüzü.
///
/// Varsayılan uygulama `InAppPurchaseStore`'dur; testler ve özel
/// entegrasyonlar bu arayüzü uygulayarak `InAppPurchase` olmadan çalışabilir.
abstract interface class MonaryoStore {
  /// Çalışılan platform.
  MonaryoPlatform get platform;

  /// Satın alma, yenileme ve bekleyen işlemlerin akışı.
  Stream<List<StoreTransaction>> get transactions;

  /// Mağaza cihazda kullanılabilir mi.
  Future<bool> isAvailable();

  /// Monaryo platform ürün kimliklerine göre yerel ürünleri sorgular.
  ///
  /// Google abonelik kimlikleri `productId:basePlanId` biçimindedir.
  /// Dönen harita, istenen kimlikle anahtarlanır; bulunamayanlar yer almaz.
  Future<Map<String, ProductDetails>> queryProducts(Set<String> productIds);

  /// Satın alma akışını başlatır. Sonuç [transactions] akışından gelir.
  Future<void> buy(ProductDetails product, {required bool consumable});

  /// Cihazdaki geçerli işlemleri döndürür (geri yükleme).
  Future<List<StoreTransaction>> restore();

  /// Henüz tamamlanmamış (finish/onay/tüketim bekleyen) işlemleri döndürür.
  Future<List<StoreTransaction>> unfinishedTransactions();

  /// İşlemi mağazada tamamlar. [consume] `true` ise Google'da tüketir.
  Future<void> finish(StoreTransaction transaction, {required bool consume});

  /// Kaynakları serbest bırakır.
  Future<void> dispose();
}

/// Teklifli satın alma için mağaza katmanına iletilen bilgiler.
class StoreOfferPurchase {
  /// Yeni bir [StoreOfferPurchase] oluşturur.
  const StoreOfferPurchase({
    required this.kind,
    required this.offerIdentifier,
    required this.platformProductId,
    this.appAccountToken,
    this.signature,
  });

  /// Teklif türü.
  final StoreOfferKind kind;

  /// Mağazadaki teklif kimliği.
  final String offerIdentifier;

  /// Monaryo platform ürün kimliği (Google'da `productId:basePlanId`).
  final String platformProductId;

  /// Apple: satın alma başına üretilen küçük harf UUID; imzaya ve satın
  /// almaya aynı değer girer.
  final String? appAccountToken;

  /// Apple promosyon teklifi imzası.
  final PromotionalOfferSignature? signature;
}

/// Satın almayı abone kimliğine bağlayabilen mağaza katmanlarının ek arayüzü
/// (sözleşme 7.6).
///
/// [MonaryoStore] arayüzünü bozmamak için ayrıdır. SDK her satın almadan önce
/// geçerli kimliği verir; mağaza katmanı kimliğin kendisini değil, özetini
/// (Apple `appAccountToken`, Google `obfuscatedAccountId`) mağazaya iletir.
abstract interface class MonaryoAccountStore {
  /// Sonraki satın almaların bağlanacağı `appUserId`.
  void bindAppUserId(String appUserId);
}

/// Google Play'de plan değişimini (yükseltme/düşürme) destekleyen mağaza
/// katmanlarının ek arayüzü.
abstract interface class MonaryoReplacementStore {
  /// [oldSubscription] aboneliğini [product] planına geçiren akışı başlatır.
  /// Sonuç [MonaryoStore.transactions] akışından gelir.
  Future<void> replaceSubscription(
    ProductDetails product, {
    required StoreTransaction oldSubscription,
    required SubscriptionReplacementMode mode,
  });
}

/// Teklifleri (promosyon, win-back, Google temel plan teklifi, teklif kodu)
/// destekleyen mağaza katmanlarının ek arayüzü.
///
/// [MonaryoStore] arayüzünü bozmamak için ayrıdır; bu arayüzü uygulamayan
/// mağazalarda teklifli satın alma `offer_not_supported` hatası verir.
abstract interface class MonaryoOfferStore {
  /// Teklifle satın alma akışını başlatır. Sonuç
  /// [MonaryoStore.transactions] akışından gelir.
  ///
  /// Teklif bu cihazda kullanılamıyorsa `offer_not_supported`, abone uygun
  /// değilse `offer_not_eligible` hatası fırlatır.
  Future<void> buyWithOffer(
    ProductDetails product, {
    required StoreOfferPurchase offer,
    required bool consumable,
  });

  /// Apple teklif kodu kullanma ekranını gösterir (yalnız iOS).
  Future<void> presentCodeRedemptionSheet();
}
