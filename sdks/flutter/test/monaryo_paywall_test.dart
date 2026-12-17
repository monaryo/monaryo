import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:monaryo_flutter/monaryo_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_helpers.dart';

const ValueKey<String> _ctaKey = ValueKey<String>('monaryo.paywall.cta');
const ValueKey<String> _closeKey = ValueKey<String>('monaryo.paywall.close');
const ValueKey<String> _restoreKey = ValueKey<String>(
  'monaryo.paywall.restore',
);
const ValueKey<String> _messageKey = ValueKey<String>(
  'monaryo.paywall.message',
);

ValueKey<String> _packageKey(String id) =>
    ValueKey<String>('monaryo.paywall.package.$id');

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

  List<String> sentTypes() => sentEvents()
      .map((Map<String, dynamic> e) => e['type'] as String)
      .toList();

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
    store = FakeStore(events);
    tester.platformDispatcher.localeTestValue = const Locale('tr', 'TR');
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await Monaryo.configure(
      apiKey: testApiKey,
      appUserId: 'user_42',
      baseUrl: 'https://api.example.com',
      httpClient: server.client,
      store: store,
      clock: () => DateTime.utc(2026, 12, 12, 9, 30),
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

  Future<void> pumpPaywall(
    WidgetTester tester, {
    Offering? offering,
    ValueChanged<CustomerInfo>? onPurchaseCompleted,
    ValueChanged<CustomerInfo>? onRestoreCompleted,
    VoidCallback? onDismiss,
    ValueChanged<Uri>? onOpenUrl,
    ValueChanged<MonaryoException>? onError,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MonaryoPaywall(
          offering: offering ?? paywallOffering(),
          onPurchaseCompleted: onPurchaseCompleted,
          onRestoreCompleted: onRestoreCompleted,
          onDismiss: onDismiss,
          onOpenUrl: onOpenUrl,
          onError: onError,
        ),
      ),
    );
    await drain(tester);
  }

  testWidgets('başlık, paketler, CTA ve yasal bölüm görünür; impression '
      'gönderilir', (WidgetTester tester) async {
    await setUpSdk(tester);
    await pumpPaywall(tester);

    expect(find.text("Premium'a geç"), findsOneWidget);
    expect(
      find.text('Tüm özelliklerin kilidini aç, istediğin zaman iptal et.'),
      findsOneWidget,
    );
    expect(find.text('Sınırsız proje'), findsOneWidget);
    expect(find.text('Projelerini sınır olmadan oluştur.'), findsOneWidget);
    expect(find.text(r'$59.99 / yıl'), findsOneWidget);
    expect(find.text(r'$5.00 / ay'), findsOneWidget);
    expect(find.text(r'$7.99 / ay'), findsOneWidget);
    expect(find.text('En avantajlı'), findsOneWidget);
    expect(find.text(r'$59.99 / yıl ile devam et'), findsOneWidget);
    expect(find.text('Satın alımları geri yükle'), findsOneWidget);
    expect(find.text('Kullanım Koşulları'), findsOneWidget);
    expect(find.text('Gizlilik Politikası'), findsOneWidget);
    expect(find.textContaining('otomatik yenilenir'), findsOneWidget);
    expect(find.byKey(_closeKey), findsOneWidget);
    // Testte ağ görseli yüklenemez; görsel yer kaplamadan gizlenir.
    expect(
      find.byKey(const ValueKey<String>('monaryo.paywall.image')),
      findsNothing,
    );

    expect(sentTypes(), <String>['paywall_impression']);
    final Map<String, dynamic> impression = sentEvents().single;
    expect(impression['offeringId'], 'default');
    expect(impression['paywallId'], 'default');
    expect(impression['paywallVersion'], 3);
    expect(impression['experimentId'], 'exp_1');
    expect(impression['variant'], 'b');
    expect(impression['locale'], 'tr-TR');
    expect(tester.takeException(), isNull);
    await finish(tester);
  });

  testWidgets('paket seçimi CTA metnini ve seçili durumu günceller', (
    WidgetTester tester,
  ) async {
    await setUpSdk(tester);
    final SemanticsHandle semantics = tester.ensureSemantics();
    await pumpPaywall(tester);

    expect(
      tester.getSemantics(find.byKey(_packageKey(r'$annual'))),
      containsSemantics(
        isSelected: true,
        isInMutuallyExclusiveGroup: true,
        isButton: true,
        hasTapAction: true,
        label:
            r'com.acme.premium.annual, $59.99 / yıl, $5.00 / ay, En avantajlı',
      ),
    );
    expect(
      tester.getSemantics(find.byKey(_packageKey(r'$monthly'))),
      containsSemantics(isSelected: false, isInMutuallyExclusiveGroup: true),
    );

    await tester.tap(find.byKey(_packageKey(r'$monthly')));
    await tester.pump();

    expect(find.text(r'$7.99 / ay ile devam et'), findsOneWidget);
    expect(
      tester.getSemantics(find.byKey(_packageKey(r'$monthly'))),
      containsSemantics(isSelected: true),
    );
    expect(
      tester.getSemantics(find.byKey(_packageKey(r'$annual'))),
      containsSemantics(isSelected: false),
    );
    expect(
      tester.getSemantics(find.byKey(_closeKey)),
      containsSemantics(label: 'Kapat', isButton: true),
    );
    semantics.dispose();
    await finish(tester);
  });

  testWidgets('CTA satın almayı başlatır, sürerken düğmeler kapalıdır ve '
      'purchase_started gönderilir', (WidgetTester tester) async {
    await setUpSdk(tester);
    store.products = <String, ProductDetails>{};
    store.onBuy = (ProductDetails p) => <StoreTransaction>[
      StoreTransaction(
        productId: p.id,
        status: StoreTransactionStatus.purchased,
        transactionId: '2000001',
        signedTransaction: sampleJws,
      ),
    ];
    final Completer<http.Response> verification = Completer<http.Response>();
    server.routes['POST /sdk/v1/purchases'] = (http.Request r) =>
        verification.future;
    final List<CustomerInfo> completed = <CustomerInfo>[];
    await pumpPaywall(tester, onPurchaseCompleted: completed.add);

    await tester.tap(find.byKey(_ctaKey));
    await drain(tester);

    expect(events, contains('store.buy:com.acme.premium.annual'));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(
      tester.widget<ElevatedButton>(find.byKey(_ctaKey)).onPressed,
      isNull,
    );
    expect(
      tester.widget<TextButton>(find.byKey(_restoreKey)).onPressed,
      isNull,
    );
    final List<Map<String, dynamic>> started = sentEvents()
        .where((Map<String, dynamic> e) => e['type'] == 'purchase_started')
        .toList();
    expect(started.single['packageId'], r'$annual');

    verification.complete(jsonResponse(subscriberResponse()));
    await drain(tester);

    expect(completed, hasLength(1));
    expect(completed.single.isEntitled('premium'), isTrue);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(
      tester.widget<ElevatedButton>(find.byKey(_ctaKey)).onPressed,
      isNotNull,
    );

    // Satın alma tamamlandıktan sonra kaldırılma paywall_close üretmez.
    await finish(tester);
    expect(sentTypes(), isNot(contains('paywall_close')));

    // Deneme sonucu, paywall bağlamıyla ve bir kez bildirilir (sözleşme 3.6.1).
    await tester.runAsync(Monaryo.instance.flushPaywallEvents);
    final Map<String, dynamic> result = sentEvents().singleWhere(
      (Map<String, dynamic> e) =>
          (e['type'] as String).startsWith('purchase_c'),
    );
    expect(result['type'], 'purchase_completed');
    expect(result['store'], 'apple');
    expect(result['productId'], 'com.acme.premium.annual');
    expect(result['offeringId'], started.single['offeringId']);
    expect(result['packageId'], r'$annual');
    expect(result['paywallId'], started.single['paywallId']);
    expect(result['paywallVersion'], started.single['paywallVersion']);
    expect(result['experimentId'], started.single['experimentId']);
    expect(result['variant'], started.single['variant']);
    expect(result['locale'], started.single['locale']);
  });

  testWidgets('satın alma hatasında mesaj gösterilir; iptalde gösterilmez', (
    WidgetTester tester,
  ) async {
    await setUpSdk(tester);
    store.onBuy = (ProductDetails p) => <StoreTransaction>[
      StoreTransaction(
        productId: p.id,
        status: StoreTransactionStatus.canceled,
      ),
    ];
    final List<MonaryoException> errors = <MonaryoException>[];
    await pumpPaywall(tester, onError: errors.add);

    await tester.tap(find.byKey(_ctaKey));
    await drain(tester);
    expect(find.byKey(_messageKey), findsNothing);
    expect(errors, isEmpty);

    store.onBuy = (ProductDetails p) => <StoreTransaction>[
      StoreTransaction(
        productId: p.id,
        status: StoreTransactionStatus.error,
        errorMessage: 'billing unavailable',
      ),
    ];
    await tester.tap(find.byKey(_ctaKey));
    await drain(tester);
    expect(
      find.text('İşlem tamamlanamadı. Lütfen tekrar deneyin.'),
      findsOneWidget,
    );
    expect(errors.single.code, MonaryoErrorCode.storeError);
    await finish(tester);
  });

  testWidgets('kapatma onDismiss çağırır ve paywall_close gönderir', (
    WidgetTester tester,
  ) async {
    await setUpSdk(tester);
    int dismissed = 0;
    await pumpPaywall(tester, onDismiss: () => dismissed++);

    await tester.tap(find.byKey(_closeKey));
    await drain(tester);

    expect(dismissed, 1);
    expect(sentTypes(), <String>['paywall_impression', 'paywall_close']);
    // Ağaçtan kaldırılınca ikinci kez gönderilmez.
    await finish(tester);
    expect(sentTypes(), <String>['paywall_impression', 'paywall_close']);
  });

  testWidgets('geri yükleme restorePurchases çağırır', (
    WidgetTester tester,
  ) async {
    await setUpSdk(tester);
    server.routes['GET /sdk/v1/subscribers/user_42'] = (http.Request r) =>
        jsonResponse(subscriberResponse());
    final List<CustomerInfo> restored = <CustomerInfo>[];
    await pumpPaywall(tester, onRestoreCompleted: restored.add);

    await tester.tap(find.byKey(_restoreKey));
    await drain(tester);

    expect(events, contains('store.restore'));
    expect(restored.single.appUserId, 'user_42');
    await finish(tester);
  });

  testWidgets('yasal bağlantılar onOpenUrl ile açılır', (
    WidgetTester tester,
  ) async {
    await setUpSdk(tester);
    final List<Uri> opened = <Uri>[];
    await pumpPaywall(tester, onOpenUrl: opened.add);

    await tester.ensureVisible(find.text('Kullanım Koşulları'));
    await tester.pump();
    await tester.tap(find.text('Kullanım Koşulları'));
    await tester.tap(find.text('Gizlilik Politikası'));
    expect(opened, <Uri>[
      Uri.parse('https://monaryo.com/legal/terms'),
      Uri.parse('https://monaryo.com/legal/privacy'),
    ]);
    await finish(tester);
  });

  testWidgets('Arapça cihazda düzen sağdan sola çizilir', (
    WidgetTester tester,
  ) async {
    await setUpSdk(tester);
    tester.platformDispatcher.localeTestValue = const Locale('ar', 'SA');
    await pumpPaywall(tester);

    final Finder title = find.text('انتقل إلى بريميوم');
    expect(title, findsOneWidget);
    expect(Directionality.of(tester.element(title)), TextDirection.rtl);
    // Kapatma düğmesi RTL'de sol üstte.
    final double width =
        tester.view.physicalSize.width / tester.view.devicePixelRatio;
    expect(tester.getCenter(find.byKey(_closeKey)).dx, lessThan(width / 2));
    expect(sentEvents().single['locale'], 'ar-SA');
    await finish(tester);
  });

  testWidgets('koyu temada dark paleti kullanılır', (
    WidgetTester tester,
  ) async {
    await setUpSdk(tester);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await pumpPaywall(tester);

    final Material background = tester.widget<Material>(
      find
          .descendant(
            of: find.byType(MonaryoPaywall),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(background.color, const Color(0xFF0B1220));
    final Text title = tester.widget<Text>(find.text("Premium'a geç"));
    expect(title.style!.color, const Color(0xFFF5F7FB));
    await finish(tester);
  });

  testWidgets('büyük metin ölçeğinde taşma olmaz', (WidgetTester tester) async {
    await setUpSdk(tester);
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    final Map<String, dynamic> document = examplePaywallDocument();
    // Kart görünümü de denenir.
    for (final dynamic c in document['components'] as List<dynamic>) {
      if ((c as Map<String, dynamic>)['type'] == 'packages') {
        c['style'] = 'cards';
      }
    }
    await pumpPaywall(tester, offering: paywallOffering(document: document));

    expect(tester.takeException(), isNull);
    expect(
      MediaQuery.textScalerOf(
        tester.element(find.text("Premium'a geç")),
      ).scale(10),
      20,
    );
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -2000),
    );
    await tester.pump();
    expect(find.byKey(_restoreKey), findsOneWidget);
    expect(tester.takeException(), isNull);
    await finish(tester);
  });

  testWidgets('paywall çizilemezse mesaj gösterilir ve onError çağrılır', (
    WidgetTester tester,
  ) async {
    await setUpSdk(tester);
    final List<MonaryoException> errors = <MonaryoException>[];
    await pumpPaywall(
      tester,
      offering: paywallOffering(
        document: examplePaywallDocument()..['schemaVersion'] = 2,
      ),
      onError: errors.add,
    );

    expect(find.text('Bu teklif şu anda gösterilemiyor.'), findsOneWidget);
    expect(errors.single.code, MonaryoErrorCode.paywallUnsupportedSchema);
    expect(find.byKey(_ctaKey), findsNothing);
    expect(sentTypes(), isEmpty);
    await finish(tester);
  });
}
