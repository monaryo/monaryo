import 'dart:js_interop';

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import '../models/paywall_document.dart';
import 'paywall_video.dart';

/// Flutter web'de video tarayıcının `<video>` öğesiyle oynatılır.
const bool hasPlatformVideoPlayer = true;

@JS('navigator.connection.saveData')
external JSAny? get _saveData;

/// Tarayıcı veri tasarrufu ya da azaltılmış hareket istiyor mu.
bool platformBlocksAutoplay() {
  bool prefers(String query) => web.window.matchMedia(query).matches;
  return prefers('(prefers-reduced-motion: reduce)') ||
      prefers('(prefers-reduced-data: reduce)') ||
      _savesData();
}

bool _savesData() {
  try {
    return _saveData.dartify() == true;
  } on Object {
    // Network Information API'si olmayan tarayıcılarda tercih bilinmez.
    return false;
  }
}

/// Videoyu `<video>` öğesiyle gösterir; yüklenemezse [onError] çağrılır.
Widget platformVideoPlayer(
  PaywallVideo video, {
  required VoidCallback onError,
}) => _VideoElementView(
  key: ValueKey<String>(video.url),
  video: video,
  onError: onError,
);

class _VideoElementView extends StatefulWidget {
  const _VideoElementView({
    super.key,
    required this.video,
    required this.onError,
  });

  final PaywallVideo video;
  final VoidCallback onError;

  @override
  State<_VideoElementView> createState() => _VideoElementViewState();
}

class _VideoElementViewState extends State<_VideoElementView> {
  web.HTMLVideoElement? _element;

  void _onCreated(Object element) {
    final PaywallVideo video = widget.video;
    final web.HTMLVideoElement node = element as web.HTMLVideoElement;
    _element = node;
    node
      ..muted = video.muted
      ..defaultMuted = video.muted
      ..loop = video.loop
      ..controls = true
      ..playsInline = true
      ..poster = video.posterUrl
      // Kendiliğinden başlamayacak video, kullanıcı başlatana dek indirilmez.
      ..preload = video.autoplay ? 'auto' : 'none'
      ..autoplay = video.autoplay;
    node.setAttribute('disablepictureinpicture', '');
    final String? label = video.semanticLabel;
    if (label != null) node.setAttribute('aria-label', label);
    node.style
      ..width = '100%'
      ..height = '100%'
      ..objectFit = video.fit == PaywallImageFit.contain ? 'contain' : 'cover';
    node.addEventListener(
      'error',
      ((web.Event _) {
        if (mounted) widget.onError();
      }).toJS,
    );
    node.src = video.url;
  }

  @override
  void didUpdateWidget(_VideoElementView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final String? label = widget.video.semanticLabel;
    if (label == null) {
      _element?.removeAttribute('aria-label');
    } else {
      _element?.setAttribute('aria-label', label);
    }
  }

  @override
  void dispose() {
    _element?.pause();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => HtmlElementView.fromTagName(
    tagName: 'video',
    onElementCreated: _onCreated,
  );
}
