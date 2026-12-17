// Paketin dışına açılmayan türler; alan adları sözleşme 3.14 ile aynıdır.
// ignore_for_file: public_member_api_docs

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../errors.dart';
import '../events/paywall_events.dart' show generateUuidV4;
import '../logging.dart';
import '../models/customer_info.dart';
import 'customer_center_flow.dart';

/// Akışın SDK ile konuştuğu işlemler; testlerde sahte uygulama verilir.
abstract interface class CustomerCenterActions {
  /// Teklif bu cihazda bu satın alım için uygulanabiliyorsa `true`.
  bool supportsCenterOffer(
    CustomerCenterOffer offer,
    CustomerCenterTarget target,
  );

  Future<CustomerCenterConfig> loadCenterConfig(
    CustomerCenterTarget target, {
    required String sessionId,
    required String locale,
  });

  /// Olayı kalıcı kuyruğa yazar; ağ beklenmez.
  Future<void> trackCenterEvent(
    CustomerCenterEventDraft event, {
    required String locale,
  });

  Future<CustomerInfo> purchaseCenterOffer(
    CustomerCenterOffer offer,
    CustomerCenterTarget target,
  );

  Future<CustomerInfo> claimCenterAccess(
    CustomerCenterTarget target, {
    required String offerId,
    required String sessionId,
  });
}

/// Kullanıcı eyleminden sonra arayüzün yapması gereken iş.
sealed class CustomerCenterOutcome {
  const CustomerCenterOutcome();
}

/// Akış ekranı sürüyor ya da yapılacak bir şey yok.
class CenterStay extends CustomerCenterOutcome {
  const CenterStay();
}

/// Mağazanın iptal ya da iade sayfası açılmalı.
class CenterOpenStore extends CustomerCenterOutcome {
  const CenterOpenStore(this.kind);

  final CustomerCenterFlowKind kind;
}

/// Teklifin kendi adresi açılmalı (duraklatma).
class CenterOpenUrl extends CustomerCenterOutcome {
  const CenterOpenUrl(this.url);

  final Uri url;
}

/// Destek adresi açılmalı.
class CenterContactSupport extends CustomerCenterOutcome {
  const CenterContactSupport();
}

/// Uygulanan teklifin sonucu.
enum CustomerCenterResult { applied, planChanged, accessGranted, pending }

/// Teklif uygulandı ya da sonuç beklemede; [info] doluysa liste yenilenir.
class CenterFinished extends CustomerCenterOutcome {
  const CenterFinished(this.result, [this.info]);

  final CustomerCenterResult result;
  final CustomerInfo? info;
}

/// Teklif uygulanamadı; kullanıcı aynı adımda kalır.
class CenterFailed extends CustomerCenterOutcome {
  const CenterFailed(this.error);

  final MonaryoException error;
}

/// İptal ve iade akışını yürütür. Ayar [timeout] içinde okunamazsa ya da akış
/// kapalıysa kullanıcı beklemeden mağazaya geçer; akış iptali ya da iade
/// isteğini hiçbir zaman engellemez.
class CustomerCenterController extends ChangeNotifier {
  CustomerCenterController(
    this._actions, {
    this.timeout = const Duration(seconds: 3),
  });

  final CustomerCenterActions _actions;
  final Duration timeout;

  ({
    CustomerCenterTarget target,
    String sessionId,
    CustomerCenterConfig config,
  })?
  _prepared;
  CustomerCenterFlowSession? _session;
  CustomerCenterConfig? _config;
  bool _busy = false;
  bool _disposed = false;

  /// Açık olan akış; yoksa abonelik listesi gösterilir.
  CustomerCenterFlowSession? get session => _session;

  /// Son okunan ayar: hangi eylemlerin görüneceği ve destek adresi.
  CustomerCenterConfig? get config => _config;

  /// Ayar okunuyor ya da teklif uygulanıyor.
  bool get busy => _busy;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  /// Ekran açılınca ayarı okur; okunamazsa ekran değişmez.
  Future<void> prepare(
    CustomerCenterTarget? target, {
    required String locale,
  }) async {
    _prepared = null;
    if (target == null) {
      _config = null;
      return _changed();
    }
    final String sessionId = generateUuidV4();
    final CustomerCenterConfig? config = await _fetch(
      target,
      sessionId,
      locale,
    );
    if (config == null || _disposed) return;
    _prepared = (target: target, sessionId: sessionId, config: config);
    _config = config;
    _changed();
  }

  Future<CustomerCenterOutcome> start(
    CustomerCenterFlowKind kind,
    CustomerCenterTarget target, {
    required String locale,
  }) async {
    if (_busy || _session != null) return const CenterStay();
    String sessionId = _prepared?.sessionId ?? '';
    CustomerCenterConfig? config = _prepared?.target == target
        ? _prepared!.config
        : null;
    _prepared = null;
    if (config == null) {
      sessionId = generateUuidV4();
      config = await _working(() => _fetch(target, sessionId, locale));
    }
    if (_disposed) return const CenterStay();
    if (config == null) return CenterOpenStore(kind);
    _config = config;
    final CustomerCenterFlowSession? session = CustomerCenterFlowSession.start(
      kind: kind,
      target: target,
      sessionId: sessionId,
      config: config,
      supports: (CustomerCenterOffer offer) =>
          _actions.supportsCenterOffer(offer, target),
      onEvent: (CustomerCenterEventDraft event) => unawaited(
        _actions
            .trackCenterEvent(event, locale: locale)
            .onError(
              (Object e, StackTrace st) =>
                  MonaryoLog.warn('${event.type} olayı kaydedilemedi', e, st),
            ),
      ),
    );
    return session == null ? CenterOpenStore(kind) : _advance(session);
  }

  CustomerCenterOutcome answer(String reasonId, {String? comment}) => _move(
    (CustomerCenterFlowSession s) => s.answer(reasonId, comment: comment),
  );

  /// Anketi ya da teklifi geçip mağazaya gider.
  CustomerCenterOutcome skip() =>
      _move((CustomerCenterFlowSession s) => s.skip());

  /// Akışı kapatır; abonelik listesine dönülür.
  void close() {
    if (_busy) return;
    _session = null;
    _changed();
  }

  /// Gösterilen teklifi uygular.
  Future<CustomerCenterOutcome> accept() async {
    final CustomerCenterFlowSession? session = _session;
    final CustomerCenterStep? step = session?.step;
    if (_busy || session == null || step is! CustomerCenterOfferStep) {
      return const CenterStay();
    }
    final CustomerCenterOffer offer = step.offer;
    session.accept();
    if (offer.type == 'pause') {
      close();
      return CenterOpenUrl(Uri.parse(offer.url!));
    }
    if (offer.type == 'support') {
      close();
      return const CenterContactSupport();
    }
    try {
      final bool access = offer.type == 'promotional_access';
      final CustomerInfo info = await _working(
        () => access
            ? _actions.claimCenterAccess(
                session.target,
                offerId: offer.id,
                sessionId: session.sessionId,
              )
            : _actions.purchaseCenterOffer(offer, session.target),
      );
      close();
      return CenterFinished(
        access
            ? CustomerCenterResult.accessGranted
            : offer.type == 'switch_plan'
            ? CustomerCenterResult.planChanged
            : CustomerCenterResult.applied,
        info,
      );
    } on MonaryoPurchaseCancelled {
      return const CenterStay();
    } on MonaryoException catch (e) {
      if (e.code != MonaryoErrorCode.paymentPending) return CenterFailed(e);
      close();
      return const CenterFinished(CustomerCenterResult.pending);
    }
  }

  CustomerCenterOutcome _move(
    void Function(CustomerCenterFlowSession session) change,
  ) {
    final CustomerCenterFlowSession? session = _session;
    if (_busy || session == null) return const CenterStay();
    change(session);
    return _advance(session);
  }

  CustomerCenterOutcome _advance(CustomerCenterFlowSession session) {
    final bool toStore = session.step is CustomerCenterStoreStep;
    _session = toStore ? null : session;
    _changed();
    return toStore ? CenterOpenStore(session.kind) : const CenterStay();
  }

  Future<T> _working<T>(Future<T> Function() task) async {
    _busy = true;
    _changed();
    try {
      return await task();
    } finally {
      _busy = false;
      _changed();
    }
  }

  Future<CustomerCenterConfig?> _fetch(
    CustomerCenterTarget target,
    String sessionId,
    String locale,
  ) async {
    try {
      return await _actions
          .loadCenterConfig(target, sessionId: sessionId, locale: locale)
          .timeout(timeout);
    } on Exception catch (e) {
      // Akış ayarı isteğe bağlıdır; hata kullanıcının mağazaya geçmesini
      // geciktirmemeli.
      MonaryoLog.debug('Customer Center akış ayarı okunamadı', e);
      return null;
    }
  }
}
