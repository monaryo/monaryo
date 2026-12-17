import 'checkout_page_stub.dart'
    if (dart.library.io) 'checkout_page_io.dart'
    if (dart.library.js_interop) 'checkout_page_web.dart'
    as platform;

/// Web ödemesinin kullandığı tarayıcı sayfası. Gerçek uygulaması yalnız Flutter
/// web'de vardır; testler sahtesini verir.
abstract interface class CheckoutPage {
  /// Adres çubuğundaki tam adres.
  String get href;

  /// Tarayıcı dili (ör. `tr-TR`).
  String? get language;

  /// Odak bu sayfada mı.
  bool get hasFocus;

  /// Aynı sekmede [url] adresine gider.
  void assign(String url);

  /// Adres çubuğunu sayfa yüklemeden değiştirir.
  void replaceUrl(String url);

  /// Boş bir ödeme penceresi açar; tarayıcı engellerse `null` döner.
  CheckoutPopup? openPopup();

  /// Bu pencereyi kapatmayı dener.
  void close();

  /// Pencereler arası kanalı açar; desteklenmiyorsa `null` döner.
  CheckoutChannel? openChannel();

  /// Sayfa "geri" ile bellekten (bfcache) canlanınca [listener] çağrılır.
  /// Dönen fonksiyon dinleyiciyi kaldırır.
  void Function() onRestoredFromCache(void Function() listener);
}

/// Açılmış ödeme penceresi.
abstract interface class CheckoutPopup {
  /// Pencere kapalı mı (ya da tarayıcı öyle mi bildiriyor).
  bool get isClosed;

  /// Pencereyi [url] adresine götürür ve öne getirir.
  void navigate(String url);

  /// Pencereyi kapatır.
  void close();
}

/// Aynı kökendeki pencereler arasında ileti taşıyan kanal.
abstract interface class CheckoutChannel {
  /// Gelen iletiler [listener] ile bildirilir.
  void listen(void Function(Map<Object?, Object?> message) listener);

  /// İleti gönderir.
  void post(Map<String, Object> message);

  /// Kanalı kapatır.
  void close();
}

/// Testlerde gerçek tarayıcı sayfasının yerine geçer.
CheckoutPage? debugCheckoutPageOverride;

/// Testlerde sistem tarayıcısının yerine geçer.
Future<void> Function(Uri url)? debugOpenInSystemBrowserOverride;

/// Çalışılan tarayıcı sayfası; Flutter web dışında `null`.
CheckoutPage? currentCheckoutPage() =>
    debugCheckoutPageOverride ?? platform.createCheckoutPage();

/// [url] adresini sistem tarayıcısında (web'de yeni sekmede) açar. iOS ve
/// Android'de desteklenmez.
Future<void> openInSystemBrowser(Uri url) =>
    (debugOpenInSystemBrowserOverride ?? platform.openInSystemBrowser)(url);
