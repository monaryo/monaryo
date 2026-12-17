import '../errors.dart';
import 'json.dart';
import 'paywall_document.dart';

/// Paywall ya da izin penceresi kapandıktan sonra ne olacağı.
enum FlowThen {
  /// Listedeki sonraki ekran; son ekranda akış tamamlanır.
  next,

  /// Akış tamamlanır.
  complete,

  /// Aynı ekranda kalınır.
  stay;

  static FlowThen _parse(Object? value) => switch (value) {
    'complete' => complete,
    'stay' => stay,
    _ => next,
  };
}

/// Düğme, seçenek ya da atlama eylemi.
sealed class FlowAction {
  const FlowAction();

  /// JSON'dan çözer. Bilinmeyen ya da eksik tanımlı eylemde `null` döner
  /// (ileriye uyum).
  static FlowAction? tryParse(Object? json) {
    if (json is! Map) return null;
    final FlowThen then = FlowThen._parse(json['then']);
    return switch (json['type']) {
      'next' => const FlowNextAction(),
      'goTo' => switch (json['screenId']) {
        final String id => FlowGoToAction(id),
        _ => null,
      },
      'back' => const FlowBackAction(),
      'complete' => const FlowCompleteAction(),
      'close' => const FlowCloseAction(),
      'showPaywall' => switch (json['placement']) {
        final String placement => FlowShowPaywallAction(placement, then: then),
        _ => null,
      },
      'openUrl' => switch (Uri.tryParse('${json['url']}')) {
        final Uri url when url.isScheme('https') && url.host.isNotEmpty =>
          FlowOpenUrlAction(url),
        _ => null,
      },
      'requestNotifications' => FlowRequestNotificationsAction(then: then),
      _ => null,
    };
  }

  /// Eylem kullanıcıyı ekrandan ileri taşıyorsa `true`.
  bool get isForward => switch (this) {
    FlowNextAction() ||
    FlowGoToAction() ||
    FlowCompleteAction() ||
    FlowCloseAction() => true,
    FlowShowPaywallAction(:final FlowThen then) ||
    FlowRequestNotificationsAction(
      :final FlowThen then,
    ) => then != FlowThen.stay,
    FlowBackAction() || FlowOpenUrlAction() => false,
  };

  /// Eylem, ekrandaki zorunlu sorular yanıtlanmadan çalışmıyorsa `true`.
  bool get requiresAnswers => switch (this) {
    FlowNextAction() ||
    FlowGoToAction() ||
    FlowCompleteAction() ||
    FlowShowPaywallAction() ||
    FlowRequestNotificationsAction() => true,
    FlowBackAction() || FlowCloseAction() || FlowOpenUrlAction() => false,
  };
}

/// Listedeki sonraki ekran; son ekranda akışı tamamlar.
class FlowNextAction extends FlowAction {
  /// Yeni bir [FlowNextAction] oluşturur.
  const FlowNextAction();
}

/// Kimliği verilen ekran.
class FlowGoToAction extends FlowAction {
  /// Yeni bir [FlowGoToAction] oluşturur.
  const FlowGoToAction(this.screenId);

  /// Hedef ekranın kimliği.
  final String screenId;
}

/// Geçmişteki önceki ekran; ilk ekranda etkisizdir.
class FlowBackAction extends FlowAction {
  /// Yeni bir [FlowBackAction] oluşturur.
  const FlowBackAction();
}

/// Akışı tamamlar ve kapatır.
class FlowCompleteAction extends FlowAction {
  /// Yeni bir [FlowCompleteAction] oluşturur.
  const FlowCompleteAction();
}

/// Akışı tamamlamadan kapatır.
class FlowCloseAction extends FlowAction {
  /// Yeni bir [FlowCloseAction] oluşturur.
  const FlowCloseAction();
}

/// Yerleşimin paywall'unu akışın üzerinde açar.
class FlowShowPaywallAction extends FlowAction {
  /// Yeni bir [FlowShowPaywallAction] oluşturur.
  const FlowShowPaywallAction(this.placement, {this.then = FlowThen.next});

  /// Konsoldaki yerleşim anahtarı.
  final String placement;

  /// Paywall kapandıktan sonra ne olacağı.
  final FlowThen then;
}

/// `https` bağlantısını açar; ekran değişmez.
class FlowOpenUrlAction extends FlowAction {
  /// Yeni bir [FlowOpenUrlAction] oluşturur.
  const FlowOpenUrlAction(this.url);

  /// Açılacak adres.
  final Uri url;
}

/// Bildirim iznini uygulamanın geri çağrısına bırakır.
class FlowRequestNotificationsAction extends FlowAction {
  /// Yeni bir [FlowRequestNotificationsAction] oluşturur.
  const FlowRequestNotificationsAction({this.then = FlowThen.next});

  /// İzin penceresi kapandıktan sonra ne olacağı.
  final FlowThen then;
}

/// Akış ekranı bileşeni; `type` alanına göre alt sınıflara ayrılır.
sealed class FlowComponent {
  const FlowComponent();

  /// JSON'dan çözer. Bilinmeyen bileşende, eylemi tanınmayan düğmede ve
  /// seçeneği olmayan soruda `null` döner (ileriye uyum).
  static FlowComponent? fromJson(Map<String, dynamic> json) {
    final String type = Json.string(json, 'type');
    switch (type) {
      case 'icon':
        return FlowIconComponent(icon: _icon(json) ?? PaywallFeatureIcon.check);
      case 'image':
        final Object? ratio = json['aspectRatio'];
        return FlowImageComponent(
          url: Json.string(json, 'url'),
          aspectRatio: ratio is num ? ratio.toDouble().clamp(0.25, 4.0) : 1,
          fit: json['fit'] == 'contain'
              ? PaywallImageFit.contain
              : PaywallImageFit.cover,
          altKey: Json.stringOrNull(json, 'altKey'),
        );
      case 'title':
        return FlowTitleComponent(textKey: Json.string(json, 'textKey'));
      case 'subtitle':
        return FlowSubtitleComponent(textKey: Json.string(json, 'textKey'));
      case 'text':
        return FlowTextComponent(textKey: Json.string(json, 'textKey'));
      case 'features':
        return FlowFeaturesComponent(
          items: <PaywallFeature>[
            for (final Map<String, dynamic> item in Json.objectList(
              json,
              'items',
            ))
              PaywallFeature(
                icon: _icon(item) ?? PaywallFeatureIcon.check,
                titleKey: Json.string(item, 'titleKey'),
                bodyKey: Json.stringOrNull(item, 'bodyKey'),
              ),
          ],
        );
      case 'spacer':
        return FlowSpacerComponent(
          size: (Json.intOrNull(json, 'size') ?? 16).clamp(4, 64),
        );
      case 'singleChoice' || 'multiChoice':
        final bool multiple = type == 'multiChoice';
        final List<FlowOption> options = <FlowOption>[
          for (final Map<String, dynamic> item in Json.objectList(
            json,
            'options',
          ))
            FlowOption(
              id: Json.string(item, 'id'),
              textKey: Json.string(item, 'textKey'),
              icon: _icon(item),
              action: multiple ? null : _optionAction(item['action']),
            ),
        ];
        if (options.isEmpty) return null;
        return FlowChoiceComponent(
          id: Json.string(json, 'id'),
          allowsMultiple: multiple,
          titleKey: Json.stringOrNull(json, 'titleKey'),
          isRequired: Json.boolean(json, 'required', fallback: true),
          attributeKey: Json.stringOrNull(json, 'attributeKey'),
          options: List<FlowOption>.unmodifiable(options),
        );
      case 'button':
        final FlowAction? action = FlowAction.tryParse(json['action']);
        if (action == null) return null;
        return FlowButtonComponent(
          textKey: Json.string(json, 'textKey'),
          style: switch (json['style']) {
            'secondary' => FlowButtonStyle.secondary,
            'link' => FlowButtonStyle.link,
            _ => FlowButtonStyle.primary,
          },
          action: action,
        );
      default:
        return null;
    }
  }

  static FlowComponent? _tryParse(Object? json) {
    if (json is! Map) return null;
    try {
      return fromJson(json.cast<String, dynamic>());
    } on MonaryoException {
      // Zorunlu alanı eksik bileşen, tanınmayan bileşen gibi atlanır.
      return null;
    }
  }

  /// Simge yoksa `null`; bilinmeyen simge [PaywallFeatureIcon.check] olur.
  static PaywallFeatureIcon? _icon(Map<String, dynamic> json) =>
      switch (json['icon']) {
        final String name => PaywallFeatureIcon.parse(name),
        _ => null,
      };

  static FlowAction? _optionAction(Object? json) =>
      switch (FlowAction.tryParse(json)) {
        FlowBackAction() || FlowOpenUrlAction() => null,
        final FlowAction? action => action,
      };
}

/// Vurgu renginde büyük, dekoratif simge.
class FlowIconComponent extends FlowComponent {
  /// Yeni bir [FlowIconComponent] oluşturur.
  const FlowIconComponent({required this.icon});

  /// Simge.
  final PaywallFeatureIcon icon;
}

/// Görsel bileşeni.
class FlowImageComponent extends FlowComponent {
  /// Yeni bir [FlowImageComponent] oluşturur.
  const FlowImageComponent({
    required this.url,
    required this.aspectRatio,
    this.fit = PaywallImageFit.cover,
    this.altKey,
  });

  /// Görsel adresi; `https` değilse çizilmez.
  final String url;

  /// Genişlik / yükseklik oranı.
  final double aspectRatio;

  /// Yerleşim.
  final PaywallImageFit fit;

  /// Erişilebilirlik etiketinin anahtarı; yoksa görsel dekoratiftir.
  final String? altKey;
}

/// Başlık bileşeni.
class FlowTitleComponent extends FlowComponent {
  /// Yeni bir [FlowTitleComponent] oluşturur.
  const FlowTitleComponent({required this.textKey});

  /// Metin anahtarı.
  final String textKey;
}

/// Alt başlık bileşeni.
class FlowSubtitleComponent extends FlowComponent {
  /// Yeni bir [FlowSubtitleComponent] oluşturur.
  const FlowSubtitleComponent({required this.textKey});

  /// Metin anahtarı.
  final String textKey;
}

/// Serbest metin bileşeni.
class FlowTextComponent extends FlowComponent {
  /// Yeni bir [FlowTextComponent] oluşturur.
  const FlowTextComponent({required this.textKey});

  /// Metin anahtarı.
  final String textKey;
}

/// Özellik listesi bileşeni.
class FlowFeaturesComponent extends FlowComponent {
  /// Yeni bir [FlowFeaturesComponent] oluşturur.
  const FlowFeaturesComponent({required this.items});

  /// Maddeler.
  final List<PaywallFeature> items;
}

/// Boşluk bileşeni.
class FlowSpacerComponent extends FlowComponent {
  /// Yeni bir [FlowSpacerComponent] oluşturur.
  const FlowSpacerComponent({required this.size});

  /// Mantıksal piksel cinsinden yükseklik (4–64).
  final int size;
}

/// Sorunun tek seçeneği.
class FlowOption {
  /// Yeni bir [FlowOption] oluşturur.
  const FlowOption({
    required this.id,
    required this.textKey,
    this.icon,
    this.action,
  });

  /// Soru içinde tekil kimlik.
  final String id;

  /// Metin anahtarı.
  final String textKey;

  /// Simge.
  final PaywallFeatureIcon? icon;

  /// Seçilince hemen çalışan eylem (yalnız tek seçimli soruda).
  final FlowAction? action;
}

/// Tek ya da çok seçimli soru bileşeni.
class FlowChoiceComponent extends FlowComponent {
  /// Yeni bir [FlowChoiceComponent] oluşturur.
  const FlowChoiceComponent({
    required this.id,
    required this.allowsMultiple,
    required this.options,
    this.titleKey,
    this.isRequired = true,
    this.attributeKey,
  });

  /// Soru kimliği.
  final String id;

  /// Birden çok seçenek seçilebiliyorsa `true` (`multiChoice`).
  final bool allowsMultiple;

  /// Seçenekler.
  final List<FlowOption> options;

  /// Soru metninin anahtarı.
  final String? titleKey;

  /// Yanıtlanmadan ilerlenemiyorsa `true`.
  final bool isRequired;

  /// Yanıtın sunucuda yazıldığı abone özniteliği.
  final String? attributeKey;
}

/// Düğmenin görünümü.
enum FlowButtonStyle {
  /// Vurgu renginde dolu düğme.
  primary,

  /// Kenarlıklı düğme.
  secondary,

  /// Bağlantı görünümünde düğme.
  link,
}

/// Düğme bileşeni.
class FlowButtonComponent extends FlowComponent {
  /// Yeni bir [FlowButtonComponent] oluşturur.
  const FlowButtonComponent({
    required this.textKey,
    required this.action,
    this.style = FlowButtonStyle.primary,
  });

  /// Metin anahtarı.
  final String textKey;

  /// Görünüm.
  final FlowButtonStyle style;

  /// Dokununca çalışan eylem.
  final FlowAction action;
}

/// Ekranın üst köşesindeki atlama düğmesi.
class FlowSkip {
  /// Yeni bir [FlowSkip] oluşturur.
  const FlowSkip({
    required this.action,
    this.textKey = FlowDocument.skipTextKey,
  });

  /// Dokununca çalışan eylem.
  final FlowAction action;

  /// Metin anahtarı.
  final String textKey;

  static FlowSkip? _tryParse(Object? json) {
    if (json is! Map) return null;
    final Object? textKey = json['textKey'];
    return switch (FlowAction.tryParse(json['action'])) {
      final FlowAction action
          when action is FlowNextAction ||
              action is FlowGoToAction ||
              action is FlowCompleteAction ||
              action is FlowCloseAction =>
        FlowSkip(
          action: action,
          textKey: textKey is String ? textKey : FlowDocument.skipTextKey,
        ),
      _ => null,
    };
  }
}

/// Akışın tek ekranı.
class FlowScreen {
  /// Yeni bir [FlowScreen] oluşturur.
  const FlowScreen({required this.id, required this.components, this.skip});

  /// Kimliği olmayan ekranda `null` döner. Bozuk bileşen, tanınmayan bileşen
  /// gibi atlanır (ileriye uyum).
  static FlowScreen? _tryParse(Object? json) {
    if (json is! Map) return null;
    final Object? id = json['id'];
    if (id is! String || id.isEmpty) return null;
    final Object? rawComponents = json['components'];
    return FlowScreen(
      id: id,
      components: List<FlowComponent>.unmodifiable(<FlowComponent>[
        if (rawComponents is List)
          for (final Object? c in rawComponents) ?FlowComponent._tryParse(c),
      ]),
      skip: FlowSkip._tryParse(json['skip']),
    );
  }

  /// Akış içinde tekil kimlik.
  final String id;

  /// Bileşenler (çizim sırasıyla).
  final List<FlowComponent> components;

  /// Atlama düğmesi; yoksa `null`.
  final FlowSkip? skip;

  /// Ekrandaki sorular.
  Iterable<FlowChoiceComponent> get questions =>
      components.whereType<FlowChoiceComponent>();

  /// Üstteki kapatma düğmesi dışında ekrandan ilerlenebiliyorsa `true`.
  bool get hasForwardPath =>
      skip != null ||
      components.any(
        (FlowComponent c) => switch (c) {
          FlowButtonComponent(:final FlowAction action) => action.isForward,
          FlowChoiceComponent(:final List<FlowOption> options) => options.every(
            (FlowOption o) => o.action?.isForward ?? false,
          ),
          _ => false,
        },
      );

  /// İlerleme yolu yoksa sona `next` eylemli bir düğme ekler.
  FlowScreen _withForwardPath() => hasForwardPath
      ? this
      : FlowScreen(
          id: id,
          components: List<FlowComponent>.unmodifiable(<FlowComponent>[
            ...components,
            const FlowButtonComponent(
              textKey: FlowDocument.skipTextKey,
              action: FlowNextAction(),
            ),
          ]),
        );
}

/// `contracts/flow-v1.json` şemasına uyan karşılama akışı belgesi.
class FlowDocument {
  /// Yeni bir [FlowDocument] oluşturur.
  const FlowDocument({
    required this.schemaVersion,
    required this.defaultLocale,
    required this.strings,
    required this.theme,
    required this.screens,
    this.progressBar = true,
    this.backButton = true,
    this.closeButton = true,
  });

  /// Belgeyi çözer.
  ///
  /// Tanınmayan bileşen, eylem, simge ve alanlar hata vermez. `schemaVersion`
  /// [supportedSchemaVersion] değilse `flow_unsupported_schema`, belge bozuksa
  /// ya da çizilebilir ekranı yoksa `flow_invalid_document` koduyla
  /// [MonaryoException] fırlatır.
  factory FlowDocument.fromJson(Map<String, dynamic> json) {
    final Object? version = json['schemaVersion'];
    if (version != supportedSchemaVersion) {
      throw MonaryoException(
        code: MonaryoErrorCode.flowUnsupportedSchema,
        message:
            'Akış şema sürümü $version desteklenmiyor; bu SDK '
            '$supportedSchemaVersion sürümünü çizebilir.',
      );
    }
    try {
      final String defaultLocale = Json.string(json, 'defaultLocale');
      final Map<String, dynamic> rawStrings = Json.object(json, 'strings');
      if (!rawStrings.containsKey(defaultLocale)) {
        throw _invalid('`strings` içinde `$defaultLocale` yerel ayarı yok.');
      }
      final Object? rawScreens = json['screens'];
      final Set<String> seen = <String>{};
      final List<FlowScreen> screens = <FlowScreen>[
        if (rawScreens is List)
          for (final Object? raw in rawScreens)
            // Aynı kimlikli ikinci ekran yok sayılır.
            if (FlowScreen._tryParse(raw) case final FlowScreen s
                when seen.add(s.id))
              s,
      ];
      if (screens.every((FlowScreen s) => s.components.isEmpty)) {
        throw _invalid('Belgede çizilebilir ekran yok.');
      }
      return FlowDocument(
        schemaVersion: supportedSchemaVersion,
        defaultLocale: defaultLocale,
        strings: Map<String, Map<String, String>>.unmodifiable(
          <String, Map<String, String>>{
            for (final String locale in rawStrings.keys)
              locale: Map<String, String>.unmodifiable(
                Json.stringMap(rawStrings, locale),
              ),
          },
        ),
        theme: PaywallTheme.fromJson(Json.object(json, 'theme')),
        screens: List<FlowScreen>.unmodifiable(
          screens.map((FlowScreen s) => s._withForwardPath()),
        ),
        progressBar: Json.boolean(json, 'progressBar', fallback: true),
        backButton: Json.boolean(json, 'backButton', fallback: true),
        closeButton: Json.boolean(json, 'closeButton', fallback: true),
      );
    } on MonaryoException catch (e) {
      if (e.code == MonaryoErrorCode.flowInvalidDocument) rethrow;
      throw _invalid(e.message, e);
    }
  }

  static MonaryoException _invalid(String message, [Object? cause]) =>
      MonaryoException(
        code: MonaryoErrorCode.flowInvalidDocument,
        message: message,
        cause: cause,
      );

  /// SDK'nın çizebildiği şema sürümü.
  static const int supportedSchemaVersion = 1;

  /// Geri düğmesinin metin anahtarı.
  static const String backTextKey = 'flow.back';

  /// Kapatma düğmesinin metin anahtarı.
  static const String closeTextKey = 'flow.close';

  /// Atlama düğmesinin metin anahtarı.
  static const String skipTextKey = 'flow.skip';

  /// Şema sürümü.
  final int schemaVersion;

  /// Varsayılan yerel ayar.
  final String defaultLocale;

  /// Yerel ayar → (anahtar → metin).
  final Map<String, Map<String, String>> strings;

  /// Tema.
  final PaywallTheme theme;

  /// Ekranlar; ilki akışın başlangıcıdır.
  final List<FlowScreen> screens;

  /// İlerleme çubuğu gösterilsin mi.
  final bool progressBar;

  /// Geçmiş varken geri düğmesi gösterilsin mi.
  final bool backButton;

  /// Kapatma düğmesi gösterilsin mi.
  final bool closeButton;
}

/// Uygulamanın ortamında yayında olan karşılama akışı (sözleşme 3.13).
class MonaryoFlow {
  /// Yeni bir [MonaryoFlow] oluşturur.
  const MonaryoFlow({
    required this.id,
    required this.version,
    required this.document,
  });

  /// `GET /sdk/v1/flows/{flowId}` yanıtındaki `flow` nesnesinden çözer.
  factory MonaryoFlow.fromJson(Map<String, dynamic> json) => MonaryoFlow(
    id: Json.string(json, 'id'),
    version:
        Json.intOrNull(json, 'version') ??
        (throw const MonaryoException(
          code: MonaryoErrorCode.unexpectedResponse,
          message: '`version` alanı tamsayı olmalıydı.',
        )),
    document: FlowDocument.fromJson(Json.object(json, 'document')),
  );

  /// Konsoldaki kalıcı kimlik.
  final String id;

  /// Yayındaki sürüm.
  final int version;

  /// Akış belgesi.
  final FlowDocument document;
}

/// Akışın nasıl bittiği.
enum FlowResultStatus {
  /// Kullanıcı akışı tamamladı.
  completed,

  /// Akış tamamlanmadan kapatıldı.
  dismissed,
}

/// Kapanan akışın sonucu.
class FlowResult {
  /// Yeni bir [FlowResult] oluşturur.
  const FlowResult({
    required this.status,
    required this.answers,
    required this.lastScreenId,
  });

  /// Akış tamamlandı mı, kapatıldı mı.
  final FlowResultStatus status;

  /// Soru kimliği → seçilen seçenek kimlikleri (belgedeki sırayla). Yalnız
  /// kullanıcının ilerleyerek gönderdiği yanıtları içerir; atlanan soru yoktur.
  final Map<String, List<String>> answers;

  /// Akış kapandığında görünen ekranın kimliği.
  final String lastScreenId;
}
