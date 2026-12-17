import 'package:flutter/services.dart';

import '../errors.dart';

/// Mağaza hatasının sözleşme 7.5'teki nedeni ve ham mağaza kodu.
class StoreFailure {
  /// Yeni bir [StoreFailure] oluşturur.
  const StoreFailure(this.reason, [this.storeCode]);

  /// Nedeni ayırt edilemeyen mağaza hatası.
  static const StoreFailure unknown = StoreFailure(
    MonaryoFailureReason.storeProblem,
  );

  /// Bkz. [MonaryoFailureReason].
  final String reason;

  /// Mağazanın ham kodu; mağaza kod vermediyse `null`.
  final String? storeCode;

  /// Play Billing yanıt adları: eklentideki `BillingResponse` adı →
  /// (Play sabiti, sayısal kod, neden).
  static const Map<String, (String, int, String)>
  _playResponses = <String, (String, int, String)>{
    'serviceTimeout': (
      'SERVICE_TIMEOUT',
      -3,
      MonaryoFailureReason.storeUnavailable,
    ),
    'featureNotSupported': (
      'FEATURE_NOT_SUPPORTED',
      -2,
      MonaryoFailureReason.featureNotSupported,
    ),
    'serviceDisconnected': (
      'SERVICE_DISCONNECTED',
      -1,
      MonaryoFailureReason.storeUnavailable,
    ),
    'userCanceled': ('USER_CANCELED', 1, MonaryoFailureReason.cancelled),
    'serviceUnavailable': (
      'SERVICE_UNAVAILABLE',
      2,
      MonaryoFailureReason.storeUnavailable,
    ),
    'billingUnavailable': (
      'BILLING_UNAVAILABLE',
      3,
      MonaryoFailureReason.billingUnavailable,
    ),
    'itemUnavailable': (
      'ITEM_UNAVAILABLE',
      4,
      MonaryoFailureReason.productNotAvailable,
    ),
    'developerError': (
      'DEVELOPER_ERROR',
      5,
      MonaryoFailureReason.developerError,
    ),
    'error': ('ERROR', 6, MonaryoFailureReason.storeProblem),
    'itemAlreadyOwned': (
      'ITEM_ALREADY_OWNED',
      7,
      MonaryoFailureReason.productAlreadyOwned,
    ),
    'itemNotOwned': ('ITEM_NOT_OWNED', 8, MonaryoFailureReason.productNotOwned),
    'networkError': ('NETWORK_ERROR', 12, MonaryoFailureReason.networkError),
  };

  /// StoreKit 2 hata adları (`StoreKitError` ve `Product.PurchaseError`).
  static const Map<String, String> _storeKitCases = <String, String>{
    'userCancelled': MonaryoFailureReason.cancelled,
    'networkError': MonaryoFailureReason.networkError,
    'purchaseNotAllowed': MonaryoFailureReason.billingUnavailable,
    'unsupported': MonaryoFailureReason.featureNotSupported,
    'productUnavailable': MonaryoFailureReason.productNotAvailable,
    'notAvailableInStorefront': MonaryoFailureReason.productNotAvailable,
    'ineligibleForOffer': MonaryoFailureReason.offerNotEligible,
    'invalidOfferIdentifier': MonaryoFailureReason.offerInvalid,
    'invalidOfferPrice': MonaryoFailureReason.offerInvalid,
    'invalidOfferSignature': MonaryoFailureReason.offerInvalid,
    'missingOfferParameters': MonaryoFailureReason.offerInvalid,
    'notEntitled': MonaryoFailureReason.notEntitled,
    'invalidQuantity': MonaryoFailureReason.developerError,
    'systemError': MonaryoFailureReason.storeProblem,
    'unknown': MonaryoFailureReason.storeProblem,
  };

  /// `in_app_purchase_storekit` eklentisinin kendi hata kodlarından nedeni
  /// belli olanlar; ötekiler `store_problem` sayılır.
  static const Map<String, String> _storeKitPluginCodes = <String, String>{
    'storekit2_failed_to_fetch_product':
        MonaryoFailureReason.productNotAvailable,
    'storekit2_unsupported_platform_version':
        MonaryoFailureReason.featureNotSupported,
  };

  /// Eklentinin, asıl StoreKit hatasını `details` alanında taşıdığı kodu.
  static const String _syncFailedCode = 'storekit2_failed_to_sync_to_app_store';

  /// `SKErrorDomain` kodları (StoreKit 1).
  static const Map<int, String> _skErrorCodes = <int, String>{
    2: MonaryoFailureReason.cancelled,
    4: MonaryoFailureReason.billingUnavailable,
    5: MonaryoFailureReason.productNotAvailable,
    7: MonaryoFailureReason.networkError,
    11: MonaryoFailureReason.offerInvalid,
    12: MonaryoFailureReason.offerInvalid,
    13: MonaryoFailureReason.offerInvalid,
    14: MonaryoFailureReason.offerInvalid,
    18: MonaryoFailureReason.offerNotEligible,
    19: MonaryoFailureReason.featureNotSupported,
  };

  static final RegExp _identifier = RegExp(r'^[A-Za-z][A-Za-z0-9_]*');
  static final RegExp _typeName = RegExp(r'^[A-Za-z][A-Za-z0-9_.]{0,39}$');
  static final RegExp _nsError = RegExp(
    r'^Error Domain=([A-Za-z][A-Za-z0-9_.]{0,59}) Code=(-?\d{1,10})\b',
  );
  static final RegExp _playResponse = RegExp(r'BillingResponse\.([A-Za-z]+)');

  /// Play Billing hatasını eşler. [message] eklentinin `IAPError.message`
  /// değeridir (`BillingResponse.<ad>`; geri yüklemede virgülle birkaç ad).
  ///
  /// Yanıt adı bulunamazsa `null` döner.
  static StoreFailure? fromPlayBilling(String? message) {
    if (message == null) return null;
    for (final RegExpMatch match in _playResponse.allMatches(message)) {
      final String name = match.group(1)!;
      if (name == 'ok') continue;
      final (String, int, String)? known = _playResponses[name];
      if (known == null) {
        return StoreFailure(
          MonaryoFailureReason.storeProblem,
          sanitizeStoreCode('BillingResponse.$name'),
        );
      }
      return StoreFailure(known.$3, '${known.$1}(${known.$2})');
    }
    return null;
  }

  /// StoreKit'ten gelen [PlatformException] hatasını eşler.
  ///
  /// Eklenti Swift hatasını `code = "\(error)"`, `message = tür adı` olarak
  /// iletir. Hatanın ilişkili değeri (ör. `networkError(URLError…)`) ayrıntı
  /// içerebildiği için yalnız baştaki ad okunur.
  static StoreFailure fromStoreKit(PlatformException error) {
    final String code = error.code;
    if (code.startsWith('storekit2_') || code.startsWith('storekit_')) {
      final Object? details = error.details;
      final String? wrapped = code == _syncFailedCode && details is String
          ? _storeKitCases[_identifier.stringMatch(details)]
          : null;
      return StoreFailure(
        wrapped ??
            _storeKitPluginCodes[code] ??
            MonaryoFailureReason.storeProblem,
        sanitizeStoreCode(code),
      );
    }

    final RegExpMatch? ns = _nsError.firstMatch(code);
    if (ns != null) {
      return fromNSError(ns.group(1)!, int.parse(ns.group(2)!));
    }

    final String? name = _identifier.stringMatch(code);
    final String type = error.message ?? '';
    if (name == null || !_typeName.hasMatch(type)) return unknown;
    // `Product.PurchaseError` tür adı kimi sürümlerde nitelenmiş gelir.
    final String shortType = type.split('.').last;
    if (shortType != 'StoreKitError' && shortType != 'PurchaseError') {
      return unknown;
    }
    return StoreFailure(
      _storeKitCases[name] ?? MonaryoFailureReason.storeProblem,
      sanitizeStoreCode('$shortType.$name'),
    );
  }

  /// `NSError` alanı ve koduyla eşler (StoreKit 1 ve sistem hataları).
  static StoreFailure fromNSError(String domain, int code) {
    final String reason = switch (domain) {
      'SKErrorDomain' =>
        _skErrorCodes[code] ?? MonaryoFailureReason.storeProblem,
      'NSURLErrorDomain' => MonaryoFailureReason.networkError,
      _ => MonaryoFailureReason.storeProblem,
    };
    return StoreFailure(reason, sanitizeStoreCode('$domain($code)'));
  }
}

/// StoreKit'ten gelen [PlatformException] hatasını nedeni ve ham koduyla
/// `store_error` hatasına çevirir.
MonaryoException storeKitException(PlatformException error) =>
    storeException(error, StoreFailure.fromStoreKit(error));

/// Mağaza eklentisinin [PlatformException] hatasını `store_error` hatasına
/// çevirir.
MonaryoException storeException(
  PlatformException error, [
  StoreFailure failure = StoreFailure.unknown,
]) => MonaryoException(
  code: MonaryoErrorCode.storeError,
  message: error.message ?? error.code,
  cause: error,
  failureReason: failure.reason,
  storeCode: failure.storeCode,
);

/// Ham mağaza kodunu sözleşmedeki biçime indirir: en çok 80 yazdırılabilir
/// ASCII karakter. Uymuyorsa `null` döner; kod kısaltılmaz, çünkü yarım kod
/// yanıltıcıdır.
String? sanitizeStoreCode(String? value) {
  if (value == null || value.isEmpty || value.length > 80) return null;
  // Sunucu boşlukla başlayan kodu reddeder; reddedilen olay bütün grubu düşürür.
  if (value.startsWith(' ')) return null;
  for (final int unit in value.codeUnits) {
    if (unit < 0x20 || unit > 0x7E) return null;
  }
  return value;
}
