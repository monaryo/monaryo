import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart' as cg;
import 'package:shared_preferences/shared_preferences.dart';

import '../errors.dart';

/// İmzalı yanıt doğrulama kipi (sözleşme 3.7.3).
enum EntitlementVerificationMode {
  /// Doğrulama yapılmaz; nonce gönderilmez, sonuç her zaman
  /// [VerificationResult.notRequested] olur.
  disabled,

  /// Varsayılan: sonuç [VerificationResult] olarak bildirilir, güvenilmez
  /// yanıtta da haklar döner.
  informational,

  /// Güvenilmez yanıtta `signature_verification_failed` hatası fırlatılır
  /// ve önbellek güncellenmez.
  enforced,
}

/// Bir yanıtın imza doğrulama sonucu.
enum VerificationResult {
  /// Doğrulama istenmedi (kip `disabled`) ya da sonuç bilinmiyor (eski
  /// önbellek kaydı).
  notRequested,

  /// İmza, nonce ve zaman damgası doğrulandı.
  verified,

  /// İmza eksik, geçersiz, süresi geçmiş ya da anahtar bulunamadı.
  failed;

  /// Önbellekte saklanan addan çözer; tanınmayan değer [notRequested] olur.
  static VerificationResult parse(Object? value) => switch (value) {
    'verified' => VerificationResult.verified,
    'failed' => VerificationResult.failed,
    _ => VerificationResult.notRequested,
  };
}

/// Monaryo yanıt imzalarını (Ed25519, `monaryo-sdk-signature-v1`) doğrular.
///
/// Ed25519 için saf Dart `cryptography` paketi kullanılır (Dart'ta yerleşik
/// Ed25519 yoktur). SHA-256 `crypto` paketiyle hesaplanır.
class ResponseVerifier {
  /// Yeni bir doğrulayıcı oluşturur.
  ///
  /// [embeddedKeys] verilirse yalnız bu anahtarlar kullanılır ve `/keys`
  /// çağrılmaz. Verilmezse [prefs] içindeki kalıcı anahtar önbelleği (TOFU)
  /// ve [fetchKeys] kullanılır.
  ResponseVerifier({
    required this.mode,
    required DateTime Function() clock,
    List<String> embeddedKeys = const <String>[],
    SharedPreferences? prefs,
    math.Random? random,
  }) : _clock = clock,
       _prefs = prefs,
       _random = random ?? math.Random.secure(),
       _embedded = parsePublicKeys(embeddedKeys);

  /// İmza biçiminin sürümü (iletinin ilk satırı).
  static const String signatureVersion = 'monaryo-sdk-signature-v1';

  /// İstek nonce başlığı.
  static const String nonceHeader = 'X-Monaryo-Nonce';

  /// Yanıt imza başlıkları (küçük harf; `http` paketi başlıkları küçük
  /// harfle verir).
  static const String signatureHeader = 'x-monaryo-signature';

  /// İmzalayan anahtarın kimliği.
  static const String keyIdHeader = 'x-monaryo-signature-key-id';

  /// İmza anı (Unix ms).
  static const String timestampHeader = 'x-monaryo-signature-timestamp';

  /// Boş gövdenin SHA-256 özeti.
  static const String emptyBodySha256 =
      'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855';

  /// Saat kayması toleransı.
  static const Duration maxClockSkew = Duration(minutes: 5);

  /// Aynı bilinmeyen anahtar kimliği için `/keys` yeniden okuma aralığı.
  static const Duration keyRefetchInterval = Duration(minutes: 1);

  static const String _keyCachePref = 'monaryo.signingKeys';

  /// Doğrulama kipi.
  final EntitlementVerificationMode mode;

  final DateTime Function() _clock;
  final SharedPreferences? _prefs;
  final math.Random _random;
  final Map<String, List<int>> _embedded;
  final Map<String, DateTime> _lastFetchByKeyId = <String, DateTime>{};
  final cg.Ed25519 _ed25519 = cg.Ed25519();

  /// Doğrulama devre dışıysa `false`.
  bool get isEnabled => mode != EntitlementVerificationMode.disabled;

  /// Uygulamaya gömülü anahtar verildiyse `true`.
  bool get usesEmbeddedKeys => _embedded.isNotEmpty;

  /// Base64 açık anahtar listesini `keyId → anahtar` haritasına çevirir.
  ///
  /// 32 bayt olmayan ya da çözülemeyen anahtar `validation_failed` hatası
  /// fırlatır.
  static Map<String, List<int>> parsePublicKeys(List<String> keys) {
    final Map<String, List<int>> result = <String, List<int>>{};
    for (final String key in keys) {
      List<int>? bytes;
      try {
        bytes = base64.decode(key.trim());
      } on FormatException {
        bytes = null;
      }
      if (bytes == null || bytes.length != 32) {
        throw const MonaryoException(
          code: MonaryoErrorCode.validationFailed,
          message:
              'signingPublicKeys yalnız 32 baytlık Ed25519 açık anahtarlarının '
              'standart base64 biçimini içermeli.',
          fields: <String, String>{'signingPublicKeys': 'invalid'},
        );
      }
      result[keyIdFor(bytes)] = bytes;
    }
    return result;
  }

  /// Anahtar kimliği: açık anahtarın SHA-256 özetinin ilk 8 baytı, küçük
  /// harf onaltılık.
  static String keyIdFor(List<int> publicKey) =>
      _hex(crypto.sha256.convert(publicKey).bytes.sublist(0, 8));

  /// Baytların SHA-256 özetini küçük harf onaltılık döndürür.
  static String sha256Hex(List<int> bytes) =>
      crypto.sha256.convert(bytes).toString();

  /// İmzalanan yedi satırlık iletiyi kurar (sonda satır sonu yoktur).
  ///
  /// [pathAndQuery], SDK'nın gönderdiği yüzde kodlu yol ve varsa
  /// `?` ile ham sorgu dizesidir.
  static String buildMessage({
    required String keyId,
    required String nonce,
    required String method,
    required String pathAndQuery,
    required int status,
    required String timestamp,
    required List<int> body,
  }) => <String>[
    signatureVersion,
    keyId,
    nonce,
    '${method.toUpperCase()} $pathAndQuery',
    '$status',
    timestamp,
    body.isEmpty ? emptyBodySha256 : sha256Hex(body),
  ].join('\n');

  /// İstek adresinden imzaya giren yol ve sorguyu üretir; temel adres ve
  /// `#` parçası girmez, temel adresteki yol öneki girer.
  static String pathAndQueryOf(Uri uri) {
    final String path = uri.path.isEmpty ? '/' : uri.path;
    return uri.hasQuery ? '$path?${uri.query}' : path;
  }

  /// En az 16 kriptografik rastgele bayttan standart base64 nonce üretir;
  /// doğrulama kapalıysa `null` döner.
  String? newNonce() {
    if (!isEnabled) return null;
    final List<int> bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    return base64.encode(bytes);
  }

  /// Yanıtı doğrular.
  ///
  /// [fetchKeys], anahtar kimliği bilinmediğinde `/sdk/v1/keys` yanıtını
  /// döndürür; gömülü anahtar varsa çağrılmaz.
  Future<VerificationResult> verify({
    required String method,
    required Uri uri,
    required String? nonce,
    required int status,
    required Map<String, String> headers,
    required List<int> body,
    Future<Map<String, dynamic>> Function()? fetchKeys,
  }) async {
    if (!isEnabled) return VerificationResult.notRequested;
    final String? signature = headers[signatureHeader];
    final String? keyId = headers[keyIdHeader];
    final String? timestamp = headers[timestampHeader];
    if (signature == null ||
        signature.isEmpty ||
        keyId == null ||
        keyId.isEmpty ||
        timestamp == null ||
        timestamp.isEmpty) {
      return VerificationResult.failed;
    }
    final int? millis = int.tryParse(timestamp);
    if (millis == null) return VerificationResult.failed;
    final DateTime signedAt = DateTime.fromMillisecondsSinceEpoch(
      millis,
      isUtc: true,
    );
    if (_clock().toUtc().difference(signedAt).abs() > maxClockSkew) {
      return VerificationResult.failed;
    }
    List<int> signatureBytes;
    try {
      signatureBytes = base64.decode(signature);
    } on FormatException {
      return VerificationResult.failed;
    }
    if (signatureBytes.length != 64) return VerificationResult.failed;

    final List<int>? publicKey = await _resolveKey(keyId, fetchKeys);
    if (publicKey == null) return VerificationResult.failed;

    final String message = buildMessage(
      keyId: keyId,
      nonce: nonce ?? '',
      method: method,
      pathAndQuery: pathAndQueryOf(uri),
      status: status,
      timestamp: timestamp,
      body: body,
    );
    final bool valid = await verifySignature(
      message: utf8.encode(message),
      signature: signatureBytes,
      publicKey: publicKey,
    );
    return valid ? VerificationResult.verified : VerificationResult.failed;
  }

  /// Ed25519 imzasını doğrular.
  Future<bool> verifySignature({
    required List<int> message,
    required List<int> signature,
    required List<int> publicKey,
  }) async {
    try {
      return await _ed25519.verify(
        message,
        signature: cg.Signature(
          signature,
          publicKey: cg.SimplePublicKey(
            publicKey,
            type: cg.KeyPairType.ed25519,
          ),
        ),
      );
    } on Object {
      return false;
    }
  }

  Future<List<int>?> _resolveKey(
    String keyId,
    Future<Map<String, dynamic>> Function()? fetchKeys,
  ) async {
    if (_embedded.isNotEmpty) return _embedded[keyId];
    final Map<String, List<int>> cached = _readCachedKeys();
    final List<int>? known = cached[keyId];
    if (known != null || fetchKeys == null) return known;

    // Bilinmeyen anahtar kimliği: anahtar döndürülmüş olabilir; aynı kimlik
    // için en çok dakikada bir yeniden okunur.
    final DateTime now = _clock().toUtc();
    final DateTime? last = _lastFetchByKeyId[keyId];
    if (last != null && now.difference(last) < keyRefetchInterval) return null;
    _lastFetchByKeyId[keyId] = now;
    final Map<String, dynamic> json;
    try {
      json = await fetchKeys();
    } on Object {
      return null;
    }
    final Map<String, List<int>> fetched = parseKeysResponse(json);
    if (fetched.isEmpty) return null;
    final Map<String, List<int>> merged = <String, List<int>>{
      ...cached,
      ...fetched,
    };
    await _writeCachedKeys(merged);
    return merged[keyId];
  }

  /// `/sdk/v1/keys` yanıtındaki geçerli anahtarları döndürür.
  ///
  /// `algorithm == "Ed25519"`, 32 bayt anahtar ve yeniden hesaplanan
  /// anahtar kimliğiyle eşleşme zorunludur; uymayanlar atılır.
  static Map<String, List<int>> parseKeysResponse(Map<String, dynamic> json) {
    final Map<String, List<int>> result = <String, List<int>>{};
    final Object? keys = json['keys'];
    if (keys is! List) return result;
    for (final Object? entry in keys) {
      if (entry is! Map) continue;
      final Object? keyId = entry['keyId'];
      final Object? algorithm = entry['algorithm'];
      final Object? publicKey = entry['publicKey'];
      if (keyId is! String || algorithm != 'Ed25519' || publicKey is! String) {
        continue;
      }
      List<int> bytes;
      try {
        bytes = base64.decode(publicKey);
      } on FormatException {
        continue;
      }
      if (bytes.length != 32 || keyIdFor(bytes) != keyId) continue;
      result[keyId] = bytes;
    }
    return result;
  }

  Map<String, List<int>> _readCachedKeys() {
    final String? raw = _prefs?.getString(_keyCachePref);
    if (raw == null) return <String, List<int>>{};
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map) return <String, List<int>>{};
      final Map<String, List<int>> result = <String, List<int>>{};
      decoded.forEach((Object? id, Object? key) {
        if (id is! String || key is! String) return;
        final List<int> bytes = base64.decode(key);
        // Bozulmuş kayıt kullanılmaz.
        if (bytes.length == 32 && keyIdFor(bytes) == id) result[id] = bytes;
      });
      return result;
    } on FormatException {
      return <String, List<int>>{};
    }
  }

  Future<void> _writeCachedKeys(Map<String, List<int>> keys) async {
    final SharedPreferences? prefs = _prefs;
    if (prefs == null) return;
    await prefs.setString(
      _keyCachePref,
      jsonEncode(<String, String>{
        for (final MapEntry<String, List<int>> e in keys.entries)
          e.key: base64.encode(e.value),
      }),
    );
  }

  static String _hex(List<int> bytes) {
    final StringBuffer buffer = StringBuffer();
    for (final int b in bytes) {
      buffer.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }
}
