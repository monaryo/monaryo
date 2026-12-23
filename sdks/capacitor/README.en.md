# @monaryo/capacitor

Turkish: [README.md](README.md)

The Ionic **Capacitor** plugin for Monaryo subscription and entitlement management. The native layer uses Monaryo's
own SDKs: **MonaryoSwift** (StoreKit 2) on iOS and **com.monaryo** (Google Play
Billing 8.3.0) on Android. On the web, subscriber information, offerings, identity and attributes work through **@monaryo/sdk** (sdks/js);
purchases are made on a Stripe, Paddle or iyzico payment page (see [Web payments](#web-payments-stripe-paddle-iyzico)).

Version 1.1.0 added signed response verification, store offers, the Test Store, and ready-made paywall and Customer Center screens.
Release history: [CHANGELOG.en.md](./CHANGELOG.en.md).

## Version compatibility

| Component | Version |
|---|---|
| Capacitor | 9.x (`@capacitor/core >= 9.0.0`). Verified version: 9.2.0 |
| iOS | 16.0+ (the Capacitor 9 minimum; StoreKit 2). Swift Package Manager and CocoaPods |
| Android | minSdk 26, compileSdk 37 (Capacitor 9 defaults), Java 21, AGP 9.4.1 |
| Play Billing | 8.3.0, kotlinx-coroutines 1.9.0, Jetpack Compose BOM 2025.06.01 (native paywall), activity-compose 1.8.2 (modal presentation), Tink 1.24.0 (Ed25519) |
| Web | `@monaryo/sdk` ^1.5.0 (peer dependency) |

## Installation

```sh
npm install @monaryo/capacitor @monaryo/sdk
npx cap sync
```

No additional setup is needed on iOS (no entitlement is required for in-app purchases). On Android the Play Billing permission
comes from the billing library's manifest.

## Configuration

```ts
import { Monaryo } from '@monaryo/capacitor';

// EXAMPLE key — not real. Use your public (mpk_) key from the console.
await Monaryo.configure({
  apiKey: 'mpk_example_key',
  appUserId: 'user_42',          // optional; a persistent anonymous identity ($anon:<uuid>) if omitted
  // baseUrl: 'http://localhost:8080', // optional; default https://api.monaryo.com
  android: { consumableProductIds: ['coins_100'] }, // optional: one-time products to consume
  entitlementVerification: 'informational', // optional: 'disabled' | 'informational' (default) | 'enforced'
  // signingPublicKeys: ['<32-byte Ed25519 public key, base64>'], // optional: embedded signing key
  // useTestStore: true,           // optional: Monaryo Test Store instead of the real store (development/testing only)
});
```

- A secret key (`msk_`) is **rejected** (`secret_key_not_allowed`) and never passed to the native layer.
- Other methods can be called without awaiting `configure`; they all wait for the configuration to finish.
- `entitlementVerification`, `signingPublicKeys` (standard base64, 32 bytes) and `useTestStore` are validated in the JS layer;
  an invalid value raises `configuration_error`.

## Usage

```ts
import { Monaryo, isMonaryoError, MonaryoErrorCode } from '@monaryo/capacitor';

const info = await Monaryo.getCustomerInfo();            // 5 min cache; the last value if there is no network
const isPremium = info.entitlements.premium?.isActive === true;

const unsubscribe = Monaryo.addCustomerInfoUpdateListener((next) => console.log(next.activeEntitlements));

const offerings = await Monaryo.getOfferings();
const annual = offerings.current?.annual;
if (annual) {
  try {
    const { customerInfo } = await Monaryo.purchasePackage(annual);
  } catch (error) {
    if (isMonaryoError(error) && error.userCancelled) {
      // the user changed their mind
    } else if (isMonaryoError(error) && error.code === MonaryoErrorCode.PaymentPending) {
      // the payment is awaiting approval; the listener fires when it completes
    } else {
      throw error;
    }
  }
}

await Monaryo.restorePurchases();
await Monaryo.syncPurchases();
await Monaryo.logIn('user_42');
await Monaryo.logOut();
await Monaryo.setAttributes({ favorite_team: 'Chicago Bulls', plan_hint: null });
await Monaryo.setPushToken(token);          // iOS: $apnsTokens, Android: $fcmTokens (web: unsupported_platform)
await Monaryo.setAdvertisingId(adId);       // iOS: $idfa, Android: $gpsAdId
await Monaryo.setAttConsentStatus('authorized'); // iOS only
await Monaryo.setAttributes({ $refundDataConsent: 'true' }); // consent to share data for Apple refund reviews (1.3.0)
unsubscribe();
```

Purchase order: store purchase → Monaryo verification (`POST /sdk/v1/purchases`) → finishing the
transaction (on Apple, `Transaction.finish()` only after Monaryo returns `200`). A package comes only from the
`getOfferings()` result; the native side looks the package up again in its own list, and no product ID or
price is accepted from JS. A second purchase at the same time is rejected with `purchase_in_progress`.

## In-app web checkout (1.5.0)

Sell a package through your own payment provider (Stripe, Paddle, iyzico) instead of the store and skip the store commission.
In the console turn on **Web payments → Settings → In-app web checkout** and pick the countries (an empty list means every
country).

```ts
if (await Monaryo.isWebPurchaseAvailable(pkg)) {
  // Show the "Buy on the web" button
  const info = await Monaryo.purchaseOnWeb(pkg);
  // With a coupon (1.5.0): await Monaryo.purchaseOnWeb(pkg, 'SUMMER25');
}
```

- `couponCode` (1.5.0) is optional: a coupon code defined in the console; whitespace is trimmed and an empty code is not sent. A coupon
  that cannot be applied opens no payment page and fails with a `coupon_…` code (e.g. `coupon_invalid`, `coupon_expired`,
  `coupon_not_applicable`). On the web the `@monaryo/sdk` web checkout is used.
- The page opens inside the app (Safari view on iOS, Custom Tab on Android); once paid the up-to-date `CustomerInfo` is returned.
- Closed without paying: `purchase_cancelled`; setting off: `web_checkout_not_allowed`; storefront country not selected:
  `web_checkout_country_not_allowed`; the provider did not complete the payment: `checkout_failed`.
- Store rules differ by country (for example the App Store allows external links in the US). Choosing where to offer it is your
  responsibility.

## Web purchase link (redemption code)

A buyer who pays through a purchase link without an identity sees a single-use code and a button that opens your app on the payment result
page. The button's URL carries the code in the `monaryo_code` parameter. Pass the URL or the code to `redeemWebPurchase`; the purchase is attached to
the current user:

```ts
import { App } from '@capacitor/app';

App.addListener('appUrlOpen', ({ url }) => {
  if (url.includes('monaryo_code=')) void Monaryo.redeemWebPurchase(url);
});

// The code typed by the buyer
const info = await Monaryo.redeemWebPurchase('ABCD-EFGH-JKMN-PQRS');
```

- The code is valid for 60 minutes; once it expires (`redemption_code_expired`) the buyer reloads the payment result page and gets a new one.
- A wrong code gives `redemption_code_invalid`, a purchase attached to another user gives `redemption_code_used`, and repeated attempts give
  `rate_limited`. A value without a code is rejected with `validation_failed` before any request is sent.
- Sending the same code again for the same user is harmless. If users sign in, call `logIn` first and `redeemWebPurchase` after it.

Details: [contract 3.16](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.en.md).

## Game wallet (virtual currency)

```ts
const wallet = await Monaryo.getWallet();
wallet.balances.forEach((item) => console.log(item.name, item.balance));

try {
  const result = await Monaryo.spendCurrency({ currency: 'gems', amount: 50, reference: 'sword_of_dawn' });
  console.log(result.balance); // balance after the spend
} catch (error) {
  if (!isMonaryoError(error)) throw error;
  if (error.code === 'insufficient_balance') openGemStore();
  else pendingKey = error.idempotencyKey; // if the outcome is unknown, retry with the same key
}

let page = await Monaryo.getWalletTransactions({ currency: 'gems', limit: 50 });
if (page.nextCursor) page = await Monaryo.getWalletTransactions({ currency: 'gems', limit: 50, cursor: page.nextCursor });
```

- Balances are not cached; without a network an error is returned. After a purchase, call `getWallet()` again in the purchase result or in a `CustomerInfo` listener.
- `spendCurrency` generates an `Idempotency-Key` for every call and sends the same one in automatic retries on `429`/`502`/`503`/`504` and network errors. A spend is not queued offline; the only balance to show is the server's response.
- If the outcome is unknown, repeat the same input with `MonaryoError.idempotencyKey` and **without changing the identity** (on the server the key is bound to the subscriber identity); the spend is applied at most once.
- The amount is an integer from 1 to 1,000,000,000; invalid input is rejected with `validation_failed` without sending a request. Server codes: `insufficient_balance`, `client_spend_disabled`, `currency_not_found`, `idempotency_key_reused`, `balance_limit_exceeded`.
- `reason` is an open set: `purchase`, `grant`, `spend`, `refund`, `adjustment`, `expire`; an unknown value is kept as is. The result of the response signature check is in the `verification` field.
- A balance beyond `Number.MAX_SAFE_INTEGER` is not rounded; it is rejected with `unexpected_response`.
- On the web, calls are made through `@monaryo/sdk`; a version of `@monaryo/sdk` that includes the wallet is required.

## Changing plans (upgrade and downgrade)

```ts
await Monaryo.changeSubscription(annual);
// Choose the mode yourself; with more than one active subscription, also name the old one:
await Monaryo.changeSubscription(annual, { replacementMode: 'deferred', oldProductId: 'premium_monthly' });
```

- **Google Play:** the old purchase token is found on the device automatically. The server closes the old subscription, so
  entitlements do not overlap. With a deferred change the returned `CustomerInfo` shows the old product until then. If there is
  no subscription to change you get `no_active_subscription`; with several and no old product given, `validation_failed`.
- **App Store:** the subscription group handles the change: an upgrade takes effect immediately and a downgrade at the end of
  the period; in different groups both subscriptions stay active. The replacement mode and the old product are ignored.
- **Web:** `unsupported_platform` unless the Test Store is on; the plan is changed on the payment provider's management page.
- **Test Store:** an ordinary test purchase is made.

| Mode | What happens |
|---|---|
| `automatic` (default) | `charge_prorated_price` if the price per unit of time goes up, `deferred` if it goes down, `with_time_proration` if the prices cannot be compared, `charge_full_price` when moving to a prepaid plan. Between base plans of the same subscription the Play Console setting applies |
| `with_time_proration` | Switches now; the remaining value is added to the new plan as time |
| `charge_prorated_price` | Switches now; the price difference is charged and the renewal date stays the same (upgrades only) |
| `without_proration` | Switches now; the new price is charged at the next renewal |
| `charge_full_price` | Switches now and charges the full price; the remaining value is added as time |
| `deferred` | The new plan starts at the end of the current period |

## Observer mode

To keep your own purchase code and use Monaryo only for recording, entitlements and reporting:

```ts
await Monaryo.configure({ apiKey: 'mpk_…', observerMode: true });

// When your own purchase code completes, before finishing the transaction:
await Monaryo.recordPurchase({
  productId: 'com.acme.premium.annual',
  transactionId, // iOS
  purchaseToken, // Android
});
```

- The SDK does not finish, acknowledge or consume transactions, and the server leaves the Play acknowledgement to you. Play
  refunds purchases that are not acknowledged within three days.
- Finish or consume a consumable **after** `recordPurchase` has succeeded; a finished consumable can no longer be found on the device.
- Call `syncPurchases()` once on the first launch of this version to bring in existing subscribers.
- Purchases, plan changes and the ready-made paywall fail with `observer_mode_enabled`. `recordPurchase` fails with
  `observer_mode_required` when the mode is off. `observerMode` cannot be combined with `useTestStore`.
- There is no web equivalent: Monaryo starts and records web payments itself. `observerMode` is ignored and `recordPurchase` fails with
  `unsupported_platform`.

## Placements

Choose in the console which offering and paywall each part of your app shows (for example onboarding or settings):

```ts
const offerings = await Monaryo.getOfferings({ placement: 'onboarding' });
await Monaryo.presentPaywall({ placement: 'onboarding' });
```

The current offering is the one assigned to that placement in the console. The last successful response is stored per placement
(at most 20) and used offline; a placement without a cached response does not fall back to the general offering. Paywall events
are reported with the placement. Calls without a placement work as before.

## Onboarding flows

Shows the onboarding flow published in the console full screen (1.3.0; iOS MonaryoSwift, Android `com.monaryo`, web `@monaryo/sdk` `presentFlow`):

```ts
const result = await Monaryo.presentFlow('onboarding', {
  onRequestNotifications: () => requestNotificationPermission(), // your own permission request; returns a boolean
});
switch (result.status) {
  case 'completed':
    console.log(result.answers);       // { goal: ['fitness'] }
    break;
  case 'dismissed':
    break;
  case 'error':
    console.warn(result.error?.code);  // e.g. flow_not_found; the app continues with its own first screen
    break;
}
```

The SDK sends the screen and answer events (`flow_viewed`, `flow_screen_viewed`, `flow_answer`, `flow_completed`, `flow_dismissed`).
When a question defines an attribute key, the server stores the answer as a subscriber attribute; no separate `setAttributes` call is needed.
The SDK never asks for notification permission: the flow's `requestNotifications` action calls `onRequestNotifications`, and without it the flow continues right away.
Component types the SDK does not know are skipped; the `showPaywall` action opens the placement's paywall.
Download and presentation errors are not thrown; they come back as `status: 'error'`; an invalid `flowId` throws `validation_failed`.
Links open in the system browser on iOS and Android and in a new tab on the web.

To draw the flow yourself or to check that it is published before showing it, download only the document (1.4.2):

```ts
const flow = await Monaryo.getFlow('onboarding'); // { id, version, document }
```

On iOS and Android the document comes as the server sent it; on the web it is the `@monaryo/sdk` `getFlow` result (drawable with `renderFlow`).
It is not cached; it throws `MonaryoError` with `flow_not_found` when the flow is not published and `network_error` without a network.

## Amazon Appstore

Optional support for Fire tablets, Fire TV and Android builds distributed through the Amazon Appstore (Amazon Appstore SDK 3.0.9).
The default store is Google Play. Ship separate builds for Amazon and Google Play; the store is chosen in the configuration and is never
guessed from the device. **There is no Amazon Appstore on iOS or the web.** On iOS and the web `android.store` is ignored and `recordAmazonPurchase` fails with `unsupported_platform`.

1. Add this to `android/gradle.properties`. Without it nothing from Amazon enters the package:

   ```properties
   monaryoAmazon=true
   ```
2. Download `AppstoreAuthenticationKey.pem` (Amazon Developer Console > My Apps > app > Additional information > **View public key**) and put it in `android/app/src/main/assets/`. Without the file Amazon does not start purchases and logcat shows `DATA_AUTH_KEY_LOAD_FAILURE`.
3. In the Monaryo console add the Amazon SKUs as products, link them to packages (the term SKU for subscriptions) and enter the shared key: `docs/amazon-appstore.md`.
4. Select the store in the configuration:

```ts
await Monaryo.configure({ apiKey: 'mpk_…', android: { store: 'amazon' } });
```

Offerings, placements, purchases, restores, customer info, the paywall and the Customer Center work through the same API. What differs on Amazon:

- **Fulfillment:** `notifyFulfillment` is called only after Monaryo has verified the receipt with Amazon; `consumableProductIds` is not needed.
  A receipt that failed to send because of a temporary error is sent again at launch and every time the app comes to the foreground.
- **Pending purchases** (Amazon Kids parental approval, one-time products only): `payment_pending`. Amazon does not announce the approval; the
  entitlement opens when the app comes to the foreground again.
- **Cancellation:** Amazon does not tell a cancelled purchase from a failed one; both are `purchase_cancelled`.
- **Price:** Amazon returns only a localized price text. The numeric price and currency are filled in and sent with the purchase when they can be
  read from the text with certainty; otherwise they stay empty and the text is still shown.
- **Plan changes:** only `automatic` (immediately) and `deferred` (at the end of the period); other modes fail with `validation_failed`. Amazon opens this feature
  to select partners through an Amazon representative; without it the call fails with `billing_unavailable`.
- **Offers:** trials and introductory prices are applied automatically to eligible users. Buying a chosen offer and redeeming a code fail with
  `offer_not_supported`.
- **Observer mode:** the Amazon SDK and its listener belong to your app, and the `monaryoAmazon` setting is not needed. Report the receipt with
  `Monaryo.recordAmazonPurchase({ receiptId, amazonUserId, priceMicros, currency })` and call `notifyFulfillment` yourself
  after it succeeds. Restores and `syncPurchases` fail with `observer_mode_enabled` in this mode; packages come without prices.
- **Management:** Amazon gives no subscription management address. The Customer Center says the subscription is managed in the Amazon account.

Testing: install Amazon App Tester on the device, copy `amazon.sdktester.json` from the Developer Console to `/sdcard/` and turn on sandbox
mode. Only a **sandbox** app in Monaryo accepts App Tester receipts.

```bash
adb push amazon.sdktester.json /sdcard/amazon.sdktester.json
adb shell setprop debug.amazon.sandboxmode debug   # to turn it off: none
```

## Signed responses (trusted entitlements)

```ts
const info = await Monaryo.getCustomerInfo();
if (info.verification === 'failed') {
  // the response may have been modified on the network; do not unlock sensitive content
}
```

- Verification is done in the native SDKs (CryptoKit on iOS, Tink on Android, Web Crypto on the web). A random
  `X-Monaryo-Nonce` is sent with every `/sdk/v1` request and the Ed25519 response signature is verified (contract 3.7).
- `informational`: the result is written to the `CustomerInfo.verification` field (`notRequested | verified | failed`) and entitlements are
  still returned. `enforced`: an untrusted response raises a `signature_verification_failed` error and the cache is not updated.
  Only `429`/`5xx` responses that cannot be verified become a temporary server error, without their body being read.
  `disabled`: no verification is done and the result is `notRequested`.
- Keys are embedded with `signingPublicKeys`, or fetched from `GET /sdk/v1/keys` on first use and stored on the device.

## Provisional access while the server is unreachable

If the Monaryo server is unreachable when a purchase completes (network error or `5xx`), the SDK verifies the App Store or Google Play transaction on the
device and opens the entitlement provisionally. `purchase` does not fail, and `isProvisional` is `true` on the entitlement: verified on the device, not yet
confirmed by the server.

```ts
await Monaryo.configure({ apiKey: 'mpk_ornek_anahtar', offlinePurchaseAccess: true }); // false: off

if (info.hasProvisionalEntitlements) showPendingNote(); // a "your purchase is being confirmed" note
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
- Not available on Amazon Appstore and web: there is no store transaction that can be verified on the device.

All rules: [contract 7.7](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.en.md).

## Apple Ads source

Writes the Apple Ads campaign that a download came from into the customer record. It runs only when you call it; the SDK never collects a token on its own.

```ts
const status = await Monaryo.collectAppleAdsAttribution(); // 'pending' | 'attributed' | 'not_attributed' | 'unknown'
```

- Call it once on first launch. The result is usually written on the server within seconds; once it is known, Apple is not asked again for that customer.
- The customer's `$appleAds…` attributes show campaign, ad group, keyword and ad **IDs**; they can be used in audiences and in the source
  breakdown. Names require a connected Apple Ads account, which this version does not support.
- App Tracking Transparency permission is not required; if it was granted, Apple also sends the interaction date. You declare the use of this data in your App
  Privacy answers.
- iOS 14.3 or macOS 11.1 is required. If no token can be obtained the error is `apple_ads_unavailable`. outside iOS it is `unsupported_platform`.

Details: [contract 3.15](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.en.md).

## Offers

```ts
import { Monaryo, isMonaryoError } from '@monaryo/capacitor';

const offers = await Monaryo.getOffers();                 // or getOffers({ productId: 'com.acme.premium.annual' })
const pkg = (await Monaryo.getOfferings()).current?.annual;
const promo = offers.find((o) => (o.kind === 'promotional' || o.kind === 'developer_offer') && o.isEligible);
if (pkg && promo) {
  await Monaryo.purchasePackage(pkg, { offer: promo });   // iOS: promotional / win_back, Android: developer_offer
}

const code = offers.find((o) => o.kind === 'offer_code' && o.isEligible);
await Monaryo.presentOfferCodeRedemption(code ? { offer: code } : {}); // on iOS it also opens without an offer
```

- The native side looks the offer up again by its identity (`store`, `kind`, `productId`, `offerIdentifier`) in the last `getOffers` list or, if it is not there,
  on the server; eligibility and code information are not accepted from JS.
- The signature of an Apple promotional offer is obtained through `POST /sdk/v1/offers/sign` (it is not cached); win-back requires iOS 18+.
- An `offer_code` is not a purchase: passing it to `purchasePackage` returns `offer_not_supported`. On Android and the web,
  `presentOfferCodeRedemption` requires an `offer_code` offer (the address is `redemptionUrl` or, for Google when it is missing,
  `https://play.google.com/redeem?code=<code>`).

## Test Store

```ts
await Monaryo.configure({ apiKey: 'mpk_example_key', useTestStore: true }); // EXAMPLE key
const pkg = (await Monaryo.getOfferings()).current!.annual!;
console.log(pkg.product.isTestStoreProduct, pkg.product.hasPrice); // true, false
const { customerInfo } = await Monaryo.purchasePackage(pkg);       // POST /sdk/v1/test-store/purchases
await Monaryo.restorePurchases();                                  // forced refresh from the server
```

- The real store is not called; the Test Store must be turned on per app in the console (`test_store_disabled` if it is off).
- A Test Store product has no price: `hasPrice` is `false`, `price`/`priceMicros` are `0`, `priceString` is empty, `currencyCode` is
  `null` and the title is the product ID. Check `hasPrice` before showing the price.
- The subscription period is derived from the package ID (`$annual` `P1Y` … `$weekly` `P1W`). The Test Store does not support purchases
  with an offer (`offer_not_supported`). On the web, purchase and restore work while the Test Store is on.

## Web payments (Stripe, Paddle, iyzico)

In the **web** version of your Capacitor app, `purchasePackage` opens the page of the payment provider you connected in the
console. A web payment is never started on iOS and Android: digital products use the store's own purchase there.

```ts
await Monaryo.configure({ apiKey: 'mpk_…', web: { checkout: 'redirect' } });

const resumed = await Monaryo.resumeCheckout();            // return from the payment page; null on iOS/Android
if (resumed?.status === 'completed') unlock(resumed.purchase!.customerInfo);

await Monaryo.purchasePackage(pkg, { web: { checkout: 'popup', buyer: { email: 'ada@example.com' } } });
```

- `redirect` (default) uses the same tab; the Promise does not settle because the page changes, and the result is read with
  `resumeCheckout()` on return. `popup` opens a new window and waits for the result; if the window is blocked, the same tab
  is used. With `web.openCheckoutUrl` (e.g. Electron) you open the address yourself and the SDK waits for the result.
- On the web only packages with a web price are listed; `product` has the real price, `webProduct` the provider and the trial period.
- The origins of return URLs must be in the allowed list in the console. Arriving at the return URL is not proof of payment;
  the result is read from the server. Repeating an unfinished payment, or one that hit a network error, does not open a new session.
- iyzico requires buyer information; missing fields are in the `fields` of the `buyer_required` error.
- Coupon (1.5.0): `purchasePackage(pkg, { web: { couponCode: 'SUMMER25' } })`; a coupon that cannot be applied fails with a `coupon_…` code.
- `presentCustomerCenter({ getWebManagementUrl })` gets the management address of the web subscription from your server. The
  address can only be created with the secret key (`createManagementSession` in `@monaryo/sdk/server`); **never put the secret
  key (`msk_`) in the app**.

## Ready-made paywall and Customer Center

```ts
const paywall = await Monaryo.presentPaywall();            // or presentPaywall({ offeringId: 'spring' })
switch (paywall.result) {
  case 'purchased':
  case 'restored':
    console.log(paywall.customerInfo?.activeEntitlements);
    break;
  case 'cancelled':
    break;
  case 'error':
    console.warn(paywall.error?.code);                     // e.g. paywall_not_available, presentation_unavailable
    break;
}

const center = await Monaryo.presentCustomerCenter({ supportEmail: 'support@example.com', locale: 'tr-TR' });
// center.result: 'restored' (if a restore was made while the screen was open) | 'cancelled' | 'error'
```

- iOS: MonaryoSwift's `PaywallViewController` / `CustomerCenterViewController` are presented modally from Capacitor's view controller
  (or from the topmost one if a screen is already presented); closing by swiping down counts as `cancelled`.
- Android: `Monaryo.presentPaywall` / `Monaryo.presentCustomerCenter` (full-screen `MonaryoPresentationActivity`).
- As of 1.4.0 the cancel and refund flow turned on in the console (Purchase Setup → Customer center) also works on this screen: reason survey, a fitting offer, the store's screen. No extra code is needed.
- Web: `@monaryo/sdk`'s `renderPaywall` / `renderCustomerCenter` are drawn inside a full-screen overlay on top of the page
  (`role="dialog"`, `aria-modal`, focus and scroll lock). The paywall CTA buys a package
  with a web price through the payment provider (in the Test Store while it is on); if the offering has no web price, the overlay
  closes and `result: 'error'` (`store_not_available`) is returned.
  On the web, "Restore" refreshes the information from the server. There is no refund action on the web.
- The screen closes on purchase, restore or dismissal and the result is returned once. If the screen cannot be shown (no offering or
  paywall, no active window/Activity), the promise is not rejected; `result: 'error'` and `error` (`MonaryoError`) are returned.
  If `configure` was not called, it is rejected with `not_configured`.
- Customer Center texts are available in 30 languages (the device language if `locale` is omitted; the region is dropped and unlisted
  languages fall back to English); the light/dark theme and accessibility come from the native SDKs. `supportUrl` must be `https`.

Countdown, video, carousel, plan tabs, conditional visibility and exit offer (1.4.0) are set up in the console; the app needs no code.
If the exit offer is shown, the result is returned when the second screen closes. The exit survey (1.5.0) is also set up in the
console: if the document has an `exitSurvey`, the native paywall (iOS, Android) and the DOM paywall on the web ask "why?" when closed
without a purchase and send the `paywall_survey_response` event; the result is returned once when the survey closes. If your texts use `{{custom.name}}`, provide the
values before showing the paywall; the document's default text is used for the others. Values are plain text (at most 200
characters), kept in memory only, never sent to the server, and cleared by `logOut`:

```ts
await Monaryo.setPaywallVariables({ firstName: 'Ada', plan: 'pro' });
```

## 1.4.0

The API in this section is the counterpart of the features introduced in MonaryoSwift and Monaryo Android 1.4.0.

### Purchase failure reason: `failureReason` and `storeCode`

For store errors, `MonaryoError.failureReason` carries the platform-independent reason (contract 7.5) and
`MonaryoError.storeCode` the store's raw code. The `code` values are unchanged; both fields are `null` for non-store errors. On the web the fields are filled with `@monaryo/sdk` 1.4.0 and later.

```ts
import { Monaryo, PurchaseFailureReason, isMonaryoError } from '@monaryo/capacitor';

try {
  await Monaryo.purchasePackage(pkg);
} catch (error) {
  if (!isMonaryoError(error)) throw error;
  switch (error.failureReason) {
    case PurchaseFailureReason.Cancelled: break;                    // do not show an error
    case PurchaseFailureReason.Pending: break;                      // the entitlement unlocks later
    case PurchaseFailureReason.NetworkError: showRetry(); break;
    case PurchaseFailureReason.ProductAlreadyOwned: await Monaryo.restorePurchases(); break;
    default: report(error.code, error.storeCode);                   // e.g. 'SERVICE_UNAVAILABLE(2)', 'StoreKitError.networkError'
  }
}
```

Reasons: `cancelled`, `pending`, `network_error`, `store_unavailable`, `billing_unavailable`, `insufficient_funds`, `feature_not_supported`,
`product_not_available`, `product_already_owned`, `product_not_owned`, `offer_not_eligible`, `offer_invalid`, `not_entitled`,
`developer_error`, `store_problem`. New reasons may be added; treat a value you do not recognize like `store_problem`.

### Log level

```ts
await Monaryo.setLogLevel('debug'); // 'none' | 'error' | 'warn' (default) | 'info' | 'debug'
```

It can be called before `configure`. iOS uses `os.Logger` (subsystem `com.monaryo.sdk`) and Android uses Logcat
(tag `Monaryo`); messages never contain keys, tokens or personal data. On the web the level is forwarded to `@monaryo/sdk` (`Monaryo.logLevel`); if the installed `@monaryo/sdk` is older
than 1.4.0 the call is not silently ignored and fails with `unsupported_platform`.

### Restore: `syncWithAppStore`

```ts
await Monaryo.restorePurchases({ syncWithAppStore: true });
```

iOS only: `AppStore.sync()` is called first. Because the user may be asked for their App Store password, the default is
`false`; enable it only when the user taps a "restore" button and the expected purchase is missing. If the password sheet is
dismissed, `purchase_cancelled` is thrown. It is ignored on Android and on the web; `syncPurchases()` never uses this option.

### Play in-app messages

```ts
await Monaryo.showInAppMessages(); // when the main screen comes to the foreground
```

On Android this shows Play's transactional messages (e.g. the fix-your-payment-method banner for a subscription whose
payment was declined) in the current Activity; without one it fails with `presentation_unavailable`. If the user fixes the
payment, the `CustomerInfo` listener fires. On the web there is no equivalent: the call resolves without doing anything.

**App Store messages (iOS 16+, 1.4.2).** StoreKit itself shows billing issue, price increase consent and win-back messages when the
app comes to the foreground. To keep a message from opening at a bad moment, call `await Monaryo.deferStoreMessages()` once after
`configure`; messages are held back and on iOS `showInAppMessages()` shows the pending ones. `deferStoreMessages()` does nothing on Android and the web.

### Purchases started from the App Store (purchase intent, iOS 16.4+ only)

Called when the user taps a promoted in-app product or a win-back offer on the App Store product page:

```ts
await Monaryo.configure({
  apiKey: 'mpk_…',
  onPurchaseIntent: async (intent) => {
    // intent: { productIdentifier, winBackOfferIdentifier }
    return isSignedIn() ? 'purchaseNow' : 'defer';
  },
});

// Start the deferred purchase at a suitable moment (e.g. after sign-in):
const { customerInfo } = await Monaryo.purchaseIntent('com.acme.premium.annual');
```

Model: the bridge **awaits** the decision. The native SDK's handler sends an event to JS, and the value the listener returns
(or the promise it resolves) is passed back to the native SDK through the bridge.

- `'purchaseNow'`: the SDK opens the purchase sheet right away, verifies the transaction with Monaryo and finishes it.
- `'defer'`: the SDK does nothing; the purchase is started with `purchaseIntent(productIdentifier)`. A deferred purchase is kept
  in the native layer until it completes successfully and is lost when the app restarts. Without a deferred purchase,
  `purchaseIntent` fails with `product_not_available`.
- Without `onPurchaseIntent` the native default is kept: the SDK completes the purchase right away. If the listener throws or
  returns an invalid value, `'purchaseNow'` is assumed. The purchase does not start until the listener answers.
- In observer mode and in the Test Store the SDK does not listen for these purchases. On Android and on the web the listener is never
  called and `purchaseIntent` fails with `unsupported_platform`.

### `appAccountToken` and `obfuscatedAccountId`

If you make purchases with your own code in observer mode, use these functions to produce the values that tie a transaction
to the subscriber (contract 7.6); the SDK sends them itself for its own purchases.

```ts
import { appAccountToken, obfuscatedAccountId } from '@monaryo/capacitor';

appAccountToken('user_42');     // '573baabb-5ca4-5a23-b3a1-18d027eadd8d' (StoreKit appAccountToken)
obfuscatedAccountId('user_42'); // '573baabb5ca42a23f3a118d027eadd8dc9bed70e40708a1b1ed9410b00feed0e' (Play obfuscatedAccountId)
```

Both are synchronous and make no network calls (SHA-256 is computed inside the package).

### Purchase attempt events

The outcome of purchase and restore attempts (`purchase_completed`, `purchase_cancelled`, `purchase_pending`,
`purchase_failed`, `restore_completed`, `restore_failed`; contract 3.6.1) is sent by the underlying SDK (MonaryoSwift, com.monaryo, `@monaryo/sdk` on the web) itself.
This package sends no additional events, and the app does not need to either.

## Platform behavior

| Method | iOS | Android | Web |
|---|---|---|---|
| `getCustomerInfo`, `logIn`, `logOut`, `setAttributes`, identity | MonaryoSwift | com.monaryo | @monaryo/sdk |
| `getOfferings` | With StoreKit prices | With Play prices | Only packages with a web price, with the real price; packages without prices in the Test Store |
| `purchasePackage` | StoreKit 2 | Play Billing | The payment provider's page or the Test Store; `store_not_available` without a web price |
| `resumeCheckout` | `null` | `null` | The result after returning from the payment page |
| `restorePurchases` | StoreKit 2 | Play Billing | Forced refresh from the server |
| `purchasePackage(pkg, { offer })` | Apple `promotional`, `win_back` | Google `developer_offer` | `offer_not_supported` |
| `getOffers` | MonaryoSwift | com.monaryo | @monaryo/sdk |
| `presentOfferCodeRedemption` | App Store code sheet | `redemptionUrl` (Play) | `redemptionUrl` (new tab) |
| `presentPaywall`, `presentCustomerCenter`, `presentFlow` | UIKit modal | `MonaryoPresentationActivity` | DOM overlay |
| Test Store (`useTestStore`) | Yes | Yes | Yes |
| `syncPurchases` | Same as restore | Same as restore | Forced refresh from the server |
| `setPushToken`, `setAdvertisingId` | `$apnsTokens`, `$idfa` | `$fcmTokens`, `$gpsAdId` | `unsupported_platform` |
| `setAttConsentStatus` | `$attConsentStatus` | `unsupported_platform` | `unsupported_platform` |
| `setLogLevel` | `Monaryo.logLevel` (os.Logger) | `Monaryo.logLevel` (Logcat) | `@monaryo/sdk` 1.4.0+ `Monaryo.logLevel`; `unsupported_platform` on older versions |
| `restorePurchases({ syncWithAppStore })` | `AppStore.sync()` first | Ignored | Ignored |
| `showInAppMessages` | Held-back App Store messages (16+) | Play in-app messages | Resolves without doing anything |
| `deferStoreMessages` | Holds App Store messages back (16+) | Resolves without doing anything | Resolves without doing anything |
| `getFlow` | MonaryoSwift `getFlow`; document as sent | `Monaryo.getFlow`; document as sent | `@monaryo/sdk` `getFlow` |
| `onPurchaseIntent`, `purchaseIntent` | StoreKit `PurchaseIntent` (16.4+) | Never called; `unsupported_platform` | Never called; `unsupported_platform` |

## Error codes

All errors are of type `MonaryoError`: `code`, `status` (server errors only), `traceId`, `detail`,
`fields`, `nativeCode` (the native code before mapping), `failureReason` and `storeCode` (for store errors; see
[1.4.0](#1-4-0)), `userCancelled`, `isRetryable`.

Server codes (exactly as in the contract): `invalid_api_key`, `public_key_not_allowed`,
`validation_failed`, `subscriber_not_found`, `store_verification_failed`, `store_not_configured`,
`store_unavailable`, `product_not_configured`, `environment_mismatch`, `rate_limited`, `transaction_not_found`,
`entitlement_not_found`, `store_action_unsupported`, `subscription_not_active`, `approval_required`, `invalid_nonce`,
`offer_not_found`, `offer_not_eligible`, `test_store_disabled`,
`insufficient_balance`, `idempotency_key_reused`, `client_spend_disabled`, `currency_not_found`, `balance_limit_exceeded`, `redemption_code_invalid`,
`redemption_code_expired`, `redemption_code_used`,
`return_url_not_allowed`, `buyer_required`, `already_subscribed`, `web_payments_not_configured`, `checkout_not_found`,
`checkout_in_progress`, `checkout_rejected`.

| Code | Meaning | Unified native codes |
|---|---|---|
| `purchase_cancelled` | The user cancelled the purchase or gave up the web payment | Swift/Kotlin `purchase_cancelled` |
| `payment_pending` | The payment is awaiting approval | Swift `payment_pending`, Kotlin `purchase_pending` |
| `purchase_in_progress` | Another purchase is in progress | — |
| `product_not_available` | The package/product is not in the store | Swift/Kotlin `product_not_available` |
| `product_already_owned` | The product is already owned (Android) | Kotlin `product_already_owned` |
| `store_error` | Store error | Swift `store_error`, Kotlin `store_problem` |
| `store_not_available` | The store/Billing is unavailable, or the package has no web price | Kotlin `billing_unavailable` |
| `network_error` | Network error / timeout | Swift/Kotlin `network_error`, `timeout` |
| `unexpected_response` | The response could not be parsed | Swift `decoding_failed`, Kotlin `invalid_response` |
| `configuration_error` | Invalid configuration | Swift `invalid_configuration` |
| `secret_key_not_allowed` | An `msk_` key was given | — |
| `invalid_app_user_id` | The `appUserId` format is invalid | Swift/Kotlin `invalid_app_user_id` |
| `not_configured` | `configure` was not called | — |
| `native_module_unavailable` | The native plugin is missing (`npx cap sync` was not run) | Capacitor `UNIMPLEMENTED`, `UNAVAILABLE` |
| `unsupported_platform` | The operation does not exist on this platform (e.g. `setPushToken` on the web) | — |
| `observer_mode_enabled` | The SDK is in observer mode; buy with your own code and report it | — |
| `observer_mode_required` | Recording a purchase works only in observer mode | — |
| `no_active_subscription` | Android: there is no active subscription to change | — |
| `signature_verification_failed` | The response signature could not be verified (`enforced`) | Same code in Swift/Kotlin/JS |
| `offer_not_supported` | The offer cannot be used on this platform or in this way | Same code in Swift/Kotlin |
| `offer_not_eligible` | The subscriber is not eligible for the offer | Same code in the server, Swift, Kotlin and JS |
| `flow_not_found` | The flow is not published or does not exist (`error` result of `presentFlow`) | Server, Swift, Kotlin: same code |
| `presentation_unavailable` | The system screen/modal could not be shown | Same code in Swift |
| `paywall_not_available` | The offering has no paywall that can be shown | Swift `paywall_unavailable`, Kotlin `paywall_not_available` / `paywall_no_packages`, JS `paywall_not_found` / `paywall_no_packages` |
| `unsupported_paywall_schema` | The paywall schema version is not supported | Same code in Swift/Kotlin/JS |
| `invalid_paywall` | The paywall document is malformed | Swift/Kotlin `invalid_paywall`, JS `invalid_paywall_document` |
| `unknown_error` | An error that could not be classified | Kotlin `unknown_error` |

## Privacy manifest (iOS)

Apple's `PrivacyInfo.xcprivacy` file reaches the app inside `MonaryoCapacitor_MonaryoSwift.bundle` with SwiftPM and inside
`MonaryoCapacitor_Privacy.bundle` with CocoaPods. The declared data types and the optional attributes you need to add
are in the table in the [MonaryoSwift README](https://github.com/monaryo/monaryo/blob/main/sdks/swift/README.en.md#privacy-manifest).

## Development

```sh
npm install            # also generates the native SDK mirrors (prepare)
npm run verify         # mirror check + tsc + eslint + jest + build
npm run verify:ios     # iOS build of the Swift package (xcodebuild)
# Swift bridge tests (XCTest), with any iOS simulator:
xcodebuild test -scheme MonaryoCapacitor -destination 'platform=iOS Simulator,name=iPhone 16 Pro'
```

The native sources are **mirrored unchanged** with `npm run sync-native` from the `sdks/swift` and `sdks/android` folders, which are the single
source of truth, into `ios/vendor` and `android/vendor` (on Android, `res` and `AndroidManifest.xml` as well as the Kotlin
sources; the module's manifest is the SDK manifest in the mirror); `npm run check-native` verifies with SHA-256 that they are
identical.

```sh
# Android bridge unit tests and example app build (JDK 21+):
cd example-app && npm run build && npx cap sync && cd android && ./gradlew assembleDebug :monaryo-capacitor:testDebugUnitTest
```

The example app is in `example-app/` (`npm install && npm run build && npx cap sync`).
