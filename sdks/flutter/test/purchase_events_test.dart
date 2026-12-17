import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:monaryo_flutter/monaryo_flutter.dart';
import 'package:monaryo_flutter/src/api_client.dart' show withIdempotencyKey;
import 'package:monaryo_flutter/src/checkout/checkout_page.dart';
import 'package:monaryo_flutter/src/checkout/web_price.dart';
import 'package:monaryo_flutter/src/logging.dart';
import 'package:monaryo_flutter/src/store/store_failure.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_helpers.dart';

/// Sözleşme 7.6 sınama vektörleri (`appUserId = "user_42"`).
const String _user42Sha256 =
    '573baabb5ca42a23f3a118d027eadd8dc9bed70e40708a1b1ed9410b00feed0e';
const String _user42AppAccountToken = '573baabb-5ca4-5a23-b3a1-18d027eadd8d';

const String _eventsPath = '/sdk/v1/events';
const String _checkoutsPath = '/sdk/v1/checkouts';
const String _pageUrl = 'https://app.acme.com/fiyat';

/// `buy` çağrısında hata fırlatabilen ve bağlanan kimlikleri kaydeden mağaza.
class _AccountStore extends FakeStore implements MonaryoAccountStore {
  _AccountStore(super.events, {super.platform});

  final List<String> bound = <String>[];
  Object? buyError;
  Object? restoreError;

  @override
  void bindAppUserId(String appUserId) => bound.add(appUserId);

  @override
  Future<void> buy(ProductDetails product, {required bool consumable}) async {
    if (buyError != null) throw buyError!;
    return super.buy(product, consumable: consumable);
  }

  @override
  Future<List<StoreTransaction>> restore() async {
    if (restoreError != null) throw restoreError!;
    return super.restore();
  }
}

class _FakeIap extends Fake implements InAppPurchase {
  final List<PurchaseParam> bought = <PurchaseParam>[];

  @override
  Future<bool> buyNonConsumable({required PurchaseParam purchaseParam}) async {
    bought.add(purchaseParam);
    return true;
  }

  @override
  Future<bool> buyConsumable({
    required PurchaseParam purchaseParam,
    bool autoConsume = true,
  }) async {
    bought.add(purchaseParam);
    return true;
  }
}

class _FakePage implements CheckoutPage {
  @override
  String href = _pageUrl;
  @override
  String? language = 'tr-TR';
  @override
  bool hasFocus = false;

  final List<String> assigned = <String>[];
  void Function()? restored;

  @override
  void assign(String url) => assigned.add(url);

  @override
  void replaceUrl(String url) => href = url;

  @override
  CheckoutPopup? openPopup() => null;

  @override
  void close() {}

  @override
  CheckoutChannel? openChannel() => null;

  @override
  void Function() onRestoredFromCache(void Function() listener) {
    restored = listener;
    return () => restored = null;
  }
}

const WebProduct _webAnnual = WebProduct(
  productId: 'web_annual',
  provider: 'stripe',
  priceMicros: 399990000,
  currency: 'TRY',
  period: 'P1Y',
  trialPeriod: null,
);

String _checkout(String status) => jsonEncode(<String, dynamic>{
  'checkout': <String, dynamic>{
    'id': 'chk_1',
    'provider': 'stripe',
    'status': status,
    'url': 'https://pay.example.com/c/chk_1',
    'expiresAt': '2026-12-12T10:30:00Z',
    'productId': 'web_annual',
    'transactionId': status == 'completed' ? 'txn_1' : null,
  },
  if (status == 'completed') 'subscriber': subscriberJson(),
});

StoreTransaction _purchased(String productId, {String? purchaseToken}) =>
    StoreTransaction(
      productId: productId,
      status: StoreTransactionStatus.purchased,
      transactionId: '2000000123',
      signedTransaction: purchaseToken == null ? sampleJws : null,
      purchaseToken: purchaseToken,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<String> log;
  late FakeServer server;
  late _AccountStore store;
  late DateTime now;
  late int eventsStatus;

  /// Sunucunun kabul ettiği olaylar (gönderim sırasıyla).
  List<Map<String, dynamic>> sent() => <Map<String, dynamic>>[
    for (final http.Request r in server.requestsTo('POST', _eventsPath))
      ...((jsonDecode(r.body) as Map<String, dynamic>)['events']
              as List<dynamic>)
          .cast<Map<String, dynamic>>(),
  ];

  List<String> sentTypes() => <String>[
    for (final Map<String, dynamic> e in sent()) e['type'] as String,
  ];

  Future<Monaryo> configure({
    MonaryoPlatform platform = MonaryoPlatform.ios,
    bool observerMode = false,
    bool useTestStore = false,
    MonaryoStore? custom,
  }) {
    store = _AccountStore(log, platform: platform);
    return Monaryo.configure(
      apiKey: testApiKey,
      appUserId: 'user_42',
      baseUrl: 'https://api.example.com',
      httpClient: server.client,
      store: custom ?? store,
      observerMode: observerMode,
      useTestStore: useTestStore,
      clock: () => now,
      retryBaseDelay: Duration.zero,
    );
  }

  Package package(String productId, {String packageId = r'$annual'}) => Package(
    identifier: packageId,
    offeringIdentifier: 'default',
    platformProductId: productId,
    productDetails: product(productId),
  );

  Future<MonaryoException> failure(Future<Object?> future) => future.then(
    (_) => throw StateError('hata bekleniyordu'),
    onError: (Object error) => error as MonaryoException,
  );

  /// Kuyruk boşalana kadar gönderir; olaylar sunucuya ulaşmış olur.
  Future<void> flush(Monaryo monaryo) async {
    await settle();
    await monaryo.flushPaywallEvents();
  }

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    log = <String>[];
    now = DateTime.utc(2026, 12, 14, 10);
    eventsStatus = 200;
    server = FakeServer(log)
      ..routes['POST $_eventsPath'] = ((http.Request r) => eventsStatus == 200
          ? jsonResponse('{"accepted":1,"duplicates":0}')
          : jsonResponse('{"status":503,"code":"x","title":"x"}', 503))
      ..routes['POST /sdk/v1/purchases'] = ((_) =>
          jsonResponse(subscriberResponse()))
      ..routes['GET /sdk/v1/subscribers/user_42'] = ((_) =>
          jsonResponse(subscriberResponse()));
  });

  tearDown(() async {
    if (Monaryo.isConfigured) await Monaryo.instance.dispose();
    MonaryoLog.level = MonaryoLogLevel.warn;
    MonaryoLog.writer = null;
    debugCheckoutPageOverride = null;
    debugDefaultTargetPlatformOverride = null;
  });

  group('hata nedenleri (sözleşme 7.5)', () {
    test('Play Billing yanıtları neden ve ham koda eşlenir', () {
      const Map<String, (String, String)> expected = <String, (String, String)>{
        'userCanceled': ('cancelled', 'USER_CANCELED(1)'),
        'networkError': ('network_error', 'NETWORK_ERROR(12)'),
        'serviceUnavailable': ('store_unavailable', 'SERVICE_UNAVAILABLE(2)'),
        'serviceDisconnected': (
          'store_unavailable',
          'SERVICE_DISCONNECTED(-1)',
        ),
        'serviceTimeout': ('store_unavailable', 'SERVICE_TIMEOUT(-3)'),
        'billingUnavailable': ('billing_unavailable', 'BILLING_UNAVAILABLE(3)'),
        'featureNotSupported': (
          'feature_not_supported',
          'FEATURE_NOT_SUPPORTED(-2)',
        ),
        'itemUnavailable': ('product_not_available', 'ITEM_UNAVAILABLE(4)'),
        'itemAlreadyOwned': ('product_already_owned', 'ITEM_ALREADY_OWNED(7)'),
        'itemNotOwned': ('product_not_owned', 'ITEM_NOT_OWNED(8)'),
        'developerError': ('developer_error', 'DEVELOPER_ERROR(5)'),
        'error': ('store_problem', 'ERROR(6)'),
      };
      for (final MapEntry<String, (String, String)> e in expected.entries) {
        final StoreFailure failure = StoreFailure.fromPlayBilling(
          'BillingResponse.${e.key}',
        )!;
        expect(failure.reason, e.value.$1, reason: e.key);
        expect(failure.storeCode, e.value.$2, reason: e.key);
      }
      // Geri yüklemede eklenti birden çok yanıtı virgülle birleştirir.
      expect(
        StoreFailure.fromPlayBilling(
          'BillingResponse.serviceDisconnected, BillingResponse.error',
        )!.storeCode,
        'SERVICE_DISCONNECTED(-1)',
      );
      final StoreFailure unknown = StoreFailure.fromPlayBilling(
        'BillingResponse.somethingNew',
      )!;
      expect(unknown.reason, 'store_problem');
      expect(unknown.storeCode, 'BillingResponse.somethingNew');
      expect(StoreFailure.fromPlayBilling(null), isNull);
      expect(StoreFailure.fromPlayBilling('BillingResponse.ok'), isNull);
      expect(StoreFailure.fromPlayBilling('başka bir ileti'), isNull);
    });

    test('StoreKit hataları neden ve ham koda eşlenir', () {
      const Map<(String, String), (String, String)> expected =
          <(String, String), (String, String)>{
            ('userCancelled', 'StoreKitError'): (
              'cancelled',
              'StoreKitError.userCancelled',
            ),
            ('purchaseNotAllowed', 'PurchaseError'): (
              'billing_unavailable',
              'PurchaseError.purchaseNotAllowed',
            ),
            ('unsupported', 'StoreKitError'): (
              'feature_not_supported',
              'StoreKitError.unsupported',
            ),
            ('productUnavailable', 'PurchaseError'): (
              'product_not_available',
              'PurchaseError.productUnavailable',
            ),
            ('notAvailableInStorefront', 'StoreKitError'): (
              'product_not_available',
              'StoreKitError.notAvailableInStorefront',
            ),
            ('ineligibleForOffer', 'PurchaseError'): (
              'offer_not_eligible',
              'PurchaseError.ineligibleForOffer',
            ),
            ('invalidOfferIdentifier', 'PurchaseError'): (
              'offer_invalid',
              'PurchaseError.invalidOfferIdentifier',
            ),
            ('invalidOfferPrice', 'PurchaseError'): (
              'offer_invalid',
              'PurchaseError.invalidOfferPrice',
            ),
            ('invalidOfferSignature', 'PurchaseError'): (
              'offer_invalid',
              'PurchaseError.invalidOfferSignature',
            ),
            ('missingOfferParameters', 'PurchaseError'): (
              'offer_invalid',
              'PurchaseError.missingOfferParameters',
            ),
            ('notEntitled', 'StoreKitError'): (
              'not_entitled',
              'StoreKitError.notEntitled',
            ),
            ('invalidQuantity', 'PurchaseError'): (
              'developer_error',
              'PurchaseError.invalidQuantity',
            ),
            ('unknown', 'StoreKitError'): (
              'store_problem',
              'StoreKitError.unknown',
            ),
            ('yeniBirDurum', 'Product.PurchaseError'): (
              'store_problem',
              'PurchaseError.yeniBirDurum',
            ),
          };
      for (final MapEntry<(String, String), (String, String)> e
          in expected.entries) {
        final StoreFailure failure = StoreFailure.fromStoreKit(
          PlatformException(code: e.key.$1, message: e.key.$2),
        );
        expect(failure.reason, e.value.$1, reason: e.key.$1);
        expect(failure.storeCode, e.value.$2, reason: e.key.$1);
      }
    });

    test('StoreKit hatasının ilişkili değeri ham koda sızmaz', () {
      final StoreFailure network = StoreFailure.fromStoreKit(
        PlatformException(
          code:
              'networkError(Foundation.URLError(_nsError: Error '
              'Domain=NSURLErrorDomain Code=-1009 "ali@example.com"))',
          message: 'StoreKitError',
          details: 'Stacktrace: gizli',
        ),
      );
      expect(network.reason, 'network_error');
      expect(network.storeCode, 'StoreKitError.networkError');

      final StoreFailure system = StoreFailure.fromStoreKit(
        PlatformException(
          code: 'systemError(ali@example.com)',
          message: 'StoreKitError',
        ),
      );
      expect(system.reason, 'store_problem');
      expect(system.storeCode, 'StoreKitError.systemError');

      // Tür adı tanınmıyorsa ad da bildirilmez.
      final StoreFailure foreign = StoreFailure.fromStoreKit(
        PlatformException(code: 'ali@example.com', message: 'Hata iletisi'),
      );
      expect(foreign.reason, 'store_problem');
      expect(foreign.storeCode, isNull);
    });

    test('eklenti kodları ve NSError', () {
      StoreFailure of(String code, {Object? details}) =>
          StoreFailure.fromStoreKit(
            PlatformException(code: code, message: 'ileti', details: details),
          );
      expect(
        of('storekit2_failed_to_fetch_product').reason,
        'product_not_available',
      );
      expect(
        of('storekit2_failed_to_fetch_product').storeCode,
        'storekit2_failed_to_fetch_product',
      );
      expect(
        of('storekit2_unsupported_platform_version').reason,
        'feature_not_supported',
      );
      expect(of('storekit_duplicate_product_object').reason, 'store_problem');
      // Eşitleme hatasında asıl StoreKit hatası `details` içindedir.
      final StoreFailure sync = of(
        'storekit2_failed_to_sync_to_app_store',
        details: 'userCancelled',
      );
      expect(sync.reason, 'cancelled');
      expect(sync.storeCode, 'storekit2_failed_to_sync_to_app_store');

      final StoreFailure url = of(
        'Error Domain=NSURLErrorDomain Code=-1009 "İnternet yok"',
      );
      expect(url.reason, 'network_error');
      expect(url.storeCode, 'NSURLErrorDomain(-1009)');
      expect(StoreFailure.fromNSError('SKErrorDomain', 2).reason, 'cancelled');
      expect(
        StoreFailure.fromNSError('SKErrorDomain', 4).reason,
        'billing_unavailable',
      );
      expect(
        StoreFailure.fromNSError('SKErrorDomain', 5).storeCode,
        'SKErrorDomain(5)',
      );
      expect(
        StoreFailure.fromNSError('SKErrorDomain', 18).reason,
        'offer_not_eligible',
      );
      expect(
        StoreFailure.fromNSError('SKErrorDomain', 0).reason,
        'store_problem',
      );
    });

    test('ham kod en çok 80 yazdırılabilir ASCII karakterdir', () {
      expect(sanitizeStoreCode('SERVICE_UNAVAILABLE(2)'), isNotNull);
      expect(sanitizeStoreCode('a' * 80), isNotNull);
      expect(sanitizeStoreCode('a' * 81), isNull);
      expect(sanitizeStoreCode(' ERROR(6)'), isNull);
      expect(sanitizeStoreCode('hata: ödeme'), isNull);
      expect(sanitizeStoreCode('satır\nsonu'), isNull);
      expect(sanitizeStoreCode(''), isNull);
      expect(sanitizeStoreCode(null), isNull);
    });

    test('hata alanları isteğe bağlıdır ve kopyada korunur', () {
      const MonaryoException plain = MonaryoException(code: 'network_error');
      expect(plain.failureReason, isNull);
      expect(plain.storeCode, isNull);

      const MonaryoPurchaseCancelled cancelled = MonaryoPurchaseCancelled();
      expect(cancelled.code, 'purchase_cancelled');
      expect(cancelled.failureReason, 'cancelled');
      expect(cancelled.storeCode, isNull);

      final MonaryoException copy = withIdempotencyKey(
        const MonaryoException(
          code: 'store_error',
          failureReason: 'store_unavailable',
          storeCode: 'SERVICE_UNAVAILABLE(2)',
        ),
        'key-1',
      );
      expect(copy.failureReason, 'store_unavailable');
      expect(copy.storeCode, 'SERVICE_UNAVAILABLE(2)');
      expect(copy.idempotencyKey, 'key-1');
    });

    test('akıştan gelen Play hatası kodu değiştirmeden neden taşır', () async {
      final Monaryo m = await configure(platform: MonaryoPlatform.android);
      store.onBuy = (_) => const <StoreTransaction>[
        StoreTransaction(
          productId: '',
          status: StoreTransactionStatus.error,
          errorCode: 'purchase_error',
          errorMessage: 'BillingResponse.serviceUnavailable',
          failureReason: 'store_unavailable',
          storeCode: 'SERVICE_UNAVAILABLE(2)',
        ),
      ];
      final MonaryoException e = await failure(
        m.purchase(package('premium_annual')),
      );
      expect(e.code, 'store_error');
      expect(e.failureReason, 'store_unavailable');
      expect(e.storeCode, 'SERVICE_UNAVAILABLE(2)');

      // Mağaza katmanı neden vermediyse `store_problem`.
      store.onBuy = (_) => const <StoreTransaction>[
        StoreTransaction(productId: '', status: StoreTransactionStatus.error),
      ];
      final MonaryoException unknown = await failure(
        m.purchase(package('premium_annual')),
      );
      expect(unknown.code, 'store_error');
      expect(unknown.failureReason, 'store_problem');
      expect(unknown.storeCode, isNull);
    });

    test('StoreKit çağrı hatası neden ve ham kodla sarılır', () async {
      final Monaryo m = await configure();
      store.buyError = PlatformException(
        code: 'purchaseNotAllowed',
        message: 'PurchaseError',
      );
      final MonaryoException e = await failure(
        m.purchase(package('com.acme.premium.annual')),
      );
      expect(e.code, 'store_error');
      expect(e.failureReason, 'billing_unavailable');
      expect(e.storeCode, 'PurchaseError.purchaseNotAllowed');

      await flush(m);
      final Map<String, dynamic> event = sent().single;
      expect(event['type'], 'purchase_failed');
      expect(event['errorCode'], 'billing_unavailable');
      expect(event['storeCode'], 'PurchaseError.purchaseNotAllowed');
    });
  });

  group('aboneye bağlama (sözleşme 7.6)', () {
    test('user_42 için sabit vektörler', () {
      expect(monaryoObfuscatedAccountId('user_42'), _user42Sha256);
      expect(monaryoAppAccountToken('user_42'), _user42AppAccountToken);
      // Sürüm 5, RFC 4122 varyantı, küçük harf.
      expect(
        monaryoAppAccountToken('user_42'),
        matches(
          RegExp(
            r'^[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-[89ab][0-9a-f]{3}-'
            r'[0-9a-f]{12}$',
          ),
        ),
      );
      expect(
        monaryoAppAccountToken(r'$anon:3f1c0000-0000-4000-8000-000000000000'),
        isNot(_user42AppAccountToken),
      );
    });

    test('Android: obfuscatedAccountId SHA-256 onaltılık özetidir', () async {
      final _FakeIap iap = _FakeIap();
      final InAppPurchaseStore play = InAppPurchaseStore(
        inAppPurchase: iap,
        platform: MonaryoPlatform.android,
      );
      await play.buy(product('premium_annual'), consumable: false);
      expect(iap.bought.single.applicationUserName, isNull);

      play.bindAppUserId('user_42');
      await play.buy(product('premium_annual'), consumable: false);
      await play.buy(product('coins_100'), consumable: true);
      expect(iap.bought[1].applicationUserName, _user42Sha256);
      expect(iap.bought[2].applicationUserName, _user42Sha256);
    });

    test('iOS: appAccountToken türetilmiş UUID değeridir', () async {
      final _FakeIap iap = _FakeIap();
      final InAppPurchaseStore appStore = InAppPurchaseStore(
        inAppPurchase: iap,
        platform: MonaryoPlatform.ios,
      )..bindAppUserId('user_42');
      await appStore.buy(product('com.acme.premium.annual'), consumable: false);
      expect(iap.bought.single.applicationUserName, _user42AppAccountToken);
    });

    test(
      'kimlik her satın almadan önce, logIn sonrası yenisiyle verilir',
      () async {
        final Monaryo m = await configure();
        store.onBuy = (ProductDetails p) => <StoreTransaction>[
          _purchased(p.id),
        ];
        await m.purchase(package('com.acme.premium.annual'));
        expect(store.bound, <String>['user_42']);

        server.routes['POST /sdk/v1/subscribers/user_42/identify'] = (_) =>
            jsonResponse(
              subscriberResponse(
                appUserId: 'user_43',
                extra: <String, dynamic>{'created': false},
              ),
            );
        await m.logIn('user_43');
        await m.purchase(package('com.acme.premium.annual'));
        expect(store.bound, <String>['user_42', 'user_43']);
      },
    );
  });

  group('satın alma denemesi olayları (sözleşme 3.6.1)', () {
    test('başarılı satın alma purchase_completed gönderir', () async {
      final Monaryo m = await configure();
      store.onBuy = (ProductDetails p) => <StoreTransaction>[_purchased(p.id)];
      await m.purchase(package('com.acme.premium.annual'));
      await flush(m);

      final Map<String, dynamic> event = sent().single;
      expect(
        event['id'],
        matches(
          RegExp(
            r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-'
            r'[0-9a-f]{12}$',
          ),
        ),
      );
      final String locale = event.remove('locale') as String;
      expect(locale, isNotEmpty);
      expect(event..remove('id'), <String, dynamic>{
        'type': 'purchase_completed',
        'appUserId': 'user_42',
        'occurredAt': '2026-12-14T10:00:00Z',
        'store': 'apple',
        'productId': 'com.acme.premium.annual',
        'offeringId': 'default',
        'packageId': r'$annual',
      });
      expect(m.pendingPurchaseEvents, isEmpty);
    });

    test('iptal, bekleme ve mağaza hatası ayrı olaylardır', () async {
      final Monaryo m = await configure(platform: MonaryoPlatform.android);
      final Package p = package('premium_annual');

      store.onBuy = (_) => const <StoreTransaction>[
        StoreTransaction(
          productId: '',
          status: StoreTransactionStatus.canceled,
          failureReason: 'cancelled',
          storeCode: 'USER_CANCELED(1)',
        ),
      ];
      final MonaryoException cancelled = await failure(m.purchase(p));
      expect(cancelled, isA<MonaryoPurchaseCancelled>());
      expect(cancelled.failureReason, 'cancelled');
      expect(cancelled.storeCode, 'USER_CANCELED(1)');

      store.onBuy = (ProductDetails d) => <StoreTransaction>[
        StoreTransaction(
          productId: d.id,
          status: StoreTransactionStatus.pending,
        ),
      ];
      final MonaryoException pending = await failure(m.purchase(p));
      expect(pending.code, 'payment_pending');
      expect(pending.failureReason, 'pending');

      store.onBuy = (_) => const <StoreTransaction>[
        StoreTransaction(
          productId: '',
          status: StoreTransactionStatus.error,
          failureReason: 'product_already_owned',
          storeCode: 'ITEM_ALREADY_OWNED(7)',
        ),
      ];
      await failure(m.purchase(p));
      await flush(m);

      final List<Map<String, dynamic>> events = sent();
      expect(sentTypes(), <String>[
        'purchase_cancelled',
        'purchase_pending',
        'purchase_failed',
      ]);
      for (final Map<String, dynamic> e in events) {
        expect(e['store'], 'google');
        expect(e['productId'], 'premium_annual');
      }
      // `errorCode` ve `storeCode` yalnız başarısız olayda gider.
      expect(events[0].containsKey('errorCode'), isFalse);
      expect(events[0].containsKey('storeCode'), isFalse);
      expect(events[1].containsKey('errorCode'), isFalse);
      expect(events[2]['errorCode'], 'product_already_owned');
      expect(events[2]['storeCode'], 'ITEM_ALREADY_OWNED(7)');
    });

    test("Monaryo'nun reddi ve ulaşılamaması", () async {
      final Monaryo m = await configure();
      store.onBuy = (ProductDetails p) => <StoreTransaction>[_purchased(p.id)];
      server.routes['POST /sdk/v1/purchases'] = (_) => jsonResponse(
        '{"status":422,"code":"store_verification_failed","title":"x"}',
        422,
      );
      final MonaryoException rejected = await failure(
        m.purchase(package('com.acme.premium.annual')),
      );
      expect(rejected.code, 'store_verification_failed');
      expect(rejected.failureReason, isNull);

      server.routes['POST /sdk/v1/purchases'] = (_) =>
          throw http.ClientException('ağ yok');
      final MonaryoException offline = await failure(
        m.purchase(package('com.acme.premium.annual')),
      );
      expect(offline.code, 'network_error');
      await flush(m);

      expect(sentTypes(), <String>['purchase_failed', 'purchase_failed']);
      expect(sent()[0]['errorCode'], 'store_verification_failed');
      expect(sent()[1]['errorCode'], 'network_error');
      expect(sent()[1].containsKey('storeCode'), isFalse);
    });

    test('bekleyen ödeme sonradan onaylanınca purchase_completed', () async {
      Monaryo m = await configure(platform: MonaryoPlatform.android);
      final Package p = package('premium_annual');
      store.onBuy = (ProductDetails d) => <StoreTransaction>[
        StoreTransaction(
          productId: d.id,
          status: StoreTransactionStatus.pending,
        ),
      ];
      await failure(m.purchase(p));
      await flush(m);
      expect(sentTypes(), <String>['purchase_pending']);

      // Uygulama yeniden açılır; onaylanan işlem bekleyenler arasındadır.
      await m.dispose();
      final _AccountStore reopened =
          _AccountStore(log, platform: MonaryoPlatform.android)
            ..unfinished = <StoreTransaction>[
              _purchased('premium_annual', purchaseToken: 'token-1'),
            ];
      m = await configure(custom: reopened);
      await settle();
      await flush(m);

      expect(sentTypes(), <String>['purchase_pending', 'purchase_completed']);
      final Map<String, dynamic> completed = sent().last;
      expect(completed['store'], 'google');
      expect(completed['productId'], 'premium_annual');
      expect(completed['packageId'], r'$annual');
      expect(completed['offeringId'], 'default');

      // Aynı işlem yeniden görülürse olay yinelenmez.
      reopened.emit(<StoreTransaction>[
        _purchased('premium_annual', purchaseToken: 'token-1'),
      ]);
      await settle();
      await flush(m);
      expect(sentTypes(), hasLength(2));
    });

    test('beklemeyen arka plan işlemi olay üretmez', () async {
      final Monaryo m = await configure();
      store.emit(<StoreTransaction>[_purchased('com.acme.premium.annual')]);
      await settle();
      await flush(m);
      expect(server.requestsTo('POST', '/sdk/v1/purchases'), hasLength(1));
      expect(sent(), isEmpty);
    });

    test('gözlemci kipinde olay gönderilmez', () async {
      final Monaryo m = await configure(observerMode: true);
      await expectLater(
        m.purchase(package('com.acme.premium.annual')),
        throwsA(
          isA<MonaryoException>().having(
            (MonaryoException e) => e.code,
            'code',
            'observer_mode_enabled',
          ),
        ),
      );
      store.restoreResult = <StoreTransaction>[
        _purchased('com.acme.premium.annual'),
      ];
      await m.syncPurchases();
      await flush(m);
      expect(server.requestsTo('POST', '/sdk/v1/purchases'), hasLength(1));
      expect(sent(), isEmpty);
      expect(m.pendingPurchaseEvents, isEmpty);
    });

    test('olay gönderilemese de satın alma sonucu değişmez', () async {
      eventsStatus = 503;
      final Monaryo m = await configure();
      store.onBuy = (ProductDetails p) => <StoreTransaction>[_purchased(p.id)];
      final CustomerInfo info = await m.purchase(
        package('com.acme.premium.annual'),
      );
      expect(info.isEntitled('premium'), isTrue);
      await flush(m);

      // Olay kuyrukta kalır ve sonra aynı kimlikle gönderilir.
      final PurchaseEvent queued = m.pendingPurchaseEvents.single;
      expect(queued.type, PurchaseEventType.purchaseCompleted);
      eventsStatus = 200;
      await flush(m);
      expect(m.pendingPurchaseEvents, isEmpty);
      expect(sent().last['id'], queued.id);
    });

    test('ön koşul hatası deneme sayılmaz', () async {
      final Monaryo m = await configure();
      final Package p = package('com.acme.premium.annual');
      final Future<MonaryoException> first = failure(m.purchase(p));
      await settle();
      final MonaryoException second = await failure(m.purchase(p));
      expect(second.code, 'purchase_in_progress');
      store.emit(const <StoreTransaction>[
        StoreTransaction(
          productId: 'com.acme.premium.annual',
          status: StoreTransactionStatus.canceled,
        ),
      ]);
      await first;
      await flush(m);
      expect(sentTypes(), <String>['purchase_cancelled']);
    });

    test('Test Store satın alması store: test ile bildirilir', () async {
      server.routes['POST /sdk/v1/test-store/purchases'] = (_) =>
          jsonResponse(subscriberResponse());
      final Monaryo m = await configure(useTestStore: true);
      await m.purchase(package('premium_annual:annual-base'));
      await m.restorePurchases();
      await flush(m);

      expect(sentTypes(), <String>['purchase_completed', 'restore_completed']);
      expect(sent().first['store'], 'test');
      expect(sent().first['productId'], 'premium_annual');
      expect(sent().last['store'], 'test');
    });

    test('geri yükleme sonucu ürün kimliği olmadan bildirilir', () async {
      final Monaryo m = await configure(platform: MonaryoPlatform.android);
      await m.restorePurchases();
      store.restoreError = const MonaryoException(
        code: 'store_error',
        failureReason: 'store_unavailable',
        storeCode: 'SERVICE_DISCONNECTED(-1)',
      );
      final MonaryoException e = await failure(m.restorePurchases());
      expect(e.code, 'store_error');
      await flush(m);

      expect(sentTypes(), <String>['restore_completed', 'restore_failed']);
      final Map<String, dynamic> completed = sent().first;
      expect(completed['store'], 'google');
      expect(completed.containsKey('productId'), isFalse);
      expect(completed.containsKey('errorCode'), isFalse);
      final Map<String, dynamic> failed = sent().last;
      expect(failed.containsKey('productId'), isFalse);
      expect(failed['errorCode'], 'store_unavailable');
      expect(failed['storeCode'], 'SERVICE_DISCONNECTED(-1)');
    });

    test(
      'paywall bağlamı purchase_started sonrasındaki denemeye eklenir',
      () async {
        final Monaryo m = await configure();
        final Offering offering = paywallOffering();
        final Package p = offering.availablePackages.first;
        store.onBuy = (ProductDetails d) => <StoreTransaction>[
          _purchased(d.id),
        ];

        await m.trackPaywallEvent(
          PaywallEventType.purchaseStarted,
          offering: offering,
          packageId: p.identifier,
          locale: 'tr-TR',
        );
        await m.purchase(p);
        // Bağlam bir kez kullanılır: paywall dışı ikinci denemede yoktur.
        await m.purchase(p);
        await flush(m);

        final List<Map<String, dynamic>> purchases = sent()
            .where(
              (Map<String, dynamic> e) => e['type'] == 'purchase_completed',
            )
            .toList();
        expect(purchases, hasLength(2));
        final OfferingPaywall paywall = offering.paywall!;
        expect(purchases[0]['paywallId'], paywall.id);
        expect(purchases[0]['paywallVersion'], paywall.version);
        expect(purchases[0]['experimentId'], 'exp_1');
        expect(purchases[0]['variant'], 'b');
        expect(purchases[0]['locale'], 'tr-TR');
        expect(purchases[0]['packageId'], p.identifier);
        expect(purchases[1].containsKey('paywallId'), isFalse);
        expect(purchases[1].containsKey('experimentId'), isFalse);
        expect(purchases[1]['offeringId'], 'default');
      },
    );

    test('changeSubscription ve teklifli satın alma tek olay üretir', () async {
      final FakeOfferStore offers = FakeOfferStore(log)
        ..onBuy = (ProductDetails p) => <StoreTransaction>[_purchased(p.id)];
      final Monaryo m = await configure(custom: offers);
      await m.changeSubscription(package('com.acme.premium.annual'));

      offers.buyWithOfferError = const MonaryoException(
        code: 'offer_not_eligible',
        failureReason: 'offer_not_eligible',
      );
      final StoreOffer winBack = StoreOffer.fromJson(const <String, dynamic>{
        'store': 'apple',
        'kind': 'win_back',
        'productId': 'com.acme.premium.annual',
        'offerIdentifier': 'winback1',
        'isEligible': true,
        'requiresSignature': false,
      });
      final MonaryoException e = await failure(
        m.purchase(package('com.acme.premium.annual'), offer: winBack),
      );
      expect(e.code, 'offer_not_eligible');
      await flush(m);

      expect(sentTypes(), <String>['purchase_completed', 'purchase_failed']);
      expect(sent().last['errorCode'], 'offer_not_eligible');
    });

    test('kuyruktaki olay kalıcıdır ve yeniden çözülür', () async {
      eventsStatus = 503;
      Monaryo m = await configure(platform: MonaryoPlatform.android);
      store.onBuy = (_) => const <StoreTransaction>[
        StoreTransaction(
          productId: '',
          status: StoreTransactionStatus.error,
          failureReason: 'network_error',
          storeCode: 'NETWORK_ERROR(12)',
        ),
      ];
      await failure(m.purchase(package('premium_annual')));
      await flush(m);
      await m.dispose();

      m = await configure(platform: MonaryoPlatform.android);
      final PurchaseEvent event = m.pendingPurchaseEvents.single;
      expect(event.type, PurchaseEventType.purchaseFailed);
      expect(event.store, 'google');
      expect(event.productId, 'premium_annual');
      expect(event.errorCode, 'network_error');
      expect(event.storeCode, 'NETWORK_ERROR(12)');
      expect(event.context.packageId, r'$annual');
      expect(m.pendingPaywallEvents, isEmpty);
      expect(m.pendingFlowEvents, isEmpty);
    });
  });

  group('web ödemesi olayları', () {
    Package webPackage() => Package(
      identifier: r'$annual',
      offeringIdentifier: 'default',
      platformProductId: 'web_annual',
      productDetails: webProductDetails(_webAnnual, 'tr'),
      webProduct: _webAnnual,
    );

    late List<String> statuses;

    Future<Monaryo> configureWeb({
      Duration timeout = const Duration(seconds: 5),
    }) async {
      if (Monaryo.isConfigured) await Monaryo.instance.dispose();
      return Monaryo.configure(
        apiKey: testApiKey,
        appUserId: 'user_42',
        baseUrl: 'https://api.example.com',
        httpClient: server.client,
        clock: () => now,
        retryBaseDelay: Duration.zero,
        openCheckoutUrl: (_) {},
        checkoutPollInterval: const Duration(milliseconds: 2),
        checkoutPollTimeout: timeout,
        entitlementVerification: EntitlementVerificationMode.disabled,
      );
    }

    Future<void> until(bool Function() test) async {
      for (int i = 0; i < 1000 && !test(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      expect(test(), isTrue, reason: 'beklenen durum oluşmadı');
    }

    setUp(() {
      statuses = <String>['open'];
      server
        ..routes['POST $_checkoutsPath'] = ((_) =>
            jsonResponse(_checkout('open'), 201))
        ..routes['GET $_checkoutsPath/chk_1'] = ((_) => jsonResponse(
          _checkout(
            statuses.length > 1 ? statuses.removeAt(0) : statuses.first,
          ),
        ));
    });

    test('masaüstü: tamamlanma, bekleme, başarısızlık ve vazgeçme', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      statuses = <String>['open', 'completed'];
      Monaryo m = await configureWeb();
      await m.purchase(webPackage());
      await flush(m);
      expect(sentTypes(), <String>['purchase_completed']);
      expect(sent().single['store'], 'stripe');
      expect(sent().single['productId'], 'web_annual');
      expect(sent().single['offeringId'], 'default');
      expect(sent().single['packageId'], r'$annual');
      expect(sent().single['appUserId'], 'user_42');

      statuses = <String>['open', 'failed'];
      final MonaryoException failed = await failure(m.purchase(webPackage()));
      expect(failed.code, 'store_error');
      expect(failed.failureReason, 'store_problem');
      await flush(m);
      expect(sentTypes().last, 'purchase_failed');
      expect(sent().last['errorCode'], 'store_problem');

      statuses = <String>['open'];
      final CheckoutCancellation cancellation = CheckoutCancellation();
      final Future<MonaryoException> cancelled = failure(
        m.purchase(
          webPackage(),
          options: PurchaseOptions(cancellation: cancellation),
        ),
      );
      await until(
        () => server.requestsTo('GET', '$_checkoutsPath/chk_1').length > 3,
      );
      cancellation.cancel();
      expect(await cancelled, isA<MonaryoPurchaseCancelled>());
      await flush(m);
      expect(sentTypes().last, 'purchase_cancelled');

      m = await configureWeb(timeout: const Duration(milliseconds: 20));
      final MonaryoException pending = await failure(m.purchase(webPackage()));
      expect(pending.code, 'payment_pending');
      expect(pending.failureReason, 'pending');
      await flush(m);
      expect(sentTypes(), <String>[
        'purchase_completed',
        'purchase_failed',
        'purchase_cancelled',
        'purchase_pending',
      ]);
    });

    test('oturumu açmayı sunucu reddederse sunucu kodu bildirilir', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      server.routes['POST $_checkoutsPath'] = (_) => jsonResponse(
        '{"status":409,"code":"already_subscribed","title":"x"}',
        409,
      );
      final Monaryo m = await configureWeb();
      final MonaryoException e = await failure(m.purchase(webPackage()));
      expect(e.code, 'already_subscribed');
      await flush(m);
      expect(sent().single['type'], 'purchase_failed');
      expect(sent().single['store'], 'stripe');
      expect(sent().single['errorCode'], 'already_subscribed');
      expect(sent().single.containsKey('storeCode'), isFalse);
    });

    test('aynı sekme: sonuç dönüşte bir kez bildirilir', () async {
      final _FakePage page = _FakePage();
      debugCheckoutPageOverride = page;
      Monaryo m = await configureWeb();
      unawaited(m.purchase(webPackage()).then((_) {}, onError: (_) {}));
      await until(() => page.assigned.isNotEmpty);
      await m.dispose();
      await settle();
      expect(sent(), isEmpty);

      // Sayfa yenilenir ama kullanıcı ödemeden dönmemiştir: sonuç yok.
      m = await configureWeb();
      expect((await m.resumeCheckout())!.status, ResumeCheckoutStatus.pending);
      await flush(m);
      expect(sent(), isEmpty);
      await m.dispose();

      page.href = '$_pageUrl?monaryo_checkout=chk_1';
      statuses = <String>['processing', 'completed'];
      m = await configureWeb();
      expect(
        (await m.resumeCheckout())!.status,
        ResumeCheckoutStatus.completed,
      );
      await m.resumeCheckout();
      await flush(m);

      // Paket bağlamı cihazdaki oturum kaydından gelir.
      final Map<String, dynamic> event = sent().single;
      expect(event['type'], 'purchase_completed');
      expect(event['store'], 'stripe');
      expect(event['productId'], 'web_annual');
      expect(event['packageId'], r'$annual');
      expect(event['offeringId'], 'default');
    });

    test('aynı sekme: vazgeçme yenilemede yinelenmez', () async {
      final _FakePage page = _FakePage();
      debugCheckoutPageOverride = page;
      Monaryo m = await configureWeb();
      unawaited(m.purchase(webPackage()).then((_) {}, onError: (_) {}));
      await until(() => page.assigned.isNotEmpty);
      await m.dispose();

      page.href =
          '$_pageUrl?monaryo_checkout=chk_1&monaryo_checkout_result=cancelled';
      m = await configureWeb();
      expect(
        (await m.resumeCheckout())!.status,
        ResumeCheckoutStatus.cancelled,
      );
      await flush(m);
      expect(sentTypes(), <String>['purchase_cancelled']);
      await m.dispose();

      // Yenilemede saklanan oturum yeniden sorulur; süresi dolmuş olsa da aynı
      // vazgeçme ikinci kez bildirilmez.
      statuses = <String>['expired'];
      m = await configureWeb();
      expect((await m.resumeCheckout())!.status, ResumeCheckoutStatus.expired);
      await flush(m);
      expect(sentTypes(), <String>['purchase_cancelled']);
    });
  });

  group('günlük düzeyi', () {
    late List<(MonaryoLogLevel, String)> lines;

    setUp(() {
      lines = <(MonaryoLogLevel, String)>[];
      MonaryoLog.writer =
          (
            MonaryoLogLevel level,
            String message,
            Object? error,
            StackTrace? stackTrace,
          ) => lines.add((level, message));
    });

    void writeAll() {
      MonaryoLog.error('hata');
      MonaryoLog.warn('uyarı');
      MonaryoLog.info('bilgi');
      MonaryoLog.debug('ayrıntı');
    }

    test('varsayılan warn; seçilen düzey ve daha önemlileri yazılır', () {
      expect(Monaryo.logLevel, MonaryoLogLevel.warn);
      writeAll();
      expect(lines.map(((MonaryoLogLevel, String) l) => l.$2), <String>[
        'hata',
        'uyarı',
      ]);

      const Map<MonaryoLogLevel, int> expected = <MonaryoLogLevel, int>{
        MonaryoLogLevel.none: 0,
        MonaryoLogLevel.error: 1,
        MonaryoLogLevel.warn: 2,
        MonaryoLogLevel.info: 3,
        MonaryoLogLevel.debug: 4,
      };
      for (final MapEntry<MonaryoLogLevel, int> e in expected.entries) {
        lines.clear();
        Monaryo.logLevel = e.key;
        writeAll();
        expect(lines, hasLength(e.value), reason: e.key.name);
      }
    });

    test(
      'configure düzeyi ayarlar; verilmezse geçerli düzey korunur',
      () async {
        store = _AccountStore(log);
        await Monaryo.configure(
          apiKey: testApiKey,
          appUserId: 'user_42',
          baseUrl: 'https://api.example.com',
          httpClient: server.client,
          store: store,
          logLevel: MonaryoLogLevel.debug,
        );
        expect(Monaryo.logLevel, MonaryoLogLevel.debug);
        await configure();
        expect(Monaryo.logLevel, MonaryoLogLevel.debug);
      },
    );

    test('SDK satırları düzeye bağlıdır', () async {
      // Reddedilen olay uyarı, kuyruğa alma ayrıntı düzeyindedir.
      server.routes['POST $_eventsPath'] = (_) =>
          jsonResponse('{"status":400,"code":"invalid_json","title":"x"}', 400);
      Monaryo.logLevel = MonaryoLogLevel.debug;
      Monaryo m = await configure();
      store.onBuy = (ProductDetails p) => <StoreTransaction>[_purchased(p.id)];
      await m.purchase(package('com.acme.premium.annual'));
      await flush(m);
      expect(
        lines,
        contains((
          MonaryoLogLevel.debug,
          'purchase_completed olayı kuyruğa alındı',
        )),
      );
      expect(
        lines.where(((MonaryoLogLevel, String) l) {
          return l.$1 == MonaryoLogLevel.warn;
        }),
        isNotEmpty,
      );
      // Günlükte kimlik ya da anahtar yoktur.
      for (final (MonaryoLogLevel, String) line in lines) {
        expect(line.$2, isNot(contains('user_42')));
        expect(line.$2, isNot(contains(testApiKey)));
      }

      lines.clear();
      Monaryo.logLevel = MonaryoLogLevel.none;
      m = await configure();
      store.onBuy = (ProductDetails p) => <StoreTransaction>[_purchased(p.id)];
      await m.purchase(package('com.acme.premium.annual'));
      await flush(m);
      expect(lines, isEmpty);
    });
  });
}
