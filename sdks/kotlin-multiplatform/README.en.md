# Monaryo Kotlin Multiplatform SDK

Turkish: [README.md](README.md)

`com.monaryo:monaryo-kmp` is the **Kotlin Multiplatform** client for Monaryo subscription and entitlement management.
It runs on Android and iOS with a single API from common (`commonMain`) code. It is a wrapper: it bridges to Monaryo's
Kotlin SDK (`com.monaryo`, Google Play Billing 8.3.0) on Android and to **MonaryoSwift** (StoreKit 2) on iOS. Network
requests, caching, signature verification and store flows run in the native SDKs (the `X-Monaryo-SDK` header is also sent by the native
layer); this package adds validation, model mapping and uniform error codes.

- Version: 1.5.0 (changes: [CHANGELOG.en.md](./CHANGELOG.en.md))
- Contract: `contracts/sdk-v1.md` (3.1–3.10, 3.6.1, 7, 7.2, 7.5, 7.6)

## Version compatibility

| Component | Version |
|---|---|
| Kotlin | 2.0.21 (the consuming project must use 2.0.21 or later) |
| Gradle / AGP / JDK | Gradle 8.11.1, AGP 8.7.3, JDK 17 |
| Targets | `androidTarget()` (minSdk 24, compileSdk 35, JVM 17), `iosArm64()`, `iosSimulatorArm64()`, `iosX64()` |
| Native Android SDK | `com.monaryo:monaryo-android` 1.5.0 (Play Billing 8.3.0) |
| Native iOS SDK | MonaryoSwift 1.5.0 (iOS 15+, Swift 6) + the `MonaryoKMPBridge` Swift package in this folder |
| Libraries | kotlinx-coroutines 1.9.0 (`api`), kotlinx-serialization-json 1.7.3, atomicfu 0.25.0 |

## Installation

### 1. Gradle (shared module)

The package is on Maven Central. Make sure the `google()` and `mavenCentral()` repositories are declared in `settings.gradle.kts`:

```kotlin
dependencyResolutionManagement {
    repositories {
        google()
        mavenCentral()
    }
}
```

The shared module's `build.gradle.kts` file:

```kotlin
kotlin {
    androidTarget()
    listOf(iosArm64(), iosSimulatorArm64(), iosX64()).forEach { target ->
        target.binaries.framework {
            baseName = "Shared"
            isStatic = true // required: the bridge symbols are resolved when the app is linked
        }
    }
    sourceSets {
        commonMain.dependencies {
            implementation("com.monaryo:monaryo-kmp:1.5.0")
        }
    }
}
```

The native Android SDK (`com.monaryo:monaryo-android`) comes as a transitive dependency. No additional setup is needed on
Android: the `INTERNET` permission, the Play Billing permission, the modal presentation activity and the `MonaryoKmpInitProvider` that captures the context
are merged from the library manifests.

### 2. iOS bridge package (Xcode)

The Kotlin iOS code calls two C symbols (`monaryo_kmp_set_callbacks`, `monaryo_kmp_invoke`) of the `MonaryoKMPBridge` Swift package
in the `ios-bridge/` folder. If the package is not added to the app target, the app fails to link with
"Undefined symbols: _monaryo_kmp_invoke". This package is not on Maven; add it from a copy of the Monaryo repository,
checked out at the same version as the `monaryo-kmp` release you use.

1. In Xcode, select the `sdks/kotlin-multiplatform/ios-bridge` folder with **File → Add Package Dependencies… → Add
   Local…**.
2. Add the `MonaryoKMPBridge` product to the **app target** (General → Frameworks, Libraries, and Embedded Content).
   MonaryoSwift comes as a transitive dependency (`../../swift`); you do not need to add it separately.
3. Build the shared module's framework with `isStatic = true` (the Gradle example above). A dynamic framework fails with the same
   "Undefined symbols" error in the Gradle link step.
4. Link the framework to the app target: add Kotlin's `embedAndSignAppleFrameworkForXcode` task as a build
   phase, or put the output of `./gradlew :shared:linkDebugFrameworkIosSimulatorArm64` (`shared/build/bin/<target>/
   debugFramework`) in `FRAMEWORK_SEARCH_PATHS` and add `-framework Shared` to `OTHER_LDFLAGS`. A static framework
   is not embedded in the app (Embed is not needed).

You do not need to write any code on the Swift side; the bridge activates itself when it is called from Kotlin. In projects that use
`Package.swift` with Swift Package Manager:

```swift
dependencies: [
    .package(path: "<monaryo repository>/sdks/kotlin-multiplatform/ios-bridge"),
],
targets: [
    .target(name: "MyApp", dependencies: [.product(name: "MonaryoKMPBridge", package: "ios-bridge")]),
]
```

## Quick start

```kotlin
import com.monaryo.kmp.Monaryo

suspend fun setupMonaryo(publicKey: String) {
    Monaryo.configure(apiKey = publicKey)
}
```

In common code `configure` is a `suspend` function and does not ask for an Android `Context`: the application context and the current `Activity` are captured by
`MonaryoKmpInitProvider` (a `ContentProvider` in the manifest), which runs when the process starts. Only a public
key (`mpk_`) is used; a secret key (`msk_`) is rejected with `secret_key_not_allowed` and never passed to the
native layer.

```kotlin
import com.monaryo.kmp.EntitlementVerificationMode
import com.monaryo.kmp.Monaryo
import com.monaryo.kmp.MonaryoException
import com.monaryo.kmp.PaywallResult

// EXAMPLE key: not real. Use your public (mpk_) key from the console.
Monaryo.configure(
    apiKey = "mpk_example_key",
    appUserId = "user_42",                 // optional; a persistent anonymous identity ($anon:<uuid>) if omitted
    baseUrl = null,                        // optional; default https://api.monaryo.com
    entitlementVerification = EntitlementVerificationMode.INFORMATIONAL, // DISABLED | INFORMATIONAL | ENFORCED
    signingPublicKeys = emptyList(),       // optional: embedded Ed25519 public keys (32 bytes, base64)
    useTestStore = false,                  // true: Monaryo Test Store instead of the real store (development/testing)
)

val info = Monaryo.getCustomerInfo()                    // 5 min cache; the last value if there is no network
val isPremium = info.isEntitlementActive("premium")

// Listening for changes (purchase, renewal, restore, identity change)
scope.launch {
    Monaryo.customerInfoFlow.collect { next -> println(next.activeEntitlements.keys) }
}

val offerings = Monaryo.getOfferings()
val annual = offerings.current?.annual
if (annual != null) {
    try {
        val result = Monaryo.purchase(annual)
        println(result.customerInfo.isEntitlementActive("premium"))
    } catch (error: MonaryoException) {
        if (!error.userCancelled) println("${error.code}: ${error.message}")
    }
}

// Showing the paywall designed in the console as a native modal
when (val result = Monaryo.presentPaywall()) {
    is PaywallResult.Purchased -> println("Purchased")
    is PaywallResult.Restored -> println("Restored")
    PaywallResult.Cancelled -> println("Closed")
    is PaywallResult.Error -> println(result.error.code)
}
```

## API

All functions are on the `com.monaryo.kmp.Monaryo` object; unless noted otherwise they are `suspend` functions and throw
`MonaryoException` on failure.

| Member | Description |
|---|---|
| `configure(apiKey, appUserId?, baseUrl?, entitlementVerification?, signingPublicKeys?, useTestStore?, androidConsumableProductIds?, observerMode?, androidStore?, purchaseIntentListener?)` | Configures the SDK; waits until the native SDK has started. An invalid value is rejected before it reaches the bridge. `androidConsumableProductIds`: one-time Play products to consume after purchase (ignored on iOS). `purchaseIntentListener` (1.4.0): purchases started from the App Store |
| `isConfigured`, `cachedCustomerInfo` | Configuration state and the last known subscriber information (no network request) |
| `customerInfoFlow: Flow<CustomerInfo>` | Emits when the subscriber information changes; identical content (only a `requestedAt` difference) is not emitted again; a new collector receives the known value immediately |
| `getAppUserId(): String`, `isAnonymous(): Boolean` | The current identity |
| `getCustomerInfo(forceRefresh = false): CustomerInfo` | Entitlements, subscriptions, one-time purchases, `verification` |
| `getOfferings(): Offerings` | Offerings and packages with store prices (`current`, `all`, `annual`, `monthly` …) |
| `purchase(pkg, offer = null): PurchaseResult` | Purchase and Monaryo verification. `offer`: Apple promotional / win-back on iOS, Google `developer_offer` on Android |
| `restorePurchases(): CustomerInfo`, `syncPurchases(): CustomerInfo` | Sends the transactions on the device to Monaryo |
| `restorePurchases(syncWithAppStore: Boolean): CustomerInfo` | 1.4.0: calls `AppStore.sync()` first on iOS (may ask for the password); ignored on Android |
| `purchase(intent: StorePurchaseIntent): PurchaseResult` | 1.4.0, iOS: starts a deferred App Store purchase; `unsupported_platform` on Android |
| `logLevel: LogLevel` (property) | 1.4.0: log level of the native SDK (`NONE`, `ERROR`, `WARN` default, `INFO`, `DEBUG`) |
| `showInAppMessages()` (not `suspend`) | 1.4.0, Android: Play in-app messages; 1.4.2, iOS: held-back App Store messages. Never throws |
| `deferStoreMessages()` (not `suspend`) | 1.4.2, iOS 16+: holds App Store messages back until `showInAppMessages()` is called; does nothing on Android |
| `appAccountToken(appUserId): String`, `obfuscatedAccountId(appUserId): String` (not `suspend`) | 1.4.0: store identifiers that link a purchase to the subscriber (contract 7.6); pure functions |
| `logIn(appUserId): LogInResult`, `logOut(): CustomerInfo` | Linking an identity and a new anonymous identity |
| `redeemWebPurchase(codeOrUrl): CustomerInfo` | Attaches a purchase made through a purchase link without an identity to the current user (contract 3.16) |
| `isWebPurchaseAvailable(pkg): Boolean`, `purchaseOnWeb(pkg, couponCode = null): CustomerInfo` | 1.5.0: in-app web checkout (contract 3.11.7). Turned on in the console with a country list; the page opens inside the app. `couponCode` is a coupon set up in the console (3.11.2): trimmed and omitted when empty; passed to the Kotlin SDK on Android and to MonaryoSwift on iOS. Errors: `purchase_cancelled`, `web_checkout_not_allowed`, `web_checkout_country_not_allowed`, `checkout_failed`, and when the coupon cannot be applied, before the payment page opens, `MonaryoErrorCode.COUPON_…` (`coupon_invalid`, `coupon_expired`, `coupon_provider_unsupported`, etc.) |
| `setAttributes(map): SetAttributesResult` | Subscriber attributes (contract 3.5); a `null` value deletes. The reserved `$refundDataConsent` key (1.3.0) carries the consent to share data for Apple refund reviews |
| `setEmail`, `setDisplayName`, `setPhoneNumber`, `setPushToken`, `setAdvertisingId`, `setAttConsentStatus` | Shortcuts. `setPushToken`: iOS `$apnsTokens`, Android `$fcmTokens`; `setAdvertisingId`: iOS `$idfa`, Android `$gpsAdId`; `setAttConsentStatus` is iOS only (`unsupported_platform` on Android) |
| `getOffers(productId = null): List<StoreOffer>` | The active offers in the console and the subscriber's eligibility (contract 3.8) |
| `presentOfferCodeRedemption(offer = null)` | iOS: App Store code redemption sheet. Android: the offer's `redemptionUrl` address (an offer of kind `offer_code` is required) |
| `getWallet(): Wallet`, `getWalletTransactions(currency, limit, cursor): WalletTransactionPage` | Virtual currency balances and transactions (contract 3.10) |
| `spendCurrency(currency, amount, reference, idempotencyKey): WalletOperation` | Spending from the wallet |
| `presentPaywall(offeringId = null): PaywallResult` | Shows the native paywall as a modal: `Purchased`, `Restored`, `Cancelled`, `Error`. A presentation error is an `Error` result, not an exception; if none of the packages are in the store, `paywall_no_packages` is returned without opening the screen. 1.5.0: when the document has an `exitSurvey`, closing without a purchase asks "why?" (drawn by the Kotlin SDK on Android and MonaryoSwift on iOS); the result is returned once after the survey closes |
| `setPaywallVariables(map)` | 1.4.0: values for `{{custom.name}}` in paywall texts; kept in memory only and cleared by `logOut` |
| `getOfferings(placement): Offerings` | Offerings assigned to the placement |
| `changeSubscription(pkg, replacementMode = AUTOMATIC, oldProductId = null): PurchaseResult` | Plan change; on iOS the App Store handles it |
| `recordPurchase(productId, transactionId?, purchaseToken?, isSubscription?, presentedOfferingId?): CustomerInfo` | Reports your own purchase in observer mode |
| `presentPaywallForPlacement(placement): PaywallResult` | Shows the paywall assigned to the placement |
| `getFlow(flowId): MonaryoFlow` | 1.4.2: downloads the published flow as `id`, `version`, `documentJson` (the document as the server sent it); not cached |
| `presentFlow(flowId, options = FlowOptions()): FlowResult` | Shows the onboarding flow full screen: `Completed`, `Dismissed`, `Error` (see [Onboarding flows](#onboarding-flows)) |
| `presentCustomerCenter(options = CustomerCenterOptions()): CustomerCenterResult` | Ready-made subscription management screen: `Dismissed`, `Restored`, `Error`. As of 1.4.0 the cancel and refund flow turned on in the console (Purchase Setup → Customer center) also works on this screen: reason survey, a fitting offer, the store's screen. No extra code is needed. Options: `supportEmail`, `supportUrl`, `locale`, `strings` |

The models (`CustomerInfo`, `EntitlementInfo`, `SubscriptionInfo`, `Offerings`, `Offering`, `Package`, `StoreProduct`,
`StoreOffer`, `PurchaseResult` …) are plain Kotlin data classes. Time fields are Unix epoch milliseconds
(`expiresAtMillis: Long?`); no additional date library is imposed on common code.

### Changing plans (upgrade and downgrade)

```kotlin
Monaryo.changeSubscription(annual)
// Choose the mode yourself; with more than one active subscription, also name the old one:
Monaryo.changeSubscription(annual, SubscriptionReplacementMode.DEFERRED, oldProductId = "premium_monthly")
```

- **Google Play:** the old purchase token is found on the device automatically. The server closes the old subscription, so
  entitlements do not overlap. With a deferred change the returned `CustomerInfo` shows the old product until then. If there is
  no subscription to change you get `no_active_subscription`; with several and no old product given, `validation_failed`.
- **App Store:** the subscription group handles the change: an upgrade takes effect immediately and a downgrade at the end of
  the period; in different groups both subscriptions stay active. The replacement mode and the old product are ignored.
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
Monaryo.configure(apiKey = "mpk_…", observerMode = true)

// When your own purchase code completes, before finishing the transaction:
Monaryo.recordPurchase(
    productId = "com.acme.premium.annual",
    transactionId = transactionId, // iOS
    purchaseToken = purchaseToken, // Android
)
```

- The SDK does not finish, acknowledge or consume transactions, and the server leaves the Play acknowledgement to you. Play
  refunds purchases that are not acknowledged within three days.
- Finish or consume a consumable **after** `recordPurchase` has succeeded; a finished consumable can no longer be found on the device.
- Call `syncPurchases()` once on the first launch of this version to bring in existing subscribers.
- Purchases, plan changes and the ready-made paywall fail with `observer_mode_enabled`. `recordPurchase` fails with
  `observer_mode_required` when the mode is off. `observerMode` cannot be combined with `useTestStore`.

### Placements

Choose in the console which offering and paywall each part of your app shows (for example onboarding or settings):

```kotlin
val offerings = Monaryo.getOfferings("onboarding")
Monaryo.presentPaywallForPlacement("onboarding")
```

The current offering is the one assigned to that placement in the console. The last successful response is stored per placement
(at most 20) and used offline; a placement without a cached response does not fall back to the general offering. Paywall events
are reported with the placement. Calls without a placement work as before.

### Onboarding flows

Shows the onboarding flow published in the console full screen (1.3.0; iOS MonaryoSwift `presentFlow`, Android `Monaryo.presentFlow`):

```kotlin
val options = FlowOptions(onRequestNotifications = { requestNotificationPermission() }) // your own permission request; returns a Boolean
when (val result = Monaryo.presentFlow("onboarding", options)) {
    is FlowResult.Completed -> save(result.answers)        // {goal=[fitness]}
    is FlowResult.Dismissed -> Unit
    is FlowResult.Error -> println(result.error.code)      // e.g. flow_not_found; the app continues with its own first screen
}
```

The SDK sends the screen and answer events (`flow_viewed`, `flow_screen_viewed`, `flow_answer`, `flow_completed`, `flow_dismissed`).
When a question defines an attribute key, the server stores the answer as a subscriber attribute; no separate `setAttributes` call is needed.
The SDK never asks for notification permission: the flow's `requestNotifications` action calls `FlowOptions.onRequestNotifications`, and without it the flow continues right away.
Component types the SDK does not know are skipped; the `showPaywall` action opens the placement's paywall.
Download and presentation errors are not thrown; they come back as `FlowResult.Error`; a second call while a flow is open returns
`Error` carrying `presentation_unavailable`. An invalid `flowId` throws `validation_failed`. Links open in the system browser.

To draw the flow with your own UI or to check that it is published before showing it, download only the document (1.4.2):

```kotlin
val flow = Monaryo.getFlow("onboarding") // flow.documentJson: the document as the server sent it
```

`getFlow` does not cache; it throws `MonaryoException` with `flow_not_found` when the flow is not published and `network_error` without a network.

### Web purchase link (redemption code)

A buyer who pays through a purchase link without an identity sees a single-use code and a button that opens your app on the payment result
page. The button's URL carries the code in the `monaryo_code` parameter. Pass the URL or the code to `redeemWebPurchase`; the purchase is attached to
the current user:

```kotlin
// `link`: the URL that opens the app, or the code typed by the buyer
val info = Monaryo.redeemWebPurchase(link)
```

- The code is valid for 60 minutes; once it expires (`redemption_code_expired`) the buyer reloads the payment result page and gets a new one.
- A wrong code gives `redemption_code_invalid`, a purchase attached to another user gives `redemption_code_used`, and repeated attempts give
  `rate_limited`. A value without a code is rejected with `validation_failed` before any request is sent.
- Sending the same code again for the same user is harmless. If users sign in, call `logIn` first and `redeemWebPurchase` after it.

Details: [contract 3.16](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.en.md).

### Game wallet (virtual currency)

```kotlin
val wallet = Monaryo.getWallet()
wallet.balances.forEach { println("${it.name}: ${it.balance}") }

try {
    val result = Monaryo.spendCurrency(currency = "gems", amount = 50, reference = "sword_of_dawn")
    println(result.balance) // balance after the spend
} catch (error: MonaryoException) {
    if (error.code == MonaryoErrorCode.INSUFFICIENT_BALANCE) openGemStore()
    else pendingKey = error.idempotencyKey // if the outcome is unknown, retry with the same key
}

var page = Monaryo.getWalletTransactions(currency = "gems", limit = 50)
page.nextCursor?.let { page = Monaryo.getWalletTransactions(currency = "gems", limit = 50, cursor = it) }
```

- Balances are not cached; without a network an error is returned. After a purchase, call `getWallet()` again in the purchase result or in a `customerInfoFlow` collector.
- `spendCurrency` generates an `Idempotency-Key` for every call and sends the same one in automatic retries on `429`/`502`/`503`/`504` and network errors. A spend is not queued offline; the only balance to show is the server's response.
- If the outcome is unknown, repeat the same input with `MonaryoException.idempotencyKey` and **without changing the identity** (on the server the key is bound to the subscriber identity); the spend is applied at most once.
- The amount is an integer from 1 to 1,000,000,000; invalid input is rejected with `validation_failed` without sending a request. Server codes: `insufficient_balance`, `client_spend_disabled`, `currency_not_found`, `idempotency_key_reused`, `balance_limit_exceeded`.
- `reason` is an open set: `purchase`, `grant`, `spend`, `refund`, `adjustment`, `expire`; an unknown value is kept as is. The result of the response signature check is in the `verification` field.

### Purchase failures, log level and store extras (1.4.0)

The features in this section need version 1.4.0 of the native SDKs (MonaryoSwift and `monaryo-android`).

**Failure reasons (contract 7.5).** Store failures carry two extra fields: `MonaryoException.failureReason` (the same reason on
every platform; constants under `PurchaseFailureReason`) and `MonaryoException.storeCode` (the store's raw code, e.g. Play
`SERVICE_UNAVAILABLE(2)`, StoreKit `StoreKitError.networkError`). `code` and the existing code mapping do not change; both fields
are `null` for failures that do not come from the store. `storeCode` holds no personal data; you can attach it to a support ticket.

```kotlin
try {
    Monaryo.purchase(annual)
} catch (error: MonaryoException) {
    when (error.failureReason) {
        PurchaseFailureReason.CANCELLED -> Unit                                   // show no error
        PurchaseFailureReason.PENDING -> showPendingNotice()                      // the entitlement unlocks later
        PurchaseFailureReason.NETWORK_ERROR, PurchaseFailureReason.STORE_UNAVAILABLE -> showRetry()
        PurchaseFailureReason.BILLING_UNAVAILABLE -> showPaymentsDisabledHelp()
        PurchaseFailureReason.PRODUCT_ALREADY_OWNED -> Monaryo.restorePurchases()
        else -> report("${error.code} / ${error.failureReason} / ${error.storeCode}")
    }
}
```

Reasons: `cancelled`, `pending`, `network_error`, `store_unavailable`, `billing_unavailable`, `insufficient_funds`, `feature_not_supported`,
`product_not_available`, `product_already_owned`, `product_not_owned`, `offer_not_eligible`, `offer_invalid`, `not_entitled`,
`developer_error`, `store_problem`. Which store code maps to which reason, and the "what the app should do" column, are in
section 7.5 of the contract.

**Purchase attempt events (contract 3.6.1).** The native SDK itself reports the outcome of `purchase`, purchases with an offer,
`changeSubscription`, the ready-made paywall and `restorePurchases` (`purchase_completed`, `purchase_cancelled`,
`purchase_pending`, `purchase_failed`, `restore_completed`, `restore_failed`); this package sends no additional events and you do
not need to call anything. They are not sent in observer mode.

**Log level.** `Monaryo.logLevel` sets the most verbose level the native SDK writes to the system log (iOS `os.Logger`, subsystem
`com.monaryo.sdk`; Android Logcat, tag `Monaryo`): `LogLevel.NONE`, `ERROR`, `WARN` (default), `INFO`, `DEBUG`. It can be set
before or after `configure`. Keys, tokens, user ids and e-mail addresses are never logged.

```kotlin
Monaryo.logLevel = LogLevel.DEBUG   // during development
```

**Restore and App Store sync.** `restorePurchases(syncWithAppStore = true)` calls `AppStore.sync()` first on iOS. Because the
user may be asked for their App Store password, use it only when the user taps a "restore" button and the expected purchase is
missing; if the user closes the password prompt, `purchase_cancelled` is thrown. The value is ignored on Android.
`restorePurchases()` and `syncPurchases()` do not request a sync.

**Purchases started from the App Store (iOS 16.4+).** When the user taps a promoted in-app product or a win-back offer on the App
Store product page, StoreKit delivers a `PurchaseIntent`. If you pass no listener to `configure`, the native SDK completes the
purchase right away, verifies it with Monaryo and reports it through `customerInfoFlow` (the default; no code needed). If you
pass a listener the model is "defer and notify": the iOS bridge keeps the intent by product id, defers the purchase and reports it
through `purchaseIntentListener`; you start it with `Monaryo.purchase(intent)` when you are ready.

```kotlin
Monaryo.configure(
    apiKey = "mpk_example_key",
    purchaseIntentListener = { intent ->          // StorePurchaseIntent: productIdentifier, winBackOfferIdentifier
        appState.holdPurchaseIntent(intent)       // e.g. hold it until sign-in or onboarding has finished
    },
)

// At a suitable moment (to buy immediately, launch a coroutine inside the listener and make the same call):
val result = Monaryo.purchase(intent)
```

The decision is not returned to the native handler: so that the handler never hangs waiting for an answer from shared code, the
purchase is always deferred and completing it is left to the app. The intent is kept until a successful purchase (if the user
cancels you can retry with the same `intent`) and is dropped on reconfiguration; with no stored intent, `product_not_available`
is thrown. The listener may be called on any thread. In observer mode and with the Test Store the native SDK does not listen for
these purchases. On Android the listener is never called and `purchase(intent)` throws `unsupported_platform`.

**Play in-app messages (Android).** `Monaryo.showInAppMessages()` shows Play's transactional messages: when a subscription
payment is declined the user can fix the payment method without leaving the app; if they do, purchases are reported again and
`customerInfoFlow` updates. Call it when the main screen comes to the foreground (`onResume`); the foreground `Activity` is used
automatically. It is not a suspending function and never throws; it does nothing before configuration and with the Test Store or
Amazon.

**App Store messages (iOS 16+, 1.4.2).** StoreKit itself shows billing issue, price increase consent and win-back messages when the
app comes to the foreground. To keep a message from opening at a bad moment, call `Monaryo.deferStoreMessages()` once after
`configure`; messages are held back and on iOS `Monaryo.showInAppMessages()` shows the pending ones. `deferStoreMessages()` does
nothing on Android.

**Linking purchases to the subscriber (contract 7.6).** On every purchase the native SDK sends `appAccountToken` on iOS and
`obfuscatedAccountId` on Android, so purchases completed outside the app (offer codes, payments awaiting approval) are written to
the right subscriber from the store notification. If you make purchases with your own code in observer mode, produce the same
values with the pure helpers in shared code:

```kotlin
Monaryo.appAccountToken("user_42")      // "573baabb-5ca4-5a23-b3a1-18d027eadd8d" (StoreKit appAccountToken)
Monaryo.obfuscatedAccountId("user_42")  // "573baabb5ca42a23f3a118d027eadd8dc9bed70e40708a1b1ed9410b00feed0e" (Play)
```

Both are derived from the SHA-256 digest of `appUserId` (UTF-8), need no configuration and give the same result as the native
SDKs. On Android, rescanning Play purchases at launch and when the app returns to the foreground, and retrying purchases that
could not be reported, happen automatically in the native SDK.

### Provisional access while the server is unreachable

If the Monaryo server is unreachable when a purchase completes (network error or `5xx`), the SDK verifies the App Store or Google Play transaction on the
device and opens the entitlement provisionally. `purchase` does not fail, and `isProvisional` is `true` on the entitlement: verified on the device, not yet
confirmed by the server.

```kotlin
Monaryo.configure(apiKey = "mpk_ornek_anahtar", offlinePurchaseAccess = true) // false: off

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
- Not available on Amazon Appstore: there is no store transaction that can be verified on the device.

All rules: [contract 7.7](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.en.md).

### Apple Ads source

Writes the Apple Ads campaign that a download came from into the customer record. It runs only when you call it; the SDK never collects a token on its own.

```kotlin
val status = Monaryo.collectAppleAdsAttribution() // PENDING, ATTRIBUTED, NOT_ATTRIBUTED, UNKNOWN
```

- Call it once on first launch. The result is usually written on the server within seconds; once it is known, Apple is not asked again for that customer.
- The customer's `$appleAds…` attributes show campaign, ad group, keyword and ad **IDs**; they can be used in audiences and in the source
  breakdown. Names require a connected Apple Ads account, which this version does not support.
- App Tracking Transparency permission is not required; if it was granted, Apple also sends the interaction date. You declare the use of this data in your App
  Privacy answers.
- iOS 14.3 or macOS 11.1 is required. If no token can be obtained the error is `apple_ads_unavailable`. outside iOS it is `unsupported_platform`.

Details: [contract 3.15](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.en.md).

### Error codes

`MonaryoException.code` is one of the `MonaryoErrorCode` constants: server codes are the same as in section 1 of the contract
(`invalid_api_key`, `rate_limited`, `test_store_disabled`, `offer_not_eligible` …); client codes are shared with the Unity, React
Native and Capacitor wrappers (`configuration_error`, `secret_key_not_allowed`,
`invalid_app_user_id`, `not_configured`, `native_module_unavailable`, `network_error`, `unexpected_response`,
`purchase_cancelled`, `payment_pending`, `purchase_in_progress`, `product_not_available`, `store_error`,
`presentation_unavailable`, `paywall_not_available`, `signature_verification_failed` …). Codes that the native SDKs name
differently are unified (e.g. Swift `invalid_configuration` → `configuration_error`, Kotlin
`store_problem` → `store_error`); the raw code stays in the `nativeCode` field. `status`, `traceId`, `detail` and `fields`
are set for server errors; you can branch with the `userCancelled` and `isRetryable` helpers. Store failures also carry
`failureReason` and `storeCode` (1.4.0; see the section above).

## Amazon Appstore

Optional support for Fire tablets, Fire TV and Android builds distributed through the Amazon Appstore (Amazon Appstore SDK 3.0.9).
The default store is Google Play. Ship separate builds for Amazon and Google Play; the store is chosen in the configuration and is never
guessed from the device. **There is no Amazon Appstore on iOS or the web.** On iOS `androidStore` is ignored and `recordAmazonPurchase` fails with `unsupported_platform`.

1. Add the optional artifact to the Android app module (or `androidMain`):

   ```kotlin
   implementation("com.monaryo:monaryo-android-amazon:1.5.0")
   ```
2. Download `AppstoreAuthenticationKey.pem` (Amazon Developer Console > My Apps > app > Additional information > **View public key**) and put it in `app/src/main/assets/`. Without the file Amazon does not start purchases and logcat shows `DATA_AUTH_KEY_LOAD_FAILURE`.
3. In the Monaryo console add the Amazon SKUs as products, link them to packages (the term SKU for subscriptions) and enter the shared key: `docs/amazon-appstore.md`.
4. Select the store in the configuration:

```kotlin
Monaryo.configure(apiKey = "mpk_…", androidStore = AndroidStore.AMAZON)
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
  `Monaryo.recordAmazonPurchase(receiptId, amazonUserId, priceMicros, currency)` and call `notifyFulfillment` yourself
  after it succeeds. Restores and `syncPurchases` fail with `observer_mode_enabled` in this mode; packages come without prices.
- **Management:** Amazon gives no subscription management address. The Customer Center says the subscription is managed in the Amazon account.

Testing: install Amazon App Tester on the device, copy `amazon.sdktester.json` from the Developer Console to `/sdcard/` and turn on sandbox
mode. Only a **sandbox** app in Monaryo accepts App Tester receipts.

```bash
adb push amazon.sdktester.json /sdcard/amazon.sdktester.json
adb shell setprop debug.amazon.sandboxmode debug   # to turn it off: none
```

## Architecture

```
monaryo-kmp/src/commonMain      Public API (Monaryo), models, error codes, validation, JSON decoding, NativeBridge
monaryo-kmp/src/androidMain     AndroidNativeBridge → com.monaryo; MonaryoKmpInitProvider (context + current Activity)
monaryo-kmp/src/iosMain         IosNativeBridge → cinterop → monaryo_kmp_invoke
monaryo-kmp/src/nativeInterop   C header (MonaryoKMPBridge.h) and the cinterop definition
ios-bridge/                     MonaryoKMPBridge Swift package: @_cdecl C interface → MonaryoSwift
```

The bridge protocol is the same as in the Unity wrapper: every call goes out as `(requestId, method, argsJson)` and the result
comes back as `(requestId, success, json)`; `CustomerInfo` changes arrive as a separate event. Calls whose result is not awaited,
such as the log level and in-app messages, use the same channel with `requestId = 0`. On iOS, flow notification-permission
requests and purchases started from the App Store are reported through separate C callbacks
(`monaryo_kmp_set_flow_notifications_callback`, `monaryo_kmp_set_purchase_intent_callback`).

## Privacy manifest (iOS)

`PrivacyInfo.xcprivacy` reaches the app inside `MonaryoSwift_MonaryoSwift.bundle`, the resource bundle of MonaryoSwift, which
the `MonaryoKMPBridge` package depends on. The declared data types and the optional attributes you need to add
are in the table in the [MonaryoSwift README](https://github.com/monaryo/monaryo/blob/main/sdks/swift/README.en.md#privacy-manifest).

## Limitations

- Web payments (Stripe, Paddle, iyzico; contract 3.11) are not started by this SDK: digital products in a mobile app require the store's own purchase. Entitlements bought on the web are visible in `CustomerInfo` (`store`: `STRIPE`, `PADDLE`, `IYZICO`); for these subscriptions Customer Center shows "Web" as the store and says where to manage them. For the web, use `@monaryo/sdk`; never put the secret key (`msk_`) in the app.
- There are only Android and iOS targets; there is no JVM (desktop), JS/Wasm or macOS target.
- On iOS, the shared module's framework must be **static** and the `MonaryoKMPBridge` package must be added to the app target.
  The `ios-bridge` package depends on MonaryoSwift through a relative path in the repository (`../../swift`); the folder layout must be preserved.
  The Kotlin library comes from Maven Central, while the bridge package is added from a copy of the repository.
- The Android artifact declares the `com.monaryo:monaryo-android:1.5.0` dependency; both packages are on Maven Central.
- The paywall and the Customer Center are presented only as modals; to embed them as Compose / SwiftUI components, use the native SDKs
  directly.
- On Android, purchases and presentation need a foreground `Activity`; otherwise `store_error` / `presentation_unavailable`
  is returned. If `MonaryoKmpInitProvider` is removed from the manifest, `configure` throws `configuration_error`.
- Times are given as `Long` (epoch milliseconds).
- The Kotlin `Monaryo` object is exported to Swift with the shared module's framework; if you also use MonaryoSwift's
  `Monaryo` class in the same Swift file, qualify it with the module name.

## Development

```sh
cd sdks/kotlin-multiplatform

# Android build, lint and unit tests (commonTest + androidUnitTest, on the JVM)
./gradlew :monaryo-kmp:assemble :monaryo-kmp:lintDebug :monaryo-kmp:testDebugUnitTest

# iOS targets (including cinterop) and running the common tests in the simulator
./gradlew :monaryo-kmp:compileKotlinIosArm64 :monaryo-kmp:compileKotlinIosSimulatorArm64 :monaryo-kmp:compileKotlinIosX64
./gradlew :monaryo-kmp:iosSimulatorArm64Test

# Swift bridge package: build + XCTest on macOS, then a build for the iOS simulator
cd ios-bridge
swift build && swift test
xcodebuild -scheme MonaryoKMPBridge -destination 'generic/platform=iOS Simulator' -derivedDataPath .build/xcode build
cd ..

# End-to-end bridge test: Kotlin → C → Swift bridge → MonaryoSwift (linked with the xcodebuild output above)
./gradlew :monaryo-kmp:iosSimulatorArm64Test \
  -PmonaryoKmpBridgeProducts="$PWD/ios-bridge/.build/xcode/Build/Products/Debug-iphonesimulator"
```

The unit tests run with a fake `NativeBridge`; in the iOS test binary the bridge symbols are allowed to stay undefined
through a linker option. The Android SDK location is given with `local.properties` (`sdk.dir=…`) or `ANDROID_HOME`.
