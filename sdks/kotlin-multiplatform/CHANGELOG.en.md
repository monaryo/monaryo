# Changelog

Notable changes to the `com.monaryo:monaryo-kmp` package are recorded in this file.
The format follows [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/); versions are numbered with
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.5.0] - 2026-12-23

### Added

- In-app web checkout (contract 3.11.7): `isWebPurchaseAvailable(pkg)`, `purchaseOnWeb(pkg)`. The package is sold on the payment provider's page inside the app instead of
  the store, following the console setting and country list. New error codes: `web_checkout_not_allowed`,
  `web_checkout_country_not_allowed`, `checkout_failed`.
- Coupons in web checkout (1.5.0, contract 3.11.2): `purchaseOnWeb(pkg, couponCode = "SUMMER25")`; passed to the Kotlin SDK on
  Android and to MonaryoSwift through the bridge on iOS. The code is trimmed and omitted when empty. Coupon errors come back as
  `MonaryoErrorCode.COUPON_…` (`coupon_invalid`, `coupon_expired`, `coupon_provider_unsupported`, etc.; previously an unknown code
  became `unknown_error`).
- Exit survey (1.5.0): on Android the native paywall opened with `presentPaywall` (Kotlin SDK) asks "why?" on close without a
  purchase when the document has an `exitSurvey`, and sends the answer as a `paywall_survey_response` event; no extra code needed.
  On iOS the paywall is drawn by MonaryoSwift 1.5.0, which asks the survey with the same rules.

## [1.4.2] - 2026-12-19

### Added

- `getFlow(flowId)`: downloads the published flow as `MonaryoFlow(id, version, documentJson)` (contract 3.13.1).
- `deferStoreMessages()`: on iOS 16+ holds App Store messages back; on iOS `showInAppMessages()` shows the pending ones. Does nothing on Android.

### Changed

- On iOS `showInAppMessages()` now shows the held-back App Store messages (it used to work only on Android).

### Fixed

- Google Play products defined as "consumable" in the console now come from the server with the offerings
  (`consumableProducts`, contract 3.4.5) and are consumed after purchase. Previously only products passed in
  `consumableProductIds` were consumed, and buying an unlisted product a second time failed with `ITEM_ALREADY_OWNED`.
- A purchase the server definitively rejected (a 4xx other than 408 and 429) is no longer sent again on every launch; the device keeps it
  as rejected for 7 days and then tries once more. The user's payment stays with the store.

## [1.4.1] - 2026-12-19

### Added

- Customer Center texts in 30 languages: tr, en, de, fr, es, pt, it, ar, ru, ja, he, nl, pl, uk, ro, cs, hu, el, bg, sv, da, nb, fi, zh, ko, hi, id, vi, th, az. Previously only Turkish and English.
  The region is dropped and languages missing from the SDK fall back to English; text overrides work as before.
- On iOS the error messages of the built-in paywall and Customer Center follow the device language; previously they were only in Turkish.

### Fixed

- Customer Center is laid out right to left in Arabic and Hebrew regardless of the app's own direction.

### Documentation

- Installation now uses Maven Central; the iOS bridge package is still added from a copy of the repository.

## [1.4.0] - 2026-12-17

Needs version 1.4.0 of the native SDKs (MonaryoSwift and `monaryo-android`).

### Added

- Provisional access while the server is unreachable (contract 7.7): if a purchase cannot be reported because of a network error or `5xx`, the
  transaction the store verified on the device opens the entitlement provisionally for at most 3 days. `EntitlementInfo.isProvisional` and
  `CustomerInfo.hasProvisionalEntitlements` report it; when the server is back the transaction is sent and the server's answer applies.
  `offlinePurchaseAccess` turns it on or off.
- Apple Ads source (contract 3.15): `collectAppleAdsAttribution()` sends the AdServices token and the server writes the campaign IDs into the customer's
  attributes. It is collected only when called. If no token can be obtained the error is `apple_ads_unavailable`.
- Web purchase link (contract 3.16): `redeemWebPurchase(…)` takes the code of a buyer who paid without an identity, or the URL that opens the app, and
  attaches the purchase to the current user. New error codes: `redemption_code_invalid`, `redemption_code_expired`, `redemption_code_used`.
- `insufficient_funds` failure reason (contract 7.5): the Google Play sub-response code of a purchase error is read. A declined payment
  becomes `insufficient_funds`, a user who is not eligible for the offer becomes `offer_not_eligible`; the sub-response is written after a
  slash in `storeCode`. `code` does not change.
- Customer Center cancel and refund flow (contract 3.14): when turned on in the console, the "Cancel subscription" and "Request a
  refund" actions show an optional reason survey, an offer that fits the reason and then the store's screen. Every step can be skipped to
  go straight to the store; if the settings cannot be read within 3 seconds the store opens without waiting. When the flow is off the
  screen does not change.
  `presentCustomerCenter()` gets the flow from the native screen; no extra code is needed.
- Failure reasons (contract 7.5): `MonaryoException.failureReason` and `MonaryoException.storeCode`; constants under
  `PurchaseFailureReason` (`CANCELLED`, `PENDING`, `NETWORK_ERROR`, `STORE_UNAVAILABLE`, `BILLING_UNAVAILABLE` …). Both bridges
  fill the fields from the native error. `code` values and the existing code mapping are unchanged.
- Log level: `Monaryo.logLevel` and `LogLevel` (`NONE`, `ERROR`, `WARN`, `INFO`, `DEBUG`; default `WARN`). A value set before
  configuration is passed with `configure`; one set afterwards is forwarded to the native SDK right away.
- `restorePurchases(syncWithAppStore: Boolean)`: optional `AppStore.sync()` on iOS (may ask the user for their password); ignored
  on Android. `restorePurchases()` is unchanged.
- `showInAppMessages()`: on Android shows Play's transactional in-app messages in the foreground `Activity`; never throws and does
  nothing on iOS.
- Purchases started from the App Store (iOS 16.4+): `configure(purchaseIntentListener = …)`, `StorePurchaseIntent` and
  `purchase(intent)`. The model is "defer and notify": with a listener the iOS bridge keeps the intent, defers the purchase and
  reports it; the app starts it with `purchase(intent)`. Without a listener the native default (the SDK buys right away) is kept.
  On Android `purchase(intent)` fails with `unsupported_platform`.
- Account identifier helpers (contract 7.6): `appAccountToken(appUserId)` (lowercase UUID) and `obfuscatedAccountId(appUserId)`
  (SHA-256, 64 hex characters). Pure functions in shared code, meant for apps in observer mode.
- The native SDKs themselves send purchase attempt events (contract 3.6.1), rescan Play purchases at launch and on foreground, and
  retry purchases that could not be reported; this package sends no additional events.
- The new paywall document features (countdown, video, carousel, tabs, conditional visibility, custom variables, exit offer) come
  with the native SDKs; `setPaywallVariables(map)` provides the values of custom variables (bridge method `setPaywallVariables`).
- iOS bridge: `monaryo_kmp_set_purchase_intent_callback`; bridge methods `setLogLevel`, `showInAppMessages`, `purchaseIntent`;
  `failureReason` and `storeCode` in the error payload; `logLevel` and `handlesPurchaseIntents` in the `configure` arguments.

### Changed

- Provisional access is on by default in the `informational` verification mode: a purchase that ended with `network_error` or `5xx` because the server
  was unreachable now succeeds when the conditions hold. Set `offlinePurchaseAccess` to `false` for the old behavior. It is off by default in `enforced` mode.
- In the iOS bridge `syncPurchases` no longer shares a branch with `restorePurchases`: the silent sync never calls `AppStore.sync()`.

### Fixed

- Paywall: a long title no longer runs under the close button; the content keeps a top inset while the button is shown.
- An expired entitlement no longer stays open on a device that has been offline for a long time: if the cached entry is older
  than three days, entitlements whose `expiresAt` has passed are not active (contract section 7). In a newer entry the server's
  last result applies.

## [1.3.0] - 2026-12-14

### Added

- Onboarding flows (contract 7.4): `presentFlow(flowId, options = FlowOptions())`, `FlowOptions(onRequestNotifications)` and
  `FlowResult` (`Completed`, `Dismissed`, `Error`). The app asks for notification permission; download and presentation errors are
  an `Error` result.
- `MonaryoErrorCode.FLOW_NOT_FOUND` (`flow_not_found`).
- Reserved subscriber attribute `$refundDataConsent` (consent to share data for Apple refund reviews).
- iOS bridge: `monaryo_kmp_set_flow_notifications_callback`. The native SDKs are MonaryoSwift 1.3.0 and `monaryo-android` 1.3.0.

## [1.2.0] - 2026-12-14

### Added

- Amazon Appstore (Android only, contract 3.12): `configure(androidStore = AndroidStore.AMAZON)`, `recordAmazonPurchase(...)` for observer mode
  and `Store.AMAZON`. The app adds the `com.monaryo:monaryo-android-amazon` artifact itself.
- Plan changes: `changeSubscription(pkg, replacementMode, oldProductId)`.
  On Google Play the old purchase token is found automatically and `SubscriptionReplacementMode` selects the mode; on the App
  Store the subscription group handles the change.
- Observer mode: `configure(observerMode = true)`, `recordPurchase(...)`, `syncPurchases()`. The app keeps its own purchase
  code; the SDK does not finish, acknowledge or consume transactions.
- Placements: `getOfferings(placement)`, `presentPaywallForPlacement(placement)`; the cache is
  per placement and paywall events report the placement.
- Error codes: `observer_mode_enabled`, `observer_mode_required`, `transaction_not_found`, `no_active_subscription`.
- Javadoc artifact, developer metadata and optional signing for the Maven publication.
- `Store.PADDLE`, `Store.IYZICO` and `Store.isWeb` (web payments, contract 3.11). No web payment is started inside the app.
- A management note for web subscriptions in Customer Center (tr, en; from the native SDKs).

### Changed

- `Store` has new values: add them to `when` expressions that have no `else` branch.

## [1.1.0] - 2026-12-13

First release. The version number matches the native SDKs it bridges to (MonaryoSwift 1.1.0, com.monaryo 1.1.0).

### Added

- Kotlin Multiplatform targets: `androidTarget()` (minSdk 24, compileSdk 35, JVM 17), `iosArm64()`,
  `iosSimulatorArm64()`, `iosX64()`. Kotlin 2.0.21, Gradle 8.11.1, AGP 8.7.3.
- Public API in common code (`com.monaryo.kmp.Monaryo`): `configure(apiKey, appUserId?, baseUrl?,
  entitlementVerification?, signingPublicKeys?, useTestStore?, androidConsumableProductIds?)`, `getAppUserId`,
  `isAnonymous`, `getCustomerInfo(forceRefresh)`, `getOfferings`, `purchase(pkg, offer?)`, `restorePurchases`,
  `syncPurchases`, `logIn`, `logOut`, `setAttributes` and shortcuts (`setEmail`, `setDisplayName`, `setPhoneNumber`,
  `setPushToken`, `setAdvertisingId`, `setAttConsentStatus`), `getOffers`, `presentOfferCodeRedemption`,
  `presentPaywall(offeringId?)`, `presentCustomerCenter(options)`. All functions are `suspend`.
- `Monaryo.configure` needs no Android `Context`: the application context and the foreground `Activity` are captured
  by `MonaryoKmpInitProvider` (a `ContentProvider`) merged from the library manifest.
- `customerInfoFlow` (kotlinx.coroutines `Flow`): emits whenever the subscriber info changes; a difference only in
  `requestedAt` does not emit. `cachedCustomerInfo` returns the last known value without a network call.
- Signed response verification (contract 3.7), store offers (3.8) and Test Store (3.9) are supported through the
  native SDKs; `CustomerInfo.verification` is carried in the common model.
- Ready-made screens (contract 7.2): `PaywallResult` (`Purchased | Restored | Cancelled | Error`) and
  `CustomerCenterResult` (`Dismissed | Restored | Error`). A presentation failure is an `Error` result, not an exception.
  When none of the paywall's packages is available in the store, both platforms return `paywall_no_packages` without
  opening the screen (the iOS bridge calls `Offering.validatePaywall()` before presenting).
- Unified error model: `MonaryoException` (`code`, `status`, `traceId`, `detail`, `fields`, `nativeCode`,
  `userCancelled`, `isRetryable`) and `MonaryoErrorCode`. Codes named differently by the native SDKs are normalized.
- Client-side validation: secret keys (`msk_`) are rejected with `secret_key_not_allowed` and never reach the native
  layer; `appUserId`, `baseUrl`, signing keys and attribute keys are validated before the bridge is called.
- iOS bridge: the `MonaryoKMPBridge` Swift package in `ios-bridge/` (`@_cdecl` C interface, depends on MonaryoSwift)
  and the cinterop binding on the Kotlin side. The protocol is the same as the Unity wrapper's.
- Android bridge: the native Android SDK is consumed through a composite build (`includeBuild("../android")`) instead
  of a source mirror.
- Tests: common unit tests with a fake bridge (JVM and iOS simulator), JVM tests for the Android bridge, XCTest for the
  Swift bridge, and an optional end-to-end iOS bridge test (`-PmonaryoKmpBridgeProducts`).
- The iOS bridge carries MonaryoSwift's Apple privacy manifest (`PrivacyInfo.xcprivacy`) into the app.
- Game wallet (contract 3.10): `Monaryo.getWallet()`, `getWalletTransactions(currency, limit, cursor)` and
  `spendCurrency(currency, amount, reference, idempotencyKey)`; `Wallet`, `WalletBalance`, `WalletTransaction`,
  `WalletTransactionPage`, `WalletOperation`, `WalletTransactionReasons`. A spend sends the same `Idempotency-Key` on every
  automatic attempt; the key is available as `MonaryoException.idempotencyKey`.
- `MonaryoErrorCode`: `INSUFFICIENT_BALANCE`, `IDEMPOTENCY_KEY_REUSED`, `CLIENT_SPEND_DISABLED`, `CURRENCY_NOT_FOUND`, `BALANCE_LIMIT_EXCEEDED`.
