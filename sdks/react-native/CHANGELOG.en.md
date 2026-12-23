# Changelog

Notable changes to the `@monaryo/react-native` package are recorded in this file.
The format follows [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/); versions are numbered with
[Semantic Versioning](https://semver.org/spec/v2.0.0.html). For changes in the native layer, also see
`sdks/swift/CHANGELOG.md` and `sdks/android/CHANGELOG.md`.

## [1.5.0] - 2026-12-23

### Added

- In-app web checkout (contract 3.11.7): `isWebPurchaseAvailable(pkg)`, `purchaseOnWeb(pkg)`. The package is sold on the payment provider's page inside the app instead of
  the store, following the console setting and country list. New error codes: `web_checkout_not_allowed`,
  `web_checkout_country_not_allowed`, `checkout_failed`.
- Coupon (1.5.0, contract 3.11.2): `purchaseOnWeb(pkg, couponCode?)` passes the code to the native SDK (trimmed, omitted when empty). A
  coupon that cannot be applied opens no payment page; `MonaryoErrorCode` includes the coupon codes (`coupon_invalid`, `coupon_expired`,
  `coupon_limit_reached`, `coupon_customer_limit`, `coupon_not_applicable`, `coupon_currency_mismatch`, `coupon_amount_too_high`,
  `coupon_provider_unsupported`, `coupon_duration_unsupported`, `coupon_trial_unsupported`, `coupon_provider_permission`).
- Exit survey (1.5.0, contract 7.1): `presentPaywall` opens the native paywall, so if the document has an `exitSurvey` the survey is asked on
  iOS and Android automatically and the native SDK sends the `paywall_survey_response` event; no extra code is needed. The result is
  returned once when the survey closes.

## [1.4.2] - 2026-12-19

### Added

- `getFlow(flowId)`: downloads the published flow as `{ id, version, document }` (contract 3.13.1); the document comes as the server sent it.
- `deferStoreMessages()`: on iOS 16+ holds App Store messages back; on iOS `showInAppMessages()` shows the pending ones. Does nothing on Android.

### Changed

- On iOS `showInAppMessages()` now shows the held-back App Store messages (it used to do nothing on iOS).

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

## [1.4.0] - 2026-12-17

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
- `MonaryoError.failureReason` and `MonaryoError.storeCode`: the platform-independent reason of a store purchase error
  (contract 7.5) and the store's raw code; the iOS and Android bridges fill them from the native error. `PurchaseFailureReason`
  constants. The `code` values are unchanged.
- `setLogLevel(level)`: `'none' | 'error' | 'warn' | 'info' | 'debug'`; forwarded to the native SDK's `Monaryo.logLevel` and
  usable before `configure`.
- `restorePurchases({ syncWithAppStore })`: on iOS only, `AppStore.sync()` is called first; ignored on Android.
- `showInAppMessages()`: shows Play's in-app messages in the current Activity on Android; resolves without doing anything on iOS.
- Purchases started from the App Store (iOS 16.4+ only): the `configure({ onPurchaseIntent })` listener receives
  `{ productIdentifier, winBackOfferIdentifier }` and returns `'purchaseNow'` or `'defer'` (the bridge awaits the decision);
  a deferred purchase is started with `purchaseIntent(productIdentifier)`. Without a listener the native default (purchase right
  away) is kept. `PurchaseIntent`, `PurchaseIntentDecision` and `PurchaseIntentListener` types.
- `appAccountToken(appUserId)` and `obfuscatedAccountId(appUserId)` (contract 7.6): for apps that use their own purchase code in
  observer mode; synchronous, no new dependency.
- `LogLevel` and `RestorePurchasesOptions` types.
- `setPaywallVariables(variables)`: the values of `{{custom.name}}` in paywall texts (`PaywallVariables`).
- The ready-made paywall draws the new components: countdown, video, carousel, plan tabs, conditional visibility and exit offer.

### Changed

- Provisional access is on by default in the `informational` verification mode: a purchase that ended with `network_error` or `5xx` because the server
  was unreachable now succeeds when the conditions hold. Set `offlinePurchaseAccess` to `false` for the old behavior. It is off by default in `enforced` mode.
- The native layer mirrors MonaryoSwift 1.4.0 and Monaryo Android 1.4.0. Purchase and restore attempt events
  (contract 3.6.1) are sent by the native SDK itself; this package sends no additional events.

### Fixed

- Paywall: a long title no longer runs under the close button; the content keeps a top inset while the button is shown.
- iOS: `MonaryoReactNative.mm` did not compile because of a `_Nullable` that conflicted with the Codegen interface (`offlinePurchaseAccess`).
- An expired entitlement no longer stays open on a device that has been offline for a long time: if the cached entry is older
  than three days, entitlements whose `expiresAt` has passed are not active (contract section 7). In a newer entry the server's
  last result applies.

## [1.3.0] - 2026-12-14

### Added

- Onboarding flows (contract 7.4): `presentFlow(flowId, { onRequestNotifications })` and `FlowResult`
  (`completed`, `dismissed`, `error`). The app asks for notification permission; download and presentation errors are an `error` result.
- `MonaryoErrorCode.FlowNotFound` (`flow_not_found`).
- Reserved subscriber attribute `$refundDataConsent` (consent to share data for Apple refund reviews).
- The native layer mirrors MonaryoSwift 1.3.0 and Monaryo Android 1.3.0.

## [1.2.0] - 2026-12-14

### Added

- Amazon Appstore (Android only, contract 3.12): `configure({ android: { store: 'amazon' } })`, the `monaryoAmazon=true` Gradle setting, the Expo
  plugin's `amazon.publicKeyPath` option, `recordAmazonPurchase(...)` for observer mode and the `'amazon'` store value.
- Plan changes: `changeSubscription(pkg, { replacementMode, oldProductId })`.
  On Google Play the old purchase token is found automatically and `SubscriptionReplacementMode` selects the mode; on the App
  Store the subscription group handles the change.
- Observer mode: `configure({ observerMode: true })`, `recordPurchase(...)`, `syncPurchases()`. The app keeps its own purchase
  code; the SDK does not finish, acknowledge or consume transactions.
- Placements: `getOfferings({ placement })`, `useOfferings({ placement })`, `presentPaywall({ placement })`; the cache is
  per placement and paywall events report the placement.
- Error codes: `observer_mode_enabled`, `observer_mode_required`, `transaction_not_found`, `no_active_subscription`.
- `Store` values `paddle` and `iyzico` (web payments, contract 3.11); entitlements bought on the web are visible in the app
  too. No web payment is started inside the app.
- A management note for web subscriptions in Customer Center (tr, en).
- Error codes: `return_url_not_allowed`, `buyer_required`, `already_subscribed`,
  `web_payments_not_configured`, `checkout_not_found`,
  `checkout_in_progress`, `checkout_rejected`.

### Fixed

- Android: the native SDK sources were not compiled with the built-in Kotlin support of AGP 9; their folder is now added to the Kotlin sources.

## [1.1.0] - 2026-12-12

### Added

- Signed response verification (trusted entitlements, contract 3.7): `configure` options `entitlementVerification`
  (`'disabled' | 'informational' | 'enforced'`, default `informational`) and `signingPublicKeys` (embedded Ed25519
  public keys); `CustomerInfo.verification` (`'notRequested' | 'verified' | 'failed'`).
- Offers (contract 3.8): `getOffers(productId?)` → `StoreOffer[]`, `purchasePackage(pkg, { offer })` (iOS: Apple
  `promotional` and `win_back`; Android: Google `developer_offer`) and `presentOfferCodeRedemption(offer?)` (iOS: App
  Store offer code sheet; Android: the offer's `redemptionUrl`). `useOffers(productId?)` hook.
- Test Store (contract 3.9): `configure({ useTestStore: true })`; price-less Test Store products
  (`StoreProduct.isTestStoreProduct`, `StoreProduct.hasPrice`), `test` value in the `Store` type.
- Ready-made screens: `presentPaywall({ offeringId? })` (iOS `PaywallViewController`, Android `Monaryo.presentPaywall`) and
  `presentCustomerCenter({ supportEmail?, supportUrl?, locale?, strings? })` (iOS `CustomerCenterViewController`,
  Android `Monaryo.presentCustomerCenter`). Both resolve with `{ result, customerInfo, error }` when the screen closes
  (`'purchased' | 'restored' | 'cancelled' | 'error'`).
- New error codes: `invalid_nonce`, `offer_not_found`, `offer_not_eligible`, `test_store_disabled`,
  `signature_verification_failed`, `offer_not_supported`, `presentation_unavailable`, `paywall_unavailable`
  (Kotlin `paywall_not_available` / `paywall_no_packages`), `invalid_paywall` (including `unsupported_paywall_schema`).
- Apple privacy manifest `PrivacyInfo.xcprivacy`, delivered through the pod's `MonaryoReactNative_Privacy` resource bundle.
- Game wallet (contract 3.10): `getWallet()`, `getWalletTransactions({ currency, limit, cursor })` and
  `spendCurrency({ currency, amount, reference, idempotencyKey })`; `Wallet`, `WalletBalance`, `WalletTransaction`,
  `WalletTransactionPage`, `WalletOperation`, `WalletTransactionReason`. A spend sends the same `Idempotency-Key` on every
  automatic attempt; the key is available as `MonaryoError.idempotencyKey`.
- `MonaryoErrorCode`: `InsufficientBalance`, `IdempotencyKeyReused`, `ClientSpendDisabled`, `CurrencyNotFound`, `BalanceLimitExceeded`.

### Changed

- The native layer was upgraded to MonaryoSwift 1.1.0 and com.monaryo 1.1.0 (request header `swift/1.1.0` /
  `kotlin/1.1.0`).
- Android: because the native paywall and Customer Center are drawn with Jetpack Compose, the Compose compiler plugin is
  applied in the module. New dependencies: `com.google.crypto.tink:tink-android:1.24.0`, Compose BOM `2025.06.01` (ui,
  foundation, material3) and `androidx.activity:activity-compose:1.8.2`. Versions can be overridden in the root project with
  `tinkVersion`, `composeBomVersion` and `activityComposeVersion`.
- Android: `npm run sync-native` now also mirrors the native SDK's `AndroidManifest.xml` and `res/` resources;
  the module's manifest comes directly from the native SDK (modal presentation activity `MonaryoPresentationActivity`).
- iOS: the podspec links the SwiftUI, UIKit and CryptoKit frameworks.
- The native bridge contract (`src/specs/NativeMonaryoReactNative.ts`) was extended; `configure` and
  `purchasePackage` take new parameters. The public JS API is backward compatible.

### Fixed

- Android: prevented an `IllegalStateException` that occurred when converting offers and purchase results to JSON for
  Test Store packages (without Play `ProductDetails`).

## [1.0.0] - 2026-12-01

### Added

- First release compatible with Monaryo SDK contract v1: React Native New Architecture Turbo Module; MonaryoSwift
  (StoreKit 2) and com.monaryo (Play Billing 8.3.0) in the native layer. Expo config plugin (development build).
- `configure({ apiKey, appUserId?, baseUrl?, android?: { consumableProductIds } })`: rejection of secret keys (`msk_`),
  persistent anonymous ID.
- `getCustomerInfo({ forceRefresh? })`, `getCachedCustomerInfo()`, `addCustomerInfoUpdateListener` /
  `removeCustomerInfoUpdateListener`.
- `getOfferings()`, `purchasePackage(pkg)` (the package is looked up again on the native side by offering and package ID),
  `restorePurchases()` and `syncPurchases()`.
- `logIn(appUserId)`, `logOut()`, `getAppUserId()`, `isAnonymous()`.
- Attributes: `setAttributes` and the `setEmail`, `setDisplayName`, `setPhoneNumber`, `setPushToken`,
  `setAdvertisingId`, `setAttConsentStatus` shortcuts; client-side validation.
- React hooks: `useCustomerInfo`, `useOfferings`, `useEntitlement`.
- Unified `MonaryoError` (`code`, `status`, `traceId`, `detail`, `fields`, `nativeCode`, `userCancelled`,
  `isRetryable`) and mapping of native error codes.
