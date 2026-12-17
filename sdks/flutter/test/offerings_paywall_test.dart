import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:monaryo_flutter/monaryo_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_helpers.dart';

void main() {
  final TestWidgetsFlutterBinding binding =
      TestWidgetsFlutterBinding.ensureInitialized();

  late List<String> events;
  late FakeServer server;
  late FakeStore store;

  Future<Monaryo> configure({String? appVersion}) {
    store = FakeStore(events)
      ..products = <String, ProductDetails>{
        'com.acme.premium.annual': product('com.acme.premium.annual'),
        'com.acme.premium.monthly': product(
          'com.acme.premium.monthly',
          rawPrice: 7.99,
        ),
      };
    return Monaryo.configure(
      apiKey: testApiKey,
      appUserId: 'user_42',
      baseUrl: 'https://api.example.com',
      appVersion: appVersion,
      httpClient: server.client,
      store: store,
      clock: () => DateTime.utc(2026, 12, 12, 9, 30),
      retryBaseDelay: Duration.zero,
    );
  }

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    events = <String>[];
    server = FakeServer(events);
    binding.platformDispatcher.localeTestValue = const Locale('tr', 'TR');
  });

  tearDown(() async {
    binding.platformDispatcher.clearLocaleTestValue();
    if (Monaryo.isConfigured) await Monaryo.instance.dispose();
  });

  group('getOfferings sorgu parametreleri', () {
    test(
      'country cihaz bölgesinden, appVersion yapılandırmadan gelir',
      () async {
        server.routes['GET /sdk/v1/offerings'] = (http.Request r) =>
            jsonResponse(offeringsResponse);
        final Monaryo m = await configure(appVersion: '1.4.0');
        await m.getOfferings();

        final Map<String, String> query = server
            .requestsTo('GET', '/sdk/v1/offerings')
            .single
            .url
            .queryParameters;
        expect(query, <String, String>{
          'appUserId': 'user_42',
          'country': 'TR',
          'appVersion': '1.4.0',
        });
      },
    );

    test(
      'appVersion verilmezse ve bölge yoksa parametreler gönderilmez',
      () async {
        binding.platformDispatcher.localeTestValue = const Locale('tr');
        server.routes['GET /sdk/v1/offerings'] = (http.Request r) =>
            jsonResponse(offeringsResponse);
        final Monaryo m = await configure();
        await m.getOfferings();
        expect(
          server
              .requestsTo('GET', '/sdk/v1/offerings')
              .single
              .url
              .queryParameters,
          <String, String>{'appUserId': 'user_42'},
        );
      },
    );
  });

  group('getOfferings paywall', () {
    test('paywall ve deney alanları teklife taşınır', () async {
      server.routes['GET /sdk/v1/offerings'] = (http.Request r) =>
          jsonResponse(offeringsWithPaywallResponse());
      final Monaryo m = await configure();
      final Offerings offerings = await m.getOfferings();

      expect(offerings.experiment!.id, 'exp_1');
      expect(offerings.experiment!.variant, 'b');
      final OfferingPaywall paywall = offerings.current!.paywall!;
      expect(paywall.id, 'default');
      expect(paywall.version, 3);
      expect(paywall.variant, 'b');
      expect(paywall.isRenderable, isTrue);
      expect(offerings.current!.availablePackages, hasLength(2));
    });

    test('paywall yoksa alanlar null kalır', () async {
      server.routes['GET /sdk/v1/offerings'] = (http.Request r) =>
          jsonResponse(offeringsResponse);
      final Monaryo m = await configure();
      final Offerings offerings = await m.getOfferings();
      expect(offerings.experiment, isNull);
      expect(offerings.current!.paywall, isNull);
    });
  });

  group('getOfferings önbelleği', () {
    test('ağ hatasında son başarılı yanıt paywall belgesiyle döner', () async {
      server.routes['GET /sdk/v1/offerings'] = (http.Request r) =>
          jsonResponse(offeringsWithPaywallResponse());
      await configure();
      await Monaryo.instance.getOfferings();

      // Uygulama yeniden açıldı ve ağ yok.
      server.routes['GET /sdk/v1/offerings'] = (http.Request r) =>
          throw http.ClientException('çevrimdışı');
      final Monaryo m = await configure();
      final Offerings offerings = await m.getOfferings();
      expect(offerings.current!.paywall!.isRenderable, isTrue);
      expect(offerings.current!.paywall!.document!.defaultLocale, 'tr');
      expect(offerings.experiment!.variant, 'b');
      expect(offerings.current!.availablePackages, hasLength(2));
    });

    test('503 yanıtında da önbellek kullanılır', () async {
      server.routes['GET /sdk/v1/offerings'] = (http.Request r) =>
          jsonResponse(offeringsWithPaywallResponse());
      final Monaryo m = await configure();
      await m.getOfferings();
      server.routes['GET /sdk/v1/offerings'] = (http.Request r) =>
          jsonResponse('{"status":503,"code":"store_unavailable"}', 503);
      final Offerings offerings = await m.getOfferings();
      expect(offerings.current!.paywall, isNotNull);
    });

    test('önbellek yokken ağ hatası fırlatılır', () async {
      server.routes['GET /sdk/v1/offerings'] = (http.Request r) =>
          throw http.ClientException('çevrimdışı');
      final Monaryo m = await configure();
      await expectLater(
        m.getOfferings(),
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
      server.routes['GET /sdk/v1/offerings'] = (http.Request r) =>
          jsonResponse(offeringsWithPaywallResponse());
      final Monaryo m = await configure();
      await m.getOfferings();
      server.routes['GET /sdk/v1/offerings'] = (http.Request r) =>
          jsonResponse('{"status":401,"code":"invalid_api_key"}', 401);
      await expectLater(
        m.getOfferings(),
        throwsA(
          isA<MonaryoException>().having(
            (MonaryoException e) => e.code,
            'code',
            MonaryoErrorCode.invalidApiKey,
          ),
        ),
      );
    });
  });
}
