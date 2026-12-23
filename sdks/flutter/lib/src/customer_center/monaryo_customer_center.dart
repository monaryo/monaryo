import 'dart:async';

import 'package:flutter/material.dart';

import '../errors.dart';
import '../logging.dart';
import '../models/customer_info.dart';
import '../models/store_messages.dart';
import '../monaryo.dart';
import '../paywall/paywall_render_model.dart';
import '../sdk_language.dart';
import 'customer_center_controller.dart';
import 'customer_center_flow.dart';
import 'customer_center_flow_view.dart';
import 'customer_center_render_model.dart';
import 'customer_center_strings.dart';

/// Abonenin aboneliklerini gösteren ve yönetme, geri yükleme, destek
/// eylemlerini sunan hazır ekran (Customer Center).
///
/// ```dart
/// await showMonaryoCustomerCenter(
///   context,
///   options: const CustomerCenterOptions(supportEmail: 'destek@acme.com'),
///   onOpenUrl: (Uri url) => launchUrl(url), // ör. url_launcher
/// );
/// ```
///
/// * Abonelik bilgisi [Monaryo.getCustomerInfo] ile alınır ve
///   [Monaryo.customerInfoStream] ile güncel tutulur; yükleniyor, boş ve
///   hata (yeniden dene) durumları çizilir.
/// * "Aboneliği yönet" App Store/Google Play abonelik sayfasını,
///   "Destekle iletişime geç" destek e-postasını/sayfasını [onOpenUrl] ile
///   açar. SDK ek bağımlılık getirmemek için bağlantı açmaz; [onOpenUrl]
///   verilmezse bu eylemler gösterilmez.
/// * Web aboneliği (Stripe, Paddle, iyzico) App Store ya da Google Play
///   sayfasında yönetilemez: [getWebManagementUrl] verilirse "Web aboneliğini
///   yönet" gösterilir, verilmezse nasıl yönetileceği açıklanır.
/// * "Aboneliği iptal et" ve "İade iste" yalnız konsolda ilgili akış açıksa
///   görünür (sözleşme 3.14): neden anketi, nedene göre teklif ve mağazanın
///   sayfası. Her adımda doğrudan mağazaya geçilebilir; ayar 3 saniyede
///   okunamazsa mağaza sayfası beklemeden açılır.
/// * iOS'ta Apple satın alımının iadesi StoreKit'in uygulama içi iade ekranıyla
///   (`beginRefundRequest`, iOS 15+) istenir; ekran açılamazsa (macOS, eski
///   iOS, hata) Apple'ın iade sayfası [onOpenUrl] ile açılır. Google Play iade
///   isteğini uygulamaya açmadığından Android'de Google'ın sayfası açılır.
/// * Açık/koyu tema cihaz ayarını izler; metinler dinamik yazı boyutuna
///   uyar ve ekran okuyucu etiketleri taşır.
class MonaryoCustomerCenter extends StatefulWidget {
  /// Yeni bir [MonaryoCustomerCenter] oluşturur.
  const MonaryoCustomerCenter({
    super.key,
    this.options = const CustomerCenterOptions(),
    this.onOpenUrl,
    this.onDismiss,
    this.onRestoreCompleted,
    this.onError,
    this.monaryo,
    this.getWebManagementUrl,
  });

  /// Destek, yerel ayar ve metin seçenekleri.
  final CustomerCenterOptions options;

  /// Yönetim ve destek bağlantılarını açar (ör. `url_launcher` ile
  /// `launchUrl(url, mode: LaunchMode.externalApplication)`).
  final ValueChanged<Uri>? onOpenUrl;

  /// Kapat düğmesine basıldığında çağrılır. Verilmezse
  /// `Navigator.maybePop` çağrılır.
  final VoidCallback? onDismiss;

  /// Geri yükleme tamamlandığında güncel [CustomerInfo] ile çağrılır.
  final ValueChanged<CustomerInfo>? onRestoreCompleted;

  /// Bilgi alınamadığında ya da geri yükleme başarısız olduğunda çağrılır.
  final ValueChanged<MonaryoException>? onError;

  /// Kullanılacak SDK örneği; verilmezse [Monaryo.instance].
  final Monaryo? monaryo;

  /// Web aboneliği için yönetim adresini kendi sunucunuzdan alır; dönen `https`
  /// adres [onOpenUrl] ile açılır.
  ///
  /// Adresi sunucunuz, oturumu doğrulanmış kullanıcı için gizli anahtarla
  /// (`POST /sdk/v1/subscribers/{appUserId}/management-session`) üretmelidir.
  /// Gizli anahtarı (`msk_`) uygulamaya koymayın.
  final Future<Uri> Function()? getWebManagementUrl;

  @override
  State<MonaryoCustomerCenter> createState() => _MonaryoCustomerCenterState();
}

/// Customer Center'ı kaydırılabilir bir alt sayfa (modal) olarak gösterir.
///
/// Sayfa kapandığında tamamlanır.
Future<void> showMonaryoCustomerCenter(
  BuildContext context, {
  CustomerCenterOptions options = const CustomerCenterOptions(),
  ValueChanged<Uri>? onOpenUrl,
  ValueChanged<CustomerInfo>? onRestoreCompleted,
  ValueChanged<MonaryoException>? onError,
  Monaryo? monaryo,
  Future<Uri> Function()? getWebManagementUrl,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (BuildContext sheetContext) => FractionallySizedBox(
    heightFactor: 0.9,
    child: MonaryoCustomerCenter(
      options: options,
      onOpenUrl: onOpenUrl,
      onRestoreCompleted: onRestoreCompleted,
      onError: onError,
      monaryo: monaryo,
      getWebManagementUrl: getWebManagementUrl,
      onDismiss: () => Navigator.of(sheetContext).pop(),
    ),
  ),
);

class _MonaryoCustomerCenterState extends State<MonaryoCustomerCenter> {
  CustomerInfo? _info;
  MonaryoException? _loadError;
  bool _loading = true;
  bool _restoring = false;
  bool _openingWebManagement = false;
  String? _message;
  StreamSubscription<CustomerInfo>? _subscription;
  CustomerCenterController? _center;

  Monaryo? get _monaryo =>
      widget.monaryo ?? (Monaryo.isConfigured ? Monaryo.instance : null);

  @override
  void initState() {
    super.initState();
    final Monaryo? monaryo = _monaryo;
    if (monaryo == null) {
      const MonaryoException error = MonaryoException(
        code: MonaryoErrorCode.notConfigured,
        message: 'Önce Monaryo.configure çağrılmalı.',
      );
      _loadError = error;
      _loading = false;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => widget.onError?.call(error),
      );
      return;
    }
    _center = CustomerCenterController(monaryo.customerCenterActions)
      ..addListener(_rebuild);
    _subscription = monaryo.customerInfoStream.listen((CustomerInfo info) {
      if (mounted) setState(() => _info = info);
    });
    unawaited(_fetch(monaryo));
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    _center?.dispose();
    super.dispose();
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  Future<void> _retry() async {
    final Monaryo? monaryo = _monaryo;
    if (monaryo == null) return;
    setState(() {
      _loading = true;
      _loadError = null;
    });
    await _fetch(monaryo, forceRefresh: true);
  }

  Future<void> _fetch(Monaryo monaryo, {bool forceRefresh = false}) async {
    try {
      final CustomerInfo info = await monaryo.getCustomerInfo(
        forceRefresh: forceRefresh,
      );
      if (!mounted) return;
      setState(() {
        _info = info;
        _loading = false;
      });
      unawaited(_prepareCenter());
    } on MonaryoException catch (e) {
      _fail(e);
    }
  }

  void _fail(MonaryoException e) {
    MonaryoLog.error('Customer Center yüklenemedi', e);
    widget.onError?.call(e);
    if (!mounted) return;
    setState(() {
      _loadError = e;
      _loading = false;
    });
  }

  Future<void> _restore(CustomerCenterStrings strings) async {
    final Monaryo? monaryo = _monaryo;
    if (monaryo == null || _restoring || _openingWebManagement) return;
    setState(() {
      _restoring = true;
      _message = null;
    });
    try {
      final CustomerInfo info = await monaryo.restorePurchases();
      if (!mounted) return;
      setState(() {
        _info = info;
        _message = info.activeEntitlements.isEmpty
            ? strings.restoreNothingFound
            : strings.restoreSucceeded;
      });
      widget.onRestoreCompleted?.call(info);
    } on MonaryoException catch (e) {
      MonaryoLog.warn('Geri yükleme başarısız', e);
      widget.onError?.call(e);
      if (mounted) setState(() => _message = strings.restoreFailed);
    } finally {
      if (mounted) setState(() => _restoring = false);
    }
  }

  Future<void> _manageWeb(CustomerCenterStrings strings) async {
    final Future<Uri> Function()? load = widget.getWebManagementUrl;
    if (load == null || _restoring || _openingWebManagement) return;
    setState(() {
      _openingWebManagement = true;
      _message = null;
    });
    try {
      final Uri url = await load();
      if (!mounted) return;
      if (!url.isScheme('https') || url.host.isEmpty) {
        throw const FormatException('Yönetim adresi https olmalı.');
      }
      widget.onOpenUrl?.call(url);
    } on Object catch (e, st) {
      MonaryoLog.warn('Web aboneliği yönetim sayfası açılamadı', e, st);
      if (mounted) setState(() => _message = strings.manageFailed);
    } finally {
      if (mounted) setState(() => _openingWebManagement = false);
    }
  }

  CustomerCenterRenderModel _model(CustomerInfo info, Locale locale) =>
      CustomerCenterRenderModel.build(
        info: info,
        platform: _monaryo!.platform,
        locale: locale,
        options: widget.options,
        canOpenUrls: widget.onOpenUrl != null,
        canManageWebSubscription: widget.getWebManagementUrl != null,
        deviceStore: _monaryo!.usesAmazonAppstore ? Store.amazon : null,
        centerConfig: _center?.config,
      );

  /// İptal ve iade akışının ayarını okur; liste bu sırada kullanılabilir.
  Future<void> _prepareCenter() async {
    final CustomerInfo? info = _info;
    if (info == null || !mounted) return;
    final Locale locale = _locale(context);
    final CustomerCenterRenderModel model = _model(info, locale);
    await _center?.prepare(
      model.cancelTarget ?? model.refundTarget,
      locale: locale.toLanguageTag(),
    );
  }

  Future<void> _startFlow(
    CustomerCenterFlowKind kind,
    CustomerCenterTarget? target,
  ) async {
    final CustomerCenterController? center = _center;
    if (center == null || target == null || _restoring) return;
    setState(() => _message = null);
    _handle(
      await center.start(
        kind,
        target,
        locale: _locale(context).toLanguageTag(),
      ),
    );
  }

  Future<void> _acceptOffer() async {
    setState(() => _message = null);
    _handle(await _center!.accept());
  }

  void _handle(CustomerCenterOutcome outcome) {
    if (!mounted) return;
    final CustomerInfo info = _info!;
    final CustomerCenterRenderModel model = _model(info, _locale(context));
    final CustomerCenterStrings strings = model.strings;
    switch (outcome) {
      case CenterStay():
        return;
      case CenterOpenStore(:final CustomerCenterFlowKind kind):
        final CustomerCenterAction? action = model.action(
          kind == CustomerCenterFlowKind.cancel
              ? CustomerCenterActionType.cancelSubscription
              : CustomerCenterActionType.requestRefund,
        );
        final bool web =
            widget.getWebManagementUrl != null &&
            kind == CustomerCenterFlowKind.cancel &&
            model.activeRows.any(
              (CustomerCenterRow r) =>
                  r.store.isWeb &&
                  r.store.name == model.cancelTarget?.store &&
                  r.productId == model.cancelTarget?.productId,
            );
        final Uri? url =
            action?.url ??
            model.action(CustomerCenterActionType.manageSubscription)?.url;
        final CustomerCenterTarget? refund = model.refundTarget;
        if (web) {
          unawaited(_manageWeb(strings));
        } else if (kind == CustomerCenterFlowKind.refund &&
            refund != null &&
            refund.store == Store.apple.name &&
            Theme.of(context).platform == TargetPlatform.iOS) {
          unawaited(_requestAppleRefund(refund.productId, url));
        } else if (url != null) {
          widget.onOpenUrl?.call(url);
        }
      case CenterOpenUrl(:final Uri url):
        widget.onOpenUrl?.call(url);
      case CenterContactSupport():
        final Uri? url = CustomerCenterRenderModel.supportUri(
          options: _supportOptions(),
          strings: strings,
          appUserId: info.appUserId,
        );
        if (url != null) widget.onOpenUrl?.call(url);
      case CenterFinished(:final CustomerCenterResult result):
        setState(() {
          _info = outcome.info ?? _info;
          _message = switch (result) {
            CustomerCenterResult.applied => strings.flowOfferApplied,
            CustomerCenterResult.planChanged => strings.flowPlanChanged,
            CustomerCenterResult.accessGranted => strings.flowAccessGranted,
            CustomerCenterResult.pending => strings.flowOfferPending,
          };
        });
      case CenterFailed(:final MonaryoException error):
        MonaryoLog.warn('Müşteri merkezi teklifi uygulanamadı', error);
        widget.onError?.call(error);
        setState(() => _message = strings.flowOfferFailed);
        return;
    }
    unawaited(_prepareCenter());
  }

  /// App Store iade ekranını açar; açılamazsa [fallback] (Apple'ın iade sayfası)
  /// açılır.
  Future<void> _requestAppleRefund(String productId, Uri? fallback) async {
    final RefundRequestStatus status = await Monaryo.beginRefundRequest(
      productId,
    );
    if (!mounted) return;
    switch (status) {
      case RefundRequestStatus.success:
      case RefundRequestStatus.userCancelled:
        return;
      case RefundRequestStatus.unavailable:
      case RefundRequestStatus.error:
        if (fallback != null) widget.onOpenUrl?.call(fallback);
    }
  }

  /// Konsoldaki destek adresi; yoksa uygulamanın verdiği.
  CustomerCenterOptions _supportOptions() {
    final CustomerCenterConfig? config = _center?.config;
    if (config?.supportEmail == null && config?.supportUrl == null) {
      return widget.options;
    }
    return CustomerCenterOptions(
      supportEmail: config!.supportEmail,
      supportUrl: Uri.tryParse(config.supportUrl ?? ''),
    );
  }

  void _dismiss() {
    final VoidCallback? onDismiss = widget.onDismiss;
    if (onDismiss != null) {
      onDismiss();
    } else {
      unawaited(Navigator.maybePop(context));
    }
  }

  Locale _locale(BuildContext context) {
    // Sistem dili değiştiğinde yeniden çizilmek için bağımlılık kaydedilir.
    Localizations.maybeLocaleOf(context);
    return widget.options.localeOverride ??
        View.of(context).platformDispatcher.locale;
  }

  @override
  Widget build(BuildContext context) {
    final Locale locale = _locale(context);
    final CustomerCenterStrings strings =
        widget.options.strings ??
        CustomerCenterStrings.forLanguage(locale.languageCode);
    final Brightness brightness = MediaQuery.platformBrightnessOf(context);
    final ThemeData parent = Theme.of(context);
    // Tema cihazın açık/koyu ayarını izler; uygulamanın ana rengi korunur.
    final ThemeData theme = parent.brightness == brightness
        ? parent
        : ThemeData.from(
            colorScheme: ColorScheme.fromSeed(
              seedColor: parent.colorScheme.primary,
              brightness: brightness,
            ),
            textTheme: parent.textTheme,
          );

    final Widget body;
    final CustomerInfo? info = _info;
    final CustomerCenterFlowSession? session = _center?.session;
    if (info != null && session != null) {
      final CustomerCenterController center = _center!;
      body = CustomerCenterFlowView(
        key: ValueKey<String>(session.sessionId),
        session: session,
        strings: strings,
        busy: center.busy,
        message: _message,
        onAnswer: (String reasonId, String? comment) =>
            _handle(center.answer(reasonId, comment: comment)),
        onAccept: _acceptOffer,
        onContinue: () {
          _message = null;
          _handle(center.skip());
        },
        onBack: () {
          _message = null;
          center.close();
          unawaited(_prepareCenter());
        },
      );
    } else if (info != null) {
      final CustomerCenterRenderModel model = _model(info, locale);
      body = _LoadedView(
        model: model,
        restoring: _restoring,
        openingWebManagement: _openingWebManagement,
        startingFlow: _center?.busy ?? false,
        message: _message,
        onCancel: () =>
            _startFlow(CustomerCenterFlowKind.cancel, model.cancelTarget),
        onRefund: () =>
            _startFlow(CustomerCenterFlowKind.refund, model.refundTarget),
        onRestore: () => _restore(strings),
        onManageWeb: () => _manageWeb(strings),
        onOpenUrl: (Uri url) => widget.onOpenUrl?.call(url),
      );
    } else if (_loading || _loadError == null) {
      body = Center(
        child: Semantics(
          label: strings.loading,
          liveRegion: true,
          child: const CircularProgressIndicator(),
        ),
      );
    } else {
      body = _ErrorView(strings: strings, onRetry: _retry);
    }

    // SDK metinlerinin dili uygulamanınkinden farklı olabilir. Metinleri uygulama
    // verdiyse ya da dil SDK'da yoksa uygulamanın yönü korunur.
    final String? language = widget.options.strings == null
        ? matchSdkLanguage(locale.languageCode)
        : null;
    final TextDirection direction = language == null
        ? Directionality.of(context)
        : PaywallRenderModel.isRtlLanguage(language)
        ? TextDirection.rtl
        : TextDirection.ltr;

    return Theme(
      data: theme,
      child: Directionality(
        textDirection: direction,
        child: Material(
          color: theme.colorScheme.surface,
          child: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(20, 8, 8, 8),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Semantics(
                          header: true,
                          child: Text(
                            strings.title,
                            style: theme.textTheme.titleLarge,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: strings.close,
                        onPressed: _dismiss,
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
                Expanded(child: body),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LoadedView extends StatelessWidget {
  const _LoadedView({
    required this.model,
    required this.restoring,
    required this.openingWebManagement,
    required this.startingFlow,
    required this.message,
    required this.onCancel,
    required this.onRefund,
    required this.onRestore,
    required this.onManageWeb,
    required this.onOpenUrl,
  });

  final CustomerCenterRenderModel model;
  final bool restoring;
  final bool openingWebManagement;
  final bool startingFlow;
  final String? message;
  final VoidCallback onCancel;
  final VoidCallback onRefund;
  final VoidCallback onRestore;
  final VoidCallback onManageWeb;
  final ValueChanged<Uri> onOpenUrl;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final CustomerCenterStrings strings = model.strings;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        _SectionHeader(strings.activeHeader),
        if (model.isEmpty)
          Semantics(
            container: true,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(strings.emptyTitle, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(
                    strings.emptyMessage,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          )
        else
          for (final CustomerCenterRow row in model.activeRows)
            _SubscriptionTile(row: row),
        if (model.pastRows.isNotEmpty) ...<Widget>[
          const SizedBox(height: 8),
          _SectionHeader(strings.pastHeader),
          for (final CustomerCenterRow row in model.pastRows)
            _SubscriptionTile(row: row),
        ],
        for (final String notice in <String>[
          ?model.webManagementNotice,
          ?model.amazonManagementNotice,
        ])
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
            child: Text(
              notice,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        const SizedBox(height: 16),
        Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: <Widget>[
              for (final CustomerCenterAction action in model.actions)
                _ActionTile(
                  action: action,
                  busy: switch (action.type) {
                    CustomerCenterActionType.restorePurchases => restoring,
                    CustomerCenterActionType.manageWebSubscription =>
                      openingWebManagement,
                    _ => false,
                  },
                  enabled: !restoring && !openingWebManagement && !startingFlow,
                  onTap: () {
                    final Uri? url = action.url;
                    if (action.type ==
                        CustomerCenterActionType.restorePurchases) {
                      onRestore();
                    } else if (action.type ==
                        CustomerCenterActionType.manageWebSubscription) {
                      onManageWeb();
                    } else if (action.type ==
                        CustomerCenterActionType.cancelSubscription) {
                      onCancel();
                    } else if (action.type ==
                        CustomerCenterActionType.requestRefund) {
                      onRefund();
                    } else if (url != null) {
                      onOpenUrl(url);
                    }
                  },
                ),
            ],
          ),
        ),
        if (message != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Semantics(
              liveRegion: true,
              child: Text(
                message!,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium,
              ),
            ),
          ),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
      child: Semantics(
        header: true,
        child: Text(
          text,
          style: theme.textTheme.labelLarge?.copyWith(
            color: theme.colorScheme.primary,
          ),
        ),
      ),
    );
  }
}

class _SubscriptionTile extends StatelessWidget {
  const _SubscriptionTile({required this.row});

  final CustomerCenterRow row;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final bool healthy = row.status == SubscriptionStatus.active;
    final bool warning = row.kind == CustomerCenterRowKind.active && !healthy;
    final Color statusColor = warning
        ? colors.error
        : (healthy ? colors.primary : colors.onSurfaceVariant);
    return Semantics(
      container: true,
      label: row.semanticLabel,
      excludeSemantics: true,
      child: Card(
        margin: const EdgeInsets.only(bottom: 8),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(
                    child: Text(
                      row.productId,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  if (row.badge != null) ...<Widget>[
                    const SizedBox(width: 8),
                    _Badge(row.badge!),
                  ],
                ],
              ),
              const SizedBox(height: 4),
              Text(
                row.statusLabel,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: statusColor,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (row.dateLabel != null) ...<Widget>[
                const SizedBox(height: 2),
                Text(row.dateLabel!, style: theme.textTheme.bodyMedium),
              ],
              const SizedBox(height: 2),
              Text(
                row.storeLabel,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.tertiaryContainer,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        child: Text(
          text,
          style: Theme.of(
            context,
          ).textTheme.labelSmall?.copyWith(color: colors.onTertiaryContainer),
        ),
      ),
    );
  }
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({
    required this.action,
    required this.busy,
    required this.enabled,
    required this.onTap,
  });

  final CustomerCenterAction action;
  final bool busy;
  final bool enabled;
  final VoidCallback onTap;

  IconData get _icon => switch (action.type) {
    CustomerCenterActionType.manageSubscription ||
    CustomerCenterActionType.manageWebSubscription => Icons.manage_accounts,
    CustomerCenterActionType.cancelSubscription => Icons.cancel_outlined,
    CustomerCenterActionType.requestRefund => Icons.receipt_long,
    CustomerCenterActionType.restorePurchases => Icons.restore,
    CustomerCenterActionType.contactSupport => Icons.support_agent,
  };

  @override
  Widget build(BuildContext context) {
    // İptal ve iade önce akışı açar; bağlantı olarak duyurulmaz.
    final bool opensLink = switch (action.type) {
      CustomerCenterActionType.manageWebSubscription => true,
      CustomerCenterActionType.cancelSubscription ||
      CustomerCenterActionType.requestRefund => false,
      _ => action.url != null,
    };
    return Semantics(
      button: true,
      link: opensLink,
      child: ListTile(
        enabled: enabled,
        leading: Icon(_icon),
        title: Text(action.label),
        trailing: busy
            ? const SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : (opensLink ? const Icon(Icons.open_in_new, size: 18) : null),
        onTap: enabled ? onTap : null,
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.strings, required this.onRetry});

  final CustomerCenterStrings strings;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.cloud_off, size: 40, color: theme.colorScheme.error),
            const SizedBox(height: 12),
            Semantics(
              liveRegion: true,
              child: Text(
                strings.loadFailed,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyLarge,
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(onPressed: onRetry, child: Text(strings.retry)),
          ],
        ),
      ),
    );
  }
}
