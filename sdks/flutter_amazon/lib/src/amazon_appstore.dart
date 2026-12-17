import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:monaryo_flutter/monaryo_flutter.dart';

/// Amazon Appstore'dan satın alan mağaza katmanı.
///
/// ```dart
/// await Monaryo.configure(apiKey: 'mpk_...', store: AmazonAppstore());
/// ```
///
/// Yalnız Amazon Appstore'a çıkan Android yapısında verin; `android/`
/// projesinin `gradle.properties` dosyasında `monaryoAmazon=true` ister. iOS
/// ve web'de Amazon yoktur; orada oluşturmak `unsupported_platform` verir.
class AmazonAppstore implements MonaryoAmazonStore {
  /// Yeni bir [AmazonAppstore] oluşturur.
  AmazonAppstore() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      throw const MonaryoException(
        code: MonaryoErrorCode.unsupportedPlatform,
        message: 'Amazon Appstore yalnız Android uygulamalarında vardır.',
      );
    }
    _active = this;
    _channel.setMethodCallHandler(_onNativeCall);
  }

  static const MethodChannel _channel = MethodChannel('com.monaryo/amazon');

  /// Yerel bildirimleri alan son örnek.
  static AmazonAppstore? _active;

  final StreamController<List<StoreTransaction>> _transactions =
      StreamController<List<StoreTransaction>>.broadcast();

  @override
  MonaryoPlatform get platform => MonaryoPlatform.android;

  @override
  Stream<List<StoreTransaction>> get transactions => _transactions.stream;

  @override
  Future<bool> isAvailable() async {
    try {
      await _invoke('getPurchases', <String, Object?>{'all': false});
      return true;
    } on MonaryoException {
      return false;
    }
  }

  @override
  Future<Map<String, ProductDetails>> queryProducts(
    Set<String> productIds,
  ) async {
    final Object? result = await _invoke('getProducts', <String, Object?>{
      'skus': productIds.toList(),
    });
    return <String, ProductDetails>{
      for (final Map<Object?, Object?> product in _maps(result))
        product['sku']! as String: _product(product),
    };
  }

  @override
  Future<void> buy(ProductDetails product, {required bool consumable}) async {
    final _Purchases purchases = _Purchases.parse(
      await _invoke('purchase', <String, Object?>{
        'sku': product.id,
      }, productId: product.id),
    );
    final _Receipt? receipt = purchases.valid.firstOrNull;
    if (receipt == null) throw _missingReceipt;
    _emit(<StoreTransaction>[
      purchases.transaction(receipt, productId: product.id),
    ]);
  }

  @override
  Future<AmazonSubscriptionChange> modifySubscription(
    ProductDetails product, {
    required bool immediate,
  }) async {
    final _Purchases purchases = _Purchases.parse(
      await _invoke('modifySubscription', <String, Object?>{
        'sku': product.id,
        'immediate': immediate,
      }, productId: product.id),
    );
    final _Receipt? current =
        purchases.valid
            .where((_Receipt r) => r.matches(product.id))
            .firstOrNull ??
        purchases.valid.firstOrNull;
    if (current == null) throw _missingReceipt;
    return AmazonSubscriptionChange(
      current: purchases.transaction(current),
      ended: <StoreTransaction>[
        for (final _Receipt r in purchases.receipts)
          if (r.isCanceled) purchases.transaction(r, isFinished: true),
      ],
    );
  }

  @override
  Future<List<StoreTransaction>> restore() =>
      _purchases(all: true, status: StoreTransactionStatus.restored);

  @override
  Future<List<StoreTransaction>> unfinishedTransactions() =>
      _purchases(all: false, status: StoreTransactionStatus.purchased);

  @override
  Future<void> finish(
    StoreTransaction transaction, {
    required bool consume,
  }) async {
    await _invoke('notifyFulfilled', <String, Object?>{
      'receiptId': transaction.receiptId,
    });
  }

  @override
  Future<void> dispose() async {
    // `configure` eski örneği yenisi kurulduktan sonra kapatır; yeninin
    // dinleyicisi korunur.
    if (identical(_active, this)) {
      _active = null;
      _channel.setMethodCallHandler(null);
    }
    if (!_transactions.isClosed) await _transactions.close();
  }

  Future<List<StoreTransaction>> _purchases({
    required bool all,
    required StoreTransactionStatus status,
  }) async {
    final _Purchases purchases = _Purchases.parse(
      await _invoke('getPurchases', <String, Object?>{'all': all}),
    );
    return <StoreTransaction>[
      for (final _Receipt r in purchases.valid)
        purchases.transaction(r, status: status),
    ];
  }

  /// Yanıtı beklenmeyen satın alma (ör. uygulama satın alma sürerken yeniden
  /// başladıysa) bekleyen makbuz olarak okunur.
  Future<void> _onNativeCall(MethodCall call) async {
    if (call.method != 'unclaimedPurchases') return;
    try {
      _emit(await unfinishedTransactions());
    } on MonaryoException catch (e, st) {
      if (!_transactions.isClosed) _transactions.addError(e, st);
    }
  }

  void _emit(List<StoreTransaction> transactions) {
    if (!_transactions.isClosed && transactions.isNotEmpty) {
      _transactions.add(transactions);
    }
  }

  Future<Object?> _invoke(
    String method,
    Map<String, Object?> arguments, {
    String? productId,
  }) async {
    try {
      return await _channel.invokeMethod<Object?>(method, arguments);
    } on PlatformException catch (e) {
      throw _translate(e, productId);
    } on MissingPluginException catch (e) {
      throw MonaryoException(
        code: MonaryoErrorCode.storeNotAvailable,
        message: 'monaryo_flutter_amazon eklentisi uygulamaya bağlanmamış.',
        cause: e,
      );
    }
  }

  /// Amazon'un `PurchaseResponse.RequestStatus` adları → sözleşme 7.5 nedeni.
  /// Amazon ağ hatasını ve mağaza arızasını ayrı bildirmez.
  static const Map<String, String> _failureReasons = <String, String>{
    'failed': MonaryoFailureReason.cancelled,
    'pending': MonaryoFailureReason.pending,
    'invalid_sku': MonaryoFailureReason.productNotAvailable,
    'already_purchased': MonaryoFailureReason.productAlreadyOwned,
    'inactive_base_subscription': MonaryoFailureReason.storeProblem,
    'invalid_request': MonaryoFailureReason.storeProblem,
    'not_supported': MonaryoFailureReason.storeProblem,
  };

  static MonaryoException _translate(PlatformException e, String? productId) {
    final String? reason = _failureReasons[e.code];
    // Ham kod yalnız Amazon'un kendi durum adlarında bildirilir.
    final String? storeCode = reason == null ? null : e.code.toUpperCase();
    // Amazon, kullanıcının vazgeçmesini de FAILED ile bildirir; ayrı bir iptal
    // kodu yoktur.
    if (e.code == 'failed') {
      return MonaryoPurchaseCancelled(
        productId: productId,
        storeCode: storeCode,
      );
    }
    final (String code, String message) = switch (e.code) {
      'pending' => (
        MonaryoErrorCode.paymentPending,
        'Ödeme onay bekliyor; onaylandığında haklar customerInfoStream ile '
            'bildirilecek.',
      ),
      'invalid_sku' => (
        MonaryoErrorCode.storeError,
        'Ürün Amazon Appstore\'da satın alınamıyor.',
      ),
      'already_purchased' => (
        MonaryoErrorCode.storeError,
        'Ürün zaten satın alınmış; restorePurchases çağırın.',
      ),
      'inactive_base_subscription' => (
        MonaryoErrorCode.noActiveSubscription,
        'Ek abonelik için etkin bir temel Amazon aboneliği gerekir.',
      ),
      'invalid_request' => (
        MonaryoErrorCode.storeError,
        'Amazon abonelik değişimini geçersiz buldu; ürünlerin aynı abonelikte '
            'olduğunu denetleyin.',
      ),
      'not_supported' => (
        MonaryoErrorCode.storeNotAvailable,
        e.message ??
            'Amazon Appstore bu işlemi bu cihazda ya da uygulamada '
                'desteklemiyor.',
      ),
      'module_missing' => (
        MonaryoErrorCode.storeNotAvailable,
        e.message ?? 'Amazon Appstore desteği derlenmemiş.',
      ),
      _ => (
        MonaryoErrorCode.storeError,
        e.message ?? 'Amazon Appstore yanıt vermedi.',
      ),
    };
    return MonaryoException(
      code: code,
      message: message,
      cause: e,
      failureReason: reason ?? MonaryoFailureReason.storeProblem,
      storeCode: storeCode,
    );
  }

  static const MonaryoException _missingReceipt = MonaryoException(
    code: MonaryoErrorCode.storeError,
    message: 'Amazon satın alma makbuzu döndürmedi.',
    failureReason: MonaryoFailureReason.storeProblem,
  );

  static AmazonProductDetails _product(Map<Object?, Object?> json) {
    final int? micros = json['priceMicros'] as int?;
    final String? currency = json['currency'] as String?;
    return AmazonProductDetails(
      id: json['sku']! as String,
      title: json['title']! as String,
      description: json['description']! as String,
      price: json['price']! as String,
      rawPrice: micros == null ? 0 : micros / 1000000,
      currencyCode: currency ?? '',
      subscriptionPeriod: json['subscriptionPeriod'] as String?,
      freeTrialPeriod: json['freeTrialPeriod'] as String?,
    );
  }
}

Iterable<Map<Object?, Object?>> _maps(Object? value) =>
    (value! as List<Object?>).cast<Map<Object?, Object?>>();

class _Receipt {
  _Receipt(Map<Object?, Object?> json)
    : receiptId = json['receiptId']! as String,
      sku = json['sku']! as String,
      termSku = json['termSku'] as String?,
      isSubscription = json['isSubscription']! as bool,
      isCanceled = json['isCanceled']! as bool;

  final String receiptId;
  final String sku;
  final String? termSku;
  final bool isSubscription;
  final bool isCanceled;

  bool matches(String productId) => productId == termSku || productId == sku;
}

class _Purchases {
  const _Purchases(this.userId, this.receipts);

  factory _Purchases.parse(Object? value) {
    final Map<Object?, Object?> json = value! as Map<Object?, Object?>;
    return _Purchases(
      json['userId']! as String,
      _maps(json['receipts']).map(_Receipt.new).toList(),
    );
  }

  final String userId;
  final List<_Receipt> receipts;

  Iterable<_Receipt> get valid => receipts.where((_Receipt r) => !r.isCanceled);

  StoreTransaction transaction(
    _Receipt receipt, {
    String? productId,
    StoreTransactionStatus status = StoreTransactionStatus.purchased,
    bool isFinished = false,
  }) => StoreTransaction(
    productId: productId ?? receipt.termSku ?? receipt.sku,
    status: status,
    transactionId: receipt.receiptId,
    receiptId: receipt.receiptId,
    amazonUserId: userId,
    isSubscription: receipt.isSubscription,
    isFinished: isFinished,
  );
}
