/// `Monaryo.showInAppMessages` sonucu.
class InAppMessagesResult {
  /// Yeni bir [InAppMessagesResult] oluşturur.
  const InAppMessagesResult({
    this.subscriptionStatusUpdated = false,
    this.purchaseToken,
    this.storeMessagesShown = 0,
  });

  /// Android: kullanıcı iletiden sonra aboneliğin durumunu değiştirdi (ör.
  /// ödeme yöntemini düzeltti).
  final bool subscriptionStatusUpdated;

  /// Android: durumu değişen aboneliğin Google Play satın alma jetonu; Play
  /// bildirmediyse `null`.
  final String? purchaseToken;

  /// iOS: gösterilen App Store iletisi sayısı.
  final int storeMessagesShown;
}

/// `Monaryo.beginRefundRequest` sonucu.
enum RefundRequestStatus {
  /// İade isteği Apple'a gönderildi.
  success,

  /// Kullanıcı iade ekranını gönderim yapmadan kapattı.
  userCancelled,

  /// Ekran bu platformda ya da sürümde yok, ya da işlem bulunamadı.
  unavailable,

  /// StoreKit ekranı açamadı.
  error,
}
