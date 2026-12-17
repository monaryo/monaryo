import '../errors.dart';

/// JSON çözümlemede kullanılan küçük, katı yardımcılar.
///
/// Beklenmeyen tipte alanlar [MonaryoException] (`unexpected_response`)
/// olarak raporlanır; böylece bozuk yanıtlar sessizce yutulmaz.
abstract final class Json {
  static Never _fail(String field, String expected) {
    throw MonaryoException(
      code: MonaryoErrorCode.unexpectedResponse,
      message: '`$field` alanı $expected olmalıydı.',
    );
  }

  /// Zorunlu bir nesne alanını okur.
  static Map<String, dynamic> object(Map<String, dynamic> json, String field) {
    final Object? value = json[field];
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return value.cast<String, dynamic>();
    _fail(field, 'nesne');
  }

  /// İsteğe bağlı bir nesne alanını okur.
  static Map<String, dynamic>? objectOrNull(
    Map<String, dynamic> json,
    String field,
  ) {
    if (json[field] == null) return null;
    return object(json, field);
  }

  /// Zorunlu bir dizi alanını okur; alan yoksa boş liste döner.
  static List<Map<String, dynamic>> objectList(
    Map<String, dynamic> json,
    String field,
  ) {
    final Object? value = json[field];
    if (value == null) return const <Map<String, dynamic>>[];
    if (value is! List) _fail(field, 'dizi');
    return value.map((Object? item) {
      if (item is Map<String, dynamic>) return item;
      if (item is Map) return item.cast<String, dynamic>();
      _fail(field, 'nesne dizisi');
    }).toList();
  }

  /// Zorunlu bir metin alanını okur.
  static String string(Map<String, dynamic> json, String field) {
    final Object? value = json[field];
    if (value is String) return value;
    _fail(field, 'metin');
  }

  /// İsteğe bağlı bir metin alanını okur.
  static String? stringOrNull(Map<String, dynamic> json, String field) {
    final Object? value = json[field];
    if (value == null) return null;
    if (value is String) return value;
    _fail(field, 'metin');
  }

  /// İsteğe bağlı bir mantıksal alanı okur; yoksa [fallback] döner.
  static bool boolean(
    Map<String, dynamic> json,
    String field, {
    bool fallback = false,
  }) {
    final Object? value = json[field];
    if (value == null) return fallback;
    if (value is bool) return value;
    _fail(field, 'mantıksal değer');
  }

  /// İsteğe bağlı bir tamsayı alanını okur.
  static int? intOrNull(Map<String, dynamic> json, String field) {
    final Object? value = json[field];
    if (value == null) return null;
    if (value is int) return value;
    if (value is num && value == value.roundToDouble()) return value.toInt();
    _fail(field, 'tamsayı');
  }

  /// Zorunlu bir ISO 8601 zaman alanını okur.
  static DateTime date(Map<String, dynamic> json, String field) {
    final DateTime? value = dateOrNull(json, field);
    if (value == null) _fail(field, 'ISO 8601 zaman');
    return value;
  }

  /// İsteğe bağlı bir ISO 8601 zaman alanını okur.
  static DateTime? dateOrNull(Map<String, dynamic> json, String field) {
    final String? raw = stringOrNull(json, field);
    if (raw == null) return null;
    final DateTime? parsed = DateTime.tryParse(raw);
    if (parsed == null) _fail(field, 'ISO 8601 zaman');
    return parsed.toUtc();
  }

  /// Metin değerli bir haritayı okur; yoksa boş harita döner.
  static Map<String, String> stringMap(
    Map<String, dynamic> json,
    String field,
  ) {
    final Object? value = json[field];
    if (value == null) return const <String, String>{};
    if (value is! Map) _fail(field, 'nesne');
    return value.map(
      (Object? key, Object? item) => MapEntry(key.toString(), '$item'),
    );
  }
}
