import 'dart:math' as math;

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../models/offerings.dart';
import '../models/paywall_document.dart';
import 'paywall_sdk_strings.dart';
import 'product_terms.dart';

// Paywall'un widget'tan bağımsız davranışları (contracts/paywall-v1.json):
// geri sayım, koşullu görünürlük, özel değişkenler, çıkış teklifi ve çıkış
// anketi sıklığı.
// Kurallar ve depo anahtarları bütün SDK'larda aynıdır.

/// Eşzamanlı okunan anahtar–değer deposu.
abstract interface class PaywallStateStore {
  /// Kayıtlı değer; yoksa `null`.
  String? read(String key);

  /// Değeri yazar.
  void write(String key, String value);
}

/// SDK yapılandırılmadan çizilen paywall'un (ör. önizleme) deposu.
class _MemoryStateStore implements PaywallStateStore {
  final Map<String, String> _values = <String, String>{};

  @override
  String? read(String key) => _values[key];

  @override
  void write(String key, String value) => _values[key] = value;
}

/// Paywall widget'larının SDK'dan okuduğu durum.
class PaywallRuntime {
  /// Yeni bir [PaywallRuntime] oluşturur.
  const PaywallRuntime({
    required this.store,
    required DateTime Function() clock,
    required this.platform,
    required Map<String, String> Function() readVariables,
    int Function(int max)? nextInt,
  }) : _clock = clock,
       _readVariables = readVariables,
       _nextInt = nextInt;

  /// SDK yapılandırılmadığında kullanılır; hiçbir şey kalıcı değildir.
  static final PaywallRuntime detached = PaywallRuntime(
    store: _MemoryStateStore(),
    clock: DateTime.now,
    platform: null,
    readVariables: () => const <String, String>{},
  );

  /// Uygulama açıldığından beri çıkış teklifi gösterilen paywall'lar.
  static final Set<String> _exitOffersThisSession = <String>{};

  /// Uygulama açıldığından beri çıkış anketi sorulan paywall'lar.
  static final Set<String> _surveysThisSession = <String>{};

  static final math.Random _random = math.Random();

  /// Testlerde çıkış anketi örneklemesinin rastgele sayısını (`0..max-1`)
  /// belirler.
  @visibleForTesting
  static int Function(int max)? debugNextIntOverride;

  /// Sayaç başlangıcının ve çıkış teklifi gösterimlerinin saklandığı depo.
  final PaywallStateStore store;

  /// SDK'nın bildirdiği platform (`X-Monaryo-Platform`).
  final String? platform;

  final DateTime Function() _clock;
  final Map<String, String> Function() _readVariables;
  final int Function(int max)? _nextInt;

  /// `Monaryo.setPaywallVariables` ile verilen değerler.
  Map<String, String> get variables => _readVariables();

  /// Sayacın anlık durumu (bkz. [readCountdown]).
  PaywallCountdownState countdown(
    PaywallCountdownComponent component,
    String paywallId,
  ) => readCountdown(component, paywallId, store, _clock());

  /// [paywallId] için çıkış teklifi şimdi gösterilebilir mi.
  bool canShowExitOffer(PaywallExitOffer exit, String paywallId) =>
      isExitOfferDue(
        exit.frequency,
        paywallId,
        _exitOffersThisSession,
        store,
        _clock(),
      );

  /// Gösterimi sıklık sınırına yazar.
  void markExitOfferShown(String paywallId) =>
      recordExitOffer(paywallId, _exitOffersThisSession, store, _clock());

  /// [paywallId] için çıkış anketinin sıklık sınırı izin veriyor mu (örnekleme
  /// hariç).
  bool isExitSurveyDue(PaywallExitSurvey survey, String paywallId) =>
      isExitSurveyFrequencyDue(
        survey,
        paywallId,
        _surveysThisSession,
        store,
        _clock(),
      );

  /// Örnekleme: bu kapatmanın anketin örneklem oranına girip girmediğini
  /// rastgele belirler.
  bool sampleExitSurvey(PaywallExitSurvey survey) => isInExitSurveySample(
    survey,
    (debugNextIntOverride ?? _nextInt ?? _random.nextInt)(100),
  );

  /// Anketin sorulduğunu sıklık sınırına yazar.
  void markExitSurveyShown(String paywallId) =>
      recordExitSurvey(paywallId, _surveysThisSession, store, _clock());
}

/// Geri sayımın anlık durumu.
class PaywallCountdownState {
  /// Süren sayaç.
  const PaywallCountdownState.running(this.remaining) : ended = false;

  /// Biten sayaç.
  const PaywallCountdownState.ended() : remaining = Duration.zero, ended = true;

  /// [remaining] sıfırdan büyükse süren, değilse biten sayaç.
  factory PaywallCountdownState.fromRemaining(Duration remaining) =>
      remaining > Duration.zero
      ? PaywallCountdownState.running(remaining)
      : const PaywallCountdownState.ended();

  /// Sayacın hiç gösterilmemiş halindeki durumu: süreli sayaç yeni başlamış
  /// sayılır, depoya dokunulmaz.
  factory PaywallCountdownState.initial(
    PaywallCountdownComponent component,
    DateTime now,
  ) => PaywallCountdownState.fromRemaining(
    component.endsAt?.difference(now) ?? component.duration ?? Duration.zero,
  );

  /// Kalan süre.
  final Duration remaining;

  /// Süre doldu mu.
  final bool ended;
}

const String _countdownKey = 'monaryo.paywall.countdown.';
const String _exitKey = 'monaryo.paywall.exit.';
const String _surveyKey = 'monaryo.paywall.survey.';
const String _endedMark = 'ended';

/// Sayacın anlık durumu. Süreli sayacın başlangıcı ilk çağrıda depoya yazılır;
/// bitince "bitti" işareti yazılır ve cihaz saati geri alınsa da belge yeniden
/// yayınlansa da sayaç bir daha başlamaz.
PaywallCountdownState readCountdown(
  PaywallCountdownComponent component,
  String paywallId,
  PaywallStateStore store,
  DateTime now,
) {
  final Duration? duration = component.duration;
  if (component.endsAt != null || duration == null) {
    return PaywallCountdownState.initial(component, now);
  }
  final String key = '$_countdownKey$paywallId.${component.id}';
  final String? stored = store.read(key);
  if (stored == _endedMark) return const PaywallCountdownState.ended();
  final int nowMs = now.millisecondsSinceEpoch;
  int? start = stored == null ? null : int.tryParse(stored);
  if (start == null) {
    start = nowMs;
    store.write(key, '$nowMs');
  }
  // Saat geri alınmışsa geçen süre sıfır sayılır; sayaç tam süreden uzun
  // görünmez.
  final int elapsed = nowMs > start ? nowMs - start : 0;
  final PaywallCountdownState state = PaywallCountdownState.fromRemaining(
    duration - Duration(milliseconds: elapsed),
  );
  if (state.ended) store.write(key, _endedMark);
  return state;
}

/// Çıkış teklifinin sıklık sınırı; gösterim [recordExitOffer] ile yazılır.
bool isExitOfferDue(
  PaywallExitOfferFrequency frequency,
  String paywallId,
  Set<String> session,
  PaywallStateStore store,
  DateTime now,
) {
  if (session.contains(paywallId)) return false;
  final int? days = frequency.days;
  if (days == null) return true;
  final int? last = int.tryParse(store.read('$_exitKey$paywallId') ?? '');
  return last == null ||
      now.millisecondsSinceEpoch - last >= days * Duration.millisecondsPerDay;
}

/// Çıkış teklifinin gösterildiğini kaydeder.
void recordExitOffer(
  String paywallId,
  Set<String> session,
  PaywallStateStore store,
  DateTime now,
) {
  session.add(paywallId);
  store.write('$_exitKey$paywallId', '${now.millisecondsSinceEpoch}');
}

/// Çıkış anketinin sıklık sınırı; gösterim [recordExitSurvey] ile yazılır.
/// Sıklık verilmemişse her uygun kapatmada sorulabilir.
bool isExitSurveyFrequencyDue(
  PaywallExitSurvey survey,
  String paywallId,
  Set<String> session,
  PaywallStateStore store,
  DateTime now,
) {
  final PaywallExitOfferFrequency? frequency = survey.frequency;
  if (frequency == null) return true;
  if (session.contains(paywallId)) return false;
  final int? days = frequency.days;
  if (days == null) return true;
  final int? last = int.tryParse(store.read('$_surveyKey$paywallId') ?? '');
  return last == null ||
      now.millisecondsSinceEpoch - last >= days * Duration.millisecondsPerDay;
}

/// [roll] (`0..99` arası rastgele sayı) anketin örneklemine giriyor mu.
bool isInExitSurveySample(PaywallExitSurvey survey, int roll) =>
    roll < survey.sampleRate;

/// Çıkış anketinin sorulduğunu kaydeder.
void recordExitSurvey(
  String paywallId,
  Set<String> session,
  PaywallStateStore store,
  DateTime now,
) {
  session.add(paywallId);
  store.write('$_surveyKey$paywallId', '${now.millisecondsSinceEpoch}');
}

/// Kalan süre: `1 gün 03:12:45`. Saat bölümü sağdan sola metinde de soldan sağa
/// kalır.
String formatCountdown(Duration remaining, PaywallSdkStrings strings) {
  final int ms = remaining.isNegative ? 0 : remaining.inMilliseconds;
  final int seconds = (ms / 1000).ceil();
  String two(int value) => '$value'.padLeft(2, '0');
  final String clock =
      '\u2066${two(seconds % 86400 ~/ 3600)}:'
      '${two(seconds % 3600 ~/ 60)}:${two(seconds % 60)}\u2069';
  final int days = seconds ~/ 86400;
  if (days == 0) return clock;
  final String dayText = strings.countedPeriod(
    SubscriptionPeriod(days, PeriodUnit.day),
  );
  return '$dayText $clock';
}

const int _maxVariableLength = 200;

// Denetim, satır/paragraf ayracı ve yazı yönü karakterleri: metnin geri
// kalanının görünümünü değiştirebilirler.
final RegExp _unsafeCharacters = RegExp(
  '[\\u0000-\\u001f\\u007f-\\u009f\\u061c\\u200e\\u200f\\u2028-\\u202e'
  '\\u2066-\\u2069]+',
);

/// Uygulamanın verdiği değişkenleri düz metne indirger; adı geçersiz ya da
/// değeri boş olan atlanır.
Map<String, String> sanitizePaywallVariables(Map<String, String> variables) {
  final Map<String, String> result = <String, String>{};
  for (final MapEntry<String, String> e in variables.entries) {
    if (!PaywallDocument.isVariableName(e.key)) continue;
    final String text = e.value.replaceAll(_unsafeCharacters, ' ').trim();
    if (text.isEmpty) continue;
    result[e.key] = String.fromCharCodes(text.runes.take(_maxVariableLength));
  }
  return result;
}

/// Koşulların karşılaştırıldığı değerler; bilinmeyen değer `null`dur.
class PaywallConditionContext {
  /// Yeni bir [PaywallConditionContext] oluşturur.
  const PaywallConditionContext({
    required this.trialEligible,
    required this.packageId,
    required this.variable,
    this.tabId,
    this.platform,
    this.languageTag,
    this.country,
    this.countdownEnded,
  });

  /// Seçili pakette kullanıcıya deneme sunuluyor mu.
  final bool trialEligible;

  /// Seçili paket.
  final String packageId;

  /// Seçili sekme.
  final String? tabId;

  /// Platform.
  final String? platform;

  /// Cihazın dil etiketi (ör. `pt-BR`).
  final String? languageTag;

  /// Ülke (ISO 3166-1 alpha-2).
  final String? country;

  /// Sayaç bitti mi; belgede sayaç yoksa `null`.
  final bool? countdownEnded;

  /// Özel değişkenin değeri.
  final String? Function(String name) variable;
}

bool _holds(PaywallCondition condition, PaywallConditionContext context) {
  final List<String?> actual;
  switch (condition.field) {
    case 'trial':
      actual = <String>[context.trialEligible ? 'eligible' : 'ineligible'];
    case 'package':
      actual = <String>[context.packageId];
    case 'tab':
      actual = <String?>[context.tabId];
    case 'platform':
      actual = <String?>[context.platform];
    case 'language':
      final String? tag = context.languageTag;
      actual = <String?>[tag, tag?.split('-').first];
    case 'country':
      actual = <String?>[context.country];
    case 'countdown':
      actual = <String?>[
        switch (context.countdownEnded) {
          null => null,
          true => 'ended',
          false => 'active',
        },
      ];
    case 'variable':
      final String? name = condition.name;
      actual = <String?>[if (name != null) context.variable(name)];
    default:
      return false;
  }
  final Set<String> known = <String>{
    for (final String? value in actual)
      if (value != null && value.isNotEmpty) value.toLowerCase(),
  };
  final bool matches = condition.values.any(
    (String expected) => known.contains(expected.toLowerCase()),
  );
  return switch (condition.operator) {
    'in' => matches,
    'not_in' => !matches,
    _ => false,
  };
}

/// Bileşenin görünme koşulu sağlanıyor mu; koşul yoksa `true`.
bool isComponentVisible(
  PaywallVisibility? visibility,
  PaywallConditionContext context,
) {
  if (visibility == null) return true;
  bool holds(PaywallCondition condition) => _holds(condition, context);
  return visibility.matchAny
      ? visibility.conditions.any(holds)
      : visibility.conditions.every(holds);
}
