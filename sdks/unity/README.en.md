# Monaryo Unity SDK (`com.monaryo.unity`)

Turkish: [README.md](README.md)

The Unity package (UPM) for Monaryo subscription and entitlement management. On devices it uses Monaryo's own native
SDKs: **MonaryoSwift** (StoreKit 2) on iOS and **com.monaryo** (Google Play Billing 8.3.0) on Android.
Because there is no store in the Unity Editor, purchases are written to the Monaryo **Test Store** (sandbox); this way the paywall,
purchases, unlocking entitlements and listeners can be tried with the real server flow without leaving the Editor.

## Version compatibility

| Component | Version |
|---|---|
| Unity | 6000.3 LTS (Unity 6.3) and later. Verified version: 6000.3.26f1 |
| C# | .NET Standard 2.1, C# 9 (the Unity default); IL2CPP and Mono |
| iOS | 15.0+ (the MonaryoSwift minimum), Swift 5, StoreKit 2 |
| Android | Minimum API Level 24, compileSdk 36, Unity's Gradle (AGP 9.1.1, built-in Kotlin 2.2.10) |
| Play Billing | 8.3.0, kotlinx-coroutines 1.9.0, Jetpack Compose BOM 2025.06.01 and activity-compose 1.8.2 (native paywall / Customer Center), Tink 1.24.0 (signature verification) |
| Editor / desktop / WebGL | Monaryo API (UnityWebRequest); purchases with the Test Store or web payments (Stripe, Paddle, iyzico) |
| Dependencies | None (External Dependency Manager is not needed) |

## Installation

Package Manager > **Add package from git URL…**:

```
https://github.com/monaryo/monaryo.git?path=/sdks/unity#v1.5.0
```

or `Packages/manifest.json`:

```json
{ "dependencies": { "com.monaryo.unity": "https://github.com/monaryo/monaryo.git?path=/sdks/unity#v1.5.0" } }
```

Then, in Player Settings, **iOS > Target minimum iOS Version ≥ 15.0** and **Android > Minimum API Level ≥ 24** must be
set; otherwise the build stops with an explicit error that says how to fix it (`MonaryoBuildValidator`).
In the iOS export, the Swift version and the StoreKit link are set automatically (`MonaryoIosPostProcess`).

## Configuration

```csharp
using MonaryoSdk;

// EXAMPLE key — not real. Use your public (mpk_) key from the console.
Monaryo.Configure(new MonaryoConfiguration("mpk_example_key")
{
    AppUserId = "user_42",                 // optional; a persistent anonymous identity ($anon:<uuid>) if omitted
    // BaseUrl = "http://localhost:8080",  // optional; default https://api.monaryo.com
    AndroidConsumableProductIds = { "coins_100" }, // optional: one-time Play products to consume
    // UseTestStore = true,                // optional: the Test Store on devices too (QA builds)
    // CheckoutMode = CheckoutMode.Popup,  // optional: pay in a new window on WebGL (default Redirect)
    // SuccessUrl = "https://game.example.com/done", CancelUrl = "…", // optional: return URLs of web payments
    // EntitlementVerification = EntitlementVerificationMode.Enforced, // default Informational
    // SigningPublicKeys = { "<Ed25519 public key from the console, base64>" }, // optional embedded key
});
```

- `Configure` is called once, from the main thread. A secret key (`msk_`) is immediately **rejected** with `secret_key_not_allowed`
  and never passed to the native layer.
- Native initialization continues in the background; other calls wait for it to finish (you do not need to await the returned `Task`).

## Usage

```csharp
using MonaryoSdk;
using UnityEngine;

public sealed class Store : MonoBehaviour
{
    private void OnEnable() => Monaryo.CustomerInfoUpdated += OnCustomerInfo;
    private void OnDisable() => Monaryo.CustomerInfoUpdated -= OnCustomerInfo;

    // Called on the main thread; identical content is not reported again.
    private void OnCustomerInfo(CustomerInfo info) => premiumBadge.SetActive(info.IsEntitlementActive("premium"));

    public async void Buy()
    {
        try
        {
            var offerings = await Monaryo.GetOfferingsAsync();
            var annual = offerings.Current?.Annual;
            if (annual == null) return;
            priceLabel.text = annual.Product.PriceString;           // localized StoreKit / Play price
            var result = await Monaryo.PurchasePackageAsync(annual);
            Debug.Log("Active entitlements: " + string.Join(", ", result.CustomerInfo.ActiveEntitlements.Keys));
        }
        catch (MonaryoException error) when (error.UserCancelled)
        {
            // the user changed their mind; no error is shown
        }
        catch (MonaryoException error) when (error.Code == MonaryoErrorCode.PaymentPending)
        {
            // the payment is awaiting approval; CustomerInfoUpdated fires when it completes
        }
        catch (MonaryoException error)
        {
            Debug.LogWarning($"{error.Code}: {error.Message} (trace_id: {error.TraceId})");
        }
    }

    [SerializeField] private GameObject premiumBadge;
    [SerializeField] private UnityEngine.UI.Text priceLabel;
}
```

| Method | Description |
|---|---|
| `Monaryo.Configure(MonaryoConfiguration)` | Configures the SDK |
| `GetCustomerInfoAsync(forceRefresh = false)` | Entitlements and purchases (5 min cache; the last value if there is no network) |
| `CachedCustomerInfo` | The last known value (no network request) |
| `event CustomerInfoUpdated` | Change notification; on subscribing, the known value is delivered once immediately |
| `GetOfferingsAsync()` | Offerings with local store prices; packages that are not in the store are skipped |
| `PurchasePackageAsync(Package)` | Store purchase → Monaryo verification → finishing; a second concurrent purchase returns `purchase_in_progress` |
| `PurchasePackageAsync(Package, PurchaseOptions, CancellationToken)` | The same purchase with web payment options (mode, return URLs, language, buyer) and cancellation |
| `ResumeCheckoutAsync()` → `ResumeCheckoutResult` | Result of returning from a web payment; `null` if the user is not returning from one |
| `RestorePurchasesAsync()` / `SyncPurchasesAsync()` | Sends the valid transactions on the device to Monaryo |
| `RestorePurchasesAsync(syncWithAppStore)` (1.4.0) | Restore; when `true`, iOS calls `AppStore.sync()` first (may ask for the password) |
| `ShowInAppMessages()` (1.4.0) | Android: Play in-app messages (e.g. a declined payment); iOS (1.4.2): held-back App Store messages; never throws |
| `DeferStoreMessages()` (1.4.2) | iOS 16+: holds App Store messages back until `ShowInAppMessages()` is called; does nothing elsewhere |
| `MonaryoConfiguration.OnPurchaseIntent`, `PurchaseIntentAsync(StorePurchaseIntent)` (1.4.0) | iOS: defer a purchase started from the App Store and complete it at a suitable moment |
| `Monaryo.LogLevel` (1.4.0) | SDK log level: `None`, `Error`, `Warn` (default), `Info`, `Debug` |
| `AppAccountToken(appUserId)`, `ObfuscatedAccountId(appUserId)` (1.4.0) | Store account identifiers for observer mode (pure functions) |
| `LogInAsync(appUserId)` / `LogOutAsync()` | Switching identity (`/identify`) / a new anonymous identity |
| `GetAppUserIdAsync()` / `IsAnonymousAsync()` | The current identity |
| `SetAttributesAsync(dict)`, `SetEmailAsync`, `SetDisplayNameAsync`, `SetPhoneNumberAsync`, `SetPushTokenAsync`, `SetAdvertisingIdAsync`, `SetAttConsentStatusAsync` | Subscriber attributes (contract 3.5); `null` deletes. The reserved `$refundDataConsent` key (1.3.0) carries the consent to share data for Apple refund reviews |
| `GetWalletAsync()`, `GetWalletTransactionsAsync(currency, limit, cursor)` | Virtual currency balances and transactions (contract 3.10) |
| `SpendCurrencyAsync(currency, amount, reference, idempotencyKey)` | Spending from the wallet |
| `IsConfigured`, `PlatformName` | State: `ios`, `android` or `managed` (Editor, desktop, WebGL) |
| `GetOffersAsync(productId = null)` | The store offers in the console and the subscriber's eligibility (`StoreOffer`, contract 3.8) |
| `PurchasePackageAsync(Package, StoreOffer)` | Purchase with an offer: Apple promotional (server-signed) / win-back (iOS 18+), Google base plan offer |
| `PresentOfferCodeRedemptionAsync(StoreOffer = null)` | Offer code: the App Store code sheet on iOS; on Android and in the Editor the offer's redemption address is opened |
| `PresentPaywallAsync(offeringId = null)` → `PaywallResult` | Shows the paywall designed in the console as a native modal; `Purchased` / `Restored` / `Cancelled` / `Error` |
| `SetPaywallVariablesAsync(dict)` | Values of `{{custom.name}}` in paywall texts (1.4.0) |
| `GetFlowAsync(flowId)` → `MonaryoFlow` (1.4.2) | Downloads the published flow as `Id`, `Version`, `DocumentJson` (the document as the server sent it); also works in the Editor, on desktop and WebGL |
| `PresentFlowAsync(flowId, FlowOptions = null)` → `FlowResult` | Shows the onboarding flow full screen; `Completed` / `Dismissed` / `Error` |
| `PresentCustomerCenterAsync(CustomerCenterOptions = null)` → `CustomerCenterResult` | Ready-made subscription management screen; `Dismissed` / `Restored` / `Error` |
| `event PaywallClosed`, `event CustomerCenterClosed` | Result notification on the main thread when the screen closes |

A package comes only from the `GetOfferingsAsync()` result; the native side looks the package up again in its own list, and no product ID or
price is accepted from C#. On Apple, `Transaction.finish()` is called only after Monaryo returns `200`.
A sample paywall is in `Samples~/Paywall` (Package Manager > Samples > Import).

## In-app web checkout (1.5.0)

Sell a package through your own payment provider (Stripe, Paddle, iyzico) instead of the store and skip the store commission.
In the console turn on **Web payments → Settings → In-app web checkout** and pick the countries (an empty list means every
country).

```csharp
if (await Monaryo.IsWebPurchaseAvailableAsync(package))
{
    // Show the "Buy on the web" button
    var info = await Monaryo.PurchaseOnWebAsync(package);
    // With a coupon (1.5.0): await Monaryo.PurchaseOnWebAsync(package, "SUMMER25");
}
```

- `couponCode` (1.5.0) is optional: a coupon code defined in the console; whitespace is trimmed and an empty code is not sent. A coupon
  that cannot be applied opens no payment page and fails with a `MonaryoException` carrying a `coupon_…` code (e.g.
  `MonaryoErrorCode.CouponInvalid`, `CouponExpired`, `CouponNotApplicable`).
- The page opens inside the app (Safari view on iOS, Custom Tab on Android); once paid the up-to-date `CustomerInfo` is returned.
- Closed without paying: `purchase_cancelled`; setting off: `web_checkout_not_allowed`; storefront country not selected:
  `web_checkout_country_not_allowed`; the provider did not complete the payment: `checkout_failed`.
- Store rules differ by country (for example the App Store allows external links in the US). Choosing where to offer it is your
  responsibility.

## Web purchase link (redemption code)

A buyer who pays through a purchase link without an identity sees a single-use code and a button that opens your app on the payment result
page. The button's URL carries the code in the `monaryo_code` parameter. Pass the URL or the code to `RedeemWebPurchaseAsync`; the purchase is attached to
the current user:

```csharp
async void Redeem(string url)
{
    if (!string.IsNullOrEmpty(url) && url.Contains("monaryo_code=")) await Monaryo.RedeemWebPurchaseAsync(url);
}
Application.deepLinkActivated += Redeem;
Redeem(Application.absoluteURL); // The URL is read from here when the app was closed

// The code typed by the buyer
var info = await Monaryo.RedeemWebPurchaseAsync("ABCD-EFGH-JKMN-PQRS");
```

- The code is valid for 60 minutes; once it expires (`redemption_code_expired`) the buyer reloads the payment result page and gets a new one.
- A wrong code gives `redemption_code_invalid`, a purchase attached to another user gives `redemption_code_used`, and repeated attempts give
  `rate_limited`. A value without a code is rejected with `validation_failed` before any request is sent.
- Sending the same code again for the same user is harmless. If users sign in, call `LogInAsync` first and `RedeemWebPurchaseAsync` after it.

Details: [contract 3.16](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.en.md).

## Game wallet (virtual currency)

```csharp
var wallet = await Monaryo.GetWalletAsync();
foreach (var item in wallet.Balances) Debug.Log($"{item.Name}: {item.Balance}");

try
{
    var result = await Monaryo.SpendCurrencyAsync("gems", 50, reference: "sword_of_dawn");
    balanceLabel.text = result.Balance.ToString();          // balance after the spend
}
catch (MonaryoException error) when (error.Code == MonaryoErrorCode.InsufficientBalance)
{
    OpenGemStore();
}
catch (MonaryoException error)
{
    pendingKey = error.IdempotencyKey;                      // if the outcome is unknown, retry with the same key
}

var page = await Monaryo.GetWalletTransactionsAsync("gems", limit: 50);
if (page.NextCursor != null) page = await Monaryo.GetWalletTransactionsAsync("gems", 50, page.NextCursor);
```

- Balances are not cached; without a network an error is returned. After a purchase, call `GetWalletAsync()` again in the purchase result or in a `CustomerInfoUpdated` notification.
- `SpendCurrencyAsync` generates an `Idempotency-Key` for every call and sends the same one in automatic retries on `429`/`502`/`503`/`504` and network errors. A spend is not queued offline; the only balance to show is the server's response.
- If the outcome is unknown, repeat the same input with `MonaryoException.IdempotencyKey` and **without changing the identity** (on the server the key is bound to the subscriber identity); the spend is applied at most once.
- The amount is an integer from 1 to 1,000,000,000; invalid input is rejected with `validation_failed` without sending a request. Server codes: `insufficient_balance`, `client_spend_disabled`, `currency_not_found`, `idempotency_key_reused`, `balance_limit_exceeded`.
- `Reason` is an open set: `purchase`, `grant`, `spend`, `refund`, `adjustment`, `expire`; an unknown value is kept as is. The result of the response signature check is in the `Verification` field.

## Native paywall and Customer Center

```csharp
var result = await Monaryo.PresentPaywallAsync();          // the current offering's paywall
switch (result.Type)
{
    case PaywallResultType.Purchased:
    case PaywallResultType.Restored:
        premiumBadge.SetActive(result.CustomerInfo.IsEntitlementActive("premium"));
        break;
    case PaywallResultType.Error:
        Debug.LogWarning(result.Error.Code);                // e.g. paywall_not_available
        break;
}

await Monaryo.PresentCustomerCenterAsync(new CustomerCenterOptions { SupportEmail = "support@example.com" });
```

- On iOS, MonaryoSwift's `PaywallViewController` (full screen) and `CustomerCenterViewController` (sheet) are used; on Android,
  `Monaryo.presentPaywall` / `presentCustomerCenter` (full-screen activity). Purchases and restores are made
  inside the screen; the result also reaches the `CustomerInfoUpdated` listeners.
- As of 1.4.0 the cancel and refund flow turned on in the console (Purchase Setup → Customer center) also works on this screen: reason survey, a fitting offer, the store's screen. No extra code is needed.
- Presentation errors are not thrown; they become an `Error` result: `paywall_not_available` if there is no offering or published paywall,
  `unsupported_paywall_schema` if the schema is not supported, `presentation_unavailable` if there is no active window/Activity.
- **There is no native UI in the Unity Editor, on desktop or in WebGL**; both calls return an `Error` result that carries a
  `presentation_unavailable` error. In these environments, draw the paywall with Unity UI (`Samples~/Paywall`).

Countdown, video, carousel, plan tabs, conditional visibility and exit offer (1.4.0) are set up in the console; the app needs no code.
If the exit offer is shown, the result is returned when the second screen closes. The exit survey (1.5.0) is also set up in the
console: if the document has an `exitSurvey`, the native paywall on iOS and Android asks "why?" in a bottom sheet when closed without a
purchase and sends the `paywall_survey_response` event; the result is returned once when the survey closes. If your texts use `{{custom.name}}`, provide the
values before showing the paywall; the document's default text is used for the others. Values are plain text (at most 200
characters), kept in memory only, never sent to the server, and cleared by `LogOutAsync`:

```csharp
await Monaryo.SetPaywallVariablesAsync(new Dictionary<string, string> { { "firstName", "Ada" }, { "plan", "pro" } });
```

## Changing plans (upgrade and downgrade)

```csharp
await Monaryo.ChangeSubscriptionAsync(annual);
// Choose the mode yourself; with more than one active subscription, also name the old one:
await Monaryo.ChangeSubscriptionAsync(annual, SubscriptionReplacementMode.Deferred, oldProductId: "premium_monthly");
```

- **Google Play:** the old purchase token is found on the device automatically. The server closes the old subscription, so
  entitlements do not overlap. With a deferred change the returned `CustomerInfo` shows the old product until then. If there is
  no subscription to change you get `no_active_subscription`; with several and no old product given, `validation_failed`.
- **App Store:** the subscription group handles the change: an upgrade takes effect immediately and a downgrade at the end of
  the period; in different groups both subscriptions stay active. The replacement mode and the old product are ignored.
- **Web payments:** `unsupported_platform`; the plan is changed on the payment provider's management page.
- **Test Store:** an ordinary test purchase is made.

| Mode | What happens |
|---|---|
| `Automatic` (default) | `ChargeProratedPrice` if the price per unit of time goes up, `Deferred` if it goes down, `WithTimeProration` if the prices cannot be compared, `ChargeFullPrice` when moving to a prepaid plan. Between base plans of the same subscription the Play Console setting applies |
| `WithTimeProration` | Switches now; the remaining value is added to the new plan as time |
| `ChargeProratedPrice` | Switches now; the price difference is charged and the renewal date stays the same (upgrades only) |
| `WithoutProration` | Switches now; the new price is charged at the next renewal |
| `ChargeFullPrice` | Switches now and charges the full price; the remaining value is added as time |
| `Deferred` | The new plan starts at the end of the current period |

## Observer mode

To keep your own purchase code and use Monaryo only for recording, entitlements and reporting:

```csharp
Monaryo.Configure(new MonaryoConfiguration("mpk_…") { ObserverMode = true });

// Report a product bought with Unity IAP before you call ConfirmPendingPurchase:
await Monaryo.RecordPurchaseAsync(new RecordPurchaseRequest("com.acme.premium.annual")
{
    TransactionId = transactionId, // iOS
    PurchaseToken = purchaseToken, // Android
});
```

- The SDK does not finish, acknowledge or consume transactions, and the server leaves the Play acknowledgement to you. Play
  refunds purchases that are not acknowledged within three days.
- Finish or consume a consumable **after** `RecordPurchaseAsync` has succeeded; a finished consumable can no longer be found on the device.
- Call `SyncPurchasesAsync()` once on the first launch of this version to bring in existing subscribers.
- Purchases, plan changes and the ready-made paywall fail with `observer_mode_enabled`. `RecordPurchaseAsync` fails with
  `observer_mode_required` when the mode is off. `ObserverMode` cannot be combined with `UseTestStore`.
- There is no equivalent on platforms that use web payments: Monaryo starts and records the payment itself. `ObserverMode` is ignored
  and `RecordPurchaseAsync` fails with `unsupported_platform`.

## Placements

Choose in the console which offering and paywall each part of your app shows (for example onboarding or settings):

```csharp
var offerings = await Monaryo.GetOfferingsAsync("onboarding");
await Monaryo.PresentPaywallForPlacementAsync("onboarding");
```

The current offering is the one assigned to that placement in the console. The last successful response is stored per placement
(at most 20) and used offline; a placement without a cached response does not fall back to the general offering. Paywall events
are reported with the placement. Calls without a placement work as before.

## Onboarding flows

Shows the onboarding flow published in the console full screen (1.3.0; iOS MonaryoSwift `presentFlow`, Android `Monaryo.presentFlow`):

```csharp
var result = await Monaryo.PresentFlowAsync("onboarding", new FlowOptions
{
    OnRequestNotifications = () => RequestNotificationPermissionAsync(), // your own permission request; returns Task<bool>
});
switch (result.Type)
{
    case FlowResultType.Completed:
        Save(result.Answers);                 // goal -> [fitness]
        break;
    case FlowResultType.Error:
        Debug.LogWarning(result.Error.Code);  // e.g. flow_not_found; the game continues with its own first screen
        break;
}
```

The SDK sends the screen and answer events (`flow_viewed`, `flow_screen_viewed`, `flow_answer`, `flow_completed`, `flow_dismissed`).
When a question defines an attribute key, the server stores the answer as a subscriber attribute; no separate `SetAttributesAsync` call is needed.
The SDK never asks for notification permission: the flow's `requestNotifications` action calls `FlowOptions.OnRequestNotifications`, and without it the flow continues right away.
Component types the SDK does not know are skipped; the `showPaywall` action opens the placement's paywall.
Download and presentation errors are not thrown; they come back as an `Error` result, which is also raised through
`Monaryo.FlowClosed`. An invalid id throws `validation_failed`. **There is no native UI in the Unity Editor, on desktop or on WebGL**:
the call returns an `Error` result carrying `presentation_unavailable`. Links open in the system browser.

To draw the flow with your own Unity UI or to check that it is published before showing it, download only the document (1.4.2):

```csharp
MonaryoFlow flow = await Monaryo.GetFlowAsync("onboarding"); // flow.DocumentJson: the document as the server sent it
```

`GetFlowAsync` does not cache; it throws `MonaryoException` with `flow_not_found` when the flow is not published and `network_error` without a network.

## Amazon Appstore

Optional support for Fire tablets, Fire TV and Android builds distributed through the Amazon Appstore (Amazon Appstore SDK 3.0.9).
The default store is Google Play. Ship separate builds for Amazon and Google Play; the store is chosen in the configuration and is never
guessed from the device. **There is no Amazon Appstore on iOS or the web.** On other platforms `AndroidStore` is ignored and `RecordAmazonPurchaseAsync` fails with `unsupported_platform`.

1. Turn on Player Settings > Publishing Settings > **Custom Gradle Properties Template** and add this to `Assets/Plugins/Android/gradleTemplate.properties`. Without it nothing from Amazon enters the package:

   ```properties
   monaryoAmazon=true
   ```
2. Download `AppstoreAuthenticationKey.pem` (Amazon Developer Console > My Apps > app > Additional information > **View public key**) and put it in `Assets/StreamingAssets/`. Without the file Amazon does not start purchases and logcat shows `DATA_AUTH_KEY_LOAD_FAILURE`.
3. In the Monaryo console add the Amazon SKUs as products, link them to packages (the term SKU for subscriptions) and enter the shared key: `docs/amazon-appstore.md`.
4. Select the store in the configuration:

```csharp
await Monaryo.Configure(new MonaryoConfiguration("mpk_…") { AndroidStore = AndroidStore.Amazon });
```

Offerings, placements, purchases, restores, customer info, the paywall and the Customer Center work through the same API. What differs on Amazon:

- **Fulfillment:** `notifyFulfillment` is called only after Monaryo has verified the receipt with Amazon; `consumableProductIds` is not needed.
  A receipt that failed to send because of a temporary error is sent again at launch and every time the app comes to the foreground.
- **Pending purchases** (Amazon Kids parental approval, one-time products only): `payment_pending`. Amazon does not announce the approval; the
  entitlement opens when the app comes to the foreground again.
- **Cancellation:** Amazon does not tell a cancelled purchase from a failed one; both are `purchase_cancelled`.
- **Price:** Amazon returns only a localized price text. The numeric price and currency are filled in and sent with the purchase when they can be
  read from the text with certainty; otherwise they stay empty and the text is still shown.
- **Plan changes:** only `Automatic` (immediately) and `Deferred` (at the end of the period); other modes fail with `validation_failed`. Amazon opens this feature
  to select partners through an Amazon representative; without it the call fails with `billing_unavailable`.
- **Offers:** trials and introductory prices are applied automatically to eligible users. Buying a chosen offer and redeeming a code fail with
  `offer_not_supported`.
- **Observer mode:** the Amazon SDK and its listener belong to your app, and the `monaryoAmazon` setting is not needed. Report the receipt with
  `Monaryo.RecordAmazonPurchaseAsync(new RecordAmazonPurchaseRequest(receiptId, amazonUserId))` and call `notifyFulfillment` yourself
  after it succeeds. Restores and `syncPurchases` fail with `observer_mode_enabled` in this mode; packages come without prices.
- **Management:** Amazon gives no subscription management address. The Customer Center says the subscription is managed in the Amazon account.

Testing: install Amazon App Tester on the device, copy `amazon.sdktester.json` from the Developer Console to `/sdcard/` and turn on sandbox
mode. Only a **sandbox** app in Monaryo accepts App Tester receipts.

```bash
adb push amazon.sdktester.json /sdcard/amazon.sdktester.json
adb shell setprop debug.amazon.sandboxmode debug   # to turn it off: none
```

## Store offers

```csharp
var offers = await Monaryo.GetOffersAsync("com.acme.premium.annual");
var winBack = offers.FirstOrDefault(o => o.Kind == StoreOfferKind.WinBack && o.IsEligible);
if (winBack != null) await Monaryo.PurchasePackageAsync(annualPackage, winBack);
```

Offer codes (`StoreOfferKind.OfferCode`) are not purchased: `PresentOfferCodeRedemptionAsync(offer)` opens the App Store code
sheet on iOS (no offer needed); on Android and in the Editor/on desktop it opens the offer's `RedemptionUrl` address (or, for Google when it is missing,
`https://play.google.com/redeem?code=…`). If the offer cannot be used on this platform, `offer_not_supported` is returned; if the subscriber is not
eligible, `offer_not_eligible`. The Test Store does not support purchases with an offer (`offer_not_supported`).

## Signed responses (trusted entitlements)

The server signs `/sdk/v1/*` responses with Ed25519 (contract 3.7). `CustomerInfo.Verification` carries the result:
`Verified`, `Failed` or `NotRequested`.

| `EntitlementVerification` | Behavior |
|---|---|
| `Disabled` | No nonce is sent and no verification is done; the result is `NotRequested` |
| `Informational` (default) | The response is verified and the result is written to `Verification`; entitlements in a response that cannot be verified are still returned |
| `Enforced` | A response that cannot be verified (including error responses) becomes `signature_verification_failed` and the cache is not updated; only `429`/`5xx` responses that cannot be verified become a temporary server error, without their body being read |

If `SigningPublicKeys` is given, only those keys are trusted; otherwise the keys are fetched from `GET /sdk/v1/keys` on first
use and stored on the device (read again at most once a minute for an unknown key ID). On devices the native SDK does the
verification. Because .NET Standard 2.1 has no Ed25519, for the Editor, desktop and WebGL the package includes a small, pure C# implementation
of RFC 8032 verification (`System.Numerics.BigInteger`); desktop/WebGL production builds get the same protection.

## Provisional access while the server is unreachable

If the Monaryo server is unreachable when a purchase completes (network error or `5xx`), the SDK verifies the App Store or Google Play transaction on the
device and opens the entitlement provisionally. `purchase` does not fail, and `IsProvisional` is `true` on the entitlement: verified on the device, not yet
confirmed by the server.

```csharp
Monaryo.Configure(new MonaryoConfiguration("mpk_ornek_anahtar") { OfflinePurchaseAccess = true }); // false: off

if (info.HasProvisionalEntitlements) ShowPendingNote(); // a "your purchase is being confirmed" note
```

- **Duration:** at most 3 days; earlier if the product's access period or the store expiration is earlier. `ExpiresAt` shows that moment.
- **When the server is back** the transaction is sent automatically and the server's answer applies. If the server rejects it or the store reports a
  refund, the entitlement closes at once.
- **It does not open** on an explicit rejection (`4xx`), for a pending payment, a refund, a consumable, another user's transaction, mixed
  test/live environments, or when the product-to-entitlement map never reached the device. The map arrives signed when offerings are read.
- **Default:** on in `informational` mode, off in `enforced` mode. `enforced` trusts only entitlements signed by the server; pass `true` if you want
  provisional access. It is always off in `disabled` mode, in observer mode and in the Test Store.
- `Verification` is never `verified` while provisional access is open. For content you unlock on your own server, check the entitlement on the server: a provisional
  entitlement does not appear there.
- Restoring purchases and wallet balances are out of scope; both need a server response.
- Not available on Amazon Appstore, WebGL, desktop and in the Editor: there is no store transaction that can be verified on the device.

All rules: [contract 7.7](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.en.md).

## Apple Ads source

Writes the Apple Ads campaign that a download came from into the customer record. It runs only when you call it; the SDK never collects a token on its own.

```csharp
AppleAdsAttributionStatus status = await Monaryo.CollectAppleAdsAttributionAsync(); // Pending, Attributed, NotAttributed, Unknown
```

- Call it once on first launch. The result is usually written on the server within seconds; once it is known, Apple is not asked again for that customer.
- The customer's `$appleAds…` attributes show campaign, ad group, keyword and ad **IDs**; they can be used in audiences and in the source
  breakdown. Names require a connected Apple Ads account, which this version does not support.
- App Tracking Transparency permission is not required; if it was granted, Apple also sends the interaction date. You declare the use of this data in your App
  Privacy answers.
- iOS 14.3 or macOS 11.1 is required. If no token can be obtained the error is `apple_ads_unavailable`. outside iOS it is `unsupported_platform`.

Details: [contract 3.15](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.en.md).

## Why `Task` (and not callbacks)?

- `async`/`await` is first-class in Unity 6; when `await` is used from the main thread, the continuation also runs
  on the **main thread** thanks to `UnitySynchronizationContext`, so the UI can be updated directly with the result.
- Errors are caught with `try/catch` as a single `MonaryoException` type; the forgotten error parameters and nested
  callbacks of the callback style disappear. `catch … when (error.UserCancelled)` handles cancellation separately.
- `Task` is a standard .NET type: the core layer can be verified with `dotnet test` without Unity. Unity's `Awaitable`
  type works only inside Unity and could not be tested. Native callbacks (Swift/Kotlin threads) are converted to `Task` in the core
  with `TaskCompletionSource`; `CustomerInfoUpdated` listeners are posted to the context captured by `Configure`
  (the main thread).

## Web payments (WebGL, desktop, Editor)

In environments without an app store, packages are purchased through the payment provider you connect in the console (Stripe,
Paddle, iyzico; contract 3.11). Card details are entered only on the provider's page. Web payments are not used while the Test
Store is on (the default in the Editor); to try them in the Editor set `UseTestStore = false` and use your sandbox app's key.

```csharp
var offerings = await Monaryo.GetOfferingsAsync();
var monthly = offerings.Current?.Monthly;
priceLabel.text = monthly.Product.PriceString;              // the provider price, e.g. $9.99
// monthly.WebProduct: Provider ("stripe" | "paddle" | "iyzico"), PriceMicros, Currency, Period ("P1M"), TrialPeriod ("P7D")

try
{
    var result = await Monaryo.PurchasePackageAsync(monthly, new PurchaseOptions { Locale = "en" }, destroyCancellationToken);
    premiumBadge.SetActive(result.CustomerInfo.IsEntitlementActive("premium"));
}
catch (MonaryoException error) when (error.UserCancelled)
{
    // the user gave up, the wait was cancelled or the session expired
}
catch (MonaryoException error) when (error.Code == MonaryoErrorCode.PaymentPending)
{
    // not settled within 10 minutes; ask again later with ResumeCheckoutAsync
}
catch (MonaryoException error) when (error.Code == MonaryoErrorCode.BuyerRequired)
{
    ShowBuyerForm(error.Fields.Keys);                       // iyzico: missing fields (phone, identityNumber …)
}
```

Handle the return from a payment at startup (especially on WebGL):

```csharp
var resumed = await Monaryo.ResumeCheckoutAsync();          // null if the user is not returning from a payment
if (resumed?.Status == ResumeCheckoutStatus.Completed) Debug.Log("Purchased: " + resumed.Purchase.ProductIdentifier);
```

| Environment | Behavior |
|---|---|
| Desktop, Editor | Opens the system browser; `PurchasePackageAsync` waits by polling the server and can be cancelled with the `CancellationToken` |
| WebGL, `CheckoutMode.Redirect` (default) | Goes to the provider page in the same tab and the game unloads; on return `ResumeCheckoutAsync` gives the result |
| WebGL, `CheckoutMode.Popup` | Opens a new window, the game stays open and the result is awaited on the same page; continues with `Redirect` if the window is blocked |
| iOS, Android | Web payments are **never started**; the store's own purchase runs, `WebProduct` and the `ResumeCheckoutAsync` result are `null` |

Choose the mode with `MonaryoConfiguration.CheckoutMode` or `PurchaseOptions.CheckoutMode`. Unity delivers the click to C# after
the browser event, so some browsers may block the window. If your game runs inside an `iframe` on another site, providers do not
show their pages there; use `Popup`.

- **Allowed return URLs:** on WebGL the return URL defaults to the current page; change it with `SuccessUrl` / `CancelUrl`. The URL
  must be `https` and its origin must be in the *allowed return URLs* list in the console, otherwise `return_url_not_allowed` is
  returned (`http://localhost` is accepted in a sandbox app). On desktop, Monaryo's "you can return to the app" page opens if no
  URL is given.
- **Reaching the return URL is not proof of payment.** The SDK reads the `monaryo_checkout` parameter only to know which session to
  ask about, gets the result from the server with `GET /sdk/v1/checkouts/{id}` and removes the parameter from the address bar.
- **Double payment protection:** the open session is kept on the device (`PlayerPrefs`); a second session is not opened for the same
  payment even if the network drops or the app closes. `LogOutAsync` deletes this record.
- **Buyer details (iyzico):** `PurchaseOptions.Buyer` is only forwarded to the provider and is not stored on the device or by Monaryo.
  If details are missing, the `Fields` of the `buyer_required` error list them.
- **Coupon (1.5.0):** `new PurchaseOptions { CouponCode = "SUMMER25" }` adds the code to the checkout session request (trimmed, omitted when
  empty); a coupon that cannot be applied opens no session and fails with a `coupon_…` code.
- **Store rule:** in iOS and Android apps digital products must be sold with the store's own purchase; builds submitted to the Mac App
  Store are subject to the same rule. No setting makes the SDK start a web payment in iOS and Android players.
- **Subscription management:** the URL for cancelling a web subscription and updating the card is opened by **your server**
  (`POST /sdk/v1/subscribers/{appUserId}/management-session`, with the secret key); the game gets the URL from your server and opens it
  with `Application.OpenURL`. **Never put the secret key (`msk_`) in the game**: the contents of WebGL and desktop builds can be read
  by anyone.
- `RestorePurchasesAsync` is for store transactions and returns `store_not_available` in these environments; web purchases are on the
  server, so read the current entitlements with `GetCustomerInfoAsync(true)`.
- `CustomerInfoUpdated` fires when the payment settles. `ResumeCheckoutAsync` may return the same result again within a session; check
  `Checkout.Id` so that a one-time product is not delivered twice.

## Editor and Test Store

| Environment | Subscriber information, identity, attributes | Offerings | Purchase / restore |
|---|---|---|---|
| iOS device | MonaryoSwift | StoreKit prices | StoreKit 2 |
| Android device | com.monaryo | Play prices | Play Billing |
| Unity Editor (default) | Monaryo API | Test Store products without prices (`IsTestStoreProduct`) | Test Store: `POST /sdk/v1/test-store/purchases` |
| Editor with `UseTestStore = false`; desktop, WebGL | Monaryo API | Packages that have a web price, at the provider's price | [Web payments](#web-payments-webgl-desktop-editor); restoring returns `store_not_available` |
| Device with `UseTestStore = true` | Native SDK in Test Store mode | Test Store products without prices | Test Store (the native paywall and Customer Center work too) |

The Test Store must be turned on for the app in the console; if it is off, `test_store_disabled` is returned. Test Store transactions
are written with `store: "test"` in the sandbox environment and do not enter revenue metrics; they unlock the entitlements of the Apple/Google
product defined with the same product ID. Renewal, cancellation, billing issue, expiration and refund are simulated from the console. The product ID is
the package's Apple ID or, if there is none, the `productId` part of the Google ID; the subscription period comes from the package type (`$annual` → `P1Y`,
`$monthly` → `P1M` …).

## 1.4.0

The APIs in this section ship with 1.4.0. The behaviour of existing calls and error codes is unchanged.

### Failure reason: `FailureReason` and `StoreCode`

For store-originated purchase errors `MonaryoException` carries two more fields. `Code` values are the same; existing `catch`
blocks keep working as they are.

| Field | Content |
|---|---|
| `FailureReason` | Platform-independent reason (`PurchaseFailureReason` constants, contract 7.5); `null` when the error is not a store failure |
| `StoreCode` | The store's raw code (e.g. `SERVICE_UNAVAILABLE(2)`, `StoreKitError.networkError`); for support and debugging, `null` when unknown |

`PurchaseFailureReason` constants: `Cancelled`, `Pending`, `NetworkError`, `StoreUnavailable`, `BillingUnavailable`, `InsufficientFunds`,
`FeatureNotSupported`, `ProductNotAvailable`, `ProductAlreadyOwned`, `ProductNotOwned`, `OfferNotEligible`, `OfferInvalid`,
`NotEntitled`, `DeveloperError`, `StoreProblem`.

```csharp
catch (MonaryoException error) when (error.FailureReason == PurchaseFailureReason.BillingUnavailable)
{
    // The reason behind the same store_not_available code: ask the user to update the Play Store
    Debug.LogWarning($"{error.Code} / {error.FailureReason} / {error.StoreCode}");
}
```

On iOS and Android the native SDK fills the fields. For web payments an abandoned payment carries `cancelled`, an unsettled
one `pending` and a failed one `store_problem`; `StoreCode` is empty.

### Log level

```csharp
Monaryo.LogLevel = LogLevel.Debug; // None, Error, Warn (default), Info, Debug
```

It can be set before or after `Configure`; each level also writes the more important ones. It sets the log level of
MonaryoSwift on iOS (`os.Logger`, subsystem `com.monaryo.sdk`) and of com.monaryo on Android (Logcat, tag `Monaryo`). In the
Editor, on desktop and on WebGL the same level filters what the C# client writes to the Unity Console (`Debug.LogError` /
`LogWarning` / `Log`). Log messages never contain keys, tokens or personal data.

### Restore: `syncWithAppStore`

```csharp
await Monaryo.RestorePurchasesAsync(syncWithAppStore: true);
```

On iOS `AppStore.sync()` is called before restoring. That call may ask the user for their App Store password; use it only
when the user taps "Restore purchases" and the expected purchase is missing. If the user dismisses the password prompt,
`purchase_cancelled` is thrown. The default is `false` (the same as `RestorePurchasesAsync()`). The value is ignored on
Android, in the Editor, on desktop and on WebGL.

### Play in-app messages

```csharp
private void OnApplicationPause(bool paused)
{
    if (!paused) Monaryo.ShowInAppMessages();
}
```

When a subscription payment is declined, Play shows a banner that lets the user fix their payment method without leaving the
game; if there is nothing to show, nothing happens. If the user fixes the payment, the subscription is synced again and
`CustomerInfoUpdated` fires. The call finds the current Activity itself and **never throws** (problems are logged). It only
does work on Android with Google Play; in the Editor, on desktop, on WebGL, in Test Store and Amazon mode and before
`Configure` it does nothing. You can also call it once at startup after `Configure`.

**App Store messages (iOS 16+, 1.4.2).** StoreKit itself shows billing issue, price increase consent and win-back messages when the
app comes to the foreground. To keep a message from opening during gameplay, call `Monaryo.DeferStoreMessages()` once after
`Configure`; messages are held back and on iOS `Monaryo.ShowInAppMessages()` shows the pending ones (the `OnApplicationPause`
example above works on both platforms).

### Purchases started from the App Store (purchase intent)

When the user taps a promoted product or a win-back offer on the App Store product page, the game opens and a purchase intent
arrives (iOS 16.4+; win-back iOS 18+). The Unity package exposes this with a **"defer + event"** model:

```csharp
Monaryo.Configure(new MonaryoConfiguration("mpk_…")
{
    // Called on the main thread. When a listener is set, the purchase is deferred natively right away.
    OnPurchaseIntent = intent => pendingIntent = intent,
});

// Complete it at a suitable moment (after sign-in, after onboarding):
PurchaseResult result = await Monaryo.PurchaseIntentAsync(pendingIntent);
```

- **Without a listener** nothing changes: the native SDK's default applies and the purchase is completed immediately
  (`CustomerInfoUpdated` fires).
- **With a listener** every intent is deferred and delivered to the listener as a `StorePurchaseIntent` (`ProductIdentifier`,
  `WinBackOfferIdentifier`). `PurchaseIntentAsync(intent)` starts the purchase; results and errors are the same as
  `PurchasePackageAsync`, and a win-back offer is applied when present. A game that wants to buy immediately calls
  `PurchaseIntentAsync` directly inside the listener.
- **Why this model?** The native handler waits for the decision. If the decision were awaited from C#, the App Store purchase
  would hang while the game loop is paused, a scene is loading or the listener throws. In this model the native handler never
  waits for managed code; the moment of decision is entirely the game's.
- The intent is kept natively until a successful purchase (the same intent can be retried after a cancellation or an error)
  and is cleared when `Configure` is called again; an intent that is no longer valid returns `product_not_available`. The
  intent lives in memory: if the game is closed, the user starts the purchase from the App Store again.
- Because an intent can arrive while the game is launching, the listener is passed to `Configure` rather than exposed as an
  event.
- On Android, in the Editor, on desktop and on WebGL the listener is never called; `PurchaseIntentAsync` returns
  `unsupported_platform`. In observer mode and Test Store the native SDK does not listen for these purchases.

### Account identifier helpers (observer mode)

```csharp
string token = Monaryo.AppAccountToken("user_42");         // 573baabb-5ca4-5a23-b3a1-18d027eadd8d
string accountId = Monaryo.ObfuscatedAccountId("user_42"); // 573baabb5ca42a23f3a118d027eadd8dc9bed70e40708a1b1ed9410b00feed0e
```

They produce the values of contract 7.6: the Apple `appAccountToken` (a UUID) and the Google Play `obfuscatedAccountId` (64
hexadecimal characters), both from the SHA-256 digest of the user id. The SDK already sends them with its own purchases. In
observer mode, if your own StoreKit / Play Billing code passes the same values, purchases completed outside the game (e.g. a
payment approved later) are also attributed to the right subscriber. The functions are pure: no network call, no `Configure`
needed, the same result on every platform.

### Purchase attempt events

Monaryo collects the outcome of every purchase and restore attempt (completed, cancelled, pending, failed) for funnel and
error reports (contract 3.6.1). You do not need to write any code for this:

| Environment | Who sends the event | `store` |
|---|---|---|
| iOS / Android device | The native SDK (MonaryoSwift, com.monaryo); the C# layer sends nothing extra | `apple`, `google`, `amazon`, `test` |
| Editor (Test Store) | The C# client: purchase and restore | `test` |
| Editor, desktop, WebGL (web payments) | The C# client: purchase (including the outcome read on return or at the next launch, once per session) | `stripe`, `paddle`, `iyzico` |

- Events are written to a persistent on-device queue (at most 100 events) and sent with `POST /sdk/v1/events`. Without a
  network they are retried with the same id on the next event or the next `Configure`; the server never stores the same event
  twice. Events older than 30 days and events the server rejects permanently are dropped.
- Sending never delays a purchase and never changes its result or the thrown error.
- The `errorCode` of a failed attempt is its `FailureReason`; for a request Monaryo rejected it is the server's own code, and
  `network_error` when Monaryo could not be reached.
- Errors returned before an attempt starts (`purchase_in_progress`, an invalid URL, a package that cannot be sold) produce no
  event.
- No events are sent while `ObserverMode` is on: your own code makes the purchase.

## Error codes

All errors are of type `MonaryoException`: `Code`, `Status` (server errors only), `TraceId`, `Detail`,
`Fields`, `NativeCode` (the native code before mapping), `UserCancelled`, `IsRetryable`. The codes are `MonaryoErrorCode`
constants. Store-originated errors also carry `FailureReason` and `StoreCode`
([1.4.0](#failure-reason-failurereason-and-storecode)).

Server codes (exactly as in the contract): `invalid_api_key`, `public_key_not_allowed`,
`validation_failed`, `subscriber_not_found`, `store_verification_failed`, `store_not_configured`, `store_unavailable`,
`product_not_configured`, `environment_mismatch`, `rate_limited`, `transaction_not_found`, `entitlement_not_found`,
`store_action_unsupported`, `subscription_not_active`, `approval_required`, `test_store_disabled`, `invalid_nonce`,
`offer_not_found`, `offer_not_eligible`, `insufficient_balance`, `idempotency_key_reused`, `client_spend_disabled`,
`currency_not_found`, `balance_limit_exceeded`, `redemption_code_invalid`,
`redemption_code_expired`, `redemption_code_used`, `return_url_not_allowed`, `buyer_required`, `already_subscribed`,
`web_payments_not_configured`, `checkout_not_found`,
`checkout_in_progress`, `checkout_rejected`, `secret_key_only`, `no_web_subscription`.

| Code | Meaning | Unified native codes |
|---|---|---|
| `purchase_cancelled` | The user cancelled the purchase, gave up the web payment, or the payment session expired | Swift/Kotlin `purchase_cancelled` |
| `payment_pending` | The payment is awaiting approval, or a web payment was not settled within 10 minutes | Swift `payment_pending`, Kotlin `purchase_pending` |
| `purchase_in_progress` | Another purchase is in progress | — |
| `product_not_available` | The package/product is not in the store | Swift/Kotlin `product_not_available` |
| `product_already_owned` | The product is already owned (Android) | Kotlin `product_already_owned` |
| `store_error` | Store error or a failed web payment | Swift `store_error`, Kotlin `store_problem` |
| `store_not_available` | No store / Billing is unavailable | Kotlin `billing_unavailable`; a package without a web price in the Editor, on desktop and on WebGL |
| `network_error` | Network error / timeout | Swift/Kotlin `network_error`, `timeout` |
| `unexpected_response` | The response could not be parsed | Swift `decoding_failed`, Kotlin `invalid_response`, `http_error` |
| `configuration_error` | Invalid configuration | Swift `invalid_configuration` |
| `secret_key_not_allowed` | An `msk_` key was given | — |
| `invalid_app_user_id` | The `appUserId` format is invalid | Swift/Kotlin `invalid_app_user_id` |
| `not_configured` | `Configure` was not called | — |
| `native_module_unavailable` | The native plugin was not included in the build | — |
| `unsupported_platform` | The operation does not exist on this platform (e.g. ATT on Android) | — |
| `observer_mode_enabled` | The SDK is in observer mode; buy with your own code and report it | — |
| `observer_mode_required` | Recording a purchase works only in observer mode | — |
| `no_active_subscription` | Android: there is no active subscription to change | — |
| `signature_verification_failed` | The response signature could not be verified (`Enforced`) | Same code in Swift/Kotlin |
| `offer_not_supported` | The offer cannot be used on this platform / in this way | Same code in Swift/Kotlin |
| `flow_not_found` | The flow is not published or does not exist (`Error` result of `PresentFlowAsync`) | Server, Swift, Kotlin: same code |
| `presentation_unavailable` | The native screen could not be shown (no window/Activity, Editor/desktop) | Same code in Swift |
| `paywall_not_available` | No offering or published paywall | Swift `paywall_unavailable`, Kotlin `paywall_not_available` |
| `paywall_no_packages` | The paywall has no package that can be purchased | Same code in Kotlin |
| `unsupported_paywall_schema` | The paywall schema version is not supported | Same code in Swift/Kotlin |
| `invalid_paywall` | The paywall document is malformed | Same code in Swift/Kotlin |
| `unknown_error` | An error that could not be classified | Kotlin `unknown_error` |

A new server code that is not in the contract is generalized to `unexpected_response` (`rate_limited` for 429); the raw code
stays in `NativeCode`.

## Privacy manifest (iOS)

Unity merges the package's `Plugins/iOS/MonaryoSwift/PrivacyInfo.xcprivacy` file into the `UnityFramework/PrivacyInfo.xcprivacy` manifest of the
exported Xcode project. The declared data types and the optional attributes you need to add
are in the table in the [MonaryoSwift README](https://github.com/monaryo/monaryo/blob/main/sdks/swift/README.en.md#privacy-manifest).

## Architecture

```
Runtime/Core/     Unity-free C# core: Monaryo (static facade), MonaryoClient, models, JSON, validation,
                  error codes, bridge protocol (NativeBridgePlatform) the Editor/desktop/WebGL client
                  (ManagedPlatform), web payments (CheckoutController) and purchase attempt events
                  (PurchaseAttemptEvents)
Runtime/Unity/    Unity integration: platform selection, UnityWebRequest, PlayerPrefs, iOS (DllImport) and
                  Android (AndroidJavaProxy) channels
Plugins/iOS/      MonaryoUnity (Swift @_cdecl bridge) + MonaryoSwift mirror
Plugins/WebGL/    MonaryoBrowser.jslib: browser surface of web payments
Plugins/Android/  MonaryoBridge.androidlib: Kotlin bridge + com.monaryo mirror (vendor/kotlin), its own build.gradle
Editor/           Build validation and the iOS Xcode post-process step
Tests/Editor/     NUnit tests (shared by the Unity Test Framework and dotnet)
Tools~/           Mirror script and dotnet test projects (not imported by Unity)
```

**Why is there no External Dependency Manager?** The Android bridge enters Unity's own Gradle build as an `.androidlib` module
and resolves its dependencies (Play Billing, coroutines, Compose) from Maven in its own `build.gradle` file.
There is no external pod on iOS; the MonaryoSwift sources are compiled in the UnityFramework target. Adding EDM4U would only
bring an extra package and resolution step.

## Development

```sh
# Mirror the native SDK sources (sdks/swift, sdks/android) / verify with SHA-256 that they are identical
node "Tools~/sync-native-sources.mjs"
node "Tools~/sync-native-sources.mjs" --check

# Unity-free core: build (netstandard2.1, C# 9) and NUnit tests
dotnet test "Tools~/CoreTests/Tests/Monaryo.Core.Tests.csproj"
```

Release history: [CHANGELOG.en.md](CHANGELOG.en.md).

Tests inside Unity: add `"testables": ["com.monaryo.unity"]` to the test project's `Packages/manifest.json` file
and run them with Test Runner > EditMode or with `Unity -batchmode -runTests -testPlatform EditMode`.
