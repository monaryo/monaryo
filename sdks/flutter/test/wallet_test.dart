import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:monaryo_flutter/monaryo_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_helpers.dart';

const String _path = '/sdk/v1/subscribers/user_42/wallet';

const String _wallet = '''
{ "appUserId": "user_42", "balances": [
  { "currency": "coins", "name": "Coins", "balance": 0, "updatedAt": null },
  { "currency": "gems", "name": "Gems", "balance": 9007199254740993, "updatedAt": "2026-12-12T09:30:00Z" } ] }
''';

const String _operation = '''
{ "appUserId": "user_42", "transaction": { "id": "t1", "currency": "gems", "amount": -50, "reason": "spend",
  "balanceAfter": 300, "reference": "sword", "createdAt": "2026-12-12T09:31:00Z" },
  "balance": { "currency": "gems", "balance": 300 } }
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeServer server;

  Future<Monaryo> configure({
    EntitlementVerificationMode mode = EntitlementVerificationMode.disabled,
    List<String> keys = const <String>[],
    DateTime Function()? clock,
  }) => Monaryo.configure(
    apiKey: testApiKey,
    appUserId: 'user_42',
    baseUrl: 'https://api.example.com',
    httpClient: server.client,
    store: FakeStore(server.events),
    retryBaseDelay: Duration.zero,
    entitlementVerification: mode,
    signingPublicKeys: keys,
    clock: clock ?? DateTime.now,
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

  Iterable<http.Request> walletRequests() =>
      server.requests.where((http.Request r) => r.url.path.startsWith(_path));

  List<String?> keysSent() => walletRequests()
      .map((http.Request r) => r.headers['Idempotency-Key'])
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

  test('bakiyeleri 64 bit okur; ağ yoksa eski değeri döndürmez', () async {
    final Monaryo monaryo = await configure();
    respond(<http.Response?>[jsonResponse(_wallet), null]);
    final Wallet wallet = await monaryo.getWallet();
    expect(wallet.appUserId, 'user_42');
    expect(wallet.balances.map((WalletBalance b) => b.balance), <int>[
      0,
      9007199254740993,
    ]);
    expect(wallet.balances[0].updatedAt, isNull);
    expect(wallet.balances[1].updatedAt, DateTime.utc(2026, 12, 12, 9, 30));
    expect(wallet.verification, VerificationResult.notRequested);
    expect(walletRequests().single.method, 'GET');
    expect(walletRequests().single.url.path, _path);
    expect(
      (await failure(monaryo.getWallet)).code,
      MonaryoErrorCode.networkError,
    );
  });

  test('tamsayı olmayan ya da taşan bakiye yuvarlanmadan reddedilir', () async {
    final Monaryo monaryo = await configure();
    for (final String bad in <String>['1.0', '99999999999999999999', '"5"']) {
      respond(<http.Response?>[
        jsonResponse(_wallet.replaceFirst('9007199254740993', bad)),
      ]);
      expect(
        (await failure(monaryo.getWallet)).code,
        MonaryoErrorCode.unexpectedResponse,
      );
    }
  });

  test('harcama: gövde, yeni anahtar ve sonuç', () async {
    final Monaryo monaryo = await configure();
    respond(<http.Response?>[jsonResponse(_operation)]);
    final WalletOperation result = await monaryo.spendCurrency(
      currency: 'gems',
      amount: 50,
      reference: 'sword',
    );
    expect(result.balance, 300);
    expect(result.transaction.amount, -50);
    expect(result.transaction.reason, WalletTransactionReasons.spend);
    expect(result.transaction.store, isNull);
    await monaryo.spendCurrency(currency: 'gems', amount: 50);
    final List<http.Request> requests = walletRequests().toList();
    expect(requests[0].method, 'POST');
    expect(requests[0].url.path, '$_path/spend');
    expect(jsonDecode(requests[0].body), <String, Object>{
      'currency': 'gems',
      'amount': 50,
      'reference': 'sword',
    });
    expect(jsonDecode(requests[1].body), <String, Object>{
      'currency': 'gems',
      'amount': 50,
    });
    expect(keysSent()[0], hasLength(36));
    expect(keysSent()[0], isNot(keysSent()[1]));
  });

  test('5xx ve ağ hatasında aynı anahtarla yeniden dener', () async {
    final Monaryo monaryo = await configure();
    respond(<http.Response?>[
      jsonResponse('{}', 503),
      null,
      jsonResponse(_operation),
    ]);
    await monaryo.spendCurrency(currency: 'gems', amount: 50);
    expect(keysSent(), hasLength(3));
    expect(keysSent().toSet(), hasLength(1));
  });

  test('belirsiz sonuçta anahtar hatadan okunur ve yinelenir', () async {
    final Monaryo monaryo = await configure();
    for (final http.Response? outcome in <http.Response?>[
      null,
      jsonResponse('{}', 503),
      jsonResponse('{}'),
    ]) {
      server.requests.clear();
      respond(<http.Response?>[outcome]);
      final MonaryoException error = await failure(
        () => monaryo.spendCurrency(currency: 'gems', amount: 50),
      );
      expect(error.idempotencyKey, isNotNull);
      expect(error.idempotencyKey, keysSent().first);
      respond(<http.Response?>[jsonResponse(_operation)]);
      await monaryo.spendCurrency(
        currency: 'gems',
        amount: 50,
        idempotencyKey: error.idempotencyKey,
      );
      expect(keysSent().last, error.idempotencyKey);
    }
  });

  test('sunucu ret kodları yeniden denenmeden taşınır', () async {
    final Monaryo monaryo = await configure();
    for (final (int status, String code) in <(int, String)>[
      (409, MonaryoErrorCode.insufficientBalance),
      (403, MonaryoErrorCode.clientSpendDisabled),
      (404, MonaryoErrorCode.currencyNotFound),
      (409, MonaryoErrorCode.idempotencyKeyReused),
    ]) {
      server.requests.clear();
      respond(<http.Response?>[
        jsonResponse(
          '{"status":$status,"code":"$code","trace_id":"t1"}',
          status,
        ),
      ]);
      final MonaryoException error = await failure(
        () => monaryo.spendCurrency(
          currency: 'gems',
          amount: 50,
          idempotencyKey: 'order-1',
        ),
      );
      expect(error.code, code);
      expect(error.status, status);
      expect(error.traceId, 't1');
      expect(error.idempotencyKey, 'order-1');
      expect(walletRequests(), hasLength(1));
    }
  });

  test('geçersiz girdi istek gönderilmeden reddedilir', () async {
    final Monaryo monaryo = await configure();
    for (final int amount in <int>[0, -1, 1000000001]) {
      final MonaryoException error = await failure(
        () => monaryo.spendCurrency(currency: 'gems', amount: amount),
      );
      expect(error.code, MonaryoErrorCode.validationFailed);
      expect(error.status, isNull);
      expect(error.fields, <String, String>{'amount': 'invalid'});
    }
    for (final String key in <String>['', ' a', 'ş', 'a\nb', 'x' * 201]) {
      final MonaryoException error = await failure(
        () => monaryo.spendCurrency(
          currency: 'gems',
          amount: 1,
          idempotencyKey: key,
        ),
      );
      expect(error.fields, <String, String>{'Idempotency-Key': 'invalid'});
    }
    expect(
      (await failure(() => monaryo.getWalletTransactions(limit: 201))).fields,
      <String, String>{'limit': 'invalid'},
    );
    expect(walletRequests(), isEmpty);
  });

  test('işlem geçmişi sayfalanır; bilinmeyen reason korunur', () async {
    final Monaryo monaryo = await configure();
    respond(<http.Response?>[
      jsonResponse('''
{ "transactions": [ { "id": "t2", "currency": "gems", "amount": 100, "reason": "season_bonus", "balanceAfter": 400,
  "store": "apple", "storeTransactionId": "2000", "createdAt": "2026-12-12T09:31:00Z" } ], "nextCursor": "17" }
'''),
      jsonResponse('{ "transactions": [] }'),
    ]);
    final WalletTransactionPage first = await monaryo.getWalletTransactions(
      currency: 'gems',
      limit: 1,
    );
    expect(first.transactions.single.reason, 'season_bonus');
    expect(first.transactions.single.store, Store.apple);
    expect(first.nextCursor, '17');
    final WalletTransactionPage second = await monaryo.getWalletTransactions(
      currency: 'gems',
      limit: 1,
      cursor: first.nextCursor,
    );
    expect(second.transactions, isEmpty);
    expect(second.nextCursor, isNull);
    expect(walletRequests().map((http.Request r) => r.url.query), <String>[
      'currency=gems&limit=1',
      'currency=gems&limit=1&cursor=17',
    ]);
  });

  test(
    'imza: geçerli yanıt verified, değiştirilen enforced reddedilir',
    () async {
      final TestSigner signer = await TestSigner.fromSeed(
        base64.decode(signatureVectors()['testSeed'] as String),
      );
      final DateTime now = DateTime.utc(2026, 12, 12, 9, 30);
      server.fallback = (http.Request r) => signer.respond(
        r,
        r.method == 'POST'
            ? _operation
            : r.url.path.endsWith('/transactions')
            ? '{ "transactions": [] }'
            : _wallet,
        signedAt: now,
      );
      final Monaryo monaryo = await configure(
        mode: EntitlementVerificationMode.enforced,
        keys: <String>[signer.publicKeyBase64],
        clock: () => now,
      );
      expect(
        (await monaryo.getWallet()).verification,
        VerificationResult.verified,
      );
      expect(
        (await monaryo.spendCurrency(
          currency: 'gems',
          amount: 50,
        )).verification,
        VerificationResult.verified,
      );
      expect(
        (await monaryo.getWalletTransactions(limit: 5)).verification,
        VerificationResult.verified,
      );

      server.fallback = (http.Request r) async {
        final http.Response signed = await signer.respond(
          r,
          _operation,
          signedAt: now,
        );
        return http.Response(
          _operation.replaceAll('300', '999'),
          200,
          headers: signed.headers,
        );
      };
      final MonaryoException error = await failure(
        () => monaryo.spendCurrency(currency: 'gems', amount: 50),
      );
      expect(error.code, MonaryoErrorCode.signatureVerificationFailed);
      expect(error.idempotencyKey, isNotNull);
    },
  );
}
