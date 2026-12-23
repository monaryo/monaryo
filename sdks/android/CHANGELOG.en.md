# Changelog

All notable changes to the Monaryo Android SDK (`com.monaryo:monaryo-android`) are recorded in this file.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.5.0] - 2026-12-23

### Added

- In-app web checkout (contract 3.11.7): `isWebPurchaseAvailable(pkg)`, `purchaseOnWeb(activity, pkg)`. The package is sold on the payment provider's page inside the app instead of
  the store, following the console setting and country list. New error codes: `web_checkout_not_allowed`,
  `web_checkout_country_not_allowed`, `checkout_failed`.
- Exit survey (1.5.0, contract 7.1): when the paywall document has an `exitSurvey`, closing without a purchase (close button or
  back; after the exit offer also closes without a purchase, if there is one) asks "why?" in a `ModalBottomSheet`. Frequency
  (`session`/`days`, stored on the device by paywall id) and `sampleRate` are applied on the device. The chosen answer is sent as a
  `paywall_survey_response` event (`surveyOption`); "Skip" sends nothing; `onDismiss` is called once after the survey closes.
  `presentPaywall` behaves the same. New API: `PaywallDocument.exitSurvey`, `PaywallExitSurvey`, `PaywallSurveyOption`,
  `PaywallEventType.PAYWALL_SURVEY_RESPONSE`, `trackPaywallEvent(..., surveyOption)`. The "Skip" label is in 30 languages.
- Coupons in web checkout (1.5.0, contract 3.11.2): `purchaseOnWeb(activity, pkg, couponCode = "SUMMER25")`. The code is trimmed and
  omitted when empty; a coupon that cannot be applied fails before the payment page opens, as a `MonaryoException` with the server's
  `coupon_…` code (`MonaryoException.COUPON_INVALID`, `COUPON_EXPIRED`, `COUPON_PROVIDER_UNSUPPORTED`, etc.).

## [1.4.2] - 2026-12-19

### Added

- `MonaryoFlow.documentJson`: the flow document as the server sent it, as JSON text; unknown fields are kept.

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
- The paywall texts that come from the SDK (period names, error messages, video buttons) in 30 languages.

### Fixed

- Customer Center is laid out right to left in Arabic and Hebrew regardless of the app's own direction.

## [1.4.0] - 2026-12-17

### Added

- Provisional access while the server is unreachable (contract 7.7): if a purchase cannot be reported because of a network error or `5xx`, the
  transaction the store verified on the device opens the entitlement provisionally for at most 3 days. `EntitlementInfo.isProvisional` and
  `CustomerInfo.hasProvisionalEntitlements` report it; when the server is back the transaction is sent and the server's answer applies.
  `offlinePurchaseAccess` turns it on or off.
- Web purchase link (contract 3.16): `redeemWebPurchase(…)` takes the code of a buyer who paid without an identity, or the URL that opens the app, and
  attaches the purchase to the current user. New error codes: `redemption_code_invalid`, `redemption_code_expired`, `redemption_code_used`.
- `insufficient_funds` failure reason (contract 7.5): the Google Play sub-response code of a purchase error is read. A declined payment
  becomes `insufficient_funds`, a user who is not eligible for the offer becomes `offer_not_eligible`; the sub-response is written after a
  slash in `storeCode`. `code` does not change.
- Customer Center cancel and refund flow (contract 3.14): when turned on in the console, the "Cancel subscription" and "Request a
  refund" actions show an optional reason survey, an offer that fits the reason and then the store's screen. Every step can be skipped to
  go straight to the store; if the settings cannot be read within 3 seconds the store opens without waiting. When the flow is off the
  screen does not change.
  Offers: Google offer, plan change, pause (on Play's screen), support, message and timed access. Refunds are requested on Google's refund page.
- Failure reasons (contract 7.5): `MonaryoException.failureReason` and `MonaryoException.storeCode`. Every Play
  `BillingResponseCode` value and Amazon status maps to a store-independent reason (`PurchaseFailureReason` constants); `storeCode`
  is the store's raw code (`SERVICE_UNAVAILABLE(2)`, `INVALID_SKU`). Existing `code` values are unchanged.
- Purchase events (contract 3.6.1): the SDK itself queues the outcome of `purchase`, offer purchases, `changeSubscription`, the
  ready-made paywall and `restorePurchases` (`purchase_completed`, `purchase_cancelled`, `purchase_pending`, `purchase_failed`,
  `restore_completed`, `restore_failed`); `store` is `google`, `amazon`, or `test` in the Test Store. Package, paywall, experiment
  and placement context is added when present. A pending payment that completes later sends `purchase_completed`. Not sent in
  observer mode; sending events never affects the purchase result.
- Play purchases are queried again with `queryPurchasesAsync` when the app comes to the foreground (at most once a minute).
- Pending payments are also enabled for prepaid subscription plans (`PendingPurchasesParams.enablePrepaidPlans()`).
- `Monaryo.showInAppMessages(activity)`: shows Play's transactional in-app messages; when the subscription status changes,
  purchases are reported again.
- Purchases that could not be reported to Monaryo are stored on the device (at most 50 entries, 30 days) and sent again at the
  next launch or foreground; this also covers purchases the app acknowledged itself in observer mode.
- Log level: `Monaryo.logLevel` and `LogLevel` (`NONE`, `ERROR`, `WARN`, `INFO`, `DEBUG`; default `WARN`).
- The Amazon module passes Amazon's raw status on query errors (`storeCode`).
- Paywall components: countdown, video, carousel and plan tabs (`PaywallComponent.Countdown`, `Video`, `Carousel`, `Tabs`) and
  conditional visibility (`PaywallComponent.visibleWhen`). No new dependency or permission.
- Custom variables: `Monaryo.setPaywallVariables(variables)` and `PaywallDocument.variables`; `{{custom.name}}` in texts.
- Exit offer: a paywall closed without a purchase is replaced in place by a second screen (`OfferingPaywall.exitOffer`); its events
  carry `exitOffer: true`. `OfferingPaywall.linkedOfferings` holds the offering used after the countdown ends.

### Changed

- Provisional access is on by default in the `informational` verification mode: a purchase that ended with `network_error` or `5xx` because the server
  was unreachable now succeeds when the conditions hold. Set `offlinePurchaseAccess` to `false` for the old behavior. It is off by default in `enforced` mode.
- Log lines now follow `Monaryo.logLevel` instead of the `adb shell setprop log.tag.Monaryo` setting.
- A purchase that Monaryo accepted or permanently rejected in this session is not sent a second time even if Play reports it again.

### Fixed

- Paywall: a long title no longer runs under the close button; the content keeps a top inset while the button is shown.
- A paywall removed from the screen inside `onDismiss` no longer sends `paywall_close` twice.
- An expired entitlement no longer stays open on a device that has been offline for a long time: if the cached entry is older
  than three days, entitlements whose `expiresAt` has passed are not active (contract section 7). In a newer entry the server's
  last result applies.

## [1.3.0] - 2026-12-14

### Added

- Onboarding flows (contract 3.13 and 7.4): `presentFlow(activity, flowId, options, listener)`, `getFlow(flowId)`, the Compose
  `Flow(...)`, `FlowOptions`, `FlowResult` and `FlowPresentationResult`. The app asks for notification permission through
  `FlowOptions.onRequestNotifications`; unknown component types are skipped. Answer attributes are written by the server.
- `MonaryoException.FLOW_NOT_FOUND` (`flow_not_found`).
- Reserved subscriber attribute `$refundDataConsent` (consent to share data for Apple refund reviews): `SubscriberAttributeKeys.REFUND_DATA_CONSENT`.

## [1.2.0] - 2026-12-14

### Added

- Amazon Appstore (contract 3.12): the optional `com.monaryo:monaryo-android-amazon` artifact, `configure(store = Store.AMAZON)`,
  `Store.AMAZON`, `Package.amazonProduct`, `PurchaseResult.store` and `recordAmazonPurchase(...)` for observer mode.
- Plan changes: `changeSubscription(activity, pkg, replacementMode, oldProductId)`.
  On Google Play the old purchase token is found automatically and `SubscriptionReplacementMode` selects the mode.
- Observer mode: `configure(observerMode = true)`, `recordPurchase(...)`, `syncPurchases()`. The app keeps its own purchase
  code; the SDK does not finish, acknowledge or consume transactions.
- Placements: `getOfferings(placement)`, `PlacementPaywall`, `presentPaywallForPlacement` and `PaywallInfo.placement`; the cache is
  per placement and paywall events report the placement.
- Error codes: `observer_mode_enabled`, `observer_mode_required`, `no_active_subscription`.
- `trackPaywallEvent(type, offering, packageId, locale)` and `flushPaywallEvents()` for apps that draw their own paywall.
- Javadoc artifact, developer metadata and optional signing for the Maven publication.
- Web payments (contract 3.11): `Store.PADDLE`, `Store.IYZICO`, `Store.isWeb` and the informational `Package.webProduct`
  (`WebProduct`). The SDK does not start web payments; purchases are made with Google Play.
- Customer Center: if a web subscription has no management address, a text tells the user where to manage it
  (`manage.web_notice`, tr and en).

### Changed

- `Store` has new values: add them to `when` expressions that have no `else` branch.

## [1.1.0] - 2026-12-12

### Added

- Signed response verification (contract 3.7): `configure(entitlementVerification = DISABLED | INFORMATIONAL | ENFORCED,
  signingPublicKeys = …)`, `X-Monaryo-Nonce` on every `/sdk/v1` request, Ed25519 verification (Google Tink),
  `CustomerInfo.verification` (`VerificationResult`), `GET /sdk/v1/keys` key cache and key rotation.
  In `ENFORCED` mode an untrusted response raises a `signature_verification_failed` error and the cache is not updated.
- Offers (contract 3.8): `getOffers(productId)` → `List<StoreOffer>` (`OfferKind`), `purchase(activity, package, offer)`
  for Google `developer_offer`, `redeemOfferCode(context, offer)` for offer codes.
- Test Store (contract 3.9): `configure(useTestStore = true)`; price-less Test Store packages
  (`Package.isTestStoreProduct`), `POST /sdk/v1/test-store/purchases`, restore in Test Store = forced refresh from the
  server. `Store.TEST`.
- Customer Center: Compose `CustomerCenter(...)` and `CustomerCenterOptions` (support email/URL, locale,
  text overrides; tr and en texts).
- Modal presentation for bridges: `Monaryo.presentPaywall(activity, offering?, listener)` and
  `Monaryo.presentCustomerCenter(activity, options, listener)`; result `PresentationResult`
  (`Purchased`, `Restored`, `Cancelled`, `Error`).
- `Package.offerId`, `Package.introductoryPrice` (`IntroductoryPrice`), `Package.storeProductDetails`,
  `PurchaseResult.storePurchase`, `PurchaseResult.transactionId`, `PurchaseResult.isTestStore`.
- New error codes: `invalid_nonce`, `offer_not_found`, `offer_not_eligible`, `test_store_disabled`,
  `signature_verification_failed`, `offer_not_supported`.
- `maven-publish` configuration: `./gradlew :monaryo:publishToMavenLocal` produces the AAR, sources and POM.
- Game wallet (contract 3.10): `getWallet()`, `getWalletTransactions(currency, limit, cursor)` and
  `spendCurrency(currency, amount, reference, idempotencyKey)`; `Wallet`, `WalletBalance`, `WalletTransaction`,
  `WalletTransactionPage`, `WalletOperation`, `WalletTransactionReasons`. A spend sends the same `Idempotency-Key` on
  every automatic attempt; the key is available as `MonaryoException.idempotencyKey`.
- Error code constants: `INSUFFICIENT_BALANCE`, `IDEMPOTENCY_KEY_REUSED`, `CLIENT_SPEND_DISABLED`, `CURRENCY_NOT_FOUND`,
  `BALANCE_LIMIT_EXCEEDED`.
- In `ENFORCED` mode a `429`/`5xx` response whose signature cannot be verified becomes a transient server error without its
  body being read (contract 3.7.3); every other status still requires a valid signature.

### Changed

- The default offer of a subscription package is now chosen from the offers Play presents to the subscriber: the offer with
  the longest free trial, otherwise the offer with the lowest introductory price, otherwise the base plan. Offers tagged
  `monaryo-ignore-offer` are not selected by default. The same offer token is used for the purchase.
- Paywall: when `onDismiss` is provided, the system back button behaves like the close button (`paywall_close` + `onDismiss`);
  the back button is ignored while a purchase or restore is in progress.
- `X-Monaryo-SDK` header `kotlin/1.1.0`.
- New dependencies: `com.google.crypto.tink:tink-android:1.24.0`; `androidx.activity:activity-compose:1.8.2`
  (previously pulled in transitively via material3, now declared directly).

### Fixed

- The paywall's `{{trialDays}}` and trial CTA are now also filled for subscriptions whose free trial is defined as an offer
  in Play Console (rather than on the base plan).
- A paywall placeholder with an empty value (e.g. `{{price}}` for a priceless Test Store product) is now removed
  together with its adjacent separator, so the button no longer shows a dangling "/ year". Same rule as the JS SDK.

## [1.0.0] - 2026-12-01

### Added

- Contract v1 client: `Monaryo.configure(context, apiKey, appUserId?, baseUrl?, consumableProductIds)`;
  rejection of secret keys (`msk_`), persistent anonymous ID (`$anon:<uuid>`).
- `getCustomerInfo(forceRefresh)` (5-minute cache, last value when offline) and `customerInfoFlow` (`StateFlow`).
- `getOfferings()`: matching of the `/offerings` response with Play `ProductDetails` (`productId:basePlanId`), local
  prices, experiment information, offline cache.
- `purchase(activity, package)`: Play Billing 8.3.0 purchase flow, `POST /sdk/v1/purchases` verification,
  acknowledgement on the server, consumption of consumable products after verification, automatic reporting of pending
  and out-of-flow transactions.
- `restorePurchases()`, `logIn(appUserId)` / `logOut()`.
- Attributes: `setAttributes` and the `setEmail`, `setDisplayName`, `setPhoneNumber`, `setPushToken`,
  `setAdvertisingId` shortcuts; client-side validation.
- Native Compose paywall (`Paywall(offering = …)`, paywall-v1 schema): placeholders, locale and RTL, light/dark
  palette, accessibility; `paywall_impression`, `paywall_close`, `purchase_started` events and a persistent event queue.
- Type-safe `MonaryoException` (contract error codes, `traceId`, `fields`), retry with exponential backoff for
  `429/502/503/504`.
