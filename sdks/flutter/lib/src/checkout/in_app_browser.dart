import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:url_launcher/url_launcher.dart';

/// iOS ve Android uygulamasında web ödeme sayfasını uygulama içinde açan
/// tarayıcı (sözleşme 3.11.7).
abstract class InAppCheckoutBrowser {
  /// Sayfayı açar; açılamazsa `false`.
  Future<bool> open(Uri url);

  /// Kullanıcı sayfayı kapattı ya da uygulamaya döndü mü.
  bool get isClosed;

  /// Ödeme bitince sayfayı kapatır (yapılabildiği yerde).
  Future<void> close();
}

/// Platform tarayıcısı: iOS'ta `SFSafariViewController` (yerel eklenti kapanışı
/// bildirir), Android'de Custom Tab (uygulamaya dönüş, yaşam döngüsünden
/// anlaşılır).
class PlatformCheckoutBrowser
    with WidgetsBindingObserver
    implements InAppCheckoutBrowser {
  /// Yeni bir tarayıcı oluşturur.
  PlatformCheckoutBrowser();

  static const MethodChannel _channel = MethodChannel(
    'com.monaryo.flutter/web_checkout',
  );

  bool _closed = false;
  bool _paused = false;
  bool _observing = false;

  @override
  bool get isClosed => _closed;

  @override
  Future<bool> open(Uri url) async {
    _closed = false;
    _paused = false;
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      _channel.setMethodCallHandler((MethodCall call) async {
        if (call.method == 'closed') _closed = true;
      });
      final bool? opened = await _channel.invokeMethod<bool>(
        'open',
        <String, String>{'url': url.toString()},
      );
      return opened ?? false;
    }
    WidgetsBinding.instance.addObserver(this);
    _observing = true;
    final bool opened = await launchUrl(
      url,
      mode: LaunchMode.inAppBrowserView,
    );
    if (!opened) _stopObserving();
    return opened;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _paused = true;
    } else if (state == AppLifecycleState.resumed && _paused) {
      _closed = true;
    }
  }

  @override
  Future<void> close() async {
    _stopObserving();
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      _channel.setMethodCallHandler(null);
      try {
        await _channel.invokeMethod<void>('dismiss');
      } on PlatformException {
        // Sayfa zaten kapandıysa yapılacak bir şey yok.
      }
    }
  }

  void _stopObserving() {
    if (!_observing) return;
    WidgetsBinding.instance.removeObserver(this);
    _observing = false;
  }
}
