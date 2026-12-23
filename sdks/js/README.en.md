# @monaryo/sdk

Turkish: [README.md](README.md)

The official TypeScript SDK for Monaryo. It has two entry points:

| Entry point | Environment | Key |
|---|---|---|
| `@monaryo/sdk` | Browsers and any JS environment | Public key (`mpk_…`) |
| `@monaryo/sdk/server` | Node.js server | Secret key (`msk_…`), webhook secret (`whsec_…`) |

- No runtime dependencies; only `fetch` and Web Crypto / `node:crypto` are used.
- Ships ESM and CommonJS output with complete TypeScript types.
- Supports Node 18 and later and current browsers. Signed response verification requires Web Crypto Ed25519 (Node ≥ 20; Chrome/Edge 137+, Firefox 129+, Safari 17+); for the behavior in unsupported environments see [Signed responses](#signed-responses-trusted-entitlements).
- Release history: [CHANGELOG.en.md](./CHANGELOG.en.md).

```sh
npm install @monaryo/sdk
```

## Client (`@monaryo/sdk`)

```ts
import { Monaryo, isMonaryoError } from '@monaryo/sdk';

const monaryo = Monaryo.configure({
  apiKey: 'mpk_…',            // an msk_ key is rejected
  // appUserId: 'user_42',    // if omitted, an anonymous identity ($anon:<uuid>) is used
  // baseUrl: 'http://localhost:8080',
  // storage: custom storage   // default localStorage, otherwise memory
});

const info = await monaryo.getCustomerInfo();
if (info.activeEntitlements['premium']) {
  // premium content
}

const offerings = await monaryo.getOfferings();
for (const pkg of offerings.current?.packages ?? []) {
  console.log(pkg.identifier, pkg.packageType, pkg.platformProductIds);
}
```

After configuration, the same instance is available as `Monaryo.shared`.

### API

| Method | Description |
|---|---|
| `Monaryo.configure(config)` | Starts the SDK and returns the shared instance. |
| `getCustomerInfo({ forceRefresh? })` | Returns the subscriber's entitlements (`GET /sdk/v1/subscribers/{id}`). |
| `getOfferings({ forceRefresh? })` | Returns the offerings, the store product IDs of their packages and the web price, if any. |
| `logIn(appUserId)` | Links the current identity to a real one; returns `{ customerInfo, created }`. |
| `logOut()` | Generates a new anonymous identity and returns its `CustomerInfo`. |
| `redeemWebPurchase(codeOrUrl)` | Attaches a purchase made through a purchase link without an identity to the current user (contract 3.16). |
| `subscribe(listener)` | Called when `CustomerInfo` changes; returns the function that unsubscribes. |
| `getAppUserId()` / `isAnonymous()` | Returns the current identity and whether it is anonymous. |
| `setAttributes(map)` | Writes the attributes of the current identity; returns `{ updated, deleted, ignored }`. |
| `setEmail` / `setDisplayName` / `setPhoneNumber` | Shortcuts for `$email`, `$displayName`, `$phoneNumber`; `null` deletes. |
| `getWallet()` | Returns the virtual currency balances; not cached. |
| `spendCurrency({ currency, amount, reference?, idempotencyKey? })` | Spends from the wallet; returns the transaction and the new balance. |
| `getWalletTransactions({ currency?, limit?, cursor? })` | Pages through wallet transactions from newest to oldest. |
| `getOffers(productId?)` | Returns the store offers and the subscriber's eligibility (`GET /sdk/v1/offers`). |
| `openOfferCodeRedemption(offer)` | Returns the redemption address of an offer code and opens it in a new tab. |
| `purchase(package, options?)` | Starts a web payment (see [Web payments](#web-payments-stripe-paddle-iyzico)) or, when the Test Store is on, makes a test purchase; `{ customerInfo, productIdentifier, transaction }`. |
| `resumeCheckout()` | Reads the result from the server after returning from the payment page; `null` if there is no pending payment. |
| `restorePurchases()` | Forces a refresh of `CustomerInfo` from the server. |

`config` fields: `apiKey`, `appUserId?`, `baseUrl?`, `storage?`, `fetch?`, `timeoutMs?` (default 15000), `retryBaseDelayMs?` (default 500), `country?`, `appVersion?`, `entitlementVerification?` (default `informational`), `signingPublicKeys?`, `useTestStore?` (default `false`), `logLevel?` (default `warn`); for web payments `checkout?` (default `redirect`), `successUrl?`, `cancelUrl?`, `openCheckoutUrl?`.

### Behavior

- **There are no App Store or Google Play purchases on the web**; payments are taken with the payment provider you connect. A package with a web price has `webProduct` and `product` (localized price); without a web price these fields are not added. Every package comes with `platformProductIds` (`apple`, `google`, `stripe`). For subscriptions the Google ID has the form `productId:basePlanId`.
- **Cache:** `getCustomerInfo` and `getOfferings` write the last successful response to storage. If there is a cache entry fresher than 5 minutes, no network request is made.
- **Offline fallback:** on a network error, timeout, `429` or `5xx`, the cached value is returned if there is one (even if it has expired); otherwise the error is thrown.
- **Retries:** on `429`, `502`, `503` and `504` responses at most 3 attempts are made with exponential backoff (`Retry-After` is honored). Other `4xx` responses are not retried.
- **Identity:** on first launch `$anon:<uuid-v4>` is generated and kept in storage. After `logIn` the real identity is stored; every `logOut` call generates a new anonymous identity and clears the cache.
- **Listener:** notifies only when the content changes (a difference in `requestedAt` does not count). A listener that throws does not stop the others.
- **Log level (1.4.0):** the SDK writes to the console according to `logLevel`: `none`, `error`, `warn` (default), `info`, `debug`. The chosen level and the more important ones are written. The setting is process-wide (it also covers the built-in paywall, flow and Customer Center renderers); set it with `Monaryo.configure({ logLevel: 'debug' })` or later with `Monaryo.logLevel = 'none'`. Logs never contain `appUserId`, keys or tokens.
- Every request sends the `Authorization: Bearer <key>`, `X-Monaryo-SDK: js/1.5.0` and `X-Monaryo-Platform: web` headers; unless verification is disabled, `X-Monaryo-Nonce` is added as well.

### Placements

```ts
const offerings = await monaryo.getOfferings({ placement: 'onboarding' });

// or directly:
const paywall = await renderPlacementPaywall(container, 'onboarding', { monaryo });
```

The current offering is the one assigned to that placement in the console. The last successful response is stored per placement
(at most 20) and used offline; a placement without a cached response does not fall back to the general offering. Paywall events
are reported with the placement.

### Onboarding flows

Shows the onboarding flow published in the console (`contracts/flow-v1.json`) full screen on top of the page (1.3.0):

```ts
import { presentFlow, renderFlow } from '@monaryo/sdk';

try {
  const result = await presentFlow('onboarding', {
    onRequestNotifications: async () => (await Notification.requestPermission()) === 'granted',
  });
  if (result.status === 'completed') console.log(result.answers); // { goal: ['fitness'] }
} catch (error) {
  // flow_not_found, network_error …: the app continues with its own first screen
}

// To draw it in your own container:
const flow = await monaryo.getFlow('onboarding');
renderFlow(container, flow, { monaryo, onFinish: (result) => console.log(result.status, result.lastScreenId) });
```

The SDK sends the screen and answer events (`flow_viewed`, `flow_screen_viewed`, `flow_answer`, `flow_completed`, `flow_dismissed`).
When a question defines an attribute key, the server stores the answer as a subscriber attribute; no separate `setAttributes` call is needed.
The SDK never asks for notification permission: the flow's `requestNotifications` action calls `onRequestNotifications`, and without it the flow continues right away.
Component types the SDK does not know are skipped; the `showPaywall` action opens the placement's paywall.
Download and rendering errors are thrown as `MonaryoError` (`flow_not_found`, `network_error` …). `presentFlow` resolves with
`{ status: 'completed' | 'dismissed', answers, lastScreenId }`; an open flow can be closed through `signal`.

### Only in the mobile SDKs

- **Observer mode** (`observerMode`, `recordPurchase`): there is no web equivalent. Monaryo starts web payments and records them
  from the provider's notification, so there is no separate store transaction to record.
- **Plan changes** (`changeSubscription`): the plan of a web subscription is changed on the payment provider's management page.

### Signed responses (trusted entitlements)

```ts
const monaryo = Monaryo.configure({
  apiKey: 'mpk_…',
  entitlementVerification: 'informational', // 'disabled' | 'informational' (default) | 'enforced'
  // signingPublicKeys: ['<32-byte Ed25519 public key, base64>'], // embedded key (recommended)
});

const info = await monaryo.getCustomerInfo();
if (info.verification === 'failed') {
  // the response may have been modified on the network; do not unlock sensitive content
}
```

- Every `/sdk/v1` request (except `/sdk/v1/keys`; a new one on every retry) sends an `X-Monaryo-Nonce` of 18 random bytes. The message from contract 3.7.2 is built with the `X-Monaryo-Signature`, `X-Monaryo-Signature-Key-Id` and `X-Monaryo-Signature-Timestamp` response headers, and the Ed25519 signature is verified with Web Crypto (`crypto.subtle`). The path in the message is the full path as the server sees it (including the path prefix of `baseUrl`).
- If a header is missing, the signature is invalid, the nonce does not match or `|now − timestamp| > 5 min`, the result is `failed`.
- `informational`: the result is written to the `CustomerInfo.verification` field and entitlements are still returned (a failure is logged once to the console as a warning). `enforced`: an untrusted response (including error responses) throws `signature_verification_failed` (`status: 0`, `detail`: `missing_headers | invalid_headers | clock_skew | unknown_key | invalid_signature | unsupported_environment`) and the cache is not updated; offerings, offer eligibility and Test Store responses follow the same rule. Only `429`/`5xx` responses that cannot be verified (e.g. a proxy's `502`) become a temporary server error, without their body being read. `disabled`: no nonce is sent and the result is `notRequested`.
- Keys: if `signingPublicKeys` is given, only those are used. Otherwise `GET /sdk/v1/keys` is called on the first verification, and keys with `algorithm: "Ed25519"`, 32 bytes and a matching recomputed `keyId` are kept in storage (`monaryo.signingKeys`). If the key ID in a response is unknown (key rotation), the endpoint is read again; at most once a minute for the same ID.
- A `CustomerInfo` returned from the cache carries the result from the moment it was stored; records left over from 1.0.0 return `notRequested`.
- **Environments without Ed25519 support** (an old browser, Node 18 without `globalThis.crypto`): verification is not possible. In `informational` mode the result is `notRequested`, not `failed`, and a warning is logged once (there is no evidence that the response was modified; it just could not be verified). In `enforced` mode every response throws `signature_verification_failed` (`detail: 'unsupported_environment'`). On Node 18 it can be enabled with `globalThis.crypto = (await import('node:crypto')).webcrypto`.
- For cross-origin calls from a browser, the server's CORS response must allow the `X-Monaryo-Nonce` request header and expose the signature headers through `Access-Control-Expose-Headers`; otherwise the headers cannot be read and the result is `failed`.
- Low-level helpers: `verifyResponseSignature(input, resolveKey, now?)`, `buildSignatureMessage`, `computeSigningKeyId`, `isEd25519Supported`.

### Web payments (Stripe, Paddle, iyzico)

Once you connect your payment provider in the console and map a web price to the product, packages come with the real price and `purchase` opens the provider's payment page. Card details are entered only on that page, and the money goes directly to your own provider account.

```ts
const monaryo = Monaryo.configure({ apiKey: 'mpk_…', appUserId: 'user_42' });

// On every page load: the user may have come back from the payment page.
const resumed = await monaryo.resumeCheckout();   // null if there is no pending payment
if (resumed?.status === 'completed') unlock(resumed.customerInfo);
else if (resumed?.status === 'pending') showPendingNotice(); // confirmation is late; subscribe also reports the result

const pkg = (await monaryo.getOfferings()).current!.packages.find((p) => p.webProduct)!;
console.log(pkg.product!.displayPrice, pkg.webProduct!.trialPeriod); // "$9.99" 'P7D'

button.onclick = async () => {
  try {
    const { customerInfo } = await monaryo.purchase(pkg, { checkout: 'popup' });
    unlock(customerInfo);
  } catch (error) {
    if (!isMonaryoError(error)) throw error;
    if (error.code === 'purchase_cancelled') return;          // the user gave up; do not show an error
    if (error.code === 'buyer_required') askBuyer(error.fields); // iyzico: missing buyer fields
  }
};
```

| Mode | Behavior |
|---|---|
| `redirect` (default) | Goes to the provider in the same tab. The promise does not settle because the page is left; on return, `resumeCheckout()` gives the result (`configure` starts it automatically). |
| `popup` | Opens a new window and waits for the result on the same page. Call `purchase` directly in the click handler; if the browser blocks the window, the SDK falls back to `redirect`. |
| `openCheckoutUrl` (configuration) | For desktop apps such as Electron and Tauri, so that you can open the address in the system browser (e.g. `(url) => shell.openExternal(url)`); the SDK polls for the result. Without a return URL, Monaryo's "you can return to the app" page opens. |

- Options: `checkout`, `successUrl`, `cancelUrl`, `locale`, `buyer`, `couponCode`, `signal` (`AbortSignal`). The first three can also be given to `configure`. Without a URL, the user returns to the current page.
- **Coupon (1.5.0):** `purchase(pkg, { couponCode: 'SUMMER25' })` adds a coupon defined in the console to the checkout session; whitespace is trimmed, the case is kept, and an empty code is not sent. The provider applies the discount. A coupon that cannot be applied opens no session; the error is a `MonaryoError` with `coupon_invalid`, `coupon_expired`, `coupon_limit_reached`, `coupon_customer_limit`, `coupon_not_applicable`, `coupon_currency_mismatch`, `coupon_amount_too_high`, `coupon_provider_unsupported`, `coupon_duration_unsupported`, `coupon_trial_unsupported` or `coupon_provider_permission`.
- **Return URLs** must be `https` and their origins must be in the allowed list in the console (`return_url_not_allowed`); `http://localhost` is also accepted in sandbox.
- **Arriving at the return URL is not proof of payment.** The SDK uses the `monaryo_checkout` value only to know which session to ask about; it reads the result from the server (every 2 seconds, for at most 10 minutes) and removes the parameter from the address bar.
- **Protection against double payment:** the `Idempotency-Key` is written to storage before the request. After a network error or a closed tab, the same purchase uses the same checkout session; if it has been paid in the meantime, the result is returned directly.
- `buyer` is not stored, only passed to the provider. iyzico requires `name`, `surname`, `email`, `phone`, `identityNumber`, `address`, `city`, `country`; missing ones are listed in the `fields` of the `buyer_required` error.
- Errors: `store_not_available` if there is no web price, `purchase_cancelled` if the user gives up, `payment_pending` if time runs out, `store_error` if the payment fails, `already_subscribed` if the same subscription is active, `web_payments_not_configured` if no provider is connected.
- **Failure reason (1.4.0):** the `code` does not change; the error also carries `failureReason`: `cancelled` when the user gives up or the session expires, `pending` for a payment without a result, `store_problem` for a failed payment. It stays `null` when Monaryo rejects the request and on a network error. The payment provider passes no raw error code, so `storeCode` is `null` for web payments.
- **Purchase attempt events (1.4.0):** the result of every attempt is written to the event queue automatically: `purchase_completed`, `purchase_cancelled`, `purchase_pending` or `purchase_failed` (`store` is the provider: `stripe`, `paddle`, `iyzico`). The `errorCode` of `purchase_failed` is the failure reason (`store_problem`), the server code when Monaryo rejects the request (e.g. `already_subscribed`), and `network_error` when Monaryo cannot be reached. In `redirect` mode the result is reported once by `resumeCheckout()` on return; a payment still in progress is not a result if the user has not come back from the payment page, and a session paid after it was abandoned sends `purchase_completed` as well. The package context (`offeringId`, `packageId`) is always added; the paywall context is added when the purchase starts from the built-in paywall or within one minute of a `purchase_started` event. If the event cannot be sent, the purchase result neither changes nor is delayed.
- **In iOS and Android apps**, digital products must use the store's own purchase. Do not use web payments in a WebView inside your mobile app.
- The address for managing a subscription (cancelling, changing the card) is created only on your server with the secret key; see [Managing web subscriptions](#managing-web-subscriptions). **Never put the secret key (`msk_`) in the client.**

### Offers

```ts
const offers = await monaryo.getOffers();            // or getOffers('premium_annual')
const code = offers.find((o) => o.kind === 'offer_code' && o.isEligible);
if (code) monaryo.openOfferCodeRedemption(code);     // redemptionUrl opens in a new tab (noopener)
```

- `StoreOffer`: `store`, `kind` (`promotional | win_back | offer_code | developer_offer`; unknown kinds arrive as text), `productId`, `offerIdentifier`, `displayName`, `isEligible`, `requiresSignature`, `code`, `redemptionUrl`. Eligibility varies by subscriber, so it is not cached.
- Because there are no store purchases on the web, the client has no purchase with an offer (`purchase(package, offer)`) and no Apple promotional signature. For an offer code the address is `redemptionUrl` or, for Google when it is missing, `https://play.google.com/redeem?code=<code>`; only `https` addresses are opened. `offerRedemptionUrl(offer)` returns the address without opening it; `openOfferCodeRedemption(offer, { open: false })` does not open it either.
- Errors: `validation_failed` for an offer that is not an `offer_code`; `offer_not_eligible` if the subscriber is not eligible or there is no address.

### Test Store

```ts
const monaryo = Monaryo.configure({ apiKey: 'mpk_…', useTestStore: true });
const pkg = (await monaryo.getOfferings()).current!.packages[0]!;
console.log(pkg.product); // { identifier, title, price: null, displayPrice: null, subscriptionPeriod: 'P1Y', isTestStoreProduct: true, … }
const { customerInfo, transaction } = await monaryo.purchase(pkg);
await monaryo.restorePurchases(); // in the Test Store, restore = forced refresh from the server
```

- The Test Store is for trying things out without connecting a payment provider (turned on per app in the console). While it is on, web payments are not used and packages are returned with a Test Store product that has no price; the product ID is the Apple ID or, if there is none, the part of the Google ID before `:`. A package whose product cannot be resolved is skipped.
- `purchase(package)` → `POST /sdk/v1/test-store/purchases` `{ appUserId, productId, period, presentedOfferingId }` (with an `Idempotency-Key`). The period comes from the package ID: `$annual` `P1Y`, `$six_month` `P6M`, `$three_month` `P3M`, `$two_month` `P2M`, `$monthly` `P1M`, `$weekly` `P1W`; for others it is not sent. The subscriber in the response is written to the cache and listeners are notified.
- When the Test Store is off, `purchase` starts a web payment; when it is on and the package has no product, `product_not_available`; if the Test Store is off on the server, `test_store_disabled` (409).
- Renewal, cancellation, billing issue, expiration and refund are simulated from the console; the new state is read with `getCustomerInfo({ forceRefresh: true })`.
- The result of purchases and restores is reported as an event with `store: 'test'` (`purchase_completed`, `purchase_failed`, `restore_completed`, `restore_failed`; 1.4.0).

### Customer Center

```ts
import { Monaryo, renderCustomerCenter } from '@monaryo/sdk';

const monaryo = Monaryo.configure({ apiKey: 'mpk_…' });
const center = renderCustomerCenter(document.getElementById('account')!, {
  monaryo,
  supportEmail: 'support@acme.com',   // mailto with appUserId in the subject line; or supportUrl: 'https://…'
  // locale: 'en-US', colorScheme: 'auto', strings: { title: 'My membership' }, timeZone: 'Europe/Istanbul',
  onClose: () => center.destroy(),
});
await center.refresh(); // reads from the server again
```

- **Cancel and refund flow** (1.4.0): when turned on in the console (Purchase Setup → Customer center), **Cancel subscription** and **Request a refund** show an optional reason survey, an offer that fits the reason and the store's screen. The customer can go straight to the store at every step; if the settings cannot be read within 3 seconds the store opens without waiting. Offers that need a purchase are not shown on the web. If you build your own screen, use `getCustomerCenterConfig`, `trackCustomerCenterEvent`, `claimCustomerCenterAccess` and `CustomerCenterFlowSession`.
- Shows: active, in-grace-period, billing-issue and paused subscriptions (status label, renewal or expiry date in the device locale, store, `Test`/`Sandbox` badge), active entitlements not shown with a subscription (e.g. lifetime), and empty, loading and error (try again) states.
- Actions: "Manage subscription" (`managementUrl`, `https` only, in a new tab), "Restore purchases" (`restorePurchases()`, result in a `role="status"` live region), "Contact support" (email or URL; hidden if neither is given). **Cancel** and **Request a refund** are shown only when that flow is turned on in the console; refunds are requested on Apple's or Google's refund page and are not available for web payments.
- **Web subscriptions** (Stripe, Paddle, iyzico) show "Web" as the store. If you give `getWebManagementUrl: () => Promise<string>`, the "Manage web subscription" button goes to the `https` address [created](#managing-web-subscriptions) by your own server; otherwise a text tells the user where to manage the subscription.
- Texts are available in 30 languages (tr, en, de, fr, es, pt, it, ar, ru, ja, he, nl, pl, uk, ro, cs, hu, el, bg, sv, da, nb, fi, zh, ko, hi, id, vi, th, az). The first preferred language is used, the region is dropped (`pt-BR` → `pt`) and unlisted languages use `en`; override them with `strings`. In Arabic and Hebrew the screen is laid out right to left. The light/dark theme follows `prefers-color-scheme` (`--monaryo-cc-*` CSS variables, `monaryo-cc__*` classes). Accessibility: `role="region"` + heading, lists with `aria-labelledby`, errors with `role="alert"`, loading with `aria-busy`, `aria-disabled` on disabled buttons.
- Pure model for custom interfaces: `buildCustomerCenterModel(state, options)` (sections, rows, labels, visible actions).

### Web purchase link (redemption code)

A buyer who pays through a purchase link without an identity sees a single-use code and a button that opens your app on the payment result
page. The button's URL carries the code in the `monaryo_code` parameter. Pass the URL or the code to `redeemWebPurchase`; the purchase is attached to
the current user:

```ts
// `input`: the URL that opens the app, or the code typed by the buyer
const info = await monaryo.redeemWebPurchase(input);
```

- The code is valid for 60 minutes; once it expires (`redemption_code_expired`) the buyer reloads the payment result page and gets a new one.
- A wrong code gives `redemption_code_invalid`, a purchase attached to another user gives `redemption_code_used`, and repeated attempts give
  `rate_limited`. A value without a code is rejected with `validation_failed` before any request is sent.
- Sending the same code again for the same user is harmless. If users sign in, call `logIn` first and `redeemWebPurchase` after it.

Details: [contract 3.16](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.en.md).

### Game wallet (virtual currency)

```ts
const { balances } = await monaryo.getWallet(); // [{ currency: 'gems', name: 'Gems', balance: 350, updatedAt }]

try {
  const { balance } = await monaryo.spendCurrency({ currency: 'gems', amount: 50, reference: 'sword_of_dawn' });
} catch (error) {
  if (!isMonaryoError(error)) throw error;
  if (error.code === 'insufficient_balance') openGemStore();
  else pendingKey = error.idempotencyKey; // if the outcome is unknown, retry with the same key
}

let page = await monaryo.getWalletTransactions({ currency: 'gems', limit: 50 });
if (page.nextCursor) page = await monaryo.getWalletTransactions({ currency: 'gems', limit: 50, cursor: page.nextCursor });
```

- Balances are not cached; without a network an error is returned. After a purchase, call `getWallet()` again in the purchase result or in a `CustomerInfo` listener.
- `spendCurrency` generates an `Idempotency-Key` for every call and sends the same one in automatic retries on `429`/`502`/`503`/`504` and network errors. A spend is not queued offline; the only balance to show is the server's response.
- If the outcome is unknown, repeat the same input with `error.idempotencyKey` and **without changing the identity** (on the server the key is bound to the subscriber identity); the spend is applied at most once.
- The amount is an integer from 1 to 1,000,000,000; invalid input is rejected with `validation_failed` without sending a request. Server codes: `insufficient_balance`, `client_spend_disabled`, `currency_not_found`, `idempotency_key_reused`, `balance_limit_exceeded`.
- `reason` is an open set: `purchase`, `grant`, `spend`, `refund`, `adjustment`, `expire`; an unknown value is kept as is. The result of the response signature check is in the `verification` field.
- A balance beyond the safe integer range (`Number.MAX_SAFE_INTEGER`) is not rounded; an `unexpected_response` error is raised.

### Attributes

```ts
const result = await monaryo.setAttributes({ $email: 'ada@example.com', favorite_team: 'Chicago Bulls', plan_hint: null });
// result: { updated: 2, deleted: 1, ignored: [] }
await monaryo.setDisplayName('Ada');
```

- An attribute whose value is `null` is deleted. The call makes a `POST /sdk/v1/subscribers/{id}/attributes` request for the current identity (which may be anonymous).
- Rejected on the client (`MonaryoError`, `code: 'validation_failed'`, `status: 0`, the invalid keys in `fields`): `$` keys that are not in the reserved list (including `$ip`; the SDK does not send `$ip`), custom keys that do not match the `^[A-Za-z][A-Za-z0-9_.-]{0,39}$` pattern, values longer than 500 characters, and calls with more than 50 keys or none.
- Reserved keys: `$email`, `$displayName`, `$phoneNumber`, `$apnsTokens`, `$fcmTokens`, `$idfa`, `$idfv`, `$gpsAdId`, `$attConsentStatus`, `$refundDataConsent`.

### Custom storage

Any synchronous or asynchronous storage can be used (e.g. React Native `AsyncStorage`):

```ts
import AsyncStorage from '@react-native-async-storage/async-storage';
import { Monaryo, type MonaryoStorage } from '@monaryo/sdk';

const storage: MonaryoStorage = {
  getItem: (key) => AsyncStorage.getItem(key),
  setItem: (key, value) => AsyncStorage.setItem(key, value),
  removeItem: (key) => AsyncStorage.removeItem(key),
};

Monaryo.configure({ apiKey: 'mpk_…', storage });
```

`MemoryStorage` and `LocalStorageAdapter` are also exported ready to use.

### Paywall

A paywall published in the console arrives in the offering's `paywall` field (`id`, `version`, `experimentId`/`variant` if there is an experiment, `document`). If the subscriber is assigned to an experiment, `offerings.experiment` is present too. If there is no paywall, the fields are not added at all.

```ts
import { Monaryo, renderPaywall, isMonaryoError } from '@monaryo/sdk';

const monaryo = Monaryo.configure({ apiKey: 'mpk_…', appVersion: '1.4.0' /*, country: 'TR' */ });
const offering = (await monaryo.getOfferings()).current!;

const paywall = renderPaywall(document.getElementById('paywall')!, offering, {
  monaryo,                          // if given, events are sent (turn off with sendEvents: false)
  locale: 'en-US',                  // default navigator.languages
  colorScheme: 'auto',              // 'light' | 'dark' | 'auto' (prefers-color-scheme)
  // Packages with a web price already have their price and purchase; the next three options are only for your own flow.
  prices: { $annual: { price: '$39.99', period: 'year', pricePerMonth: '$3.33/month', trialDays: 7, productName: 'Annual' } },
  onPurchase: (packageId) => location.assign(`/checkout?package=${encodeURIComponent(packageId)}`),
  onRestore: () => { /* your restore flow */ },
  onClose: () => paywall.destroy(),
});
paywall.selectPackage('$monthly');
```

- **Web payments:** if `monaryo` is given and the package has a web price, the paywall shows the real price, period, monthly equivalent and trial days (override with `prices`); without an `onPurchase` the CTA calls `monaryo.purchase(package, purchaseOptions)`, and without an `onRestore` "Restore" refreshes the information from the server. The user giving up is not reported as an error; `destroy()` stops waiting for a pending payment. Without a web price, the CTA is a preview or redirects to your own flow through `onPurchase`.
- **Buying through the Test Store:** if `purchaseWithTestStore: true` is given and the `monaryo` client is configured with `useTestStore: true`, then without an `onPurchase` the CTA buys the selected package with `monaryo.purchase(package)`, and without an `onRestore` "Restore" calls `restorePurchases()`. While an operation is in progress the buttons are `disabled` and the root has `aria-busy="true"`. Results are reported through `onPurchaseCompleted(result)` and `onRestoreCompleted(info)`, errors through `onError(error, 'purchase' | 'restore')`. Without the option, the previous preview behavior stays exactly the same.
- If a package has neither a `prices` entry nor a web price, placeholders such as `{{price}}` are removed together with their adjacent separators, and empty price lines are not drawn.
- Locale: full tag (`pt-BR`) → language (`pt`) → `defaultLocale`; a missing key is taken from `defaultLocale`. `dir="rtl"` for `ar`, `fa`, `he`, `ur`, `ps`, `sd`, `yi`, `dv`, `ug`.
- Colors are set on the root element as the `--monaryo-background`, `--monaryo-surface`, `--monaryo-text`, `--monaryo-secondary-text`, `--monaryo-accent`, `--monaryo-on-accent`, `--monaryo-border` and `--monaryo-radius` CSS variables; class names start with the `monaryo-paywall__*` prefix.
- Security and accessibility: texts are written only with `textContent`; links are `https` only, with `target="_blank"` and `rel="noopener noreferrer"`. Packages use `role="radiogroup"`/`role="radio"` + `aria-checked` and are selected with the arrow keys/Home/End/Enter/Space; Escape closes. An image without an `altKey` gets `alt=""` and `aria-hidden`.
- Events: `paywall_impression` on rendering, `paywall_close` on closing, `purchase_started` on the CTA. When `monaryo.purchase` runs the purchase, it reports the result (`purchase_completed` …) with the paywall context; if you use your own flow through `onPurchase`, you send the result yourself with `trackPaywallEvent`.
- **Countdown, video, carousel, tabs (1.4.0):** a duration timer starts on the first view in this browser, is stored in `localStorage` and never restarts after it ends (the record is lost if site data is cleared). Muted video starts by itself; video with sound, `prefers-reduced-motion` and data saving wait for the user. The carousel does not advance by itself once touched or while reduced motion is on.
- **Visibility conditions (1.4.0):** by trial, package, tab, platform (`web`), language, country, countdown and custom variables. Unknown conditions count as not met.
- **Exit offer (1.4.0):** if one is set in the console, the close button or Escape replaces the paywall in place with a second screen; `onClose` is called when that screen closes. `prices` applies only to the main offering; give the prices of offerings reached through the countdown or the exit with `offeringPrices` (not needed if there is a web price).
- **Exit survey (1.5.0):** if the document has an `exitSurvey`, closing without a purchase (close button or Escape) opens a "why?" question as a `role="dialog"` on top of the page (classes `monaryo-paywall-survey*`). A due exit offer comes first; the survey is asked when that closes too. Frequency (`session`: once per page session, `days`: once per that many days in this browser) and `sampleRate` are applied on the device. An option sends a `paywall_survey_response` event (with `surveyOption` and the main paywall's fields); "Skip" and Escape send nothing. `onClose` is called once when the survey closes. Focus moves to the question and Tab stays in the dialog; the "Skip" label ships in 30 languages.
- **Custom variables (1.4.0):** `monaryo.setPaywallVariables({ firstName: 'Ada', plan: 'pro' })` or the `variables` option of `renderPaywall` provides the values of `{{custom.name}}`. Values are plain text (at most 200 characters), kept in memory only, never sent to the server, and cleared by `logOut`.
- Errors (`MonaryoError`, `status: 0`): `paywall_not_found`, `unsupported_paywall_schema` (document `schemaVersion` > 1; the offering can still be used, `paywall.document` is `null`), `invalid_paywall_document`, `paywall_no_packages`.
- For the web console and custom renderers: `parsePaywallDocument`, `buildPaywallModel` (DOM-free view model), `selectPaywallLocale`, `fillPaywallPlaceholders`, `isRtlLocale` and the `PaywallDocument`, `PaywallComponent`, `PaywallPalette` … types are exported.

**Offerings query and cache:** `getOfferings({ country?, appVersion? })` sends `country` (ISO 3166-1 alpha-2) and `appVersion` for experiment audiences; the call value overrides the configuration, and `null` sends nothing. If `country` is not given, the region of the language tag (`tr-TR` → `TR`) is used in the browser. The last successful response is stored with the paywall document; without a network the paywall is drawn from the cache.

**Event client:** `trackPaywallEvent({ type, offeringId, paywallId, paywallVersion?, experimentId?, variant?, packageId?, locale? })` adds a UUID v4 `id`, the identity and the time to the event, queues it on the device (at most 100) and sends events in batches of 50 through `POST /sdk/v1/events`. They are deleted on success, retried later with the same `id` on `429`/`5xx`/network errors (at startup, on the `online` event or with `flushPaywallEvents()`) and dropped on other `4xx` responses. `pendingPaywallEventCount()` returns the number of pending events.

**Purchase attempt events (1.4.0, contract 3.6.1):** the same method also accepts the `purchase_completed`, `purchase_cancelled`, `purchase_pending`, `purchase_failed`, `restore_completed` and `restore_failed` types: `trackPaywallEvent({ type, store, productId?, errorCode?, storeCode?, offeringId?, packageId?, paywallId?, paywallVersion?, experimentId?, variant?, placement?, locale? })`. `monaryo.purchase` sends these events itself; call it only when you run the purchase yourself. The input is validated with the contract rules and `validation_failed` is thrown otherwise:

- `store` is required: `apple`, `google`, `amazon`, `stripe`, `paddle`, `iyzico` or `test`.
- `productId` (1–255 characters) is required for `purchase_*` types and not given for `restore_*` types.
- `errorCode` is required for `purchase_failed` and `restore_failed` and not given for the other types; its format is `^[a-z][a-z0-9_]{1,47}$`.
- `storeCode` is optional: at most 80 printable ASCII characters; do not write personal data or error messages.

```ts
await monaryo.trackPaywallEvent({ type: 'purchase_failed', store: 'stripe', productId: 'premium_monthly', errorCode: 'store_problem', storeCode: 'card_declined', offeringId: 'default', packageId: '$monthly' });
```

> There is no Amazon Appstore on the web, and this SDK does not buy from it. A subscription bought on Android through Amazon appears as
> `store: 'amazon'` and is managed in the Amazon account.

## Server (`@monaryo/sdk/server`)

```ts
import { MonaryoServer } from '@monaryo/sdk/server';

const monaryo = new MonaryoServer({ secretKey: process.env.MONARYO_SECRET_KEY! }); // mpk_ is rejected

const subscriber = await monaryo.getSubscriber('user_42');
if (subscriber === null) {
  // no subscriber (404); a call with a secret key does not create the subscriber
}
```

Writing attributes uses the same endpoint and the same validation rules as the client, with the secret key:

```ts
const { updated, deleted, ignored } = await monaryo.setAttributes('user_42', { $email: 'ada@example.com', plan_hint: null });
```

Wallet endpoints (contract 4.5). `grantCurrency` and `revokeCurrency` exist only on the server:

```ts
await monaryo.grantCurrency('user_42', { currency: 'gems', amount: 100, reference: 'quest_7', note: 'Quest reward', idempotencyKey: 'quest_7:user_42' });
await monaryo.revokeCurrency('user_42', { currency: 'gems', amount: 20, reason: 'adjustment' });
await monaryo.spendCurrency('user_42', { currency: 'gems', amount: 50 });
const wallet = await monaryo.getWallet('user_42');
const page = await monaryo.getWalletTransactions('user_42', { currency: 'gems', limit: 50 });
```

If the subscriber does not exist, these calls throw `subscriber_not_found`. If you pass your own business key as `idempotencyKey`, the operation is applied once even if your process restarts.

Requests send `X-Monaryo-Platform: server`; the timeout and retry rules are the same as in the client. The server client sends no nonce and does not verify signatures; the returned `CustomerInfo.verification` is always `notRequested`.

### Managing web subscriptions

Creates a short-lived address where the user can cancel a web subscription or change the card (the customer portal for Stripe and Paddle, Monaryo's page for iyzico). It exists only on the server: call it after authenticating the user, and return the address to them.

```ts
const { url, expiresAt } = await monaryo.createManagementSession('user_42', { returnUrl: 'https://app.acme.com/account' });
```

`no_web_subscription` is thrown if there is no web subscription. Never put the secret key in the client; a call with a public key gets `secret_key_only`.

### Purchase link

Creates the user-specific, signed URL of an identified purchase link (contract 4.7). Give the URL only to a user you have verified with your own session:

```ts
const { url, expiresAt } = await monaryo.createWebLinkUrl('lnk_…', { appUserId: 'user_42' }); // 24 hours by default; expiresInSeconds 300–2,592,000
```

A purchase made through an anonymous link can also be attached from your server. For a buyer who lost the code, pass the checkout ID after you have verified who they are:

```ts
await monaryo.redeemWebPurchase('user_42', { code: 'ABCD-EFGH-JKMN-PQRS' });
await monaryo.redeemWebPurchase('user_42', { checkoutId });
```

### Webhook verification

`verifyWebhook` compares the signature (`Monaryo-Signature: v1=hex(HMAC-SHA256(secret, timestamp + "." + body))`) in constant time, accepts a timestamp within ±300 s (default) and returns the typed event. If verification fails, it throws `MonaryoWebhookError`.

The body must be passed **raw** (text or `Buffer`); the signature of a body that was parsed to JSON and serialized again does not match.

```ts
import express from 'express';
import { verifyWebhook, isMonaryoWebhookError } from '@monaryo/sdk/server';

const app = express();

app.post('/webhooks/monaryo', express.raw({ type: 'application/json' }), (req, res) => {
  try {
    const event = verifyWebhook(req.body, req.headers, process.env.MONARYO_WEBHOOK_SECRET!);
    if (event.type === 'subscriber.updated') {
      console.log(event.data.appUserId, event.data.reason, event.data.entitlements, event.data.attributes);
    } else if (event.type === 'subscriber.transfer') {
      console.log(event.data.transferredFrom, event.data.transferredTo);
    }
    res.sendStatus(200);
  } catch (error) {
    if (isMonaryoWebhookError(error)) return res.status(400).send(error.code);
    throw error;
  }
});
```

In Fetch-based frameworks (Next.js route handlers, Hono etc.):

```ts
const event = verifyWebhook(await request.text(), request.headers, secret, { toleranceSeconds: 300 });
```

Recognized types: `test`, `subscriber.updated` and the detailed types in 5.1 (`subscriber.initial_purchase`, `subscriber.renewal`, `subscriber.cancellation`, `subscriber.uncancellation`, `subscriber.billing_issue`, `subscriber.expiration`, `subscriber.product_change`, `subscriber.refund`, `subscriber.refund_reversed`, `subscriber.transfer`, `subscriber.alias`, `subscriber.promotional_grant`, `subscriber.promotional_revoke`, `subscriber.subscription_extended`). All `subscriber.*` types are parsed with the same `data` shape; an unknown `subscriber.*` type is not rejected and is parsed like `subscriber.updated`. Optional fields are present only if they are in the body: `data.attributes`, `data.transferredFrom`, `data.transferredTo`, `data.entitlementId`, `data.expiresAt`, `data.transaction`. `data.transaction` (1.4.0) is the summary of the store transaction behind the event and all of its fields are optional: `transactionId`, `productId`, `store`, `productType`, `periodType`, `purchasedAt`, `expiresAt`, `priceMicros`, `currency`, `country`, `offerId`, `offerType`, `basePlanId`, `cancelReason`, `cancelSurveyReason`, `nextProductId`, `priceChange` (`status`, `priceMicros`, `currency`, `effectiveAt`), `pausedUntil`, `recoveredFromBillingIssue`, `offerPeriod`, `refundedMicros`, `refundPercentage`, `refundReason`, `refundSource`, `purchaseType`, `commitment` (`plan`, `endsAt`, `paymentNumber`, `totalPayments`, `remainingPayments`, `totalPriceMicros`, `currency`), `cancellationScheduled`, `addOnProductIds`; an unrecognized field or value does not reject the event. As of 1.4.0 the `subscriber.paused`, `subscriber.price_change`, `subscriber.product_change_scheduled`, `subscriber.cancellation_scheduled` and `subscriber.consent_rescinded` types and the reasons with the same names are typed as well. The wallet types `wallet.credited`, `wallet.debited` and `wallet.refunded` carry the `data.currency`, `data.amount`, `data.balance`, `data.reason` and `data.source` fields and, only for refunds, `data.shortfall`. The Customer Center types (`customer_center.*`, 1.4.0) arrive as `'unknown'`; the shape of `event.data` is the `CustomerCenterEventData` type. Other unknown types are not rejected either: `event.type` is `'unknown'`, the type sent by the server is in `event.rawType` and the raw data is in `event.data`; respond to these events with `2xx` as well.

`MonaryoWebhookError.code` values: `invalid_secret`, `missing_header`, `invalid_header`, `invalid_signature`, `timestamp_out_of_tolerance`, `invalid_payload`.

## Errors

All API errors are thrown as `MonaryoError`:

```ts
try {
  await monaryo.getCustomerInfo();
} catch (error) {
  if (isMonaryoError(error)) {
    console.log(error.code, error.status, error.traceId, error.fields);
  }
}
```

- Server codes are the same as in the contract table: `invalid_api_key`, `public_key_not_allowed`, `validation_failed`, `subscriber_not_found`, `store_verification_failed`, `store_not_configured`, `store_unavailable`, `product_not_configured`, `environment_mismatch`, `rate_limited`, `transaction_not_found`, `entitlement_not_found`, `invalid_nonce`, `offer_not_found`, `offer_not_eligible`, `test_store_disabled`, `insufficient_balance`, `idempotency_key_reused`, `client_spend_disabled`, `currency_not_found`, `balance_limit_exceeded`, `redemption_code_invalid`, `redemption_code_expired`, `redemption_code_used`, `return_url_not_allowed`, `buyer_required`, `already_subscribed`, `web_payments_not_configured`, `checkout_not_found`, `checkout_in_progress`, `checkout_rejected`, `no_web_subscription`, `secret_key_only`, and the coupon codes (`coupon_…`, 1.5.0).
- The SDK's own codes (`status` is `0` or the HTTP status): `network_error`, `timeout`, `unexpected_response`, `http_error`, `configuration_error`, `secret_key_not_allowed`, `invalid_app_user_id`, `unsupported_paywall_schema`, `invalid_paywall_document`, `paywall_not_found`, `paywall_no_packages`, `signature_verification_failed`, `signature_verification_unavailable` (low-level helpers only), `store_not_available`, `product_not_available`, `purchase_cancelled`, `purchase_in_progress`, `payment_pending`, `store_error`.
- Purchase errors carry two optional fields next to `code` (1.4.0, contract 7.5): `failureReason` (`cancelled`, `pending`, `network_error`, `store_unavailable`, `billing_unavailable`, `insufficient_funds`, `feature_not_supported`, `product_not_available`, `product_already_owned`, `product_not_owned`, `offer_not_eligible`, `offer_invalid`, `not_entitled`, `developer_error`, `store_problem`; the web produces `cancelled`, `pending`, `product_not_available`, `store_problem`) and `storeCode` (the raw store code). Both are `null` for errors that are not purchase errors.
- When the ESM and CJS copies are loaded together, use `isMonaryoError` / `isMonaryoWebhookError` instead of `instanceof`.

## Types

`CustomerInfo`, `VerificationResult`, `EntitlementVerificationMode`, `StoreOffer`, `OfferKind`, `StoreProduct`, `StoreTransaction`, `PurchaseResult`, `PurchaseOptions`, `WebProduct`, `Checkout`, `CheckoutBuyer`, `ResumeCheckoutResult`, `ManagementSession`, `CustomerCenterModel`, `EntitlementInfo`, `SubscriptionInfo`, `NonSubscriptionTransaction`, `Offerings`, `Offering`, `Package`, `PackageType`, `PlatformProductIds`, `LogInResult`, `MonaryoStorage`, `WebhookEvent`, `SubscriberUpdatedEvent`, `WalletWebhookEvent`, `UnknownWebhookEvent`, `TestWebhookEvent`, `WebhookReason`, `Wallet`, `WalletBalance`, `WalletTransaction`, `WalletTransactionPage`, `WalletOperation` and others are exported from both entry points. Time fields are ISO 8601 UTC strings.

## Development

```sh
npm install
npm run build      # dist/esm and dist/cjs with .d.ts files
npm test           # builds and runs the tests with node:test
npm run typecheck  # tsc --noEmit
```
