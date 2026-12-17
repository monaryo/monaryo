import 'dart:ui' show Brightness, Color, Locale, TextDirection;

import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:in_app_purchase_storekit/in_app_purchase_storekit.dart';
import 'package:in_app_purchase_storekit/store_kit_2_wrappers.dart';
import 'package:monaryo_flutter/monaryo_flutter.dart';

import 'test_helpers.dart';

PaywallRenderModel _build(
  Offering offering, {
  Locale locale = const Locale('tr', 'TR'),
  Brightness brightness = Brightness.light,
}) => PaywallRenderModel.build(
  offering: offering,
  locale: locale,
  brightness: brightness,
);

String _titleOf(PaywallRenderModel model) => model.blocks
    .whereType<PaywallTextBlock>()
    .firstWhere((PaywallTextBlock b) => b.role == PaywallTextRole.title)
    .template;

/// Bir haftalık ücretsiz tanıtım teklifi olan StoreKit 2 ürünü.
ProductDetails _sk2TrialProduct() => AppStoreProduct2Details.fromSK2Product(
  SK2Product(
    id: 'com.acme.premium.annual',
    displayName: 'Premium Yıllık',
    displayPrice: r'$59.99',
    description: 'Premium',
    price: 59.99,
    type: SK2ProductType.autoRenewable,
    priceLocale: SK2PriceLocale(currencyCode: 'USD', currencySymbol: r'$'),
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

void main() {
  group('Yerel ayar seçimi', () {
    test('tam etiket, dil alt etiketi ve defaultLocale sırasıyla seçilir', () {
      final PaywallDocument doc = PaywallDocument.fromJson(
        examplePaywallDocument()
          ..['strings'] = <String, dynamic>{
            ...(examplePaywallDocument()['strings'] as Map<String, dynamic>),
            'pt-BR': <String, String>{'title': 'Seja Premium'},
          },
      );
      expect(
        PaywallRenderModel.selectLocale(doc, const Locale('pt', 'BR')),
        'pt-BR',
      );
      expect(
        PaywallRenderModel.selectLocale(doc, const Locale('en', 'GB')),
        'en',
      );
      expect(
        PaywallRenderModel.selectLocale(doc, const Locale('pt', 'PT')),
        'tr',
      );
      expect(PaywallRenderModel.selectLocale(doc, const Locale('de')), 'tr');
    });

    test('İngilizce cihazda en metinleri kullanılır', () {
      final PaywallRenderModel model = _build(
        paywallOffering(),
        locale: const Locale('en', 'US'),
      );
      expect(model.localeTag, 'en');
      expect(model.deviceLocaleTag, 'en-US');
      expect(_titleOf(model), 'Go Premium');
      expect(model.textDirection, TextDirection.ltr);
    });

    test('eksik anahtar defaultLocale metninden tamamlanır', () {
      final PaywallRenderModel model = _build(
        paywallOffering(),
        locale: const Locale('ar'),
      );
      expect(model.localeTag, 'ar');
      final PaywallImageBlock image = model.blocks
          .whereType<PaywallImageBlock>()
          .single;
      // ar içinde heroAlt yok → tr metni.
      expect(image.semanticLabel, 'Premium özelliklerini gösteren görsel');
      final PaywallLegalBlock legal = model.blocks
          .whereType<PaywallLegalBlock>()
          .single;
      expect(legal.restoreLabel, 'استعادة المشتريات');
      expect(legal.footnote, startsWith('Abonelik'));
    });
  });

  group('Yazı yönü', () {
    test('Arapça seçilince RTL olur', () {
      final PaywallRenderModel model = _build(
        paywallOffering(),
        locale: const Locale('ar', 'SA'),
      );
      expect(model.isRtl, isTrue);
      expect(model.textDirection, TextDirection.rtl);
      expect(model.closeLabel, 'إغلاق');
    });

    test('belgede olmayan RTL dilinde defaultLocale (tr) ile LTR çizilir', () {
      final PaywallRenderModel model = _build(
        paywallOffering(),
        locale: const Locale('fa', 'IR'),
      );
      expect(model.localeTag, 'tr');
      expect(model.isRtl, isFalse);
    });

    test('RTL dil listesi şemadaki listeyle aynıdır', () {
      for (final String lang in <String>[
        'ar',
        'fa',
        'he',
        'ur',
        'ps',
        'sd',
        'yi',
        'dv',
        'ug',
      ]) {
        expect(PaywallRenderModel.isRtlLanguage(lang), isTrue, reason: lang);
      }
      expect(PaywallRenderModel.isRtlLanguage('tr'), isFalse);
      expect(PaywallRenderModel.isRtlLanguage('en'), isFalse);
    });
  });

  group('Palet', () {
    test('açık temada light, koyu temada dark paleti kullanılır', () {
      final PaywallRenderModel light = _build(paywallOffering());
      expect(light.palette.background, const Color(0xFFFFFFFF));
      final PaywallRenderModel dark = _build(
        paywallOffering(),
        brightness: Brightness.dark,
      );
      expect(dark.palette.background, const Color(0xFF0B1220));
      expect(dark.palette.accent, const Color(0xFF6B8BFF));
      expect(dark.cornerRadius, 12);
      expect(dark.showCloseButton, isTrue);
    });
  });

  group('Paketler ve yer tutucular', () {
    test('fiyat, dönem ve aylık karşılık mağaza ürününden gelir', () {
      final PaywallRenderModel model = _build(paywallOffering());
      expect(
        model.options.map((PaywallPackageOption o) => o.packageId),
        <String>[r'$annual', r'$monthly'],
      );
      expect(model.defaultPackageId, r'$annual');

      final PaywallPackageOption annual = model.option(r'$annual');
      expect(annual.priceText, r'$59.99 / yıl');
      expect(annual.pricePerMonthText, r'$5.00 / ay');
      expect(annual.badge, 'En avantajlı');
      expect(annual.hasTrial, isFalse);
      expect(annual.placeholders['productName'], 'com.acme.premium.annual');

      final PaywallPackageOption monthly = model.option(r'$monthly');
      expect(monthly.priceText, r'$7.99 / ay');
      // Aylık pakette aylık karşılık satırı gösterilmez.
      expect(monthly.pricePerMonthText, isNull);
      expect(monthly.badge, isNull);

      expect(model.ctaText(r'$annual'), r'$59.99 / yıl ile devam et');
      expect(model.ctaText(r'$monthly'), r'$7.99 / ay ile devam et');
      expect(
        model.fill(
          '{{productName}}: {{pricePerMonth}} ({{trialDays}})',
          packageId: r'$annual',
        ),
        // Deneme yoksa boş kalan yer tutucu, boş paranteziyle birlikte kaldırılır.
        r'com.acme.premium.annual: $5.00',
      );
      expect(
        model.fill(
          '{{trialDays}} · {{price}} / {{period}}',
          packageId: r'$annual',
        ),
        r'$59.99 / yıl',
      );
    });

    test('İngilizce dönem adları ve Türk lirası biçimi korunur', () {
      final PaywallRenderModel model = _build(
        paywallOffering(
          products: <String, ProductDetails>{
            r'$annual': tryProduct('premium_annual'),
            r'$monthly': tryProduct(
              'premium_monthly',
              price: '₺49,99',
              rawPrice: 49.99,
            ),
          },
        ),
        locale: const Locale('en'),
      );
      final PaywallPackageOption annual = model.option(r'$annual');
      expect(annual.title, 'premium_annual');
      expect(annual.priceText, '₺399,99 / year');
      expect(annual.pricePerMonthText, '₺33,33 / month');
      expect(model.ctaText(null), 'Continue for ₺399,99 / year');
    });

    test('fiyatsız üründe (ör. Test Store) boş fiyat ayracıyla kaldırılır', () {
      final PaywallRenderModel model = _build(
        paywallOffering(
          products: <String, ProductDetails>{
            r'$annual': tryProduct('premium_annual', price: '', rawPrice: 0),
          },
        ),
        locale: const Locale('en'),
      );
      expect(model.ctaText(null), 'Continue for year');
      expect(
        model.fill('{{price}} / {{period}} ile devam et'),
        'year ile devam et',
      );
    });

    test(
      'mağazada olmayan paket atlanır; varsayılan yoksa ilk paket seçilir',
      () {
        final PaywallRenderModel model = _build(
          paywallOffering(
            products: <String, ProductDetails>{
              r'$monthly': product('com.acme.premium.monthly', rawPrice: 7.99),
            },
          ),
        );
        expect(
          model.options.map((PaywallPackageOption o) => o.packageId),
          <String>[r'$monthly'],
        );
        expect(model.defaultPackageId, r'$monthly');
        expect(model.option('yok').packageId, r'$monthly');
      },
    );

    test('hiç paket kalmazsa paywall_no_packages hatası', () {
      expect(
        () => _build(
          paywallOffering(
            products: <String, ProductDetails>{
              'coins': product('com.acme.coins.100'),
            },
          ),
        ),
        throwsA(
          isA<MonaryoException>().having(
            (MonaryoException e) => e.code,
            'code',
            MonaryoErrorCode.paywallNoPackages,
          ),
        ),
      );
    });

    test('ücretsiz deneme varsa CTA trialTextKey metnini kullanır', () {
      final PaywallRenderModel model = _build(
        paywallOffering(
          products: <String, ProductDetails>{r'$annual': _sk2TrialProduct()},
        ),
      );
      final PaywallPackageOption annual = model.option(r'$annual');
      expect(annual.hasTrial, isTrue);
      expect(annual.terms.trialDays, 7);
      expect(annual.title, 'Premium Yıllık');
      expect(model.ctaText(r'$annual'), '7 gün ücretsiz dene');
    });

    test('paywall yoksa ya da şema desteklenmiyorsa tipli hata', () {
      final Offering plain = Offering(
        identifier: 'default',
        description: '',
        metadata: const <String, dynamic>{},
        availablePackages: paywallOffering().availablePackages,
      );
      expect(
        () => _build(plain),
        throwsA(
          isA<MonaryoException>().having(
            (MonaryoException e) => e.code,
            'code',
            MonaryoErrorCode.paywallNotFound,
          ),
        ),
      );
      expect(
        () => _build(
          paywallOffering(
            document: examplePaywallDocument()..['schemaVersion'] = 2,
          ),
        ),
        throwsA(
          isA<MonaryoException>().having(
            (MonaryoException e) => e.code,
            'code',
            MonaryoErrorCode.paywallUnsupportedSchema,
          ),
        ),
      );
    });
  });

  group('Mağaza koşulları', () {
    test('Google Play: dönem ve ücretsiz aşama fiyat aşamalarından okunur', () {
      const PricingPhaseWrapper trial = PricingPhaseWrapper(
        billingCycleCount: 1,
        billingPeriod: 'P3D',
        formattedPrice: 'Free',
        priceAmountMicros: 0,
        priceCurrencyCode: 'TRY',
        recurrenceMode: RecurrenceMode.finiteRecurring,
      );
      const PricingPhaseWrapper base = PricingPhaseWrapper(
        billingCycleCount: 0,
        billingPeriod: 'P1Y',
        formattedPrice: '₺399,99',
        priceAmountMicros: 399990000,
        priceCurrencyCode: 'TRY',
        recurrenceMode: RecurrenceMode.infiniteRecurring,
      );
      final List<GooglePlayProductDetails> details =
          GooglePlayProductDetails.fromProductDetails(
            const ProductDetailsWrapper(
              description: 'Premium',
              name: 'Premium',
              productId: 'premium_annual',
              productType: ProductType.subs,
              title: 'Premium (Acme)',
              subscriptionOfferDetails: <SubscriptionOfferDetailsWrapper>[
                SubscriptionOfferDetailsWrapper(
                  basePlanId: 'annual-base',
                  offerTags: <String>[],
                  offerIdToken: 'token',
                  pricingPhases: <PricingPhaseWrapper>[trial, base],
                ),
              ],
            ),
          );
      final StoreProductTerms terms = StoreProductTerms.of(details.single);
      expect(terms.period, const SubscriptionPeriod(1, PeriodUnit.year));
      expect(terms.trialDays, 3);
      expect(PaywallRenderModel.productDisplayName(details.single), 'Premium');
    });

    test('platform bilgisi yoksa dönem hazır paket kimliğinden türetilir', () {
      expect(
        StoreProductTerms.of(
          product('x'),
          packageIdentifier: r'$three_month',
        ).period,
        const SubscriptionPeriod(3, PeriodUnit.month),
      );
      expect(
        StoreProductTerms.of(
          product('x'),
          packageIdentifier: r'$lifetime',
        ).period,
        isNull,
      );
    });
  });

  group('Fiyat biçimi', () {
    test('mağaza fiyat metninin biçimi korunur', () {
      expect(
        PaywallRenderModel.formatPriceLike(
          '₺399,99',
          33.3325,
          rawPrice: 399.99,
        ),
        '₺33,33',
      );
      expect(
        PaywallRenderModel.formatPriceLike(
          '1.199,99 €',
          99.999,
          rawPrice: 1199.99,
        ),
        '100,00 €',
      );
      expect(
        PaywallRenderModel.formatPriceLike(
          r'$1,199.99',
          1234.5,
          rawPrice: 1199.99,
        ),
        r'$1,234.50',
      );
      expect(
        PaywallRenderModel.formatPriceLike('¥1,200', 100, rawPrice: 1200),
        '¥100',
      );
      expect(
        PaywallRenderModel.formatPriceLike(
          'ücretsiz',
          2,
          rawPrice: 0,
          currencySymbol: '₺',
        ),
        '₺2.00',
      );
    });
  });
}
