import 'dart:convert';
import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:monaryo_flutter/monaryo_flutter.dart';
import 'package:monaryo_flutter/src/api_client.dart';
import 'package:monaryo_flutter/src/events/paywall_events.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_helpers.dart';

void main() {
  final TestWidgetsFlutterBinding binding =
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

  List<Map<String, dynamic>> sentEvents() => <Map<String, dynamic>>[
    for (final http.Request r in server.requestsTo('POST', '/sdk/v1/events'))
      for (final Object? e
          in (jsonDecode(r.body) as Map<String, dynamic>)['events']
              as List<dynamic>)
        e! as Map<String, dynamic>,
  ];

  group('UUID v4', () {
    test('RFC 4122 sürüm 4 biçiminde ve benzersizdir', () {
      final RegExp pattern = RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      );
      final Set<String> ids = <String>{
        for (int i = 0; i < 200; i++) generateUuidV4(),
      };
      expect(ids, hasLength(200));
      for (final String id in ids) {
        expect(id, matches(pattern));
      }
    });
  });

  group('PaywallEventQueue', () {
    late SharedPreferences prefs;
    late PaywallEventQueue queue;

    PaywallEvent event(
      String id, {
      PaywallEventType type = PaywallEventType.paywallImpression,
      DateTime? at,
    }) => PaywallEvent(
      id: id,
      type: type,
      appUserId: 'user_42',
      occurredAt: at ?? now,
      offeringId: 'default',
      paywallId: 'default',
      paywallVersion: 3,
      packageId: type == PaywallEventType.purchaseStarted ? r'$annual' : null,
      locale: 'tr-TR',
    );

    setUp(() async {
      prefs = await SharedPreferences.getInstance();
      queue = PaywallEventQueue(
        api: MonaryoApiClient(
          apiKey: testApiKey,
          baseUrl: 'https://api.example.com',
          platform: MonaryoPlatform.ios,
          httpClient: server.client,
          retryBaseDelay: Duration.zero,
        ),
        prefs: prefs,
        clock: () => now,
      );
    });

    test('başarılı gönderimde olay silinir ve gövde sözleşmeye uyar', () async {
      server.routes['POST /sdk/v1/events'] = (http.Request r) =>
          jsonResponse('{"accepted":1,"duplicates":0}');
      await queue.enqueue(
        event('id-1', type: PaywallEventType.purchaseStarted),
      );
      await queue.flush();

      final http.Request request = server.requests.single;
      expect(request.headers['Authorization'], 'Bearer $testApiKey');
      expect(request.headers['Idempotency-Key'], isNotNull);
      expect(sentEvents().single, <String, dynamic>{
        'id': 'id-1',
        'type': 'purchase_started',
        'appUserId': 'user_42',
        'occurredAt': '2026-12-12T09:30:00Z',
        'offeringId': 'default',
        'paywallId': 'default',
        'paywallVersion': 3,
        'packageId': r'$annual',
        'locale': 'tr-TR',
      });
      expect(queue.pending, isEmpty);
      expect(prefs.getString(PaywallEventQueue.storageKey), isNull);
    });

    test(
      'ağ hatasında olay kalıcı kalır ve aynı id ile yeniden gönderilir',
      () async {
        server.routes['POST /sdk/v1/events'] = (http.Request r) =>
            throw http.ClientException('çevrimdışı');
        await queue.enqueue(event('id-1'));
        await queue.flush();
        expect(queue.pending.map((PaywallEvent e) => e.id), <String>['id-1']);
        // Kalıcı depolamada da bulunur (uygulama yeniden açılsa da kaybolmaz).
        expect(prefs.getString(PaywallEventQueue.storageKey), contains('id-1'));

        server.requests.clear();
        server.routes['POST /sdk/v1/events'] = (http.Request r) =>
            jsonResponse('{"accepted":1,"duplicates":0}');
        await queue.flush();
        expect(sentEvents().single['id'], 'id-1');
        expect(queue.pending, isEmpty);
      },
    );

    test('429 ve 5xx yanıtlarında olaylar kuyrukta kalır', () async {
      server.routes['POST /sdk/v1/events'] = (http.Request r) =>
          jsonResponse('{"status":429,"code":"rate_limited"}', 429);
      await queue.enqueue(event('id-1'));
      await queue.flush();
      expect(queue.pending, hasLength(1));

      server.routes['POST /sdk/v1/events'] = (http.Request r) =>
          jsonResponse('{"status":503,"code":"store_unavailable"}', 503);
      await queue.flush();
      expect(queue.pending, hasLength(1));
      // Her denemede (3 deneme × 2 gönderim) aynı id gönderildi.
      expect(
        sentEvents().map((Map<String, dynamic> e) => e['id']).toSet(),
        <String>{'id-1'},
      );
    });

    test('429 dışındaki 4xx yanıtlarında olaylar düşürülür', () async {
      server.routes['POST /sdk/v1/events'] = (http.Request r) => jsonResponse(
        '{"status":422,"code":"validation_failed","fields":{"events":"invalid"}}',
        422,
      );
      await queue.enqueue(event('id-1'));
      await queue.flush();
      expect(server.requestsTo('POST', '/sdk/v1/events'), hasLength(1));
      expect(queue.pending, isEmpty);
    });

    test('kuyruk en çok 100 olay tutar; en eski düşer', () async {
      server.routes['POST /sdk/v1/events'] = (http.Request r) =>
          throw http.ClientException('çevrimdışı');
      for (int i = 0; i < 105; i++) {
        await queue.enqueue(event('id-$i'));
      }
      await queue.flush();
      final List<PaywallEvent> pending = queue.pending;
      expect(pending, hasLength(PaywallEventQueue.maxQueueSize));
      expect(pending.first.id, 'id-5');
      expect(pending.last.id, 'id-104');
    });

    test('istek başına en çok 50 olay gönderilir', () async {
      server.routes['POST /sdk/v1/events'] = (http.Request r) =>
          throw http.ClientException('çevrimdışı');
      for (int i = 0; i < 70; i++) {
        await queue.enqueue(event('id-$i'));
      }
      await queue.flush();
      server.requests.clear();
      server.routes['POST /sdk/v1/events'] = (http.Request r) =>
          jsonResponse('{"accepted":1,"duplicates":0}');
      await queue.flush();
      final List<int> sizes = server
          .requestsTo('POST', '/sdk/v1/events')
          .map(
            (http.Request r) =>
                ((jsonDecode(r.body) as Map<String, dynamic>)['events']
                        as List<dynamic>)
                    .length,
          )
          .toList();
      expect(sizes, <int>[50, 20]);
      expect(queue.pending, isEmpty);
    });

    test('30 günden eski olaylar gönderilmeden düşürülür', () async {
      server.routes['POST /sdk/v1/events'] = (http.Request r) =>
          jsonResponse('{"accepted":1,"duplicates":0}');
      await prefs.setString(
        PaywallEventQueue.storageKey,
        jsonEncode(<Map<String, Object>>[
          event('old', at: now.subtract(const Duration(days: 31))).toJson(),
          event('new').toJson(),
        ]),
      );
      await queue.flush();
      expect(sentEvents().map((Map<String, dynamic> e) => e['id']), <String>[
        'new',
      ]);
      expect(queue.pending, isEmpty);
    });
  });

  group('Monaryo.trackPaywallEvent', () {
    late FakeStore store;

    Future<Monaryo> configure() {
      store = FakeStore(events);
      return Monaryo.configure(
        apiKey: testApiKey,
        appUserId: 'user_42',
        baseUrl: 'https://api.example.com',
        httpClient: server.client,
        store: store,
        clock: () => now,
        retryBaseDelay: Duration.zero,
      );
    }

    tearDown(() async {
      binding.platformDispatcher.clearLocaleTestValue();
      if (Monaryo.isConfigured) await Monaryo.instance.dispose();
    });

    test('paywall ve deney bilgisiyle olay gönderir', () async {
      binding.platformDispatcher.localeTestValue = const Locale('tr', 'TR');
      server.routes['POST /sdk/v1/events'] = (http.Request r) =>
          jsonResponse('{"accepted":1,"duplicates":0}');
      final Monaryo m = await configure();
      await m.trackPaywallEvent(
        PaywallEventType.paywallImpression,
        offering: paywallOffering(),
      );
      await m.flushPaywallEvents();

      final Map<String, dynamic> sent = sentEvents().single;
      expect(sent['type'], 'paywall_impression');
      expect(sent['appUserId'], 'user_42');
      expect(sent['offeringId'], 'default');
      expect(sent['paywallId'], 'default');
      expect(sent['paywallVersion'], 3);
      expect(sent['experimentId'], 'exp_1');
      expect(sent['variant'], 'b');
      expect(sent['locale'], 'tr-TR');
      expect(sent.containsKey('packageId'), isFalse);
      expect(m.pendingPaywallEvents, isEmpty);
    });

    test('purchase_started packageId olmadan reddedilir', () async {
      final Monaryo m = await configure();
      await expectLater(
        m.trackPaywallEvent(
          PaywallEventType.purchaseStarted,
          offering: paywallOffering(),
        ),
        throwsA(
          isA<MonaryoException>().having(
            (MonaryoException e) => e.code,
            'code',
            MonaryoErrorCode.validationFailed,
          ),
        ),
      );
    });

    test('önceki oturumdan kalan olaylar configure ile gönderilir', () async {
      server.routes['POST /sdk/v1/events'] = (http.Request r) =>
          throw http.ClientException('çevrimdışı');
      final Monaryo first = await configure();
      await first.trackPaywallEvent(
        PaywallEventType.paywallClose,
        offering: paywallOffering(),
      );
      await first.flushPaywallEvents();
      expect(first.pendingPaywallEvents, hasLength(1));
      final String id = first.pendingPaywallEvents.single.id;

      server.routes['POST /sdk/v1/events'] = (http.Request r) =>
          jsonResponse('{"accepted":1,"duplicates":0}');
      final Monaryo second = await configure();
      await settle();
      await second.flushPaywallEvents();
      expect(second.pendingPaywallEvents, isEmpty);
      expect(sentEvents().last['id'], id);
    });
  });
}
