using System;
using System.Collections.Generic;

namespace MonaryoSdk
{
    /// <summary>Abonenin cüzdanı (sözleşme 3.10.1).</summary>
    public sealed class Wallet
    {
        internal Wallet(string appUserId, IReadOnlyList<WalletBalance> balances, VerificationResult verification)
        {
            AppUserId = appUserId;
            Balances = balances;
            Verification = verification;
        }

        public string AppUserId { get; }
        public IReadOnlyList<WalletBalance> Balances { get; }
        /// <summary>Yanıt imzası doğrulamasının sonucu (sözleşme 3.7).</summary>
        public VerificationResult Verification { get; }
    }

    /// <summary>Bir sanal para birimindeki bakiye. Tutarlar tamsayıdır ve gerçek para değildir.</summary>
    public sealed class WalletBalance
    {
        internal WalletBalance(string currency, string name, long balance, DateTime? updatedAt)
        {
            Currency = currency;
            Name = name;
            Balance = balance;
            UpdatedAt = updatedAt;
        }

        /// <summary>Para biriminin konsoldaki anahtarı (ör. <c>gems</c>).</summary>
        public string Currency { get; }
        public string Name { get; }
        public long Balance { get; }
        /// <summary>Son hareketin zamanı (UTC); bu birimde henüz hareket yoksa <c>null</c>.</summary>
        public DateTime? UpdatedAt { get; }
    }

    /// <summary>Bilinen hareket nedenleri. Sunucu yeni nedenler ekleyebilir; <see cref="WalletTransaction.Reason"/> ham değeri taşır.</summary>
    public static class WalletTransactionReasons
    {
        public const string Purchase = "purchase";
        public const string Grant = "grant";
        public const string Spend = "spend";
        public const string Refund = "refund";
        public const string Adjustment = "adjustment";
        public const string Expire = "expire";
    }

    /// <summary>Cüzdan defterindeki tek hareket.</summary>
    public sealed class WalletTransaction
    {
        internal WalletTransaction(
            string id, string currency, long amount, string reason, long balanceAfter, string reference,
            Store? store, string storeTransactionId, DateTime createdAt)
        {
            Id = id;
            Currency = currency;
            Amount = amount;
            Reason = reason;
            BalanceAfter = balanceAfter;
            Reference = reference;
            Store = store;
            StoreTransactionId = storeTransactionId;
            CreatedAt = createdAt;
        }

        public string Id { get; }
        public string Currency { get; }
        /// <summary>İşaretli tutar; harcamada eksi.</summary>
        public long Amount { get; }
        /// <summary>Sunucunun gönderdiği ham neden; bilinen değerler <see cref="WalletTransactionReasons"/> içindedir.</summary>
        public string Reason { get; }
        /// <summary>Bu hareketten sonraki bakiye.</summary>
        public long BalanceAfter { get; }
        /// <summary>Geliştiricinin verdiği referans; yoksa <c>null</c>.</summary>
        public string Reference { get; }
        /// <summary>Mağaza satın almasından doğan harekette mağaza; diğerlerinde <c>null</c>.</summary>
        public Store? Store { get; }
        public string StoreTransactionId { get; }
        public DateTime CreatedAt { get; }
    }

    /// <summary>Defterin yeniden eskiye sıralı bir sayfası.</summary>
    public sealed class WalletTransactionPage
    {
        internal WalletTransactionPage(IReadOnlyList<WalletTransaction> transactions, string nextCursor, VerificationResult verification)
        {
            Transactions = transactions;
            NextCursor = nextCursor;
            Verification = verification;
        }

        public IReadOnlyList<WalletTransaction> Transactions { get; }
        /// <summary>Sonraki sayfanın imleci; son sayfada <c>null</c>.</summary>
        public string NextCursor { get; }
        public VerificationResult Verification { get; }
    }

    /// <summary>Bakiyeyi değiştiren bir işlemin sonucu.</summary>
    public sealed class WalletOperation
    {
        internal WalletOperation(string appUserId, WalletTransaction transaction, long balance, VerificationResult verification)
        {
            AppUserId = appUserId;
            Transaction = transaction;
            Balance = balance;
            Verification = verification;
        }

        public string AppUserId { get; }
        public WalletTransaction Transaction { get; }
        /// <summary>
        /// İşlemden hemen sonraki bakiye (<c>Transaction.Currency</c> biriminde). Aynı <c>idempotencyKey</c> ile yinelenen
        /// istekte ilk işlemin bakiyesidir; güncel değer için <see cref="Monaryo.GetWalletAsync"/> kullanılır.
        /// </summary>
        public long Balance { get; }
        public VerificationResult Verification { get; }
    }
}
