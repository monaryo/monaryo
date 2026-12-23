import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:shared_preferences/shared_preferences.dart';

import '../api_client.dart';
import '../customer_center/customer_center_flow.dart';
import '../errors.dart';
import 'flow_events.dart';
import 'purchase_events.dart';
import 'sdk_event.dart';

/// Paywall olay türleri (sözleşme 3.6).
enum PaywallEventType {
  /// Paywall ekranda göründü.
  paywallImpression('paywall_impression'),

  /// Kullanıcı satın almadan kapattı.
  paywallClose('paywall_close'),

  /// CTA ile mağaza satın alma akışı başladı; `packageId` zorunludur.
  purchaseStarted('purchase_started'),

  /// Çıkış anketinde seçenek seçildi; `surveyOption` zorunludur.
  paywallSurveyResponse('paywall_survey_response');

  const PaywallEventType(this.wireName);

  /// API'deki adı.
  final String wireName;

  /// API adından çözer; bilinmeyen adda `null` döner.
  static PaywallEventType? fromWireName(String value) {
    for (final PaywallEventType type in values) {
      if (type.wireName == value) return type;
    }
    return null;
  }
}

/// `POST /sdk/v1/events` ile gönderilen tek paywall olayı.
class PaywallEvent implements SdkEvent {
  /// Yeni bir [PaywallEvent] oluşturur.
  const PaywallEvent({
    required this.id,
    required this.type,
    required this.appUserId,
    required this.occurredAt,
    required this.offeringId,
    required this.paywallId,
    this.paywallVersion,
    this.experimentId,
    this.variant,
    this.packageId,
    this.locale,
    this.placement,
    this.exitOffer = false,
    this.surveyOption,
  });

  /// Kalıcı kuyruktaki JSON'dan çözer; bozuk kayıtta `null` döner.
  static PaywallEvent? tryParse(Object? value) {
    if (value is! Map) return null;
    final Object? id = value['id'];
    final Object? type = value['type'];
    final Object? appUserId = value['appUserId'];
    final Object? occurredAt = value['occurredAt'];
    final Object? offeringId = value['offeringId'];
    final Object? paywallId = value['paywallId'];
    if (id is! String ||
        type is! String ||
        appUserId is! String ||
        occurredAt is! String ||
        offeringId is! String ||
        paywallId is! String) {
      return null;
    }
    final PaywallEventType? eventType = PaywallEventType.fromWireName(type);
    final DateTime? at = DateTime.tryParse(occurredAt);
    if (eventType == null || at == null) return null;
    String? optional(String key) {
      final Object? v = value[key];
      return v is String ? v : null;
    }

    final Object? version = value['paywallVersion'];
    return PaywallEvent(
      id: id,
      type: eventType,
      appUserId: appUserId,
      occurredAt: at.toUtc(),
      offeringId: offeringId,
      paywallId: paywallId,
      paywallVersion: version is num ? version.toInt() : null,
      experimentId: optional('experimentId'),
      variant: optional('variant'),
      packageId: optional('packageId'),
      locale: optional('locale'),
      placement: optional('placement'),
      exitOffer: value['exitOffer'] == true,
      surveyOption: optional('surveyOption'),
    );
  }

  /// İstemcinin ürettiği UUID v4; yeniden denemelerde aynı kalır.
  @override
  final String id;

  /// Olay türü.
  final PaywallEventType type;

  /// Olay anındaki kullanıcı kimliği.
  final String appUserId;

  /// Olay zamanı (UTC).
  @override
  final DateTime occurredAt;

  /// Teklif kimliği.
  final String offeringId;

  /// Paywall kimliği.
  final String paywallId;

  /// Paywall sürümü.
  final int? paywallVersion;

  /// Deney kimliği.
  final String? experimentId;

  /// Varyant.
  final String? variant;

  /// Paket kimliği (`purchase_started` için zorunlu).
  final String? packageId;

  /// Cihazın yerel ayarı (ör. `tr-TR`).
  final String? locale;

  /// Paywall'un gösterildiği yerleşim (placement).
  final String? placement;

  /// Olay çıkış teklifi ekranından geliyorsa `true`.
  final bool exitOffer;

  /// Çıkış anketinde seçilen seçeneğin kimliği; yalnız
  /// [PaywallEventType.paywallSurveyResponse] olayında bulunur.
  final String? surveyOption;

  /// API gövdesindeki biçim.
  @override
  Map<String, Object> toJson() => <String, Object>{
    'id': id,
    'type': type.wireName,
    'appUserId': appUserId,
    'occurredAt': isoSeconds(occurredAt),
    'offeringId': offeringId,
    'paywallId': paywallId,
    'paywallVersion': ?paywallVersion,
    'experimentId': ?experimentId,
    'variant': ?variant,
    'packageId': ?packageId,
    'locale': ?locale,
    'placement': ?placement,
    if (exitOffer) 'exitOffer': true,
    if (type == PaywallEventType.paywallSurveyResponse)
      'surveyOption': ?surveyOption,
  };
}

/// `dart:math` [math.Random.secure] ile RFC 4122 UUID v4 üretir.
String generateUuidV4([math.Random? random]) {
  final math.Random rng = random ?? _secureRandom;
  final List<int> bytes = List<int>.generate(16, (_) => rng.nextInt(256));
  bytes[6] = (bytes[6] & 0x0F) | 0x40; // sürüm 4
  bytes[8] = (bytes[8] & 0x3F) | 0x80; // RFC 4122 varyantı
  final String hex = bytes
      .map((int b) => b.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

final math.Random _secureRandom = math.Random.secure();

/// Paywall, satın alma denemesi, akış ve müşteri merkezi olaylarını cihazda kalıcı
/// kuyrukta tutan
/// ve sunucuya gönderen kuyruk.
///
/// * Kuyruk en çok [maxQueueSize] olay tutar; aşılırsa en eski olay düşer.
/// * Başarılı (`2xx`) gönderimde olaylar silinir.
/// * `429` dışındaki `4xx` yanıtlarda istek kalıcı olarak geçersiz sayılır ve
///   olaylar düşürülür.
/// * Ağ hatası, `429` ve `5xx` yanıtlarında olaylar kuyrukta kalır ve bir
///   sonraki gönderimde aynı `id` ile yeniden denenir.
class PaywallEventQueue {
  /// Yeni bir [PaywallEventQueue] oluşturur.
  PaywallEventQueue({
    required MonaryoApiClient api,
    required SharedPreferences prefs,
    required DateTime Function() clock,
    void Function(String message, [Object? error])? log,
  }) : _api = api,
       _prefs = prefs,
       _clock = clock,
       _log = log ?? _noLog;

  /// Kuyruktaki en çok olay sayısı.
  static const int maxQueueSize = 100;

  /// İstek başına en çok olay sayısı.
  static const int maxBatchSize = 50;

  /// Sunucunun kabul ettiği en eski olay yaşı.
  static const Duration maxEventAge = Duration(days: 30);

  /// Kalıcı depolama anahtarı.
  static const String storageKey = 'monaryo.paywallEvents';

  static const String _path = '/sdk/v1/events';

  final MonaryoApiClient _api;
  final SharedPreferences _prefs;
  final DateTime Function() _clock;
  final void Function(String message, [Object? error]) _log;

  Future<void>? _flushing;
  bool _flushAgain = false;

  static void _noLog(String message, [Object? error]) {}

  /// Kuyruktaki paywall olayları (en eskiden yeniye).
  List<PaywallEvent> get pending => _load().whereType<PaywallEvent>().toList();

  /// Kuyruktaki akış olayları (en eskiden yeniye).
  List<FlowEvent> get pendingFlowEvents =>
      _load().whereType<FlowEvent>().toList();

  /// Kuyruktaki satın alma denemesi olayları (en eskiden yeniye).
  List<PurchaseEvent> get pendingPurchaseEvents =>
      _load().whereType<PurchaseEvent>().toList();

  /// Olayı kalıcı kuyruğa ekler ve arka planda gönderimi başlatır.
  Future<void> enqueue(SdkEvent event) async {
    final List<SdkEvent> queue = _load()..add(event);
    while (queue.length > maxQueueSize) {
      queue.removeAt(0);
    }
    await _save(queue);
    unawaited(flush());
  }

  /// Kuyruktaki olayları gönderir. Süren bir gönderim varsa o bitince bir
  /// tur daha çalışır; dönen [Future] tüm turlar bitince tamamlanır.
  Future<void> flush() {
    final Future<void>? running = _flushing;
    if (running != null) {
      _flushAgain = true;
      return running;
    }
    final Future<void> future = _flushLoop();
    _flushing = future;
    return future.whenComplete(() => _flushing = null);
  }

  Future<void> _flushLoop() async {
    do {
      _flushAgain = false;
      await _sendAll();
    } while (_flushAgain);
  }

  Future<void> _sendAll() async {
    while (true) {
      final List<SdkEvent> queue = _load();
      final DateTime oldest = _clock().subtract(maxEventAge);
      final List<SdkEvent> fresh = queue
          .where((SdkEvent e) => e.occurredAt.isAfter(oldest))
          .toList();
      if (fresh.length != queue.length) {
        _log('${queue.length - fresh.length} eski olay düşürüldü');
        await _save(fresh);
      }
      if (fresh.isEmpty) return;

      final List<SdkEvent> batch = fresh.take(maxBatchSize).toList();
      final Set<String> ids = batch.map((SdkEvent e) => e.id).toSet();
      try {
        await _api.post(_path, <String, dynamic>{
          'events': batch.map((SdkEvent e) => e.toJson()).toList(),
        });
        await _remove(ids);
      } on MonaryoException catch (e) {
        final int? status = e.status;
        if (status != null && status >= 400 && status < 500 && status != 429) {
          _log('Olaylar sunucu tarafından reddedildi; düşürüldü', e);
          await _remove(ids);
          continue;
        }
        _log('Olaylar gönderilemedi; daha sonra denenecek', e);
        return;
      }
    }
  }

  List<SdkEvent> _load() {
    final String? raw = _prefs.getString(storageKey);
    if (raw == null) return <SdkEvent>[];
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is! List) return <SdkEvent>[];
      return <SdkEvent>[
        for (final Object? item in decoded)
          ?PaywallEvent.tryParse(item) ??
              PurchaseEvent.tryParse(item) ??
              FlowEvent.tryParse(item) ??
              CustomerCenterEvent.tryParse(item),
      ];
    } on FormatException catch (e) {
      _log('Bozuk olay kuyruğu yok sayıldı', e);
      return <SdkEvent>[];
    }
  }

  Future<void> _save(List<SdkEvent> queue) async {
    if (queue.isEmpty) {
      await _prefs.remove(storageKey);
      return;
    }
    await _prefs.setString(
      storageKey,
      jsonEncode(queue.map((SdkEvent e) => e.toJson()).toList()),
    );
  }

  Future<void> _remove(Set<String> ids) =>
      _save(_load().where((SdkEvent e) => !ids.contains(e.id)).toList());
}
