import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:monaryo_flutter/monaryo_flutter.dart';
import 'package:monaryo_flutter_amazon/monaryo_flutter_amazon.dart';
import 'package:shared_preferences/shared_preferences.dart';

const MethodChannel _channel = MethodChannel('com.monaryo/amazon');

Map<String, Object?> _receipt(
  String id, {
  String termSku = 'gold_monthly',
  bool canceled = false,
}) => <String, Object?>{
  'receiptId': id,
  'sku': 'gold',
  'termSku': termSku,
  'isSubscription': true,
  'isCanceled': canceled,
};

Map<String, Object?> _purchases(List<Map<String, Object?>> receipts) =>
    <String, Object?>{'userId': 'amzn-user', 'receipts': receipts};

Matcher _throwsCode(String code) => throwsA(
  isA<MonaryoException>().having((MonaryoException e) => e.code, 'code', code),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final List<String> calls = <String>[];
  late Object? Function(MethodCall call) native;
  late int status;
  late List<Map<String, dynamic>> posted;
  late List<Map<String, dynamic>> events;

  final MockClient server = MockClient((http.Request request) async {
    if (request.url.path == '/sdk/v1/offerings') {
      return http.Response(
        jsonEncode(<String, Object?>{
          'currentOfferingId': 'default',
          'offerings': <Object?>[
            <String, Object?>{
              'identifier': 'default',
              'description': '',
              'metadata': <String, Object?>{},
              'packages': <Object?>[
                <String, Object?>{
                  'identifier': r'$monthly',
                  'platformProductIds': <String, String>{
                    'google': 'premium:monthly',
                    'amazon': 'gold_monthly',
                  },
                },
              ],
            },
          ],
        }),
        200,
      );
    }
    if (request.url.path == '/sdk/v1/events') {
      final List<Object?> batch =
          (jsonDecode(request.body) as Map<String, dynamic>)['events']
              as List<Object?>;
      events.addAll(batch.cast<Map<String, dynamic>>());
      return http.Response(
        jsonEncode(<String, int>{'accepted': batch.length, 'duplicates': 0}),
        200,
      );
    }
    if (request.url.path == '/sdk/v1/purchases') {
      posted.add(jsonDecode(request.body) as Map<String, dynamic>);
      calls.add('POST ${posted.last['receiptId']}');
      if (status != 200) {
        return http.Response('{"code":"store_verification_failed"}', status);
      }
    }
    return http.Response(
      jsonEncode(<String, Object?>{
        'subscriber': <String, Object?>{
          'appUserId': 'user_42',
          'originalAppUserId': 'user_42',
          'firstSeenAt': '2026-12-01T10:00:00Z',
          'requestedAt': '2026-12-12T09:30:00Z',
          'managementUrl': null,
          'entitlements': <String, Object?>{},
          'subscriptions': <Object?>[],
          'nonSubscriptions': <Object?>[],
        },
      }),
      200,
    );
  });

  Future<Monaryo> configure() => Monaryo.configure(
    apiKey: 'mpk_test_123',
    appUserId: 'user_42',
    baseUrl: 'https://api.example.com',
    entitlementVerification: EntitlementVerificationMode.disabled,
    httpClient: server,
    store: AmazonAppstore(),
    retryBaseDelay: Duration.zero,
  );

  Object? answer(MethodCall call) => switch (call.method) {
    'getProducts' => <Object?>[
      <String, Object?>{
        'sku': 'gold_monthly',
        'title': 'Gold',
        'description': 'Aylık',
        'price': r'$4.99',
        'priceMicros': 4990000,
        'currency': 'USD',
        'subscriptionPeriod': 'P1M',
        'freeTrialPeriod': 'P1W',
      },
    ],
    'getPurchases' => _purchases(<Map<String, Object?>>[]),
    'purchase' => _purchases(<Map<String, Object?>>[_receipt('r1')]),
    _ => null,
  };

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues(<String, Object>{});
    calls.clear();
    posted = <Map<String, dynamic>>[];
    events = <Map<String, dynamic>>[];
    status = 200;
    native = answer;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (MethodCall call) async {
          calls.add(call.method);
          return native(call);
        });
  });

  tearDown(() async {
    if (Monaryo.isConfigured) await Monaryo.instance.dispose();
    debugDefaultTargetPlatformOverride = null;
  });

  Future<Package> package(Monaryo monaryo) async =>
      (await monaryo.getOfferings()).current!.availablePackages.single;

  test('fiyat, dönem ve deneme Amazon ürününden okunur', () async {
    final Package p = await package(await configure());
    expect(p.platformProductId, 'gold_monthly');
    expect(p.productDetails.price, r'$4.99');
    expect(p.productDetails.rawPrice, 4.99);
    expect(p.productDetails.currencyCode, 'USD');
    final StoreProductTerms terms = StoreProductTerms.of(p.productDetails);
    expect(terms.period, const SubscriptionPeriod(1, PeriodUnit.month));
    expect(terms.trialDays, 7);
  });

  test('teslim yalnız sunucu makbuzu doğrulayınca bildirilir', () async {
    final Monaryo monaryo = await configure();
    final Package p = await package(monaryo);
    calls.clear();
    await monaryo.purchase(p);
    expect(calls, <String>['purchase', 'POST r1', 'notifyFulfilled']);
    expect(posted.single, <String, Object?>{
      'appUserId': 'user_42',
      'store': 'amazon',
      'receiptId': 'r1',
      'amazonUserId': 'amzn-user',
      'presentedOfferingId': 'default',
      'priceMicros': 4990000,
      'currency': 'USD',
    });

    status = 422;
    calls.clear();
    await expectLater(
      monaryo.purchase(p),
      _throwsCode('store_verification_failed'),
    );
    expect(calls, isNot(contains('notifyFulfilled')));
  });

  test('Amazon sonuçları ortak hata kodlarına çevrilir', () async {
    final Monaryo monaryo = await configure();
    final Package p = await package(monaryo);
    for (final MapEntry<String, String> e in <String, String>{
      'failed': 'purchase_cancelled',
      'pending': 'payment_pending',
      'invalid_sku': 'store_error',
      'already_purchased': 'store_error',
      'not_supported': 'store_not_available',
      'module_missing': 'store_not_available',
      'inactive_base_subscription': 'no_active_subscription',
      'store': 'store_error',
    }.entries) {
      native = (MethodCall call) => call.method == 'purchase'
          ? throw PlatformException(code: e.key)
          : answer(call);
      await expectLater(monaryo.purchase(p), _throwsCode(e.value));
    }
    expect(posted, isEmpty);
  });

  test('hata nedeni, ham Amazon kodu ve deneme olayı', () async {
    final Monaryo monaryo = await configure();
    final Package p = await package(monaryo);
    // Amazon kodu → (failureReason, storeCode, olay türü, errorCode).
    const Map<String, (String, String?, String, String?)> expected =
        <String, (String, String?, String, String?)>{
          'failed': ('cancelled', 'FAILED', 'purchase_cancelled', null),
          'pending': ('pending', 'PENDING', 'purchase_pending', null),
          'invalid_sku': (
            'product_not_available',
            'INVALID_SKU',
            'purchase_failed',
            'product_not_available',
          ),
          'already_purchased': (
            'product_already_owned',
            'ALREADY_PURCHASED',
            'purchase_failed',
            'product_already_owned',
          ),
          'not_supported': (
            'store_problem',
            'NOT_SUPPORTED',
            'purchase_failed',
            'store_problem',
          ),
          'inactive_base_subscription': (
            'store_problem',
            'INACTIVE_BASE_SUBSCRIPTION',
            'purchase_failed',
            'store_problem',
          ),
          'invalid_request': (
            'store_problem',
            'INVALID_REQUEST',
            'purchase_failed',
            'store_problem',
          ),
          'module_missing': (
            'store_problem',
            null,
            'purchase_failed',
            'store_problem',
          ),
          'store': ('store_problem', null, 'purchase_failed', 'store_problem'),
        };
    for (final MapEntry<String, (String, String?, String, String?)> e
        in expected.entries) {
      native = (MethodCall call) => call.method == 'purchase'
          ? throw PlatformException(code: e.key, message: 'user amzn-user')
          : answer(call);
      events.clear();
      final MonaryoException error = await monaryo
          .purchase(p)
          .then<MonaryoException>(
            (_) => throw StateError('hata bekleniyordu'),
            onError: (Object error) => error as MonaryoException,
          );
      expect(error.failureReason, e.value.$1, reason: e.key);
      expect(error.storeCode, e.value.$2, reason: e.key);
      await monaryo.flushPaywallEvents();
      expect(events, hasLength(1), reason: e.key);
      final Map<String, dynamic> event = events.single;
      expect(event['type'], e.value.$3, reason: e.key);
      expect(event['store'], 'amazon');
      expect(event['productId'], 'gold_monthly');
      expect(event['errorCode'], e.value.$4, reason: e.key);
      expect(
        event['storeCode'],
        e.value.$3 == 'purchase_failed' ? e.value.$2 : null,
        reason: e.key,
      );
      expect(event['offeringId'], 'default');
      expect(event['packageId'], r'$monthly');
      expect(jsonEncode(event), isNot(contains('amzn-user')));
    }
  });

  test('başarılı satın alma ve geri yükleme olayları', () async {
    final Monaryo monaryo = await configure();
    final Package p = await package(monaryo);
    await monaryo.purchase(p);
    await monaryo.restorePurchases();
    await monaryo.flushPaywallEvents();
    expect(events.map((Map<String, dynamic> e) => e['type']), <String>[
      'purchase_completed',
      'restore_completed',
    ]);
    expect(events.first['store'], 'amazon');
    expect(events.first['productId'], 'gold_monthly');
    expect(events.first.containsKey('errorCode'), isFalse);
    expect(events.last['store'], 'amazon');
    expect(events.last.containsKey('productId'), isFalse);

    status = 422;
    events.clear();
    await expectLater(
      monaryo.purchase(p),
      _throwsCode('store_verification_failed'),
    );
    await monaryo.flushPaywallEvents();
    expect(events.single['type'], 'purchase_failed');
    expect(events.single['errorCode'], 'store_verification_failed');
    expect(events.single.containsKey('storeCode'), isFalse);
  });

  test('plan değişiminde kapanan makbuz önce bildirilir', () async {
    final Monaryo monaryo = await configure();
    final Package p = await package(monaryo);
    native = (MethodCall call) => switch (call.method) {
      'getPurchases' => _purchases(<Map<String, Object?>>[
        _receipt('eski', termSku: 'silver_monthly'),
      ]),
      'modifySubscription' => _purchases(<Map<String, Object?>>[
        _receipt('yeni'),
        _receipt('eski', termSku: 'silver_monthly', canceled: true),
      ]),
      _ => answer(call),
    };
    calls.clear();
    await monaryo.changeSubscription(p);
    expect(calls, <String>[
      'getPurchases',
      'modifySubscription',
      'POST eski',
      'POST yeni',
      'notifyFulfilled',
    ]);
  });

  test('sahipsiz satın alma ve yeniden yapılandırma', () async {
    await configure();
    await configure();
    native = (MethodCall call) => call.method == 'getPurchases'
        ? _purchases(<Map<String, Object?>>[_receipt('r9')])
        : answer(call);
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          _channel.name,
          _channel.codec.encodeMethodCall(
            const MethodCall('unclaimedPurchases'),
          ),
          (_) {},
        );
    await pumpEventQueue();
    expect(posted.map((Map<String, dynamic> b) => b['receiptId']), <String>[
      'r9',
    ]);
    expect(calls.last, 'notifyFulfilled');
  });

  test('Android dışında kurulamaz', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(AmazonAppstore.new, _throwsCode('unsupported_platform'));
  });
}
