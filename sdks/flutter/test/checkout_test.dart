import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:monaryo_flutter/monaryo_flutter.dart';
import 'package:monaryo_flutter/src/checkout/checkout_page.dart';
import 'package:monaryo_flutter/src/checkout/checkout_urls.dart';
import 'package:monaryo_flutter/src/checkout/web_price.dart';
import 'package:monaryo_flutter/src/models/offerings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_helpers.dart';

const String _recordKey = 'monaryo.checkout';
const String _createPath = '/sdk/v1/checkouts';
const String _pageUrl = 'https://app.acme.com/fiyat?kampanya=1#paketler';
const String _payUrl = 'https://pay.example.com/c/chk_1';

class _FakePopup implements CheckoutPopup {
  @override
  bool isClosed = false;
  final List<String> urls = <String>[];

  @override
  void navigate(String url) => urls.add(url);

  @override
  void close() => isClosed = true;
}

class _FakeChannel implements CheckoutChannel {
  void Function(Map<Object?, Object?> message)? listener;
  final List<Map<String, Object>> posted = <Map<String, Object>>[];
  bool closed = false;

  @override
  void listen(void Function(Map<Object?, Object?> message) listener) =>
      this.listener = listener;

  @override
  void post(Map<String, Object> message) => posted.add(message);

  @override
  void close() => closed = true;
}

class _FakePage implements CheckoutPage {
  _FakePage([this.href = _pageUrl]);

  @override
  String href;
  @override
  String? language = 'tr-TR';
  @override
  bool hasFocus = false;

  final List<String> assigned = <String>[];
  final List<_FakePopup> popups = <_FakePopup>[];
  final _FakeChannel channel = _FakeChannel();
  bool blockPopups = false;
  bool closeCalled = false;
  void Function()? restored;

  @override
  void assign(String url) => assigned.add(url);

  @override
  void replaceUrl(String url) => href = url;

  @override
  CheckoutPopup? openPopup() {
    if (blockPopups) return null;
    final _FakePopup popup = _FakePopup();
    popups.add(popup);
    return popup;
  }

  @override
  void close() => closeCalled = true;

  @override
  CheckoutChannel? openChannel() => channel;

  @override
  void Function() onRestoredFromCache(void Function() listener) {
    restored = listener;
    return () => restored = null;
  }
}

String _checkout(
  String status, {
  String id = 'chk_1',
  String? url = _payUrl,
  String appUserId = 'user_42',
  bool withSubscriber = true,
}) => jsonEncode(<String, dynamic>{
  'checkout': <String, dynamic>{
    'id': id,
    'provider': 'stripe',
    'status': status,
    'url': url,
    'expiresAt': '2026-12-12T10:30:00Z',
    'productId': 'web_annual',
    'transactionId': status == 'completed' ? 'txn_1' : null,
  },
  if (status == 'completed' && withSubscriber)
    'subscriber': subscriberJson(appUserId: appUserId),
});

Map<String, dynamic> _webJson({
  String productId = 'web_annual',
  Object? priceMicros = 399990000,
  Object? currency = 'TRY',
  Object? period = 'P1Y',
  Object? trialPeriod = 'P7D',
}) => <String, dynamic>{
  'productId': productId,
  'provider': 'stripe',
  'priceMicros': priceMicros,
  'currency': currency,
  'period': period,
  'trialPeriod': trialPeriod,
};

const WebProduct _annual = WebProduct(
  productId: 'web_annual',
  provider: 'stripe',
  priceMicros: 399990000,
  currency: 'TRY',
  period: 'P1Y',
  trialPeriod: 'P7D',
);

Package _package([WebProduct? product = _annual]) => Package(
  identifier: r'$annual',
  offeringIdentifier: 'default',
  platformProductId: product?.productId ?? 'x',
  productDetails: product == null
      ? ProductDetails(
          id: 'x',
          title: 'x',
          description: '',
          price: '1',
          rawPrice: 1,
          currencyCode: 'TRY',
        )
      : webProductDetails(product, 'tr'),
  webProduct: product,
);

TypeMatcher<MonaryoException> _error(String code) => isA<MonaryoException>()
    .having((MonaryoException e) => e.code, 'code', code);

void main() {
  mobileWebCheckoutTests();
  late FakeServer server;
  late List<String> statuses;
  late DateTime now;

  /// Sıradaki durumu verir; son durum tekrarlanır.
  http.Response nextStatus(http.Request _) => jsonResponse(
    _checkout(statuses.length > 1 ? statuses.removeAt(0) : statuses.first),
  );

  List<http.Request> creates() => server.requestsTo('POST', _createPath);
  List<http.Request> polls([String id = 'chk_1']) =>
      server.requestsTo('GET', '$_createPath/$id');
  Map<String, dynamic> bodyOf(http.Request r) =>
      jsonDecode(r.body) as Map<String, dynamic>;

  Future<Map<String, dynamic>?> record() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final String? raw = prefs.getString(_recordKey);
    return raw == null ? null : jsonDecode(raw) as Map<String, dynamic>;
  }

  Future<Monaryo> configure({
    CheckoutMode checkout = CheckoutMode.redirect,
    Duration timeout = const Duration(seconds: 5),
    bool? webCheckout,
    FutureOr<void> Function(Uri url)? openCheckoutUrl,
    EntitlementVerificationMode verification =
        EntitlementVerificationMode.disabled,
    List<String> keys = const <String>[],
    bool useTestStore = false,
    MonaryoStore? store,
    String? successUrl,
    String? appUserId = 'user_42',
  }) async {
    if (Monaryo.isConfigured) await Monaryo.instance.dispose();
    return Monaryo.configure(
      apiKey: testApiKey,
      appUserId: appUserId,
      baseUrl: 'https://api.example.com',
      httpClient: server.client,
      clock: () => now,
      retryBaseDelay: Duration.zero,
      checkout: checkout,
      webCheckout: webCheckout,
      successUrl: successUrl,
      openCheckoutUrl: openCheckoutUrl,
      checkoutPollInterval: const Duration(milliseconds: 2),
      checkoutPollTimeout: timeout,
      entitlementVerification: verification,
      signingPublicKeys: keys,
      useTestStore: useTestStore,
      store: store,
    );
  }

  _FakePage usePage([String href = _pageUrl]) {
    final _FakePage page = _FakePage(href);
    debugCheckoutPageOverride = page;
    return page;
  }

  Future<void> until(bool Function() test) async {
    for (int i = 0; i < 1000 && !test(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    expect(test(), isTrue, reason: 'beklenen durum oluşmadı');
  }

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    now = DateTime.utc(2026, 12, 12, 9, 30);
    statuses = <String>['open'];
    server = FakeServer(<String>[])
      ..routes['POST $_createPath'] = ((http.Request _) =>
          jsonResponse(_checkout('open'), 201))
      ..routes['GET $_createPath/chk_1'] = nextStatus
      ..routes['GET /sdk/v1/subscribers/user_42'] = ((http.Request _) =>
          jsonResponse(subscriberResponse()));
  });

  tearDown(() async {
    if (Monaryo.isConfigured) await Monaryo.instance.dispose();
    debugCheckoutPageOverride = null;
    debugOpenInSystemBrowserOverride = null;
    debugDefaultTargetPlatformOverride = null;
  });

  group('model', () {
    RawPackage parse(Map<String, dynamic> extra) =>
        RawPackage.fromJson(<String, dynamic>{
          'identifier': r'$annual',
          'platformProductIds': <String, String>{'apple': 'a'},
          ...extra,
        });

    test('products.web çözülür; yok, null ya da bozuksa yok sayılır', () {
      final WebProduct product = parse(<String, dynamic>{
        'products': <String, dynamic>{'web': _webJson()},
      }).webProduct!;
      expect(product.productId, 'web_annual');
      expect(product.priceMicros, 399990000);
      expect(product.period, 'P1Y');
      expect(product.trialPeriod, 'P7D');

      for (final Object? web in <Object?>[
        null,
        'x',
        <String, dynamic>{},
        _webJson(productId: ''),
        _webJson(priceMicros: '1'),
        _webJson(priceMicros: -1),
        _webJson(priceMicros: 1.5),
        _webJson(currency: null),
      ]) {
        expect(
          parse(<String, dynamic>{
            'products': <String, dynamic>{'web': web},
          }).webProduct,
          isNull,
          reason: '$web',
        );
      }
      expect(parse(<String, dynamic>{}).webProduct, isNull);
      expect(parse(<String, dynamic>{'products': 3}).webProduct, isNull);
      expect(
        parse(<String, dynamic>{
          'products': <String, dynamic>{
            'web': <String, dynamic>{..._webJson(), 'provider': 'yeni'},
          },
        }).webProduct!.provider,
        'yeni',
      );
    });

    test('mağaza ve oturum durumu ileriye uyumlu çözülür', () {
      expect(Store.parse('paddle'), Store.paddle);
      expect(Store.parse('iyzico'), Store.iyzico);
      expect(Store.parse('yeni'), Store.unknown);
      expect(Store.paddle.isWeb, isTrue);
      expect(Store.apple.isWeb, isFalse);
      expect(CheckoutStatus.parse('yeni'), CheckoutStatus.unknown);
      expect(MonaryoPlatform.windows.headerValue, 'windows');
      expect(MonaryoPlatform.linux.headerValue, 'linux');
      expect(MonaryoPlatform.macos.headerValue, 'macos');
    });

    test('fiyat yerel biçimde yazılır', () {
      expect(formatWebPrice(399990000, 'TRY', 'tr-TR'), '₺399,99');
      expect(formatWebPrice(10000000, 'USD', 'en-US'), r'$10.00');
      expect(formatWebPrice(10000000, 'USD', 'en-CA'), r'US$10.00');
      expect(formatWebPrice(1000000, 'JPY', 'en'), '¥1');
      expect(formatWebPrice(10000000, 'CHF', 'en'), 'CHF 10.00');
      expect(formatWebPrice(1500000, 'geçersiz', 'tr'), '1.50 geçersiz');
      expect(formatWebPrice(10000000, 'USD', 'xx-YY'), r'$10.00');
    });

    test('adres parametreleri diğer parçaları bozmadan düzenlenir', () {
      expect(
        withParam('https://a.co/?q=a%20b+c#/x?y=1', 'k', 'v'),
        'https://a.co/?q=a%20b+c&k=v#/x?y=1',
      );
      expect(
        withoutCheckoutParams(
          'https://a.co/?monaryo_checkout=1&q=a%20b&monaryo_checkout_popup=1#z',
        ),
        'https://a.co/?q=a%20b#z',
      );
      expect(CheckoutReturn.parse('https://a.co/?monaryo_checkout=../x'), null);
      expect(safeCheckoutUrl('http://pay.example.com'), isNull);
      expect(safeCheckoutUrl('javascript:alert(1)'), isNull);
      expect(safeCheckoutUrl('http://localhost:8080/x'), isNotNull);
      expect(safeCheckoutUrl('http://[::1]:8080/x'), isNotNull);
    });
  });

  group('aynı sekme', () {
    test('oturum açılır, adrese gidilir ve dönüşte sonuç alınır', () async {
      final _FakePage page = usePage();
      Monaryo monaryo = await configure();
      unawaited(monaryo.purchase(_package()).then((_) {}, onError: (_) {}));
      await until(() => page.assigned.isNotEmpty);

      expect(page.assigned, <String>[_payUrl]);
      final http.Request create = creates().single;
      expect(bodyOf(create), <String, dynamic>{
        'appUserId': 'user_42',
        'productId': 'web_annual',
        'presentedOfferingId': 'default',
        'successUrl': _pageUrl,
        'cancelUrl':
            'https://app.acme.com/fiyat?kampanya=1'
            '&monaryo_checkout_result=cancelled#paketler',
        'locale': 'tr-TR',
      });
      expect(create.headers['X-Monaryo-Platform'], 'web');
      final Map<String, dynamic> saved = (await record())!;
      expect(saved['checkoutId'], 'chk_1');
      expect(saved['idempotencyKey'], create.headers['Idempotency-Key']);
      await monaryo.dispose();

      page.href =
          'https://app.acme.com/fiyat?kampanya=1&monaryo_checkout=chk_1'
          '#paketler';
      statuses = <String>['processing', 'completed'];
      final int before = polls().length;
      monaryo = await configure();
      final Future<CustomerInfo> streamed = monaryo.customerInfoStream.first;
      final ResumeCheckoutResult result = (await monaryo.resumeCheckout())!;
      expect(result.status, ResumeCheckoutStatus.completed);
      expect(result.customerInfo!.isEntitled('premium'), isTrue);
      expect((await streamed).isEntitled('premium'), isTrue);
      expect(page.href, _pageUrl);
      expect(await record(), isNull);
      expect(polls().length - before, 2);
      // Sonuç yeniden sorulmaz.
      expect(await monaryo.resumeCheckout(), same(result));
      expect(polls().length - before, 2);
    });

    test('sahte ya da başkasına ait oturum hak açmaz', () async {
      final _FakePage page = usePage(
        'https://app.acme.com/?monaryo_checkout=chk_sahte',
      );
      server.fallback = (_) => jsonResponse(
        '{"status":404,"code":"checkout_not_found","title":"yok"}',
        404,
      );
      final Monaryo monaryo = await configure();
      expect(await monaryo.resumeCheckout(), isNull);
      expect(page.href, 'https://app.acme.com/');
    });

    test(
      'vazgeçme dönüşü: açık oturum iptaldir, tamamlanmışsa hak açılır',
      () async {
        const String cancelled =
            'https://app.acme.com/?monaryo_checkout_result=cancelled'
            '&monaryo_checkout=chk_1';
        usePage(cancelled);
        Monaryo monaryo = await configure();
        expect(
          (await monaryo.resumeCheckout())!.status,
          ResumeCheckoutStatus.cancelled,
        );
        usePage(cancelled);
        statuses = <String>['completed'];
        monaryo = await configure();
        expect(
          (await monaryo.resumeCheckout())!.status,
          ResumeCheckoutStatus.completed,
        );
      },
    );

    test(
      'bfcache ile geri dönüş vazgeçmedir; açık oturum yeniden kullanılır',
      () async {
        final _FakePage page = usePage();
        final Monaryo monaryo = await configure();
        final Future<CustomerInfo> first = monaryo.purchase(_package());
        unawaited(first.then((_) {}, onError: (_) {}));
        await until(() => page.restored != null);
        page.restored!();
        await expectLater(first, throwsA(isA<MonaryoPurchaseCancelled>()));

        unawaited(monaryo.purchase(_package()).then((_) {}, onError: (_) {}));
        await until(() => page.assigned.length == 2);
        expect(creates(), hasLength(1));
      },
    );

    test('yarım kalan oturum açılışta bir kez sorulur', () async {
      final _FakePage page = usePage();
      Monaryo monaryo = await configure();
      unawaited(monaryo.purchase(_package()).then((_) {}, onError: (_) {}));
      await until(() => page.assigned.isNotEmpty);
      await monaryo.dispose();
      await settle();
      final int before = polls().length;
      monaryo = await configure();
      expect(
        (await monaryo.resumeCheckout())!.status,
        ResumeCheckoutStatus.pending,
      );
      expect(polls().length - before, 1);
    });

    test('süresi dolan oturumda yeni anahtarla yeni oturum açılır', () async {
      final _FakePage page = usePage();
      final Monaryo monaryo = await configure();
      statuses = <String>['expired'];
      await expectLater(
        monaryo.purchase(_package()),
        throwsA(isA<MonaryoPurchaseCancelled>()),
      );
      expect(await record(), isNull);
      statuses = <String>['completed'];
      await monaryo.purchase(_package());
      expect(page.assigned, hasLength(2));
      expect(creates(), hasLength(2));
      expect(
        creates()[0].headers['Idempotency-Key'],
        isNot(creates()[1].headers['Idempotency-Key']),
      );
    });

    test('bekleyen oturum bu arada ödendiyse sayfa yeniden açılmaz', () async {
      final _FakePage page = usePage();
      final Monaryo monaryo = await configure();
      final Future<CustomerInfo> first = monaryo.purchase(_package());
      unawaited(first.then((_) {}, onError: (_) {}));
      await until(() => page.restored != null);
      page.restored!();
      await expectLater(first, throwsA(isA<MonaryoPurchaseCancelled>()));
      statuses = <String>['completed'];
      final CustomerInfo info = await monaryo.purchase(_package());
      expect(info.isEntitled('premium'), isTrue);
      expect(page.assigned, hasLength(1));
      expect(creates(), hasLength(1));
    });

    test('belirsiz hatada ve yeniden açılışta aynı anahtar gider', () async {
      usePage();
      Monaryo monaryo = await configure();
      server.routes['POST $_createPath'] = (_) =>
          throw http.ClientException('ağ yok');
      await expectLater(
        monaryo.purchase(_package()),
        throwsA(
          _error(MonaryoErrorCode.networkError).having(
            (MonaryoException e) => e.idempotencyKey,
            'anahtar',
            isNotNull,
          ),
        ),
      );
      expect((await record())!['checkoutId'], isNull);

      monaryo = await configure();
      for (final int status in <int>[500, 429]) {
        server.routes['POST $_createPath'] = (_) => jsonResponse(
          '{"status":$status,"code":"gecici","title":"x"}',
          status,
        );
        await expectLater(
          monaryo.purchase(_package()),
          throwsA(isA<MonaryoException>()),
        );
      }
      server.routes['POST $_createPath'] = (_) =>
          jsonResponse(_checkout('completed'), 201);
      await monaryo.purchase(_package());
      expect(
        creates().map((http.Request r) => r.headers['Idempotency-Key']).toSet(),
        hasLength(1),
      );
    });

    test('checkout_in_progress aynı anahtarla yeniden denenir', () async {
      usePage();
      final Monaryo monaryo = await configure();
      server.routes['POST $_createPath'] = (_) => jsonResponse(
        '{"status":409,"code":"checkout_in_progress","title":"x"}',
        409,
      );
      await expectLater(
        monaryo.purchase(_package()),
        throwsA(_error(MonaryoErrorCode.checkoutInProgress)),
      );
      expect(creates(), hasLength(6));
      expect(await record(), isNotNull);

      server.routes['POST $_createPath'] = (_) => creates().length < 9
          ? jsonResponse(
              '{"status":409,"code":"checkout_in_progress","title":"x"}',
              409,
            )
          : jsonResponse(_checkout('completed'), 201);
      await monaryo.purchase(_package());
      expect(
        creates().map((http.Request r) => r.headers['Idempotency-Key']).toSet(),
        hasLength(1),
      );
    });

    test('cihaz dili sunucunun kabul ettiği biçime indirgenir', () {
      expect(checkoutLocale('tr-TR'), 'tr-TR');
      expect(checkoutLocale('zh-Hans-CN'), 'zh-Hans');
      expect(checkoutLocale('ca-valencia'), 'ca');
      expect(checkoutLocale('fil-PH'), isNull);
      expect(checkoutLocale(null), isNull);
    });

    test('web satın almasında kupon gövdeye yazılır, kupon hatası döner', () async {
      usePage();
      final Monaryo monaryo = await configure();
      server.routes['POST $_createPath'] = (_) => jsonResponse(
        '{"status":422,"code":"coupon_provider_unsupported","title":"x"}',
        422,
      );
      await expectLater(
        monaryo.purchase(
          _package(),
          options: const PurchaseOptions(couponCode: ' KIS10 '),
        ),
        throwsA(_error('coupon_provider_unsupported')),
      );
      expect(bodyOf(creates().last)['couponCode'], 'KIS10');
      expect(await record(), isNull);
      await monaryo.dispose();
    });

    test('kesin rette anahtar bırakılır; alıcı bilgisi saklanmaz', () async {
      usePage();
      final Monaryo monaryo = await configure();
      const PurchaseOptions options = PurchaseOptions(
        buyer: CheckoutBuyer(email: ' ali@example.com ', name: ' '),
      );
      server.routes['POST $_createPath'] = (_) =>
          throw http.ClientException('ağ yok');
      await expectLater(
        monaryo.purchase(_package(), options: options),
        throwsA(_error(MonaryoErrorCode.networkError)),
      );
      expect(bodyOf(creates().last)['buyer'], <String, dynamic>{
        'email': 'ali@example.com',
      });
      expect(await record(), isNotNull);
      expect(jsonEncode(await record()), isNot(contains('ali@')));

      server.routes['POST $_createPath'] = (_) => jsonResponse(
        '{"status":422,"code":"buyer_required","title":"x",'
        '"fields":{"buyer.phone":"required"}}',
        422,
      );
      await expectLater(
        monaryo.purchase(_package(), options: options),
        throwsA(
          _error(MonaryoErrorCode.buyerRequired).having(
            (MonaryoException e) => e.fields,
            'fields',
            <String, String>{'buyer.phone': 'required'},
          ),
        ),
      );
      expect(await record(), isNull);
    });

    test('https olmayan ödeme adresi açılmaz', () async {
      final _FakePage page = usePage();
      final Monaryo monaryo = await configure();
      server.routes['POST $_createPath'] = (_) =>
          jsonResponse(_checkout('open', url: 'http://pay.example.com'), 201);
      await expectLater(
        monaryo.purchase(_package()),
        throwsA(_error(MonaryoErrorCode.unexpectedResponse)),
      );
      expect(page.assigned, isEmpty);
    });

    test('geçersiz dönüş adresi istek gönderilmeden reddedilir', () async {
      usePage();
      final Monaryo monaryo = await configure(successUrl: 'app://geri');
      await expectLater(
        monaryo.purchase(_package()),
        throwsA(_error(MonaryoErrorCode.validationFailed)),
      );
      expect(creates(), isEmpty);
    });

    test('logOut yarım kalan kaydı siler', () async {
      final _FakePage page = usePage();
      final Monaryo monaryo = await configure();
      final Future<CustomerInfo> purchase = monaryo.purchase(_package());
      unawaited(purchase.then((_) {}, onError: (_) {}));
      await until(() => page.assigned.isNotEmpty);
      server.fallback = (_) => jsonResponse(subscriberResponse());
      await monaryo.logOut();
      await expectLater(purchase, throwsA(isA<MonaryoPurchaseCancelled>()));
      expect(await record(), isNull);
      expect(await monaryo.resumeCheckout(), isNull);
    });

    test('ödemeden önce yola çıkan eski yanıt yeni hakları ezmez', () async {
      usePage();
      final Monaryo monaryo = await configure();
      final Completer<http.Response> slow = Completer<http.Response>();
      server.routes['GET /sdk/v1/subscribers/user_42'] = (_) => slow.future;
      final Future<CustomerInfo> old = monaryo.getCustomerInfo(
        forceRefresh: true,
      );
      server.routes['POST $_createPath'] = (_) =>
          jsonResponse(_checkout('completed'), 201);
      await monaryo.purchase(_package());
      slow.complete(
        jsonResponse(
          jsonEncode(<String, dynamic>{
            'subscriber': subscriberJson(
              premiumActive: false,
              requestedAt: '2026-12-12T09:29:00Z',
            ),
          }),
        ),
      );
      expect((await old).isEntitled('premium'), isTrue);
      expect((await monaryo.getCustomerInfo()).isEntitled('premium'), isTrue);
    });
  });

  group('yeni pencere', () {
    test('pencere dokunma anında açılır, sonuç aynı sayfada gelir', () async {
      final _FakePage page = usePage();
      final Monaryo monaryo = await configure(checkout: CheckoutMode.popup);
      final Future<CustomerInfo> purchase = monaryo.purchase(_package());
      // Senkron açılmadıysa tarayıcı pencereyi engeller.
      expect(page.popups, hasLength(1));
      unawaited(purchase.then((_) {}, onError: (_) {}));
      await until(() => page.popups.single.urls.isNotEmpty);
      expect(page.popups.single.urls, <String>[_payUrl]);
      expect(page.assigned, isEmpty);
      final Map<String, dynamic> body = bodyOf(creates().single);
      expect(body['successUrl'], contains('monaryo_checkout_popup=1'));
      expect(body['cancelUrl'], contains('monaryo_checkout_popup=1'));
      expect(body['cancelUrl'], contains('monaryo_checkout_result=cancelled'));

      await expectLater(
        monaryo.purchase(_package()),
        throwsA(_error(MonaryoErrorCode.purchaseInProgress)),
      );
      statuses = <String>['completed'];
      expect((await purchase).isEntitled('premium'), isTrue);
      expect(page.popups.single.isClosed, isTrue);
      expect(page.channel.closed, isTrue);
    });

    test('engellenirse aynı sekmede sürer', () async {
      final _FakePage page = usePage()..blockPopups = true;
      final Monaryo monaryo = await configure(checkout: CheckoutMode.popup);
      unawaited(monaryo.purchase(_package()).then((_) {}, onError: (_) {}));
      await until(() => page.assigned.isNotEmpty);
      expect(
        bodyOf(creates().single)['successUrl'],
        isNot(contains('monaryo_checkout_popup')),
      );
    });

    test('kapanma ancak odak dönünce vazgeçmedir', () async {
      final _FakePage page = usePage();
      final Monaryo monaryo = await configure(checkout: CheckoutMode.popup);
      final Future<CustomerInfo> purchase = monaryo.purchase(_package());
      bool done = false;
      unawaited(
        purchase.then((_) {}, onError: (_) {}).whenComplete(() => done = true),
      );
      await until(() => page.popups.single.urls.isNotEmpty);
      page.popups.single.isClosed = true;
      final int before = polls().length;
      await until(() => polls().length > before + 4);
      expect(done, isFalse);
      page.hasFocus = true;
      await expectLater(purchase, throwsA(isA<MonaryoPurchaseCancelled>()));
    });

    test('kanaldan gelen vazgeçme iletisi beklemeyi bitirir', () async {
      final _FakePage page = usePage();
      final Monaryo monaryo = await configure(checkout: CheckoutMode.popup);
      final Future<CustomerInfo> purchase = monaryo.purchase(_package());
      unawaited(purchase.then((_) {}, onError: (_) {}));
      await until(() => page.channel.listener != null);
      page.channel.listener!(<Object?, Object?>{
        'checkoutId': 'baska',
        'cancelled': true,
      });
      page.channel.listener!(<Object?, Object?>{
        'checkoutId': 'chk_1',
        'cancelled': true,
      });
      await expectLater(purchase, throwsA(isA<MonaryoPurchaseCancelled>()));
    });

    test('ödeme penceresi açan sayfaya haber verir ve kapanır', () async {
      final _FakePage page = usePage(
        'https://app.acme.com/?monaryo_checkout_popup=1&monaryo_checkout=chk_1',
      );
      statuses = <String>['completed'];
      final Monaryo monaryo = await configure();
      await monaryo.resumeCheckout();
      expect(page.channel.posted, <Map<String, Object>>[
        <String, Object>{'checkoutId': 'chk_1', 'cancelled': false},
      ]);
      expect(page.closeCalled, isTrue);
    });
  });

  group('masaüstü', () {
    setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.windows);

    test(
      'sistem tarayıcısı açılır; geçici hatalar beklemeyi bitirmez',
      () async {
        final List<Uri> opened = <Uri>[];
        final Monaryo monaryo = await configure(openCheckoutUrl: opened.add);
        int count = 0;
        server.routes['GET $_createPath/chk_1'] = (_) {
          count++;
          // İstemcinin kendi denemeleri de tükensin.
          if (count <= 5) throw http.ClientException('ağ yok');
          if (count <= 9) {
            return jsonResponse('{"status":503,"code":"x","title":"x"}', 503);
          }
          return jsonResponse(_checkout('completed'));
        };
        final CustomerInfo info = await monaryo.purchase(_package());
        expect(info.isEntitled('premium'), isTrue);
        expect(opened, <Uri>[Uri.parse(_payUrl)]);
        final Map<String, dynamic> body = bodyOf(creates().single);
        expect(body.keys, isNot(contains('successUrl')));
        expect(body.keys, isNot(contains('cancelUrl')));
        expect(creates().single.headers['X-Monaryo-Platform'], 'windows');
      },
    );

    test('geri çağrı yoksa varsayılan tarayıcı; açılamazsa hata', () async {
      final List<Uri> opened = <Uri>[];
      debugOpenInSystemBrowserOverride = (Uri url) async => opened.add(url);
      statuses = <String>['completed'];
      Monaryo monaryo = await configure();
      await monaryo.purchase(_package());
      expect(opened, hasLength(1));

      monaryo = await configure(
        openCheckoutUrl: (_) => throw StateError('yok'),
      );
      await expectLater(
        monaryo.purchase(_package()),
        throwsA(_error(MonaryoErrorCode.storeNotAvailable)),
      );
    });

    test('iptal, süre dolması ve başarısız ödeme', () async {
      Monaryo monaryo = await configure(openCheckoutUrl: (_) {});
      final CheckoutCancellation cancellation = CheckoutCancellation();
      final Future<CustomerInfo> purchase = monaryo.purchase(
        _package(),
        options: PurchaseOptions(cancellation: cancellation),
      );
      unawaited(purchase.then((_) {}, onError: (_) {}));
      await until(() => polls().isNotEmpty);
      cancellation.cancel();
      await expectLater(purchase, throwsA(isA<MonaryoPurchaseCancelled>()));

      monaryo = await configure(
        openCheckoutUrl: (_) {},
        timeout: const Duration(milliseconds: 20),
      );
      await expectLater(
        monaryo.purchase(_package()),
        throwsA(_error(MonaryoErrorCode.paymentPending)),
      );
      statuses = <String>['open', 'failed'];
      await expectLater(
        monaryo.purchase(_package()),
        throwsA(_error(MonaryoErrorCode.storeError)),
      );
    });

    test('web fiyatı yoksa ve teklif verilirse istek gitmez', () async {
      final Monaryo monaryo = await configure(openCheckoutUrl: (_) {});
      await expectLater(
        monaryo.purchase(_package(null)),
        throwsA(_error(MonaryoErrorCode.storeNotAvailable)),
      );
      expect(creates(), isEmpty);
    });

    test('getOfferings web fiyatıyla döner, fiyatsız paket atlanır', () async {
      server.routes['GET /sdk/v1/offerings'] = (_) => jsonResponse(
        jsonEncode(<String, dynamic>{
          'currentOfferingId': 'default',
          'offerings': <Object>[
            <String, dynamic>{
              'identifier': 'default',
              'description': '',
              'metadata': <String, dynamic>{},
              'packages': <Object>[
                <String, dynamic>{
                  'identifier': r'$annual',
                  'platformProductIds': <String, String>{},
                  'products': <String, dynamic>{'web': _webJson()},
                },
                <String, dynamic>{
                  'identifier': r'$monthly',
                  'platformProductIds': <String, String>{'apple': 'm'},
                },
              ],
            },
          ],
        }),
      );
      final Monaryo monaryo = await configure(openCheckoutUrl: (_) {});
      final Package package =
          (await monaryo.getOfferings()).current!.availablePackages.single;
      expect(package.platformProductId, 'web_annual');
      expect(package.productDetails, isA<WebProductDetails>());
    });
  });

  group('kapsam', () {
    test(
      'mobilde, Test Store ve özel mağazada web ödemesi kapalıdır',
      () async {
        for (final TargetPlatform platform in <TargetPlatform>[
          TargetPlatform.iOS,
          TargetPlatform.android,
        ]) {
          debugDefaultTargetPlatformOverride = platform;
          final Monaryo monaryo = await configure(
            webCheckout: true,
            store: FakeStore(<String>[]),
          );
          expect(monaryo.usesWebCheckout, isFalse);
          expect(await monaryo.resumeCheckout(), isNull);
        }
        usePage('https://app.acme.com/?monaryo_checkout=chk_1');
        final Monaryo test = await configure(useTestStore: true);
        expect(test.usesWebCheckout, isFalse);
        expect(await test.resumeCheckout(), isNull);
        expect(polls(), isEmpty);
      },
    );

    test('macOS yalnız istenirse web ödemesi kullanır', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      statuses = <String>['completed'];
      final Monaryo monaryo = await configure(
        webCheckout: true,
        openCheckoutUrl: (_) {},
      );
      await monaryo.purchase(_package());
      expect(creates().single.headers['X-Monaryo-Platform'], 'macos');
    });
  });

  group('imza', () {
    test('enforced: imzasız yanıt kabul edilmez, anahtar korunur', () async {
      final _FakePage page = usePage();
      final TestSigner signer = await TestSigner.fromSeed(
        List<int>.filled(32, 7),
      );
      final Monaryo monaryo = await configure(
        verification: EntitlementVerificationMode.enforced,
        keys: <String>[signer.publicKeyBase64],
      );
      String? key;
      for (final int status in <int>[201, 422]) {
        server.routes['POST $_createPath'] = (_) =>
            jsonResponse(_checkout('open'), status);
        await expectLater(
          monaryo.purchase(_package()),
          throwsA(_error(MonaryoErrorCode.signatureVerificationFailed)),
        );
        expect(page.assigned, isEmpty);
        key ??= (await record())!['idempotencyKey'] as String;
        expect((await record())!['idempotencyKey'], key);
      }

      server.routes['POST $_createPath'] = (http.Request r) =>
          signer.respond(r, _checkout('completed'), status: 201, signedAt: now);
      final CustomerInfo info = await monaryo.purchase(_package());
      expect(info.verification, VerificationResult.verified);
      expect(creates().last.headers['Idempotency-Key'], key);
    });
  });

  group('paywall', () {
    Offering offering() {
      final Offering base = paywallOffering();
      return Offering(
        identifier: base.identifier,
        description: base.description,
        metadata: base.metadata,
        availablePackages: <Package>[_package()],
        paywall: base.paywall,
      );
    }

    test('web fiyatı, dönem, aylık karşılık ve deneme günü', () {
      final Package package = offering().availablePackages.single;
      final StoreProductTerms terms = StoreProductTerms.of(
        package.productDetails,
      );
      expect(terms.trialDays, 7);
      expect(terms.period!.months, 12);

      final PaywallRenderModel model = PaywallRenderModel.build(
        offering: offering(),
        locale: const Locale('tr', 'TR'),
        brightness: Brightness.light,
      );
      final PaywallPackageOption option = model.options.single;
      expect(option.title, '1 yıl');
      expect(option.priceText, contains('₺399,99'));
      expect(option.pricePerMonthText, contains('₺33,33'));
      expect(option.hasTrial, isTrue);
    });

    testWidgets('ödeme beklenirken vazgeçilebilir; vazgeçme hata değildir', (
      WidgetTester tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      server.routes['POST /sdk/v1/events'] = (_) =>
          jsonResponse('{"accepted":1,"duplicates":0}');
      await configure(openCheckoutUrl: (_) {});
      final List<MonaryoException> errors = <MonaryoException>[];
      CustomerInfo? completed;
      await tester.pumpWidget(
        MaterialApp(
          home: MonaryoPaywall(
            offering: offering(),
            locale: const Locale('tr', 'TR'),
            onError: errors.add,
            onPurchaseCompleted: (CustomerInfo info) => completed = info,
          ),
        ),
      );
      Future<void> pump() async {
        for (int i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 2));
        }
      }

      const ValueKey<String> cta = ValueKey<String>('monaryo.paywall.cta');
      const ValueKey<String> cancel = ValueKey<String>(
        'monaryo.paywall.cancelCheckout',
      );
      await pump();
      expect(find.byKey(cancel), findsNothing);
      await tester.ensureVisible(find.byKey(cta));
      await tester.tap(find.byKey(cta));
      await pump();
      expect(find.text('Ödemeden vazgeç'), findsOneWidget);
      await tester.ensureVisible(find.byKey(cancel));
      await tester.tap(find.byKey(cancel));
      await pump();
      expect(find.byKey(cancel), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('monaryo.paywall.message')),
        findsNothing,
      );
      expect(errors, isEmpty);
      expect(completed, isNull);

      statuses = <String>['completed'];
      await tester.ensureVisible(find.byKey(cta));
      await tester.tap(find.byKey(cta));
      await pump();
      expect(completed?.isEntitled('premium'), isTrue);
      expect(creates(), hasLength(1));
      expect(bodyOf(creates().single)['locale'], 'tr-TR');

      // Paywall kaldırılınca bekleme biter; sızan zamanlayıcı testi düşürür.
      await tester.pumpWidget(const SizedBox());
      await Monaryo.instance.dispose();
      await pump();
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('Customer Center', () {
    CustomerInfo info(String store, {String? url}) {
      final Map<String, dynamic> json = subscriberJson();
      (json['subscriptions'] as List<Map<String, dynamic>>).single['store'] =
          store;
      json['managementUrl'] = url;
      return CustomerInfo.fromSubscriberJson(json);
    }

    test('web aboneliği mağaza sayfasına götürülmez, açıklama gösterilir', () {
      for (final String store in <String>['stripe', 'paddle', 'iyzico']) {
        for (final String? url in <String?>[
          null,
          'https://apps.apple.com/account/subscriptions',
        ]) {
          final CustomerCenterRenderModel model =
              CustomerCenterRenderModel.build(
                info: info(store, url: url),
                platform: MonaryoPlatform.ios,
                locale: const Locale('tr'),
              );
          expect(
            model.action(CustomerCenterActionType.manageSubscription),
            isNull,
          );
          expect(model.webManagementNotice, contains('web üzerinden'));
          expect(model.activeRows.single.storeLabel, 'Web');
        }
      }
    });

    test('yönetim bağlantısı varsa açıklama gösterilmez', () {
      final CustomerCenterRenderModel server = CustomerCenterRenderModel.build(
        info: info('paddle', url: 'https://hesap.acme.com'),
        platform: MonaryoPlatform.web,
        locale: const Locale('en'),
      );
      expect(
        server.action(CustomerCenterActionType.manageSubscription)!.url,
        Uri.parse('https://hesap.acme.com'),
      );
      expect(server.webManagementNotice, isNull);

      final CustomerCenterRenderModel callback =
          CustomerCenterRenderModel.build(
            info: info('paddle'),
            platform: MonaryoPlatform.web,
            locale: const Locale('en'),
            canManageWebSubscription: true,
          );
      expect(
        callback.action(CustomerCenterActionType.manageWebSubscription)!.label,
        'Manage web subscription',
      );
      expect(callback.webManagementNotice, isNull);
      // Mağaza aboneliğinde web açıklaması yoktur.
      expect(
        CustomerCenterRenderModel.build(
          info: info('apple'),
          platform: MonaryoPlatform.ios,
          locale: const Locale('en'),
          canManageWebSubscription: true,
        ).action(CustomerCenterActionType.manageWebSubscription),
        isNull,
      );
    });

    testWidgets('yalnız https yönetim adresi açılır', (
      WidgetTester tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      server.routes['GET /sdk/v1/subscribers/user_42'] = (_) {
        final Map<String, dynamic> json = subscriberJson();
        (json['subscriptions'] as List<Map<String, dynamic>>).single['store'] =
            'paddle';
        json['managementUrl'] = null;
        return jsonResponse(jsonEncode(<String, dynamic>{'subscriber': json}));
      };
      await configure();
      final List<Uri> opened = <Uri>[];
      Uri next = Uri.parse('http://kotu.example.com');
      await tester.pumpWidget(
        MaterialApp(
          home: MonaryoCustomerCenter(
            options: const CustomerCenterOptions(localeOverride: Locale('tr')),
            onOpenUrl: opened.add,
            getWebManagementUrl: () async => next,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final Finder tile = find.text('Web aboneliğini yönet');
      await tester.ensureVisible(tile);
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(opened, isEmpty);
      expect(
        find.text('Yönetim sayfası açılamadı. Lütfen yeniden deneyin.'),
        findsOneWidget,
      );
      next = Uri.parse('https://billing.example.com/p');
      await tester.ensureVisible(tile);
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(opened, <Uri>[next]);
      await tester.pumpWidget(const SizedBox());
      await Monaryo.instance.dispose();
      debugDefaultTargetPlatformOverride = null;
    });
  });
}

class _FakeBrowser implements InAppCheckoutBrowser {
  final List<Uri> opened = <Uri>[];
  int closes = 0;
  @override
  bool isClosed = false;

  @override
  Future<bool> open(Uri url) async {
    opened.add(url);
    return true;
  }

  @override
  Future<void> close() async => closes++;
}

/// Uygulamadan web ödemesi (sözleşme 3.11.7).
void mobileWebCheckoutTests() {
  group('uygulamadan web ödemesi', () {
    late FakeServer server;
    late List<String> statuses;
    late _FakeBrowser browser;

    Future<Monaryo> configure() => Monaryo.configure(
      apiKey: testApiKey,
      appUserId: 'user_42',
      baseUrl: 'https://api.example.com',
      httpClient: server.client,
      retryBaseDelay: Duration.zero,
      store: FakeStore(<String>[], platform: MonaryoPlatform.android),
    );

    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      browser = _FakeBrowser();
      Monaryo.debugInAppBrowserOverride = browser;
      statuses = <String>['open'];
      server = FakeServer(<String>[])
        ..routes['POST $_createPath'] = ((http.Request _) =>
            jsonResponse(_checkout('open'), 201))
        ..routes['GET $_createPath/chk_1'] = ((http.Request _) => jsonResponse(
          _checkout(statuses.length > 1 ? statuses.removeAt(0) : statuses.first),
        ));
    });

    tearDown(() async {
      if (Monaryo.isConfigured) await Monaryo.instance.dispose();
      debugDefaultTargetPlatformOverride = null;
      Monaryo.debugInAppBrowserOverride = null;
    });

    test('ayar ve mağaza ülkesi kuralı', () {
      final WebCheckoutInApp? setting = WebCheckoutInApp.tryParse(<String, dynamic>{
        'inApp': <String, dynamic>{'enabled': true, 'countries': <String>['us', 'GB', 'bozuk']},
      });
      expect(setting!.countries, <String>['US', 'GB']);
      expect(setting.allows('USA'), isTrue);
      expect(setting.allows('gb'), isTrue);
      expect(setting.allows('TUR'), isFalse);
      expect(setting.allows(null), isFalse);
      expect(const WebCheckoutInApp(enabled: true, countries: <String>[]).allows(null), isTrue);
      expect(const WebCheckoutInApp(enabled: false, countries: <String>[]).allows('US'), isFalse);
      expect(WebCheckoutInApp.tryParse(null), isNull);
    });

    test('sayfa uygulama içinde açılır, ödeme bitince kapanır ve hak döner', () async {
      statuses = <String>['open', 'completed'];
      final Monaryo monaryo = await configure();
      final CustomerInfo info = await monaryo.purchaseOnWeb(_package());
      expect(info.isEntitled('premium'), isTrue);
      expect(browser.opened, <Uri>[Uri.parse(_payUrl)]);
      expect(browser.closes, 1);
      final Map<String, dynamic> body = jsonDecode(
        server.requests.firstWhere((http.Request r) => r.url.path == _createPath).body,
      ) as Map<String, dynamic>;
      expect(body.containsKey('successUrl'), isFalse);
      expect(body['productId'], 'web_annual');
    });

    test('kupon kodu kırpılıp gönderilir, boşsa gönderilmez', () async {
      statuses = <String>['open', 'completed'];
      final Monaryo monaryo = await configure();
      await monaryo.purchaseOnWeb(_package(), couponCode: '  Bahar20 ');
      Map<String, dynamic> lastBody() => jsonDecode(
        server.requests.lastWhere((http.Request r) => r.method == 'POST' && r.url.path == _createPath).body,
      ) as Map<String, dynamic>;
      expect(lastBody()['couponCode'], 'Bahar20');

      statuses = <String>['open', 'completed'];
      await monaryo.purchaseOnWeb(
        _package(),
        options: const PurchaseOptions(couponCode: 'SECENEK'),
        couponCode: '   ',
      );
      expect(lastBody().containsKey('couponCode'), isFalse);

      statuses = <String>['open', 'completed'];
      await monaryo.purchaseOnWeb(_package(), options: const PurchaseOptions(couponCode: 'SECENEK'));
      expect(lastBody()['couponCode'], 'SECENEK');
    });

    test('uygulanamayan kupon sunucunun coupon_ koduyla fırlatılır, sayfa açılmaz', () async {
      server.routes['POST $_createPath'] = (http.Request _) => jsonResponse(
        '{"status":422,"code":"coupon_trial_unsupported","title":"Kupon"}',
        422,
      );
      final Monaryo monaryo = await configure();
      await expectLater(
        monaryo.purchaseOnWeb(_package(), couponCode: 'YAZ'),
        throwsA(isA<MonaryoException>().having((MonaryoException e) => e.code, 'code', 'coupon_trial_unsupported')),
      );
      expect(browser.opened, isEmpty);
    });

    test('ödemeden kapatılırsa vazgeçilmiş sayılır', () async {
      final Monaryo monaryo = await configure();
      browser.isClosed = true;
      await expectLater(
        monaryo.purchaseOnWeb(_package()),
        throwsA(isA<MonaryoException>().having((MonaryoException e) => e.code, 'code', 'purchase_cancelled')),
      );
    });

    test('web ürünü yoksa sunulmaz', () async {
      final Monaryo monaryo = await configure();
      expect(await monaryo.isWebPurchaseAvailable(_package(null)), isFalse);
    });
  });
}
