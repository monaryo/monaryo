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

  const String resultBody = '{"updated": 2, "deleted": 1, "ignored": []}';

  Future<Monaryo> configure({
    String? appUserId,
    MonaryoPlatform platform = MonaryoPlatform.ios,
  }) {
    return Monaryo.configure(
      apiKey: testApiKey,
      appUserId: appUserId,
      baseUrl: 'https://api.example.com',
      httpClient: server.client,
      store: FakeStore(events, platform: platform),
      retryBaseDelay: Duration.zero,
    );
  }

  String attributesPath(String id) =>
      '/sdk/v1/subscribers/${Uri.encodeComponent(id)}/attributes';

  Map<String, dynamic> attributesOf(http.Request request) =>
      (jsonDecode(request.body) as Map<String, dynamic>)['attributes']
          as Map<String, dynamic>;

  Matcher validationError(Map<String, String> fields) => throwsA(
    isA<MonaryoException>()
        .having(
          (MonaryoException e) => e.code,
          'code',
          MonaryoErrorCode.validationFailed,
        )
        .having((MonaryoException e) => e.status, 'status', isNull)
        .having((MonaryoException e) => e.fields, 'fields', fields),
  );

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    events = <String>[];
    server = FakeServer(events);
    server.fallback = (http.Request request) => jsonResponse(resultBody);
  });

  tearDown(() async {
    if (Monaryo.isConfigured) await Monaryo.instance.dispose();
  });

  group('setAttributes', () {
    test('doğru yol, başlık ve gövdeyle POST yapar; null JSON null olarak '
        'gider', () async {
      final Monaryo monaryo = await configure(appUserId: 'user@x:1');
      final SetAttributesResult result = await monaryo
          .setAttributes(<String, String?>{
            r'$email': 'ayse@example.com',
            'favorite_team': 'Fenerbahçe',
            'plan_hint': null,
          });
      expect(
        result,
        const SetAttributesResult(updated: 2, deleted: 1, ignored: <String>[]),
      );

      final List<http.Request> requests = server.requestsTo(
        'POST',
        attributesPath('user@x:1'),
      );
      expect(requests, hasLength(1));
      final http.Request request = requests.single;
      expect(
        request.url.toString(),
        'https://api.example.com/sdk/v1/subscribers/user%40x%3A1/attributes',
      );
      expect(request.headers['Authorization'], 'Bearer $testApiKey');
      expect(request.headers['X-Monaryo-SDK'], 'flutter/1.4.2');
      expect(request.headers['X-Monaryo-Platform'], 'ios');
      expect(request.headers['Idempotency-Key'], isNotEmpty);
      final Map<String, dynamic> attributes = attributesOf(request);
      expect(attributes, <String, dynamic>{
        r'$email': 'ayse@example.com',
        'favorite_team': 'Fenerbahçe',
        'plan_hint': null,
      });
      expect(attributes.containsKey('plan_hint'), isTrue);
    });

    test(
      'anonim kimlik için yüzde-kodlanmış anonim kimliği kullanır',
      () async {
        final Monaryo monaryo = await configure();
        await monaryo.setAttributes(<String, String?>{'plan_hint': 'pro'});
        final http.Request request = server.requests.singleWhere(
          (http.Request r) => r.method == 'POST',
        );
        expect(request.url.path, attributesPath(monaryo.appUserId));
        expect(
          request.url.toString(),
          contains('/sdk/v1/subscribers/%24anon%3A'),
        );
      },
    );

    test('logIn sonrası yeni kimliğe yazar', () async {
      final Monaryo monaryo = await configure();
      final String anonymousId = monaryo.appUserId;
      server.routes['POST /sdk/v1/subscribers/${Uri.encodeComponent(anonymousId)}/identify'] =
          (_) => jsonResponse(
            subscriberResponse(extra: <String, dynamic>{'created': true}),
          );
      await monaryo.logIn('user_42');
      await monaryo.setEmail('ayse@example.com');
      expect(
        server.requestsTo('POST', attributesPath('user_42')),
        hasLength(1),
      );
    });

    test(
      'yanıttaki ignored listesi çözülür; eksikse boş kabul edilir',
      () async {
        final Monaryo monaryo = await configure(appUserId: 'user_42');
        server.fallback = (_) =>
            jsonResponse(r'{"updated": 1, "deleted": 0, "ignored": ["$ip"]}');
        expect(
          (await monaryo.setAttributes(<String, String?>{'a': 'b'})).ignored,
          <String>[r'$ip'],
        );
        server.fallback = (_) => jsonResponse('{"updated": 0, "deleted": 1}');
        expect(
          await monaryo.setAttributes(<String, String?>{'a': null}),
          const SetAttributesResult(updated: 0, deleted: 1),
        );
      },
    );

    test('bozuk yanıt unexpected_response üretir', () async {
      final Monaryo monaryo = await configure(appUserId: 'user_42');
      server.fallback = (_) => jsonResponse('{"updated": "x"}');
      await expectLater(
        monaryo.setAttributes(<String, String?>{'a': 'b'}),
        throwsA(
          isA<MonaryoException>().having(
            (MonaryoException e) => e.code,
            'code',
            MonaryoErrorCode.unexpectedResponse,
          ),
        ),
      );
    });

    test(r'$ip, bilinmeyen $ anahtarı ve desen dışı anahtar istek '
        'göndermeden reddedilir', () async {
      final Monaryo monaryo = await configure(appUserId: 'user_42');
      final Map<String, String> cases = <String, String>{
        r'$ip': 'unknown_reserved_key',
        r'$unknown': 'unknown_reserved_key',
        '1abc': 'invalid_key',
        'has space': 'invalid_key',
        '_x': 'invalid_key',
        'ğ': 'invalid_key',
        'a' * 41: 'invalid_key',
      };
      for (final MapEntry<String, String> entry in cases.entries) {
        await expectLater(
          monaryo.setAttributes(<String, String?>{entry.key: 'x'}),
          validationError(<String, String>{entry.key: entry.value}),
        );
      }
      expect(
        server.requests.where((http.Request r) => r.method == 'POST'),
        isEmpty,
      );
    });

    test('uzun değer, 50 üstü anahtar ve boş harita reddedilir; sınır değerler '
        'kabul edilir', () async {
      final Monaryo monaryo = await configure(appUserId: 'user_42');
      await expectLater(
        monaryo.setAttributes(<String, String?>{'note': 'x' * 501}),
        validationError(<String, String>{'note': 'too_long'}),
      );
      await expectLater(
        monaryo.setAttributes(<String, String?>{
          for (int i = 0; i < 51; i++) 'k$i': 'v',
        }),
        validationError(<String, String>{'attributes': 'too_many'}),
      );
      await expectLater(
        monaryo.setAttributes(<String, String?>{}),
        validationError(<String, String>{'attributes': 'required'}),
      );
      expect(
        server.requests.where((http.Request r) => r.method == 'POST'),
        isEmpty,
      );
      // Emoji iki UTF-16 birimidir ama tek karakter sayılır.
      await monaryo.setAttributes(<String, String?>{
        for (int i = 0; i < 50; i++) 'k$i': '😀' * 500,
      });
      expect(
        server.requests.where((http.Request r) => r.method == 'POST'),
        hasLength(1),
      );
    });

    test('sunucu doğrulama hatası MonaryoException olarak döner', () async {
      final Monaryo monaryo = await configure(appUserId: 'user_42');
      server.fallback = (_) => jsonResponse(
        '{"status":422,"code":"validation_failed","fields":{"\$email":"email"},'
        '"trace_id":"t1"}',
        422,
      );
      await expectLater(
        monaryo.setEmail('bozuk'),
        throwsA(
          isA<MonaryoException>()
              .having((MonaryoException e) => e.status, 'status', 422)
              .having((MonaryoException e) => e.traceId, 'traceId', 't1'),
        ),
      );
    });
  });

  group('Kısayollar', () {
    Future<List<Map<String, dynamic>>> runShortcuts(
      MonaryoPlatform platform,
    ) async {
      final Monaryo monaryo = await configure(
        appUserId: 'user_42',
        platform: platform,
      );
      await monaryo.setEmail('ayse@example.com');
      await monaryo.setDisplayName('Ayşe');
      await monaryo.setPhoneNumber(null);
      await monaryo.setPushToken('push-token');
      await monaryo.setAttConsentStatus(AttConsentStatus.notDetermined);
      await monaryo.setAdvertisingId('ad-id');
      return server
          .requestsTo('POST', attributesPath('user_42'))
          .map(attributesOf)
          .toList();
    }

    test('iOS: doğru rezerve anahtarlara yazar', () async {
      final List<Map<String, dynamic>> bodies = await runShortcuts(
        MonaryoPlatform.ios,
      );
      expect(bodies, <Map<String, dynamic>>[
        <String, dynamic>{r'$email': 'ayse@example.com'},
        <String, dynamic>{r'$displayName': 'Ayşe'},
        <String, dynamic>{r'$phoneNumber': null},
        <String, dynamic>{r'$apnsTokens': 'push-token'},
        <String, dynamic>{r'$attConsentStatus': 'notDetermined'},
        <String, dynamic>{r'$idfa': 'ad-id'},
      ]);
    });

    test(r'Android: anlık bildirim jetonu $fcmTokens, reklam kimliği '
        r'$gpsAdId anahtarına yazılır', () async {
      final List<Map<String, dynamic>> bodies = await runShortcuts(
        MonaryoPlatform.android,
      );
      expect(bodies[3], <String, dynamic>{r'$fcmTokens': 'push-token'});
      expect(bodies[5], <String, dynamic>{r'$gpsAdId': 'ad-id'});
      expect(server.requests.last.headers['X-Monaryo-Platform'], 'android');
    });
  });
}
