import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:in_app_purchase_storekit/in_app_purchase_storekit.dart';
import 'package:in_app_purchase_storekit/store_kit_2_wrappers.dart';
import 'package:in_app_purchase_storekit/store_kit_wrappers.dart' show SKError;

import '../errors.dart';
import '../logging.dart';
import '../models/store_offer.dart';
import 'account_token.dart';
import 'monaryo_store.dart';
import 'os_version.dart';
import 'replacement_mode.dart';
import 'store_failure.dart';

/// Resmi `in_app_purchase` eklentisini kullanan varsayılan mağaza katmanı.
///
/// iOS'ta StoreKit 2 kullanılır: `in_app_purchase_storekit` 0.4.13 ve
/// sonrasında StoreKit 2 varsayılandır ve
/// `PurchaseDetails.verificationData.serverVerificationData`, yerel tarafta
/// `VerificationResult.jwsRepresentation` ile doldurulur. Android'de
/// `serverVerificationData` Play `purchaseToken` değeridir.
///
/// Teklifler ([MonaryoOfferStore]):
/// * Apple promosyon teklifi `Sk2PurchaseParam.promotionalOffer` ile imza
///   parametreleri (keyID, nonce, timestamp, signature) kullanılarak satın
///   alınır. Eklenti bu seçeneği yalnız iOS 17.4+ / macOS 14.4+ üzerinde
///   StoreKit'e iletir; daha eski sürümlerde teklif sessizce atlanacağı için
///   SDK `offer_not_supported` hatası verir. Eklenti compact JWS biçimini
///   desteklemez.
/// * Win-back (iOS 18+) `Sk2PurchaseParam.winBackOfferId` ile; uygunluk
///   önce `SK2Product.isWinBackOfferEligible` ile denetlenir.
/// * Google temel plan teklifi `GooglePlayPurchaseParam.offerToken` ile.
/// * Apple teklif kodu `presentCodeRedemptionSheet` ile.
///
/// Plan değişimi ([MonaryoReplacementStore]) `ChangeSubscriptionParam` ile
/// yalnız Google Play'de yapılır.
///
/// Hesap bağlama ([MonaryoAccountStore], sözleşme 7.6): satın almalar
/// `applicationUserName` ile iOS'ta `appAccountToken`, Android'de
/// `obfuscatedAccountId` olarak işaretlenir. Apple promosyon teklifinde imzaya
/// giren satın alma başına belirteç korunur.
class InAppPurchaseStore
    implements
        MonaryoStore,
        MonaryoOfferStore,
        MonaryoReplacementStore,
        MonaryoAccountStore {
  /// Yeni bir [InAppPurchaseStore] oluşturur.
  ///
  /// [platform] verilmezse `defaultTargetPlatform` kullanılır.
  InAppPurchaseStore({InAppPurchase? inAppPurchase, MonaryoPlatform? platform})
    : _iap = inAppPurchase ?? InAppPurchase.instance,
      platform = platform ?? detectPlatform();

  /// Çalışılan platformu belirler; desteklenmeyen platformda hata fırlatır.
  static MonaryoPlatform detectPlatform() {
    if (kIsWeb) {
      throw const MonaryoException(
        code: MonaryoErrorCode.unsupportedPlatform,
        message: 'Monaryo Flutter SDK yalnız iOS ve Android destekler.',
      );
    }
    return switch (defaultTargetPlatform) {
      TargetPlatform.iOS || TargetPlatform.macOS => MonaryoPlatform.ios,
      TargetPlatform.android => MonaryoPlatform.android,
      _ => throw const MonaryoException(
        code: MonaryoErrorCode.unsupportedPlatform,
        message: 'Monaryo Flutter SDK yalnız iOS ve Android destekler.',
      ),
    };
  }

  /// Geri yükleme sonrası StoreKit bildirimlerinin gelmesi için beklenen
  /// sessizlik süresi. StoreKit 2 eklentisi geri yüklenen işlemleri ayrı bir
  /// `MainActor` görevinde gönderdiği için tamamlanma yanıtından sonra
  /// gelebilirler.
  static const Duration _restoreQuietPeriod = Duration(milliseconds: 500);

  /// Geri yükleme bildirimleri için en uzun bekleme.
  static const Duration _restoreMaxWait = Duration(seconds: 3);

  final InAppPurchase _iap;

  @override
  final MonaryoPlatform platform;

  /// Google ürün kimliği → abonelik mi bilgisinin önbelleği.
  final Map<String, bool> _googleSubscriptionTypes = <String, bool>{};

  String? _appUserId;

  @override
  void bindAppUserId(String appUserId) => _appUserId = appUserId;

  /// Mağazaya verilen hesap belirteci; kimlik bağlanmadıysa `null`.
  String? get _accountToken {
    final String? id = _appUserId;
    if (id == null) return null;
    return platform == MonaryoPlatform.ios
        ? monaryoAppAccountToken(id)
        : monaryoObfuscatedAccountId(id);
  }

  /// Play akışı başlamadığında eklenti yalnız `false` döndürür; Play'in yanıt
  /// kodu bu katmana ulaşmadığı için neden ayırt edilemez.
  MonaryoException _notStarted(String message) => MonaryoException(
    code: MonaryoErrorCode.storeError,
    message: message,
    failureReason: MonaryoFailureReason.storeProblem,
  );

  @override
  late final Stream<List<StoreTransaction>> transactions = _iap.purchaseStream
      .asyncMap(_convertAll)
      .asBroadcastStream();

  @override
  Future<bool> isAvailable() => _iap.isAvailable();

  @override
  Future<Map<String, ProductDetails>> queryProducts(
    Set<String> productIds,
  ) async {
    if (productIds.isEmpty) return const <String, ProductDetails>{};

    // Google'da `productId:basePlanId` kimlikleri yalnız `productId` ile
    // sorgulanır; taban plan eşleştirmesi sonuçlar üzerinde yapılır.
    final Set<String> storeIds = productIds
        .map((String id) => id.split(':').first)
        .toSet();
    final ProductDetailsResponse response = await _iap.queryProductDetails(
      storeIds,
    );
    if (response.error != null && response.productDetails.isEmpty) {
      throw MonaryoException(
        code: MonaryoErrorCode.storeError,
        message: response.error!.message,
        cause: response.error,
      );
    }

    final Map<String, ProductDetails> result = <String, ProductDetails>{};
    for (final String requested in productIds) {
      final ProductDetails? match = _match(requested, response.productDetails);
      if (match != null) result[requested] = match;
    }
    return result;
  }

  ProductDetails? _match(String requested, List<ProductDetails> products) {
    if (platform == MonaryoPlatform.ios) {
      for (final ProductDetails p in products) {
        if (p.id == requested) return p;
      }
      return null;
    }

    final List<String> parts = requested.split(':');
    final String productId = parts.first;
    final String? basePlanId = parts.length > 1 ? parts[1] : null;
    final List<GooglePlayProductDetails> candidates = products
        .whereType<GooglePlayProductDetails>()
        .where((GooglePlayProductDetails p) => p.id == productId)
        .toList();
    for (final GooglePlayProductDetails p in candidates) {
      _googleSubscriptionTypes[p.id] =
          p.productDetails.productType == ProductType.subs;
    }
    if (basePlanId == null) {
      // Tek seferlik ürün.
      for (final GooglePlayProductDetails p in candidates) {
        if (p.productDetails.productType == ProductType.inapp) return p;
      }
      return candidates.isEmpty ? null : candidates.first;
    }

    // Aynı taban plana ait tekliflerden önce teklifsiz (taban) planı seç;
    // böylece fiyat metni taban planın fiyatını gösterir.
    GooglePlayProductDetails? fallback;
    for (final GooglePlayProductDetails p in candidates) {
      final SubscriptionOfferDetailsWrapper? offer = _offerOf(p);
      if (offer == null || offer.basePlanId != basePlanId) continue;
      if (offer.offerId == null) return p;
      fallback ??= p;
    }
    return fallback;
  }

  SubscriptionOfferDetailsWrapper? _offerOf(GooglePlayProductDetails p) {
    final int? index = p.subscriptionIndex;
    final List<SubscriptionOfferDetailsWrapper>? offers =
        p.productDetails.subscriptionOfferDetails;
    if (index == null || offers == null || index >= offers.length) return null;
    return offers[index];
  }

  @override
  Future<void> buy(ProductDetails product, {required bool consumable}) async {
    final PurchaseParam param = PurchaseParam(
      productDetails: product,
      applicationUserName: _accountToken,
    );
    final bool started;
    if (platform == MonaryoPlatform.android && consumable) {
      // Tüketim, Monaryo doğrulaması başarılı olduktan sonra SDK tarafından
      // yapılır; eklentinin otomatik tüketimi kapatılır.
      started = await _iap.buyConsumable(
        purchaseParam: param,
        autoConsume: false,
      );
    } else {
      // iOS'ta StoreKit 2 tüketilebilir ürünleri de aynı akışla satın alır.
      started = await _iap.buyNonConsumable(purchaseParam: param);
    }
    if (!started) {
      throw _notStarted('`${product.id}` için satın alma akışı başlatılamadı.');
    }
  }

  @override
  Future<void> buyWithOffer(
    ProductDetails product, {
    required StoreOfferPurchase offer,
    required bool consumable,
  }) async {
    final PurchaseParam param = platform == MonaryoPlatform.ios
        ? await _appleOfferParam(product, offer)
        : await _googleOfferParam(product, offer);
    final bool started = await _iap.buyNonConsumable(purchaseParam: param);
    if (!started) {
      throw _notStarted('`${product.id}` için satın alma akışı başlatılamadı.');
    }
  }

  @override
  Future<void> replaceSubscription(
    ProductDetails product, {
    required StoreTransaction oldSubscription,
    required SubscriptionReplacementMode mode,
  }) async {
    final Object? old = oldSubscription.raw;
    if (product is! GooglePlayProductDetails ||
        product.productDetails.productType != ProductType.subs ||
        old is! GooglePlayPurchaseDetails) {
      throw MonaryoException(
        code: MonaryoErrorCode.validationFailed,
        message: '`${product.id}` Play aboneliği değil; purchase kullanın.',
        fields: const <String, String>{'package': 'not_a_subscription'},
      );
    }
    final bool automatic = mode == SubscriptionReplacementMode.automatic;
    if (automatic && old.productID == product.id) {
      // Play Console'daki plan değişimi ayarı yalnız değişim parametresi
      // verilmediğinde uygulanır.
      return buy(product, consumable: false);
    }
    final SubscriptionReplacementMode resolved = automatic
        ? selectReplacementMode(
            product,
            (await _iap.queryProductDetails(<String>{
              old.productID,
            })).productDetails.whereType<GooglePlayProductDetails>(),
          )
        : mode;
    final bool started = await _iap.buyNonConsumable(
      purchaseParam: GooglePlayPurchaseParam(
        productDetails: product,
        applicationUserName: _accountToken,
        changeSubscriptionParam: ChangeSubscriptionParam(
          oldPurchaseDetails: old,
          replacementMode: playReplacementMode(resolved),
        ),
      ),
    );
    if (!started) {
      throw _notStarted('`${product.id}` planına geçiş başlatılamadı.');
    }
  }

  Future<PurchaseParam> _appleOfferParam(
    ProductDetails product,
    StoreOfferPurchase offer,
  ) async {
    if (!InAppPurchaseStoreKitPlatform.isStoreKit2Enabled) {
      throw const MonaryoException(
        code: MonaryoErrorCode.offerNotSupported,
        message: 'Apple teklifleri StoreKit 2 gerektirir.',
      );
    }
    switch (offer.kind) {
      case StoreOfferKind.promotional:
        final PromotionalOfferSignature? signature = offer.signature;
        if (signature == null) {
          throw const MonaryoException(
            code: MonaryoErrorCode.offerNotSupported,
            message: 'Promosyon teklifi için sunucu imzası gerekli.',
          );
        }
        final bool isMac = defaultTargetPlatform == TargetPlatform.macOS;
        final bool? supported = isAtLeast(
          operatingSystemVersion(),
          isMac ? (14, 4) : (17, 4),
        );
        if (supported == false) {
          throw MonaryoException(
            code: MonaryoErrorCode.offerNotSupported,
            message:
                'Promosyon teklifleri bu sürümde ${isMac ? 'macOS 14.4' : 'iOS 17.4'}'
                ' ve sonrasını gerektirir (in_app_purchase_storekit).',
          );
        }
        return Sk2PurchaseParam(
          productDetails: product,
          applicationUserName: offer.appAccountToken,
          promotionalOffer: SK2PromotionalOffer(
            offerId: offer.offerIdentifier,
            signature: SK2SubscriptionOfferSignature(
              keyID: signature.keyIdentifier,
              nonce: signature.nonce,
              timestamp: signature.timestamp,
              signature: signature.signature,
            ),
          ),
        );
      case StoreOfferKind.winBack:
        bool eligible;
        try {
          eligible = await SK2Product.isWinBackOfferEligible(
            product.id,
            offer.offerIdentifier,
          );
        } on PlatformException catch (e) {
          if (e.code == 'storekit2_unsupported_platform_version') {
            throw MonaryoException(
              code: MonaryoErrorCode.offerNotSupported,
              message: 'Win-back teklifleri iOS 18 ve sonrasını gerektirir.',
              cause: e,
            );
          }
          rethrow;
        }
        if (!eligible) {
          throw MonaryoException(
            code: MonaryoErrorCode.offerNotEligible,
            message:
                '`${offer.offerIdentifier}` win-back teklifi için StoreKit '
                'uygunluğu yok.',
            failureReason: MonaryoFailureReason.offerNotEligible,
          );
        }
        return Sk2PurchaseParam(
          productDetails: product,
          applicationUserName: offer.appAccountToken ?? _accountToken,
          winBackOfferId: offer.offerIdentifier,
        );
      case StoreOfferKind.offerCode:
      case StoreOfferKind.developerOffer:
      case StoreOfferKind.unknown:
        throw MonaryoException(
          code: MonaryoErrorCode.offerNotSupported,
          message:
              '`${offer.kind.name}` teklifi App Store satın almasında '
              'kullanılamaz.',
        );
    }
  }

  Future<PurchaseParam> _googleOfferParam(
    ProductDetails product,
    StoreOfferPurchase offer,
  ) async {
    if (offer.kind != StoreOfferKind.developerOffer) {
      throw MonaryoException(
        code: MonaryoErrorCode.offerNotSupported,
        message:
            '`${offer.kind.name}` teklifi Google Play satın almasında '
            'kullanılamaz.',
      );
    }
    final List<String> parts = offer.platformProductId.split(':');
    final String? basePlanId = parts.length > 1 ? parts[1] : null;
    final ProductDetailsResponse response = await _iap.queryProductDetails(
      <String>{parts.first},
    );
    // Play yalnız kullanıcının uygun olduğu teklifleri döndürür.
    for (final GooglePlayProductDetails candidate
        in response.productDetails.whereType<GooglePlayProductDetails>()) {
      final SubscriptionOfferDetailsWrapper? details = _offerOf(candidate);
      if (details == null ||
          details.offerId != offer.offerIdentifier ||
          (basePlanId != null && details.basePlanId != basePlanId)) {
        continue;
      }
      return GooglePlayPurchaseParam(
        productDetails: candidate,
        applicationUserName: _accountToken,
        offerToken: details.offerIdToken,
      );
    }
    throw MonaryoException(
      code: MonaryoErrorCode.offerNotEligible,
      message:
          '`${offer.offerIdentifier}` teklifi Google Play\'de bu kullanıcı için '
          'bulunamadı.',
      failureReason: MonaryoFailureReason.offerNotEligible,
    );
  }

  @override
  Future<void> presentCodeRedemptionSheet() async {
    if (platform != MonaryoPlatform.ios) {
      throw const MonaryoException(
        code: MonaryoErrorCode.offerNotSupported,
        message: 'Teklif kodu ekranı yalnız App Store\'da vardır.',
      );
    }
    await _iap
        .getPlatformAddition<InAppPurchaseStoreKitPlatformAddition>()
        .presentCodeRedemptionSheet();
  }

  @override
  Future<List<StoreTransaction>> restore() async {
    if (platform == MonaryoPlatform.android) {
      final QueryPurchaseDetailsResponse response = await _androidAddition
          .queryPastPurchases();
      if (response.error != null && response.pastPurchases.isEmpty) {
        final StoreFailure failure =
            StoreFailure.fromPlayBilling(response.error!.message) ??
            StoreFailure.unknown;
        throw MonaryoException(
          code: MonaryoErrorCode.storeError,
          message: response.error!.message,
          cause: response.error,
          failureReason: failure.reason,
          storeCode: failure.storeCode,
        );
      }
      final List<StoreTransaction> converted = await _convertAll(
        response.pastPurchases,
      );
      return converted
          .where(
            (StoreTransaction t) =>
                t.status == StoreTransactionStatus.purchased ||
                t.status == StoreTransactionStatus.restored,
          )
          .map(
            (StoreTransaction t) => StoreTransaction(
              productId: t.productId,
              status: StoreTransactionStatus.restored,
              transactionId: t.transactionId,
              purchaseToken: t.purchaseToken,
              isSubscription: t.isSubscription,
              isFinished: t.isFinished,
              raw: t.raw,
            ),
          )
          .toList();
    }

    // iOS: StoreKit 2 `Transaction.currentEntitlements` işlemleri
    // `purchaseStream` üzerinden `restored` durumuyla gelir.
    final List<StoreTransaction> collected = <StoreTransaction>[];
    Timer? quietTimer;
    final Completer<void> settled = Completer<void>();
    void restartQuietTimer() {
      quietTimer?.cancel();
      quietTimer = Timer(_restoreQuietPeriod, () {
        if (!settled.isCompleted) settled.complete();
      });
    }

    final StreamSubscription<List<StoreTransaction>> sub = transactions.listen((
      List<StoreTransaction> batch,
    ) {
      collected.addAll(
        batch.where(
          (StoreTransaction t) => t.status == StoreTransactionStatus.restored,
        ),
      );
      restartQuietTimer();
    });
    try {
      await _iap.restorePurchases();
      restartQuietTimer();
      await settled.future.timeout(_restoreMaxWait, onTimeout: () {});
    } on PlatformException catch (e) {
      throw storeKitException(e);
    } finally {
      quietTimer?.cancel();
      await sub.cancel();
    }
    return collected;
  }

  @override
  Future<List<StoreTransaction>> unfinishedTransactions() async {
    if (platform == MonaryoPlatform.android) {
      final QueryPurchaseDetailsResponse response = await _androidAddition
          .queryPastPurchases();
      final IAPError? error = response.error;
      if (error != null && response.pastPurchases.isEmpty) {
        // Sorgulanamayan liste boş sayılmaz: geçici hak yanlışlıkla kapanmasın.
        throw MonaryoException(
          code: MonaryoErrorCode.storeError,
          message: error.message,
          cause: error,
          failureReason: StoreFailure.fromPlayBilling(error.message)?.reason,
        );
      }
      return _convertAll(response.pastPurchases);
    }
    final List<SK2Transaction> unfinished =
        await SK2Transaction.unfinishedTransactions();
    return unfinished
        .where((SK2Transaction t) => (t.receiptData ?? '').isNotEmpty)
        .map(
          (SK2Transaction t) => StoreTransaction(
            productId: t.productId,
            status: StoreTransactionStatus.purchased,
            transactionId: t.id,
            signedTransaction: t.receiptData,
            raw: t,
            // Eklenti bu listeye yalnız `verified` işlemleri koyar.
            isDeviceVerified: true,
          ),
        )
        .toList();
  }

  @override
  Future<void> finish(
    StoreTransaction transaction, {
    required bool consume,
  }) async {
    final Object? raw = transaction.raw;
    if (raw is SK2Transaction) {
      await SK2Transaction.finish(int.parse(raw.id));
      return;
    }
    if (raw is! PurchaseDetails) return;

    if (raw is GooglePlayPurchaseDetails && consume) {
      final BillingResultWrapper result = await _androidAddition
          .consumePurchase(raw);
      if (result.responseCode != BillingResponse.ok) {
        final StoreFailure failure =
            StoreFailure.fromPlayBilling(result.responseCode.toString()) ??
            StoreFailure.unknown;
        throw MonaryoException(
          code: MonaryoErrorCode.storeError,
          message: 'Tüketim başarısız: ${result.responseCode.name}',
          failureReason: failure.reason,
          storeCode: failure.storeCode,
        );
      }
      return;
    }
    if (raw.pendingCompletePurchase) {
      await _iap.completePurchase(raw);
    }
  }

  @override
  Future<void> dispose() async {}

  InAppPurchaseAndroidPlatformAddition get _androidAddition =>
      _iap.getPlatformAddition<InAppPurchaseAndroidPlatformAddition>();

  Future<List<StoreTransaction>> _convertAll(
    List<PurchaseDetails> purchases,
  ) async {
    final List<StoreTransaction> result = <StoreTransaction>[];
    for (final PurchaseDetails p in purchases) {
      result.add(await _convert(p));
    }
    return result;
  }

  Future<StoreTransaction> _convert(PurchaseDetails p) async {
    final StoreTransactionStatus status = switch (p.status) {
      PurchaseStatus.pending => StoreTransactionStatus.pending,
      PurchaseStatus.purchased => StoreTransactionStatus.purchased,
      PurchaseStatus.restored => StoreTransactionStatus.restored,
      PurchaseStatus.canceled => StoreTransactionStatus.canceled,
      PurchaseStatus.error => StoreTransactionStatus.error,
    };
    final String serverData = p.verificationData.serverVerificationData;

    if (platform == MonaryoPlatform.android) {
      final StoreFailure? failure = StoreFailure.fromPlayBilling(
        p.error?.message,
      );
      if (p is GooglePlayPurchaseDetails) {
        return StoreTransaction(
          productId: p.productID,
          status: status,
          transactionId: p.purchaseID,
          purchaseToken: serverData.isEmpty ? null : serverData,
          isSubscription: await _isGoogleSubscription(p),
          isFinished: p.billingClientPurchase.isAcknowledged,
          errorCode: p.error?.code,
          errorMessage: p.error?.message,
          failureReason: failure?.reason,
          storeCode: failure?.storeCode,
          raw: p,
          isDeviceVerified:
              p.billingClientPurchase.purchaseState ==
              PurchaseStateWrapper.purchased,
          purchasedAt: DateTime.fromMillisecondsSinceEpoch(
            p.billingClientPurchase.purchaseTime,
            isUtc: true,
          ),
          accountToken: p.billingClientPurchase.obfuscatedAccountId,
        );
      }
      // Android iptal/hata bildirimleri ürün kimliği içermeyen temel
      // `PurchaseDetails` olarak gelir.
      return StoreTransaction(
        productId: p.productID,
        status: status,
        errorCode: p.error?.code,
        errorMessage: p.error?.message,
        failureReason: failure?.reason,
        storeCode: failure?.storeCode,
        raw: p,
      );
    }

    final bool isSuccess =
        status == StoreTransactionStatus.purchased ||
        status == StoreTransactionStatus.restored;
    if (isSuccess &&
        (!InAppPurchaseStoreKitPlatform.isStoreKit2Enabled ||
            !_looksLikeJws(serverData))) {
      // StoreKit 1 makbuzu Monaryo sözleşmesine uymaz; işlem hata sayılır.
      return StoreTransaction(
        productId: p.productID,
        status: StoreTransactionStatus.error,
        transactionId: p.purchaseID,
        errorCode: 'storekit2_required',
        errorMessage: 'StoreKit 2 JWS işlemi alınamadı.',
        failureReason: MonaryoFailureReason.featureNotSupported,
        storeCode: 'storekit2_required',
        raw: p,
      );
    }
    // StoreKit 2 hataları akıştan değil `buy` çağrısından gelir; akıştaki hata
    // nesnesi yalnız StoreKit 1 işlemlerinde bulunur.
    final SKError? skError = p is AppStorePurchaseDetails
        ? p.skPaymentTransaction.error
        : null;
    final StoreFailure? failure = skError == null
        ? null
        : StoreFailure.fromNSError(skError.domain, skError.code);
    return StoreTransaction(
      productId: p.productID,
      status: status,
      transactionId: p.purchaseID,
      signedTransaction: serverData.isEmpty ? null : serverData,
      isFinished: !p.pendingCompletePurchase,
      errorCode: p.error?.code,
      errorMessage: p.error?.message,
      failureReason: failure?.reason,
      storeCode: failure?.storeCode,
      raw: p,
    );
  }

  Future<bool> _isGoogleSubscription(GooglePlayPurchaseDetails p) async {
    final bool? known = _googleSubscriptionTypes[p.productID];
    if (known != null) return known;
    try {
      final ProductDetailsResponse response = await _iap.queryProductDetails(
        <String>{p.productID},
      );
      for (final GooglePlayProductDetails d
          in response.productDetails.whereType<GooglePlayProductDetails>()) {
        _googleSubscriptionTypes[d.id] =
            d.productDetails.productType == ProductType.subs;
      }
    } on PlatformException catch (e) {
      MonaryoLog.warn('Ürün türü sorgulanamadı: ${e.code}');
    }
    return _googleSubscriptionTypes[p.productID] ??
        p.billingClientPurchase.isAutoRenewing;
  }

  static bool _looksLikeJws(String value) =>
      value.split('.').length == 3 && !value.contains(' ');
}
