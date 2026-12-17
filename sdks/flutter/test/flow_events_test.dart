import 'dart:convert';
import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:monaryo_flutter/monaryo_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_helpers.dart';

Matcher _throwsCode(String code) => throwsA(
  isA<MonaryoException>().having((MonaryoException e) => e.code, 'code', code),
);

void main() {
  final TestWidgetsFlutterBinding binding =
      TestWidgetsFlutterBinding.ensureInitialized();

  const String sessionId = '5a0d2c1e-7b3f-4c1a-8e2d-0c9b8a7f6e5d';
  late List<String> events;
  late FakeServer server;
  late DateTime now;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    events = <String>[];
    server = FakeServer(events);
    now = DateTime.utc(2026, 12, 14, 9, 30);
  });

  tearDown(() async {
    binding.platformDispatcher.clearLocaleTestValue();
    if (Monaryo.isConfigured) await Monaryo.instance.dispose();
  });

  Future<Monaryo> configure() => Monaryo.configure(
    apiKey: testApiKey,
    appUserId: 'user_42',
    baseUrl: 'https://api.example.com',
    httpClient: server.client,
    store: FakeStore(events),
    clock: () => now,
    retryBaseDelay: Duration.zero,
  );

  List<Map<String, dynamic>> sentEvents() => <Map<String, dynamic>>[
    for (final http.Request r in server.requestsTo('POST', '/sdk/v1/events'))
      for (final Object? e
          in (jsonDecode(r.body) as Map<String, dynamic>)['events']
              as List<dynamic>)
        e! as Map<String, dynamic>,
  ];

  void acceptEvents() {
    server.routes['POST /sdk/v1/events'] = (http.Request r) =>
        jsonResponse('{"accepted":1,"duplicates":0}');
  }

  group('Monaryo.getFlow', () {
    test('yayındaki akışı indirir ve önbelleğe almaz', () async {
      server.routes['GET /sdk/v1/flows/onboarding'] = (http.Request r) =>
          jsonResponse(flowResponse());
      final Monaryo m = await configure();
      final MonaryoFlow flow = await m.getFlow('onboarding');
      expect(flow.id, 'onboarding');
      expect(flow.version, 3);
      expect(flow.document.screens, hasLength(5));
      await m.getFlow('onboarding');
      expect(
        server.requestsTo('GET', '/sdk/v1/flows/onboarding'),
        hasLength(2),
      );
    });

    test('geçersiz kimliği istek göndermeden reddeder', () async {
      final Monaryo m = await configure();
      final int before = server.requests.length;
      for (final String id in <String>[
        '',
        'a',
        'Onboarding',
        '1flow',
        'a_b',
        'a/b',
        'a' * 64,
      ]) {
        await expectLater(
          m.getFlow(id),
          throwsA(
            isA<MonaryoException>()
                .having(
                  (MonaryoException e) => e.code,
                  'code',
                  MonaryoErrorCode.validationFailed,
                )
                .having(
                  (MonaryoException e) => e.fields,
                  'fields',
                  <String, String>{'flowId': 'invalid'},
                ),
          ),
          reason: id,
        );
      }
      expect(server.requests, hasLength(before));
    });

    test('sunucu, belge ve ağ hatalarını taşır', () async {
      final Monaryo m = await configure();
      server.routes['GET /sdk/v1/flows/onboarding'] = (http.Request r) =>
          jsonResponse('{"status":404,"code":"flow_not_found"}', 404);
      await expectLater(
        m.getFlow('onboarding'),
        _throwsCode(MonaryoErrorCode.flowNotFound),
      );

      server.routes['GET /sdk/v1/flows/onboarding'] = (http.Request r) =>
          jsonResponse(
            flowResponse(
              document: exampleFlowDocument(
                overrides: <String, dynamic>{'schemaVersion': 2},
              ),
            ),
          );
      await expectLater(
        m.getFlow('onboarding'),
        _throwsCode(MonaryoErrorCode.flowUnsupportedSchema),
      );

      server.routes['GET /sdk/v1/flows/onboarding'] = (http.Request r) =>
          jsonResponse(
            flowResponse(
              document: exampleFlowDocument(screens: <Map<String, dynamic>>[]),
            ),
          );
      await expectLater(
        m.getFlow('onboarding'),
        _throwsCode(MonaryoErrorCode.flowInvalidDocument),
      );

      server.routes['GET /sdk/v1/flows/onboarding'] = (http.Request r) =>
          throw http.ClientException('çevrimdışı');
      await expectLater(
        m.getFlow('onboarding'),
        _throwsCode(MonaryoErrorCode.networkError),
      );
    });
  });

  group('Monaryo.trackFlowEvent', () {
    test(
      'olayı sözleşmedeki alanlarla, paywall alanları olmadan gönderir',
      () async {
        binding.platformDispatcher.localeTestValue = const Locale('tr', 'TR');
        acceptEvents();
        final Monaryo m = await configure();
        final MonaryoFlow flow = exampleFlow();
        await m.trackFlowEvent(
          FlowEventType.flowViewed,
          flow: flow,
          sessionId: sessionId,
          sequence: 0,
          // `flow_viewed` ekran taşımaz.
          screenId: 'welcome',
        );
        await m.trackFlowEvent(
          FlowEventType.flowAnswer,
          flow: flow,
          sessionId: sessionId,
          sequence: 3,
          screenId: 'goal',
          questionId: 'goal',
          optionIds: <String>['work'],
        );
        await m.trackFlowEvent(
          FlowEventType.flowAnswer,
          flow: flow,
          sessionId: sessionId,
          sequence: 4,
          screenId: 'topics',
          questionId: 'topics',
          optionIds: <String>[],
          locale: 'en-GB',
        );
        await m.flushPaywallEvents();

        final List<Map<String, dynamic>> sent = sentEvents();
        expect(sent, hasLength(3));
        expect(
          sent[0].keys,
          unorderedEquals(<String>[
            'id',
            'type',
            'appUserId',
            'occurredAt',
            'flowId',
            'flowVersion',
            'sessionId',
            'sequence',
            'locale',
          ]),
        );
        expect(sent[0]['type'], 'flow_viewed');
        expect(sent[0]['appUserId'], 'user_42');
        expect(sent[0]['occurredAt'], '2026-12-14T09:30:00Z');
        expect(sent[0]['flowId'], 'onboarding');
        expect(sent[0]['flowVersion'], 3);
        expect(sent[0]['sessionId'], sessionId);
        expect(sent[0]['sequence'], 0);
        expect(sent[0]['locale'], 'tr-TR');

        // Soru `attributeKey` tanımlıyorsa yanıtı özniteliğe sunucu bu olaydan
        // yazar; SDK ayrıca öznitelik göndermez.
        expect(sent[1]['type'], 'flow_answer');
        expect(sent[1]['screenId'], 'goal');
        expect(sent[1]['questionId'], 'goal');
        expect(sent[1]['optionIds'], <String>['work']);
        expect(sent[1].containsKey('offeringId'), isFalse);
        expect(sent[1].containsKey('paywallId'), isFalse);
        // Boş liste gönderilir: sunucu özniteliği siler.
        expect(sent[2]['optionIds'], isEmpty);
        expect(sent[2]['locale'], 'en-GB');
        expect(
          sent.map((Map<String, dynamic> e) => e['id']).toSet(),
          hasLength(3),
        );
        expect(
          server.requests.where(
            (http.Request r) => r.url.path.endsWith('/attributes'),
          ),
          isEmpty,
        );
        expect(m.pendingFlowEvents, isEmpty);
      },
    );

    test('zorunlu alanı eksik olayı reddeder', () async {
      final Monaryo m = await configure();
      final MonaryoFlow flow = exampleFlow();
      await expectLater(
        m.trackFlowEvent(
          FlowEventType.flowScreenViewed,
          flow: flow,
          sessionId: sessionId,
          sequence: 1,
        ),
        _throwsCode(MonaryoErrorCode.validationFailed),
      );
      await expectLater(
        m.trackFlowEvent(
          FlowEventType.flowAnswer,
          flow: flow,
          sessionId: sessionId,
          sequence: 2,
          screenId: 'goal',
        ),
        throwsA(
          isA<MonaryoException>().having(
            (MonaryoException e) => e.fields,
            'fields',
            <String, String>{'questionId': 'required', 'optionIds': 'required'},
          ),
        ),
      );
      expect(m.pendingFlowEvents, isEmpty);
    });

    test(
      'çevrimdışıyken aynı id ile saklar ve paywall olaylarıyla birlikte gönderir',
      () async {
        server.routes['POST /sdk/v1/events'] = (http.Request r) =>
            throw http.ClientException('çevrimdışı');
        final Monaryo first = await configure();
        await first.trackFlowEvent(
          FlowEventType.flowScreenViewed,
          flow: exampleFlow(),
          sessionId: sessionId,
          sequence: 1,
          screenId: 'welcome',
        );
        await first.trackPaywallEvent(
          PaywallEventType.paywallImpression,
          offering: paywallOffering(),
        );
        await first.flushPaywallEvents();
        final FlowEvent queued = first.pendingFlowEvents.single;
        expect(queued.type, FlowEventType.flowScreenViewed);
        expect(queued.screenId, 'welcome');
        expect(queued.sequence, 1);
        expect(first.pendingPaywallEvents, hasLength(1));
        await first.dispose();

        // Uygulama yeniden açıldı ve ağ geldi.
        acceptEvents();
        final Monaryo second = await configure();
        await second.flushPaywallEvents();
        expect(second.pendingFlowEvents, isEmpty);
        expect(second.pendingPaywallEvents, isEmpty);
        // Çevrimdışı denemeler de kayıtlıdır; yalnız son (başarılı) istek okunur.
        final List<Map<String, dynamic>> sent = <Map<String, dynamic>>[
          for (final Object? e
              in (jsonDecode(
                        server.requestsTo('POST', '/sdk/v1/events').last.body,
                      )
                      as Map<String, dynamic>)['events']
                  as List<dynamic>)
            e! as Map<String, dynamic>,
        ];
        expect(sent.map((Map<String, dynamic> e) => e['type']), <String>[
          'flow_screen_viewed',
          'paywall_impression',
        ]);
        expect(sent[0]['id'], queued.id);
      },
    );
  });
}
