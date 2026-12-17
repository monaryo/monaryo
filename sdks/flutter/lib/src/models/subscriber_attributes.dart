import '../errors.dart';
import 'json.dart';

/// Rezerve abone öznitelik anahtarları (sözleşme bölüm 3.5).
abstract final class SubscriberAttributeKeys {
  /// E-posta adresi.
  static const String email = r'$email';

  /// Görünen ad.
  static const String displayName = r'$displayName';

  /// Telefon numarası (`+` ve 7–15 rakam).
  static const String phoneNumber = r'$phoneNumber';

  /// APNs cihaz jetonları (virgülle ayrılmış).
  static const String apnsTokens = r'$apnsTokens';

  /// FCM jetonları (virgülle ayrılmış).
  static const String fcmTokens = r'$fcmTokens';

  /// Apple reklam kimliği.
  static const String idfa = r'$idfa';

  /// Apple satıcı kimliği.
  static const String idfv = r'$idfv';

  /// Google reklam kimliği.
  static const String gpsAdId = r'$gpsAdId';

  /// App Tracking Transparency izin durumu.
  static const String attConsentStatus = r'$attConsentStatus';

  /// Satın alma bilgisinin iade incelemesi için Apple ile paylaşılmasına izin:
  /// `"true"` ya da `"false"`.
  static const String refundDataConsent = r'$refundDataConsent';

  /// İstemcinin gönderebileceği bütün rezerve anahtarlar. `$ip` bu listede
  /// yoktur; SDK onu göndermez.
  static const Set<String> reserved = <String>{
    email,
    displayName,
    phoneNumber,
    apnsTokens,
    fcmTokens,
    idfa,
    idfv,
    gpsAdId,
    attConsentStatus,
    refundDataConsent,
  };
}

/// App Tracking Transparency izin durumu (`$attConsentStatus` değerleri).
enum AttConsentStatus {
  /// Kullanıcıya henüz sorulmadı.
  notDetermined,

  /// Cihaz politikası nedeniyle kısıtlı.
  restricted,

  /// Kullanıcı reddetti.
  denied,

  /// Kullanıcı izin verdi.
  authorized;

  /// Sunucuya gönderilen değer.
  String get value => name;
}

/// `setAttributes` sonucu (`POST /sdk/v1/subscribers/{appUserId}/attributes`
/// yanıtı).
class SetAttributesResult {
  /// Yeni bir [SetAttributesResult] oluşturur.
  const SetAttributesResult({
    required this.updated,
    required this.deleted,
    this.ignored = const <String>[],
  });

  /// Yanıt gövdesini çözer; bozuk gövde `unexpected_response` hatası verir.
  factory SetAttributesResult.fromJson(Map<String, dynamic> json) {
    final int? updated = Json.intOrNull(json, 'updated');
    final int? deleted = Json.intOrNull(json, 'deleted');
    if (updated == null || deleted == null) {
      throw const MonaryoException(
        code: MonaryoErrorCode.unexpectedResponse,
        message: '`updated` ve `deleted` alanları tamsayı olmalıydı.',
      );
    }
    final Object? rawIgnored = json['ignored'];
    if (rawIgnored != null &&
        (rawIgnored is! List || rawIgnored.any((Object? e) => e is! String))) {
      throw const MonaryoException(
        code: MonaryoErrorCode.unexpectedResponse,
        message: '`ignored` alanı metin dizisi olmalıydı.',
      );
    }
    return SetAttributesResult(
      updated: updated,
      deleted: deleted,
      ignored: rawIgnored == null
          ? const <String>[]
          : List<String>.unmodifiable(rawIgnored as List<Object?>),
    );
  }

  /// Yazılan (eklenen ya da değiştirilen) öznitelik sayısı.
  final int updated;

  /// Silinen öznitelik sayısı.
  final int deleted;

  /// Sunucunun saklamadığı anahtarlar (ör. `$ip`).
  final List<String> ignored;

  @override
  bool operator ==(Object other) =>
      other is SetAttributesResult &&
      other.updated == updated &&
      other.deleted == deleted &&
      other.ignored.length == ignored.length &&
      Iterable<int>.generate(
        ignored.length,
      ).every((int i) => other.ignored[i] == ignored[i]);

  @override
  int get hashCode => Object.hash(updated, deleted, Object.hashAll(ignored));

  @override
  String toString() =>
      'SetAttributesResult(updated: $updated, deleted: $deleted, '
      'ignored: $ignored)';
}

/// Öznitelikleri istemci tarafında sözleşme bölüm 3.5'e göre doğrular.
///
/// Rezerve olmayan `$` anahtarları (`$ip` dahil) ve desen dışı özel anahtarlar
/// reddedilir; değer en çok 500 karakter (Unicode kod noktası), tek çağrıda en
/// çok 50 anahtar. Hata `validation_failed` koduyla, hatalı anahtarlar
/// [MonaryoException.fields] içinde fırlatılır.
void validateSubscriberAttributes(Map<String, String?> attributes) {
  if (attributes.isEmpty) {
    throw _invalid(const <String, String>{'attributes': 'required'});
  }
  if (attributes.length > maxAttributesPerRequest) {
    throw _invalid(const <String, String>{'attributes': 'too_many'});
  }
  final Map<String, String> fields = <String, String>{};
  attributes.forEach((String key, String? value) {
    if (key.startsWith(r'$')) {
      if (!SubscriberAttributeKeys.reserved.contains(key)) {
        fields[key] = 'unknown_reserved_key';
      }
    } else if (!_customKeyPattern.hasMatch(key)) {
      fields[key] = 'invalid_key';
    }
    if (!fields.containsKey(key) &&
        value != null &&
        value.runes.length > maxAttributeValueLength) {
      fields[key] = 'too_long';
    }
  });
  if (fields.isNotEmpty) throw _invalid(fields);
}

/// Bir öznitelik değerinin en çok karakter sayısı.
const int maxAttributeValueLength = 500;

/// Tek çağrıda gönderilebilecek en çok öznitelik sayısı.
const int maxAttributesPerRequest = 50;

final RegExp _customKeyPattern = RegExp(r'^[A-Za-z][A-Za-z0-9_.-]{0,39}$');

MonaryoException _invalid(Map<String, String> fields) => MonaryoException(
  code: MonaryoErrorCode.validationFailed,
  message: 'Geçersiz öznitelik: ${fields.keys.join(', ')}',
  fields: Map<String, String>.unmodifiable(fields),
);

/// Apple Ads ilişkilendirme isteğinin durumu (sözleşme 3.15).
enum AppleAdsAttributionStatus {
  /// Sunucu kaydı Apple'dan okuyacak; sonuç abonenin `$appleAds…`
  /// özniteliklerine yazılır.
  pending,

  /// İndirme bir Apple Ads reklamından geldi.
  attributed,

  /// İndirme bir Apple Ads reklamına bağlanmadı.
  notAttributed,

  /// Bu SDK sürümünün tanımadığı bir değer.
  unknown;

  /// Sunucu yanıtındaki değeri çözer.
  static AppleAdsAttributionStatus parse(Object? value) => switch (value) {
    'pending' => AppleAdsAttributionStatus.pending,
    'attributed' => AppleAdsAttributionStatus.attributed,
    'not_attributed' => AppleAdsAttributionStatus.notAttributed,
    _ => AppleAdsAttributionStatus.unknown,
  };
}
