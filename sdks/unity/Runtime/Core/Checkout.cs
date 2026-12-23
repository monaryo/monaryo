using System;
using System.Collections.Generic;
using System.Globalization;

namespace MonaryoSdk
{
    /// <summary>
    /// Paketin web fiyatı (<c>products.web</c>, sözleşme 3.11.1). Fiyat, konsolda bağlanan ödeme sağlayıcısından sunucunun
    /// okuduğu değerdir. iOS ve Android oyuncularında bulunmaz; orada mağazanın kendi satın alması kullanılır.
    /// </summary>
    public sealed class WebProduct
    {
        internal WebProduct(string productId, string provider, long priceMicros, string currency, string period, string trialPeriod)
        {
            ProductId = productId;
            Provider = provider;
            PriceMicros = priceMicros;
            Currency = currency;
            Period = period;
            TrialPeriod = trialPeriod;
        }

        public string ProductId { get; }
        /// <summary>Ödeme sağlayıcısı: <c>stripe</c>, <c>paddle</c>, <c>iyzico</c> ya da sonradan eklenen bir değer.</summary>
        public string Provider { get; }
        /// <summary>Birim fiyat × 1.000.000.</summary>
        public long PriceMicros { get; }
        /// <summary>ISO 4217 para birimi.</summary>
        public string Currency { get; }
        /// <summary>Abonelik dönemi (ISO 8601, ör. <c>P1M</c>); tek seferlik üründe <c>null</c>.</summary>
        public string Period { get; }
        /// <summary>Deneme süresi (ISO 8601, ör. <c>P7D</c>); denemesi yoksa <c>null</c>.</summary>
        public string TrialPeriod { get; }
    }

    /// <summary>Web ödemesinin WebGL'deki açılış biçimi. Masaüstü ve Editor her zaman sistem tarayıcısını açar.</summary>
    public enum CheckoutMode
    {
        /// <summary>Aynı sekmede sağlayıcı sayfasına gidilir; dönüşte sonucu <c>Monaryo.ResumeCheckoutAsync</c> verir. Varsayılan.</summary>
        Redirect,
        /// <summary>Yeni pencere açılır ve sonuç aynı sayfada beklenir; pencere engellenirse <see cref="Redirect"/> ile sürer.</summary>
        Popup,
    }

    /// <summary>Ödeme oturumunun durumu (sözleşme 3.11.3). Tanınmayan değer <see cref="Unknown"/> olur; ham değer <see cref="Checkout.RawStatus"/>'tadır.</summary>
    public enum CheckoutStatus
    {
        Unknown,
        Open,
        /// <summary>Ödeme bekleniyor.</summary>
        Processing,
        Completed,
        Expired,
        Failed,
    }

    /// <summary>Web ödeme oturumu (sözleşme 3.11.2).</summary>
    public sealed class Checkout
    {
        internal Checkout(string id, string provider, CheckoutStatus status, string rawStatus, string url, DateTime? expiresAt,
            string productId, string transactionId)
        {
            Id = id;
            Provider = provider;
            Status = status;
            RawStatus = rawStatus;
            Url = url;
            ExpiresAt = expiresAt;
            ProductId = productId;
            TransactionId = transactionId;
        }

        public string Id { get; }
        /// <summary>Ödeme sağlayıcısı; durum sunucudan henüz okunamadıysa <c>unknown</c>.</summary>
        public string Provider { get; }
        public CheckoutStatus Status { get; }
        /// <summary>Sunucunun gönderdiği ham durum.</summary>
        public string RawStatus { get; }
        /// <summary>Sağlayıcının ödeme sayfası.</summary>
        public string Url { get; }
        public DateTime? ExpiresAt { get; }
        public string ProductId { get; }
        /// <summary>Ödeme tamamlanınca dolar.</summary>
        public string TransactionId { get; }

        /// <summary>Sözleşme biçimi; <see cref="ModelParser"/> ile geri çözülür.</summary>
        internal Dictionary<string, object> ToContractObject()
        {
            return new Dictionary<string, object>
            {
                { "id", Id },
                { "provider", Provider },
                { "status", RawStatus },
                { "url", Url },
                { "expiresAt", ExpiresAt?.ToString("o", CultureInfo.InvariantCulture) },
                { "productId", ProductId },
                { "transactionId", TransactionId },
            };
        }
    }

    /// <summary>
    /// Alıcı bilgisi. Cihazda ve Monaryo'da saklanmaz, yalnız ödeme sağlayıcısına iletilir. iyzico bu alanları ister; eksikse
    /// <c>buyer_required</c> hatasının <see cref="MonaryoException.Fields"/> alanı eksikleri sayar.
    /// </summary>
    public sealed class CheckoutBuyer
    {
        public string Name { get; set; }
        public string Surname { get; set; }
        public string Email { get; set; }
        public string Phone { get; set; }
        public string IdentityNumber { get; set; }
        public string Address { get; set; }
        public string City { get; set; }
        public string Country { get; set; }

        /// <summary>Dolu alanlar, sözleşmedeki adlarıyla; hiçbiri dolu değilse <c>null</c>.</summary>
        internal Dictionary<string, object> ToContractObject()
        {
            var result = new Dictionary<string, object>();
            Add(result, "name", Name);
            Add(result, "surname", Surname);
            Add(result, "email", Email);
            Add(result, "phone", Phone);
            Add(result, "identityNumber", IdentityNumber);
            Add(result, "address", Address);
            Add(result, "city", City);
            Add(result, "country", Country);
            return result.Count > 0 ? result : null;
        }

        private static void Add(Dictionary<string, object> target, string key, string value)
        {
            if (!string.IsNullOrWhiteSpace(value)) target[key] = value.Trim();
        }
    }

    /// <summary>
    /// <c>PurchasePackageAsync</c> seçenekleri; yalnız web ödemesinde (WebGL, masaüstü, Editor) kullanılır. iOS ve Android
    /// mağaza satın alması ile Test Store bunları yok sayar.
    /// </summary>
    public sealed class PurchaseOptions
    {
        /// <summary>WebGL'de açılış biçimi; <c>null</c> ise <see cref="MonaryoConfiguration.CheckoutMode"/>.</summary>
        public CheckoutMode? CheckoutMode { get; set; }

        /// <summary>
        /// Ödeme sonrası dönüş adresi; kökeni konsoldaki izinli dönüş adreslerinde olmalıdır. WebGL'de varsayılan bulunulan
        /// sayfadır; masaüstünde verilmezse Monaryo'nun "uygulamaya dönebilirsiniz" sayfası açılır.
        /// </summary>
        public string SuccessUrl { get; set; }

        /// <summary>Vazgeçince dönüş adresi; varsayılan <see cref="SuccessUrl"/>. Masaüstünde yalnız <see cref="SuccessUrl"/> ile birlikte gönderilir.</summary>
        public string CancelUrl { get; set; }

        /// <summary>Ödeme sayfasının dili (ör. <c>tr</c>); WebGL'de varsayılan tarayıcı dilidir.</summary>
        public string Locale { get; set; }

        public CheckoutBuyer Buyer { get; set; }

        /// <summary>
        /// Konsolda tanımlı kupon kodu (1.5.0, sözleşme 3.11.2). Boşluklar kırpılır, büyük harfe çevrilmez; boşsa gönderilmez.
        /// Uygulanamayan kupon oturum açmaz ve <c>coupon_…</c> kodlu <see cref="MonaryoException"/> fırlatılır.
        /// </summary>
        public string CouponCode { get; set; }
    }

    /// <summary><c>ResumeCheckoutAsync</c> sonucunun türü.</summary>
    public enum ResumeCheckoutStatus
    {
        /// <summary>Ödeme tamamlandı; <see cref="ResumeCheckoutResult.Purchase"/> doludur.</summary>
        Completed,
        /// <summary>Ödeme henüz sonuçlanmadı; daha sonra yeniden sorun.</summary>
        Pending,
        /// <summary>Kullanıcı ödemeden vazgeçti.</summary>
        Cancelled,
        /// <summary>Ödeme oturumunun süresi doldu.</summary>
        Expired,
        /// <summary>Ödeme başarısız oldu.</summary>
        Failed,
    }

    /// <summary><c>ResumeCheckoutAsync</c> sonucu.</summary>
    public sealed class ResumeCheckoutResult
    {
        internal ResumeCheckoutResult(ResumeCheckoutStatus status, Checkout checkout, PurchaseResult purchase)
        {
            Status = status;
            Checkout = checkout;
            Purchase = purchase;
        }

        public ResumeCheckoutStatus Status { get; }
        public Checkout Checkout { get; }
        /// <summary>Yalnız <see cref="ResumeCheckoutStatus.Completed"/> sonucunda dolu.</summary>
        public PurchaseResult Purchase { get; }
        /// <summary>Yalnız <see cref="ResumeCheckoutStatus.Completed"/> sonucunda dolu.</summary>
        public CustomerInfo CustomerInfo => Purchase?.CustomerInfo;
    }

    /// <summary>
    /// SDK'nın kullandığı tarayıcı yüzeyi. WebGL'de <c>Plugins/WebGL/MonaryoBrowser.jslib</c> ile uygulanır; testlerde sahtesi
    /// verilir, masaüstünde yoktur.
    /// </summary>
    internal interface IWebBrowser
    {
        /// <summary>Adres çubuğundaki tam adres.</summary>
        string Href { get; }

        /// <summary>Tarayıcı dili (ör. <c>tr-TR</c>); bilinmiyorsa boş.</summary>
        string Language { get; }

        /// <summary>Klavye odağı bu sayfada mı?</summary>
        bool HasFocus { get; }

        /// <summary>Aynı sekmede adrese gider.</summary>
        void Navigate(string url);

        /// <summary>Sayfayı yenilemeden adres çubuğunu değiştirir.</summary>
        void ReplaceAddress(string url);

        /// <summary>Boş ödeme penceresini açar; tarayıcı engellediyse <c>false</c>.</summary>
        bool OpenPopup();

        bool IsPopupClosed { get; }

        void NavigatePopup(string url);

        void ClosePopup();

        /// <summary>Oturum için iptal işaretlerini dinlemeye başlar (ödeme penceresinin haberi ve tarayıcının geri düğmesi).</summary>
        void StartListening(string checkoutId);

        void StopListening();

        /// <summary>Dinleme başladıktan sonra kullanıcı sağlayıcı sayfasından kesin olarak ayrıldı mı?</summary>
        bool IsAbandoned { get; }

        /// <summary>Ödeme penceresindeyken açan sayfaya dönüşü haber verir ve pencereyi kapatmayı dener.</summary>
        void FinishPopup(string checkoutId, bool cancelled);
    }
}
