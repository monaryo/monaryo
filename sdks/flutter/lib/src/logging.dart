import 'dart:developer' as developer;

import 'package:flutter/foundation.dart' show visibleForTesting;

/// SDK günlüğünün ayrıntı düzeyi. Seçilen düzey ve daha önemlileri yazılır.
enum MonaryoLogLevel {
  /// Hiçbir şey yazılmaz.
  none,

  /// Yalnız hatalar.
  error,

  /// Hatalar ve uyarılar (varsayılan).
  warn,

  /// Ek olarak bilgi satırları (ör. çevrimdışı önbellek kullanımı).
  info,

  /// Ek olarak ayrıntılı tanı satırları (ör. kuyruğa alınan olaylar).
  debug,
}

/// Günlük satırını yazan işlev.
typedef MonaryoLogWriter =
    void Function(
      MonaryoLogLevel level,
      String message,
      Object? error,
      StackTrace? stackTrace,
    );

/// SDK'nın bütün günlük satırlarının geçtiği tek nokta.
///
/// Satırlar `dart:developer` ile `Monaryo` adıyla yazılır. İletilerde kişisel
/// veri, jeton ya da anahtar bulunmaz.
abstract final class MonaryoLog {
  /// Geçerli düzey.
  static MonaryoLogLevel level = MonaryoLogLevel.warn;

  /// Satırların yazıldığı yer; `null` iken `dart:developer` kullanılır.
  @visibleForTesting
  static MonaryoLogWriter? writer;

  /// [level] düzeyindeki satırlar yazılıyorsa `true`.
  static bool isEnabled(MonaryoLogLevel level) =>
      level != MonaryoLogLevel.none && level.index <= MonaryoLog.level.index;

  /// Hata satırı.
  static void error(String message, [Object? error, StackTrace? stackTrace]) =>
      _write(MonaryoLogLevel.error, message, error, stackTrace);

  /// Uyarı satırı.
  static void warn(String message, [Object? error, StackTrace? stackTrace]) =>
      _write(MonaryoLogLevel.warn, message, error, stackTrace);

  /// Bilgi satırı.
  static void info(String message, [Object? error, StackTrace? stackTrace]) =>
      _write(MonaryoLogLevel.info, message, error, stackTrace);

  /// Ayrıntılı tanı satırı.
  static void debug(String message, [Object? error, StackTrace? stackTrace]) =>
      _write(MonaryoLogLevel.debug, message, error, stackTrace);

  static void _write(
    MonaryoLogLevel level,
    String message,
    Object? error,
    StackTrace? stackTrace,
  ) {
    if (!isEnabled(level)) return;
    final MonaryoLogWriter? custom = writer;
    if (custom != null) {
      custom(level, message, error, stackTrace);
      return;
    }
    developer.log(
      message,
      name: 'Monaryo',
      // `dart:developer` düzeyleri `package:logging` ile aynıdır.
      level: switch (level) {
        MonaryoLogLevel.error => 1000,
        MonaryoLogLevel.warn => 900,
        MonaryoLogLevel.info => 800,
        _ => 500,
      },
      error: error,
      stackTrace: stackTrace,
    );
  }
}
