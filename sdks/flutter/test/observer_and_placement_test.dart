import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:monaryo_flutter/monaryo_flutter.dart';
import 'package:monaryo_flutter/src/store/replacement_mode.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_helpers.dart';

/// Plan değişimini de destekleyen sahte mağaza.
class _ReplacementStore extends FakeStore implements MonaryoReplacementStore {
  _ReplacementStore(super.events) : super(platform: MonaryoPlatform.android);

  /// Değişim sonucunda akışa düşecek işlem.
  late StoreTransaction result;

  @override
  Future<void> replaceSubscription(
    ProductDetails product, {
    required StoreTransaction oldSubscription,
    required SubscriptionReplacementMode mode,
  }) async {
    events.add(
      'store.replace:${oldSubscription.purchaseToken}>${product.id}:${mode.name}',
    );
    scheduleMicrotask(() => emit(<StoreTransaction>[result]));
  }
}

/// Yalnız mağaza katmanının kullandığı çağrıları karşılayan sahte eklenti.
class _FakeIap extends Fake implements InAppPurchase {
  final List<ProductDetails> products = <ProductDetails>[];
  final List<PurchaseParam> bought = <PurchaseParam>[];

  @override
  Future<ProductDetailsResponse> queryProductDetails(Set<String> ids) async =>
      ProductDetailsResponse(
        productDetails: products
            .where((ProductDetails p) => ids.contains(p.id))
            .toList(),
        notFoundIDs: const <String>[],
      );

  @override
  Future<bool> buyNonConsumable({required PurchaseParam purchaseParam}) async {
    bought.add(purchaseParam);
    return true;
  }
}

StoreTransaction _subscription(String productId, String token) =>
    StoreTransaction(
      productId: productId,
      status: StoreTransactionStatus.purchased,
      purchaseToken: token,
      isSubscription: true,
    );

GooglePlayProductDetails _plan(
  String productId,
  int micros,
  String period, {
  String currency = 'USD',
  RecurrenceMode recurrence = RecurrenceMode.infiniteRecurring,
}) => GooglePlayProductDetails.fromProductDetails(
  ProductDetailsWrapper(
    description: '',
    name: productId,
    productId: productId,
    productType: ProductType.subs,
    title: productId,
    subscriptionOfferDetails: <SubscriptionOfferDetailsWrapper>[
      SubscriptionOfferDetailsWrapper(
        basePlanId: 'base',
        offerTags: const <String>[],
        offerIdToken: 'offer_$productId',
        pricingPhases: <PricingPhaseWrapper>[
          PricingPhaseWrapper(
            billingCycleCount: 0,
            billingPeriod: period,
            formattedPrice: '$micros',
            priceAmountMicros: micros,
            priceCurrencyCode: currency,
            recurrenceMode: recurrence,
          ),
        ],
      ),
    ],
  ),
).single;

GooglePlayPurchaseDetails _playPurchase(String productId, String token) =>
    GooglePlayPurchaseDetails.fromPurchase(
      PurchaseWrapper(
        orderId: 'GPA.1',
        packageName: 'com.acme',
        purchaseTime: 0,
        purchaseToken: token,
        signature: '',
        products: <String>[productId],
        isAutoRenewing: true,
        originalJson: '{}',
        isAcknowledged: true,
        purchaseState: PurchaseStateWrapper.purchased,
      ),
    ).single;

Matcher _throwsCode(String code) => throwsA(
  isA<MonaryoException>().having((MonaryoException e) => e.code, 'code', code),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<String> events;
  late FakeServer server;

  Future<Monaryo> configure(
    FakeStore store, {
    bool observerMode = false,
    Set<String> consumables = const <String>{},
  }) => Monaryo.configure(
    apiKey: testApiKey,
    appUserId: 'user_42',
    baseUrl: 'https://api.example.com',
    httpClient: server.client,
    store: store,
    observerMode: observerMode,
    consumableProductIds: consumables,
    clock: () => DateTime.utc(2026, 12, 14, 9),
    retryBaseDelay: Duration.zero,
  );

  List<Map<String, dynamic>> posted() => <Map<String, dynamic>>[
    for (final http.Request r in server.requestsTo('POST', '/sdk/v1/purchases'))
      jsonDecode(r.body) as Map<String, dynamic>,
  ];

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    events = <String>[];
    server = FakeServer(events);
    server.routes['POST /sdk/v1/purchases'] = (http.Request r) =>
        jsonResponse(subscriberResponse());
    server.routes['POST /sdk/v1/events'] = (http.Request r) =>
        jsonResponse('{"accepted":1,"duplicates":0}');
  });

  tearDown(() async {
    if (Monaryo.isConfigured) await Monaryo.instance.dispose();
  });

  Package annual() => Package(
    identifier: r'$annual',
    offeringIdentifier: 'default',
    platformProductId: 'premium_annual:base',
    productDetails: product('premium_annual'),
  );

  group('Plan değişimi', () {
    test('eski jetonu bulur, modu iletir ve sonucu doğrular', () async {
      final _ReplacementStore store = _ReplacementStore(events)
        ..restoreResult = <StoreTransaction>[
          _subscription('premium_monthly', 'old'),
          const StoreTransaction(
            productId: 'coins_100',
            status: StoreTransactionStatus.restored,
            purchaseToken: 'coins',
          ),
        ]
        ..result = _subscription('premium_annual', 'new');
      final Monaryo monaryo = await configure(store);
      await monaryo.changeSubscription(
        annual(),
        replacementMode: SubscriptionReplacementMode.chargeFullPrice,
      );
      expect(
        events,
        contains('store.replace:old>premium_annual:chargeFullPrice'),
      );
      expect(posted().single['purchaseToken'], 'new');
      expect(posted().single['presentedOfferingId'], 'default');
      expect(posted().single.containsKey('observerMode'), isFalse);
    });

    test(
      'ertelenen değişim eski ürün kimliğiyle gelse de tamamlanır',
      () async {
        final _ReplacementStore store = _ReplacementStore(events)
          ..restoreResult = <StoreTransaction>[
            _subscription('premium_monthly', 'old'),
          ]
          ..result = _subscription('premium_monthly', 'new');
        final Monaryo monaryo = await configure(store);
        await monaryo
            .changeSubscription(
              annual(),
              replacementMode: SubscriptionReplacementMode.deferred,
            )
            .timeout(const Duration(seconds: 2));
        expect(posted().single['productId'], 'premium_monthly');
        expect(posted().single['presentedOfferingId'], 'default');
        // Fiyat henüz başlamamış plana aittir; eski ürün adına bildirilmez.
        expect(posted().single.containsKey('priceMicros'), isFalse);
      },
    );

    test('abonelik yoksa ve hangisi olduğu belirsizse hata verir', () async {
      final _ReplacementStore store = _ReplacementStore(events);
      final Monaryo monaryo = await configure(store);
      await expectLater(
        monaryo.changeSubscription(annual()),
        _throwsCode(MonaryoErrorCode.noActiveSubscription),
      );
      store
        ..restoreResult = <StoreTransaction>[
          _subscription('premium_monthly', 'a'),
          _subscription('news_monthly', 'b'),
        ]
        ..result = _subscription('premium_annual', 'new');
      await expectLater(
        monaryo.changeSubscription(annual()),
        _throwsCode(MonaryoErrorCode.validationFailed),
      );
      await monaryo.changeSubscription(
        annual(),
        oldProductId: 'premium_monthly:base',
      );
      expect(events, contains('store.replace:a>premium_annual:automatic'));
    });

    test("iOS'ta olağan satın alma akışını başlatır", () async {
      final FakeStore store = FakeStore(events)
        ..onBuy = (ProductDetails p) => <StoreTransaction>[
          StoreTransaction(
            productId: p.id,
            status: StoreTransactionStatus.purchased,
            transactionId: '1',
            signedTransaction: sampleJws,
          ),
        ];
      final Monaryo monaryo = await configure(store);
      await monaryo.changeSubscription(annual());
      expect(events, contains('store.buy:premium_annual'));
      expect(events, isNot(contains('store.restore')));
    });

    test('otomatik mod Play önerisini uygular', () {
      SubscriptionReplacementMode select(
        GooglePlayProductDetails target,
        GooglePlayProductDetails old,
      ) => selectReplacementMode(target, <GooglePlayProductDetails>[old]);
      final GooglePlayProductDetails monthly = _plan('m', 10000000, 'P1M');
      expect(
        select(_plan('pro', 20000000, 'P1M'), monthly),
        SubscriptionReplacementMode.chargeProratedPrice,
      );
      expect(
        select(_plan('y', 60000000, 'P1Y'), monthly),
        SubscriptionReplacementMode.deferred,
      );
      expect(
        select(_plan('eu', 20000000, 'P1M', currency: 'EUR'), monthly),
        SubscriptionReplacementMode.withTimeProration,
      );
      expect(
        select(
          _plan('pre', 5000000, 'P1M', recurrence: RecurrenceMode.nonRecurring),
          monthly,
        ),
        SubscriptionReplacementMode.chargeFullPrice,
      );
      expect(
        selectReplacementMode(monthly, const <GooglePlayProductDetails>[]),
        SubscriptionReplacementMode.withTimeProration,
      );
    });

    test('mağaza katmanı eski satın almayı Play parametresine yazar', () async {
      final GooglePlayProductDetails pro = _plan('pro', 20000000, 'P1M');
      final _FakeIap iap = _FakeIap()
        ..products.addAll(<ProductDetails>[
          pro,
          _plan('basic', 10000000, 'P1M'),
        ]);
      final InAppPurchaseStore store = InAppPurchaseStore(
        inAppPurchase: iap,
        platform: MonaryoPlatform.android,
      );
      StoreTransaction old(String id) => StoreTransaction(
        productId: id,
        status: StoreTransactionStatus.restored,
        purchaseToken: 'old',
        isSubscription: true,
        raw: _playPurchase(id, 'old'),
      );
      await store.replaceSubscription(
        pro,
        oldSubscription: old('basic'),
        mode: SubscriptionReplacementMode.automatic,
      );
      final ChangeSubscriptionParam change =
          (iap.bought.single as GooglePlayPurchaseParam)
              .changeSubscriptionParam!;
      expect(change.replacementMode, ReplacementMode.chargeProratedPrice);
      expect(
        change.oldPurchaseDetails.verificationData.serverVerificationData,
        'old',
      );
      // Aynı ürünün temel planları arasında Play Console ayarı geçerlidir.
      await store.replaceSubscription(
        pro,
        oldSubscription: old('pro'),
        mode: SubscriptionReplacementMode.automatic,
      );
      expect(iap.bought.last, isNot(isA<GooglePlayPurchaseParam>()));
      await expectLater(
        store.replaceSubscription(
          product('coins'),
          oldSubscription: old('basic'),
          mode: SubscriptionReplacementMode.automatic,
        ),
        _throwsCode(MonaryoErrorCode.validationFailed),
      );
    });
  });

  group('Gözlemci kipi', () {
    test('akıştaki işlemi kaydeder ama bitirmez ve tüketmez', () async {
      final FakeStore store = FakeStore(
        events,
        platform: MonaryoPlatform.android,
      );
      final Monaryo monaryo = await configure(
        store,
        observerMode: true,
        consumables: <String>{'coins_100'},
      );
      store.emit(<StoreTransaction>[
        const StoreTransaction(
          productId: 'coins_100',
          status: StoreTransactionStatus.purchased,
          purchaseToken: 'coins',
        ),
      ]);
      await settle();
      store.restoreResult = <StoreTransaction>[
        _subscription('premium_annual', 'sub'),
      ];
      await monaryo.syncPurchases();
      expect(
        posted().map((Map<String, dynamic> b) => b['purchaseToken']),
        <String>['coins', 'sub'],
      );
      expect(
        posted().every((Map<String, dynamic> b) => b['observerMode'] == true),
        isTrue,
      );
      expect(store.finished, isEmpty);
    });

    test('satın alma başlatan çağrılar anlaşılır hata verir', () async {
      final Monaryo monaryo = await configure(
        FakeStore(events),
        observerMode: true,
      );
      await expectLater(
        monaryo.purchase(annual()),
        _throwsCode(MonaryoErrorCode.observerModeEnabled),
      );
      await expectLater(
        monaryo.changeSubscription(annual()),
        _throwsCode(MonaryoErrorCode.observerModeEnabled),
      );
      expect(events, isNot(contains('store.buy:premium_annual')));
    });

    test('Android recordPurchase jetonu ve abonelik türünü gönderir', () async {
      final FakeStore store = FakeStore(
        events,
        platform: MonaryoPlatform.android,
      );
      final Monaryo monaryo = await configure(store, observerMode: true);
      store.unfinished = <StoreTransaction>[
        _subscription('premium_annual', 'token'),
      ];
      await monaryo.recordPurchase(
        productId: 'premium_annual:base',
        purchaseToken: 'token',
        presentedOfferingId: 'spring',
      );
      expect(posted().single, <String, dynamic>{
        'appUserId': 'user_42',
        'store': 'google',
        'productId': 'premium_annual',
        'purchaseToken': 'token',
        'isSubscription': true,
        'observerMode': true,
        'presentedOfferingId': 'spring',
      });
      await expectLater(
        monaryo.recordPurchase(productId: 'premium_annual', transactionId: '1'),
        _throwsCode(MonaryoErrorCode.validationFailed),
      );
    });

    test('iOS recordPurchase işlemi cihazda bulur', () async {
      StoreTransaction apple(String id, String productId) => StoreTransaction(
        productId: productId,
        status: StoreTransactionStatus.restored,
        transactionId: id,
        signedTransaction: '$sampleJws$id',
      );
      final FakeStore store = FakeStore(events);
      final Monaryo monaryo = await configure(store, observerMode: true);
      store
        ..unfinished = <StoreTransaction>[apple('7', 'coins')]
        ..restoreResult = <StoreTransaction>[apple('9', 'premium')];
      await monaryo.recordPurchase(productId: 'coins', transactionId: '7');
      // Yenilenen abonelikte eski kimlik, ürünün geçerli işlemine düşer.
      await monaryo.recordPurchase(productId: 'premium', transactionId: '8');
      expect(
        posted().map((Map<String, dynamic> b) => b['signedTransaction']),
        <String>['${sampleJws}7', '${sampleJws}9'],
      );
      expect(posted().first.containsKey('observerMode'), isFalse);
      expect(store.finished, isEmpty);
      await expectLater(
        monaryo.recordPurchase(productId: 'other', transactionId: '1'),
        _throwsCode(MonaryoErrorCode.transactionNotFound),
      );
    });

    test('yanlış kullanım hataları', () async {
      await expectLater(
        Monaryo.configure(
          apiKey: testApiKey,
          observerMode: true,
          useTestStore: true,
        ),
        _throwsCode(MonaryoErrorCode.validationFailed),
      );
      final Monaryo monaryo = await configure(FakeStore(events));
      await expectLater(
        monaryo.recordPurchase(productId: 'p', transactionId: '1'),
        _throwsCode(MonaryoErrorCode.observerModeRequired),
      );
    });
  });

  group('Yerleşim', () {
    Map<String, dynamic> offerings(String id, {String? placement}) =>
        <String, dynamic>{
          'currentOfferingId': id,
          'offerings': <Map<String, dynamic>>[
            <String, dynamic>{
              'identifier': id,
              'description': '',
              'metadata': <String, dynamic>{},
              'packages': <Map<String, dynamic>>[
                <String, dynamic>{
                  'identifier': r'$annual',
                  'platformProductIds': <String, String>{
                    'apple': 'com.acme.premium.annual',
                  },
                },
              ],
              'paywall': <String, dynamic>{
                'id': 'pw_1',
                'version': 1,
                'placement': ?placement,
                'document': examplePaywallDocument(),
              },
            },
          ],
        };

    void serveOfferings({bool online = true}) {
      server.routes['GET /sdk/v1/offerings'] = (http.Request r) {
        if (!online) return jsonResponse('{"status":503}', 503);
        final String? placement = r.url.queryParameters['placement'];
        return jsonResponse(
          jsonEncode(offerings(placement ?? 'default', placement: placement)),
        );
      };
    }

    test('önbellek yerleşim başınadır ve çıkışta silinir', () async {
      final Monaryo monaryo = await configure(FakeStore(events));
      serveOfferings();
      expect((await monaryo.getOfferings()).currentOfferingId, 'default');
      final Offerings placed = await monaryo.getOfferings(
        placement: 'onboarding',
      );
      expect(placed.current!.paywall!.placement, 'onboarding');
      serveOfferings(online: false);
      expect((await monaryo.getOfferings()).currentOfferingId, 'default');
      expect(
        (await monaryo.getOfferings(placement: 'onboarding')).currentOfferingId,
        'onboarding',
      );
      // Önbelleği olmayan yerleşim genel teklife düşmez.
      await expectLater(
        monaryo.getOfferings(placement: 'settings'),
        throwsA(isA<MonaryoException>()),
      );
      await expectLater(
        monaryo.getOfferings(placement: ' '),
        _throwsCode(MonaryoErrorCode.validationFailed),
      );

      server.fallback = (http.Request r) => jsonResponse(
        subscriberResponse(appUserId: Monaryo.instance.appUserId),
      );
      await monaryo.logOut();
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getKeys().where(
          (String k) => k.contains('user_42') && k.contains('lacement'),
        ),
        isEmpty,
      );
    });

    test('en eski yerleşimin önbelleği sınır aşılınca silinir', () async {
      final Monaryo monaryo = await configure(FakeStore(events));
      serveOfferings();
      for (int i = 0; i <= 20; i++) {
        await monaryo.getOfferings(placement: 'p$i');
      }
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList('monaryo.placements.user_42'), hasLength(20));
      expect(prefs.getString('monaryo.placementOfferings.user_42|p0'), isNull);
    });

    testWidgets('MonaryoPlacementPaywall yükler, çizer ve yerleşimi bildirir', (
      WidgetTester tester,
    ) async {
      tester.platformDispatcher.localeTestValue = const Locale('tr', 'TR');
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final FakeStore store = FakeStore(events)
        ..products = <String, ProductDetails>{
          'com.acme.premium.annual': product('com.acme.premium.annual'),
        };
      await configure(store);
      serveOfferings();
      await tester.pumpWidget(
        const MaterialApp(
          home: MonaryoPlacementPaywall(placement: 'onboarding'),
        ),
      );
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      for (int i = 0; i < 20; i++) {
        await tester.pump();
      }
      expect(find.byType(MonaryoPaywall), findsOneWidget);
      final http.Request request = server
          .requestsTo('POST', '/sdk/v1/events')
          .first;
      final Map<String, dynamic> event =
          ((jsonDecode(request.body) as Map<String, dynamic>)['events']
                      as List<dynamic>)
                  .first
              as Map<String, dynamic>;
      expect(event['placement'], 'onboarding');
      expect(event['paywallId'], 'pw_1');
      await tester.pumpWidget(const SizedBox());
      for (int i = 0; i < 10; i++) {
        await tester.pump();
      }
    });

    testWidgets('yüklenemeyen yerleşim ve gözlemci kipi hatayı bildirir', (
      WidgetTester tester,
    ) async {
      final List<String> codes = <String>[];
      await configure(FakeStore(events), observerMode: true);
      server.routes['GET /sdk/v1/offerings'] = (http.Request r) =>
          jsonResponse('{"offerings":[]}');
      await tester.pumpWidget(
        MaterialApp(
          home: MonaryoPlacementPaywall(
            placement: 'onboarding',
            onError: (MonaryoException e) => codes.add(e.code),
          ),
        ),
      );
      for (int i = 0; i < 20; i++) {
        await tester.pump();
      }
      await tester.pumpWidget(
        MaterialApp(
          home: MonaryoPaywall(
            offering: paywallOffering(),
            onError: (MonaryoException e) => codes.add(e.code),
          ),
        ),
      );
      await tester.pump();
      expect(codes, <String>[
        MonaryoErrorCode.paywallNotFound,
        MonaryoErrorCode.observerModeEnabled,
      ]);
      expect(server.requestsTo('POST', '/sdk/v1/events'), isEmpty);
    });
  });
}
