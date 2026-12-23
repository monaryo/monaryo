using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace MonaryoSdk
{
    /// <summary>Sunucunun ödeme oturumu yanıtı: oturum ve tamamlandıysa abone (<c>verification</c> alanıyla).</summary>
    internal sealed class CheckoutSnapshot
    {
        public CheckoutSnapshot(Checkout checkout, IDictionary<string, object> subscriber)
        {
            Checkout = checkout;
            Subscriber = subscriber;
        }

        public Checkout Checkout { get; }
        public IDictionary<string, object> Subscriber { get; }
    }

    /// <summary>Ödeme akışının platformdan istediği işlemler; istekler platformun imza doğrulamalı yolundan geçer.</summary>
    internal interface ICheckoutHost
    {
        string CurrentAppUserId { get; }

        Task<CheckoutSnapshot> CreateCheckoutAsync(string bodyJson, string idempotencyKey);

        Task<CheckoutSnapshot> GetCheckoutAsync(string checkoutId, string appUserId);

        /// <summary>Ödemesi tamamlanan abonenin bilgisini önbelleğe yazar, bildirir ve geçerli kimliğin bilgisini döndürür.</summary>
        Task<IDictionary<string, object>> AcceptCheckoutAsync(IDictionary<string, object> subscriber);

        /// <summary>
        /// Ödeme denemesinin sonucunu satın alma denemesi olayı olarak bildirir (sözleşme 3.6.1). Hata fırlatmaz ve
        /// beklenmez: olay, ödemenin sonucunu ne değiştirir ne geciktirir.
        /// </summary>
        /// <param name="type"><see cref="PurchaseAttemptEvents"/> türlerinden biri.</param>
        /// <param name="info">Denemenin sağlayıcısı, ürünü ve paket bağlamı.</param>
        /// <param name="appUserId">Ödemeyi başlatan kullanıcı.</param>
        /// <param name="error"><c>purchase_failed</c> olayının hatası; yoksa <c>null</c>.</param>
        void ReportCheckout(string type, CheckoutEventInfo info, string appUserId, MonaryoException error);
    }

    /// <summary>Ödeme denemesinin olaylarda kullanılan bilgisi (sağlayıcı, ürün, teklif ve paket). Kişisel veri içermez.</summary>
    internal sealed class CheckoutEventInfo
    {
        public CheckoutEventInfo(string store, string productId, string offeringId, string packageId)
        {
            Store = store;
            ProductId = productId;
            OfferingId = offeringId;
            PackageId = packageId;
        }

        /// <summary>Ödeme sağlayıcısı (<c>stripe</c>, <c>paddle</c>, <c>iyzico</c>).</summary>
        public string Store { get; }
        public string ProductId { get; }
        public string OfferingId { get; }
        public string PackageId { get; }
    }

    /// <summary>Web ödemesinin yapılandırmadaki varsayılanları.</summary>
    internal sealed class CheckoutSettings
    {
        public CheckoutMode Mode;
        public string SuccessUrl;
        public string CancelUrl;
    }

    /// <summary>Ödeme beklemesinin sonucu; <see cref="CustomerInfo"/> yalnız tamamlanan ödemede dolu.</summary>
    internal sealed class CheckoutOutcome
    {
        public CheckoutOutcome(ResumeCheckoutStatus status, Checkout checkout, IDictionary<string, object> customerInfo = null)
        {
            Status = status;
            Checkout = checkout;
            CustomerInfo = customerInfo;
        }

        public ResumeCheckoutStatus Status { get; }
        public Checkout Checkout { get; }
        public IDictionary<string, object> CustomerInfo { get; }
    }

    /// <summary>
    /// Web ödemesi (sözleşme 3.11): ödeme oturumu açma, sağlayıcı sayfasına gitme ve sonucu sunucudan doğrulama. Sonuç her
    /// zaman <c>GET /sdk/v1/checkouts/{id}</c> yanıtından okunur. WebGL'de iş parçacığı ve zamanlayıcı olmadığından bekleme
    /// yalnız dışarıdan verilen <c>delay</c> ile yapılır.
    /// </summary>
    internal sealed class CheckoutController
    {
        /// <summary>Durum sorgulama aralığı ve en uzun bekleme (sözleşme 3.11.3).</summary>
        public static readonly TimeSpan PollInterval = TimeSpan.FromSeconds(2);
        public static readonly TimeSpan PollTimeout = TimeSpan.FromMinutes(10);
        internal const string StoreKey = "monaryo.checkout";

        /// <summary>Sonucu bilinmeyen bir oturum açma isteğinin <c>Idempotency-Key</c> değeri bu süre boyunca yeniden kullanılır.</summary>
        private static readonly TimeSpan UnresolvedCreateLifetime = TimeSpan.FromHours(24);

        /// <summary>Aynı anahtarlı istek sunucuda sürerken (<c>checkout_in_progress</c>) yapılacak en çok ek deneme.</summary>
        private const int InProgressRetries = 5;

        private readonly ICheckoutHost _host;
        private readonly IKeyValueStore _store;
        private readonly Func<DateTime> _clock;
        private readonly Func<TimeSpan, Task> _delay;
        private readonly IWebBrowser _browser;
        private readonly Action<string> _urlOpener;
        private readonly CancellationToken _lifetime;
        private ActivePurchase _active;
        private Task<CheckoutOutcome> _resuming;
        private CheckoutOutcome _lastResume;
        private int _generation;
        /// <summary>Bu oturumda sonucu olay olarak bildirilen ödeme oturumları; aynı sonuç ikinci kez bildirilmez.</summary>
        private readonly Dictionary<string, ResumeCheckoutStatus> _reported = new Dictionary<string, ResumeCheckoutStatus>();

        /// <param name="host">İstekler ve abone önbelleği.</param>
        /// <param name="store">Bekleyen oturumun kalıcı kaydı.</param>
        /// <param name="clock">UTC saat.</param>
        /// <param name="delay">Sorgular arasındaki bekleme.</param>
        /// <param name="browser">WebGL'de sayfanın tarayıcısı; masaüstünde <c>null</c>.</param>
        /// <param name="urlOpener">Masaüstünde sistem tarayıcısını açar.</param>
        /// <param name="lifetime">Uygulama kapanınca (Editor'de oynatma bitince) beklemeleri durdurur.</param>
        public CheckoutController(ICheckoutHost host, IKeyValueStore store, Func<DateTime> clock, Func<TimeSpan, Task> delay,
            IWebBrowser browser, Action<string> urlOpener, CancellationToken lifetime)
        {
            _host = host;
            _store = store;
            _clock = clock;
            _delay = delay;
            _browser = browser;
            _urlOpener = urlOpener;
            _lifetime = lifetime;
        }

        public CheckoutSettings Settings { get; set; } = new CheckoutSettings();

        /// <summary>
        /// Süren ödeme aynı sekmede sağlayıcı sayfasına yönlendirildi: sayfa hâlâ açıksa (ör. yönlendirme durduruldu) yeni
        /// satın alma onun yerine geçebilir.
        /// </summary>
        public bool CanReplacePurchase => _active != null && _active.Replaceable;

        /// <summary>Oturumu kapatan kullanıcının kaydını siler; ödenirse hak sunucuda onun hesabına yazılır.</summary>
        public void Forget()
        {
            _generation++;
            _lastResume = null;
            _store.Remove(StoreKey);
        }

        // MARK: - Satın alma

        /// <summary>
        /// Ödeme oturumu açar ve sonucu bekler. Yeni pencere tarayıcının kullanıcı hareketi kuralı gereği ilk <c>await</c>ten
        /// önce açılır.
        /// </summary>
        public async Task<CheckoutOutcome> PurchaseAsync(string offeringIdentifier, string packageIdentifier, WebProduct product,
            PurchaseOptions options, CancellationToken cancellationToken)
        {
            options = options ?? new PurchaseOptions();
            if (cancellationToken.IsCancellationRequested || _lifetime.IsCancellationRequested) throw Cancelled("aborted");
            if (_active != null && !_active.Replaceable)
                throw new MonaryoException(MonaryoErrorCode.PurchaseInProgress, "Monaryo: başka bir ödeme sürüyor.");
            if (_browser == null && _urlOpener == null)
                throw new MonaryoException(MonaryoErrorCode.StoreNotAvailable, "Monaryo: bu ortamda ödeme sayfası açılamıyor.");

            var popup = _browser != null && (options.CheckoutMode ?? Settings.Mode) == CheckoutMode.Popup;
            var body = new Dictionary<string, object>
            {
                { "appUserId", _host.CurrentAppUserId },
                { "productId", product.ProductId },
                { "presentedOfferingId", offeringIdentifier },
            };
            AddReturnUrls(body, options, popup);
            if (popup && !_browser.OpenPopup())
            {
                // Pencere engellendi: ödeme aynı sekmede sürer, dönüşte sonuç ResumeCheckoutAsync ile alınır.
                popup = false;
                AddReturnUrls(body, options, false);
            }
            var locale = !string.IsNullOrWhiteSpace(options.Locale) ? options.Locale.Trim() : CheckoutUrls.CheckoutLocale(_browser?.Language);
            if (!string.IsNullOrEmpty(locale)) body["locale"] = locale;
            var buyer = options.Buyer?.ToContractObject();
            if (buyer != null) body["buyer"] = buyer;
            if (!string.IsNullOrWhiteSpace(options.CouponCode)) body["couponCode"] = options.CouponCode.Trim();

            _active?.Cancel();
            _lastResume = null;
            using (var active = new ActivePurchase(cancellationToken, _lifetime))
            {
                active.Event = new CheckoutEventInfo(product.Provider, product.ProductId, offeringIdentifier, packageIdentifier);
                _active = active;
                try
                {
                    return await AttemptAsync(body, popup, active);
                }
                finally
                {
                    if (_active == active) _active = null;
                    if (popup) _browser.ClosePopup();
                }
            }
        }

        /// <summary>Ödemeyi yürütür ve denemenin sonucunu, başarılı da başarısız da olsa, bir kez bildirir (sözleşme 3.6.1).</summary>
        private async Task<CheckoutOutcome> AttemptAsync(Dictionary<string, object> body, bool popup, ActivePurchase active)
        {
            CheckoutOutcome outcome;
            try
            {
                outcome = await RunAsync(body, popup, active);
            }
            catch (MonaryoException error)
            {
                var type = PurchaseAttemptEvents.PurchaseOutcomeOf(error);
                if (type != null)
                {
                    _host.ReportCheckout(type, active.Event, active.AppUserId, error);
                    if (active.CheckoutId != null)
                    {
                        MarkReported(active.CheckoutId, type == PurchaseAttemptEvents.PurchaseCancelled ? ResumeCheckoutStatus.Cancelled
                            : type == PurchaseAttemptEvents.PurchasePending ? ResumeCheckoutStatus.Pending
                            : ResumeCheckoutStatus.Failed);
                    }
                }
                throw;
            }
            // Başka bir yoldan (dönüş sayfası) tamamlandığı zaten bildirilen oturum ikinci kez bildirilmez.
            if (!(outcome.Status == ResumeCheckoutStatus.Completed && _reported.TryGetValue(outcome.Checkout.Id, out var known) &&
                  known == ResumeCheckoutStatus.Completed))
            {
                _host.ReportCheckout(EventTypeOf(outcome.Status), active.Event, active.AppUserId, null);
                MarkReported(outcome.Checkout.Id, outcome.Status);
            }
            return outcome;
        }

        private static string EventTypeOf(ResumeCheckoutStatus status)
        {
            switch (status)
            {
                case ResumeCheckoutStatus.Completed: return PurchaseAttemptEvents.PurchaseCompleted;
                case ResumeCheckoutStatus.Failed: return PurchaseAttemptEvents.PurchaseFailed;
                case ResumeCheckoutStatus.Pending: return PurchaseAttemptEvents.PurchasePending;
                default: return PurchaseAttemptEvents.PurchaseCancelled;
            }
        }

        /// <summary>
        /// Bildirilen sonucu hatırlar. Oturum cihazda saklı kalıyorsa (vazgeçilen ya da süren ödeme) işaret kayda da yazılır ki
        /// uygulama yeniden açılınca aynı sonuç yeniden bildirilmesin.
        /// </summary>
        private void MarkReported(string checkoutId, ResumeCheckoutStatus status)
        {
            _reported[checkoutId] = status;
            var record = Load();
            if (record == null || record.CheckoutId != checkoutId || record.Reported) return;
            record.Reported = true;
            Save(record);
        }

        /// <summary>
        /// Dönüşte ya da açılışta okunan sonucu bildirir: daha önce bildirilmemişse sonucun kendisini, bildirilmişse yalnız
        /// sonradan tamamlanmayı. Kullanıcı ödemeden dönmediyse süren ödeme sonuç sayılmaz.
        /// </summary>
        private void ReportResumed(CheckoutOutcome result, PendingCheckout pending, string current, bool returned)
        {
            var checkout = result.Checkout;
            ResumeCheckoutStatus? previous = null;
            if (_reported.TryGetValue(checkout.Id, out var known)) previous = known;
            else if (pending != null && pending.Reported) previous = ResumeCheckoutStatus.Pending;
            var isNews = previous == null
                ? result.Status != ResumeCheckoutStatus.Pending || returned
                : result.Status == ResumeCheckoutStatus.Completed && previous != ResumeCheckoutStatus.Completed;
            if (!isNews) return;
            var stored = pending?.Event;
            // Oturum hiç okunamadıysa sağlayıcı yer tutucudur; saklanan kullanılır.
            var info = new CheckoutEventInfo(
                PurchaseAttemptEvents.IsStore(checkout.Provider) ? checkout.Provider : stored?.Store,
                !string.IsNullOrEmpty(checkout.ProductId) ? checkout.ProductId : stored?.ProductId,
                stored?.OfferingId,
                stored?.PackageId);
            _host.ReportCheckout(EventTypeOf(result.Status), info, pending?.AppUserId ?? current, null);
            MarkReported(checkout.Id, result.Status);
        }

        private async Task<CheckoutOutcome> RunAsync(Dictionary<string, object> body, bool popup, ActivePurchase active)
        {
            var appUserId = (string)body["appUserId"];
            active.AppUserId = appUserId;
            var snapshot = await active.Signal.Race(OpenSessionAsync(Json.Serialize(body), appUserId, active.Signal, active.Event));
            if (snapshot == null) throw Cancelled("aborted");
            active.CheckoutId = snapshot.Checkout.Id;
            var checkout = snapshot.Checkout;
            if (checkout.Status == CheckoutStatus.Completed && snapshot.Subscriber != null) return await SettleAsync(snapshot, true);

            var listening = false;
            // Ödemesi zaten işlenen oturumda sayfa yeniden açılmaz; yalnız sonuç beklenir.
            if (checkout.Status != CheckoutStatus.Processing && checkout.Status != CheckoutStatus.Completed)
            {
                if (!CheckoutUrls.IsSafeCheckoutUrl(checkout.Url))
                    throw new MonaryoException(MonaryoErrorCode.UnexpectedResponse, "Monaryo: ödeme sayfası adresi yok ya da https değil.");
                if (popup && _browser.IsPopupClosed) throw Cancelled("popup_closed");
                if (_browser == null)
                {
                    _urlOpener(checkout.Url);
                }
                else
                {
                    listening = true;
                    _browser.StartListening(checkout.Id);
                    if (popup)
                    {
                        _browser.NavigatePopup(checkout.Url);
                    }
                    else
                    {
                        active.Replaceable = true;
                        _browser.Navigate(checkout.Url);
                    }
                }
            }
            try
            {
                return await WaitAsync(new[] { appUserId }, checkout.Id, new WaitContext
                {
                    Last = checkout,
                    Signal = active.Signal,
                    Timeout = PollTimeout,
                    DelayFirst = checkout.Status != CheckoutStatus.Completed,
                    IsAbandoned = () => listening && _browser.IsAbandoned,
                    // Sağlayıcı sayfası pencere bağını koparabilir (COOP) ve pencere açıkken kapalı görünebilir. Bu yüzden
                    // kapanma, odak bu sayfaya dönmeden vazgeçme sayılmaz.
                    IsWindowClosed = () => popup && listening && _browser.IsPopupClosed && _browser.HasFocus,
                });
            }
            finally
            {
                // Yerine yeni ödeme başlatıldıysa dinleme artık onundur.
                if (listening && _active == active) _browser.StopListening();
            }
        }

        /// <summary>Beklenen ödeme sonucunu satın alma sonucuna ya da hataya çevirir.</summary>
        public static CheckoutOutcome RequireCompleted(CheckoutOutcome outcome)
        {
            switch (outcome.Status)
            {
                case ResumeCheckoutStatus.Completed:
                    return outcome;
                case ResumeCheckoutStatus.Cancelled:
                    throw Cancelled("cancelled");
                case ResumeCheckoutStatus.Expired:
                    throw Cancelled("checkout_expired", "ödeme oturumunun süresi doldu");
                case ResumeCheckoutStatus.Failed:
                    throw new MonaryoException(MonaryoErrorCode.StoreError, "Monaryo: ödeme başarısız oldu.", detail: "checkout_failed")
                    {
                        FailureReason = PurchaseFailureReason.StoreProblem,
                    };
                default:
                    throw new MonaryoException(MonaryoErrorCode.PaymentPending,
                        "Monaryo: ödeme henüz sonuçlanmadı; sonucu ResumeCheckoutAsync ile yeniden sorun.", detail: outcome.Checkout.Id)
                    {
                        FailureReason = PurchaseFailureReason.Pending,
                    };
            }
        }

        // MARK: - Ödemeden dönüş

        /// <summary>Dönüş adresindeki ya da cihazda saklanan oturumun sonucu; oturum yoksa <c>null</c>.</summary>
        public Task<CheckoutOutcome> ResumeAsync()
        {
            if (_resuming != null) return _resuming;
            if (_lastResume != null) return Task.FromResult(_lastResume);
            var run = ResumeAndRememberAsync();
            _resuming = run.IsCompleted ? null : run;
            return run;
        }

        private async Task<CheckoutOutcome> ResumeAndRememberAsync()
        {
            var generation = _generation;
            try
            {
                var result = await ResumeOnceAsync();
                // Kesin sonuç saklanır: Configure sırasındaki kendiliğinden çağrının sonucu sonra da okunabilir.
                if (result != null && result.Status != ResumeCheckoutStatus.Pending && generation == _generation) _lastResume = result;
                return result;
            }
            finally
            {
                _resuming = null;
            }
        }

        private async Task<CheckoutOutcome> ResumeOnceAsync()
        {
            var returned = _browser == null ? null : CheckoutUrls.Read(_browser.Href);
            // Ödeme penceresindeyiz: açan sayfaya haber verilir ve pencere kapanır. Kapanamazsa sonuç burada da izlenir.
            if (returned != null && returned.Popup) _browser.FinishPopup(returned.CheckoutId, returned.Cancelled);
            var pending = Load();
            var checkoutId = returned?.CheckoutId ?? pending?.CheckoutId;
            if (checkoutId == null) return null;
            var current = _host.CurrentAppUserId;
            // Başka bir oturumun kaydı bu oturumun sahibini ve olay bağlamını vermez.
            var record = pending != null && pending.CheckoutId == checkoutId ? pending : null;
            var owners = new List<string>();
            if (record != null) owners.Add(record.AppUserId);
            if (!owners.Contains(current)) owners.Add(current);
            using (var signal = new CancelSignal(_lifetime))
            {
                try
                {
                    var result = await WaitAsync(owners, checkoutId, new WaitContext
                    {
                        Signal = signal,
                        // Adreste parametre yoksa kullanıcı ödemeden dönmemiştir; durum bir kez sorulur, uygulama bekletilmez.
                        Timeout = returned != null ? PollTimeout : TimeSpan.Zero,
                        IsAbandoned = () => returned != null && returned.Cancelled,
                        IsWindowClosed = () => false,
                    });
                    ReportResumed(result, record, current, returned != null);
                    return result;
                }
                catch (MonaryoException error) when (error.Code == MonaryoErrorCode.CheckoutNotFound)
                {
                    ForgetCheckout(checkoutId);
                    CleanAddress();
                    return null;
                }
            }
        }

        // MARK: - Bekleme

        private sealed class WaitContext
        {
            public Checkout Last;
            public CancelSignal Signal;
            public TimeSpan Timeout;
            public bool DelayFirst;
            public Func<bool> IsAbandoned;
            public Func<bool> IsWindowClosed;
        }

        /// <summary>
        /// Durumu kesinleşene, kullanıcı vazgeçene ya da süre dolana kadar sorar. Ağ hatası ve geçici sunucu hatası beklemeyi
        /// bitirmez.
        /// </summary>
        private async Task<CheckoutOutcome> WaitAsync(IReadOnlyList<string> owners, string checkoutId, WaitContext wait)
        {
            var deadline = _clock() + wait.Timeout;
            var last = wait.Last;
            var closedChecks = 0;
            if (wait.DelayFirst) await wait.Signal.Race(_delay(PollInterval));
            while (!wait.Signal.IsCancelled)
            {
                var closed = wait.IsWindowClosed();
                var abandoned = wait.IsAbandoned();
                try
                {
                    var snapshot = await wait.Signal.Race(FetchAsync(owners, checkoutId));
                    if (snapshot == null) break;
                    last = snapshot.Checkout;
                    if (IsFinal(last.Status)) return await SettleAsync(snapshot, true);
                    closedChecks = closed && last.Status == CheckoutStatus.Open ? closedChecks + 1 : 0;
                    // Ödeme açıkken ayrılan kullanıcı vazgeçmiştir; "processing" durumunda ödeme alınmış olabilir, beklenir.
                    if (last.Status == CheckoutStatus.Open && (abandoned || closedChecks >= 2)) break;
                }
                catch (MonaryoException error) when (ManagedPlatform.IsTransient(error))
                {
                    // Sonraki sorguda yeniden denenir.
                }
                if (_clock() >= deadline) return new CheckoutOutcome(ResumeCheckoutStatus.Pending, last ?? UnknownCheckout(checkoutId));
                await wait.Signal.Race(_delay(PollInterval));
            }
            return await SettleAsync(new CheckoutSnapshot(last ?? UnknownCheckout(checkoutId), null), false);
        }

        private static bool IsFinal(CheckoutStatus status)
        {
            return status == CheckoutStatus.Completed || status == CheckoutStatus.Expired || status == CheckoutStatus.Failed;
        }

        /// <summary>Sonucu işler. Kesinse saklanan oturum silinir; vazgeçilen açık oturum yeniden kullanılmak üzere kalır.</summary>
        private async Task<CheckoutOutcome> SettleAsync(CheckoutSnapshot snapshot, bool final)
        {
            var checkout = snapshot.Checkout;
            if (!final)
            {
                CleanAddress();
                return new CheckoutOutcome(ResumeCheckoutStatus.Cancelled, checkout);
            }
            IDictionary<string, object> customerInfo = null;
            if (checkout.Status == CheckoutStatus.Completed)
            {
                if (snapshot.Subscriber == null)
                    throw new MonaryoException(MonaryoErrorCode.UnexpectedResponse, "Monaryo: tamamlanan ödemede abone bilgisi yok.");
                customerInfo = await _host.AcceptCheckoutAsync(snapshot.Subscriber);
            }
            ForgetCheckout(checkout.Id);
            CleanAddress();
            switch (checkout.Status)
            {
                case CheckoutStatus.Completed: return new CheckoutOutcome(ResumeCheckoutStatus.Completed, checkout, customerInfo);
                case CheckoutStatus.Expired: return new CheckoutOutcome(ResumeCheckoutStatus.Expired, checkout);
                default: return new CheckoutOutcome(ResumeCheckoutStatus.Failed, checkout);
            }
        }

        private async Task<CheckoutSnapshot> FetchAsync(IReadOnlyList<string> owners, string checkoutId)
        {
            for (var index = 0; ; index++)
            {
                try
                {
                    return await _host.GetCheckoutAsync(checkoutId, owners[index]);
                }
                catch (MonaryoException error) when (error.Code == MonaryoErrorCode.CheckoutNotFound && index + 1 < owners.Count)
                {
                    // Ödeme sürerken kimlik değişmiş olabilir; oturum önce açan, sonra geçerli kimlikle aranır.
                }
            }
        }

        // MARK: - Oturum açma

        /// <summary>
        /// Aynı istek için bekleyen oturum varsa onu kullanır; yoksa yenisini açar. <c>Idempotency-Key</c> istekten önce
        /// saklanır: yanıt kaybolsa ya da uygulama kapansa bile sonraki deneme aynı anahtarla aynı oturumu alır.
        /// </summary>
        private async Task<CheckoutSnapshot> OpenSessionAsync(string body, string appUserId, CancelSignal signal, CheckoutEventInfo info)
        {
            var fingerprint = FingerprintOf(body);
            var pending = Load();
            if (pending != null && (pending.Fingerprint != fingerprint || pending.AppUserId != appUserId)) pending = null;
            if (pending?.CheckoutId != null)
            {
                try
                {
                    var reused = await _host.GetCheckoutAsync(pending.CheckoutId, appUserId);
                    if (reused.Checkout.Status != CheckoutStatus.Expired && reused.Checkout.Status != CheckoutStatus.Failed) return reused;
                }
                catch (MonaryoException error) when (error.Code == MonaryoErrorCode.CheckoutNotFound)
                {
                    // Oturum artık yok; yenisi açılır.
                }
                pending = null;
            }
            else if (pending != null && _clock() - pending.CreatedAt > UnresolvedCreateLifetime)
            {
                pending = null;
            }

            var busy = 0;
            for (var attempt = 1; ; attempt++)
            {
                pending = pending ?? new PendingCheckout
                {
                    IdempotencyKey = Guid.NewGuid().ToString("D", CultureInfo.InvariantCulture),
                    AppUserId = appUserId,
                    Fingerprint = fingerprint,
                    CreatedAt = _clock(),
                    Event = info,
                };
                Save(pending);
                CheckoutSnapshot snapshot;
                try
                {
                    snapshot = await _host.CreateCheckoutAsync(body, pending.IdempotencyKey);
                }
                catch (MonaryoException error) when (error.Code == MonaryoErrorCode.CheckoutInProgress)
                {
                    // Yanıtı kaybolan önceki istek sunucuda sürüyor; aynı anahtar o oturumu verecektir.
                    error.IdempotencyKey = pending.IdempotencyKey;
                    if (busy++ >= InProgressRetries || signal.IsCancelled) throw;
                    await signal.Race(_delay(PollInterval));
                    // Vazgeçildiyse ya da beklerken LogOut kaydı sildiyse yeniden denenmez.
                    if (signal.IsCancelled || !IsStored(pending)) throw;
                    attempt--;
                    continue;
                }
                catch (MonaryoException error)
                {
                    error.IdempotencyKey = pending.IdempotencyKey;
                    // Kesin ret: oturum açılmadı, anahtar bir daha kullanılmaz. Belirsiz sonuçta ve imzası doğrulanamayan
                    // yanıtta anahtar korunur.
                    if (error.Status >= 400 && error.Status < 500 && error.Status != 429 &&
                        error.Code != MonaryoErrorCode.SignatureVerificationFailed && IsStored(pending))
                        _store.Remove(StoreKey);
                    throw;
                }
                var status = snapshot.Checkout.Status;
                if ((status == CheckoutStatus.Expired || status == CheckoutStatus.Failed) && attempt == 1)
                {
                    pending = null;
                    continue;
                }
                // Yanıt beklenirken LogOut kaydı sildiyse yeniden yazılmaz.
                if (IsStored(pending))
                {
                    pending.CheckoutId = snapshot.Checkout.Id;
                    Save(pending);
                }
                return snapshot;
            }
        }

        private void AddReturnUrls(Dictionary<string, object> body, PurchaseOptions options, bool popup)
        {
            var configuredSuccess = NonBlank(options.SuccessUrl) ?? NonBlank(Settings.SuccessUrl);
            var configuredCancel = NonBlank(options.CancelUrl) ?? NonBlank(Settings.CancelUrl);
            // Sistem tarayıcısındaki ödeme uygulamaya adresle dönemez; adres verilmezse Monaryo'nun dönüş sayfası açılır.
            var href = _browser?.Href;
            var page = CheckoutUrls.IsWebUrl(href) ? CheckoutUrls.WithoutCheckoutParameters(href) : null;
            var success = configuredSuccess ?? page;
            var cancel = configuredCancel ?? configuredSuccess ?? page;
            foreach (var pair in new[] { new KeyValuePair<string, string>("successUrl", success), new KeyValuePair<string, string>("cancelUrl", cancel) })
            {
                if (pair.Value != null && !CheckoutUrls.IsWebUrl(pair.Value))
                    throw new MonaryoException(MonaryoErrorCode.ValidationFailed, $"Monaryo: {pair.Key} tam bir https adresi olmalı.",
                        fields: new Dictionary<string, string> { { pair.Key, "invalid" } });
            }
            if (success == null)
            {
                if (_browser == null) return;
                throw new MonaryoException(MonaryoErrorCode.ConfigurationError, "Monaryo: sayfa adresi http(s) değil; SuccessUrl verin.");
            }
            cancel = CheckoutUrls.WithParameter(cancel, CheckoutUrls.ResultParam, "cancelled");
            body["successUrl"] = popup ? CheckoutUrls.WithParameter(success, CheckoutUrls.PopupParam, "1") : success;
            body["cancelUrl"] = popup ? CheckoutUrls.WithParameter(cancel, CheckoutUrls.PopupParam, "1") : cancel;
        }

        private void CleanAddress()
        {
            if (_browser == null) return;
            var href = _browser.Href;
            var clean = CheckoutUrls.WithoutCheckoutParameters(href);
            if (clean != href) _browser.ReplaceAddress(clean);
        }

        // MARK: - Kalıcı kayıt

        /// <summary>Cihazda saklanan son ödeme oturumu. Alıcı bilgisi yazılmaz; gövdenin yalnız özeti tutulur.</summary>
        private sealed class PendingCheckout
        {
            public string IdempotencyKey;
            public string AppUserId;
            public string Fingerprint;
            public DateTime CreatedAt;
            public string CheckoutId;
            /// <summary>Denemenin olay bağlamı; 1.4.0 öncesinin yazdığı kayıtta yoktur.</summary>
            public CheckoutEventInfo Event;
            /// <summary>Bu oturum için bir sonuç olayı gönderildi.</summary>
            public bool Reported;
        }

        private PendingCheckout Load()
        {
            var raw = _store.Get(StoreKey);
            if (raw == null) return null;
            try
            {
                if (Json.Parse(raw) is IDictionary<string, object> map)
                {
                    var record = new PendingCheckout
                    {
                        IdempotencyKey = JsonValues.OptionalString(map, "idempotencyKey"),
                        AppUserId = JsonValues.OptionalString(map, "appUserId"),
                        Fingerprint = JsonValues.OptionalString(map, "fingerprint"),
                        CheckoutId = JsonValues.OptionalString(map, "checkoutId"),
                        Event = EventOf(map.TryGetValue("event", out var rawEvent) ? rawEvent as IDictionary<string, object> : null),
                        Reported = map.TryGetValue("reported", out var reported) && reported is bool flag && flag,
                    };
                    if (record.IdempotencyKey != null && record.AppUserId != null && record.Fingerprint != null &&
                        DateTime.TryParse(JsonValues.OptionalString(map, "createdAt"), CultureInfo.InvariantCulture,
                            DateTimeStyles.AdjustToUniversal | DateTimeStyles.AssumeUniversal, out record.CreatedAt))
                        return record;
                }
            }
            catch (FormatException)
            {
                // Bozuk kayıt aşağıda silinir; yeni oturum açılır.
            }
            _store.Remove(StoreKey);
            return null;
        }

        private static CheckoutEventInfo EventOf(IDictionary<string, object> map)
        {
            return map == null
                ? null
                : new CheckoutEventInfo(JsonValues.OptionalString(map, "store"), JsonValues.OptionalString(map, "productId"),
                    JsonValues.OptionalString(map, "offeringId"), JsonValues.OptionalString(map, "packageId"));
        }

        private void Save(PendingCheckout pending)
        {
            var record = new Dictionary<string, object>
            {
                { "idempotencyKey", pending.IdempotencyKey },
                { "appUserId", pending.AppUserId },
                { "fingerprint", pending.Fingerprint },
                { "createdAt", pending.CreatedAt.ToUniversalTime().ToString("o", CultureInfo.InvariantCulture) },
                { "checkoutId", pending.CheckoutId },
            };
            if (pending.Event != null)
            {
                record["event"] = new Dictionary<string, object>
                {
                    { "store", pending.Event.Store },
                    { "productId", pending.Event.ProductId },
                    { "offeringId", pending.Event.OfferingId },
                    { "packageId", pending.Event.PackageId },
                };
            }
            if (pending.Reported) record["reported"] = true;
            _store.Set(StoreKey, Json.Serialize(record));
        }

        private bool IsStored(PendingCheckout pending)
        {
            return Load()?.IdempotencyKey == pending.IdempotencyKey;
        }

        /// <summary>Yalnız bu oturumun kaydını siler; daha yeni bir ödemenin kaydı korunur.</summary>
        private void ForgetCheckout(string checkoutId)
        {
            if (Load()?.CheckoutId == checkoutId) _store.Remove(StoreKey);
        }

        private static string FingerprintOf(string body)
        {
            using (var sha = SHA256.Create())
            {
                return Convert.ToBase64String(sha.ComputeHash(Encoding.UTF8.GetBytes(body)));
            }
        }

        private static string NonBlank(string value)
        {
            return string.IsNullOrWhiteSpace(value) ? null : value.Trim();
        }

        private static Checkout UnknownCheckout(string id)
        {
            return new Checkout(id, "unknown", CheckoutStatus.Open, "open", null, null, string.Empty, null);
        }

        private static MonaryoException Cancelled(string detail, string message = "kullanıcı ödemeden vazgeçti")
        {
            return new MonaryoException(MonaryoErrorCode.PurchaseCancelled, "Monaryo: " + message + ".", detail: detail)
            {
                FailureReason = PurchaseFailureReason.Cancelled,
            };
        }

        /// <summary>İptal belirtecini zamanlayıcı ve iş parçacığı kullanmadan beklenebilir kılar.</summary>
        private sealed class CancelSignal : IDisposable
        {
            private readonly TaskCompletionSource<bool> _cancelled = new TaskCompletionSource<bool>();
            private readonly CancellationToken _token;
            private readonly CancellationTokenRegistration _registration;

            public CancelSignal(CancellationToken token)
            {
                _token = token;
                _registration = token.Register(() => _cancelled.TrySetResult(true));
            }

            public bool IsCancelled => _token.IsCancellationRequested;

            public async Task Race(Task task)
            {
                await Task.WhenAny(task, _cancelled.Task);
            }

            /// <summary>Görevin sonucu; önce iptal gelirse <c>null</c> (yarım kalan isteğin sonucu yok sayılır).</summary>
            public async Task<T> Race<T>(Task<T> task) where T : class
            {
                if (IsCancelled || await Task.WhenAny(task, _cancelled.Task) != task)
                {
                    _ = IgnoreAsync(task);
                    return null;
                }
                return await task;
            }

            private static async Task IgnoreAsync(Task task)
            {
                try
                {
                    await task;
                }
                catch (MonaryoException)
                {
                    // Kullanıcı vazgeçti; isteğin hatası artık kimseyi ilgilendirmez. Anahtar kayıtta durur.
                }
            }

            public void Dispose()
            {
                _registration.Dispose();
            }
        }

        private sealed class ActivePurchase : IDisposable
        {
            private readonly CancellationTokenSource _source;

            public ActivePurchase(CancellationToken cancellationToken, CancellationToken lifetime)
            {
                _source = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken, lifetime);
                Signal = new CancelSignal(_source.Token);
            }

            public CancelSignal Signal { get; }
            public bool Replaceable { get; set; }
            /// <summary>Denemenin olay bağlamı.</summary>
            public CheckoutEventInfo Event { get; set; }
            /// <summary>Oturumu açan kullanıcı ve açılan oturum; oturum açılmadan önce <c>null</c>.</summary>
            public string AppUserId { get; set; }
            public string CheckoutId { get; set; }

            public void Cancel()
            {
                _source.Cancel();
            }

            public void Dispose()
            {
                Signal.Dispose();
                _source.Dispose();
            }
        }
    }
}
