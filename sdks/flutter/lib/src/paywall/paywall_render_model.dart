import 'dart:ui' show Brightness, Locale, TextDirection;

import 'package:in_app_purchase_platform_interface/in_app_purchase_platform_interface.dart';

import '../checkout/web_price.dart';
import '../errors.dart';
import '../models/checkout.dart';
import '../models/offerings.dart';
import '../models/paywall_document.dart';
import '../store/amazon_store.dart';
import 'paywall_blocks.dart';
import 'paywall_sdk_strings.dart';
import 'product_terms.dart';

/// Çizime hazır bir paywall bloğu. Widget katmanı yalnız bu blokları çizer;
/// yerel ayar, tema ve fiyat kararları [PaywallRenderModel] içinde verilir.
sealed class PaywallBlock {
  const PaywallBlock();
}

/// Metin bloğunun görsel rolü.
enum PaywallTextRole {
  /// Başlık.
  title,

  /// Alt başlık.
  subtitle,

  /// Gövde metni.
  body,
}

/// Görsel bloğu.
class PaywallImageBlock extends PaywallBlock {
  /// Yeni bir [PaywallImageBlock] oluşturur.
  const PaywallImageBlock({
    required this.url,
    required this.aspectRatio,
    required this.fit,
    this.semanticLabel,
  });

  /// Görsel adresi.
  final String url;

  /// Genişlik / yükseklik.
  final double aspectRatio;

  /// Yerleşim.
  final PaywallImageFit fit;

  /// Ekran okuyucu etiketi; `null` ise görsel dekoratiftir.
  final String? semanticLabel;
}

/// Metin bloğu (başlık, alt başlık, gövde).
class PaywallTextBlock extends PaywallBlock {
  /// Yeni bir [PaywallTextBlock] oluşturur.
  const PaywallTextBlock({required this.role, required this.template});

  /// Rol.
  final PaywallTextRole role;

  /// Yer tutucular doldurulmamış yerelleştirilmiş metin.
  final String template;
}

/// Özellik maddesi.
class PaywallFeatureItem {
  /// Yeni bir [PaywallFeatureItem] oluşturur.
  const PaywallFeatureItem({
    required this.icon,
    required this.title,
    this.body,
  });

  /// Simge.
  final PaywallFeatureIcon icon;

  /// Başlık (yer tutucular doldurulmamış).
  final String title;

  /// Açıklama (yer tutucular doldurulmamış).
  final String? body;
}

/// Özellik listesi bloğu.
class PaywallFeaturesBlock extends PaywallBlock {
  /// Yeni bir [PaywallFeaturesBlock] oluşturur.
  const PaywallFeaturesBlock({required this.items});

  /// Maddeler.
  final List<PaywallFeatureItem> items;
}

/// Paket seçimi bloğu; seçenekler [PaywallRenderModel.options] içindedir.
class PaywallPackagesBlock extends PaywallBlock {
  /// Yeni bir [PaywallPackagesBlock] oluşturur.
  const PaywallPackagesBlock({
    required this.style,
    required this.showPricePerMonth,
  });

  /// Görünüm.
  final PaywallPackagesStyle style;

  /// Aylık karşılık satırı gösterilsin mi.
  final bool showPricePerMonth;
}

/// Satın alma düğmesi bloğu; metni [PaywallRenderModel.ctaText] verir.
class PaywallCtaBlock extends PaywallBlock {
  /// Yeni bir [PaywallCtaBlock] oluşturur.
  const PaywallCtaBlock();
}

/// Yasal bağlantılar ve geri yükleme bloğu.
class PaywallLegalBlock extends PaywallBlock {
  /// Yeni bir [PaywallLegalBlock] oluşturur.
  const PaywallLegalBlock({
    required this.termsLabel,
    required this.termsUrl,
    required this.privacyLabel,
    required this.privacyUrl,
    required this.restoreLabel,
    this.footnote,
  });

  /// Kullanım koşulları bağlantı metni.
  final String termsLabel;

  /// Kullanım koşulları adresi.
  final Uri termsUrl;

  /// Gizlilik politikası bağlantı metni.
  final String privacyLabel;

  /// Gizlilik politikası adresi.
  final Uri privacyUrl;

  /// "Satın alımları geri yükle" metni.
  final String restoreLabel;

  /// Yasal dipnot (yer tutucular doldurulmamış).
  final String? footnote;
}

/// Boşluk bloğu.
class PaywallSpacerBlock extends PaywallBlock {
  /// Yeni bir [PaywallSpacerBlock] oluşturur.
  const PaywallSpacerBlock({required this.size});

  /// Yükseklik.
  final double size;
}

/// Geri sayım bloğu. Saniyelik metni [PaywallRenderModel.countdownText] verir.
class PaywallCountdownBlock extends PaywallBlock {
  /// Yeni bir [PaywallCountdownBlock] oluşturur.
  const PaywallCountdownBlock({
    required this.state,
    this.label,
    this.endedText,
  });

  /// Model kurulduğu andaki durum.
  final PaywallCountdownState state;

  /// Sayacın üstündeki metin (yer tutucular doldurulmamış); süre dolduysa
  /// `null`.
  final String? label;

  /// Süre dolduysa sayacın yerine yazılan metin (yer tutucular doldurulmamış).
  final String? endedText;
}

/// Video bloğu.
class PaywallVideoBlock extends PaywallBlock {
  /// Yeni bir [PaywallVideoBlock] oluşturur.
  const PaywallVideoBlock({
    required this.url,
    required this.posterUrl,
    required this.aspectRatio,
    required this.fit,
    required this.muted,
    required this.loop,
    this.semanticLabel,
  });

  /// Video adresi.
  final String url;

  /// Video başlamadan ya da oynatılamadığında gösterilen görsel.
  final String posterUrl;

  /// Genişlik / yükseklik.
  final double aspectRatio;

  /// Yerleşim.
  final PaywallImageFit fit;

  /// Sessiz mi oynatılacak.
  final bool muted;

  /// Bitince başa sarılsın mı.
  final bool loop;

  /// Ekran okuyucu etiketi (yer tutucular doldurulmamış).
  final String? semanticLabel;
}

/// Karuselin bir sayfası; metinlerde yer tutucular doldurulmamıştır.
class PaywallCarouselItem {
  /// Yeni bir [PaywallCarouselItem] oluşturur.
  const PaywallCarouselItem({
    this.url,
    this.semanticLabel,
    this.title,
    this.text,
  });

  /// Görsel adresi.
  final String? url;

  /// Görselin ekran okuyucu etiketi; `null` ise görsel dekoratiftir.
  final String? semanticLabel;

  /// Başlık.
  final String? title;

  /// Açıklama.
  final String? text;
}

/// Karusel bloğu.
class PaywallCarouselBlock extends PaywallBlock {
  /// Yeni bir [PaywallCarouselBlock] oluşturur.
  const PaywallCarouselBlock({
    required this.index,
    required this.aspectRatio,
    required this.fit,
    required this.pages,
    this.autoAdvance,
  });

  /// Bileşenin belgedeki sırası; birden çok karuseli ayırır.
  final int index;

  /// Sayfa görsellerinin genişlik / yükseklik oranı.
  final double aspectRatio;

  /// Görsellerin yerleşimi.
  final PaywallImageFit fit;

  /// Sayfalar.
  final List<PaywallCarouselItem> pages;

  /// Kendiliğinden ilerleme aralığı; `null` ise ilerlemez.
  final Duration? autoAdvance;
}

/// Plan anahtarının bir sekmesi.
class PaywallTabItem {
  /// Yeni bir [PaywallTabItem] oluşturur.
  const PaywallTabItem({required this.id, required this.label});

  /// Sekme kimliği.
  final String id;

  /// Sekme adı.
  final String label;
}

/// Plan anahtarı bloğu; seçili sekme [PaywallRenderModel.selectedTabId]dir.
class PaywallTabsBlock extends PaywallBlock {
  /// Yeni bir [PaywallTabsBlock] oluşturur.
  const PaywallTabsBlock({required this.tabs});

  /// Paketi bulunan sekmeler.
  final List<PaywallTabItem> tabs;
}

/// Paywall'da gösterilecek tek paket seçeneği.
class PaywallPackageOption {
  /// Yeni bir [PaywallPackageOption] oluşturur.
  const PaywallPackageOption({
    required this.package,
    required this.terms,
    required this.title,
    required this.priceText,
    required this.placeholders,
    this.pricePerMonthText,
    this.badge,
  });

  /// Mağaza ürünüyle eşleşmiş paket.
  final Package package;

  /// Dönem ve deneme bilgisi.
  final StoreProductTerms terms;

  /// Ürün adı.
  final String title;

  /// Fiyat satırı (ör. `₺399,99 / yıl`).
  final String priceText;

  /// Aylık karşılık satırı (ör. `₺33,33 / ay`); gösterilmeyecekse `null`.
  final String? pricePerMonthText;

  /// Rozet metni.
  final String? badge;

  /// Yer tutucu adı (`price`, `period`, …) → değer.
  final Map<String, String> placeholders;

  /// Paket kimliği.
  String get packageId => package.identifier;

  /// Ücretsiz deneme varsa `true`.
  bool get hasTrial => terms.hasTrial;

  /// Ekran okuyucu için tek parça açıklama.
  String get semanticLabel => <String>[
    title,
    priceText,
    ?pricePerMonthText,
    ?badge,
  ].where((String s) => s.isNotEmpty).join(', ');
}

/// Çıkış anketinin cihaz ayarlarıyla çözülmüş çizim modeli.
class PaywallExitSurveyModel {
  const PaywallExitSurveyModel._({
    required this.question,
    required this.options,
    required this.skipLabel,
    required this.textDirection,
    required this.palette,
    required this.cornerRadius,
  });

  /// [document] içindeki anketi paywall'un yerel ayar kuralıyla çözer; belgede
  /// anket yoksa ya da sorusu boşsa `null` döner. Metni boş seçenek atlanır;
  /// ikiden az seçenek kalırsa anket sorulmaz.
  static PaywallExitSurveyModel? build({
    required PaywallDocument document,
    required Locale locale,
    required Brightness brightness,
  }) {
    final PaywallExitSurvey? survey = document.exitSurvey;
    if (survey == null) return null;
    final String localeTag = PaywallRenderModel.selectLocale(document, locale);
    final Map<String, String> primary =
        document.strings[localeTag] ?? const <String, String>{};
    final Map<String, String> fallback =
        document.strings[document.defaultLocale] ?? const <String, String>{};
    String text(String key) => (primary[key] ?? fallback[key] ?? '').trim();

    final String question = text(survey.questionKey);
    final List<(String, String)> options = <(String, String)>[
      for (final PaywallExitSurveyOption option in survey.options)
        if (text(option.labelKey) case final String label when label.isNotEmpty)
          (option.id, label),
    ];
    if (question.isEmpty || options.length < 2) return null;
    final String language = localeTag.split('-').first.toLowerCase();
    final PaywallSdkStrings sdkStrings = PaywallSdkStrings.forLanguage(
      PaywallSdkStrings.supportedLanguages.contains(language)
          ? language
          : locale.languageCode,
    );
    return PaywallExitSurveyModel._(
      question: question,
      options: List<(String, String)>.unmodifiable(options),
      skipLabel: sdkStrings.surveySkip,
      textDirection: PaywallRenderModel.isRtlLanguage(language)
          ? TextDirection.rtl
          : TextDirection.ltr,
      palette: brightness == Brightness.dark
          ? document.theme.dark
          : document.theme.light,
      cornerRadius: document.theme.cornerRadius.toDouble(),
    );
  }

  /// Soru.
  final String question;

  /// (seçenek kimliği, metin) çiftleri, gösterim sırasıyla.
  final List<(String, String)> options;

  /// "Geç" düğmesinin metni (SDK çevirisi).
  final String skipLabel;

  /// Yazı yönü.
  final TextDirection textDirection;

  /// Renk paleti.
  final PaywallPalette palette;

  /// Köşe yarıçapı.
  final double cornerRadius;
}

/// Paywall belgesinin cihaz ayarlarıyla çözülmüş, saf (widget içermeyen)
/// çizim modeli.
///
/// Yerel ayar seçimi, yazı yönü, renk paleti, mağazada olmayan paketlerin
/// atlanması ve yer tutucuların doldurulması burada yapılır; böylece tamamı
/// widget olmadan test edilebilir.
class PaywallRenderModel {
  const PaywallRenderModel._({
    required this.document,
    required this.offering,
    required this.paywall,
    required this.localeTag,
    required this.deviceLocaleTag,
    required this.textDirection,
    required this.palette,
    required this.cornerRadius,
    required this.showCloseButton,
    required this.closeLabel,
    required this.blocks,
    required this.options,
    required this.defaultPackageId,
    required this.selectedPackageId,
    required this.selectedTabId,
    required this.sdkStrings,
    required Map<String, String> variables,
    required String ctaTemplate,
    required String? ctaTrialTemplate,
  }) : _variables = variables,
       _ctaTemplate = ctaTemplate,
       _ctaTrialTemplate = ctaTrialTemplate;

  /// Sağdan sola yazılan dillerin alt etiketleri (şema kuralı).
  static const Set<String> rtlLanguages = <String>{
    'ar',
    'fa',
    'he',
    'ur',
    'ps',
    'sd',
    'yi',
    'dv',
    'ug',
  };

  /// Desteklenen yer tutucu adları.
  static const List<String> placeholderNames = <String>[
    'price',
    'period',
    'pricePerMonth',
    'trialDays',
    'productName',
  ];

  /// [offering] için çizim modelini kurar.
  ///
  /// * [locale]: cihazın (ya da uygulamanın seçtiği) yerel ayarı.
  /// * [brightness]: cihaz koyu temadaysa [Brightness.dark].
  /// * [shownOffering]: paketleri gösterilecek başka bir teklif (bkz.
  ///   [OfferingPaywall.linkedOfferings]). Belgedeki paketlerden hiçbiri onda
  ///   yoksa bütün paketleri gösterilir.
  /// * [selectedPackageId], [selectedTabId]: kullanıcının seçimi; geçersizse
  ///   belgenin varsayılanı kullanılır.
  /// * [variables]: özel değişken değerleri (`{{custom.ad}}`); verilmeyende
  ///   belgenin varsayılan metni kullanılır.
  /// * [countdown]: geri sayımın durumu; verilmezse süreli sayaç yeni başlamış
  ///   sayılır.
  /// * [country], [platform]: görünürlük koşullarının karşılaştırdığı ülke ve
  ///   platform; verilmezse bilinmiyor sayılır.
  ///
  /// Koşulu sağlanmayan bileşenler modele girmez.
  ///
  /// Paywall yoksa `paywall_not_found`, belge çözülemediyse belgenin hatası
  /// (`paywall_unsupported_schema`, `paywall_invalid_document`), paketlerin
  /// hiçbiri mağazada yoksa `paywall_no_packages` koduyla [MonaryoException]
  /// fırlatır.
  static PaywallRenderModel build({
    required Offering offering,
    required Locale locale,
    required Brightness brightness,
    Offering? shownOffering,
    String? selectedPackageId,
    String? selectedTabId,
    Map<String, String> variables = const <String, String>{},
    PaywallCountdownState? countdown,
    String? country,
    String? platform,
  }) {
    final OfferingPaywall? paywall = offering.paywall;
    if (paywall == null) {
      throw MonaryoException(
        code: MonaryoErrorCode.paywallNotFound,
        message: '`${offering.identifier}` teklifine bağlı paywall yok.',
      );
    }
    final PaywallDocument? document = paywall.document;
    if (document == null) {
      throw paywall.documentError ??
          const MonaryoException(code: MonaryoErrorCode.paywallInvalidDocument);
    }

    final String localeTag = selectLocale(document, locale);
    final Map<String, String> primary =
        document.strings[localeTag] ?? const <String, String>{};
    final Map<String, String> fallback =
        document.strings[document.defaultLocale] ?? const <String, String>{};
    String text(String key) => primary[key] ?? fallback[key] ?? '';

    final String language = _languageOf(localeTag);
    final PaywallSdkStrings sdkStrings = PaywallSdkStrings.forLanguage(
      PaywallSdkStrings.supportedLanguages.contains(language)
          ? language
          : locale.languageCode,
    );

    final Map<String, String> given = sanitizePaywallVariables(variables);
    final Map<String, String> values = <String, String>{
      for (final MapEntry<String, String> v in document.variables.entries)
        v.key: given[v.key] ?? text(v.value),
    };

    final Offering shown = shownOffering ?? offering;
    final PaywallPackagesComponent packagesComponent = document.packages;
    List<Package> packages = <Package>[
      for (final String id in packagesComponent.packageIds) ?shown.package(id),
    ];
    if (packages.isEmpty && shownOffering != null) {
      packages = shown.availablePackages;
    }
    if (packages.isEmpty) {
      throw MonaryoException(
        code: MonaryoErrorCode.paywallNoPackages,
        message:
            'Paywall paketlerinin (${packagesComponent.packageIds.join(', ')}) '
            'hiçbiri mağazada bulunamadı.',
      );
    }
    final List<PaywallTab> tabs = <PaywallTab>[
      for (final PaywallTab tab in document.tabs?.tabs ?? const <PaywallTab>[])
        if (packages.any((Package p) => tab.packageIds.contains(p.identifier)))
          tab,
    ];
    // Seçilecek tek sekme kaldıysa anahtar anlamsızdır; bütün paketler
    // listelenir.
    PaywallTab? selectedTab;
    if (tabs.length > 1) {
      PaywallTab? byId(String? id) =>
          tabs.where((PaywallTab tab) => tab.id == id).firstOrNull;
      selectedTab =
          byId(selectedTabId) ??
          byId(document.tabs!.defaultTabId) ??
          tabs.first;
    }
    final List<PaywallPackageOption> options = <PaywallPackageOption>[];
    for (final Package package in packages) {
      final String id = package.identifier;
      if (selectedTab != null && !selectedTab.packageIds.contains(id)) continue;
      final String? badgeKey = packagesComponent.badges[id];
      options.add(
        _option(
          package,
          sdkStrings: sdkStrings,
          localeTag: localeTag,
          showPricePerMonth: packagesComponent.showPricePerMonth,
          badge: badgeKey == null ? null : text(badgeKey),
          variables: values,
        ),
      );
    }
    bool isShown(String? id) =>
        options.any((PaywallPackageOption o) => o.packageId == id);
    final String? preferred = selectedTab == null
        ? packagesComponent.defaultPackageId
        : selectedTab.defaultPackageId;
    final String defaultPackageId = preferred != null && isShown(preferred)
        ? preferred
        : options.first.packageId;
    final PaywallPackageOption selected = options.firstWhere(
      (PaywallPackageOption o) =>
          o.packageId ==
          (isShown(selectedPackageId) ? selectedPackageId : defaultPackageId),
    );

    final PaywallCountdownComponent? timer = document.countdown;
    final PaywallCountdownState? timerState = timer == null
        ? null
        : countdown ?? PaywallCountdownState.initial(timer, DateTime.now());
    final PaywallConditionContext context = PaywallConditionContext(
      trialEligible: selected.hasTrial,
      packageId: selected.packageId,
      tabId: selectedTab?.id,
      platform: platform,
      languageTag: locale.toLanguageTag(),
      country: country,
      countdownEnded: timerState?.ended,
      // Koşul çeviriden etkilenmesin diye varsayılan, ana dildeki metinle
      // karşılaştırılır.
      variable: (String name) =>
          given[name] ?? fallback[document.variables[name]],
    );
    String? optional(String? key) {
      final String value = key == null ? '' : text(key);
      return value.isEmpty ? null : value;
    }

    final List<PaywallBlock> blocks = <PaywallBlock>[];
    for (final (int index, PaywallComponent component)
        in document.components.indexed) {
      if (!isComponentVisible(component.visibleWhen, context)) continue;
      switch (component) {
        case final PaywallImageComponent c:
          final Uri? uri = Uri.tryParse(c.url);
          if (uri == null || uri.scheme != 'https') continue;
          final String? alt = c.altKey == null ? null : text(c.altKey!);
          blocks.add(
            PaywallImageBlock(
              url: c.url,
              aspectRatio: c.aspectRatio,
              fit: c.fit,
              semanticLabel: alt == null || alt.isEmpty ? null : alt,
            ),
          );
        case PaywallTitleComponent(:final String textKey):
          blocks.add(
            PaywallTextBlock(
              role: PaywallTextRole.title,
              template: text(textKey),
            ),
          );
        case PaywallSubtitleComponent(:final String textKey):
          blocks.add(
            PaywallTextBlock(
              role: PaywallTextRole.subtitle,
              template: text(textKey),
            ),
          );
        case PaywallTextComponent(:final String textKey):
          blocks.add(
            PaywallTextBlock(
              role: PaywallTextRole.body,
              template: text(textKey),
            ),
          );
        case PaywallFeaturesComponent(:final List<PaywallFeature> items):
          blocks.add(
            PaywallFeaturesBlock(
              items: <PaywallFeatureItem>[
                for (final PaywallFeature item in items)
                  PaywallFeatureItem(
                    icon: item.icon,
                    title: text(item.titleKey),
                    body: item.bodyKey == null ? null : text(item.bodyKey!),
                  ),
              ],
            ),
          );
        case final PaywallPackagesComponent c:
          blocks.add(
            PaywallPackagesBlock(
              style: c.style,
              showPricePerMonth: c.showPricePerMonth,
            ),
          );
        case PaywallCtaComponent():
          blocks.add(const PaywallCtaBlock());
        case final PaywallLegalComponent c:
          final String? footnote = c.footnoteKey == null
              ? null
              : text(c.footnoteKey!);
          blocks.add(
            PaywallLegalBlock(
              termsLabel: text('legal.terms'),
              termsUrl: Uri.parse(c.termsUrl),
              privacyLabel: text('legal.privacy'),
              privacyUrl: Uri.parse(c.privacyUrl),
              restoreLabel: text('legal.restore'),
              footnote: footnote == null || footnote.isEmpty ? null : footnote,
            ),
          );
        case PaywallSpacerComponent(:final int size):
          blocks.add(PaywallSpacerBlock(size: size.toDouble()));
        case final PaywallCountdownComponent c:
          final PaywallCountdownState state = timerState!;
          if (state.ended && c.onEnd != PaywallCountdownEnd.text) continue;
          blocks.add(
            PaywallCountdownBlock(
              state: state,
              label: state.ended ? null : optional(c.labelKey),
              endedText: state.ended ? optional(c.endedTextKey) : null,
            ),
          );
        case final PaywallVideoComponent c:
          blocks.add(
            PaywallVideoBlock(
              url: c.url,
              posterUrl: c.posterUrl,
              aspectRatio: c.aspectRatio,
              fit: c.fit,
              muted: c.muted,
              loop: c.loop,
              semanticLabel: optional(c.altKey),
            ),
          );
        case final PaywallCarouselComponent c:
          blocks.add(
            PaywallCarouselBlock(
              index: index,
              aspectRatio: c.aspectRatio,
              fit: c.fit,
              autoAdvance: c.autoAdvance,
              pages: <PaywallCarouselItem>[
                for (final PaywallCarouselPage page in c.pages)
                  PaywallCarouselItem(
                    url: page.url,
                    semanticLabel: optional(page.altKey),
                    title: optional(page.titleKey),
                    text: optional(page.textKey),
                  ),
              ],
            ),
          );
        case PaywallTabsComponent():
          if (selectedTab == null) continue;
          blocks.add(
            PaywallTabsBlock(
              tabs: <PaywallTabItem>[
                for (final PaywallTab tab in tabs)
                  PaywallTabItem(id: tab.id, label: text(tab.labelKey)),
              ],
            ),
          );
      }
    }

    final String closeText = text('close');
    final String? trialKey = document.cta.trialTextKey;
    return PaywallRenderModel._(
      document: document,
      offering: offering,
      paywall: paywall,
      localeTag: localeTag,
      deviceLocaleTag: locale.toLanguageTag(),
      textDirection: isRtlLanguage(language)
          ? TextDirection.rtl
          : TextDirection.ltr,
      palette: brightness == Brightness.dark
          ? document.theme.dark
          : document.theme.light,
      cornerRadius: document.theme.cornerRadius.toDouble(),
      showCloseButton: document.closeButton,
      closeLabel: closeText.isEmpty ? sdkStrings.close : closeText,
      blocks: List<PaywallBlock>.unmodifiable(blocks),
      options: List<PaywallPackageOption>.unmodifiable(options),
      defaultPackageId: defaultPackageId,
      selectedPackageId: selected.packageId,
      selectedTabId: selectedTab?.id,
      sdkStrings: sdkStrings,
      variables: Map<String, String>.unmodifiable(values),
      ctaTemplate: text(document.cta.textKey),
      ctaTrialTemplate: trialKey == null ? null : text(trialKey),
    );
  }

  /// Şema kuralına göre yerel ayarı seçer: cihazın tam etiketi (`pt-BR`)
  /// → dil alt etiketi (`pt`) → `defaultLocale`. Karşılaştırma büyük/küçük
  /// harf duyarsızdır; yazı alt etiketi varsa (`zh-Hant-TW`) `zh-Hant` da
  /// denenir.
  static String selectLocale(PaywallDocument document, Locale locale) =>
      selectLocaleTag(document.strings.keys, document.defaultLocale, locale);

  /// [selectLocale] kuralını [tags] içindeki yerel ayarlara uygular; uyan yoksa
  /// [defaultLocale] döner.
  static String selectLocaleTag(
    Iterable<String> tags,
    String defaultLocale,
    Locale locale,
  ) {
    final Map<String, String> byLower = <String, String>{
      for (final String tag in tags) tag.toLowerCase(): tag,
    };
    final List<String> candidates = <String>[
      locale.toLanguageTag(),
      if (locale.scriptCode != null)
        '${locale.languageCode}-${locale.scriptCode}',
      locale.languageCode,
    ];
    for (final String candidate in candidates) {
      final String? match = byLower[candidate.toLowerCase()];
      if (match != null) return match;
    }
    return defaultLocale;
  }

  /// Dil alt etiketi sağdan sola yazılan bir dilse `true`.
  static bool isRtlLanguage(String languageCode) =>
      rtlLanguages.contains(languageCode.toLowerCase());

  static String _languageOf(String tag) => tag.split('-').first.toLowerCase();

  static PaywallPackageOption _option(
    Package package, {
    required PaywallSdkStrings sdkStrings,
    required String localeTag,
    required bool showPricePerMonth,
    required Map<String, String> variables,
    String? badge,
  }) {
    final ProductDetails storeProduct = package.productDetails;
    // Web fiyatını cihaz mağazası değil SDK biçimler; paywall'un diliyle yazılır.
    final ProductDetails product = storeProduct is WebProductDetails
        ? webProductDetails(storeProduct.webProduct, localeTag)
        : storeProduct;
    final StoreProductTerms terms = StoreProductTerms.of(
      product,
      packageIdentifier: package.identifier,
    );
    final SubscriptionPeriod? period = terms.period;
    final String periodText = period == null ? '' : sdkStrings.period(period);
    String pricePerMonth = '';
    // Amazon'un sayısal fiyatı çıkarılamadıysa aylık karşılık hesaplanamaz.
    final bool hasAmount =
        product is! AmazonProductDetails || product.hasRawPrice;
    if (hasAmount && period != null && period.months > 0) {
      pricePerMonth = product is WebProductDetails
          ? formatWebPrice(
              (product.webProduct.priceMicros / period.months).round(),
              product.currencyCode,
              localeTag,
            )
          : formatPriceLike(
              product.price,
              product.rawPrice / period.months,
              rawPrice: product.rawPrice,
              currencySymbol: product.currencySymbol,
            );
    }
    // Web ürününün görünen adı yoktur; kimliği yerine dönemi yazılır (`1 yıl`).
    final String title = product is WebProductDetails && period != null
        ? sdkStrings.countedPeriod(period)
        : productDisplayName(product);
    final Map<String, String> placeholders = <String, String>{
      'price': product.price,
      'period': periodText,
      'pricePerMonth': pricePerMonth,
      'trialDays': terms.hasTrial ? '${terms.trialDays}' : '',
      'productName': title,
    };
    final String badgeText = badge == null
        ? ''
        : _fill(badge, placeholders, variables);
    final bool perMonthVisible =
        showPricePerMonth &&
        period != null &&
        pricePerMonth.isNotEmpty &&
        !(period.unit == PeriodUnit.month && period.count == 1);
    return PaywallPackageOption(
      package: package,
      terms: terms,
      title: title,
      priceText: periodText.isEmpty
          ? product.price
          : '${product.price} / $periodText',
      pricePerMonthText: perMonthVisible
          ? '$pricePerMonth / ${sdkStrings.month}'
          : null,
      badge: badgeText.isEmpty ? null : badgeText,
      placeholders: Map<String, String>.unmodifiable(placeholders),
    );
  }

  /// Ürün adını döndürür. Google Play başlıklarının sonuna eklenen
  /// `(Uygulama adı)` kısmı atılır; başlık boşsa paket kimliği kullanılır.
  static String productDisplayName(ProductDetails product) {
    final String title = product.title
        .replaceFirst(RegExp(r'\s*\([^()]*\)\s*$'), '')
        .trim();
    if (title.isNotEmpty) return title;
    return product.title.trim().isNotEmpty ? product.title.trim() : product.id;
  }

  static final RegExp _numberPattern = RegExp(r"\d[\d\s  .,'’]*\d|\d");

  /// [value] tutarını mağazanın [storePrice] metniyle aynı biçimde (para
  /// birimi simgesi konumu, ondalık ve binlik ayırıcıları, ondalık hane
  /// sayısı) yazar. Biçim çözülemezse `<simge><tutar>` döner.
  static String formatPriceLike(
    String storePrice,
    double value, {
    required double rawPrice,
    String currencySymbol = '',
  }) {
    final RegExpMatch? match = _numberPattern.firstMatch(storePrice);
    if (match == null) return '$currencySymbol${value.toStringAsFixed(2)}';
    final String number = match.group(0)!;

    String? decimalSeparator;
    int fractionDigits = 0;
    final int lastSeparator = number.lastIndexOf(RegExp('[.,]'));
    if (lastSeparator >= 0) {
      final String fraction = number.substring(lastSeparator + 1);
      final String integerDigits = number
          .substring(0, lastSeparator)
          .replaceAll(RegExp(r'\D'), '');
      final double? asDecimal = double.tryParse('$integerDigits.$fraction');
      // Son ayırıcı ondalık ayırıcıysa sayı ürünün ham fiyatına eşit olur;
      // değilse (ör. ¥1,200) tüm ayırıcılar binlik ayırıcıdır.
      if (asDecimal != null && (asDecimal - rawPrice).abs() < 0.005) {
        decimalSeparator = number[lastSeparator];
        fractionDigits = fraction.length;
      }
    }
    final String integerPart = decimalSeparator == null
        ? number
        : number.substring(0, lastSeparator);
    String? groupSeparator;
    for (final int unit in integerPart.runes) {
      final String char = String.fromCharCode(unit);
      if (!RegExp(r'\d').hasMatch(char)) {
        groupSeparator = char;
        break;
      }
    }
    groupSeparator ??= switch (decimalSeparator) {
      ',' => '.',
      '.' => ',',
      _ => '',
    };

    final String fixed = value.toStringAsFixed(fractionDigits);
    final List<String> parts = fixed.split('.');
    final String digits = parts.first;
    final StringBuffer grouped = StringBuffer();
    for (int i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) grouped.write(groupSeparator);
      grouped.write(digits[i]);
    }
    if (fractionDigits > 0) {
      grouped
        ..write(decimalSeparator)
        ..write(parts[1]);
    }
    return storePrice.replaceRange(match.start, match.end, grouped.toString());
  }

  /// Çözülmüş belge.
  final PaywallDocument document;

  /// Çizilen teklif.
  final Offering offering;

  /// Teklifin paywall bilgisi (olaylar için).
  final OfferingPaywall paywall;

  /// Seçilen yerel ayar (belgedeki etiket).
  final String localeTag;

  /// Cihazın yerel ayar etiketi (olaylardaki `locale`).
  final String deviceLocaleTag;

  /// Yazı yönü.
  final TextDirection textDirection;

  /// Kullanılacak renk paleti.
  final PaywallPalette palette;

  /// Köşe yarıçapı.
  final double cornerRadius;

  /// Kapatma düğmesi gösterilsin mi.
  final bool showCloseButton;

  /// Kapatma düğmesinin etiketi.
  final String closeLabel;

  /// Çizim sırasıyla bloklar.
  final List<PaywallBlock> blocks;

  /// Mağazada bulunan paket seçenekleri (belgedeki sırayla); sekme varsa yalnız
  /// seçili sekmeninkiler.
  final List<PaywallPackageOption> options;

  /// Başlangıçta seçili paket.
  final String defaultPackageId;

  /// Seçili paket; görünürlük koşulları buna göre değerlendirilmiştir.
  final String selectedPackageId;

  /// Seçili sekme; sekme gösterilmiyorsa `null`.
  final String? selectedTabId;

  /// SDK'nın yerleşik metinleri.
  final PaywallSdkStrings sdkStrings;

  final Map<String, String> _variables;
  final String _ctaTemplate;
  final String? _ctaTrialTemplate;

  /// Düzen sağdan solaysa `true`.
  bool get isRtl => textDirection == TextDirection.rtl;

  /// Kimliği verilen seçeneği döndürür; yoksa varsayılan seçeneği döndürür.
  PaywallPackageOption option(String? packageId) {
    for (final PaywallPackageOption o in options) {
      if (o.packageId == packageId) return o;
    }
    return options.firstWhere(
      (PaywallPackageOption o) => o.packageId == defaultPackageId,
    );
  }

  /// Süren sayacın metni (ör. `1 gün 03:12:45`).
  String countdownText(PaywallCountdownState state) =>
      formatCountdown(state.remaining, sdkStrings);

  /// [template] içindeki yer tutucuları [packageId] paketinin (verilmezse
  /// varsayılan paketin) ve özel değişkenlerin değerleriyle doldurur.
  String fill(String template, {String? packageId}) =>
      _fill(template, option(packageId).placeholders, _variables);

  static final RegExp _placeholder = RegExp(
    r'\{\{\s*(?:custom\.([A-Za-z0-9_]+)|([A-Za-z]+))\s*\}\}',
  );

  static String _fill(
    String template,
    Map<String, String> values,
    Map<String, String> variables,
  ) {
    if (!template.contains('{{')) return template;
    bool hasMissing = false;
    // Tek geçiş: değerin içindeki `{{…}}` yeniden açılmaz. Tanımlanmamış ad
    // olduğu gibi bırakılır.
    final String replaced = template.replaceAllMapped(_placeholder, (Match m) {
      final String? custom = m.group(1);
      final String? value = custom == null
          ? values[m.group(2)]
          : variables[custom];
      if (value == null) return m.group(0)!;
      if (value.isNotEmpty) return value;
      hasMissing = true;
      return _missing;
    });
    if (!hasMissing) return replaced;
    // Değeri boş olan yer tutucu, bitişiğindeki ayraçla birlikte kaldırılır ve
    // boşluklar toparlanır; böylece fiyatsız ürünlerde (ör. Test Store)
    // "/ yıl ile devam et" gibi yarım metin kalmaz. Kural JS SDK'sındaki
    // fillPaywallPlaceholders ile aynıdır. İki yanında da ayraç varsa soldaki
    // kalır; yalnız bir yanında varsa o ayraç da gider.
    return replaced
        .replaceAllMapped(_missingBetweenSeparators, (Match m) => m.group(1)!)
        .replaceAll(_missingWithSeparator, ' ')
        .replaceAll(_emptyBrackets, '')
        .replaceAll(_repeatedSpaces, ' ')
        .replaceAll(_edgeSeparators, '');
  }

  /// Boş değerli yer tutucunun geçici işareti; metinlerde bulunmayan bir özel
  /// kullanım karakteridir.
  static const String _missing = '\uE000';
  static const String _separator = r'[/·•|–—\-]';
  static final RegExp _missingBetweenSeparators = RegExp(
    '(\\s*$_separator\\s*)$_missing\\s*$_separator',
  );
  static final RegExp _missingWithSeparator = RegExp(
    '(?:\\s*$_separator\\s*)?$_missing(?:\\s*$_separator)?',
  );
  static final RegExp _emptyBrackets = RegExp(r'\(\s*\)|\[\s*\]');
  static final RegExp _repeatedSpaces = RegExp(r'[ \t]{2,}');
  static final RegExp _edgeSeparators = RegExp(
    '^(?:\\s|$_separator)+|(?:\\s|$_separator)+\$',
  );

  /// Seçili pakete göre CTA metni: pakette ücretsiz deneme varsa ve belge
  /// `trialTextKey` tanımlıyorsa deneme metni, aksi halde standart metin.
  String ctaText(String? packageId) {
    final PaywallPackageOption selected = option(packageId);
    final String? trial = _ctaTrialTemplate;
    final String template =
        selected.hasTrial && trial != null && trial.isNotEmpty
        ? trial
        : _ctaTemplate;
    return fill(template, packageId: selected.packageId);
  }
}
