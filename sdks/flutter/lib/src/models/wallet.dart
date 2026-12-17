import '../errors.dart';
import '../signing/response_verifier.dart';
import 'customer_info.dart';
import 'json.dart';

/// Tek harcamada gönderilebilecek en büyük tutar (sözleşme 3.10.2).
const int maxWalletAmount = 1000000000;

/// Bir sayfada istenebilecek en çok cüzdan hareketi (sözleşme 3.10.3).
const int maxWalletPageSize = 200;

/// Bir sanal para birimindeki bakiye. Tutarlar tamsayıdır ve gerçek para
/// değildir.
class WalletBalance {
  /// Yeni bir [WalletBalance] oluşturur.
  const WalletBalance({
    required this.currency,
    required this.name,
    required this.balance,
    this.updatedAt,
  });

  /// Yanıttaki bakiye nesnesini çözer.
  factory WalletBalance.fromJson(Map<String, dynamic> json) => WalletBalance(
    currency: Json.string(json, 'currency'),
    name: Json.string(json, 'name'),
    balance: _amount(json, 'balance'),
    updatedAt: Json.dateOrNull(json, 'updatedAt'),
  );

  /// Para biriminin konsoldaki anahtarı (ör. `gems`).
  final String currency;

  /// Görünen ad.
  final String name;

  /// Bakiye.
  final int balance;

  /// Son hareketin zamanı; bu birimde henüz hareket yoksa `null`.
  final DateTime? updatedAt;
}

/// Abonenin cüzdanı (`GET /sdk/v1/subscribers/{appUserId}/wallet`).
class Wallet {
  /// Yeni bir [Wallet] oluşturur.
  const Wallet({
    required this.appUserId,
    required this.balances,
    this.verification = VerificationResult.notRequested,
  });

  /// Yanıt gövdesini çözer; bozuk gövde `unexpected_response` hatası verir.
  factory Wallet.fromJson(
    Map<String, dynamic> json, {
    VerificationResult verification = VerificationResult.notRequested,
  }) => Wallet(
    appUserId: Json.string(json, 'appUserId'),
    balances: List<WalletBalance>.unmodifiable(
      _list(json, 'balances').map(WalletBalance.fromJson),
    ),
    verification: verification,
  );

  /// Abonenin kimliği.
  final String appUserId;

  /// Uygulamanın sanal para birimlerindeki bakiyeler.
  final List<WalletBalance> balances;

  /// Yanıt imzası doğrulamasının sonucu (sözleşme 3.7).
  final VerificationResult verification;
}

/// Bilinen hareket nedenleri. Sunucu yeni nedenler ekleyebilir;
/// [WalletTransaction.reason] ham değeri taşır.
abstract final class WalletTransactionReasons {
  /// Mağaza satın alması.
  static const String purchase = 'purchase';

  /// Sunucudan ya da konsoldan verilen bakiye.
  static const String grant = 'grant';

  /// Harcama.
  static const String spend = 'spend';

  /// Mağaza iadesi.
  static const String refund = 'refund';

  /// Düzeltme.
  static const String adjustment = 'adjustment';

  /// Süre dolumu.
  static const String expire = 'expire';
}

/// Cüzdan defterindeki tek hareket.
class WalletTransaction {
  /// Yeni bir [WalletTransaction] oluşturur.
  const WalletTransaction({
    required this.id,
    required this.currency,
    required this.amount,
    required this.reason,
    required this.balanceAfter,
    required this.createdAt,
    this.reference,
    this.store,
    this.storeTransactionId,
  });

  /// Yanıttaki hareket nesnesini çözer.
  factory WalletTransaction.fromJson(Map<String, dynamic> json) {
    final String? store = Json.stringOrNull(json, 'store');
    return WalletTransaction(
      id: Json.string(json, 'id'),
      currency: Json.string(json, 'currency'),
      amount: _amount(json, 'amount'),
      reason: Json.string(json, 'reason'),
      balanceAfter: _amount(json, 'balanceAfter'),
      createdAt: Json.date(json, 'createdAt'),
      reference: Json.stringOrNull(json, 'reference'),
      store: store == null ? null : Store.parse(store),
      storeTransactionId: Json.stringOrNull(json, 'storeTransactionId'),
    );
  }

  /// Hareketin kimliği.
  final String id;

  /// Para biriminin anahtarı.
  final String currency;

  /// İşaretli tutar; harcamada eksi.
  final int amount;

  /// Sunucunun gönderdiği ham neden; bilinen değerler
  /// [WalletTransactionReasons] içindedir.
  final String reason;

  /// Bu hareketten sonraki bakiye.
  final int balanceAfter;

  /// Hareketin zamanı (UTC).
  final DateTime createdAt;

  /// Geliştiricinin verdiği referans.
  final String? reference;

  /// Mağaza satın almasından doğan harekette mağaza.
  final Store? store;

  /// Mağaza işlem kimliği.
  final String? storeTransactionId;
}

/// Defterin yeniden eskiye sıralı bir sayfası.
class WalletTransactionPage {
  /// Yeni bir [WalletTransactionPage] oluşturur.
  const WalletTransactionPage({
    required this.transactions,
    this.nextCursor,
    this.verification = VerificationResult.notRequested,
  });

  /// Yanıt gövdesini çözer; bozuk gövde `unexpected_response` hatası verir.
  factory WalletTransactionPage.fromJson(
    Map<String, dynamic> json, {
    VerificationResult verification = VerificationResult.notRequested,
  }) => WalletTransactionPage(
    transactions: List<WalletTransaction>.unmodifiable(
      _list(json, 'transactions').map(WalletTransaction.fromJson),
    ),
    nextCursor: Json.stringOrNull(json, 'nextCursor'),
    verification: verification,
  );

  /// Sayfadaki hareketler.
  final List<WalletTransaction> transactions;

  /// Sonraki sayfanın imleci; son sayfada `null`.
  final String? nextCursor;

  /// Yanıt imzası doğrulamasının sonucu.
  final VerificationResult verification;
}

/// Bakiyeyi değiştiren bir işlemin sonucu.
class WalletOperation {
  /// Yeni bir [WalletOperation] oluşturur.
  const WalletOperation({
    required this.appUserId,
    required this.transaction,
    required this.balance,
    this.verification = VerificationResult.notRequested,
  });

  /// Yanıt gövdesini çözer; bozuk gövde `unexpected_response` hatası verir.
  factory WalletOperation.fromJson(
    Map<String, dynamic> json, {
    VerificationResult verification = VerificationResult.notRequested,
  }) => WalletOperation(
    appUserId: Json.string(json, 'appUserId'),
    transaction: WalletTransaction.fromJson(Json.object(json, 'transaction')),
    balance: _amount(Json.object(json, 'balance'), 'balance'),
    verification: verification,
  );

  /// Abonenin kimliği.
  final String appUserId;

  /// Deftere yazılan hareket.
  final WalletTransaction transaction;

  /// İşlemden hemen sonraki bakiye (`transaction.currency` biriminde). Aynı
  /// `idempotencyKey` ile yinelenen istekte ilk işlemin bakiyesidir; güncel
  /// değer için `Monaryo.getWallet` kullanılır.
  final int balance;

  /// Yanıt imzası doğrulamasının sonucu.
  final VerificationResult verification;
}

/// Harcama girdisini istek göndermeden doğrular.
void validateSpend({
  required String currency,
  required int amount,
  required String idempotencyKey,
}) => _throwIfInvalid(<String, String>{
  if (currency.trim().isEmpty) 'currency': 'invalid',
  if (amount < 1 || amount > maxWalletAmount) 'amount': 'invalid',
  if (!_idempotencyKeyPattern.hasMatch(idempotencyKey))
    'Idempotency-Key': 'invalid',
});

/// Sayfalama girdisini istek göndermeden doğrular.
void validateWalletPage({String? currency, int? limit, String? cursor}) =>
    _throwIfInvalid(<String, String>{
      if (currency != null && currency.trim().isEmpty) 'currency': 'invalid',
      if (limit != null && (limit < 1 || limit > maxWalletPageSize))
        'limit': 'invalid',
      if (cursor != null && cursor.isEmpty) 'cursor': 'invalid',
    });

// Başlık değeri olarak taşınabilen anahtar: 1–200 yazdırılabilir ASCII,
// uçlarda boşluk yok.
final RegExp _idempotencyKeyPattern = RegExp(
  r'^[\x21-\x7E](?:[\x20-\x7E]{0,198}[\x21-\x7E])?$',
);

void _throwIfInvalid(Map<String, String> fields) {
  if (fields.isEmpty) return;
  throw MonaryoException(
    code: MonaryoErrorCode.validationFailed,
    message: 'Geçersiz cüzdan isteği: ${fields.keys.join(', ')}',
    fields: Map<String, String>.unmodifiable(fields),
  );
}

/// Bakiyede yalnız gerçek 64 bit tamsayı kabul edilir; `double` olarak gelen
/// (kesirli ya da aralık dışı) değer yuvarlanmaz.
int _amount(Map<String, dynamic> json, String field) {
  final Object? value = json[field];
  if (value is int) return value;
  throw MonaryoException(
    code: MonaryoErrorCode.unexpectedResponse,
    message: '`$field` alanı 64 bit tamsayı olmalıydı.',
  );
}

List<Map<String, dynamic>> _list(Map<String, dynamic> json, String field) {
  if (json[field] is! List) {
    throw MonaryoException(
      code: MonaryoErrorCode.unexpectedResponse,
      message: '`$field` alanı dizi olmalıydı.',
    );
  }
  return Json.objectList(json, field);
}
