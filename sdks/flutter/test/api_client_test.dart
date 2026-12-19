import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:monaryo_flutter/monaryo_flutter.dart';
import 'package:monaryo_flutter/src/api_client.dart';

MonaryoApiClient _client(
  MockClient mock, {
  MonaryoPlatform platform = MonaryoPlatform.ios,
}) => MonaryoApiClient(
  apiKey: 'mpk_test',
  baseUrl: 'https://api.example.com/',
  platform: platform,
  httpClient: mock,
  retryBaseDelay: Duration.zero,
);

void main() {
  test('zorunlu başlıkları gönderir', () async {
    late http.Request captured;
    final MonaryoApiClient api = _client(
      MockClient((http.Request r) async {
        captured = r;
        return http.Response('{}', 200);
      }),
      platform: MonaryoPlatform.android,
    );

    await api.post('/sdk/v1/purchases', <String, dynamic>{'a': 1});

    expect(captured.url.toString(), 'https://api.example.com/sdk/v1/purchases');
    expect(captured.headers['Authorization'], 'Bearer mpk_test');
    expect(captured.headers['X-Monaryo-SDK'], 'flutter/1.4.1');
    expect(captured.headers['X-Monaryo-Platform'], 'android');
    expect(captured.headers['Content-Type'], startsWith('application/json'));
    expect(captured.headers['Idempotency-Key'], isNotEmpty);
    expect(captured.body, '{"a":1}');
  });

  test('appUserId yol parçasında yüzde-kodlanır', () {
    expect(MonaryoApiClient.encodeUserId(r'$anon:3f1c'), '%24anon%3A3f1c');
    expect(MonaryoApiClient.encodeUserId('a@b.c'), 'a%40b.c');
  });

  for (final int status in <int>[429, 502, 503, 504]) {
    test('$status yanıtında yeniden dener ve başarıyı döndürür', () async {
      int calls = 0;
      final Set<String?> idempotencyKeys = <String?>{};
      final MonaryoApiClient api = _client(
        MockClient((http.Request r) async {
          calls++;
          idempotencyKeys.add(r.headers['Idempotency-Key']);
          if (calls < 3) return http.Response('{"status":$status}', status);
          return http.Response('{"ok":true}', 200);
        }),
      );

      final Map<String, dynamic> result = await api.post(
        '/x',
        <String, dynamic>{},
      );

      expect(result['ok'], isTrue);
      expect(calls, 3);
      expect(idempotencyKeys, hasLength(1));
    });
  }

  test('en çok 3 deneme yapar ve son hatayı fırlatır', () async {
    int calls = 0;
    final MonaryoApiClient api = _client(
      MockClient((http.Request r) async {
        calls++;
        return http.Response(
          '{"status":503,"code":"store_unavailable","trace_id":"t-1"}',
          503,
        );
      }),
    );

    await expectLater(
      api.get('/x'),
      throwsA(
        isA<MonaryoException>()
            .having((MonaryoException e) => e.code, 'code', 'store_unavailable')
            .having((MonaryoException e) => e.traceId, 'traceId', 't-1'),
      ),
    );
    expect(calls, 3);
  });

  test('diğer 4xx yanıtları yeniden denenmez', () async {
    int calls = 0;
    final MonaryoApiClient api = _client(
      MockClient((http.Request r) async {
        calls++;
        return http.Response(
          '{"status":401,"code":"invalid_api_key","trace_id":"t-2"}',
          401,
        );
      }),
    );

    await expectLater(
      api.get('/x'),
      throwsA(
        isA<MonaryoException>()
            .having((MonaryoException e) => e.status, 'status', 401)
            .having(
              (MonaryoException e) => e.code,
              'code',
              MonaryoErrorCode.invalidApiKey,
            ),
      ),
    );
    expect(calls, 1);
  });

  test('ağ hatası network_error olarak raporlanır', () async {
    int calls = 0;
    final MonaryoApiClient api = _client(
      MockClient((http.Request r) async {
        calls++;
        throw http.ClientException('bağlantı yok');
      }),
    );

    await expectLater(
      api.get('/x'),
      throwsA(
        isA<MonaryoException>().having(
          (MonaryoException e) => e.code,
          'code',
          MonaryoErrorCode.networkError,
        ),
      ),
    );
    expect(calls, 3);
  });

  test('sorgu parametrelerini ekler', () async {
    late Uri captured;
    final MonaryoApiClient api = _client(
      MockClient((http.Request r) async {
        captured = r.url;
        return http.Response('{}', 200);
      }),
    );
    await api.get(
      '/sdk/v1/offerings',
      query: <String, String>{'appUserId': r'$anon:1'},
    );
    expect(captured.queryParameters['appUserId'], r'$anon:1');
  });
}
