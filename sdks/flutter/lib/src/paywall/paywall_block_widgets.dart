import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/paywall_document.dart';
import 'paywall_blocks.dart';
import 'paywall_render_model.dart';

/// Geri sayım. Süren sayaçta her saniye yalnız süre metni yeniden çizilir.
class PaywallCountdownView extends StatelessWidget {
  /// Yeni bir [PaywallCountdownView] oluşturur.
  const PaywallCountdownView({
    super.key,
    required this.model,
    required this.block,
    required this.state,
    required this.label,
    required this.endedText,
  });

  /// Çizim modeli.
  final PaywallRenderModel model;

  /// Sayaç bloğu.
  final PaywallCountdownBlock block;

  /// Her saniye güncellenen durum.
  final ValueListenable<PaywallCountdownState> state;

  /// Sayacın üstündeki metin (doldurulmuş).
  final String? label;

  /// Bitiş metni (doldurulmuş).
  final String? endedText;

  @override
  Widget build(BuildContext context) {
    final PaywallPalette palette = model.palette;
    Widget value(String text, double size) => Text(
      text,
      key: const ValueKey<String>('monaryo.paywall.countdown'),
      textAlign: TextAlign.center,
      style: TextStyle(
        fontSize: size,
        fontWeight: FontWeight.w700,
        fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
        color: palette.text,
      ),
    );
    final String? ended = block.state.ended ? endedText : null;
    if (block.state.ended && ended == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: BorderRadius.circular(model.cornerRadius),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          // Canlı bölge değildir: ekran okuyucu her saniye konuşmaz, süreyi
          // odaklanınca okur.
          child: MergeSemantics(
            child: Column(
              children: <Widget>[
                if (label case final String text)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(
                      text,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 14,
                        color: palette.secondaryText,
                      ),
                    ),
                  ),
                if (ended != null)
                  value(ended, 16)
                else
                  ValueListenableBuilder<PaywallCountdownState>(
                    valueListenable: state,
                    builder:
                        (
                          BuildContext context,
                          PaywallCountdownState state,
                          Widget? _,
                        ) => value(model.countdownText(state), 22),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Yana kaydırılan sayfalar. Yükseklik en uzun sayfaya göre belirlenir.
class PaywallCarouselView extends StatefulWidget {
  /// Yeni bir [PaywallCarouselView] oluşturur.
  const PaywallCarouselView({
    super.key,
    required this.block,
    required this.fill,
    required this.palette,
    required this.radius,
  });

  /// Karusel bloğu.
  final PaywallCarouselBlock block;

  /// Yer tutucuları doldurur; boş metinde `null` döner.
  final String? Function(String? template) fill;

  /// Renk paleti.
  final PaywallPalette palette;

  /// Köşe yarıçapı.
  final double radius;

  @override
  State<PaywallCarouselView> createState() => _PaywallCarouselViewState();
}

class _PaywallCarouselViewState extends State<PaywallCarouselView> {
  final ScrollController _controller = ScrollController();
  Timer? _timer;
  int _page = 0;
  double _width = 0;

  /// Kullanıcı sayfalarla ilgilendi; sayfalar artık altından kaymaz.
  bool _touched = false;
  bool _animating = false;

  int get _count => widget.block.pages.length;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncTimer();
  }

  @override
  void didUpdateWidget(PaywallCarouselView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.block.autoAdvance != widget.block.autoAdvance) {
      _timer?.cancel();
      _timer = null;
      _syncTimer();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _syncTimer() {
    final Duration? interval = widget.block.autoAdvance;
    final bool still =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.accessibleNavigationOf(context);
    if (interval == null || still || _touched) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    _timer ??= Timer.periodic(interval, (_) => _goTo((_page + 1) % _count));
  }

  void _stop() {
    _touched = true;
    _timer?.cancel();
    _timer = null;
  }

  void _goTo(int page) {
    setState(() => _page = page);
    if (!_controller.hasClients) return;
    final double offset = page * _width;
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.jumpTo(offset);
      return;
    }
    _animating = true;
    unawaited(
      _controller
          .animateTo(
            offset,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeInOut,
          )
          .whenComplete(() => _animating = false),
    );
  }

  bool _onScroll(ScrollNotification notification) {
    if (_animating || _width <= 0) return false;
    final int page = (notification.metrics.pixels / _width).round().clamp(
      0,
      _count - 1,
    );
    if (page != _page) setState(() => _page = page);
    return false;
  }

  /// Genişlik değişince (ör. ekran dönünce) aynı sayfada kalınır.
  void _onWidth(double width) {
    if (width == _width) return;
    final bool first = _width == 0;
    _width = width;
    if (first || _page == 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _controller.hasClients) _controller.jumpTo(_page * _width);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (bool focused) {
          if (focused) _stop();
        },
        child: Listener(
          onPointerDown: (_) => _stop(),
          onPointerSignal: (_) => _stop(),
          onPointerPanZoomStart: (_) => _stop(),
          child: Column(
            children: <Widget>[
              LayoutBuilder(
                builder: (BuildContext context, BoxConstraints constraints) {
                  _onWidth(constraints.maxWidth);
                  return NotificationListener<ScrollNotification>(
                    onNotification: _onScroll,
                    child: SingleChildScrollView(
                      key: const ValueKey<String>('monaryo.paywall.carousel'),
                      controller: _controller,
                      scrollDirection: Axis.horizontal,
                      physics: const PageScrollPhysics(),
                      child: Row(
                        children: <Widget>[
                          for (final (int i, PaywallCarouselItem page)
                              in widget.block.pages.indexed)
                            SizedBox(
                              width: constraints.maxWidth,
                              child: Semantics(
                                container: true,
                                explicitChildNodes: true,
                                label: '${i + 1} / $_count',
                                child: _pageContent(page),
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[for (int i = 0; i < _count; i++) _dot(i)],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _pageContent(PaywallCarouselItem page) {
    final String? title = widget.fill(page.title);
    final String? text = widget.fill(page.text);
    final List<Widget> children = <Widget>[
      if (page.url case final String url) _image(url, page),
      if (title != null)
        Text(
          title,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: widget.palette.text,
          ),
        ),
      if (text != null)
        Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 15, color: widget.palette.secondaryText),
        ),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: children,
    );
  }

  /// Yüklenemeyen görselin yeri korunur; sayfalar kaydırılırken zıplamaz.
  Widget _image(String url, PaywallCarouselItem page) {
    final String? label = widget.fill(page.semanticLabel);
    final Widget image = ClipRRect(
      borderRadius: BorderRadius.circular(widget.radius),
      child: AspectRatio(
        aspectRatio: widget.block.aspectRatio,
        child: Image.network(
          url,
          fit: widget.block.fit == PaywallImageFit.contain
              ? BoxFit.contain
              : BoxFit.cover,
          excludeFromSemantics: true,
          errorBuilder: (BuildContext context, Object error, StackTrace? st) =>
              ColoredBox(color: widget.palette.surface),
        ),
      ),
    );
    return label == null
        ? ExcludeSemantics(child: image)
        : Semantics(image: true, label: label, child: image);
  }

  Widget _dot(int index) {
    final bool selected = index == _page;
    return Semantics(
      button: true,
      selected: selected,
      label: '${index + 1} / $_count',
      child: InkResponse(
        key: ValueKey<String>('monaryo.paywall.carousel.dot.$index'),
        radius: 16,
        onTap: () {
          _stop();
          _goTo(index);
        },
        child: SizedBox.square(
          dimension: 24,
          child: Center(
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: selected
                    ? widget.palette.accent
                    : widget.palette.secondaryText.withValues(alpha: 0.4),
              ),
              child: const SizedBox.square(dimension: 8),
            ),
          ),
        ),
      ),
    );
  }
}

/// Plan anahtarı. Sağ/sol ok tuşları yazı yönüne göre sekme değiştirir.
class PaywallTabsView extends StatefulWidget {
  /// Yeni bir [PaywallTabsView] oluşturur.
  const PaywallTabsView({
    super.key,
    required this.tabs,
    required this.selectedId,
    required this.enabled,
    required this.palette,
    required this.radius,
    required this.onSelect,
  });

  /// Sekmeler.
  final List<PaywallTabItem> tabs;

  /// Seçili sekme.
  final String selectedId;

  /// Satın alma sürerken `false`.
  final bool enabled;

  /// Renk paleti.
  final PaywallPalette palette;

  /// Köşe yarıçapı.
  final double radius;

  /// Sekme seçilince çağrılır.
  final ValueChanged<String> onSelect;

  @override
  State<PaywallTabsView> createState() => _PaywallTabsViewState();
}

class _PaywallTabsViewState extends State<PaywallTabsView> {
  final Map<String, FocusNode> _nodes = <String, FocusNode>{};

  FocusNode _node(String id) => _nodes.putIfAbsent(
    id,
    () => FocusNode(debugLabel: 'monaryo.paywall.tab.$id'),
  );

  @override
  void dispose() {
    for (final FocusNode node in _nodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent || !widget.enabled) {
      return KeyEventResult.ignored;
    }
    final bool rtl = Directionality.of(context) == TextDirection.rtl;
    final int step = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowRight => rtl ? -1 : 1,
      LogicalKeyboardKey.arrowLeft => rtl ? 1 : -1,
      _ => 0,
    };
    if (step == 0) return KeyEventResult.ignored;
    final int current = widget.tabs.indexWhere(
      (PaywallTabItem tab) => tab.id == widget.selectedId,
    );
    final String next = widget.tabs[(current + step) % widget.tabs.length].id;
    widget.onSelect(next);
    _node(next).requestFocus();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Material(
        color: widget.palette.surface,
        borderRadius: BorderRadius.circular(widget.radius),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: _onKey,
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 4,
                children: <Widget>[
                  for (final PaywallTabItem tab in widget.tabs)
                    Expanded(child: _tab(tab)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _tab(PaywallTabItem tab) {
    final bool selected = tab.id == widget.selectedId;
    final PaywallPalette palette = widget.palette;
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      enabled: widget.enabled,
      child: Material(
        color: selected ? palette.accent : Colors.transparent,
        clipBehavior: Clip.antiAlias,
        borderRadius: BorderRadius.circular(widget.radius),
        child: InkWell(
          key: ValueKey<String>('monaryo.paywall.tab.${tab.id}'),
          focusNode: _node(tab.id),
          focusColor: palette.accent.withValues(alpha: 0.24),
          onTap: widget.enabled ? () => widget.onSelect(tab.id) : null,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Center(
                child: Text(
                  tab.label,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: selected ? palette.onAccent : palette.text,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
