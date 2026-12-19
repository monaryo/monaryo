/// SDK'nın yerleşik metinlerinin dilleri.
const Set<String> sdkLanguages = <String>{
  'tr', 'en', 'de', 'fr', 'es', 'pt', 'it', 'ar', 'ru', 'ja', //
  'he', 'nl', 'pl', 'uk', 'ro', 'cs', 'hu', 'el', 'bg', 'sv', //
  'da', 'nb', 'fi', 'zh', 'ko', 'hi', 'id', 'vi', 'th', 'az', //
};

/// Eski ya da yakın dil kodları.
const Map<String, String> _aliases = <String, String>{
  'iw': 'he',
  'in': 'id',
  'no': 'nb',
  'nn': 'nb',
  'mo': 'ro',
};

/// Dil kodunun ya da etiketinin SDK'daki karşılığı (`pt-BR` → `pt`,
/// `iw` → `he`); dil desteklenmiyorsa `null`.
String? matchSdkLanguage(String tag) {
  final String code = tag.split(RegExp('[-_]')).first.toLowerCase();
  final String language = _aliases[code] ?? code;
  return sdkLanguages.contains(language) ? language : null;
}
