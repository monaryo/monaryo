import 'package:in_app_purchase_platform_interface/in_app_purchase_platform_interface.dart';

import '../errors.dart';
import 'checkout.dart';
import 'json.dart';
import 'paywall_document.dart';

/// Satış ekranında gösterilecek, mağaza ürünüyle eşleşmiş tek paket.
class Package {
  /// Yeni bir [Package] oluşturur.
  const Package({
    required this.identifier,
    required this.offeringIdentifier,
    required this.platformProductId,
    required this.productDetails,
    this.webProduct,
  });

  /// Paket kimliği (ör. `$annual`, `$monthly` ya da serbest bir kimlik).
  final String identifier;

  /// Paketin ait olduğu teklifin kimliği.
  final String offeringIdentifier;

  /// Monaryo'daki platform ürün kimliği. Google aboneliklerinde
  /// `productId:basePlanId` biçimindedir; web ödemesinde web ürün kimliğidir.
  final String platformProductId;

  /// Mağazadan gelen yerel ürün bilgisi; web ödemesinde [WebProductDetails].
  final ProductDetails productDetails;

  /// Web ödemesi fiyatı (sözleşme 3.11.1); ödeme sağlayıcısı bağlı değilse ya
  /// da ürünün web fiyatı yoksa `null`.
  ///
  /// iOS ve Android'de yalnız bilgidir: satın alma her zaman mağazadan yapılır.
  final WebProduct? webProduct;

  /// Mağazanın yerelleştirilmiş fiyat metni (ör. `₺399,99`).
  String get price => productDetails.price;

  /// Mağaza ürün kimliği (Google'da taban plan kimliği içermez).
  String get storeProductId => productDetails.id;

  /// Paket Test Store ürünü taşıyorsa (`useTestStore: true`) `true`; bu
  /// ürünlerin fiyatı yoktur.
  bool get isTestStoreProduct => productDetails is TestStoreProductDetails;
}

/// Test Store ürünü (sözleşme 3.9): gerçek mağazaya sorulmadan teklif
/// yanıtından üretilir ve fiyat taşımaz.
///
/// [price] boş metin, [rawPrice] `0`, [currencyCode] boştur; fiyatın yokluğu
/// [hasPrice] ile açıkça bildirilir. Başlık ürün kimliğidir.
class TestStoreProductDetails extends ProductDetails {
  /// Yeni bir Test Store ürünü oluşturur.
  TestStoreProductDetails({required super.id, this.subscriptionPeriod})
    : super(
        title: id,
        description: '',
        price: '',
        rawPrice: 0,
        currencyCode: '',
      );

  /// Abonelik dönemi (ISO 8601, ör. `P1Y`); paket kimliğinden türetilir,
  /// tek seferlik ya da özel paketlerde `null`.
  final String? subscriptionPeriod;

  /// Test Store ürünlerinin fiyatı yoktur.
  bool get hasPrice => false;

  /// Hazır paket kimliğinden Test Store abonelik dönemi; diğer paketlerde
  /// `null` (sunucu varsayılanı kullanılır).
  static String? periodForPackage(String packageIdentifier) =>
      switch (packageIdentifier) {
        r'$annual' => 'P1Y',
        r'$six_month' => 'P6M',
        r'$three_month' => 'P3M',
        r'$two_month' => 'P2M',
        r'$monthly' => 'P1M',
        r'$weekly' => 'P1W',
        _ => null,
      };

  /// Test Store ürün kimliği: önce [preferredStore] mağazasının kimliği,
  /// yoksa diğeri; Google kimliğinde `:` sonrası (temel plan) atılır.
  static String? productIdFor(
    Map<String, String> platformProductIds, {
    required String preferredStore,
  }) {
    String? normalize(String? id) {
      if (id == null || id.isEmpty) return null;
      final int separator = id.indexOf(':');
      return separator > 0 ? id.substring(0, separator) : id;
    }

    final String other = preferredStore == 'apple' ? 'google' : 'apple';
    return normalize(platformProductIds[preferredStore]) ??
        normalize(platformProductIds[other]);
  }
}

/// Bir paket grubu (teklif).
class Offering {
  /// Yeni bir [Offering] oluşturur.
  const Offering({
    required this.identifier,
    required this.description,
    required this.metadata,
    required this.availablePackages,
    this.paywall,
  });

  /// Teklif kimliği.
  final String identifier;

  /// Teklif açıklaması.
  final String description;

  /// Panelde tanımlanan serbest meta veriler.
  final Map<String, dynamic> metadata;

  /// Mağazada bulunan (web ödemesinde web fiyatı olan) paketler; diğerleri
  /// atlanmıştır.
  final List<Package> availablePackages;

  /// Teklife bağlı yayınlanmış paywall; yoksa `null`.
  final OfferingPaywall? paywall;

  /// Aynı teklifin [paywall] ile kopyası.
  Offering _withPaywall(OfferingPaywall? paywall) => Offering(
    identifier: identifier,
    description: description,
    metadata: metadata,
    availablePackages: availablePackages,
    paywall: paywall,
  );

  /// Kimliği verilen paketi döndürür; yoksa `null`.
  Package? package(String identifier) {
    for (final Package p in availablePackages) {
      if (p.identifier == identifier) return p;
    }
    return null;
  }

  /// `$annual` paketi.
  Package? get annual => package(r'$annual');

  /// `$six_month` paketi.
  Package? get sixMonth => package(r'$six_month');

  /// `$three_month` paketi.
  Package? get threeMonth => package(r'$three_month');

  /// `$two_month` paketi.
  Package? get twoMonth => package(r'$two_month');

  /// `$monthly` paketi.
  Package? get monthly => package(r'$monthly');

  /// `$weekly` paketi.
  Package? get weekly => package(r'$weekly');

  /// `$lifetime` paketi.
  Package? get lifetime => package(r'$lifetime');
}

/// [offering] paketlerini [paywall] ekranında gösteren kopya: geri sayım bitince
/// geçilen teklifte olaylar ekranın paywall'uyla gönderilir.
Offering offeringShownBy(OfferingPaywall paywall, Offering offering) =>
    offering._withPaywall(paywall);

/// Paywall belgelerinin başvurduğu öteki teklifleri (geri sayım bitişi, çıkış
/// teklifi) bağlar. Bağlanan teklifler paywall'sız kopyadır; nesne ağacında
/// döngü oluşmaz.
Map<String, Offering> linkPaywallOfferings(
  List<RawOffering> raw,
  Map<String, Offering> all,
) {
  Offering? bare(String identifier) {
    final Offering? source = all[identifier];
    if (source == null || source.availablePackages.isEmpty) return null;
    return source._withPaywall(null);
  }

  OfferingPaywall linked(
    OfferingPaywall paywall,
    String ownId, {
    PaywallExitOffer? exitOffer,
  }) {
    final String? id = paywall.document?.countdown?.offeringId;
    final Offering? target = id == null || id == ownId ? null : bare(id);
    if (target == null && exitOffer == null) return paywall;
    return paywall._linked(
      linkedOfferings: <String, Offering>{?id: ?target},
      exitOffer: exitOffer,
    );
  }

  PaywallExitOffer? exitOf(OfferingPaywall paywall, RawExitOffer? exit) {
    final Offering? target = exit == null ? null : bare(exit.offeringId);
    if (exit == null || target == null) return null;
    final RawPaywall? separate = exit.paywall;
    final OfferingPaywall own = separate == null
        ? paywall
        : OfferingPaywall.fromRaw(separate);
    if (own.document == null) return null;
    return PaywallExitOffer(
      offering: target._withPaywall(
        linked(own._asExitScreen(paywall.placement), target.identifier),
      ),
      frequency: exit.frequency,
    );
  }

  return <String, Offering>{
    ...all,
    for (final RawOffering o in raw)
      if (all[o.identifier] case final Offering offering)
        if (offering.paywall case final OfferingPaywall paywall
            when paywall.document != null)
          o.identifier: offering._withPaywall(
            linked(
              paywall,
              offering.identifier,
              exitOffer: exitOf(paywall, o.paywall?.exitOffer),
            ),
          ),
  };
}

/// Uygulamanın tüm teklifleri.
class Offerings {
  /// Yeni bir [Offerings] oluşturur.
  const Offerings({
    required this.currentOfferingId,
    required this.all,
    this.experiment,
    this.webCheckoutInApp,
  });

  /// Uygulamadan web ödemesi ayarı (sözleşme 3.11.7); sunucu göndermediyse
  /// `null` (kapalı sayılır).
  final WebCheckoutInApp? webCheckoutInApp;

  /// Aynı tekliflerin [webCheckoutInApp] ile kopyası.
  Offerings withWebCheckout(WebCheckoutInApp? inApp) => Offerings(
    currentOfferingId: currentOfferingId,
    all: all,
    experiment: experiment,
    webCheckoutInApp: inApp,
  );

  /// Panelde "geçerli" olarak işaretlenen teklifin kimliği.
  final String? currentOfferingId;

  /// Kimliğe göre tüm teklifler.
  final Map<String, Offering> all;

  /// Abone bir deneye atanmışsa deney bilgisi; aksi halde `null`.
  final OfferingsExperiment? experiment;

  /// Geçerli teklif; tanımlı değilse `null`.
  Offering? get current =>
      currentOfferingId == null ? null : all[currentOfferingId];
}

/// Uygulamadan web ödemesi ayarı (sözleşme 3.11.7). Geliştirici konsolda açar
/// ve mağaza ülkelerini seçer; liste boşsa her ülkede açıktır. Mağaza
/// kurallarına uyum kararı geliştiricinindir.
class WebCheckoutInApp {
  /// Yeni bir [WebCheckoutInApp] oluşturur.
  const WebCheckoutInApp({required this.enabled, required this.countries});

  /// `webCheckout` nesnesinden çözer; yoksa ya da bozuksa `null`.
  static WebCheckoutInApp? tryParse(Object? webCheckout) {
    if (webCheckout is! Map) return null;
    final Object? inApp = webCheckout['inApp'];
    if (inApp is! Map) return null;
    final Object? countries = inApp['countries'];
    return WebCheckoutInApp(
      enabled: inApp['enabled'] == true,
      countries: List<String>.unmodifiable(<String>[
        if (countries is List)
          for (final Object? c in countries)
            if (c is String && c.length == 2) c.toUpperCase(),
      ]),
    );
  }

  /// Açık mı.
  final bool enabled;

  /// İki harfli mağaza ülkeleri (ISO 3166-1 alfa-2).
  final List<String> countries;

  /// Bu mağaza ülkesinde sunulur mu. App Store üç harfli kod verir; [alpha3]
  /// ile iki harfe çevrilir.
  bool allows(String? storeCountry) {
    if (!enabled) return false;
    if (countries.isEmpty) return true;
    final String? code = storeCountry?.trim().toUpperCase();
    if (code == null || code.isEmpty) return false;
    final String? two = code.length == 3 ? alpha3[code] : code;
    return two != null && countries.contains(two);
  }

  /// App Store'un sattığı bölgelerin alfa-3 → alfa-2 karşılığı.
  static final Map<String, String> alpha3 = <String, String>{
    for (final String pair in _pairs.split(' '))
      pair.substring(0, 3): pair.substring(3),
  };

  static const String _pairs =
      'AFGAF ALBAL DZADZ AGOAO AIAAI ATGAG ARGAR ARMAM AUSAU AUTAT AZEAZ BHSBS '
      'BHRBH BRBBB BLRBY BELBE BLZBZ BENBJ BMUBM BTNBT BOLBO BIHBA BWABW BRABR '
      'VGBVG BRNBN BGRBG BFABF KHMKH CMRCM CANCA CPVCV CYMKY TCDTD CHLCL CHNCN '
      'COLCO CODCD COGCG CRICR CIVCI HRVHR CYPCY CZECZ DNKDK DMADM DOMDO ECUEC '
      'EGYEG SLVSV ESTEE SWZSZ FJIFJ FINFI FRAFR GABGA GMBGM GEOGE DEUDE GHAGH '
      'GRCGR GRDGD GTMGT GNBGW GUYGY HNDHN HKGHK HUNHU ISLIS INDIN IDNID IRQIQ '
      'IRLIE ISRIL ITAIT JAMJM JPNJP JORJO KAZKZ KENKE KORKR XKSXK KWTKW KGZKG '
      'LAOLA LVALV LBNLB LBRLR LBYLY LTULT LUXLU MACMO MDGMG MWIMW MYSMY MDVMV '
      'MLIML MLTMT MRTMR MUSMU MEXMX FSMFM MDAMD MNGMN MNEME MSRMS MARMA MOZMZ '
      'MMRMM NAMNA NRUNR NPLNP NLDNL NZLNZ NICNI NERNE NGANG MKDMK NORNO OMNOM '
      'PAKPK PLWPW PANPA PNGPG PRYPY PERPE PHLPH POLPL PRTPT QATQA ROURO RUSRU '
      'RWARW STPST SAUSA SENSN SRBRS SYCSC SLESL SGPSG SVKSK SVNSI SLBSB ZAFZA '
      'ESPES LKALK KNAKN LCALC VCTVC SURSR SWESE CHECH TWNTW TJKTJ TZATZ THATH '
      'TONTO TTOTT TUNTN TURTR TKMTM TCATC UGAUG UKRUA AREAE GBRGB USAUS URYUY '
      'UZBUZ VUTVU VENVE VNMVN YEMYE ZMBZM ZWEZW';
}

/// `/sdk/v1/offerings` yanıtındaki ham paket.
class RawPackage {
  /// Yeni bir [RawPackage] oluşturur.
  const RawPackage({
    required this.identifier,
    required this.platformProductIds,
    this.webProduct,
  });

  /// JSON'dan çözer.
  factory RawPackage.fromJson(Map<String, dynamic> json) => RawPackage(
    identifier: Json.string(json, 'identifier'),
    platformProductIds: Json.stringMap(json, 'platformProductIds'),
    webProduct: switch (json['products']) {
      final Map<Object?, Object?> products => WebProduct.tryParse(
        products['web'],
      ),
      _ => null,
    },
  );

  /// Paket kimliği.
  final String identifier;

  /// Mağaza adına göre ürün kimlikleri (`apple`, `google`, `amazon`).
  final Map<String, String> platformProductIds;

  /// Web ürünü (varsa).
  final WebProduct? webProduct;
}

/// `/sdk/v1/offerings` yanıtındaki ham teklif.
class RawOffering {
  /// Yeni bir [RawOffering] oluşturur.
  const RawOffering({
    required this.identifier,
    required this.description,
    required this.metadata,
    required this.packages,
    this.paywall,
  });

  /// JSON'dan çözer.
  factory RawOffering.fromJson(Map<String, dynamic> json) => RawOffering(
    paywall: RawPaywall.tryParse(json['paywall']),
    identifier: Json.string(json, 'identifier'),
    description: Json.stringOrNull(json, 'description') ?? '',
    metadata: Json.objectOrNull(json, 'metadata') ?? const <String, dynamic>{},
    packages: Json.objectList(
      json,
      'packages',
    ).map(RawPackage.fromJson).toList(),
  );

  /// Teklif kimliği.
  final String identifier;

  /// Açıklama.
  final String description;

  /// Meta veriler.
  final Map<String, dynamic> metadata;

  /// Paketler.
  final List<RawPackage> packages;

  /// Paywall (varsa).
  final RawPaywall? paywall;
}

/// `/sdk/v1/offerings` yanıtının tamamı.
class RawOfferings {
  /// Yeni bir [RawOfferings] oluşturur.
  const RawOfferings({
    required this.currentOfferingId,
    required this.offerings,
    this.experiment,
  });

  /// JSON'dan çözer.
  factory RawOfferings.fromJson(Map<String, dynamic> json) => RawOfferings(
    experiment: OfferingsExperiment.tryParse(json['experiment']),
    currentOfferingId: Json.stringOrNull(json, 'currentOfferingId'),
    offerings: Json.objectList(
      json,
      'offerings',
    ).map(RawOffering.fromJson).toList(),
  );

  /// Geçerli teklif kimliği.
  final String? currentOfferingId;

  /// Teklifler.
  final List<RawOffering> offerings;

  /// Deney bilgisi (varsa).
  final OfferingsExperiment? experiment;
}

/// `/offerings` yanıtındaki üst düzey deney ataması.
class OfferingsExperiment {
  /// Yeni bir [OfferingsExperiment] oluşturur.
  const OfferingsExperiment({required this.id, required this.variant});

  /// Değer geçerli bir deney nesnesiyse çözer; aksi halde `null` döner.
  static OfferingsExperiment? tryParse(Object? value) {
    if (value is! Map) return null;
    final Object? id = value['id'];
    final Object? variant = value['variant'];
    if (id is! String || variant is! String) return null;
    return OfferingsExperiment(id: id, variant: variant);
  }

  /// Deney kimliği.
  final String id;

  /// Atanan varyant.
  final String variant;
}

/// Çıkış teklifinin gösterim sıklığı: uygulama açıldığından beri bir kez ya da
/// bu cihazda [days] günde bir kez.
class PaywallExitOfferFrequency {
  /// Uygulama açık kaldıkça bir kez.
  const PaywallExitOfferFrequency.session() : days = null;

  /// [days] günde bir kez.
  const PaywallExitOfferFrequency.everyDays(int this.days);

  /// Tanınmayan sıklıkta `null` döner: sınır bilinemeyeceğinden ikinci ekran hiç
  /// gösterilmez.
  static PaywallExitOfferFrequency? tryParse(Object? value) {
    if (value is! Map) return null;
    final Object? days = value['days'];
    return switch (value['type']) {
      'session' => const PaywallExitOfferFrequency.session(),
      'days' when days is num && days >= 1 =>
        PaywallExitOfferFrequency.everyDays(days.toInt()),
      _ => null,
    };
  }

  /// İki gösterim arasındaki en az gün; oturum sıklığında `null`.
  final int? days;
}

/// Kullanıcı satın almadan kapatınca gösterilecek ikinci ekran.
class PaywallExitOffer {
  /// Yeni bir [PaywallExitOffer] oluşturur.
  const PaywallExitOffer({required this.offering, required this.frequency});

  /// Gösterilecek teklif; [Offering.paywall] ikinci ekranın belgesini taşır.
  final Offering offering;

  /// Gösterim sıklığı.
  final PaywallExitOfferFrequency frequency;
}

/// `/offerings` yanıtındaki ham çıkış teklifi.
class RawExitOffer {
  /// Yeni bir [RawExitOffer] oluşturur.
  const RawExitOffer({
    required this.offeringId,
    required this.frequency,
    this.paywall,
  });

  /// Değer kullanılabilir bir çıkış teklifiyse çözer; aksi halde `null` döner.
  static RawExitOffer? tryParse(Object? value) {
    if (value is! Map) return null;
    final Object? offeringId = value['offeringId'];
    final PaywallExitOfferFrequency? frequency =
        PaywallExitOfferFrequency.tryParse(value['frequency']);
    final RawPaywall? paywall = RawPaywall.tryParse(value['paywall']);
    if (offeringId is! String ||
        frequency == null ||
        (value['paywall'] != null && paywall == null)) {
      return null;
    }
    return RawExitOffer(
      offeringId: offeringId,
      frequency: frequency,
      paywall: paywall,
    );
  }

  /// Gösterilecek teklif.
  final String offeringId;

  /// Gösterim sıklığı.
  final PaywallExitOfferFrequency frequency;

  /// İkinci ekranın ayrı paywall'u; `null` ise ilk ekranın belgesi kullanılır.
  final RawPaywall? paywall;
}

/// `/offerings` yanıtındaki ham paywall alanı.
class RawPaywall {
  /// Yeni bir [RawPaywall] oluşturur.
  const RawPaywall({
    required this.id,
    required this.version,
    required this.document,
    this.experimentId,
    this.variant,
    this.placement,
    this.exitOffer,
  });

  /// Değer geçerli bir paywall nesnesiyse çözer; aksi halde `null` döner.
  ///
  /// Bozuk bir paywall alanı tekliflerin geri kalanını bozmaz.
  static RawPaywall? tryParse(Object? value) {
    if (value is! Map) return null;
    final Map<String, dynamic> json = value.cast<String, dynamic>();
    final Object? id = json['id'];
    final Object? version = json['version'];
    final Object? document = json['document'];
    if (id is! String || version is! num || document is! Map) return null;
    final Object? experimentId = json['experimentId'];
    final Object? variant = json['variant'];
    final Object? placement = json['placement'];
    return RawPaywall(
      id: id,
      version: version.toInt(),
      document: document.cast<String, dynamic>(),
      experimentId: experimentId is String ? experimentId : null,
      variant: variant is String ? variant : null,
      placement: placement is String && placement.isNotEmpty ? placement : null,
      exitOffer: RawExitOffer.tryParse(json['exitOffer']),
    );
  }

  /// Paywall kimliği.
  final String id;

  /// Yayınlanmış sürüm.
  final int version;

  /// Deney kimliği (abone deneye atandıysa).
  final String? experimentId;

  /// Varyant (abone deneye atandıysa).
  final String? variant;

  /// Paywall'un istendiği yerleşim (varsa).
  final String? placement;

  /// Çıkış teklifi (varsa).
  final RawExitOffer? exitOffer;

  /// Ham paywall belgesi.
  final Map<String, dynamic> document;
}

/// Teklife bağlı, yerel olarak çizilecek paywall.
class OfferingPaywall {
  /// Yeni bir [OfferingPaywall] oluşturur.
  const OfferingPaywall({
    required this.id,
    required this.version,
    required this.rawDocument,
    this.experimentId,
    this.variant,
    this.placement,
    this.document,
    this.documentError,
    this.linkedOfferings = const <String, Offering>{},
    this.exitOffer,
  });

  /// Ham alandan üretir; belgeyi tip güvenli modele çözer.
  ///
  /// Belge çözülemezse (ör. desteklenmeyen şema) [document] `null`,
  /// [documentError] dolu olur; teklif yine kullanılabilir.
  factory OfferingPaywall.fromRaw(RawPaywall raw) {
    PaywallDocument? document;
    MonaryoException? error;
    try {
      document = PaywallDocument.fromJson(raw.document);
    } on MonaryoException catch (e) {
      error = e;
    }
    return OfferingPaywall(
      id: raw.id,
      version: raw.version,
      experimentId: raw.experimentId,
      variant: raw.variant,
      placement: raw.placement,
      rawDocument: raw.document,
      document: document,
      documentError: error,
    );
  }

  /// Paywall kimliği.
  final String id;

  /// Yayınlanmış sürüm.
  final int version;

  /// Deney kimliği (abone deneye atandıysa).
  final String? experimentId;

  /// Varyant (abone deneye atandıysa).
  final String? variant;

  /// Paywall'un istendiği yerleşim (`getOfferings(placement: …)`); sunucu
  /// bildirmediyse `null`.
  final String? placement;

  /// Çözülmüş belge; çözülemediyse `null`.
  final PaywallDocument? document;

  /// Belge çözülemediyse nedeni (`paywall_unsupported_schema`,
  /// `paywall_invalid_document`).
  final MonaryoException? documentError;

  /// Sunucudan gelen ham belge.
  final Map<String, dynamic> rawDocument;

  /// Belgenin geçebileceği teklifler (ör. geri sayım bitince), kimliğe göre.
  /// `getOfferings` doldurur.
  final Map<String, Offering> linkedOfferings;

  /// Kullanıcı satın almadan kapatınca gösterilecek ikinci ekran; yoksa `null`.
  final PaywallExitOffer? exitOffer;

  OfferingPaywall _linked({
    required Map<String, Offering> linkedOfferings,
    PaywallExitOffer? exitOffer,
  }) => OfferingPaywall(
    id: id,
    version: version,
    experimentId: experimentId,
    variant: variant,
    placement: placement,
    rawDocument: rawDocument,
    document: document,
    documentError: documentError,
    linkedOfferings: Map<String, Offering>.unmodifiable(linkedOfferings),
    exitOffer: exitOffer,
  );

  /// Çıkış ekranı deneyin parçası değildir; deney alanları taşınmaz.
  OfferingPaywall _asExitScreen(String? placement) => OfferingPaywall(
    id: id,
    version: version,
    placement: placement,
    rawDocument: rawDocument,
    document: document,
  );

  /// Belge çizilebilir durumdaysa `true`.
  bool get isRenderable => document != null;
}
