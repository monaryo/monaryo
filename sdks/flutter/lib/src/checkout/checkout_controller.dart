import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:uuid/uuid.dart';

import '../api_client.dart';
import '../errors.dart';
import '../events/purchase_events.dart';
import '../models/checkout.dart';
import '../models/customer_info.dart';
import '../models/json.dart';
import 'in_app_browser.dart';
import '../models/offerings.dart';
import 'checkout_page.dart';
import 'checkout_urls.dart';

/// Durum sorgulama aralığı (sözleşme 3.11.3).
const Duration checkoutPollInterval = Duration(seconds: 2);

/// Ödeme sonucu için en uzun bekleme (sözleşme 3.11.3).
const Duration checkoutPollTimeout = Duration(minutes: 10);

/// Ödeme akışının SDK'nın geri kalanından istedikleri.
abstract interface class CheckoutHost {
  /// HTTP istemcisi.
  MonaryoApiClient get api;

  /// Geçerli kullanıcı kimliği.
  String get appUserId;

  /// Cihaz dili (tarayıcı dışında ödeme sayfasının varsayılan dili).
  String get deviceLocale;

  /// Şimdiki zaman.
  DateTime now();

  /// Cihazda saklanan ödeme kaydı.
  Future<String?> read();

  /// Ödeme kaydını yazar.
  Future<void> write(String value);

  /// Ödeme kaydını siler.
  Future<void> remove();

  /// [task] işini kimlik işlemleriyle sıralı çalıştırır.
  Future<T> exclusive<T>(Future<T> Function() task);

  /// Ödemesi tamamlanan abonenin bilgisini önbelleğe yazar, akışa verir ve
  /// geçerli kullanıcının bilgisini döndürür.
  Future<CustomerInfo> accept(CustomerInfo info);

  /// Ödeme denemesinin sonucunu olay olarak bildirir (sözleşme 3.6.1). Hata
  /// fırlatmaz: olay, ödemenin sonucunu etkilemez.
  Future<void> report(CheckoutReport report);

  /// Tanı kaydı.
  void log(String message, [Object? error]);
}

/// Bir web ödemesi denemesinin bildirilen sonucu.
class CheckoutReport {
  /// Yeni bir [CheckoutReport] oluşturur.
  const CheckoutReport({
    required this.type,
    required this.appUserId,
    required this.provider,
    required this.productId,
    required this.context,
    this.error,
  });

  /// Olay türü.
  final PurchaseEventType type;

  /// Ödemeyi başlatan kullanıcı.
  final String appUserId;

  /// Ödeme sağlayıcısı (`stripe`, `paddle`, `iyzico`).
  final String provider;

  /// Web ürün kimliği.
  final String productId;

  /// Paket ve paywall bağlamı.
  final PurchaseEventContext context;

  /// `purchase_failed` olayının hatası.
  final MonaryoException? error;
}

/// Yapılandırmadan gelen ödeme ayarları.
class CheckoutSettings {
  /// Yeni ayarlar oluşturur.
  const CheckoutSettings({
    this.mode = CheckoutMode.redirect,
    this.successUrl,
    this.cancelUrl,
    this.openCheckoutUrl,
    this.pollInterval = checkoutPollInterval,
    this.pollTimeout = checkoutPollTimeout,
    this.browser,
    this.requestExtras,
  });

  /// Varsayılan açılış biçimi.
  final CheckoutMode mode;

  /// Varsayılan dönüş adresi.
  final String? successUrl;

  /// Varsayılan vazgeçme adresi.
  final String? cancelUrl;

  /// Masaüstünde ödeme sayfasını açan geri çağrı.
  final FutureOr<void> Function(Uri url)? openCheckoutUrl;

  /// Durum sorgulama aralığı.
  final Duration pollInterval;

  /// En uzun bekleme.
  final Duration pollTimeout;

  /// iOS ve Android'de ödeme sayfasını uygulama içinde açan tarayıcı
  /// (sözleşme 3.11.7); kapanınca kullanıcının vazgeçtiği anlaşılır.
  final InAppCheckoutBrowser? browser;

  /// Oturum isteğine eklenen alanlar (ör. mağaza ülkesi, sözleşme 3.11.7).
  final Future<Map<String, Object>> Function()? requestExtras;
}

/// Sonucu bilinmeyen bir oturum açma isteğinin `Idempotency-Key` değeri bu süre
/// boyunca yeniden kullanılır.
const Duration _unresolvedCreateTtl = Duration(hours: 24);

/// Aynı anahtarlı istek sunucuda sürerken (`checkout_in_progress`) yapılacak en
/// çok ek deneme.
const int _inProgressRetries = 5;

/// Web ödemesi akışı (sözleşme 3.11): oturum açma, sağlayıcı sayfasına gitme ve
/// sonucu sunucudan doğrulama.
///
/// Dönüş adresindeki parametreler yalnız hangi oturumun sorulacağını söyler;
/// sonuç her zaman `GET /sdk/v1/checkouts/{id}` yanıtından okunur.
class CheckoutController {
  /// [page] `null` ise ödeme sayfası sistem tarayıcısında açılır (masaüstü).
  CheckoutController({
    required CheckoutHost host,
    required CheckoutSettings settings,
    required CheckoutPage? page,
  }) : _host = host,
       _settings = settings,
       _page = page;

  final CheckoutHost _host;
  final CheckoutSettings _settings;
  final CheckoutPage? _page;

  _ActivePurchase? _active;
  Future<ResumeCheckoutResult?>? _resuming;
  ResumeCheckoutResult? _lastResume;
  final CheckoutCancellation _disposal = CheckoutCancellation();

  /// Oturum kimliği → bu örnekte olayı bildirilen son durum.
  final Map<String, ResumeCheckoutStatus> _reported =
      <String, ResumeCheckoutStatus>{};

  static const Uuid _uuid = Uuid();

  /// [package] için ödemeyi başlatır ve sonucu bekler.
  ///
  /// Yeni pencere, tarayıcının kullanıcı hareketi kuralı gereği ilk `await`ten
  /// önce (senkron) açılır.
  Future<CustomerInfo> purchase(
    Package package,
    PurchaseOptions options, {
    PurchaseEventContext context = const PurchaseEventContext(),
  }) async {
    final WebProduct? product = package.webProduct;
    if (product == null) {
      throw const MonaryoException(
        code: MonaryoErrorCode.storeNotAvailable,
        message:
            'Paketin web fiyatı yok. Konsolda bir ödeme sağlayıcısı bağlayıp '
            'ürünü eşleyin.',
      );
    }
    if (options.cancellation?.isCancelled ?? false) throw _cancelled(product);
    final _ActivePurchase? previous = _active;
    if (previous != null && !previous.replaceable) {
      throw const MonaryoException(
        code: MonaryoErrorCode.purchaseInProgress,
        message: 'Başka bir web ödemesi sürüyor.',
      );
    }

    final CheckoutPage? page = _page;
    CheckoutPopup? popup;
    Map<String, String> urls = const <String, String>{};
    if (page != null) {
      final bool wantsPopup =
          (options.checkout ?? _settings.mode) == CheckoutMode.popup;
      urls = _returnUrls(page, options, popup: wantsPopup);
      if (wantsPopup) {
        popup = _openPopup(page);
        // Pencere engellendiyse ödeme aynı sekmede sürer; dönüşte sonuç
        // `resumeCheckout` ile alınır.
        if (popup == null) urls = _returnUrls(page, options, popup: false);
      }
    }

    previous?.cancellation.cancel();
    final _ActivePurchase active = _ActivePurchase(product, context);
    _active = active;
    _lastResume = null;
    unawaited(
      options.cancellation?.whenCancelled.then(
        (_) => active.cancellation.cancel(),
      ),
    );

    final String? locale =
        options.locale ??
        checkoutLocale(page == null ? _host.deviceLocale : page.language);
    final Map<String, String> buyer =
        options.buyer?.toJson() ?? const <String, String>{};
    final Map<String, Object> extras =
        await _settings.requestExtras?.call() ?? const <String, Object>{};
    final String coupon = options.couponCode?.trim() ?? '';
    final Map<String, dynamic> request = <String, dynamic>{
      'productId': product.productId,
      'presentedOfferingId': package.offeringIdentifier,
      ...urls,
      if (locale != null && locale.isNotEmpty) 'locale': locale,
      if (buyer.isNotEmpty) 'buyer': buyer,
      if (coupon.isNotEmpty) 'couponCode': coupon,
      ...extras,
    };
    try {
      // İptal, süren ağ isteğini beklemeden sonuçlanır; istek arkada biter ve
      // açılan oturum yeniden kullanılmak üzere saklanır.
      final ResumeCheckoutResult? result;
      try {
        result = await Future.any(<Future<ResumeCheckoutResult?>>[
          _run(popup, request, active),
          active.cancellation.whenCancelled.then((_) => null),
        ]);
      } on MonaryoException catch (e) {
        final PurchaseEventType? type = purchaseOutcomeOf(e);
        if (type != null && !_disposal.isCancelled) {
          await _report(type, active.event, error: e);
          final String? checkoutId = active.checkoutId;
          if (checkoutId != null) {
            await _markReported(checkoutId, ResumeCheckoutStatus.failed);
          }
        }
        rethrow;
      }
      await _reportPurchase(result, active);
      return _toCustomerInfo(result, product);
    } finally {
      if (identical(_active, active)) _active = null;
      active.cancellation.cancel();
      if (popup != null) _closeQuietly(popup);
    }
  }

  Future<ResumeCheckoutResult?> _run(
    CheckoutPopup? popup,
    Map<String, dynamic> request,
    _ActivePurchase active,
  ) async {
    final (String appUserId, _Snapshot snapshot) = await _host.exclusive(
      () async {
        final String id = _host.appUserId;
        active.appUserId = id;
        return (
          id,
          await _openSession(
            <String, dynamic>{'appUserId': id, ...request},
            id,
            active.cancellation,
            active.event.toJson(),
          ),
        );
      },
    );
    active.checkoutId = snapshot.checkout.id;
    if (active.cancellation.isCancelled) {
      // Vazgeçme oturum açılırken bildirildi; açılan oturum için yinelenmez.
      if (!_disposal.isCancelled) {
        await _markReported(
          snapshot.checkout.id,
          ResumeCheckoutStatus.cancelled,
        );
      }
      return null;
    }
    final Checkout checkout = snapshot.checkout;
    if (checkout.status == CheckoutStatus.completed &&
        snapshot.customerInfo != null) {
      return _settle(snapshot, isFinal: true);
    }

    final _WaitState wait = _WaitState(active.cancellation);
    final List<void Function()> cleanups = <void Function()>[];
    bool Function()? popupAbandoned;
    try {
      // Ödemesi işlenen ya da kesinleşmiş oturumda sayfa yeniden açılmaz.
      final bool needsPage =
          checkout.status == CheckoutStatus.open ||
          checkout.status == CheckoutStatus.unknown;
      if (needsPage) {
        final Uri? url = safeCheckoutUrl(checkout.url);
        if (url == null) {
          throw const MonaryoException(
            code: MonaryoErrorCode.unexpectedResponse,
            message: 'Ödeme sayfası adresi yok ya da https değil.',
          );
        }
        final CheckoutPage? page = _page;
        final InAppCheckoutBrowser? browser = _settings.browser;
        if (page == null && browser != null) {
          if (!await browser.open(url)) {
            throw const MonaryoException(
              code: MonaryoErrorCode.storeNotAvailable,
              message: 'Ödeme sayfası açılamadı.',
            );
          }
          // Sayfa kapandıktan sonra oturum hâlâ açıksa kullanıcı vazgeçmiştir.
          popupAbandoned = () => browser.isClosed;
          cleanups.add(() => unawaited(browser.close()));
        } else if (page == null) {
          await _openExternally(url);
        } else if (popup != null) {
          if (popup.isClosed) return null;
          popup.navigate(url.toString());
          // Sağlayıcı sayfası pencere bağını koparabilir (COOP) ve pencere
          // açıkken kapalı görünebilir. Bu yüzden kapanma, odak bu sayfaya
          // dönmeden vazgeçme sayılmaz.
          popupAbandoned = () => popup.isClosed && page.hasFocus;
          cleanups.add(_listenToPopup(page, checkout.id, wait));
        } else {
          // Sağlayıcıdan "geri" ile dönülünce sayfa bellekten canlanır.
          cleanups.add(
            page.onRestoredFromCache(() {
              wait
                ..abandoned = true
                ..wake();
            }),
          );
          active.replaceable = true;
          page.assign(url.toString());
        }
      }
      return await _waitForResult(
        () => <String>{appUserId, _host.appUserId},
        checkout.id,
        wait,
        last: checkout,
        abandoned: popupAbandoned,
        timeout: _settings.pollTimeout,
        delayFirst: needsPage || checkout.status == CheckoutStatus.processing,
      );
    } finally {
      for (final void Function() cleanup in cleanups) {
        cleanup();
      }
    }
  }

  Future<void> _openExternally(Uri url) async {
    try {
      await (_settings.openCheckoutUrl ?? openInSystemBrowser)(url);
    } on Object catch (e) {
      throw MonaryoException(
        code: MonaryoErrorCode.storeNotAvailable,
        message:
            'Ödeme sayfası sistem tarayıcısında açılamadı; configure içinde '
            'openCheckoutUrl verin.',
        cause: e,
      );
    }
  }

  /// Dönüş adresindeki ya da cihazda saklanan oturumun sonucunu döndürür;
  /// oturum yoksa `null`.
  Future<ResumeCheckoutResult?> resume() {
    final Future<ResumeCheckoutResult?>? running = _resuming;
    if (running != null) return running;
    if (_lastResume != null) {
      return Future<ResumeCheckoutResult?>.value(_lastResume);
    }
    late final Future<ResumeCheckoutResult?> run;
    run = () async {
      try {
        final ResumeCheckoutResult? result = await _resumeOnce();
        // Kesin sonuç saklanır: `configure` sırasındaki kendiliğinden çağrının
        // sonucu sonra da okunabilir.
        if (result != null &&
            result.status != ResumeCheckoutStatus.pending &&
            identical(_resuming, run)) {
          _lastResume = result;
        }
        return result;
      } finally {
        if (identical(_resuming, run)) _resuming = null;
      }
    }();
    return _resuming = run;
  }

  Future<ResumeCheckoutResult?> _resumeOnce() async {
    // `_resuming` ataması tamamlanmadan sonuç üretilmez.
    await null;
    final CheckoutPage? page = _page;
    final CheckoutReturn? returned = page == null
        ? null
        : CheckoutReturn.parse(page.href);
    if (page != null && returned != null && returned.isPopup) {
      // Ödeme penceresindeyiz: açan sayfaya haber verilir ve pencere kapanır.
      // Kapanamazsa sonuç burada da izlenir.
      final CheckoutChannel? channel = _openChannel(page);
      channel
        ?..post(<String, Object>{
          'checkoutId': returned.checkoutId,
          'cancelled': returned.isCancelled,
        })
        ..close();
      page.close();
    }
    final _PendingCheckout? pending = await _load();
    final String? checkoutId = returned?.checkoutId ?? pending?.checkoutId;
    if (checkoutId == null) return null;
    final _WaitState wait = _WaitState(_disposal)
      ..abandoned = returned?.isCancelled ?? false;
    try {
      final ResumeCheckoutResult result = await _waitForResult(
        () => <String>{
          if (pending != null && pending.checkoutId == checkoutId)
            pending.appUserId,
          _host.appUserId,
        },
        checkoutId,
        wait,
        // Adreste parametre yoksa kullanıcı ödemeden dönmemiştir; durum bir kez
        // sorulur, uygulama bekletilmez.
        timeout: returned == null ? Duration.zero : _settings.pollTimeout,
        delayFirst: false,
      );
      // Ödeme penceresinin sonucunu açan sayfadaki `purchase` bildirir.
      if (returned == null || !returned.isPopup) {
        await _reportResumed(
          result,
          pending != null && pending.checkoutId == checkoutId ? pending : null,
          returned: returned != null,
        );
      }
      return result;
    } on MonaryoException catch (e) {
      if (e.code != MonaryoErrorCode.checkoutNotFound) rethrow;
      await _forget(checkoutId);
      _cleanAddressBar();
      return null;
    }
  }

  /// Durumu kesinleşene, kullanıcı vazgeçene ya da süre dolana kadar sorar. Ağ
  /// hatası ve geçici sunucu hatası beklemeyi bitirmez.
  Future<ResumeCheckoutResult> _waitForResult(
    Set<String> Function() owners,
    String checkoutId,
    _WaitState wait, {
    required Duration timeout,
    required bool delayFirst,
    Checkout? last,
    bool Function()? abandoned,
  }) async {
    Checkout current =
        last ??
        Checkout(
          id: checkoutId,
          provider: 'unknown',
          status: CheckoutStatus.open,
          productId: '',
        );
    bool expired = timeout <= Duration.zero;
    final Timer? deadline = expired
        ? null
        : Timer(timeout, () {
            expired = true;
            wait.wake();
          });
    int closedChecks = 0;
    try {
      if (delayFirst) await wait.sleep(_settings.pollInterval);
      while (true) {
        // İptalde saklanan oturum ve adres çubuğu korunur; sonuç sonra yeniden
        // sorulabilir.
        if (wait.isCancelled) {
          return ResumeCheckoutResult(
            status: ResumeCheckoutStatus.cancelled,
            checkout: current,
          );
        }
        // Son sorgu süre dolduktan sonra da yapılır.
        final bool lastAttempt = expired;
        final bool closed = abandoned?.call() ?? false;
        final bool left = wait.abandoned;
        try {
          final _Snapshot snapshot = await _fetch(owners(), checkoutId);
          current = snapshot.checkout;
          if (current.status == CheckoutStatus.completed ||
              current.status == CheckoutStatus.expired ||
              current.status == CheckoutStatus.failed) {
            return await _settle(snapshot, isFinal: true);
          }
          final bool isOpen = current.status == CheckoutStatus.open;
          closedChecks = closed && isOpen ? closedChecks + 1 : 0;
          // Ödeme açıkken ayrılan kullanıcı vazgeçmiştir; `processing`
          // durumunda ödeme alınmış olabilir, beklenir.
          if (isOpen && (left || closedChecks >= 2)) {
            return await _settle(_Snapshot(current, null), isFinal: false);
          }
        } on Exception catch (e) {
          if (e is MonaryoException && !e.isRetryable) rethrow;
          _host.log('Ödeme durumu okunamadı, yeniden denenecek', e);
        }
        if (lastAttempt) {
          return ResumeCheckoutResult(
            status: ResumeCheckoutStatus.pending,
            checkout: current,
          );
        }
        if (!expired) await wait.sleep(_settings.pollInterval);
      }
    } finally {
      deadline?.cancel();
    }
  }

  /// Kesinleşen sonucu işler. [isFinal] ise saklanan oturum silinir;
  /// vazgeçilen açık oturum yeniden kullanılmak üzere kalır.
  Future<ResumeCheckoutResult> _settle(
    _Snapshot snapshot, {
    required bool isFinal,
  }) async {
    final Checkout checkout = snapshot.checkout;
    final CustomerInfo? info = snapshot.customerInfo;
    final bool completed =
        isFinal && checkout.status == CheckoutStatus.completed;
    if (completed && info == null) {
      throw const MonaryoException(
        code: MonaryoErrorCode.unexpectedResponse,
        message: 'Tamamlanan ödemede abone bilgisi yok.',
      );
    }
    if (isFinal) await _forget(checkout.id);
    _cleanAddressBar();
    if (completed) {
      return ResumeCheckoutResult(
        status: ResumeCheckoutStatus.completed,
        checkout: checkout,
        customerInfo: await _host.accept(info!),
      );
    }
    return ResumeCheckoutResult(
      status: !isFinal
          ? ResumeCheckoutStatus.cancelled
          : checkout.status == CheckoutStatus.expired
          ? ResumeCheckoutStatus.expired
          : ResumeCheckoutStatus.failed,
      checkout: checkout,
    );
  }

  /// `purchase` her denemenin sonucunu bildirir. Yalnız, başka bir yoldan
  /// tamamlandığı zaten bildirilmiş oturum ikinci kez bildirilmez.
  Future<void> _reportPurchase(
    ResumeCheckoutResult? result,
    _ActivePurchase active,
  ) async {
    // Kapatılan örneğin yarıda kesilen beklemesi kullanıcının vazgeçmesi
    // değildir; sonucu sonraki açılış bildirir.
    if (_disposal.isCancelled) return;
    final ResumeCheckoutStatus status =
        result?.status ?? ResumeCheckoutStatus.cancelled;
    final String? checkoutId = result?.checkout.id ?? active.checkoutId;
    if (status == ResumeCheckoutStatus.completed &&
        _reported[checkoutId] == ResumeCheckoutStatus.completed) {
      return;
    }
    await _report(_eventType(status), active.event);
    if (checkoutId != null) await _markReported(checkoutId, status);
  }

  /// Dönüşte ya da açılışta okunan sonucu bildirir: daha önce bildirilmemişse
  /// sonucun kendisini, bildirilmişse yalnız sonradan tamamlanmayı. Kullanıcı
  /// ödemeden dönmediyse süren ödeme sonuç sayılmaz.
  Future<void> _reportResumed(
    ResumeCheckoutResult result,
    _PendingCheckout? pending, {
    required bool returned,
  }) async {
    final ResumeCheckoutStatus status = result.status;
    final String checkoutId = result.checkout.id;
    final ResumeCheckoutStatus? previous =
        _reported[checkoutId] ??
        ((pending?.reported ?? false) ? ResumeCheckoutStatus.pending : null);
    final bool isNews = previous == null
        ? status != ResumeCheckoutStatus.pending || returned
        : status == ResumeCheckoutStatus.completed &&
              previous != ResumeCheckoutStatus.completed;
    if (!isNews) return;
    final _CheckoutEvent stored =
        pending?.event ?? const _CheckoutEvent.unknown();
    await _report(
      _eventType(status),
      _CheckoutEvent(
        appUserId: pending?.appUserId ?? _host.appUserId,
        // Oturum hiç okunamadıysa sağlayıcı yer tutucudur; saklanan kullanılır.
        provider: PurchaseEvent.stores.contains(result.checkout.provider)
            ? result.checkout.provider
            : stored.provider,
        productId: result.checkout.productId.isEmpty
            ? stored.productId
            : result.checkout.productId,
        context: stored.context,
      ),
    );
    await _markReported(checkoutId, status);
  }

  static PurchaseEventType _eventType(ResumeCheckoutStatus status) =>
      switch (status) {
        ResumeCheckoutStatus.completed => PurchaseEventType.purchaseCompleted,
        ResumeCheckoutStatus.failed => PurchaseEventType.purchaseFailed,
        ResumeCheckoutStatus.pending => PurchaseEventType.purchasePending,
        ResumeCheckoutStatus.cancelled ||
        ResumeCheckoutStatus.expired => PurchaseEventType.purchaseCancelled,
      };

  Future<void> _report(
    PurchaseEventType type,
    _CheckoutEvent event, {
    MonaryoException? error,
  }) => _host.report(
    CheckoutReport(
      type: type,
      appUserId: event.appUserId ?? _host.appUserId,
      provider: event.provider,
      productId: event.productId,
      context: event.context,
      error:
          error ??
          (type == PurchaseEventType.purchaseFailed ? _paymentFailed : null),
    ),
  );

  /// Bildirilen sonucu hatırlar. Oturum cihazda saklı kalıyorsa (vazgeçilen ya
  /// da süren ödeme) işaret kayda da yazılır ki sayfa yenilenince aynı sonuç
  /// yeniden bildirilmesin.
  Future<void> _markReported(
    String checkoutId,
    ResumeCheckoutStatus status,
  ) async {
    _reported[checkoutId] = status;
    try {
      final _PendingCheckout? record = await _load();
      if (record != null &&
          record.checkoutId == checkoutId &&
          !record.reported) {
        await _host.write(record.withReported().encode());
      }
    } on Object catch (e) {
      _host.log('Ödeme kaydı güncellenemedi', e);
    }
  }

  static const MonaryoException _paymentFailed = MonaryoException(
    code: MonaryoErrorCode.storeError,
    message: 'Ödeme başarısız oldu.',
    failureReason: MonaryoFailureReason.storeProblem,
  );

  CustomerInfo _toCustomerInfo(
    ResumeCheckoutResult? result,
    WebProduct product,
  ) {
    switch (result?.status) {
      case ResumeCheckoutStatus.completed:
        return result!.customerInfo!;
      case ResumeCheckoutStatus.failed:
        throw _paymentFailed;
      case ResumeCheckoutStatus.pending:
        throw MonaryoException(
          code: MonaryoErrorCode.paymentPending,
          failureReason: MonaryoFailureReason.pending,
          message:
              'Ödeme (${result!.checkout.id}) henüz sonuçlanmadı; sonucu '
              'resumeCheckout() ile yeniden sorun.',
        );
      case ResumeCheckoutStatus.cancelled:
      case ResumeCheckoutStatus.expired:
      case null:
        throw _cancelled(product);
    }
  }

  /// Aynı istek için bekleyen oturum varsa onu kullanır; yoksa yenisini açar.
  ///
  /// `Idempotency-Key` istekten **önce** saklanır: yanıt kaybolsa ya da uygulama
  /// kapansa bile sonraki deneme aynı anahtarla aynı oturumu alır.
  Future<_Snapshot> _openSession(
    Map<String, dynamic> body,
    String appUserId,
    CheckoutCancellation cancellation,
    Map<String, Object> event,
  ) async {
    // Alıcı bilgisi cihazda saklanmaz; aynı gövdeyi tanımak için özet yeter.
    final String fingerprint = sha256
        .convert(utf8.encode(jsonEncode(body)))
        .toString();
    _PendingCheckout? pending = await _load();
    if (pending != null &&
        (pending.fingerprint != fingerprint ||
            pending.appUserId != appUserId)) {
      pending = null;
    }
    final String? knownId = pending?.checkoutId;
    if (knownId != null) {
      final _Snapshot? reused = await _fetchOrNull(appUserId, knownId);
      if (reused != null && !reused.isDead) return reused;
      pending = null;
    } else if (pending != null &&
        _host.now().difference(pending.createdAt) > _unresolvedCreateTtl) {
      pending = null;
    }

    int busy = 0;
    for (int attempt = 1; ; attempt++) {
      // Yeni deneme kendi bağlamını yazar ve önceki bildirim işaretini siler.
      final _PendingCheckout record = pending =
          (pending ??
                  _PendingCheckout(
                    idempotencyKey: _uuid.v4(),
                    appUserId: appUserId,
                    fingerprint: fingerprint,
                    createdAt: _host.now(),
                  ))
              .withEvent(event);
      await _host.write(record.encode());
      final _Snapshot snapshot;
      try {
        snapshot = _Snapshot.from(
          await _host.api.postVerified(
            '/sdk/v1/checkouts',
            body,
            idempotencyKey: record.idempotencyKey,
          ),
        );
      } on MonaryoException catch (e, stackTrace) {
        // Yanıtı kaybolan önceki istek sunucuda sürüyor; aynı anahtar o oturumu
        // verecektir.
        final bool inProgress = e.code == MonaryoErrorCode.checkoutInProgress;
        if (inProgress &&
            busy++ < _inProgressRetries &&
            !cancellation.isCancelled) {
          await _WaitState(cancellation).sleep(_settings.pollInterval);
          if (!cancellation.isCancelled) {
            attempt--;
            continue;
          }
        }
        // Kesin ret: oturum açılmadı, anahtar bir daha kullanılmaz. Belirsiz ya
        // da imzası doğrulanamayan sonuçta anahtar korunur.
        final int status = e.status ?? 0;
        if (status >= 400 &&
            status < 500 &&
            status != 429 &&
            !inProgress &&
            e.code != MonaryoErrorCode.signatureVerificationFailed) {
          await _host.remove();
        }
        Error.throwWithStackTrace(
          withIdempotencyKey(e, record.idempotencyKey),
          stackTrace,
        );
      }
      if (snapshot.isDead && attempt == 1) {
        pending = null;
        continue;
      }
      await _host.write(record.withCheckout(snapshot.checkout.id).encode());
      return snapshot;
    }
  }

  Future<_Snapshot?> _fetchOrNull(String appUserId, String checkoutId) async {
    try {
      return await _fetch(<String>{appUserId}, checkoutId);
    } on MonaryoException catch (e) {
      if (e.code == MonaryoErrorCode.checkoutNotFound) return null;
      rethrow;
    }
  }

  /// Ödeme sürerken kimlik değişmiş olabilir; oturum [owners] sırasıyla aranır.
  Future<_Snapshot> _fetch(Set<String> owners, String checkoutId) async {
    for (final String owner in owners) {
      try {
        return _Snapshot.from(
          await _host.api.getVerified(
            '/sdk/v1/checkouts/${Uri.encodeComponent(checkoutId)}',
            query: <String, String>{'appUserId': owner},
          ),
        );
      } on MonaryoException catch (e) {
        if (e.code != MonaryoErrorCode.checkoutNotFound ||
            owner == owners.last) {
          rethrow;
        }
      }
    }
    throw StateError('owners boş olamaz');
  }

  Map<String, String> _returnUrls(
    CheckoutPage page,
    PurchaseOptions options, {
    required bool popup,
  }) {
    final String? configured = options.successUrl ?? _settings.successUrl;
    final String? here = isWebUrl(page.href)
        ? withoutCheckoutParams(page.href)
        : null;
    final String? success = configured ?? here;
    final String? cancel =
        options.cancelUrl ?? _settings.cancelUrl ?? configured ?? here;
    for (final (String name, String? value) in <(String, String?)>[
      ('successUrl', success),
      ('cancelUrl', cancel),
    ]) {
      if (value == null || !isWebUrl(value)) {
        throw MonaryoException(
          code: MonaryoErrorCode.validationFailed,
          message: '`$name` tam bir https adresi olmalı.',
          fields: <String, String>{
            name: value == null ? 'required' : 'invalid',
          },
        );
      }
    }
    String mark(String url) =>
        popup ? withParam(url, checkoutPopupParam, '1') : url;
    return <String, String>{
      'successUrl': mark(success!),
      'cancelUrl': mark(withParam(cancel!, checkoutResultParam, 'cancelled')),
    };
  }

  CheckoutPopup? _openPopup(CheckoutPage page) {
    try {
      return page.openPopup();
    } on Object catch (e) {
      _host.log('Ödeme penceresi açılamadı; aynı sekmede sürülecek', e);
      return null;
    }
  }

  CheckoutChannel? _openChannel(CheckoutPage page) {
    try {
      return page.openChannel();
    } on Object catch (e) {
      // Kanal yoksa sonuç yalnız sunucudan sorularak alınır.
      _host.log('Pencereler arası kanal açılamadı', e);
      return null;
    }
  }

  void Function() _listenToPopup(
    CheckoutPage page,
    String checkoutId,
    _WaitState wait,
  ) {
    final CheckoutChannel? channel = _openChannel(page);
    if (channel == null) return () {};
    channel.listen((Map<Object?, Object?> message) {
      if (message['checkoutId'] != checkoutId) return;
      if (message['cancelled'] == true) wait.abandoned = true;
      wait.wake();
    });
    return channel.close;
  }

  void _closeQuietly(CheckoutPopup popup) {
    try {
      if (!popup.isClosed) popup.close();
    } on Object catch (e) {
      // Bağı kopmuş pencere kapatılamaz; kullanıcı kendisi kapatır.
      _host.log('Ödeme penceresi kapatılamadı', e);
    }
  }

  void _cleanAddressBar() {
    final CheckoutPage? page = _page;
    if (page == null) return;
    try {
      final String clean = withoutCheckoutParams(page.href);
      if (clean != page.href) page.replaceUrl(clean);
    } on Object catch (e) {
      // Adres temizlenemezse sonuç değişmez; parametre bir sonraki açılışta
      // yeniden sorgulanır.
      _host.log('Dönüş parametresi adresten kaldırılamadı', e);
    }
  }

  Future<_PendingCheckout?> _load() async {
    final String? raw = await _host.read();
    return raw == null ? null : _PendingCheckout.tryDecode(raw);
  }

  /// Yalnız bu oturumun kaydını siler; başka sekmenin yazdığı daha yeni kayıt
  /// korunur.
  Future<void> _forget(String checkoutId) async {
    if ((await _load())?.checkoutId == checkoutId) await _host.remove();
  }

  /// Çıkış yapan kullanıcının oturum sonucunu unutur ve süren beklemesini
  /// bitirir.
  void reset() {
    _resuming = null;
    _lastResume = null;
    _active?.cancellation.cancel();
  }

  /// Süren beklemeleri bitirir.
  void dispose() {
    _disposal.cancel();
    _active?.cancellation.cancel();
  }
}

class _ActivePurchase {
  _ActivePurchase(this.product, this.context);

  final WebProduct product;
  final PurchaseEventContext context;
  final CheckoutCancellation cancellation = CheckoutCancellation();

  /// Oturumu açan kullanıcı; oturum açılmadan önce `null`.
  String? appUserId;

  /// Açılan oturum; oturum açılmadan önce `null`.
  String? checkoutId;

  _CheckoutEvent get event => _CheckoutEvent(
    appUserId: appUserId,
    provider: product.provider,
    productId: product.productId,
    context: context,
  );

  /// Sağlayıcı sayfasına gidildi; bu sayfada yeni ödeme bunun yerine geçebilir.
  bool replaceable = false;
}

/// Bekleme sırasında dışarıdan gelen işaretler (geri dönüş, pencere, iptal).
class _WaitState {
  _WaitState(this._cancellation) {
    unawaited(_cancellation.whenCancelled.then((_) => wake()));
  }

  final CheckoutCancellation _cancellation;
  Completer<void>? _sleeping;
  bool _wakeRequested = false;

  /// Kullanıcı sağlayıcı sayfasından kesin olarak ayrıldı.
  bool abandoned = false;

  bool get isCancelled => _cancellation.isCancelled;

  /// Uykuyu bitirir; o sırada uyunmuyorsa sonraki uyku atlanır.
  void wake() {
    final Completer<void>? sleeping = _sleeping;
    if (sleeping == null) {
      _wakeRequested = true;
    } else if (!sleeping.isCompleted) {
      sleeping.complete();
    }
  }

  Future<void> sleep(Duration duration) async {
    if (_wakeRequested || isCancelled) {
      _wakeRequested = false;
      return;
    }
    final Completer<void> sleeping = _sleeping = Completer<void>();
    final Timer timer = Timer(duration, wake);
    await sleeping.future;
    timer.cancel();
    _sleeping = null;
  }
}

/// Sunucudan okunan oturum ve (tamamlandıysa) abone bilgisi.
class _Snapshot {
  const _Snapshot(this.checkout, this.customerInfo);

  factory _Snapshot.from(MonaryoApiResponse response) {
    final Map<String, dynamic> json = response.json;
    final Map<String, dynamic>? subscriber = Json.objectOrNull(
      json,
      'subscriber',
    );
    return _Snapshot(
      Checkout.fromJson(Json.object(json, 'checkout')),
      subscriber == null
          ? null
          : CustomerInfo.fromSubscriberJson(
              subscriber,
              verification: response.verification,
            ),
    );
  }

  final Checkout checkout;
  final CustomerInfo? customerInfo;

  /// Oturum artık ödenemez.
  bool get isDead =>
      checkout.status == CheckoutStatus.expired ||
      checkout.status == CheckoutStatus.failed;
}

/// Ödeme denemesinin olaylarda kullanılan bilgisi. Kişisel veri içermez.
class _CheckoutEvent {
  const _CheckoutEvent({
    required this.provider,
    required this.productId,
    required this.context,
    this.appUserId,
  });

  const _CheckoutEvent.unknown()
    : appUserId = null,
      provider = '',
      productId = '',
      context = const PurchaseEventContext();

  factory _CheckoutEvent.fromJson(Map<dynamic, dynamic> json) {
    final Object? provider = json['store'];
    final Object? productId = json['productId'];
    return _CheckoutEvent(
      provider: provider is String ? provider : '',
      productId: productId is String ? productId : '',
      context: PurchaseEventContext.fromJson(json),
    );
  }

  final String? appUserId;
  final String provider;
  final String productId;
  final PurchaseEventContext context;

  Map<String, Object> toJson() => <String, Object>{
    'store': provider,
    'productId': productId,
    ...context.toJson(),
  };
}

/// Cihazda saklanan son ödeme oturumu.
class _PendingCheckout {
  const _PendingCheckout({
    required this.idempotencyKey,
    required this.appUserId,
    required this.fingerprint,
    required this.createdAt,
    this.checkoutId,
    this.eventJson,
    this.reported = false,
  });

  /// Bozuk kayıtta `null` döner; yeni oturum açılır.
  static _PendingCheckout? tryDecode(String raw) {
    try {
      final Map<String, dynamic> json = jsonDecode(raw) as Map<String, dynamic>;
      final Object? event = json['event'];
      return _PendingCheckout(
        idempotencyKey: Json.string(json, 'idempotencyKey'),
        appUserId: Json.string(json, 'appUserId'),
        fingerprint: Json.string(json, 'fingerprint'),
        createdAt: Json.date(json, 'createdAt'),
        checkoutId: Json.stringOrNull(json, 'checkoutId'),
        // Eski sürümün yazdığı kayıtta bu iki alan yoktur.
        eventJson: event is Map ? event.cast<String, Object>() : null,
        reported: json['reported'] == true,
      );
    } on Object {
      return null;
    }
  }

  final String idempotencyKey;
  final String appUserId;
  final String fingerprint;
  final DateTime createdAt;
  final String? checkoutId;

  /// Denemenin olay bağlamı (sağlayıcı, ürün, paket, paywall).
  final Map<String, Object>? eventJson;

  /// Bu oturum için bir sonuç olayı gönderildi.
  final bool reported;

  _CheckoutEvent? get event {
    final Map<String, Object>? json = eventJson;
    return json == null ? null : _CheckoutEvent.fromJson(json);
  }

  _PendingCheckout withCheckout(String id) => _PendingCheckout(
    idempotencyKey: idempotencyKey,
    appUserId: appUserId,
    fingerprint: fingerprint,
    createdAt: createdAt,
    checkoutId: id,
    eventJson: eventJson,
    reported: reported,
  );

  _PendingCheckout withEvent(Map<String, Object> event) => _PendingCheckout(
    idempotencyKey: idempotencyKey,
    appUserId: appUserId,
    fingerprint: fingerprint,
    createdAt: createdAt,
    checkoutId: checkoutId,
    eventJson: event,
  );

  _PendingCheckout withReported() => _PendingCheckout(
    idempotencyKey: idempotencyKey,
    appUserId: appUserId,
    fingerprint: fingerprint,
    createdAt: createdAt,
    checkoutId: checkoutId,
    eventJson: eventJson,
    reported: true,
  );

  String encode() => jsonEncode(<String, Object>{
    'idempotencyKey': idempotencyKey,
    'appUserId': appUserId,
    'fingerprint': fingerprint,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'checkoutId': ?checkoutId,
    'event': ?eventJson,
    if (reported) 'reported': true,
  });
}

MonaryoPurchaseCancelled _cancelled(WebProduct product) =>
    MonaryoPurchaseCancelled(productId: product.productId);
