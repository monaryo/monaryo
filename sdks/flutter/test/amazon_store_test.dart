import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:monaryo_flutter/monaryo_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_helpers.dart';

class _FakeAmazon extends FakeStore implements MonaryoAmazonStore {
  _FakeAmazon(super.events) : super(platform: MonaryoPlatform.android);

  late AmazonSubscriptionChange change;
  bool? lastImmediate;

  @override
  Future<AmazonSubscriptionChange> modifySubscription(
    ProductDetails product, {
    required bool immediate,
  }) async {
    lastImmediate = immediate;
    return change;
  }
}

StoreTransaction _tx(String receiptId, String sku, {bool finished = false}) =>
    StoreTransaction(
      productId: sku,
      status: StoreTransactionStatus.purchased,
      receiptId: receiptId,
      amazonUserId: 'amzn-user',
      isSubscription: true,
      isFinished: finished,
    );

AmazonProductDetails _amazonProduct({
  String price = r'$4.99',
  double rawPrice = 4.99,
  String currency = 'USD',
}) => AmazonProductDetails(
  id: 'gold_annual',
  title: 'Gold',
  description: '',
  price: price,
  rawPrice: rawPrice,
  currencyCode: currency,
  subscriptionPeriod: 'P1Y',
);

Matcher _throwsCode(String code) => throwsA(
  isA<MonaryoException>().having((MonaryoException e) => e.code, 'code', code),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<String> events;
  late FakeServer server;
  late _FakeAmazon store;

  Future<Monaryo> configure({bool observerMode = false}) => Monaryo.configure(
    apiKey: testApiKey,
    appUserId: 'user_42',
    baseUrl: 'https://api.example.com',
    httpClient: server.client,
    store: store,
    observerMode: observerMode,
    entitlementVerification: EntitlementVerificationMode.disabled,
    retryBaseDelay: Duration.zero,
  );

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    events = <String>[];
    server = FakeServer(events);
    store = _FakeAmazon(events);
    store.products['gold_annual'] = _amazonProduct();
    server.routes['GET /sdk/v1/offerings'] = (_) => jsonResponse(
      jsonEncode(<String, Object?>{
        'currentOfferingId': 'default',
        'offerings': <Object?>[
          <String, Object?>{
            'identifier': 'default',
            'description': '',
            'metadata': <String, Object?>{},
            'packages': <Object?>[
              <String, Object?>{
                'identifier': r'$annual',
                'platformProductIds': <String, String>{
                  'google': 'premium:annual',
                  'amazon': 'gold_annual',
                },
              },
              <String, Object?>{
                'identifier': r'$monthly',
                'platformProductIds': <String, String>{
                  'google': 'premium:monthly',
                },
              },
            ],
          },
        ],
      }),
    );
    server.routes['POST /sdk/v1/purchases'] = (_) =>
        jsonResponse(subscriberResponse());
  });

  tearDown(() async {
    if (Monaryo.isConfigured) await Monaryo.instance.dispose();
  });

  List<Map<String, dynamic>> posted() => <Map<String, dynamic>>[
    for (final http.Request r in server.requestsTo('POST', '/sdk/v1/purchases'))
      jsonDecode(r.body) as Map<String, dynamic>,
  ];

  Future<Package> annual(Monaryo monaryo) async =>
      (await monaryo.getOfferings()).current!.availablePackages.single;

  test('yalnız Amazon ürünü olan paketler döner ve satın alınır', () async {
    final Monaryo monaryo = await configure();
    expect(monaryo.usesAmazonAppstore, isTrue);
    final Package package = await annual(monaryo);
    store.onBuy = (ProductDetails p) => <StoreTransaction>[_tx('r1', p.id)];
    await monaryo.purchase(package);
    expect(posted().single, <String, Object?>{
      'appUserId': 'user_42',
      'store': 'amazon',
      'receiptId': 'r1',
      'amazonUserId': 'amzn-user',
      'presentedOfferingId': 'default',
      'priceMicros': 4990000,
      'currency': 'USD',
    });
    expect(
      events.indexOf('store.finish:gold_annual:consume=false'),
      greaterThan(events.indexOf('POST /sdk/v1/purchases')),
    );
  });

  test('tutarı bilinmeyen fiyat bildirilmez', () async {
    store.products['gold_annual'] = _amazonProduct(
      price: '4,99 ?',
      rawPrice: 0,
      currency: '',
    );
    final Monaryo monaryo = await configure();
    store.onBuy = (ProductDetails p) => <StoreTransaction>[_tx('r1', p.id)];
    await monaryo.purchase(await annual(monaryo));
    expect(posted().single.containsKey('priceMicros'), isFalse);
    expect(posted().single.containsKey('currency'), isFalse);
  });

  test(
    'uygulama öne gelince bekleyen makbuz eşitlenir, reddedilen yinelenmez',
    () async {
      final Monaryo monaryo = await configure();
      await pumpEventQueue();
      store.unfinished = <StoreTransaction>[_tx('onaylandi', 'gold_annual')];
      Future<void> resume() async {
        for (final AppLifecycleState s in <AppLifecycleState>[
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(s);
        }
        await pumpEventQueue();
      }

      await resume();
      expect(posted().map((Map<String, dynamic> b) => b['receiptId']), <String>[
        'onaylandi',
      ]);
      expect(store.finished, hasLength(1));

      server.routes['POST /sdk/v1/purchases'] = (_) =>
          jsonResponse('{"code":"store_verification_failed"}', 422);
      store.unfinished = <StoreTransaction>[_tx('gecersiz', 'gold_annual')];
      await resume();
      await resume();
      expect(posted(), hasLength(2));
      expect(store.finished, hasLength(1));
      await monaryo.dispose();
    },
  );

  test('plan değişimi yalnız hemen ve dönem sonunda yapılır', () async {
    final Monaryo monaryo = await configure();
    final Package package = await annual(monaryo);
    await expectLater(
      monaryo.changeSubscription(package),
      _throwsCode('no_active_subscription'),
    );
    store.restoreResult = <StoreTransaction>[_tx('eski', 'gold_monthly')];
    await expectLater(
      monaryo.changeSubscription(
        package,
        replacementMode: SubscriptionReplacementMode.chargeFullPrice,
      ),
      _throwsCode('validation_failed'),
    );
    store.change = AmazonSubscriptionChange(
      current: _tx('yeni', 'gold_annual'),
      ended: <StoreTransaction>[_tx('eski', 'gold_monthly', finished: true)],
    );
    await monaryo.changeSubscription(package);
    expect(store.lastImmediate, isTrue);
    expect(posted().map((Map<String, dynamic> b) => b['receiptId']), <String>[
      'eski',
      'yeni',
    ]);
    expect(store.finished.single.receiptId, 'yeni');

    store.change = AmazonSubscriptionChange(
      current: _tx('eski', 'gold_monthly'),
    );
    await monaryo.changeSubscription(
      package,
      replacementMode: SubscriptionReplacementMode.deferred,
    );
    expect(store.lastImmediate, isFalse);
  });

  test('mağaza teklifleri ve Play teklif kodu desteklenmez', () async {
    final Monaryo monaryo = await configure();
    await expectLater(
      monaryo.redeemOfferCode(),
      _throwsCode('offer_not_supported'),
    );
  });

  test('gözlemci kipi Amazon\'a dokunmaz, makbuz elle bildirilir', () async {
    store.unfinished = <StoreTransaction>[_tx('r0', 'gold_annual')];
    final Monaryo monaryo = await configure(observerMode: true);
    await pumpEventQueue();
    expect((await annual(monaryo)).productDetails.price, isEmpty);
    expect(events.where((String e) => e.startsWith('store.')), isEmpty);
    await expectLater(
      monaryo.restorePurchases(),
      _throwsCode('observer_mode_enabled'),
    );
    await expectLater(
      monaryo.recordPurchase(productId: 'gold', purchaseToken: 't'),
      _throwsCode('validation_failed'),
    );
    await expectLater(
      monaryo.recordAmazonPurchase(
        receiptId: ' ',
        amazonUserId: 'u',
        priceMicros: 1,
      ),
      _throwsCode('validation_failed'),
    );
    expect(posted(), isEmpty);
    await monaryo.recordAmazonPurchase(
      receiptId: 'r1',
      amazonUserId: 'amzn-user',
      priceMicros: 4990000,
      currency: 'USD',
    );
    expect(posted().single, <String, Object?>{
      'appUserId': 'user_42',
      'store': 'amazon',
      'receiptId': 'r1',
      'amazonUserId': 'amzn-user',
      'priceMicros': 4990000,
      'currency': 'USD',
    });
    expect(store.finished, isEmpty);
  });

  test('Amazon dışında recordAmazonPurchase reddedilir', () async {
    final Monaryo monaryo = await Monaryo.configure(
      apiKey: testApiKey,
      baseUrl: 'https://api.example.com',
      httpClient: server.client,
      store: FakeStore(events, platform: MonaryoPlatform.android),
      observerMode: true,
    );
    await expectLater(
      monaryo.recordAmazonPurchase(receiptId: 'r', amazonUserId: 'u'),
      _throwsCode('unsupported_platform'),
    );
  });

  test('Customer Center Amazon aboneliğinde yönetim bağlantısı göstermez', () {
    final Map<String, dynamic> subscriber = subscriberJson();
    subscriber['managementUrl'] = null;
    subscriber['entitlements'] = <String, dynamic>{};
    final Map<String, dynamic> subscription =
        (subscriber['subscriptions'] as List<Map<String, dynamic>>).first;
    subscription['store'] = 'amazon';
    CustomerCenterRenderModel build(Map<String, dynamic> json) =>
        CustomerCenterRenderModel.build(
          info: CustomerInfo.fromResponseJson(<String, dynamic>{
            'subscriber': json,
          }),
          platform: MonaryoPlatform.android,
          deviceStore: Store.amazon,
          locale: const Locale('tr'),
        );
    final CustomerCenterRenderModel model = build(subscriber);
    expect(model.activeRows.single.storeLabel, 'Amazon Appstore');
    expect(model.amazonManagementNotice, contains('Amazon'));
    expect(model.action(CustomerCenterActionType.manageSubscription), isNull);

    subscriber['subscriptions'] = <Map<String, dynamic>>[];
    final CustomerCenterRenderModel empty = build(subscriber);
    expect(empty.amazonManagementNotice, isNull);
    expect(empty.action(CustomerCenterActionType.manageSubscription), isNull);
  });
}
