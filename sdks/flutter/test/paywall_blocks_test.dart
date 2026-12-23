import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:in_app_purchase_storekit/in_app_purchase_storekit.dart';
import 'package:in_app_purchase_storekit/store_kit_2_wrappers.dart';
import 'package:monaryo_flutter/monaryo_flutter.dart';
import 'package:monaryo_flutter/src/models/offerings.dart';
import 'package:monaryo_flutter/src/paywall/paywall_blocks.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_helpers.dart';

const ValueKey<String> _ctaKey = ValueKey<String>('monaryo.paywall.cta');
const ValueKey<String> _closeKey = ValueKey<String>('monaryo.paywall.close');
const ValueKey<String> _restoreKey = ValueKey<String>(
  'monaryo.paywall.restore',
);
const ValueKey<String> _countdownKey = ValueKey<String>(
  'monaryo.paywall.countdown',
);
const ValueKey<String> _videoKey = ValueKey<String>('monaryo.paywall.video');

Finder _package(String id) =>
    find.byKey(ValueKey<String>('monaryo.paywall.package.$id'));
Finder _tab(String id) =>
    find.byKey(ValueKey<String>('monaryo.paywall.tab.$id'));
Finder _dot(int index) =>
    find.byKey(ValueKey<String>('monaryo.paywall.carousel.dot.$index'));

final DateTime _now = DateTime.utc(2026, 6, 1, 12);

const Map<String, dynamic> _exitOffer = <String, dynamic>{
  'offeringId': 'winback',
  'frequency': <String, dynamic>{'type': 'days', 'days': 7},
};

/// Bir haftalık denemesi olan yıllık abonelik.
ProductDetails _annualWithTrial() => AppStoreProduct2Details.fromSK2Product(
  SK2Product(
    id: 'promo.annual',
    displayName: 'Yıllık plan',
    displayPrice: '₺399,99',
    description: 'Premium',
    price: 399.99,
    type: SK2ProductType.autoRenewable,
    priceLocale: SK2PriceLocale(currencyCode: 'TRY', currencySymbol: '₺'),
    subscription: SK2SubscriptionInfo(
      subscriptionGroupID: 'g1',
      subscriptionPeriod: const SK2SubscriptionPeriod(
        value: 1,
        unit: SK2SubscriptionPeriodUnit.year,
      ),
      promotionalOffers: <SK2SubscriptionOffer>[
        SK2SubscriptionOffer(
          price: 0,
          type: SK2SubscriptionOfferType.introductory,
          period: const SK2SubscriptionPeriod(
            value: 1,
            unit: SK2SubscriptionPeriodUnit.week,
          ),
          periodCount: 1,
          paymentMode: SK2SubscriptionOfferPaymentMode.freeTrial,
        ),
      ],
    ),
  ),
);

Map<String, ProductDetails> _products() => <String, ProductDetails>{
  'promo.annual': _annualWithTrial(),
  'promo.monthly': tryProduct('promo.monthly', price: '₺49,99', rawPrice: 50),
  'standard.annual': tryProduct('standard.annual', price: '₺599,99'),
  'standard.monthly': tryProduct('standard.monthly', price: '₺79,99'),
  'winback.monthly': tryProduct('winback.monthly', price: '₺29,99'),
};

Map<String, dynamic> _rawOffering(
  String id,
  List<String> packages, {
  Map<String, dynamic>? paywall,
}) => <String, dynamic>{
  'identifier': id,
  'description': '',
  'packages': <Map<String, dynamic>>[
    for (final String package in packages)
      <String, dynamic>{
        'identifier': package,
        'platformProductIds': <String, String>{
          'apple': '$id.${package.replaceFirst(r'$', '')}',
        },
      },
  ],
  'paywall': ?paywall,
};

String _response(Map<String, dynamic> paywall) => jsonEncode(<String, dynamic>{
  'currentOfferingId': 'promo',
  'offerings': <Map<String, dynamic>>[
    _rawOffering('promo', <String>[r'$annual', r'$monthly'], paywall: paywall),
    _rawOffering('standard', <String>[r'$annual', r'$monthly']),
    _rawOffering('winback', <String>[r'$monthly']),
    _rawOffering('bos', <String>['yok']),
  ],
});

/// `getOfferings` yanıtını mağazaya gitmeden teklife çevirir.
Offering _offering({
  Map<String, dynamic>? document,
  Map<String, dynamic> paywall = const <String, dynamic>{},
}) {
  final RawOfferings raw = RawOfferings.fromJson(
    jsonDecode(
          _response(<String, dynamic>{
            'id': 'p1',
            'version': 4,
            'document': document ?? exampleBlocksDocument(),
            ...paywall,
          }),
        )
        as Map<String, dynamic>,
  );
  final Map<String, ProductDetails> products = _products();
  final Map<String, Offering> all = <String, Offering>{
    for (final RawOffering o in raw.offerings)
      o.identifier: Offering(
        identifier: o.identifier,
        description: '',
        metadata: const <String, dynamic>{},
        availablePackages: <Package>[
          for (final RawPackage p in o.packages)
            if (products[p.platformProductIds['apple']]
                case final ProductDetails product)
              Package(
                identifier: p.identifier,
                offeringIdentifier: o.identifier,
                platformProductId: product.id,
                productDetails: product,
              ),
        ],
        paywall: o.paywall == null ? null : OfferingPaywall.fromRaw(o.paywall!),
      ),
  };
  return linkPaywallOfferings(raw.offerings, all)['promo']!;
}

PaywallRenderModel _model({
  Offering? offering,
  Locale locale = const Locale('tr', 'TR'),
  Offering? shownOffering,
  String? tab,
  String? package,
  String? country,
  Map<String, String> variables = const <String, String>{},
  PaywallCountdownState? countdown,
}) => PaywallRenderModel.build(
  offering: offering ?? _offering(),
  locale: locale,
  brightness: Brightness.light,
  shownOffering: shownOffering,
  selectedTabId: tab,
  selectedPackageId: package,
  country: country,
  variables: variables,
  countdown: countdown,
);

class _Store implements PaywallStateStore {
  final Map<String, String> values = <String, String>{};

  @override
  String? read(String key) => values[key];

  @override
  void write(String key, String value) => values[key] = value;
}

void main() {
  group('Çözümleme', () {
    test('sözleşme örneğini çözer ve teklifleri bağlar', () {
      final OfferingPaywall paywall = _offering(
        paywall: const <String, dynamic>{'exitOffer': _exitOffer},
      ).paywall!;
      final PaywallDocument document = paywall.document!;
      expect(document.components, hasLength(13));
      expect(document.variables, <String, String>{
        'firstName': 'nameDefault',
        'plan': 'nameDefault',
      });
      final PaywallCountdownComponent countdown = document.countdown!;
      expect(countdown.duration, const Duration(hours: 2));
      expect(countdown.id, 'welcome');
      expect(countdown.onEnd, PaywallCountdownEnd.offering);
      final PaywallVideoComponent video = document.components
          .whereType<PaywallVideoComponent>()
          .single;
      expect((video.muted, video.loop), (true, true));
      final PaywallCarouselComponent carousel = document.components
          .whereType<PaywallCarouselComponent>()
          .single;
      expect(carousel.pages, hasLength(3));
      expect(carousel.autoAdvance, const Duration(seconds: 5));
      expect(document.tabs!.defaultTabId, 'yearly');

      expect(paywall.linkedOfferings.keys, <String>['standard']);
      expect(paywall.linkedOfferings['standard']!.paywall, isNull);
      final PaywallExitOffer exit = paywall.exitOffer!;
      expect(exit.offering.identifier, 'winback');
      expect(exit.offering.paywall!.id, 'p1');
      expect(exit.offering.paywall!.exitOffer, isNull);
      expect(exit.offering.paywall!.linkedOfferings.keys, <String>['standard']);
      expect(exit.frequency.days, 7);
    });

    test('kullanılamayan çıkış teklifi yok sayılır', () {
      for (final Map<String, dynamic> exit in <Map<String, dynamic>>[
        <String, dynamic>{..._exitOffer, 'offeringId': 'yok'},
        <String, dynamic>{..._exitOffer, 'offeringId': 'bos'},
        <String, dynamic>{
          ..._exitOffer,
          'frequency': <String, dynamic>{'type': 'always'},
        },
        <String, dynamic>{
          ..._exitOffer,
          'frequency': <String, dynamic>{'type': 'days', 'days': 0},
        },
        <String, dynamic>{
          ..._exitOffer,
          'paywall': <String, dynamic>{
            'id': 'x',
            'version': 1,
            'document': <String, dynamic>{'schemaVersion': 9},
          },
        },
      ]) {
        expect(
          _offering(
            paywall: <String, dynamic>{'exitOffer': exit},
          ).paywall!.exitOffer,
          isNull,
        );
      }
    });

    test('tanınmayan ve geçersiz yeni bileşen atlanır', () {
      final Map<String, dynamic> raw = exampleBlocksDocument();
      final List<dynamic> components = raw['components'] as List<dynamic>;
      (components[0] as Map<String, dynamic>)['url'] = 'http://example.com/a';
      (components[3] as Map<String, dynamic>)['pages'] = <dynamic>[];
      (components[4] as Map<String, dynamic>)['onEnd'] = 'explode';
      (components[5] as Map<String, dynamic>)['defaultTabId'] = 'yok';
      (components[2] as Map<String, dynamic>)['visibleWhen'] = 'bozuk';
      components.add(<String, dynamic>{'type': 'hologram', 'depth': 3});
      final PaywallDocument document = PaywallDocument.fromJson(raw);
      expect(document.components, hasLength(8));
      expect(document.countdown, isNull);
      expect(document.tabs, isNull);
    });

    test('tanınmayan koşul alanı ve işleci sağlanmaz', () {
      const PaywallConditionContext context = PaywallConditionContext(
        trialEligible: true,
        packageId: 'a',
        variable: _noVariable,
      );
      bool visible(String field, String operator) => isComponentVisible(
        PaywallVisibility(
          conditions: <PaywallCondition>[
            PaywallCondition(
              field: field,
              operator: operator,
              values: const <String>['x'],
            ),
          ],
        ),
        context,
      );
      expect(visible('mood', 'not_in'), isFalse);
      expect(visible('package', 'like'), isFalse);
      expect(visible('package', 'not_in'), isTrue);
      expect(visible('country', 'not_in'), isTrue, reason: 'bilinmeyen değer');
      expect(visible('country', 'in'), isFalse);
    });
  });

  group('Özel değişkenler', () {
    String title(Map<String, String> variables, {String language = 'en'}) {
      final PaywallRenderModel model = _model(
        locale: Locale(language),
        variables: variables,
      );
      return model.fill(
        model.blocks
            .whereType<PaywallTextBlock>()
            .firstWhere((PaywallTextBlock b) => b.role == PaywallTextRole.title)
            .template,
      );
    }

    test('uygulamanın değerini yazar, yoksa varsayılanı kullanır', () {
      expect(title(const <String, String>{}), 'Hello, go Premium');
      expect(
        title(const <String, String>{'firstName': 'Ada'}),
        'Ada, go Premium',
      );
      expect(
        title(const <String, String>{'firstName': '  '}),
        'Hello, go Premium',
      );
    });

    test('değerdeki yer tutucu açılmaz, yön karakterleri temizlenir', () {
      final String rtlOverride = String.fromCharCode(0x202E);
      expect(
        title(<String, String>{'firstName': '{{price}}${rtlOverride}x\n'}),
        '{{price}} x, go Premium',
      );
      expect(
        sanitizePaywallVariables(<String, String>{'Ad': 'x', 'ad': '😀' * 300}),
        <String, String>{'ad': '😀' * 200},
      );
    });

    test('tanımlanmamış değişken olduğu gibi kalır', () {
      expect(_model().fill('{{custom.toString}}'), '{{custom.toString}}');
    });
  });

  group('Koşullu görünürlük', () {
    List<String> notes(PaywallRenderModel model) => <String>[
      for (final PaywallTextBlock b
          in model.blocks.whereType<PaywallTextBlock>())
        if (b.role == PaywallTextRole.body) b.template.split(' ').first,
    ];

    test('deneme, sekme, ülke, dil ve değişkene göre bileşen gösterir', () {
      const Locale us = Locale('en', 'US');
      expect(notes(_model(locale: us)), <String>['Cancel', 'The']);
      expect(notes(_model(locale: us, country: 'TR', tab: 'monthly')), <String>[
        'Prepared',
      ]);
      expect(
        notes(
          _model(
            locale: us,
            tab: 'monthly',
            variables: const <String, String>{'plan': 'pro'},
          ),
        ),
        <String>['For'],
      );
      expect(notes(_model(tab: 'monthly')), <String>["Türkiye'deki"]);
      expect(
        notes(
          _model(locale: us, countdown: const PaywallCountdownState.ended()),
        ),
        <String>['Cancel'],
      );
    });
  });

  group('Sekme modeli', () {
    test('paketler seçili sekmeye göre süzülür', () {
      final PaywallRenderModel yearly = _model();
      expect(yearly.selectedTabId, 'yearly');
      expect(yearly.options.single.packageId, r'$annual');
      final PaywallRenderModel monthly = _model(
        tab: 'monthly',
        package: r'$annual',
      );
      expect(monthly.selectedPackageId, r'$monthly');
    });

    test('tek sekme kalırsa anahtar gizlenir', () {
      final Offering offering = _offering();
      final PaywallRenderModel model = _model(
        offering: Offering(
          identifier: 'promo',
          description: '',
          metadata: const <String, dynamic>{},
          availablePackages: <Package>[offering.package(r'$monthly')!],
          paywall: offering.paywall,
        ),
      );
      expect(model.selectedTabId, isNull);
      expect(model.blocks.whereType<PaywallTabsBlock>(), isEmpty);
      expect(model.options.single.packageId, r'$monthly');
    });

    test('geçilen teklifte belgenin paketi yoksa bütün paketleri gösterir', () {
      final PaywallRenderModel model = _model(
        shownOffering: Offering(
          identifier: 'other',
          description: '',
          metadata: const <String, dynamic>{},
          availablePackages: <Package>[
            for (final String id in <String>['full_year', 'full_month'])
              Package(
                identifier: id,
                offeringIdentifier: 'other',
                platformProductId: id,
                productDetails: tryProduct(id),
              ),
          ],
        ),
      );
      expect(
        model.options.map((PaywallPackageOption o) => o.packageId),
        <String>['full_year', 'full_month'],
      );
    });
  });

  group('Sayaç ve sıklık', () {
    const PaywallCountdownComponent timer = PaywallCountdownComponent(
      duration: Duration(hours: 2),
      id: 'welcome',
    );
    const String key = 'monaryo.paywall.countdown.p1.welcome';

    test('başlangıç saklanır, biten sayaç yeniden başlamaz', () {
      final _Store store = _Store();
      PaywallCountdownState read(DateTime now) =>
          readCountdown(timer, 'p1', store, now);
      expect(read(_now).remaining, const Duration(hours: 2));
      expect(store.values[key], '${_now.millisecondsSinceEpoch}');
      expect(
        read(_now.add(const Duration(hours: 1))).remaining,
        const Duration(hours: 1),
      );
      // Saat geri alınırsa geçen süre sıfır sayılır.
      expect(
        read(_now.subtract(const Duration(days: 3))).remaining,
        const Duration(hours: 2),
      );
      expect(read(_now.add(const Duration(hours: 2))).ended, isTrue);
      expect(store.values[key], 'ended');
      expect(read(_now).ended, isTrue);
    });

    test('bozuk kayıt yeni başlangıç sayılır', () {
      final _Store store = _Store()..values[key] = 'x';
      expect(readCountdown(timer, 'p1', store, _now).ended, isFalse);
      expect(store.values[key], '${_now.millisecondsSinceEpoch}');
    });

    test('kalan süre gün adı ve soldan sağa saatle yazılır', () {
      String text(Duration d, String language) =>
          formatCountdown(d, PaywallSdkStrings.forLanguage(language))
              .replaceAll(String.fromCharCode(0x2066), '<')
              .replaceAll(String.fromCharCode(0x2069), '>');
      expect(text(const Duration(minutes: 119), 'tr'), '<01:59:00>');
      expect(text(const Duration(milliseconds: 1), 'tr'), '<00:00:01>');
      expect(text(const Duration(days: 2, hours: 1), 'tr'), '2 gün <01:00:00>');
      expect(text(const Duration(days: 1), 'en'), '1 day <00:00:00>');
    });

    test('SDK metinleri 30 dilde dolu, sayılı dönemler dile uygundur', () {
      final PaywallSdkStrings en = PaywallSdkStrings.forLanguage('en');
      for (final String lang in PaywallSdkStrings.supportedLanguages) {
        final PaywallSdkStrings s = PaywallSdkStrings.forLanguage(lang);
        expect(s.languageCode, lang);
        for (final String text in <String>[
          s.errorGeneric,
          s.paymentPending,
          s.unavailable,
          s.close,
          s.cancelCheckout,
          s.month,
        ]) {
          expect(text.trim(), isNotEmpty, reason: lang);
        }
        if (lang != 'en') expect(s.errorGeneric, isNot(en.errorGeneric));
        for (final PeriodUnit unit in PeriodUnit.values) {
          for (final int count in <int>[1, 2, 3, 5, 12, 21]) {
            final String text = s.countedPeriod(
              SubscriptionPeriod(count, unit),
            );
            expect(text.trim(), isNotEmpty, reason: lang);
            expect(text, isNot(contains('{')), reason: lang);
          }
        }
      }
      String months(String lang, int count) => PaywallSdkStrings.forLanguage(
        lang,
      ).period(SubscriptionPeriod(count, PeriodUnit.month));
      expect(months('ru', 1), 'месяц');
      expect(months('ru', 3), '3 месяца');
      expect(months('ru', 6), '6 месяцев');
      expect(months('ru', 21), '21 месяц');
      expect(months('pl', 12), '12 miesięcy');
      expect(months('cs', 3), '3 měsíce');
      expect(months('ro', 24), '24 de luni');
      expect(months('he', 2), 'חודשיים');
      expect(months('ja', 3), '3か月');
      expect(months('no', 3), '3 måneder');
      expect(months('xx', 3), '3 months');
    });

    test('çıkış teklifi oturumda bir kez ve gün sınırıyla gösterilir', () {
      final _Store store = _Store();
      final Set<String> session = <String>{};
      bool due(PaywallExitOfferFrequency f, DateTime now, [Set<String>? s]) =>
          isExitOfferDue(f, 'p1', s ?? session, store, now);
      const PaywallExitOfferFrequency weekly =
          PaywallExitOfferFrequency.everyDays(7);
      const PaywallExitOfferFrequency once =
          PaywallExitOfferFrequency.session();
      expect(due(weekly, _now), isTrue);
      recordExitOffer('p1', session, store, _now);
      expect(store.values, <String, String>{
        'monaryo.paywall.exit.p1': '${_now.millisecondsSinceEpoch}',
      });
      expect(due(once, _now), isFalse);
      expect(due(once, _now, <String>{}), isTrue);
      expect(
        due(weekly, _now.add(const Duration(days: 6)), <String>{}),
        isFalse,
      );
      expect(
        due(weekly, _now.add(const Duration(days: 7)), <String>{}),
        isTrue,
      );
    });
  });

  group('Çıkış anketi', () {
    Map<String, dynamic> survey() => Map<String, dynamic>.of(
      exampleBlocksDocument()['exitSurvey'] as Map<String, dynamic>,
    );

    test('belgedeki anket çözülür', () {
      final PaywallExitSurvey parsed = PaywallDocument.fromJson(
        exampleBlocksDocument(),
      ).exitSurvey!;
      expect(parsed.questionKey, 'surveyQuestion');
      expect(parsed.options.map((PaywallExitSurveyOption o) => o.id), <String>[
        'too_expensive',
        'just_looking',
        'missing_feature',
      ]);
      expect(parsed.options.first.labelKey, 'surveyTooExpensive');
      expect(parsed.sampleRate, 50);
      expect(parsed.frequency!.days, 7);

      final PaywallExitSurvey defaults = PaywallExitSurvey.tryParse(
        survey()
          ..remove('sampleRate')
          ..remove('frequency'),
      )!;
      expect(defaults.sampleRate, 100);
      expect(defaults.frequency, isNull);
      expect(
        PaywallExitSurvey.tryParse(<String, dynamic>{
          ...survey(),
          'frequency': <String, dynamic>{'type': 'session'},
        })!.frequency!.days,
        isNull,
      );
    });

    test('bozuk anket sorulmaz, belge yine çözülür', () {
      final List<Object?> options = survey()['options'] as List<Object?>;
      for (final Map<String, dynamic> broken in <Map<String, dynamic>>[
        <String, dynamic>{...survey(), 'options': options.take(1).toList()},
        <String, dynamic>{
          ...survey(),
          'options': <Object?>[
            options.first,
            <String, dynamic>{'id': 'Bad-Id', 'labelKey': 'x'},
          ],
        },
        <String, dynamic>{
          ...survey(),
          'options': <Object?>[options.first, options.first],
        },
        <String, dynamic>{...survey(), 'sampleRate': 0},
        <String, dynamic>{...survey(), 'sampleRate': 101},
        <String, dynamic>{...survey(), 'sampleRate': 12.5},
        <String, dynamic>{
          ...survey(),
          'frequency': <String, dynamic>{'type': 'weekly'},
        },
        <String, dynamic>{...survey(), 'questionKey': ''},
      ]) {
        expect(PaywallExitSurvey.tryParse(broken), isNull, reason: '$broken');
      }
      final Map<String, dynamic> document = exampleBlocksDocument()
        ..['exitSurvey'] = <String, dynamic>{'questionKey': 'x'};
      expect(PaywallDocument.fromJson(document).exitSurvey, isNull);
    });

    test('sıklık sınırı oturumda bir kez ve gün sınırıyla uygulanır', () {
      final _Store store = _Store();
      final Set<String> session = <String>{};
      PaywallExitSurvey withFrequency(Object? frequency) =>
          PaywallExitSurvey.tryParse(<String, dynamic>{
            ...survey(),
            'frequency': frequency,
          })!;
      final PaywallExitSurvey weekly = withFrequency(<String, dynamic>{
        'type': 'days',
        'days': 7,
      });
      final PaywallExitSurvey once = withFrequency(<String, dynamic>{
        'type': 'session',
      });
      final PaywallExitSurvey always = withFrequency(null);
      bool due(PaywallExitSurvey s, DateTime now, [Set<String>? set]) =>
          isExitSurveyFrequencyDue(s, 'p1', set ?? session, store, now);

      expect(due(weekly, _now), isTrue);
      recordExitSurvey('p1', session, store, _now);
      expect(store.values, <String, String>{
        'monaryo.paywall.survey.p1': '${_now.millisecondsSinceEpoch}',
      });
      expect(due(once, _now), isFalse);
      expect(due(once, _now, <String>{}), isTrue);
      expect(due(always, _now), isTrue);
      expect(
        due(weekly, _now.add(const Duration(days: 6)), <String>{}),
        isFalse,
      );
      expect(
        due(weekly, _now.add(const Duration(days: 7)), <String>{}),
        isTrue,
      );
    });

    test('örnekleme oranı rastgele sayıyla karşılaştırılır', () {
      final PaywallExitSurvey half = PaywallExitSurvey.tryParse(survey())!;
      expect(isInExitSurveySample(half, 0), isTrue);
      expect(isInExitSurveySample(half, 49), isTrue);
      expect(isInExitSurveySample(half, 50), isFalse);
      final PaywallExitSurvey all = PaywallExitSurvey.tryParse(
        survey()..remove('sampleRate'),
      )!;
      expect(isInExitSurveySample(all, 99), isTrue);
    });

    test('runtime örneklemesi ve gösterim kaydı', () {
      final _Store store = _Store();
      final List<int> rolls = <int>[80, 10];
      final PaywallRuntime runtime = PaywallRuntime(
        store: store,
        clock: () => _now,
        platform: 'ios',
        readVariables: () => const <String, String>{},
        nextInt: (int max) {
          expect(max, 100);
          return rolls.removeAt(0);
        },
      );
      final PaywallExitSurvey weekly = PaywallExitSurvey.tryParse(survey())!;
      const String id = 'runtime-survey';
      expect(runtime.sampleExitSurvey(weekly), isFalse);
      expect(runtime.sampleExitSurvey(weekly), isTrue);
      expect(rolls, isEmpty);
      expect(store.values, isEmpty);
      expect(runtime.isExitSurveyDue(weekly, id), isTrue);
      runtime.markExitSurveyShown(id);
      expect(store.values.keys, <String>['monaryo.paywall.survey.$id']);
      expect(runtime.isExitSurveyDue(weekly, id), isFalse);
    });

    test('anket metinleri paywall diliyle çözülür, RTL korunur', () {
      final PaywallDocument document = PaywallDocument.fromJson(
        exampleBlocksDocument(),
      );
      PaywallExitSurveyModel model(Locale locale) =>
          PaywallExitSurveyModel.build(
            document: document,
            locale: locale,
            brightness: Brightness.light,
          )!;
      final PaywallExitSurveyModel tr = model(const Locale('tr', 'TR'));
      expect(tr.question, 'Neden vazgeçtiniz?');
      expect(tr.options.first, ('too_expensive', 'Fiyat yüksek'));
      expect(tr.skipLabel, 'Geç');
      expect(tr.textDirection, TextDirection.ltr);
      final PaywallExitSurveyModel ar = model(const Locale('ar'));
      expect(ar.question, 'لماذا تغادر؟');
      expect(ar.skipLabel, 'تخطٍّ');
      expect(ar.textDirection, TextDirection.rtl);
      expect(model(const Locale('en', 'GB')).question, 'Why are you leaving?');
      expect(model(const Locale('en', 'GB')).skipLabel, 'Skip');
      // Belgede olmayan dil varsayılan yerel ayara düşer.
      expect(model(const Locale('de')).question, 'Neden vazgeçtiniz?');
      expect(PaywallSdkStrings.forLanguage('ja').surveySkip, 'スキップ');
    });

    test('surveyOption yalnız anket yanıtında yazılır', () {
      PaywallEvent event(PaywallEventType type) => PaywallEvent(
        id: 'e',
        type: type,
        appUserId: 'u',
        occurredAt: _now,
        offeringId: 'o',
        paywallId: 'p',
        surveyOption: 'too_expensive',
      );
      final Map<String, Object> response = event(
        PaywallEventType.paywallSurveyResponse,
      ).toJson();
      expect(response['type'], 'paywall_survey_response');
      expect(response['surveyOption'], 'too_expensive');
      expect(PaywallEvent.tryParse(response)!.surveyOption, 'too_expensive');
      expect(
        event(
          PaywallEventType.paywallClose,
        ).toJson().containsKey('surveyOption'),
        isFalse,
      );
    });
  });

  test('exitOffer olay alanı yalnız doğruyken yazılır', () {
    PaywallEvent event({required bool exitOffer}) => PaywallEvent(
      id: 'e',
      type: PaywallEventType.paywallClose,
      appUserId: 'u',
      occurredAt: _now,
      offeringId: 'o',
      paywallId: 'p',
      exitOffer: exitOffer,
    );
    final Map<String, Object> old = event(exitOffer: false).toJson();
    expect(old.containsKey('exitOffer'), isFalse);
    expect(PaywallEvent.tryParse(old)!.exitOffer, isFalse);
    final Map<String, Object> marked = event(exitOffer: true).toJson();
    expect(marked['exitOffer'], isTrue);
    expect(PaywallEvent.tryParse(marked)!.exitOffer, isTrue);
  });

  group('Widget', () {
    late FakeServer server;
    late FakeStore store;
    late DateTime now;
    int counter = 0;
    late String paywallId;

    Future<void> drain(WidgetTester tester) async {
      for (int i = 0; i < 10; i++) {
        await tester.pump();
      }
    }

    List<Map<String, dynamic>> sent() => <Map<String, dynamic>>[
      for (final http.Request r in server.requestsTo('POST', '/sdk/v1/events'))
        for (final Object? e
            in (jsonDecode(r.body) as Map<String, dynamic>)['events']
                as List<dynamic>)
          e! as Map<String, dynamic>,
    ];

    /// SDK'yı kurar ve teklifi gerçek `getOfferings` yolundan alır.
    Future<Offering> setUpSdk(
      WidgetTester tester, {
      Map<String, dynamic>? document,
      Map<String, dynamic> paywall = const <String, dynamic>{},
      Map<String, Object> stored = const <String, Object>{},
      Locale locale = const Locale('tr', 'TR'),
    }) async {
      // Oturum sınırı paywall kimliğiyle tutulur; testler birbirini etkilemesin.
      paywallId = 'w${++counter}';
      // Örnek belgedeki anket (yüzde 50) yalnız anket testlerinde sorulur.
      PaywallRuntime.debugNextIntOverride = (int max) => max - 1;
      addTearDown(() => PaywallRuntime.debugNextIntOverride = null);
      now = _now;
      SharedPreferences.setMockInitialValues(<String, Object>{
        for (final MapEntry<String, Object> e in stored.entries)
          e.key.replaceFirst('%', paywallId): e.value,
      });
      server = FakeServer(<String>[])
        ..routes['POST /sdk/v1/events'] = ((http.Request r) =>
            jsonResponse('{"accepted":1,"duplicates":0}'))
        ..routes['GET /sdk/v1/offerings'] = (http.Request r) => jsonResponse(
          _response(<String, dynamic>{
            'id': paywallId,
            'version': 4,
            'document': document ?? exampleBlocksDocument(),
            ...paywall,
          }),
        );
      store = FakeStore(<String>[])..products = _products();
      tester.platformDispatcher.localeTestValue = locale;
      tester.view.physicalSize = const Size(1200, 6000);
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await Monaryo.configure(
        apiKey: testApiKey,
        appUserId: 'user_42',
        baseUrl: 'https://api.example.com',
        httpClient: server.client,
        store: store,
        clock: () => now,
        retryBaseDelay: Duration.zero,
      );
      addTearDown(() async {
        if (Monaryo.isConfigured) await Monaryo.instance.dispose();
      });
      return (await Monaryo.instance.getOfferings()).current!;
    }

    Future<void> show(
      WidgetTester tester,
      Offering offering, {
      VoidCallback? onDismiss,
      PaywallVideoBuilder? videoBuilder,
      MediaQueryData? media,
    }) async {
      final Widget paywall = MonaryoPaywall(
        offering: offering,
        onDismiss: onDismiss ?? () {},
        videoBuilder: videoBuilder,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: media == null
              ? paywall
              : MediaQuery(data: media, child: paywall),
        ),
      );
      await drain(tester);
    }

    Future<void> remove(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await drain(tester);
    }

    Future<void> elapse(WidgetTester tester, Duration duration) async {
      now = now.add(duration);
      await tester.pump(const Duration(seconds: 1));
      await drain(tester);
    }

    String clock(WidgetTester tester) => tester
        .widget<Text>(find.byKey(_countdownKey))
        .data!
        .replaceAll(RegExp('[^0-9:a-zü ]'), '');

    testWidgets('sayaç yeniden açılınca sıfırlanmaz, bitince teklif değişir', (
      WidgetTester tester,
    ) async {
      final Offering offering = await setUpSdk(tester);
      await show(tester, offering);
      expect(clock(tester), '02:00:00');
      expect(find.text('Bu teklifin bitmesine kalan süre'), findsOneWidget);
      await elapse(tester, const Duration(minutes: 1));
      expect(clock(tester), '01:59:00');
      await remove(tester);

      now = _now.add(const Duration(hours: 1));
      await show(tester, offering);
      expect(clock(tester), '01:00:00');
      expect(find.text('₺399,99 / yıl'), findsOneWidget);
      expect(find.text('7 gün ücretsiz dene'), findsOneWidget);

      await elapse(tester, const Duration(hours: 1));
      expect(find.byKey(_countdownKey), findsNothing);
      expect(find.textContaining('₺599,99'), findsWidgets);
      store.onBuy = (ProductDetails p) => <StoreTransaction>[
        StoreTransaction(
          productId: p.id,
          status: StoreTransactionStatus.canceled,
        ),
      ];
      await tester.tap(find.byKey(_ctaKey));
      await drain(tester);
      expect(store.events, contains('store.buy:standard.annual'));
      final Map<String, dynamic> started = sent().singleWhere(
        (Map<String, dynamic> e) => e['type'] == 'purchase_started',
      );
      expect(started['offeringId'], 'standard');
      expect(started['paywallId'], paywallId);
      await remove(tester);

      // Cihaz saati geri alınsa da biten sayaç yeniden başlamaz.
      now = _now;
      await show(tester, offering);
      expect(find.byKey(_countdownKey), findsNothing);
      await remove(tester);
    });

    testWidgets('sabit bitişte gün yazılır, bitince metin değişir', (
      WidgetTester tester,
    ) async {
      final Map<String, dynamic> document = exampleBlocksDocument();
      ((document['strings'] as Map<String, dynamic>)['tr']
              as Map<String, dynamic>)['ended'] =
          'Teklif sona erdi';
      (document['components'] as List<dynamic>)[4] = <String, dynamic>{
        'type': 'countdown',
        'mode': 'until',
        'endsAt': '2026-06-03T13:00:00Z',
        'labelKey': 'timerLabel',
        'onEnd': 'text',
        'endedTextKey': 'ended',
      };
      final Offering offering = await setUpSdk(tester, document: document);
      final SemanticsHandle semantics = tester.ensureSemantics();
      await show(tester, offering);
      expect(clock(tester), '2 gün 01:00:00');
      expect(
        tester.getSemantics(find.byKey(_countdownKey)),
        isNot(containsSemantics(isLiveRegion: true)),
      );
      await elapse(tester, const Duration(days: 3));
      expect(find.text('Teklif sona erdi'), findsOneWidget);
      expect(find.text('Bu teklifin bitmesine kalan süre'), findsNothing);
      semantics.dispose();
      await remove(tester);
    });

    testWidgets('sekmeler dokunma ve ok tuşuyla değişir', (
      WidgetTester tester,
    ) async {
      final Offering offering = await setUpSdk(tester);
      final SemanticsHandle semantics = tester.ensureSemantics();
      await show(tester, offering);
      expect(_package(r'$annual'), findsOneWidget);
      expect(_package(r'$monthly'), findsNothing);
      expect(find.textContaining('Deneme bitmeden'), findsOneWidget);
      expect(
        tester.getSemantics(_tab('yearly')),
        containsSemantics(label: 'Yıllık', isSelected: true, isButton: true),
      );

      await tester.tap(_tab('monthly'));
      await drain(tester);
      expect(_package(r'$annual'), findsNothing);
      expect(_package(r'$monthly'), findsOneWidget);
      expect(find.textContaining('Deneme bitmeden'), findsNothing);

      Focus.of(tester.element(find.text('Aylık'))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await drain(tester);
      expect(_package(r'$annual'), findsOneWidget);
      expect(
        tester.getSemantics(_tab('yearly')),
        containsSemantics(isSelected: true, isFocused: true),
      );
      semantics.dispose();
      await remove(tester);
    });

    int activeDot(WidgetTester tester) {
      for (int i = 0; i < 3; i++) {
        if (tester
            .getSemantics(_dot(i))
            .getSemanticsData()
            .flagsCollection
            .isSelected
            .toBoolOrNull()!) {
          return i;
        }
      }
      return -1;
    }

    testWidgets('karusel kendiliğinden ilerler, dokununca durur', (
      WidgetTester tester,
    ) async {
      final Offering offering = await setUpSdk(tester);
      final SemanticsHandle semantics = tester.ensureSemantics();
      await show(tester, offering);
      expect(activeDot(tester), 0);
      expect(find.text('Sınırsız proje').hitTestable(), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 10));
      await tester.pump(const Duration(milliseconds: 400));
      expect(activeDot(tester), 1);
      expect(find.text('Bulut yedekleme').hitTestable(), findsOneWidget);

      await tester.tap(_dot(0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(seconds: 20));
      expect(activeDot(tester), 0);

      await tester.drag(
        find.byKey(const ValueKey<String>('monaryo.paywall.carousel')),
        const Offset(-300, 0),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(activeDot(tester), 1);
      semantics.dispose();
      await remove(tester);
    });

    testWidgets('hareket azaltmada ilerlemez; RTL düzende ters yöne kayar', (
      WidgetTester tester,
    ) async {
      final Offering offering = await setUpSdk(
        tester,
        locale: const Locale('ar'),
      );
      final SemanticsHandle semantics = tester.ensureSemantics();
      await show(
        tester,
        offering,
        media: const MediaQueryData(
          size: Size(400, 2000),
          disableAnimations: true,
        ),
      );
      await tester.pump(const Duration(seconds: 20));
      expect(activeDot(tester), 0);
      final double before = tester.getCenter(find.text('Reklamsız deneyim')).dx;
      expect(before, isNegative, reason: 'sonraki sayfalar soldadır');
      await tester.tap(_dot(2));
      await tester.pump();
      expect(activeDot(tester), 2);
      expect(find.text('Reklamsız deneyim').hitTestable(), findsOneWidget);
      semantics.dispose();
      await remove(tester);
    });

    testWidgets('video uygulamanın oynatıcısıyla çizilir', (
      WidgetTester tester,
    ) async {
      PaywallVideo? video;
      Widget builder(BuildContext context, PaywallVideo v) {
        video = v;
        return const ColoredBox(color: Colors.black);
      }

      final Offering offering = await setUpSdk(tester);
      await show(tester, offering, videoBuilder: builder);
      expect(find.byKey(_videoKey), findsOneWidget);
      expect(video!.url, 'https://cdn.example.com/paywall/intro.mp4');
      expect(video!.posterUrl, 'https://cdn.example.com/paywall/intro.jpg');
      expect((video!.muted, video!.loop, video!.autoplay), (true, true, true));
      expect(video!.semanticLabel, 'Uygulamanın kısa tanıtımı');
      await remove(tester);

      await show(
        tester,
        offering,
        videoBuilder: builder,
        media: const MediaQueryData(
          size: Size(400, 2000),
          disableAnimations: true,
        ),
      );
      expect(video!.autoplay, isFalse);
      await remove(tester);
    });

    testWidgets('sesli video kendiliğinden başlamaz; oynatıcı yoksa kapak', (
      WidgetTester tester,
    ) async {
      final Map<String, dynamic> document = exampleBlocksDocument();
      ((document['components'] as List<dynamic>)[0]
              as Map<String, dynamic>)['muted'] =
          false;
      final Offering offering = await setUpSdk(tester, document: document);
      PaywallVideo? video;
      await show(
        tester,
        offering,
        videoBuilder: (BuildContext context, PaywallVideo v) {
          video = v;
          return const SizedBox();
        },
      );
      expect((video!.muted, video!.autoplay), (false, false));
      await remove(tester);

      await tester.pumpWidget(
        MaterialApp(home: MonaryoPaywall(offering: offering)),
      );
      expect(find.byKey(_videoKey), findsNothing);
      expect(
        find.byWidgetPredicate(
          (Widget w) =>
              w is Image &&
              w.image is NetworkImage &&
              (w.image as NetworkImage).url.endsWith('intro.jpg'),
        ),
        findsOneWidget,
      );
      await remove(tester);
    });

    testWidgets('setPaywallVariables metne yazılır, logOut siler', (
      WidgetTester tester,
    ) async {
      final Offering offering = await setUpSdk(tester);
      server.fallback = (http.Request r) => jsonResponse(subscriberResponse());
      Monaryo.instance.setPaywallVariables(<String, String>{
        'firstName': 'Ada',
      });
      await show(tester, offering);
      expect(find.text("Ada, Premium'a geç"), findsOneWidget);
      await remove(tester);
      await tester.runAsync(Monaryo.instance.logOut);
      await show(tester, offering);
      expect(find.text("Merhaba, Premium'a geç"), findsOneWidget);
      expect(
        server.requests.where((http.Request r) => r.body.contains('Ada')),
        isEmpty,
      );
      await remove(tester);
    });

    testWidgets('çıkış teklifi bir kez gösterilir, olayları işaretlenir', (
      WidgetTester tester,
    ) async {
      final Offering offering = await setUpSdk(
        tester,
        paywall: const <String, dynamic>{
          'exitOffer': _exitOffer,
          'experimentId': 'e1',
          'variant': 'a',
          'placement': 'onboarding',
        },
      );
      int dismissed = 0;
      await show(tester, offering, onDismiss: () => dismissed++);
      await tester.tap(find.byKey(_closeKey));
      await drain(tester);
      expect(dismissed, 0);
      expect(_package(r'$monthly'), findsOneWidget);
      expect(find.text('₺29,99 / ay'), findsOneWidget);
      await tester.tap(find.byKey(_closeKey));
      await drain(tester);
      expect(dismissed, 1);
      await remove(tester);
      await tester.runAsync(Monaryo.instance.flushPaywallEvents);
      expect(
        sent().map(
          (Map<String, dynamic> e) => <Object?>[
            e['type'],
            e['offeringId'],
            e['exitOffer'],
            e['experimentId'],
            e['placement'],
          ],
        ),
        <List<Object?>>[
          <Object?>['paywall_impression', 'promo', null, 'e1', 'onboarding'],
          <Object?>['paywall_close', 'promo', null, 'e1', 'onboarding'],
          <Object?>['paywall_impression', 'winback', true, null, 'onboarding'],
          <Object?>['paywall_close', 'winback', true, null, 'onboarding'],
        ],
      );

      await show(tester, offering, onDismiss: () => dismissed++);
      await tester.tap(find.byKey(_closeKey));
      await drain(tester);
      expect(dismissed, 2, reason: 'aynı oturumda ikinci kez gösterilmez');
      await remove(tester);
    });

    /// Alt sayfanın açılış/kapanış animasyonunu bitirir (sayaç ve karusel
    /// süreğen olduğundan `pumpAndSettle` kullanılamaz).
    Future<void> sheet(WidgetTester tester) async {
      await drain(tester);
      await tester.pump(const Duration(milliseconds: 400));
      await drain(tester);
    }

    Finder surveyOption(String id) =>
        find.byKey(ValueKey<String>('monaryo.paywall.survey.$id'));
    final Finder surveySkip = find.byKey(
      const ValueKey<String>('monaryo.paywall.survey.skip'),
    );

    testWidgets(
      'çıkış anketi seçilen yanıtı olayla gönderir, bir kez kapatır',
      (WidgetTester tester) async {
        final Offering offering = await setUpSdk(
          tester,
          paywall: const <String, dynamic>{'placement': 'onboarding'},
        );
        PaywallRuntime.debugNextIntOverride = (int max) => 0;
        final SemanticsHandle semantics = tester.ensureSemantics();
        int dismissed = 0;
        await show(tester, offering, onDismiss: () => dismissed++);
        await tester.tap(find.byKey(_closeKey));
        await sheet(tester);
        expect(dismissed, 0);
        expect(find.text('Neden vazgeçtiniz?'), findsOneWidget);
        expect(find.text('Geç'), findsOneWidget);
        expect(
          tester.getSemantics(surveyOption('just_looking')),
          matchesSemantics(
            label: 'Sadece bakıyorum',
            isButton: true,
            hasTapAction: true,
            hasFocusAction: true,
            isEnabled: true,
            hasEnabledState: true,
            isFocusable: true,
          ),
        );
        await tester.tap(surveyOption('just_looking'));
        await sheet(tester);
        expect(dismissed, 1);
        expect(find.text('Neden vazgeçtiniz?'), findsNothing);
        await remove(tester);
        await tester.runAsync(Monaryo.instance.flushPaywallEvents);
        final Map<String, dynamic> response = sent().singleWhere(
          (Map<String, dynamic> e) => e['type'] == 'paywall_survey_response',
        );
        expect(response['surveyOption'], 'just_looking');
        expect(response['offeringId'], 'promo');
        expect(response['paywallId'], paywallId);
        expect(response['paywallVersion'], 4);
        expect(response['placement'], 'onboarding');
        expect(response['locale'], 'tr-TR');
        expect(response.containsKey('exitOffer'), isFalse);
        expect(sent().map((Map<String, dynamic> e) => e['type']), <String>[
          'paywall_impression',
          'paywall_close',
          'paywall_survey_response',
        ]);

        // Gün sınırı dolmadan yeniden sorulmaz.
        await show(tester, offering, onDismiss: () => dismissed++);
        await tester.tap(find.byKey(_closeKey));
        await sheet(tester);
        expect(find.text('Neden vazgeçtiniz?'), findsNothing);
        expect(dismissed, 2);
        semantics.dispose();
        await remove(tester);
      },
    );

    testWidgets('örnekleme dışı kapatmada anket sorulmaz, kayıt yazılmaz', (
      WidgetTester tester,
    ) async {
      final Offering offering = await setUpSdk(tester);
      PaywallRuntime.debugNextIntOverride = (int max) => 50;
      int dismissed = 0;
      await show(tester, offering, onDismiss: () => dismissed++);
      await tester.tap(find.byKey(_closeKey));
      await sheet(tester);
      expect(find.text('Neden vazgeçtiniz?'), findsNothing);
      expect(dismissed, 1);
      await remove(tester);

      // Örneklemeye girmeyen kapatma sıklık sınırını tüketmez.
      PaywallRuntime.debugNextIntOverride = (int max) => 49;
      await show(tester, offering, onDismiss: () => dismissed++);
      await tester.tap(find.byKey(_closeKey));
      await sheet(tester);
      expect(find.text('Neden vazgeçtiniz?'), findsOneWidget);
      await tester.tap(surveySkip);
      await sheet(tester);
      expect(dismissed, 2);
      await remove(tester);
    });

    testWidgets('"Geç" olay üretmez', (WidgetTester tester) async {
      final Offering offering = await setUpSdk(tester);
      PaywallRuntime.debugNextIntOverride = (int max) => 0;
      int dismissed = 0;
      await show(tester, offering, onDismiss: () => dismissed++);
      await tester.tap(find.byKey(_closeKey));
      await sheet(tester);
      expect(find.text('Neden vazgeçtiniz?'), findsOneWidget);
      await tester.tap(surveySkip);
      await sheet(tester);
      expect(dismissed, 1);
      await remove(tester);
      await tester.runAsync(Monaryo.instance.flushPaywallEvents);
      expect(
        sent().where(
          (Map<String, dynamic> e) => e['type'] == 'paywall_survey_response',
        ),
        isEmpty,
      );
    });

    testWidgets('çıkış teklifi önce gösterilir, anket ondan sonra sorulur', (
      WidgetTester tester,
    ) async {
      final Offering offering = await setUpSdk(
        tester,
        paywall: const <String, dynamic>{'exitOffer': _exitOffer},
      );
      PaywallRuntime.debugNextIntOverride = (int max) => 0;
      int dismissed = 0;
      await show(tester, offering, onDismiss: () => dismissed++);
      await tester.tap(find.byKey(_closeKey));
      await sheet(tester);
      expect(find.text('Neden vazgeçtiniz?'), findsNothing);
      expect(find.text('₺29,99 / ay'), findsOneWidget);
      await tester.tap(find.byKey(_closeKey));
      await sheet(tester);
      expect(find.text('Neden vazgeçtiniz?'), findsOneWidget);
      expect(dismissed, 0);
      await tester.tap(surveyOption('too_expensive'));
      await sheet(tester);
      expect(dismissed, 1);
      await remove(tester);
      await tester.runAsync(Monaryo.instance.flushPaywallEvents);
      final Map<String, dynamic> response = sent().singleWhere(
        (Map<String, dynamic> e) => e['type'] == 'paywall_survey_response',
      );
      expect(response['offeringId'], 'promo');
      expect(response['paywallId'], paywallId);
      expect(response.containsKey('exitOffer'), isFalse);
    });

    testWidgets('anket RTL dilde sağdan sola çizilir', (
      WidgetTester tester,
    ) async {
      final Offering offering = await setUpSdk(
        tester,
        locale: const Locale('ar'),
      );
      PaywallRuntime.debugNextIntOverride = (int max) => 0;
      await show(tester, offering);
      await tester.tap(find.byKey(_closeKey));
      await sheet(tester);
      expect(find.text('لماذا تغادر؟'), findsOneWidget);
      expect(
        Directionality.of(tester.element(find.text('تخطٍّ'))),
        TextDirection.rtl,
      );
      await tester.tap(surveySkip);
      await sheet(tester);
      await remove(tester);
    });

    testWidgets('gün sınırı dolmadan çıkış teklifi gösterilmez', (
      WidgetTester tester,
    ) async {
      final Offering offering = await setUpSdk(
        tester,
        paywall: const <String, dynamic>{'exitOffer': _exitOffer},
        stored: <String, Object>{
          'monaryo.paywall.exit.%':
              '${_now.subtract(const Duration(days: 6)).millisecondsSinceEpoch}',
        },
      );
      int dismissed = 0;
      await show(tester, offering, onDismiss: () => dismissed++);
      await tester.tap(find.byKey(_closeKey));
      await drain(tester);
      expect(dismissed, 1);
      await remove(tester);
    });

    testWidgets('ayrı çıkış belgesi kapatma düğmesiyle çizilir', (
      WidgetTester tester,
    ) async {
      final Map<String, dynamic> separate = exampleBlocksDocument()
        ..['closeButton'] = false
        ..remove('exitOffer');
      ((separate['strings'] as Map<String, dynamic>)['tr']
              as Map<String, dynamic>)['title'] =
          'Gitmeden önce';
      final Offering offering = await setUpSdk(
        tester,
        paywall: <String, dynamic>{
          'exitOffer': <String, dynamic>{
            ..._exitOffer,
            'paywall': <String, dynamic>{
              'id': 'geri',
              'version': 2,
              'document': separate,
            },
          },
        },
      );
      int dismissed = 0;
      await show(tester, offering, onDismiss: () => dismissed++);
      await tester.tap(find.byKey(_closeKey));
      await drain(tester);
      expect(find.text('Gitmeden önce'), findsOneWidget);
      await tester.tap(find.byKey(_closeKey));
      await drain(tester);
      expect(dismissed, 1);
      await remove(tester);
      await tester.runAsync(Monaryo.instance.flushPaywallEvents);
      expect(sent().last['paywallId'], 'geri');
      expect(sent().last['paywallVersion'], 2);
    });

    testWidgets('hak açan geri yüklemeden sonra çıkış teklifi gösterilmez', (
      WidgetTester tester,
    ) async {
      final Offering offering = await setUpSdk(
        tester,
        paywall: const <String, dynamic>{'exitOffer': _exitOffer},
      );
      server.fallback = (http.Request r) => jsonResponse(subscriberResponse());
      int dismissed = 0;
      await show(tester, offering, onDismiss: () => dismissed++);
      await tester.tap(find.byKey(_restoreKey));
      await drain(tester);
      await tester.tap(find.byKey(_closeKey));
      await drain(tester);
      expect(dismissed, 1);
      await remove(tester);
    });

    testWidgets("Android'de geri tuşu da çıkış teklifini gösterir", (
      WidgetTester tester,
    ) async {
      final Offering offering = await setUpSdk(
        tester,
        paywall: const <String, dynamic>{
          'exitOffer': <String, dynamic>{
            'offeringId': 'winback',
            'frequency': <String, dynamic>{'type': 'session'},
          },
        },
      );
      final GlobalKey<NavigatorState> navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(navigatorKey: navigator, home: const Text('ana ekran')),
      );
      unawaited(
        navigator.currentState!.push(
          MaterialPageRoute<void>(
            builder: (_) => MonaryoPlacementPaywall(
              placement: 'onboarding',
              key: UniqueKey(),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await drain(tester);
      await tester.binding.handlePopRoute();
      await drain(tester);
      expect(find.text('₺29,99 / ay'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await drain(tester);
      expect(find.byType(MonaryoPaywall), findsNothing);
      expect(find.text('ana ekran'), findsOneWidget);
      expect(offering.paywall!.exitOffer!.frequency.days, isNull);
      await remove(tester);
    });

    testWidgets('uygulamanın durdurduğu geri dönme paywall\'u kapatmaz', (
      WidgetTester tester,
    ) async {
      final Offering offering = await setUpSdk(
        tester,
        paywall: const <String, dynamic>{'exitOffer': _exitOffer},
        stored: <String, Object>{
          'monaryo.paywall.exit.%': '${_now.millisecondsSinceEpoch}',
        },
      );
      int dismissed = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: PopScope<Object?>(
            canPop: false,
            child: MonaryoPaywall(
              offering: offering,
              onDismiss: () => dismissed++,
            ),
          ),
        ),
      );
      await drain(tester);
      await tester.binding.handlePopRoute();
      await drain(tester);
      expect(dismissed, 0);
      expect(find.byType(MonaryoPaywall), findsOneWidget);
      await remove(tester);
    });

    testWidgets('çizilemeyen çıkış teklifi kapatmayı engellemez', (
      WidgetTester tester,
    ) async {
      final Map<String, dynamic> separate = exampleBlocksDocument();
      ((separate['components'] as List<dynamic>)[6]
          as Map<String, dynamic>)['packageIds'] = <String>[
        'yok',
      ];
      final Offering offering = await setUpSdk(
        tester,
        paywall: <String, dynamic>{
          'exitOffer': <String, dynamic>{
            ..._exitOffer,
            'paywall': <String, dynamic>{
              'id': 'geri',
              'version': 2,
              'document': separate,
            },
          },
        },
      );
      final GlobalKey<NavigatorState> navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(navigatorKey: navigator, home: const Text('ana ekran')),
      );
      unawaited(
        navigator.currentState!.push(
          MaterialPageRoute<void>(
            builder: (_) => MonaryoPaywall(offering: offering),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await drain(tester);
      await tester.tap(find.byKey(_closeKey));
      await drain(tester);
      await tester.pump(const Duration(seconds: 1));
      await drain(tester);
      expect(find.byType(MonaryoPaywall), findsNothing);
      await remove(tester);
    });

    testWidgets('dar ekranda ve koyu temada taşma olmaz', (
      WidgetTester tester,
    ) async {
      final Offering offering = await setUpSdk(tester);
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      await show(tester, offering);
      expect(tester.takeException(), isNull);
      expect(
        tester
            .widgetList<Material>(find.byType(Material))
            .any((Material m) => m.color == const Color(0xFF0B1220)),
        isTrue,
      );
      await remove(tester);
    });
  });
}

String? _noVariable(String name) => null;
