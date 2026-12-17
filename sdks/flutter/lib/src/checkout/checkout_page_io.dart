import 'dart:async';
import 'dart:io';

import 'checkout_page.dart';

/// `dart:io` platformlarında tarayıcı sayfası yoktur.
CheckoutPage? createCheckoutPage() => null;

/// Tarayıcıyı ön planda çalıştıran `xdg-open` sürümleri geç döner; bu süre
/// içinde hata gelmezse sayfa açılmış sayılır.
const Duration _launchWait = Duration(seconds: 5);

/// [url] adresini işletim sisteminin varsayılan tarayıcısında açar.
///
/// Kabuk (shell) kullanılmaz; adres ayrı bir bağımsız değişken olarak verilir.
Future<void> openInSystemBrowser(Uri url) async {
  final String target = url.toString();
  final (
    String command,
    List<String> arguments,
  ) = switch (Platform.operatingSystem) {
    'macos' => ('/usr/bin/open', <String>[target]),
    'windows' => (
      '${Platform.environment['SystemRoot'] ?? r'C:\Windows'}'
          r'\System32\rundll32.exe',
      <String>['url.dll,FileProtocolHandler', target],
    ),
    'linux' => ('xdg-open', <String>[target]),
    final String other => throw UnsupportedError(
      'Sistem tarayıcısı açılamıyor: $other',
    ),
  };
  final int exitCode = await Process.run(command, arguments)
      .then((ProcessResult result) => result.exitCode)
      .timeout(_launchWait, onTimeout: () => 0);
  if (exitCode != 0) {
    throw ProcessException(command, const <String>[], 'çıkış kodu', exitCode);
  }
}
