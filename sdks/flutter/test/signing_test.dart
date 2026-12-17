import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:monaryo_flutter/monaryo_flutter.dart';
import 'package:monaryo_flutter/src/signing/response_verifier.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final Map<String, dynamic> vectors = signatureVectors();
  final List<Map<String, dynamic>> cases = (vectors['cases'] as List<dynamic>)
      .cast<Map<String, dynamic>>();
  final String vectorKeyId = vectors['keyId'] as String;
  final String vectorPublicKey = vectors['publicKey'] as String;
  final DateTime vectorTime = DateTime.fromMillisecondsSinceEpoch(
    int.parse(vectors['timestamp'] as String),
    isUtc: true,
  );

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('Test vektörleri', () {
    test('keyId açık anahtardan hesaplanır', () {
      expect(
        ResponseVerifier.keyIdFor(base64.decode(vectorPublicKey)),
        vectorKeyId,
      );
    });

    for (final Map<String, dynamic> c in cases) {
      test('${c['name']}: ileti ve imza (${c['valid']})', () async {
        final List<int> body = utf8.encode(c['body'] as String);
        expect(ResponseVerifier.sha256Hex(body), c['bodySha256']);
        final String message = ResponseVerifier.buildMessage(
          keyId: c['keyId'] as String,
          nonce: c['nonce'] as String,
          method: c['method'] as String,
          pathAndQuery: c['pathAndQuery'] as String,
          status: c['status'] as int,
          timestamp: c['timestamp'] as String,
          body: body,
        );
        expect(message, c['message']);

        final ResponseVerifier verifier = ResponseVerifier(
          mode: EntitlementVerificationMode.enforced,
          clock: () => vectorTime,
          embeddedKeys: <String>[vectorPublicKey],
        );
        final VerificationResult result = await verifier.verify(
          method: c['method'] as String,
          uri: Uri.parse('https://api.example.com${c['pathAndQuery']}'),
          nonce: (c['nonce'] as String).isEmpty ? null : c['nonce'] as String,
          status: c['status'] as int,
          headers: <String, String>{
            'x-monaryo-signature': c['signature'] as String,
            'x-monaryo-signature-key-id': c['keyId'] as String,
            'x-monaryo-signature-timestamp': c['timestamp'] as String,
          },
          body: body,
        );
        expect(
          result,
          c['valid'] == true
              ? VerificationResult.verified
              : VerificationResult.failed,
        );
      });
    }
  });

  group('ResponseVerifier kuralları', () {
    final Map<String, dynamic> valid = cases.first;
    Map<String, String> headers() => <String, String>{
      'x-monaryo-signature': valid['signature'] as String,
      'x-monaryo-signature-key-id': valid['keyId'] as String,
      'x-monaryo-signature-timestamp': valid['timestamp'] as String,
    };

    Future<VerificationResult> run(
      ResponseVerifier verifier, {
      Map<String, String>? h,
    }) => verifier.verify(
      method: 'GET',
      uri: Uri.parse('https://api.example.com${valid['pathAndQuery']}'),
      nonce: valid['nonce'] as String,
      status: 200,
      headers: h ?? headers(),
      body: utf8.encode(valid['body'] as String),
    );

    test('5 dakikadan büyük saat kayması başarısız sayılır', () async {
      final ResponseVerifier late = ResponseVerifier(
        mode: EntitlementVerificationMode.informational,
        clock: () => vectorTime.add(const Duration(minutes: 5, seconds: 1)),
        embeddedKeys: <String>[vectorPublicKey],
      );
      expect(await run(late), VerificationResult.failed);
      final ResponseVerifier ok = ResponseVerifier(
        mode: EntitlementVerificationMode.informational,
        clock: () => vectorTime.subtract(const Duration(minutes: 4)),
        embeddedKeys: <String>[vectorPublicKey],
      );
      expect(await run(ok), VerificationResult.verified);
    });

    for (final String missing in <String>[
      'x-monaryo-signature',
      'x-monaryo-signature-key-id',
      'x-monaryo-signature-timestamp',
    ]) {
      test('eksik başlık ($missing) başarısız sayılır', () async {
        final ResponseVerifier verifier = ResponseVerifier(
          mode: EntitlementVerificationMode.informational,
          clock: () => vectorTime,
          embeddedKeys: <String>[vectorPublicKey],
        );
        expect(
          await run(verifier, h: headers()..remove(missing)),
          VerificationResult.failed,
        );
      });
    }

    test('disabled kipte nonce üretilmez, sonuç notRequested', () async {
      final ResponseVerifier verifier = ResponseVerifier(
        mode: EntitlementVerificationMode.disabled,
        clock: () => vectorTime,
      );
      expect(verifier.newNonce(), isNull);
      expect(await run(verifier), VerificationResult.notRequested);
    });

    test('nonce en az 16 rastgele bayttır ve her çağrıda farklıdır', () {
      final ResponseVerifier verifier = ResponseVerifier(
        mode: EntitlementVerificationMode.informational,
        clock: () => vectorTime,
      );
      final String a = verifier.newNonce()!;
      final String b = verifier.newNonce()!;
      expect(base64.decode(a).length, greaterThanOrEqualTo(16));
      expect(a, isNot(b));
    });

    test(
      'gömülü anahtarda bilinmeyen keyId başarısızdır, /keys çağrılmaz',
      () async {
        int fetches = 0;
        final ResponseVerifier verifier = ResponseVerifier(
          mode: EntitlementVerificationMode.informational,
          clock: () => vectorTime,
          embeddedKeys: <String>[base64.encode(List<int>.filled(32, 7))],
        );
        final VerificationResult result = await verifier.verify(
          method: 'GET',
          uri: Uri.parse('https://api.example.com${valid['pathAndQuery']}'),
          nonce: valid['nonce'] as String,
          status: 200,
          headers: headers(),
          body: utf8.encode(valid['body'] as String),
          fetchKeys: () async {
            fetches++;
            return <String, dynamic>{};
          },
        );
        expect(result, VerificationResult.failed);
        expect(fetches, 0);
      },
    );

    test('geçersiz gömülü anahtar reddedilir', () {
      expect(
        () => ResponseVerifier.parsePublicKeys(<String>['AAEC']),
        throwsA(
          isA<MonaryoException>().having(
            (MonaryoException e) => e.code,
            'code',
            MonaryoErrorCode.validationFailed,
          ),
        ),
      );
    });

    test('/keys yanıtında uymayan anahtarlar atılır', () {
      final Map<String, List<int>> keys = ResponseVerifier.parseKeysResponse(
        <String, dynamic>{
          'keys': <Map<String, String>>[
            <String, String>{
              'keyId': vectorKeyId,
              'algorithm': 'Ed25519',
              'publicKey': vectorPublicKey,
            },
            <String, String>{
              'keyId': 'ffffffffffffffff',
              'algorithm': 'Ed25519',
              'publicKey': vectorPublicKey,
            },
            <String, String>{
              'keyId': vectorKeyId,
              'algorithm': 'RSA',
              'publicKey': vectorPublicKey,
            },
            <String, String>{
              'keyId': 'x',
              'algorithm': 'Ed25519',
              'publicKey': 'AAEC',
            },
          ],
        },
      );
      expect(keys.keys, <String>[vectorKeyId]);
    });

    test('yol ve sorgu SDK\'nın gönderdiği biçimdedir', () {
      final Uri uri = Uri.parse(
        'https://api.example.com/prefix/sdk/v1/offerings',
      ).replace(queryParameters: <String, String>{'appUserId': r'$anon:1 2'});
      expect(
        ResponseVerifier.pathAndQueryOf(uri),
        '/prefix/sdk/v1/offerings?appUserId=%24anon%3A1+2',
      );
    });
  });

  group('Monaryo ile uçtan uca doğrulama', () {
    late List<String> events;
    late FakeServer server;
    late TestSigner signer;
    late TestSigner rotated;
    late DateTime now;
    late int keysCalls;
    late TestSigner active;
    late bool signResponses;

    String subscriberPath(String id) =>
        '/sdk/v1/subscribers/${Uri.encodeComponent(id)}';

    setUp(() async {
      events = <String>[];
      server = FakeServer(events);
      now = vectorTime;
      keysCalls = 0;
      signResponses = true;
      signer = await TestSigner.fromSeed(
        base64.decode(vectors['testSeed'] as String),
      );
      rotated = await TestSigner.fromSeed(List<int>.generate(32, (int i) => i));
      active = signer;
      server.routes['GET /sdk/v1/keys'] = (http.Request r) {
        keysCalls++;
        expect(r.headers.containsKey('X-Monaryo-Nonce'), isFalse);
        return jsonResponse(active.keysResponse());
      };
      server.routes['GET ${subscriberPath('user_42')}'] = (http.Request r) {
        final String body = subscriberResponse();
        if (!signResponses) return jsonResponse(body);
        return active.respond(r, body, signedAt: now);
      };
      server.routes['GET /sdk/v1/offerings'] = (http.Request r) {
        if (!signResponses) return jsonResponse(offeringsResponse);
        return active.respond(r, offeringsResponse, signedAt: now);
      };
    });

    tearDown(() async {
      if (Monaryo.isConfigured) await Monaryo.instance.dispose();
    });

    Future<Monaryo> configure({
      EntitlementVerificationMode mode =
          EntitlementVerificationMode.informational,
      List<String> keys = const <String>[],
    }) => Monaryo.configure(
      apiKey: testApiKey,
      appUserId: 'user_42',
      baseUrl: 'https://api.example.com',
      httpClient: server.client,
      store: FakeStore(events),
      clock: () => now,
      retryBaseDelay: Duration.zero,
      entitlementVerification: mode,
      signingPublicKeys: keys,
    );

    test('imzalı yanıt verified; anahtar TOFU ile alınıp saklanır', () async {
      final Monaryo m = await configure();
      final CustomerInfo info = await m.getCustomerInfo();
      expect(info.verification, VerificationResult.verified);
      expect(keysCalls, 1);
      // Önbellekten dönen değer kaydedildiği andaki sonucu taşır.
      final CustomerInfo cached = await m.getCustomerInfo();
      expect(cached.verification, VerificationResult.verified);
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('monaryo.signingKeys'), contains(signer.keyId));

      // Anahtar cihazda: ikinci istekte /keys çağrılmaz.
      await m.getCustomerInfo(forceRefresh: true);
      expect(keysCalls, 1);
      final http.Request request = server
          .requestsTo('GET', subscriberPath('user_42'))
          .last;
      expect(request.headers['X-Monaryo-Nonce'], isNotEmpty);
    });

    test('informational: imzasız yanıt failed ama haklar döner', () async {
      signResponses = false;
      final Monaryo m = await configure();
      final CustomerInfo info = await m.getCustomerInfo();
      expect(info.verification, VerificationResult.failed);
      expect(info.isEntitled('premium'), isTrue);
    });

    test(
      'enforced: güvenilmez yanıt hata verir, önbellek güncellenmez',
      () async {
        signResponses = false;
        final Monaryo m = await configure(
          mode: EntitlementVerificationMode.enforced,
        );
        await expectLater(
          m.getCustomerInfo(),
          throwsA(
            isA<MonaryoException>().having(
              (MonaryoException e) => e.code,
              'code',
              MonaryoErrorCode.signatureVerificationFailed,
            ),
          ),
        );
        await expectLater(
          m.getOfferings(),
          throwsA(
            isA<MonaryoException>().having(
              (MonaryoException e) => e.code,
              'code',
              MonaryoErrorCode.signatureVerificationFailed,
            ),
          ),
        );
        final SharedPreferences prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('monaryo.customerInfo.user_42'), isNull);
        expect(prefs.getString('monaryo.offerings.user_42'), isNull);
      },
    );

    test(
      'enforced: imzasız 429/5xx gövdesi okunmadan geçici sunucu hatası olur',
      () async {
        int status = 429;
        server.routes['GET ${subscriberPath('user_42')}'] = (http.Request r) =>
            // Gövde başka bir hata gibi davranır; kodu ve durumu alınmamalı.
            http.Response(
              '{"status":404,"code":"offer_not_found","trace_id":"t"}',
              status,
            );
        final Monaryo m = await configure(
          mode: EntitlementVerificationMode.enforced,
          keys: <String>[signer.publicKeyBase64],
        );
        for (status in <int>[429, 500, 502, 503]) {
          await expectLater(
            m.getCustomerInfo(forceRefresh: true),
            throwsA(
              isA<MonaryoException>()
                  .having((MonaryoException e) => e.status, 'status', status)
                  .having((MonaryoException e) => e.isRetryable, 'geçici', true)
                  .having((MonaryoException e) => e.traceId, 'traceId', isNull)
                  .having(
                    (MonaryoException e) => e.code,
                    'code',
                    status == 429
                        ? MonaryoErrorCode.rateLimited
                        : MonaryoErrorCode.unexpectedResponse,
                  ),
            ),
          );
        }
      },
    );

    test('enforced: imzasız 5xx güvenilir önbelleğe döner', () async {
      final Monaryo m = await configure(
        mode: EntitlementVerificationMode.enforced,
        keys: <String>[signer.publicKeyBase64],
      );
      await m.getCustomerInfo();
      server.routes['GET ${subscriberPath('user_42')}'] = (http.Request r) =>
          http.Response('<html>Bad Gateway</html>', 500);
      final CustomerInfo cached = await m.getCustomerInfo(forceRefresh: true);
      expect(cached.verification, VerificationResult.verified);
    });

    test('enforced: imzasız 2xx ve 429 dışındaki 4xx reddedilir', () async {
      int status = 200;
      server.routes['GET ${subscriberPath('user_42')}'] = (http.Request r) =>
          http.Response(subscriberResponse(), status);
      final Monaryo m = await configure(
        mode: EntitlementVerificationMode.enforced,
        keys: <String>[signer.publicKeyBase64],
      );
      for (status in <int>[200, 400, 401, 404, 409, 422]) {
        await expectLater(
          m.getCustomerInfo(forceRefresh: true),
          throwsA(
            isA<MonaryoException>().having(
              (MonaryoException e) => e.code,
              'code',
              MonaryoErrorCode.signatureVerificationFailed,
            ),
          ),
        );
      }
    });

    test(
      'enforced: yeniden oynatılan (başka nonce) yanıt reddedilir',
      () async {
        server.routes['GET ${subscriberPath('user_42')}'] = (http.Request r) =>
            signer.respond(
              r,
              subscriberResponse(),
              signedAt: now,
              nonceOverride: 'YmFza2EtYmlyLW5vbmNlLTAwMDI=',
            );
        final Monaryo m = await configure(
          mode: EntitlementVerificationMode.enforced,
          keys: <String>[signer.publicKeyBase64],
        );
        await expectLater(
          m.getCustomerInfo(),
          throwsA(isA<MonaryoException>()),
        );
      },
    );

    test('disabled: nonce gönderilmez, sonuç notRequested', () async {
      final Monaryo m = await configure(
        mode: EntitlementVerificationMode.disabled,
      );
      final CustomerInfo info = await m.getCustomerInfo();
      expect(info.verification, VerificationResult.notRequested);
      expect(
        server.requests.last.headers.containsKey('X-Monaryo-Nonce'),
        isFalse,
      );
      expect(keysCalls, 0);
    });

    test('gömülü anahtarla /keys çağrılmadan doğrulanır', () async {
      final Monaryo m = await configure(
        mode: EntitlementVerificationMode.enforced,
        keys: <String>[signer.publicKeyBase64],
      );
      final CustomerInfo info = await m.getCustomerInfo();
      expect(info.verification, VerificationResult.verified);
      expect(keysCalls, 0);
    });

    test('anahtar döndürme: bilinmeyen keyId /keys yeniden okunur', () async {
      final Monaryo m = await configure();
      expect(
        (await m.getCustomerInfo()).verification,
        VerificationResult.verified,
      );
      expect(keysCalls, 1);

      active = rotated;
      final CustomerInfo info = await m.getCustomerInfo(forceRefresh: true);
      expect(info.verification, VerificationResult.verified);
      expect(keysCalls, 2);
    });

    test('aynı bilinmeyen keyId için dakikada en çok bir /keys', () async {
      // /keys eski anahtarı döndürür; yanıt yeni anahtarla imzalı.
      server.routes['GET /sdk/v1/keys'] = (http.Request r) {
        keysCalls++;
        return jsonResponse(signer.keysResponse());
      };
      active = rotated;
      final Monaryo m = await configure();
      expect(
        (await m.getCustomerInfo(forceRefresh: true)).verification,
        VerificationResult.failed,
      );
      expect(
        (await m.getCustomerInfo(forceRefresh: true)).verification,
        VerificationResult.failed,
      );
      expect(keysCalls, 1);
      now = now.add(const Duration(minutes: 1, seconds: 1));
      await m.getCustomerInfo(forceRefresh: true);
      expect(keysCalls, 2);
    });

    test('eski önbellek kaydında verification yoksa notRequested', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'monaryo.customerInfo.user_42': jsonEncode(<String, Object>{
          'fetchedAt': now.toIso8601String(),
          'subscriber': subscriberJson(),
        }),
      });
      final Monaryo m = await configure();
      final CustomerInfo info = await m.getCustomerInfo();
      expect(info.verification, VerificationResult.notRequested);
    });

    test('yeniden denemede her istek yeni nonce taşır', () async {
      int calls = 0;
      server.routes['GET ${subscriberPath('user_42')}'] = (http.Request r) {
        calls++;
        if (calls == 1) return http.Response('{"status":503}', 503);
        return signer.respond(r, subscriberResponse(), signedAt: now);
      };
      final Monaryo m = await configure(keys: <String>[signer.publicKeyBase64]);
      final CustomerInfo info = await m.getCustomerInfo();
      expect(info.verification, VerificationResult.verified);
      final List<String?> nonces = server
          .requestsTo('GET', subscriberPath('user_42'))
          .map((http.Request r) => r.headers['X-Monaryo-Nonce'])
          .toList();
      expect(nonces, hasLength(2));
      expect(nonces.toSet(), hasLength(2));
    });
  });
}
