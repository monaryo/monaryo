import 'dart:ui' show Color;

import '../errors.dart';
import '../logging.dart';
import 'json.dart';
import 'offerings.dart' show PaywallExitOfferFrequency;

/// Paywall paletindeki renkler (`theme.light` / `theme.dark`).
class PaywallPalette {
  /// Yeni bir [PaywallPalette] oluşturur.
  const PaywallPalette({
    required this.background,
    required this.surface,
    required this.text,
    required this.secondaryText,
    required this.accent,
    required this.onAccent,
    required this.border,
  });

  /// JSON'dan çözer.
  factory PaywallPalette.fromJson(Map<String, dynamic> json) => PaywallPalette(
    background: _color(json, 'background'),
    surface: _color(json, 'surface'),
    text: _color(json, 'text'),
    secondaryText: _color(json, 'secondaryText'),
    accent: _color(json, 'accent'),
    onAccent: _color(json, 'onAccent'),
    border: _color(json, 'border'),
  );

  /// Ekran arka planı.
  final Color background;

  /// Paket kartları gibi yüzeyler.
  final Color surface;

  /// Ana metin rengi.
  final Color text;

  /// İkincil metin rengi.
  final Color secondaryText;

  /// Vurgu (CTA, seçili paket) rengi.
  final Color accent;

  /// Vurgu üzerindeki metin rengi.
  final Color onAccent;

  /// Kenarlık rengi.
  final Color border;

  static final RegExp _hex = RegExp(r'^#([0-9A-Fa-f]{6})([0-9A-Fa-f]{2})?$');

  /// `#RRGGBB` ya da `#RRGGBBAA` biçimindeki rengi çözer.
  static Color parseHex(String value) {
    final RegExpMatch? match = _hex.firstMatch(value);
    if (match == null) {
      throw MonaryoException(
        code: MonaryoErrorCode.paywallInvalidDocument,
        message: '`$value` geçerli bir renk değil (#RRGGBB[AA]).',
      );
    }
    final int rgb = int.parse(match.group(1)!, radix: 16);
    final int alpha = match.group(2) == null
        ? 0xFF
        : int.parse(match.group(2)!, radix: 16);
    return Color((alpha << 24) | rgb);
  }

  static Color _color(Map<String, dynamic> json, String field) =>
      parseHex(Json.string(json, field));
}

/// Paywall teması.
class PaywallTheme {
  /// Yeni bir [PaywallTheme] oluşturur.
  const PaywallTheme({
    required this.light,
    required this.dark,
    this.cornerRadius = 12,
  });

  /// JSON'dan çözer.
  factory PaywallTheme.fromJson(Map<String, dynamic> json) => PaywallTheme(
    light: PaywallPalette.fromJson(Json.object(json, 'light')),
    dark: PaywallPalette.fromJson(Json.object(json, 'dark')),
    cornerRadius: (Json.intOrNull(json, 'cornerRadius') ?? 12).clamp(0, 32),
  );

  /// Açık tema paleti.
  final PaywallPalette light;

  /// Koyu tema paleti.
  final PaywallPalette dark;

  /// Köşe yarıçapı (0–32).
  final int cornerRadius;
}

/// Görselin kutuya yerleşimi.
enum PaywallImageFit {
  /// Kutuyu doldurur, taşan kısım kırpılır.
  cover,

  /// Görselin tamamı kutuya sığdırılır.
  contain,
}

/// Paket listesinin görünümü.
enum PaywallPackagesStyle {
  /// Alt alta satırlar.
  list,

  /// Yan yana kartlar.
  cards,
}

/// Özellik listesindeki simgeler.
enum PaywallFeatureIcon {
  /// Onay işareti.
  check,

  /// Yıldız.
  star,

  /// Parıltı.
  sparkle,

  /// Kilit.
  lock,

  /// Şimşek.
  bolt,

  /// Kalp.
  heart,

  /// Hediye.
  gift,

  /// Kalkan.
  shield,

  /// Bulut.
  cloud,

  /// Sonsuzluk.
  infinity;

  /// Adından çözer; bilinmeyen değerde [check] döner.
  static PaywallFeatureIcon parse(String value) {
    for (final PaywallFeatureIcon icon in values) {
      if (icon.name == value) return icon;
    }
    return check;
  }
}

/// Görünürlük koşulu. [field] ve [operator] bilinen değerlerle sınırlı değildir:
/// SDK'nın tanımadığı bir alan ya da işleç sağlanmamış sayılır.
class PaywallCondition {
  /// Yeni bir [PaywallCondition] oluşturur.
  const PaywallCondition({
    required this.field,
    required this.operator,
    required this.values,
    this.name,
  });

  /// JSON'dan çözer.
  factory PaywallCondition.fromJson(Map<String, dynamic> json) =>
      PaywallCondition(
        field: Json.string(json, 'field'),
        operator: Json.string(json, 'operator'),
        values: PaywallComponent._stringList(json, 'values'),
        name: Json.stringOrNull(json, 'name'),
      );

  /// Karşılaştırılan bilgi: `trial`, `package`, `tab`, `platform`, `language`,
  /// `country`, `countdown` ya da `variable`.
  final String field;

  /// `in` ya da `not_in`.
  final String operator;

  /// Karşılaştırılan değerler; büyük/küçük harf ayrımı yapılmaz.
  final List<String> values;

  /// Yalnız [field] `variable` iken: özel değişkenin adı.
  final String? name;
}

/// Bileşenin görünme koşulu.
class PaywallVisibility {
  /// Yeni bir [PaywallVisibility] oluşturur.
  const PaywallVisibility({required this.conditions, this.matchAny = false});

  /// JSON'dan çözer.
  factory PaywallVisibility.fromJson(Map<String, dynamic> json) {
    final List<PaywallCondition> conditions = Json.objectList(
      json,
      'conditions',
    ).map(PaywallCondition.fromJson).toList(growable: false);
    if (conditions.isEmpty) {
      throw const MonaryoException(
        code: MonaryoErrorCode.paywallInvalidDocument,
        message: '`conditions` alanı en az bir koşul içermeliydi.',
      );
    }
    return PaywallVisibility(
      conditions: conditions,
      matchAny: Json.stringOrNull(json, 'match') == 'any',
    );
  }

  /// Koşullar.
  final List<PaywallCondition> conditions;

  /// `true` ise koşullardan birinin, değilse hepsinin sağlanması gerekir.
  final bool matchAny;
}

/// Geri sayım bitince ne olacağı.
enum PaywallCountdownEnd {
  /// Sayaç gizlenir.
  hide,

  /// Sayacın yerine bitiş metni yazılır.
  text,

  /// Paketler ve satın alma belgenin gösterdiği teklife geçer.
  offering,
}

/// Paywall bileşeni; `type` alanına göre alt sınıflara ayrılır.
sealed class PaywallComponent {
  const PaywallComponent({this.visibleWhen});

  /// Görünme koşulu; `null` ise bileşen her zaman görünür. Paket, satın alma,
  /// yasal ve sekme bileşenlerinde kullanılmaz.
  final PaywallVisibility? visibleWhen;

  static const Set<String> _neverConditional = <String>{
    'packages',
    'cta',
    'legal',
    'tabs',
  };

  /// JSON'dan çözer. Bilinmeyen bileşen türünde, geçersiz geri sayım, video,
  /// karusel ve sekme bileşeninde ve çözülemeyen koşulda `null` döner; paywall'un
  /// geri kalanı çizilir.
  static PaywallComponent? fromJson(Map<String, dynamic> json) {
    final String type = Json.string(json, 'type');
    PaywallVisibility? visibleWhen;
    if (json['visibleWhen'] != null && !_neverConditional.contains(type)) {
      visibleWhen = _skipInvalid(
        type,
        () => PaywallVisibility.fromJson(Json.object(json, 'visibleWhen')),
      );
      if (visibleWhen == null) return null;
    }
    return switch (type) {
      'countdown' => _skipInvalid(
        type,
        () => PaywallCountdownComponent._fromJson(json, visibleWhen),
      ),
      'video' => _skipInvalid(
        type,
        () => PaywallVideoComponent._fromJson(json, visibleWhen),
      ),
      'carousel' => _skipInvalid(
        type,
        () => PaywallCarouselComponent._fromJson(json, visibleWhen),
      ),
      'tabs' => _skipInvalid(type, () => PaywallTabsComponent._fromJson(json)),
      'image' => PaywallImageComponent(
        url: Json.string(json, 'url'),
        aspectRatio: _number(json, 'aspectRatio').clamp(0.25, 4.0),
        fit: Json.stringOrNull(json, 'fit') == 'contain'
            ? PaywallImageFit.contain
            : PaywallImageFit.cover,
        altKey: Json.stringOrNull(json, 'altKey'),
        visibleWhen: visibleWhen,
      ),
      'title' => PaywallTitleComponent(
        textKey: Json.string(json, 'textKey'),
        visibleWhen: visibleWhen,
      ),
      'subtitle' => PaywallSubtitleComponent(
        textKey: Json.string(json, 'textKey'),
        visibleWhen: visibleWhen,
      ),
      'text' => PaywallTextComponent(
        textKey: Json.string(json, 'textKey'),
        visibleWhen: visibleWhen,
      ),
      'features' => PaywallFeaturesComponent(
        items: Json.objectList(json, 'items')
            .map(
              (Map<String, dynamic> item) => PaywallFeature(
                icon: PaywallFeatureIcon.parse(
                  Json.stringOrNull(item, 'icon') ?? 'check',
                ),
                titleKey: Json.string(item, 'titleKey'),
                bodyKey: Json.stringOrNull(item, 'bodyKey'),
              ),
            )
            .toList(growable: false),
        visibleWhen: visibleWhen,
      ),
      'packages' => PaywallPackagesComponent(
        packageIds: _stringList(json, 'packageIds'),
        defaultPackageId: Json.string(json, 'defaultPackageId'),
        style: Json.stringOrNull(json, 'style') == 'cards'
            ? PaywallPackagesStyle.cards
            : PaywallPackagesStyle.list,
        showPricePerMonth: Json.boolean(
          json,
          'showPricePerMonth',
          fallback: true,
        ),
        badges: Json.stringMap(json, 'badges'),
      ),
      'cta' => PaywallCtaComponent(
        textKey: Json.string(json, 'textKey'),
        trialTextKey: Json.stringOrNull(json, 'trialTextKey'),
      ),
      'legal' => PaywallLegalComponent(
        termsUrl: Json.string(json, 'termsUrl'),
        privacyUrl: Json.string(json, 'privacyUrl'),
        footnoteKey: Json.stringOrNull(json, 'footnoteKey'),
      ),
      'spacer' => PaywallSpacerComponent(
        size: (Json.intOrNull(json, 'size') ?? 16).clamp(4, 64),
        visibleWhen: visibleWhen,
      ),
      _ => null,
    };
  }

  static T? _skipInvalid<T>(String type, T Function() parse) {
    try {
      return parse();
    } on MonaryoException catch (e) {
      MonaryoLog.warn('Geçersiz `$type` paywall bileşeni atlandı', e);
      return null;
    }
  }

  static Never _invalid(String message) => throw MonaryoException(
    code: MonaryoErrorCode.paywallInvalidDocument,
    message: message,
  );

  static PaywallImageFit _fit(Map<String, dynamic> json) =>
      Json.stringOrNull(json, 'fit') == 'contain'
      ? PaywallImageFit.contain
      : PaywallImageFit.cover;

  static String _httpsUrl(Map<String, dynamic> json, String field) {
    final String value = Json.string(json, field);
    if (Uri.tryParse(value)?.scheme != 'https') {
      _invalid('`$field` alanı https adresi olmalıydı.');
    }
    return value;
  }

  static final RegExp _itemId = RegExp(r'^[a-z][a-z0-9_-]{0,31}$');

  static String _id(Map<String, dynamic> json, String field) {
    final String value = Json.string(json, field);
    if (!_itemId.hasMatch(value)) {
      _invalid('`$field` geçerli bir kimlik değil.');
    }
    return value;
  }

  static double _number(Map<String, dynamic> json, String field) {
    final Object? value = json[field];
    if (value is num) return value.toDouble();
    throw MonaryoException(
      code: MonaryoErrorCode.paywallInvalidDocument,
      message: '`$field` alanı sayı olmalıydı.',
    );
  }

  static List<String> _stringList(Map<String, dynamic> json, String field) {
    final Object? value = json[field];
    if (value is List && value.every((Object? e) => e is String)) {
      return List<String>.unmodifiable(value.cast<String>());
    }
    throw MonaryoException(
      code: MonaryoErrorCode.paywallInvalidDocument,
      message: '`$field` alanı metin dizisi olmalıydı.',
    );
  }
}

/// Görsel bileşeni.
class PaywallImageComponent extends PaywallComponent {
  /// Yeni bir [PaywallImageComponent] oluşturur.
  const PaywallImageComponent({
    required this.url,
    required this.aspectRatio,
    this.fit = PaywallImageFit.cover,
    this.altKey,
    super.visibleWhen,
  });

  /// `https://` görsel adresi.
  final String url;

  /// Genişlik / yükseklik oranı.
  final double aspectRatio;

  /// Yerleşim.
  final PaywallImageFit fit;

  /// Erişilebilirlik etiketinin anahtarı; yoksa görsel dekoratiftir.
  final String? altKey;
}

/// Başlık bileşeni.
class PaywallTitleComponent extends PaywallComponent {
  /// Yeni bir [PaywallTitleComponent] oluşturur.
  const PaywallTitleComponent({required this.textKey, super.visibleWhen});

  /// Metin anahtarı.
  final String textKey;
}

/// Alt başlık bileşeni.
class PaywallSubtitleComponent extends PaywallComponent {
  /// Yeni bir [PaywallSubtitleComponent] oluşturur.
  const PaywallSubtitleComponent({required this.textKey, super.visibleWhen});

  /// Metin anahtarı.
  final String textKey;
}

/// Serbest metin bileşeni.
class PaywallTextComponent extends PaywallComponent {
  /// Yeni bir [PaywallTextComponent] oluşturur.
  const PaywallTextComponent({required this.textKey, super.visibleWhen});

  /// Metin anahtarı.
  final String textKey;
}

/// Özellik listesindeki tek madde.
class PaywallFeature {
  /// Yeni bir [PaywallFeature] oluşturur.
  const PaywallFeature({
    required this.icon,
    required this.titleKey,
    this.bodyKey,
  });

  /// Simge.
  final PaywallFeatureIcon icon;

  /// Başlık metninin anahtarı.
  final String titleKey;

  /// Açıklama metninin anahtarı.
  final String? bodyKey;
}

/// Özellik listesi bileşeni.
class PaywallFeaturesComponent extends PaywallComponent {
  /// Yeni bir [PaywallFeaturesComponent] oluşturur.
  const PaywallFeaturesComponent({required this.items, super.visibleWhen});

  /// Maddeler.
  final List<PaywallFeature> items;
}

/// Paket seçimi bileşeni.
class PaywallPackagesComponent extends PaywallComponent {
  /// Yeni bir [PaywallPackagesComponent] oluşturur.
  const PaywallPackagesComponent({
    required this.packageIds,
    required this.defaultPackageId,
    this.style = PaywallPackagesStyle.list,
    this.showPricePerMonth = true,
    this.badges = const <String, String>{},
  });

  /// Gösterilecek paket kimlikleri (sırasıyla).
  final List<String> packageIds;

  /// Başlangıçta seçili paket.
  final String defaultPackageId;

  /// Görünüm.
  final PaywallPackagesStyle style;

  /// Aylık karşılık gösterilsin mi.
  final bool showPricePerMonth;

  /// Paket kimliği → rozet metninin anahtarı.
  final Map<String, String> badges;
}

/// Satın alma düğmesi bileşeni.
class PaywallCtaComponent extends PaywallComponent {
  /// Yeni bir [PaywallCtaComponent] oluşturur.
  const PaywallCtaComponent({required this.textKey, this.trialTextKey});

  /// Düğme metninin anahtarı.
  final String textKey;

  /// Seçili pakette ücretsiz deneme varsa kullanılan metnin anahtarı.
  final String? trialTextKey;
}

/// Yasal bağlantılar ve geri yükleme bileşeni.
class PaywallLegalComponent extends PaywallComponent {
  /// Yeni bir [PaywallLegalComponent] oluşturur.
  const PaywallLegalComponent({
    required this.termsUrl,
    required this.privacyUrl,
    this.footnoteKey,
  });

  /// Kullanım koşulları adresi.
  final String termsUrl;

  /// Gizlilik politikası adresi.
  final String privacyUrl;

  /// Yasal dipnot metninin anahtarı.
  final String? footnoteKey;
}

/// Boşluk bileşeni.
class PaywallSpacerComponent extends PaywallComponent {
  /// Yeni bir [PaywallSpacerComponent] oluşturur.
  const PaywallSpacerComponent({required this.size, super.visibleWhen});

  /// Mantıksal piksel cinsinden yükseklik (4–64).
  final int size;
}

/// Geri sayım bileşeni. Biten sayaç yeniden başlamaz.
class PaywallCountdownComponent extends PaywallComponent {
  /// Yeni bir [PaywallCountdownComponent] oluşturur: herkes için aynı anda
  /// biten sayaçta [endsAt], cihazdaki ilk gösterimde başlayan sayaçta
  /// [duration] ve [id] verilir.
  const PaywallCountdownComponent({
    this.endsAt,
    this.duration,
    this.id,
    this.labelKey,
    this.onEnd = PaywallCountdownEnd.hide,
    this.endedTextKey,
    this.offeringId,
    super.visibleWhen,
  }) : assert(
         endsAt != null || (duration != null && id != null),
         'endsAt ya da duration ile id verilmeli.',
       );

  factory PaywallCountdownComponent._fromJson(
    Map<String, dynamic> json,
    PaywallVisibility? visibleWhen,
  ) {
    final PaywallCountdownEnd onEnd = switch (Json.string(json, 'onEnd')) {
      'hide' => PaywallCountdownEnd.hide,
      'text' => PaywallCountdownEnd.text,
      'offering' => PaywallCountdownEnd.offering,
      _ => PaywallComponent._invalid('`onEnd` tanınmıyor.'),
    };
    final bool fixed = switch (Json.string(json, 'mode')) {
      'until' => true,
      'duration' => false,
      _ => PaywallComponent._invalid('`mode` tanınmıyor.'),
    };
    final int? seconds = fixed
        ? null
        : Json.intOrNull(json, 'durationSeconds') ??
              PaywallComponent._invalid('`durationSeconds` zorunludur.');
    return PaywallCountdownComponent(
      endsAt: fixed ? Json.date(json, 'endsAt') : null,
      duration: seconds == null
          ? null
          : Duration(seconds: seconds.clamp(60, 2592000)),
      id: fixed ? null : PaywallComponent._id(json, 'id'),
      labelKey: Json.stringOrNull(json, 'labelKey'),
      onEnd: onEnd,
      endedTextKey: onEnd == PaywallCountdownEnd.text
          ? Json.string(json, 'endedTextKey')
          : null,
      offeringId: onEnd == PaywallCountdownEnd.offering
          ? Json.string(json, 'offeringId')
          : null,
      visibleWhen: visibleWhen,
    );
  }

  /// Herkes için aynı olan bitiş anı (UTC); süreli sayaçta `null`.
  final DateTime? endsAt;

  /// Cihazdaki ilk gösterimden başlayan süre; sabit bitişte `null`.
  final Duration? duration;

  /// Süreli sayacın kimliği; başlangıcı bu kimlikle saklanır.
  final String? id;

  /// Sayacın üstündeki metnin anahtarı.
  final String? labelKey;

  /// Süre dolunca ne olacağı.
  final PaywallCountdownEnd onEnd;

  /// [PaywallCountdownEnd.text] için bitiş metninin anahtarı.
  final String? endedTextKey;

  /// [PaywallCountdownEnd.offering] için geçilecek teklif.
  final String? offeringId;
}

/// Video bileşeni.
class PaywallVideoComponent extends PaywallComponent {
  /// Yeni bir [PaywallVideoComponent] oluşturur.
  const PaywallVideoComponent({
    required this.url,
    required this.posterUrl,
    required this.aspectRatio,
    this.fit = PaywallImageFit.cover,
    this.muted = true,
    this.loop = true,
    this.altKey,
    super.visibleWhen,
  });

  factory PaywallVideoComponent._fromJson(
    Map<String, dynamic> json,
    PaywallVisibility? visibleWhen,
  ) => PaywallVideoComponent(
    url: PaywallComponent._httpsUrl(json, 'url'),
    posterUrl: PaywallComponent._httpsUrl(json, 'posterUrl'),
    aspectRatio: PaywallComponent._number(json, 'aspectRatio').clamp(0.25, 4.0),
    fit: PaywallComponent._fit(json),
    muted: Json.boolean(json, 'muted', fallback: true),
    loop: Json.boolean(json, 'loop', fallback: true),
    altKey: Json.stringOrNull(json, 'altKey'),
    visibleWhen: visibleWhen,
  );

  /// `https://` video adresi.
  final String url;

  /// Video başlamadan ya da oynatılamadığında gösterilen görsel.
  final String posterUrl;

  /// Genişlik / yükseklik oranı.
  final double aspectRatio;

  /// Yerleşim.
  final PaywallImageFit fit;

  /// Sessiz video kendiliğinden başlayabilir; sesli videoyu kullanıcı başlatır.
  final bool muted;

  /// Bitince başa sarılsın mı.
  final bool loop;

  /// Erişilebilirlik etiketinin anahtarı.
  final String? altKey;
}

/// Karuselin bir sayfası.
class PaywallCarouselPage {
  /// Yeni bir [PaywallCarouselPage] oluşturur.
  const PaywallCarouselPage({
    this.url,
    this.altKey,
    this.titleKey,
    this.textKey,
  });

  /// `https://` görsel adresi.
  final String? url;

  /// Görselin erişilebilirlik etiketinin anahtarı.
  final String? altKey;

  /// Başlık metninin anahtarı.
  final String? titleKey;

  /// Açıklama metninin anahtarı.
  final String? textKey;
}

/// Yana kaydırılan sayfalar.
class PaywallCarouselComponent extends PaywallComponent {
  /// Yeni bir [PaywallCarouselComponent] oluşturur.
  const PaywallCarouselComponent({
    required this.aspectRatio,
    required this.pages,
    this.fit = PaywallImageFit.cover,
    this.autoAdvance,
    super.visibleWhen,
  });

  factory PaywallCarouselComponent._fromJson(
    Map<String, dynamic> json,
    PaywallVisibility? visibleWhen,
  ) {
    final List<PaywallCarouselPage> pages = Json.objectList(json, 'pages')
        .map(
          (Map<String, dynamic> page) => PaywallCarouselPage(
            url: page['url'] == null
                ? null
                : PaywallComponent._httpsUrl(page, 'url'),
            altKey: Json.stringOrNull(page, 'altKey'),
            titleKey: Json.stringOrNull(page, 'titleKey'),
            textKey: Json.stringOrNull(page, 'textKey'),
          ),
        )
        .toList(growable: false);
    if (pages.length < 2) {
      PaywallComponent._invalid('`pages` en az iki sayfa içermeliydi.');
    }
    final int? seconds = Json.intOrNull(json, 'autoAdvanceSeconds');
    return PaywallCarouselComponent(
      aspectRatio: PaywallComponent._number(
        json,
        'aspectRatio',
      ).clamp(0.25, 4.0),
      pages: pages,
      fit: PaywallComponent._fit(json),
      autoAdvance: seconds == null
          ? null
          : Duration(seconds: seconds.clamp(3, 30)),
      visibleWhen: visibleWhen,
    );
  }

  /// Sayfa görsellerinin genişlik / yükseklik oranı.
  final double aspectRatio;

  /// Sayfalar.
  final List<PaywallCarouselPage> pages;

  /// Görsellerin yerleşimi.
  final PaywallImageFit fit;

  /// Kendiliğinden ilerleme aralığı; `null` ise sayfaları kullanıcı değiştirir.
  final Duration? autoAdvance;
}

/// Plan anahtarının bir sekmesi.
class PaywallTab {
  /// Yeni bir [PaywallTab] oluşturur.
  const PaywallTab({
    required this.id,
    required this.labelKey,
    required this.packageIds,
    this.defaultPackageId,
  });

  /// Sekme kimliği.
  final String id;

  /// Sekme adının anahtarı.
  final String labelKey;

  /// Sekmede gösterilen paketler.
  final List<String> packageIds;

  /// Sekme açılınca seçilen paket; yoksa ilk paket.
  final String? defaultPackageId;
}

/// Plan anahtarı: paket listesi yalnız seçili sekmenin paketlerini gösterir.
class PaywallTabsComponent extends PaywallComponent {
  /// Yeni bir [PaywallTabsComponent] oluşturur.
  const PaywallTabsComponent({required this.tabs, required this.defaultTabId});

  factory PaywallTabsComponent._fromJson(Map<String, dynamic> json) {
    final List<PaywallTab> tabs = Json.objectList(json, 'tabs')
        .map(
          (Map<String, dynamic> tab) => PaywallTab(
            id: PaywallComponent._id(tab, 'id'),
            labelKey: Json.string(tab, 'labelKey'),
            packageIds: PaywallComponent._stringList(tab, 'packageIds'),
            defaultPackageId: Json.stringOrNull(tab, 'defaultPackageId'),
          ),
        )
        .toList(growable: false);
    final String defaultTabId = Json.string(json, 'defaultTabId');
    if (!tabs.any((PaywallTab tab) => tab.id == defaultTabId)) {
      PaywallComponent._invalid('`defaultTabId` sekmelerden biri olmalıydı.');
    }
    return PaywallTabsComponent(tabs: tabs, defaultTabId: defaultTabId);
  }

  /// Sekmeler.
  final List<PaywallTab> tabs;

  /// Başlangıçta seçili sekme.
  final String defaultTabId;
}

/// Çıkış anketindeki tek seçenek.
class PaywallExitSurveyOption {
  /// Yeni bir [PaywallExitSurveyOption] oluşturur.
  const PaywallExitSurveyOption({required this.id, required this.labelKey});

  /// Olayda `surveyOption` olarak gönderilen kimlik.
  final String id;

  /// Seçenek metninin anahtarı.
  final String labelKey;
}

/// Kullanıcı satın almadan kapatınca sorulan "neden?" sorusu (`exitSurvey`).
class PaywallExitSurvey {
  /// Yeni bir [PaywallExitSurvey] oluşturur.
  const PaywallExitSurvey({
    required this.questionKey,
    required this.options,
    this.sampleRate = 100,
    this.frequency,
  });

  static final RegExp _optionId = RegExp(r'^[a-z][a-z0-9_]{0,31}$');

  /// Değer kullanılabilir bir anketse çözer; aksi halde `null` döner. Anket
  /// isteğe bağlı olduğundan bozuk anket belgeyi geçersiz kılmaz, yalnız
  /// sorulmaz. Tanınmayan sıklıkta da sınır bilinemeyeceğinden sorulmaz.
  static PaywallExitSurvey? tryParse(Object? value) {
    if (value is! Map) return null;
    final Object? questionKey = value['questionKey'];
    final Object? rawOptions = value['options'];
    if (questionKey is! String || questionKey.isEmpty || rawOptions is! List) {
      return null;
    }
    final List<PaywallExitSurveyOption> options = <PaywallExitSurveyOption>[];
    final Set<String> ids = <String>{};
    for (final Object? option in rawOptions) {
      if (option case {
        'id': final String id,
        'labelKey': final String labelKey,
      } when _optionId.hasMatch(id) && labelKey.isNotEmpty && ids.add(id)) {
        options.add(PaywallExitSurveyOption(id: id, labelKey: labelKey));
      }
    }
    if (options.length < 2) return null;
    final Object? sampleRate = value['sampleRate'] ?? 100;
    if (sampleRate is! num ||
        sampleRate != sampleRate.roundToDouble() ||
        sampleRate < 1 ||
        sampleRate > 100) {
      return null;
    }
    PaywallExitOfferFrequency? frequency;
    if (value['frequency'] != null) {
      frequency = PaywallExitOfferFrequency.tryParse(value['frequency']);
      if (frequency == null) return null;
    }
    return PaywallExitSurvey(
      questionKey: questionKey,
      options: List<PaywallExitSurveyOption>.unmodifiable(options),
      sampleRate: sampleRate.toInt(),
      frequency: frequency,
    );
  }

  /// Soru metninin anahtarı.
  final String questionKey;

  /// Seçenekler (gösterim sırasıyla).
  final List<PaywallExitSurveyOption> options;

  /// Uygun kapatmaların yüzde kaçında sorulacağı (1–100).
  final int sampleRate;

  /// Gösterim sıklığı; `null` ise her uygun kapatmada sorulur.
  final PaywallExitOfferFrequency? frequency;
}

/// `contracts/paywall-v1.json` şemasına uyan paywall belgesi.
class PaywallDocument {
  /// Yeni bir [PaywallDocument] oluşturur.
  const PaywallDocument({
    required this.schemaVersion,
    required this.defaultLocale,
    required this.strings,
    required this.theme,
    required this.components,
    this.closeButton = true,
    this.variables = const <String, String>{},
    this.exitSurvey,
  });

  /// SDK'nın çizebildiği en yüksek şema sürümü.
  static const int supportedSchemaVersion = 1;

  /// Belgeyi çözer.
  ///
  /// `schemaVersion` [supportedSchemaVersion] değerinden büyükse
  /// `paywall_unsupported_schema`, belge bozuksa `paywall_invalid_document`
  /// koduyla [MonaryoException] fırlatır.
  factory PaywallDocument.fromJson(Map<String, dynamic> json) {
    final Object? version = json['schemaVersion'];
    if (version is! int || version < 1) {
      throw const MonaryoException(
        code: MonaryoErrorCode.paywallInvalidDocument,
        message: '`schemaVersion` pozitif bir tamsayı olmalıydı.',
      );
    }
    if (version > supportedSchemaVersion) {
      throw MonaryoException(
        code: MonaryoErrorCode.paywallUnsupportedSchema,
        message:
            'Paywall şema sürümü $version desteklenmiyor; bu SDK en çok '
            '$supportedSchemaVersion sürümünü çizebilir.',
      );
    }
    try {
      final String defaultLocale = Json.string(json, 'defaultLocale');
      final Map<String, Map<String, String>> strings =
          <String, Map<String, String>>{};
      final Map<String, dynamic> rawStrings = Json.object(json, 'strings');
      for (final String locale in rawStrings.keys) {
        strings[locale] = Map<String, String>.unmodifiable(
          Json.stringMap(rawStrings, locale),
        );
      }
      if (!strings.containsKey(defaultLocale)) {
        throw MonaryoException(
          code: MonaryoErrorCode.paywallInvalidDocument,
          message: '`strings` içinde `$defaultLocale` yerel ayarı yok.',
        );
      }
      final List<PaywallComponent> components = <PaywallComponent>[
        for (final Map<String, dynamic> c in Json.objectList(
          json,
          'components',
        ))
          ?PaywallComponent.fromJson(c),
      ];
      _requireSingle<PaywallPackagesComponent>(components, 'packages');
      _requireSingle<PaywallCtaComponent>(components, 'cta');
      _requireSingle<PaywallLegalComponent>(components, 'legal');
      return PaywallDocument(
        schemaVersion: version,
        defaultLocale: defaultLocale,
        strings: Map<String, Map<String, String>>.unmodifiable(strings),
        theme: PaywallTheme.fromJson(Json.object(json, 'theme')),
        components: List<PaywallComponent>.unmodifiable(components),
        closeButton: Json.boolean(json, 'closeButton', fallback: true),
        variables: _variables(json['variables']),
        exitSurvey: PaywallExitSurvey.tryParse(json['exitSurvey']),
      );
    } on MonaryoException catch (e) {
      if (e.code == MonaryoErrorCode.paywallInvalidDocument) rethrow;
      throw MonaryoException(
        code: MonaryoErrorCode.paywallInvalidDocument,
        message: e.message,
        cause: e,
      );
    }
  }

  static final RegExp _variableName = RegExp(r'^[a-z][A-Za-z0-9_]{0,31}$');

  /// [name] özel değişken adı olabilir mi.
  static bool isVariableName(String name) => _variableName.hasMatch(name);

  /// Adı ya da varsayılanı geçersiz değişken atlanır; metinde yer tutucusu
  /// olduğu gibi kalır.
  static Map<String, String> _variables(Object? value) {
    if (value is! Map) return const <String, String>{};
    return Map<String, String>.unmodifiable(<String, String>{
      for (final MapEntry<Object?, Object?> e in value.entries)
        if (e.value case {
          'defaultKey': final String defaultKey,
        } when isVariableName('${e.key}'))
          '${e.key}': defaultKey,
    });
  }

  static void _requireSingle<T extends PaywallComponent>(
    List<PaywallComponent> components,
    String type,
  ) {
    if (components.whereType<T>().length != 1) {
      throw MonaryoException(
        code: MonaryoErrorCode.paywallInvalidDocument,
        message: 'Belgede tam olarak bir `$type` bileşeni bulunmalı.',
      );
    }
  }

  /// Şema sürümü.
  final int schemaVersion;

  /// Varsayılan yerel ayar.
  final String defaultLocale;

  /// Kapatma düğmesi gösterilsin mi.
  final bool closeButton;

  /// Yerel ayar → (anahtar → metin).
  final Map<String, Map<String, String>> strings;

  /// Tema.
  final PaywallTheme theme;

  /// Bileşenler (çizim sırasıyla).
  final List<PaywallComponent> components;

  /// Özel değişken adı → varsayılan metnin anahtarı. Metinlerde
  /// `{{custom.ad}}` olarak kullanılır.
  final Map<String, String> variables;

  /// Çıkış anketi; belgede yoksa `null`.
  final PaywallExitSurvey? exitSurvey;

  /// Geri sayım bileşeni; yoksa `null`.
  PaywallCountdownComponent? get countdown =>
      components.whereType<PaywallCountdownComponent>().firstOrNull;

  /// Sekme bileşeni; yoksa `null`.
  PaywallTabsComponent? get tabs =>
      components.whereType<PaywallTabsComponent>().firstOrNull;

  /// Paket bileşeni.
  PaywallPackagesComponent get packages =>
      components.whereType<PaywallPackagesComponent>().first;

  /// CTA bileşeni.
  PaywallCtaComponent get cta =>
      components.whereType<PaywallCtaComponent>().first;

  /// Yasal bileşen.
  PaywallLegalComponent get legal =>
      components.whereType<PaywallLegalComponent>().first;
}
