import 'package:flutter/widgets.dart';

import 'paywall_video.dart';

/// Flutter web dışında SDK'nın kendi oynatıcısı yoktur.
const bool hasPlatformVideoPlayer = false;

/// Tarayıcı veri tasarrufu ya da azaltılmış hareket istiyor mu; Flutter web
/// dışında bilinemez.
bool platformBlocksAutoplay() => false;

/// Bkz. [hasPlatformVideoPlayer].
Widget platformVideoPlayer(
  PaywallVideo video, {
  required VoidCallback onError,
}) => throw UnsupportedError('Yerleşik video oynatıcı yalnız Flutter web\'de.');
