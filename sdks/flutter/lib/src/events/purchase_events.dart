import '../errors.dart';
import 'sdk_event.dart';

/// Satın alma denemesi olay türleri (sözleşme 3.6.1).
enum PurchaseEventType {
  /// Mağaza satın almayı onayladı ve Monaryo doğruladı.
  purchaseCompleted('purchase_completed'),

  /// Kullanıcı satın almadan vazgeçti.
  purchaseCancelled('purchase_cancelled'),

  /// Ödeme onay bekliyor ya da henüz sonuçlanmadı.
  purchasePending('purchase_pending'),

  /// Satın alma başarısız oldu; `errorCode` zorunludur.
  purchaseFailed('purchase_failed'),

  /// Geri yükleme tamamlandı (geri yüklenecek işlem olmasa da).
  restoreCompleted('restore_completed'),

  /// Geri yükleme başarısız oldu; `errorCode` zorunludur.
  restoreFailed('restore_failed');

  const PurchaseEventType(this.wireName);

  /// API'deki adı.
  final String wireName;

  /// Olay bir geri yükleme sonucuysa `true`; bu olaylarda ürün kimliği yoktur.
  bool get isRestore => this == restoreCompleted || this == restoreFailed;

  /// Olay `errorCode` taşıyorsa `true`.
  bool get isFailure => this == purchaseFailed || this == restoreFailed;

  /// API adından çözer; bilinmeyen adda `null` döner.
  static PurchaseEventType? fromWireName(String value) {
    for (final PurchaseEventType type in values) {
      if (type.wireName == value) return type;
    }
    return null;
  }
}

/// Satın alma denemesinin olaya eklenen bağlamı: paket ve (varsa) paywall.
class PurchaseEventContext {
  /// Yeni bir [PurchaseEventContext] oluşturur.
  const PurchaseEventContext({
    this.offeringId,
    this.packageId,
    this.paywallId,
    this.paywallVersion,
    this.experimentId,
    this.variant,
    this.placement,
    this.locale,
  });

  /// Saklanan JSON'dan çözer; tanınmayan alanlar yok sayılır.
  factory PurchaseEventContext.fromJson(Map<dynamic, dynamic> json) {
    String? text(String key) {
      final Object? v = json[key];
      return v is String && v.isNotEmpty ? v : null;
    }

    final Object? version = json['paywallVersion'];
    return PurchaseEventContext(
      offeringId: text('offeringId'),
      packageId: text('packageId'),
      paywallId: text('paywallId'),
      paywallVersion: version is num ? version.toInt() : null,
      experimentId: text('experimentId'),
      variant: text('variant'),
      placement: text('placement'),
      locale: text('locale'),
    );
  }

  /// Teklif kimliği.
  final String? offeringId;

  /// Paket kimliği.
  final String? packageId;

  /// Paywall kimliği.
  final String? paywallId;

  /// Paywall sürümü.
  final int? paywallVersion;

  /// Deney kimliği.
  final String? experimentId;

  /// Varyant.
  final String? variant;

  /// Paywall'un gösterildiği yerleşim.
  final String? placement;

  /// Cihazın yerel ayarı (ör. `tr-TR`).
  final String? locale;

  /// Olay gövdesine eklenen alanlar.
  Map<String, Object> toJson() => <String, Object>{
    'offeringId': ?offeringId,
    'packageId': ?packageId,
    'paywallId': ?paywallId,
    'paywallVersion': ?paywallVersion,
    'experimentId': ?experimentId,
    'variant': ?variant,
    'placement': ?placement,
    'locale': ?locale,
  };
}

/// `POST /sdk/v1/events` ile gönderilen satın alma denemesi olayı.
///
/// SDK bu olayları `purchase`, `changeSubscription` ve `restorePurchases`
/// içinde kendisi üretir; gözlemci kipinde gönderilmez.
class PurchaseEvent implements SdkEvent {
  /// Yeni bir [PurchaseEvent] oluşturur.
  const PurchaseEvent({
    required this.id,
    required this.type,
    required this.appUserId,
    required this.occurredAt,
    required this.store,
    this.productId,
    this.errorCode,
    this.storeCode,
    this.context = const PurchaseEventContext(),
  });

  /// Olayda kabul edilen mağaza adları.
  static const Set<String> stores = <String>{
    'apple',
    'google',
    'amazon',
    'stripe',
    'paddle',
    'iyzico',
    'test',
  };

  static final RegExp _errorCodePattern = RegExp(r'^[a-z][a-z0-9_]{1,47}$');

  /// [value] `errorCode` biçimine uyuyorsa `true`.
  static bool isValidErrorCode(String value) =>
      _errorCodePattern.hasMatch(value);

  /// Kalıcı kuyruktaki JSON'dan çözer; bozuk kayıtta `null` döner.
  static PurchaseEvent? tryParse(Object? value) {
    if (value is! Map) return null;
    final Object? id = value['id'];
    final Object? type = value['type'];
    final Object? appUserId = value['appUserId'];
    final Object? occurredAt = value['occurredAt'];
    final Object? store = value['store'];
    if (id is! String ||
        type is! String ||
        appUserId is! String ||
        occurredAt is! String ||
        store is! String) {
      return null;
    }
    final PurchaseEventType? eventType = PurchaseEventType.fromWireName(type);
    final DateTime? at = DateTime.tryParse(occurredAt);
    if (eventType == null || at == null) return null;
    final Object? productId = value['productId'];
    final Object? errorCode = value['errorCode'];
    final Object? storeCode = value['storeCode'];
    return PurchaseEvent(
      id: id,
      type: eventType,
      appUserId: appUserId,
      occurredAt: at.toUtc(),
      store: store,
      productId: productId is String ? productId : null,
      errorCode: errorCode is String ? errorCode : null,
      storeCode: storeCode is String ? storeCode : null,
      context: PurchaseEventContext.fromJson(value),
    );
  }

  /// İstemcinin ürettiği UUID v4; yeniden denemelerde aynı kalır.
  @override
  final String id;

  /// Olay türü.
  final PurchaseEventType type;

  /// Deneme anındaki kullanıcı kimliği.
  final String appUserId;

  /// Olay zamanı (UTC).
  @override
  final DateTime occurredAt;

  /// Mağaza: `apple`, `google`, `amazon`, `stripe`, `paddle`, `iyzico`, `test`.
  final String store;

  /// Mağaza ürün kimliği; geri yükleme olaylarında `null`.
  final String? productId;

  /// Başarısızlık nedeni (sözleşme 7.5) ya da sunucunun hata kodu; yalnız
  /// `purchase_failed` ve `restore_failed` olaylarında.
  final String? errorCode;

  /// Mağazanın ham hata kodu (varsa).
  final String? storeCode;

  /// Paket ve paywall bağlamı.
  final PurchaseEventContext context;

  /// API gövdesindeki biçim.
  @override
  Map<String, Object> toJson() => <String, Object>{
    'id': id,
    'type': type.wireName,
    'appUserId': appUserId,
    'occurredAt': isoSeconds(occurredAt),
    'store': store,
    'productId': ?productId,
    'errorCode': ?errorCode,
    'storeCode': ?storeCode,
    ...context.toJson(),
  };
}

/// Deneme sayılmayan istemci hataları: mağazaya ya da Monaryo'ya gidilmeden,
/// çağrının ön koşulu sağlanmadığı için fırlatılırlar.
const Set<String> _preconditionCodes = <String>{
  MonaryoErrorCode.purchaseInProgress,
  MonaryoErrorCode.validationFailed,
  MonaryoErrorCode.offerNotSupported,
  MonaryoErrorCode.unsupportedPlatform,
  MonaryoErrorCode.observerModeEnabled,
  MonaryoErrorCode.observerModeRequired,
  MonaryoErrorCode.noActiveSubscription,
  MonaryoErrorCode.notConfigured,
};

/// Satın alma hatasının olay türü; deneme sayılmayan hatalarda `null`.
PurchaseEventType? purchaseOutcomeOf(MonaryoException error) {
  final String? reason = error.failureReason;
  if (reason == MonaryoFailureReason.cancelled ||
      error.code == MonaryoErrorCode.purchaseCancelled) {
    return PurchaseEventType.purchaseCancelled;
  }
  if (reason == MonaryoFailureReason.pending ||
      error.code == MonaryoErrorCode.paymentPending) {
    return PurchaseEventType.purchasePending;
  }
  if (reason == null &&
      error.status == null &&
      _preconditionCodes.contains(error.code)) {
    return null;
  }
  return PurchaseEventType.purchaseFailed;
}

/// Hatanın olaydaki `errorCode` değeri: mağaza hatasında sözleşme 7.5'teki
/// neden, Monaryo'nun reddinde sunucunun hata kodu, Monaryo'ya ulaşılamadıysa
/// `network_error`.
String purchaseErrorCodeOf(MonaryoException error) {
  final String? reason = error.failureReason;
  if (reason != null && PurchaseEvent.isValidErrorCode(reason)) return reason;
  if (error.code == MonaryoErrorCode.storeError ||
      !PurchaseEvent.isValidErrorCode(error.code)) {
    return MonaryoFailureReason.storeProblem;
  }
  return error.code;
}
