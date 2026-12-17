import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:monaryo_flutter/monaryo_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_helpers.dart';

const String _code = 'ABCD-EFGH-JKMN-PQRS';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeServer server;

  Future<Monaryo> configure() => Monaryo.configure(
    apiKey: testApiKey,
    appUserId: 'user_42',
    baseUrl: 'https://api.example.com',
    httpClient: server.client,
    store: FakeStore(server.events),
    retryBaseDelay: Duration.zero,
    entitlementVerification: EntitlementVerificationMode.disabled,
  );

  /// Yanıtları sırayla verir; `null` ağ hatasıdır. Son yanıt tekrarlanır.
  void respond(List<http.Response?> responses) {
    int index = 0;
    server.fallback = (http.Request request) {
      final http.Response? response =
          responses[index < responses.length - 1 ? index++ : index];
      if (response == null) throw http.ClientException('bağlantı yok');
      return response;
    };
  }

  List<Map<String, dynamic>> sent() => server.requests
      .where((http.Request r) => r.url.path == '/sdk/v1/web-redemptions')
      .map((http.Request r) => jsonDecode(r.body) as Map<String, dynamic>)
      .toList();

  Future<MonaryoException> failure(Future<Object?> Function() body) async {
    try {
      await body();
    } on MonaryoException catch (e) {
      return e;
    }
    fail('hata bekleniyordu');
  }

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    server = FakeServer(<String>[]);
  });

  tearDown(() async {
    if (Monaryo.isConfigured) await Monaryo.instance.dispose();
  });

  test(
    'kodu geçerli kullanıcıyla gönderir; yanıt önbelleğe ve akışa gider',
    () async {
      respond(<http.Response?>[jsonResponse(subscriberResponse())]);
      final Monaryo monaryo = await configure();
      final Future<CustomerInfo> streamed = monaryo.customerInfoStream.first;
      final CustomerInfo info = await monaryo.redeemWebPurchase(
        ' abcd-efgh-jkmn-pqrs ',
      );
      expect(info.entitlements['premium']?.isActive, isTrue);
      expect(await streamed, same(info));
      expect(sent(), <Map<String, dynamic>>[
        <String, dynamic>{
          'appUserId': 'user_42',
          'code': 'abcd-efgh-jkmn-pqrs',
        },
      ]);
      final int count = server.requests.length;
      final CustomerInfo cached = await monaryo.getCustomerInfo();
      expect(cached.entitlements['premium']?.isActive, isTrue);
      expect(server.requests.length, count);
    },
  );

  test('uygulamayı açan adresten kodu alır', () async {
    respond(<http.Response?>[jsonResponse(subscriberResponse())]);
    final Monaryo monaryo = await configure();
    await monaryo.redeemWebPurchase('acme://kullan?monaryo_code=$_code');
    await monaryo.redeemWebPurchase(
      'https://acme.example/app?x=1&monaryo_code=$_code&y=2#son',
    );
    expect(sent().map((Map<String, dynamic> b) => b['code']), <String>[
      _code,
      _code,
    ]);
  });

  test('kod yoksa istek gönderilmez', () async {
    respond(<http.Response?>[jsonResponse(subscriberResponse())]);
    final Monaryo monaryo = await configure();
    for (final String value in <String>[
      '',
      '  ',
      'acme://kullan',
      'acme://kullan?monaryo_code=&x=1',
    ]) {
      final MonaryoException error = await failure(
        () => monaryo.redeemWebPurchase(value),
      );
      expect(error.code, MonaryoErrorCode.validationFailed);
      expect(error.fields, <String, String>{'code': 'required'});
    }
    expect(sent(), isEmpty);
  });

  test(
    'ağ kesilirse aynı kod yeniden gönderilir; kullanılmış kod bildirilir',
    () async {
      respond(<http.Response?>[
        null,
        jsonResponse('{"status":409,"code":"redemption_code_used"}', 409),
      ]);
      final Monaryo monaryo = await configure();
      final MonaryoException error = await failure(
        () => monaryo.redeemWebPurchase(_code),
      );
      expect(error.code, MonaryoErrorCode.redemptionCodeUsed);
      expect(error.status, 409);
      expect(sent().length, 2);
      expect(sent()[0], sent()[1]);
    },
  );
}
