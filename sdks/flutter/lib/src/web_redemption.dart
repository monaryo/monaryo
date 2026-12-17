import 'errors.dart';

final RegExp _codeParameter = RegExp('[?&#]monaryo_code=([^&#]*)');

/// Elle yazılan kodu olduğu gibi, uygulamayı açan adresten `monaryo_code`
/// değerini alır (sözleşme 3.16). Biçimi sunucu doğrular.
String webRedemptionCode(String codeOrUrl) {
  final String text = codeOrUrl.trim();
  final String code =
      _codeParameter.firstMatch(text)?.group(1) ??
      (text.contains('://') ? '' : text);
  if (code.isEmpty) {
    throw const MonaryoException(
      code: MonaryoErrorCode.validationFailed,
      message: 'Kullanma kodu bulunamadı.',
      fields: <String, String>{'code': 'required'},
    );
  }
  return code;
}
