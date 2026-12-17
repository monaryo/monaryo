package com.monaryo

import java.util.Date

/** Abonenin cüzdanı (`GET /sdk/v1/subscribers/{appUserId}/wallet`, sözleşme 3.10.1). */
public data class Wallet(
    val appUserId: String,
    val balances: List<WalletBalance>,
    /** Yanıt imzası doğrulamasının sonucu (sözleşme 3.7). */
    val verification: VerificationResult = VerificationResult.NOT_REQUESTED,
)

/** Bir sanal para birimindeki bakiye. Tutarlar tamsayıdır ve gerçek para değildir. */
public data class WalletBalance(
    /** Para biriminin konsoldaki anahtarı (ör. `gems`). */
    val currency: String,
    val name: String,
    val balance: Long,
    /** Son hareketin zamanı; bu birimde henüz hareket yoksa `null`. */
    val updatedAt: Date? = null,
)

/** Bilinen hareket nedenleri. Sunucu yeni nedenler ekleyebilir; [WalletTransaction.reason] ham değeri taşır. */
public object WalletTransactionReasons {
    public const val PURCHASE: String = "purchase"
    public const val GRANT: String = "grant"
    public const val SPEND: String = "spend"
    public const val REFUND: String = "refund"
    public const val ADJUSTMENT: String = "adjustment"
    public const val EXPIRE: String = "expire"
}

/** Cüzdan defterindeki tek hareket. */
public data class WalletTransaction(
    val id: String,
    val currency: String,
    /** İşaretli tutar; harcamada eksi. */
    val amount: Long,
    /** Sunucunun gönderdiği ham neden; bilinen değerler [WalletTransactionReasons] içindedir. */
    val reason: String,
    /** Bu hareketten sonraki bakiye. */
    val balanceAfter: Long,
    /** Geliştiricinin verdiği referans. */
    val reference: String? = null,
    /** Mağaza satın almasından doğan harekette mağaza. */
    val store: Store? = null,
    val storeTransactionId: String? = null,
    val createdAt: Date,
)

/** Defterin yeniden eskiye sıralı bir sayfası. */
public data class WalletTransactionPage(
    val transactions: List<WalletTransaction>,
    /** Sonraki sayfanın imleci; son sayfada `null`. */
    val nextCursor: String? = null,
    val verification: VerificationResult = VerificationResult.NOT_REQUESTED,
)

/** Bakiyeyi değiştiren bir işlemin sonucu. */
public data class WalletOperation(
    val appUserId: String,
    val transaction: WalletTransaction,
    /**
     * İşlemden hemen sonraki bakiye (`transaction.currency` biriminde). Aynı `idempotencyKey` ile yinelenen istekte
     * ilk işlemin bakiyesidir; güncel değer için [Monaryo.getWallet] kullanılır.
     */
    val balance: Long,
    val verification: VerificationResult = VerificationResult.NOT_REQUESTED,
)
