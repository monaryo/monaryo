using System;
using System.Collections.Generic;
using System.Text;
using System.Threading;
using MonaryoSdk;
using UnityEngine;

namespace MonaryoSdk.Samples
{
    /// <summary>
    /// Örnek: teklifleri listeler, paket satın alır, satın alımları geri yükler, kimlik değiştirir ve
    /// <see cref="Monaryo.CustomerInfoUpdated"/> ile "premium" hakkını izler. Cihazda konsolda tasarlanan yerel paywall'u,
    /// Customer Center'ı ve teklif kodu kullanımını da açar (Editor/masaüstünde yerel arayüz olmadığından bu ekranlar
    /// <c>presentation_unavailable</c> sonucu döner ve IMGUI listesi kullanılır). Masaüstü ve WebGL'de (Editor'de Test Store
    /// kapatılınca) paketler web fiyatıyla listelenir ve web ödemesiyle satın alınır. Arayüz bağımlılık gerektirmemesi için
    /// IMGUI ile çizilir. Herkese açık anahtarı (mpk_) Inspector'dan girin; Editor'de satın almalar Test Store'a yazılır.
    /// </summary>
    public sealed class MonaryoPaywallSample : MonoBehaviour
    {
        [SerializeField, Tooltip("Monaryo konsolundaki herkese açık anahtar (mpk_ ile başlar).")]
        private string publicApiKey = string.Empty;

        [SerializeField, Tooltip("Boş bırakılırsa varsayılan https://api.monaryo.com kullanılır.")]
        private string baseUrl = string.Empty;

        [SerializeField] private string entitlementId = "premium";
        [SerializeField] private string demoUserId = "ornek_kullanici_1";

        [SerializeField, Tooltip("Customer Center'daki \"Destekle iletişime geç\" satırı için; boşsa satır gizlenir.")]
        private string supportEmail = string.Empty;

        [SerializeField, Tooltip("Editor'de Test Store yerine gerçek web ödemesi akışını dener (sandbox uygulaması kullanın).")]
        private bool webCheckoutInEditor;

        [SerializeField, Tooltip("WebGL'de ödeme aynı sekmede mi, yeni pencerede mi açılsın?")]
        private CheckoutMode checkoutMode = CheckoutMode.Redirect;

        private readonly List<Package> _packages = new List<Package>();
        private StoreOffer _offerCode;
        private string _status = "Yapılandırılmadı.";
        private bool _premium;
        private bool _busy;
        private bool _pendingCheckout;
        private CancellationTokenSource _checkoutCancellation;
        // Sağlayıcı alıcı bilgisi isteyince (buyer_required) doldurulan form; hiçbir yere kaydedilmez.
        private CheckoutBuyer _buyer;
        private Package _buyerPackage;
        private string _missingBuyerFields = string.Empty;

        private void Start()
        {
            if (string.IsNullOrWhiteSpace(publicApiKey))
            {
                _status = "Inspector'dan herkese açık anahtarı (mpk_) girin.";
                return;
            }
            try
            {
                Monaryo.CustomerInfoUpdated += OnCustomerInfo;
                Monaryo.Configure(new MonaryoConfiguration(publicApiKey)
                {
                    BaseUrl = string.IsNullOrWhiteSpace(baseUrl) ? null : baseUrl,
                    UseTestStore = webCheckoutInEditor && Application.isEditor ? false : (bool?)null,
                    CheckoutMode = checkoutMode,
                });
                _status = "Yapılandırıldı (" + Monaryo.PlatformName + ").";
                Run(LoadOfferings);
                ResumeCheckout();
            }
            catch (MonaryoException error)
            {
                _status = Describe(error);
            }
        }

        private void OnDestroy()
        {
            Monaryo.CustomerInfoUpdated -= OnCustomerInfo;
            _checkoutCancellation?.Cancel();
        }

        private void OnCustomerInfo(CustomerInfo info)
        {
            _premium = info.IsEntitlementActive(entitlementId);
        }

        private async System.Threading.Tasks.Task LoadOfferings()
        {
            var offerings = await Monaryo.GetOfferingsAsync();
            _packages.Clear();
            if (offerings.Current != null) _packages.AddRange(offerings.Current.AvailablePackages);
            _status = _packages.Count == 0 ? "Geçerli teklifte satın alınabilir paket yok." : "Teklifler yüklendi.";
            await Monaryo.GetCustomerInfoAsync();
            // Abonenin kullanabileceği ilk teklif kodu (konsolda tanımlıysa).
            _offerCode = null;
            foreach (var offer in await Monaryo.GetOffersAsync())
            {
                if (offer.Kind == StoreOfferKind.OfferCode && offer.IsEligible)
                {
                    _offerCode = offer;
                    break;
                }
            }
        }

        /// <summary>WebGL'de ödemeden dönüşü ve yarım kalan ödemeyi işler; mağaza platformlarında sonuç yoktur.</summary>
        private async void ResumeCheckout()
        {
            try
            {
                var result = await Monaryo.ResumeCheckoutAsync();
                if (result == null) return;
                _pendingCheckout = result.Status == ResumeCheckoutStatus.Pending;
                switch (result.Status)
                {
                    case ResumeCheckoutStatus.Completed: _status = "Ödeme tamamlandı: " + result.Purchase.ProductIdentifier; break;
                    case ResumeCheckoutStatus.Pending: _status = "Ödeme henüz sonuçlanmadı."; break;
                    case ResumeCheckoutStatus.Cancelled: _status = "Ödemeden vazgeçildi."; break;
                    case ResumeCheckoutStatus.Expired: _status = "Ödeme oturumunun süresi doldu; yeniden deneyin."; break;
                    default: _status = "Ödeme başarısız oldu."; break;
                }
            }
            catch (MonaryoException error)
            {
                _status = Describe(error);
            }
        }

        private async System.Threading.Tasks.Task Purchase(Package package, CheckoutBuyer buyer)
        {
            _checkoutCancellation = new CancellationTokenSource();
            try
            {
                if (package.WebProduct != null && !package.Product.IsTestStoreProduct) _status = "Ödeme sayfasında tamamlayın; sonuç bekleniyor.";
                var result = await Monaryo.PurchasePackageAsync(package, new PurchaseOptions { Buyer = buyer }, _checkoutCancellation.Token);
                _buyerPackage = null;
                _buyer = null;
                _pendingCheckout = false;
                _status = "Satın alındı: " + result.ProductIdentifier;
            }
            catch (MonaryoException error) when (error.Code == MonaryoErrorCode.BuyerRequired)
            {
                _buyerPackage = package;
                _buyer = buyer ?? new CheckoutBuyer();
                _missingBuyerFields = string.Join(", ", error.Fields.Keys);
                _status = "Ödeme için alıcı bilgisi gerekli.";
            }
            catch (MonaryoException error) when (error.Code == MonaryoErrorCode.PaymentPending)
            {
                _pendingCheckout = Monaryo.PlatformName == "managed";
                _status = "Ödeme onay bekliyor; tamamlanınca hak kendiliğinden açılır.";
            }
            finally
            {
                _checkoutCancellation.Dispose();
                _checkoutCancellation = null;
            }
        }

        /// <summary>Kullanıcıya gösterilecek fiyat: web ödemesinde sağlayıcının fiyatı, dönemi ve deneme süresi.</summary>
        private static string PriceOf(Package package)
        {
            if (package.Product.IsTestStoreProduct) return "Test Store";
            var web = package.WebProduct;
            if (web == null) return package.Product.PriceString;
            var text = package.Product.PriceString;
            if (web.Period != null) text += " / " + PeriodText(web.Period);
            if (web.TrialPeriod != null) text += " (" + PeriodText(web.TrialPeriod) + " deneme)";
            return text;
        }

        /// <summary>Tek birimli ISO 8601 dönemi (<c>P1M</c> → "1 ay"); tanınmayan biçim olduğu gibi yazılır.</summary>
        private static string PeriodText(string period)
        {
            if (period.Length < 3 || period[0] != 'P' || !int.TryParse(period.Substring(1, period.Length - 2), out var count)) return period;
            switch (period[period.Length - 1])
            {
                case 'D': return count + " gün";
                case 'W': return count + " hafta";
                case 'M': return count + " ay";
                case 'Y': return count + " yıl";
                default: return period;
            }
        }

        private static string Field(string label, string value)
        {
            GUILayout.BeginHorizontal();
            GUILayout.Label(label, GUILayout.Width(140));
            var result = GUILayout.TextField(value ?? string.Empty);
            GUILayout.EndHorizontal();
            return result;
        }

        private void DrawBuyerForm()
        {
            GUILayout.Label("Eksik alıcı bilgisi: " + _missingBuyerFields);
            _buyer.Name = Field("Ad", _buyer.Name);
            _buyer.Surname = Field("Soyad", _buyer.Surname);
            _buyer.Email = Field("E-posta", _buyer.Email);
            _buyer.Phone = Field("Telefon", _buyer.Phone);
            _buyer.IdentityNumber = Field("Kimlik no", _buyer.IdentityNumber);
            _buyer.Address = Field("Adres", _buyer.Address);
            _buyer.City = Field("Şehir", _buyer.City);
            _buyer.Country = Field("Ülke", _buyer.Country);
            if (GUILayout.Button("Ödemeye devam et")) Run(() => Purchase(_buyerPackage, _buyer));
            if (GUILayout.Button("Vazgeç"))
            {
                _buyerPackage = null;
                _buyer = null;
                _status = "Satın alma iptal edildi.";
            }
        }

        private async void Run(Func<System.Threading.Tasks.Task> action)
        {
            if (_busy) return;
            _busy = true;
            try
            {
                await action();
            }
            catch (MonaryoException error)
            {
                // Kullanıcı iptal ettiyse hata gösterilmez.
                _status = error.UserCancelled ? "Satın alma iptal edildi." : Describe(error);
            }
            finally
            {
                _busy = false;
            }
        }

        private static string Describe(MonaryoException error)
        {
            var text = new StringBuilder("Hata: ").Append(error.Code).Append(" — ").Append(error.Message);
            if (error.TraceId != null) text.Append(" (trace_id: ").Append(error.TraceId).Append(')');
            return text.ToString();
        }

        private void OnGUI()
        {
            // IMGUI fiziksel piksel kullanır: telefonda yoğunluğa göre büyütülür ve çentiğin dışında kalan güvenli alana çizilir.
            var scale = Application.isMobilePlatform ? Mathf.Max(1f, Screen.dpi / 160f) : 1f;
            GUI.matrix = Matrix4x4.Scale(new Vector3(scale, scale, 1f));
            var safe = Screen.safeArea;
            GUILayout.BeginArea(new Rect(
                safe.x / scale + 16, (Screen.height - safe.yMax) / scale + 16, Mathf.Min(safe.width / scale - 32, 520), safe.height / scale - 32));
            GUILayout.Label("Monaryo örneği");
            GUILayout.Label(_premium ? $"'{entitlementId}' hakkı etkin." : $"'{entitlementId}' hakkı etkin değil.");
            GUILayout.Label(_status);
            // Web ödemesi beklenirken kullanıcı vazgeçebilmeli; mağaza satın almasını mağazanın kendi ekranı iptal eder.
            if (_checkoutCancellation != null && Monaryo.PlatformName == "managed" && GUILayout.Button("Ödemeyi beklemeyi bırak"))
            {
                _checkoutCancellation.Cancel();
            }
            GUI.enabled = !_busy && Monaryo.IsConfigured;
            if (_buyerPackage != null)
            {
                DrawBuyerForm();
                GUI.enabled = true;
                GUILayout.EndArea();
                return;
            }
            if (_pendingCheckout && GUILayout.Button("Ödemenin sonucunu denetle")) ResumeCheckout();

            foreach (var package in _packages)
            {
                if (GUILayout.Button($"{package.Product.Title} — {PriceOf(package)}")) Run(() => Purchase(package, null));
            }

            if (GUILayout.Button("Paywall'u göster (yerel)"))
            {
                Run(async () =>
                {
                    var result = await Monaryo.PresentPaywallAsync();
                    _status = result.Type == PaywallResultType.Error ? Describe(result.Error) : "Paywall kapandı: " + result.Type;
                });
            }
            if (GUILayout.Button("Aboneliğimi yönet (Customer Center)"))
            {
                Run(async () =>
                {
                    var result = await Monaryo.PresentCustomerCenterAsync(new CustomerCenterOptions
                    {
                        SupportEmail = string.IsNullOrWhiteSpace(supportEmail) ? null : supportEmail,
                    });
                    _status = result.Type == CustomerCenterResultType.Error ? Describe(result.Error) : "Customer Center kapandı: " + result.Type;
                });
            }
            if (_offerCode != null && GUILayout.Button($"Teklif kodunu kullan ({_offerCode.DisplayName})"))
            {
                Run(async () =>
                {
                    await Monaryo.PresentOfferCodeRedemptionAsync(_offerCode);
                    _status = "Teklif kodu ekranı açıldı.";
                });
            }
            if (GUILayout.Button("Satın alımları geri yükle"))
            {
                Run(async () =>
                {
                    await Monaryo.RestorePurchasesAsync();
                    _status = "Geri yükleme tamamlandı.";
                });
            }
            if (GUILayout.Button($"Giriş yap ({demoUserId})"))
            {
                Run(async () =>
                {
                    var result = await Monaryo.LogInAsync(demoUserId);
                    _status = result.Created ? "Yeni kullanıcı oluşturuldu." : "Giriş yapıldı.";
                });
            }
            if (GUILayout.Button("Çıkış yap"))
            {
                Run(async () =>
                {
                    await Monaryo.LogOutAsync();
                    _status = "Anonim kullanıcıya geçildi.";
                });
            }
            GUI.enabled = true;
            GUILayout.EndArea();
        }
    }
}
