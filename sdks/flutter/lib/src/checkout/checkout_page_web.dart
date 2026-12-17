import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'checkout_page.dart';

const String _channelName = 'monaryo.checkout';
const String _popupName = 'monaryo_checkout';
const String _popupFeatures = 'popup=yes,width=480,height=760';

/// Çalışılan tarayıcı sayfası.
CheckoutPage? createCheckoutPage() => const _BrowserPage();

/// [url] adresini yeni sekmede açar; açılan sayfa bu sayfaya erişemez.
///
/// Flutter web'de ödeme sayfası bu yolla açılmaz.
Future<void> openInSystemBrowser(Uri url) async {
  web.window.open(url.toString(), '_blank', 'noopener,noreferrer');
}

class _BrowserPage implements CheckoutPage {
  const _BrowserPage();

  @override
  String get href => web.window.location.href;

  @override
  String? get language {
    final String value = web.window.navigator.language;
    return value.isEmpty ? null : value;
  }

  @override
  bool get hasFocus => web.document.hasFocus();

  @override
  void assign(String url) => web.window.location.assign(url);

  // Flutter'ın yönlendiricisi geçmiş durumunu kullanır; aynen korunur.
  @override
  void replaceUrl(String url) =>
      web.window.history.replaceState(web.window.history.state, '', url);

  @override
  CheckoutPopup? openPopup() {
    final web.Window? popup = web.window.open('', _popupName, _popupFeatures);
    if (popup == null || popup.closed) return null;
    // Sağlayıcı sayfası açan sayfayı yönlendirememeli.
    popup.opener = null;
    return _BrowserPopup(popup);
  }

  @override
  void close() => web.window.close();

  @override
  CheckoutChannel? openChannel() =>
      _BrowserChannel(web.BroadcastChannel(_channelName));

  @override
  void Function() onRestoredFromCache(void Function() listener) {
    final web.EventListener handler = ((web.PageTransitionEvent event) {
      if (event.persisted) listener();
    }).toJS;
    web.window.addEventListener('pageshow', handler);
    return () => web.window.removeEventListener('pageshow', handler);
  }
}

class _BrowserPopup implements CheckoutPopup {
  const _BrowserPopup(this._window);

  final web.Window _window;

  @override
  bool get isClosed => _window.closed;

  @override
  void navigate(String url) {
    _window.location.href = url;
    _window.focus();
  }

  @override
  void close() => _window.close();
}

class _BrowserChannel implements CheckoutChannel {
  const _BrowserChannel(this._channel);

  final web.BroadcastChannel _channel;

  @override
  void listen(void Function(Map<Object?, Object?> message) listener) {
    _channel.onmessage = ((web.MessageEvent event) {
      if (event.data.dartify() case final Map<Object?, Object?> message) {
        listener(message);
      }
    }).toJS;
  }

  @override
  void post(Map<String, Object> message) =>
      _channel.postMessage(message.jsify());

  @override
  void close() => _channel.close();
}
