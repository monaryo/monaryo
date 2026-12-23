using System.Threading.Tasks;
using NUnit.Framework;

namespace MonaryoSdk.Tests
{
    /// <summary>Uygulamadan web ödemesi (sözleşme 3.11.7): statik cephe ve yerel köprü.</summary>
    public class WebCheckoutInAppTests
    {
        private FakePlatform _platform;

        [SetUp]
        public void SetUp()
        {
            Monaryo.ResetForTests();
            _platform = new FakePlatform();
            Monaryo.PlatformOverride = _ => _platform;
        }

        [TearDown]
        public void TearDown()
        {
            Monaryo.ResetForTests();
        }

        [Test]
        public async Task SendsPackageAndRemembersCustomerInfo()
        {
            await Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
            var package = (await Monaryo.GetOfferingsAsync()).Current.Annual;
            var info = await Monaryo.PurchaseOnWebAsync(package);
            Assert.Contains("purchaseOnWeb:default/$annual", _platform.Calls);
            Assert.AreEqual("user_42", info.AppUserId);
        }

        [Test]
        public async Task ReadsAvailabilityFromPlatform()
        {
            await Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
            var package = (await Monaryo.GetOfferingsAsync()).Current.Annual;
            Assert.IsFalse(await Monaryo.IsWebPurchaseAvailableAsync(package));
            _platform.WebPurchaseAvailable = true;
            Assert.IsTrue(await Monaryo.IsWebPurchaseAvailableAsync(package));
        }

        [Test]
        public async Task NativeBridgeSendsPackageIdentifiers()
        {
            var channel = new RecordingChannel();
            var platform = new NativeBridgePlatform("ios", channel);
            var call = platform.IsWebPurchaseAvailableAsync("default", "$annual");
            Assert.AreEqual("isWebPurchaseAvailable", channel.Calls[0].Method);
            Assert.AreEqual("{\"offeringIdentifier\":\"default\",\"packageIdentifier\":\"$annual\"}", channel.Calls[0].ArgsJson);
            platform.HandleResult(channel.Calls[0].RequestId, true, "{\"value\":true}");
            Assert.IsTrue(await call);

            var purchase = platform.PurchasePackageOnWebAsync("default", "$annual", null);
            Assert.AreEqual("purchaseOnWeb", channel.Calls[1].Method);
            Assert.AreEqual("{\"offeringIdentifier\":\"default\",\"packageIdentifier\":\"$annual\"}", channel.Calls[1].ArgsJson);
            platform.HandleResult(channel.Calls[1].RequestId, false,
                "{\"code\":\"web_checkout_country_not_allowed\",\"message\":\"Bu ülkede kapalı.\"}");
            var error = Assert.ThrowsAsync<MonaryoException>(() => purchase);
            Assert.AreEqual(MonaryoErrorCode.WebCheckoutCountryNotAllowed, error.Code);
        }

        [Test]
        public async Task PassesCouponCodeToPlatform()
        {
            await Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
            var package = (await Monaryo.GetOfferingsAsync()).Current.Annual;
            await Monaryo.PurchaseOnWebAsync(package, "YAZ25");
            Assert.Contains("purchaseOnWeb:default/$annual?coupon=YAZ25", _platform.Calls);
        }

        [Test]
        public void NativeBridgeSendsCouponCodeAndCarriesCouponError()
        {
            var channel = new RecordingChannel();
            var platform = new NativeBridgePlatform("android", channel);
            var purchase = platform.PurchasePackageOnWebAsync("default", "$annual", " YAZ25 ");
            Assert.AreEqual("purchaseOnWeb", channel.Calls[0].Method);
            Assert.AreEqual("{\"offeringIdentifier\":\"default\",\"packageIdentifier\":\"$annual\",\"couponCode\":\" YAZ25 \"}",
                channel.Calls[0].ArgsJson);
            platform.HandleResult(channel.Calls[0].RequestId, false, "{\"code\":\"coupon_expired\",\"message\":\"Kuponun süresi dolmuş.\"}");
            var error = Assert.ThrowsAsync<MonaryoException>(() => purchase);
            Assert.AreEqual(MonaryoErrorCode.CouponExpired, error.Code);
        }
    }
}
