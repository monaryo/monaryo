import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:monaryo_flutter/monaryo_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_helpers.dart';

Matcher _code(String code) => throwsA(
  isA<MonaryoException>().having((MonaryoException e) => e.code, 'code', code),
);

const String _offersBody = '''
{
  "offers": [
    { "store": "apple", "kind": "promotional", "productId": "com.acme.premium.annual", "offerIdentifier": "comeback50",
      "displayName": "Geri dön %50", "eligible": true, "requiresSignature": true },
    { "store": "apple", "kind": "win_back", "productId": "com.acme.premium.annual", "offerIdentifier": "wb1",
      "displayName": "Win-back", "eligible": false, "requiresSignature": false },
    { "store": "google", "kind": "offer_code", "productId": "premium_annual", "offerIdentifier": "basin",
      "displayName": "Basın", "eligible": true, "requiresSignature": false,
      "code": "BASIN2026", "redemptionUrl": "https://play.google.com/redeem?code=BASIN2026" },
    { "store": "google", "kind": "developer_offer", "productId": "premium_annual", "offerIdentifier": "intro-3m",
      "displayName": "İlk 3 ay", "eligible": true, "requiresSignature": false },
    { "store": "apple", "kind": "future_kind", "productId": "x", "offerIdentifier": "y",
      "displayName": "", "eligible": true, "requiresSignature": false }
  ]
}
''';

const String _signBody = '''
{ "keyIdentifier": "2X9R4HXF34", "productId": "com.acme.premium.annual", "offerIdentifier": "comeback50",
  "nonce": "a1b2c3d4-0000-4000-8000-1234567890ab", "timestamp": 1765983600000,
  "signature": "MEUCIQ==", "jws": "a.b.c", "expiresAt": "2026-12-13T09:30:00Z" }
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<String> events;
  late FakeServer server;
  late DateTime now;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    events = <String>[];
    server = FakeServer(events);
    now = DateTime.utc(2026, 12, 12, 9, 30);
  });

  tearDown(() async {
    if (Monaryo.isConfigured) await Monaryo.instance.dispose();
  });

  Future<Monaryo> configure(MonaryoStore store, {bool useTestStore = false}) =>
      Monaryo.configure(
        apiKey: testApiKey,
        appUserId: 'user_42',
        baseUrl: 'https://api.example.com',
        httpClient: server.client,
        store: store,
        clock: () => now,
        retryBaseDelay: Duration.zero,
        useTestStore: useTestStore,
      );

  Package annual(ProductDetails details, {String? platformProductId}) =>
      Package(
        identifier: r'$annual',
        offeringIdentifier: 'default',
        platformProductId: platformProductId ?? details.id,
        productDetails: details,
      );

  group('getOffers', () {
    test('sorgu parametreleri ve model çözümlemesi', () async {
      server.routes['GET /sdk/v1/offers'] = (_) => jsonResponse(_offersBody);
      final Monaryo m = await configure(FakeOfferStore(events));
      final List<StoreOffer> offers = await m.getOffers(
        productId: 'com.acme.premium.annual',
      );
      final http.Request request = server
          .requestsTo('GET', '/sdk/v1/offers')
          .single;
      expect(request.url.queryParameters, <String, String>{
        'appUserId': 'user_42',
        'productId': 'com.acme.premium.annual',
      });
      expect(offers, hasLength(5));
      expect(offers[0].store, Store.apple);
      expect(offers[0].kind, StoreOfferKind.promotional);
      expect(offers[0].isEligible, isTrue);
      expect(offers[0].requiresSignature, isTrue);
      expect(offers[1].kind, StoreOfferKind.winBack);
      expect(offers[2].kind, StoreOfferKind.offerCode);
      expect(offers[2].code, 'BASIN2026');
      expect(offers[3].kind, StoreOfferKind.developerOffer);
      expect(offers[4].kind, StoreOfferKind.unknown);
      expect(offers[4].rawKind, 'future_kind');

      await m.getOffers();
      expect(
        server.requestsTo('GET', '/sdk/v1/offers').last.url.queryParameters,
        <String, String>{'appUserId': 'user_42'},
      );
    });

    test('sunucunun teklif hata kodları tip güvenli döner', () async {
      server.routes['GET /sdk/v1/offers'] = (_) => jsonResponse(
        '{"status":403,"code":"offer_not_eligible","title":"Forbidden"}',
        403,
      );
      final Monaryo m = await configure(FakeOfferStore(events));
      await expectLater(
        m.getOffers(),
        _code(MonaryoErrorCode.offerNotEligible),
      );
    });
  });

  group('purchase(offer)', () {
    late List<StoreOffer> offers;

    setUp(() async {
      offers =
          ((jsonDecode(_offersBody) as Map<String, dynamic>)['offers']
                  as List<dynamic>)
              .map(
                (dynamic o) => StoreOffer.fromJson(o as Map<String, dynamic>),
              )
              .toList();
    });

    test(
      'Apple promosyon: önce imza, aynı appAccountToken ile satın alma',
      () async {
        final FakeOfferStore store = FakeOfferStore(events);
        store.onBuy = (ProductDetails p) => <StoreTransaction>[
          StoreTransaction(
            productId: p.id,
            status: StoreTransactionStatus.purchased,
            transactionId: '1',
            signedTransaction: sampleJws,
          ),
        ];
        server.routes['POST /sdk/v1/offers/sign'] = (_) =>
            jsonResponse(_signBody);
        server.routes['POST /sdk/v1/purchases'] = (_) =>
            jsonResponse(subscriberResponse());
        final Monaryo m = await configure(store);
        final CustomerInfo info = await m.purchase(
          annual(product('com.acme.premium.annual')),
          offer: offers[0],
        );
        expect(info.isEntitled('premium'), isTrue);

        final Map<String, dynamic> signRequest =
            jsonDecode(
                  server.requestsTo('POST', '/sdk/v1/offers/sign').single.body,
                )
                as Map<String, dynamic>;
        expect(signRequest['appUserId'], 'user_42');
        expect(signRequest['productId'], 'com.acme.premium.annual');
        expect(signRequest['offerIdentifier'], 'comeback50');
        final String token = signRequest['appAccountToken'] as String;
        expect(token, matches(RegExp(r'^[0-9a-f-]{36}$')));

        final StoreOfferPurchase sent = store.lastOffer!;
        expect(sent.kind, StoreOfferKind.promotional);
        expect(sent.appAccountToken, token);
        expect(sent.signature!.keyIdentifier, '2X9R4HXF34');
        expect(sent.signature!.nonce, 'a1b2c3d4-0000-4000-8000-1234567890ab');
        expect(sent.signature!.timestamp, 1765983600000);
        expect(sent.signature!.signature, 'MEUCIQ==');
        expect(
          events.indexOf('POST /sdk/v1/offers/sign'),
          lessThan(
            events.indexOf(
              'store.buyWithOffer:com.acme.premium.annual:comeback50',
            ),
          ),
        );
      },
    );

    test('imza her satın almada yeniden istenir (önbellek yok)', () async {
      final FakeOfferStore store = FakeOfferStore(events)
        ..buyWithOfferError = const MonaryoException(
          code: MonaryoErrorCode.offerNotSupported,
        );
      server.routes['POST /sdk/v1/offers/sign'] = (_) =>
          jsonResponse(_signBody);
      final Monaryo m = await configure(store);
      final Package p = annual(product('com.acme.premium.annual'));
      for (int i = 0; i < 2; i++) {
        await expectLater(
          m.purchase(p, offer: offers[0]),
          _code(MonaryoErrorCode.offerNotSupported),
        );
      }
      expect(server.requestsTo('POST', '/sdk/v1/offers/sign'), hasLength(2));
    });

    test('imza ucu offer_not_eligible döndürürse mağaza çağrılmaz', () async {
      final FakeOfferStore store = FakeOfferStore(events);
      server.routes['POST /sdk/v1/offers/sign'] = (_) =>
          jsonResponse('{"status":403,"code":"offer_not_eligible"}', 403);
      final Monaryo m = await configure(store);
      await expectLater(
        m.purchase(
          annual(product('com.acme.premium.annual')),
          offer: offers[0],
        ),
        _code(MonaryoErrorCode.offerNotEligible),
      );
      expect(events.where((String e) => e.startsWith('store.buy')), isEmpty);
    });

    test('Apple win-back imzasız mağazaya iletilir', () async {
      final FakeOfferStore store = FakeOfferStore(events)
        ..buyWithOfferError = const MonaryoException(
          code: MonaryoErrorCode.offerNotEligible,
        );
      final Monaryo m = await configure(store);
      await expectLater(
        m.purchase(
          annual(product('com.acme.premium.annual')),
          offer: offers[1],
        ),
        _code(MonaryoErrorCode.offerNotEligible),
      );
      expect(server.requestsTo('POST', '/sdk/v1/offers/sign'), isEmpty);
      expect(
        events,
        contains('store.buyWithOffer:com.acme.premium.annual:wb1'),
      );
    });

    test('Google developer_offer temel plan kimliğiyle iletilir', () async {
      final FakeOfferStore store = FakeOfferStore(
        events,
        platform: MonaryoPlatform.android,
      );
      store.buyWithOfferError = const MonaryoException(
        code: MonaryoErrorCode.storeError,
      );
      final Monaryo m = await configure(store);
      await expectLater(
        m.purchase(
          annual(
            product('premium_annual'),
            platformProductId: 'premium_annual:annual-base',
          ),
          offer: offers[3],
        ),
        _code(MonaryoErrorCode.storeError),
      );
      expect(events, contains('store.buyWithOffer:premium_annual:intro-3m'));
    });

    test('teklif kodu, başka mağaza ve bilinmeyen tür reddedilir', () async {
      final Monaryo m = await configure(FakeOfferStore(events));
      final Package p = annual(product('com.acme.premium.annual'));
      await expectLater(
        m.purchase(p, offer: offers[2]),
        _code(MonaryoErrorCode.validationFailed),
      );
      await expectLater(
        m.purchase(p, offer: offers[3]),
        _code(MonaryoErrorCode.offerNotSupported),
      );
      await expectLater(
        m.purchase(p, offer: offers[4]),
        _code(MonaryoErrorCode.offerNotSupported),
      );
    });

    test('farklı ürünün teklifi reddedilir', () async {
      final Monaryo m = await configure(FakeOfferStore(events));
      await expectLater(
        m.purchase(
          annual(product('com.acme.premium.monthly')),
          offer: offers[0],
        ),
        _code(MonaryoErrorCode.validationFailed),
      );
    });

    test('teklif arayüzü olmayan mağazada offer_not_supported', () async {
      final Monaryo m = await configure(FakeStore(events));
      await expectLater(
        m.purchase(
          annual(product('com.acme.premium.annual')),
          offer: offers[0],
        ),
        _code(MonaryoErrorCode.offerNotSupported),
      );
    });
  });

  group('redeemOfferCode', () {
    StoreOffer codeOffer({String? url, String? code}) => StoreOffer(
      store: Store.google,
      kind: StoreOfferKind.offerCode,
      rawKind: 'offer_code',
      productId: 'premium_annual',
      offerIdentifier: 'basin',
      displayName: 'Basın',
      isEligible: true,
      requiresSignature: false,
      code: code,
      redemptionUrl: url,
    );

    test('iOS: App Store teklif kodu ekranı açılır', () async {
      final Monaryo m = await configure(FakeOfferStore(events));
      expect(await m.redeemOfferCode(), isNull);
      expect(events, contains('store.presentCodeRedemptionSheet'));
    });

    test('Android: redemptionUrl döner ve açıcıya verilir', () async {
      final Monaryo m = await configure(
        FakeOfferStore(events, platform: MonaryoPlatform.android),
      );
      final List<Uri> opened = <Uri>[];
      final Uri? url = await m.redeemOfferCode(
        offer: codeOffer(url: 'https://play.google.com/redeem?code=BASIN2026'),
        onOpenUrl: opened.add,
      );
      expect(url.toString(), 'https://play.google.com/redeem?code=BASIN2026');
      expect(opened, <Uri>[url!]);
    });

    test('Android: redemptionUrl yoksa koddan adres kurulur', () {
      expect(
        Monaryo.offerCodeRedemptionUri(codeOffer(code: 'A B')).toString(),
        'https://play.google.com/redeem?code=A+B',
      );
      expect(Monaryo.offerCodeRedemptionUri(codeOffer()), isNull);
    });

    test('Android: kodsuz teklif validation_failed', () async {
      final Monaryo m = await configure(
        FakeOfferStore(events, platform: MonaryoPlatform.android),
      );
      await expectLater(
        m.redeemOfferCode(offer: codeOffer()),
        _code(MonaryoErrorCode.validationFailed),
      );
    });
  });

  group('Test Store', () {
    test(
      'teklifler mağazaya sorulmadan fiyatsız Test Store ürünleriyle döner',
      () async {
        server.routes['GET /sdk/v1/offerings'] = (_) =>
            jsonResponse(offeringsResponse);
        final FakeStore store = FakeStore(
          events,
          platform: MonaryoPlatform.android,
        );
        final Monaryo m = await configure(store, useTestStore: true);
        expect(m.useTestStore, isTrue);
        final Offerings offerings = await m.getOfferings();
        final Offering current = offerings.current!;
        expect(current.availablePackages, hasLength(3));
        final Package annualPackage = current.annual!;
        expect(annualPackage.isTestStoreProduct, isTrue);
        // Android'de Google kimliğinin `:` öncesi kullanılır.
        expect(annualPackage.platformProductId, 'premium_annual');
        final TestStoreProductDetails details =
            annualPackage.productDetails as TestStoreProductDetails;
        expect(details.title, 'premium_annual');
        expect(details.hasPrice, isFalse);
        expect(details.price, isEmpty);
        expect(details.rawPrice, 0);
        expect(details.subscriptionPeriod, 'P1Y');
        expect(
          (current.package('coins')!.productDetails as TestStoreProductDetails)
              .subscriptionPeriod,
          isNull,
        );
        expect(events.where((String e) => e.startsWith('store.')), isEmpty);
      },
    );

    test('ürün kimliği seçimi: platform kimliği, yoksa diğeri', () {
      expect(
        TestStoreProductDetails.productIdFor(<String, String>{
          'apple': 'com.acme.a',
          'google': 'g_a:base',
        }, preferredStore: 'apple'),
        'com.acme.a',
      );
      expect(
        TestStoreProductDetails.productIdFor(<String, String>{
          'apple': 'com.acme.a',
        }, preferredStore: 'google'),
        'com.acme.a',
      );
      expect(
        TestStoreProductDetails.productIdFor(<String, String>{
          'google': 'g_a:base',
        }, preferredStore: 'apple'),
        'g_a',
      );
      expect(
        TestStoreProductDetails.productIdFor(
          const <String, String>{},
          preferredStore: 'apple',
        ),
        isNull,
      );
    });

    test(
      'satın alma test-store ucuna gider, dinleyici bilgilendirilir',
      () async {
        server.routes['GET /sdk/v1/offerings'] = (_) =>
            jsonResponse(offeringsResponse);
        server.routes['POST /sdk/v1/test-store/purchases'] = (_) =>
            jsonResponse(
              jsonEncode(<String, dynamic>{
                'subscriber': subscriberJson(),
                'transaction': <String, dynamic>{
                  'store': 'test',
                  'transactionId': 'test_1',
                },
              }),
            );
        final FakeStore store = FakeStore(events);
        final Monaryo m = await configure(store, useTestStore: true);
        final List<CustomerInfo> emitted = <CustomerInfo>[];
        m.customerInfoStream.listen(emitted.add);
        final Offerings offerings = await m.getOfferings();

        final CustomerInfo info = await m.purchase(offerings.current!.annual!);
        expect(info.isEntitled('premium'), isTrue);
        final Map<String, dynamic> body =
            jsonDecode(
                  server
                      .requestsTo('POST', '/sdk/v1/test-store/purchases')
                      .single
                      .body,
                )
                as Map<String, dynamic>;
        expect(body, <String, dynamic>{
          'appUserId': 'user_42',
          'productId': 'com.acme.premium.annual',
          'period': 'P1Y',
          'presentedOfferingId': 'default',
        });

        await m.purchase(offerings.current!.package('coins')!);
        final Map<String, dynamic> coinsBody =
            jsonDecode(
                  server
                      .requestsTo('POST', '/sdk/v1/test-store/purchases')
                      .last
                      .body,
                )
                as Map<String, dynamic>;
        expect(coinsBody.containsKey('period'), isFalse);

        await settle();
        expect(emitted, isNotEmpty);
        expect(events.where((String e) => e.startsWith('store.')), isEmpty);
      },
    );

    test('Test Store kapalıysa test_store_disabled', () async {
      server.routes['POST /sdk/v1/test-store/purchases'] = (_) =>
          jsonResponse('{"status":409,"code":"test_store_disabled"}', 409);
      final Monaryo m = await configure(FakeStore(events), useTestStore: true);
      await expectLater(
        m.purchase(
          annual(TestStoreProductDetails(id: 'com.acme.premium.annual')),
        ),
        _code(MonaryoErrorCode.testStoreDisabled),
      );
    });

    test('geri yükleme CustomerInfo\'yu sunucudan zorla yeniler', () async {
      int calls = 0;
      server.routes['GET /sdk/v1/subscribers/user_42'] = (_) {
        calls++;
        return jsonResponse(subscriberResponse());
      };
      final Monaryo m = await configure(FakeStore(events), useTestStore: true);
      await m.getCustomerInfo();
      await m.restorePurchases();
      expect(calls, 2);
      expect(events, isNot(contains('store.restore')));
    });

    test('teklifli satın alma ve teklif kodu desteklenmez', () async {
      final Monaryo m = await configure(FakeStore(events), useTestStore: true);
      final StoreOffer offer = StoreOffer.fromJson(
        ((jsonDecode(_offersBody) as Map<String, dynamic>)['offers']
                    as List<dynamic>)
                .first
            as Map<String, dynamic>,
      );
      await expectLater(
        m.purchase(
          annual(TestStoreProductDetails(id: 'com.acme.premium.annual')),
          offer: offer,
        ),
        _code(MonaryoErrorCode.offerNotSupported),
      );
      await expectLater(
        m.redeemOfferCode(),
        _code(MonaryoErrorCode.offerNotSupported),
      );
    });

    test('TestStoreOnlyStore gerçek mağazaya dokunmaz', () async {
      final TestStoreOnlyStore store = TestStoreOnlyStore(
        platform: MonaryoPlatform.ios,
      );
      expect(await store.isAvailable(), isFalse);
      expect(await store.unfinishedTransactions(), isEmpty);
      await expectLater(
        store.restore(),
        _code(MonaryoErrorCode.storeNotAvailable),
      );
    });
  });
}
