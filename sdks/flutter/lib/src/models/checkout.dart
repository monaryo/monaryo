import 'dart:async';

import 'package:in_app_purchase_platform_interface/in_app_purchase_platform_interface.dart';

import '../errors.dart';
import 'customer_info.dart';
import 'json.dart';

/// Paketin web fiyatı (`products.web`, sözleşme 3.11.1).
///
/// Fiyat, konsolda bağlanan ödeme sağlayıcısından sunucunun okuduğu değerdir;
/// istemci fiyat üretmez ve göndermez.
class WebProduct {
  /// Yeni bir [WebProduct] oluşturur.
  const WebProduct({
    required this.productId,
    required this.provider,
    required this.priceMicros,
    required this.currency,
    this.period,
    this.trialPeriod,
  });

  /// Paketin `products.web` alanını çözer.
  ///
  /// Alan ek bilgidir: yoksa, `null` ise ya da beklenmeyen biçimdeyse `null`
  /// döner; teklif bozulmaz, paket web'de satın alınamaz sayılır.
  static WebProduct? tryParse(Object? value) {
    if (value is! Map) return null;
    final Object? productId = value['productId'];
    final Object? provider = value['provider'];
    final Object? priceMicros = value['priceMicros'];
    final Object? currency = value['currency'];
    if (productId is! String || productId.isEmpty) return null;
    if (provider is! String || currency is! String) return null;
    if (priceMicros is! num ||
        !priceMicros.isFinite ||
        priceMicros < 0 ||
        priceMicros != priceMicros.truncate()) {
      return null;
    }
    String? optional(Object? item) =>
        item is String && item.isNotEmpty ? item : null;
    return WebProduct(
      productId: productId,
      provider: provider,
      priceMicros: priceMicros.toInt(),
      currency: currency,
      period: optional(value['period']),
      trialPeriod: optional(value['trialPeriod']),
    );
  }

  /// Web ürün kimliği.
  final String productId;

  /// Ödeme sağlayıcısı (`stripe`, `paddle`, `iyzico`); bilinmeyen değer ham
  /// haliyle gelir.
  final String provider;

  /// Birim fiyat × 1.000.000.
  final int priceMicros;

  /// ISO 4217 para birimi.
  final String currency;

  /// ISO 8601 abonelik dönemi; tek seferlik üründe `null`.
  final String? period;

  /// ISO 8601 deneme süresi; denemesi yoksa `null`.
  final String? trialPeriod;
}

/// Web fiyatı olan paketin ürün bilgisi. Sunucu ürün adı göndermediğinden
/// başlık ürün kimliğidir.
class WebProductDetails extends ProductDetails {
  /// [webProduct] için ürün bilgisi oluşturur; [price] yerelleştirilmiş fiyat
  /// metnidir.
  WebProductDetails({
    required this.webProduct,
    required super.price,
    super.currencySymbol,
  }) : super(
         id: webProduct.productId,
         title: webProduct.productId,
         description: '',
         rawPrice: webProduct.priceMicros / 1000000,
         currencyCode: webProduct.currency,
       );

  /// Sunucudan gelen web ürünü.
  final WebProduct webProduct;
}

/// Web ödeme oturumunun durumu (sözleşme 3.11.3).
enum CheckoutStatus {
  /// Ödeme sayfası açık.
  open,

  /// Ödeme sağlayıcıda işleniyor.
  processing,

  /// Ödeme tamamlandı, hak açıldı.
  completed,

  /// Oturumun süresi doldu.
  expired,

  /// Ödeme başarısız oldu.
  failed,

  /// SDK'nın bu sürümünün tanımadığı bir değer.
  unknown;

  /// Sözleşmedeki addan çözer; tanınmayan değer [unknown] olur.
  static CheckoutStatus parse(String value) => switch (value) {
    'open' => CheckoutStatus.open,
    'processing' => CheckoutStatus.processing,
    'completed' => CheckoutStatus.completed,
    'expired' => CheckoutStatus.expired,
    'failed' => CheckoutStatus.failed,
    _ => CheckoutStatus.unknown,
  };
}

/// Web ödeme oturumu (sözleşme 3.11.2).
class Checkout {
  /// Yeni bir [Checkout] oluşturur.
  const Checkout({
    required this.id,
    required this.provider,
    required this.status,
    required this.productId,
    this.url,
    this.expiresAt,
    this.transactionId,
  });

  /// JSON'dan çözer.
  factory Checkout.fromJson(Map<String, dynamic> json) {
    final String id = Json.string(json, 'id');
    if (id.isEmpty) {
      throw const MonaryoException(
        code: MonaryoErrorCode.unexpectedResponse,
        message: '`checkout.id` boş olamaz.',
      );
    }
    return Checkout(
      id: id,
      provider: Json.string(json, 'provider'),
      status: CheckoutStatus.parse(Json.string(json, 'status')),
      productId: Json.string(json, 'productId'),
      url: Json.stringOrNull(json, 'url'),
      expiresAt: Json.dateOrNull(json, 'expiresAt'),
      transactionId: Json.stringOrNull(json, 'transactionId'),
    );
  }

  /// Oturum kimliği.
  final String id;

  /// Ödeme sağlayıcısı; bilinmeyen değer ham haliyle gelir.
  final String provider;

  /// Durum.
  final CheckoutStatus status;

  /// Satın alınan web ürününün kimliği.
  final String productId;

  /// Sağlayıcının ödeme sayfası.
  final String? url;

  /// Oturumun bitiş zamanı (UTC).
  final DateTime? expiresAt;

  /// Sağlayıcıdaki işlem kimliği; ödeme tamamlanınca dolar.
  final String? transactionId;
}

/// Alıcı bilgisi; cihazda ve Monaryo'da saklanmaz, yalnız ödeme sağlayıcısına
/// iletilir.
///
/// iyzico bu alanları ister; eksikse `buyer_required` hatasının `fields` alanı
/// eksikleri sayar.
class CheckoutBuyer {
  /// Yeni bir [CheckoutBuyer] oluşturur.
  const CheckoutBuyer({
    this.name,
    this.surname,
    this.email,
    this.phone,
    this.identityNumber,
    this.address,
    this.city,
    this.country,
  });

  /// Ad.
  final String? name;

  /// Soyad.
  final String? surname;

  /// E-posta.
  final String? email;

  /// Telefon.
  final String? phone;

  /// Kimlik numarası.
  final String? identityNumber;

  /// Adres.
  final String? address;

  /// Şehir.
  final String? city;

  /// Ülke.
  final String? country;

  /// İstek gövdesi; boş alanlar atılır.
  Map<String, String> toJson() => <String, String>{
    for (final MapEntry<String, String?> e in <String, String?>{
      'name': name,
      'surname': surname,
      'email': email,
      'phone': phone,
      'identityNumber': identityNumber,
      'address': address,
      'city': city,
      'country': country,
    }.entries)
      if (e.value?.trim() case final String value when value.isNotEmpty)
        e.key: value,
  };
}

/// Flutter web'de ödeme sayfasının açılış biçimi.
enum CheckoutMode {
  /// Aynı sekmede sağlayıcı sayfasına gidilir; dönüşte sonuç
  /// `Monaryo.resumeCheckout` ile alınır.
  redirect,

  /// Yeni pencere açılır, sonuç aynı sayfada beklenir. Pencere engellenirse
  /// [redirect] ile sürer.
  popup,
}

/// Süren web ödemesini iptal etmek için kullanılan nesne.
///
/// ```dart
/// final CheckoutCancellation cancellation = CheckoutCancellation();
/// final Future<CustomerInfo> purchase = monaryo.purchase(
///   package,
///   options: PurchaseOptions(cancellation: cancellation),
/// );
/// // Kullanıcı "Vazgeç"e basınca:
/// cancellation.cancel(); // purchase MonaryoPurchaseCancelled ile biter
/// ```
///
/// İptal yalnız beklemeyi bitirir; ödeme yine de yapılırsa hak sunucuda açılır.
class CheckoutCancellation {
  final Completer<void> _completer = Completer<void>();

  /// İptal edildiyse `true`.
  bool get isCancelled => _completer.isCompleted;

  /// İptal edilince tamamlanır.
  Future<void> get whenCancelled => _completer.future;

  /// Beklemeyi bitirir; birden çok kez çağrılabilir.
  void cancel() {
    if (!_completer.isCompleted) _completer.complete();
  }
}

/// `Monaryo.purchase` seçenekleri. Yalnız web ödemesinde (Flutter web ve
/// masaüstü) kullanılır; iOS, Android ve Test Store yok sayar.
class PurchaseOptions {
  /// Yeni seçenekler oluşturur.
  const PurchaseOptions({
    this.checkout,
    this.successUrl,
    this.cancelUrl,
    this.locale,
    this.buyer,
    this.cancellation,
    this.couponCode,
  });

  /// Açılış biçimi; varsayılan `Monaryo.configure` içindeki `checkout`.
  final CheckoutMode? checkout;

  /// Ödeme sonrası dönüş adresi; kökeni konsoldaki izinli listede olmalıdır.
  /// Varsayılan: bulunulan sayfa. Masaüstünde kullanılmaz.
  final String? successUrl;

  /// Vazgeçince dönüş adresi. Varsayılan: [successUrl], o da yoksa bulunulan
  /// sayfa. Masaüstünde kullanılmaz.
  final String? cancelUrl;

  /// Ödeme sayfasının dili (ör. `tr`). Varsayılan: tarayıcı ya da cihaz dili.
  final String? locale;

  /// Alıcı bilgisi (iyzico ister).
  final CheckoutBuyer? buyer;

  /// Beklemeyi iptal etmek için kullanılan nesne.
  final CheckoutCancellation? cancellation;

  /// Konsolda tanımlı kupon kodu (sözleşme 3.11.2). Baştaki ve sondaki
  /// boşluklar kırpılır, büyük harfe çevrilmez; boşsa gönderilmez. Kupon
  /// uygulanamazsa oturum açılmaz ve sunucunun `coupon_…` koduyla
  /// [MonaryoException] fırlatılır.
  final String? couponCode;

  /// [couponCode] değiştirilmiş kopya.
  PurchaseOptions withCouponCode(String? couponCode) => PurchaseOptions(
    checkout: checkout,
    successUrl: successUrl,
    cancelUrl: cancelUrl,
    locale: locale,
    buyer: buyer,
    cancellation: cancellation,
    couponCode: couponCode,
  );
}

/// `Monaryo.resumeCheckout` sonucunun durumu.
enum ResumeCheckoutStatus {
  /// Ödeme tamamlandı; `customerInfo` dolu.
  completed,

  /// Ödeme henüz sonuçlanmadı.
  pending,

  /// Kullanıcı ödemeden vazgeçti.
  cancelled,

  /// Oturumun süresi doldu.
  expired,

  /// Ödeme başarısız oldu.
  failed,
}

/// `Monaryo.resumeCheckout` sonucu.
class ResumeCheckoutResult {
  /// Yeni bir [ResumeCheckoutResult] oluşturur.
  const ResumeCheckoutResult({
    required this.status,
    required this.checkout,
    this.customerInfo,
  });

  /// Sonuç.
  final ResumeCheckoutStatus status;

  /// Sunucudan okunan son oturum.
  final Checkout checkout;

  /// Ödeme tamamlandıysa abonenin güncel bilgisi; diğer durumlarda `null`.
  final CustomerInfo? customerInfo;
}
