/// `POST /sdk/v1/events` kuyruğuna girebilen olay (sözleşme 3.6 ve 3.13.2).
abstract interface class SdkEvent {
  /// İstemcinin ürettiği UUID v4; yeniden denemelerde aynı kalır.
  String get id;

  /// Olay zamanı (UTC).
  DateTime get occurredAt;

  /// API gövdesindeki biçim.
  Map<String, Object> toJson();
}

/// Saniye hassasiyetinde ISO 8601 UTC (`2026-12-12T09:30:00Z`).
String isoSeconds(DateTime value) {
  final String full = value.toUtc().toIso8601String();
  final int dot = full.indexOf('.');
  return dot < 0 ? full : '${full.substring(0, dot)}Z';
}
