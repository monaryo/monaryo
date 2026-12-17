import 'package:flutter/material.dart';

import '../models/paywall_document.dart';
import 'document_widgets.dart';
import 'paywall_render_model.dart';
import 'paywall_video_player.dart';

/// Paywall'daki videonun oynatma bilgisi (bkz. `MonaryoPaywall.videoBuilder`).
class PaywallVideo {
  /// Yeni bir [PaywallVideo] oluşturur.
  const PaywallVideo({
    required this.url,
    required this.posterUrl,
    required this.aspectRatio,
    required this.fit,
    required this.muted,
    required this.loop,
    required this.autoplay,
    this.semanticLabel,
  });

  /// `https://` video adresi.
  final String url;

  /// Video başlamadan ya da oynatılamadığında gösterilecek görsel.
  final String posterUrl;

  /// Genişlik / yükseklik; SDK oynatıcıya bu oranda yer ayırır.
  final double aspectRatio;

  /// Videonun ayrılan yere yerleşimi.
  final PaywallImageFit fit;

  /// Sessiz oynatılmalı mı.
  final bool muted;

  /// Bitince başa sarılmalı mı.
  final bool loop;

  /// Kendiliğinden başlamalı mı. `false` ise oynatmayı kullanıcı başlatmalıdır:
  /// video seslidir ya da sistemde hareket azaltma açıktır. Mobil veri tasarrufu
  /// SDK'dan okunamaz; uygulamanız biliyorsa ayrıca dikkate alın.
  final bool autoplay;

  /// Ekran okuyucu etiketi; SDK oynatıcının çevresine ekler.
  final String? semanticLabel;
}

/// Videoyu oynatan widget'ı kurar.
typedef PaywallVideoBuilder =
    Widget Function(BuildContext context, PaywallVideo video);

/// Video bloğu: Flutter web'de tarayıcının oynatıcısı, diğer platformlarda
/// uygulamanın [builder]'ı; ikisi de yoksa ya da video açılamazsa kapak görseli.
class PaywallVideoView extends StatefulWidget {
  /// Yeni bir [PaywallVideoView] oluşturur.
  const PaywallVideoView({
    super.key,
    required this.block,
    required this.semanticLabel,
    required this.radius,
    required this.builder,
  });

  /// Video bilgisi.
  final PaywallVideoBlock block;

  /// Yer tutucuları doldurulmuş etiket.
  final String? semanticLabel;

  /// Köşe yarıçapı.
  final double radius;

  /// Uygulamanın oynatıcısı.
  final PaywallVideoBuilder? builder;

  @override
  State<PaywallVideoView> createState() => _PaywallVideoViewState();
}

class _PaywallVideoViewState extends State<PaywallVideoView> {
  final bool _autoplayBlocked = platformBlocksAutoplay();
  bool _failed = false;

  @override
  void didUpdateWidget(PaywallVideoView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.block.url != widget.block.url) _failed = false;
  }

  @override
  Widget build(BuildContext context) {
    final PaywallVideoBlock block = widget.block;
    final PaywallVideoBuilder? builder = widget.builder;
    if (_failed || (!hasPlatformVideoPlayer && builder == null)) {
      return DocumentImage(
        block: PaywallImageBlock(
          url: block.posterUrl,
          aspectRatio: block.aspectRatio,
          fit: block.fit,
          semanticLabel: widget.semanticLabel,
        ),
        radius: widget.radius,
      );
    }
    final PaywallVideo video = PaywallVideo(
      url: block.url,
      posterUrl: block.posterUrl,
      aspectRatio: block.aspectRatio,
      fit: block.fit,
      muted: block.muted,
      loop: block.loop,
      autoplay:
          block.muted &&
          !MediaQuery.disableAnimationsOf(context) &&
          !_autoplayBlocked,
      semanticLabel: widget.semanticLabel,
    );
    return Padding(
      key: const ValueKey<String>('monaryo.paywall.video'),
      padding: const EdgeInsets.only(bottom: 16),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(widget.radius),
        child: AspectRatio(
          aspectRatio: block.aspectRatio,
          child: hasPlatformVideoPlayer
              ? platformVideoPlayer(
                  video,
                  onError: () => setState(() => _failed = true),
                )
              : Semantics(
                  container: true,
                  label: widget.semanticLabel,
                  child: builder!(context, video),
                ),
        ),
      ),
    );
  }
}
