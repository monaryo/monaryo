import 'os_version_stub.dart' if (dart.library.io) 'os_version_io.dart';

/// İşletim sistemi sürümünün `(ana, alt)` bölümü; okunamazsa `null`.
///
/// iOS/macOS'ta `NSProcessInfo.operatingSystemVersionString` biçimi
/// (`Version 17.4 (Build 21E213)`) çözülür.
(int, int)? operatingSystemVersion() =>
    parseOperatingSystemVersion(rawOperatingSystemVersion());

/// Sürüm metnindeki ilk `ana.alt` sayısını çözer.
(int, int)? parseOperatingSystemVersion(String? raw) {
  if (raw == null) return null;
  final RegExpMatch? match = RegExp(r'(\d+)\.(\d+)').firstMatch(raw);
  if (match == null) return null;
  return (int.parse(match.group(1)!), int.parse(match.group(2)!));
}

/// [version], [minimum] sürümünden küçük değilse `true`; sürüm
/// bilinmiyorsa `null`.
bool? isAtLeast((int, int)? version, (int, int) minimum) {
  if (version == null) return null;
  final (int major, int minor) = version;
  final (int minMajor, int minMinor) = minimum;
  return major > minMajor || (major == minMajor && minor >= minMinor);
}
