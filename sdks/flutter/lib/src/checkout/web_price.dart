import 'package:intl/intl.dart';

import '../models/checkout.dart';

/// Yerel ayardan bağımsız olarak anlaşılan para birimi simgeleri. Listede
/// olmayan para birimi ISO koduyla yazılır; `$` gibi birden çok para birimine
/// ait simge tek başına kullanılmaz.
const Map<String, String> _symbols = <String, String>{
  'USD': r'$',
  'EUR': '€',
  'GBP': '£',
  'JPY': '¥',
  'TRY': '₺',
  'INR': '₹',
  'KRW': '₩',
  'BRL': r'R$',
  'CAD': r'CA$',
  'AUD': r'A$',
  'MXN': r'MX$',
  'NZD': r'NZ$',
  'HKD': r'HK$',
  'TWD': r'NT$',
  'CNY': 'CN¥',
  'ILS': '₪',
  'VND': '₫',
  'PHP': '₱',
};

/// [currency] için [localeTag] yerel ayarında kullanılacak simge.
String webCurrencySymbol(String currency, String localeTag) {
  if (currency == 'TRY') return _symbols['TRY']!;
  final NumberFormat local = NumberFormat.simpleCurrency(
    locale: _numberLocale(localeTag),
  );
  if (local.currencyName == currency) return local.currencySymbol;
  if (currency == 'USD' && local.currencySymbol == r'$') return r'US$';
  return _symbols[currency] ?? currency;
}

/// Tutarı (`birim × 1.000.000`) yerel biçimde yazar; ör. `tr` için `₺399,99`.
String formatWebPrice(int priceMicros, String currency, String localeTag) {
  final double amount = priceMicros / 1000000;
  if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
    return '${amount.toStringAsFixed(2)} $currency'.trim();
  }
  final String symbol = webCurrencySymbol(currency, localeTag);
  final String text = NumberFormat.currency(
    locale: _numberLocale(localeTag),
    name: currency,
    symbol: symbol,
  ).format(amount);
  // Harfle biten simge (ör. `CHF`) rakama bitişik yazılmaz.
  return text.replaceFirstMapped(
    RegExp('(${RegExp.escape(symbol)})(?=\\d)'),
    (Match m) =>
        RegExp(r'[A-Za-z]$').hasMatch(symbol) ? '${m[1]}\u00A0' : m[1]!,
  );
}

/// Web ürününün yerelleştirilmiş fiyatlı ürün bilgisi.
WebProductDetails webProductDetails(WebProduct product, String localeTag) =>
    WebProductDetails(
      webProduct: product,
      price: formatWebPrice(product.priceMicros, product.currency, localeTag),
      currencySymbol: webCurrencySymbol(product.currency, localeTag),
    );

String _numberLocale(String tag) =>
    Intl.verifiedLocale(
      tag.replaceAll('-', '_'),
      NumberFormat.localeExists,
      onFailure: (_) => 'en',
    ) ??
    'en';
