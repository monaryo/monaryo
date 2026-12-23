import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show FocusSemanticEvent;

import '../errors.dart';
import '../events/paywall_events.dart';
import '../logging.dart';
import '../models/checkout.dart';
import '../models/customer_info.dart';
import '../models/offerings.dart';
import '../models/paywall_document.dart';
import '../monaryo.dart';
import 'document_widgets.dart';
import 'paywall_block_widgets.dart';
import 'paywall_blocks.dart';
import 'paywall_render_model.dart';
import 'paywall_sdk_strings.dart';
import 'paywall_video.dart';

/// Teklife bağlı paywall belgesini (`contracts/paywall-v1.json`) yerel Flutter
/// bileşenleriyle çizen widget.
///
/// ```dart
/// final Offerings offerings = await Monaryo.instance.getOfferings();
/// Navigator.of(context).push(MaterialPageRoute<void>(
///   builder: (_) => MonaryoPaywall(
///     offering: offerings.current!,
///     onPurchaseCompleted: (CustomerInfo info) => Navigator.of(context).pop(),
///     onOpenUrl: (Uri url) => launchUrl(url), // ör. url_launcher
///   ),
/// ));
/// ```
///
/// * CTA mevcut [Monaryo.purchase], "Satın alımları geri yükle"
///   [Monaryo.restorePurchases] akışını çağırır. Satın alma sürerken
///   düğmeler kapalıdır ve ilerleme göstergesi çizilir.
/// * Web ödemesinde (Flutter web ve masaüstü) paketler sunucudan gelen gerçek
///   web fiyatıyla çizilir ve CTA ödeme sayfasını açar. Ödeme beklenirken
///   vazgeçme düğmesi gösterilir; paywall kaldırılınca bekleme biter. Aynı
///   sekmede açılan ödemenin sonucu dönüşte [Monaryo.resumeCheckout] ile alınır.
/// * Paywall göründüğünde `paywall_impression`, CTA'ya basıldığında
///   `purchase_started`, kullanıcı satın almadan kapattığında (kapatma
///   düğmesi ya da sistem geri hareketiyle widget'ın kaldırılması)
///   `paywall_close` olayı gönderilir.
/// * Paywall'un çıkış teklifi varsa kullanıcı satın almadan kapatınca (kapatma
///   düğmesi; Android'de geri tuşu da) sıklık sınırı içinde bir kez gösterilir.
/// * Belgede çıkış anketi (`exitSurvey`) varsa satın almadan kapatınca (çıkış
///   teklifi varsa o da satın alınmadan kapatıldıktan sonra) sıklık sınırı ve
///   örnekleme oranı içinde alt sayfada "neden?" sorusu sorulur. Seçilen yanıt
///   `paywall_survey_response` olayıyla gönderilir; "Geç" olay üretmez.
/// * Yerel ayar, yazı yönü (RTL) ve açık/koyu palet belgedeki kurallarla
///   cihaz ayarlarından seçilir.
/// * Paywall çizilemezse (paywall yok, desteklenmeyen şema, mağazada paket
///   yok) kısa bir mesaj gösterilir ve [onError] çağrılır.
class MonaryoPaywall extends StatefulWidget {
  /// Yeni bir [MonaryoPaywall] oluşturur.
  const MonaryoPaywall({
    super.key,
    required this.offering,
    this.onPurchaseCompleted,
    this.onRestoreCompleted,
    this.onDismiss,
    this.onOpenUrl,
    this.onError,
    this.monaryo,
    this.locale,
    this.purchaseOptions = const PurchaseOptions(),
    this.videoBuilder,
  });

  /// Çizilecek teklif; [Offering.paywall] dolu olmalıdır.
  final Offering offering;

  /// Satın alma Monaryo'da doğrulandığında güncel [CustomerInfo] ile
  /// çağrılır. Paywall kendiliğinden kapanmaz; kapatma uygulamaya aittir.
  final ValueChanged<CustomerInfo>? onPurchaseCompleted;

  /// Geri yükleme tamamlandığında güncel [CustomerInfo] ile çağrılır.
  final ValueChanged<CustomerInfo>? onRestoreCompleted;

  /// Kullanıcı kapatma düğmesine bastığında çağrılır. Verilmezse
  /// `Navigator.maybePop` çağrılır. Çıkış teklifi gösterilecekse paywall yerinde
  /// onunla değişir ve bu geri çağrı çıkış teklifi kapatılınca çağrılır. Çıkış
  /// anketi sorulursa geri çağrı anket kapanınca bir kez çağrılır.
  final VoidCallback? onDismiss;

  /// Kullanım Koşulları ve Gizlilik Politikası bağlantılarına basıldığında
  /// çağrılır; bağlantıyı sistem tarayıcısında açmak uygulamanın işidir (ör.
  /// `url_launcher` ile `launchUrl(url, mode:
  /// LaunchMode.externalApplication)`). SDK ek bağımlılık getirmemek için
  /// bağlantı açmaz: verilmezse bağlantılar metin olarak görünür ancak
  /// dokunulamaz. App Store ve Google Play yönergeleri bu bağlantıların
  /// çalışmasını istediğinden üretimde mutlaka verilmelidir.
  final ValueChanged<Uri>? onOpenUrl;

  /// Paywall çizilemediğinde ya da satın alma/geri yükleme hata verdiğinde
  /// çağrılır. Kullanıcının satın almayı iptal etmesi hata sayılmaz.
  final ValueChanged<MonaryoException>? onError;

  /// Kullanılacak SDK örneği; verilmezse [Monaryo.instance].
  final Monaryo? monaryo;

  /// Yerel ayar seçiminde cihaz yerine kullanılacak yerel ayar (uygulama
  /// içi dil seçimi olan uygulamalar için).
  final Locale? locale;

  /// Web ödemesine iletilen seçenekler (ör. [CheckoutMode.popup], alıcı
  /// bilgisi); iOS, Android ve Test Store'da kullanılmaz. `locale` verilmezse
  /// [MonaryoPaywall.locale] kullanılır.
  final PurchaseOptions purchaseOptions;

  /// Paywall belgesindeki videoyu oynatan widget (ör. `video_player` paketiyle).
  /// SDK ek bağımlılık getirmemek için iOS, Android ve masaüstünde video
  /// oynatmaz: verilmezse videonun kapak görseli gösterilir. Flutter web'de
  /// tarayıcının oynatıcısı kullanılır ve bu alan çağrılmaz.
  ///
  /// [PaywallVideo.autoplay] `false` ise videoyu kendiliğinden başlatmayın.
  /// Cihazın veri tasarrufu ayarı SDK'dan okunamaz; biliyorsanız ayrıca dikkate
  /// alın.
  final PaywallVideoBuilder? videoBuilder;

  @override
  State<MonaryoPaywall> createState() => _MonaryoPaywallState();
}

/// Paywall ekranını, kapatılınca gerekirse çıkış teklifini gösterir.
class _MonaryoPaywallState extends State<MonaryoPaywall> {
  /// Gösterilen çıkış teklifi; ilk ekranda `null`.
  Offering? _exitOffering;

  /// Çıkış teklifi bir sunumda en çok bir kez denenir.
  bool _exitTried = false;

  /// Çıkış anketi bir sunumda en çok bir kez denenir.
  bool _surveyTried = false;

  /// Bu sunumun örnekleme sonucu; bir kez belirlenir ki geri tuşunun
  /// durdurulması ile kapatmadaki karar aynı olsun.
  bool? _surveySampled;

  Monaryo? get _monaryo =>
      widget.monaryo ?? (Monaryo.isConfigured ? Monaryo.instance : null);

  @override
  void didUpdateWidget(MonaryoPaywall oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.offering.identifier != widget.offering.identifier) {
      _exitOffering = null;
      _exitTried = false;
      _surveyTried = false;
      _surveySampled = null;
    }
  }

  PaywallRuntime get _runtime =>
      _monaryo?.paywallRuntime ?? PaywallRuntime.detached;

  bool _canShowExitOffer() {
    final OfferingPaywall? paywall = widget.offering.paywall;
    final PaywallExitOffer? exit = paywall?.exitOffer;
    return !_exitTried &&
        exit != null &&
        _runtime.canShowExitOffer(exit, paywall!.id);
  }

  /// Kapatma yerine çıkış teklifine geçildiyse `true` döner.
  bool _showExitOffer() {
    if (!_canShowExitOffer()) return false;
    _exitTried = true;
    final OfferingPaywall paywall = widget.offering.paywall!;
    final Offering offering = paywall.exitOffer!.offering;
    try {
      PaywallRenderModel.build(
        offering: offering,
        locale: widget.locale ?? View.of(context).platformDispatcher.locale,
        brightness: MediaQuery.platformBrightnessOf(context),
      );
    } on MonaryoException catch (e) {
      // İkinci ekran çizilemiyorsa (ör. paket kalmadı) kullanıcı bekletilmeden
      // kapatılır.
      MonaryoLog.error('Çıkış teklifi çizilemedi', e);
      return false;
    }
    _runtime.markExitOfferShown(paywall.id);
    setState(() => _exitOffering = offering);
    return true;
  }

  /// Ana paywall'un çıkış anketi; yoksa `null`.
  PaywallExitSurvey? get _exitSurvey =>
      widget.offering.paywall?.document?.exitSurvey;

  /// Çıkış anketi sorulabilir mi: sıklık sınırı izin veriyor ve bu sunum
  /// örnekleme oranına girdi.
  bool _canShowExitSurvey() {
    final PaywallExitSurvey? survey = _exitSurvey;
    if (_surveyTried ||
        survey == null ||
        !_runtime.isExitSurveyDue(survey, widget.offering.paywall!.id)) {
      return false;
    }
    return _surveySampled ??= _runtime.sampleExitSurvey(survey);
  }

  /// Sırası geldiyse çıkış anketini alt sayfada sorar; sayfa kapanınca
  /// tamamlanır. [shownOffering] ana ekranın olaylarda kullandığı teklif
  /// (geri sayımla değişmiş olabilir); çıkış teklifi ekranından `null` gelir.
  Future<void> _showExitSurvey(Offering? shownOffering) async {
    if (!_canShowExitSurvey()) return;
    _surveyTried = true;
    final OfferingPaywall paywall = widget.offering.paywall!;
    final PaywallDocument document = paywall.document!;
    if (Navigator.maybeOf(context) == null) return;
    final Locale locale =
        widget.locale ?? View.of(context).platformDispatcher.locale;
    final PaywallExitSurveyModel? model = PaywallExitSurveyModel.build(
      document: document,
      locale: locale,
      brightness: MediaQuery.platformBrightnessOf(context),
    );
    if (model == null) return;
    _runtime.markExitSurveyShown(paywall.id);
    final String? option = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: model.palette.background,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(model.cornerRadius),
        ),
      ),
      builder: (BuildContext context) => _ExitSurveySheet(model: model),
    );
    if (option == null) return;
    final Monaryo? monaryo = _monaryo;
    if (monaryo == null) return;
    try {
      await monaryo.trackPaywallEvent(
        PaywallEventType.paywallSurveyResponse,
        offering: shownOffering ?? widget.offering,
        locale: locale.toLanguageTag(),
        surveyOption: option,
      );
    } on Object catch (e, st) {
      MonaryoLog.warn(
        'Paywall olayı kaydedilemedi '
        '(${PaywallEventType.paywallSurveyResponse.wireName})',
        e,
        st,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final Offering? exit = _exitOffering;
    return _PaywallScreen(
      key: ValueKey<bool>(exit != null),
      paywall: widget,
      offering: exit ?? widget.offering,
      isExitOffer: exit != null,
      canShowExitOffer: _canShowExitOffer,
      showExitOffer: _showExitOffer,
      hasExitSurvey: _exitSurvey != null,
      canShowExitSurvey: _canShowExitSurvey,
      showExitSurvey: _showExitSurvey,
    );
  }
}

/// Çıkış anketinin alt sayfası: soru, seçenek düğmeleri ve "Geç". Seçilen
/// seçeneğin kimliğiyle, atlanınca `null` ile kapanır.
class _ExitSurveySheet extends StatefulWidget {
  const _ExitSurveySheet({required this.model});

  final PaywallExitSurveyModel model;

  @override
  State<_ExitSurveySheet> createState() => _ExitSurveySheetState();
}

class _ExitSurveySheetState extends State<_ExitSurveySheet> {
  final GlobalKey _questionKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    // Ekran okuyucu odağı sayfa açılınca soruya taşınır.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _questionKey.currentContext?.findRenderObject()?.sendSemanticsEvent(
        const FocusSemanticEvent(),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final PaywallExitSurveyModel model = widget.model;
    final PaywallPalette palette = model.palette;
    final BorderRadius radius = BorderRadius.circular(model.cornerRadius);
    return Directionality(
      textDirection: model.textDirection,
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Semantics(
                header: true,
                child: Text(
                  model.question,
                  key: _questionKey,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              for (final (String id, String label) in model.options)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: OutlinedButton(
                    key: ValueKey<String>('monaryo.paywall.survey.$id'),
                    onPressed: () => Navigator.of(context).pop(id),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: palette.text,
                      backgroundColor: palette.surface,
                      side: BorderSide(color: palette.border),
                      minimumSize: const Size.fromHeight(48),
                      shape: RoundedRectangleBorder(borderRadius: radius),
                    ),
                    child: Text(label, textAlign: TextAlign.center),
                  ),
                ),
              TextButton(
                key: const ValueKey<String>('monaryo.paywall.survey.skip'),
                onPressed: () => Navigator.of(context).pop(),
                style: TextButton.styleFrom(
                  foregroundColor: palette.secondaryText,
                  minimumSize: const Size.fromHeight(48),
                ),
                child: Text(model.skipLabel),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Tek bir paywall ekranı: ilk ekran ya da çıkış teklifi.
class _PaywallScreen extends StatefulWidget {
  const _PaywallScreen({
    super.key,
    required this.paywall,
    required this.offering,
    required this.isExitOffer,
    required this.canShowExitOffer,
    required this.showExitOffer,
    required this.hasExitSurvey,
    required this.canShowExitSurvey,
    required this.showExitSurvey,
  });

  /// Uygulamanın verdiği ayarlar ve geri çağrılar.
  final MonaryoPaywall paywall;
  final Offering offering;
  final bool isExitOffer;
  final bool Function() canShowExitOffer;
  final bool Function() showExitOffer;

  /// Ana paywall'un belgesinde çıkış anketi var mı.
  final bool hasExitSurvey;
  final bool Function() canShowExitSurvey;
  final Future<void> Function(Offering? shownOffering) showExitSurvey;

  @override
  State<_PaywallScreen> createState() => _PaywallScreenState();
}

class _PaywallScreenState extends State<_PaywallScreen> {
  String? _selectedId;
  String? _selectedTabId;
  bool _purchasing = false;
  bool _restoring = false;
  String? _message;
  bool _impressionSent = false;
  bool _closeSent = false;
  bool _completed = false;

  /// Satın alan ya da hak açan bir alımını geri yükleyen kullanıcıya çıkış
  /// teklifi gösterilmez.
  bool _acquired = false;
  String? _reportedErrorCode;
  PaywallRenderModel? _lastModel;

  /// Geri dönme, çıkış teklifi ya da anket gösterilsin diye durduruluyor.
  bool _blocksPop = false;

  /// Çıkış anketi açık; kapatma yeniden başlatılmaz.
  bool _closing = false;
  final GlobalKey _titleKey = GlobalKey();

  PaywallCountdownComponent? _countdown;
  final ValueNotifier<PaywallCountdownState> _countdownState =
      ValueNotifier<PaywallCountdownState>(const PaywallCountdownState.ended());
  Timer? _countdownTimer;

  /// Süren web ödemesinin iptali; web ödemesi sürmüyorsa `null`.
  CheckoutCancellation? _checkout;

  MonaryoPaywall get _view => widget.paywall;

  bool get _busy => _purchasing || _restoring;

  PaywallRuntime get _runtime =>
      _monaryo?.paywallRuntime ?? PaywallRuntime.detached;

  /// Süre dolunca paketler, fiyatlar, satın alma ve olaylar belgenin gösterdiği
  /// teklife geçer; geçilmediyse `null`.
  Offering? get _linkedOffering {
    final String? id = _countdown?.offeringId;
    if (id == null || !_countdownState.value.ended) return null;
    return widget.offering.paywall?.linkedOfferings[id];
  }

  Monaryo? get _monaryo =>
      _view.monaryo ?? (Monaryo.isConfigured ? Monaryo.instance : null);

  @override
  void initState() {
    super.initState();
    _startCountdown();
    if (!widget.isExitOffer) return;
    // Ekran okuyucu odağı yeni ekranın başlığına taşınır.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _titleKey.currentContext?.findRenderObject()?.sendSemanticsEvent(
        const FocusSemanticEvent(),
      );
    });
  }

  @override
  void didUpdateWidget(_PaywallScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.offering.identifier != widget.offering.identifier) {
      _selectedId = null;
      _selectedTabId = null;
    }
    if (!identical(oldWidget.offering.paywall, widget.offering.paywall)) {
      _startCountdown();
    }
  }

  void _startCountdown() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    final OfferingPaywall? paywall = widget.offering.paywall;
    final PaywallCountdownComponent? countdown = paywall?.document?.countdown;
    _countdown = countdown;
    if (paywall == null || countdown == null) return;
    _countdownState.value = _runtime.countdown(countdown, paywall.id);
    if (_countdownState.value.ended) return;
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (Timer timer) {
      _countdownState.value = _runtime.countdown(countdown, paywall.id);
      if (!_countdownState.value.ended) return;
      timer.cancel();
      setState(() {});
    });
  }

  @override
  void dispose() {
    // Sistem geri hareketiyle kaldırılma da satın almadan kapatmadır.
    _sendCloseIfNeeded();
    // Ödeme yine de yapılırsa hak sunucuda açılır.
    _checkout?.cancel();
    _countdownTimer?.cancel();
    _countdownState.dispose();
    super.dispose();
  }

  Locale _resolveLocale(BuildContext context) {
    // Sistem dili değiştiğinde yeniden çizilmek için bağımlılık kaydedilir.
    Localizations.maybeLocaleOf(context);
    return _view.locale ?? View.of(context).platformDispatcher.locale;
  }

  @override
  Widget build(BuildContext context) {
    final Locale locale = _resolveLocale(context);
    final Brightness brightness = MediaQuery.platformBrightnessOf(context);
    final PaywallRenderModel model;
    try {
      if (_monaryo?.observerMode ?? false) throw Monaryo.observerModeActive;
      model = PaywallRenderModel.build(
        offering: widget.offering,
        locale: locale,
        brightness: brightness,
        shownOffering: _linkedOffering,
        selectedPackageId: _selectedId,
        selectedTabId: _selectedTabId,
        variables: _runtime.variables,
        countdown: _countdown == null ? null : _countdownState.value,
        country: Monaryo.deviceCountryCode(),
        platform: _runtime.platform,
      );
    } on MonaryoException catch (e) {
      _reportRenderError(e);
      return _UnavailableView(
        strings: PaywallSdkStrings.forLanguage(locale.languageCode),
        locale: locale,
        onClose: _dismiss,
      );
    }
    _lastModel = model;
    if (!_impressionSent) {
      _impressionSent = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _track(PaywallEventType.paywallImpression, model);
      });
    }
    _selectedId = model.selectedPackageId;
    _selectedTabId = model.selectedTabId;
    final Widget body = _PaywallBody(
      model: model,
      selectedId: model.selectedPackageId,
      titleKey: _titleKey,
      countdown: _countdownState,
      videoBuilder: _view.videoBuilder,
      // Çıkış teklifi kullanıcıyı ekranda tutamaz: kapatma düğmesi belgede
      // kapalı olsa da gösterilir.
      showCloseButton: model.showCloseButton || widget.isExitOffer,
      purchasing: _purchasing,
      restoring: _restoring,
      message: _message,
      brightness: brightness,
      linksEnabled: _view.onOpenUrl != null,
      onSelect: (String id) => setState(() {
        _selectedId = id;
        _message = null;
      }),
      onSelectTab: (String id) {
        if (id == model.selectedTabId) return;
        setState(() {
          _selectedTabId = id;
          _selectedId = null;
          _message = null;
        });
      },
      onPurchase: () => _purchase(model),
      onRestore: () => _restore(model),
      onCancelCheckout: _checkout?.cancel,
      onClose: _close,
      onOpenUrl: (Uri url) => _view.onOpenUrl?.call(url),
    );
    final bool hasExitOffer =
        !widget.isExitOffer && widget.offering.paywall?.exitOffer != null;
    if (!hasExitOffer && !widget.hasExitSurvey) return body;
    // Android'de geri tuşu da kapatmadır. iOS ve macOS'ta kaydırarak geri dönme
    // hareketi durdurulmaz: `PopScope` onu bütünüyle kapatırdı.
    final bool interceptsBack = switch (Theme.of(context).platform) {
      TargetPlatform.iOS || TargetPlatform.macOS => false,
      _ => true,
    };
    _blocksPop =
        interceptsBack &&
        !_busy &&
        !_acquired &&
        (widget.canShowExitOffer() || widget.canShowExitSurvey());
    return PopScope<Object?>(
      canPop: !_blocksPop,
      onPopInvokedWithResult: (bool didPop, Object? _) {
        // Geri dönmeyi uygulamanın kendi `PopScope`'u da durdurmuş olabilir.
        if (!didPop && _blocksPop) _close();
      },
      child: body,
    );
  }

  void _close() {
    _sendCloseIfNeeded();
    if (_acquired || _busy) return _dismiss();
    if (widget.showExitOffer()) return;
    unawaited(_closeAfterSurvey());
  }

  /// Sırası geldiyse çıkış anketini sorar, sonra paywall'u bir kez kapatır.
  Future<void> _closeAfterSurvey() async {
    if (_closing) return;
    _closing = true;
    try {
      await widget.showExitSurvey(widget.isExitOffer ? null : _shownOffering);
    } finally {
      _closing = false;
    }
    if (mounted) _dismiss();
  }

  void _reportRenderError(MonaryoException e) {
    if (_reportedErrorCode == e.code) return;
    _reportedErrorCode = e.code;
    MonaryoLog.error('Paywall çizilemedi', e);
    final ValueChanged<MonaryoException>? onError = _view.onError;
    if (onError != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => onError(e));
    }
  }

  void _dismiss() {
    final VoidCallback? onDismiss = _view.onDismiss;
    if (onDismiss != null) {
      onDismiss();
      return;
    }
    if (!_blocksPop) {
      unawaited(Navigator.maybePop(context));
      return;
    }
    // Çıkış teklifi gösterilemedi; [PopScope] bir sonraki çizimde geri dönmeye
    // izin verir.
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(Navigator.maybePop(context));
    });
  }

  void _sendCloseIfNeeded() {
    final PaywallRenderModel? model = _lastModel;
    if (model == null || !_impressionSent || _closeSent || _completed) return;
    _closeSent = true;
    _track(PaywallEventType.paywallClose, model);
  }

  /// Satın almanın ve olayların teklifi.
  Offering get _shownOffering {
    final Offering? linked = _linkedOffering;
    final OfferingPaywall? paywall = widget.offering.paywall;
    return linked == null || paywall == null
        ? widget.offering
        : offeringShownBy(paywall, linked);
  }

  void _track(
    PaywallEventType type,
    PaywallRenderModel model, {
    String? packageId,
  }) {
    final Monaryo? monaryo = _monaryo;
    if (monaryo == null) return;
    final Offering offering = _shownOffering;
    unawaited(() async {
      try {
        await monaryo.trackPaywallEvent(
          type,
          offering: offering,
          packageId: packageId,
          locale: model.deviceLocaleTag,
          exitOffer: widget.isExitOffer,
        );
      } on Object catch (e, st) {
        MonaryoLog.warn(
          'Paywall olayı kaydedilemedi (${type.wireName})',
          e,
          st,
        );
      }
    }());
  }

  Future<void> _purchase(PaywallRenderModel model) async {
    if (_busy) return;
    final PaywallPackageOption option = model.option(_selectedId);
    setState(() {
      _purchasing = true;
      _message = null;
    });
    _track(
      PaywallEventType.purchaseStarted,
      model,
      packageId: option.packageId,
    );
    try {
      final Monaryo monaryo = _requireMonaryo();
      if (monaryo.usesWebCheckout) {
        setState(() => _checkout = CheckoutCancellation());
      }
      // Ödeme penceresi dokunma anında açılmalıdır; öncesinde `await` yoktur.
      final CustomerInfo info = await monaryo.purchase(
        option.package,
        options: _purchaseOptions(),
      );
      _completed = true;
      _acquired = true;
      if (mounted) _view.onPurchaseCompleted?.call(info);
    } on MonaryoPurchaseCancelled {
      // Kullanıcı vazgeçti; mesaj gösterilmez.
    } on MonaryoException catch (e) {
      _showError(e, model);
    } finally {
      _checkout = null;
      if (mounted) setState(() => _purchasing = false);
    }
  }

  PurchaseOptions _purchaseOptions() {
    final PurchaseOptions options = _view.purchaseOptions;
    final CheckoutCancellation? own = _checkout;
    if (own == null) return options;
    unawaited(options.cancellation?.whenCancelled.then((_) => own.cancel()));
    return PurchaseOptions(
      checkout: options.checkout,
      successUrl: options.successUrl,
      cancelUrl: options.cancelUrl,
      locale: options.locale ?? _view.locale?.toLanguageTag(),
      buyer: options.buyer,
      cancellation: own,
      couponCode: options.couponCode,
    );
  }

  Future<void> _restore(PaywallRenderModel model) async {
    if (_busy) return;
    setState(() {
      _restoring = true;
      _message = null;
    });
    try {
      final CustomerInfo info = await _requireMonaryo().restorePurchases();
      _completed = true;
      _acquired = info.activeEntitlements.isNotEmpty;
      if (mounted) _view.onRestoreCompleted?.call(info);
    } on MonaryoException catch (e) {
      _showError(e, model);
    } finally {
      if (mounted) setState(() => _restoring = false);
    }
  }

  Monaryo _requireMonaryo() =>
      _monaryo ??
      (throw const MonaryoException(
        code: MonaryoErrorCode.notConfigured,
        message: 'Önce Monaryo.configure çağrılmalı.',
      ));

  void _showError(MonaryoException e, PaywallRenderModel model) {
    MonaryoLog.warn('Paywall işlemi başarısız', e);
    if (!mounted) return;
    setState(() {
      _message = e.code == MonaryoErrorCode.paymentPending
          ? model.sdkStrings.paymentPending
          : model.sdkStrings.errorGeneric;
    });
    _view.onError?.call(e);
  }
}

/// Bir yerleşimin (placement) paywall'unu yükleyip çizen widget.
///
/// ```dart
/// MonaryoPlacementPaywall(
///   placement: 'onboarding',
///   onPurchaseCompleted: (CustomerInfo info) => Navigator.of(context).pop(),
///   onOpenUrl: (Uri url) => launchUrl(url),
/// )
/// ```
///
/// Yerleşimin hangi teklifi ve paywall'u göstereceği Monaryo konsolunda
/// belirlenir. Yüklenirken ilerleme göstergesi, hata olursa [MonaryoPaywall] ile
/// aynı kısa mesaj çizilir ve [onError] çağrılır. Ağ yoksa yerleşimin cihazdaki
/// son yanıtı kullanılır. Öteki alanlar [MonaryoPaywall] ile aynıdır.
class MonaryoPlacementPaywall extends StatefulWidget {
  /// Yeni bir [MonaryoPlacementPaywall] oluşturur.
  const MonaryoPlacementPaywall({
    super.key,
    required this.placement,
    this.onPurchaseCompleted,
    this.onRestoreCompleted,
    this.onDismiss,
    this.onOpenUrl,
    this.onError,
    this.monaryo,
    this.locale,
    this.purchaseOptions = const PurchaseOptions(),
    this.videoBuilder,
  });

  /// Konsoldaki yerleşim anahtarı (ör. `onboarding`).
  final String placement;

  /// Bkz. [MonaryoPaywall.onPurchaseCompleted].
  final ValueChanged<CustomerInfo>? onPurchaseCompleted;

  /// Bkz. [MonaryoPaywall.onRestoreCompleted].
  final ValueChanged<CustomerInfo>? onRestoreCompleted;

  /// Bkz. [MonaryoPaywall.onDismiss].
  final VoidCallback? onDismiss;

  /// Bkz. [MonaryoPaywall.onOpenUrl].
  final ValueChanged<Uri>? onOpenUrl;

  /// Bkz. [MonaryoPaywall.onError]; teklifler yüklenemediğinde de çağrılır.
  final ValueChanged<MonaryoException>? onError;

  /// Kullanılacak SDK örneği; verilmezse [Monaryo.instance].
  final Monaryo? monaryo;

  /// Bkz. [MonaryoPaywall.locale].
  final Locale? locale;

  /// Bkz. [MonaryoPaywall.purchaseOptions].
  final PurchaseOptions purchaseOptions;

  /// Bkz. [MonaryoPaywall.videoBuilder].
  final PaywallVideoBuilder? videoBuilder;

  @override
  State<MonaryoPlacementPaywall> createState() =>
      _MonaryoPlacementPaywallState();
}

class _MonaryoPlacementPaywallState extends State<MonaryoPlacementPaywall> {
  Offering? _offering;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(MonaryoPlacementPaywall oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.placement == widget.placement) return;
    _offering = null;
    _failed = false;
    unawaited(_load());
  }

  Future<void> _load() async {
    final String placement = widget.placement;
    try {
      final Monaryo monaryo = widget.monaryo ?? Monaryo.instance;
      final Offerings offerings = await monaryo.getOfferings(
        placement: placement,
      );
      if (!mounted || placement != widget.placement) return;
      final Offering? current = offerings.current;
      if (current == null) {
        throw MonaryoException(
          code: MonaryoErrorCode.paywallNotFound,
          message: '`$placement` yerleşiminde geçerli teklif yok.',
        );
      }
      setState(() => _offering = current);
    } on MonaryoException catch (e) {
      MonaryoLog.error('Yerleşim yüklenemedi', e);
      if (!mounted || placement != widget.placement) return;
      setState(() => _failed = true);
      widget.onError?.call(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final Offering? offering = _offering;
    if (offering != null) {
      return MonaryoPaywall(
        key: ValueKey<String>(widget.placement),
        offering: offering,
        onPurchaseCompleted: widget.onPurchaseCompleted,
        onRestoreCompleted: widget.onRestoreCompleted,
        onDismiss: widget.onDismiss,
        onOpenUrl: widget.onOpenUrl,
        onError: widget.onError,
        monaryo: widget.monaryo,
        locale: widget.locale,
        purchaseOptions: widget.purchaseOptions,
        videoBuilder: widget.videoBuilder,
      );
    }
    if (!_failed) {
      return const Material(child: Center(child: CircularProgressIndicator()));
    }
    Localizations.maybeLocaleOf(context);
    final Locale locale =
        widget.locale ?? View.of(context).platformDispatcher.locale;
    return _UnavailableView(
      strings: PaywallSdkStrings.forLanguage(locale.languageCode),
      locale: locale,
      onClose: () {
        final VoidCallback? onDismiss = widget.onDismiss;
        if (onDismiss != null) {
          onDismiss();
        } else {
          unawaited(Navigator.maybePop(context));
        }
      },
    );
  }
}

/// Paywall çizilemediğinde gösterilen sade görünüm.
class _UnavailableView extends StatelessWidget {
  const _UnavailableView({
    required this.strings,
    required this.locale,
    required this.onClose,
  });

  final PaywallSdkStrings strings;
  final Locale locale;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: PaywallRenderModel.isRtlLanguage(locale.languageCode)
          ? TextDirection.rtl
          : TextDirection.ltr,
      child: Material(
        child: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(strings.unavailable, textAlign: TextAlign.center),
                  const SizedBox(height: 16),
                  TextButton(onPressed: onClose, child: Text(strings.close)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PaywallBody extends StatelessWidget {
  const _PaywallBody({
    required this.model,
    required this.selectedId,
    required this.titleKey,
    required this.countdown,
    required this.videoBuilder,
    required this.showCloseButton,
    required this.purchasing,
    required this.restoring,
    required this.message,
    required this.brightness,
    required this.linksEnabled,
    required this.onSelect,
    required this.onSelectTab,
    required this.onPurchase,
    required this.onRestore,
    required this.onCancelCheckout,
    required this.onClose,
    required this.onOpenUrl,
  });

  final PaywallRenderModel model;
  final String selectedId;

  /// İlk başlığın anahtarı.
  final GlobalKey titleKey;

  /// Her saniye güncellenen sayaç.
  final ValueListenable<PaywallCountdownState> countdown;
  final PaywallVideoBuilder? videoBuilder;
  final bool showCloseButton;
  final bool purchasing;
  final bool restoring;
  final String? message;
  final Brightness brightness;
  final bool linksEnabled;
  final ValueChanged<String> onSelect;
  final ValueChanged<String> onSelectTab;
  final VoidCallback onPurchase;
  final VoidCallback onRestore;

  /// Süren web ödemesinden vazgeçer; web ödemesi sürmüyorsa `null`.
  final VoidCallback? onCancelCheckout;
  final VoidCallback onClose;
  final ValueChanged<Uri> onOpenUrl;

  bool get _busy => purchasing || restoring;

  /// Web ödemesi uzun sürebilir; beklerken paywall kapatılabilir.
  bool get _canClose => !_busy || onCancelCheckout != null;

  @override
  Widget build(BuildContext context) {
    final PaywallPalette palette = model.palette;
    final List<Widget> children = <Widget>[];
    for (final PaywallBlock block in model.blocks) {
      children.add(_block(block));
    }
    return Directionality(
      textDirection: model.textDirection,
      child: Material(
        color: palette.background,
        child: DefaultTextStyle.merge(
          style: TextStyle(color: palette.text),
          child: SafeArea(
            child: Stack(
              children: <Widget>[
                Positioned.fill(
                  child: SingleChildScrollView(
                    padding: EdgeInsetsDirectional.fromSTEB(
                      20,
                      showCloseButton ? 56 : 24,
                      20,
                      24,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: children,
                    ),
                  ),
                ),
                if (showCloseButton)
                  PositionedDirectional(
                    top: 4,
                    end: 4,
                    child: Semantics(
                      button: true,
                      label: model.closeLabel,
                      excludeSemantics: true,
                      onTap: _canClose ? onClose : null,
                      child: IconButton(
                        key: const ValueKey<String>('monaryo.paywall.close'),
                        onPressed: _canClose ? onClose : null,
                        icon: Icon(Icons.close, color: palette.secondaryText),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  PaywallBlock? get _firstTitle => model.blocks
      .whereType<PaywallTextBlock>()
      .where((PaywallTextBlock b) => b.role == PaywallTextRole.title)
      .firstOrNull;

  /// Seçili pakete göre doldurulmuş metin; boşsa `null`.
  String? _fill(String? template) {
    if (template == null) return null;
    final String text = model.fill(template, packageId: selectedId);
    return text.isEmpty ? null : text;
  }

  Widget _block(PaywallBlock block) {
    final PaywallPalette palette = model.palette;
    switch (block) {
      case PaywallImageBlock():
        return DocumentImage(
          block: PaywallImageBlock(
            url: block.url,
            aspectRatio: block.aspectRatio,
            fit: block.fit,
            semanticLabel: _fill(block.semanticLabel),
          ),
          radius: model.cornerRadius,
        );
      case PaywallCountdownBlock():
        return PaywallCountdownView(
          key: const ValueKey<String>('countdown'),
          model: model,
          block: block,
          state: countdown,
          label: _fill(block.label),
          endedText: _fill(block.endedText),
        );
      case PaywallVideoBlock():
        return PaywallVideoView(
          key: ValueKey<String>('video.${block.url}'),
          block: block,
          semanticLabel: _fill(block.semanticLabel),
          radius: model.cornerRadius,
          builder: videoBuilder,
        );
      case PaywallCarouselBlock():
        return PaywallCarouselView(
          key: ValueKey<String>('carousel.${block.index}'),
          block: block,
          fill: _fill,
          palette: palette,
          radius: model.cornerRadius,
        );
      case PaywallTabsBlock(:final List<PaywallTabItem> tabs):
        return PaywallTabsView(
          key: const ValueKey<String>('tabs'),
          tabs: tabs,
          selectedId: model.selectedTabId!,
          enabled: !_busy,
          palette: palette,
          radius: model.cornerRadius,
          onSelect: onSelectTab,
        );
      case PaywallTextBlock(
        :final PaywallTextRole role,
        :final String template,
      ):
        final String text = model.fill(template, packageId: selectedId);
        if (text.isEmpty) return const SizedBox.shrink();
        final Widget child = switch (role) {
          PaywallTextRole.title => Semantics(
            key: identical(block, _firstTitle) ? titleKey : null,
            header: true,
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.w700,
                height: 1.2,
                color: palette.text,
              ),
            ),
          ),
          PaywallTextRole.subtitle => Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 16,
              height: 1.35,
              color: palette.secondaryText,
            ),
          ),
          PaywallTextRole.body => Text(
            text,
            textAlign: TextAlign.start,
            style: TextStyle(fontSize: 14, height: 1.4, color: palette.text),
          ),
        };
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: child,
        );
      case PaywallFeaturesBlock(:final List<PaywallFeatureItem> items):
        return Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              for (final PaywallFeatureItem item in items)
                DocumentFeatureRow(
                  icon: item.icon,
                  title: model.fill(item.title, packageId: selectedId),
                  body: item.body == null
                      ? null
                      : model.fill(item.body!, packageId: selectedId),
                  palette: palette,
                ),
            ],
          ),
        );
      case PaywallPackagesBlock(:final PaywallPackagesStyle style):
        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: _PackagePicker(
            model: model,
            style: style,
            selectedId: selectedId,
            enabled: !_busy,
            onSelect: onSelect,
          ),
        );
      case PaywallCtaBlock():
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _CtaButton(
                label: model.ctaText(selectedId),
                palette: palette,
                radius: model.cornerRadius,
                busy: purchasing,
                enabled: !_busy,
                onPressed: onPurchase,
              ),
              if (onCancelCheckout != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: TextButton(
                    key: const ValueKey<String>(
                      'monaryo.paywall.cancelCheckout',
                    ),
                    onPressed: onCancelCheckout,
                    style: TextButton.styleFrom(
                      foregroundColor: palette.secondaryText,
                    ),
                    child: Text(model.sdkStrings.cancelCheckout),
                  ),
                ),
              if (message != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      message!,
                      key: const ValueKey<String>('monaryo.paywall.message'),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 14,
                        color: brightness == Brightness.dark
                            ? const Color(0xFFF2B8B5)
                            : const Color(0xFFB3261E),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      case PaywallLegalBlock():
        return _LegalSection(
          block: block,
          footnote: block.footnote == null
              ? null
              : model.fill(block.footnote!, packageId: selectedId),
          palette: palette,
          restoring: restoring,
          enabled: !_busy,
          linksEnabled: linksEnabled,
          onRestore: onRestore,
          onOpenUrl: onOpenUrl,
        );
      case PaywallSpacerBlock(:final double size):
        return SizedBox(height: size);
    }
  }
}

class _PackagePicker extends StatelessWidget {
  const _PackagePicker({
    required this.model,
    required this.style,
    required this.selectedId,
    required this.enabled,
    required this.onSelect,
  });

  final PaywallRenderModel model;
  final PaywallPackagesStyle style;
  final String selectedId;
  final bool enabled;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final List<Widget> tiles = <Widget>[
      for (final PaywallPackageOption option in model.options)
        _PackageTile(
          option: option,
          palette: model.palette,
          radius: model.cornerRadius,
          selected: option.packageId == selectedId,
          enabled: enabled,
          compact: style == PaywallPackagesStyle.cards,
          onTap: () => onSelect(option.packageId),
        ),
    ];
    if (style == PaywallPackagesStyle.cards) {
      return IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            for (int i = 0; i < tiles.length; i++) ...<Widget>[
              if (i > 0) const SizedBox(width: 8),
              Expanded(child: tiles[i]),
            ],
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (int i = 0; i < tiles.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(height: 10),
          tiles[i],
        ],
      ],
    );
  }
}

class _PackageTile extends StatelessWidget {
  const _PackageTile({
    required this.option,
    required this.palette,
    required this.radius,
    required this.selected,
    required this.enabled,
    required this.compact,
    required this.onTap,
  });

  final PaywallPackageOption option;
  final PaywallPalette palette;
  final double radius;
  final bool selected;
  final bool enabled;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final List<Widget> texts = <Widget>[
      Text(
        option.title,
        textAlign: compact ? TextAlign.center : TextAlign.start,
        style: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: palette.text,
        ),
      ),
      const SizedBox(height: 2),
      Text(
        option.priceText,
        textAlign: compact ? TextAlign.center : TextAlign.start,
        style: TextStyle(fontSize: 15, color: palette.text),
      ),
      if (option.pricePerMonthText != null)
        Text(
          option.pricePerMonthText!,
          textAlign: compact ? TextAlign.center : TextAlign.start,
          style: TextStyle(fontSize: 13, color: palette.secondaryText),
        ),
    ];
    final Widget? badge = option.badge == null
        ? null
        : Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: palette.accent,
              borderRadius: BorderRadius.circular(radius / 2 + 4),
            ),
            child: Text(
              option.badge!,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: palette.onAccent,
              ),
            ),
          );
    final Widget content = compact
        ? Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              ?badge,
              if (badge != null) const SizedBox(height: 6),
              ...texts,
            ],
          )
        : Row(
            children: <Widget>[
              _SelectionIndicator(selected: selected, palette: palette),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: texts,
                ),
              ),
              if (badge != null) ...<Widget>[const SizedBox(width: 8), badge],
            ],
          );
    return Semantics(
      container: true,
      button: true,
      inMutuallyExclusiveGroup: true,
      selected: selected,
      enabled: enabled,
      label: option.semanticLabel,
      onTap: enabled ? onTap : null,
      excludeSemantics: true,
      child: Material(
        key: ValueKey<String>('monaryo.paywall.package.${option.packageId}'),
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
          onTap: enabled ? onTap : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            child: content,
          ),
        ),
      ),
    );
  }
}

class _SelectionIndicator extends StatelessWidget {
  const _SelectionIndicator({required this.selected, required this.palette});

  final bool selected;
  final PaywallPalette palette;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: selected ? palette.accent : palette.border,
          width: 2,
        ),
      ),
      alignment: Alignment.center,
      child: selected
          ? Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: palette.accent,
              ),
            )
          : null,
    );
  }
}

class _CtaButton extends StatelessWidget {
  const _CtaButton({
    required this.label,
    required this.palette,
    required this.radius,
    required this.busy,
    required this.enabled,
    required this.onPressed,
  });

  final String label;
  final PaywallPalette palette;
  final double radius;
  final bool busy;
  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return ElevatedButton(
      key: const ValueKey<String>('monaryo.paywall.cta'),
      onPressed: enabled ? onPressed : null,
      style: ElevatedButton.styleFrom(
        backgroundColor: palette.accent,
        foregroundColor: palette.onAccent,
        disabledBackgroundColor: palette.accent.withValues(alpha: 0.6),
        disabledForegroundColor: palette.onAccent,
        elevation: 0,
        minimumSize: const Size.fromHeight(52),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
        ),
      ),
      child: busy
          ? SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: palette.onAccent,
                semanticsLabel: label,
              ),
            )
          : Text(
              label,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            ),
    );
  }
}

class _LegalSection extends StatelessWidget {
  const _LegalSection({
    required this.block,
    required this.footnote,
    required this.palette,
    required this.restoring,
    required this.enabled,
    required this.linksEnabled,
    required this.onRestore,
    required this.onOpenUrl,
  });

  final PaywallLegalBlock block;
  final String? footnote;
  final PaywallPalette palette;
  final bool restoring;
  final bool enabled;
  final bool linksEnabled;
  final VoidCallback onRestore;
  final ValueChanged<Uri> onOpenUrl;

  ButtonStyle get _linkStyle => TextButton.styleFrom(
    foregroundColor: palette.secondaryText,
    disabledForegroundColor: palette.secondaryText,
    minimumSize: const Size(44, 40),
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
    textStyle: const TextStyle(fontSize: 13),
  );

  Widget _link(String label, Uri url) => Semantics(
    link: true,
    child: TextButton(
      onPressed: linksEnabled ? () => onOpenUrl(url) : null,
      style: _linkStyle,
      child: Text(label, textAlign: TextAlign.center),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Center(
          child: TextButton(
            key: const ValueKey<String>('monaryo.paywall.restore'),
            onPressed: enabled ? onRestore : null,
            style: TextButton.styleFrom(
              foregroundColor: palette.text,
              disabledForegroundColor: palette.secondaryText,
              minimumSize: const Size(44, 44),
              textStyle: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
            child: restoring
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: palette.text,
                      semanticsLabel: block.restoreLabel,
                    ),
                  )
                : Text(block.restoreLabel, textAlign: TextAlign.center),
          ),
        ),
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            _link(block.termsLabel, block.termsUrl),
            ExcludeSemantics(
              child: Text('·', style: TextStyle(color: palette.secondaryText)),
            ),
            _link(block.privacyLabel, block.privacyUrl),
          ],
        ),
        if (footnote != null && footnote!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              footnote!,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: palette.secondaryText),
            ),
          ),
      ],
    );
  }
}
