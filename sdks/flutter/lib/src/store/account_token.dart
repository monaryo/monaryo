import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Apple `appAccountToken` değeri (sözleşme 7.6): [appUserId] değerinin
/// SHA-256 özetinin ilk 16 baytından üretilen küçük harfli UUID.
///
/// Aynı kimlik her SDK'da ve sunucuda aynı belirteci verir; böylece App Store
/// bildirimi, SDK işlemi bildirmeden önce gelse de aboneyle eşleşir.
String monaryoAppAccountToken(String appUserId) {
  final List<int> bytes = sha256
      .convert(utf8.encode(appUserId))
      .bytes
      .sublist(0, 16);
  bytes[6] = (bytes[6] & 0x0F) | 0x50; // sürüm 5
  bytes[8] = (bytes[8] & 0x3F) | 0x80; // RFC 4122 varyantı
  final String hex = bytes
      .map((int b) => b.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

/// Google Play `obfuscatedAccountId` değeri (sözleşme 7.6): [appUserId]
/// değerinin SHA-256 özeti (64 onaltılık karakter).
String monaryoObfuscatedAccountId(String appUserId) =>
    sha256.convert(utf8.encode(appUserId)).toString();
