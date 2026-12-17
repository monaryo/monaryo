/// Monaryo API'sinin ve SDK'nın ürettiği bilinen hata kodları.
///
/// Sunucu kodları sözleşmenin 1. bölümündeki tabloyla birebir aynıdır;
/// `sdk` önekiyle gruplanan kodlar istemci tarafında üretilir.
abstract final class MonaryoErrorCode {
  /// Anahtar yok, geçersiz ya da iptal edilmiş (401).
  static const String invalidApiKey = 'invalid_api_key';

  /// Uç gizli anahtar ister (403).
  static const String secretKeyRequired = 'secret_key_required';

  /// Gizli anahtar gereken uca açık anahtarla gelindi (403).
  static const String publicKeyNotAllowed = 'public_key_not_allowed';

  /// Alan doğrulaması başarısız (422); `fields` doludur.
  static const String validationFailed = 'validation_failed';

  /// Abone bulunamadı (404).
  static const String subscriberNotFound = 'subscriber_not_found';

  /// Mağaza imzası ya da kaydı doğrulanamadı (422).
  static const String storeVerificationFailed = 'store_verification_failed';

  /// Uygulama için ilgili mağaza kimliği tanımlı değil (409).
  static const String storeNotConfigured = 'store_not_configured';

  /// Mağaza API'si geçici olarak yanıt vermiyor (503).
  static const String storeUnavailable = 'store_unavailable';

  /// Ürün Monaryo'da tanımlı değil (422).
  static const String productNotConfigured = 'product_not_configured';

  /// İşlem ortamı anahtarın ortamıyla uyuşmuyor (422).
  static const String environmentMismatch = 'environment_mismatch';

  /// Hız sınırı aşıldı (429).
  static const String rateLimited = 'rate_limited';

  /// `X-Monaryo-Nonce` biçimi geçersiz (400; sözleşme 3.7).
  static const String invalidNonce = 'invalid_nonce';

  /// Teklif uygulamada kayıtlı değil (404; sözleşme 3.8).
  static const String offerNotFound = 'offer_not_found';

  /// Abone teklif için uygun değil ya da teklif pasif/süresi dışında (403).
  static const String offerNotEligible = 'offer_not_eligible';

  /// Uygulamada Test Store kapalı (409; sözleşme 3.9).
  static const String testStoreDisabled = 'test_store_disabled';

  /// Cüzdan bakiyesi yetersiz (409; sözleşme 3.10).
  static const String insufficientBalance = 'insufficient_balance';

  /// Aynı `Idempotency-Key` farklı bir gövdeyle kullanıldı (409).
  static const String idempotencyKeyReused = 'idempotency_key_reused';

  /// Uygulamada istemciden harcama kapalı (403).
  static const String clientSpendDisabled = 'client_spend_disabled';

  /// Sanal para birimi tanımlı değil ya da arşivlenmiş (404).
  static const String currencyNotFound = 'currency_not_found';

  /// İşlem bakiyeyi izin verilen üst sınırın üzerine çıkarırdı (409).
  static const String balanceLimitExceeded = 'balance_limit_exceeded';

  /// Dönüş adresinin kökeni konsoldaki izinli listede değil (422; sözleşme
  /// 3.11.2).
  static const String returnUrlNotAllowed = 'return_url_not_allowed';

  /// Ödeme sağlayıcısı alıcı bilgisi ister (422); `fields` eksikleri sayar.
  static const String buyerRequired = 'buyer_required';

  /// Abonelik ürünü zaten etkin (409).
  static const String alreadySubscribed = 'already_subscribed';

  /// Uygulamaya web ödeme sağlayıcısı bağlı değil (409).
  static const String webPaymentsNotConfigured = 'web_payments_not_configured';

  /// Ödeme oturumu yok ya da başka bir aboneye ait (404; sözleşme 3.11.3).
  static const String checkoutNotFound = 'checkout_not_found';

  /// Aynı ödeme isteği sunucuda sürüyor; birkaç saniye sonra yeniden deneyin
  /// (409).
  static const String checkoutInProgress = 'checkout_in_progress';

  /// Ödeme sağlayıcısı oturumu açmayı reddetti (422).
  static const String checkoutRejected = 'checkout_rejected';

  /// Uç yalnız gizli anahtarla sunucudan çağrılabilir (403; sözleşme 3.11.4).
  static const String secretKeyOnly = 'secret_key_only';

  /// Abonenin web aboneliği yok (404; sözleşme 3.11.4).
  static const String noWebSubscription = 'no_web_subscription';

  /// `enforced` doğrulama kipinde yanıt imzası doğrulanamadı (istemci
  /// hatası; sözleşme 3.7.3).
  static const String signatureVerificationFailed =
      'signature_verification_failed';

  /// Teklif bu platformda, işletim sistemi sürümünde ya da mağaza
  /// eklentisinde desteklenmiyor (istemci hatası).
  static const String offerNotSupported = 'offer_not_supported';

  /// Mobil SDK gizli (`msk_`) anahtarla başlatılmak istendi.
  static const String secretKeyNotAllowed = 'secret_key_not_allowed';

  /// `appUserId` sözleşmedeki biçime uymuyor.
  static const String invalidAppUserId = 'invalid_app_user_id';

  /// SDK henüz `Monaryo.configure` ile yapılandırılmadı.
  static const String notConfigured = 'not_configured';

  /// Ağ hatası ya da zaman aşımı.
  static const String networkError = 'network_error';

  /// Sunucudan beklenmeyen ya da çözülemeyen yanıt geldi.
  static const String unexpectedResponse = 'unexpected_response';

  /// Kullanıcı satın almayı iptal etti.
  static const String purchaseCancelled = 'purchase_cancelled';

  /// Ödeme onay bekliyor (ör. Ask to Buy, bekleyen ödeme yöntemi).
  static const String paymentPending = 'payment_pending';

  /// Aynı ürün için başka bir satın alma ya da başka bir web ödemesi sürüyor.
  static const String purchaseInProgress = 'purchase_in_progress';

  /// Mağaza (StoreKit / Play Billing) bir hata döndürdü.
  static const String storeError = 'store_error';

  /// Cihazda mağaza kullanılamıyor ya da paketin web fiyatı yok.
  static const String storeNotAvailable = 'store_not_available';

  /// Mağaza satın alması bu platformda desteklenmiyor.
  static const String unsupportedPlatform = 'unsupported_platform';

  /// SDK gözlemci kipinde; satın almayı uygulama kendi koduyla yapar ve
  /// `recordPurchase` ile bildirir.
  static const String observerModeEnabled = 'observer_mode_enabled';

  /// `recordPurchase` yalnız `observerMode: true` ile kullanılabilir.
  static const String observerModeRequired = 'observer_mode_required';

  /// Değiştirilecek etkin Play aboneliği yok; `purchase` kullanın.
  static const String noActiveSubscription = 'no_active_subscription';

  /// Bildirilen App Store işlemi cihazda bulunamadı.
  static const String transactionNotFound = 'transaction_not_found';

  /// AdServices ilişkilendirme jetonu bu cihazda ya da şu anda alınamadı.
  static const String appleAdsUnavailable = 'apple_ads_unavailable';

  /// Teklife bağlı yayınlanmış bir paywall yok.
  static const String paywallNotFound = 'paywall_not_found';

  /// Paywall belgesinin `schemaVersion` değeri SDK'nın tanıdığından büyük;
  /// paywall çizilmez.
  static const String paywallUnsupportedSchema = 'paywall_unsupported_schema';

  /// Paywall belgesi şemaya uymuyor ya da eksik.
  static const String paywallInvalidDocument = 'paywall_invalid_document';

  /// Paywall'daki paketlerin hiçbiri mağazada bulunamadı; paywall çizilmez.
  static const String paywallNoPackages = 'paywall_no_packages';

  /// Karşılama akışı yok, arşivde ya da bu ortamda yayında değil (404;
  /// sözleşme 3.13).
  static const String flowNotFound = 'flow_not_found';

  /// Kullanma kodu yanlış ya da bilinmiyor (404; sözleşme 3.16).
  static const String redemptionCodeInvalid = 'redemption_code_invalid';

  /// Kullanma kodunun süresi doldu; alıcı ödeme sonuç sayfasını yenileyince
  /// yeni kod alır (409).
  static const String redemptionCodeExpired = 'redemption_code_expired';

  /// Web satın alması başka bir kullanıcıya bağlanmış (409).
  static const String redemptionCodeUsed = 'redemption_code_used';

  /// Akış belgesinin `schemaVersion` değeri bu SDK'nın tanıdığı sürüm değil.
  static const String flowUnsupportedSchema = 'flow_unsupported_schema';

  /// Akış belgesi şemaya uymuyor ya da çizilebilir ekranı yok.
  static const String flowInvalidDocument = 'flow_invalid_document';

  /// Ekranın açılacağı `Navigator` yok ya da akış indirilirken kaldırıldı.
  static const String presentationUnavailable = 'presentation_unavailable';
}

/// Başarısız satın almanın nedeni (sözleşme 7.5); bütün Monaryo SDK'larında
/// aynı adlar kullanılır.
///
/// Mağaza hatasında [MonaryoException.failureReason] bu değerlerden biridir;
/// [MonaryoException.code] değişmez.
abstract final class MonaryoFailureReason {
  /// Kullanıcı satın almayı kapattı.
  static const String cancelled = 'cancelled';

  /// Ödeme onay bekliyor (Ask to Buy, bekleyen ödeme yöntemi).
  static const String pending = 'pending';

  /// Cihaz mağazaya ulaşamadı.
  static const String networkError = 'network_error';

  /// Mağaza servisi yanıt vermiyor ya da bağlantısı koptu.
  static const String storeUnavailable = 'store_unavailable';

  /// Cihazda ya da hesapta satın alma kapalı.
  static const String billingUnavailable = 'billing_unavailable';

  /// Ödeme yöntemindeki bakiye yetersiz (yalnız Google Play; Android SDK bildirir).
  static const String insufficientFunds = 'insufficient_funds';

  /// İstenen özellik cihazda ya da mağaza sürümünde yok.
  static const String featureNotSupported = 'feature_not_supported';

  /// Ürün mağazada ya da kullanıcının ülkesinde satışta değil.
  static const String productNotAvailable = 'product_not_available';

  /// Ürün zaten kullanıcıda.
  static const String productAlreadyOwned = 'product_already_owned';

  /// İşlem, kullanıcıda olmayan bir ürün için istendi.
  static const String productNotOwned = 'product_not_owned';

  /// Kullanıcı teklif için uygun değil.
  static const String offerNotEligible = 'offer_not_eligible';

  /// Teklif kimliği, fiyatı, imzası ya da parametreleri geçersiz.
  static const String offerInvalid = 'offer_invalid';

  /// Uygulamanın gereken mağaza yetkisi yok.
  static const String notEntitled = 'not_entitled';

  /// Mağazaya geçersiz bir istek gönderildi.
  static const String developerError = 'developer_error';

  /// Mağaza başka bir hata döndürdü ya da neden ayırt edilemedi.
  static const String storeProblem = 'store_problem';
}

/// Monaryo SDK'sının fırlattığı tip güvenli hata.
///
/// Sunucu hatalarında [code], [status] ve [traceId] doğrudan hata gövdesinden
/// gelir. İstemci tarafı hatalarda [status] ve [traceId] `null` olur.
class MonaryoException implements Exception {
  /// Yeni bir [MonaryoException] oluşturur.
  const MonaryoException({
    required this.code,
    this.message = '',
    this.status,
    this.traceId,
    this.title,
    this.fields = const <String, String>{},
    this.cause,
    this.idempotencyKey,
    this.failureReason,
    this.storeCode,
  });

  /// Makine tarafından okunabilir hata kodu (bkz. [MonaryoErrorCode]).
  final String code;

  /// İnsan tarafından okunabilir açıklama (sunucunun `detail` alanı).
  final String message;

  /// HTTP durum kodu; istemci hatalarında `null`.
  final int? status;

  /// Sunucunun `trace_id` değeri; destek taleplerinde paylaşılabilir.
  final String? traceId;

  /// Sunucunun `title` alanı.
  final String? title;

  /// `validation_failed` hatasında alan bazlı açıklamalar.
  final Map<String, String> fields;

  /// Hataya yol açan alt hata (varsa).
  final Object? cause;

  /// Başarısız `spendCurrency` çağrısının ya da web ödeme oturumu açma
  /// isteğinin `Idempotency-Key` değeri; diğer hatalarda `null`.
  ///
  /// Web ödemesinde anahtarı SDK saklar ve yeniden kullanır. Harcamada sonuç
  /// belirsizse ([isRetryable] ya da `unexpected_response`) harcamayı aynı girdi ve bu anahtarla, kimlik değişmeden yineleyin; sunucu en çok
  /// bir kez uygular.
  final String? idempotencyKey;

  /// Mağazanın satın almayı neden tamamlamadığı (bkz. [MonaryoFailureReason];
  /// sözleşme 7.5). Mağazadan gelmeyen hatalarda `null`.
  final String? failureReason;

  /// Mağazanın ham hata kodu (ör. `SERVICE_UNAVAILABLE(2)`,
  /// `StoreKitError.networkError`); yalnız tanılama içindir, kişisel veri ve
  /// hata iletisi taşımaz. Mağaza kod vermediyse `null`.
  final String? storeCode;

  /// Hata, aynı istek tekrarlanarak düzelebilecek türdense `true` döner.
  bool get isRetryable =>
      code == MonaryoErrorCode.networkError ||
      code == MonaryoErrorCode.storeUnavailable ||
      code == MonaryoErrorCode.rateLimited ||
      status == 429 ||
      (status ?? 0) >= 500;

  @override
  String toString() {
    final StringBuffer buffer = StringBuffer('MonaryoException($code');
    if (status != null) buffer.write(', status: $status');
    if (traceId != null) buffer.write(', traceId: $traceId');
    if (message.isNotEmpty) buffer.write(', message: $message');
    buffer.write(')');
    return buffer.toString();
  }
}

/// Kullanıcı mağaza satın alma ekranını kapattığında ya da web ödemesinden
/// vazgeçtiğinde fırlatılır.
class MonaryoPurchaseCancelled extends MonaryoException {
  /// Yeni bir iptal hatası oluşturur.
  const MonaryoPurchaseCancelled({this.productId, super.storeCode})
    : super(
        code: MonaryoErrorCode.purchaseCancelled,
        message: 'Satın alma kullanıcı tarafından iptal edildi.',
        failureReason: MonaryoFailureReason.cancelled,
      );

  /// İptal edilen ürünün mağaza kimliği (biliniyorsa).
  final String? productId;
}
