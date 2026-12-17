import 'dart:ui' show Brightness, Locale, TextDirection;

import '../models/flow_document.dart';
import '../models/paywall_document.dart';
import '../paywall/paywall_render_model.dart';
import '../paywall/paywall_sdk_strings.dart';

/// Akış belgesinin cihaza göre çözülmüş dili, yönü ve renkleri; kurallar
/// [PaywallRenderModel] ile aynıdır.
class FlowRenderModel {
  FlowRenderModel._({
    required this.document,
    required this.localeTag,
    required this.palette,
    required Map<String, String> primary,
    required Map<String, String> fallback,
  }) : _primary = primary,
       _fallback = fallback;

  /// [locale] ve [brightness] için modeli kurar.
  factory FlowRenderModel.build({
    required FlowDocument document,
    required Locale locale,
    required Brightness brightness,
  }) {
    final String tag = PaywallRenderModel.selectLocaleTag(
      document.strings.keys,
      document.defaultLocale,
      locale,
    );
    return FlowRenderModel._(
      document: document,
      localeTag: tag,
      palette: brightness == Brightness.dark
          ? document.theme.dark
          : document.theme.light,
      primary: document.strings[tag] ?? const <String, String>{},
      fallback:
          document.strings[document.defaultLocale] ?? const <String, String>{},
    );
  }

  /// Çizilen belge.
  final FlowDocument document;

  /// Seçilen yerel ayar (belgedeki etiket).
  final String localeTag;

  /// Kullanılacak renk paleti.
  final PaywallPalette palette;

  final Map<String, String> _primary;
  final Map<String, String> _fallback;

  String get _language => localeTag.split('-').first;

  /// Yazı yönü.
  TextDirection get textDirection => PaywallRenderModel.isRtlLanguage(_language)
      ? TextDirection.rtl
      : TextDirection.ltr;

  /// Köşe yarıçapı.
  double get cornerRadius => document.theme.cornerRadius.toDouble();

  /// Anahtarın metni; seçilen dilde yoksa `defaultLocale` metni.
  String text(String key) => _primary[key] ?? _fallback[key] ?? '';

  /// Kapatma düğmesinin etiketi.
  String get closeLabel {
    final String label = text(FlowDocument.closeTextKey);
    return label.isEmpty
        ? PaywallSdkStrings.forLanguage(_language).close
        : label;
  }
}
