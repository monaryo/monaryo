import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:monaryo_flutter/monaryo_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_helpers.dart';

CustomerInfo _info({
  List<Map<String, dynamic>>? subscriptions,
  Map<String, dynamic>? entitlements,
  String? managementUrl = 'https://apps.apple.com/account/subscriptions',
}) {
  final Map<String, dynamic> json = subscriberJson();
  if (subscriptions != null) json['subscriptions'] = subscriptions;
  if (entitlements != null) json['entitlements'] = entitlements;
  json['managementUrl'] = managementUrl;
  return CustomerInfo.fromSubscriberJson(json);
}

Map<String, dynamic> _sub(
  String productId, {
  String store = 'apple',
  String status = 'active',
  bool willRenew = true,
  bool isSandbox = false,
  String? expiresAt = '2027-12-01T10:05:00Z',
  String purchasedAt = '2026-12-01T10:05:00Z',
}) => <String, dynamic>{
  'productId': productId,
  'store': store,
  'status': status,
  'periodType': 'normal',
  'purchasedAt': purchasedAt,
  'originalPurchasedAt': purchasedAt,
  'expiresAt': expiresAt,
  'willRenew': willRenew,
  'isSandbox': isSandbox,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CustomerCenterRenderModel', () {
    test('Türkçe: etkin abonelik, yenilenme tarihi ve eylemler', () {
      final CustomerCenterRenderModel model = CustomerCenterRenderModel.build(
        info: _info(),
        platform: MonaryoPlatform.ios,
        locale: const Locale('tr', 'TR'),
        options: const CustomerCenterOptions(supportEmail: 'destek@acme.com'),
      );
      expect(model.strings.languageCode, 'tr');
      expect(model.isEmpty, isFalse);
      final CustomerCenterRow row = model.activeRows.single;
      expect(row.productId, 'com.acme.premium.annual');
      expect(row.statusLabel, 'Etkin');
      expect(row.dateLabel, 'Yenilenme: 1 Aralık 2027');
      expect(row.storeLabel, 'App Store');
      expect(row.badge, isNull);
      expect(
        model.actions.map((CustomerCenterAction a) => a.type),
        <CustomerCenterActionType>[
          CustomerCenterActionType.manageSubscription,
          CustomerCenterActionType.restorePurchases,
          CustomerCenterActionType.contactSupport,
        ],
      );
      expect(
        model.action(CustomerCenterActionType.manageSubscription)!.url,
        Uri.parse('https://apps.apple.com/account/subscriptions'),
      );
      expect(
        model.action(CustomerCenterActionType.contactSupport)!.url.toString(),
        'mailto:destek@acme.com?subject=Abonelik%20deste%C4%9Fi%20(user_42)',
      );
    });

    test('İngilizce ve dil geçersiz kılma; metin geçersiz kılma', () {
      final CustomerCenterRenderModel en = CustomerCenterRenderModel.build(
        info: _info(),
        platform: MonaryoPlatform.ios,
        locale: const Locale('sw'),
      );
      expect(en.strings.languageCode, 'en');
      expect(en.activeRows.single.dateLabel, 'Renews on December 1, 2027');

      final CustomerCenterRenderModel forced = CustomerCenterRenderModel.build(
        info: _info(),
        platform: MonaryoPlatform.ios,
        locale: const Locale('en'),
        options: const CustomerCenterOptions(localeOverride: Locale('tr')),
      );
      expect(forced.strings.languageCode, 'tr');

      final CustomerCenterRenderModel custom = CustomerCenterRenderModel.build(
        info: _info(),
        platform: MonaryoPlatform.ios,
        locale: const Locale('tr'),
        options: CustomerCenterOptions(
          strings: CustomerCenterStrings.turkish.copyWith(
            manageSubscription: 'Planı değiştir',
          ),
        ),
      );
      expect(
        custom.action(CustomerCenterActionType.manageSubscription)!.label,
        'Planı değiştir',
      );
    });

    test('dil eşlemesi: bölge eki, eski kodlar ve bilinmeyen dil', () {
      const Map<String, String> expected = <String, String>{
        'tr': 'tr',
        'de-DE': 'de',
        'pt-BR': 'pt',
        'zh_Hans_CN': 'zh',
        'nb-NO': 'nb',
        'no': 'nb',
        'nn': 'nb',
        'iw': 'he',
        'in': 'id',
        'sw': 'en',
        '': 'en',
      };
      expected.forEach((String tag, String language) {
        expect(
          CustomerCenterStrings.forLanguage(tag).languageCode,
          language,
          reason: tag,
        );
      });
    });

    test('30 dilin metinleri dolu, yer tutucuları ve tarihi doğrudur', () {
      final CustomerCenterStrings en = CustomerCenterStrings.english;
      expect(PaywallSdkStrings.supportedLanguages, hasLength(30));
      for (final String lang in PaywallSdkStrings.supportedLanguages) {
        final CustomerCenterStrings s = CustomerCenterStrings.forLanguage(lang);
        expect(s.languageCode, lang);
        for (final String text in <String>[
          s.renewsOn,
          s.expiresOn,
          s.expiredOn,
        ]) {
          expect('{date}'.allMatches(text), hasLength(1), reason: lang);
        }
        expect(s.supportEmailSubject, contains('{appUserId}'), reason: lang);
        expect(s.months, hasLength(12), reason: lang);
        for (final String part in <String>['{day}', '{month}', '{year}']) {
          expect(s.dateTemplate, contains(part), reason: lang);
        }
        for (final String text in <String>[
          s.title,
          s.activeHeader,
          s.pastHeader,
          s.emptyTitle,
          s.emptyMessage,
          s.loading,
          s.loadFailed,
          s.retry,
          s.close,
          s.restoreSucceeded,
          s.restoreNothingFound,
          s.restoreFailed,
          s.manageFailed,
          s.webManagementNotice,
          s.amazonManagementNotice,
          ...s.months,
          ...s.flowReasons.values,
        ]) {
          expect(text.trim(), isNotEmpty, reason: lang);
          expect(text, isNot(contains('{')), reason: lang);
        }
        expect(s.flowReasons.keys.toSet(), en.flowReasons.keys.toSet());
        expect(s.flowOffers.keys.toSet(), en.flowOffers.keys.toSet());
        // İsteğe bağlı alanların varsayılanı İngilizcedir; çevrilmiş olmalı.
        if (lang != 'en') {
          expect(s.cancelSubscription, isNot(en.cancelSubscription));
          expect(s.flowOfferFailed, isNot(en.flowOfferFailed));
          expect(s.flowAccessGranted, isNot(en.flowAccessGranted));
        }
      }
      String date(String lang) => CustomerCenterRenderModel.build(
        info: _info(),
        platform: MonaryoPlatform.ios,
        locale: Locale(lang),
      ).activeRows.single.dateLabel!;
      expect(date('de'), 'Verlängert sich am 1. Dezember 2027');
      expect(date('ja'), '更新日：2027年12月1日');
    });

    test('durum etiketleri, geçmiş abonelikler ve rozetler', () {
      final CustomerCenterRenderModel model = CustomerCenterRenderModel.build(
        info: _info(
          subscriptions: <Map<String, dynamic>>[
            _sub('a.grace', status: 'in_grace_period'),
            _sub('b.retry', status: 'in_billing_retry', isSandbox: true),
            _sub('c.paused', store: 'google', status: 'paused'),
            _sub('d.cancelled', willRenew: false),
            _sub('e.expired', status: 'expired'),
            _sub('f.revoked', status: 'revoked'),
            _sub('g.test', store: 'test', isSandbox: true),
          ],
          entitlements: <String, dynamic>{},
        ),
        platform: MonaryoPlatform.ios,
        locale: const Locale('tr'),
      );
      final Map<String, CustomerCenterRow> active = <String, CustomerCenterRow>{
        for (final CustomerCenterRow r in model.activeRows) r.productId: r,
      };
      expect(
        active.keys,
        containsAll(<String>[
          'a.grace',
          'b.retry',
          'c.paused',
          'd.cancelled',
          'g.test',
        ]),
      );
      expect(active['a.grace']!.statusLabel, 'Ödeme sorunu (ek süre)');
      expect(active['a.grace']!.dateLabel, 'Bitiş: 1 Aralık 2027');
      expect(active['b.retry']!.statusLabel, 'Ödeme yeniden deneniyor');
      expect(active['b.retry']!.badge, 'Sandbox');
      expect(active['c.paused']!.statusLabel, 'Duraklatıldı');
      expect(active['c.paused']!.storeLabel, 'Google Play');
      expect(active['d.cancelled']!.dateLabel, 'Bitiş: 1 Aralık 2027');
      expect(active['g.test']!.badge, 'Test');
      expect(active['g.test']!.storeLabel, 'Test Store');
      expect(
        model.pastRows.map((CustomerCenterRow r) => r.statusLabel),
        <String>['Süresi doldu', 'İptal edildi'],
      );
      expect(model.pastRows.first.dateLabel, 'Sona erdi: 1 Aralık 2027');
      expect(
        model.activeRows.first.semanticLabel,
        contains('Ödeme sorunu (ek süre)'),
      );
    });

    test('etkin abonelik yoksa boş durum; ömür boyu hak satır olur', () {
      final CustomerCenterRenderModel empty = CustomerCenterRenderModel.build(
        info: _info(
          subscriptions: <Map<String, dynamic>>[
            _sub('e.expired', status: 'expired'),
          ],
          entitlements: <String, dynamic>{},
        ),
        platform: MonaryoPlatform.ios,
        locale: const Locale('tr'),
      );
      expect(empty.isEmpty, isTrue);
      expect(empty.pastRows, hasLength(1));
      expect(
        empty.action(CustomerCenterActionType.restorePurchases),
        isNotNull,
      );

      final CustomerCenterRenderModel lifetime =
          CustomerCenterRenderModel.build(
            info: _info(
              subscriptions: <Map<String, dynamic>>[],
              entitlements: <String, dynamic>{
                'pro': <String, dynamic>{
                  'identifier': 'pro',
                  'isActive': true,
                  'productId': 'com.acme.lifetime',
                  'store': 'apple',
                  'periodType': 'normal',
                  'purchasedAt': '2026-12-01T10:05:00Z',
                  'expiresAt': null,
                  'willRenew': false,
                  'isSandbox': false,
                },
              },
            ),
            platform: MonaryoPlatform.ios,
            locale: const Locale('tr'),
          );
      expect(lifetime.activeRows.single.dateLabel, 'Süresiz');
    });

    test(
      'Google yönetim adresi: paket adıyla sku+package, yoksa managementUrl',
      () {
        final CustomerInfo info = _info(
          subscriptions: <Map<String, dynamic>>[
            _sub('premium_annual', store: 'google'),
          ],
          managementUrl: 'https://play.google.com/store/account/subscriptions',
        );
        final CustomerCenterRenderModel withPackage =
            CustomerCenterRenderModel.build(
              info: info,
              platform: MonaryoPlatform.android,
              locale: const Locale('en'),
              options: const CustomerCenterOptions(
                androidPackageName: 'com.acme.app',
              ),
            );
        expect(
          withPackage
              .action(CustomerCenterActionType.manageSubscription)!
              .url
              .toString(),
          'https://play.google.com/store/account/subscriptions'
          '?sku=premium_annual&package=com.acme.app',
        );
        final CustomerCenterRenderModel withoutPackage =
            CustomerCenterRenderModel.build(
              info: info,
              platform: MonaryoPlatform.android,
              locale: const Locale('en'),
            );
        expect(
          withoutPackage
              .action(CustomerCenterActionType.manageSubscription)!
              .url,
          CustomerCenterRenderModel.googleSubscriptionsUrl,
        );
      },
    );

    test(
      'Apple managementUrl yoksa App Store abonelik sayfası; Test Store\'da yönetim yok',
      () {
        final CustomerCenterRenderModel apple = CustomerCenterRenderModel.build(
          info: _info(managementUrl: null),
          platform: MonaryoPlatform.ios,
          locale: const Locale('en'),
        );
        expect(
          apple.action(CustomerCenterActionType.manageSubscription)!.url,
          CustomerCenterRenderModel.appleSubscriptionsUrl,
        );
        final CustomerCenterRenderModel test = CustomerCenterRenderModel.build(
          info: _info(
            subscriptions: <Map<String, dynamic>>[_sub('x', store: 'test')],
            managementUrl: null,
          ),
          platform: MonaryoPlatform.ios,
          locale: const Locale('en'),
        );
        expect(
          test.action(CustomerCenterActionType.manageSubscription),
          isNull,
        );
      },
    );

    test('bağlantı açıcı yoksa yönetim ve destek gizlenir; destek URL\'si', () {
      final CustomerCenterRenderModel noLinks = CustomerCenterRenderModel.build(
        info: _info(),
        platform: MonaryoPlatform.ios,
        locale: const Locale('en'),
        options: const CustomerCenterOptions(supportEmail: 'a@b.c'),
        canOpenUrls: false,
      );
      expect(
        noLinks.actions.map((CustomerCenterAction a) => a.type),
        <CustomerCenterActionType>[CustomerCenterActionType.restorePurchases],
      );
      final CustomerCenterRenderModel url = CustomerCenterRenderModel.build(
        info: _info(),
        platform: MonaryoPlatform.ios,
        locale: const Locale('en'),
        options: CustomerCenterOptions(
          supportUrl: Uri.parse('https://acme.com/help'),
        ),
      );
      expect(
        url.action(CustomerCenterActionType.contactSupport)!.url.toString(),
        'https://acme.com/help',
      );
    });
  });

  group('MonaryoCustomerCenter', () {
    late List<String> events;
    late FakeServer server;

    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      events = <String>[];
      server = FakeServer(events);
    });

    tearDown(() async {
      if (Monaryo.isConfigured) await Monaryo.instance.dispose();
    });

    Future<Monaryo> configure(FakeStore store) => Monaryo.configure(
      apiKey: testApiKey,
      appUserId: 'user_42',
      baseUrl: 'https://api.example.com',
      httpClient: server.client,
      store: store,
      clock: () => DateTime.utc(2026, 12, 12, 9, 30),
      retryBaseDelay: Duration.zero,
    );

    Widget host(Widget child, {Brightness brightness = Brightness.light}) =>
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(platformBrightness: brightness),
            child: Scaffold(body: child),
          ),
        );

    testWidgets('yükleniyor → abonelik listesi; bağlantılar açılır', (
      WidgetTester tester,
    ) async {
      final Completer<http.Response> response = Completer<http.Response>();
      server.routes['GET /sdk/v1/subscribers/user_42'] = (_) => response.future;
      await tester.runAsync(() => configure(FakeStore(events)));
      final List<Uri> opened = <Uri>[];
      await tester.pumpWidget(
        host(
          MonaryoCustomerCenter(
            options: const CustomerCenterOptions(
              localeOverride: Locale('tr'),
              supportEmail: 'destek@acme.com',
            ),
            onOpenUrl: opened.add,
          ),
        ),
      );
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(
        find.bySemanticsLabel('Abonelik bilgileri yükleniyor'),
        findsOneWidget,
      );

      response.complete(jsonResponse(subscriberResponse()));
      await tester.runAsync(settle);
      await tester.pumpAndSettle();

      expect(find.text('Aboneliğim'), findsOneWidget);
      expect(find.text('com.acme.premium.annual'), findsOneWidget);
      expect(find.text('Yenilenme: 1 Aralık 2027'), findsOneWidget);
      await tester.tap(find.text('Aboneliği yönet'));
      await tester.tap(find.text('Destekle iletişime geç'));
      expect(opened.first.host, 'apps.apple.com');
      expect(opened.last.scheme, 'mailto');
    });

    testWidgets('yazı yönü metnin dilini izler', (WidgetTester tester) async {
      server.routes['GET /sdk/v1/subscribers/user_42'] = (_) =>
          jsonResponse(subscriberResponse());
      await tester.runAsync(() => configure(FakeStore(events)));
      Future<TextDirection> direction(CustomerCenterOptions options) async {
        await tester.pumpWidget(
          host(MonaryoCustomerCenter(key: UniqueKey(), options: options)),
        );
        await tester.runAsync(settle);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        return Directionality.of(tester.element(find.byIcon(Icons.close)));
      }

      for (final String lang in <String>['ar', 'he']) {
        expect(
          await direction(CustomerCenterOptions(localeOverride: Locale(lang))),
          TextDirection.rtl,
          reason: lang,
        );
      }
      expect(
        await direction(
          const CustomerCenterOptions(localeOverride: Locale('de')),
        ),
        TextDirection.ltr,
      );
      // Metinleri uygulama verdiyse uygulamanın yönü korunur.
      expect(
        await direction(
          const CustomerCenterOptions(
            localeOverride: Locale('ar'),
            strings: CustomerCenterStrings.english,
          ),
        ),
        TextDirection.ltr,
      );
    });

    testWidgets('hata durumu ve yeniden dene', (WidgetTester tester) async {
      int calls = 0;
      server.routes['GET /sdk/v1/subscribers/user_42'] = (_) {
        calls++;
        if (calls == 1) {
          return jsonResponse('{"status":401,"code":"invalid_api_key"}', 401);
        }
        return jsonResponse(subscriberResponse());
      };
      await tester.runAsync(() => configure(FakeStore(events)));
      final List<MonaryoException> errors = <MonaryoException>[];
      await tester.pumpWidget(
        host(
          MonaryoCustomerCenter(
            options: const CustomerCenterOptions(localeOverride: Locale('en')),
            onError: errors.add,
          ),
        ),
      );
      await tester.runAsync(settle);
      await tester.pumpAndSettle();
      expect(find.text('Try again'), findsOneWidget);
      expect(errors.single.code, MonaryoErrorCode.invalidApiKey);

      await tester.tap(find.text('Try again'));
      await tester.runAsync(settle);
      await tester.pumpAndSettle();
      expect(find.text('com.acme.premium.annual'), findsOneWidget);
      // Bağlantı açıcı yok: yönetim eylemi gösterilmez.
      expect(find.text('Manage subscription'), findsNothing);
    });

    testWidgets('geri yükleme sonuç mesajı gösterir (koyu tema)', (
      WidgetTester tester,
    ) async {
      server.routes['GET /sdk/v1/subscribers/user_42'] = (_) =>
          jsonResponse(subscriberResponse(premiumActive: false));
      await tester.runAsync(() => configure(FakeStore(events)));
      CustomerInfo? restored;
      await tester.pumpWidget(
        host(
          MonaryoCustomerCenter(
            options: const CustomerCenterOptions(localeOverride: Locale('tr')),
            onRestoreCompleted: (CustomerInfo info) => restored = info,
          ),
          brightness: Brightness.dark,
        ),
      );
      await tester.runAsync(settle);
      await tester.pumpAndSettle();
      final ThemeData theme = Theme.of(tester.element(find.text('Aboneliğim')));
      expect(theme.brightness, Brightness.dark);

      await tester.tap(find.text('Satın alımları geri yükle'));
      await tester.runAsync(settle);
      await tester.pumpAndSettle();
      expect(restored, isNotNull);
      expect(
        find.text('Geri yüklenecek etkin bir satın alım bulunamadı.'),
        findsOneWidget,
      );
      expect(events, contains('store.restore'));
    });

    testWidgets('showMonaryoCustomerCenter alt sayfa açar ve kapatır', (
      WidgetTester tester,
    ) async {
      server.routes['GET /sdk/v1/subscribers/user_42'] = (_) =>
          jsonResponse(subscriberResponse());
      await tester.runAsync(() => configure(FakeStore(events)));
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (BuildContext context) => TextButton(
              onPressed: () => showMonaryoCustomerCenter(
                context,
                options: const CustomerCenterOptions(
                  localeOverride: Locale('en'),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.runAsync(settle);
      await tester.pumpAndSettle();
      expect(find.text('My subscription'), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.text('My subscription'), findsNothing);
    });
  });
}
