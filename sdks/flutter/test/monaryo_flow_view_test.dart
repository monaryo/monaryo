import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:monaryo_flutter/monaryo_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_helpers.dart';

const ValueKey<String> _skipKey = ValueKey<String>('monaryo.flow.skip');
const ValueKey<String> _backKey = ValueKey<String>('monaryo.flow.back');
const ValueKey<String> _closeKey = ValueKey<String>('monaryo.flow.close');
const ValueKey<String> _progressKey = ValueKey<String>('monaryo.flow.progress');
const ValueKey<String> _paywallCloseKey = ValueKey<String>(
  'monaryo.paywall.close',
);

ValueKey<String> _optionKey(String question, String option) =>
    ValueKey<String>('monaryo.flow.option.$question.$option');

void main() {
  late List<String> events;
  late FakeServer server;
  late FakeStore store;

  List<Map<String, dynamic>> sentEvents() => <Map<String, dynamic>>[
    for (final http.Request r in server.requestsTo('POST', '/sdk/v1/events'))
      for (final Object? e
          in (jsonDecode(r.body) as Map<String, dynamic>)['events']
              as List<dynamic>)
        e! as Map<String, dynamic>,
  ];

  List<String> flowTypes() => <String>[
    for (final Map<String, dynamic> e in sentEvents())
      if ((e['type'] as String).startsWith('flow_')) e['type'] as String,
  ];

  Future<void> drain(WidgetTester tester) async {
    for (int i = 0; i < 10; i++) {
      await tester.pump();
    }
  }

  Future<void> setUpSdk(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    events = <String>[];
    server = FakeServer(events);
    server.routes['POST /sdk/v1/events'] = (http.Request r) =>
        jsonResponse('{"accepted":1,"duplicates":0}');
    server.routes['GET /sdk/v1/flows/onboarding'] = (http.Request r) =>
        jsonResponse(flowResponse());
    store = FakeStore(events);
    tester.platformDispatcher.localeTestValue = const Locale('tr', 'TR');
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await Monaryo.configure(
      apiKey: testApiKey,
      appUserId: 'user_42',
      baseUrl: 'https://api.example.com',
      httpClient: server.client,
      store: store,
      clock: () => DateTime.utc(2026, 12, 14, 9, 30),
      retryBaseDelay: Duration.zero,
    );
    addTearDown(() async {
      if (Monaryo.isConfigured) await Monaryo.instance.dispose();
    });
  }

  /// Widget ağacını kaldırır ve arka plandaki olay gönderimlerini bitirir.
  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await drain(tester);
  }

  Future<void> pumpFlow(
    WidgetTester tester, {
    MonaryoFlow? flow,
    required ValueChanged<FlowResult> onFinished,
    Future<bool> Function()? onRequestNotifications,
    ValueChanged<Uri>? onOpenUrl,
    Locale? locale,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MonaryoFlowView(
          flow: flow ?? exampleFlow(),
          onFinished: onFinished,
          onRequestNotifications: onRequestNotifications,
          onOpenUrl: onOpenUrl,
          locale: locale,
        ),
      ),
    );
    await drain(tester);
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text));
    await tester.pump();
    await tester.tap(find.text(text));
    await drain(tester);
  }

  Future<void> tapKey(WidgetTester tester, Key key) async {
    await tester.ensureVisible(find.byKey(key));
    await tester.pump();
    await tester.tap(find.byKey(key));
    await drain(tester);
  }

  testWidgets('ekranları çizer, dallanır ve sonucu bir kez bildirir', (
    WidgetTester tester,
  ) async {
    await setUpSdk(tester);
    final List<FlowResult> results = <FlowResult>[];
    int permissionRequests = 0;
    await pumpFlow(
      tester,
      onFinished: results.add,
      onRequestNotifications: () async {
        permissionRequests++;
        return false;
      },
    );

    expect(find.text("Acme'ye hoş geldiniz"), findsOneWidget);
    expect(find.byKey(_progressKey), findsOneWidget);
    // Belge kapatma düğmesini kapatmıştır; ilk ekranda geri düğmesi de yoktur.
    expect(find.byKey(_closeKey), findsNothing);
    expect(find.byKey(_backKey), findsNothing);
    expect(
      tester.widget<LinearProgressIndicator>(find.byKey(_progressKey)).value,
      closeTo(0.2, 0.0001),
    );

    await tapText(tester, 'Başla');
    expect(find.text('Ana hedefiniz nedir?'), findsOneWidget);
    expect(find.byKey(_backKey), findsOneWidget);

    // "Ev" seçeneği bildirim ekranına atlar; konu ekranı görülmez.
    await tapKey(tester, _optionKey('goal', 'home'));
    expect(find.text('Hatırlatmaları açın'), findsOneWidget);
    expect(find.byKey(_skipKey), findsOneWidget);

    await tapKey(tester, _backKey);
    expect(find.text('Ana hedefiniz nedir?'), findsOneWidget);
    await tapKey(tester, _optionKey('goal', 'home'));

    await tapText(tester, 'Bildirimlere izin ver');
    expect(permissionRequests, 1);
    // İzin verilmese de akış sürer.
    expect(find.text('Her şey hazır'), findsOneWidget);

    await tapText(tester, 'Ücretsiz başla');
    expect(results, hasLength(1));
    expect(results.single.status, FlowResultStatus.completed);
    expect(results.single.answers, <String, List<String>>{
      'goal': <String>['home'],
    });
    expect(results.single.lastScreenId, 'offer');

    await finish(tester);
    expect(results, hasLength(1));
    expect(flowTypes(), <String>[
      'flow_viewed',
      'flow_screen_viewed',
      'flow_screen_viewed',
      'flow_answer',
      'flow_screen_viewed',
      'flow_screen_viewed',
      'flow_screen_viewed',
      'flow_screen_viewed',
      'flow_completed',
    ]);
    final List<Map<String, dynamic>> sent = sentEvents();
    expect(
      sent.map((Map<String, dynamic> e) => e['sequence']),
      List<int>.generate(9, (int i) => i),
    );
    expect(
      sent.map((Map<String, dynamic> e) => e['sessionId']).toSet(),
      hasLength(1),
    );
    final Map<String, dynamic> answer = sent.firstWhere(
      (Map<String, dynamic> e) => e['type'] == 'flow_answer',
    );
    expect(answer['questionId'], 'goal');
    expect(answer['optionIds'], <String>['home']);
    expect(answer['locale'], 'tr-TR');
  });

  testWidgets(
    'zorunlu soru yanıtlanmadan düğme çalışmaz; atlama yanıt göndermez',
    (WidgetTester tester) async {
      await setUpSdk(tester);
      final List<FlowResult> results = <FlowResult>[];
      final MonaryoFlow flow = exampleFlow(
        screens: <Map<String, dynamic>>[
          flowScreen(
            'one',
            <Map<String, dynamic>>[
              flowChoice('multiChoice', 'q'),
              flowButton(flowNext),
            ],
            skip: <String, dynamic>{'type': 'complete'},
          ),
        ],
        overrides: <String, dynamic>{'closeButton': true},
      );
      await pumpFlow(tester, flow: flow, onFinished: results.add);

      await tapText(tester, 'Başla');
      expect(results, isEmpty);
      await tapKey(tester, _optionKey('q', 'b'));
      await tapKey(tester, _skipKey);
      expect(results.single.status, FlowResultStatus.completed);
      expect(results.single.answers, isEmpty);

      await finish(tester);
      expect(flowTypes(), <String>[
        'flow_viewed',
        'flow_screen_viewed',
        'flow_completed',
      ]);
    },
  );

  testWidgets('kapatma düğmesi dismissed sonucu verir', (
    WidgetTester tester,
  ) async {
    await setUpSdk(tester);
    final List<FlowResult> results = <FlowResult>[];
    await pumpFlow(
      tester,
      flow: exampleFlow(overrides: <String, dynamic>{'closeButton': true}),
      onFinished: results.add,
    );
    await tapText(tester, 'Başla');
    await tapKey(tester, _closeKey);
    expect(results.single.status, FlowResultStatus.dismissed);
    expect(results.single.lastScreenId, 'goal');
    await finish(tester);
    expect(flowTypes().last, 'flow_dismissed');
    expect(
      flowTypes().where((String t) => t == 'flow_dismissed'),
      hasLength(1),
    );
  });

  testWidgets(
    'ağaçtan kaldırılan akış flow_dismissed gönderir, onFinished çağrılmaz',
    (WidgetTester tester) async {
      await setUpSdk(tester);
      final List<FlowResult> results = <FlowResult>[];
      await pumpFlow(tester, onFinished: results.add);
      await finish(tester);
      expect(results, isEmpty);
      expect(flowTypes(), <String>[
        'flow_viewed',
        'flow_screen_viewed',
        'flow_dismissed',
      ]);
    },
  );

  testWidgets('bağlantıyı onOpenUrl geri çağrısı açar', (
    WidgetTester tester,
  ) async {
    await setUpSdk(tester);
    final List<Uri> opened = <Uri>[];
    await pumpFlow(tester, onFinished: (_) {}, onOpenUrl: opened.add);
    await tapText(tester, 'Gizlilik politikası');
    expect(opened, <Uri>[Uri.parse('https://monaryo.com/legal/privacy')]);
    expect(find.text("Acme'ye hoş geldiniz"), findsOneWidget);
    await finish(tester);
  });

  testWidgets('verilen yerel ayarı kullanır ve olaylara yazar', (
    WidgetTester tester,
  ) async {
    await setUpSdk(tester);
    await pumpFlow(tester, onFinished: (_) {}, locale: const Locale('en'));
    final FlowDocument document = exampleFlow().document;
    expect(find.text(document.strings['en']!['welcomeTitle']!), findsOneWidget);
    expect(find.text("Acme'ye hoş geldiniz"), findsNothing);
    await finish(tester);
    expect(sentEvents().first['locale'], 'en');
  });

  testWidgets(
    'showPaywall yerleşimin paywall\'unu açar; kapanınca then uygulanır',
    (WidgetTester tester) async {
      await setUpSdk(tester);
      server.routes['GET /sdk/v1/offerings'] = (http.Request r) =>
          jsonResponse(offeringsWithPaywallResponse());
      store.products = <String, ProductDetails>{
        'com.acme.premium.annual': product('com.acme.premium.annual'),
        'com.acme.premium.monthly': product(
          'com.acme.premium.monthly',
          rawPrice: 7.99,
        ),
      };
      final List<FlowResult> results = <FlowResult>[];
      final MonaryoFlow flow = exampleFlow(
        screens: <Map<String, dynamic>>[
          flowScreen('offer', <Map<String, dynamic>>[
            flowButton(<String, dynamic>{
              'type': 'showPaywall',
              'placement': 'onboarding',
              'then': 'complete',
            }, textKey: 'offerSee'),
          ]),
        ],
      );
      await pumpFlow(tester, flow: flow, onFinished: results.add);
      await tapText(tester, 'Planları gör');
      await tester.pumpAndSettle();
      expect(
        server
            .requestsTo('GET', '/sdk/v1/offerings')
            .last
            .url
            .queryParameters['placement'],
        'onboarding',
      );
      expect(find.byType(MonaryoPaywall), findsOneWidget);
      expect(results, isEmpty);

      await tester.tap(find.byKey(_paywallCloseKey));
      await tester.pumpAndSettle();
      expect(find.byType(MonaryoPaywall), findsNothing);
      expect(results.single.status, FlowResultStatus.completed);
      await finish(tester);
      final List<String> types = sentEvents()
          .map((Map<String, dynamic> e) => e['type'] as String)
          .toList();
      expect(
        types,
        containsAllInOrder(<String>[
          'flow_viewed',
          'paywall_impression',
          'paywall_close',
          'flow_completed',
        ]),
      );
    },
  );

  testWidgets('paywall gösterilemezse akış then ile sürer', (
    WidgetTester tester,
  ) async {
    await setUpSdk(tester);
    final List<FlowResult> results = <FlowResult>[];
    final MonaryoFlow flow = exampleFlow(
      screens: <Map<String, dynamic>>[
        flowScreen('offer', <Map<String, dynamic>>[
          flowButton(<String, dynamic>{
            'type': 'showPaywall',
            'placement': 'onboarding',
          }, textKey: 'offerSee'),
        ]),
        flowScreen('two', <Map<String, dynamic>>[
          <String, dynamic>{'type': 'title', 'textKey': 'offerTitle'},
          flowButton(flowNext),
        ]),
      ],
    );
    await pumpFlow(tester, flow: flow, onFinished: results.add);
    await tapText(tester, 'Planları gör');
    await tester.pumpAndSettle();
    expect(find.byType(MonaryoPaywall), findsNothing);
    expect(find.text('Her şey hazır'), findsOneWidget);
    expect(results, isEmpty);
    await finish(tester);
  });

  group('Monaryo.presentFlow', () {
    Future<BuildContext> pumpHost(WidgetTester tester) async {
      late BuildContext host;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (BuildContext context) {
              host = context;
              return const Scaffold(body: Text('uygulama'));
            },
          ),
        ),
      );
      return host;
    }

    testWidgets('akışı tam ekran açar ve kapanınca sonucu döndürür', (
      WidgetTester tester,
    ) async {
      await setUpSdk(tester);
      final BuildContext host = await pumpHost(tester);
      int permissionRequests = 0;
      FlowResult? result;
      unawaited(
        Monaryo.instance
            .presentFlow(
              host,
              'onboarding',
              onRequestNotifications: () async {
                permissionRequests++;
                return true;
              },
            )
            .then((FlowResult r) => result = r),
      );
      await tester.pumpAndSettle();
      expect(find.text("Acme'ye hoş geldiniz"), findsOneWidget);
      await tapText(tester, 'Başla');
      await tapKey(tester, _optionKey('goal', 'work'));
      await tapKey(tester, _optionKey('topics', 'habits'));
      await tapKey(tester, _optionKey('topics', 'notes'));
      await tapText(tester, 'Devam et');
      await tapText(tester, 'Bildirimlere izin ver');
      expect(permissionRequests, 1);
      await tapText(tester, 'Ücretsiz başla');
      await tester.pumpAndSettle();

      expect(find.text('Her şey hazır'), findsNothing);
      expect(find.text('uygulama'), findsOneWidget);
      expect(result?.status, FlowResultStatus.completed);
      expect(result?.answers, <String, List<String>>{
        'goal': <String>['work'],
        'topics': <String>['notes', 'habits'],
      });
      expect(result?.lastScreenId, 'offer');
      await finish(tester);
      expect(
        flowTypes().where((String t) => t == 'flow_completed'),
        hasLength(1),
      );
      expect(flowTypes(), isNot(contains('flow_dismissed')));
    });

    testWidgets('sayfayı uygulama kaldırırsa dismissed döner', (
      WidgetTester tester,
    ) async {
      await setUpSdk(tester);
      final BuildContext host = await pumpHost(tester);
      FlowResult? result;
      unawaited(
        Monaryo.instance
            .presentFlow(host, 'onboarding')
            .then((FlowResult r) => result = r),
      );
      await tester.pumpAndSettle();
      await tapText(tester, 'Başla');
      Navigator.of(host, rootNavigator: true).pop();
      await tester.pumpAndSettle();
      expect(result?.status, FlowResultStatus.dismissed);
      expect(result?.lastScreenId, 'goal');
      await finish(tester);
      expect(
        flowTypes().where((String t) => t == 'flow_dismissed'),
        hasLength(1),
      );
    });

    testWidgets(
      'indirme hatasında ve Navigator yokken hata verir, sayfa açmaz',
      (WidgetTester tester) async {
        await setUpSdk(tester);
        server.routes['GET /sdk/v1/flows/onboarding'] = (http.Request r) =>
            jsonResponse('{"status":404,"code":"flow_not_found"}', 404);
        final BuildContext host = await pumpHost(tester);
        Object? error;
        unawaited(
          Monaryo.instance
              .presentFlow(host, 'onboarding')
              .then<void>((_) {}, onError: (Object e) => error = e),
        );
        await tester.pumpAndSettle();
        expect(
          error,
          isA<MonaryoException>().having(
            (MonaryoException e) => e.code,
            'code',
            MonaryoErrorCode.flowNotFound,
          ),
        );
        expect(find.byKey(_progressKey), findsNothing);

        late BuildContext bare;
        await tester.pumpWidget(
          Builder(
            builder: (BuildContext context) {
              bare = context;
              return const SizedBox();
            },
          ),
        );
        final int before = server.requests.length;
        await expectLater(
          Monaryo.instance.presentFlow(bare, 'onboarding'),
          throwsA(
            isA<MonaryoException>().having(
              (MonaryoException e) => e.code,
              'code',
              MonaryoErrorCode.presentationUnavailable,
            ),
          ),
        );
        expect(server.requests, hasLength(before));
        await finish(tester);
      },
    );
  });
}
