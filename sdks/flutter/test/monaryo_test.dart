import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:monaryo_flutter/monaryo_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<String> events;
  late FakeServer server;
  late FakeStore store;
  late DateTime now;

  Future<Monaryo> configure({
    String apiKey = testApiKey,
    String? appUserId,
    MonaryoPlatform platform = MonaryoPlatform.ios,
    Set<String> consumables = const <String>{},
  }) {
    store = FakeStore(events, platform: platform);
    return Monaryo.configure(
      apiKey: apiKey,
      appUserId: appUserId,
      baseUrl: 'https://api.example.com',
      consumableProductIds: consumables,
      httpClient: server.client,
      store: store,
      clock: () => now,
      retryBaseDelay: Duration.zero,
    );
  }

  String subscriberPath(String id) =>
      '/sdk/v1/subscribers/${Uri.encodeComponent(id)}';

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    events = <String>[];
    server = FakeServer(events);
    now = DateTime.utc(2026, 12, 12, 9, 30);
  });

  tearDown(() async {
    if (Monaryo.isConfigured) await Monaryo.instance.dispose();
  });

  group('Anahtar doğrulama', () {
    test('msk_ anahtarı reddedilir', () async {
      await expectLater(
        configure(apiKey: 'msk_live_secret'),
        throwsA(
          isA<MonaryoException>().having(
            (MonaryoException e) => e.code,
            'code',
            MonaryoErrorCode.secretKeyNotAllowed,
          ),
        ),
      );
      expect(Monaryo.isConfigured, isFalse);
    });

    test('boş ya da mpk_ ile başlamayan anahtar reddedilir', () async {
      for (final String key in <String>['', 'mpk_', 'abc_123']) {
        await expectLater(
          configure(apiKey: key),
          throwsA(
            isA<MonaryoException>().having(
              (MonaryoException e) => e.code,
              'code',
              MonaryoErrorCode.invalidApiKey,
            ),
          ),
        );
      }
    });

    test('geçersiz appUserId reddedilir', () async {
      await expectLater(
        configure(appUserId: 'boşluklu kimlik'),
        throwsA(
          isA<MonaryoException>().having(
            (MonaryoException e) => e.code,
            'code',
            MonaryoErrorCode.invalidAppUserId,
          ),
        ),
      );
      await expectLater(
        configure(appUserId: 'a' * 129),
        throwsA(isA<MonaryoException>()),
      );
    });

    test('configure öncesi instance not_configured fırlatır', () {
      expect(
        () => Monaryo.instance,
        throwsA(
          isA<MonaryoException>().having(
            (MonaryoException e) => e.code,
            'code',
            MonaryoErrorCode.notConfigured,
          ),
        ),
      );
    });
  });

  group('Kimlik', () {
    test('anonim kimlik üretilir ve kalıcı saklanır', () async {
      final Monaryo first = await configure();
      final String anonId = first.appUserId;
      expect(anonId, matches(RegExp(r'^\$anon:[0-9a-f-]{36}$')));
      expect(first.isAnonymous, isTrue);

      final Monaryo second = await configure();
      expect(second.appUserId, anonId);

      final SharedPreferences prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('monaryo.anonymousId'), anonId);
    });

    test('verilen appUserId kullanılır', () async {
      final Monaryo m = await configure(appUserId: 'user_42');
      expect(m.appUserId, 'user_42');
      expect(m.isAnonymous, isFalse);
    });

    test('logIn anonim kimlikle identify çağırır ve kimliği saklar', () async {
      final Monaryo m = await configure();
      final String anonId = m.appUserId;
      server.routes['POST ${subscriberPath(anonId)}/identify'] =
          (http.Request r) => jsonResponse(
            subscriberResponse(extra: <String, dynamic>{'created': true}),
          );

      final LogInResult result = await m.logIn('user_42');

      expect(result.created, isTrue);
      expect(result.customerInfo.appUserId, 'user_42');
      expect(m.appUserId, 'user_42');
      final http.Request request = server.requests.single;
      expect(
        request.url.path,
        '/sdk/v1/subscribers/%24anon%3A${anonId.substring(6)}/identify',
      );
      expect(jsonDecode(request.body), <String, dynamic>{
        'newAppUserId': 'user_42',
      });

      // Yeniden başlatmada giriş yapılmış kimlik korunur.
      final Monaryo restarted = await configure();
      expect(restarted.appUserId, 'user_42');
    });

    test('logOut yeni bir anonim kimlik üretir', () async {
      final Monaryo m = await configure(appUserId: 'user_42');
      server.routes['GET ${subscriberPath('user_42')}'] = (http.Request r) =>
          jsonResponse(subscriberResponse());
      await m.getCustomerInfo();

      server.routes.clear();
      String? requestedId;
      server.fallback = (http.Request r) {
        requestedId = Uri.decodeComponent(r.url.pathSegments.last);
        return jsonResponse(subscriberResponse(appUserId: requestedId!));
      };

      final CustomerInfo info = await m.logOut();

      expect(m.isAnonymous, isTrue);
      expect(m.appUserId, isNot('user_42'));
      expect(requestedId, m.appUserId);
      expect(info.appUserId, m.appUserId);
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('monaryo.customerInfo.user_42'), isNull);
      expect(prefs.getString('monaryo.appUserId'), m.appUserId);
    });
  });

  group('CustomerInfo önbelleği', () {
    test('5 dakika içinde ağ isteği yapılmaz, sonrasında yenilenir', () async {
      final Monaryo m = await configure(appUserId: 'user_42');
      server.routes['GET ${subscriberPath('user_42')}'] = (http.Request r) =>
          jsonResponse(subscriberResponse());

      expect(m.cachedCustomerInfo, isNull);
      await m.getCustomerInfo();
      expect(m.cachedCustomerInfo?.appUserId, 'user_42');
      now = now.add(const Duration(minutes: 4, seconds: 59));
      await m.getCustomerInfo();
      expect(server.requests, hasLength(1));

      now = now.add(const Duration(seconds: 2));
      await m.getCustomerInfo();
      expect(server.requests, hasLength(2));

      await m.getCustomerInfo(forceRefresh: true);
      expect(server.requests, hasLength(3));
    });

    test('çevrimdışıyken süresi geçmiş önbellek döner', () async {
      final Monaryo m = await configure(appUserId: 'user_42');
      server.routes['GET ${subscriberPath('user_42')}'] = (http.Request r) =>
          jsonResponse(subscriberResponse());
      await m.getCustomerInfo();

      now = now.add(const Duration(hours: 2));
      server.routes['GET ${subscriberPath('user_42')}'] = (http.Request r) =>
          throw http.ClientException('çevrimdışı');

      final CustomerInfo info = await m.getCustomerInfo();
      expect(info.isEntitled('premium'), isTrue);
      // 1 başarılı + 3 başarısız deneme.
      expect(server.requests, hasLength(4));
    });

    test('üç günden eski önbellekte süresi dolmuş hak etkin sayılmaz', () async {
      final Monaryo m = await configure(appUserId: 'user_42');
      server.routes['GET ${subscriberPath('user_42')}'] = (http.Request r) =>
          jsonResponse(subscriberResponse());
      final DateTime expiry =
          (await m.getCustomerInfo()).entitlements['premium']!.expiresAt!;
      server.routes['GET ${subscriberPath('user_42')}'] = (http.Request r) =>
          throw http.ClientException('çevrimdışı');

      // Hak hâlâ geçerliyken kaydın yaşı önemsizdir.
      now = expiry.subtract(const Duration(seconds: 1));
      expect((await m.getCustomerInfo()).isEntitled('premium'), isTrue);
      now = expiry.add(const Duration(seconds: 1));
      expect((await m.getCustomerInfo()).isEntitled('premium'), isFalse);
      expect(m.cachedCustomerInfo?.isEntitled('premium'), isFalse);
    });

    test('önbellek kalıcıdır; yeni örnek de çevrimdışı okuyabilir', () async {
      final Monaryo m = await configure(appUserId: 'user_42');
      server.routes['GET ${subscriberPath('user_42')}'] = (http.Request r) =>
          jsonResponse(subscriberResponse());
      await m.getCustomerInfo();

      server.routes.clear();
      final Monaryo restarted = await configure(appUserId: 'user_42');
      final CustomerInfo info = await restarted.getCustomerInfo();
      expect(info.appUserId, 'user_42');
      expect(server.requests, hasLength(1));
    });

    test('önbellek yokken ağ hatası fırlatılır', () async {
      final Monaryo m = await configure(appUserId: 'user_42');
      server.routes['GET ${subscriberPath('user_42')}'] = (http.Request r) =>
          throw http.ClientException('çevrimdışı');
      await expectLater(
        m.getCustomerInfo(),
        throwsA(
          isA<MonaryoException>().having(
            (MonaryoException e) => e.code,
            'code',
            MonaryoErrorCode.networkError,
          ),
        ),
      );
    });

    test('401 hatasında önbellek kullanılmaz', () async {
      final Monaryo m = await configure(appUserId: 'user_42');
      server.routes['GET ${subscriberPath('user_42')}'] = (http.Request r) =>
          jsonResponse(subscriberResponse());
      await m.getCustomerInfo();
      now = now.add(const Duration(minutes: 10));
      server.routes['GET ${subscriberPath('user_42')}'] = (http.Request r) =>
          jsonResponse('{"status":401,"code":"invalid_api_key"}', 401);
      await expectLater(
        m.getCustomerInfo(),
        throwsA(
          isA<MonaryoException>().having(
            (MonaryoException e) => e.status,
            'status',
            401,
          ),
        ),
      );
    });

    test('customerInfoStream yalnız değişiklikte yayın yapar', () async {
      final Monaryo m = await configure(appUserId: 'user_42');
      bool active = true;
      server.routes['GET ${subscriberPath('user_42')}'] = (http.Request r) =>
          jsonResponse(subscriberResponse(premiumActive: active));
      final List<CustomerInfo> emitted = <CustomerInfo>[];
      final StreamSubscription<CustomerInfo> sub = m.customerInfoStream.listen(
        emitted.add,
      );

      await m.getCustomerInfo(forceRefresh: true);
      await m.getCustomerInfo(forceRefresh: true);
      active = false;
      await m.getCustomerInfo(forceRefresh: true);
      await settle();

      expect(emitted, hasLength(2));
      expect(emitted.last.isEntitled('premium'), isFalse);
      await sub.cancel();
    });
  });

  group('Teklifler', () {
    test(
      'iOS: paketleri yerel ürünlerle eşleştirir, bulunamayanı atlar',
      () async {
        final Monaryo m = await configure(appUserId: 'user_42');
        store.products = <String, ProductDetails>{
          'com.acme.premium.annual': product('com.acme.premium.annual'),
          'com.acme.coins.100': product('com.acme.coins.100', rawPrice: 0.99),
        };
        server.routes['GET /sdk/v1/offerings'] = (http.Request r) =>
            jsonResponse(offeringsResponse);

        final Offerings offerings = await m.getOfferings();

        expect(
          server.requests.single.url.queryParameters['appUserId'],
          'user_42',
        );
        final Offering current = offerings.current!;
        expect(current.identifier, 'default');
        expect(
          current.availablePackages.map((Package p) => p.identifier),
          <String>[r'$annual', 'coins'],
        );
        expect(current.annual!.price, r'$59.99');
        expect(current.annual!.offeringIdentifier, 'default');
        expect(current.monthly, isNull);
      },
    );

    test(
      'Android: google kimlikleri productId:basePlanId olarak sorgulanır',
      () async {
        final Monaryo m = await configure(
          appUserId: 'user_42',
          platform: MonaryoPlatform.android,
        );
        store.products = <String, ProductDetails>{
          'premium_monthly:monthly-base': product('premium_monthly'),
        };
        server.routes['GET /sdk/v1/offerings'] = (http.Request r) =>
            jsonResponse(offeringsResponse);

        final Offerings offerings = await m.getOfferings();
        final Package monthly = offerings.current!.monthly!;
        expect(monthly.platformProductId, 'premium_monthly:monthly-base');
        expect(monthly.storeProductId, 'premium_monthly');
        expect(offerings.current!.availablePackages, hasLength(1));
      },
    );
  });

  group('Satın alma', () {
    Future<Package> loadPackage(Monaryo m, String id) async {
      server.routes['GET /sdk/v1/offerings'] = (http.Request r) =>
          jsonResponse(offeringsResponse);
      final Offerings offerings = await m.getOfferings();
      return offerings.current!.package(id)!;
    }

    test(
      'iOS: satın al → Monaryo doğrulaması → completePurchase sırası',
      () async {
        final Monaryo m = await configure(appUserId: 'user_42');
        store.products = <String, ProductDetails>{
          'com.acme.premium.annual': product('com.acme.premium.annual'),
        };
        final Package package = await loadPackage(m, r'$annual');
        server.routes['POST /sdk/v1/purchases'] = (http.Request r) async {
          // Sunucu yanıtı gelmeden işlem tamamlanmamış olmalı.
          expect(store.finished, isEmpty);
          return jsonResponse(subscriberResponse());
        };
        store.onBuy = (ProductDetails p) => <StoreTransaction>[
          StoreTransaction(
            productId: p.id,
            status: StoreTransactionStatus.purchased,
            transactionId: '2000000123',
            signedTransaction: sampleJws,
          ),
        ];
        events.clear();

        final CustomerInfo info = await m.purchase(package);

        expect(info.isEntitled('premium'), isTrue);
        expect(events, <String>[
          'store.buy:com.acme.premium.annual',
          'POST /sdk/v1/purchases',
          'store.finish:com.acme.premium.annual:consume=false',
        ]);
        final Map<String, dynamic> body =
            jsonDecode(
                  server.requestsTo('POST', '/sdk/v1/purchases').single.body,
                )
                as Map<String, dynamic>;
        expect(body['appUserId'], 'user_42');
        expect(body['store'], 'apple');
        expect(body['signedTransaction'], sampleJws);
        expect(body['presentedOfferingId'], 'default');
        expect(body['priceMicros'], 59990000);
        expect(body['currency'], 'USD');
        expect(body.containsKey('purchaseToken'), isFalse);
      },
    );

    test(
      'doğrulama başarısızsa işlem tamamlanmaz ve hata fırlatılır',
      () async {
        final Monaryo m = await configure(appUserId: 'user_42');
        store.products = <String, ProductDetails>{
          'com.acme.premium.annual': product('com.acme.premium.annual'),
        };
        final Package package = await loadPackage(m, r'$annual');
        server.routes['POST /sdk/v1/purchases'] = (http.Request r) =>
            jsonResponse(
              '{"status":422,"code":"store_verification_failed",'
              '"trace_id":"tr-9"}',
              422,
            );
        store.onBuy = (ProductDetails p) => <StoreTransaction>[
          StoreTransaction(
            productId: p.id,
            status: StoreTransactionStatus.purchased,
            transactionId: '1',
            signedTransaction: sampleJws,
          ),
        ];

        await expectLater(
          m.purchase(package),
          throwsA(
            isA<MonaryoException>()
                .having(
                  (MonaryoException e) => e.code,
                  'code',
                  MonaryoErrorCode.storeVerificationFailed,
                )
                .having((MonaryoException e) => e.traceId, 'traceId', 'tr-9'),
          ),
        );
        expect(store.finished, isEmpty);
      },
    );

    test(
      'kullanıcı iptal ederse MonaryoPurchaseCancelled fırlatılır',
      () async {
        final Monaryo m = await configure(appUserId: 'user_42');
        store.products = <String, ProductDetails>{
          'com.acme.premium.annual': product('com.acme.premium.annual'),
        };
        final Package package = await loadPackage(m, r'$annual');
        store.onBuy = (ProductDetails p) => <StoreTransaction>[
          StoreTransaction(
            productId: p.id,
            status: StoreTransactionStatus.canceled,
          ),
        ];

        await expectLater(
          m.purchase(package),
          throwsA(isA<MonaryoPurchaseCancelled>()),
        );
        expect(server.requestsTo('POST', '/sdk/v1/purchases'), isEmpty);
        expect(store.finished, isEmpty);
      },
    );

    test('Android iptal bildirimi ürün kimliği olmadan da eşleşir', () async {
      final Monaryo m = await configure(
        appUserId: 'user_42',
        platform: MonaryoPlatform.android,
      );
      store.products = <String, ProductDetails>{
        'premium_monthly:monthly-base': product('premium_monthly'),
      };
      final Package package = await loadPackage(m, r'$monthly');
      store.onBuy = (ProductDetails p) => const <StoreTransaction>[
        StoreTransaction(
          productId: '',
          status: StoreTransactionStatus.canceled,
        ),
      ];
      await expectLater(
        m.purchase(package),
        throwsA(isA<MonaryoPurchaseCancelled>()),
      );
    });

    test('Android: tüketilebilir ürün doğrulamadan sonra tüketilir', () async {
      final Monaryo m = await configure(
        appUserId: 'user_42',
        platform: MonaryoPlatform.android,
        consumables: <String>{'coins_100'},
      );
      store.products = <String, ProductDetails>{
        'coins_100': product('coins_100', rawPrice: 0.99),
      };
      final Package package = await loadPackage(m, 'coins');
      server.routes['POST /sdk/v1/purchases'] = (http.Request r) =>
          jsonResponse(subscriberResponse());
      store.onBuy = (ProductDetails p) => <StoreTransaction>[
        StoreTransaction(
          productId: p.id,
          status: StoreTransactionStatus.purchased,
          transactionId: 'GPA.1',
          purchaseToken: 'token-abc',
        ),
      ];
      events.clear();

      await m.purchase(package);

      expect(store.lastBuyConsumable, isTrue);
      expect(events, <String>[
        'store.buy:coins_100',
        'POST /sdk/v1/purchases',
        'store.finish:coins_100:consume=true',
      ]);
      final Map<String, dynamic> body =
          jsonDecode(server.requestsTo('POST', '/sdk/v1/purchases').single.body)
              as Map<String, dynamic>;
      expect(body, containsPair('store', 'google'));
      expect(body, containsPair('productId', 'coins_100'));
      expect(body, containsPair('purchaseToken', 'token-abc'));
      expect(body, containsPair('isSubscription', false));
      expect(body, containsPair('priceMicros', 990000));
    });

    test('Android: abonelik isSubscription=true ile gönderilir', () async {
      final Monaryo m = await configure(
        appUserId: 'user_42',
        platform: MonaryoPlatform.android,
      );
      store.products = <String, ProductDetails>{
        'premium_monthly:monthly-base': product('premium_monthly'),
      };
      final Package package = await loadPackage(m, r'$monthly');
      server.routes['POST /sdk/v1/purchases'] = (http.Request r) =>
          jsonResponse(subscriberResponse());
      store.onBuy = (ProductDetails p) => <StoreTransaction>[
        StoreTransaction(
          productId: p.id,
          status: StoreTransactionStatus.purchased,
          transactionId: 'GPA.2',
          purchaseToken: 'token-sub',
          isSubscription: true,
        ),
      ];

      await m.purchase(package);

      expect(store.lastBuyConsumable, isFalse);
      final Map<String, dynamic> body =
          jsonDecode(server.requestsTo('POST', '/sdk/v1/purchases').single.body)
              as Map<String, dynamic>;
      expect(body['productId'], 'premium_monthly');
      expect(body['isSubscription'], isTrue);
      expect(store.finished.single.productId, 'premium_monthly');
    });

    test('bekleyen ödeme payment_pending hatası döndürür', () async {
      final Monaryo m = await configure(appUserId: 'user_42');
      store.products = <String, ProductDetails>{
        'com.acme.premium.annual': product('com.acme.premium.annual'),
      };
      final Package package = await loadPackage(m, r'$annual');
      store.onBuy = (ProductDetails p) => <StoreTransaction>[
        StoreTransaction(
          productId: p.id,
          status: StoreTransactionStatus.pending,
        ),
      ];
      await expectLater(
        m.purchase(package),
        throwsA(
          isA<MonaryoException>().having(
            (MonaryoException e) => e.code,
            'code',
            MonaryoErrorCode.paymentPending,
          ),
        ),
      );
    });

    test('akıştan gelen yenileme sunucuya bildirilir ve yayınlanır', () async {
      final Monaryo m = await configure(appUserId: 'user_42');
      server.routes['POST /sdk/v1/purchases'] = (http.Request r) =>
          jsonResponse(subscriberResponse());
      final Completer<CustomerInfo> emitted = Completer<CustomerInfo>();
      final StreamSubscription<CustomerInfo> sub = m.customerInfoStream.listen(
        emitted.complete,
      );

      store.emit(const <StoreTransaction>[
        StoreTransaction(
          productId: 'com.acme.premium.annual',
          status: StoreTransactionStatus.purchased,
          transactionId: '3000',
          signedTransaction: sampleJws,
        ),
      ]);

      final CustomerInfo info = await emitted.future;
      expect(info.isEntitled('premium'), isTrue);
      await settle();
      expect(store.finished, hasLength(1));
      await sub.cancel();
    });

    test('açılışta bekleyen işlemler sunucuya bildirilir', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      store = FakeStore(events, platform: MonaryoPlatform.android)
        ..unfinished = const <StoreTransaction>[
          StoreTransaction(
            productId: 'premium_monthly',
            status: StoreTransactionStatus.purchased,
            transactionId: 'GPA.9',
            purchaseToken: 'token-unacked',
            isSubscription: true,
          ),
          StoreTransaction(
            productId: 'premium_annual',
            status: StoreTransactionStatus.purchased,
            transactionId: 'GPA.10',
            purchaseToken: 'token-acked',
            isSubscription: true,
            isFinished: true,
          ),
        ];
      server.routes['POST /sdk/v1/purchases'] = (http.Request r) =>
          jsonResponse(subscriberResponse());

      await Monaryo.configure(
        apiKey: testApiKey,
        appUserId: 'user_42',
        httpClient: server.client,
        store: store,
        clock: () => now,
        retryBaseDelay: Duration.zero,
      );
      await settle();

      final List<http.Request> posts = server.requestsTo(
        'POST',
        '/sdk/v1/purchases',
      );
      expect(posts, hasLength(1));
      expect(
        (jsonDecode(posts.single.body)
            as Map<String, dynamic>)['purchaseToken'],
        'token-unacked',
      );
      expect(store.finished.single.purchaseToken, 'token-unacked');
    });

    test('aynı ürün için eşzamanlı satın alma reddedilir', () async {
      final Monaryo m = await configure(appUserId: 'user_42');
      store.products = <String, ProductDetails>{
        'com.acme.premium.annual': product('com.acme.premium.annual'),
      };
      final Package package = await loadPackage(m, r'$annual');
      final Future<CustomerInfo> first = m.purchase(package);
      await expectLater(
        m.purchase(package),
        throwsA(
          isA<MonaryoException>().having(
            (MonaryoException e) => e.code,
            'code',
            MonaryoErrorCode.purchaseInProgress,
          ),
        ),
      );
      store.emit(const <StoreTransaction>[
        StoreTransaction(
          productId: 'com.acme.premium.annual',
          status: StoreTransactionStatus.canceled,
        ),
      ]);
      await expectLater(first, throwsA(isA<MonaryoPurchaseCancelled>()));
    });
  });

  group('Geri yükleme', () {
    test('her işlemi tek tek gönderir ve son CustomerInfo döner', () async {
      final Monaryo m = await configure(appUserId: 'user_42');
      int call = 0;
      server.routes['POST /sdk/v1/purchases'] = (http.Request r) {
        call++;
        return jsonResponse(subscriberResponse(premiumActive: call == 2));
      };
      store.restoreResult = const <StoreTransaction>[
        StoreTransaction(
          productId: 'com.acme.premium.monthly',
          status: StoreTransactionStatus.restored,
          transactionId: '10',
          signedTransaction: 'a.b.c',
          isFinished: true,
        ),
        StoreTransaction(
          productId: 'com.acme.premium.annual',
          status: StoreTransactionStatus.restored,
          transactionId: '11',
          signedTransaction: 'd.e.f',
          isFinished: true,
        ),
      ];

      final CustomerInfo info = await m.restorePurchases();

      final List<http.Request> posts = server.requestsTo(
        'POST',
        '/sdk/v1/purchases',
      );
      expect(
        posts.map(
          (http.Request r) =>
              (jsonDecode(r.body) as Map<String, dynamic>)['signedTransaction'],
        ),
        <String>['a.b.c', 'd.e.f'],
      );
      expect(info.isEntitled('premium'), isTrue);
      // Zaten tamamlanmış işlemler yeniden finish edilmez.
      expect(store.finished, isEmpty);
    });

    test('işlem yoksa güncel CustomerInfo sunucudan alınır', () async {
      final Monaryo m = await configure(appUserId: 'user_42');
      server.routes['GET ${subscriberPath('user_42')}'] = (http.Request r) =>
          jsonResponse(subscriberResponse(premiumActive: false));

      final CustomerInfo info = await m.restorePurchases();

      expect(info.isEntitled('premium'), isFalse);
      expect(events, contains('store.restore'));
      expect(server.requestsTo('POST', '/sdk/v1/purchases'), isEmpty);
    });

    test('tüm işlemler başarısızsa hata fırlatılır', () async {
      final Monaryo m = await configure(appUserId: 'user_42');
      server.routes['POST /sdk/v1/purchases'] = (http.Request r) =>
          jsonResponse(
            '{"status":409,"code":"store_not_configured","trace_id":"x"}',
            409,
          );
      store.restoreResult = const <StoreTransaction>[
        StoreTransaction(
          productId: 'com.acme.premium.annual',
          status: StoreTransactionStatus.restored,
          transactionId: '11',
          signedTransaction: 'd.e.f',
        ),
      ];
      await expectLater(
        m.restorePurchases(),
        throwsA(
          isA<MonaryoException>().having(
            (MonaryoException e) => e.code,
            'code',
            MonaryoErrorCode.storeNotConfigured,
          ),
        ),
      );
    });
  });
}
