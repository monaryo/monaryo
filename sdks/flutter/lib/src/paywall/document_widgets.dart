import 'package:flutter/material.dart';

import '../models/paywall_document.dart';
import 'paywall_render_model.dart';

/// Ağdan yüklenen görsel; yüklenemezse hiç yer kaplamaz.
class DocumentImage extends StatefulWidget {
  /// Yeni bir [DocumentImage] oluşturur.
  const DocumentImage({super.key, required this.block, required this.radius});

  /// Görsel bilgisi.
  final PaywallImageBlock block;

  /// Köşe yarıçapı.
  final double radius;

  @override
  State<DocumentImage> createState() => _DocumentImageState();
}

class _DocumentImageState extends State<DocumentImage> {
  bool _failed = false;

  @override
  void didUpdateWidget(DocumentImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.block.url != widget.block.url) _failed = false;
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) return const SizedBox.shrink();
    final PaywallImageBlock block = widget.block;
    final Widget image = LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double width = constraints.maxWidth;
        return ClipRRect(
          borderRadius: BorderRadius.circular(widget.radius),
          child: Image.network(
            block.url,
            width: width,
            height: width / block.aspectRatio,
            fit: block.fit == PaywallImageFit.contain
                ? BoxFit.contain
                : BoxFit.cover,
            excludeFromSemantics: true,
            errorBuilder: (BuildContext context, Object error, StackTrace? st) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && !_failed) setState(() => _failed = true);
              });
              return const SizedBox.shrink();
            },
          ),
        );
      },
    );
    final String? label = block.semanticLabel;
    return Padding(
      key: const ValueKey<String>('monaryo.paywall.image'),
      padding: const EdgeInsets.only(bottom: 16),
      child: label == null
          ? ExcludeSemantics(child: image)
          : Semantics(image: true, label: label, child: image),
    );
  }
}

/// Simge, başlık ve isteğe bağlı açıklamadan oluşan özellik satırı.
class DocumentFeatureRow extends StatelessWidget {
  /// Yeni bir [DocumentFeatureRow] oluşturur.
  const DocumentFeatureRow({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
    required this.palette,
  });

  /// Simge.
  final PaywallFeatureIcon icon;

  /// Başlık.
  final String title;

  /// Açıklama.
  final String? body;

  /// Renk paleti.
  final PaywallPalette palette;

  /// Belgedeki simgenin Material karşılığı.
  static IconData iconData(PaywallFeatureIcon icon) => switch (icon) {
    PaywallFeatureIcon.check => Icons.check_circle,
    PaywallFeatureIcon.star => Icons.star,
    PaywallFeatureIcon.sparkle => Icons.auto_awesome,
    PaywallFeatureIcon.lock => Icons.lock,
    PaywallFeatureIcon.bolt => Icons.bolt,
    PaywallFeatureIcon.heart => Icons.favorite,
    PaywallFeatureIcon.gift => Icons.card_giftcard,
    PaywallFeatureIcon.shield => Icons.shield,
    PaywallFeatureIcon.cloud => Icons.cloud,
    PaywallFeatureIcon.infinity => Icons.all_inclusive,
  };

  @override
  Widget build(BuildContext context) {
    final String? bodyText = body;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: MergeSemantics(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Icon(iconData(icon), size: 22, color: palette.accent),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: palette.text,
                    ),
                  ),
                  if (bodyText != null && bodyText.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        bodyText,
                        style: TextStyle(
                          fontSize: 14,
                          color: palette.secondaryText,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
