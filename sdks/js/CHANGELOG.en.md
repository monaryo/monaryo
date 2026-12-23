# Changelog

Notable changes to the `@monaryo/sdk` package are recorded in this file.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versioning follows
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.5.0] - 2026-12-23

### Added

- Exit survey (contract 7.1, 1.5.0): if the paywall document has an `exitSurvey`, closing without a purchase (close button or Escape) opens a
  "why?" question as a `role="dialog"` on top of the page. If an exit offer is due it comes first; the survey is asked only when that also
  closes without a purchase. Frequency `session` (once per page session) or `days` (once per that many days in this browser, stored in
  `localStorage` by paywall id) and `sampleRate` (percent, 100 when omitted) are applied on the device. An option sends a
  `paywall_survey_response` event with the main paywall's fields; "Skip" and Escape send nothing; `onClose` is called once when the survey
  closes. Focus moves to the question, Tab stays inside the dialog, and it is mirrored in right-to-left languages. The "Skip" label ships in
  30 languages.
- Events: the `paywall_survey_response` type and the `surveyOption` field (`PaywallEventInput`, `PaywallEvent`); `surveyOption` is sent only
  with that type.
- `PaywallDocument.exitSurvey` and the `PaywallExitSurvey`, `PaywallExitSurveyOption` types.
- Coupons on web checkout: `purchase(package, { couponCode })` sends the code in the `POST /sdk/v1/checkouts` body (trimmed, omitted when
  empty). A coupon that cannot be applied opens no session and throws a `MonaryoError` with the `coupon_…` code (`coupon_invalid`,
  `coupon_expired`, `coupon_not_applicable` …).

### Changed

- A document with an `exitSurvey` and `closeButton: false` is invalid (`invalid_paywall_document`).

## [1.4.2] - 2026-12-19

### Changed

- Version aligned with the other SDKs at 1.4.2; the API is unchanged.

## [1.4.1] - 2026-12-19

### Added

- Customer Center texts in 30 languages: tr, en, de, fr, es, pt, it, ar, ru, ja, he, nl, pl, uk, ro, cs, hu, el, bg, sv, da, nb, fi, zh, ko, hi, id, vi, th, az. Previously only Turkish and English.
  The region is dropped and languages missing from the SDK fall back to English; text overrides work as before.
- The `CustomerCenterLocale` type now covers 30 languages; `CustomerCenterModel.dir` is `rtl` in Arabic and Hebrew.

## [1.4.0] - 2026-12-17

### Added

- Web purchase link (contract 3.16): `redeemWebPurchase(…)` takes the code of a buyer who paid without an identity, or the URL that opens the app, and
  attaches the purchase to the current user. New error codes: `redemption_code_invalid`, `redemption_code_expired`, `redemption_code_used`.
- `@monaryo/sdk/server`: `createWebLinkUrl` creates the user-specific URL of an identified purchase link (contract 4.7); `redeemWebPurchase` attaches
  an anonymous web purchase to a user with the code or the checkout ID.
- Webhook (`@monaryo/sdk/server`): the `subscriber.cancellation_scheduled` and `subscriber.consent_rescinded` types; `data.transaction` carries the
  refund reason and partial refund amount (`refundReason`, `refundSource`, `refundedMicros`, `refundPercentage`), the commitment (`commitment`,
  `cancellationScheduled`), `offerPeriod`, `purchaseType` and `addOnProductIds`.
- `insufficient_funds` failure reason constant (contract 7.5): the reason the Android SDK reports for insufficient funds.
- Customer Center cancel and refund flow (contract 3.14): when turned on in the console, the "Cancel subscription" and "Request a
  refund" actions show an optional reason survey, an offer that fits the reason and then the store's screen. Every step can be skipped to
  go straight to the store; if the settings cannot be read within 3 seconds the store opens without waiting. When the flow is off the
  screen does not change.
  On the web only offers that need no purchase (pause, support, message, timed access) are shown.
- `getCustomerCenterConfig`, `trackCustomerCenterEvent`, `claimCustomerCenterAccess` and `CustomerCenterFlowSession` for apps that build
  their own screen.
- `CustomerCenterWebhookEventType` and `CustomerCenterEventData` types. `verifyWebhook` returns `customer_center.*` events with type
  `unknown` and the raw data.
- Purchase attempt events (contract 3.6.1): the result of a web payment (`stripe`, `paddle`, `iyzico`) and of a Test Store purchase is
  written to the event queue automatically as `purchase_completed`, `purchase_cancelled`, `purchase_pending` or `purchase_failed`; in
  `redirect` mode `resumeCheckout()` reports the result once on return. With the Test Store, `restorePurchases` sends
  `restore_completed` / `restore_failed`. Sending the event neither changes nor delays the purchase result.
- `trackPaywallEvent` also accepts purchase attempt events (for apps that run their own purchase flow); `store`, `productId`,
  `errorCode` and `storeCode` are validated with the contract rules. New types: `PurchaseEventInput`, `PurchaseEvent`,
  `PurchaseEventType`, `PurchaseEventStore`.
- Purchase failure reasons (contract 7.5): `MonaryoError.failureReason` and `MonaryoError.storeCode` (both optional; `null` when not
  given) and the `PurchaseFailureReason` type. Web payments produce `cancelled`, `pending` and `store_problem`; the Test Store produces
  `product_not_available` for a package without a product. Existing `code` values did not change.
- Log level: `MonaryoConfig.logLevel` and `Monaryo.logLevel` (`none`, `error`, `warn`, `info`, `debug`; default `warn`) and the
  `LogLevel` type. Every console line of the SDK (including the built-in renderers) follows this setting.
- Webhook (`@monaryo/sdk/server`): the `subscriber.paused`, `subscriber.price_change` and `subscriber.product_change_scheduled` types;
  the `paused`, `price_change` and `product_change_scheduled` reasons; the `data.transaction` summary (`WebhookTransaction`,
  `WebhookPriceChange`; all fields optional). An unrecognized field, value or type does not reject the event.
- Paywall components: countdown, video, carousel, plan tabs and conditional visibility (`PaywallCountdownComponent`,
  `PaywallVideoComponent`, `PaywallCarouselComponent`, `PaywallTabsComponent`, `visibleWhen`). No new dependency.
- Custom variables: `monaryo.setPaywallVariables(variables)` and the `variables` option of `renderPaywall`; `{{custom.name}}` in texts.
- Exit offer: a paywall closed without a purchase is replaced in place by a second screen (`OfferingPaywall.exitOffer`); its events
  carry `exitOffer: true` and `onClose` is called when the second screen closes. The `offeringPrices` option of `renderPaywall`
  provides price texts for offerings reached through the countdown or the exit offer.

### Fixed

- Paywall: a long title no longer runs under the close button; the content keeps a top inset while the button is shown.
- An expired entitlement no longer stays open on a device that has been offline for a long time: if the cached entry is older
  than three days, entitlements whose `expiresAt` has passed are not active (contract section 7). In a newer entry the server's
  last result applies.

## [1.3.0] - 2026-12-14

### Added

- Onboarding flows (contract 3.13 and 7.4): `presentFlow(flowId, options)`, `renderFlow(container, flow, options)`, `getFlow(flowId)`,
  `trackFlowEvent(...)`, `FlowSession`, `parseFlowDocument` and `FlowResult`. The app asks for notification permission through
  `onRequestNotifications`; unknown component types are skipped. Answer attributes are written by the server.
- The `flow_not_found` error code.
- Reserved subscriber attribute `$refundDataConsent` (consent to share data for Apple refund reviews).

## [1.2.0] - 2026-12-14

### Added

- The `'amazon'` store value and the Customer Center `storeAmazon` text: a subscription bought on Android through the Amazon Appstore appears with
  the right name. Amazon purchases do not exist on the web.
- Placements: `getOfferings({ placement })`, `renderPlacementPaywall(container, placement, options)` and
  `OfferingPaywall.placement`; the cache is per placement and paywall events report the placement.
- `getCachedCustomerInfo()`: the last value on the device, without a network call.
- Web payments (contract 3.11): `purchase(package, options?)` opens the Stripe, Paddle or iyzico payment page (`redirect`,
  `popup` or `openCheckoutUrl`); `resumeCheckout()` reads the result from the server on return and starts automatically
  during `configure`. The `Idempotency-Key` is stored before the request; a network error or a closed tab does not open a
  second checkout session.
- Configuration: `checkout`, `successUrl`, `cancelUrl`, `openCheckoutUrl`, `checkoutPollIntervalMs`, `checkoutPollTimeoutMs`.
- `Package.webProduct` (`products.web`) and `Package.product` filled with the web price; `Store` values `paddle`, `iyzico`.
- `renderPaywall`: the web price, monthly equivalent and trial days are shown automatically and the CTA starts the payment
  (`purchaseOptions`).
- Customer Center: web subscription texts, `getWebManagementUrl` and the "Manage web subscription" action (tr, en).
- `@monaryo/sdk/server`: `createManagementSession(appUserId, { returnUrl })`.
- Error codes: `purchase_cancelled`, `purchase_in_progress`, `payment_pending`, `store_error` and the server codes
  `return_url_not_allowed`, `buyer_required`,
  `already_subscribed`, `web_payments_not_configured`, `checkout_not_found`,
  `checkout_in_progress`, `checkout_rejected`, `secret_key_only`, `no_web_subscription`.

### Changed

- An older subscriber response that was already on its way no longer overwrites a cache with a newer `requestedAt`.

## [1.1.0] - 2026-12-12

### Added

- Signed response verification (trusted entitlements, contract 3.7): `configure({ entitlementVerification, signingPublicKeys })`.
  Default `informational`; an 18-byte random `X-Monaryo-Nonce` is sent on every `/sdk/v1` request (except `/sdk/v1/keys`),
  and the Ed25519 signature is verified with Web Crypto. Added `CustomerInfo.verification`
  (`notRequested | verified | failed`); the cached value carries the result from the time it was saved.
- In `enforced` mode an untrusted response throws `signature_verification_failed` (status 0, `detail` = reason) and the cache
  is not updated; this includes customer info, offerings, offer eligibility and Test Store responses.
- Signing keys: an embedded key (`signingPublicKeys`) or a key fetched with `GET /sdk/v1/keys` on first use and kept in
  storage (TOFU); on an unknown key ID the endpoint is re-fetched (at most once per minute for the same ID).
- Low-level helpers: `verifyResponseSignature`, `buildSignatureMessage`, `computeSigningKeyId`,
  `isEd25519Supported`, `SIGNATURE_VERSION`, `SIGNATURE_MAX_CLOCK_SKEW_MS`.
- Offers (contract 3.8): `getOffers(productId?)` → `StoreOffer[]`, and for offer codes
  `openOfferCodeRedemption(offer)` and `offerRedemptionUrl(offer)`.
- Test Store (contract 3.9): with `configure({ useTestStore: true })`, packages are returned with a price-less Test Store product
  (`Package.product`, `StoreProduct.isTestStoreProduct`); `purchase(package)` →
  `POST /sdk/v1/test-store/purchases` (period mapping from the package ID), `PurchaseResult` and `StoreTransaction`.
- `restorePurchases()`: force-refreshes the `CustomerInfo` value from the server.
- `purchaseWithTestStore`, `onPurchaseCompleted`, `onRestoreCompleted`, `onError` options for `renderPaywall`.
- Customer Center: framework-agnostic DOM renderer `renderCustomerCenter(container, options)` and pure view model
  `buildCustomerCenterModel` (tr/en texts, light/dark theme, accessibility).
- Known error codes: `invalid_nonce`, `offer_not_found`, `offer_not_eligible`, `test_store_disabled`,
  `transaction_not_found`, `entitlement_not_found`, `signature_verification_failed`,
  `signature_verification_unavailable`, `store_not_available`, `product_not_available`.
- `CHANGELOG.md`.
- Game wallet (contract 3.10): `getWallet()`, `getWalletTransactions({ currency?, limit?, cursor? })` and
  `spendCurrency({ currency, amount, reference?, idempotencyKey? })`. A spend sends the same `Idempotency-Key` on every
  automatic attempt (including network errors); the key is available as `MonaryoError.idempotencyKey`.
- Server (`@monaryo/sdk/server`, contract 4.5): `getWallet`, `getWalletTransactions`, `spendCurrency`, `grantCurrency`,
  `revokeCurrency`.
- Webhook types: `wallet.credited`, `wallet.debited`, `wallet.refunded` (`WalletWebhookEvent`).
- Known error codes: `insufficient_balance`, `idempotency_key_reused`, `client_spend_disabled`, `currency_not_found`,
  `balance_limit_exceeded`.
- In `enforced` mode a `429`/`5xx` response whose signature cannot be verified becomes a transient server error without its
  body being read (contract 3.7.3); every other status still requires a valid signature.

### Changed

- `X-Monaryo-SDK` header `js/1.1.0`.
- Added `test` to the `Store` type for Test Store transactions.
- In the `CustomerInfo` value returned by the server SDK, `verification` is always `notRequested` (`msk_` responses
  are not signed; the server client does not verify).
- `verifyWebhook` no longer rejects unknown event types with `invalid_payload`; it returns them with `type: 'unknown'`,
  `rawType` and raw `data` (`UnknownWebhookEvent`). The `WebhookEvent` union grew: TypeScript code reading subscriber
  fields must narrow `event.type` to a `subscriber.*` type.

## [1.0.0] - 2026-12-01

### Added

- Contract v1 browser client: `Monaryo.configure` (`msk_` is rejected), `getCustomerInfo`, `getOfferings`
  (`country`/`appVersion` for experiment audiences), `logIn` / `logOut`, anonymous ID, `subscribe` listener.
- 5-minute cache, fallback to the offline cache, retry with exponential backoff for `429/502/503/504`.
- Attributes: `setAttributes`, `setEmail`, `setDisplayName`, `setPhoneNumber` and client-side validation.
- Paywall: `parsePaywallDocument`, `buildPaywallModel`, `renderPaywall` (web preview, RTL, theme, accessibility)
  and paywall events (`trackPaywallEvent`, offline queue, `flushPaywallEvents`).
- Custom storage abstraction (`MemoryStorage`, `LocalStorageAdapter`).
- Node server SDK (`@monaryo/sdk/server`): `MonaryoServer.getSubscriber`, `setAttributes` and `verifyWebhook`.
- ESM and CommonJS outputs, TypeScript types.
