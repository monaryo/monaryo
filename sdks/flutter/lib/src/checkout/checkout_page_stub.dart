import 'checkout_page.dart';

/// Tarayıcı sayfası yok.
CheckoutPage? createCheckoutPage() => null;

/// Bu ortamda sistem tarayıcısı açılamaz.
Future<void> openInSystemBrowser(Uri url) =>
    Future<void>.error(UnsupportedError('Sistem tarayıcısı açılamıyor.'));
