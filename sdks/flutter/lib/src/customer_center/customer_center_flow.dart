// Paketin dışına açılmayan türler; alan adları sözleşme 3.14 ile aynıdır.
// ignore_for_file: public_member_api_docs

import '../events/sdk_event.dart';
import '../models/json.dart';

/// Konsoldaki iptal ve iade akışı ayarının bu aboneye göre çözülmüş hâli
/// (`GET /sdk/v1/customer-center`, sözleşme 3.14.1). Metin alanı `null` ise
/// SDK'nın hazır metni gösterilir.
class CustomerCenterConfig {
  const CustomerCenterConfig({
    this.cancel,
    this.refund,
    this.offers = const <CustomerCenterOffer>[],
    this.supportEmail,
    this.supportUrl,
  });

  /// Tanınmayan alanlar yok sayılır.
  factory CustomerCenterConfig.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic>? support = Json.objectOrNull(json, 'support');
    CustomerCenterFlow? flow(String field) {
      final Map<String, dynamic>? value = Json.objectOrNull(json, field);
      return value == null ? null : CustomerCenterFlow.fromJson(value);
    }

    return CustomerCenterConfig(
      cancel: flow('cancel'),
      refund: flow('refund'),
      offers: <CustomerCenterOffer>[
        for (final Map<String, dynamic> o in Json.objectList(json, 'offers'))
          CustomerCenterOffer.fromJson(o),
      ],
      supportEmail: support == null ? null : _text(support, 'email'),
      supportUrl: support == null ? null : _text(support, 'url'),
    );
  }

  final CustomerCenterFlow? cancel;
  final CustomerCenterFlow? refund;
  final List<CustomerCenterOffer> offers;
  final String? supportEmail;
  final String? supportUrl;

  CustomerCenterFlow? flow(CustomerCenterFlowKind kind) =>
      kind == CustomerCenterFlowKind.cancel ? cancel : refund;
}

/// Bir akışın anketi ve nedensiz gösterilecek teklifi.
class CustomerCenterFlow {
  const CustomerCenterFlow({
    required this.survey,
    this.title,
    this.reasons = const <CustomerCenterReason>[],
    this.defaultOfferId,
  });

  factory CustomerCenterFlow.fromJson(Map<String, dynamic> json) =>
      CustomerCenterFlow(
        survey: Json.boolean(json, 'survey'),
        title: _text(json, 'title'),
        reasons: <CustomerCenterReason>[
          for (final Map<String, dynamic> r in Json.objectList(json, 'reasons'))
            CustomerCenterReason(
              id: Json.string(r, 'id'),
              title: _text(r, 'title'),
              freeText: Json.boolean(r, 'freeText'),
              offerId: _text(r, 'offerId'),
            ),
        ],
        defaultOfferId: _text(json, 'defaultOfferId'),
      );

  final bool survey;
  final String? title;
  final List<CustomerCenterReason> reasons;
  final String? defaultOfferId;
}

/// Anketteki tek seçenek.
class CustomerCenterReason {
  const CustomerCenterReason({
    required this.id,
    this.title,
    this.freeText = false,
    this.offerId,
  });

  final String id;
  final String? title;
  final bool freeText;
  final String? offerId;
}

/// Kullanıcıya gösterilebilecek teklif; uygunluğu sunucu denetlemiştir.
class CustomerCenterOffer {
  const CustomerCenterOffer({
    required this.id,
    required this.type,
    this.title,
    this.message,
    this.buttonTitle,
    this.productId,
    this.offerIdentifier,
    this.url,
  });

  factory CustomerCenterOffer.fromJson(Map<String, dynamic> json) =>
      CustomerCenterOffer(
        id: Json.string(json, 'id'),
        type: Json.string(json, 'type'),
        title: _text(json, 'title'),
        message: _text(json, 'message'),
        buttonTitle: _text(json, 'buttonTitle'),
        productId: _text(json, 'productId'),
        offerIdentifier: _text(json, 'offerIdentifier'),
        url: _text(json, 'url'),
      );

  final String id;
  final String type;
  final String? title;
  final String? message;
  final String? buttonTitle;
  final String? productId;
  final String? offerIdentifier;
  final String? url;

  /// Uygulamak için gereken alanı eksik teklif gösterilmez.
  bool get isUsable => switch (type) {
    'promotional' ||
    'win_back' ||
    'google_offer' => productId != null && offerIdentifier != null,
    'switch_plan' => productId != null,
    'pause' => url?.startsWith('https://') ?? false,
    'message' => message != null,
    _ => true,
  };
}

/// Akışın amacı: abonelik iptali ya da iade isteği.
enum CustomerCenterFlowKind { cancel, refund }

/// Akışın konusu olan satın alım; [store] sunucudaki mağaza adıdır.
class CustomerCenterTarget {
  const CustomerCenterTarget({required this.productId, required this.store});

  final String productId;
  final String store;

  @override
  bool operator ==(Object other) =>
      other is CustomerCenterTarget &&
      other.productId == productId &&
      other.store == store;

  @override
  int get hashCode => Object.hash(productId, store);
}

/// Akışın tek olayı (sözleşme 3.14.3); kimlik, zaman ve kullanıcı kuyruğa
/// yazılırken eklenir.
class CustomerCenterEventDraft {
  const CustomerCenterEventDraft({
    required this.type,
    required this.sessionId,
    required this.target,
    this.reasonId,
    this.comment,
    this.offerId,
  });

  final String type;
  final String sessionId;
  final CustomerCenterTarget target;
  final String? reasonId;
  final String? comment;
  final String? offerId;
}

/// `POST /sdk/v1/events` gövdesindeki müşteri merkezi olayı.
class CustomerCenterEvent implements SdkEvent {
  const CustomerCenterEvent({
    required this.id,
    required this.appUserId,
    required this.occurredAt,
    required this.draft,
    this.locale,
  });

  static const List<String> _names = <String>[
    'flow_started',
    'survey_answered',
    'offer_shown',
    'offer_accepted',
    'offer_declined',
    'flow_continued',
  ];

  static bool _isKnownType(String type) => CustomerCenterFlowKind.values.any(
    (CustomerCenterFlowKind kind) =>
        _names.any((String name) => type == '${kind.name}_$name'),
  );

  /// Kalıcı kuyruktaki JSON'dan çözer; bozuk kayıtta `null` döner.
  static CustomerCenterEvent? tryParse(Object? value) {
    if (value is! Map) return null;
    String? text(String key) {
      final Object? v = value[key];
      return v is String ? v : null;
    }

    final String? id = text('id');
    final String? type = text('type');
    final String? appUserId = text('appUserId');
    final DateTime? at = DateTime.tryParse(text('occurredAt') ?? '');
    final String? sessionId = text('sessionId');
    final String? store = text('store');
    final String? productId = text('productId');
    if (id == null ||
        type == null ||
        !_isKnownType(type) ||
        appUserId == null ||
        at == null ||
        sessionId == null ||
        store == null ||
        productId == null) {
      return null;
    }
    return CustomerCenterEvent(
      id: id,
      appUserId: appUserId,
      occurredAt: at.toUtc(),
      draft: CustomerCenterEventDraft(
        type: type,
        sessionId: sessionId,
        target: CustomerCenterTarget(productId: productId, store: store),
        reasonId: text('reasonId'),
        comment: text('comment'),
        offerId: text('offerId'),
      ),
      locale: text('locale'),
    );
  }

  @override
  final String id;
  final String appUserId;
  @override
  final DateTime occurredAt;
  final CustomerCenterEventDraft draft;
  final String? locale;

  @override
  Map<String, Object> toJson() => <String, Object>{
    'id': id,
    'type': draft.type,
    'appUserId': appUserId,
    'occurredAt': isoSeconds(occurredAt),
    'sessionId': draft.sessionId,
    'store': draft.target.store,
    'productId': draft.target.productId,
    'reasonId': ?draft.reasonId,
    'comment': ?draft.comment,
    'offerId': ?draft.offerId,
    'locale': ?locale,
  };
}

/// Akışın adımı.
sealed class CustomerCenterStep {
  const CustomerCenterStep();
}

/// Neden anketi.
class CustomerCenterSurveyStep extends CustomerCenterStep {
  const CustomerCenterSurveyStep();
}

/// Teklif.
class CustomerCenterOfferStep extends CustomerCenterStep {
  const CustomerCenterOfferStep(this.offer);

  final CustomerCenterOffer offer;
}

/// Mağazanın ekranı açılmalı.
class CustomerCenterStoreStep extends CustomerCenterStep {
  const CustomerCenterStoreStep();
}

/// İptal ve iade akışının arayüzden bağımsız durumu. Her adımda [skip] ile
/// doğrudan mağazaya geçilebilir; engelleyen bir adım yoktur.
class CustomerCenterFlowSession {
  CustomerCenterFlowSession._({
    required this.kind,
    required this.target,
    required this.sessionId,
    required this.flow,
    required List<CustomerCenterOffer> offers,
    required void Function(CustomerCenterEventDraft event) onEvent,
  }) : _offers = offers,
       _onEvent = onEvent;

  /// Açıklamanın en çok uzunluğu (Unicode kod noktası).
  static const int maxCommentLength = 500;

  /// Akışı başlatır; konsolda kapalıysa `null` döner. [supports] bu cihazda
  /// uygulanamayan teklifi eler; elenen teklif gösterilmeden atlanır.
  static CustomerCenterFlowSession? start({
    required CustomerCenterFlowKind kind,
    required CustomerCenterTarget target,
    required String sessionId,
    required CustomerCenterConfig config,
    required bool Function(CustomerCenterOffer offer) supports,
    required void Function(CustomerCenterEventDraft event) onEvent,
  }) {
    final CustomerCenterFlow? flow = config.flow(kind);
    if (flow == null) return null;
    final CustomerCenterFlowSession session = CustomerCenterFlowSession._(
      kind: kind,
      target: target,
      sessionId: sessionId,
      flow: flow,
      offers: config.offers
          .where((CustomerCenterOffer o) => o.isUsable && supports(o))
          .toList(),
      onEvent: onEvent,
    ).._record('flow_started');
    if (flow.survey && flow.reasons.isNotEmpty) {
      session._step = const CustomerCenterSurveyStep();
    } else {
      session._showOffer(flow.defaultOfferId);
    }
    return session;
  }

  final CustomerCenterFlowKind kind;
  final CustomerCenterTarget target;
  final String sessionId;
  final CustomerCenterFlow flow;
  final List<CustomerCenterOffer> _offers;
  final void Function(CustomerCenterEventDraft event) _onEvent;

  CustomerCenterStep _step = const CustomerCenterStoreStep();
  String? _reasonId;
  bool _accepted = false;

  /// Gösterilecek adım.
  CustomerCenterStep get step => _step;

  /// Nedeni (ve isteğe bağlı açıklamayı) kaydeder; nedene bağlı teklif varsa
  /// gösterir, yoksa mağazaya geçer.
  void answer(String reasonId, {String? comment}) {
    final CustomerCenterReason? reason = flow.reasons
        .where((CustomerCenterReason r) => r.id == reasonId)
        .firstOrNull;
    if (_step is! CustomerCenterSurveyStep || reason == null) return;
    _reasonId = reason.id;
    _record(
      'survey_answered',
      comment: reason.freeText ? _limit(comment) : null,
    );
    _showOffer(reason.offerId);
  }

  /// Anketi ya da teklifi geçip mağazaya gider.
  void skip() {
    final CustomerCenterStep current = _step;
    if (current is CustomerCenterStoreStep) return;
    // Kabul edip mağaza ekranında vazgeçen kullanıcı için ikinci bir yanıt
    // yazılmaz.
    if (current is CustomerCenterOfferStep && !_accepted) {
      _record('offer_declined', offerId: current.offer.id);
    }
    _goToStore();
  }

  /// Kullanıcı gösterilen teklifi kullanmak istedi. Satın alma sonucu mağaza
  /// işlemiyle sunucuda doğrulanır.
  void accept() {
    final CustomerCenterStep current = _step;
    if (current is! CustomerCenterOfferStep || _accepted) return;
    _accepted = true;
    _record('offer_accepted', offerId: current.offer.id);
  }

  void _showOffer(String? id) {
    final CustomerCenterOffer? offer = _offers
        .where((CustomerCenterOffer o) => o.id == id)
        .firstOrNull;
    if (offer == null) return _goToStore();
    _step = CustomerCenterOfferStep(offer);
    _record('offer_shown', offerId: offer.id);
  }

  void _goToStore() {
    _step = const CustomerCenterStoreStep();
    _record('flow_continued');
  }

  void _record(String name, {String? comment, String? offerId}) => _onEvent(
    CustomerCenterEventDraft(
      type: '${kind.name}_$name',
      sessionId: sessionId,
      target: target,
      reasonId: _reasonId,
      comment: comment,
      offerId: offerId,
    ),
  );

  static String? _limit(String? value) {
    final String text = value?.trim() ?? '';
    if (text.isEmpty) return null;
    return String.fromCharCodes(text.runes.take(maxCommentLength));
  }
}

String? _text(Map<String, dynamic> json, String field) {
  final String? value = Json.stringOrNull(json, field);
  return value == null || value.isEmpty ? null : value;
}
