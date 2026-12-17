/// Sunucunun dönüş adresine eklediği oturum kimliği.
const String checkoutParam = 'monaryo_checkout';

/// SDK'nın `cancelUrl` adresine eklediği işaret (`cancelled`).
const String checkoutResultParam = 'monaryo_checkout_result';

/// SDK'nın yeni pencere kipinde dönüş adreslerine eklediği işaret.
const String checkoutPopupParam = 'monaryo_checkout_popup';

const Set<String> _params = <String>{
  checkoutParam,
  checkoutResultParam,
  checkoutPopupParam,
};

/// Adres çubuğundaki dönüş parametreleri. Yalnız sorgulanacak oturumu
/// belirler; ödeme kanıtı değildir.
class CheckoutReturn {
  const CheckoutReturn._({
    required this.checkoutId,
    required this.isCancelled,
    required this.isPopup,
  });

  /// [href] içinde geçerli bir oturum kimliği yoksa `null` döner.
  static CheckoutReturn? parse(String href) {
    final List<String> query = _split(href).$2;
    String? value(String name) {
      for (final String part in query) {
        if (_nameOf(part) == name) return part.substring(name.length + 1);
      }
      return null;
    }

    final String? id = value(checkoutParam);
    if (id == null || !RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(id)) {
      return null;
    }
    return CheckoutReturn._(
      checkoutId: id,
      isCancelled: value(checkoutResultParam) == 'cancelled',
      isPopup: value(checkoutPopupParam) == '1',
    );
  }

  /// Sorgulanacak oturum.
  final String checkoutId;

  /// Kullanıcı iptal adresinden döndü.
  final bool isCancelled;

  /// Sayfa ödeme penceresinde açıldı.
  final bool isPopup;
}

/// [url] adresine [name] parametresini yazar; diğer parametreler ve `#` parçası
/// bayt bayt korunur.
String withParam(String url, String name, String value) {
  final (String base, List<String> query, String fragment) = _split(url);
  return _join(base, <String>[
    for (final String part in query)
      if (_nameOf(part) != name) part,
    '$name=$value',
  ], fragment);
}

/// SDK'nın ve sunucunun eklediği dönüş parametrelerini kaldırır.
String withoutCheckoutParams(String url) {
  final (String base, List<String> query, String fragment) = _split(url);
  final List<String> kept = <String>[
    for (final String part in query)
      if (!_params.contains(_nameOf(part))) part,
  ];
  return kept.length == query.length ? url : _join(base, kept, fragment);
}

/// Cihaz dilinin sunucunun kabul ettiği biçimi (`tr`, `pt-BR`, `zh-Hans`).
///
/// Uymayan dil (ör. `fil`) için `null` döner; kendiliğinden bulunan dil ödemeyi
/// doğrulama hatasına düşürmemelidir.
String? checkoutLocale(String? tag) {
  final List<String> parts = (tag ?? '').split('-');
  if (!RegExp(r'^[A-Za-z]{2}$').hasMatch(parts.first)) return null;
  final String language = parts.first.toLowerCase();
  return parts.length > 1 && RegExp(r'^[A-Za-z0-9]{2,4}$').hasMatch(parts[1])
      ? '$language-${parts[1]}'
      : language;
}

/// Tam bir `http(s)` adresi mi.
bool isWebUrl(String value) {
  final Uri? uri = Uri.tryParse(value);
  return uri != null &&
      (uri.isScheme('https') || uri.isScheme('http')) &&
      uri.host.isNotEmpty;
}

/// Sağlayıcı sayfası yalnız `https` olabilir; `http` yalnız yerel geliştirme
/// sunucusunda kabul edilir. Güvenli değilse `null` döner.
Uri? safeCheckoutUrl(String? value) {
  if (value == null) return null;
  final Uri? uri = Uri.tryParse(value);
  if (uri == null || uri.host.isEmpty) return null;
  if (uri.isScheme('https')) return uri;
  const Set<String> local = <String>{'localhost', '127.0.0.1', '::1'};
  return uri.isScheme('http') && local.contains(uri.host) ? uri : null;
}

(String, List<String>, String) _split(String url) {
  final int hash = url.indexOf('#');
  final String fragment = hash < 0 ? '' : url.substring(hash);
  final String rest = hash < 0 ? url : url.substring(0, hash);
  final int mark = rest.indexOf('?');
  return (
    mark < 0 ? rest : rest.substring(0, mark),
    mark < 0
        ? const <String>[]
        : rest
              .substring(mark + 1)
              .split('&')
              .where((String part) => part.isNotEmpty)
              .toList(),
    fragment,
  );
}

String _join(String base, List<String> query, String fragment) =>
    '$base${query.isEmpty ? '' : '?${query.join('&')}'}$fragment';

/// `ad=değer` parçasının adı; `=` yoksa parametre değersizdir ve yok sayılır.
String _nameOf(String part) {
  final int separator = part.indexOf('=');
  return separator < 0 ? '' : part.substring(0, separator);
}
