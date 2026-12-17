import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import '../checkout/checkout_page.dart';
import '../errors.dart';
import '../logging.dart';
import '../models/customer_info.dart';
import '../models/flow_document.dart';
import '../models/offerings.dart';
import '../models/paywall_document.dart';
import '../monaryo.dart';
import '../paywall/document_widgets.dart';
import '../paywall/monaryo_paywall.dart';
import '../paywall/paywall_render_model.dart';
import '../paywall/paywall_video.dart';
import 'flow_render_model.dart';
import 'flow_session.dart';

/// Karşılama akışını (`contracts/flow-v1.json`) yerel Flutter bileşenleriyle
/// çizen widget.
///
/// ```dart
/// final MonaryoFlow flow = await Monaryo.instance.getFlow('onboarding');
/// // Widget ağacında:
/// MonaryoFlowView(
///   flow: flow,
///   onFinished: (FlowResult result) => setState(() => _onboarded = true),
///   onRequestNotifications: requestNotificationPermission,
///   onOpenUrl: (Uri url) => launchUrl(url), // ör. url_launcher
/// )
/// ```
///
/// Tam ekran açmak için [Monaryo.presentFlow] kullanın.
///
/// * Ekran ve yanıt olayları (`flow_*`) kendiliğinden gönderilir. Widget, akış
///   bitmeden ağaçtan kaldırılırsa `flow_dismissed` gönderilir, [onFinished]
///   çağrılmaz.
/// * `showPaywall` eylemi yerleşimin paywall'unu en üstteki [Navigator]
///   üzerinde açar; paywall gösterilemezse akış sürer.
/// * Sistem geri hareketi ve Escape tuşu önceki ekrana döner; ilk ekranda
///   belge izin veriyorsa akışı kapatır.
/// * Yerel ayar, yazı yönü (RTL) ve açık/koyu palet [MonaryoPaywall] ile aynı
///   kurallarla seçilir.
class MonaryoFlowView extends StatelessWidget {
  /// Yeni bir [MonaryoFlowView] oluşturur.
  const MonaryoFlowView({
    super.key,
    required this.flow,
    required this.onFinished,
    this.onRequestNotifications,
    this.onOpenUrl,
    this.monaryo,
    this.locale,
    this.videoBuilder,
  });

  /// Çizilecek akış (bkz. [Monaryo.getFlow]).
  final MonaryoFlow flow;

  /// Akış tamamlandığında ya da kapatıldığında bir kez çağrılır. Widget'ı
  /// kaldırmak uygulamaya aittir.
  final ValueChanged<FlowResult> onFinished;

  /// `requestNotifications` eyleminde çağrılır: izin penceresini uygulama açar
  /// ve iznin verilip verilmediğini döndürür. SDK izin istemez; verilmezse akış
  /// hemen sürer.
  final Future<bool> Function()? onRequestNotifications;

  /// Bağlantılara basıldığında çağrılır (ör. `url_launcher` ile
  /// `launchUrl(url, mode: LaunchMode.externalApplication)`); akıştan açılan
  /// paywall'da da kullanılır. Verilmezse Flutter web ve masaüstünde sistem
  /// tarayıcısı açılır; iOS ve Android'de SDK bağlantı açamadığından bağlantı
  /// düğmeleri dokunulamaz çizilir.
  final ValueChanged<Uri>? onOpenUrl;

  /// Kullanılacak SDK örneği; verilmezse [Monaryo.instance].
  final Monaryo? monaryo;

  /// Cihaz yerine kullanılacak yerel ayar; akıştan açılan paywall'a da iletilir.
  final Locale? locale;

  /// Akıştan açılan paywall'daki videonun oynatıcısı; bkz.
  /// [MonaryoPaywall.videoBuilder].
  final PaywallVideoBuilder? videoBuilder;

  @override
  Widget build(BuildContext context) => _FlowPage(
    key: ValueKey<(String, int)>((flow.id, flow.version)),
    view: this,
  );
}

/// [view] içeriğini en üstteki [navigator] üzerinde tam ekran açar; akış
/// kapanınca sonucu döndürür. [Monaryo.presentFlow] kullanır.
Future<FlowResult> pushFlowRoute(
  NavigatorState navigator, {
  required MonaryoFlow flow,
  required Monaryo monaryo,
  Future<bool> Function()? onRequestNotifications,
  ValueChanged<Uri>? onOpenUrl,
  Locale? locale,
  PaywallVideoBuilder? videoBuilder,
}) async {
  FlowSession? session;
  late final MaterialPageRoute<FlowResult> route;
  route = MaterialPageRoute<FlowResult>(
    fullscreenDialog: true,
    builder: (BuildContext context) => _FlowPage(
      view: MonaryoFlowView(
        flow: flow,
        monaryo: monaryo,
        onRequestNotifications: onRequestNotifications,
        onOpenUrl: onOpenUrl,
        locale: locale,
        videoBuilder: videoBuilder,
        onFinished: (FlowResult result) => _closeRoute(route, result),
      ),
      onSession: (FlowSession s) => session = s,
    ),
  );
  final FlowResult? result = await navigator.push<FlowResult>(route);
  if (result != null) return result;
  // Sayfayı uygulama kendisi kaldırdı.
  session?.close();
  return session?.result ??
      FlowResult(
        status: FlowResultStatus.dismissed,
        answers: const <String, List<String>>{},
        lastScreenId: flow.document.screens.first.id,
      );
}

/// Yalnız [route] sayfasını kapatır; üzerinde başka sayfa varsa o kalır.
void _closeRoute<T>(Route<T> route, [T? result]) {
  final NavigatorState? navigator = route.navigator;
  if (navigator == null || !route.isActive) return;
  if (route.isCurrent) {
    navigator.pop<T>(result);
  } else {
    navigator.removeRoute<T>(route, result);
  }
}

class _FlowPage extends StatefulWidget {
  const _FlowPage({super.key, required this.view, this.onSession});

  final MonaryoFlowView view;

  /// Oluşan oturumu bildirir.
  final ValueChanged<FlowSession>? onSession;

  @override
  State<_FlowPage> createState() => _FlowPageState();
}

class _FlowPageState extends State<_FlowPage> {
  late final FlowSession _session;
  final GlobalKey _titleKey = GlobalKey();
  int _focusedVisit = 0;
  bool _disposing = false;

  /// Süren paywall ya da izin eylemini başlatan bileşen; ilerleme göstergesi
  /// onun üzerinde çizilir.
  Object? _pressed;

  MonaryoFlowView get _view => widget.view;

  Monaryo? get _monaryo =>
      _view.monaryo ?? (Monaryo.isConfigured ? Monaryo.instance : null);

  /// Bağlantı açıcı; bu platformda açılamıyorsa `null`.
  ValueChanged<Uri>? get _linkOpener {
    final ValueChanged<Uri>? custom = _view.onOpenUrl;
    if (custom != null) return custom;
    final bool supported =
        kIsWeb ||
        defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux;
    return supported ? _openInBrowser : null;
  }

  @override
  void initState() {
    super.initState();
    _session = FlowSession(
      document: _view.flow.document,
      onEvent: _track,
      onFinished: (FlowResult result) {
        if (mounted && !_disposing) _view.onFinished(result);
      },
      showPaywall: _showPaywall,
      openUrl: (Uri url) => _linkOpener?.call(url),
      requestNotifications: _view.onRequestNotifications == null
          ? null
          : () async => await _view.onRequestNotifications?.call() ?? false,
    )..addListener(_onSessionChanged);
    widget.onSession?.call(_session);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _session.start();
    });
  }

  @override
  void dispose() {
    // `mounted`, dispose bitene dek `true` kalır; kaldırılan widget sonuç
    // bildirmez.
    _disposing = true;
    _session
      ..removeListener(_onSessionChanged)
      // Ağaçtan kaldırılma da tamamlamadan kapatmadır.
      ..close()
      ..dispose();
    super.dispose();
  }

  void _onSessionChanged() {
    if (!mounted) return;
    setState(() {});
    if (_focusedVisit == _session.visit) return;
    _focusedVisit = _session.visit;
    // Ekran okuyucu odağı yeni ekranın başlığına taşınır.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _titleKey.currentContext?.findRenderObject()?.sendSemanticsEvent(
        const FocusSemanticEvent(),
      );
    });
  }

  Locale get _locale =>
      _view.locale ?? WidgetsBinding.instance.platformDispatcher.locale;

  void _track(FlowSessionEvent event) {
    final Monaryo? monaryo = _monaryo;
    if (monaryo == null) return;
    final String locale = _locale.toLanguageTag();
    unawaited(() async {
      try {
        await monaryo.trackFlowEvent(
          event.type,
          flow: _view.flow,
          sessionId: _session.sessionId,
          sequence: event.sequence,
          screenId: event.screenId,
          questionId: event.questionId,
          optionIds: event.optionIds,
          locale: locale,
        );
      } on Object catch (e, st) {
        MonaryoLog.warn(
          'Akış olayı kaydedilemedi (${event.type.wireName})',
          e,
          st,
        );
      }
    }());
  }

  void _openInBrowser(Uri url) {
    unawaited(
      openInSystemBrowser(url).then<void>(
        (_) {},
        onError: (Object e, StackTrace st) =>
            MonaryoLog.warn('Bağlantı açılamadı', e, st),
      ),
    );
  }

  /// Yerleşimin paywall'unu açar ve kapanmasını bekler. Gösterilemeyecek
  /// paywall için sayfa açılmadan hata fırlatılır; oturum akışı sürdürür.
  Future<void> _showPaywall(String placement) async {
    final Monaryo monaryo = _monaryo ?? Monaryo.instance;
    if (monaryo.observerMode) throw Monaryo.observerModeActive;
    final Offerings offerings = await monaryo.getOfferings(
      placement: placement,
    );
    if (!mounted) return;
    final Offering? offering = offerings.current;
    if (offering == null) {
      throw MonaryoException(
        code: MonaryoErrorCode.paywallNotFound,
        message: '`$placement` yerleşiminde geçerli teklif yok.',
      );
    }
    PaywallRenderModel.build(
      offering: offering,
      locale: _locale,
      brightness: MediaQuery.platformBrightnessOf(context),
    );
    late final MaterialPageRoute<void> route;
    route = MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (BuildContext context) => MonaryoPaywall(
        offering: offering,
        monaryo: monaryo,
        locale: _view.locale,
        onOpenUrl: _linkOpener,
        videoBuilder: _view.videoBuilder,
        onPurchaseCompleted: (CustomerInfo _) => _closeRoute(route),
        onRestoreCompleted: (CustomerInfo _) => _closeRoute(route),
        onDismiss: () => _closeRoute(route),
      ),
    );
    await Navigator.of(context, rootNavigator: true).push<void>(route);
  }

  void _perform(Object source, FlowAction action) {
    _pressed = source;
    unawaited(_session.perform(action));
  }

  void _select(FlowChoiceComponent question, FlowOption option) {
    _pressed = option;
    unawaited(_session.select(question, option));
  }

  @override
  Widget build(BuildContext context) {
    // Sistem dili değiştiğinde yeniden çizilmek için bağımlılık kaydedilir.
    Localizations.maybeLocaleOf(context);
    final FlowRenderModel model = FlowRenderModel.build(
      document: _session.document,
      locale: _locale,
      brightness: MediaQuery.platformBrightnessOf(context),
    );
    final List<FlowComponent> components = _session.screen.components;
    int pinnedStart = components.length;
    while (pinnedStart > 0 &&
        components[pinnedStart - 1] is FlowButtonComponent) {
      pinnedStart--;
    }
    final bool hasTitle = components.any(
      (FlowComponent c) => c is FlowTitleComponent,
    );
    bool titleKeyUsed = !hasTitle;
    List<Widget> build(Iterable<FlowComponent> part) => <Widget>[
      for (final FlowComponent component in part)
        if (component is FlowTitleComponent && !titleKeyUsed)
          () {
            titleKeyUsed = true;
            return _component(model, component, key: _titleKey);
          }()
        else
          _component(model, component),
    ];

    final List<Widget> scrolling = build(components.take(pinnedStart));
    final List<Widget> pinned = build(components.skip(pinnedStart));
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? _) {
        if (!didPop) _session.systemBack();
      },
      child: CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.escape): _session.systemBack,
        },
        child: Focus(
          autofocus: true,
          skipTraversal: true,
          child: Directionality(
            textDirection: model.textDirection,
            child: Material(
              color: model.palette.background,
              child: DefaultTextStyle.merge(
                style: TextStyle(color: model.palette.text),
                child: SafeArea(
                  child: LayoutBuilder(
                    builder: (BuildContext context, BoxConstraints box) =>
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            _TopBar(
                              model: model,
                              session: _session,
                              maxTextWidth: box.maxWidth * 0.45,
                            ),
                            Expanded(
                              // Yeni ziyarette kaydırma konumu başa döner.
                              child: SingleChildScrollView(
                                key: ValueKey<int>(_session.visit),
                                padding: const EdgeInsets.fromLTRB(
                                  20,
                                  12,
                                  20,
                                  16,
                                ),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: scrolling,
                                ),
                              ),
                            ),
                            if (pinned.isNotEmpty)
                              // Büyük yazı boyutunda düğmeler içeriği örtmesin
                              // diye alan sınırlanır ve kendi içinde kayar.
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxHeight: box.maxHeight * 0.5,
                                ),
                                child: SingleChildScrollView(
                                  key: const ValueKey<String>(
                                    'monaryo.flow.pinned',
                                  ),
                                  padding: const EdgeInsets.fromLTRB(
                                    20,
                                    8,
                                    20,
                                    12,
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: pinned,
                                  ),
                                ),
                              ),
                          ],
                        ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _component(
    FlowRenderModel model,
    FlowComponent component, {
    Key? key,
  }) {
    final PaywallPalette palette = model.palette;
    switch (component) {
      case FlowIconComponent(:final PaywallFeatureIcon icon):
        return Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 16),
          child: ExcludeSemantics(
            child: Icon(
              DocumentFeatureRow.iconData(icon),
              size: 56,
              color: palette.accent,
            ),
          ),
        );
      case final FlowImageComponent image:
        final Uri? url = Uri.tryParse(image.url);
        if (url == null || !url.isScheme('https')) {
          return const SizedBox.shrink();
        }
        final String alt = image.altKey == null
            ? ''
            : model.text(image.altKey!);
        return DocumentImage(
          block: PaywallImageBlock(
            url: image.url,
            aspectRatio: image.aspectRatio,
            fit: image.fit,
            semanticLabel: alt.isEmpty ? null : alt,
          ),
          radius: model.cornerRadius,
        );
      case FlowTitleComponent(:final String textKey):
        return _text(
          model.text(textKey),
          TextStyle(
            fontSize: 26,
            fontWeight: FontWeight.w700,
            height: 1.2,
            color: palette.text,
          ),
          key: key,
          header: true,
        );
      case FlowSubtitleComponent(:final String textKey):
        return _text(
          model.text(textKey),
          TextStyle(fontSize: 16, height: 1.35, color: palette.secondaryText),
        );
      case FlowTextComponent(:final String textKey):
        return _text(
          model.text(textKey),
          TextStyle(fontSize: 14, height: 1.4, color: palette.text),
          align: TextAlign.start,
        );
      case FlowFeaturesComponent(:final List<PaywallFeature> items):
        return Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              for (final PaywallFeature item in items)
                DocumentFeatureRow(
                  icon: item.icon,
                  title: model.text(item.titleKey),
                  body: item.bodyKey == null ? null : model.text(item.bodyKey!),
                  palette: palette,
                ),
            ],
          ),
        );
      case FlowSpacerComponent(:final int size):
        return SizedBox(height: size.toDouble());
      case final FlowChoiceComponent question:
        return _question(model, question);
      case final FlowButtonComponent button:
        final bool isLink = button.action is FlowOpenUrlAction;
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: _FlowButton(
            label: model.text(button.textKey),
            style: button.style,
            palette: palette,
            radius: model.cornerRadius,
            isLink: isLink,
            busy: _session.isBusy && identical(_pressed, button),
            onPressed:
                _session.isEnabled(button.action) &&
                    (!isLink || _linkOpener != null)
                ? () => _perform(button, button.action)
                : null,
          ),
        );
    }
  }

  Widget _text(
    String text,
    TextStyle style, {
    Key? key,
    bool header = false,
    TextAlign align = TextAlign.center,
  }) {
    if (text.isEmpty) return const SizedBox.shrink();
    final Widget child = Text(text, textAlign: align, style: style);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: header
          ? Semantics(key: key, container: true, header: true, child: child)
          : child,
    );
  }

  Widget _question(FlowRenderModel model, FlowChoiceComponent question) {
    final String title = question.titleKey == null
        ? ''
        : model.text(question.titleKey!);
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (title.isNotEmpty)
            _text(
              title,
              TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                height: 1.35,
                color: model.palette.text,
              ),
              align: TextAlign.start,
            ),
          for (final (int i, FlowOption option)
              in question.options.indexed) ...<Widget>[
            if (i > 0) const SizedBox(height: 10),
            _OptionTile(
              key: ValueKey<String>(
                'monaryo.flow.option.${question.id}.${option.id}',
              ),
              label: model.text(option.textKey),
              icon: option.icon,
              palette: model.palette,
              radius: model.cornerRadius,
              multiple: question.allowsMultiple,
              selected: _session.isSelected(question, option),
              busy: _session.isBusy && identical(_pressed, option),
              onTap: _session.isBusy ? null : () => _select(question, option),
            ),
          ],
        ],
      ),
    );
  }
}

/// Geri düğmesi, ilerleme çubuğu, atlama ve kapatma düğmeleri.
class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.model,
    required this.session,
    required this.maxTextWidth,
  });

  final FlowRenderModel model;
  final FlowSession session;
  final double maxTextWidth;

  @override
  Widget build(BuildContext context) {
    final PaywallPalette palette = model.palette;
    final FlowDocument document = session.document;
    final FlowSkip? skip = session.screen.skip;
    if (!document.progressBar &&
        !document.closeButton &&
        !session.showsBackButton &&
        skip == null) {
      return const SizedBox(height: 12);
    }
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: Row(
          children: <Widget>[
            if (session.showsBackButton)
              _iconButton(
                'monaryo.flow.back',
                // Yazı yönüne göre kendiliğinden aynalanır.
                Icons.arrow_back,
                model.text(FlowDocument.backTextKey),
                session.isBusy ? null : session.back,
              ),
            Expanded(
              child: document.progressBar
                  ? Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: LinearProgressIndicator(
                        key: const ValueKey<String>('monaryo.flow.progress'),
                        value: session.progress,
                        minHeight: 4,
                        color: palette.accent,
                        backgroundColor: palette.border,
                        borderRadius: BorderRadius.circular(2),
                        semanticsValue:
                            '${session.position}/${document.screens.length}',
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            if (skip != null)
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxTextWidth),
                child: TextButton(
                  key: const ValueKey<String>('monaryo.flow.skip'),
                  onPressed: session.isBusy ? null : session.skip,
                  style: TextButton.styleFrom(
                    foregroundColor: palette.secondaryText,
                    disabledForegroundColor: palette.secondaryText,
                    minimumSize: const Size(48, 48),
                    textStyle: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  child: Text(model.text(skip.textKey)),
                ),
              ),
            if (document.closeButton)
              _iconButton(
                'monaryo.flow.close',
                Icons.close,
                model.closeLabel,
                session.close,
              ),
          ],
        ),
      ),
    );
  }

  Widget _iconButton(
    String key,
    IconData icon,
    String label,
    VoidCallback? onPressed,
  ) => Semantics(
    button: true,
    enabled: onPressed != null,
    label: label,
    excludeSemantics: true,
    onTap: onPressed,
    child: IconButton(
      key: ValueKey<String>(key),
      onPressed: onPressed,
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      icon: Icon(icon, color: model.palette.secondaryText),
    ),
  );
}

class _OptionTile extends StatelessWidget {
  const _OptionTile({
    super.key,
    required this.label,
    required this.icon,
    required this.palette,
    required this.radius,
    required this.multiple,
    required this.selected,
    required this.busy,
    required this.onTap,
  });

  final String label;
  final PaywallFeatureIcon? icon;
  final PaywallPalette palette;
  final double radius;
  final bool multiple;
  final bool selected;
  final bool busy;
  final VoidCallback? onTap;

  IconData get _indicator => multiple
      ? (selected ? Icons.check_box : Icons.check_box_outline_blank)
      : (selected ? Icons.radio_button_checked : Icons.radio_button_unchecked);

  @override
  Widget build(BuildContext context) {
    final PaywallFeatureIcon? leading = icon;
    return Semantics(
      container: true,
      // Tek seçimde radyo düğmesi, çok seçimde onay kutusu olarak okunur.
      inMutuallyExclusiveGroup: multiple ? null : true,
      checked: selected,
      // VoiceOver radyo düğmesinde seçili durumu bekler (Material `Radio` gibi).
      selected:
          !multiple &&
              (defaultTargetPlatform == TargetPlatform.iOS ||
                  defaultTargetPlatform == TargetPlatform.macOS)
          ? selected
          : null,
      enabled: onTap != null,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: palette.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
          side: BorderSide(
            color: selected ? palette.accent : palette.border,
            width: selected ? 2 : 1,
          ),
        ),
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
              child: Row(
                children: <Widget>[
                  if (leading != null) ...<Widget>[
                    Icon(
                      DocumentFeatureRow.iconData(leading),
                      size: 22,
                      color: palette.accent,
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: palette.text,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  if (busy)
                    _Spinner(color: palette.accent)
                  else
                    Icon(
                      _indicator,
                      size: 22,
                      color: selected ? palette.accent : palette.secondaryText,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FlowButton extends StatelessWidget {
  const _FlowButton({
    required this.label,
    required this.style,
    required this.palette,
    required this.radius,
    required this.isLink,
    required this.busy,
    required this.onPressed,
  });

  final String label;
  final FlowButtonStyle style;
  final PaywallPalette palette;
  final double radius;
  final bool isLink;
  final bool busy;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final Color foreground = switch (style) {
      FlowButtonStyle.primary => palette.onAccent,
      FlowButtonStyle.secondary => palette.text,
      FlowButtonStyle.link => palette.accent,
    };
    final bool primary = style == FlowButtonStyle.primary;
    final Widget button = TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: foreground,
        disabledForegroundColor: primary
            ? foreground
            : foreground.withValues(alpha: 0.6),
        backgroundColor: primary ? palette.accent : null,
        disabledBackgroundColor: primary
            ? palette.accent.withValues(alpha: 0.6)
            : null,
        minimumSize: Size.fromHeight(style == FlowButtonStyle.link ? 48 : 52),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        side: style == FlowButtonStyle.secondary
            ? BorderSide(color: palette.border)
            : null,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
        ),
        textStyle: TextStyle(
          fontSize: style == FlowButtonStyle.link ? 15 : 17,
          fontWeight: FontWeight.w600,
        ),
      ),
      child: busy
          ? _Spinner(color: foreground, label: label)
          : Text(label, textAlign: TextAlign.center),
    );
    return isLink ? Semantics(link: true, child: button) : button;
  }
}

class _Spinner extends StatelessWidget {
  const _Spinner({required this.color, this.label});

  final Color color;
  final String? label;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 22,
    height: 22,
    child: CircularProgressIndicator(
      strokeWidth: 2.5,
      color: color,
      semanticsLabel: label,
    ),
  );
}
