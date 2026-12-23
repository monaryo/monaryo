# Changelog

Notable changes to this package are recorded in this file.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.5.0] - 2026-12-23

### Added

- In-app web checkout (contract 3.11.7): `isWebPurchaseAvailable(package)`, `purchaseOnWeb(package)`. The package is sold on the payment provider's page inside the app instead of
  the store, following the console setting and country list. New error codes: `web_checkout_not_allowed`,
  `web_checkout_country_not_allowed`, `checkout_failed`.
- Paywall exit survey (`exitSurvey`, contract 7.1): when the user closes without a purchase (after the exit offer) a "why?" question
  is asked in a bottom sheet; the frequency (`session`/`days`) and `sampleRate` are applied on the device. The chosen answer is sent
  as a `paywall_survey_response` event (`surveyOption`); "Skip" sends nothing. New types: `PaywallExitSurvey`,
  `PaywallExitSurveyModel`, `PaywallEventType.paywallSurveyResponse`, `PaywallEvent.surveyOption`, `PaywallSdkStrings.surveySkip`.
- Coupons in web checkout (contract 3.11.2): `purchaseOnWeb(package, couponCode:)` and `PurchaseOptions.couponCode`; a coupon error
  becomes a `MonaryoException` with the server's `coupon_…` code.
- `Monaryo.beginRefundRequest(productId)`, and the Customer Center refund on iOS opens StoreKit 2's refund sheet (iOS 15+); when it
  cannot be shown Apple's refund page opens instead.
- `Monaryo.showInAppMessages()`: shows Google Play's transactional in-app messages on Android (the plugin gained an Android layer,
  Play Billing 8.0.0); on iOS it shows the held App Store messages.

### Changed

- The Customer Center's "Request a refund" action on iOS no longer only opens Apple's web page; it tries StoreKit's refund sheet
  first.

## [1.4.2] - 2026-12-19

### Added

- `Monaryo.deferStoreMessages()` and `Monaryo.showStoreMessages()`: on iOS 16+ hold App Store messages (billing issue, price increase consent, win-back) back and show them at a suitable moment. Do nothing outside iOS.

### Fixed

- Google Play products defined as "consumable" in the console now come from the server with the offerings
  (`consumableProducts`, contract 3.4.5) and are consumed after purchase. Previously only products passed in
  `consumableProductIds` were consumed, and buying an unlisted product a second time failed with `ITEM_ALREADY_OWNED`.

## [1.4.1] - 2026-12-19

### Added

- Customer Center texts in 30 languages: tr, en, de, fr, es, pt, it, ar, ru, ja, he, nl, pl, uk, ro, cs, hu, el, bg, sv, da, nb, fi, zh, ko, hi, id, vi, th, az. Previously only Turkish and English.
  The region is dropped and languages missing from the SDK fall back to English; text overrides work as before.
- Paywall period names and error messages in 30 languages; previously 8.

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
- The package contains native iOS and macOS code for the Apple Ads token (CocoaPods and Swift Package Manager). Other platforms stay pure Dart.
- Web purchase link (contract 3.16): `redeemWebPurchase(…)` takes the code of a buyer who paid without an identity, or the URL that opens the app, and
  attaches the purchase to the current user. New error codes: `redemption_code_invalid`, `redemption_code_expired`, `redemption_code_used`.
- `insufficient_funds` failure reason constant (contract 7.5): the reason the Android SDK reports for insufficient funds.
- Customer Center cancel and refund flow (contract 3.14): when turned on in the console, the "Cancel subscription" and "Request a
  refund" actions show an optional reason survey, an offer that fits the reason and then the store's screen. Every step can be skipped to
  go straight to the store; if the settings cannot be read within 3 seconds the store opens without waiting. When the flow is off the
  screen does not change.
  Pages open through `onOpenUrl`; refunds are requested on Apple's and Google's web pages.
- `CustomerCenterActionType` has two new values: `cancelSubscription`, `requestRefund`. Code that switches over this enum without a `default`
  must handle them too. The new `CustomerCenterStrings` fields have English default texts.
- Purchase failure reasons (contract 7.5): `MonaryoException.failureReason` and `MonaryoException.storeCode`. The reason is
  the same on every platform (`MonaryoFailureReason` constants: `cancelled`, `pending`, `network_error`, `store_unavailable`,
  `billing_unavailable`, `feature_not_supported`, `product_not_available`, `product_already_owned`, `product_not_owned`,
  `offer_not_eligible`, `offer_invalid`, `not_entitled`, `developer_error`, `store_problem`); `storeCode` is the raw store
  code (e.g. `SERVICE_UNAVAILABLE(2)`, `StoreKitError.networkError`). Existing `code` values did not change.
- Purchase attempt events (contract 3.6.1): the result of `purchase`, purchases with an offer, `changeSubscription`,
  `MonaryoPaywall`, web/desktop checkout and `restorePurchases` is written to the event queue by the SDK itself as
  `purchase_completed`, `purchase_cancelled`, `purchase_pending`, `purchase_failed`, `restore_completed` or `restore_failed`.
  Not sent in observer mode; sending the event does not affect the purchase result. `PurchaseEvent`, `PurchaseEventType`,
  `PurchaseEventContext` and `Monaryo.pendingPurchaseEvents`.
- Binding a purchase to the subscriber (contract 7.6): every purchase carries `appAccountToken` on iOS and
  `obfuscatedAccountId` on Android. `monaryoAppAccountToken(appUserId)`, `monaryoObfuscatedAccountId(appUserId)` and
  `MonaryoAccountStore` for custom store layers.
- Log level: `Monaryo.configure(logLevel: …)` and `Monaryo.logLevel` (`MonaryoLogLevel.none`, `error`, `warn`, `info`,
  `debug`; default `warn`). Every log line of the SDK follows this setting.
- `StoreTransaction.failureReason` and `StoreTransaction.storeCode` (optional, for custom `MonaryoStore` layers).
- Paywall countdown (a timer that has ended never restarts; it can switch to another offering when it ends), video, swipeable
  pages, plan tabs and conditional visibility. Components the SDK does not recognize are skipped.
- `Monaryo.setPaywallVariables(...)`: values for `{{custom.name}}` in paywall texts. Kept in memory only, never sent to the
  server, cleared by `logOut`.
- Exit offer: when the user closes without a purchase, a second screen is shown once within its frequency limit
  (`OfferingPaywall.exitOffer`); its events carry `exitOffer: true`. `trackPaywallEvent` takes an optional `exitOffer`.
- `videoBuilder` (`MonaryoPaywall`, `MonaryoPlacementPaywall`, `MonaryoFlowView`, `presentFlow`): the widget that plays the
  video on iOS, Android and desktop; without it the poster image is shown. Flutter web uses the browser's player.

### Changed

- Provisional access is on by default in the `informational` verification mode: a purchase that ended with `network_error` or `5xx` because the server
  was unreachable now succeeds when the conditions hold. Set `offlinePurchaseAccess` to `false` for the old behavior. It is off by default in `enforced` mode.
- `MonaryoPurchaseCancelled` carries `failureReason: cancelled`; an optional `storeCode` parameter was added.
- In web checkout a failed payment (`store_error`) carries `failureReason: store_problem` and a payment without a result
  (`payment_pending`) carries `failureReason: pending`.

### Fixed

- An expired entitlement no longer stays open on a device that has been offline for a long time: if the cached entry is older
  than three days, entitlements whose `expiresAt` has passed are not active (contract section 7). In a newer entry the server's
  last result applies.

## [1.3.0] - 2026-12-14

### Added

- Onboarding flows (contract 3.13 and 7.4): `presentFlow(context, flowId, ...)`, `getFlow(flowId)`, `MonaryoFlowView`,
  `trackFlowEvent(...)`, `FlowResult` and `FlowEvent`. The app asks for notification permission through `onRequestNotifications`.
  Answer attributes are written by the server.
- `MonaryoErrorCode.flowNotFound` (`flow_not_found`).
- Reserved subscriber attribute `$refundDataConsent` (consent to share data for Apple refund reviews): `SubscriberAttributeKeys.refundDataConsent`.

### Fixed

- The flow document parser skips unknown component types and optional fields without failing.
- When `MonaryoFlowView` is removed from the tree while the flow is running, `flow_dismissed` is sent once and no state is
  updated on the disposed widget.

## [1.2.0] - 2026-12-14

### Added

- Amazon Appstore (Android only, contract 3.12): the optional `monaryo_flutter_amazon` package and `configure(store: AmazonAppstore())`,
  `MonaryoAmazonStore`, `usesAmazonAppstore`, `recordAmazonPurchase(...)` for observer mode and `Store.amazon`.
- Plan changes: `changeSubscription(package, replacementMode:, oldProductId:)`.
  On Google Play the old purchase token is found automatically and `SubscriptionReplacementMode` selects the mode; on the App
  Store the subscription group handles the change.
- Observer mode: `configure(observerMode: true)`, `recordPurchase(...)`, `syncPurchases()`. The app keeps its own purchase
  code; the SDK does not finish, acknowledge or consume transactions.
- Placements: `getOfferings(placement:)`, `MonaryoPlacementPaywall` and `OfferingPaywall.placement`; the cache is
  per placement and paywall events report the placement.
- Error codes: `observer_mode_enabled`, `observer_mode_required`, `transaction_not_found`, `no_active_subscription`.
- `cachedCustomerInfo`: the last value on the device, without a network call.
- Web payments (contract 3.11) on Flutter web and desktop: `purchase` opens the Stripe, Paddle or iyzico payment page and
  verifies the result with `GET /sdk/v1/checkouts/{id}`. `configure(webCheckout:, checkout:, successUrl:, cancelUrl:,
  openCheckoutUrl:, checkoutPollInterval:, checkoutPollTimeout:)`, `purchase(package, options: PurchaseOptions(...))`,
  `resumeCheckout()`, `usesWebCheckout`; `CheckoutMode`, `CheckoutCancellation`, `CheckoutBuyer`, `Checkout`,
  `CheckoutStatus`, `ResumeCheckoutResult`, `ResumeCheckoutStatus`. On macOS only with `webCheckout: true`. No web payment
  is started on iOS and Android; the store and Test Store flows did not change.
- `Package.webProduct`, `WebProduct`, `WebProductDetails`; `MonaryoPaywall` shows the web price, the monthly equivalent and
  the trial days, and offers a cancel button while waiting for the payment (`purchaseOptions`).
- `Store.paddle`, `Store.iyzico`, `Store.isWeb`; `MonaryoPlatform.web`, `macos`, `windows`, `linux`.
- Customer Center: `getWebManagementUrl`, `CustomerCenterActionType.manageWebSubscription`, `webManagementNotice`.
- Error codes: `return_url_not_allowed`, `buyer_required`, `already_subscribed`, `web_payments_not_configured`,
  `checkout_not_found`, `checkout_in_progress`, `checkout_rejected`, `secret_key_only`, `no_web_subscription`.
- Dependencies: `intl` for price formatting, `web` for browser access.

### Changed

- On Flutter web, Windows and Linux `configure` no longer fails with `unsupported_platform` and uses web payments instead;
  `webCheckout: false` keeps the old behavior.
- The Customer Center does not open the App Store or Google Play management page for a web subscription.
- `Store`, `MonaryoPlatform` and `CustomerCenterActionType` have new values: add them to your `switch` expressions that
  have no `default` branch.

## [1.1.0] - 2026-12-12

### Added

- Signed response verification (contract 3.7): `configure(entitlementVerification:, signingPublicKeys:)`,
  `EntitlementVerificationMode` (`disabled`, `informational`, `enforced`), `VerificationResult` and
  `CustomerInfo.verification`. `X-Monaryo-Nonce` on every request; keys are embedded or fetched with `GET /sdk/v1/keys`
  and stored on the device (re-fetched on key rotation). `cryptography` dependency for Ed25519, `crypto` for SHA-256.
- Offers (contract 3.8): `getOffers({productId})`, `StoreOffer`, `StoreOfferKind`, `purchase(package, offer:)`
  (Apple promotional offer via `POST /sdk/v1/offers/sign`, Apple win-back, Google base plan offer),
  `redeemOfferCode()`; `MonaryoOfferStore` store interface.
- Test Store (contract 3.9): `configure(useTestStore:)`, `TestStoreProductDetails`, `Package.isTestStoreProduct`,
  `TestStoreOnlyStore`; purchase via `POST /sdk/v1/test-store/purchases`, restore as a forced refresh from the server.
- Customer Center: `MonaryoCustomerCenter`, `showMonaryoCustomerCenter`, `CustomerCenterOptions`,
  `CustomerCenterStrings` (tr, en) and a pure `CustomerCenterRenderModel`.
- Native paywall: `MonaryoPaywall` widget (`contracts/paywall-v1.json`), pure `PaywallRenderModel` (locale, RTL,
  light/dark palette, placeholders), `Offering.paywall` and `Offerings.experiment`.
- Paywall events: `paywall_impression`, `paywall_close`, `purchase_started` (`POST /sdk/v1/events`), persistent
  offline queue; `trackPaywallEvent`, `flushPaywallEvents`.
- Subscriber attributes: `setAttributes`, `setEmail`, `setDisplayName`, `setPhoneNumber`, `setPushToken`,
  `setAttConsentStatus`, `setAdvertisingId` (`POST /sdk/v1/subscribers/{appUserId}/attributes`).
- Error codes: `invalid_nonce`, `offer_not_found`, `offer_not_eligible`, `test_store_disabled`,
  `signature_verification_failed`, `offer_not_supported`.
- `Store.test` store value.
- README: the data types to add to the app's privacy manifest and App Privacy answers.
- Game wallet (contract 3.10): `getWallet()`, `getWalletTransactions({currency, limit, cursor})` and
  `spendCurrency({currency, amount, reference, idempotencyKey})`; `Wallet`, `WalletBalance`, `WalletTransaction`,
  `WalletTransactionPage`, `WalletOperation`, `WalletTransactionReasons`. A spend sends the same `Idempotency-Key` on
  every automatic attempt; the key is available as `MonaryoException.idempotencyKey`.
- `MonaryoErrorCode`: `insufficientBalance`, `idempotencyKeyReused`, `clientSpendDisabled`, `currencyNotFound`,
  `balanceLimitExceeded`.
- In `enforced` mode a `429`/`5xx` response whose signature cannot be verified becomes a transient server error without its
  body being read (contract 3.7.3); every other status still requires a valid signature.

### Changed

- `getOfferings`: `country` and `appVersion` (new `configure(appVersion:)`) query parameters; the last successful response
  is cached and returned from the cache on network errors.
- SDK header `X-Monaryo-SDK: flutter/1.1.0`.
- `MonaryoException.isRetryable` is now `true` for every `5xx` response (previously only `502`, `503`, `504`).

### Fixed

- A paywall placeholder with an empty value (e.g. `{{price}}` for a priceless Test Store product) is now removed
  together with its adjacent separator, so the button no longer shows a dangling "/ year". Same rule as the JS SDK.

## [1.0.0] - 2026-12-01

### Added

- First release: support for Monaryo SDK contract v1 (`/sdk/v1/*`).
- `configure`, `getCustomerInfo`, `getOfferings`, `purchase`, `restorePurchases`, `logIn`, `logOut`,
  `customerInfoStream`.
- iOS StoreKit 2 JWS and Android Play Billing `purchaseToken` verification.
