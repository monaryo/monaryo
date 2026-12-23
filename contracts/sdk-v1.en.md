# Monaryo SDK Contract v1

This document defines the surface that the Monaryo API exposes to client SDKs (Swift, Kotlin, Flutter, TypeScript; and
React Native, Capacitor, Unity and Kotlin Multiplatform, which wrap Swift/Kotlin).
The backend (`services/api`, domain `purchases`) and all SDKs follow this document exactly. Field names are camelCase.

## 1. Authentication and common rules

- Base URL: set through the SDK configuration. The default is `https://api.monaryo.com`; for local development, `http://localhost:8080`.
- Every request carries an `Authorization: Bearer <key>` header.
  - A **public key** starts with `mpk_`. It is embedded in the app and can only call `/sdk/v1/*` endpoints.
  - A **secret key** starts with `msk_`. It is used on servers only; the mobile/web SDKs refuse to be initialized with an `msk_` key.
  - The key determines the application and the environment (`sandbox` / `production`); the client does not send the environment separately.
- SDKs send these headers with every request:
  - `X-Monaryo-SDK: <language>/<version>`. Examples: `swift/1.5.0`, `kotlin/1.5.0`, `flutter/1.5.0`, `js/1.5.0`, `unity/1.5.0`.
    React Native, Capacitor and Kotlin Multiplatform send the header of the Swift/Kotlin SDK in their native layer.
  - `X-Monaryo-Platform: ios | android | web | macos | windows | linux | server`. A desktop client reports its own operating
    system. The server treats an unknown value as empty without returning an error.
- The `Idempotency-Key` header is optional on `POST` requests. A second request with the same key returns the same result.
  On wallet endpoints that change a balance (3.10, 4.5) and when opening a checkout (3.11.2) the header is **required**.
- Times are in ISO 8601 UTC format (`2026-12-12T09:30:00Z`). Currencies are ISO 4217; amounts are returned as `priceMicros` (integer, units × 1,000,000).
- The recommended timeout is 15 s. `429`, `502`, `503` and `504` responses are attempted at most 3 times with exponential backoff. Other `4xx` responses are not retried.
- Browser access (CORS): `/sdk/v1/*` endpoints are open to every origin (`Access-Control-Allow-Origin: *`; no cookies are used). You do
  not need to register your website's domain in Monaryo. `/server/v1/*` and console endpoints are not open to customer sites;
  a secret key (`msk_`) is never used in a browser.

### Error body

```json
{ "status": 422, "code": "validation_failed", "title": "Unprocessable Entity", "detail": "", "fields": { "appUserId": "required" }, "trace_id": "6a94…" }
```

SDKs produce a type-safe error object that carries `code`, `status` and `trace_id`. Known `code` values:

| code | status | meaning |
|---|---|---|
| `invalid_json` | 400 | The body could not be read, is not valid JSON or contains an unknown field |
| `body_required` | 400 | An empty body was sent to an endpoint that expects a JSON body |
| `body_too_large` | 413 | The request body exceeds the server's general upper limit |
| `invalid_api_key` | 401 | The key is missing, invalid or revoked |
| `public_key_not_allowed` | 403 | A `/server/v1` endpoint that requires a secret key was called with a public key (`/sdk/v1/metrics*` returns `invalid_api_key` in this case) |
| `validation_failed` | 422 | Field validation failed; `fields` is populated |
| `subscriber_not_found` | 404 | The subscriber does not exist (secret key endpoints only) |
| `store_verification_failed` | 422 | The store signature/record could not be verified |
| `store_not_configured` | 409 | The required store credentials are not configured for this app |
| `store_unavailable` | 503 | The store API is temporarily not responding; the request can be retried |
| `product_not_configured` | 422 | The product is not defined in Monaryo |
| `environment_mismatch` | 422 | A production transaction was sent with the key of a sandbox app. A production app accepts sandbox transactions (App Store review purchases through the sandbox) and marks them `isSandbox: true` |
| `rate_limited` | 429 | Rate limit |
| `usage_quota_exceeded` | 429 | The workspace exceeded its plan quota or the spike rule and its owner chose to throttle/block; wait for `Retry-After`. Only deferrable requests (events, attributes, wallet transactions, the server offerings list) can receive this; entitlement checks and purchase verification never do |
| `transaction_not_found` | 404 | The transaction does not exist or does not belong to this subscriber (secret key endpoints only) |
| `entitlement_not_found` | 404 | The entitlement is not defined in the app |
| `store_action_unsupported` | 409 | The store does not make this action available to developers (e.g. Apple refunds); `detail` contains guidance |
| `store_action_failed` | 422 | The store rejected the refund, cancel or extend request; `detail` contains the store's explanation (secret key endpoints only) |
| `subscription_not_active` | 409 | The transaction is not an active subscription (for cancel / extend) |
| `web_payments_not_configured` | 409 | No web payment provider is connected, or its key is no longer valid (see 3.11) |
| `return_url_not_allowed` | 422 | The origin of the return URL is not in the allowed list in the console; `fields` says which URL |
| `buyer_required` | 422 | iyzico requires buyer details; `fields` lists the missing ones |
| `already_subscribed` | 409 | The user has an active web subscription to this product |
| `checkout_in_progress` | 409 | The previous request with the same `Idempotency-Key` is still running; retry after a few seconds **with the same key** |
| `checkout_rejected` | 422 | The provider rejected the checkout; `detail` contains the provider's error code, and retrying does not change the result |
| `checkout_not_found` | 404 | The checkout does not exist or belongs to another subscriber |
| `no_web_subscription` | 404 | There is no web subscription to manage (secret key only) |
| `checkout_not_completed` | 409 | The payment is not complete yet; the purchase cannot be attached to a user (secret key only, 4.7) |
| `redemption_code_invalid` | 404 | The redemption code is wrong or unknown (see 3.16) |
| `redemption_code_expired` | 409 | The redemption code expired; reloading the payment result page gives a new one |
| `redemption_code_used` | 409 | The web purchase is attached to another user |
| `web_link_not_found`, `web_link_anonymous` | 404, 409 | The purchase link does not exist; the link is not in identified mode (secret key only, 4.7) |
| `coupon_invalid`, `coupon_expired`, `coupon_limit_reached`, `coupon_customer_limit` | 422 | The coupon does not exist or is off; outside its validity period; the total or per-user limit is reached (see 3.11.2) |
| `coupon_not_applicable`, `coupon_currency_mismatch`, `coupon_amount_too_high`, `coupon_provider_unsupported`, `coupon_duration_unsupported`, `coupon_trial_unsupported` | 422 | The coupon cannot be applied to this product, currency or provider (see 3.11.2) |
| `coupon_provider_permission` | 409 | The Stripe key has no write permission for coupons |
| `secret_key_only` | 403 | The endpoint can be called only with a secret key (3.11.4) |
| `invalid_nonce` | 400 | The `X-Monaryo-Nonce` format is invalid (see 3.7) |
| `offer_not_found` | 404 | The offer is not registered in the app (see 3.8) |
| `offer_not_eligible` | 403 | The subscriber is not eligible for the offer, or the offer is inactive/outside its validity period |
| `test_store_disabled` | 409 | The Test Store is turned off for the app (see 3.9) |
| `currency_not_found` | 404 | The virtual currency is not defined in the game or is archived (see 3.10) |
| `insufficient_balance` | 409 | The wallet balance is insufficient; the balance did not change |
| `client_spend_disabled` | 403 | The currency cannot be spent from the app; the server spends it with a secret key |
| `idempotency_key_reused` | 409 | The same `Idempotency-Key` was used with a different request |
| `balance_limit_exceeded` | 409 | The operation exceeds the wallet's upper limit |
| `metric_not_found` | 404 | The metric is not defined (see 4.6) |
| `use_cohorts_endpoint` | 422 | A cohort metric was requested through the series or proof endpoint; use `GET /sdk/v1/metrics/cohorts` (see 4.6) |
| `secrets_not_configured` | 409 | No encryption key is configured on the server; the personal attribute could not be stored (see 3.5) |
| `internal_error` | 500 | Unexpected server error; provide the `trace_id` value to support |
| `approval_required` | 202 | A state, not an error body: the operation was sent for four-eyes approval; the response is `{ "status": "pending_approval", "approvalRef": "apr_…" }` |

**Client** codes that SDKs produce without contacting the server (status is `0` or empty):

| code | meaning |
|---|---|
| `signature_verification_failed` | The response signature could not be verified in `enforced` mode (see 3.7.3) |
| `offer_not_supported` | The offer cannot be used on this platform / operating system version / in the Test Store (e.g. an Apple offer on Android, win-back before iOS 18) |
| `offer_not_eligible` | This server code is also produced on the client: StoreKit/Play does not present the offer to this user |
| `presentation_unavailable` | The prebuilt screen (paywall, Customer Center, offer code sheet) cannot be shown in this environment, or another screen is already open |
| `store_not_available` | There is no app store in this environment, the package has no web product (3.11) and the Test Store is off (web, desktop, Unity Editor) |
| `purchase_cancelled` | The user gave up the purchase or the web payment |
| `payment_pending` | The web payment is not settled yet (3.11.3); the entitlement is unlocked once the payment is final |

In 1.x, the code for a paywall that cannot be rendered differs by platform (Swift `paywall_unavailable`, Kotlin
`paywall_not_available`); the wrappers (React Native, Capacitor, Unity, Kotlin Multiplatform) merge both into the same value. New
versions keep these names (backward compatibility).

## 2. User identity

- `appUserId`: the developer's own user ID. 1–128 characters; `[A-Za-z0-9._:@-]`.
- Anonymous user: on first launch the SDK generates `$anon:<uuid-v4>` and stores it persistently on the device.
- `logIn(appUserId)` links the anonymous ID to the real ID (`/identify`). `logOut()` generates a new anonymous ID.

## 3. Endpoints (public key)

### 3.1 `GET /sdk/v1/subscribers/{appUserId}`

Returns the subscriber's entitlements. If the subscriber does not exist, it is created and `200` is returned with empty entitlements; the first-seen time is recorded.
`appUserId` is percent-encoded in the URL.

Response `200`:

```json
{
  "subscriber": {
    "appUserId": "user_42",
    "originalAppUserId": "$anon:3f1c…",
    "firstSeenAt": "2026-12-01T10:00:00Z",
    "requestedAt": "2026-12-12T09:30:00Z",
    "managementUrl": "https://apps.apple.com/account/subscriptions",
    "entitlements": {
      "premium": {
        "identifier": "premium",
        "isActive": true,
        "productId": "com.acme.premium.annual",
        "store": "apple",
        "periodType": "normal",
        "purchasedAt": "2026-12-01T10:05:00Z",
        "expiresAt": "2027-12-01T10:05:00Z",
        "willRenew": true,
        "isSandbox": false,
        "billingIssueDetectedAt": null,
        "unsubscribeDetectedAt": null
      }
    },
    "subscriptions": [
      {
        "productId": "com.acme.premium.annual",
        "store": "apple",
        "status": "active",
        "periodType": "normal",
        "purchasedAt": "2026-12-01T10:05:00Z",
        "originalPurchasedAt": "2026-12-01T10:05:00Z",
        "expiresAt": "2027-12-01T10:05:00Z",
        "willRenew": true,
        "isSandbox": false,
        "priceMicros": 59990000,
        "currency": "USD"
      }
    ],
    "nonSubscriptions": [
      { "productId": "com.acme.coins.100", "store": "google", "purchasedAt": "2026-12-03T08:00:00Z", "transactionId": "GPA.1234-5678", "isSandbox": false }
    ]
  }
}
```

- The `entitlements` map contains **every** entitlement defined in the app. For inactive entitlements `isActive` is `false`, but the details of the last purchase that unlocked the entitlement are kept. If there has never been a purchase, the entitlement is absent from the map.
- Field values:
  - `periodType`: `normal`, `trial` or `intro`.
  - `store`: `apple`, `google`, `amazon` (see 3.12; `managementUrl: null`), `stripe`, `paddle`, `iyzico` (web payment, see 3.11; `managementUrl: null`), `test` (Test Store, see 3.9; always `isSandbox: true`, `managementUrl: null`)
    or `promotional` (entitlement records only, see 4.2). SDKs decode an unknown value as `unknown`.
  - `status`: `active`, `in_grace_period`, `in_billing_retry`, `paused`, `expired` or `revoked`.
- An entitlement is active when a product that unlocks it has a valid transaction, the transaction has not been revoked/refunded, and one of these conditions holds:
  - it has not expired,
  - it is in the `in_grace_period` state,
  - it is a one-time product (until its period ends if it has an `accessPeriod`).

### 3.2 `POST /sdk/v1/purchases`

Reports a purchase made on the device to Monaryo. Monaryo verifies the transaction with the store, records it and returns the up-to-date subscriber.
This call is made after a purchase and, during "Restore purchases", for each transaction.

Apple (StoreKit 2) body:

```json
{ "appUserId": "user_42", "store": "apple", "signedTransaction": "<JWS: Transaction.jwsRepresentation>" }
```

Google (Play Billing) body:

```json
{ "appUserId": "user_42", "store": "google", "productId": "premium_annual", "purchaseToken": "<Purchase.purchaseToken>", "isSubscription": true }
```

The Amazon Appstore body (`receiptId`, `amazonUserId`) is in section 3.12.

Optional fields: `presentedOfferingId` and `priceMicros` + `currency` (the local price reported by StoreKit/Billing; used for revenue reporting).

- Response `200`: the same `{ "subscriber": … }` as in 3.1.
- For Apple, Monaryo verifies the JWS signature against the Apple root certificate chain. If the app's bundle ID does not match, `store_verification_failed` is returned.
- For Google, Monaryo looks up the token through the Play Developer API and acknowledges unacknowledged purchases. The SDK does not acknowledge on the client as well; consuming consumable products (`consume`) is the SDK's job.
- In observer mode (`observerMode: true`, `store: google` only) Monaryo does **not** acknowledge the Play purchase; acknowledging,
  consuming and finishing App Store transactions stay with the app. Play refunds purchases that are not acknowledged within three days. The field is sent only in this mode.
- Plan changes on Play: the new purchase's `linkedPurchaseToken` points to the old subscription. Once the new plan is active Monaryo closes the old
  subscription, entitlements do not overlap and the revenue is reported as `subscriber.product_change`. With a change deferred to the end of the period (`DEFERRED`)
  Play returns the new token with the **old** product ID until renewal; entitlements come from the old product until then.
- Sending the same transaction again does not create a new record; the response is the same.
- If the transaction belongs to another `appUserId`, the result depends on the app's **transfer behavior** (`transferBehavior`, chosen per app in the console):
  - `keep_with_original`: the entitlement stays with the transaction's original owner and the response is still `200`. The response's `subscriber` field shows the requesting user, who does not see the entitlement; a `transferred: false` field is added. (The 1.0 behavior; the default for existing apps.)
  - `transfer_to_new`: the whole transaction chain is moved to the requesting user, `transferred: true` is added to the response and a `subscriber.transfer` event is produced for the previous owner. This is the default for newly created apps.
  - `transfer_if_no_active`: the chain is moved if it is not an active subscription (`transferred: true`); if it is an active subscription, it stays with the original owner (`transferred: false`). One-time products do not block the transfer.

### 3.3 `POST /sdk/v1/subscribers/{appUserId}/identify`

Body `{ "newAppUserId": "user_42" }`.

- If `{appUserId}` is anonymous (starts with `$anon:`) and `newAppUserId` has not been seen before, the anonymous subscriber is moved to the new ID. `originalAppUserId` remains the anonymous ID.
- If `newAppUserId` already exists, the anonymous subscriber's transactions are moved to it.
- Switching from a non-anonymous ID to another ID does not merge anything; it only returns the subscriber of the new ID.
- Response `200`: `{ "subscriber": …, "created": true|false }`. Here `created` indicates whether a new subscriber was created for `newAppUserId`.

### 3.4 `GET /sdk/v1/offerings?appUserId=user_42`

The packages to show on the sales screen. For App Store and Google Play products it does **not** include prices: the SDK gets the price
locally from StoreKit/Play Billing. For web products the price is in `products.web` (3.11.1).

```json
{
  "currentOfferingId": "default",
  "offerings": [
    {
      "identifier": "default",
      "description": "Standard offering",
      "metadata": {},
      "packages": [
        { "identifier": "$annual", "platformProductIds": { "apple": "com.acme.premium.annual", "google": "premium_annual:annual-base" } },
        { "identifier": "$monthly", "platformProductIds": { "apple": "com.acme.premium.monthly", "google": "premium_monthly:monthly-base" } }
      ]
    }
  ]
}
```

- Every package also has a `products` object: `{ "apple": { "productId" } | null, "google": { "productId" } | null, "web": {…} | null }`.
  `platformProductIds` stays unchanged for backward compatibility and does not include the web product. For a package that has only a web product,
  `platformProductIds` is an empty object; an SDK that does not make web purchases skips that package.
- Google product IDs have the form `productId:basePlanId`. A one-time product has only `productId`.
- Package identifiers:
  - Predefined: `$annual`, `$six_month`, `$three_month`, `$two_month`, `$monthly`, `$weekly`, `$lifetime`.
  - Any other custom identifier can also be used.

#### 3.4.1 Paywall and experiment (backward-compatible additional fields)

Optional query parameters (for experiment audiences and targeting): `country` (device region, ISO 3166-1 alpha-2, e.g. `TR`) and
`appVersion` (app version, e.g. `1.4.0`). The platform is read from the `X-Monaryo-Platform` header.

An offering linked to a paywall published in the console (with four-eyes approval) has a `paywall` field. If there is no paywall the field
is **not sent at all**; older SDKs ignore unknown fields.

```json
{
  "currentOfferingId": "default",
  "offerings": [
    {
      "identifier": "default",
      "description": "Standard offering",
      "metadata": {},
      "packages": [ … ],
      "paywall": {
        "id": "default",
        "version": 3,
        "experimentId": "5f0c…",
        "variant": "b",
        "document": { "schemaVersion": 1, "defaultLocale": "tr", "…": "contracts/paywall-v1.json" }
      }
    }
  ],
  "experiment": { "id": "5f0c…", "variant": "b" }
}
```

- `paywall.document` conforms to the `contracts/paywall-v1.json` schema (example: `contracts/examples/paywall-v1.example.json`).
  If `schemaVersion` is higher than the SDK recognizes, `/offerings` still succeeds; the SDK returns an
  "unsupported schema" error when it tries to render the paywall (offerings and packages are not affected).
- `experimentId` and `variant` are present only if the subscriber is assigned to an experiment; otherwise the fields are not sent. The top-level
  `experiment` field is also sent only in that case.
- **Experiment assignment** (when `appUserId` is given): if the subscriber is in the experiment's audience (country, platform, app version) and
  falls within the traffic percentage, they are assigned to a variant deterministically with the hash
  `SHA-256("<experimentId>:<round>:<appUserId>")`, and the assignment is stored permanently. On later requests the stored assignment
  applies (even if the audience, the traffic or the variant shares change). If an anonymous ID is linked to a real ID with `logIn`, the assignment moves with the subscriber.
- **Variants:** an experiment can have 2–10 variants; `variant` is one of the letters `a`–`j` and `a` is control. The SDK does not interpret the
  value, it sends it back unchanged in events. The first 8 bytes of the hash (big-endian) are taken modulo 10000; the variant is the one whose
  range, with the shares laid out in variant order, contains the remainder.
- **Settings that narrow eligibility:** an experiment can be linked to a saved audience; at most one experiment of the same exclusion group
  applies to a subscriber; subscribers in the workspace's holdout group enter no experiment. An existing assignment takes precedence over all of these.
- If the variant is linked to a different offering, `currentOfferingId` is the variant's offering for that subscriber.
- A request made with a secret key does not create a new subscriber or a new assignment; it only reads an existing assignment. In a paused
  experiment everyone gets the control variant (A) without experiment information; assignments are not deleted and apply unchanged when the experiment is resumed.
- A subscriber who is not in the experiment gets the control variant (A) without experiment information. In an experiment whose winner has been published (completed),
  everyone gets the winning variant.
- The SDK stores the last successful `/offerings` response (including the paywall document) on the device; when there is no network the paywall is rendered from the cache.
- **Exit offer (1.4.0):** if the document defines an `exitOffer` and it can be used, the server resolves it as `paywall.exitOffer`:

  ```json
  "exitOffer": {
    "offeringId": "last_chance",
    "frequency": { "type": "days", "days": 7 },
    "paywall": { "id": "exit", "version": 2, "document": { "…": "contracts/paywall-v1.json" } }
  }
  ```

  `frequency.type` is `session` (once per app launch; no `days`) or `days` (once every `days` days). Without `paywall` the SDK draws
  the same document with the packages of the `offeringId` offering. If the target paywall is not published in this environment or the
  offering is not in the response, the field is absent. The exit screen does not take part in experiments. The SDK ignores
  `document.exitOffer` and only uses the resolved field.
- **Adaptation for SDKs before 1.4.0:** if the `X-Monaryo-SDK` version is lower than 1.4.0 or the header is missing, the document is
  reduced to the older components: the video cover and the first carousel image become an `image`; countdowns, tabs and components with
  `visibleWhen` are removed; `{{custom.name}}` is replaced with the default text; `variables` and `exitOffer` are not sent.
  `schemaVersion` stays `1`; a document without new components is sent unchanged.

#### 3.4.2 Placement

`GET /sdk/v1/offerings?placement=onboarding`: the developer gives each place in the app that shows a paywall a short key
(`^[a-z][a-z0-9_-]{0,47}$`, e.g. `onboarding`, `settings`, `feature_gate`); which paywall it shows is mapped to that key in
the console. A mapping applies to all apps or to a single app; the app-specific mapping comes first.

- The response contains a single `paywall`: the placement's paywall. `paywall.id` is the ID of the paywall being served and
  `paywall.placement` is the key from the request. When a placement is requested, `currentOfferingId` is the offering that carries the paywall.
- **Fallback rule:** if the placement is unknown, or the mapped paywall is archived, not published in the app's environment,
  or linked to an offering the app does not have, the default (`default`) paywall is returned. This is not an error: `paywall.id`
  is `default` and `paywall.placement` is still the key from the request. A key with an invalid format also gets the default, but
  without the `placement` field.
- A request without the parameter returns only the default paywall and no `placement` field (the previous behavior).
- Experiment assignment is made only for the experiment of the paywall being served; each paywall has its own experiment.
- **Environment:** sandbox apps get the version published to sandbox (or the live one if there is none); production apps get
  only the version published to production.
- Because the response depends on the placement, the SDK keeps its offline cache per placement and never uses one placement's
  response for another placement or for a request without the parameter.

#### 3.4.3 Targeting rules

Ordered rules can be defined per placement in the console: “audience → offering, paywall or experiment”, with an optional start and end time.
The server decides; the SDK needs no change and the response format is the same.

- The app's own list is used if there is one, otherwise the list for all apps. The first rule that is enabled, within its time window, matches the
  audience and whose target can be served in the app's environment applies. If no rule matches, the mapping and the fallback rule in 3.4.2 apply.
  Requests without `placement` have a separate list (`default`) in the console.
- With an offering target, `currentOfferingId` is the rule's offering; the placement's paywall comes with it if they share at least one package,
  otherwise `paywall` is not sent. A paywall target does not apply the experiment; an experiment target follows the assignment rules in 3.4.1.
- **Request information used:** the `country` and `appVersion` parameters and the `X-Monaryo-Platform`, `X-Monaryo-SDK` and `Accept-Language` headers.
  All are optional. For information that is not sent, the subscriber's last known value is used; if there is none, a condition on it is not met.
- In a request without `appUserId`, conditions on subscription, product, entitlement, spend and attributes are not met.
- Audience names, conditions, rule IDs and the reason for the decision are **not** part of the response.

#### 3.4.4 Product-to-entitlement map (`productEntitlements`)

Tells which entitlement a purchase unlocks on the device when it is made while the server is unreachable (7.7). This is a backward compatible extra field; older SDKs ignore it.

```json
"productEntitlements": {
  "environment": "production",
  "maxAccessSeconds": 259200,
  "products": [
    { "store": "apple", "productId": "com.acme.premium.annual", "entitlements": ["premium"] },
    { "store": "google", "productId": "pass_1d", "entitlements": ["premium"], "accessSeconds": 86400 }
  ]
}
```

- Contains the app's App Store and Google Play products that are not archived and are linked to an entitlement. Consumables, Amazon products
  and web products are not included. If there is no such product, the field is absent.
- `environment`: the environment of the key. `maxAccessSeconds`: upper limit of provisional access (3 days). `accessSeconds`: present when a
  time-limited one-time product grants access for less than 3 days.
- On Google, `productId` is the product ID without the base plan.
- The response is signed as described in 3.7. The SDK stores the map only from a response with a verified signature; if a newer verified
  response does not contain the field, the map is deleted.

#### 3.4.5 Consumable products (`consumableProducts`)

Lists the app's non-archived Google Play consumable products. It is a backward-compatible extra field; older SDKs ignore it.

```json
"consumableProducts": { "google": ["coins_100", "coins_500"] }
```

- On Google Play a one-time product that has not been consumed cannot be bought again (`ITEM_ALREADY_OWNED`). Android SDKs consume
  a product on this list after the purchase is reported to Monaryo. The list is merged with the app's own `consumableProductIds`.
- On the App Store, StoreKit finishes consumables; on Amazon the type is read from the receipt. That is why only `google` is sent.
  If there is no such product, the field is omitted.
- The SDK stores the list from a response whose signature is verified or whose verification is turned off; the list in a response
  that failed verification is not used. If a newer response has no field, the list is deleted.

### 3.5 `POST /sdk/v1/subscribers/{appUserId}/attributes`

Writes subscriber attributes. It can be called with a public or a secret key; with a public key the subscriber is created if it does not exist.

```json
{ "attributes": { "$email": "jane@example.com", "$displayName": "Jane", "favorite_team": "Arsenal", "plan_hint": null } }
```

- A value is a string or `null`. `null` or an empty string deletes the attribute.
- Reserved keys start with `$`:
  - Personal/sensitive (stored encrypted with AES-256-GCM on the server; the value is not written to the audit log): `$email`, `$displayName`, `$phoneNumber`, `$apnsTokens`, `$fcmTokens`, `$idfa`, `$idfv`, `$gpsAdId`.
  - Integration identifiers (stored encrypted in the same way; used only when forwarding events to a connected service): `$amplitudeUserId`, `$amplitudeDeviceId`, `$mixpanelDistinctId`, `$firebaseAppInstanceId`, `$appsflyerId`, `$adjustId`, `$segmentAnonymousId`. An SDK version that does not recognize the reserved name can send the same name without `$` as a custom attribute.
  - Not sensitive: `$campaign` and `$mediaSource` (the campaign and media source that brought the customer; filters and breakdowns in metrics, 4.6; do not store personal data in them. SDKs up to 1.4.0 reject these two names locally: the custom attributes `campaign` and `mediaSource` give the same result), `$attConsentStatus` (`notDetermined`, `restricted`, `denied`, `authorized`), `$osVersion` (operating system version), `$refundDataConsent` (`true`/`false`; the customer agreed to share purchase information with Apple for refund reviews).
  - Written by the server: `$appleAds…` (3.15). No key can write or delete them (`validation_failed`, `read_only`).
  - `$ip` is **not stored** (KVKK/GDPR data minimization; KVKK is the Turkish data protection law); if sent, it is returned in the response's `ignored` list.
  - An unknown `$` key returns `validation_failed`.
- Custom key pattern: `^[A-Za-z][A-Za-z0-9_.-]{0,39}$`. A value has at most 500 characters. At most 50 attributes per subscriber (including reserved ones, excluding `$appleAds…`).
- `$email` must be a valid email address, and `$phoneNumber` must be `+` followed by 7–15 digits. `$apnsTokens`/`$fcmTokens` are comma-separated tokens.
- Response `200`: `{ "updated": 3, "deleted": 1, "ignored": ["$ip"] }`.
- Attributes **cannot be read** with a public key (they are not part of the 3.1 response); the management API with a secret key (section 4), the console and webhook bodies include them.

### 3.6 `POST /sdk/v1/events`

Reports paywall events. The body is at most 64 KB, with 1–50 events per request.

```json
{
  "events": [
    {
      "id": "0b7f4d1e-6a3c-4e1b-9d2a-1f0c8e5b7a21",
      "type": "paywall_impression",
      "appUserId": "user_42",
      "occurredAt": "2026-12-12T09:30:00Z",
      "offeringId": "default",
      "paywallId": "default",
      "placement": "onboarding",
      "paywallVersion": 3,
      "experimentId": "5f0c…",
      "variant": "b",
      "packageId": "$annual",
      "locale": "tr-TR"
    }
  ]
}
```

- `type`: `paywall_impression` (the paywall appeared on screen), `paywall_close` (the user closed it without purchasing),
  `purchase_started` (the CTA started the store purchase flow; `packageId` is required), `paywall_survey_response` (1.5.0: an option was
  chosen in the exit survey; `surveyOption` is required and is not sent with other types).
- `surveyOption` (1.5.0): the document's `exitSurvey.options[].id` value (`^[a-z][a-z0-9_]{0,31}$`). The event's paywall fields are those of the
  main paywall where the survey was asked (even after an exit offer screen, `exitOffer` is not sent).
- `id`: a UUID v4 generated by the client. **Idempotent**: if the same `id` arrives a second time in the same app, it is not written again and
  is added to the `duplicates` count.
- `occurredAt` cannot be in the future (by more than 5 minutes) or older than 30 days. `offeringId` is required;
  `paywallId` (defaults to `default`), `placement`, `paywallVersion`, `experimentId`, `variant`, `packageId` and `locale` are optional and are sent with the values from the `/offerings`
  response. A `placement` with an invalid format is not an error; the event is recorded without a placement. `experimentId` and `variant` are either both sent or both omitted.
- `locale`: the device's locale tag (BCP 47, e.g. `tr-TR`; at most 35 characters). The language in which the document was rendered is derived from this
  tag with the paywall-v1 resolution rule (full tag → language → `defaultLocale`).
- `exitOffer` (1.4.0, optional): `true` if the event comes from the exit offer screen; only on paywall events. In these events
  `offeringId`, `paywallId` and `paywallVersion` belong to the exit screen, `placement` is the one of the main paywall, and there are no
  experiment fields.
- The platform is read from the `X-Monaryo-Platform` header. Validation errors are returned as `422 validation_failed` with
  `fields["events.<index>.<field>"]` (e.g. `events.0.packageId: required`); an unknown field returns `400 invalid_json`.
- Rate limit: in addition to the general SDK limit, 2 requests per second with a burst of 20 per key + `appUserId`; beyond that, `429 rate_limited`.
- Response `200`: `{ "accepted": 1, "duplicates": 0 }`.
- When offline, SDKs queue events on the device (at most 100 events) and resend them with the same `id` once the network is back.

#### 3.6.1 Purchase attempt events (1.4.0)

Reports how a store purchase ended; failed and abandoned attempts become visible in the console, the reports and MCP
from these events. The same endpoint, the same queue and the same `id` rule apply.

```json
{ "id": "7c1d…", "type": "purchase_failed", "appUserId": "user_42", "occurredAt": "2026-12-14T10:00:00Z",
  "store": "google", "productId": "premium_annual", "errorCode": "store_unavailable", "storeCode": "SERVICE_UNAVAILABLE(2)",
  "offeringId": "default", "packageId": "$annual", "paywallId": "default", "placement": "onboarding", "locale": "tr-TR" }
```

| type | When |
|---|---|
| `purchase_completed` | The store purchase succeeded **and** Monaryo answered `POST /sdk/v1/purchases` with `200` |
| `purchase_cancelled` | The user closed the store sheet without purchasing |
| `purchase_pending` | The payment is pending (Apple Ask to Buy / SCA, Google pending purchase, web payment not settled yet) |
| `purchase_failed` | The store returned an error or Monaryo did not verify the purchase |
| `restore_completed` | `restorePurchases()` finished (even when there was nothing to restore) |
| `restore_failed` | `restorePurchases()` failed |

- `store` is required: `apple`, `google`, `amazon`, `stripe`, `paddle`, `iyzico` or `test`.
- `productId`: the store product identifier (1–255 characters). Required for `purchase_*` types, not sent for `restore_*` types.
- `errorCode`: required for `purchase_failed` and `restore_failed`, not sent for the other types. Format `^[a-z][a-z0-9_]{1,47}$`.
  For a store error it is the reason from 7.5, for a rejection by Monaryo the server's error code (e.g. `store_verification_failed`),
  and `network_error` when Monaryo could not be reached.
- `storeCode`: the store's raw error code (optional, at most 80 printable ASCII characters; e.g. `SERVICE_UNAVAILABLE(2)`,
  `StoreKitError.networkError`). It carries no personal data and no error message.
- `offeringId`, `packageId`, `paywallId`, `placement`, `paywallVersion`, `experimentId`, `variant`, `locale`: optional;
  sent with the rules of 3.6 when the purchase started from a paywall or a package. They stay empty for a purchase outside a paywall.
- The SDK sends these events **itself** inside `purchase`, `changeSubscription`, purchases with an offer, the prebuilt paywall and
  `restorePurchases`; the app does not have to call anything. In observer mode they are not sent, because the app makes the purchase.
  The error the app catches does not change: the purchase result is unaffected even when the event cannot be delivered.
- Each attempt has exactly one outcome event: `purchase_completed`, `purchase_cancelled`, `purchase_pending` or `purchase_failed`.
  When a pending payment completes later, the `Transaction.updates` / `onPurchasesUpdated` path additionally sends `purchase_completed`.
- If a purchase ends with provisional access (7.7), the outcome event is not sent right away: `purchase_completed` is sent when the server confirms the
  transaction, `purchase_failed` when it rejects it.

### 3.7 Signed responses (trusted entitlements)

The responses of the `/sdk/v1/*` endpoints in this document, including error responses, are signed by Monaryo with Ed25519,
whether the request is made with a public (`mpk_`) or a secret (`msk_`) key. By verifying the signature, the SDK proves that entitlements were not altered on the network (MITM, fake server, proxy)
and that an old response was not replayed. Not signed: `/sdk/v1/keys`, the metric endpoints read
from servers (`/sdk/v1/metrics*`, `msk_` only) and `/server/v1/*`.

#### 3.7.1 Public key: `GET /sdk/v1/keys`

Requires no authentication. `Cache-Control: public, max-age=3600`.

```json
{
  "signatureVersion": "monaryo-sdk-signature-v1",
  "keys": [ { "keyId": "9f2c4e1a7b3d5c60", "algorithm": "Ed25519", "publicKey": "<32-byte public key, standard base64>" } ]
}
```

- `keyId`: the first 8 bytes of the public key's SHA-256 digest, in lowercase hexadecimal (16 characters).
- SDKs must also accept a public key **embedded in the app** (configuration: `signingPublicKeys`). If there is no embedded
  key, it is fetched from this endpoint on first launch and stored on the device (TOFU); if the key ID changes, the endpoint is read again.
- Key rotation: the new key is first added to the `keys` list and only then used for signing. The SDK verifies with the key that matches
  the `X-Monaryo-Signature-Key-Id` value in the response.

#### 3.7.2 Request and response headers

- Request (optional, recommended): `X-Monaryo-Nonce: <16–128 characters, [A-Za-z0-9+/=_-]>`. The SDK sends at least
  16 random bytes as base64 with every request. If the format is invalid, the response is `400 invalid_nonce` (still signed).
- Response:
  - `X-Monaryo-Signature`: the Ed25519 signature, 64 bytes, standard base64.
  - `X-Monaryo-Signature-Key-Id`: the `keyId` of the signing key.
  - `X-Monaryo-Signature-Timestamp`: the time of signing, Unix milliseconds (decimal integer).

The signed message is the following seven lines joined with `\n` (LF, 0x0A); there is **no** trailing newline:

```
monaryo-sdk-signature-v1
<X-Monaryo-Signature-Key-Id>
<X-Monaryo-Nonce sent in the request; an empty line if it was not sent>
<HTTP METHOD in uppercase> <request path, in its percent-encoded form>[?<raw query string>]
<HTTP status code, e.g. 200>
<X-Monaryo-Signature-Timestamp>
<SHA-256 over the bytes of the response body, lowercase hexadecimal>
```

- The path and query are exactly as the SDK sent them (e.g. `GET /sdk/v1/subscribers/%24anon%3A3f1c?x=1`); the base URL and
  the `#` fragment are not included.
- The body digest is computed over the raw bytes after decompression. For an empty body (e.g. `204`),
  `e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855` is used.

#### 3.7.3 SDK verification rules

1. If any of the three response headers is missing or the signature cannot be verified, the response is considered **untrusted**.
2. The nonce in the message must be the nonce the SDK generated for this request (replay protection).
3. If `|now − timestamp|` is greater than 5 minutes, the response is untrusted (tolerance for device clock skew).
4. The verification mode is configurable: `disabled`, `informational` (default: the result is reported in the `CustomerInfo.verification`
   field as `verified | failed | notRequested`, and entitlements are still returned) and `enforced` (an untrusted response
   causes the `signature_verification_failed` client error; the cache is not updated). In `enforced` mode, unsigned `429/5xx`
   responses (e.g. a `502` from an intermediate proxy) are treated as temporary server errors without reading the body.
5. A `CustomerInfo` returned from the cache carries the verification result from the moment it was stored; older (1.0)
   cache records without this field are read as `notRequested`.
6. The path in the message is the **full** request path sent by the SDK: if the base URL has a path prefix (e.g.
   `https://example.com/monaryo`), the prefix is included. A new nonce is generated for every retry.
7. Key cache: if an embedded key (`signingPublicKeys`) is given, only that key is used. Otherwise, the first
   `/sdk/v1/keys` response is stored on the device (TOFU); if the `keyId` in a response is unknown, the endpoint is read again (at most
   once per minute for the same `keyId`). A `/keys` item is discarded if its `algorithm` is not `Ed25519`, the key is not 32 bytes, or the recomputed
   `keyId` does not match. TOFU does not protect against a MITM on first launch; production
   apps should embed the key.
8. Environments without native Ed25519 support (old browsers, Node 18): in `informational` mode the result is `notRequested`,
   and in `enforced` mode it is `signature_verification_failed`. In the browser, `/sdk/v1/*` is open to every origin (see 1);
   the CORS response allows the `X-Monaryo-Nonce` request header and exposes the three signature headers through `Access-Control-Expose-Headers`.
   No additional setup is needed for a customer site.
9. Test vectors: `contracts/examples/sdk-signature-v1.vectors.json` (test key only).

### 3.8 Offers: eligibility and Apple promotional signature

Offer records are kept in the console (Purchases → app → Offers) or imported from App Store Connect.
Kinds: `promotional` (Apple, requires a server signature), `win_back` (Apple, no signature required; StoreKit 2 win-back),
`offer_code` (Apple offer code / Google promo code), `developer_offer` (Google Play base plan offer).

#### 3.8.1 `GET /sdk/v1/offers?appUserId=user_42[&productId=com.acme.premium.annual]`

```json
{
  "offers": [
    { "store": "apple", "kind": "promotional", "productId": "com.acme.premium.annual", "offerIdentifier": "comeback50",
      "displayName": "Come back for 50% off", "eligible": true, "requiresSignature": true },
    { "store": "google", "kind": "offer_code", "productId": "premium_annual", "offerIdentifier": "basin",
      "displayName": "Press", "eligible": true, "requiresSignature": false,
      "code": "BASIN2026", "redemptionUrl": "https://play.google.com/redeem?code=BASIN2026" }
  ]
}
```

- Only active records are returned. `eligible` is computed from the record's validity period (`startsAt`/`endsAt`), its eligibility rule
  (`any | new | existing | expired`) and the subscriber's subscription history in that store:
  - `promotional`: the subscriber must have subscribed at least once in that store (Apple rule).
  - `win_back`: former subscribers whose subscription has ended (no active subscription).
  - `new`: has never subscribed; `existing`: active subscriber; `expired`: former subscriber.
- `code` and `redemptionUrl` are returned only to an eligible subscriber and only for the `offer_code` kind. The Apple URL has the form
  `https://apps.apple.com/redeem?id=<Apple app ID>&code=<code>`.
- StoreKit makes the final eligibility decision for a win-back offer (`eligibleWinBackOfferIds`); this field is informational.

#### 3.8.2 `POST /sdk/v1/offers/sign`

```json
{ "appUserId": "user_42", "productId": "com.acme.premium.annual", "offerIdentifier": "comeback50",
  "appAccountToken": "6f1c2b3a-1111-4222-8333-944455556666", "transactionId": "2000000123456789" }
```

- `appAccountToken` (UUID) and `transactionId` are optional. If `appAccountToken` is given, the **same value** must be
  used in the purchase; it goes into the signature in lowercase.
- The offer must be registered as `apple` + `promotional` and active (`404 offer_not_found`), and the subscriber must be eligible
  (`403 offer_not_eligible`). If the app's App Store Server API key (In-App Purchase key) and bundle ID
  are not configured, the response is `409 store_not_configured`.

Response `200`:

```json
{
  "keyIdentifier": "2X9R4HXF34",
  "productId": "com.acme.premium.annual",
  "offerIdentifier": "comeback50",
  "nonce": "a1b2c3d4-0000-4000-8000-1234567890ab",
  "timestamp": 1765983600000,
  "signature": "<ECDSA P-256 SHA-256, DER, standard base64>",
  "jws": "<ES256 compact JWS>",
  "expiresAt": "2026-12-13T09:30:00Z"
}
```

- **StoreKit 2 (recommended):** `Product.PurchaseOption.promotionalOffer(_ offerID:, compactJWS: jws)`. In the Xcode 26+
  SDK it is back-deployed to iOS 15 (`@backDeployed`); the Swift SDK uses it on every version when `jws` is present.
  The JWS header is `{alg: ES256, kid, typ: JWT}`; the payload is `iss, iat, aud: "promotional-offer", bid, nonce, productId,
  offerIdentifier[, transactionId]` and contains no `exp`.
- **Legacy method (StoreKit 1 / StoreKit 2 before iOS 17.4):** `Product.PurchaseOption.promotionalOffer(offerID:
  offerIdentifier, keyID: keyIdentifier, nonce: UUID(nonce), signature: Data(base64: signature), timestamp: timestamp)`.
  The signed message is `bundleId⁣keyIdentifier⁣productId⁣offerIdentifier⁣appAccountToken⁣nonce⁣timestamp`
  (separator U+2063; empty if `appAccountToken` was not given). Flutter (`in_app_purchase_storekit`) supports only this method
  and requires iOS 17.4+; on older versions the SDK returns `offer_not_supported`.
- The SDK generates one lowercase UUID per purchase; the same value is passed as `appAccountToken` both to this request and to
  the StoreKit purchase option. For a purchase with an offer, the list price (`priceMicros`/`currency`) is not written to the
  `POST /sdk/v1/purchases` body.
- The signature is valid for 24 hours (`expiresAt`, Apple rule); the SDK requests a new signature when one expires and does not cache signatures.

### 3.9 Test Store (`store = test`)

For trying the purchase flow without a real store (Unity Editor, desktop, web preview, CI). It is turned on per app in the
console (off by default; because the public key is embedded in the app, anyone can create a test purchase).

#### 3.9.1 `POST /sdk/v1/test-store/purchases`

```json
{ "appUserId": "user_42", "productId": "com.acme.premium.annual", "period": "P1Y", "presentedOfferingId": "default",
  "priceMicros": 59990000, "currency": "USD" }
```

- `productId`: a product ID defined in the app (for Apple or Google); for Google, without the base plan suffix.
  If it is not defined, `422 product_not_configured`. The product's entitlements are the same as in its Apple/Google definition.
- `period`: the subscription duration, ISO 8601 (`P1W`, `P1M`, `P3M`, `P6M`, `P1Y`, `P3D`); default `P1M`. Ignored for one-time
  products. `priceMicros` and `currency` are either both given or both omitted.
- If the Test Store is off, `409 test_store_disabled`. The Test Store can be turned on only in a `sandbox` app; a call made with the key of a
  `production` app gets the same error regardless of the setting (this prevents entitlements and virtual currency from being
  created without payment).

Response `200`:

```json
{ "subscriber": { "…": "same as 3.1" },
  "transaction": { "store": "test", "environment": "sandbox", "productId": "com.acme.premium.annual",
    "productType": "subscription", "transactionId": "test_Q2x…", "originalTransactionId": "test_Q2x…",
    "status": "active", "purchasedAt": "…", "expiresAt": "…", "revokedAt": null, "willRenew": true,
    "priceMicros": 59990000, "currency": "USD" } }
```

- Transactions are always written with `environment = sandbox`: they are excluded from revenue metrics and analytics; webhooks
  (`subscriber.updated` and the detailed types) are sent with `environment: "sandbox"`.
- Renewal, cancellation, undoing a cancellation, billing issues, expiration and refunds are simulated **from the console**
  (`POST /v1/purchases/apps/{appId}/test-store/transactions/{transactionId}/{renew|cancel|uncancel|billing_issue|expire|refund}`).
  The SDK reads the new state with `getCustomerInfo()`.

#### 3.9.2 SDK behavior (`useTestStore: true`)

- The real store (StoreKit / Play Billing) is never called; `/offerings` packages are returned with an unpriced "Test Store product"
  (`isTestStoreProduct: true`, `hasPrice: false`, title = product ID).
- Product ID: the platform's own ID (the `apple` ID on iOS, the part of the `google` ID before `:` on Android), otherwise the other one.
- `period` is derived from the package identifier: `$annual` `P1Y`, `$six_month` `P6M`, `$three_month` `P3M`, `$two_month` `P2M`,
  `$monthly` `P1M`, `$weekly` `P1W`; it is not sent for other packages (server default).
- `restorePurchases()` forces a refresh of the subscriber from the server. In the Test Store, a purchase with an offer returns `offer_not_supported`.

### 3.10 Game wallet (virtual currency)

The app's virtual currencies are defined on the **Game Economy** screen in the console. When a linked consumable store product
is purchased and verified through `POST /sdk/v1/purchases` or a store notification, the amount is credited to the wallet exactly once per
transaction; the SDK does not need to send an additional request. Amounts are integers and are not real money.

**A public key can only read and spend the balance; it cannot increase it through any endpoint.** All three endpoints work with public and secret
keys, and their responses are signed (3.7). With a public key the subscriber is created if it does not exist; with a secret key
`404 subscriber_not_found` is returned. A currency's initial balance is granted once, when the wallet is first opened
(`reason: "grant"`, `reference: "initial_balance"`).

#### 3.10.1 `GET /sdk/v1/subscribers/{appUserId}/wallet`

```json
{ "appUserId": "user_42",
  "balances": [ { "currency": "gems", "name": "Gems", "balance": 350, "updatedAt": "2026-12-12T09:30:00Z" } ] }
```

If there are no entries in that currency yet, `updatedAt` is `null`.

#### 3.10.2 `POST /sdk/v1/subscribers/{appUserId}/wallet/spend`

```http
POST /sdk/v1/subscribers/user_42/wallet/spend
Authorization: Bearer mpk_…
Idempotency-Key: 5b0e7c1e-6f0a-4b0e-9d53-0a4f3f1f7a10

{ "currency": "gems", "amount": 50, "reference": "sword_of_dawn" }
```

- `currency`: the currency's key. `amount`: 1–1,000,000,000. `reference`: optional, at most 120 characters.
- `Idempotency-Key`: required, at most 200 characters. If it is missing or invalid, `422 validation_failed` is returned with
  `fields["Idempotency-Key"]`. The SDK generates one key per spend intent and sends the same key on retries.

Response `200`:

```json
{ "appUserId": "user_42",
  "transaction": { "id": "0c6f…", "currency": "gems", "amount": -50, "reason": "spend", "balanceAfter": 300,
    "reference": "sword_of_dawn", "createdAt": "2026-12-12T09:31:00Z" },
  "balance": { "currency": "gems", "balance": 300 } }
```

- Repeating the request with the same key and the same body does not create a new entry: the first response is returned with an `Idempotent-Replayed: true` header.
  The `balance` in it is the balance right after the first operation; read the current value from 3.10.1.
- If the same key arrives with a different body, `409 idempotency_key_reused`.
- The key is bound to the subscriber: if the identity changes (`logIn` / `logOut`) and the request reaches another subscriber, the same key
  counts as a new spend. A spend whose outcome is unknown must be repeated without changing the identity.
- If the balance is insufficient, `409 insufficient_balance`; there is no partial spend. If the currency is closed to spending from the app, a public
  key gets `403 client_spend_disabled`.

#### 3.10.3 `GET /sdk/v1/subscribers/{appUserId}/wallet/transactions`

Query: `currency` (optional), `limit` (1–200, default 50), `cursor`. The order is newest to oldest; if there is no `nextCursor`, it is the last
page.

```json
{ "transactions": [
    { "id": "9d1a…", "currency": "gems", "amount": 100, "reason": "purchase", "balanceAfter": 350,
      "store": "apple", "storeTransactionId": "2000000123456789", "createdAt": "2026-12-12T09:30:00Z" } ],
  "nextCursor": "…" }
```

`reason`: `purchase`, `grant`, `spend` (negative), `refund` (negative), `adjustment` (positive or negative), `expire` (negative). Clients
must accept unknown values. `reference`, `store` and `storeTransactionId` are sent only when present.

#### 3.10.4 Purchase, refund and identity rules

- For a multi-quantity purchase the amount is multiplied by the quantity. Sandbox transactions are also written to the wallet. Past purchases
  imported from another provider are not written to the wallet.
- On a refund, the amount the product granted is taken back. If the balance is insufficient it drops to zero, and the remainder is recorded as a shortfall and is not deducted
  from later earnings. If the store reverses the refund, the amount is not added back automatically.
- When an anonymous user is linked to a real ID (section 2), their wallet is moved. If the target already has a wallet in that currency, the anonymous
  wallet's unspent initial balance is not moved.

### 3.11 Web payments (`store = stripe | paddle | iyzico`)

For taking real payments where there is no app store (web, desktop, WebGL). The developer connects their own payment provider
account to the app in the console; the money is collected directly into that account, and card details are entered only on the provider's
payment form. Monaryo neither sees the card details nor holds the money; it verifies the payment with the provider, unlocks the entitlement,
and tracks renewals, refunds and cancellations. In iOS and Android apps, digital products use the store's own purchase flow;
the SDK does not start a web payment on those platforms by itself.

#### 3.11.1 Offerings

For products whose provider is connected and whose price is mapped, `web` is added to the `products` object of an `/offerings` package. The price
is read from the provider; the client never sends a price.

```json
{ "identifier": "$monthly", "products": { "apple": { "productId": "…" }, "google": null,
  "web": { "productId": "premium_monthly", "provider": "stripe", "priceMicros": 9990000, "currency": "USD",
    "period": "P1M", "trialPeriod": "P7D" } } }
```

`period` is `null` for a one-time product, and `trialPeriod` is `null` for a product without a trial. If there is no web product, `web` is `null`.

#### 3.11.2 `POST /sdk/v1/checkouts`

```json
{ "appUserId": "user_42", "productId": "premium_monthly", "presentedOfferingId": "default",
  "successUrl": "https://app.acme.com/payment/done", "cancelUrl": "https://app.acme.com/pricing", "locale": "en",
  "buyer": { "email": "ada@example.com" } }
```

Response `201`:

```json
{ "checkout": { "id": "chk_7Qm2…", "provider": "stripe", "status": "open", "url": "https://checkout.stripe.com/…",
    "expiresAt": "2026-12-13T11:00:00Z", "productId": "premium_monthly", "transactionId": null } }
```

- The `Idempotency-Key` header is required; the same key and body return the same checkout (`Idempotent-Replayed: true`).
  The server remembers the key for as long as the checkout record exists: while it is open and for 90 days after it closes. An SDK keeps the
  key of a request with an unknown outcome for at most 24 hours, which is shorter than the server's period. The same key with a different body returns
  `409 idempotency_key_reused`; a request that arrives while the first one is still running returns `409 checkout_in_progress`. In the latter case the
  SDK waits a few seconds and retries with the same key. A request that was interrupted is processed from the start with the same key after 1 minute at the latest.
  A failed request does not use up the key. If a closed checkout (`expired`, `failed`) is returned, generate a new key for the new payment.
- `locale` is optional: a BCP 47 language tag (`tr`, `pt-BR`, `es-419`, `zh-Hans-CN`); the `_` separator is also accepted. A malformed
  value returns `422 validation_failed`. If the provider does not support the language, the page opens in the provider's default language; iyzico
  offers only Turkish and English.
- `successUrl` and `cancelUrl` must be `https`, and their origins must be in the **allowed return URLs** list in the console;
  otherwise `422 return_url_not_allowed`. A sandbox app also accepts `http://localhost`. A desktop app can leave both fields
  empty: Monaryo's "you can return to the app" page opens at the end of the payment.
- `monaryo_checkout=<id>` is appended to the return URL. **Arriving at the return URL is not proof of payment**; the SDK asks for the status
  with 3.11.3.
- For Paddle and for iyzico subscriptions, `url` is Monaryo's payment page, where the provider's form opens. With every provider,
  card details are entered only in the provider's own fields.
- `buyer` is optional and is not stored; it is only passed on to the provider. Fields: `name`, `surname`, `email`, `phone`,
  `identityNumber`, `address`, `city`, `country`, `postalCode`. Stripe and Paddle ask for missing details on their own page. iyzico requires buyer
  details; if any are missing, `422 buyer_required` is returned and `fields` lists them (`name`, `surname`, `email`, `phone`, `identityNumber`,
  `address`, `city`, `country`).
- `409 already_subscribed` if the same subscription product is active; `409 web_payments_not_configured` if no provider is connected;
  `422 product_not_configured` if the product has no web price; `503 store_unavailable` if the provider does not respond
  (can be retried with the same key); `422 checkout_rejected` if the provider rejects the request.
- A free trial is given once per user: for a user who has already had a web subscription, the subscription starts without a trial.
- `couponCode` is optional: a coupon code defined in the console. The provider applies the discount; `transactions[].priceMicros` is the
  discounted amount that was paid. A coupon that cannot be applied opens no checkout and returns `422` with a `coupon_…` code. iyzico does
  not support discounts on subscriptions (`coupon_provider_unsupported`); Stripe applies a multi-period discount only to monthly and yearly
  plans (`coupon_duration_unsupported`), and on a plan with a trial only a permanent discount is accepted (`coupon_trial_unsupported`). In the SDKs
  (1.5.0) the methods that open a web checkout take the coupon as an optional parameter: `purchaseOnWeb(package, couponCode:)` and on the web
  `purchase(package, { couponCode })`. Whitespace is trimmed and the case is not changed; a coupon error is returned as `MonaryoError` with the
  `coupon_…` code and no session is opened.

#### 3.11.3 `GET /sdk/v1/checkouts/{id}?appUserId=user_42`

Returns `checkout` (the shape above) and, when `status = completed`, `subscriber` (same as 3.1). `status`: `open`,
`processing` (waiting for the payment), `completed`, `expired`, `failed`. If the checkout belongs to another subscriber, `404 checkout_not_found`.
If the notification is delayed, the server reads the status from the provider itself during this call. The SDK asks every 2 seconds, for at most 10 minutes.

#### 3.11.4 `POST /sdk/v1/subscribers/{appUserId}/management-session`

Works only with a secret key (`msk_`); a public key gets `403 secret_key_only`, because otherwise anyone who knows a user ID could
manage the subscription. Body `{ "returnUrl": "https://…" }`, response `{ "url": "https://…", "expiresAt": "…" }`. For Stripe and
Paddle the provider's customer portal opens; for iyzico, Monaryo's single-use cancellation and card update page.
If there is no web subscription, `404 no_web_subscription`. Use the link right away and do not store it: `expiresAt` is 5 minutes ahead for Stripe and Paddle
(the provider does not state an exact lifetime; this is a safe lower bound) and 15 minutes for iyzico.

#### 3.11.5 Verification and statuses

- A transaction is written only from a notification with a verified signature or from a record read from the provider; the status in the notification body
  is not trusted, and the object is read again from the provider. A duplicate or out-of-order notification does not change the result.
- `transaction.store` is the provider name; statuses, renewals, grace periods, refunds and webhook types are the same as for the stores.
  A provider key in test mode can be connected only to a `sandbox` app, and a live key only to a `production` app.
- The amount is what the customer paid, including tax; tax reported by the provider is deducted in the revenue metrics. If the provider's fee is known it is deducted from net revenue; if it is unknown it counts as
  "not measured". It is never estimated.

#### 3.11.6 SDK behavior

- Web (JS, Capacitor web, Flutter web, Unity WebGL): `purchase(package)` opens a checkout and goes to the provider page in the same
  tab; on return, `resumeCheckout()` gives the result (called automatically during `configure`).
  The `checkout: "popup"` option opens a new window and waits for the result on the same page.
- Desktop (Flutter, Unity): the system browser opens, and the SDK waits with 3.11.3; the wait can be cancelled.
- On iOS and Android `purchase(package)` always uses the store purchase. A web payment opens only when
  `purchaseOnWeb(package)` is called explicitly (3.11.7); an entitlement bought on the web is visible in every SDK through `getCustomerInfo()`.
- If the product has no `web` field, `store_not_available`; if the user gives up, `purchase_cancelled`.

#### 3.11.7 In-app web checkout (`purchaseOnWeb`)

iOS and Android apps can sell on the payment provider's page instead of paying the store commission. Store rules differ by country
(for example external purchase links on the US App Store, alternative payment terms in the EU); the developer decides where it is
turned on. The setting is off by default.

- Console: `inApp` in the body of `PUT /v1/purchases/apps/{appId}/web-payments` (`{ "enabled": true, "countries": ["US"] }`).
  `countries` are storefront countries (ISO 3166-1 alpha-2); when empty it is on in every country. If `inApp` is omitted it does not change. MCP: `set_web_payment_settings`.
- The `/offerings` response carries the setting: `"webCheckout": { "inApp": { "enabled": true, "countries": ["US"] } }`.
- SDK `isWebPurchaseAvailable(package)`: `true` when the package has a `web` product, `inApp.enabled` is on and the storefront country (App Store
  `Storefront.countryCode` converted from alpha-3 to alpha-2; Google Play `BillingConfig.countryCode`) is in the list or the list is empty.
- `purchaseOnWeb(package)`: calls `POST /sdk/v1/checkouts` (3.11.2) with the `X-Monaryo-Platform: ios|android` header and the `storefrontCountry` field
  (`storefrontCountry` may be alpha-2 or alpha-3; the server converts it to alpha-2); `successUrl` and `cancelUrl` are not sent, and after payment Monaryo's "you can return to the app" page opens. The page
  opens in an in-app browser (iOS `SFSafariViewController`, Android Custom Tab); the SDK polls 3.11.3 every 2 seconds for at most 10 minutes.
  On `completed` the browser closes and the up-to-date `CustomerInfo` is returned. If the user closes the browser the SDK asks once
  more; without a payment, `purchase_cancelled`.
- Server rule: a checkout arriving with the iOS or Android header gets `403 web_checkout_not_allowed` when the setting is off and
  `403 web_checkout_country_not_allowed` when the country is not in the list. Both are written to the console's Payment issues screen.

### 3.12 Amazon Appstore (`store = amazon`)

From 1.2.0 the Android-based SDKs (Android, Flutter, React Native, Capacitor, Unity, Kotlin Multiplatform) make the purchase with the Amazon
Appstore SDK (`PurchasingService`) and call this endpoint when the store is configured as Amazon (7.2). There is no Amazon Appstore on iOS or the
web. An app that makes the purchase itself submits the receipt with the contract below or, in observer mode, with `recordAmazonPurchase`.
Setup, limits and notifications: `docs/amazon-appstore.md`.

`POST /sdk/v1/purchases` body (the same endpoint as 3.2, with the same `mpk_` key and `Idempotency-Key` rule):

```json
{ "appUserId": "user_42", "store": "amazon", "receiptId": "<Receipt.getReceiptId()>", "amazonUserId": "<UserData.getUserId()>" }
```

| Field | Rule |
|---|---|
| `receiptId` | Required, at most 512 characters. The receipt ID in `PurchaseResponse` or `PurchaseUpdatesResponse`. |
| `amazonUserId` | Required, at most 256 characters. The Amazon user ID from the same response; a receipt can be read only with this ID. |
| `priceMicros`, `currency` | Optional, sent together. An Amazon receipt has no price; without them the sale enters revenue reports with no amount. Renewals use this price. |
| `presentedOfferingId` | Optional, same as 3.2. |

- Make the call after a purchase and, during "Restore purchases", for each receipt returned by `getPurchaseUpdates`. Sending the same
  receipt again does not create a new record. `notifyFulfillment` is called only after the `200` response: by the SDK, or by the app if it makes the purchase itself.
- The response has the 3.1 format; the entitlement and the subscription show `"store": "amazon"`. A subscription's `productId` is Amazon's term
  SKU (`termSku`); for a one-time product it is the item SKU. `managementUrl` is `null` for an Amazon subscription.
- The receipt is verified with Amazon's Receipt Verification Service. A sandbox app first asks the RVS Cloud Sandbox (App Tester receipts) and, if
  the receipt is not found there, the production endpoint (Live App Testing). A production app does not accept Cloud Sandbox receipts.

| Status | `code` | Meaning |
|---|---|---|
| `409` | `store_not_configured` | No Amazon shared key has been entered for the app. |
| `422` | `validation_failed` | `receiptId` or `amazonUserId` is missing or too long. |
| `422` | `store_verification_failed` | Amazon rejected the receipt or the user ID. Do not retry. |
| `503` | `store_unavailable` | Amazon could not be reached or the request limit was exceeded. Keep the receipt and send it again later. |

If a package has an Amazon product, `GET /sdk/v1/offerings` returns `platformProductIds.amazon` and `products.amazon` (`{ "productId" }`);
otherwise these fields are omitted.

### 3.13 Onboarding flows

Multi-screen flows built in the console and published with approval. Document format: `contracts/flow-v1.json`, example:
`contracts/examples/flow-v1.example.json`.

#### 3.13.1 `GET /sdk/v1/flows/{flowId}`

Returns the version published in the app's environment. `flowId` is the permanent ID from the console (`^[a-z][a-z0-9-]{1,62}$`).

```json
{ "flow": { "id": "onboarding", "version": 3, "document": { "schemaVersion": 1, "screens": [] } } }
```

- Sandbox apps get the version published to sandbox (or the live one if there is none); production apps only get the live version.
- `404 flow_not_found` when the flow does not exist, is archived or is not published in this environment; `422 validation_failed` when the ID format is invalid.
- The response is signed as described in 3.7.

#### 3.13.2 Events

The same endpoint, queue, idempotency and rate limit as `POST /sdk/v1/events` (3.6); they can be sent in one request with paywall events.

```json
{
  "id": "0b7f4d1e-6a3c-4e1b-9d2a-1f0c8e5b7a21", "type": "flow_answer", "appUserId": "user_42",
  "occurredAt": "2026-12-14T09:30:00Z", "flowId": "onboarding", "flowVersion": 3,
  "sessionId": "5a0d2c1e-7b3f-4c1a-8e2d-0c9b8a7f6e5d", "sequence": 3,
  "screenId": "goal", "questionId": "goal", "optionIds": ["work"], "locale": "en-US"
}
```

| Type | When | Extra required fields |
|---|---|---|
| `flow_viewed` | The flow opened on screen (once per presentation) | – |
| `flow_screen_viewed` | A screen appeared (also when going back) | `screenId` |
| `flow_answer` | The user moved on from a screen they answered; one event per question | `screenId`, `questionId`, `optionIds` (0–10) |
| `flow_completed` | The flow was completed | `screenId` (last screen) |
| `flow_dismissed` | The flow was closed before completion | `screenId` (screen it was closed on) |

- All of them require `flowId`, `flowVersion`, `sessionId` (a UUID v4 the client creates per presentation) and `sequence` (starts at 0 and
  increases with every event of the presentation); `offeringId` is not sent.
- **Attribute:** when the question defines `attributeKey`, the server writes the answer to that subscriber attribute: the option ID, or for
  multiple choice the IDs joined with commas in document order; an empty `optionIds` deletes the attribute. The key is read from the
  published document, the SDK does not call `setAttributes`. A late older answer does not overwrite a newer one; the write is skipped when
  the subscriber is at the attribute limit.

### 3.14 Customer Center: cancel and refund flow (1.4.0)

A flow turned on in the console adds the "Cancel subscription" and "Request a refund" actions to the prebuilt Customer Center
screen (7.2): an optional reason survey → a retention offer for that reason → the store's own cancel or refund screen. At every step
the customer can skip the survey or the offer and go straight to the store. Responses are signed as in 3.7.

#### 3.14.1 `GET /sdk/v1/customer-center`

Query: `appUserId` (required), the `store` and `productId` of the purchase the flow is about, `locale` (BCP 47) and `sessionId` (a UUID
the client generates per screen presentation). A malformed value returns `422 validation_failed`.

```json
{
  "version": 4,
  "cancel": {
    "survey": true, "title": null, "defaultOfferId": null,
    "reasons": [
      { "id": "too_expensive", "title": null, "freeText": false, "offerId": "discount" },
      { "id": "other", "title": null, "freeText": true, "offerId": null }
    ]
  },
  "refund": null,
  "offers": [
    { "id": "discount", "type": "promotional", "title": "A price just for you", "message": null, "buttonTitle": null,
      "productId": "com.acme.premium.annual", "offerIdentifier": "stay50", "entitlementId": null, "duration": null, "url": null }
  ],
  "support": { "email": "support@acme.com", "url": null }
}
```

- When `cancel` or `refund` is `null` that flow is off; the SDK does not show the action and the rest of the screen does not change
  (the Apple refund request on the native iOS screen stays even when the flow is off; it opens Apple's screen directly).
- With `survey: false` the survey is skipped and `defaultOfferId` is shown if there is one. `reasons` are in display order.
- Texts are resolved to the requested language. For a `null` text the SDK's built-in text is used; built-in texts exist in every
  language of the SDKs. Built-in reason ids: for cancelling `too_expensive`, `not_using`, `missing_features`, `technical_issues`,
  `found_alternative`, `temporary`, `other`; for refunds `accidental_purchase`, `not_as_expected`, `technical_issues`,
  `forgot_to_cancel`, `other`. The console can add other ids; those always have a title.
- `offers` contains only offers that fit this subscriber: the server checks eligibility and the "at most one offer every N days"
  limit. When `offerId` is `null` there is no offer for that reason.

| `type` | How it is applied | Fields used |
|---|---|---|
| `promotional` | Apple promotional offer; the signature comes from 3.8.2 | `productId`, `offerIdentifier` |
| `win_back` | Apple win-back offer (iOS 18+). Only lapsed subscribers are eligible | `productId`, `offerIdentifier` |
| `google_offer` | Google Play offer | `productId` (may be `product:basePlan`), `offerIdentifier` |
| `switch_plan` | Another plan in the same store; on Play the existing subscription is replaced | `productId` |
| `pause` | Opens Google Play's screen for that subscription; pausing happens there | `url` |
| `support` | Support email or page (`support`) | – |
| `message` | A message only; it has no button | `message` |
| `promotional_access` | Timed access instead of a refund (3.14.2); refund flow only | `entitlementId`, `duration` |

The SDK skips, without showing it, any type it does not know, any offer missing a required field and any offer that cannot be applied
on that device (for example `google_offer` on iOS, or a store purchase on the web) and goes to the store; no event is sent for a skipped offer.

#### 3.14.2 `POST /sdk/v1/customer-center/promotional-access`

```json
{ "appUserId": "user_42", "sessionId": "5a0d2c1e-7b3f-4c1a-8e2d-0c9b8a7f6e5d", "offerId": "access",
  "store": "apple", "productId": "com.acme.premium.annual" }
```

Response `200`: `{ "entitlementId": "premium", "duration": "weekly", "expiresAt": "2026-12-21T09:30:00Z" }`. The entitlement and duration are
read from the console settings; the client cannot choose them. Repeating a request with the same `sessionId` grants nothing new and
returns the first result. If the subscriber is not eligible or the limit is reached, `403 offer_not_eligible`. The SDK refreshes the
subscriber after a success.

#### 3.14.3 Events

The same endpoint, queue, idempotency and rate limit as `POST /sdk/v1/events` (3.6) are used.

```json
{ "id": "0b7f…", "type": "cancel_survey_answered", "appUserId": "user_42", "occurredAt": "2026-12-14T09:30:00Z",
  "sessionId": "5a0d2c1e-7b3f-4c1a-8e2d-0c9b8a7f6e5d", "store": "apple", "productId": "com.acme.premium.annual",
  "reasonId": "other", "comment": "The app does not open", "locale": "en-US" }
```

| Type (prefixed with `cancel_` or `refund_`) | When | Additional required field |
|---|---|---|
| `flow_started` | The flow opened | – |
| `survey_answered` | The customer picked a reason | `reasonId` |
| `offer_shown` | The offer appeared on screen | `offerId` |
| `offer_accepted` | The customer chose to use the offer | `offerId` |
| `offer_declined` | The offer was skipped without being used | `offerId` |
| `flow_continued` | The customer went on to the store's screen | – |

- `sessionId` is required. `store`, `productId` and `locale` are optional. `reasonId` is also sent with the events that follow the answer.
- `comment` is sent only with `survey_answered` (optional, up to 500 characters). It is not sent to webhooks or integrations; it is
  visible only in the console.
- `offer_accepted` is what the customer says and does not count as revenue. The server matches it with a purchase verified with the
  store: the same offer id, the target plan for a plan change, the pause reported by Google for a pause. When it matches, the
  `customer_center.offer_purchased` webhook (5.1) is sent.
- Web apps that build their own UI can use `getCustomerCenterConfig`, `trackCustomerCenterEvent`, `claimCustomerCenterAccess` and
  `CustomerCenterFlowSession` from `@monaryo/sdk`.

### 3.15 Apple Ads source (AdServices)

Writes the Apple Ads campaign that a download came from into the subscriber's attributes. The app calls it explicitly; the SDK never collects a
token on its own.

#### 3.15.1 `POST /sdk/v1/subscribers/{appUserId}/apple-ads-attribution`

```json
{ "token": "<value of AAAttribution.attributionToken()>" }
```

| Response | Body | Meaning |
|---|---|---|
| `202` | `{ "status": "pending" }` | The token is queued; the server will read the record from Apple. |
| `200` | `{ "status": "attributed" }` or `"not_attributed"` | The result is already known. Apple is not asked again. |
| `422` | `validation_failed`, `fields.token: invalid` | The token format is invalid. |
| `409` | `secrets_not_configured` | The server has no encryption key, so the token cannot be stored. |

- With a public key, the subscriber is created if it does not exist. If the user logs in later (`identify`), the request and the result move to the new ID.
- The server reads the record from Apple's documented endpoint (`POST https://api-adservices.apple.com/api/v1/`, `text/plain`). Apple returns `404`
  while the record is not ready: it is tried at most 3 times, 5 seconds apart. Network errors, `429` and `5xx` are retried with growing
  intervals until the 24-hour life of the token ends. If no result is obtained, no attribute is written; the app can call again with a new token.
- The token is stored encrypted, is never written to a log or a response, and is deleted when the request is finished.

#### 3.15.2 Attributes written

| Attribute | Apple field |
|---|---|
| `$appleAdsAttribution` | `attribution` (`true` / `false`) |
| `$appleAdsOrgId`, `$appleAdsCampaignId`, `$appleAdsAdGroupId`, `$appleAdsKeywordId`, `$appleAdsAdId` | `orgId`, `campaignId`, `adGroupId`, `keywordId`, `adId` |
| `$appleAdsConversionType` | `conversionType` (`Download`, `Redownload`) |
| `$appleAdsClaimType` | `claimType` (`Click`, `Impression`) |
| `$appleAdsCountry` | `countryOrRegion` |
| `$appleAdsPlacement` | `supplyPlacement` |
| `$appleAdsInteractionDate` | `clickDate` or `impressionDate`; Apple sends it only if the user allowed tracking |

- A field that Apple does not send is not written. If `$appleAdsAttribution` is `false`, the other fields are absent. Apple can also return `false`
  for a download that came from an ad when the ad group uses age or gender targeting.
- If the download came from an ad and the subscriber has no `campaign`/`mediaSource` (with or without `$`), `$mediaSource` = `apple_ads` and
  `$campaign` = the campaign ID are written as well. The source and campaign breakdowns in charts (4.6) read them.
- All of them can be used in audience conditions. They are not personal data, so they are stored as plain text; they are deleted when the
  subscriber is erased (4.4).
- Only **IDs** are available. Connecting the Apple Ads account in the console (Ad Performance) also reads campaign names and spend; ad group and keyword names are not read.
- On a device in Developer Mode, Apple returns a sample record; it does not stand for a real campaign.

SDK method: `collectAppleAdsAttribution()` (Unity `CollectAppleAdsAttributionAsync`). iOS 14.3+, macOS 11.1+. ATT permission is not required.
The result is `pending`, `attributed`, `not_attributed` or `unknown`. If no token can be obtained the error is `apple_ads_unavailable`; on
non-Apple platforms it is `unsupported_platform`. The Kotlin (Android) and TypeScript SDKs do not have the method: AdServices exists only on
Apple devices.

### 3.16 Attaching a web purchase to a user

A buyer who pays through a purchase link from the console without an identity sees a single-use code on the payment result page. The button on
that page opens the app with a URL that ends in `monaryo_code=<code>`. The app sends the code and the purchase is attached to the current user.

```http
POST /sdk/v1/web-redemptions
Authorization: Bearer mpk_…

{ "appUserId": "user_42", "code": "ABCD-EFGH-JKMN-PQRS" }
```

Response `200 { "subscriber": …3.1… }`, signed like the other `/sdk/v1` responses (3.7).

- The code has 16 characters (80 random bits) and is valid for 60 minutes. Letter case, spaces and dashes do not matter; `O` is read as `0`,
  `I` and `L` as `1`.
- A purchase is attached to one user only. Repeating the call for the same user returns `200`; a request whose response was lost can safely be
  repeated with the same code.
- The call merges the anonymous subscriber into the target user with the rules of 3.3: entitlements, transactions and later renewals move
  to the target.
- Errors: `404 redemption_code_invalid`, `409 redemption_code_expired`, `409 redemption_code_used`, `422 validation_failed`. Attempts are limited
  per key and IP address (`429 rate_limited`). `checkoutId` cannot be sent with a public key.

SDK method: `redeemWebPurchase(codeOrUrl)` (Unity `RedeemWebPurchaseAsync`). It takes the code or the whole URL that opens the app; if the URL has no
`monaryo_code` or the value is empty, it gives `validation_failed` (`fields.code` = `required`) without sending a request. Network errors, `429` and
`5xx` are retried. The result is cached and sent to the listeners. Every SDK has it.

## 4. Secret key endpoints (server only)

- `GET /sdk/v1/subscribers/{appUserId}`: can also be called with a secret key. This call does not create the subscriber; if the subscriber does not exist, `404 subscriber_not_found` is returned.

### 4.1 Management REST API v1 (`/server/v1`, `msk_` only)

Calling it with a public key returns `403 public_key_not_allowed`. The rate limit is 10 requests per second per secret key (burst of 30); beyond that, `429 rate_limited`.
All write operations are recorded in the audit log with the actor `api_key:<key ID>`.

| Method and path | Description |
|---|---|
| `GET /server/v1/subscribers/{appUserId}` | `{ "subscriber": …3.1…, "attributes": {…}, "promotionals": […], "transactions": […] }` |
| `DELETE /server/v1/subscribers/{appUserId}` | KVKK/GDPR erasure (see 4.4). Response `200 { "deleted": true, "erasureRef": "<sha256>" }` |
| `POST /server/v1/subscribers/{appUserId}/attributes` | Same body and response as 3.5 |
| `POST /server/v1/subscribers/{appUserId}/entitlements/{entitlementId}/promotional` | Grants a promotional entitlement (4.2) |
| `POST /server/v1/subscribers/{appUserId}/entitlements/{entitlementId}/revoke_promotionals` | Revokes the entitlement's active promotionals. Response `200 { "revoked": n, "subscriber": … }` |
| `POST /server/v1/subscribers/{appUserId}/transactions/{transactionId}/refund` | Refund of a Google Play or web payment + access revocation (4.3) |
| `POST /server/v1/subscribers/{appUserId}/transactions/{transactionId}/cancel` | Turns off automatic renewal of a Google Play or web subscription; access continues until the end of the period |
| `POST /server/v1/subscribers/{appUserId}/transactions/{transactionId}/extend` | Body `{ "days": 1–365 }`; postpones the end of a Google subscription |
| `GET /server/v1/offerings` | Same response as 3.4 |
| `GET /server/v1/subscribers/{appUserId}/wallet` | Same response as 3.10.1 |
| `GET /server/v1/subscribers/{appUserId}/wallet/transactions` | Same query and response as 3.10.3 |
| `POST /server/v1/subscribers/{appUserId}/wallet/spend` | Same as 3.10.2; the `clientSpend` restriction is not applied |
| `POST /server/v1/subscribers/{appUserId}/wallet/grant` | Adds virtual currency to the wallet (4.5) |
| `POST /server/v1/subscribers/{appUserId}/wallet/revoke` | Takes virtual currency back from the wallet (4.5) |
| `POST /server/v1/web-links/{linkId}/urls` | Creates a user-specific URL for an identified purchase link (4.7) |
| `POST /server/v1/web-redemptions` | Attaches an anonymous web purchase to a user (4.7) |
| `POST /server/v1/usage-events` | Records custom usage (metering) events (4.8) |

`transactionId` is the Monaryo transaction ID (uuid) in the `transactions[].id` field.
A `transactions[]` item: `id`, `store`, `environment`, `productId`, `productType`, `transactionId`, `originalTransactionId`, `status`, `purchasedAt`, `expiresAt`, `revokedAt`, `willRenew`, `priceMicros`, `currency`.
From 1.4 the details reported by the store are included too (`null` when unknown): `country`, `cancelReason`, `cancelSurveyReason`, `offerId`, `offerType`, `basePlanId`, `nextProductId`, `priceChange` (`status`, `priceMicros`, `currency`, `effectiveAt`), `pausedUntil`; the values are the same as `data.transaction` in section 5.

### 4.2 Promotional entitlements

Body: `{ "duration": "monthly" }` or `{ "expiresAt": "2027-01-31T00:00:00Z" }`, with an optional `"reason"` (at most 200 characters).
- `duration`: `daily`, `three_day`, `weekly`, `monthly`, `two_month`, `three_month`, `six_month`, `yearly`, `lifetime`.
- In the 3.1 response the promotional appears on the corresponding entitlement as `"store": "promotional"`, `"productId": "promotional_<duration>"`, `"periodType": "normal"`, `"willRenew": false`; for a lifetime promotional, `expiresAt: null`.
- Durations beyond the app's approval threshold (default 365 days) and `lifetime` go to four-eyes approval: response `202 { "status": "pending_approval", "approvalRef": "apr_…" }`. Once approved, the entitlement is granted and a `subscriber.promotional_grant` event is produced.
- A request below the threshold is applied immediately: response `201 { "promotional": {…}, "subscriber": … }`.
- A `promotionals[]` item: `id`, `entitlement`, `duration`, `startsAt`, `expiresAt`, `revokedAt`, `reason`, `grantedBy`.

### 4.3 Refund, cancel, extend

- Google Play transactions (all three) and web payments (`refund`, `cancel`; `extend` on a web subscription returns `409 store_action_unsupported`). For Apple transactions only `extend` is supported (1.4; App Store Server API "Extend a Subscription Renewal Date": at most 90 days per request, more returns `422 validation_failed`; Apple's limit of two extensions a year returns `422 store_action_failed` + `detailCode: apple_extension_limit`, an ineligible subscription or one assigned by an organization `apple_extension_ineligible`, a subscription that is not active according to Apple `409 subscription_not_active` + `not_active_subscription`, and `409 store_not_configured` when the key is not connected). `refund` and `cancel` on Apple return `409 store_action_unsupported`: Apple does not make refunds and cancellations available to developers; the user requests a refund through `reportaproblem.apple.com` or StoreKit `beginRefundRequest`, and cancels from their App Store subscriptions. The outcome reaches Monaryo through an App Store notification. Amazon transactions also return `409 store_action_unsupported`: Amazon offers no API for these actions.
- `refund`: Google `orders.refund?revoke=true`. Transactions whose price is equal to or greater than the app's refund approval threshold (default 100 units = `100000000` micros) go to four-eyes approval (`202`).
  For a web payment, the provider's refund is made and the same threshold applies; if the amount cannot be converted to the app's currency, the refund always needs approval.
  If Paddle puts the refund through its own approval, the response is `202 { "status": "pending_provider" }`; access ends when Paddle approves it.
- The result is read back from the store and recorded, the response is `200 { "subscriber": … }`, and an event is produced (`subscriber.refund`, `subscriber.cancellation`, `subscriber.subscription_extended`).
- If the store's answer is not received, the response is `202 { "status": "processing" }`: the operation stays open, its outcome is verified with the store in the background, and a second request for the same transaction returns `409 store_action_in_progress`. If the refund went through but the subscription's renewal could not be turned off yet, the response is `202 { "status": "pending_cancellation" }`.
- `promotional`, `refund`, `cancel` and `extend` accept an optional `Idempotency-Key` header (at most 200 printable ASCII characters, valid for 24 hours). The same key with the same body returns the first result (`Idempotent-Replayed: true`) and no second request reaches the store; the same key with a different request returns `409 idempotency_key_reused`. A request that returned an error can be retried with the same key.
- `detailCode` in an error response is the machine-readable code of the `detail` text (for example `store_unreachable`, `already_refunded`).

### 4.4 KVKK/GDPR erasure

- Attributes (including the Apple Ads source), a pending Apple Ads token, aliases and idempotency records are deleted; the subscriber record is anonymized with the ID `$deleted:<random>`; the ID in outbox event payloads is anonymized as well.
- Financial transaction records (store transactions, price, date) are not deleted because of legal retention requirements; they can no longer be linked to a person.
- Proof of erasure is recorded in the audit log as `purchases.subscriber.erased`; `erasureRef` is the tenant-salted SHA-256 digest of the old ID (it allows later verification without storing the ID).

### 4.5 Adding to and taking back from a wallet

```http
POST /server/v1/subscribers/user_42/wallet/grant
Authorization: Bearer msk_…
Idempotency-Key: season-3-reward-user_42

{ "currency": "gems", "amount": 200, "reference": "season_3", "note": "End-of-season reward" }
```

```json
{ "appUserId": "user_42",
  "transaction": { "id": "71be…", "currency": "gems", "amount": 200, "reason": "grant", "balanceAfter": 500,
    "reference": "season_3", "createdAt": "2026-12-12T10:00:00Z" },
  "balance": { "currency": "gems", "balance": 500 } }
```

- The body, `Idempotency-Key` and replay rules are the same as in 3.10.2. `note` (at most 500 characters) is visible only in the console and
  is not returned in responses; it is not accepted in a `spend` body.
- The `revoke` body takes an optional `reason`: `adjustment` (default) or `expire`. More than the balance cannot be taken back:
  `409 insufficient_balance`.
- If the subscriber does not exist, `404 subscriber_not_found`. Both operations are recorded in the audit log.

### 4.6 Metrics (`/sdk/v1/metrics`, `msk_` only)

Reads the revenue and subscription metrics of the key's app. If the key is missing, invalid or public,
`401 invalid_api_key` is returned. The responses are not signed.

| Method and path | Description |
|---|---|
| `GET /sdk/v1/metrics` | Metric definitions: `metrics[]` (`id`, `unit`, `kind`, `formula`, `proofSource`), `intervals`, `filters`, `breakdowns`, `currency`, `asOf` |
| `GET /sdk/v1/metrics/{metric}` | Time series: `value`, `points[]` (`date`, `value`), `breakdown[]` (`key`, `value`, `points`, `previous`), `comparison` (`from`, `to`, `value`), `unconverted[]` |
| `GET /sdk/v1/metrics/{metric}/proof` | The transactions behind one day of the metric: `metricValue`, `total`, `amounts[]`, `transactions[]` |
| `GET /sdk/v1/metrics/cohorts` | Cohorts by month of first paid purchase: `cohorts[]` (`cohort`, `size`, `retention`, `ltv`, `netLtv`), `unconverted[]` |

Query parameters:

- Common (all endpoints except the list): `store` (`apple`, `google`, `amazon`, `stripe`, `paddle`, `iyzico`), `product`, `environment` (`production` by default, `sandbox`, `all`).
  `application` is not needed; a value other than the key's app returns `422 validation_failed`
  (`fields.application`: `outside_key_scope`).
- Dimension filters (all endpoints except the list; all of them apply together): `country` (store country, ISO 3166-1 alpha-2), `offerType`, `offerId`,
  `offering` (presented offering), `duration` (`weekly`, `monthly`, `two_month`, `three_month`, `six_month`, `yearly`), `paywall`,
  `placement`, `campaign`, `mediaSource`, `period` (number of the paid period in the chain: `1` … `12`, `13+`; trial: `trial`).
  `$unknown` selects transactions the store or the SDK did not report it for, `$none` those that do not have it. Definitions:
  [docs/metrics.md](../docs/metrics.md).
- Series: `interval` (`day` by default, `week`, `month`), `from` and `to` (`YYYY-MM-DD`; the last 30 days by default) or `days` instead of
  `from`, `breakdown` (`store`, `product`, `application`, `currency` or a dimension name), `compare=previous` (returns the value of the immediately
  preceding period of equal length in `comparison` and `breakdown[].previous`). The range is at most 1098 days. A dimension breakdown returns
  the 50 largest values separately and groups the rest under `$other`.
- Proof: `date` (required, `YYYY-MM-DD`), `limit` (1–500, default 100), `offset`.
- Cohorts: `from` and `to` (`YYYY-MM`; the last 12 months by default, at most 36 months), `periods` (1–36, default 12).

Errors: `404 metric_not_found` if the metric does not exist. If a metric of kind `cohort` (`ltv`) is requested through the series or proof
endpoint, `422 use_cohorts_endpoint`. `422 validation_failed` for an invalid parameter. Amounts that cannot be converted to the reporting currency are
not included in the totals; they are returned in `unconverted` in their own currency. Web payments whose fee the provider does not report are not
included in net revenue; the series response returns them separately in `unmeasured[]` (`currency`, `amount`).

### 4.7 Web purchase link and redemption code

`POST /server/v1/web-links/{linkId}/urls` creates the user-specific, time-limited URL of an identified link:

```json
{ "appUserId": "user_42", "expiresInSeconds": 86400 }
```

Response `201 { "url": "https://api.monaryo.com/pay/l/lnk_…?u=…", "expiresAt": "2026-12-15T10:00:00Z" }`. `expiresInSeconds` is optional: 300 to
2,592,000 (30 days), 24 hours by default. The user ID is encrypted in the URL, cannot be changed and works only with this link. Give the URL only
to a user you have verified with your own session. If the link does not exist: `404 web_link_not_found`; if it is in anonymous mode:
`409 web_link_anonymous`.

`POST /server/v1/web-redemptions` attaches an anonymous purchase from your server. The body carries `appUserId` with either `code` or `checkoutId`
(only one of them):

```json
{ "appUserId": "user_42", "checkoutId": "chk_7Qm2…" }
```

The response and the rules are the same as in 3.16. `checkoutId` is for helping a buyer who lost the code; verify who the buyer is first. If the
checkout does not exist or is not anonymous: `404 checkout_not_found`; if the payment is not finished: `409 checkout_not_completed`.

### 4.8 Custom usage (metering) events

`POST /server/v1/usage-events` records the events you meter for your own usage-based billing (`msk_` only; a public key gets
`403 public_key_not_allowed`). Purchase, renewal and entitlement events are not counted here.

```json
{ "events": [ { "id": "evt_01", "meter": "api.calls", "appUserId": "user_42", "quantity": 3, "occurredAt": "2026-12-18T09:30:00Z" } ] }
```

- `id`: event id unique within the app (`[A-Za-z0-9._:-]`, at most 128). Sending the same event again does not count it twice.
- `meter`: meter name starting with a lowercase letter (`[a-z][a-z0-9_.-]`, at most 63). `appUserId` is optional.
- `quantity`: 1–1,000,000,000, default 1. `occurredAt`: at most 35 days in the past and 10 minutes ahead; defaults to the time received.
- At most 1000 events per request. Response: `{ "accepted": 1, "duplicates": 0 }`.

Your plan's included monthly events are counted per event (not per quantity) in the month the event is received. The overage fee is
billed only if the workspace approved it under Billing > Plan (or with the MCP tool `set_overage_approval`); without approval events are
still accepted, no fee is billed and critical entitlements are never turned off for this reason.

## 5. Webhooks from Monaryo to the developer

Monaryo sends a `POST` to the developer's registered endpoint when a subscriber's state changes.

Headers:
- `Content-Type: application/json`
- `Monaryo-Event-Id: evt_…`
- `Monaryo-Timestamp: <unix seconds>`
- `Monaryo-Signature: v1=<hex(HMAC-SHA256(secret, timestamp + "." + body))>`

Verification rules:
- The receiver rejects the request if the timestamp is outside ±300 s.
- It compares the signature in constant time.
- The webhook secret starts with `whsec_`.

Body:

```json
{ "id": "evt_…", "type": "subscriber.updated", "createdAt": "2026-12-12T09:30:00Z", "appId": "<uuid>", "environment": "production",
  "data": { "appUserId": "user_42", "reason": "renewed", "store": "apple", "productId": "com.acme.premium.annual", "entitlements": { … same as 3.1 … } } }
```

- `type` values: `subscriber.updated`, `test` and the detailed types below.
- `reason` values: `initial_purchase`, `renewed`, `cancelled`, `uncancelled`, `billing_issue`, `expired`, `refunded`, `refund_reversed`, `revoked`, `product_change`, `transferred`, `alias`, `promotional_granted`, `promotional_revoked`, `extended`, `paused`, `price_change`, `product_change_scheduled`, `cancellation_scheduled`, `consent_rescinded`.
- `data.transaction` (on events that have a store transaction; 1.4): a summary of the transaction that caused the event. Unknown fields are not sent.
  `{ "transactionId", "productId", "store", "productType", "periodType", "purchasedAt", "expiresAt",
  "priceMicros", "currency", "country", "offerId", "offerType", "basePlanId", "cancelReason", "cancelSurveyReason", "nextProductId",
  "priceChange": { "status", "priceMicros", "currency", "effectiveAt" }, "pausedUntil", "recoveredFromBillingIssue",
  "offerPeriod", "refundedMicros", "refundPercentage", "refundReason", "refundSource", "purchaseType", "commitment", "cancellationScheduled",
  "addOnProductIds" }`
  - `transactionId`: the store's transaction identifier (Apple `transactionId`, Google order number). The Google purchase token
    is never written to any event.
  - `productType`: `subscription`, `consumable`, `non_consumable`. `periodType`: `normal`, `trial`, `intro`.
  - `country`: the store country the purchase was made in (ISO 3166-1 alpha-2).
  - `offerType`: `intro`, `promotional`, `offer_code`, `win_back`, `retention` (Apple) or `offer` (Google offers). `offerPeriod`: the length of
    the offer (Apple, ISO 8601, e.g. `P1M`).
  - `cancelReason` (on `cancelled` and `expired` events): `customer` (the user turned renewal off), `billing_error` (the payment could not be collected),
    `price_increase` (the price increase was not accepted), `product_unavailable`, `developer` (cancelled by the developer or support),
    `replaced` (switched to another plan), `system`, `unknown`. On Google, when the user answered the cancel survey,
    `cancelSurveyReason`: `too_expensive`, `technical_issues`, `found_better_app`, `not_enough_usage`, `other`.
  - `nextProductId`: the product the subscription switches to at the end of the period (`product_change_scheduled`).
  - `priceChange.status`: `pending` (waiting for the user's consent, or the user has been notified), `accepted`, `applied`, `cancelled`.
  - `recoveredFromBillingIssue`: `true` on a `renewed` event when the renewal happened after a billing issue.
  - `refundedMicros` (on `refunded`): the refunded amount. In a prorated Apple refund it is smaller than `priceMicros` and the share is in
    `refundPercentage` (e.g. `43.5`).
  - `refundReason`: `chargeback`, `friendly_fraud`, `fraud`, `remorse`, `not_received`, `defective`, `accidental_purchase`,
    `unacknowledged` (Google), `app_issue` (Apple: a problem with the app), `other`. `refundSource` (Google): `customer`, `developer`, `store`.
  - `commitment`: a plan with a commitment. `plan`: `monthly` (Apple's monthly payment with a 12-month commitment) or `installments` (Google
    installments); `endsAt` (Apple only), `paymentNumber`, `totalPayments`, `remainingPayments`, `totalPriceMicros`, `currency`.
    `cancellationScheduled`: the user asked to cancel but the commitment is still running.
  - `purchaseType` (Google): `promo_code` or `rewarded_ad`. `addOnProductIds`: the products next to the main product in a Google subscription
    with add-ons; every product opens its entitlement and the amount is reported only once.
- `data.attributes`: the subscriber's attributes (3.5), `{ "<key>": "<value>" }`. `{}` if there are no attributes.
- Additional fields on a transfer: `data.transferredFrom` and `data.transferredTo` (arrays of `appUserId`). On a promotional: `data.entitlementId` and `data.expiresAt`.
- `environment` is the environment of the transaction that caused the event (a sandbox purchase in a production app is `sandbox`). For events without a transaction it is the app's environment.

### 5.1 Detailed event types

`subscriber.updated` continues to be produced on every change for backward compatibility. An endpoint can also subscribe to the following types; the body has the same format, only `type` and `id` differ:

| type | reason |
|---|---|
| `subscriber.initial_purchase` | `initial_purchase` |
| `subscriber.renewal` | `renewed` |
| `subscriber.cancellation` | `cancelled` |
| `subscriber.uncancellation` | `uncancelled` |
| `subscriber.billing_issue` | `billing_issue` |
| `subscriber.expiration` | `expired` |
| `subscriber.product_change` | `product_change` |
| `subscriber.refund` | `refunded`, `revoked` |
| `subscriber.refund_reversed` | `refund_reversed` |
| `subscriber.transfer` | `transferred` |
| `subscriber.alias` | `alias` |
| `subscriber.promotional_grant` | `promotional_granted` |
| `subscriber.promotional_revoke` | `promotional_revoked` |
| `subscriber.subscription_extended` | `extended` |
| `subscriber.paused` | `paused` (Google: the subscription was paused; `renewed` when it resumes) |
| `subscriber.price_change` | `price_change` (a price increase was announced, accepted, applied or withdrawn) |
| `subscriber.product_change_scheduled` | `product_change_scheduled` (the product to switch to at the end of the period changed; the entitlement does not change yet) |
| `subscriber.cancellation_scheduled` | `cancellation_scheduled` (cancellation was requested on a plan with a commitment; the remaining payments are collected and the entitlement and `willRenew` do not change. `uncancelled` if the user changes their mind, `cancelled` or `expired` when the commitment ends) |
| `subscriber.consent_rescinded` | `consent_rescinded` (Apple: a parent withdrew consent for a child to use the app. The entitlement is not closed; the app handles the child's access and data) |

Ordering rule (1.4): when the same notification both turns renewal off and ends the period, `expired` is sent (not `cancelled`); for a
subscription that ended because the payment could not be collected, `data.transaction.cancelReason = billing_error`. Apple extending the
renewal date (`RENEWAL_EXTENDED`) is reported with the `extended` reason. On a plan upgrade no separate `expired`/`cancelled` event is
sent for the old period; the news is the `product_change` event of the new period.

Refunds and access (1.4): `refunded` does not always mean the entitlement is closed; `data.entitlements` shows the state. When Google refunds
without removing access, and in an Apple seat refund, the subscription continues and only revenue goes down. If access is closed later, the
event has the `revoked` reason and the amount is not counted again. Taking back family sharing or an assigned seat is `revoked`.
When Monaryo first learns of a purchase that is already refunded, `initial_purchase` is sent first and then `refunded` (`revoked` if no money
was returned).

Pending purchases (1.4): a purchase waiting for payment or approval (a Google cash payment, Apple "Ask to Buy") does not open an entitlement
and produces no event; it is shown as a pending record on the subscriber screen. `initial_purchase` is sent when it completes.

Time-limited one-time product (1.4): for products such as an App Store non-renewing subscription the store reports no end date. If the
product has an `accessPeriod` (e.g. `P30D`), the entitlement closes that long after the purchase, `expiresAt` is filled in and an
`expired` event is sent at the end. An entitlement that reopens because the product's period was made longer is reported with
`extended`. If the same product is bought again, the period starts at the new purchase; days left from the earlier one are not added.

#### Wallet events

| type | when |
|---|---|
| `wallet.credited` | The balance increased (purchase, initial balance, addition from the server or console) |
| `wallet.debited` | The balance decreased (spend, revocation, expiration, adjustment) |
| `wallet.refunded` | A store refund was processed |

They are produced only if there is an active endpoint subscribed to these types; the default `eventTypes` does not include them. The envelope is the same as the
body above, but `data` is different:

```json
{ "appUserId": "user_42", "currency": "gems", "amount": 100, "reason": "purchase", "balance": 350, "source": "store",
  "transactionId": "9d1a…", "store": "apple", "storeTransactionId": "2000000123456789" }
```

- `amount` is signed; `balance` is the balance after this entry. `source`: `store`, `sdk`, `server`, `console`, `system`.
- `reference`, `store` and `storeTransactionId` are sent only when present.
- `wallet.refunded` also carries `shortfall` (the amount that could not be taken back). If the balance is already zero, `amount` is 0 and
  `transactionId` is not sent.
- Moving an anonymous wallet to a real ID does not produce an event.

#### Customer Center events (1.4)

| type | when |
|---|---|
| `customer_center.flow_started` | The cancel or refund flow opened |
| `customer_center.survey_answered` | A reason was picked |
| `customer_center.offer_shown` | A retention offer was shown |
| `customer_center.offer_accepted` | The customer accepted the offer (a statement, not a purchase) |
| `customer_center.offer_declined` | The offer was skipped |
| `customer_center.continued` | The customer went on to the store's screen |
| `customer_center.offer_purchased` | A store transaction confirmed that the accepted offer was purchased |

The default `eventTypes` does not include them. The envelope is the same, `data` is different:

```json
{ "appUserId": "user_42", "occurredAt": "2026-12-14T09:30:00Z", "flow": "cancel", "sessionId": "5a0d2c1e-…",
  "reasonId": "too_expensive", "offerId": "discount", "offerType": "promotional",
  "store": "apple", "productId": "com.acme.premium.annual", "transactionId": "9d1a…" }
```

- `reasonId`, `offerId`, `offerType`, `store` and `productId` are present only when known; `hasComment` is sent as `true`
  only with a `survey_answered` that has a comment, `transactionId` only with `offer_purchased`. The text of the comment is not sent.

### 5.2 Endpoints

- At most 10 endpoints per app. Each endpoint has its own `whsec_` secret, event type filter (`eventTypes`, cannot be left empty; default `["subscriber.updated"]`), environment filter (`environments`: empty = both) and enabled/disabled state. A `test` event is sent only to the requested endpoint, regardless of the filter.
- On a retry, the same event is sent to an endpoint again only if delivery to it failed; `Monaryo-Event-Id` stays the same on retries and on manual resends (replay), and receivers use it to discard duplicates.
- The event ID is stable per type: `subscriber.updated` and `subscriber.renewal` carry two different `id` values for the same change.
- Delivery history is kept per endpoint in the console; each delivery can be resent individually. On a resend the body is rebuilt with the subscriber state current at the time of delivery.

## 6. Notifications from the stores to Monaryo

These endpoints are not used by the SDKs; they are the URLs to enter in the store consoles. A malformed body returns `400 invalid_body`.

- Apple App Store Server Notifications V2: `POST /stores/apple/{appId}/notifications`, body `{ "signedPayload": "<JWS>" }`.
- Apple Retention Messaging (real-time endpoint): `POST /stores/apple/{appId}/retention/{production|sandbox}`, body
  `{ "signedPayload": "<JWS>" }`. The console registers the URL with Apple; Apple's approval for this API is required. Details:
  `docs/customer-center.en.md`.
- Google Play Real-time Developer Notifications (Pub/Sub push): `POST /stores/google/{appId}/rtdn`. Authentication uses the Pub/Sub OIDC token:
  the token must be signed by Google, its audience must be this URL and its email must be the Pub/Sub service account saved together with the store
  credentials (required when saving). For older records without a service account, `VOIDED_PURCHASE` notifications are not applied.
- Amazon Appstore Real-time Notifications: `POST /stores/amazon/{appId}/notifications`, the body is an Amazon SNS message. The SNS signature
  (`SignatureVersion` 1 and 2) is verified with the certificate from `sns.<region>.amazonaws.com`; the purchase status is read from RVS, not from
  the message content.
- Web payment providers: `POST /stores/stripe/{appId}/notifications` (`Stripe-Signature`), `POST /stores/paddle/{appId}/notifications`
  (`Paddle-Signature`), `POST /stores/iyzico/{appId}/notifications` (`X-IYZ-SIGNATURE-V3`). A notification with an invalid signature or
  (Stripe, Paddle) timestamp is rejected. Monaryo can set up the Stripe and Paddle URL itself while connecting; the iyzico URL is entered manually in the
  merchant panel.

## 7. SDK public API surface

All platform SDKs offer the same concepts, following the naming conventions of their own language.

- `configure(apiKey, appUserId?, baseUrl?)`:
  - Rejects an `msk_` key.
  - Uses an anonymous ID if `appUserId` is not given.
  - `offlinePurchaseAccess?` (iOS, Android): provisional access while the server is unreachable (7.7).
- `getCustomerInfo()`:
  - Calls `GET /sdk/v1/subscribers/{id}`.
  - The last successful response is cached on the device; when there is no network the cached value is returned. The cache lifetime is 5 minutes.
  - If the cached entry is older than three days and the entitlement's `expiresAt` has passed on the device clock, the
    entitlement is not active (1.4.0). In a newer entry the server's last result applies, so a short outage does not close access.
- `getOfferings()`:
  - Matches the `/offerings` response with local store products (StoreKit `Product`, Play `ProductDetails`).
  - Returns the packages with local prices. Packages not found in the store are skipped. On the web and desktop the price comes from `products.web` (3.11.1).
- `purchase(package)`:
  - Starts the store purchase flow.
  - If it succeeds, verifies it with `POST /sdk/v1/purchases`.
  - On Apple, calls `Transaction.finish()` only after Monaryo returns `200`.
  - If the user cancels, returns a separate "cancelled" result/error.
  - On the web and desktop, opens a checkout (3.11.6).
- `restorePurchases()`: sends all valid transactions on the device (Apple `Transaction.currentEntitlements`, Google `queryPurchasesAsync`) one by one with `POST /sdk/v1/purchases` and returns the latest `CustomerInfo`.
- `changeSubscription(package, replacementMode?, oldProductId?)`: moves the active subscription to another plan (1.2.0).
  - Google: the SDK finds the old purchase token on the device. Modes: `automatic` (default), `with_time_proration`,
    `charge_prorated_price`, `without_proration`, `charge_full_price`, `deferred`. `automatic`: `charge_prorated_price` if the price per
    unit of time goes up, `deferred` if it goes down, `with_time_proration` if the prices cannot be compared, `charge_full_price` when moving to
    a prepaid plan; between base plans of the same subscription the Play Console setting applies. Without a subscription
    `no_active_subscription`; with several and no `oldProductId`, `validation_failed`.
  - Apple: the subscription group handles the change; the call is an ordinary purchase and the other two values are ignored.
  - Test Store: an ordinary test purchase. Web payments: `unsupported_platform` (the JS package has no such method).
- Observer mode, `configure(observerMode: true)` (1.2.0; iOS and Android): the app keeps its own purchase code. The SDK does not finish,
  acknowledge or consume transactions; `purchase`, `changeSubscription` and the ready-made paywall fail with `observer_mode_enabled`. It cannot be
  combined with `useTestStore`. There is no equivalent for web payments: Monaryo starts and records the payment itself.
  - `recordPurchase(...)`: reports the app's own purchase (Apple transaction ID, Google `purchaseToken`). Fails with
    `observer_mode_required` when the mode is off and `transaction_not_found` when the Apple transaction is not on the device. Finish a consumable after this call.
  - `syncPurchases()`: reports every valid transaction on the device; call it once on the first launch of the version that turns the mode on.
- Placements (1.2.0): `getOfferings(placement)` sends `?placement=<key>`. The cache is per placement (at most 20) and never falls back to the
  general offering. A paywall event carries `placement` only if the server returned `paywall.placement`. Display: Swift
  `PlacementPaywallView`, Kotlin `PlacementPaywall`, Flutter `MonaryoPlacementPaywall`, JS `renderPlacementPaywall`;
  wrappers use `presentPaywall({placement})` or `presentPaywallForPlacement(placement)`.
- `trackPaywallEvent(...)` (Swift, Kotlin, Flutter, JS): apps that draw their own paywall report the 3.6 events with it.
- `setPaywallVariables(map)` (1.4.0; Unity `SetPaywallVariablesAsync`): sets the values of `{{custom.name}}` in paywall texts and replaces
  the previous ones. Values are kept in memory only, never sent to the server, and cleared by `logOut()`. Values with an invalid name and empty values are ignored.
- `logIn(appUserId)` / `logOut()`: see section 2.
- Attributes (3.5):
  - `setAttributes(map)`: deletes an attribute if the value is `null`. Rejects non-reserved `$` keys and keys that do not match the pattern on the client.
  - Shortcuts: `setEmail`, `setDisplayName`, `setPhoneNumber`, `setPushToken` (`$apnsTokens` on Apple, `$fcmTokens` on Android/Flutter-Android), `setAttConsentStatus` (meaningful only on Apple/Flutter-iOS), `setAdvertisingId` (Apple `$idfa`, Android `$gpsAdId`).
  - The call sends `POST /sdk/v1/subscribers/{id}/attributes` for the current identity (`appUserId` or the anonymous ID) and returns the response (`updated`, `deleted`, `ignored`). SDKs do not send `$ip`.
- `collectAppleAdsAttribution()` (Apple platforms only): collects the Apple Ads source (3.15).
- `redeemWebPurchase(codeOrUrl)`: attaches a purchase made through a purchase link without an identity to the current user (3.16).
- Game wallet (3.10):
  - `getWallet()`: reads the balances. They are not cached; without a network an error is returned. Call it again after a purchase.
  - `spendCurrency(currency, amount, reference?, idempotencyKey?)`: spends, and returns the entry and the balance after the operation.
    If no key is given, the SDK generates one and sends the same key in automatic retries on `429`/`502`/`503`/`504` and network errors.
    It is not queued offline. The error carries an `idempotencyKey` field; if the outcome is unknown, the same input is repeated with that key and
    without changing the identity.
  - `getWalletTransactions(currency?, limit?, cursor?)`: pages through the entries from newest to oldest.
  - Invalid input (amount, key, page size) is rejected with `validation_failed` without sending a request. An unknown `reason`
    value is kept as is. The result of the response signature check is in the `verification` field.
  - Names follow the platform: Swift `wallet()`, `spendCurrency(_:amount:…)`, `walletTransactions(…)`; Unity `GetWalletAsync`,
    `SpendCurrencyAsync`, `GetWalletTransactionsAsync`.
- Listener: notifies when `CustomerInfo` changes.
  - Swift: `AsyncStream`.
  - Kotlin: `Flow`.
  - Dart: `Stream`.
  - JS: `subscribe(callback)`.
- On Apple, `Transaction.updates` is observed while the app is running. Transactions such as renewals and family sharing are reported automatically with `POST /sdk/v1/purchases`.

### 7.1 Native paywall rendering

The paywall document (`contracts/paywall-v1.json`) is rendered with native components on every platform; no web view is used.

- Swift: SwiftUI `PaywallView(offering:)` and, for UIKit, `PaywallViewController(offering:)`.
- Kotlin: Jetpack Compose `Paywall(offering = …)`.
- Flutter: the `MonaryoPaywall(offering: …)` widget.
- JS (web): `renderPaywall(container, offering, options)` — a framework-independent DOM renderer. If the package has a web
  product, the CTA starts a web payment (3.11); if `options.onPurchase` is given, it is called instead.

Common behavior:
- The price, period, monthly equivalent and trial duration come localized from the store product and are inserted into the placeholders.
- The CTA calls the existing `purchase(package)` flow, and "Restore purchases" calls the `restorePurchases()` flow.
  The Terms and Privacy links open in the system browser.
- `paywall_impression` is sent to 3.6 when the paywall appears, `paywall_close` when the user closes it without purchasing, and
  `purchase_started` when the CTA is tapped.
- Locale and writing direction (RTL) are selected with the rules in the schema; the light/dark theme follows the device setting.
- Accessibility: text follows dynamic type size; package options report their selected state to the screen reader;
  images without an `altKey` are considered decorative.
- When there is no network, it is rendered with the paywall document from the last successful `/offerings` response.

Components added in 1.4.0 (rules: `contracts/paywall-v1.json`, example: `contracts/examples/paywall-v1.blocks.example.json`):
- **Countdown:** `until` ends at the same moment for everyone. `duration` starts on the first view on this device; the end time is stored
  with the paywall and timer IDs, `logOut` or a new publication does not reset it, and a finished timer never restarts. The record is lost
  if the app data is cleared or the app is reinstalled. At the end the component is hidden, its text changes, or packages, purchases and
  events move to the `offeringId` offering.
- **Video:** plays from an `https` address with the platform player (AVFoundation, `MediaPlayer`, HTML `video`); the file is not uploaded to
  Monaryo. Muted video starts by itself. Video with sound, reduced motion and data saving wait for the user; the cover stays if the video
  cannot be played. Flutter has no built-in mobile player, so the app provides a `videoBuilder`; without it the cover is drawn.
- **Carousel:** swipe and indicator; it does not advance by itself once the user touches it, or while reduced motion or a screen reader is on. Mirrored in RTL.
- **Tabs:** `packages` shows only the packages of the selected tab; changing the tab selects that tab's default package.
- **`visibleWhen`:** evaluated again on the device as the selection, tab and timer change. An unknown field or operator counts as not met.
- **Exit offer:** when the user leaves without a purchase through the close button (also the back button on Android and Escape on the web),
  the paywall is replaced in place by the second screen; the close callback is called when that screen closes. The time it was shown is
  stored on the device. The main screen sends `paywall_close`, and events of the second screen carry `exitOffer: true`.
- **Exit survey (1.5.0):** when the user closes without a purchase and the document has `exitSurvey`, a "why?" question opens as a bottom
  sheet (iOS sheet, Android `ModalBottomSheet`, Flutter `showModalBottomSheet`, web dialog). Order: if there is an exit offer and it is due, it
  comes first; the survey is asked only when that also closes without a purchase. Whether it is shown is decided on the device: `frequency`
  (`session` once since the app started, `days` once every that many days on the device; the key is the paywall id and the time shown is stored)
  and `sampleRate` (percent, 100 when omitted; random on every eligible close). Choosing an option sends the `paywall_survey_response` event and
  closes the sheet; "Skip"/closing sends nothing. The close callback is called once when the survey closes. Texts come from the document's
  `strings` (question `questionKey`, option `labelKey`); the "Skip" button text is in the SDK's 30 languages. Accessibility: options are
  buttons and focus moves to the question when the sheet opens; mirrored in RTL.
- **Custom variables:** the value is plain text; HTML is not interpreted, `{{…}}` inside it is not expanded, and control and text direction characters are removed.

Offers and verification surface (3.7–3.9):
- `getOffers(productId?)`: `GET /sdk/v1/offers`.
- `purchase(package, offer)`: for an Apple promotional offer, `POST /sdk/v1/offers/sign` is called first; the purchase is started with the JWS on iOS 17.4+ and
  with the signature parameters on earlier versions. Win-back offers and offer codes do not require a signature
  (for an offer code, `redemptionUrl` is opened or `presentOfferCodeRedeemSheet` is used).
- `configure(..., entitlementVerification: disabled | informational | enforced, signingPublicKeys?)`: see 3.7.3.
- Test Store: with `configure(..., useTestStore: true)`, the `purchase` call goes to 3.9.1 (see 3.9.2).
- Offer code: Apple `presentOfferCodeRedeemSheet()`; Android and web open `redemptionUrl` (Android has no system
  sheet, so the offer object is required). Because there is no store purchase on the web (JS), `purchase(package, offer)`
  does not exist there; JS provides `openOfferCodeRedemption(offer)`, and `purchase(package)` works with web payments (3.11) or the Test Store.

### 7.2 Prebuilt screens: modal presentation and Customer Center

- The wrappers (React Native, Capacitor, Unity, Kotlin Multiplatform) open the native paywall and Customer Center modally:
  `presentPaywall({offeringId?})` and `presentCustomerCenter({supportEmail?, supportUrl?, locale?})`. The result is returned once, when the
  screen closes: `purchased | restored | cancelled | error` (Unity and Kotlin Multiplatform Customer
  Center: `Dismissed | Restored | Error`). A presentation failure is an `error` result, not an exception.
  - iOS: `PaywallViewController` / `CustomerCenterViewController`, from the topmost view controller.
  - Android: `Monaryo.presentPaywall(activity, offering?, listener)` / `Monaryo.presentCustomerCenter(activity,
    options, listener)` (internal `MonaryoPresentationActivity`).
  - Web (Capacitor/JS): a DOM overlay (`renderPaywall`, `renderCustomerCenter`). Unity Editor/desktop:
    `presentation_unavailable`.
- Customer Center (Swift `CustomerCenterView`, Kotlin `CustomerCenter`, Flutter `MonaryoCustomerCenter`, JS
  `renderCustomerCenter`): subscription status, renewal/expiration date, store and sandbox/Test badge; actions:
  manage subscription (Apple `showManageSubscriptions`, the Google Play subscriptions page, otherwise `managementUrl`), restore
  purchases, request a refund (always for Apple purchases on the native iOS screen, StoreKit `beginRefundRequest`; on Android, Flutter and the web
  only when the refund flow is turned on in the console), contact support (the configured email → `mailto`, with `appUserId` in the subject line; or a URL).
  The built-in texts in the SDK are in 30 languages (1.4.1; previously `tr` and `en`); a language the SDK lacks falls back to English, and texts can be overridden with `strings`.

- Cancel and refund flow (1.4.0, 3.14): "Cancel subscription" and "Request a refund" appear when that flow is turned on in the
  console; "Manage subscription" does not change. The settings are read in the background when the screen opens; if they cannot be read within 3
  seconds or an error occurs, the screen stays as before, and if a flow was started the store's screen opens without waiting. The wrappers
  (`presentCustomerCenter`) get the flow from the native screen; no extra code is needed.
  - iOS: cancelling opens `showManageSubscriptions`, refunds open `beginRefundRequest`. Since 1.5.0 Flutter opens the same native StoreKit
    refund screen (iOS code of the Monaryo Flutter plugin); if it cannot open, it falls back to `https://reportaproblem.apple.com/`.
  - Android: cancelling opens the Google Play subscriptions page, refunds open Google's "Request a refund on Google Play" page (Play does
    not let apps start a refund request).
  - Offers that need a store purchase are shown only on a device of the subscription's own store and only when the SDK can purchase (not in
    observer mode, Test Store or Amazon). In Flutter `google_offer` works only for the subscriber's own product, and `switch_plan` on
    Google only when the base plan is given (`product:basePlan`). On the web only `pause`, `support`, `message` and `promotional_access` are shown.
- Store messages (1.4.0): Play in-app messages (for example a failed payment) are shown with `showInAppMessages()` on Android, React
  Native, Capacitor, Unity and Kotlin Multiplatform; Since 1.5.0 Flutter's
  `Monaryo.showInAppMessages()` makes the same Play Billing call with the plugin's Android code (on iOS it shows the deferred StoreKit messages).
  On iOS, StoreKit itself shows billing issue, price increase consent and win-back messages when the app comes to the foreground. In Swift
  `Monaryo.deferStoreMessages()` holds them back and `Monaryo.showStoreMessages(_:)` shows them at a suitable moment (iOS 16+). Since 1.5.0
  every iOS SDK can hold them back: Flutter `Monaryo.deferStoreMessages()` / `Monaryo.showStoreMessages()`; in React Native, Capacitor,
  Unity and Kotlin Multiplatform `deferStoreMessages()` holds them back and on iOS `showInAppMessages()` shows the pending ones.
  On Android and the web `deferStoreMessages()` does nothing.

- Amazon Appstore (Android-based SDKs only): the default store is Google Play; Amazon is chosen explicitly in `configure`, and the Amazon Appstore SDK
  is an optional addition to the app (`com.monaryo:monaryo-android-amazon`, `monaryo_flutter_amazon` or `monaryoAmazon=true`). Offerings, purchases,
  restores, the paywall and the Customer Center use the same API. Buying a chosen offer and redeeming a code return `offer_not_supported`; plan change
  modes other than immediate and end of period return `validation_failed`. When the price cannot be parsed with certainty, `priceMicros` and `currency` are not sent.

### 7.3 SDK version compatibility

| SDK | Version | Package | Minimum platform | Contract features |
|---|---|---|---|---|
| Swift | 1.5.0 | SPM `MonaryoSwift` | iOS 15, macOS 12, Swift 6 | 3.1–3.10, 3.11.7, 3.13–3.14, 7.1–7.2, 7.4, 7.5–7.6 |
| Kotlin (Android) | 1.5.0 | `com.monaryo:monaryo-android`; optional `com.monaryo:monaryo-android-amazon` | API 24, Play Billing 8.3.0, Amazon Appstore SDK 3.0.9 | 3.1–3.10, 3.11.7, 3.12–3.14, 7.1–7.2, 7.4, 7.5–7.6 |
| Flutter | 1.5.0 | `monaryo_flutter`; optional `monaryo_flutter_amazon` | Flutter 3.38, Dart 3.10 | 3.1–3.14 (Amazon: Android only; web payments: web and desktop), 7.1–7.2 (refunds on Apple's web page; Apple promotional offers on iOS 17.4+), 7.4, 7.5–7.6 |
| TypeScript (web + Node) | 1.5.0 | `@monaryo/sdk` | Node ≥18 (signature verification ≥20), Chrome/Edge 137+, Firefox 129+, Safari 17+ | 3.1–3.11, 3.13–3.14, 7.1–7.2, 7.4, 7.5–7.6 |
| React Native | 1.5.0 | `@monaryo/react-native` | React Native 0.79+ (New Architecture); mirror of Swift 1.5.0 + Kotlin 1.5.0 | 3.1–3.10, 3.11.7, 3.12–3.14, 7.1–7.2, 7.4, 7.5–7.6 |
| Capacitor | 1.5.0 | `@monaryo/capacitor` | Capacitor 9+; mirror of Swift 1.5.0 + Kotlin 1.5.0 + `@monaryo/sdk` 1.5.0 (web) | 3.1–3.14 (Amazon: Android only; web payments: web only), 7.1–7.2, 7.4, 7.5–7.6 |
| Kotlin Multiplatform | 1.5.0 | `com.monaryo:monaryo-kmp` | Kotlin 2.0+; Android API 24, iOS 15; on top of the native Swift 1.5.0 + Kotlin 1.5.0 SDKs | 3.1–3.10, 3.11.7, 3.12–3.14, 7.1–7.2, 7.4, 7.5–7.6 |
| Unity | 1.5.0 | `com.monaryo.unity` | Unity 6000.3; mirror of Swift 1.5.0 + Kotlin 1.5.0; Editor/desktop/WebGL C# | 3.1–3.14 (Amazon: Android only; web payments: WebGL, desktop, Editor), 7.1–7.2 (no prebuilt screens in the Editor), 7.4, 7.5–7.6 |

1.0.0 SDKs continue to work with the 1.1 server: they ignore the signature headers and the new endpoints.
1.1.0 SDKs work with a 1.2 server, and 1.2.0 SDKs work with a server that does not know placements: the new fields are optional.
1.2.0 SDKs work unchanged with the 1.3 server; flows are added in 1.3.0.
SDKs before 1.4.0 receive the new paywall components in adapted form (3.4.1).
1.3.0 SDKs work unchanged with the 1.4 server; purchase attempt events (3.6.1), the Customer Center flow (3.14),
failure reasons (7.5) and account identifiers (7.6) are added in 1.4.0. SDKs older than 1.4.0 send no attempt events, so they do not appear in the payment health report.
Provisional access (3.4.4, 7.7), the Apple Ads source (3.15) and attaching web purchases (3.16) arrive with 1.4.0; 1.3.0 SDKs work unchanged
with the same server: they ignore the new field. 1.4.1 only extends the built-in screen and error texts to 30 languages; the API and the contract are unchanged. 1.4.2 adds `getFlow` and iOS store message deferral (`deferStoreMessages`) to the wrappers; Swift and Kotlin also expose the raw flow document. The contract is unchanged. 1.5.0 adds the paywall exit survey (7.1), in-app web checkout (3.11.7) and coupons on web checkout; older SDKs do not show the survey and keep working unchanged with the server.

Additionally, the server SDK (TypeScript, Node):
- `MonaryoServer(secretKey).getSubscriber(appUserId)`.
- `MonaryoServer(secretKey).setAttributes(appUserId, map)`.
- Web purchase link (4.7): `createWebLinkUrl(linkId, { appUserId, expiresInSeconds? })`, `redeemWebPurchase(appUserId, { code } | { checkoutId })`.
- Wallet (3.10, 4.5): `getWallet`, `spendCurrency`, `getWalletTransactions`, `grantCurrency`, `revokeCurrency`; all of them take `appUserId` as the first parameter. Increasing and taking back a balance exist only in the server SDK.
- `verifyWebhook(rawBody, headers, secret)`: recognizes all types in 5 and 5.1; optionally parses the `data.attributes`, `data.transferredFrom`, `data.transferredTo`, `data.entitlementId` and `data.expiresAt` fields. It does not reject an unknown `subscriber.*` type; it parses it in the `subscriber.updated` format (forward compatibility). It parses the wallet types (`wallet.credited`, `wallet.debited`, `wallet.refunded`) with their own `data` shape. Other unknown types are not rejected either: `type` is `unknown`, the type sent by the server is in `rawType`, and `data` is returned as is; respond to these events with `2xx` as well. The Customer Center types (`customer_center.*`) also arrive this way; the shape of `data` is the `CustomerCenterEventData` type.

### 7.4 Onboarding flows (1.3.0)

- `getFlow(flowId)`: calls 3.13.1. It is not cached; it fails when there is no network or the flow is not published (`flow_not_found`). The app
  then continues with its own first screen. In the wrappers (1.4.2) the result is `{ id, version, document }` and the document is passed on as the
  server sent it (in Unity as the `DocumentJson` text); errors are thrown. The native SDKs also expose the raw document: Swift
  `MonaryoFlow.rawDocument`, Kotlin `MonaryoFlow.documentJson`.
- `presentFlow(flowId, options)`: downloads the flow, opens it full screen and returns one result when it closes.
  - Result: `status` (`completed` | `dismissed`), `answers` (question ID → option IDs), `lastScreenId`. A download or rendering error is an
    exception in the native SDKs and `status: error` with an error code in the wrappers (React Native, Capacitor, Unity, Kotlin Multiplatform).
  - `options.onRequestNotifications`: called for the `requestNotifications` action; the app shows the permission prompt and returns whether it was
    granted. The SDK never asks for permission itself. Without it the flow continues immediately. `options.onOpenUrl`: when given, the app opens the link.
- Native view: Swift `FlowView`, Kotlin `Flow` (Compose), Flutter `MonaryoFlowView`, JS `renderFlow(container, flow, options)`.
- `showPaywall` opens the placement's paywall over the flow and sends the paywall events as in 3.6.
- Shared behaviour is defined by `x-monaryo-rules` in `contracts/flow-v1.json`: trailing buttons stay at the bottom; unknown components are skipped; text
  follows the dynamic type size and layout follows the writing direction; options report their selected state to screen readers; tap targets are at least 44 pt/48 dp.

### 7.5 Purchase failure reasons (1.4.0)

The `code` of an SDK error does not change (backward compatibility). From 1.4.0 store errors carry two more fields: `failureReason`
(the table below; identical on every platform) and `storeCode` (the store's raw code, 3.6.1). The `errorCode` of the 3.6.1 events is
this reason.

| failureReason | Apple (StoreKit 2) | Google (Play Billing) | What the app should do |
|---|---|---|---|
| `cancelled` | `userCancelled` | `USER_CANCELED` | Show no error |
| `pending` | `.pending` | pending purchase | Say "payment is awaiting approval"; the entitlement opens later |
| `network_error` | `StoreKitError.networkError` | `NETWORK_ERROR` | Ask the user to check the connection, retry |
| `store_unavailable` | – | `SERVICE_UNAVAILABLE`, `SERVICE_DISCONNECTED`, `SERVICE_TIMEOUT` | Retry later |
| `billing_unavailable` | `PurchaseError.purchaseNotAllowed` | `BILLING_UNAVAILABLE` | Payments are off on the device; point to settings |
| `insufficient_funds` | – | `PAYMENT_DECLINED_DUE_TO_INSUFFICIENT_FUNDS` (sub-response code) | Suggest another payment method |
| `feature_not_supported` | `StoreKitError.unsupported` | `FEATURE_NOT_SUPPORTED` | Ask the user to update the store app |
| `product_not_available` | `PurchaseError.productUnavailable`, `StoreKitError.notAvailableInStorefront` | `ITEM_UNAVAILABLE` | Hide the product; check the store configuration |
| `product_already_owned` | – | `ITEM_ALREADY_OWNED` | Call `restorePurchases()` |
| `product_not_owned` | – | `ITEM_NOT_OWNED` | Refresh the state |
| `offer_not_eligible` | `PurchaseError.ineligibleForOffer` | `USER_INELIGIBLE` (sub-response code) | Offer the purchase without the offer |
| `offer_invalid` | `invalidOfferIdentifier`, `invalidOfferPrice`, `invalidOfferSignature`, `missingOfferParameters` | – | Developer error; check the offer definition |
| `not_entitled` | `StoreKitError.notEntitled` | – | Developer error; check the app entitlements |
| `developer_error` | `PurchaseError.invalidQuantity` | `DEVELOPER_ERROR` | Developer error |
| `store_problem` | `StoreKitError.systemError`, `.unknown`, unknown | `ERROR`, unknown code | Retry later; `storeCode` is kept for support |

Play can add a detail code to a purchase error (`OnPurchasesUpdatedSubResponseCode`). The detail takes precedence over the general code
and is written after a slash in `storeCode`: `BILLING_UNAVAILABLE(3)/PAYMENT_DECLINED_DUE_TO_INSUFFICIENT_FUNDS(1)`. New reasons may be
added; treat an unknown reason like `store_problem`.

For Amazon and web payments the matching reasons are used (`cancelled`, `pending`, `network_error`, `product_not_available`,
`product_already_owned`, `store_problem`).

### 7.6 Linking a purchase to the subscriber (1.4.0)

Purchases completed outside the app (offer codes, purchases started from the App Store, payments awaiting approval, subscriptions that renew
while the app is closed) are written straight to the right subscriber from the store notification:

- **Apple**: the SDK sends `appAccountToken` with every purchase. The value is the UUID built from the first 16 bytes of the SHA-256 digest
  of `appUserId` (UTF-8): the top four bits of the 7th byte are set to `0101` (version 5) and the top two bits of the 9th byte to `10`;
  it is written in lowercase. When the app supplies its own `appAccountToken` the SDK does not change it (that purchase is not matched
  until the SDK reports it).
- **Google**: the SDK sends the SHA-256 digest of `appUserId` (64 hexadecimal characters) as `obfuscatedAccountId`.
- For a notification whose chain is unknown the server matches this value against the app's subscribers; without a match the notification
  stays `ignored` (`chain_unknown`) and is processed when the SDK reports the transaction. When the identity changes (`logIn`) the next
  purchase carries the digest of the new identity.

### 7.7 Provisional access while the server is unreachable

When a purchase completes while the Monaryo server is unreachable, the SDK opens a **provisional** entitlement based on the transaction that the
store verified on the device, so the user can use what they paid for. Scope: iOS and macOS (StoreKit 2), Android (Play Billing), and React Native,
Capacitor, Unity and Kotlin Multiplatform, which use these cores; Flutter applies the same rules in its own layer.

**When does it open?** Only when reporting the purchase ends with a network error or `5xx`, and all of these hold:

- The store verified the transaction on the device: a `verified` StoreKit transaction (never `unverified`) or a Play purchase in the
  `PURCHASED` state. Pending, refunded, upgraded, expired and consumable purchases open nothing.
- The transaction belongs to the current user (`appAccountToken` / `obfuscatedAccountId`, 7.6).
- The product is in the map whose signature was verified (3.4.4). If the map never reached this device, nothing opens.
- The environment matches: the App Store transaction's environment equals the key's (local StoreKit testing in Xcode opens nothing). The device
  cannot recognize Play license tests; a debug build with a production key opens nothing.
- The server has not rejected this transaction before.

It does not open on an explicit server answer (`4xx`, including `429`) or on a signature or decoding error; the error is returned as before.

**How does it look?**

- `purchase` does not fail; it returns `CustomerInfo`. On the entitlement `isProvisional` is `true`, `isActive` is `true`, `willRenew` is `false`
  and the period type is unknown; `CustomerInfo.hasProvisionalEntitlements` is `true`. This means "verified on the device, not yet confirmed by the server".
- `subscriptions` does not change. A `verified` `verification` becomes `notRequested`: a provisional entitlement is not a signed server response.
- An entitlement the server reports as active is never replaced. Only the server's information is written to the cache.

**How long does it last?** At most 3 days from the purchase; earlier if the product's `accessSeconds` or the store expiration is earlier.
`expiresAt` shows that moment. Retries do not extend it and setting the device clock back does not restart it. Three days is the period after
which Google refunds a purchase that is not acknowledged.

**When the server is back.** The transaction stays unfinished (Apple) or unacknowledged (Google) in the store and is sent again from the queue with
the same body: at app launch, when the app comes to the foreground, on the next server read, and at growing intervals while the app is open (30 seconds
to 15 minutes). On `200` the server's information applies and the transaction is finished. If the server rejects it, provisional access closes at
once and the same transaction does not open access again. It also closes as soon as the store shows a refund. `logOut()` deletes provisional access;
an anonymous user's access moves to the new ID with `logIn`.

`restorePurchases` and wallet balances are out of scope: both need a server response.

**Turning it on and off:** `configure(offlinePurchaseAccess: true | false)`. If omitted:

| Verification mode (3.7.3) | Default | Reason |
|---|---|---|
| `informational` | On | In 1.4.0 and earlier the purchase ended with an error in this case and a paying user had no access; the change only works in their favor. |
| `enforced` | Off | This mode means "trust only entitlements signed by the server"; the developer turns provisional access on deliberately. |
| `disabled` | Always off | Signatures are not verified, so the map cannot be trusted. |

It is always off in observer mode and in the Test Store. Client checks can be bypassed on a rooted or jailbroken device; the time limit bounds that
risk. If you unlock high-value content on your own server, check the entitlement with a webhook or the endpoints in section 4: a provisional
entitlement never appears on the server.

**Not supported**

- **Amazon Appstore:** a receipt can be verified only with Amazon's server service (RVS); there is no signed transaction to verify on the device.
  The receipt is stored and sent when the server is back.
- **Web and desktop payments:** the server starts the payment and confirms it with the provider's notification; there is no store transaction on the device.
