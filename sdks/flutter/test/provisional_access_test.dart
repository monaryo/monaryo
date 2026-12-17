import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:monaryo_flutter/monaryo_flutter.dart';
import 'package:monaryo_flutter/src/store/provisional_access.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_helpers.dart';

const String annual = 'com.acme.premium.annual';
const String userId = 'user_42';

Map<String, dynamic> productMap({
  String environment = 'production',
  String store = 'apple',
  String productId = annual,
  int max = 259200,
  int? accessSeconds,
}) => <String, dynamic>{
  'environment': environment,
  'maxAccessSeconds': max,
  'products': <Map<String, dynamic>>[
    <String, dynamic>{
      'store': store,
      'productId': productId,
      'entitlements': <String>['premium'],
      'accessSeconds': ?accessSeconds,
    },
  ],
};

/// Yanıtlarını imzalayan sunucu ve mağazayla SDK örneğini kurar.
class Env {
  Env(this.signer, {this.platform = MonaryoPlatform.ios}) {
    store = FakeStore(<String>[], platform: platform)
      ..products = <String, ProductDetails>{
        annual: product(annual),
        'premium_annual:annual-base': product('premium_annual'),
      };
    server = FakeServer(<String>[])..fallback = _handle;
  }

  final TestSigner signer;
  final MonaryoPlatform platform;
  late final FakeStore store;
  late final FakeServer server;
  DateTime now = DateTime.utc(2026, 12, 14, 12);
  Object? map = productMap();
  bool signed = true;
  bool down = false;

  /// `null` ise satın alma ucuna ulaşılamaz.
  int? purchaseStatus;
  late Monaryo monaryo;

  Future<http.Response> _handle(http.Request request) async {
    if (down) throw http.ClientException('bağlantı yok');
    String body = jsonEncode(<String, dynamic>{
      'subscriber': <String, dynamic>{
        ...subscriberJson(),
        'entitlements': <String, dynamic>{},
      },
      'created': true,
    });
    int status = 200;
    switch (request.url.path) {
      case '/sdk/v1/offerings':
        body = jsonEncode(<String, dynamic>{
          ...jsonDecode(offeringsResponse) as Map<String, dynamic>,
          'productEntitlements': ?map,
        });
        if (!signed) return jsonResponse(body);
      case '/sdk/v1/purchases':
        final int? code = purchaseStatus;
        if (code == null) throw http.ClientException('bağlantı yok');
        status = code;
        body = code == 200
            ? subscriberResponse()
            : '{"status":$code,"code":"x"}';
      case '/sdk/v1/events':
        throw http.ClientException('olaylar kuyrukta kalsın');
    }
    return signer.respond(request, body, status: status, signedAt: now);
  }

  Future<void> configure({
    String? appUserId = userId,
    EntitlementVerificationMode mode =
        EntitlementVerificationMode.informational,
    bool? offline,
    bool observer = false,
    Set<String> consumables = const <String>{},
  }) async {
    monaryo = await Monaryo.configure(
      apiKey: testApiKey,
      appUserId: appUserId,
      store: store,
      httpClient: server.client,
      clock: () => now,
      retryBaseDelay: Duration.zero,
      entitlementVerification: mode,
      signingPublicKeys: <String>[signer.publicKeyBase64],
      offlinePurchaseAccess: offline,
      observerMode: observer,
      consumableProductIds: consumables,
    );
  }

  /// StoreKit 2 işlemi; içerik JWS yükünden okunur.
  StoreTransaction apple({
    String id = '1000',
    bool verified = true,
    Map<String, Object?> change = const <String, Object?>{},
  }) {
    final String payload = base64Url
        .encode(
          utf8.encode(
            jsonEncode(<String, Object?>{
              'transactionId': id,
              'productId': annual,
              'environment': 'Production',
              'type': 'Auto-Renewable Subscription',
              'purchaseDate': now.millisecondsSinceEpoch,
              'expiresDate': now
                  .add(const Duration(days: 365))
                  .millisecondsSinceEpoch,
              'appAccountToken': monaryoAppAccountToken(monaryo.appUserId),
              ...change,
            }),
          ),
        )
        .replaceAll('=', '');
    return StoreTransaction(
      productId: annual,
      status: StoreTransactionStatus.purchased,
      transactionId: id,
      signedTransaction: 'e30.$payload.c2ln',
      isDeviceVerified: verified,
    );
  }

  StoreTransaction google({
    bool verified = true,
    bool acknowledged = false,
    String? account,
  }) => StoreTransaction(
    productId: 'premium_annual',
    status: StoreTransactionStatus.purchased,
    purchaseToken: 'tok-1',
    isSubscription: true,
    isFinished: acknowledged,
    isDeviceVerified: verified,
    purchasedAt: now,
    accountToken: account ?? monaryoObfuscatedAccountId(userId),
  );

  Package? _package;

  Future<void> load() async {
    _package = (await monaryo.getOfferings()).current!.availablePackages.first;
  }

  /// Akıştaki işlem, eklentideki gibi doğrulama durumu taşımaz.
  Future<CustomerInfo> buy(StoreTransaction tx) {
    store.unfinished = <StoreTransaction>[tx];
    store.onBuy = (_) => <StoreTransaction>[
      if (platform == MonaryoPlatform.android)
        tx
      else
        StoreTransaction(
          productId: tx.productId,
          status: tx.status,
          transactionId: tx.transactionId,
          signedTransaction: tx.signedTransaction,
        ),
    ];
    return monaryo.purchase(_package!);
  }

  Future<String?> failure(StoreTransaction tx) async {
    try {
      await buy(tx);
      return null;
    } on MonaryoException catch (e) {
      return e.code;
    }
  }

  List<String> get purchaseBodies => server
      .requestsTo('POST', '/sdk/v1/purchases')
      .map((http.Request r) => r.body)
      .toList();

  Future<List<String>> queuedEvents() async {
    await settle();
    final Set<String> seen = <String>{};
    return <String>[
      for (final http.Request r in server.requestsTo('POST', '/sdk/v1/events'))
        for (final dynamic e
            in (jsonDecode(r.body) as Map<String, dynamic>)['events']
                as List<dynamic>)
          if (seen.add((e as Map<String, dynamic>)['id'] as String))
            e['type'] as String,
    ];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late TestSigner signer;

  setUpAll(() async {
    signer = await TestSigner.fromSeed(List<int>.filled(32, 7));
  });
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    ProvisionalAccess.isDebugBuild = false;
  });
  tearDown(() async {
    ProvisionalAccess.isDebugBuild = kDebugMode;
    if (Monaryo.isConfigured) await Monaryo.instance.dispose();
  });

  Future<Env> ready({
    MonaryoPlatform platform = MonaryoPlatform.ios,
    Object? map,
    bool loads = true,
  }) async {
    final Env env = Env(signer, platform: platform);
    if (map != null) env.map = map;
    await env.configure();
    if (loads) await env.load();
    return env;
  }

  group('geçici hak (sözleşme 7.7)', () {
    test('ağ yokken satın alma hak açar, işlem bitirilmez', () async {
      final Env env = await ready();
      env.down = true;
      final CustomerInfo info = await env.buy(env.apple());
      final EntitlementInfo premium = info.entitlements['premium']!;
      expect(premium.isActive && premium.isProvisional, isTrue);
      expect(premium.willRenew || premium.isSandbox, isFalse);
      expect(premium.expiresAt, env.now.add(const Duration(days: 3)));
      expect(info.hasProvisionalEntitlements, isTrue);
      expect(info.verification, VerificationResult.notRequested);
      expect(env.store.finished, isEmpty);
      expect(await env.queuedEvents(), isEmpty);
      expect((await env.monaryo.getCustomerInfo()).isEntitled('premium'), true);
    });

    test('sunucu dönünce aynı gövde gönderilir ve sunucu kazanır', () async {
      final Env env = await ready();
      await env.buy(env.apple());
      env.purchaseStatus = 200;
      final CustomerInfo info = await env.monaryo.getCustomerInfo(
        forceRefresh: true,
      );
      expect(info.isEntitled('premium'), isFalse);
      expect(env.purchaseBodies.length, greaterThanOrEqualTo(2));
      expect(env.purchaseBodies.toSet(), hasLength(1));
      expect(env.purchaseBodies.last, contains('"presentedOfferingId"'));
      expect(env.store.finished, hasLength(1));
      expect(await env.queuedEvents(), <String>['purchase_completed']);
    });

    test('sunucu reddederse kapanır ve işlem bir daha hak açmaz', () async {
      final Env env = await ready();
      await env.buy(env.apple());
      env.purchaseStatus = 422;
      final CustomerInfo info = await env.monaryo.getCustomerInfo(
        forceRefresh: true,
      );
      expect(info.isEntitled('premium'), isFalse);
      expect(env.store.finished, isEmpty);
      expect(await env.queuedEvents(), <String>['purchase_failed']);
      env.purchaseStatus = null;
      expect(await env.failure(env.apple()), 'network_error');
    });

    test('yalnız 5xx hak açar', () async {
      for (final (int status, bool grants) in <(int, bool)>[
        (500, true),
        (503, true),
        (400, false),
        (401, false),
        (409, false),
        (422, false),
        (429, false),
      ]) {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final Env env = await ready();
        env.purchaseStatus = status;
        expect(
          await env.failure(env.apple()) == null,
          grants,
          reason: '$status',
        );
      }
    });

    test('uygun olmayan StoreKit işlemi hak açmaz', () async {
      final Env env = await ready();
      final int past = env.now
          .subtract(const Duration(seconds: 1))
          .millisecondsSinceEpoch;
      for (final StoreTransaction tx in <StoreTransaction>[
        env.apple(verified: false),
        env.apple(change: <String, Object?>{'revocationDate': past}),
        env.apple(change: <String, Object?>{'isUpgraded': true}),
        env.apple(change: <String, Object?>{'type': 'Consumable'}),
        env.apple(change: <String, Object?>{'appAccountToken': null}),
        env.apple(
          change: <String, Object?>{
            'appAccountToken': monaryoAppAccountToken('user_43'),
          },
        ),
        env.apple(change: <String, Object?>{'environment': 'Sandbox'}),
        env.apple(change: <String, Object?>{'environment': 'Xcode'}),
        env.apple(change: <String, Object?>{'expiresDate': past}),
      ]) {
        expect(await env.failure(tx), 'network_error');
      }
      final CustomerInfo info = await env.monaryo.getCustomerInfo();
      expect(info.hasProvisionalEntitlements, isFalse);
    });

    test('Play satın alması PURCHASED durumunda hak açar', () async {
      final Env env = await ready(
        platform: MonaryoPlatform.android,
        map: productMap(store: 'google', productId: 'premium_annual'),
      );
      for (final StoreTransaction tx in <StoreTransaction>[
        env.google(verified: false),
        env.google(acknowledged: true),
        env.google(account: monaryoObfuscatedAccountId('user_43')),
      ]) {
        expect(await env.failure(tx), 'network_error');
      }
      ProvisionalAccess.isDebugBuild = true;
      expect(await env.failure(env.google()), 'network_error');
      ProvisionalAccess.isDebugBuild = false;
      final CustomerInfo info = await env.buy(env.google());
      expect(info.entitlements['premium']!.store, Store.google);

      // Play satın almayı artık döndürmüyorsa (iade) hak kapanır.
      env.store.unfinished = <StoreTransaction>[];
      final CustomerInfo after = await env.monaryo.getCustomerInfo(
        forceRefresh: true,
      );
      expect(after.isEntitled('premium'), isFalse);
    });

    test('eşleme yoksa, imzasızsa ya da ürünü içermiyorsa açılmaz', () async {
      final Env missing = await ready();
      missing.map = null;
      await missing.load();
      expect(await missing.failure(missing.apple()), 'network_error');
      for (final Object map in <Object>[
        productMap(productId: 'baska'),
        productMap(store: 'google'),
        <String, dynamic>{'products': 'bozuk'},
      ]) {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final Env env = await ready(map: map);
        expect(await env.failure(env.apple()), 'network_error');
      }
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final Env unsigned = Env(signer)..signed = false;
      await unsigned.configure();
      await unsigned.load();
      expect(await unsigned.failure(unsigned.apple()), 'network_error');
    });

    test('varsayılan yalnız informational kipinde açıktır', () async {
      for (final (
            EntitlementVerificationMode mode,
            bool? offline,
            bool expected,
          )
          in <(EntitlementVerificationMode, bool?, bool)>[
            (EntitlementVerificationMode.informational, null, true),
            (EntitlementVerificationMode.informational, false, false),
            (EntitlementVerificationMode.enforced, null, false),
            (EntitlementVerificationMode.enforced, true, true),
            (EntitlementVerificationMode.disabled, true, false),
          ]) {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final Env env = Env(signer);
        await env.configure(mode: mode, offline: offline);
        await env.load();
        expect(
          await env.failure(env.apple()) == null,
          expected,
          reason: '$mode $offline',
        );
      }
    });

    test('süre satın alma anından sayılır, saat geri alınınca yeniden '
        'başlamaz', () async {
      final Env env = await ready();
      env.down = true;
      final StoreTransaction tx = env.apple();
      await env.buy(tx);
      env.now = env.now.add(const Duration(days: 2));
      expect(env.monaryo.cachedCustomerInfo!.isEntitled('premium'), isTrue);
      env.now = env.now.add(const Duration(days: 1));
      expect(env.monaryo.cachedCustomerInfo, isNull);
      expect(await env.failure(tx), 'network_error');
      env.now = env.now.subtract(const Duration(days: 2));
      expect(env.monaryo.cachedCustomerInfo, isNull);
    });

    test('mağaza bitişi, üründeki kısa süre ve üst sınır uygulanır', () async {
      for (final (Object map, Duration store, Duration expected)
          in <(Object, Duration, Duration)>[
            (productMap(), const Duration(hours: 1), const Duration(hours: 1)),
            (
              productMap(accessSeconds: 86400),
              const Duration(days: 365),
              const Duration(days: 1),
            ),
            (
              productMap(max: 30 * 86400),
              const Duration(days: 365),
              const Duration(days: 3),
            ),
          ]) {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final Env env = await ready(map: map);
        final CustomerInfo info = await env.buy(
          env.apple(
            change: <String, Object?>{
              'expiresDate': env.now.add(store).millisecondsSinceEpoch,
            },
          ),
        );
        expect(info.entitlements['premium']!.expiresAt, env.now.add(expected));
      }
    });

    test('geri yükleme geçici hak açmaz', () async {
      final Env env = await ready();
      env.store.restoreResult = <StoreTransaction>[env.apple()];
      await expectLater(
        env.monaryo.restorePurchases(),
        throwsA(isA<MonaryoException>()),
      );
      expect(
        (await env.monaryo.getCustomerInfo()).hasProvisionalEntitlements,
        isFalse,
      );
    });

    test('hak yeniden açılışta sürer, çıkışta silinir, anonim kullanıcının '
        'girişiyle taşınır', () async {
      final Env env = await ready();
      await env.buy(env.apple());
      final Env reopened = Env(signer);
      await reopened.configure();
      reopened.store.unfinished = env.store.unfinished;
      expect(
        reopened.monaryo.cachedCustomerInfo!.hasProvisionalEntitlements,
        isTrue,
      );
      expect(
        (await reopened.monaryo.logOut()).hasProvisionalEntitlements,
        isFalse,
      );

      final Env anonymous = Env(signer);
      await anonymous.configure(appUserId: null);
      await anonymous.load();
      await anonymous.buy(anonymous.apple());
      final LogInResult result = await anonymous.monaryo.logIn(userId);
      expect(result.customerInfo.hasProvisionalEntitlements, isTrue);
    });

    test('önbelleğe yalnız sunucunun bilgisi yazılır', () async {
      final Env env = await ready();
      await env.monaryo.getCustomerInfo();
      await env.buy(env.apple());
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getString('monaryo.customerInfo.$userId'),
        isNot(contains('isProvisional')),
      );
    });
  });

  group('Apple Ads kaynağı (sözleşme 3.15)', () {
    const MethodChannel channel = MethodChannel(
      'com.monaryo.flutter/apple_ads',
    );
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);
    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
    });

    test('jeton yalnız çağrıyla, geçerli kullanıcı için gönderilir', () async {
      messenger.setMockMethodCallHandler(channel, (_) async => 'dG9rZW4=');
      final Env env = await ready(loads: false);
      const String path = '/sdk/v1/subscribers/$userId/apple-ads-attribution';
      env.server.routes['POST $path'] = (_) =>
          jsonResponse('{"status":"pending"}', 202);
      expect(env.server.requestsTo('POST', path), isEmpty);
      expect(
        await env.monaryo.collectAppleAdsAttribution(),
        AppleAdsAttributionStatus.pending,
      );
      expect(
        jsonDecode(env.server.requestsTo('POST', path).single.body),
        <String, dynamic>{'token': 'dG9rZW4='},
      );
    });

    test('jeton alınamazsa ve Android\'de istek gönderilmez', () async {
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw PlatformException(code: '1'),
      );
      final Env env = await ready(loads: false);
      Future<String?> code() async {
        try {
          await env.monaryo.collectAppleAdsAttribution();
          return null;
        } on MonaryoException catch (e) {
          return e.code;
        }
      }

      expect(await code(), 'apple_ads_unavailable');
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(await code(), 'unsupported_platform');
      expect(
        env.server.requests.where(
          (http.Request r) => r.url.path.endsWith('apple-ads-attribution'),
        ),
        isEmpty,
      );
    });
  });
}
