import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:monaryo_flutter/monaryo_flutter.dart';
import 'package:monaryo_flutter/src/customer_center/customer_center_controller.dart';
import 'package:monaryo_flutter/src/customer_center/customer_center_flow.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_helpers.dart';

const String _product = 'com.acme.premium.annual';
const CustomerCenterTarget _apple = CustomerCenterTarget(
  productId: _product,
  store: 'apple',
);
const CustomerCenterTarget _google = CustomerCenterTarget(
  productId: 'premium_annual',
  store: 'google',
);

Map<String, dynamic> _configJson() => <String, dynamic>{
  'version': 3,
  'yeniAlan': true,
  'cancel': <String, dynamic>{
    'survey': true,
    'title': null,
    'reasons': <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 'too_expensive',
        'title': null,
        'freeText': false,
        'offerId': 'indirim',
      },
      <String, dynamic>{
        'id': 'technical_issues',
        'title': 'Uygulama bozuk',
        'freeText': true,
        'offerId': 'destek',
      },
      <String, dynamic>{'id': 'other', 'freeText': false, 'offerId': 'yok'},
    ],
    'defaultOfferId': null,
  },
  'refund': <String, dynamic>{
    'survey': false,
    'reasons': <Object>[],
    'defaultOfferId': 'erisim',
  },
  'offers': <Map<String, dynamic>>[
    <String, dynamic>{
      'id': 'indirim',
      'type': 'promotional',
      'title': null,
      'message': 'Üç ay yarı fiyat',
      'productId': _product,
      'offerIdentifier': 'kal50',
    },
    <String, dynamic>{'id': 'destek', 'type': 'support'},
    <String, dynamic>{'id': 'erisim', 'type': 'promotional_access'},
  ],
  'support': <String, dynamic>{'email': 'destek@ornek.com', 'url': null},
};

CustomerCenterConfig _config() => CustomerCenterConfig.fromJson(_configJson());

CustomerCenterFlowSession? _start(
  List<CustomerCenterEventDraft> events, {
  CustomerCenterFlowKind kind = CustomerCenterFlowKind.cancel,
  bool Function(CustomerCenterOffer)? supports,
  CustomerCenterConfig? config,
}) => CustomerCenterFlowSession.start(
  kind: kind,
  target: _apple,
  sessionId: 's1',
  config: config ?? _config(),
  supports: supports ?? (_) => true,
  onEvent: events.add,
);

class _Actions implements CustomerCenterActions {
  _Actions({this.load, this.purchaseError});

  final Future<CustomerCenterConfig> Function()? load;
  Object? purchaseError;
  final List<String> log = <String>[];

  CustomerInfo get _info => CustomerInfo.fromSubscriberJson(subscriberJson());

  @override
  bool supportsCenterOffer(CustomerCenterOffer offer, CustomerCenterTarget t) =>
      true;

  @override
  Future<CustomerCenterConfig> loadCenterConfig(
    CustomerCenterTarget target, {
    required String sessionId,
    required String locale,
  }) {
    log.add('config');
    return load?.call() ?? Future<CustomerCenterConfig>.value(_config());
  }

  @override
  Future<void> trackCenterEvent(
    CustomerCenterEventDraft event, {
    required String locale,
  }) async => log.add(event.type);

  @override
  Future<CustomerInfo> purchaseCenterOffer(
    CustomerCenterOffer offer,
    CustomerCenterTarget target,
  ) async {
    log.add('purchase ${offer.offerIdentifier}');
    if (purchaseError != null) throw purchaseError!;
    return _info;
  }

  @override
  Future<CustomerInfo> claimCenterAccess(
    CustomerCenterTarget target, {
    required String offerId,
    required String sessionId,
  }) async {
    log.add('claim $offerId');
    return _info;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CustomerCenterFlowSession', () {
    late List<CustomerCenterEventDraft> events;
    List<String> types() =>
        events.map((CustomerCenterEventDraft e) => e.type).toList();

    setUp(() => events = <CustomerCenterEventDraft>[]);

    test('neden → teklif → ret; neden sonraki olaylarda taşınır', () {
      final CustomerCenterFlowSession session = _start(events)!;
      expect(session.step, isA<CustomerCenterSurveyStep>());
      session
        ..answer('bilinmeyen')
        ..answer('too_expensive', comment: 'gönderilmez');
      expect(session.step, isA<CustomerCenterOfferStep>());
      session
        ..skip()
        ..skip();
      expect(session.step, isA<CustomerCenterStoreStep>());
      expect(types(), <String>[
        'cancel_flow_started',
        'cancel_survey_answered',
        'cancel_offer_shown',
        'cancel_offer_declined',
        'cancel_flow_continued',
      ]);
      expect(events[1].comment, isNull);
      expect(events[3].offerId, 'indirim');
      expect(events[4].reasonId, 'too_expensive');
    });

    test('desteklenmeyen ya da bulunmayan teklif gösterilmeden atlanır', () {
      _start(events, supports: (_) => false)!.answer('too_expensive');
      expect(types(), isNot(contains('cancel_offer_shown')));
      events.clear();
      _start(events)!.answer('other');
      expect(types().last, 'cancel_flow_continued');
      expect(
        _start(events, config: const CustomerCenterConfig()),
        isNull,
        reason: 'kapalı akış başlamaz',
      );
    });

    test('kabul bir kez yazılır; açıklama 500 kod noktasıyla sınırlanır', () {
      final CustomerCenterFlowSession session = _start(events)!
        ..answer('technical_issues', comment: ' ${'😀' * 600}')
        ..accept()
        ..accept()
        ..skip();
      expect(session.step, isA<CustomerCenterStoreStep>());
      expect(events[1].comment!.runes.length, 500);
      expect(
        types().where((String t) => t == 'cancel_offer_accepted').length,
        1,
      );
      expect(types(), isNot(contains('cancel_offer_declined')));
    });

    test('olay JSON gidiş dönüşü; bozuk kayıt çözülmez', () {
      _start(events)!.answer('technical_issues', comment: 'Not');
      final CustomerCenterEvent event = CustomerCenterEvent(
        id: 'e1',
        appUserId: 'user_42',
        occurredAt: DateTime.utc(2026, 12, 12, 9, 30),
        draft: events[1],
        locale: 'tr-TR',
      );
      final Map<String, Object> json = event.toJson();
      expect(json, <String, Object>{
        'id': 'e1',
        'type': 'cancel_survey_answered',
        'appUserId': 'user_42',
        'occurredAt': '2026-12-12T09:30:00Z',
        'sessionId': 's1',
        'store': 'apple',
        'productId': _product,
        'reasonId': 'technical_issues',
        'comment': 'Not',
        'locale': 'tr-TR',
      });
      expect(CustomerCenterEvent.tryParse(json)!.toJson(), json);
      expect(
        CustomerCenterEvent.tryParse(<String, Object>{
          ...json,
          'type': 'cancel_baska',
        }),
        isNull,
      );
    });

    test('hazır metinler iki dilde aynı anahtarlara sahiptir', () {
      const CustomerCenterStrings tr = CustomerCenterStrings.turkish;
      const CustomerCenterStrings en = CustomerCenterStrings.english;
      expect(tr.flowReasons.keys, en.flowReasons.keys);
      expect(tr.flowOffers.keys, en.flowOffers.keys);
      final CustomerCenterStrings custom = tr.copyWith(
        flowReasons: <String, String>{'cancel.other': 'Diğer'},
      );
      expect(custom.flowReasons['cancel.other'], 'Diğer');
      expect(custom.flowReasons['cancel.not_using'], isNotEmpty);
    });
  });

  group('CustomerCenterController', () {
    test(
      'vazgeçen kullanıcı adımda kalır, hata sonrası devam edebilir',
      () async {
        final _Actions actions = _Actions(
          purchaseError: const MonaryoPurchaseCancelled(),
        );
        final CustomerCenterController c = CustomerCenterController(actions);
        await c.prepare(_apple, locale: 'tr');
        await c.start(CustomerCenterFlowKind.cancel, _apple, locale: 'tr');
        expect(actions.log, <String>['config', 'cancel_flow_started']);
        c.answer('too_expensive');
        expect(await c.accept(), isA<CenterStay>());
        expect(c.session, isNotNull);
        actions.purchaseError = const MonaryoException(
          code: MonaryoErrorCode.storeError,
          message: 'hata',
        );
        expect(await c.accept(), isA<CenterFailed>());
        expect(c.busy, isFalse);
        expect(c.skip(), isA<CenterOpenStore>());
        expect(c.session, isNull);
        expect(actions.log, isNot(contains('cancel_offer_declined')));
      },
    );

    test('satın alma sonucu: uygulandı ya da onay bekliyor', () async {
      for (final (Object?, CustomerCenterResult) sample
          in <(Object?, CustomerCenterResult)>[
            (null, CustomerCenterResult.applied),
            (
              const MonaryoException(
                code: MonaryoErrorCode.paymentPending,
                message: 'bekliyor',
              ),
              CustomerCenterResult.pending,
            ),
          ]) {
        final CustomerCenterController c = CustomerCenterController(
          _Actions(purchaseError: sample.$1),
        );
        await c.start(CustomerCenterFlowKind.cancel, _apple, locale: 'tr');
        c.answer('too_expensive');
        final CustomerCenterOutcome outcome = await c.accept();
        expect((outcome as CenterFinished).result, sample.$2);
        expect(c.session, isNull);
      }
    });

    test('ayar okunamaz ya da gecikirse mağaza beklemeden açılır', () async {
      for (final Future<CustomerCenterConfig> Function() load
          in <Future<CustomerCenterConfig> Function()>[
            () => Future<CustomerCenterConfig>.error(
              const MonaryoException(
                code: MonaryoErrorCode.networkError,
                message: 'ağ yok',
              ),
            ),
            () => Completer<CustomerCenterConfig>().future,
          ]) {
        final _Actions actions = _Actions(load: load);
        final CustomerCenterController c = CustomerCenterController(
          actions,
          timeout: const Duration(milliseconds: 20),
        );
        expect(
          await c.start(CustomerCenterFlowKind.refund, _apple, locale: 'tr'),
          isA<CenterOpenStore>(),
        );
        expect(actions.log, <String>['config']);
      }
    });
  });

  group('Ekran ve SDK', () {
    late List<String> events;
    late FakeServer server;

    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      events = <String>[];
      server = FakeServer(events);
      server.routes['GET /sdk/v1/subscribers/user_42'] = (_) =>
          jsonResponse(subscriberResponse());
      server.routes['GET /sdk/v1/customer-center'] = (_) =>
          jsonResponse(jsonEncode(_configJson()));
      server.routes['POST /sdk/v1/events'] = (_) =>
          jsonResponse('{"accepted":1,"duplicates":0}');
    });

    tearDown(() async {
      if (Monaryo.isConfigured) await Monaryo.instance.dispose();
    });

    Future<Monaryo> configure(FakeStore store, {bool observer = false}) =>
        Monaryo.configure(
          apiKey: testApiKey,
          appUserId: 'user_42',
          baseUrl: 'https://api.example.com',
          httpClient: server.client,
          store: store,
          observerMode: observer,
          clock: () => DateTime.utc(2026, 12, 12, 9, 30),
          retryBaseDelay: Duration.zero,
        );

    Future<List<Uri>> open(WidgetTester tester, {FakeStore? store}) async {
      await tester.runAsync(() => configure(store ?? FakeOfferStore(events)));
      final List<Uri> opened = <Uri>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MonaryoCustomerCenter(
              options: const CustomerCenterOptions(
                localeOverride: Locale('tr'),
              ),
              onOpenUrl: opened.add,
            ),
          ),
        ),
      );
      await tester.runAsync(settle);
      await tester.pumpAndSettle();
      await tester.runAsync(settle);
      await tester.pumpAndSettle();
      return opened;
    }

    List<String> sentTypes() => <String>[
      for (final http.Request r in server.requestsTo('POST', '/sdk/v1/events'))
        for (final Object? e
            in (jsonDecode(r.body) as Map<String, dynamic>)['events']
                as List<dynamic>)
          (e! as Map<String, dynamic>)['type'] as String,
    ];

    testWidgets('iptal: anket, açıklama ve destek teklifi', (
      WidgetTester tester,
    ) async {
      final List<Uri> opened = await open(tester);
      final Map<String, String> query = server
          .requestsTo('GET', '/sdk/v1/customer-center')
          .single
          .url
          .queryParameters;
      expect(query['productId'], _product);
      expect(query['locale'], 'tr');
      await tester.tap(find.text('Aboneliği iptal et'));
      await tester.pumpAndSettle();
      expect(find.text('Neden iptal etmek istiyorsunuz?'), findsOneWidget);
      expect(find.text('Çok pahalı'), findsOneWidget);
      expect(find.text('İptal etmeye devam et'), findsOneWidget);
      await tester.tap(find.text('Uygulama bozuk'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Açılmıyor');
      await tester.tap(find.text('İleri'));
      await tester.pumpAndSettle();
      expect(find.text('Yardımcı olabiliriz'), findsOneWidget);
      expect(find.text('İptal etmeye devam et'), findsOneWidget);
      await tester.tap(find.text('Desteğe yaz'));
      await tester.runAsync(settle);
      await tester.pumpAndSettle();
      expect(opened.single.toString(), startsWith('mailto:destek@ornek.com'));
      expect(
        sentTypes(),
        containsAllInOrder(<String>[
          'cancel_flow_started',
          'cancel_survey_answered',
          'cancel_offer_shown',
          'cancel_offer_accepted',
        ]),
      );
    });

    testWidgets('anket geçilirse mağaza sayfası açılır', (
      WidgetTester tester,
    ) async {
      final List<Uri> opened = await open(tester);
      await tester.tap(find.text('Aboneliği iptal et'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('İptal etmeye devam et'));
      await tester.runAsync(settle);
      await tester.pumpAndSettle();
      expect(opened.single.host, 'apps.apple.com');
      expect(find.text('Aboneliği yönet'), findsOneWidget);
    });

    testWidgets('iade: süreli erişim verilir; geçilirse Apple sayfası açılır', (
      WidgetTester tester,
    ) async {
      server.routes['POST /sdk/v1/customer-center/promotional-access'] = (_) =>
          jsonResponse('{"grant":{}}');
      final List<Uri> opened = await open(tester);
      await tester.tap(find.text('İade iste'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ek süreyi al'));
      await tester.pump();
      await tester.runAsync(settle);
      await tester.pumpAndSettle();
      await tester.runAsync(settle);
      await tester.pumpAndSettle();
      expect(find.text('Hesabınıza ek süre tanımlandı.'), findsOneWidget);
      final Map<String, dynamic> body =
          jsonDecode(
                server
                    .requestsTo(
                      'POST',
                      '/sdk/v1/customer-center/promotional-access',
                    )
                    .single
                    .body,
              )
              as Map<String, dynamic>;
      expect(body.keys, <String>[
        'appUserId',
        'sessionId',
        'offerId',
        'store',
        'productId',
      ]);
      await tester.tap(find.text('İade iste'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('İade istemeye devam et'));
      await tester.pumpAndSettle();
      expect(opened.single, CustomerCenterRenderModel.appleRefundUrl);
    });

    testWidgets(
      "iOS'ta iade StoreKit ekranıyla açılır; açılamazsa Apple sayfası",
      (WidgetTester tester) async {
        const MethodChannel refund = MethodChannel(
          'com.monaryo.flutter/refund',
        );
        final TestDefaultBinaryMessenger messenger =
            tester.binding.defaultBinaryMessenger;
        final List<Object?> calls = <Object?>[];
        Object? reply = 'success';
        messenger.setMockMethodCallHandler(refund, (MethodCall call) async {
          calls.add(call.arguments);
          final Object? value = reply;
          if (value is PlatformException) throw value;
          return value;
        });
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() => messenger.setMockMethodCallHandler(refund, null));
        final List<Uri> opened = await open(tester);
        Future<void> skipToStore() async {
          await tester.tap(find.text('İade iste'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('İade istemeye devam et'));
          await tester.runAsync(settle);
          await tester.pumpAndSettle();
        }

        await skipToStore();
        expect(calls, <Object?>[
          <Object?, Object?>{'productId': _product},
        ]);
        expect(opened, isEmpty);

        reply = PlatformException(code: 'store_error');
        await skipToStore();
        expect(calls, hasLength(2));
        expect(opened, <Uri>[CustomerCenterRenderModel.appleRefundUrl]);
        debugDefaultTargetPlatformOverride = null;
      },
    );

    testWidgets('ayar yoksa (eski sunucu) ekran değişmez', (
      WidgetTester tester,
    ) async {
      server.routes.remove('GET /sdk/v1/customer-center');
      await open(tester);
      expect(find.text('Aboneliği yönet'), findsOneWidget);
      expect(find.text('Aboneliği iptal et'), findsNothing);
      expect(find.text('İade iste'), findsNothing);
    });

    test(
      'Apple teklifi imzalanır; satın alma teklif kimliği taşımaz',
      () async {
        server.routes['POST /sdk/v1/offers/sign'] = (_) => jsonResponse(
          jsonEncode(<String, Object>{
            'keyIdentifier': 'K',
            'productId': _product,
            'offerIdentifier': 'kal50',
            'nonce': 'n',
            'timestamp': 1,
            'signature': 's',
          }),
        );
        server.routes['POST /sdk/v1/purchases'] = (_) =>
            jsonResponse(subscriberResponse());
        final FakeOfferStore store = FakeOfferStore(events)
          ..products = <String, ProductDetails>{_product: product(_product)};
        store.onBuy = (ProductDetails p) => <StoreTransaction>[
          StoreTransaction(
            productId: p.id,
            status: StoreTransactionStatus.purchased,
            isSubscription: true,
            transactionId: 't1',
            signedTransaction: sampleJws,
          ),
        ];
        final Monaryo sdk = await configure(store);
        final CustomerCenterActions actions = sdk.customerCenterActions;
        final CustomerCenterOffer offer = _config().offers.first;
        expect(actions.supportsCenterOffer(offer, _apple), isTrue);
        expect(actions.supportsCenterOffer(offer, _google), isFalse);
        await actions.purchaseCenterOffer(offer, _apple);
        expect(store.lastOffer!.offerIdentifier, 'kal50');
        final Map<String, dynamic> body =
            jsonDecode(
                  server.requestsTo('POST', '/sdk/v1/purchases').single.body,
                )
                as Map<String, dynamic>;
        expect(body.containsKey('presentedOfferingId'), isFalse);
        await expectLater(
          actions.purchaseCenterOffer(
            const CustomerCenterOffer(
              id: 'p',
              type: 'switch_plan',
              productId: 'yok',
            ),
            _apple,
          ),
          throwsA(isA<MonaryoException>()),
        );
      },
    );

    test(
      'Google teklifi yalnız aynı üründe; gözlemci kipinde satın alma yok',
      () async {
        final Monaryo sdk = await configure(
          FakeOfferStore(events, platform: MonaryoPlatform.android),
        );
        bool supports(String type, [String? productId]) =>
            sdk.customerCenterActions.supportsCenterOffer(
              CustomerCenterOffer(id: 'x', type: type, productId: productId),
              _google,
            );
        expect(supports('google_offer', 'premium_annual:yillik'), isTrue);
        expect(supports('google_offer', 'premium_monthly:aylik'), isFalse);
        expect(
          supports('switch_plan', 'premium_monthly:aylik'),
          isFalse,
          reason: 'mağaza katmanı plan değişimini desteklemiyor',
        );
        expect(supports('promotional', 'premium_annual'), isFalse);
        expect(supports('pause'), isTrue);
        expect(supports('gelecek_tur'), isFalse);
        await sdk.dispose();

        final Monaryo observer = await configure(
          FakeOfferStore(events),
          observer: true,
        );
        expect(
          observer.customerCenterActions.supportsCenterOffer(
            _config().offers.first,
            _apple,
          ),
          isFalse,
        );
      },
    );
  });
}
