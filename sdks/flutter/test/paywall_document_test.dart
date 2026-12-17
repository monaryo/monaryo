import 'dart:convert';
import 'dart:ui' show Color;

import 'package:flutter_test/flutter_test.dart';
import 'package:monaryo_flutter/monaryo_flutter.dart';
import 'package:monaryo_flutter/src/models/offerings.dart';

import 'test_helpers.dart';

Matcher _throwsCode(String code) => throwsA(
  isA<MonaryoException>().having((MonaryoException e) => e.code, 'code', code),
);

void main() {
  group('PaywallDocument', () {
    test('sözleşmedeki örnek belgeyi tip güvenli modele çözer', () {
      final PaywallDocument doc = PaywallDocument.fromJson(
        examplePaywallDocument(),
      );

      expect(doc.schemaVersion, 1);
      expect(doc.defaultLocale, 'tr');
      expect(doc.closeButton, isTrue);
      expect(doc.strings.keys, containsAll(<String>['tr', 'en', 'ar']));
      expect(doc.strings['tr']!['title'], "Premium'a geç");

      expect(doc.theme.cornerRadius, 12);
      expect(doc.theme.light.background, const Color(0xFFFFFFFF));
      expect(doc.theme.light.accent, const Color(0xFF4268EA));
      expect(doc.theme.dark.background, const Color(0xFF0B1220));
      expect(doc.theme.dark.onAccent, const Color(0xFF0B1220));

      expect(doc.components, hasLength(7));
      final PaywallImageComponent image =
          doc.components[0] as PaywallImageComponent;
      expect(image.url, 'https://cdn.monaryo.com/paywall/hero.png');
      expect(image.aspectRatio, 1.78);
      expect(image.fit, PaywallImageFit.cover);
      expect(image.altKey, 'heroAlt');
      expect((doc.components[1] as PaywallTitleComponent).textKey, 'title');
      expect(
        (doc.components[2] as PaywallSubtitleComponent).textKey,
        'subtitle',
      );

      final PaywallFeaturesComponent features =
          doc.components[3] as PaywallFeaturesComponent;
      expect(features.items, hasLength(3));
      expect(features.items[0].icon, PaywallFeatureIcon.check);
      expect(features.items[0].bodyKey, 'f1Body');
      expect(features.items[1].icon, PaywallFeatureIcon.cloud);
      expect(features.items[1].bodyKey, isNull);

      final PaywallPackagesComponent packages = doc.packages;
      expect(packages.packageIds, <String>[r'$annual', r'$monthly']);
      expect(packages.defaultPackageId, r'$annual');
      expect(packages.style, PaywallPackagesStyle.list);
      expect(packages.showPricePerMonth, isTrue);
      expect(packages.badges, <String, String>{r'$annual': 'badgeBestValue'});

      expect(doc.cta.textKey, 'cta');
      expect(doc.cta.trialTextKey, 'ctaTrial');
      expect(doc.legal.termsUrl, 'https://monaryo.com/legal/terms');
      expect(doc.legal.privacyUrl, 'https://monaryo.com/legal/privacy');
      expect(doc.legal.footnoteKey, 'footnote');
    });

    test('8 haneli renk alfa kanalıyla çözülür', () {
      expect(PaywallPalette.parseHex('#11223380'), const Color(0x80112233));
      expect(
        () => PaywallPalette.parseHex('red'),
        _throwsCode(MonaryoErrorCode.paywallInvalidDocument),
      );
    });

    test('schemaVersion > 1 desteklenmeyen şema hatası verir', () {
      final Map<String, dynamic> json = examplePaywallDocument()
        ..['schemaVersion'] = 2;
      expect(
        () => PaywallDocument.fromJson(json),
        _throwsCode(MonaryoErrorCode.paywallUnsupportedSchema),
      );
    });

    test('eksik zorunlu bileşen ya da alan geçersiz belge hatası verir', () {
      final Map<String, dynamic> noCta = examplePaywallDocument();
      (noCta['components'] as List<dynamic>).removeWhere(
        (dynamic c) => (c as Map<String, dynamic>)['type'] == 'cta',
      );
      expect(
        () => PaywallDocument.fromJson(noCta),
        _throwsCode(MonaryoErrorCode.paywallInvalidDocument),
      );

      final Map<String, dynamic> noTheme = examplePaywallDocument()
        ..remove('theme');
      expect(
        () => PaywallDocument.fromJson(noTheme),
        _throwsCode(MonaryoErrorCode.paywallInvalidDocument),
      );

      final Map<String, dynamic> noDefaultStrings = examplePaywallDocument()
        ..['defaultLocale'] = 'de';
      expect(
        () => PaywallDocument.fromJson(noDefaultStrings),
        _throwsCode(MonaryoErrorCode.paywallInvalidDocument),
      );
    });

    test('bilinmeyen bileşen türü atlanır (ileriye uyum)', () {
      final Map<String, dynamic> json = examplePaywallDocument();
      (json['components'] as List<dynamic>).insert(0, <String, dynamic>{
        'type': 'video',
        'url': 'https://cdn.monaryo.com/v.mp4',
      });
      expect(PaywallDocument.fromJson(json).components, hasLength(7));
    });
  });

  group('Offerings paywall alanları', () {
    test('paywall ve deney alanları çözülür', () {
      final RawOfferings raw = RawOfferings.fromJson(
        jsonDecode(offeringsWithPaywallResponse()) as Map<String, dynamic>,
      );
      expect(raw.experiment!.id, 'exp_1');
      expect(raw.experiment!.variant, 'b');
      final RawPaywall paywall = raw.offerings.single.paywall!;
      expect(paywall.id, 'default');
      expect(paywall.version, 3);
      expect(paywall.experimentId, 'exp_1');
      expect(paywall.variant, 'b');

      final OfferingPaywall parsed = OfferingPaywall.fromRaw(paywall);
      expect(parsed.isRenderable, isTrue);
      expect(parsed.document!.defaultLocale, 'tr');
      expect(parsed.documentError, isNull);
    });

    test('paywall alanı yoksa eski davranış aynen sürer', () {
      final RawOfferings raw = RawOfferings.fromJson(
        jsonDecode(offeringsResponse) as Map<String, dynamic>,
      );
      expect(raw.experiment, isNull);
      expect(raw.offerings.single.paywall, isNull);
      expect(raw.offerings.single.packages, hasLength(3));
    });

    test('desteklenmeyen şemada paywall çizilemez ama teklif bozulmaz', () {
      final RawOfferings raw = RawOfferings.fromJson(
        jsonDecode(
              offeringsWithPaywallResponse(
                document: examplePaywallDocument()..['schemaVersion'] = 7,
                withExperiment: false,
              ),
            )
            as Map<String, dynamic>,
      );
      expect(raw.experiment, isNull);
      final OfferingPaywall paywall = OfferingPaywall.fromRaw(
        raw.offerings.single.paywall!,
      );
      expect(paywall.isRenderable, isFalse);
      expect(paywall.experimentId, isNull);
      expect(
        paywall.documentError!.code,
        MonaryoErrorCode.paywallUnsupportedSchema,
      );
      expect(raw.offerings.single.packages, hasLength(2));
    });

    test('bozuk paywall alanı yok sayılır', () {
      final Map<String, dynamic> json =
          jsonDecode(offeringsWithPaywallResponse()) as Map<String, dynamic>;
      ((json['offerings'] as List<dynamic>).single
          as Map<String, dynamic>)['paywall'] = <String, dynamic>{
        'version': 'x',
      };
      final RawOfferings raw = RawOfferings.fromJson(json);
      expect(raw.offerings.single.paywall, isNull);
    });
  });
}
