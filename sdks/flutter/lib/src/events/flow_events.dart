import 'sdk_event.dart';

/// Karşılama akışı olay türleri (sözleşme 3.13.2).
enum FlowEventType {
  /// Akış ekranda açıldı; gösterim başına bir kez.
  flowViewed('flow_viewed'),

  /// Bir ekran göründü (geri dönüş dahil).
  flowScreenViewed('flow_screen_viewed'),

  /// Kullanıcı yanıtladığı ekrandan ilerledi; soru başına bir olay.
  flowAnswer('flow_answer'),

  /// Akış tamamlandı.
  flowCompleted('flow_completed'),

  /// Akış tamamlanmadan kapatıldı.
  flowDismissed('flow_dismissed');

  const FlowEventType(this.wireName);

  /// API'deki adı.
  final String wireName;

  /// API adından çözer; bilinmeyen adda `null` döner.
  static FlowEventType? fromWireName(String value) {
    for (final FlowEventType type in values) {
      if (type.wireName == value) return type;
    }
    return null;
  }
}

/// `POST /sdk/v1/events` ile gönderilen tek akış olayı.
class FlowEvent implements SdkEvent {
  /// Yeni bir [FlowEvent] oluşturur.
  const FlowEvent({
    required this.id,
    required this.type,
    required this.appUserId,
    required this.occurredAt,
    required this.flowId,
    required this.flowVersion,
    required this.sessionId,
    required this.sequence,
    this.screenId,
    this.questionId,
    this.optionIds,
    this.locale,
  });

  /// Kalıcı kuyruktaki JSON'dan çözer; bozuk kayıtta `null` döner.
  static FlowEvent? tryParse(Object? value) {
    if (value is! Map) return null;
    final Object? id = value['id'];
    final Object? type = value['type'];
    final Object? appUserId = value['appUserId'];
    final Object? occurredAt = value['occurredAt'];
    final Object? flowId = value['flowId'];
    final Object? flowVersion = value['flowVersion'];
    final Object? sessionId = value['sessionId'];
    final Object? sequence = value['sequence'];
    if (id is! String ||
        type is! String ||
        appUserId is! String ||
        occurredAt is! String ||
        flowId is! String ||
        flowVersion is! int ||
        sessionId is! String ||
        sequence is! int) {
      return null;
    }
    final FlowEventType? eventType = FlowEventType.fromWireName(type);
    final DateTime? at = DateTime.tryParse(occurredAt);
    if (eventType == null || at == null) return null;
    String? optional(String key) {
      final Object? v = value[key];
      return v is String ? v : null;
    }

    final Object? optionIds = value['optionIds'];
    return FlowEvent(
      id: id,
      type: eventType,
      appUserId: appUserId,
      occurredAt: at.toUtc(),
      flowId: flowId,
      flowVersion: flowVersion,
      sessionId: sessionId,
      sequence: sequence,
      screenId: optional('screenId'),
      questionId: optional('questionId'),
      optionIds: optionIds is List
          ? optionIds.whereType<String>().toList()
          : null,
      locale: optional('locale'),
    );
  }

  @override
  final String id;

  /// Olay türü.
  final FlowEventType type;

  /// Olay anındaki kullanıcı kimliği.
  final String appUserId;

  @override
  final DateTime occurredAt;

  /// Akış kimliği.
  final String flowId;

  /// Akış sürümü.
  final int flowVersion;

  /// Gösterim başına üretilen UUID v4.
  final String sessionId;

  /// Gösterim içindeki sıra; 0'dan başlar.
  final int sequence;

  /// Ekran kimliği (`flow_viewed` dışında zorunlu).
  final String? screenId;

  /// Soru kimliği (yalnız `flow_answer`).
  final String? questionId;

  /// Seçilen seçenekler (yalnız `flow_answer`); boş liste yanıtın silindiğini
  /// bildirir.
  final List<String>? optionIds;

  /// Cihazın yerel ayarı (ör. `tr-TR`).
  final String? locale;

  @override
  Map<String, Object> toJson() => <String, Object>{
    'id': id,
    'type': type.wireName,
    'appUserId': appUserId,
    'occurredAt': isoSeconds(occurredAt),
    'flowId': flowId,
    'flowVersion': flowVersion,
    'sessionId': sessionId,
    'sequence': sequence,
    'screenId': ?screenId,
    'questionId': ?questionId,
    'optionIds': ?optionIds,
    'locale': ?locale,
  };
}
