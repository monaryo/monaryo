import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart'
    show visibleForTesting, TargetPlatform, ValueChanged, defaultTargetPlatform, internal, kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart'
    show
        AppLifecycleListener,
        BuildContext,
        Navigator,
        NavigatorState,
        WidgetsBinding;
import 'package:http/http.dart' as http;
import 'package:in_app_purchase_platform_interface/in_app_purchase_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'api_client.dart';
import 'checkout/checkout_controller.dart';
import 'checkout/checkout_page.dart';
import 'checkout/in_app_browser.dart';
import 'checkout/web_price.dart';
import 'customer_center/customer_center_controller.dart';
import 'customer_center/customer_center_flow.dart';
import 'errors.dart';
import 'events/flow_events.dart';
import 'events/paywall_events.dart';
import 'events/purchase_events.dart';
import 'flow/monaryo_flow_view.dart' show pushFlowRoute;
import 'logging.dart';
import 'models/checkout.dart';
import 'models/customer_info.dart';
import 'models/flow_document.dart';
import 'models/json.dart';
import 'models/offerings.dart';
import 'models/store_messages.dart';
import 'models/store_offer.dart';
import 'models/subscriber_attributes.dart';
import 'models/wallet.dart';
import 'paywall/paywall_blocks.dart';
import 'paywall/paywall_video.dart' show PaywallVideoBuilder;
import 'signing/response_verifier.dart';
import 'store/amazon_store.dart';
import 'store/in_app_purchase_store.dart';
import 'store/monaryo_store.dart';
import 'store/os_version.dart';
import 'store/provisional_access.dart';
import 'store/replacement_mode.dart';
import 'store/store_failure.dart';
import 'web_redemption.dart';

/// `logIn` sonucu.
class LogInResult {
  /// Yeni bir [LogInResult] oluşturur.
  const LogInResult({required this.customerInfo, required this.created});

  /// Giriş yapılan kullanıcının güncel bilgileri.
  final CustomerInfo customerInfo;

  /// Sunucuda bu kimlikle yeni abone oluşturulduysa `true`.
  final bool created;
}

class _PendingPurchase {
  _PendingPurchase(this.package, {this.replaced});

  final Package package;

  /// Plan değişiminde yerini yeni plana bırakacak abonelik.
  final StoreTransaction? replaced;

  /// Ertelenen değişimde Play yeni jetonu yenilemeye dek eski ürün kimliğiyle
  /// döndürür; o işlem de bu satın almanın sonucudur.
  bool isDeferredResult(StoreTransaction tx) =>
      replaced != null &&
      tx.productId == replaced!.productId &&
      tx.purchaseToken != replaced!.purchaseToken;

  final Completer<CustomerInfo> completer = Completer<CustomerInfo>();

  void fail(Object error) {
    if (!completer.isCompleted) completer.completeError(error);
  }

  void succeed(CustomerInfo info) {
    if (!completer.isCompleted) completer.complete(info);
  }
}

class _CachedCustomerInfo {
  const _CachedCustomerInfo(this.info, this.fetchedAt);

  final CustomerInfo info;
  final DateTime fetchedAt;
}

/// `purchase_started` ile bildirilen paywall; aynı paketin hemen ardından
/// gelen satın alma denemesinin olaylarına eklenir.
class _StartedPaywall {
  const _StartedPaywall(this.context, this.at);

  final PurchaseEventContext context;
  final DateTime at;
}

/// Monaryo SDK'sının giriş noktası.
///
/// ```dart
/// await Monaryo.configure(apiKey: 'mpk_...');
/// final CustomerInfo info = await Monaryo.instance.getCustomerInfo();
/// ```
class Monaryo {
  Monaryo._({
    required MonaryoApiClient api,
    required MonaryoStore store,
    required SharedPreferences prefs,
    required String appUserId,
    required Set<String> consumableProductIds,
    required DateTime Function() clock,
    required String? appVersion,
    required this.entitlementVerification,
    required this.useTestStore,
    required this.observerMode,
    required CheckoutSettings? checkoutSettings,
    required CheckoutPage? checkoutPage,
    required bool provisionalAccess,
  }) : _api = api,
       _store = store,
       _prefs = prefs,
       _appUserId = appUserId,
       _consumableProductIds = Set<String>.unmodifiable(consumableProductIds),
       _clock = clock,
       _appVersion = appVersion {
    _provisional = ProvisionalAccess(
      isEnabled: provisionalAccess,
      prefs: prefs,
      clock: clock,
      storeName: store.platform.storeName,
      isConsumable: _isConsumable,
    );
    _events = PaywallEventQueue(
      api: api,
      prefs: prefs,
      clock: clock,
      log: (String message, [Object? error]) => _log(message, error),
    );
    if (checkoutSettings != null) {
      _checkouts = CheckoutController(
        host: _CheckoutHost(this, isShared: checkoutPage != null),
        settings: checkoutSettings,
        page: checkoutPage,
      );
    }
  }

  /// Varsayılan API adresi.
  static const String defaultBaseUrl = 'https://api.monaryo.com';

  /// `CustomerInfo` önbelleğinin geçerlilik süresi.
  static const Duration customerInfoCacheTtl = Duration(minutes: 5);

  /// Bu süreden eski önbellek kaydında hakların bitiş zamanı cihaz saatiyle
  /// denetlenir (sözleşme bölüm 7).
  static const Duration cachedEntitlementGracePeriod = Duration(days: 3);

  /// Anonim kimlik öneki.
  static const String anonymousPrefix = r'$anon:';

  static const String _keyAnonymousId = 'monaryo.anonymousId';
  static const String _keyAppUserId = 'monaryo.appUserId';
  static const String _keyCustomerInfoPrefix = 'monaryo.customerInfo.';
  static const String _keyOfferingsPrefix = 'monaryo.offerings.';
  static const String _keyCheckout = 'monaryo.checkout';
  static const String _keyPendingPurchases = 'monaryo.pendingPurchases';

  /// Sonucu beklenen (onay bekleyen) satın almalardan saklanan en çok kayıt.
  static const int _maxPendingPurchases = 20;

  /// `purchase_started` olayının, ardından gelen `purchase` çağrısıyla
  /// eşleştirildiği en uzun süre.
  static const Duration _startedPaywallTtl = Duration(minutes: 1);

  /// Geçici haklı işlemin ilk ve en uzun yeniden gönderim aralığı.
  static const Duration _provisionalRetryDelay = Duration(seconds: 30);
  static const Duration _provisionalMaxRetryDelay = Duration(minutes: 15);
  static const String _keyPlacementOfferingsPrefix =
      'monaryo.placementOfferings.';
  static const String _keyPlacementsPrefix = 'monaryo.placements.';
  static const String _keyConsumables = 'monaryo.consumableProducts';

  /// Kullanıcı başına önbelleği tutulan en çok yerleşim; aşılırsa en uzun
  /// süredir yenilenmeyen silinir.
  static const int _maxCachedPlacements = 20;

  static final RegExp _appUserIdPattern = RegExp(r'^[A-Za-z0-9._:@-]{1,128}$');
  static final RegExp _flowIdPattern = RegExp(r'^[a-z][a-z0-9-]{1,62}$');
  static const Uuid _uuid = Uuid();
  static const MethodChannel _appleAdsChannel = MethodChannel(
    'com.monaryo.flutter/apple_ads',
  );
  static const MethodChannel _storeMessagesChannel = MethodChannel(
    'com.monaryo.flutter/store_messages',
  );
  static const MethodChannel _refundChannel = MethodChannel(
    'com.monaryo.flutter/refund',
  );
  static const MethodChannel _inAppMessagesChannel = MethodChannel(
    'com.monaryo.flutter/in_app_messages',
  );

  static Monaryo? _instance;

  /// Yapılandırılmış SDK örneği.
  ///
  /// [configure] çağrılmadıysa `not_configured` hatası fırlatır.
  static Monaryo get instance {
    final Monaryo? current = _instance;
    if (current == null) {
      throw const MonaryoException(
        code: MonaryoErrorCode.notConfigured,
        message: 'Önce Monaryo.configure çağrılmalı.',
      );
    }
    return current;
  }

  /// SDK yapılandırıldıysa `true`.
  static bool get isConfigured => _instance != null;

  /// SDK günlüğünün ayrıntı düzeyi; varsayılan [MonaryoLogLevel.warn].
  ///
  /// `configure` çağrısından önce de sonra da değiştirilebilir.
  static MonaryoLogLevel get logLevel => MonaryoLog.level;
  static set logLevel(MonaryoLogLevel value) => MonaryoLog.level = value;

  /// iOS (16+): App Store iletilerini (ödeme sorunu, fiyat artışı onayı,
  /// win-back) kendiliğinden göstermek yerine [showStoreMessages] çağrılana
  /// kadar bekletir.
  ///
  /// Çağrılmazsa bir şey gerekmez: StoreKit iletileri uygulama öne gelince
  /// kendisi gösterir. İletinin uygunsuz bir anda (ör. oyun ya da ilk kurulum
  /// sırasında) açılmasını önlemek için uygulama açılırken bir kez çağırın;
  /// [configure] beklenmez. iOS dışında bir şey yapmaz.
  static Future<void> deferStoreMessages() async {
    if (!_storeMessagesAvailable) return;
    await _storeMessagesChannel.invokeMethod<void>('defer');
  }

  /// [deferStoreMessages] ile bekletilen App Store iletilerini gösterir ve
  /// gösterilen ileti sayısını döndürür. iOS dışında ve iOS 16 öncesinde 0
  /// döner.
  ///
  /// Ön planda etkin pencere yoksa `presentation_unavailable`, StoreKit
  /// iletiyi açamazsa `store_error` fırlatır.
  static Future<int> showStoreMessages() async {
    if (!_storeMessagesAvailable) return 0;
    try {
      return await _storeMessagesChannel.invokeMethod<int>('show') ?? 0;
    } on PlatformException catch (e) {
      throw MonaryoException(
        code: e.code == MonaryoErrorCode.presentationUnavailable
            ? MonaryoErrorCode.presentationUnavailable
            : MonaryoErrorCode.storeError,
        message: e.message ?? 'App Store iletisi gösterilemedi.',
      );
    }
  }

  static bool get _storeMessagesAvailable =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  /// Mağazanın uygulama içi iletilerini gösterir (sözleşme 7.2, "Mağaza
  /// iletileri").
  ///
  /// * Android: Google Play'in işlemsel uygulama içi iletilerini (ör. alınamayan
  ///   ödeme) geçerli etkinlikte `BillingClient.showInAppMessages` ile açar.
  ///   Kullanıcı ödeme yöntemini düzeltirse
  ///   [InAppMessagesResult.subscriptionStatusUpdated] `true` döner ve SDK
  ///   yapılandırılmışsa abone bilgisi arka planda yenilenir. Play aynı
  ///   iletiyi günde en çok bir kez gösterir; ana ekran öne geldiğinde çağırın.
  /// * iOS: [deferStoreMessages] ile bekletilen App Store iletilerini gösterir
  ///   ([showStoreMessages] ile aynı).
  /// * Web, masaüstü, Test Store ve Amazon derlemesinde bir şey yapmaz.
  ///
  /// Android'de etkin bir etkinlik yoksa `presentation_unavailable`, Play
  /// Billing'e bağlanılamazsa ya da Play isteği reddederse `store_error`
  /// fırlatır.
  static Future<InAppMessagesResult> showInAppMessages() async {
    if (kIsWeb) return const InAppMessagesResult();
    switch (defaultTargetPlatform) {
      case TargetPlatform.iOS:
        return InAppMessagesResult(
          storeMessagesShown: await showStoreMessages(),
        );
      case TargetPlatform.android:
        break;
      default:
        return const InAppMessagesResult();
    }
    final Monaryo? sdk = _instance;
    if (sdk != null && (sdk.useTestStore || sdk.usesAmazonAppstore)) {
      return const InAppMessagesResult();
    }
    final Map<Object?, Object?>? raw;
    try {
      raw = await _inAppMessagesChannel.invokeMapMethod<Object?, Object?>(
        'show',
      );
    } on MissingPluginException {
      return const InAppMessagesResult();
    } on PlatformException catch (e) {
      throw MonaryoException(
        code: e.code == MonaryoErrorCode.presentationUnavailable
            ? MonaryoErrorCode.presentationUnavailable
            : MonaryoErrorCode.storeError,
        message: e.message ?? 'Google Play iletisi gösterilemedi.',
      );
    }
    final Object? token = raw?['purchaseToken'];
    final InAppMessagesResult result = InAppMessagesResult(
      subscriptionStatusUpdated: raw?['subscriptionStatusUpdated'] == true,
      purchaseToken: token is String && token.isNotEmpty ? token : null,
    );
    if (result.subscriptionStatusUpdated && sdk != null && !sdk._disposed) {
      // Play aboneliğin durumunu değiştirdi; hak bilgisi sunucudan yenilenir.
      unawaited(
        sdk.syncPurchases().then<void>(
          (_) {},
          onError: (Object e) =>
              sdk._log('Güncellenen abonelik eşitlenemedi', e),
        ),
      );
    }
    return result;
  }

  /// Apple'ın uygulama içi iade isteği ekranını (StoreKit 2
  /// `Transaction.beginRefundRequest`, iOS 15+) açar.
  ///
  /// İşlem [transactionId] (App Store işlem kimliği) verilirse onunla, yoksa
  /// [productId] ürününün bu cihazdaki son işlemiyle bulunur. Ekran açılamazsa
  /// (iOS dışı, iOS 15 öncesi, işlem bulunamadı, StoreKit hatası)
  /// [RefundRequestStatus.unavailable] ya da [RefundRequestStatus.error] döner;
  /// bu durumda iade `https://reportaproblem.apple.com/` adresinden istenebilir.
  /// `MonaryoCustomerCenter` bu düşüşü kendisi yapar.
  static Future<RefundRequestStatus> beginRefundRequest(
    String productId, {
    String? transactionId,
  }) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
      return RefundRequestStatus.unavailable;
    }
    try {
      final String? status = await _refundChannel.invokeMethod<String>(
        'beginRefundRequest',
        <String, Object>{
          'productId': productId,
          'transactionId': ?transactionId,
        },
      );
      return switch (status) {
        'success' => RefundRequestStatus.success,
        'userCancelled' => RefundRequestStatus.userCancelled,
        _ => RefundRequestStatus.error,
      };
    } on MissingPluginException {
      return RefundRequestStatus.unavailable;
    } on PlatformException catch (e) {
      MonaryoLog.warn('App Store iade ekranı açılamadı (${e.code})');
      return e.code == 'unavailable'
          ? RefundRequestStatus.unavailable
          : RefundRequestStatus.error;
    }
  }

  /// SDK'yı yapılandırır ve [instance] olarak kaydeder.
  ///
  /// * [apiKey]: `mpk_` ile başlayan herkese açık anahtar. `msk_` reddedilir.
  /// * [appUserId]: verilmezse cihazda saklanan kimlik ya da anonim kimlik
  ///   (`$anon:<uuid>`) kullanılır.
  /// * [baseUrl]: varsayılan `https://api.monaryo.com`.
  /// * [consumableProductIds]: tüketilebilir ürünlerin mağaza kimlikleri.
  ///   Google'da bu ürünler Monaryo doğrulamasından sonra tüketilir.
  /// * [appVersion]: uygulama sürümü (ör. `1.4.0`). Verilirse
  ///   `getOfferings` deney hedeflemesi için `appVersion` olarak gönderir.
  /// * [entitlementVerification]: imzalı yanıt doğrulama kipi (sözleşme
  ///   3.7); varsayılan [EntitlementVerificationMode.informational].
  /// * [signingPublicKeys]: uygulamaya gömülü Ed25519 açık anahtarları
  ///   (32 bayt, standart base64). Verilirse yalnız bunlar kullanılır;
  ///   verilmezse anahtar `GET /sdk/v1/keys` ile alınıp cihazda saklanır.
  /// * [useTestStore]: `true` iken gerçek mağaza çağrılmaz; paketler fiyatsız
  ///   Test Store ürünleriyle döner ve satın almalar
  ///   `POST /sdk/v1/test-store/purchases` ile yazılır (sözleşme 3.9).
  /// * [observerMode]: gözlemci kipi. Uygulama kendi satın alma kodunu korur,
  ///   Monaryo işlemleri yalnız kaydeder: SDK işlem bitirmez, onaylamaz
  ///   (acknowledge) ve tüketmez. `in_app_purchase` akışına düşen satın almalar
  ///   kendiliğinden bildirilir; başka bir kitaplık kullanıyorsanız
  ///   [recordPurchase] çağırın. Bu kipte [purchase], [changeSubscription] ve
  ///   `MonaryoPaywall` `observer_mode_enabled` verir. [useTestStore] ile
  ///   birlikte kullanılamaz; web ödemesinde etkisizdir.
  /// * [offlinePurchaseAccess]: Monaryo sunucusuna ulaşılamazken (ağ hatası ya
  ///   da 5xx) yapılan satın alma, mağazanın cihazda doğruladığı işlemle en çok
  ///   3 gün geçici hak açsın mı (sözleşme 7.7)? Verilmezse
  ///   [EntitlementVerificationMode.informational] kipinde açık,
  ///   [EntitlementVerificationMode.enforced] kipinde kapalıdır; `disabled`
  ///   kipinde, gözlemci kipinde, Test Store'da, Amazon'da ve web ödemesinde hiç
  ///   çalışmaz.
  /// * [webCheckout]: satın almaların web ödemesiyle (sözleşme 3.11) yapılıp
  ///   yapılmayacağı. Verilmezse Flutter web, Windows ve Linux'ta açık,
  ///   macOS'ta kapalıdır (App Store kullanılır); Mac App Store dışında
  ///   dağıtılan macOS uygulaması `true` verir. iOS ve Android'de etkisizdir:
  ///   dijital ürünler orada her zaman mağazadan satılır. [useTestStore] ya da
  ///   özel [store] verildiyse kapalıdır.
  /// * [checkout]: Flutter web'de ödeme sayfasının açılış biçimi.
  /// * [successUrl], [cancelUrl]: Flutter web'de varsayılan dönüş adresleri;
  ///   verilmezse `purchase` çağrılan sayfa. Kökenleri konsoldaki izinli
  ///   listede olmalıdır.
  /// * [openCheckoutUrl]: masaüstünde ödeme sayfasını sistem tarayıcısında açar
  ///   (ör. `url_launcher` ile `launchUrl`). Verilmezse işletim sisteminin
  ///   varsayılan tarayıcısı açılır. Web'de kullanılmaz.
  /// * [checkoutPollInterval], [checkoutPollTimeout]: ödeme durumunu sorma
  ///   aralığı ve en uzun bekleme.
  /// * [store]: cihaz mağazası; verilmezse App Store / Google Play. Amazon
  ///   Appstore'a çıkan Android yapısında `monaryo_flutter_amazon` paketindeki
  ///   `AmazonAppstore()` verilir (sözleşme 3.12); iOS ve web'de Amazon yoktur.
  ///   Özel mağaza katmanları ve testler de bunu kullanır.
  /// * [logLevel]: günlük düzeyi (`none`, `error`, `warn`, `info`, `debug`).
  ///   Verilmezse geçerli düzey korunur; varsayılan `warn`.
  /// * [httpClient], [clock], [retryBaseDelay]: test ve özel entegrasyonlar
  ///   içindir.
  ///
  /// Flutter web'de ödemeden dönüş sonucu kendiliğinden sorulur; dönüş
  /// parametresi yönlendiriciniz tarafından değiştirilmeden okunabilsin diye
  /// bu yöntemi `runApp`ten önce çağırın.
  static Future<Monaryo> configure({
    required String apiKey,
    String? appUserId,
    String baseUrl = defaultBaseUrl,
    Set<String> consumableProductIds = const <String>{},
    String? appVersion,
    EntitlementVerificationMode entitlementVerification =
        EntitlementVerificationMode.informational,
    List<String> signingPublicKeys = const <String>[],
    bool useTestStore = false,
    bool observerMode = false,
    bool? offlinePurchaseAccess,
    bool? webCheckout,
    CheckoutMode checkout = CheckoutMode.redirect,
    String? successUrl,
    String? cancelUrl,
    FutureOr<void> Function(Uri url)? openCheckoutUrl,
    Duration checkoutPollInterval = const Duration(seconds: 2),
    Duration checkoutPollTimeout = const Duration(minutes: 10),
    MonaryoLogLevel? logLevel,
    http.Client? httpClient,
    MonaryoStore? store,
    DateTime Function()? clock,
    Duration retryBaseDelay = const Duration(milliseconds: 500),
  }) async {
    if (logLevel != null) MonaryoLog.level = logLevel;
    final String key = apiKey.trim();
    validateApiKey(key);
    if (appUserId != null) validateAppUserId(appUserId);
    if (observerMode && useTestStore) {
      throw const MonaryoException(
        code: MonaryoErrorCode.validationFailed,
        message:
            'observerMode ile useTestStore birlikte kullanılamaz: gözlemci '
            'kipinde SDK satın alma yapmaz.',
        fields: <String, String>{'observerMode': 'conflicts_with_test_store'},
      );
    }
    // Geçersiz gömülü anahtar yapılandırma sırasında reddedilir.
    ResponseVerifier.parsePublicKeys(signingPublicKeys);

    final Monaryo? previous = _instance;
    _instance = null;
    await previous?.dispose();

    final CheckoutPage? page = currentCheckoutPage();
    final MonaryoPlatform? webPlatform = useTestStore || store != null
        ? null
        : _webCheckoutPlatform(webCheckout, isWeb: kIsWeb || page != null);
    final MonaryoStore resolvedStore =
        store ??
        (useTestStore
            ? TestStoreOnlyStore()
            : webPlatform != null
            ? _WebCheckoutStore(webPlatform)
            : InAppPurchaseStore());
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final DateTime Function() resolvedClock =
        clock ?? () => DateTime.now().toUtc();

    String? anonymousId = prefs.getString(_keyAnonymousId);
    if (anonymousId == null || !anonymousId.startsWith(anonymousPrefix)) {
      anonymousId = _newAnonymousId();
      await prefs.setString(_keyAnonymousId, anonymousId);
    }
    final String currentId =
        appUserId ?? prefs.getString(_keyAppUserId) ?? anonymousId;
    await prefs.setString(_keyAppUserId, currentId);

    final Monaryo monaryo = Monaryo._(
      api: MonaryoApiClient(
        apiKey: key,
        baseUrl: baseUrl,
        platform: resolvedStore.platform,
        httpClient: httpClient,
        retryBaseDelay: retryBaseDelay,
        verifier: ResponseVerifier(
          mode: entitlementVerification,
          clock: resolvedClock,
          embeddedKeys: signingPublicKeys,
          prefs: prefs,
        ),
      ),
      store: resolvedStore,
      prefs: prefs,
      appUserId: currentId,
      consumableProductIds: consumableProductIds,
      clock: resolvedClock,
      appVersion: appVersion == null || appVersion.trim().isEmpty
          ? null
          : appVersion.trim(),
      entitlementVerification: entitlementVerification,
      useTestStore: useTestStore,
      observerMode: observerMode && webPlatform == null,
      checkoutPage: page,
      // `enforced` yalnız sunucunun imzaladığı hakka güvenmeyi seçer;
      // `disabled` kipinde eşleme doğrulanamaz.
      provisionalAccess:
          entitlementVerification != EntitlementVerificationMode.disabled &&
          !observerMode &&
          !useTestStore &&
          webPlatform == null &&
          resolvedStore is! MonaryoAmazonStore &&
          (offlinePurchaseAccess ??
              entitlementVerification ==
                  EntitlementVerificationMode.informational),
      checkoutSettings: webPlatform == null
          ? null
          : CheckoutSettings(
              mode: checkout,
              successUrl: successUrl,
              cancelUrl: cancelUrl,
              openCheckoutUrl: openCheckoutUrl,
              pollInterval: checkoutPollInterval,
              pollTimeout: checkoutPollTimeout,
            ),
    );
    monaryo._start();
    _instance = monaryo;
    return monaryo;
  }

  /// Web ödemesi kullanılacaksa platformu, kullanılmayacaksa `null` döndürür.
  ///
  /// iOS ve Android uygulamalarında her zaman `null`dır; mağaza kuralları gereği
  /// orada web ödemesi başlatılmaz.
  static MonaryoPlatform? _webCheckoutPlatform(
    bool? requested, {
    required bool isWeb,
  }) {
    if (requested == false) return null;
    if (isWeb) return MonaryoPlatform.web;
    return switch (defaultTargetPlatform) {
      TargetPlatform.windows => MonaryoPlatform.windows,
      TargetPlatform.linux => MonaryoPlatform.linux,
      TargetPlatform.macOS when requested ?? false => MonaryoPlatform.macos,
      _ => null,
    };
  }

  /// Anahtarı doğrular: boş anahtar ve gizli (`msk_`) anahtar reddedilir.
  static void validateApiKey(String apiKey) {
    if (apiKey.startsWith('msk_')) {
      throw const MonaryoException(
        code: MonaryoErrorCode.secretKeyNotAllowed,
        message:
            'Gizli anahtar (msk_) uygulamaya gömülemez; '
            'herkese açık anahtar (mpk_) kullanın.',
      );
    }
    if (!apiKey.startsWith('mpk_') || apiKey.length <= 'mpk_'.length) {
      throw const MonaryoException(
        code: MonaryoErrorCode.invalidApiKey,
        message: 'Herkese açık anahtar mpk_ ile başlamalı.',
      );
    }
  }

  /// Geliştiricinin verdiği `appUserId` değerini doğrular.
  static void validateAppUserId(String appUserId) {
    if (!_appUserIdPattern.hasMatch(appUserId)) {
      throw MonaryoException(
        code: MonaryoErrorCode.invalidAppUserId,
        message:
            '`appUserId` 1–128 karakter olmalı ve yalnız '
            '[A-Za-z0-9._:@-] içermeli.',
        fields: const <String, String>{'appUserId': 'invalid'},
      );
    }
  }

  static String _newAnonymousId() => '$anonymousPrefix${_uuid.v4()}';

  final MonaryoApiClient _api;
  final MonaryoStore _store;
  final SharedPreferences _prefs;
  final Set<String> _consumableProductIds;
  final DateTime Function() _clock;
  final String? _appVersion;
  late final PaywallEventQueue _events;

  /// Sunucuya ulaşılamazken cihazda doğrulanan satın almaların geçici hakları.
  late final ProvisionalAccess _provisional;
  Timer? _provisionalTimer;
  Duration _provisionalDelay = _provisionalRetryDelay;
  DateTime? _lastProvisionalSync;

  /// Web ödemesi akışı; web ödemesi kullanılmıyorsa `null`.
  CheckoutController? _checkouts;

  /// Web ödemesiyle gelen son bilgi: daha eski bir yanıt bunu ezmez.
  CustomerInfo? _checkoutInfo;
  Future<void> _identityQueue = Future<void>.value();

  /// Yapılandırılan imzalı yanıt doğrulama kipi.
  final EntitlementVerificationMode entitlementVerification;

  /// Test Store kullanılıyorsa `true` (bkz. [configure]).
  final bool useTestStore;

  /// SDK gözlemci kipindeyse `true` (bkz. [configure]).
  final bool observerMode;

  /// Satın almalar web ödemesiyle (sözleşme 3.11) yapılıyorsa `true`.
  bool get usesWebCheckout => _checkouts != null;

  /// Satın almalar Amazon Appstore'dan (sözleşme 3.12) yapılıyorsa `true`.
  bool get usesAmazonAppstore => _amazon != null;

  MonaryoAmazonStore? get _amazon {
    final MonaryoStore store = _store;
    return !useTestStore && store is MonaryoAmazonStore ? store : null;
  }

  String get _storeName =>
      usesAmazonAppstore ? 'amazon' : _store.platform.storeName;

  /// Amazon, onaylanan bekleyen satın almayı uygulamaya bildirmez; bu yüzden
  /// uygulama her öne geldiğinde bekleyen makbuzlar eşitlenir.
  AppLifecycleListener? _amazonResumeListener;
  bool _syncingUnfinished = false;

  /// Bu oturumda sunucunun kalıcı olarak reddettiği Amazon makbuzları.
  final Set<String> _rejectedReceipts = <String>{};

  String _appUserId;
  bool _disposed = false;
  bool _restoreInProgress = false;
  String? _lastEmittedFingerprint;
  StreamSubscription<List<StoreTransaction>>? _transactionSubscription;

  final StreamController<CustomerInfo> _customerInfoController =
      StreamController<CustomerInfo>.broadcast();
  final Map<String, _PendingPurchase> _pendingPurchases =
      <String, _PendingPurchase>{};
  final Map<String, Future<CustomerInfo>> _inFlightSyncs =
      <String, Future<CustomerInfo>>{};

  /// Mağaza ürün kimliği → son görülen ürün bilgisi (fiyat raporu için).
  final Map<String, ProductDetails> _productsByStoreId =
      <String, ProductDetails>{};

  /// Mağaza ürün kimliği → ürünün sunulduğu teklif kimliği.
  final Map<String, String> _presentedOfferings = <String, String>{};

  /// Teklif ve paket kimliği → son `purchase_started` olayının paywall'u.
  final Map<String, _StartedPaywall> _startedPaywalls =
      <String, _StartedPaywall>{};

  /// Geçerli kullanıcı kimliği.
  String get appUserId => _appUserId;

  /// Geçerli kullanıcı anonimse `true`.
  bool get isAnonymous => _appUserId.startsWith(anonymousPrefix);

  /// Çalışılan platform.
  MonaryoPlatform get platform => _store.platform;

  /// `CustomerInfo` her değiştiğinde yeni değeri yayınlar.
  Stream<CustomerInfo> get customerInfoStream => _customerInfoController.stream;

  void _start() {
    // Önceki oturumlardan kalan paywall olaylarını gönder.
    unawaited(_events.flush());
    // Test Store kipinde gerçek mağazaya dokunulmaz.
    if (useTestStore) return;
    final CheckoutController? checkouts = _checkouts;
    if (checkouts != null) {
      // Ödemeden dönüş ya da yarım kalan oturum. Hata yalnız kaydedilir;
      // `resumeCheckout` yeniden çağrılınca görülür.
      unawaited(
        checkouts.resume().then<void>(
          (_) {},
          onError: (Object error, StackTrace stackTrace) =>
              _log('Yarım kalan web ödemesi sorulamadı', error, stackTrace),
        ),
      );
      return;
    }
    if (usesAmazonAppstore) {
      // Amazon tek dinleyici tutar: gözlemci kipinde mağaza katmanına
      // dokunulmaz ki uygulamanın kendi dinleyicisi devre dışı kalmasın.
      if (observerMode) return;
      _amazonResumeListener = AppLifecycleListener(
        onResume: () => unawaited(_syncUnfinishedTransactions()),
      );
    }
    _transactionSubscription = _store.transactions.listen(
      _onTransactions,
      onError: (Object error, StackTrace stackTrace) =>
          MonaryoLog.error('Mağaza akışı hatası', error, stackTrace),
    );
    unawaited(_syncUnfinishedTransactions());
  }

  // ---------------------------------------------------------------------------
  // CustomerInfo
  // ---------------------------------------------------------------------------

  /// Abonenin güncel bilgilerini döndürür.
  ///
  /// Önbellekteki değer 5 dakikadan yeniyse ağ isteği yapılmaz.
  /// Ağ hatasında önbellekteki değer döner; kayıt üç günden eskiyse süresi
  /// dolmuş haklar etkin sayılmaz.
  Future<CustomerInfo> getCustomerInfo({bool forceRefresh = false}) async {
    _ensureActive();
    final String id = _appUserId;
    final _CachedCustomerInfo? cached = _readCache(id);
    if (!forceRefresh &&
        cached != null &&
        _clock().difference(cached.fetchedAt) < customerInfoCacheTtl) {
      _syncProvisionalInBackground();
      return _present(id, cached.info);
    }
    try {
      // Önce bekleyen satın alma gönderilir ki yanıt onu da içersin. Ağ yoksa
      // ikinci istek de bekletmesin.
      final MonaryoException? failure = await _syncProvisional();
      if (failure?.code == MonaryoErrorCode.networkError) throw failure!;
      final MonaryoApiResponse response = await _api.getVerified(
        '/sdk/v1/subscribers/${MonaryoApiClient.encodeUserId(id)}',
      );
      final CustomerInfo info = _customerInfoFrom(response);
      _logVerification(response, 'CustomerInfo');
      // Ödeme tamamlanmadan önce yola çıkan eski yanıt güncel hakları ezmez.
      final CustomerInfo? newer = _newerCheckoutInfo(id, info);
      if (newer != null) return newer;
      await _writeCache(id, info);
      final CustomerInfo presented = _present(id, info);
      if (id == _appUserId) _emit(presented);
      return presented;
    } on MonaryoException catch (e) {
      final CustomerInfo? offline = e.isRetryable ? _offlineInfo(id) : null;
      if (offline != null) {
        MonaryoLog.info(
          'CustomerInfo çevrimdışı önbellekten döndü (${e.code})',
        );
        final CustomerInfo info = _newerCheckoutInfo(id, offline) ?? offline;
        // Süresi dolduğu için kapanan hak akış dinleyicilerine de yansır.
        if (id == _appUserId) _emit(info);
        return info;
      }
      rethrow;
    }
  }

  /// Geçerli kullanıcının cihazda saklanan son bilgisi; ağa çıkılmaz ve
  /// tazeliğine bakılmaz. Kayıt yoksa `null`.
  CustomerInfo? get cachedCustomerInfo => _offlineInfo(_appUserId);

  // ---------------------------------------------------------------------------
  // Sunucusuz satın alma (sözleşme 7.7)
  // ---------------------------------------------------------------------------

  /// Önbellekteki bilgi ve varsa geçici haklar. Sunucuya hiç ulaşılamamışsa
  /// yalnız geçici hak varken değer döner.
  CustomerInfo? _offlineInfo(String id) {
    final CustomerInfo? cached = _readCache(id)?.info;
    if (cached != null) return _provisional.apply(cached, id);
    if (_provisional.activeGrants(id).isEmpty) return null;
    return _provisional.apply(
      CustomerInfo.fromSubscriberJson(<String, dynamic>{
        'appUserId': id,
        'originalAppUserId': id,
        'requestedAt': _clock().toUtc().toIso8601String(),
        'entitlements': const <String, dynamic>{},
        'subscriptions': const <dynamic>[],
        'nonSubscriptions': const <dynamic>[],
      }),
      id,
    );
  }

  /// Sunucunun bilgisine geçerli kullanıcının geçici haklarını ekler.
  CustomerInfo _present(String id, CustomerInfo info) =>
      id == _appUserId ? _provisional.apply(info, id) : info;

  void _emitOffline(String id) {
    if (id != _appUserId) return;
    final CustomerInfo? info = _offlineInfo(id);
    if (info != null) _emit(info);
  }

  /// Geçici hakkı olan işlemleri mağazanın tamamlanmamış işlem listesinden
  /// yeniden gönderir; mağazanın artık döndürmediği işlemin hakkı kapanır.
  ///
  /// Son gönderimin hatasını döndürür; gönderilecek işlem yoksa ya da hepsi
  /// yanıtlandıysa `null`.
  Future<MonaryoException?> _syncProvisional() async {
    final String id = _appUserId;
    final List<ProvisionalGrant> grants = _provisional.activeGrants(id);
    if (grants.isEmpty || _disposed) return null;
    _lastProvisionalSync = _clock();
    final List<StoreTransaction> transactions;
    try {
      transactions = await _store.unfinishedTransactions();
    } on Object catch (e, st) {
      _log('Bekleyen işlemler okunamadı', e, st);
      return null;
    }
    MonaryoException? failure;
    for (final ProvisionalGrant grant in grants) {
      if (_disposed || id != _appUserId) break;
      final StoreTransaction? tx = transactions
          .where(
            (StoreTransaction t) => t.dedupeKey == grant.key && _isSyncable(t),
          )
          .firstOrNull;
      if (tx == null) {
        await _provisional.close(grant.key);
        _emitOffline(id);
        continue;
      }
      try {
        await _syncTransaction(tx);
      } on MonaryoException catch (e) {
        MonaryoLog.info('Geçici haklı işlem bildirilemedi (${e.code})');
        failure = e;
      }
    }
    return failure;
  }

  /// Ağın çalıştığı anlaşılınca ya da bilgi okununca çağrılır; en çok 30
  /// saniyede bir gönderir.
  void _syncProvisionalInBackground() {
    if (_provisional.activeGrants(_appUserId).isEmpty) return;
    final DateTime? last = _lastProvisionalSync;
    if (last != null && _clock().difference(last) < _provisionalRetryDelay) {
      return;
    }
    unawaited(_syncProvisional());
  }

  /// Geçici hak sürdükçe artan aralıkla yeniden gönderir; hakkın bitişini
  /// dinleyicilere de bildirir.
  void _scheduleProvisionalRetry() {
    if (_disposed || _provisionalTimer != null) return;
    if (_provisional.activeGrants(_appUserId).isEmpty) {
      _provisionalDelay = _provisionalRetryDelay;
      return;
    }
    _provisionalTimer = Timer(_provisionalDelay, () async {
      final Duration next = _provisionalDelay * 2;
      _provisionalDelay = next < _provisionalMaxRetryDelay
          ? next
          : _provisionalMaxRetryDelay;
      await _syncProvisional();
      _provisionalTimer = null;
      if (_disposed) return;
      _emitOffline(_appUserId);
      _scheduleProvisionalRetry();
    });
  }

  /// Sunucuya ulaşılamadığı için bildirilemeyen işleme geçici hak açar.
  ///
  /// İşlemin etkin geçici hakkı varsa bilgiyi, yoksa `null` döndürür.
  Future<CustomerInfo?> _openProvisional(
    StoreTransaction tx,
    String id,
    Object error,
  ) async {
    if (!_provisional.isEnabled || error is! MonaryoException) return null;
    if (id != _appUserId || _disposed) return null;
    if (_provisional.isWithdrawn(tx)) {
      if (await _provisional.close(tx.dedupeKey)) _emitOffline(id);
      return null;
    }
    if (!allowsProvisionalAccess(error)) return null;
    StoreTransaction? verified = tx;
    if (!tx.isDeviceVerified) {
      // StoreKit eklentisi `purchase()` sonucunda doğrulama durumunu bildirmez;
      // tamamlanmamış işlem listesine ise yalnız doğrulananları koyar.
      try {
        verified = (await _store.unfinishedTransactions())
            .where(
              (StoreTransaction t) =>
                  t.isDeviceVerified && t.dedupeKey == tx.dedupeKey,
            )
            .firstOrNull;
      } on Object catch (e, st) {
        _log('Bekleyen işlemler okunamadı', e, st);
        return null;
      }
      if (verified == null) return null;
    }
    final bool existed = _provisional.grant(tx.dedupeKey, id) != null;
    final bool opened = await _provisional.open(
      verified,
      id,
      _purchaseReport(tx),
    );
    if (!opened || id != _appUserId) return null;
    if (!existed) {
      _log(
        'Sunucuya ulaşılamadı; `${tx.productId}` için cihazda doğrulanan satın '
        'almayla geçici hak açıldı',
      );
    }
    final CustomerInfo? info = _offlineInfo(id);
    if (info != null) _emit(info);
    _scheduleProvisionalRetry();
    return info;
  }

  CustomerInfo? _newerCheckoutInfo(String id, CustomerInfo info) {
    final CustomerInfo? paid = _checkoutInfo;
    final DateTime? paidAt = paid?.requestedAt;
    final DateTime? requestedAt = info.requestedAt;
    if (paid == null || paid.appUserId != id) return null;
    if (paidAt == null || requestedAt == null) return null;
    return paidAt.isAfter(requestedAt) ? paid : null;
  }

  // ---------------------------------------------------------------------------
  // Offerings
  // ---------------------------------------------------------------------------

  /// Teklifleri yerel mağaza ürünleriyle eşleştirip döndürür.
  ///
  /// Mağazada bulunamayan paketler atlanır. Web ödemesinde ([usesWebCheckout])
  /// paketler sunucudan gelen web fiyatıyla ([WebProductDetails]) döner, web
  /// fiyatı olmayanlar atlanır. İstekte cihaz bölgesi
  /// (`country`) ve yapılandırmada verildiyse uygulama sürümü (`appVersion`)
  /// gönderilir. Son başarılı yanıt (paywall belgesiyle birlikte) cihazda
  /// saklanır; ağ hatası ve `429`/`5xx` durumlarında önbellekteki yanıt
  /// kullanılır.
  ///
  /// [placement] verilirse [Offerings.current], konsolda bu yerleşime atanmış
  /// tekliftir; önbellek yerleşim başınadır.
  Future<Offerings> getOfferings({String? placement}) async {
    _ensureActive();
    if (placement != null && placement.trim().isEmpty) {
      throw const MonaryoException(
        code: MonaryoErrorCode.validationFailed,
        message: 'Yerleşim anahtarı boş olamaz.',
        fields: <String, String>{'placement': 'required'},
      );
    }
    final String id = _appUserId;
    final String? country = deviceCountryCode();
    Map<String, dynamic> json;
    try {
      final MonaryoApiResponse response = await _api.getVerified(
        '/sdk/v1/offerings',
        query: <String, String>{
          'appUserId': id,
          'country': ?country,
          'appVersion': ?_appVersion,
          'placement': ?placement,
        },
      );
      _logVerification(response, 'Teklifler');
      json = response.json;
      await _writeOfferingsCache(id, placement, json);
      // Eşleme uygulamaya aittir; yalnız imzası doğrulanan yanıttan alınır.
      if (response.verification == VerificationResult.verified) {
        await _provisional.saveMap(json['productEntitlements']);
      }
      // Tüketilebilir liste doğrulaması başarısız yanıttan alınmaz; doğrulama kapalıysa bağlantıya güvenilir.
      if (response.verification != VerificationResult.failed) {
        await _saveServerConsumables(json['consumableProducts']);
      }
      _syncProvisionalInBackground();
    } on MonaryoException catch (e) {
      final Map<String, dynamic>? cached = _readOfferingsCache(id, placement);
      if (!e.isRetryable || cached == null) rethrow;
      MonaryoLog.info('Teklifler çevrimdışı önbellekten döndü (${e.code})');
      json = cached;
    }
    _webCheckoutInApp = WebCheckoutInApp.tryParse(json['webCheckout']);
    return (await _buildOfferings(
      RawOfferings.fromJson(json),
    )).withWebCheckout(_webCheckoutInApp);
  }

  /// Son tekliflerdeki uygulamadan web ödemesi ayarı (sözleşme 3.11.7).
  WebCheckoutInApp? _webCheckoutInApp;

  Future<Offerings> _buildOfferings(RawOfferings raw) async {
    final String storeName = _storeName;
    if (useTestStore) return _testStoreOfferings(raw, storeName);
    if (usesWebCheckout) return _webOfferings(raw);
    if (usesAmazonAppstore && observerMode) {
      return _unpricedAmazonOfferings(raw);
    }

    final Set<String> productIds = <String>{
      for (final RawOffering o in raw.offerings)
        for (final RawPackage p in o.packages)
          if (p.platformProductIds[storeName] case final String id
              when id.isNotEmpty)
            id,
    };
    final Map<String, ProductDetails> products = productIds.isEmpty
        ? const <String, ProductDetails>{}
        : await _guardStore(() => _store.queryProducts(productIds));

    final Map<String, Offering> all = <String, Offering>{};
    for (final RawOffering o in raw.offerings) {
      final List<Package> packages = <Package>[];
      for (final RawPackage p in o.packages) {
        final String? platformId = p.platformProductIds[storeName];
        final ProductDetails? product = platformId == null
            ? null
            : products[platformId];
        if (platformId == null || product == null) continue;
        _productsByStoreId[product.id] = product;
        packages.add(
          Package(
            identifier: p.identifier,
            offeringIdentifier: o.identifier,
            platformProductId: platformId,
            productDetails: product,
            webProduct: p.webProduct,
          ),
        );
      }
      all[o.identifier] = Offering(
        identifier: o.identifier,
        description: o.description,
        metadata: o.metadata,
        availablePackages: List<Package>.unmodifiable(packages),
        paywall: o.paywall == null ? null : OfferingPaywall.fromRaw(o.paywall!),
      );
    }
    return Offerings(
      currentOfferingId: raw.currentOfferingId,
      all: Map<String, Offering>.unmodifiable(
        linkPaywallOfferings(raw.offerings, all),
      ),
      experiment: raw.experiment,
    );
  }

  /// Test Store kipinde paketleri mağazaya sormadan fiyatsız Test Store
  /// ürünleriyle kurar.
  Offerings _testStoreOfferings(RawOfferings raw, String storeName) =>
      _offeringsWith(raw, (RawOffering o, RawPackage p) {
        final String? productId = TestStoreProductDetails.productIdFor(
          p.platformProductIds,
          preferredStore: storeName,
        );
        if (productId == null) return null;
        return Package(
          identifier: p.identifier,
          offeringIdentifier: o.identifier,
          platformProductId: productId,
          webProduct: p.webProduct,
          productDetails: TestStoreProductDetails(
            id: productId,
            subscriptionPeriod: TestStoreProductDetails.periodForPackage(
              p.identifier,
            ),
          ),
        );
      });

  /// Gözlemci kipinde Amazon'a sorulmadığından paketler fiyatsız döner.
  Offerings _unpricedAmazonOfferings(RawOfferings raw) =>
      _offeringsWith(raw, (RawOffering o, RawPackage p) {
        final String sku = p.platformProductIds[_storeName]?.trim() ?? '';
        if (sku.isEmpty) return null;
        return Package(
          identifier: p.identifier,
          offeringIdentifier: o.identifier,
          platformProductId: sku,
          webProduct: p.webProduct,
          productDetails: AmazonProductDetails(
            id: sku,
            title: sku,
            description: '',
            price: '',
            rawPrice: 0,
            currencyCode: '',
            subscriptionPeriod: TestStoreProductDetails.periodForPackage(
              p.identifier,
            ),
          ),
        );
      });

  /// Web ödemesinde paketleri sunucudan gelen web fiyatıyla kurar.
  Offerings _webOfferings(RawOfferings raw) {
    final String locale = _deviceLocale().toLanguageTag();
    return _offeringsWith(raw, (RawOffering o, RawPackage p) {
      final WebProduct? product = p.webProduct;
      if (product == null) return null;
      return Package(
        identifier: p.identifier,
        offeringIdentifier: o.identifier,
        platformProductId: product.productId,
        productDetails: webProductDetails(product, locale),
        webProduct: product,
      );
    });
  }

  /// Teklifleri [package] ile kurulan paketlerle döndürür; `null` dönen paket
  /// atlanır.
  Offerings _offeringsWith(
    RawOfferings raw,
    Package? Function(RawOffering offering, RawPackage package) package,
  ) {
    final Map<String, Offering> all = <String, Offering>{};
    for (final RawOffering o in raw.offerings) {
      final List<Package> packages = <Package>[
        for (final RawPackage p in o.packages) ?package(o, p),
      ];
      all[o.identifier] = Offering(
        identifier: o.identifier,
        description: o.description,
        metadata: o.metadata,
        availablePackages: List<Package>.unmodifiable(packages),
        paywall: o.paywall == null ? null : OfferingPaywall.fromRaw(o.paywall!),
      );
    }
    return Offerings(
      currentOfferingId: raw.currentOfferingId,
      all: Map<String, Offering>.unmodifiable(
        linkPaywallOfferings(raw.offerings, all),
      ),
      experiment: raw.experiment,
    );
  }

  // ---------------------------------------------------------------------------
  // Teklifler (sözleşme 3.8)
  // ---------------------------------------------------------------------------

  /// Geçerli kullanıcı için etkin teklifleri ve uygunluklarını döndürür
  /// (`GET /sdk/v1/offers`). [productId] verilirse yalnız o ürünün
  /// teklifleri döner.
  Future<List<StoreOffer>> getOffers({String? productId}) async {
    _ensureActive();
    final MonaryoApiResponse response = await _api.getVerified(
      '/sdk/v1/offers',
      query: <String, String>{
        'appUserId': _appUserId,
        if (productId != null && productId.isNotEmpty) 'productId': productId,
      },
    );
    _logVerification(response, 'Teklifler (offers)');
    final Object? offers = response.json['offers'];
    if (offers is! List) return const <StoreOffer>[];
    return List<StoreOffer>.unmodifiable(<StoreOffer>[
      for (final Object? o in offers)
        if (o is Map<String, dynamic>) StoreOffer.fromJson(o),
    ]);
  }

  /// Teklif kodu kullanma akışını başlatır (satın alma değildir).
  ///
  /// * iOS: App Store teklif kodu ekranı gösterilir; `null` döner. Kod
  ///   kullanıldığında işlem [customerInfoStream] ile bildirilir.
  /// * Android: [offer] üzerindeki `redemptionUrl` (yoksa `code` ile
  ///   `https://play.google.com/redeem?code=…`) döner ve [onOpenUrl]
  ///   verildiyse onunla açılır. SDK bağlantı açmaz; `url_launcher` gibi bir
  ///   paketle sistem tarayıcısında/Play'de açmak uygulamanın işidir.
  Future<Uri?> redeemOfferCode({
    StoreOffer? offer,
    ValueChanged<Uri>? onOpenUrl,
  }) async {
    _ensureActive();
    if (useTestStore) {
      throw const MonaryoException(
        code: MonaryoErrorCode.offerNotSupported,
        message: 'Test Store teklif kodlarını desteklemez.',
      );
    }
    if (usesAmazonAppstore) {
      throw const MonaryoException(
        code: MonaryoErrorCode.offerNotSupported,
        message: 'Google Play teklif kodu Amazon Appstore\'da kullanılamaz.',
      );
    }
    if (_store.platform == MonaryoPlatform.ios) {
      final MonaryoStore store = _store;
      if (store is! MonaryoOfferStore) {
        throw const MonaryoException(
          code: MonaryoErrorCode.offerNotSupported,
          message: 'Mağaza katmanı teklif kodu ekranını desteklemiyor.',
        );
      }
      await _guardStore(
        (store as MonaryoOfferStore).presentCodeRedemptionSheet,
      );
      return null;
    }
    final Uri? url = offerCodeRedemptionUri(offer);
    if (url == null) {
      throw const MonaryoException(
        code: MonaryoErrorCode.validationFailed,
        message:
            'Google Play teklif kodu için redemptionUrl ya da code içeren bir '
            'offer_code teklifi gerekli.',
        fields: <String, String>{'offer': 'required'},
      );
    }
    onOpenUrl?.call(url);
    return url;
  }

  /// Google Play teklif kodu adresi: `redemptionUrl`, yoksa
  /// `https://play.google.com/redeem?code=<code>`; ikisi de yoksa `null`.
  static Uri? offerCodeRedemptionUri(StoreOffer? offer) {
    if (offer == null) return null;
    final String? url = offer.redemptionUrl;
    if (url != null && url.isNotEmpty) {
      final Uri? parsed = Uri.tryParse(url);
      if (parsed != null && parsed.hasScheme) return parsed;
    }
    final String? code = offer.code;
    if (code == null || code.isEmpty) return null;
    return Uri.https('play.google.com', '/redeem', <String, String>{
      'code': code,
    });
  }

  /// Cihaz bölgesini ISO 3166-1 alpha-2 olarak döndürür (ör. `TR`);
  /// belirlenemezse `null`.
  static String? deviceCountryCode() {
    final String? code = _deviceLocale().countryCode?.toUpperCase();
    if (code == null || !RegExp(r'^[A-Z]{2}$').hasMatch(code)) return null;
    return code;
  }

  static ui.Locale _deviceLocale() {
    try {
      return WidgetsBinding.instance.platformDispatcher.locale;
    } on Object {
      // Flutter bağlaması başlatılmadıysa doğrudan platformdan okunur.
      return ui.PlatformDispatcher.instance.locale;
    }
  }

  /// `|` kullanıcı kimliğinde bulunamadığından anahtarlar çakışmaz.
  static String _offeringsKey(String id, String? placement) => placement == null
      ? '$_keyOfferingsPrefix$id'
      : '$_keyPlacementOfferingsPrefix$id|$placement';

  Future<void> _writeOfferingsCache(
    String id,
    String? placement,
    Map<String, dynamic> json,
  ) async {
    await _prefs.setString(_offeringsKey(id, placement), jsonEncode(json));
    if (placement == null) return;
    final String indexKey = '$_keyPlacementsPrefix$id';
    final List<String> placements = <String>[...?_prefs.getStringList(indexKey)]
      ..remove(placement)
      ..add(placement);
    while (placements.length > _maxCachedPlacements) {
      await _prefs.remove(_offeringsKey(id, placements.removeAt(0)));
    }
    await _prefs.setStringList(indexKey, placements);
  }

  Future<void> _removeOfferingsCache(String id) async {
    final String indexKey = '$_keyPlacementsPrefix$id';
    for (final String placement
        in _prefs.getStringList(indexKey) ?? const <String>[]) {
      await _prefs.remove(_offeringsKey(id, placement));
    }
    await _prefs.remove(indexKey);
    await _prefs.remove(_offeringsKey(id, null));
  }

  Map<String, dynamic>? _readOfferingsCache(String id, String? placement) {
    final String? raw = _prefs.getString(_offeringsKey(id, placement));
    if (raw == null) return null;
    try {
      final Object? decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : null;
    } on FormatException catch (e) {
      _log('Bozuk teklif önbelleği yok sayıldı', e);
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // Paywall olayları (sözleşme 3.6)
  // ---------------------------------------------------------------------------

  /// Paywall olayını kalıcı kuyruğa ekler ve arka planda gönderir.
  ///
  /// `MonaryoPaywall` bu olayları kendisi gönderir; kendi paywall'unu çizen
  /// uygulamalar da kullanabilir. [offering] üzerinde paywall yoksa olay
  /// gönderilmez. `purchaseStarted` için [packageId] zorunludur.
  /// [locale] verilmezse cihazın yerel ayarı kullanılır. Olay çıkış teklifi
  /// ekranından geliyorsa [exitOffer] `true` verilir. `paywallSurveyResponse`
  /// için [surveyOption] (anket seçeneğinin kimliği) zorunludur; öteki
  /// türlerde gönderilmez.
  Future<void> trackPaywallEvent(
    PaywallEventType type, {
    required Offering offering,
    String? packageId,
    String? locale,
    bool exitOffer = false,
    String? surveyOption,
  }) async {
    _ensureActive();
    final OfferingPaywall? paywall = offering.paywall;
    if (paywall == null) return;
    if (type == PaywallEventType.purchaseStarted &&
        (packageId == null || packageId.isEmpty)) {
      throw const MonaryoException(
        code: MonaryoErrorCode.validationFailed,
        message: 'purchase_started olayında packageId zorunludur.',
        fields: <String, String>{'packageId': 'required'},
      );
    }
    final bool surveyResponse = type == PaywallEventType.paywallSurveyResponse;
    if (surveyResponse && (surveyOption == null || surveyOption.isEmpty)) {
      throw const MonaryoException(
        code: MonaryoErrorCode.validationFailed,
        message: 'paywall_survey_response olayında surveyOption zorunludur.',
        fields: <String, String>{'surveyOption': 'required'},
      );
    }
    final DateTime now = _clock().toUtc();
    final String eventLocale = locale ?? _deviceLocale().toLanguageTag();
    if (type == PaywallEventType.purchaseStarted) {
      // İlk `await`ten önce yazılır: paywall bu çağrıyı beklemeden `purchase`
      // çağırır.
      _startedPaywalls[_startedPaywallKey(
        offering.identifier,
        packageId!,
      )] = _StartedPaywall(
        PurchaseEventContext(
          paywallId: paywall.id,
          paywallVersion: paywall.version,
          experimentId: paywall.experimentId,
          variant: paywall.variant,
          placement: paywall.placement,
          locale: eventLocale,
        ),
        now,
      );
    }
    await _events.enqueue(
      PaywallEvent(
        id: generateUuidV4(),
        type: type,
        appUserId: _appUserId,
        occurredAt: now,
        offeringId: offering.identifier,
        paywallId: paywall.id,
        paywallVersion: paywall.version,
        experimentId: paywall.experimentId,
        variant: paywall.variant,
        packageId: packageId,
        locale: eventLocale,
        // Yalnız sunucudan gelen yerleşim bildirilir: alanı tanımayan eski
        // sunucu olayı reddederdi.
        placement: paywall.placement,
        // Anket yanıtı ana paywall'undur; çıkış teklifi işareti taşımaz.
        exitOffer: exitOffer && !surveyResponse,
        surveyOption: surveyResponse ? surveyOption : null,
      ),
    );
  }

  /// Paywall metinlerindeki özel değişkenlerin (`{{custom.ad}}`) değerlerini
  /// belirler; önceki değerlerin yerine geçer.
  ///
  /// Değerler düz metin olarak yazılır, yalnız bellekte tutulur, sunucuya
  /// gönderilmez ve [logOut] ile silinir. Paywall çizilmeden önce çağırın. Adı
  /// biçime uymayan (`^[a-z][A-Za-z0-9_]{0,31}$`) ya da boş değer yok sayılır;
  /// onun yerine belgedeki varsayılan metin kullanılır.
  void setPaywallVariables(Map<String, String> variables) {
    _ensureActive();
    _paywallVariables = Map<String, String>.unmodifiable(
      sanitizePaywallVariables(variables),
    );
  }

  Map<String, String> _paywallVariables = const <String, String>{};

  /// Paywall widget'larının SDK'dan okuduğu durum.
  @internal
  late final PaywallRuntime paywallRuntime = PaywallRuntime(
    store: _PaywallPrefs(_prefs),
    clock: _clock,
    platform: _store.platform.headerValue,
    readVariables: () => _paywallVariables,
  );

  static String _startedPaywallKey(String offeringId, String packageId) =>
      '$offeringId\n$packageId';

  /// Kuyrukta bekleyen paywall ve akış olaylarını hemen göndermeyi dener.
  Future<void> flushPaywallEvents() {
    _ensureActive();
    return _events.flush();
  }

  /// Kuyrukta bekleyen (henüz gönderilemeyen) paywall olayları.
  List<PaywallEvent> get pendingPaywallEvents => _events.pending;

  /// Kuyrukta bekleyen (henüz gönderilemeyen) satın alma denemesi olayları.
  List<PurchaseEvent> get pendingPurchaseEvents =>
      _events.pendingPurchaseEvents;

  // ---------------------------------------------------------------------------
  // Karşılama akışları (sözleşme 3.13)
  // ---------------------------------------------------------------------------

  /// Uygulamanın ortamında yayında olan karşılama akışını indirir.
  ///
  /// Yanıt önbelleğe alınmaz: ağ yoksa `network_error`, akış yayında değilse
  /// `flow_not_found` koduyla [MonaryoException] fırlatır; uygulama bu durumda
  /// kendi ilk ekranıyla sürer. [flowId] konsoldaki kimliktir; biçimi geçersizse
  /// istek yapılmadan `validation_failed` fırlatılır.
  Future<MonaryoFlow> getFlow(String flowId) async {
    _ensureActive();
    if (!_flowIdPattern.hasMatch(flowId)) {
      throw const MonaryoException(
        code: MonaryoErrorCode.validationFailed,
        message:
            'Akış kimliği küçük harfle başlamalı, 2–63 karakter olmalı ve '
            'yalnız [a-z0-9-] içermeli.',
        fields: <String, String>{'flowId': 'invalid'},
      );
    }
    final MonaryoApiResponse response = await _api.getVerified(
      '/sdk/v1/flows/$flowId',
    );
    _logVerification(response, 'Akış');
    return MonaryoFlow.fromJson(Json.object(response.json, 'flow'));
  }

  /// Karşılama akışını indirir, en üstteki [Navigator] üzerinde tam ekran açar
  /// ve akış kapanınca sonucu döndürür.
  ///
  /// ```dart
  /// try {
  ///   final FlowResult result = await Monaryo.instance.presentFlow(
  ///     context,
  ///     'onboarding',
  ///     onRequestNotifications: requestNotificationPermission,
  ///     onOpenUrl: (Uri url) => launchUrl(url), // ör. url_launcher
  ///   );
  /// } on MonaryoException {
  ///   // Akış gösterilemedi; uygulama kendi ilk ekranıyla sürer.
  /// }
  /// ```
  ///
  /// İndirme sürerken ekranda bir şey gösterilmez. [getFlow] hatalarına ek
  /// olarak [context] bir [Navigator] altında değilse ya da indirme sırasında
  /// [Navigator] kaldırılırsa `presentation_unavailable` fırlatır.
  ///
  /// * [onRequestNotifications]: `requestNotifications` eyleminde çağrılır; izin
  ///   penceresini uygulama açar ve iznin verilip verilmediğini döndürür. SDK
  ///   izin istemez; verilmezse akış hemen sürer.
  /// * [onOpenUrl]: bağlantıları açar; akıştan açılan paywall'da da kullanılır.
  ///   Verilmezse Flutter web ve masaüstünde sistem tarayıcısı açılır; iOS ve
  ///   Android'de bağlantı düğmeleri dokunulamaz, bu yüzden orada verin.
  /// * [locale]: cihaz yerine kullanılacak yerel ayar.
  /// * [videoBuilder]: akıştan açılan paywall'daki videonun oynatıcısı; bkz.
  ///   `MonaryoPaywall.videoBuilder`.
  Future<FlowResult> presentFlow(
    BuildContext context,
    String flowId, {
    Future<bool> Function()? onRequestNotifications,
    ValueChanged<Uri>? onOpenUrl,
    ui.Locale? locale,
    PaywallVideoBuilder? videoBuilder,
  }) async {
    final NavigatorState? navigator = Navigator.maybeOf(
      context,
      rootNavigator: true,
    );
    if (navigator == null) {
      throw const MonaryoException(
        code: MonaryoErrorCode.presentationUnavailable,
        message: 'presentFlow, Navigator altındaki bir context ister.',
      );
    }
    final MonaryoFlow flow = await getFlow(flowId);
    if (!navigator.mounted) {
      throw const MonaryoException(
        code: MonaryoErrorCode.presentationUnavailable,
        message: 'Akış indirilirken Navigator kaldırıldı.',
      );
    }
    return pushFlowRoute(
      navigator,
      flow: flow,
      monaryo: this,
      onRequestNotifications: onRequestNotifications,
      onOpenUrl: onOpenUrl,
      locale: locale,
      videoBuilder: videoBuilder,
    );
  }

  /// Akış olayını kalıcı kuyruğa ekler ve arka planda gönderir.
  ///
  /// `MonaryoFlowView` ve [presentFlow] bu olayları kendileri gönderir; akışı
  /// kendisi çizen uygulamalar da kullanabilir. [sessionId] gösterim başına
  /// üretilen UUID v4'tür ([generateUuidV4]), [sequence] 0'dan başlar ve her
  /// olayda artar. `flowViewed` dışında [screenId], `flowAnswer` için ayrıca
  /// [questionId] ve [optionIds] zorunludur.
  Future<void> trackFlowEvent(
    FlowEventType type, {
    required MonaryoFlow flow,
    required String sessionId,
    required int sequence,
    String? screenId,
    String? questionId,
    List<String>? optionIds,
    String? locale,
  }) async {
    _ensureActive();
    final bool isAnswer = type == FlowEventType.flowAnswer;
    final Map<String, String> missing = <String, String>{
      if (type != FlowEventType.flowViewed && screenId == null)
        'screenId': 'required',
      if (isAnswer && questionId == null) 'questionId': 'required',
      if (isAnswer && optionIds == null) 'optionIds': 'required',
    };
    if (missing.isNotEmpty) {
      throw MonaryoException(
        code: MonaryoErrorCode.validationFailed,
        message:
            '${type.wireName} olayında ${missing.keys.join(', ')} zorunludur.',
        fields: missing,
      );
    }
    await _events.enqueue(
      FlowEvent(
        id: generateUuidV4(),
        type: type,
        appUserId: _appUserId,
        occurredAt: _clock().toUtc(),
        flowId: flow.id,
        flowVersion: flow.version,
        sessionId: sessionId,
        sequence: sequence,
        screenId: type == FlowEventType.flowViewed ? null : screenId,
        questionId: isAnswer ? questionId : null,
        optionIds: isAnswer ? optionIds : null,
        locale: locale ?? _deviceLocale().toLanguageTag(),
      ),
    );
  }

  /// Kuyrukta bekleyen (henüz gönderilemeyen) akış olayları.
  List<FlowEvent> get pendingFlowEvents => _events.pendingFlowEvents;

  // ---------------------------------------------------------------------------
  // Müşteri merkezi akışı (sözleşme 3.14)
  // ---------------------------------------------------------------------------

  /// `MonaryoCustomerCenter` ekranının iptal ve iade akışı için kullandığı
  /// işlemler.
  @internal
  CustomerCenterActions get customerCenterActions => _CenterActions(this);

  // ---------------------------------------------------------------------------
  // Satın alma
  // ---------------------------------------------------------------------------

  /// [package] için mağaza satın alma akışını başlatır.
  ///
  /// İşlem Monaryo'da doğrulandıktan (`200`) sonra mağazada tamamlanır ve
  /// güncel [CustomerInfo] döner. Kullanıcı iptal ederse
  /// [MonaryoPurchaseCancelled] fırlatılır.
  ///
  /// [offer] verilirse teklifle satın alınır (sözleşme 3.8):
  /// * Apple `promotional`: önce `POST /sdk/v1/offers/sign` çağrılır; imza
  ///   ve satın alma başına üretilen `appAccountToken` StoreKit'e verilir.
  /// * Apple `winBack`: StoreKit 2 win-back teklifi (iOS 18+).
  /// * Google `developerOffer`: paketin temel planındaki teklifin
  ///   `offerToken` değeriyle.
  /// * `offerCode` satın alma değildir; [redeemOfferCode] kullanılır.
  ///
  /// `useTestStore` iken mağaza çağrılmaz; satın alma
  /// `POST /sdk/v1/test-store/purchases` ile yazılır.
  ///
  /// **Web ödemesi** (Flutter web ve masaüstü, bkz. [usesWebCheckout]): ödeme
  /// oturumu açılır ve sağlayıcının sayfasına gidilir. Sonuç her zaman
  /// sunucudan doğrulanır; aynı ödeme için açık oturum varsa yenisi açılmaz.
  /// [options] yalnız burada kullanılır.
  /// * Web, [CheckoutMode.redirect]: sayfadan ayrılınır; dönüşte sonucu
  ///   [resumeCheckout] verir. Kullanıcı "geri" ile dönerse
  ///   [MonaryoPurchaseCancelled] fırlatılır.
  /// * Web, [CheckoutMode.popup]: sonuç burada beklenir. Yöntemi doğrudan
  ///   dokunma işleyicisinde, öncesinde `await` olmadan çağırın; yoksa tarayıcı
  ///   pencereyi engeller (o durumda aynı sekmede sürülür).
  /// * Masaüstü: sistem tarayıcısı açılır, sonuç burada beklenir ve
  ///   [CheckoutCancellation] ile iptal edilir.
  ///
  /// Web ödemesinin hataları: paketin web fiyatı yoksa `store_not_available`,
  /// vazgeçilirse ya da oturumun süresi dolarsa [MonaryoPurchaseCancelled],
  /// ödeme 10 dakikada sonuçlanmazsa `payment_pending`, başarısızsa
  /// `store_error`, başka bir ödeme sürüyorsa `purchase_in_progress`; sunucudan
  /// `buyer_required`, `already_subscribed`, `return_url_not_allowed`,
  /// `web_payments_not_configured`. Kupon için [PurchaseOptions.couponCode]
  /// verilir; uygulanamazsa oturum açılmaz ve sunucunun `coupon_…` kodu
  /// fırlatılır.
  Future<CustomerInfo> purchase(
    Package package, {
    StoreOffer? offer,
    PurchaseOptions options = const PurchaseOptions(),
  }) async {
    _ensureActive();
    _requirePurchasesEnabled();
    final CheckoutController? checkouts = _checkouts;
    if (checkouts != null) {
      if (offer != null) {
        throw const MonaryoException(
          code: MonaryoErrorCode.offerNotSupported,
          message: 'Web ödemesi mağaza tekliflerini desteklemez.',
        );
      }
      // Web ödemesinin olaylarını, sonucu dönüşte de okuyabildiği için ödeme
      // akışı bildirir.
      return checkouts.purchase(
        package,
        options,
        context: _purchaseContext(package),
      );
    }
    if (useTestStore) {
      if (offer != null) {
        throw const MonaryoException(
          code: MonaryoErrorCode.offerNotSupported,
          message: 'Test Store teklifli satın almayı desteklemez.',
        );
      }
      return _reported(package, () => _purchaseInTestStore(package));
    }
    return _reported(package, () async {
      final StoreOfferPurchase? offerPurchase = offer == null
          ? null
          : await _prepareOffer(package, offer);
      final MonaryoStore store = _store;
      final bool consumable = _isConsumable(
        package.productDetails.id,
        package.platformProductId,
      );
      return _buyFromStore(
        _PendingPurchase(package),
        () => offerPurchase == null
            ? store.buy(package.productDetails, consumable: consumable)
            : (store as MonaryoOfferStore).buyWithOffer(
                package.productDetails,
                offer: offerPurchase,
                consumable: consumable,
              ),
      );
    });
  }

  // ---------------------------------------------------------------------------
  // Satın alma denemesi olayları (sözleşme 3.6.1)
  // ---------------------------------------------------------------------------

  /// Satın alma denemesini çalıştırır ve sonucunu olay olarak kuyruğa ekler.
  /// Çağıranın gördüğü sonuç ya da hata değişmez.
  Future<CustomerInfo> _reported(
    Package package,
    Future<CustomerInfo> Function() attempt,
  ) async {
    final String id = _appUserId;
    final PurchaseEventContext context = _purchaseContext(package);
    final String storeProductId = package.productDetails.id;
    final String productId = useTestStore
        ? package.platformProductId.split(':').first
        : storeProductId;
    try {
      final CustomerInfo info = await attempt();
      if (_provisional
          .activeGrants(id)
          .any((ProvisionalGrant g) => g.productId == storeProductId)) {
        // Satın alma ancak sunucu doğrulayınca tamamlanmış sayılır; olay o
        // zaman bu bağlamla yazılır.
        await _rememberPendingPurchase(storeProductId, id, productId, context);
        return info;
      }
      await _forgetPendingPurchase(storeProductId);
      await _trackPurchaseEvent(
        PurchaseEventType.purchaseCompleted,
        appUserId: id,
        store: _eventStore,
        productId: productId,
        context: context,
      );
      return info;
    } on MonaryoException catch (e) {
      final PurchaseEventType? type = purchaseOutcomeOf(e);
      if (type != null) {
        if (type == PurchaseEventType.purchasePending && !useTestStore) {
          await _rememberPendingPurchase(
            storeProductId,
            id,
            productId,
            context,
          );
        }
        await _trackPurchaseEvent(
          type,
          appUserId: id,
          store: _eventStore,
          productId: productId,
          error: e,
          context: context,
        );
      }
      rethrow;
    }
  }

  /// Olaylardaki mağaza adı; web ödemesinde sağlayıcı ödeme akışından gelir.
  String? get _eventStore {
    if (useTestStore) return 'test';
    if (usesAmazonAppstore) return 'amazon';
    return switch (_store.platform) {
      MonaryoPlatform.ios => 'apple',
      MonaryoPlatform.android => 'google',
      _ => null,
    };
  }

  /// Paketin olay bağlamı. Paywall bilgisi yalnız aynı paket için az önce
  /// `purchase_started` bildirildiyse eklenir ve bir kez kullanılır.
  PurchaseEventContext _purchaseContext(Package package) {
    final _StartedPaywall? started = _startedPaywalls.remove(
      _startedPaywallKey(package.offeringIdentifier, package.identifier),
    );
    final PurchaseEventContext? paywall =
        started != null &&
            _clock().toUtc().difference(started.at).abs() <= _startedPaywallTtl
        ? started.context
        : null;
    return PurchaseEventContext(
      offeringId: package.offeringIdentifier.isEmpty
          ? null
          : package.offeringIdentifier,
      packageId: package.identifier.isEmpty ? null : package.identifier,
      paywallId: paywall?.paywallId,
      paywallVersion: paywall?.paywallVersion,
      experimentId: paywall?.experimentId,
      variant: paywall?.variant,
      placement: paywall?.placement,
      locale: paywall?.locale ?? _deviceLocale().toLanguageTag(),
    );
  }

  /// Olayı kuyruğa ekler. Gözlemci kipinde ve mağaza adı bilinmiyorsa olay
  /// gönderilmez; kuyruk hatası yalnız günlüğe yazılır.
  Future<void> _trackPurchaseEvent(
    PurchaseEventType type, {
    required String appUserId,
    required String? store,
    String? productId,
    MonaryoException? error,
    PurchaseEventContext context = const PurchaseEventContext(),
  }) async {
    if (observerMode || _disposed) return;
    if (store == null || !PurchaseEvent.stores.contains(store)) return;
    final bool hasProduct =
        productId != null && productId.isNotEmpty && productId.length <= 255;
    if (!type.isRestore && !hasProduct) return;
    try {
      await _events.enqueue(
        PurchaseEvent(
          id: generateUuidV4(),
          type: type,
          appUserId: appUserId,
          occurredAt: _clock().toUtc(),
          store: store,
          productId: type.isRestore ? null : productId,
          errorCode: type.isFailure
              ? (error == null
                    ? MonaryoFailureReason.storeProblem
                    : purchaseErrorCodeOf(error))
              : null,
          storeCode: type.isFailure
              ? sanitizeStoreCode(error?.storeCode)
              : null,
          context: context,
        ),
      );
      MonaryoLog.debug('${type.wireName} olayı kuyruğa alındı');
    } on Object catch (e, st) {
      MonaryoLog.warn(
        'Satın alma olayı kaydedilemedi (${type.wireName})',
        e,
        st,
      );
    }
  }

  Map<String, dynamic> _readPendingPurchases() {
    final String? raw = _prefs.getString(_keyPendingPurchases);
    if (raw == null) return <String, dynamic>{};
    try {
      final Object? decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};
    } on FormatException {
      return <String, dynamic>{};
    }
  }

  Future<void> _writePendingPurchases(Map<String, dynamic> records) async {
    if (records.isEmpty) {
      await _prefs.remove(_keyPendingPurchases);
    } else {
      await _prefs.setString(_keyPendingPurchases, jsonEncode(records));
    }
  }

  /// Onay bekleyen satın almanın bağlamını saklar: ödeme sonradan (uygulama
  /// kapandıktan sonra bile) onaylanınca `purchase_completed` gönderilir.
  Future<void> _rememberPendingPurchase(
    String storeProductId,
    String appUserId,
    String productId,
    PurchaseEventContext context,
  ) async {
    if (observerMode) return;
    try {
      final Map<String, dynamic> records = _readPendingPurchases()
        ..remove(storeProductId);
      records[storeProductId] = <String, Object>{
        'appUserId': appUserId,
        'productId': productId,
        ...context.toJson(),
      };
      while (records.length > _maxPendingPurchases) {
        records.remove(records.keys.first);
      }
      await _writePendingPurchases(records);
    } on Object catch (e, st) {
      MonaryoLog.warn('Bekleyen satın alma kaydedilemedi', e, st);
    }
  }

  Future<void> _forgetPendingPurchase(String storeProductId) async {
    try {
      final Map<String, dynamic> records = _readPendingPurchases();
      if (records.remove(storeProductId) == null) return;
      await _writePendingPurchases(records);
    } on Object catch (e, st) {
      MonaryoLog.warn('Bekleyen satın alma kaydı silinemedi', e, st);
    }
  }

  /// Daha önce `purchase_pending` bildirilen ya da geçici hak açan ürünün
  /// işlemi doğrulandı; [error] verilirse sunucu işlemi reddetti.
  Future<void> _completePendingPurchase(
    String storeProductId, [
    MonaryoException? error,
  ]) async {
    // Süren bir satın alma varsa sonucu onun olayı bildirir.
    if (observerMode || _pendingPurchases.containsKey(storeProductId)) return;
    final Object? record = _readPendingPurchases()[storeProductId];
    if (record is! Map) return;
    await _forgetPendingPurchase(storeProductId);
    final Object? appUserId = record['appUserId'];
    final Object? productId = record['productId'];
    if (appUserId is! String || productId is! String) return;
    await _trackPurchaseEvent(
      error == null
          ? PurchaseEventType.purchaseCompleted
          : PurchaseEventType.purchaseFailed,
      appUserId: appUserId,
      store: _eventStore,
      productId: productId,
      error: error,
      context: PurchaseEventContext.fromJson(record),
    );
  }

  /// Mağaza akışını başlatır ve doğrulanan sonucu bekler.
  Future<CustomerInfo> _buyFromStore(
    _PendingPurchase pending,
    Future<void> Function() start,
  ) async {
    final Package package = pending.package;
    final String storeProductId = package.productDetails.id;
    if (_pendingPurchases.containsKey(storeProductId)) {
      throw MonaryoException(
        code: MonaryoErrorCode.purchaseInProgress,
        message: '`$storeProductId` için satın alma zaten sürüyor.',
      );
    }
    _pendingPurchases[storeProductId] = pending;
    _productsByStoreId[storeProductId] = package.productDetails;
    _presentedOfferings[storeProductId] = package.offeringIdentifier;
    final Object store = _store;
    // Kimlik her satın almadan önce verilir: `logIn` sonrasındaki satın alma
    // yeni kimliğin özetini taşır (sözleşme 7.6).
    if (store is MonaryoAccountStore) store.bindAppUserId(_appUserId);
    try {
      await _guardStore(start);
      return await pending.completer.future;
    } finally {
      if (identical(_pendingPurchases[storeProductId], pending)) {
        _pendingPurchases.remove(storeProductId);
      }
    }
  }

  /// Etkin aboneliği [package] planına geçirir (yükseltme ya da düşürme).
  ///
  /// * Android: eski satın alma jetonu cihazdan otomatik bulunur ve
  ///   [replacementMode] ile Play'e bildirilir; sunucu eski aboneliği kapatır,
  ///   haklar çakışmaz. [SubscriptionReplacementMode.deferred] değişimde yeni
  ///   plan dönem sonunda başlar: dönen [CustomerInfo] o ana dek eski ürünü
  ///   gösterir. Birden fazla etkin abonelik varsa [oldProductId] verin.
  /// * iOS: değişimi App Store yönetir. Aynı abonelik grubunda yükseltme
  ///   hemen, düşürme dönem sonunda geçerli olur; farklı gruplarda iki abonelik
  ///   birlikte sürer. Son iki değer yok sayılır ve çağrı [purchase] ile aynı
  ///   akışı başlatır.
  /// * Amazon Appstore: Amazon yalnız hemen
  ///   ([SubscriptionReplacementMode.automatic]) ve dönem sonunda
  ///   ([SubscriptionReplacementMode.deferred]) değişimi tanır, öteki kipler
  ///   `validation_failed` verir. Amazon bu özelliği seçilmiş iş ortaklarına
  ///   açar; açık değilse `store_not_available` döner.
  /// * Test Store: olağan test satın alması yapılır.
  /// * Web ödemesi: `unsupported_platform`; plan, ödeme sağlayıcısının yönetim
  ///   sayfasından değiştirilir.
  ///
  /// Değiştirilecek Play aboneliği yoksa `no_active_subscription`, paket
  /// abonelik değilse ya da [oldProductId] gerekliyken verilmediyse
  /// `validation_failed` fırlatır.
  Future<CustomerInfo> changeSubscription(
    Package package, {
    SubscriptionReplacementMode replacementMode =
        SubscriptionReplacementMode.automatic,
    String? oldProductId,
  }) async {
    _ensureActive();
    _requirePurchasesEnabled();
    if (usesWebCheckout) {
      throw const MonaryoException(
        code: MonaryoErrorCode.unsupportedPlatform,
        message:
            'Web ödemesinde plan, ödeme sağlayıcısının abonelik yönetim '
            'sayfasından değiştirilir.',
      );
    }
    if (useTestStore || _store.platform != MonaryoPlatform.android) {
      return purchase(package);
    }
    final MonaryoAmazonStore? amazon = _amazon;
    if (amazon != null) {
      return _reported(
        package,
        () => _changeAmazonSubscription(
          amazon,
          package,
          replacementMode,
          oldProductId,
        ),
      );
    }
    final MonaryoStore store = _store;
    if (store is! MonaryoReplacementStore) {
      throw const MonaryoException(
        code: MonaryoErrorCode.unsupportedPlatform,
        message: 'Mağaza katmanı plan değişimini desteklemiyor.',
      );
    }
    return _reported(package, () async {
      final StoreTransaction old = await _findReplacedSubscription(
        oldProductId?.split(':').first,
      );
      return _buyFromStore(
        _PendingPurchase(package, replaced: old),
        () => (store as MonaryoReplacementStore).replaceSubscription(
          package.productDetails,
          oldSubscription: old,
          mode: replacementMode,
        ),
      );
    });
  }

  Future<CustomerInfo> _changeAmazonSubscription(
    MonaryoAmazonStore store,
    Package package,
    SubscriptionReplacementMode mode,
    String? oldProductId,
  ) async {
    final bool immediate = switch (mode) {
      SubscriptionReplacementMode.automatic => true,
      SubscriptionReplacementMode.deferred => false,
      _ => throw MonaryoException(
        code: MonaryoErrorCode.validationFailed,
        message:
            'Amazon Appstore `${mode.name}` değişim kipini desteklemez; '
            'automatic ya da deferred kullanın.',
        fields: const <String, String>{'replacementMode': 'not_supported'},
      ),
    };
    final bool hasActive = (await _guardStore(store.restore)).any(
      (StoreTransaction tx) =>
          tx.isSubscription &&
          _isSyncable(tx) &&
          (oldProductId == null || tx.productId == oldProductId),
    );
    if (!hasActive) {
      throw const MonaryoException(
        code: MonaryoErrorCode.noActiveSubscription,
        message:
            'Değiştirilecek etkin Amazon aboneliği yok; purchase kullanın.',
      );
    }
    final _PendingPurchase pending = _PendingPurchase(package);
    return _buyFromStore(pending, () async {
      final AmazonSubscriptionChange change = await store.modifySubscription(
        package.productDetails,
        immediate: immediate,
      );
      // Kapanan eski makbuz önce bildirilir ki haklar çakışmasın.
      for (final StoreTransaction tx in change.ended) {
        try {
          await _syncTransaction(tx);
        } on MonaryoException catch (e, st) {
          _log('Kapanan Amazon makbuzu bildirilemedi', e, st);
        }
      }
      _presentedOfferings[change.current.productId] =
          package.offeringIdentifier;
      pending.succeed(await _syncTransaction(change.current));
    });
  }

  Future<StoreTransaction> _findReplacedSubscription(
    String? oldProductId,
  ) async {
    final List<StoreTransaction> active = <StoreTransaction>[
      for (final StoreTransaction tx in await _guardStore(_store.restore))
        if (tx.isSubscription && _isSyncable(tx)) tx,
    ];
    final List<StoreTransaction> candidates = oldProductId == null
        ? active
        : active
              .where((StoreTransaction tx) => tx.productId == oldProductId)
              .toList();
    if (candidates.isEmpty) {
      throw const MonaryoException(
        code: MonaryoErrorCode.noActiveSubscription,
        message: 'Değiştirilecek etkin Play aboneliği yok; purchase kullanın.',
      );
    }
    if (candidates.length > 1) {
      throw MonaryoException(
        code: MonaryoErrorCode.validationFailed,
        message:
            'Birden fazla etkin abonelik var '
            '(${active.map((StoreTransaction tx) => tx.productId).join(', ')}); '
            'oldProductId verin.',
        fields: const <String, String>{'oldProductId': 'required'},
      );
    }
    return candidates.single;
  }

  void _requirePurchasesEnabled() {
    if (observerMode) throw observerModeActive;
  }

  /// Gözlemci kipinde satın alma başlatan çağrıların hatası.
  static const MonaryoException observerModeActive = MonaryoException(
    code: MonaryoErrorCode.observerModeEnabled,
    message:
        'SDK gözlemci kipinde (observerMode: true). Satın almayı kendi '
        'kodunuzla yapıp recordPurchase ile bildirin.',
  );

  /// Gözlemci kipinde uygulamanın kendi satın almasını Monaryo'ya bildirir.
  ///
  /// İşlemi bitirme, onaylama (acknowledge) ve tüketme uygulamada kalır;
  /// tüketilebilir ürünü bu çağrı başarıyla döndükten sonra bitirin ya da
  /// tüketin. `in_app_purchase` ile yapılan satın almalar kendiliğinden
  /// bildirildiğinden bu çağrı öteki satın alma kitaplıkları içindir.
  ///
  /// * iOS: [transactionId] zorunludur (StoreKit işlem kimliği). Kimlik
  ///   bulunamazsa ürünün cihazdaki geçerli işlemi kullanılır; o da yoksa
  ///   `transaction_not_found`.
  /// * Android: [purchaseToken] zorunludur. [isSubscription] verilmezse
  ///   cihazdaki satın almalardan bulunur.
  /// * [presentedOfferingId]: satın almanın yapıldığı teklif (raporlama için).
  ///
  /// SDK gözlemci kipinde değilse `observer_mode_required` fırlatır; web
  /// ödemesini Monaryo kendisi kaydettiğinden orada `unsupported_platform`.
  Future<CustomerInfo> recordPurchase({
    required String productId,
    String? transactionId,
    String? purchaseToken,
    bool? isSubscription,
    String? presentedOfferingId,
  }) async {
    _ensureActive();
    if (usesWebCheckout) {
      throw const MonaryoException(
        code: MonaryoErrorCode.unsupportedPlatform,
        message:
            'recordPurchase web ödemesinde kullanılmaz; ödemeyi Monaryo '
            'kendisi kaydeder.',
      );
    }
    if (!observerMode) {
      throw const MonaryoException(
        code: MonaryoErrorCode.observerModeRequired,
        message:
            'recordPurchase yalnız gözlemci kipinde çağrılır: '
            'configure(observerMode: true).',
      );
    }
    if (usesAmazonAppstore) {
      throw const MonaryoException(
        code: MonaryoErrorCode.validationFailed,
        message:
            'SDK Amazon Appstore ile yapılandırıldı; satın almayı '
            'recordAmazonPurchase ile bildirin.',
        fields: <String, String>{'store': 'amazon'},
      );
    }
    final bool isAndroid = _store.platform == MonaryoPlatform.android;
    final String? identifier = isAndroid ? purchaseToken : transactionId;
    final Map<String, String> missing = <String, String>{
      if (productId.trim().isEmpty) 'productId': 'required',
      if (identifier == null || identifier.trim().isEmpty)
        isAndroid ? 'purchaseToken' : 'transactionId': 'required',
    };
    if (missing.isNotEmpty) {
      throw MonaryoException(
        code: MonaryoErrorCode.validationFailed,
        message: 'recordPurchase için eksik değer: ${missing.keys.join(', ')}.',
        fields: missing,
      );
    }
    final String storeProductId = productId.split(':').first;
    final StoreTransaction tx = isAndroid
        ? StoreTransaction(
            productId: storeProductId,
            status: StoreTransactionStatus.purchased,
            purchaseToken: identifier,
            isSubscription:
                isSubscription ?? await _isSubscriptionToken(identifier!),
          )
        : await _findAppleTransaction(identifier!, storeProductId);
    if (presentedOfferingId != null) {
      _presentedOfferings[tx.productId] = presentedOfferingId;
    }
    return _syncTransaction(tx);
  }

  /// Gözlemci kipinde uygulamanın Amazon Appstore SDK ile yaptığı satın almayı
  /// bildirir (sözleşme 3.12). `notifyFulfillment` uygulamada kalır; onu bu
  /// çağrı başarıyla döndükten sonra yapın.
  ///
  /// * [receiptId]: `Receipt.getReceiptId()`.
  /// * [amazonUserId]: aynı yanıttaki `UserData.getUserId()`.
  /// * [priceMicros] (birim × 1.000.000) ve [currency] (ISO 4217) birlikte
  ///   verilir; verilmezse satış raporlara tutarsız girer.
  /// * [presentedOfferingId]: satın almanın yapıldığı teklif.
  ///
  /// SDK gözlemci kipinde değilse `observer_mode_required`, Amazon dışında bir
  /// mağazayla yapılandırıldıysa `unsupported_platform`, değerler eksikse
  /// `validation_failed` fırlatır.
  Future<CustomerInfo> recordAmazonPurchase({
    required String receiptId,
    required String amazonUserId,
    int? priceMicros,
    String? currency,
    String? presentedOfferingId,
  }) async {
    _ensureActive();
    if (!usesAmazonAppstore) {
      throw const MonaryoException(
        code: MonaryoErrorCode.unsupportedPlatform,
        message:
            'recordAmazonPurchase yalnız configure(store: AmazonAppstore()) '
            'ile, Android\'de kullanılır.',
      );
    }
    if (!observerMode) {
      throw const MonaryoException(
        code: MonaryoErrorCode.observerModeRequired,
        message:
            'recordAmazonPurchase yalnız gözlemci kipinde çağrılır: '
            'configure(observerMode: true).',
      );
    }
    final Map<String, String> invalid = <String, String>{
      if (receiptId.trim().isEmpty) 'receiptId': 'required',
      if (amazonUserId.trim().isEmpty) 'amazonUserId': 'required',
      if (priceMicros == null && currency != null) 'priceMicros': 'required',
      if (priceMicros != null && priceMicros < 0)
        'priceMicros': 'invalid_value',
      if (currency == null && priceMicros != null) 'currency': 'required',
      if (currency != null && !RegExp(r'^[A-Z]{3}$').hasMatch(currency))
        'currency': 'invalid_value',
    };
    if (invalid.isNotEmpty) {
      throw MonaryoException(
        code: MonaryoErrorCode.validationFailed,
        message:
            'recordAmazonPurchase için geçersiz değer: '
            '${invalid.keys.join(', ')}.',
        fields: invalid,
      );
    }
    return _postPurchase(<String, dynamic>{
      'appUserId': _appUserId,
      'store': _storeName,
      'receiptId': receiptId,
      'amazonUserId': amazonUserId,
      'priceMicros': ?priceMicros,
      'currency': ?currency,
      'presentedOfferingId': ?presentedOfferingId,
    });
  }

  Future<bool> _isSubscriptionToken(String purchaseToken) async =>
      (await _guardStore(_store.unfinishedTransactions)).any(
        (StoreTransaction tx) =>
            tx.purchaseToken == purchaseToken && tx.isSubscription,
      );

  /// İşlem imzası (JWS) için cihazdaki bitirilmemiş işlemlere, sonra geçerli
  /// haklara bakılır; bitirilen tüketilebilir ürünler ikisinde de yer almaz.
  Future<StoreTransaction> _findAppleTransaction(
    String transactionId,
    String productId,
  ) async {
    bool matches(StoreTransaction tx) => tx.transactionId == transactionId;
    final List<StoreTransaction> unfinished = await _guardStore(
      _store.unfinishedTransactions,
    );
    final StoreTransaction? exact = unfinished.where(matches).firstOrNull;
    if (exact != null) return exact;
    _restoreInProgress = true;
    final List<StoreTransaction> owned;
    try {
      owned = await _guardStore(_store.restore);
    } finally {
      _restoreInProgress = false;
    }
    return owned.where(matches).firstOrNull ??
        <StoreTransaction>[...owned, ...unfinished]
            .where((StoreTransaction tx) => tx.productId == productId)
            .firstOrNull ??
        (throw MonaryoException(
          code: MonaryoErrorCode.transactionNotFound,
          message:
              '`$transactionId` işlemi cihazda bulunamadı. Tüketilebilir '
              'ürünü bildirmeden önce bitirmeyin.',
        ));
  }

  /// Web ödemesinden dönüşün ya da yarım kalan ödemenin sonucunu verir
  /// (sözleşme 3.11.6).
  ///
  /// [configure] sırasında kendiliğinden başlar; bu çağrı aynı sonucu döndürür.
  /// Dönüş adresindeki `monaryo_checkout` parametresi ödeme kanıtı değildir:
  /// durum sunucudan sorulur ve kesinleşince parametre adres çubuğundan
  /// kaldırılır. Ödeme yoksa ya da web ödemesi kullanılmıyorsa `null` döner.
  /// Ödemeden dönülmediyse yarım kalan oturumun durumu bir kez sorulur
  /// ([ResumeCheckoutStatus.pending] olabilir).
  Future<ResumeCheckoutResult?> resumeCheckout() async {
    _ensureActive();
    return _checkouts?.resume();
  }

  /// Ödemesi tamamlanan abonenin bilgisini işler.
  Future<CustomerInfo> _acceptCheckout(CustomerInfo info) async {
    if (info.appUserId != _appUserId) {
      // Ödeme sürerken kimlik değişti: başka abonenin verisi önbelleğe
      // yazılmaz, geçerli kimliğin hakları okunur.
      return getCustomerInfo(forceRefresh: true);
    }
    _checkoutInfo = info;
    await _writeCache(info.appUserId, info);
    if (info.appUserId == _appUserId) _emit(info);
    return info;
  }

  /// Web ödemesi oturumu açılırken kimliğin değişmemesi için işleri sıralar;
  /// web ödemesi kullanılmıyorsa [task] doğrudan çalışır.
  Future<T> _exclusive<T>(Future<T> Function() task) {
    if (_checkouts == null) return task();
    final Future<T> run = _identityQueue.then((_) => task());
    _identityQueue = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  /// Teklifi doğrular ve mağazaya iletilecek bilgileri hazırlar.
  Future<StoreOfferPurchase> _prepareOffer(
    Package package,
    StoreOffer offer,
  ) async {
    final MonaryoPlatform platform = _store.platform;
    if (_store is! MonaryoOfferStore) {
      throw const MonaryoException(
        code: MonaryoErrorCode.offerNotSupported,
        message: 'Mağaza katmanı teklifli satın almayı desteklemiyor.',
      );
    }
    if (offer.kind == StoreOfferKind.offerCode) {
      throw const MonaryoException(
        code: MonaryoErrorCode.validationFailed,
        message:
            'Teklif kodları satın alma değildir; redeemOfferCode kullanın.',
        fields: <String, String>{'offer': 'offer_code'},
      );
    }
    final bool supportedKind = switch ((platform, offer.kind)) {
      (MonaryoPlatform.ios, StoreOfferKind.promotional) => true,
      (MonaryoPlatform.ios, StoreOfferKind.winBack) => true,
      (MonaryoPlatform.android, StoreOfferKind.developerOffer) => true,
      _ => false,
    };
    if (offer.store.name != platform.storeName || !supportedKind) {
      throw MonaryoException(
        code: MonaryoErrorCode.offerNotSupported,
        message:
            '`${offer.store.name}/${offer.rawKind}` teklifi bu platformda '
            '(${platform.storeName}) kullanılamaz.',
      );
    }
    final String productId = package.platformProductId.split(':').first;
    if (offer.productId != productId) {
      throw MonaryoException(
        code: MonaryoErrorCode.validationFailed,
        message:
            'Teklif `${offer.productId}` ürününe ait; paket `$productId` '
            'ürününü satıyor.',
        fields: const <String, String>{'offer': 'product_mismatch'},
      );
    }
    if (offer.kind != StoreOfferKind.promotional) {
      return StoreOfferPurchase(
        kind: offer.kind,
        offerIdentifier: offer.offerIdentifier,
        platformProductId: package.platformProductId,
      );
    }
    // İmza her satın almada yeniden istenir ve önbelleğe alınmaz.
    final String appAccountToken = _uuid.v4().toLowerCase();
    final MonaryoApiResponse response = await _api
        .postVerified('/sdk/v1/offers/sign', <String, dynamic>{
          'appUserId': _appUserId,
          'productId': offer.productId,
          'offerIdentifier': offer.offerIdentifier,
          'appAccountToken': appAccountToken,
        });
    _logVerification(response, 'Teklif imzası');
    return StoreOfferPurchase(
      kind: offer.kind,
      offerIdentifier: offer.offerIdentifier,
      platformProductId: package.platformProductId,
      appAccountToken: appAccountToken,
      signature: PromotionalOfferSignature.fromJson(response.json),
    );
  }

  /// Test Store satın alması (sözleşme 3.9.1).
  Future<CustomerInfo> _purchaseInTestStore(Package package) async {
    final String id = _appUserId;
    final String productId = package.platformProductId.split(':').first;
    final String? period = TestStoreProductDetails.periodForPackage(
      package.identifier,
    );
    final MonaryoApiResponse response = await _api
        .postVerified('/sdk/v1/test-store/purchases', <String, dynamic>{
          'appUserId': id,
          'productId': productId,
          'period': ?period,
          'presentedOfferingId': package.offeringIdentifier,
        });
    _logVerification(response, 'Test Store satın alması');
    final CustomerInfo info = _customerInfoFrom(response);
    await _writeCache(id, info);
    if (id == _appUserId) _emit(info);
    return info;
  }

  /// Cihazdaki geçerli işlemleri Monaryo'ya gönderir ve son
  /// [CustomerInfo]'yu döndürür.
  ///
  /// `useTestStore` iken ve web ödemesinde işlemler sunucuda olduğundan
  /// [CustomerInfo] sunucudan zorla yenilenir.
  ///
  /// Sonuç `restore_completed` ya da `restore_failed` olayıyla bildirilir
  /// (sözleşme 3.6.1); web ödemesinde sağlayıcı bilinmediği için ve gözlemci
  /// kipinde olay gönderilmez.
  Future<CustomerInfo> restorePurchases() async {
    _ensureActive();
    if (usesWebCheckout) return getCustomerInfo(forceRefresh: true);
    if (!useTestStore && usesAmazonAppstore && observerMode) {
      throw const MonaryoException(
        code: MonaryoErrorCode.observerModeEnabled,
        message:
            'Gözlemci kipinde SDK Amazon\'u sorgulamaz; getPurchaseUpdates '
            'sonucundaki her makbuzu recordAmazonPurchase ile bildirin.',
      );
    }
    final String id = _appUserId;
    final PurchaseEventContext context = PurchaseEventContext(
      locale: _deviceLocale().toLanguageTag(),
    );
    try {
      final CustomerInfo info = useTestStore
          ? await getCustomerInfo(forceRefresh: true)
          : await _restoreFromStore();
      await _trackPurchaseEvent(
        PurchaseEventType.restoreCompleted,
        appUserId: id,
        store: _eventStore,
        context: context,
      );
      return info;
    } on MonaryoException catch (e) {
      await _trackPurchaseEvent(
        PurchaseEventType.restoreFailed,
        appUserId: id,
        store: _eventStore,
        error: e,
        context: context,
      );
      rethrow;
    }
  }

  Future<CustomerInfo> _restoreFromStore() async {
    _restoreInProgress = true;
    CustomerInfo? latest;
    final List<Object> errors = <Object>[];
    int attempted = 0;
    try {
      final List<StoreTransaction> transactions = await _guardStore(
        _store.restore,
      );
      for (final StoreTransaction tx in transactions) {
        if (!_isSyncable(tx)) continue;
        attempted++;
        try {
          latest = await _syncTransaction(tx);
        } on Object catch (e) {
          errors.add(e);
        }
      }
      // Akıştan gelmiş ve hâlâ süren eşitlemeleri de bekle.
      for (final Future<CustomerInfo> f in _inFlightSyncs.values.toList()) {
        try {
          latest = await f;
        } on Object catch (e) {
          errors.add(e);
        }
      }
    } finally {
      _restoreInProgress = false;
    }
    if (attempted > 0 && errors.length >= attempted && latest == null) {
      throw errors.first;
    }
    for (final Object e in errors) {
      _log('Geri yüklenen bir işlem doğrulanamadı', e);
    }
    return latest ?? await getCustomerInfo(forceRefresh: true);
  }

  /// Cihazdaki geçerli bütün satın almaları Monaryo'ya bildirir. Gözlemci
  /// kipinde işlemler bitirilmez, onaylanmaz ve tüketilmez; Monaryo'yu
  /// eklediğiniz sürümün ilk açılışında bir kez çağırarak var olan aboneleri
  /// aktarın. [restorePurchases] ile aynı işi yapar. Amazon'da gözlemci kipinde
  /// `observer_mode_enabled` verir; makbuzları [recordAmazonPurchase] ile
  /// bildirin.
  Future<CustomerInfo> syncPurchases() => restorePurchases();

  // ---------------------------------------------------------------------------
  // Kimlik
  // ---------------------------------------------------------------------------

  /// Geçerli (genellikle anonim) kimliği [newAppUserId] ile bağlar.
  Future<LogInResult> logIn(String newAppUserId) async {
    _ensureActive();
    validateAppUserId(newAppUserId);
    return _exclusive(() => _logIn(newAppUserId));
  }

  Future<LogInResult> _logIn(String newAppUserId) async {
    if (newAppUserId == _appUserId) {
      return LogInResult(customerInfo: await getCustomerInfo(), created: false);
    }
    final String oldId = _appUserId;
    final MonaryoApiResponse response = await _api.postVerified(
      '/sdk/v1/subscribers/${MonaryoApiClient.encodeUserId(oldId)}/identify',
      <String, dynamic>{'newAppUserId': newAppUserId},
    );
    final Map<String, dynamic> json = response.json;
    final CustomerInfo info = _customerInfoFrom(response);
    _appUserId = newAppUserId;
    await _prefs.setString(_keyAppUserId, newAppUserId);
    if (oldId.startsWith(anonymousPrefix)) {
      await _removeCache(oldId);
      await _removeOfferingsCache(oldId);
    }
    // Anonim kullanıcının satın alması giriş yapınca yeni kimliğe geçer.
    await _provisional.switchUser(
      newAppUserId,
      keepsGrants: oldId.startsWith(anonymousPrefix),
    );
    await _writeCache(newAppUserId, info);
    final CustomerInfo presented = _present(newAppUserId, info);
    _emit(presented);
    return LogInResult(
      customerInfo: presented,
      created: json['created'] == true,
    );
  }

  /// Yeni bir anonim kimlik üretir ve ona geçer.
  ///
  /// Yarım kalan web ödemesi önceki kullanıcıya ait olduğundan cihazdaki kaydı
  /// silinir; ödenirse hak sunucuda onun hesabına yazılır.
  Future<CustomerInfo> logOut() async {
    _ensureActive();
    return _exclusive(_logOut);
  }

  Future<CustomerInfo> _logOut() async {
    final String oldId = _appUserId;
    final String anonymousId = _newAnonymousId();
    _appUserId = anonymousId;
    _paywallVariables = const <String, String>{};
    await _prefs.setString(_keyAnonymousId, anonymousId);
    await _prefs.setString(_keyAppUserId, anonymousId);
    await _provisional.switchUser(anonymousId, keepsGrants: false);
    await _removeCache(oldId);
    await _removeOfferingsCache(oldId);
    if (_checkouts != null) {
      _checkouts!.reset();
      _checkoutInfo = null;
      await _prefs.remove(_keyCheckout);
    }
    return getCustomerInfo(forceRefresh: true);
  }

  // ---------------------------------------------------------------------------
  // Uygulamadan web ödemesi (sözleşme 3.11.7)
  // ---------------------------------------------------------------------------

  /// iOS ve Android'de web ödemesi için açılan denetleyici; ilk kullanımda kurulur.
  CheckoutController? _inAppCheckouts;

  /// Testlerde gerçek tarayıcı yerine kullanılan tarayıcı.
  @visibleForTesting
  static InAppCheckoutBrowser? debugInAppBrowserOverride;

  bool get _isMobileStore =>
      !kIsWeb &&
      !useTestStore &&
      !usesWebCheckout &&
      !usesAmazonAppstore &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);

  /// Mağaza ülkesi: App Store'da üç, Google Play'de iki harf; okunamazsa `null`.
  Future<String?> _storeCountry() async {
    try {
      final String code = await InAppPurchasePlatform.instance.countryCode();
      return code.trim().isEmpty ? null : code.trim().toUpperCase();
    } on Object catch (e) {
      _log('Mağaza ülkesi okunamadı', e);
      return null;
    }
  }

  /// Paketin bu cihazda uygulamadan web ödemesiyle satılabileceğini söyler
  /// (sözleşme 3.11.7): paketin web ürünü var, konsolda uygulamadan web ödemesi
  /// açık ve mağaza ülkesi seçilen ülkeler arasında. "Web ile satın al"
  /// düğmesini yalnız `true` iken gösterin. Test Store'da, Amazon'da ve
  /// masaüstü/web derlemesinde `false`.
  Future<bool> isWebPurchaseAvailable(Package package) async {
    if (package.webProduct == null || !_isMobileStore) return false;
    if (_webCheckoutInApp == null) {
      try {
        await getOfferings();
      } on MonaryoException catch (e) {
        _log('Teklifler alınamadı', e);
      }
    }
    return _webCheckoutInApp?.allows(await _storeCountry()) ?? false;
  }

  /// Paketi mağaza yerine ödeme sağlayıcınızın sayfasında satar (sözleşme
  /// 3.11.7); mağaza komisyonu ödenmez.
  ///
  /// Sayfa uygulama içinde açılır (iOS'ta Safari görünümü, Android'de Custom
  /// Tab); ödeme tamamlanınca güncel [CustomerInfo] döner. Kullanıcı ödemeden
  /// kapatırsa `purchase_cancelled`. Mağaza kuralları ülkeye göre değişir;
  /// hangi ülkelerde sunulacağını konsolda siz seçersiniz.
  ///
  /// [couponCode] konsolda tanımlı kupon kodudur (sözleşme 3.11.2); verilirse
  /// [PurchaseOptions.couponCode] yerine geçer. Boşluklar kırpılır, boşsa
  /// gönderilmez. Kupon uygulanamazsa oturum açılmaz ve sunucunun `coupon_…`
  /// koduyla (ör. `coupon_provider_unsupported`) [MonaryoException] fırlatılır.
  ///
  /// Paketin web ürünü yoksa `store_not_available`; ayar kapalıysa ya da ülke
  /// listede değilse sunucudan `web_checkout_not_allowed` /
  /// `web_checkout_country_not_allowed` fırlatır.
  Future<CustomerInfo> purchaseOnWeb(
    Package package, {
    PurchaseOptions options = const PurchaseOptions(),
    String? couponCode,
  }) {
    if (couponCode != null) options = options.withCouponCode(couponCode);
    // Web ve masaüstü derlemesinde satın alma zaten web ödemesidir.
    final CheckoutController? web = _checkouts;
    if (web != null) return web.purchase(package, options);
    if (!_isMobileStore) {
      return Future<CustomerInfo>.error(
        const MonaryoException(
          code: MonaryoErrorCode.storeNotAvailable,
          message: 'Uygulamadan web ödemesi yalnız iOS ve Android mağaza '
              'derlemesinde kullanılır.',
        ),
      );
    }
    final CheckoutController controller = _inAppCheckouts ??=
        CheckoutController(
          host: _CheckoutHost(this, isShared: false),
          page: null,
          settings: CheckoutSettings(
            browser: debugInAppBrowserOverride ?? PlatformCheckoutBrowser(),
            requestExtras: () async {
              final String? country = await _storeCountry();
              return <String, Object>{'storefrontCountry': ?country};
            },
          ),
        );
    return controller.purchase(package, options);
  }

  // ---------------------------------------------------------------------------
  // Web satın alması (sözleşme 3.16)
  // ---------------------------------------------------------------------------

  /// Satın alma bağlantısında kimliksiz ödeyen alıcının hakkını geçerli
  /// kullanıcıya bağlar.
  ///
  /// [codeOrUrl], alıcının ödeme sonuç sayfasında gördüğü kod ya da o sayfadaki
  /// düğmenin uygulamayı açtığı adrestir (`monaryo_code` parametresini taşır).
  /// Büyük küçük harf, boşluk ve tire fark etmez. Kod tek kullanımlıktır; aynı
  /// kullanıcıyla yeniden çağırmak zararsızdır.
  ///
  /// Kod yoksa istek gönderilmeden `validation_failed`; sunucudan
  /// `redemption_code_invalid`, `redemption_code_expired`,
  /// `redemption_code_used` ya da `rate_limited` fırlatır.
  Future<CustomerInfo> redeemWebPurchase(String codeOrUrl) async {
    _ensureActive();
    final String code = webRedemptionCode(codeOrUrl);
    return _exclusive(() async {
      final Map<String, dynamic> body = <String, dynamic>{
        'appUserId': _appUserId,
        'code': code,
      };
      final MonaryoApiResponse response = await _api.postVerified(
        '/sdk/v1/web-redemptions',
        body,
      );
      return _storePurchaseInfo(body, _customerInfoFrom(response));
    });
  }

  // ---------------------------------------------------------------------------
  // Oyun cüzdanı (sözleşme bölüm 3.10)
  // ---------------------------------------------------------------------------

  String get _walletPath =>
      '/sdk/v1/subscribers/${MonaryoApiClient.encodeUserId(_appUserId)}/wallet';

  /// Geçerli kullanıcının sanal para bakiyelerini sunucudan okur.
  ///
  /// Eski bakiye yanıltıcı olacağından önbelleğe alınmaz ve ağ yoksa hata
  /// fırlatılır. Satın almadan sonra bakiyeyi yenilemek için [purchase]
  /// sonucunda ya da [customerInfoStream] yeni değer verince yeniden çağırın.
  Future<Wallet> getWallet() async {
    _ensureActive();
    final MonaryoApiResponse response = await _api.getVerified(_walletPath);
    return Wallet.fromJson(response.json, verification: response.verification);
  }

  /// Cüzdan hareketlerini yeniden eskiye sayfalar.
  ///
  /// [currency] verilirse yalnız o birimin hareketleri döner. [limit] 1–200
  /// (varsayılan 50), [cursor] önceki sayfanın `nextCursor` değeridir.
  Future<WalletTransactionPage> getWalletTransactions({
    String? currency,
    int? limit,
    String? cursor,
  }) async {
    _ensureActive();
    validateWalletPage(currency: currency, limit: limit, cursor: cursor);
    final MonaryoApiResponse response = await _api.getVerified(
      '$_walletPath/transactions',
      query: <String, String>{
        'currency': ?currency,
        'limit': ?limit?.toString(),
        'cursor': ?cursor,
      },
    );
    return WalletTransactionPage.fromJson(
      response.json,
      verification: response.verification,
    );
  }

  /// Geçerli kullanıcının cüzdanından harcar.
  ///
  /// `Idempotency-Key` çağrı başına bir kez üretilir ve otomatik yeniden
  /// denemelerde aynı kalır. Harcama çevrimdışı kuyruğa alınmaz, yerel bakiye
  /// tahmin edilmez. Sonuç belirsiz kalırsa (ağ hatası, 5xx) aynı girdiyi
  /// [MonaryoException.idempotencyKey] ile, kimlik değişmeden yeniden gönderin.
  ///
  /// [amount] 1–1.000.000.000, [reference] en çok 120 karakter,
  /// [idempotencyKey] 1–200 yazdırılabilir ASCII karakterdir.
  ///
  /// `insufficient_balance`, `client_spend_disabled`, `currency_not_found` ya
  /// da `idempotency_key_reused`; geçersiz girdide istek gönderilmeden
  /// `validation_failed` kodlu [MonaryoException] fırlatır.
  Future<WalletOperation> spendCurrency({
    required String currency,
    required int amount,
    String? reference,
    String? idempotencyKey,
  }) async {
    _ensureActive();
    final String key = idempotencyKey ?? const Uuid().v4();
    validateSpend(currency: currency, amount: amount, idempotencyKey: key);
    try {
      final MonaryoApiResponse response = await _api.postVerified(
        '$_walletPath/spend',
        <String, dynamic>{
          'currency': currency,
          'amount': amount,
          'reference': ?reference,
        },
        idempotencyKey: key,
      );
      return WalletOperation.fromJson(
        response.json,
        verification: response.verification,
      );
    } on MonaryoException catch (e, stackTrace) {
      Error.throwWithStackTrace(withIdempotencyKey(e, key), stackTrace);
    }
  }

  // ---------------------------------------------------------------------------
  // Öznitelikler (sözleşme bölüm 3.5)
  // ---------------------------------------------------------------------------

  /// Geçerli kimliğin (anonim olabilir) özniteliklerini yazar. Değeri `null`
  /// olan öznitelik silinir.
  ///
  /// Rezerve olmayan `$` anahtarları (`$ip` dahil),
  /// `^[A-Za-z][A-Za-z0-9_.-]{0,39}$` desenine uymayan anahtarlar, 500
  /// karakteri aşan değerler ve 50'den fazla anahtar istek gönderilmeden
  /// `validation_failed` koduyla reddedilir.
  Future<SetAttributesResult> setAttributes(
    Map<String, String?> attributes,
  ) async {
    _ensureActive();
    validateSubscriberAttributes(attributes);
    final Map<String, dynamic> json = await _api.post(
      '/sdk/v1/subscribers/${MonaryoApiClient.encodeUserId(_appUserId)}/attributes',
      <String, dynamic>{'attributes': Map<String, String?>.of(attributes)},
    );
    return SetAttributesResult.fromJson(json);
  }

  /// `$email` özniteliğini yazar; `null` siler.
  Future<SetAttributesResult> setEmail(String? email) =>
      setAttributes(<String, String?>{SubscriberAttributeKeys.email: email});

  /// `$displayName` özniteliğini yazar; `null` siler.
  Future<SetAttributesResult> setDisplayName(String? displayName) =>
      setAttributes(<String, String?>{
        SubscriberAttributeKeys.displayName: displayName,
      });

  /// `$phoneNumber` özniteliğini yazar (`+` ve 7–15 rakam); `null` siler.
  Future<SetAttributesResult> setPhoneNumber(String? phoneNumber) =>
      setAttributes(<String, String?>{
        SubscriberAttributeKeys.phoneNumber: phoneNumber,
      });

  /// Anlık bildirim jetonunu yazar: iOS'ta APNs (`$apnsTokens`), Android'de
  /// FCM (`$fcmTokens`). `null` siler.
  Future<SetAttributesResult> setPushToken(String? token) =>
      setAttributes(<String, String?>{
        platform == MonaryoPlatform.ios
                ? SubscriberAttributeKeys.apnsTokens
                : SubscriberAttributeKeys.fcmTokens:
            token,
      });

  /// App Tracking Transparency izin durumunu (`$attConsentStatus`) yazar.
  /// Yalnız iOS'ta anlamlıdır.
  Future<SetAttributesResult> setAttConsentStatus(AttConsentStatus status) =>
      setAttributes(<String, String?>{
        SubscriberAttributeKeys.attConsentStatus: status.value,
      });

  /// Reklam kimliğini yazar: iOS'ta IDFA (`$idfa`), Android'de Google reklam
  /// kimliği (`$gpsAdId`). `null` siler.
  Future<SetAttributesResult> setAdvertisingId(String? advertisingId) =>
      setAttributes(<String, String?>{
        platform == MonaryoPlatform.ios
                ? SubscriberAttributeKeys.idfa
                : SubscriberAttributeKeys.gpsAdId:
            advertisingId,
      });

  // ---------------------------------------------------------------------------
  // Apple Ads kaynağı (sözleşme 3.15)
  // ---------------------------------------------------------------------------

  /// AdServices jetonunu alıp Monaryo'ya gönderir; sunucu indirmenin Apple Ads
  /// kaydını okuyup abonenin `$appleAds…` özniteliklerine yazar. SDK bunu
  /// kendiliğinden yapmaz: gizlilik bildiriminize uygun bir anda, kullanıcı
  /// başına bir kez çağırın. ATT izni gerekmez.
  ///
  /// Sonuç birkaç saniye ile 24 saat arasında oluşur ve uygulamaya dönmez.
  /// Sonucu bilinen kullanıcıda yeniden çağırmak zararsızdır.
  ///
  /// iOS ve macOS dışında `unsupported_platform`, jeton alınamazsa
  /// `apple_ads_unavailable` (sonra yeniden deneyin) fırlatır.
  Future<AppleAdsAttributionStatus> collectAppleAdsAttribution() async {
    _ensureActive();
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.iOS &&
            defaultTargetPlatform != TargetPlatform.macOS)) {
      throw const MonaryoException(
        code: MonaryoErrorCode.unsupportedPlatform,
        message: 'Apple Ads kaynağı yalnız iOS ve macOS\'ta okunur.',
      );
    }
    final String id = _appUserId;
    String? token;
    try {
      token = await _appleAdsChannel.invokeMethod<String>('attributionToken');
    } on PlatformException catch (e) {
      throw MonaryoException(
        code: MonaryoErrorCode.appleAdsUnavailable,
        message:
            'AdServices jetonu alınamadı (${e.code}); sonra yeniden deneyin.',
      );
    }
    if (token == null || token.isEmpty) {
      throw const MonaryoException(
        code: MonaryoErrorCode.appleAdsUnavailable,
        message: 'AdServices boş jeton döndürdü; sonra yeniden deneyin.',
      );
    }
    final Map<String, dynamic> json = await _api.post(
      '/sdk/v1/subscribers/${MonaryoApiClient.encodeUserId(id)}/apple-ads-attribution',
      <String, dynamic>{'token': token},
    );
    return AppleAdsAttributionStatus.parse(json['status']);
  }

  // ---------------------------------------------------------------------------
  // Mağaza işlemleri
  // ---------------------------------------------------------------------------

  void _onTransactions(List<StoreTransaction> batch) {
    for (final StoreTransaction tx in batch) {
      unawaited(_handleTransaction(tx));
    }
  }

  Future<void> _handleTransaction(StoreTransaction tx) async {
    switch (tx.status) {
      case StoreTransactionStatus.pending:
        for (final _PendingPurchase p in _pendingFor(tx.productId)) {
          p.fail(
            MonaryoException(
              code: MonaryoErrorCode.paymentPending,
              message:
                  'Ödeme onay bekliyor; onaylandığında haklar '
                  'customerInfoStream ile bildirilecek.',
              failureReason: MonaryoFailureReason.pending,
              storeCode: tx.storeCode,
            ),
          );
        }
      case StoreTransactionStatus.canceled:
        for (final _PendingPurchase p in _pendingFor(tx.productId)) {
          p.fail(
            MonaryoPurchaseCancelled(
              productId: tx.productId.isEmpty ? null : tx.productId,
              storeCode: tx.storeCode,
            ),
          );
        }
      case StoreTransactionStatus.error:
        for (final _PendingPurchase p in _pendingFor(tx.productId)) {
          p.fail(
            MonaryoException(
              code: MonaryoErrorCode.storeError,
              message: tx.errorMessage ?? tx.errorCode ?? '',
              failureReason:
                  tx.failureReason ?? MonaryoFailureReason.storeProblem,
              storeCode: tx.storeCode,
            ),
          );
        }
      case StoreTransactionStatus.restored:
        // Geri yükleme sürerken bu işlemler restorePurchases tarafından
        // tek tek gönderilir.
        if (_restoreInProgress) return;
        await _syncAndResolve(tx);
      case StoreTransactionStatus.purchased:
        await _syncAndResolve(tx);
    }
  }

  Future<void> _syncAndResolve(StoreTransaction tx) async {
    final _PendingPurchase? pending =
        _pendingPurchases[tx.productId] ??
        _pendingPurchases.values
            .where((_PendingPurchase p) => p.isDeferredResult(tx))
            .firstOrNull;
    if (pending != null) {
      _presentedOfferings[tx.productId] = pending.package.offeringIdentifier;
    }
    final String id = _appUserId;
    try {
      final CustomerInfo info = await _syncTransaction(tx);
      pending?.succeed(info);
    } on Object catch (e, st) {
      // Ödeme alındı ama sunucuya ulaşılamadı: geçici hak açıldıysa satın alma
      // başarılı sayılır, mağaza işlemi tamamlanmaz.
      final CustomerInfo? granted = await _openProvisional(tx, id, e);
      if (granted != null) {
        pending?.succeed(granted);
      } else if (pending != null) {
        pending.fail(e);
      } else {
        MonaryoLog.error('Arka plan işlemi doğrulanamadı', e, st);
      }
    }
  }

  /// Android iptal/hata bildirimleri ürün kimliği taşımaz; bu durumda
  /// süren tüm satın almalar etkilenir.
  List<_PendingPurchase> _pendingFor(String productId) {
    if (productId.isEmpty) return _pendingPurchases.values.toList();
    final _PendingPurchase? p = _pendingPurchases[productId];
    return p == null ? const <_PendingPurchase>[] : <_PendingPurchase>[p];
  }

  bool _isSyncable(StoreTransaction tx) =>
      tx.status == StoreTransactionStatus.purchased ||
      tx.status == StoreTransactionStatus.restored;

  bool _isConsumable(String storeProductId, [String? platformProductId]) {
    final Set<String> server = _serverConsumables();
    bool known(String id) =>
        _consumableProductIds.contains(id) || server.contains(id);
    return known(storeProductId) ||
        (platformProductId != null && known(platformProductId));
  }

  /// Sunucunun bildirdiği Google Play tüketilebilir ürünleri (sözleşme 3.4.5); açılışta yarım kalan satın alma da
  /// teklifler alınmadan tüketilsin diye cihazda saklanır.
  Set<String>? _serverConsumableCache;

  Set<String> _serverConsumables() => _serverConsumableCache ??=
      (_prefs.getStringList(_keyConsumables) ?? const <String>[]).toSet();

  Future<void> _saveServerConsumables(Object? value) async {
    final Object? google = value is Map ? value['google'] : null;
    final List<String> ids = <String>[
      if (google is List)
        for (final Object? id in google)
          if (id is String && id.trim().isNotEmpty) id,
    ];
    _serverConsumableCache = ids.toSet();
    if (ids.isEmpty) {
      await _prefs.remove(_keyConsumables);
    } else {
      await _prefs.setStringList(_keyConsumables, ids);
    }
  }

  Future<void> _syncUnfinishedTransactions() async {
    if (_syncingUnfinished || _disposed) return;
    _syncingUnfinished = true;
    try {
      final List<StoreTransaction> transactions = await _store
          .unfinishedTransactions();
      for (final StoreTransaction tx in transactions) {
        if (_disposed) return;
        if (!_isSyncable(tx) || _rejectedReceipts.contains(tx.receiptId)) {
          continue;
        }
        final bool needsWork =
            !tx.isFinished ||
            (!observerMode &&
                _store.platform == MonaryoPlatform.android &&
                _isConsumable(tx.productId));
        if (!needsWork) continue;
        final String id = _appUserId;
        try {
          await _syncTransaction(tx);
        } on Object catch (e, st) {
          if (await _openProvisional(tx, id, e) != null) continue;
          final String? receiptId = tx.receiptId;
          if (receiptId != null && e is MonaryoException && e.status == 422) {
            _rejectedReceipts.add(receiptId);
          }
          MonaryoLog.error('Bekleyen işlem doğrulanamadı', e, st);
        }
      }
    } on Object catch (e, st) {
      MonaryoLog.error('Bekleyen işlemler okunamadı', e, st);
    } finally {
      _syncingUnfinished = false;
    }
  }

  /// Aynı işlem için eşzamanlı istekleri tek istekte birleştirir.
  Future<CustomerInfo> _syncTransaction(StoreTransaction tx) {
    final String key = tx.dedupeKey;
    final Future<CustomerInfo>? existing = _inFlightSyncs[key];
    if (existing != null) return existing;
    final Future<CustomerInfo> future = _postTransaction(tx);
    _inFlightSyncs[key] = future;
    return future.whenComplete(() => _inFlightSyncs.remove(key));
  }

  Future<CustomerInfo> _postTransaction(StoreTransaction tx) async {
    final MonaryoPlatform platform = _store.platform;
    final Map<String, dynamic> body = <String, dynamic>{
      'appUserId': _appUserId,
      'store': _storeName,
    };
    if (usesAmazonAppstore) {
      body['receiptId'] = tx.receiptId;
      body['amazonUserId'] = tx.amazonUserId;
    } else if (platform == MonaryoPlatform.ios) {
      final String? jws = tx.signedTransaction;
      if (jws == null || jws.isEmpty) {
        throw const MonaryoException(
          code: MonaryoErrorCode.storeError,
          message: 'StoreKit 2 işlem imzası (JWS) bulunamadı.',
        );
      }
      body['signedTransaction'] = jws;
    } else {
      final String? token = tx.purchaseToken;
      if (token == null || token.isEmpty) {
        throw const MonaryoException(
          code: MonaryoErrorCode.storeError,
          message: 'Google Play purchaseToken bulunamadı.',
        );
      }
      body['productId'] = tx.productId;
      body['purchaseToken'] = token;
      body['isSubscription'] = tx.isSubscription;
      // Sunucu bu kipte Play onayını uygulamaya bırakır.
      if (observerMode) body['observerMode'] = true;
    }
    final ProvisionalGrant? grant = _provisional.grant(
      tx.dedupeKey,
      _appUserId,
    );
    // Geçici hakkı olan işlem ilk denemedeki alanlarla gönderilir; sunucu farklı
    // gövdeyi reddeder.
    body.addAll(grant?.report ?? _purchaseReport(tx));

    final CustomerInfo info;
    try {
      info = await _sendPurchase(body);
    } on MonaryoException catch (e) {
      if (rejectsTransaction(e) &&
          await _provisional.close(tx.dedupeKey, rejected: true)) {
        await _completePendingPurchase(tx.productId, e);
        _emitOffline(body['appUserId'] as String);
      }
      rethrow;
    }
    // Sunucu işlemi yanıtladı: geçici hak biter, sonucu sunucunun bilgisi
    // belirler.
    await _provisional.close(tx.dedupeKey);
    await _completePendingPurchase(tx.productId);
    // Buraya yalnız 2xx yanıtla gelinir; mağaza işlemi ancak şimdi tamamlanır.
    final bool consume =
        platform == MonaryoPlatform.android && _isConsumable(tx.productId);
    if (!observerMode && (!tx.isFinished || consume)) {
      try {
        await _store.finish(tx, consume: consume);
      } on Object catch (e, st) {
        // Doğrulama başarılı; tamamlanamayan işlem bir sonraki açılışta
        // yeniden denenir.
        MonaryoLog.error('Mağaza işlemi tamamlanamadı', e, st);
      }
    }
    _presentedOfferings.remove(tx.productId);
    return _storePurchaseInfo(body, info);
  }

  /// Satın alma bildiriminin isteğe bağlı alanları: teklif kimliği ve fiyat.
  Map<String, dynamic> _purchaseReport(StoreTransaction tx) {
    final Map<String, dynamic> report = <String, dynamic>{};
    final String? offeringId = _presentedOfferings[tx.productId];
    // Müşteri merkezi teklifi bir teklif (offering) içinden satın alınmaz.
    if (offeringId != null && offeringId.isNotEmpty) {
      report['presentedOfferingId'] = offeringId;
    }
    final ProductDetails? product = _productsByStoreId[tx.productId];
    // Amazon yenilemesi ilk bildirilen fiyattan sayılır: yalnız bu uygulamada
    // başlatılan satın almanın fiyatı bilinir, eski makbuzunki bugünkü fiyattan
    // farklı olabilir.
    final bool priceKnown = !usesAmazonAppstore || offeringId != null;
    if (priceKnown && product != null && product.currencyCode.isNotEmpty) {
      report['priceMicros'] = (product.rawPrice * 1000000).round();
      report['currency'] = product.currencyCode;
    }
    return report;
  }

  Future<CustomerInfo> _postPurchase(Map<String, dynamic> body) async =>
      _storePurchaseInfo(body, await _sendPurchase(body));

  Future<CustomerInfo> _sendPurchase(Map<String, dynamic> body) async {
    final MonaryoApiResponse response = await _api.postVerified(
      '/sdk/v1/purchases',
      body,
    );
    final CustomerInfo info = _customerInfoFrom(response);
    if (response.json['transferred'] == false) {
      _log('İşlem başka bir kullanıcıya ait; hak ilk sahibinde kaldı.');
    }
    return info;
  }

  Future<CustomerInfo> _storePurchaseInfo(
    Map<String, dynamic> body,
    CustomerInfo info,
  ) async {
    final String id = body['appUserId'] as String;
    // Önbellekte yalnız sunucunun bilgisi durur; geçici haklar okunurken eklenir.
    await _writeCache(id, info);
    final CustomerInfo presented = _present(id, info);
    if (id == _appUserId) _emit(presented);
    return presented;
  }

  Future<T> _guardStore<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on PlatformException catch (e) {
      // Yalnız StoreKit hatayı çağrıdan fırlatır; Play ve Amazon nedenleri
      // işlem akışından ya da mağaza katmanının kendi hatasından gelir.
      throw storeException(
        e,
        _eventStore == 'apple'
            ? StoreFailure.fromStoreKit(e)
            : StoreFailure.unknown,
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Önbellek ve yardımcılar
  // ---------------------------------------------------------------------------

  _CachedCustomerInfo? _readCache(String id) {
    final String? raw = _prefs.getString('$_keyCustomerInfoPrefix$id');
    if (raw == null) return null;
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final Object? fetchedAt = decoded['fetchedAt'];
      final Object? subscriber = decoded['subscriber'];
      if (fetchedAt is! String || subscriber is! Map<String, dynamic>) {
        return null;
      }
      final DateTime savedAt = DateTime.parse(fetchedAt).toUtc();
      return _CachedCustomerInfo(
        CustomerInfo.fromSubscriberJson(
          _withoutExpiredEntitlements(subscriber, savedAt),
          // Eski önbellek kayıtlarında alan yoktur: notRequested.
          verification: VerificationResult.parse(decoded['verification']),
        ),
        savedAt,
      );
    } on Object catch (e) {
      _log('Bozuk CustomerInfo önbelleği yok sayıldı', e);
      return null;
    }
  }

  /// Kayıt üç günden eskiyse süresi dolmuş hakları kapatır; aksi halde ağa hiç
  /// çıkmayan cihazda bitmiş bir abonelik süresiz açık kalır.
  Map<String, dynamic> _withoutExpiredEntitlements(
    Map<String, dynamic> subscriber,
    DateTime savedAt,
  ) {
    final DateTime now = _clock().toUtc();
    final Object? entitlements = subscriber['entitlements'];
    if (now.difference(savedAt) <= cachedEntitlementGracePeriod ||
        entitlements is! Map<String, dynamic>) {
      return subscriber;
    }
    return <String, dynamic>{
      ...subscriber,
      'entitlements': entitlements.map((String key, dynamic value) {
        if (value is! Map<String, dynamic>) {
          return MapEntry<String, dynamic>(key, value);
        }
        final Object? raw = value['expiresAt'];
        final DateTime? expiresAt = raw is String
            ? DateTime.tryParse(raw)
            : null;
        final bool expired = expiresAt != null && !expiresAt.isAfter(now);
        return MapEntry<String, dynamic>(
          key,
          expired ? <String, dynamic>{...value, 'isActive': false} : value,
        );
      }),
    };
  }

  Future<void> _writeCache(String id, CustomerInfo info) async {
    await _prefs.setString(
      '$_keyCustomerInfoPrefix$id',
      jsonEncode(<String, Object>{
        'fetchedAt': _clock().toUtc().toIso8601String(),
        'subscriber': info.rawSubscriber,
        'verification': info.verification.name,
      }),
    );
  }

  CustomerInfo _customerInfoFrom(MonaryoApiResponse response) =>
      CustomerInfo.fromResponseJson(
        response.json,
        verification: response.verification,
      );

  void _logVerification(MonaryoApiResponse response, String what) {
    if (response.verification == VerificationResult.failed) {
      _log('$what yanıtının imzası doğrulanamadı (informational kip)');
    }
  }

  Future<void> _removeCache(String id) =>
      _prefs.remove('$_keyCustomerInfoPrefix$id');

  void _emit(CustomerInfo info) {
    final String fingerprint = info.contentFingerprint;
    if (fingerprint == _lastEmittedFingerprint) return;
    _lastEmittedFingerprint = fingerprint;
    if (!_customerInfoController.isClosed) _customerInfoController.add(info);
  }

  void _ensureActive() {
    if (_disposed) {
      throw const MonaryoException(
        code: MonaryoErrorCode.notConfigured,
        message: 'Bu Monaryo örneği kapatıldı; yeniden configure çağırın.',
      );
    }
  }

  void _log(String message, [Object? error, StackTrace? stackTrace]) =>
      MonaryoLog.warn(message, error, stackTrace);

  /// Örneği kapatır: akış aboneliklerini ve HTTP istemcisini serbest bırakır.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    if (identical(_instance, this)) _instance = null;
    _checkouts?.dispose();
    _inAppCheckouts?.dispose();
    _amazonResumeListener?.dispose();
    _provisionalTimer?.cancel();
    await _transactionSubscription?.cancel();
    for (final _PendingPurchase p in _pendingPurchases.values) {
      p.fail(
        const MonaryoException(
          code: MonaryoErrorCode.notConfigured,
          message: 'Monaryo örneği kapatıldı.',
        ),
      );
    }
    _pendingPurchases.clear();
    await _customerInfoController.close();
    _api.close();
    await _store.dispose();
  }
}

/// `useTestStore: true` iken kullanılan, gerçek mağazaya hiç dokunmayan
/// mağaza katmanı. Platform başlığı için çalışılan platformu bildirir;
/// mağaza işlemleri `store_not_available` hatası verir.
class TestStoreOnlyStore extends _UnavailableStore {
  /// Yeni bir [TestStoreOnlyStore] oluşturur.
  TestStoreOnlyStore({MonaryoPlatform? platform})
    : super(
        platform ??
            (defaultTargetPlatform == TargetPlatform.android
                ? MonaryoPlatform.android
                : MonaryoPlatform.ios),
        'Test Store kipinde gerçek mağaza kullanılmaz.',
      );
}

/// Web ödemesinde kullanılan mağaza katmanı: cihazda uygulama mağazası yoktur.
class _WebCheckoutStore extends _UnavailableStore {
  _WebCheckoutStore(MonaryoPlatform platform)
    : super(platform, 'Web ödemesinde cihaz mağazası kullanılmaz.');
}

/// Cihaz mağazasına dokunmayan katmanların ortak tabanı.
abstract class _UnavailableStore implements MonaryoStore {
  _UnavailableStore(this.platform, String message)
    : _unavailable = MonaryoException(
        code: MonaryoErrorCode.storeNotAvailable,
        message: message,
      );

  @override
  final MonaryoPlatform platform;

  final MonaryoException _unavailable;

  @override
  Stream<List<StoreTransaction>> get transactions =>
      const Stream<List<StoreTransaction>>.empty();

  @override
  Future<bool> isAvailable() async => false;

  @override
  Future<Map<String, ProductDetails>> queryProducts(Set<String> productIds) =>
      Future<Map<String, ProductDetails>>.error(_unavailable);

  @override
  Future<void> buy(ProductDetails product, {required bool consumable}) =>
      Future<void>.error(_unavailable);

  @override
  Future<List<StoreTransaction>> restore() =>
      Future<List<StoreTransaction>>.error(_unavailable);

  @override
  Future<List<StoreTransaction>> unfinishedTransactions() async =>
      const <StoreTransaction>[];

  @override
  Future<void> finish(StoreTransaction transaction, {required bool consume}) =>
      Future<void>.error(_unavailable);

  @override
  Future<void> dispose() async {}
}

/// [CheckoutController] için [Monaryo] köprüsü.
class _CheckoutHost implements CheckoutHost {
  _CheckoutHost(this._monaryo, {required bool isShared}) : _isShared = isShared;

  final Monaryo _monaryo;

  /// Depolama başka sekmelerle paylaşılıyor mu (Flutter web).
  final bool _isShared;

  @override
  MonaryoApiClient get api => _monaryo._api;

  @override
  String get appUserId => _monaryo._appUserId;

  @override
  String get deviceLocale => Monaryo._deviceLocale().toLanguageTag();

  @override
  DateTime now() => _monaryo._clock();

  @override
  Future<String?> read() async {
    // Kayıt başka bir sekmede ya da ödeme penceresinde değişmiş olabilir.
    if (_isShared) await _monaryo._prefs.reload();
    return _monaryo._prefs.getString(Monaryo._keyCheckout);
  }

  @override
  Future<void> write(String value) =>
      _monaryo._prefs.setString(Monaryo._keyCheckout, value);

  @override
  Future<void> remove() => _monaryo._prefs.remove(Monaryo._keyCheckout);

  @override
  Future<T> exclusive<T>(Future<T> Function() task) =>
      _monaryo._exclusive(task);

  @override
  Future<CustomerInfo> accept(CustomerInfo info) =>
      _monaryo._acceptCheckout(info);

  @override
  Future<void> report(CheckoutReport report) => _monaryo._trackPurchaseEvent(
    report.type,
    appUserId: report.appUserId,
    store: report.provider,
    productId: report.productId,
    error: report.error,
    context: report.context,
  );

  @override
  void log(String message, [Object? error]) => _monaryo._log(message, error);
}

/// Paywall'un kalıcı durumu; `SharedPreferences` bellekten eşzamanlı okunur.
class _PaywallPrefs implements PaywallStateStore {
  const _PaywallPrefs(this._prefs);

  final SharedPreferences _prefs;

  @override
  String? read(String key) => _prefs.getString(key);

  @override
  void write(String key, String value) => unawaited(
    _prefs
        .setString(key, value)
        .then<void>(
          (_) {},
          onError: (Object e, StackTrace st) =>
              MonaryoLog.warn('Paywall durumu saklanamadı', e, st),
        ),
  );
}

class _CenterActions implements CustomerCenterActions {
  const _CenterActions(this._sdk);

  final Monaryo _sdk;

  @override
  bool supportsCenterOffer(
    CustomerCenterOffer offer,
    CustomerCenterTarget target,
  ) {
    switch (offer.type) {
      case 'pause' || 'support' || 'message' || 'promotional_access':
        return true;
    }
    // Satın alma gerektiren teklif yalnız cihazın kendi mağazasındaki
    // abonelikte ve SDK'nın satın alma yapabildiği kipte gösterilir.
    final MonaryoPlatform platform = _sdk._store.platform;
    if (_sdk.observerMode ||
        _sdk.useTestStore ||
        _sdk.usesWebCheckout ||
        _sdk.usesAmazonAppstore ||
        target.store != platform.storeName) {
      return false;
    }
    final bool offers = _sdk._store is MonaryoOfferStore;
    final List<String> product = (offer.productId ?? '').split(':');
    return switch ((platform, offer.type)) {
      (MonaryoPlatform.ios, 'promotional') => offers && _canSignOffers,
      (MonaryoPlatform.ios, 'win_back') => offers,
      (MonaryoPlatform.ios, 'switch_plan') => true,
      // Eklenti teklif ile abonelik değişimini tek işlemde birleştiremez;
      // yalnız kullanıcının kendi ürününün teklifi uygulanır.
      (MonaryoPlatform.android, 'google_offer') =>
        offers && product.first == target.productId.split(':').first,
      // Play aynı ürünün bütün temel planlarını döndürür; plan açıkça
      // verilmeden hangisine geçileceği bilinemez.
      (MonaryoPlatform.android, 'switch_plan') =>
        _sdk._store is MonaryoReplacementStore && product.length > 1,
      _ => false,
    };
  }

  /// Mağaza eklentisi promosyon teklifini bu sürümlerden itibaren sunar.
  static bool get _canSignOffers => switch (defaultTargetPlatform) {
    TargetPlatform.iOS => isAtLeast(operatingSystemVersion(), (17, 4)) != false,
    TargetPlatform.macOS =>
      isAtLeast(operatingSystemVersion(), (14, 4)) != false,
    _ => true,
  };

  @override
  Future<CustomerCenterConfig> loadCenterConfig(
    CustomerCenterTarget target, {
    required String sessionId,
    required String locale,
  }) async {
    _sdk._ensureActive();
    final MonaryoApiResponse response = await _sdk._api.getVerified(
      '/sdk/v1/customer-center',
      query: <String, String>{
        'appUserId': _sdk._appUserId,
        'store': target.store,
        'productId': target.productId,
        'locale': locale,
        'sessionId': sessionId,
      },
    );
    _sdk._logVerification(response, 'Müşteri merkezi ayarı');
    return CustomerCenterConfig.fromJson(response.json);
  }

  @override
  Future<void> trackCenterEvent(
    CustomerCenterEventDraft event, {
    required String locale,
  }) async {
    _sdk._ensureActive();
    await _sdk._events.enqueue(
      CustomerCenterEvent(
        id: generateUuidV4(),
        appUserId: _sdk._appUserId,
        occurredAt: _sdk._clock().toUtc(),
        draft: event,
        locale: locale,
      ),
    );
  }

  @override
  Future<CustomerInfo> purchaseCenterOffer(
    CustomerCenterOffer offer,
    CustomerCenterTarget target,
  ) async {
    _sdk._ensureActive();
    final String platformProductId = offer.productId!;
    final ProductDetails? product = (await _sdk._guardStore(
      () => _sdk._store.queryProducts(<String>{platformProductId}),
    ))[platformProductId];
    if (product == null) {
      throw MonaryoException(
        code: MonaryoErrorCode.storeNotAvailable,
        message: 'Mağaza `$platformProductId` ürününü döndürmedi.',
        failureReason: MonaryoFailureReason.productNotAvailable,
      );
    }
    final Package package = Package(
      identifier: '',
      offeringIdentifier: '',
      platformProductId: platformProductId,
      productDetails: product,
    );
    if (offer.type == 'switch_plan') {
      return _sdk.changeSubscription(package, oldProductId: target.productId);
    }
    final StoreOfferKind kind = switch (offer.type) {
      'promotional' => StoreOfferKind.promotional,
      'win_back' => StoreOfferKind.winBack,
      _ => StoreOfferKind.developerOffer,
    };
    return _sdk.purchase(
      package,
      offer: StoreOffer(
        store: kind == StoreOfferKind.developerOffer
            ? Store.google
            : Store.apple,
        kind: kind,
        rawKind: offer.type,
        productId: platformProductId.split(':').first,
        offerIdentifier: offer.offerIdentifier!,
        displayName: '',
        isEligible: true,
        requiresSignature: kind == StoreOfferKind.promotional,
      ),
    );
  }

  @override
  Future<CustomerInfo> claimCenterAccess(
    CustomerCenterTarget target, {
    required String offerId,
    required String sessionId,
  }) async {
    _sdk._ensureActive();
    await _sdk._api.postVerified(
      '/sdk/v1/customer-center/promotional-access',
      <String, dynamic>{
        'appUserId': _sdk._appUserId,
        'sessionId': sessionId,
        'offerId': offerId,
        'store': target.store,
        'productId': target.productId,
      },
    );
    return _sdk.getCustomerInfo(forceRefresh: true);
  }
}
