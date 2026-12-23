# Changelog

Notable changes to the Monaryo Unity SDK (`com.monaryo.unity`) are recorded in this file.
The format follows [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/); versions are numbered with
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.5.0] - 2026-12-23

### Added

- In-app web checkout (contract 3.11.7): `IsWebPurchaseAvailableAsync(package)`, `PurchaseOnWebAsync(package)`. The package is sold on the payment provider's page inside the app instead of
  the store, following the console setting and country list. New error codes: `web_checkout_not_allowed`,
  `web_checkout_country_not_allowed`, `checkout_failed`.
- Coupon (1.5.0, contract 3.11.2): `PurchaseOnWebAsync(package, couponCode)` passes the code to the native SDK; on the web checkout in the
  Editor, desktop and WebGL `PurchaseOptions.CouponCode` is added to the checkout session request. Whitespace is trimmed and an empty code is
  not sent. A coupon that cannot be applied opens no payment page; `MonaryoErrorCode` includes the coupon codes (`CouponInvalid`,
  `CouponExpired`, `CouponLimitReached`, `CouponCustomerLimit`, `CouponNotApplicable`, `CouponCurrencyMismatch`, `CouponAmountTooHigh`,
  `CouponProviderUnsupported`, `CouponDurationUnsupported`, `CouponTrialUnsupported`, `CouponProviderPermission`).
- Exit survey (1.5.0, contract 7.1): `PresentPaywallAsync` opens the native paywall on iOS and Android, so if the document has an `exitSurvey`
  the survey is asked automatically and the native SDK sends the `paywall_survey_response` event; no extra code is needed. The result is
  returned once when the survey closes.

## [1.4.2] - 2026-12-19

### Added

- `Monaryo.GetFlowAsync(flowId)`: downloads the published flow as `MonaryoFlow` (`Id`, `Version`, `DocumentJson`) (contract 3.13.1); also works in the Editor, on desktop and in WebGL.
- `Monaryo.DeferStoreMessages()`: on iOS 16+ holds App Store messages back; on iOS `ShowInAppMessages()` shows the pending ones.

### Changed

- On iOS `ShowInAppMessages()` now shows the held-back App Store messages (it used to work only on Android).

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
  transaction the store verified on the device opens the entitlement provisionally for at most 3 days. `EntitlementInfo.IsProvisional` and
  `CustomerInfo.HasProvisionalEntitlements` report it; when the server is back the transaction is sent and the server's answer applies.
  `OfflinePurchaseAccess` turns it on or off.
- Apple Ads source (contract 3.15): `CollectAppleAdsAttributionAsync()` sends the AdServices token and the server writes the campaign IDs into the customer's
  attributes. It is collected only when called. If no token can be obtained the error is `apple_ads_unavailable`.
- Web purchase link (contract 3.16): `RedeemWebPurchaseAsync(…)` takes the code of a buyer who paid without an identity, or the URL that opens the app, and
  attaches the purchase to the current user. New error codes: `redemption_code_invalid`, `redemption_code_expired`, `redemption_code_used`.
- `insufficient_funds` failure reason (contract 7.5): the Google Play sub-response code of a purchase error is read. A declined payment
  becomes `insufficient_funds`, a user who is not eligible for the offer becomes `offer_not_eligible`; the sub-response is written after a
  slash in `storeCode`. `code` does not change.
- Customer Center cancel and refund flow (contract 3.14): when turned on in the console, the "Cancel subscription" and "Request a
  refund" actions show an optional reason survey, an offer that fits the reason and then the store's screen. Every step can be skipped to
  go straight to the store; if the settings cannot be read within 3 seconds the store opens without waiting. When the flow is off the
  screen does not change.
  `PresentCustomerCenterAsync()` gets the flow from the native screen; no extra code is needed.
- Failure reason (contract 7.5): `MonaryoException.FailureReason` and `MonaryoException.StoreCode`; `PurchaseFailureReason`
  constants (15 reasons). The iOS and Android bridges fill the fields from the native error; web payments use `cancelled`,
  `pending` and `store_problem`. `Code` values are unchanged.
- Log level: `Monaryo.LogLevel` (`LogLevel.None`, `Error`, `Warn`, `Info`, `Debug`; default `Warn`). Forwarded to the native SDK
  on iOS and Android; in the Editor, on desktop and on WebGL it filters the C# client's Unity Console output.
- `Monaryo.RestorePurchasesAsync(bool syncWithAppStore)`: on iOS calls `AppStore.sync()` before restoring; ignored on Android and
  in the managed client.
- `Monaryo.ShowInAppMessages()`: Play in-app messages on Android (with the current Activity); does nothing elsewhere and never
  throws.
- Purchases started from the App Store (iOS 16.4+): `MonaryoConfiguration.OnPurchaseIntent`, `StorePurchaseIntent` and
  `Monaryo.PurchaseIntentAsync(intent)`. The model is "defer + event": with a listener the intent is deferred natively and the
  game completes it at a suitable moment; without a listener the native SDK's default (buy immediately) is kept.
- `Monaryo.AppAccountToken(appUserId)` and `Monaryo.ObfuscatedAccountId(appUserId)` (contract 7.6): pure helpers for observer
  mode.
- Purchase attempt events (contract 3.6.1): the Editor, desktop and WebGL client sends the outcome of Test Store (`store: test`)
  and web payment (`stripe`, `paddle`, `iyzico`) attempts with `POST /sdk/v1/events` through a persistent queue. On iOS and
  Android the native SDK sends the events; the bridge produces none. No events are sent while `ObserverMode` is on.
- The native layer mirrors the 1.4.0 sources of MonaryoSwift and Monaryo Android.
- `Monaryo.SetPaywallVariablesAsync(variables)`: the values of `{{custom.name}}` in paywall texts. It has no effect in the Editor, on
  desktop and in WebGL, where there is no native paywall.
- The native paywall draws the new components: countdown, video, carousel, plan tabs, conditional visibility and exit offer.

### Fixed

- Paywall: a long title no longer runs under the close button; the content keeps a top inset while the button is shown.
- The Paywall sample scales with screen density on phones and draws inside the safe area; it was tiny and partly hidden by the notch.
- An expired entitlement no longer stays open on a device that has been offline for a long time: if the cached entry is older
  than three days, entitlements whose `expiresAt` has passed are not active (contract section 7). In a newer entry the server's
  last result applies.

### Changed

- Provisional access is on by default in the `informational` verification mode: a purchase that ended with `network_error` or `5xx` because the server
  was unreachable now succeeds when the conditions hold. Set `OfflinePurchaseAccess` to `false` for the old behavior. It is off by default in `enforced` mode.

## [1.3.0] - 2026-12-14

### Added

- Onboarding flows (contract 7.4): `PresentFlowAsync(flowId, options)`, `FlowOptions.OnRequestNotifications`, `FlowResult`
  (`Completed`, `Dismissed`, `Error`) and the `Monaryo.FlowClosed` event. The game asks for notification permission; download and
  presentation errors are an `Error` result. The Editor, desktop and WebGL return `presentation_unavailable`.
- `MonaryoErrorCode.FlowNotFound` (`flow_not_found`).
- Reserved subscriber attribute `$refundDataConsent` (consent to share data for Apple refund reviews).
- The native layer mirrors MonaryoSwift 1.3.0 and Monaryo Android 1.3.0.

## [1.2.0] - 2026-12-14

### Added

- Amazon Appstore (Android only, contract 3.12): `MonaryoConfiguration.AndroidStore`, the `monaryoAmazon=true` Gradle setting,
  `RecordAmazonPurchaseAsync(...)` for observer mode and `Store.Amazon`.
- Plan changes: `ChangeSubscriptionAsync(package, replacementMode, oldProductId)`.
  On Google Play the old purchase token is found automatically and `SubscriptionReplacementMode` selects the mode; on the App
  Store the subscription group handles the change.
- Observer mode: `MonaryoConfiguration.ObserverMode`, `RecordPurchaseAsync(...)`, `SyncPurchasesAsync()`. The app keeps its own purchase
  code; the SDK does not finish, acknowledge or consume transactions.
- Placements: `GetOfferingsAsync(placement)`, `PresentPaywallForPlacementAsync(placement)`; the cache is
  per placement and paywall events report the placement.
- Error codes: `observer_mode_enabled`, `observer_mode_required`, `transaction_not_found`, `no_active_subscription`.
- Web payments (contract 3.11): in the Editor, on desktop and on WebGL, packages are purchased with Stripe, Paddle or iyzico while the
  Test Store is off. Desktop and the Editor open the system browser and wait by polling the server; WebGL pays in the same tab or in a
  new window (`Plugins/WebGL/MonaryoBrowser.jslib`). Web payments are never started in iOS and Android players.
- `Package.WebProduct` (`WebProduct`); packages that have a web price are listed at the real price.
- `Monaryo.PurchasePackageAsync(Package, PurchaseOptions, CancellationToken)`, `PurchaseOptions`, `CheckoutBuyer`,
  `CheckoutMode`; `MonaryoConfiguration.CheckoutMode`, `SuccessUrl`, `CancelUrl`.
- `Monaryo.ResumeCheckoutAsync()` → `ResumeCheckoutResult` (`Completed`, `Pending`, `Cancelled`, `Expired`, `Failed`); starts
  automatically during `Configure`. `Checkout`, `CheckoutStatus`.
- The open payment session and its `Idempotency-Key` are written to the device before the request; a second session is not opened for
  the same payment after a network failure or a restart. Buyer details are not stored.
- `Store.Paddle`, `Store.Iyzico`; error codes `return_url_not_allowed`, `buyer_required`, `already_subscribed`,
  `web_payments_not_configured`, `checkout_not_found`,
  `checkout_in_progress`, `checkout_rejected`, `secret_key_only`, `no_web_subscription`.
- The paywall sample shows the web price and handles cancellation, pending payments and the buyer details form.

### Fixed

- On WebGL the retry wait after `429`/`502`/`503`/`504` never completed (`Task.Delay` needs a thread); the wait now runs in the player
  loop.
- An older `CustomerInfo` response sent before a purchase completed no longer overwrites the newer entitlements (Editor, desktop, WebGL).
- Records deleted from `PlayerPrefs` are written to disk immediately.

## [1.1.0] - 2026-12-12

### Added

- Native paywall: `Monaryo.PresentPaywallAsync(offeringId = null)` → `PaywallResult` (`Purchased`, `Restored`,
  `Cancelled`, `Error`). Uses MonaryoSwift `PaywallViewController` (full screen) on iOS and `Monaryo.presentPaywall`
  on Android. Presentation errors are not thrown; they become an `Error` result.
- Customer Center: `Monaryo.PresentCustomerCenterAsync(CustomerCenterOptions = null)` → `CustomerCenterResult`
  (`Dismissed`, `Restored`, `Error`); `CustomerCenterOptions` (support email/URL, language, text overrides).
- `Monaryo.PaywallClosed` and `Monaryo.CustomerCenterClosed` events (on the main thread).
- Store offers (contract 3.8): `GetOffersAsync(productId)` → list of `StoreOffer` (`StoreOfferKind`:
  `Promotional`, `WinBack`, `OfferCode`, `DeveloperOffer`, `Unknown`), `PurchasePackageAsync(package, offer)` and
  `PresentOfferCodeRedemptionAsync(offer)` (App Store code sheet on iOS; redemption URL on Android and in the Editor).
- Signed response verification (contract 3.7): `MonaryoConfiguration.EntitlementVerification` (`Disabled`,
  `Informational` (default), `Enforced`), `MonaryoConfiguration.SigningPublicKeys` and `CustomerInfo.Verification`
  (`NotRequested`, `Verified`, `Failed`). The Editor, desktop and WebGL client sends a new `X-Monaryo-Nonce` on every
  attempt, checks the response with pure C# Ed25519 (RFC 8032) verification, fetches keys with `GET /sdk/v1/keys` and stores
  them in `PlayerPrefs`; in `Enforced` mode an untrusted response is not written to the cache.
- New error codes: `signature_verification_failed`, `offer_not_supported`, `offer_not_found`, `offer_not_eligible`,
  `invalid_nonce`, `presentation_unavailable`, `paywall_not_available` (Swift `paywall_unavailable` is also mapped to this
  code), `paywall_no_packages`, `unsupported_paywall_schema`, `invalid_paywall`.
- Android `.androidlib`: Tink 1.24.0 (Ed25519) and activity-compose 1.8.2 dependencies; the com.monaryo manifest
  (`MonaryoPresentationActivity`) and resources (`monaryo_themes.xml`) are mirrored under `vendor/manifest` and `vendor/res`.
- Apple privacy manifest `PrivacyInfo.xcprivacy`; Unity merges it into the UnityFramework manifest on iOS export.
- Game wallet (contract 3.10): `Monaryo.GetWalletAsync()`, `GetWalletTransactionsAsync(currency, limit, cursor)` and
  `SpendCurrencyAsync(currency, amount, reference, idempotencyKey)`; `Wallet`, `WalletBalance`, `WalletTransaction`,
  `WalletTransactionPage`, `WalletOperation`, `WalletTransactionReasons`. A spend sends the same `Idempotency-Key` on every
  automatic attempt; the key is available as `MonaryoException.IdempotencyKey`.
- `MonaryoErrorCode`: `InsufficientBalance`, `IdempotencyKeyReused`, `ClientSpendDisabled`, `CurrencyNotFound`, `BalanceLimitExceeded`.
- In `Enforced` mode a `429`/`5xx` response whose signature cannot be verified becomes a transient server error without its
  body being read (contract 3.7.3); every other status still requires a valid signature.

### Changed

- On iOS and Android devices, `UseTestStore = true` now runs the native SDK in Test Store mode (previously the C# client
  was used); this way the native paywall and Customer Center also work in QA builds. The Editor default is unchanged.
- The native MonaryoSwift and com.monaryo mirrors were updated to version 1.1.0.

### Fixed

- The Android bridge no longer accesses Play objects and throws exceptions for Test Store packages and purchases
  (`storeProductDetails`, `storePurchase` / `transactionId` are used); `isTestStoreProduct` is carried in the package JSON.

## [1.0.0] - 2026-12-01

### Added

- First release: Task-based C# API (`Configure`, `GetCustomerInfoAsync`, `CachedCustomerInfo`, `CustomerInfoUpdated`,
  `GetOfferingsAsync`, `PurchasePackageAsync`, `RestorePurchasesAsync`, `SyncPurchasesAsync`, `LogInAsync`,
  `LogOutAsync`, `GetAppUserIdAsync`, `IsAnonymousAsync`, subscriber attributes).
- Bridges to MonaryoSwift (StoreKit 2) on iOS and com.monaryo (Play Billing 8.3.0) on Android; Monaryo Test Store
  client in the Unity Editor.
- Unified `MonaryoException` error codes, build validation (`MonaryoBuildValidator`) and iOS Xcode post-processing.
