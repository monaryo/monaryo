# Monaryo Android SDK

Turkish: [README.md](README.md)

`com.monaryo:monaryo-android` is the Android (Kotlin) client for Monaryo subscriptions and in-app purchases.
It runs on Google Play Billing Library 8, has purchases verified by the Monaryo server and exposes the user's entitlements.

- Minimum Android version: API 24 (Android 7.0)
- Play Billing Library: 8.3.0
- Kotlin coroutines and `Flow`
- Jetpack Compose for the native paywall and the Customer Center (BOM 2025.06.01: ui/foundation 1.8.3, material3 1.3.2) and `androidx.activity:activity-compose` 1.8.2
- Google Tink `com.google.crypto.tink:tink-android` 1.24.0 for signed response verification (Ed25519)
- Release history: [CHANGELOG.en.md](CHANGELOG.en.md)

## Installation (Gradle)

Make sure the `google()` and `mavenCentral()` repositories are declared in `settings.gradle.kts`, then add the dependency to the app module:

```kotlin
dependencies {
    implementation("com.monaryo:monaryo-android:1.5.0")
}
```

The SDK brings the `INTERNET` permission and Play Billing's `BILLING` permission in its own manifest; no additional permission is needed.

## Configuration

Configure once in `Application.onCreate`. Only a **public key** (`mpk_`) can be used; if a secret key (`msk_`) is given, `MonaryoException` (`invalid_api_key`) is thrown.

```kotlin
class App : Application() {
    override fun onCreate() {
        super.onCreate()
        Monaryo.configure(
            context = this,
            apiKey = "mpk_live_xxxxxxxx",
            appUserId = null,                       // if omitted, a persistent anonymous identity ($anon:<uuid>) is used
            baseUrl = null,                         // default https://api.monaryo.com; locally "http://10.0.2.2:8080"
            consumableProductIds = setOf("coins_100"), // one-time products to consume after purchase
            entitlementVerification = EntitlementVerificationMode.INFORMATIONAL, // DISABLED | INFORMATIONAL | ENFORCED
            signingPublicKeys = emptyList(),        // optional embedded Ed25519 public keys (base64)
            useTestStore = false,                   // true: purchases go to the Test Store and Play is not called
        )
    }
}
```

After that, the instance is available everywhere as `Monaryo.shared`.

> If you use an `http://` address in local development, you must allow cleartext traffic in your app's network security configuration.

## Usage

### Entitlements (CustomerInfo)

```kotlin
lifecycleScope.launch {
    val info = Monaryo.shared.getCustomerInfo()
    if (info.isEntitlementActive("premium")) showPremium()
}
```

- The last successful response is stored on the device and returned without a network request for **5 minutes**. `getCustomerInfo(forceRefresh = true)` bypasses the cache.
- If there is no network or the server is temporarily not responding (network error, `429`, `5xx`), the last cached value is returned.

To listen for changes:

```kotlin
lifecycleScope.launch {
    Monaryo.shared.customerInfoFlow.filterNotNull().collect { info ->
        premiumBadge.isVisible = info.isEntitlementActive("premium")
    }
}
```

### Offerings and prices

```kotlin
val offerings = Monaryo.shared.getOfferings()
val annual = offerings.current?.annual            // the $annual package
annual?.let { priceLabel.text = it.formattedPrice } // localized price from Play
```

- For subscriptions, the Google product ID in Monaryo has the form `productId:basePlanId` (e.g. `premium_annual:annual-base`). The SDK finds the corresponding base plan and fills in the `Package.productDetails`, `basePlanId`, `offerToken`, `formattedPrice`, `priceMicros`, `currencyCode` and `billingPeriod` fields.
- Default offer: among the base plan offers that Play presents to the subscriber (those they are eligible for), the offer with the **longest free trial** is selected first, otherwise the one with the **lowest introductory price**, otherwise the base plan itself. The selected offer is exposed as `Package.offerId`, its trial length as `freeTrialPeriod` (ISO 8601, e.g. `P7D`) and its paid introductory phase as `introductoryPrice`; the same `offerToken` is used for the purchase. Offers tagged `monaryo-ignore-offer` in Play Console are not selected by default (e.g. developer offers meant to be used only with `purchase(activity, package, offer)`).
- For one-time products only `productId` is used.
- Packages that cannot be found in Play are not included in the list.

- The request carries the device region (`country`, e.g. `TR`) and the app version (`appVersion`, `versionName`) for experiment audiences.
- The last successful response (with the paywall document) is stored on the device; if there is no network or the server is temporarily not responding, the stored response is used.
- If a paywall has been published for the offering in the console, `Offering.paywall` is set (`id`, `version`, `experimentId`, `variant`, `document`); if the subscriber is assigned to an experiment, `Offerings.experiment` is returned. Without these fields the behavior is the same as before.

### Native paywall (Jetpack Compose)

```kotlin
@Composable
fun PremiumScreen(offering: Offering, onClose: () -> Unit) {
    Paywall(
        offering = offering,
        onPurchaseCompleted = { result -> if (result.customerInfo.isEntitlementActive("premium")) onClose() },
        onRestoreCompleted = { info -> if (info.isEntitlementActive("premium")) onClose() },
        onDismiss = onClose,
        onError = { e -> Log.w("Paywall", "Paywall: ${e.code}") },
    )
}
```

- The paywall must be drawn inside an `Activity`; the CTA runs the `Monaryo.purchase` flow and "Restore purchases" runs `restorePurchases`. The Terms and Privacy links open in the system browser.
- Back button: if `onDismiss` is given, the system back button/gesture is the same as the close button (`paywall_close` event + `onDismiss`). If `onDismiss` is not given, the back button is left to the app's navigation (`paywall_close` is still sent when the paywall is removed). While a purchase or restore is in progress, the back button is ignored.
- The price, period, monthly equivalent, trial length and product name are localized from Play `ProductDetails` and placed into the `{{price}}`, `{{period}}`, `{{pricePerMonth}}`, `{{trialDays}}` and `{{productName}}` placeholders. The trial length is read from the zero-price phase of the package's selected **offer**; if the selected package has a free trial, the CTA uses the `trialTextKey` text and the purchase is made with the same offer token.
- Locale: the device's full tag (`pt-BR`) → language (`pt`) → `defaultLocale`; a missing key is taken from `defaultLocale`. `ar`, `fa`, `he`, `ur`, `ps`, `sd`, `yi`, `dv` and `ug` are drawn right to left. The light/dark palette follows the device theme.
- Events (`POST /sdk/v1/events`): `paywall_impression` on appearance, `paywall_close` when closed without a purchase, `purchase_started` on the CTA. Events go into a persistent queue on the device (at most 100) and are sent again with the same `id` when the network returns.
- If the paywall cannot be drawn, nothing is drawn and `onError` is called: the offering has no paywall (`paywall_not_available`), the document has a schema version the SDK does not know (`MonaryoException.UnsupportedPaywallSchema`, `unsupported_paywall_schema`), the document is malformed (`invalid_paywall`) or none of the packages exist in Play (`paywall_no_packages`). Individual packages that cannot be found in Play are skipped.
- Accessibility: texts use `sp` and follow the system font size; package options are announced to the screen reader as radio buttons with their selected state; images without an `altKey` are treated as decorative.
- Countdown, video, carousel and plan tabs (1.4.0): a duration timer starts on the first view, is stored on the device and never restarts after it ends; if the document asks for it, packages, purchases and events move to another offering. Muted video starts by itself; video with sound, disabled system animations and Data Saver wait for a tap. The carousel stops advancing by itself once the user touches it, and never does so while animations are disabled or TalkBack is on. Video uses the system `MediaPlayer`.
- Visibility conditions (1.4.0): components can be hidden by trial, package, tab, platform (`android`), language, country (the one sent in the offerings request), countdown and custom variables. Unknown components are skipped and unknown conditions count as not met.
- Exit offer (1.4.0): if one is set in the console, closing without a purchase (button or back) replaces the paywall in place with a second screen; `onDismiss` is called when that screen closes. The frequency limit is kept on the device and events of the second screen carry `exitOffer: true`. It is not shown after a purchase or a restore that unlocks an entitlement.
- Exit survey (1.5.0): when the document has an `exitSurvey`, closing without a purchase (after the exit offer also closes without a purchase, if there is one) asks "why?" in a bottom sheet (`ModalBottomSheet`). Frequency (`session`: once since the app started; `days`: once per that many days on this device, stored by paywall id) and `sampleRate` (percentage of eligible closes, rolled on each close) are applied on the device. The chosen answer is sent as a `paywall_survey_response` event (`surveyOption` = the option id, with the main paywall's fields); "Skip", tapping outside or back sends nothing. `onDismiss` is called once after the survey closes. The question and options come from the document, "Skip" from the SDK's 30 languages; options are buttons, focus moves to the question, and the sheet mirrors in right-to-left languages. `presentPaywall` behaves the same.

Provide the values of `{{custom.name}}` placeholders before showing the paywall; the document's default text is used for the others. Values are plain text (at most 200 characters), kept in memory only, never sent to the server, and cleared by `logOut()`:

```kotlin
Monaryo.shared.setPaywallVariables(mapOf("firstName" to "Ada", "plan" to "pro"))
```

If you draw your own sales screen, report the paywall events yourself (no event is created if the offering has no paywall):

```kotlin
Monaryo.shared.trackPaywallEvent(PaywallEventType.PAYWALL_IMPRESSION, offering)
Monaryo.shared.trackPaywallEvent(PaywallEventType.PURCHASE_STARTED, offering, packageId = annual.identifier)
Monaryo.shared.trackPaywallEvent(PaywallEventType.PAYWALL_CLOSE, offering)
```

### Purchasing

```kotlin
try {
    val result = Monaryo.shared.purchase(activity, annual)
    if (result.customerInfo.isEntitlementActive("premium")) showPremium()
} catch (e: MonaryoException.PurchaseCancelled) {
    // the user changed their mind
} catch (e: MonaryoException.PurchasePending) {
    // payment pending; when it completes the SDK reports it automatically and customerInfoFlow is updated
} catch (e: MonaryoException) {
    Log.w("Paywall", "Purchase failed: ${e.code} (trace ${e.traceId})")
}
```

Flow:
1. The Play purchase screen opens.
2. On success, the transaction is sent to Monaryo through `POST /sdk/v1/purchases` (`isSubscription` is set according to the package type).
3. **Acknowledgement is done on the Monaryo server**; the SDK does not acknowledge on the client.
4. One-time products in `consumableProductIds` are consumed with `consumeAsync` **after** Monaryo returns `200`.

Transactions completed outside the flow while the app is open (for example pending payments) and unacknowledged transactions left over from a previous session are reported to Monaryo automatically.

- **Rescan on foreground:** every time the app comes to the foreground (at most once a minute) Play purchases are queried again
  with `queryPurchasesAsync`, so a payment completed or a promo code redeemed while the app was in the background is reported
  without restarting the app.
- **Pending payments:** enabled for one-time products and for prepaid subscription plans. You get `purchase_pending` until the
  payment completes; the entitlement is granted once it does.
- **Unreported purchases:** a purchase that could not be sent to Monaryo because of a network or server error is stored on the
  device (at most 50 entries, 30 days) and sent again at the next launch or foreground; it is removed once the server accepts or
  permanently rejects it.
- **Purchase events:** the SDK itself reports the outcome of every purchase and restore attempt (`purchase_completed`,
  `purchase_cancelled`, `purchase_pending`, `purchase_failed`, `restore_completed`, `restore_failed`); there is nothing for you to
  call. The events share the paywall event queue, are kept while offline and never affect the purchase result. They are not sent
  in observer mode.

### In-app messages (Play)

```kotlin
override fun onResume() {
    super.onResume()
    Monaryo.shared.showInAppMessages(this)
}
```

When a subscription payment is declined, Play shows the user a message that lets them fix the payment method without leaving the
app. If there is nothing to show, nothing happens. If the user fixes the payment, the subscription is reported to Monaryo again and
`customerInfoFlow` is updated. The method never throws; it does nothing in Test Store and Amazon mode.

### Restoring purchases

```kotlin
val info = Monaryo.shared.restorePurchases()
```

All valid subscription and one-time transactions on the device are sent to Monaryo one by one and the final `CustomerInfo` is returned. In Test Store mode, `CustomerInfo` is force-refreshed from the server.

### Changing plans (upgrade and downgrade)

```kotlin
Monaryo.shared.changeSubscription(activity, annual)
// Choose the mode yourself; with more than one active subscription, also name the old one:
Monaryo.shared.changeSubscription(activity, annual, SubscriptionReplacementMode.DEFERRED, oldProductId = "premium_monthly")
```

- **Google Play:** the old purchase token is found on the device automatically. The server closes the old subscription, so
  entitlements do not overlap. With a deferred change the returned `CustomerInfo` shows the old product until then. If there is
  no subscription to change you get `no_active_subscription`; with several and no old product given, `validation_failed`.
- **Test Store:** an ordinary test purchase is made.

| Mode | What happens |
|---|---|
| `AUTOMATIC` (default) | `CHARGE_PRORATED_PRICE` if the price per unit of time goes up, `DEFERRED` if it goes down, `WITH_TIME_PRORATION` if the prices cannot be compared, `CHARGE_FULL_PRICE` when moving to a prepaid plan. Between base plans of the same subscription the Play Console setting applies |
| `WITH_TIME_PRORATION` | Switches now; the remaining value is added to the new plan as time |
| `CHARGE_PRORATED_PRICE` | Switches now; the price difference is charged and the renewal date stays the same (upgrades only) |
| `WITHOUT_PRORATION` | Switches now; the new price is charged at the next renewal |
| `CHARGE_FULL_PRICE` | Switches now and charges the full price; the remaining value is added as time |
| `DEFERRED` | The new plan starts at the end of the current period |

### Observer mode

To keep your own purchase code and use Monaryo only for recording, entitlements and reporting:

```kotlin
Monaryo.configure(this, apiKey = "mpk_…", observerMode = true)

// In PurchasesUpdatedListener; acknowledging and consuming stay with you.
Monaryo.shared.recordPurchase(purchase, presentedOfferingId = "default")
```

- The SDK does not finish, acknowledge or consume transactions, and the server leaves the Play acknowledgement to you. Play
  refunds purchases that are not acknowledged within three days.
- Finish or consume a consumable **after** `recordPurchase` has succeeded; a finished consumable can no longer be found on the device.
- If `recordPurchase` fails with a network or server error, the SDK stores the record and sends it again by itself at the next
  launch or foreground; having acknowledged the purchase in the meantime does not prevent the report.
- Call `syncPurchases()` once on the first launch of this version to bring in existing subscribers.
- Purchases, plan changes and the ready-made paywall fail with `observer_mode_enabled`. `recordPurchase` fails with
  `observer_mode_required` when the mode is off. `observerMode` cannot be combined with `useTestStore`.

### Placements

Choose in the console which offering and paywall each part of your app shows (for example onboarding or settings):

```kotlin
val offerings = Monaryo.shared.getOfferings("onboarding")

PlacementPaywall(placement = "onboarding", onDismiss = onClose) // Compose
Monaryo.shared.presentPaywallForPlacement(activity, "onboarding") // modal
```

The current offering is the one assigned to that placement in the console. The last successful response is stored per placement
(at most 20) and used offline; a placement without a cached response does not fall back to the general offering. Paywall events
are reported with the placement. Calls without a placement work as before.

### Onboarding flows

Shows the onboarding flow published in the console (`contracts/flow-v1.json`) full screen (1.3.0):

```kotlin
Monaryo.shared.presentFlow(
    activity,
    "onboarding",
    FlowOptions(onRequestNotifications = { activity, completion ->
        // The app asks for the permission (e.g. POST_NOTIFICATIONS) and reports the outcome.
        requestNotificationPermission(activity) { granted -> completion.complete(granted) }
    }),
) { result ->
    when (result) {
        is FlowPresentationResult.Finished ->
            if (result.result.status == FlowStatus.COMPLETED) save(result.result.answers) // {goal=[fitness]}
        is FlowPresentationResult.Error -> Log.w("Monaryo", result.error.code) // the app continues with its own first screen
    }
}

// To draw it inside a Jetpack Compose tree:
val flow = Monaryo.shared.getFlow("onboarding")
Flow(flow = flow, onFinish = { result -> onboarded = true })
// 1.4.2: flow.documentJson gives the document as the server sent it, as JSON text, for your own view.
```

The SDK sends the screen and answer events (`flow_viewed`, `flow_screen_viewed`, `flow_answer`, `flow_completed`, `flow_dismissed`).
When a question defines an attribute key, the server stores the answer as a subscriber attribute; no separate `setAttributes` call is needed.
The SDK never asks for notification permission: the flow's `requestNotifications` action calls `FlowOptions.onRequestNotifications`, and without it the flow continues right away.
Component types the SDK does not know are skipped; the `showPaywall` action opens the placement's paywall.
The `presentFlow` listener is called once on the main thread; when the flow cannot be downloaded or opened it receives `Error`
(e.g. `flow_not_found`). `getFlow` throws the same errors as `MonaryoException`. Without `onOpenUrl`, links open in the system browser.

### Signed responses (trusted entitlements)

Monaryo signs `/sdk/v1/*` responses with Ed25519 (contract 3.7). The SDK adds a random `X-Monaryo-Nonce` to every request and verifies the response signature:

```kotlin
val info = Monaryo.shared.getCustomerInfo()
when (info.verification) {
    VerificationResult.VERIFIED -> Unit                  // the response came from Monaryo unmodified
    VerificationResult.FAILED -> Log.w("Monaryo", "the signature could not be verified")
    VerificationResult.NOT_REQUESTED -> Unit             // verification is off or an old cache entry
}
```

- `INFORMATIONAL` (default): the result is written to the `CustomerInfo.verification` field and entitlements are still returned.
- `ENFORCED`: on an untrusted response (including offerings) `MonaryoException` (`signature_verification_failed`) is thrown and the cache is not updated. Only `429`/`5xx` responses that cannot be verified (e.g. a proxy's `502`) become a temporary server error, without their body being read.
- `DISABLED`: no nonce is sent and no verification is done.
- Key: if `signingPublicKeys` is given, only those keys are used. Otherwise `GET /sdk/v1/keys` is read when first needed and stored on the device; if the key ID in a response is unknown (key rotation), the endpoint is read again (at most once a minute for the same ID).
- If the device clock differs from the signature time by more than 5 minutes, the response is considered untrusted. A value returned from the cache carries the result from the moment it was stored.
- Ed25519 verification uses Google Tink: the platform's Conscrypt implementation on API 33+ devices, and Tink's pure Java implementation on older ones.

### Provisional access while the server is unreachable

If the Monaryo server is unreachable when a purchase completes (network error or `5xx`), the SDK verifies the Google Play transaction on the
device and opens the entitlement provisionally. `purchase` does not fail, and `isProvisional` is `true` on the entitlement: verified on the device, not yet
confirmed by the server.

```kotlin
Monaryo.configure(context = this, apiKey = "mpk_live_xxxxxxxx", offlinePurchaseAccess = true) // false: off

if (info.hasProvisionalEntitlements) showPendingNote() // a "your purchase is being confirmed" note
```

- **Duration:** at most 3 days; earlier if the product's access period or the store expiration is earlier. `expiresAt` shows that moment.
- **When the server is back** the transaction is sent automatically and the server's answer applies. If the server rejects it or the store reports a
  refund, the entitlement closes at once.
- **It does not open** on an explicit rejection (`4xx`), for a pending payment, a refund, a consumable, another user's transaction, mixed
  test/live environments, or when the product-to-entitlement map never reached the device. The map arrives signed when offerings are read.
- **Default:** on in `informational` mode, off in `enforced` mode. `enforced` trusts only entitlements signed by the server; pass `true` if you want
  provisional access. It is always off in `disabled` mode, in observer mode and in the Test Store.
- `verification` is never `verified` while provisional access is open. For content you unlock on your own server, check the entitlement on the server: a provisional
  entitlement does not appear there.
- Restoring purchases and wallet balances are out of scope; both need a server response.
- **Not available on Amazon Appstore:** only Amazon's server service can verify a receipt. The receipt is stored and sent when the server is back.
- The device cannot recognize Play license tests, so a debug build with a production key does not open provisional access.

All rules: [contract 7.7](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.en.md).

### Offers (promo codes and developer offers)

```kotlin
val offers = Monaryo.shared.getOffers(productId = "premium_annual")   // GET /sdk/v1/offers
val developerOffer = offers.firstOrNull { it.kind == OfferKind.DEVELOPER_OFFER && it.isEligible }
if (developerOffer != null) Monaryo.shared.purchase(activity, annual, developerOffer)

val code = offers.firstOrNull { it.kind == OfferKind.OFFER_CODE && it.isEligible }
if (code != null) Monaryo.shared.redeemOfferCode(activity, code)    // the Play code redemption page opens
```

- `developer_offer`: purchased with the token of the Play offer in the package's base plan where `offerId == offerIdentifier`. If Play does not return the offer (the subscriber is not eligible), `offer_not_eligible`.
- `offer_code`: not a purchase; `redemptionUrl` (or, if there is none, `https://play.google.com/redeem?code=<code>`) is opened with `Intent.ACTION_VIEW`. When the purchase completes, the SDK reports it automatically.
- Apple kinds (`promotional`, `win_back`) cannot be used on Android: `offer_not_supported`.

### Test Store

With `configure(..., useTestStore = true)`, Play Billing is never called (the Test Store must be turned on in the console):

```kotlin
val annual = Monaryo.shared.getOfferings().current?.annual!!   // isTestStoreProduct == true, no price
val result = Monaryo.shared.purchase(activity, annual)          // POST /sdk/v1/test-store/purchases
result.isTestStore                                              // true; result.transactionId = "test_…"
```

- Packages have no price: `formattedPrice` is empty, `priceMicros` is 0 and `currencyCode` is empty; `storeProductDetails` and `PurchaseResult.storePurchase` are `null` (accessing `productDetails` / `purchase` throws `IllegalStateException`).
- The product ID is the part of the Google ID before `:` or, if there is none, the Apple ID. The period is sent based on the predefined package ID (`$annual` → `P1Y`, `$monthly` → `P1M` …).
- States such as renewal, cancellation and refund are simulated from the console; the SDK reads the new state with `getCustomerInfo()`.

### Customer Center (Jetpack Compose)

```kotlin
@Composable
fun AccountScreen(onClose: () -> Unit) {
    CustomerCenter(
        options = CustomerCenterOptions(supportEmail = "support@acme.com"),
        onDismiss = onClose,
    )
}
```

- Active subscriptions and entitlements (status, renewal/expiry date in the device locale, store, Sandbox/Test badge), an empty state if there is no active subscription, and loading and error (try again) states.
- Actions: **Manage subscription** (`https://play.google.com/store/account/subscriptions?sku=<product>&package=<package>`; `managementUrl` for stores other than Play), **Restore purchases** (with a result message), **Contact support** (`supportEmail` → a `mailto:` with the `appUserId` in the subject line; otherwise `supportUrl`; hidden if neither is given). **Request a refund** is shown only when the refund flow is turned on in the console.
- **Cancel and refund flow** (1.4.0): when turned on in the console (Purchase Setup → Customer center), **Cancel subscription** and **Request a refund** show an optional reason survey, an offer that fits the reason and the store's screen. The customer can go straight to the store at every step; if the settings cannot be read within 3 seconds the store opens without waiting. Cancelling is completed on the Play subscriptions page and refunds on Google's refund page.
- Texts are available in 30 languages (tr, en, de, fr, es, pt, it, ar, ru, ja, he, nl, pl, uk, ro, cs, hu, el, bg, sv, da, nb, fi, zh, ko, hi, id, vi, th, az). The device language is used, the region is dropped (`pt-BR` → `pt`) and unlisted languages fall back to English; change them with `localeOverride` and `strings` (key → text). In Arabic and Hebrew the screen is laid out right to left. The light/dark theme follows the device; rows are read to the screen reader as a single unit.

### Modal presentation (React Native, Capacitor and Unity bridges)

From screens that do not use Compose, or from bridges, the paywall and the Customer Center can be opened as a full-screen modal:

```kotlin
Monaryo.shared.presentPaywall(activity, offering = null) { result ->   // null: the current offering
    when (result) {
        is PresentationResult.Purchased -> unlock(result.customerInfo)
        is PresentationResult.Restored -> refresh(result.customerInfo)
        PresentationResult.Cancelled -> Unit
        is PresentationResult.Error -> Log.w("Monaryo", result.error.code)
    }
}
Monaryo.shared.presentCustomerCenter(activity, CustomerCenterOptions(supportUrl = "https://acme.com/support"))
```

The listener is called once on the main thread. A purchase error is shown while the paywall is open (the user can try again); if the paywall cannot be drawn, `Error` is returned. When the Customer Center closes, `Restored` is returned if a restore was made on the screen, otherwise `Cancelled`.

### Identity

```kotlin
val result = Monaryo.shared.logIn("user_42")  // anonymous purchases move to the new identity
result.created                                 // true if a new subscriber was created

Monaryo.shared.logOut()                        // generates a new anonymous identity and deletes the previous cache
```

`appUserId` must be 1–128 characters long and contain only `A-Z a-z 0-9 . _ : @ -`.

### In-app web checkout (1.5.0)

Sell a package through your own payment provider (Stripe, Paddle, iyzico) instead of the store and skip the store commission.
In the console turn on **Web payments → Settings → In-app web checkout** and pick the countries (an empty list means every
country).

```kotlin
if (Monaryo.shared.isWebPurchaseAvailable(pkg)) {
    // Show the "Buy on the web" button
    val info = Monaryo.shared.purchaseOnWeb(activity, pkg)
    // With a coupon set up in the console (1.5.0): Monaryo.shared.purchaseOnWeb(activity, pkg, couponCode = "SUMMER25")
}
```

- Coupon (`couponCode`, optional): whitespace is trimmed, case is kept, and an empty code is not sent. The provider applies the
  discount. A coupon that cannot be applied fails before the payment page opens, as a `MonaryoException` with the server's code:
  `coupon_invalid`, `coupon_expired`, `coupon_limit_reached`, `coupon_customer_limit`, `coupon_not_applicable`,
  `coupon_currency_mismatch`, `coupon_amount_too_high`, `coupon_provider_unsupported` (iyzico subscriptions),
  `coupon_duration_unsupported`, `coupon_trial_unsupported`, `coupon_provider_permission` (constants `MonaryoException.COUPON_…`).
- The page opens inside the app (Safari view on iOS, Custom Tab on Android); once paid the up-to-date `CustomerInfo` is returned.
- Closed without paying: `purchase_cancelled`; setting off: `web_checkout_not_allowed`; storefront country not selected:
  `web_checkout_country_not_allowed`; the provider did not complete the payment: `checkout_failed`.
- Store rules differ by country (for example the App Store allows external links in the US). Choosing where to offer it is your
  responsibility.

### Web purchase link (redemption code)

A buyer who pays through a purchase link without an identity sees a single-use code and a button that opens your app on the payment result
page. The button's URL carries the code in the `monaryo_code` parameter. Pass the URL or the code to `redeemWebPurchase`; the purchase is attached to
the current user:

```kotlin
// The URL that opens the app (Activity.onCreate / onNewIntent)
intent.dataString?.takeIf { "monaryo_code=" in it }?.let { url ->
    lifecycleScope.launch { Monaryo.shared.redeemWebPurchase(url) }
}

// The code typed by the buyer
val info = Monaryo.shared.redeemWebPurchase("ABCD-EFGH-JKMN-PQRS")
```

- The code is valid for 60 minutes; once it expires (`redemption_code_expired`) the buyer reloads the payment result page and gets a new one.
- A wrong code gives `redemption_code_invalid`, a purchase attached to another user gives `redemption_code_used`, and repeated attempts give
  `rate_limited`. A value without a code is rejected with `validation_failed` before any request is sent.
- Sending the same code again for the same user is harmless. If users sign in, call `logIn` first and `redeemWebPurchase` after it.

Details: [contract 3.16](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.en.md).

### Game wallet (virtual currency)

```kotlin
val wallet = Monaryo.shared.getWallet()
wallet.balances.forEach { println("${it.name}: ${it.balance}") }

try {
    val result = Monaryo.shared.spendCurrency("gems", amount = 50, reference = "sword_of_dawn")
    println(result.balance) // balance after the spend
} catch (e: MonaryoException) {
    if (e.code == MonaryoException.INSUFFICIENT_BALANCE) showGemStore()
    else pendingKey = e.idempotencyKey // if the outcome is unknown, retry with the same key
}

var page = Monaryo.shared.getWalletTransactions(currency = "gems", limit = 50)
page.nextCursor?.let { page = Monaryo.shared.getWalletTransactions(currency = "gems", limit = 50, cursor = it) }
```

- Balances are not cached; without a network an error is returned. After a purchase, call `getWallet()` again in the purchase result or in a `CustomerInfo` listener.
- `spendCurrency` generates an `Idempotency-Key` for every call and sends the same one in automatic retries on `429`/`502`/`503`/`504` and network errors. A spend is not queued offline; the only balance to show is the server's response.
- If the outcome is unknown, repeat the same input with `MonaryoException.idempotencyKey` and **without changing the identity** (on the server the key is bound to the subscriber identity); the spend is applied at most once.
- The amount is an integer from 1 to 1,000,000,000; invalid input is rejected with `validation_failed` without sending a request. Server codes: `insufficient_balance`, `client_spend_disabled`, `currency_not_found`, `idempotency_key_reused`, `balance_limit_exceeded`.
- `reason` is an open set: `purchase`, `grant`, `spend`, `refund`, `adjustment`, `expire`; an unknown value is kept as is. The result of the response signature check is in the `verification` field.
- Coroutine cancellation (`CancellationException`) does not carry the key; in flows that can be cancelled, pass your own `idempotencyKey`.

### Attributes

```kotlin
val result = Monaryo.shared.setAttributes(
    mapOf("\$email" to "ada@example.com", "favorite_team" to "Chicago Bulls", "plan_hint" to null), // null deletes
)
println("${result.updated} ${result.deleted} ${result.ignored}")

Monaryo.shared.setDisplayName("Ada")
Monaryo.shared.setPushToken(fcmToken)      // $fcmTokens
Monaryo.shared.setAdvertisingId(gaid)      // $gpsAdId
```

The call makes a `POST /sdk/v1/subscribers/{id}/attributes` request for the current identity (which may be anonymous). Shortcuts: `setEmail`, `setDisplayName`, `setPhoneNumber`, `setPushToken`, `setAdvertisingId`; the key constants are in `SubscriberAttributeKeys` (1.3.0: `REFUND_DATA_CONSENT` = `$refundDataConsent`, the consent to share data for Apple refund reviews). `$` keys that are not in the reserved list (including `$ip`; the SDK does not send `$ip`), keys that do not match the `^[A-Za-z][A-Za-z0-9_.-]{0,39}$` pattern, values longer than 500 characters and calls with more than 50 keys (or none) are rejected with `MonaryoException` (`code = validation_failed`, `status = null`, the invalid keys in `fields`) without sending a request.

### Errors

All errors are of type `MonaryoException` and carry the `code`, `status`, `traceId` and `fields` fields. Server codes are the same as in the contract (`invalid_api_key`, `validation_failed`, `store_verification_failed`, `store_not_configured`, `product_not_configured`, `environment_mismatch`, `rate_limited`, `invalid_nonce`, `offer_not_found`, `offer_not_eligible`, `test_store_disabled` …). Client codes: `purchase_cancelled`, `purchase_pending`, `network_error`, `billing_unavailable`, `product_not_available`, `product_already_owned`, `store_problem`, `invalid_app_user_id`, `invalid_response`, `signature_verification_failed`, `offer_not_supported`.

Store errors carry two more fields; the `code` values are unchanged:

- `failureReason`: the store-independent reason (`PurchaseFailureReason` constants): `cancelled`, `pending`, `network_error`,
  `store_unavailable`, `billing_unavailable`, `insufficient_funds`, `feature_not_supported`, `product_not_available`, `product_already_owned`,
  `product_not_owned`, `offer_not_eligible`, `developer_error`, `store_problem`. `null` for errors that do not come from the store.
- `storeCode`: the store's raw code, for diagnostics only (Play: `SERVICE_UNAVAILABLE(2)`; Amazon: `INVALID_SKU`). It carries no personal data.

```kotlin
catch (e: MonaryoException) {
    if (e.failureReason == PurchaseFailureReason.STORE_UNAVAILABLE) showRetry()
    Log.w("Paywall", "Purchase failed: ${e.code} / ${e.failureReason} / ${e.storeCode}")
}
```

### Log level

```kotlin
Monaryo.logLevel = LogLevel.DEBUG   // NONE, ERROR, WARN (default), INFO, DEBUG
```

The SDK writes to Logcat with the `Monaryo` tag. It can be set before `configure`. Tokens, keys and personal data are never logged.

`429`, `502`, `503` and `504` responses and network errors are retried with exponential backoff, with at most 3 attempts; other `4xx` responses are not retried. Every request sends the `X-Monaryo-SDK: kotlin/1.4.0` and `X-Monaryo-Platform: android` headers.

## Amazon Appstore

Optional support for Fire tablets, Fire TV and Android builds distributed through the Amazon Appstore (Amazon Appstore SDK 3.0.9).
The default store is Google Play. Ship separate builds for Amazon and Google Play; the store is chosen in the configuration and is never
guessed from the device. **There is no Amazon Appstore on iOS or the web.**

1. Add the optional artifact to the app module:

   ```kotlin
   implementation("com.monaryo:monaryo-android-amazon:1.5.0")
   ```
2. Download `AppstoreAuthenticationKey.pem` (Amazon Developer Console > My Apps > app > Additional information > **View public key**) and put it in `app/src/main/assets/`. Without the file Amazon does not start purchases and logcat shows `DATA_AUTH_KEY_LOAD_FAILURE`.
3. In the Monaryo console add the Amazon SKUs as products, link them to packages (the term SKU for subscriptions) and enter the shared key: `docs/amazon-appstore.md`.
4. Select the store in the configuration:

```kotlin
Monaryo.configure(this, apiKey = "mpk_…", store = Store.AMAZON)
```

Offerings, placements, purchases, restores, customer info, the paywall and the Customer Center work through the same API. What differs on Amazon:

- **Fulfillment:** `notifyFulfillment` is called only after Monaryo has verified the receipt with Amazon; `consumableProductIds` is not needed.
  A receipt that failed to send because of a temporary error is sent again at launch and every time the app comes to the foreground.
- **Pending purchases** (Amazon Kids parental approval, one-time products only): `payment_pending`. Amazon does not announce the approval; the
  entitlement opens when the app comes to the foreground again.
- **Cancellation:** Amazon does not tell a cancelled purchase from a failed one; both are `purchase_cancelled`.
- **Price:** Amazon returns only a localized price text. The numeric price and currency are filled in and sent with the purchase when they can be
  read from the text with certainty; otherwise they stay empty and the text is still shown.
- **Plan changes:** only `AUTOMATIC` (immediately) and `DEFERRED` (at the end of the period); other modes fail with `validation_failed`. Amazon opens this feature
  to select partners through an Amazon representative; without it the call fails with `billing_unavailable`.
- **Offers:** trials and introductory prices are applied automatically to eligible users. Buying a chosen offer and redeeming a code fail with
  `offer_not_supported`.
- **Observer mode:** the Amazon SDK and its listener belong to your app, and `monaryo-android-amazon` is not needed. Report the receipt with
  `recordAmazonPurchase(receiptId, amazonUserId, priceMicros, currency)` and call `notifyFulfillment` yourself
  after it succeeds. Restores and `syncPurchases` fail with `observer_mode_enabled` in this mode; packages come without prices.
- **Management:** Amazon gives no subscription management address. The Customer Center says the subscription is managed in the Amazon account.

Testing: install Amazon App Tester on the device, copy `amazon.sdktester.json` from the Developer Console to `/sdcard/` and turn on sandbox
mode. Only a **sandbox** app in Monaryo accepts App Tester receipts.

```bash
adb push amazon.sdktester.json /sdcard/amazon.sdktester.json
adb shell setprop debug.amazon.sandboxmode debug   # to turn it off: none
```

## What to do in Play Console

1. **Create the products.** Play Console → *Monetize → Products*:
   - For subscriptions, define a product and its base plan(s). In Monaryo, enter the Google product ID as `productId:basePlanId`.
   - Create one-time products under *In-app products*; in Monaryo, enter only `productId`.
2. **Create and authorize a service account.**
   - In Google Cloud Console, enable the *Google Play Android Developer API* in the project.
   - Create a service account and download its JSON key.
   - In Play Console → *Users and permissions*, invite the service account's email address. For the app, grant at least the *View financial data* and *Manage orders and subscriptions* permissions.
   - Upload the JSON key to the app's Google Play settings in the Monaryo console. Monaryo uses this account to verify tokens and acknowledge purchases.
3. **Connect real-time developer notifications (RTDN).**
   - Create a Pub/Sub topic in Google Cloud and grant the `google-play-developer-notifications@system.gserviceaccount.com` account the *Pub/Sub Publisher* role on that topic.
   - Add a **push** subscription to the topic. Endpoint: `https://api.monaryo.com/stores/google/{appId}/rtdn` (`{appId}` is your Monaryo app ID). Enable authentication and select a service account for the OIDC token.
   - In Play Console → *Monetization setup → Real-time developer notifications*, enter the topic name (`projects/<project>/topics/<topic>`) and verify it with *Send test notification*.
4. **Test.** Add license testers under Play Console → *Settings → License testing*. For sandbox purchases use the public key of the `sandbox` environment.

## Development

```bash
cd sdks/android
./gradlew :monaryo:assembleRelease :monaryo:testDebugUnitTest :monaryo:lint
```

The unit tests run on the JVM; no device or emulator is needed. The HTTP and Play Billing layers are behind interfaces (`HttpClient`, `BillingGateway`) and are replaced with fakes in the tests.

## Known limitations

- Web payments (Stripe, Paddle, iyzico; contract 3.11) are not started by this SDK: digital products in a mobile app require the store's own purchase. Entitlements bought on the web are visible in `CustomerInfo` (`store`: `STRIPE`, `PADDLE`, `IYZICO`); for these subscriptions Customer Center shows "Web" as the store and says where to manage them. For the web, use `@monaryo/sdk`; never put the secret key (`msk_`) in the app.
- For plan changes, the Amazon Appstore supports only the `AUTOMATIC` and `DEFERRED` modes, and Amazon has to enable the feature for your app.
- For multi-quantity purchases, only the product's first ID is sent.
- Paywall placeholders are limited to the five values in the contract and the custom variables defined in the document; the introductory price is not placed into the paywall text and is read from `Package.introductoryPrice`.
- Apple offer kinds (promotional signature, win-back) and refund requests exist only in the iOS SDK.
- Paywall images are downloaded without an additional library and cached only in memory; when offline, the surface color is shown instead of an image that has not been loaded before.
