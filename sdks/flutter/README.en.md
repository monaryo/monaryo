# monaryo_flutter

Turkish: [README.md](README.md)

The official Flutter SDK for Monaryo subscriptions and in-app purchases.
Store operations use the official [`in_app_purchase`](https://pub.dev/packages/in_app_purchase) plugin,
and every transaction is verified on the Monaryo server. The SDK follows the `contracts/sdk-v1.md` contract.

## Requirements

- Flutter 3.38+, Dart 3.10+
- iOS 15+ (StoreKit 2 is required; Monaryo verifies with `Transaction.jwsRepresentation`)
- Android: Google Play Billing (minSdk according to the requirements of `in_app_purchase_android`)
- Flutter web, Windows, Linux and macOS: [web payments](#web-payments-flutter-web-and-desktop)

## Installation

```yaml
dependencies:
  monaryo_flutter: ^1.5.0
```

In the iOS project, `ios/Podfile` must contain `platform :ios, '15.0'`.

## Initialization

```dart
import 'package:monaryo_flutter/monaryo_flutter.dart';

await Monaryo.configure(
  apiKey: 'mpk_...',                      // public key only; msk_ is rejected
  appUserId: 'user_42',                   // optional; $anon:<uuid> if omitted
  baseUrl: 'https://api.monaryo.com',     // local development: http://localhost:8080
  consumableProductIds: {'coins_100'},    // consumable products
  entitlementVerification: EntitlementVerificationMode.informational, // default
  signingPublicKeys: <String>[],          // optional embedded Ed25519 keys (base64)
  useTestStore: false,                    // true: Test Store instead of the real store
  logLevel: MonaryoLogLevel.warn,         // none, error, warn (default), info, debug
);
```

Call `configure` at app launch, as early as possible; at that point the SDK starts listening to the store
transaction stream and reports unfinished transactions to the server.

## Usage

```dart
final Monaryo monaryo = Monaryo.instance;

// Entitlements (5 min cache; the cached value is returned if there is no network)
final CustomerInfo info = await monaryo.getCustomerInfo();
final bool premium = info.isEntitled('premium');

// Offerings (prices come localized from the store)
final Offerings offerings = await monaryo.getOfferings();
for (final Package p in offerings.current?.availablePackages ?? <Package>[]) {
  print('${p.identifier}: ${p.price}');
}

// Purchase
try {
  final CustomerInfo updated = await monaryo.purchase(offerings.current!.annual!);
} on MonaryoPurchaseCancelled {
  // the user changed their mind
} on MonaryoException catch (e) {
  print('${e.code} ${e.status} ${e.traceId}');
}

// Restore
final CustomerInfo restored = await monaryo.restorePurchases();

// Identity
final LogInResult result = await monaryo.logIn('user_42');
await monaryo.logOut(); // new anonymous identity

// Listening for changes
monaryo.customerInfoStream.listen((CustomerInfo info) { /* update the UI */ });

// Attributes (null deletes)
final SetAttributesResult attrs = await monaryo.setAttributes(<String, String?>{
  r'$email': 'ada@example.com',
  'favorite_team': 'Chicago Bulls',
  'plan_hint': null,
});
print('${attrs.updated} ${attrs.deleted} ${attrs.ignored}');
await monaryo.setDisplayName('Ada');
await monaryo.setPushToken(token);        // iOS: $apnsTokens, Android: $fcmTokens
await monaryo.setAdvertisingId(adId);     // iOS: $idfa, Android: $gpsAdId
await monaryo.setAttConsentStatus(AttConsentStatus.authorized); // meaningful only on iOS
```

Attribute calls make a `POST /sdk/v1/subscribers/{id}/attributes` request for the current identity (which may be anonymous). Shortcuts: `setEmail`, `setDisplayName`, `setPhoneNumber`, `setPushToken`, `setAttConsentStatus`, `setAdvertisingId`; the key constants are in `SubscriberAttributeKeys` (1.3.0: `refundDataConsent` = `$refundDataConsent`, the consent to share data for Apple refund reviews). `$` keys that are not in the reserved list (including `$ip`; the SDK does not send `$ip`), keys that do not match the `^[A-Za-z][A-Za-z0-9_.-]{0,39}$` pattern, values longer than 500 characters and calls with more than 50 keys (or none) are rejected with `MonaryoException` (`validation_failed`, `status: null`, the invalid keys in `fields`) without sending a request.

## Web payments (Flutter web and desktop)

Where there is no app store, `purchase` opens the payment page of the provider you connected in the console (Stripe,
Paddle, iyzico; contract 3.11). Card details are entered only on the provider's page; neither the SDK nor Monaryo sees them.

> **iOS and Android:** no setting makes the SDK start a web payment on these platforms. Store rules require in-app digital
> products to be sold through App Store and Google Play purchases; the existing flow does not change.

> **Secret key:** only `mpk_` goes into the app. **Never** put an `msk_` key in a web, desktop or mobile app.

```dart
// Call before runApp: the return parameter is read before your router changes the address.
await Monaryo.configure(
  apiKey: 'mpk_...',
  checkout: CheckoutMode.redirect,                    // web: redirect (default) | popup
  successUrl: 'https://app.acme.com/payment/done',    // web: the current page if omitted
  cancelUrl: 'https://app.acme.com/pricing',
  openCheckoutUrl: (Uri url) => launchUrl(url),       // desktop: optional (url_launcher)
);

// Web: the result of returning from the payment page (starts by itself during configure)
final ResumeCheckoutResult? result = await Monaryo.instance.resumeCheckout();
if (result?.status == ResumeCheckoutStatus.completed) {
  print(result!.customerInfo!.isEntitled('premium'));
}

// Purchase; on desktop and in popup mode the result is awaited here
final CheckoutCancellation cancellation = CheckoutCancellation();
try {
  await Monaryo.instance.purchase(
    package,
    options: PurchaseOptions(
      cancellation: cancellation,                     // "Cancel" button: cancellation.cancel()
      buyer: const CheckoutBuyer(email: 'ada@example.com'),
    ),
  );
} on MonaryoPurchaseCancelled {
  // the user gave up or the session expired
}
```

| Platform | Default | How it opens |
|---|---|---|
| Flutter web | Web payment | Same tab or `CheckoutMode.popup`. If the popup is blocked, the same tab is used. |
| Windows, Linux | Web payment | System browser; the SDK waits for the result and can be cancelled with `CheckoutCancellation`. |
| macOS | App Store (StoreKit) | If you distribute outside the Mac App Store, pass `webCheckout: true`; the system browser opens. |
| iOS, Android | Store | No web payment. |

- **Turning it off**: `webCheckout: false` disables web payments. They are also off with `useTestStore: true` or a custom
  `store`; Test Store behavior does not change. Read the state from `Monaryo.usesWebCheckout`.
- **Price**: `getOfferings` returns only packages that have a web price, with `WebProductDetails` (`Package.webProduct`:
  period, trial period, provider). `MonaryoPaywall` shows this price, the monthly equivalent and the trial days.
- **Return URLs**: `successUrl` and `cancelUrl` must be `https`, and their origins must be in the **allowed return URLs**
  list in the console; otherwise `return_url_not_allowed`. A sandbox app also accepts `http://localhost`.
  On desktop no return URL is sent; Monaryo's "you can return to the app" page opens after the payment.
- **The result always comes from the server**: `monaryo_checkout` in the address is not proof of payment. The SDK asks for
  the status every 2 seconds for at most 10 minutes, and removes the return parameters from the address once it is final.
- **Popup**: call `purchase` directly in the tap handler with no `await` before it; otherwise the browser blocks the window.
- **No double payments**: the `Idempotency-Key` is stored on the device before the request; after a network error or an app
  restart the same payment uses the same key, and an open session is reused. `logOut` deletes this record.
- **Buyer details**: iyzico requires `name`, `surname`, `email`, `phone`, `identityNumber`, `address`, `city`, `country`;
  if any is missing, `buyer_required` is returned and `fields` lists them. `CheckoutBuyer` is not stored on the device.
- **Browser on desktop**: if `openCheckoutUrl` is not given, the operating system's default browser opens; if that fails,
  `store_not_available`. In a sandboxed macOS app provide `openCheckoutUrl`; network requests need the
  `com.apple.security.network.client` entitlement.
- **Errors**: `store_not_available` if there is no web price, `payment_pending` if the payment is not settled in 10 minutes,
  `store_error` if it fails, `purchase_in_progress` if another payment is running; from the server `already_subscribed`,
  `web_payments_not_configured`, `return_url_not_allowed`, `buyer_required`.

### Managing a web subscription

A management session is opened only on your server with the secret key: for the signed-in user, your server calls
`POST /sdk/v1/subscribers/{appUserId}/management-session` and gives the returned `url` to the app.

```dart
MonaryoCustomerCenter(
  onOpenUrl: (Uri url) => launchUrl(url),
  getWebManagementUrl: () => myBackend.createManagementUrl(), // your own server; returns an https URL
);
```

If it is not given, the Customer Center does not open the App Store or Google Play page for a web subscription; it explains
that the subscription was purchased on the web and where to manage it.

## In-app web checkout (1.5.0)

Sell a package through your own payment provider (Stripe, Paddle, iyzico) instead of the store and skip the store commission.
In the console turn on **Web payments → Settings → In-app web checkout** and pick the countries (an empty list means every
country).

```dart
if (await Monaryo.instance.isWebPurchaseAvailable(package)) {
  // Show the "Buy on the web" button
  final CustomerInfo info = await Monaryo.instance.purchaseOnWeb(package);
}
```

- The page opens inside the app (Safari view on iOS, Custom Tab on Android); once paid the up-to-date `CustomerInfo` is returned.
- Coupon: `purchaseOnWeb(package, couponCode: 'SPRING20')` (on Flutter web and desktop `purchase(package, options: PurchaseOptions(couponCode: 'SPRING20'))`).
  The code must be defined in the console; whitespace is trimmed, the case is kept and an empty code is not sent. If the coupon
  cannot be applied no session is opened and a `MonaryoException` with the server's `coupon_…` code (`coupon_provider_unsupported`,
  `coupon_duration_unsupported`, `coupon_trial_unsupported`…) is thrown.
- Closed without paying: `purchase_cancelled`; setting off: `web_checkout_not_allowed`; storefront country not selected:
  `web_checkout_country_not_allowed`; the provider did not complete the payment: `checkout_failed`.
- Store rules differ by country (for example the App Store allows external links in the US). Choosing where to offer it is your
  responsibility.

## Web purchase link (redemption code)

A buyer who pays through a purchase link without an identity sees a single-use code and a button that opens your app on the payment result
page. The button's URL carries the code in the `monaryo_code` parameter. Pass the URL or the code to `redeemWebPurchase`; the purchase is attached to
the current user:

```dart
// `link`: the URL that opens the app, or the code typed by the buyer
final info = await Monaryo.instance.redeemWebPurchase(link);
```

- The code is valid for 60 minutes; once it expires (`redemption_code_expired`) the buyer reloads the payment result page and gets a new one.
- A wrong code gives `redemption_code_invalid`, a purchase attached to another user gives `redemption_code_used`, and repeated attempts give
  `rate_limited`. A value without a code is rejected with `validation_failed` before any request is sent.
- Sending the same code again for the same user is harmless. If users sign in, call `logIn` first and `redeemWebPurchase` after it.

Details: [contract 3.16](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.en.md).

## Game wallet (virtual currency)

```dart
final Wallet wallet = await monaryo.getWallet();
for (final WalletBalance b in wallet.balances) {
  print('${b.name}: ${b.balance}');
}

try {
  final WalletOperation result = await monaryo.spendCurrency(
    currency: 'gems',
    amount: 50,
    reference: 'sword_of_dawn',
  );
  print(result.balance); // balance after the spend
} on MonaryoException catch (e) {
  if (e.code == MonaryoErrorCode.insufficientBalance) {
    openGemStore();
  } else {
    pendingKey = e.idempotencyKey; // if the outcome is unknown, retry with the same key
  }
}

WalletTransactionPage page = await monaryo.getWalletTransactions(currency: 'gems', limit: 50);
if (page.nextCursor != null) {
  page = await monaryo.getWalletTransactions(currency: 'gems', limit: 50, cursor: page.nextCursor);
}
```

- Balances are not cached; without a network an error is returned. After a purchase, call `getWallet()` again in the purchase result or in a `CustomerInfo` listener.
- `spendCurrency` generates an `Idempotency-Key` for every call and sends the same one in automatic retries on `429`/`502`/`503`/`504` and network errors. A spend is not queued offline; the only balance to show is the server's response.
- If the outcome is unknown, repeat the same input with `MonaryoException.idempotencyKey` and **without changing the identity** (on the server the key is bound to the subscriber identity); the spend is applied at most once.
- The amount is an integer from 1 to 1,000,000,000; invalid input is rejected with `validation_failed` without sending a request. Server codes: `insufficient_balance`, `client_spend_disabled`, `currency_not_found`, `idempotency_key_reused`, `balance_limit_exceeded`.
- `reason` is an open set: `purchase`, `grant`, `spend`, `refund`, `adjustment`, `expire`; an unknown value is kept as is. The result of the response signature check is in the `verification` field.

## Native paywall

The paywall document published in the console (`contracts/paywall-v1.json`) arrives in the `getOfferings` response as
`offering.paywall` on the offering and is drawn with native Flutter components by the `MonaryoPaywall` widget
(no web view). If there is no paywall the field is `null`; the existing flow does not change.

```dart
await Monaryo.configure(apiKey: 'mpk_...', appVersion: '1.4.0'); // appVersion is optional

final Offerings offerings = await Monaryo.instance.getOfferings();
final Offering offering = offerings.current!;
if (offering.paywall?.isRenderable ?? false) {
  await Navigator.of(context).push(MaterialPageRoute<void>(
    fullscreenDialog: true,
    builder: (BuildContext context) => MonaryoPaywall(
      offering: offering,
      onPurchaseCompleted: (CustomerInfo info) => Navigator.of(context).pop(),
      onRestoreCompleted: (CustomerInfo info) => Navigator.of(context).pop(),
      onDismiss: () => Navigator.of(context).pop(),
      // the SDK does not open links; e.g. with url_launcher:
      onOpenUrl: (Uri url) => launchUrl(url, mode: LaunchMode.externalApplication),
      onError: (MonaryoException e) => debugPrint(e.toString()),
    ),
  ));
}
```

- **Locale**: the device's full tag (`pt-BR`) → language (`pt`) → `defaultLocale`; a missing key is filled in from the `defaultLocale`
  text. The `locale:` parameter can be given for an in-app language selection.
- **RTL**: if the language of the selected locale is one of `ar, fa, he, ur, ps, sd, yi, dv, ug`, the layout is drawn right to left.
- **Theme**: the `theme.dark` palette if the device uses the dark theme, otherwise `theme.light`.
- **Placeholders**: `{{price}}`, `{{period}}`, `{{pricePerMonth}}`, `{{trialDays}}` and `{{productName}}` are filled in from the store product
  of the selected package. If there is a free trial, the CTA uses the `trialTextKey` text.
  Period names and error messages are available in the SDK in 30 languages (English in unlisted languages).
- **Packages**: a package that cannot be found in the store is skipped; if no package remains, the paywall is not drawn (`paywall_no_packages`).
- **Purchasing**: the CTA calls `purchase` and "Restore purchases" calls `restorePurchases`; while an operation is in progress the buttons
  are disabled and progress is shown. Cancellation is silent; for other errors a short message is shown and `onError` is called.
  The paywall does not close by itself after a purchase.
- **Links**: if `onOpenUrl` is not given, the Terms/Privacy links appear as text but cannot be tapped;
  the store guidelines require you to provide it in production. If `onDismiss` is not given, closing calls `Navigator.maybePop`.
- **Accessibility**: texts follow the system font size (the content can be scrolled), package options report their selected
  state to the screen reader, and images without an `altKey` are treated as decorative. An image that cannot be loaded takes up no space.
- **Schema**: if `schemaVersion` is higher than 1, the paywall is not drawn; `offering.paywall.documentError.code` =
  `paywall_unsupported_schema`. The drawing logic is in `PaywallRenderModel`, independent of the widget.

### Countdown, video, tabs and exit offer (1.4.0)

- **Countdown**: a timed countdown starts on the user's device the first time it is shown and is stored; a timer that has ended
  never restarts. When it ends it is hidden, changes its text, or switches the packages to another offering chosen in the document
  (purchases and events then use that offering too).
- **Tabs and conditions**: the package list follows the selected tab. Components can be hidden by trial eligibility, package, tab,
  platform, language, country, countdown and custom variable.
- **Custom variables**: set the value of `{{custom.name}}` before the paywall is drawn. It is kept in memory only, never sent to
  the server and cleared by `logOut`; without it the default text in the document is used.

```dart
Monaryo.instance.setPaywallVariables(<String, String>{'firstName': 'Ada'});
```

- **Video**: on Flutter web it plays in the browser's player. On iOS, Android and desktop the SDK does not play video, to avoid an
  extra dependency; pass your own player with `videoBuilder`, otherwise the poster image is shown. If `video.autoplay` is `false`
  (video with sound, or reduced motion) the user must start playback. The SDK cannot read the device's data saver setting;
  take it into account if your app knows it.

```dart
MonaryoPaywall(
  offering: offering,
  // AppVideo: your app's own player widget (e.g. built with video_player).
  videoBuilder: (BuildContext context, PaywallVideo video) => AppVideo(
    url: video.url,
    poster: video.posterUrl,
    muted: video.muted,
    loop: video.loop,
    autoplay: video.autoplay,
  ),
)
```

- **Swipeable pages**: they do not advance on their own after the user touches them, or while reduced motion or a screen reader is on.
- **Exit offer**: when the user closes without a purchase (close button; the back button too on Android), a second screen replaces
  the paywall once, within the frequency chosen in the console. `onDismiss` is called when the second screen is closed. The iOS
  swipe-back gesture is not blocked; a paywall closed that way shows no exit offer.
- **Exit survey** (1.5.0): when the document has an `exitSurvey` and the user closes without a purchase, a "why?" question is asked in
  a bottom sheet (`showModalBottomSheet`). If an exit offer is due it comes first; the survey is asked only when that is also closed
  without a purchase. The frequency (`session`: once since the app started; `days`: once per that many days on the device) and the
  sample rate (`sampleRate`, 100 percent when omitted) are applied on the device. The chosen answer is sent as a
  `paywall_survey_response` event (`surveyOption`); "Skip" sends nothing. `onDismiss` is called once after the survey closes. The
  question and options come from the document's strings, "Skip" from the SDK's 30 languages; the sheet is mirrored in right-to-left
  languages.

### Paywall events

`MonaryoPaywall` sends the `paywall_impression` event when it appears, `purchase_started` on the CTA and `paywall_close` when it is closed without a purchase
(removed with the close button or the back gesture), through `POST /sdk/v1/events`. Apps that draw their own
paywall can use `Monaryo.instance.trackPaywallEvent(PaywallEventType.paywallImpression, offering: …)`.
Events are placed in a persistent queue on the device with a UUID v4 ID (at most 100), deleted on success, dropped on `4xx`
responses other than `429`, and sent again with the same ID on a network error/`429`/`5xx` (also attempted at launch).

### Purchase attempt events (1.4.0)

The SDK writes the result of every purchase and restore attempt to the same queue **by itself** (contract 3.6.1); the app
does not need to call anything. Failed and abandoned attempts show up in the dashboard from these events.

| Event | When |
|---|---|
| `purchase_completed` | The store purchase succeeded and Monaryo verified it |
| `purchase_cancelled` | The user closed the store sheet without purchasing |
| `purchase_pending` | The payment is awaiting approval; once approved, `purchase_completed` is sent as well |
| `purchase_failed` | The store returned an error or Monaryo did not verify the purchase (`errorCode`, and `storeCode` if any) |
| `restore_completed`, `restore_failed` | `restorePurchases()` finished or failed |

- Scope: `purchase` (including purchases with an offer), `changeSubscription`, `MonaryoPaywall`, web/desktop checkout and
  `restorePurchases`. Every attempt has exactly one result event.
- `store`: `apple`, `google`, `amazon` (`monaryo_flutter_amazon`), the provider for web checkout (`stripe`, `paddle`,
  `iyzico`), and `test` for the Test Store.
- `errorCode`: the [failure reason](#purchase-failure-reasons-1-4-0) below for a store error, the server code when Monaryo
  rejects the purchase (e.g. `store_verification_failed`), and `network_error` when Monaryo cannot be reached.
- The package context (`offeringId`, `packageId`) is always added; the paywall context (`paywallId`, version, experiment,
  placement, locale) is added when the purchase starts from `MonaryoPaywall` or within one minute of a
  `trackPaywallEvent(PaywallEventType.purchaseStarted, …)` call.
- Not sent in observer mode, because the app makes the purchase. If an event cannot be sent, the purchase result and the
  thrown error do not change; the event stays in the queue (`Monaryo.instance.pendingPurchaseEvents`).
- For web checkout, `restorePurchases` sends no event: the provider of a restore is not known.

## Changing plans (upgrade and downgrade)

```dart
await Monaryo.instance.changeSubscription(annual);
// Choose the mode yourself; with more than one active subscription, also name the old one:
await Monaryo.instance.changeSubscription(
  annual,
  replacementMode: SubscriptionReplacementMode.deferred,
  oldProductId: 'premium_monthly',
);
```

- **Google Play:** the old purchase token is found on the device automatically. The server closes the old subscription, so
  entitlements do not overlap. With a deferred change the returned `CustomerInfo` shows the old product until then. If there is
  no subscription to change you get `no_active_subscription`; with several and no old product given, `validation_failed`.
- **App Store:** the subscription group handles the change: an upgrade takes effect immediately and a downgrade at the end of
  the period; in different groups both subscriptions stay active. The replacement mode and the old product are ignored.
- **Web payments:** `unsupported_platform`; the plan is changed on the payment provider's management page.
- **Test Store:** an ordinary test purchase is made.

| Mode | What happens |
|---|---|
| `automatic` (default) | `chargeProratedPrice` if the price per unit of time goes up, `deferred` if it goes down, `withTimeProration` if the prices cannot be compared, `chargeFullPrice` when moving to a prepaid plan. Between base plans of the same subscription the Play Console setting applies |
| `withTimeProration` | Switches now; the remaining value is added to the new plan as time |
| `chargeProratedPrice` | Switches now; the price difference is charged and the renewal date stays the same (upgrades only) |
| `withoutProration` | Switches now; the new price is charged at the next renewal |
| `chargeFullPrice` | Switches now and charges the full price; the remaining value is added as time |
| `deferred` | The new plan starts at the end of the current period |

## Observer mode

To keep your own purchase code and use Monaryo only for recording, entitlements and reporting:

```dart
await Monaryo.configure(apiKey: 'mpk_…', observerMode: true);

// The in_app_purchase stream is observed automatically. With another purchase library:
await Monaryo.instance.recordPurchase(
  productId: 'com.acme.premium.annual',
  transactionId: transactionId, // iOS
  purchaseToken: purchaseToken, // Android
);
```

- The SDK does not finish, acknowledge or consume transactions, and the server leaves the Play acknowledgement to you. Play
  refunds purchases that are not acknowledged within three days.
- Finish or consume a consumable **after** `recordPurchase` has succeeded; a finished consumable can no longer be found on the device.
- Call `syncPurchases()` once on the first launch of this version to bring in existing subscribers.
- Purchases, plan changes and the ready-made paywall fail with `observer_mode_enabled`. `recordPurchase` fails with
  `observer_mode_required` when the mode is off. `observerMode` cannot be combined with `useTestStore`.
- There is no equivalent on platforms that use web payments: Monaryo starts and records the payment itself. `observerMode` is ignored
  and `recordPurchase` fails with `unsupported_platform`.

## Placements

Choose in the console which offering and paywall each part of your app shows (for example onboarding or settings):

```dart
final Offerings offerings = await Monaryo.instance.getOfferings(placement: 'onboarding');

// or directly:
MonaryoPlacementPaywall(placement: 'onboarding', onOpenUrl: (Uri url) => launchUrl(url))
```

The current offering is the one assigned to that placement in the console. The last successful response is stored per placement
(at most 20) and used offline; a placement without a cached response does not fall back to the general offering. Paywall events
are reported with the placement. Calls without a placement work as before.

## Onboarding flows

Shows the onboarding flow published in the console (`contracts/flow-v1.json`) full screen on the topmost `Navigator` (1.3.0):

```dart
try {
  final FlowResult result = await Monaryo.instance.presentFlow(
    context,
    'onboarding',
    onRequestNotifications: requestNotificationPermission, // your own permission request returning Future<bool>
    onOpenUrl: (Uri url) => launchUrl(url),                // e.g. url_launcher
  );
  if (result.status == FlowResultStatus.completed) print(result.answers); // {goal: [fitness]}
} on MonaryoException {
  // flow_not_found, network_error …: the app continues with its own first screen
}

// To draw it inside the widget tree:
final MonaryoFlow flow = await Monaryo.instance.getFlow('onboarding');
MonaryoFlowView(flow: flow, onFinished: (FlowResult result) => setState(() => _onboarded = true));
```

The SDK sends the screen and answer events (`flow_viewed`, `flow_screen_viewed`, `flow_answer`, `flow_completed`, `flow_dismissed`).
When a question defines an attribute key, the server stores the answer as a subscriber attribute; no separate `setAttributes` call is needed.
The SDK never asks for notification permission: the flow's `requestNotifications` action calls `onRequestNotifications`, and without it the flow continues right away.
Component types the SDK does not know are skipped; the `showPaywall` action opens the placement's paywall.
Download and rendering errors are thrown as `MonaryoException` (`flow_not_found`, `network_error`; `presentation_unavailable`
without a `Navigator`). Pass `onOpenUrl` for link buttons on iOS and Android; on web and desktop the system browser opens when it
is omitted.

## Amazon Appstore

Optional support for Fire tablets, Fire TV and Android builds distributed through the Amazon Appstore (Amazon Appstore SDK 3.0.9).
The default store is Google Play. Ship separate builds for Amazon and Google Play; the store is chosen in the configuration and is never
guessed from the device. **There is no Amazon Appstore on iOS or the web.** On other platforms `AmazonAppstore()` and `recordAmazonPurchase` fail with `unsupported_platform`.

1. Add the optional package:

   ```yaml
   dependencies:
     monaryo_flutter_amazon: ^1.5.0
   ```
2. Add this to `android/gradle.properties`. Without it nothing from Amazon enters the package:

   ```properties
   monaryoAmazon=true
   ```
3. Download `AppstoreAuthenticationKey.pem` (Amazon Developer Console > My Apps > app > Additional information > **View public key**) and put it in `android/app/src/main/assets/`. Without the file Amazon does not start purchases and logcat shows `DATA_AUTH_KEY_LOAD_FAILURE`.
4. In the Monaryo console add the Amazon SKUs as products, link them to packages (the term SKU for subscriptions) and enter the shared key: `docs/amazon-appstore.md`.
5. Select the store in the configuration:

```dart
import 'package:flutter/foundation.dart';
import 'package:monaryo_flutter_amazon/monaryo_flutter_amazon.dart';

final bool android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
await Monaryo.configure(apiKey: 'mpk_…', store: android ? AmazonAppstore() : null);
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
  to select partners through an Amazon representative; without it the call fails with `store_not_available`.
- **Offers:** trials and introductory prices are applied automatically to eligible users. Buying a chosen offer and redeeming a code fail with
  `offer_not_supported`.
- **Observer mode:** the Amazon SDK and its listener belong to your app, and the `monaryoAmazon` setting is not needed. Report the receipt with
  `recordAmazonPurchase(receiptId:, amazonUserId:, priceMicros:, currency:)` and call `notifyFulfillment` yourself
  after it succeeds. Restores and `syncPurchases` fail with `observer_mode_enabled` in this mode; packages come without prices.
- **Management:** Amazon gives no subscription management address. The Customer Center says the subscription is managed in the Amazon account.

Testing: install Amazon App Tester on the device, copy `amazon.sdktester.json` from the Developer Console to `/sdcard/` and turn on sandbox
mode. Only a **sandbox** app in Monaryo accepts App Tester receipts.

```bash
adb push amazon.sdktester.json /sdcard/amazon.sdktester.json
adb shell setprop debug.amazon.sandboxmode debug   # to turn it off: none
```

## Signed response verification (1.1.0)

Monaryo signs `/sdk/v1/*` responses with Ed25519 (contract 3.7). The SDK sends a random 16-byte
`X-Monaryo-Nonce` with every request and verifies the signature, nonce, timestamp (±5 min) and body hash of the response.

```dart
final CustomerInfo info = await Monaryo.instance.getCustomerInfo();
switch (info.verification) {
  case VerificationResult.verified:     // the signature is valid
  case VerificationResult.failed:       // in informational mode entitlements are still returned
  case VerificationResult.notRequested: // disabled mode or an old cache entry
}
```

- `disabled`: no verification and no nonce. `informational` (default): the result is written to the `CustomerInfo.verification` field.
  `enforced`: a `signature_verification_failed` error on an untrusted response; the cache (CustomerInfo, offerings) is not updated.
  Only `429`/`5xx` responses that cannot be verified become a temporary server error, without their body being read.
- Key: if `signingPublicKeys` is given, only those keys are used. Otherwise `GET /sdk/v1/keys` is read when first needed
  and stored in `shared_preferences` (TOFU); if an unknown `keyId` arrives (key rotation), the endpoint is read again
  (at most once a minute for the same `keyId`).
- The pure Dart [`cryptography`](https://pub.dev/packages/cryptography) package is used for Ed25519 and
  [`crypto`](https://pub.dev/packages/crypto) for SHA-256.

## Provisional access while the server is unreachable

If the Monaryo server is unreachable when a purchase completes (network error or `5xx`), the SDK verifies the App Store or Google Play transaction on the
device and opens the entitlement provisionally. `purchase` does not fail, and `isProvisional` is `true` on the entitlement: verified on the device, not yet
confirmed by the server.

```dart
await Monaryo.configure(apiKey: 'mpk_...', offlinePurchaseAccess: true); // false: off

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
- Not available on Amazon Appstore, web and desktop: there is no store transaction that can be verified on the device.
- If you wrote your own `MonaryoStore`, set `isDeviceVerified` to `true` for transactions the store verified; otherwise nothing opens.

All rules: [contract 7.7](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.en.md).

## Apple Ads source

Writes the Apple Ads campaign that a download came from into the customer record. It runs only when you call it; the SDK never collects a token on its own.

```dart
final AppleAdsAttributionStatus status =
    await Monaryo.instance.collectAppleAdsAttribution(); // pending, attributed, notAttributed, unknown
```

- Call it once on first launch. The result is usually written on the server within seconds; once it is known, Apple is not asked again for that customer.
- The customer's `$appleAds…` attributes show campaign, ad group, keyword and ad **IDs**; they can be used in audiences and in the source
  breakdown. Names require a connected Apple Ads account, which this version does not support.
- App Tracking Transparency permission is not required; if it was granted, Apple also sends the interaction date. You declare the use of this data in your App
  Privacy answers.
- iOS 14.3 or macOS 11.1 is required. If no token can be obtained the error is `apple_ads_unavailable`. outside iOS and macOS it is `unsupported_platform`.

Details: [contract 3.15](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.en.md).

## Offers (1.1.0)

```dart
final List<StoreOffer> offers =
    await monaryo.getOffers(productId: 'com.acme.premium.annual');
final StoreOffer offer = offers.firstWhere((StoreOffer o) => o.isEligible);

switch (offer.kind) {
  case StoreOfferKind.promotional:    // Apple: the SDK calls /sdk/v1/offers/sign first
  case StoreOfferKind.winBack:        // Apple: StoreKit 2 win-back (iOS 18+)
  case StoreOfferKind.developerOffer: // Google: base plan offer (offerToken)
    await monaryo.purchase(offerings.current!.annual!, offer: offer);
  case StoreOfferKind.offerCode:      // not a purchase: redeeming a code
    await monaryo.redeemOfferCode(offer: offer, onOpenUrl: (Uri url) => launchUrl(url));
  case StoreOfferKind.unknown:
    break;
}
```

- For an Apple promotional offer, a lowercase UUID `appAccountToken` is generated for each purchase; the same value goes into the signature request
  and the purchase. The signature is not cached. `in_app_purchase_storekit` purchases with the signature parameters (keyID, nonce, timestamp,
  signature); the plugin has no compact JWS option.
- On iOS, `redeemOfferCode` opens the App Store offer code sheet. On Android it returns `redemptionUrl` (or, if there is none,
  `https://play.google.com/redeem?code=…`) and opens it through `onOpenUrl`.

## Test Store (1.1.0)

With `configure(..., useTestStore: true)`, the real store is never called:

- `getOfferings` returns packages with `TestStoreProductDetails` that have no price (`Package.isTestStoreProduct == true`,
  `hasPrice == false`, title = product ID; the Apple ID on Apple, the part of the Google ID before `:` on Android).
- `purchase(package)` → `POST /sdk/v1/test-store/purchases` (`$annual` → `P1Y`, `$monthly` → `P1M` …); the returned
  `CustomerInfo` is written to the cache and `customerInfoStream` emits it. The paywall CTA uses the same flow.
- `restorePurchases()` forces a refresh of `CustomerInfo` from the server. Renewals/cancellations/refunds are simulated from the console.
- If the Test Store is off in the console, a `test_store_disabled` error is returned. Purchases with an offer and offer codes are not supported.

## Customer Center (1.1.0)

```dart
await showMonaryoCustomerCenter(
  context,
  options: const CustomerCenterOptions(
    supportEmail: 'support@acme.com',      // or supportUrl: Uri.parse('https://acme.com/support')
    androidPackageName: 'com.acme.app',   // for the Google Play management link (optional)
  ),
  onOpenUrl: (Uri url) => launchUrl(url, mode: LaunchMode.externalApplication),
);
// or as a page: MonaryoCustomerCenter(options: ..., onOpenUrl: ...)
```

- **Refund screen** (1.5.0): on iOS a refund for an Apple purchase is requested in StoreKit's in-app refund sheet
  (`beginRefundRequest`, iOS 15+); if it cannot be shown (macOS, before iOS 15, transaction not found, StoreKit error) Apple's refund
  page (`https://reportaproblem.apple.com/`) opens. The same sheet can be opened with `Monaryo.beginRefundRequest(productId)`.
- **Cancel and refund flow** (1.4.0): when turned on in the console (Purchase Setup → Customer center), **Cancel subscription** and **Request a refund** show an optional reason survey, an offer that fits the reason and the store's screen. The customer can go straight to the store at every step; if the settings cannot be read within 3 seconds the store opens without waiting. `onOpenUrl` is required to open the pages. A Google offer is shown only for the user's own product, and a plan change on Google only when the base plan is given (`product:basePlan`).
- Active and past subscriptions (status, renewal/expiry date, store, Sandbox/Test badge), and empty, loading and
  error (try again) states. Texts are available in 30 languages (English in unlisted ones; can be overridden with `CustomerCenterStrings.copyWith`);
  the light/dark theme follows the device; there are screen reader labels. The drawing logic is in the testable
  `CustomerCenterRenderModel`.
- Manage subscription: on Apple `managementUrl`, otherwise `https://apps.apple.com/account/subscriptions`; on Google
  `https://play.google.com/store/account/subscriptions?sku=…&package=…` if `androidPackageName` is given, otherwise
  `managementUrl` or the Play subscriptions page. Not shown for Test Store subscriptions.
- Contact support: `mailto:` (with the `appUserId` in the subject line) or the support address; if neither is given, the row is hidden.
- The SDK does not open links (no additional dependency, as with the paywall): if `onOpenUrl` is not given, the management and support rows are hidden.

## Behavior

| Topic | Behavior |
|---|---|
| Key | `mpk_` is required; `msk_` is rejected with a `secret_key_not_allowed` error. |
| Headers | `Authorization: Bearer`, `X-Monaryo-SDK: flutter/1.5.0`, `X-Monaryo-Platform: ios\|android\|web\|macos\|windows\|linux`; `Idempotency-Key` on `POST` requests. |
| Retries | At most 3 attempts with exponential backoff on `429`, `502`, `503`, `504` and network errors; other `4xx` responses are not retried. The timeout is 15 s. |
| Anonymous identity | `$anon:<uuid-v4>` is stored persistently in `shared_preferences`. |
| Cache | `CustomerInfo` is stored on the device per user and is valid for 5 min. On a network error and on `429`/`5xx`, the expired cache is returned. |
| iOS purchase | The StoreKit 2 JWS is sent through `POST /sdk/v1/purchases`; `completePurchase` (`Transaction.finish`) is called only after Monaryo returns `200`. |
| Android purchase | `purchaseToken`, `productId` and `isSubscription` are sent. Acknowledgement is done on the server; products in `consumableProductIds` are consumed after `200`. |
| Background transactions | `purchaseStream` is listened to continuously; renewals, Family Sharing and approved pending payments are reported to the server and `customerInfoStream` emits. |
| Cancellation | `MonaryoPurchaseCancelled` (`purchase_cancelled`). A pending payment returns a `payment_pending` error; once approved, it is processed from the stream. |
| Subscriber binding (1.4.0) | Every purchase carries `appAccountToken` on iOS (a version 5 UUID built from the first 16 bytes of the SHA-256 digest of `appUserId`) and `obfuscatedAccountId` on Android (SHA-256, 64 hex characters), so a purchase completed outside the app is written to the right subscriber. After `logIn` the digest of the new identity is used. The signed `appAccountToken` of an Apple promotional offer is kept. |
| Signature | Except in `disabled` mode, a new `X-Monaryo-Nonce` on every attempt of `/sdk/v1/*` requests (except `/keys`); the result is in `CustomerInfo.verification`. |
| Offerings | `getOfferings` sends `country` (device region) and, if given, `appVersion`. The last successful response is stored on the device with the paywall document and returned from the cache on a network error and on `429`/`5xx`. |

## Errors

`MonaryoException` fields: `code`, `status`, `traceId`, `title`, `message`, `fields`, `failureReason`, `storeCode`.
Server codes are available as `MonaryoErrorCode` constants (e.g. `invalid_api_key`, `store_verification_failed`,
`product_not_configured`). `isRetryable` is `true` for network errors, `429` and all `5xx` responses.

### Purchase failure reasons (1.4.0)

For store errors the `code` does not change (`store_error`, `purchase_cancelled`, `payment_pending`, `offer_not_eligible`, …);
two fields are added: `failureReason` (the same on every platform; `MonaryoFailureReason` constants) and `storeCode` (the raw
store code, e.g. `SERVICE_UNAVAILABLE(2)`, `StoreKitError.networkError`, `SKErrorDomain(2)`; it carries no personal data and
no message). Both stay `null` for errors that do not come from the store.

```dart
try {
  await Monaryo.instance.purchase(package);
} on MonaryoException catch (e) {
  switch (e.failureReason) {
    case MonaryoFailureReason.cancelled:
      break; // do not show an error
    case MonaryoFailureReason.pending:
      showInfo('Payment is awaiting approval'); // the entitlement unlocks later
    case MonaryoFailureReason.productAlreadyOwned:
      await Monaryo.instance.restorePurchases();
    default:
      showError(e.code, e.storeCode);
  }
}
```

| `failureReason` | App Store (StoreKit 2) | Google Play | What the app should do |
|---|---|---|---|
| `cancelled` | `userCancelled` | `USER_CANCELED` | Do not show an error |
| `pending` | purchase awaiting approval | pending purchase | Say "Payment is awaiting approval"; the entitlement unlocks later |
| `network_error` | `StoreKitError.networkError` | `NETWORK_ERROR` | Ask the user to check the connection, then retry |
| `store_unavailable` | – | `SERVICE_UNAVAILABLE`, `SERVICE_DISCONNECTED`, `SERVICE_TIMEOUT` | Retry later |
| `billing_unavailable` | `PurchaseError.purchaseNotAllowed` | `BILLING_UNAVAILABLE` | Payments are disabled on the device; point to settings |
| `insufficient_funds` | – | `PAYMENT_DECLINED_DUE_TO_INSUFFICIENT_FUNDS` (sub-response code) | Suggest another payment method |
| `feature_not_supported` | `StoreKitError.unsupported` | `FEATURE_NOT_SUPPORTED` | Ask the user to update the store app |
| `product_not_available` | `PurchaseError.productUnavailable`, `StoreKitError.notAvailableInStorefront` | `ITEM_UNAVAILABLE` | Hide the product; check the store configuration |
| `product_already_owned` | – | `ITEM_ALREADY_OWNED` | Call `restorePurchases()` |
| `product_not_owned` | – | `ITEM_NOT_OWNED` | Refresh the state |
| `offer_not_eligible` | `PurchaseError.ineligibleForOffer` | `USER_INELIGIBLE` (sub-response code) | Offer the purchase without the offer |
| `offer_invalid` | `invalidOfferIdentifier`, `invalidOfferPrice`, `invalidOfferSignature`, `missingOfferParameters` | – | Developer error; check the offer definition |
| `not_entitled` | `StoreKitError.notEntitled` | – | Developer error; check the app entitlements |
| `developer_error` | `PurchaseError.invalidQuantity` | `DEVELOPER_ERROR` | Developer error |
| `store_problem` | `StoreKitError.systemError`, `.unknown`, unknown | `ERROR`, unknown code | Retry later; keep `storeCode` for support |

Amazon Appstore and web checkout use the matching subset (`cancelled`, `pending`, `product_not_available`,
`product_already_owned`, `store_problem`). Any store error that cannot be mapped becomes `store_problem`.

## Log level (1.4.0)

The SDK logs through `dart:developer` under the name `Monaryo`. Choose the level with `configure(logLevel: …)` or later with
`Monaryo.logLevel = MonaryoLogLevel.debug`: `none`, `error`, `warn` (default), `info`, `debug`. The chosen level and the more
important ones are written. Logs never contain `appUserId`, tokens or keys.

## Testability

`configure` accepts an `httpClient` (a `package:http` `Client`, e.g. `MockClient`) and a `store`
(the `MonaryoStore` interface); tests run without `InAppPurchase`.
See the `test/` folder for detailed examples.

```bash
flutter test
```

## Example app

```bash
cd example
flutter run --dart-define=MONARYO_API_KEY=mpk_xxx
```

## Privacy manifest (iOS)

The package's iOS code only reads the Apple Ads token and does not carry its own manifest file. `UserDefaults` use is declared in the `shared_preferences_foundation` plugin's own
`PrivacyInfo.xcprivacy` file; the **data collected by the SDK**, however, must be declared by you in **your app's** `ios/Runner/PrivacyInfo.xcprivacy`
file (added to the Runner target in Xcode) and in your App Privacy answers:

| Data type (Apple name) | When | Purpose | Linked | Tracking |
|---|---|---|---|---|
| Purchase History | Purchases, restores and transaction updates | App Functionality, Analytics | Yes | No |
| User ID | `appUserId` on every request (anonymous IDs included) | App Functionality, Analytics | Yes | No |
| Product Interaction | Paywall impression, close, purchase-started and purchase-result events | Analytics | Yes | No |
| Other Data Types | Device region code, language and app version | App Functionality, Analytics | Yes | No |

The app version is sent only if `configure(appVersion: …)` is given. For ready-made XML, copy the `NSPrivacyCollectedDataTypes` section from the
[MonaryoSwift manifest](https://github.com/monaryo/monaryo/blob/main/sdks/swift/Sources/MonaryoSwift/PrivacyInfo.xcprivacy).

The SDK does not collect email, name, phone, push token or advertising ID on its own. If you send such data with `setEmail`, `setDisplayName`,
`setPhoneNumber`, `setPushToken`, `setAdvertisingId` or `setAttributes`, you add it yourself to your App Store Connect
**App Privacy** answers and to your app's own `PrivacyInfo.xcprivacy` file. The advertising ID additionally requires
App Tracking Transparency permission.

## Known limitations

- Failure reasons (`failureReason`) are limited to what the `in_app_purchase` plugin passes on. On Android, when the purchase
  sheet cannot be opened at all, the plugin only returns `false`; the reason is `store_problem` and `storeCode` stays empty.
  On iOS, StoreKit 2 delivers a cancellation and a pending payment without a code (`storeCode` is empty). Amazon does not
  distinguish a cancellation from a failed purchase (`cancelled`, `storeCode: FAILED`).
- Below iOS 15 there is no StoreKit 2, so purchases are rejected with a `storekit2_required` error.
- On iOS restores, the StoreKit plugin delivers transactions in a separate task, so the SDK waits for 500 ms of silence
  after the last notification (at most 3 s). Transactions that do not arrive in that time are still reported to the server
  through the stream and emitted by `customerInfoStream`.
- Subscription upgrades/downgrades use `changeSubscription` ([Changing plans](#changing-plans-upgrade-and-downgrade)); on Google Play,
  `purchase` does not replace an existing subscription. `purchase(package)` selects the base plan without an offer; use `purchase(package, offer: …)` for a base plan offer.
- Apple promotional offers require iOS 17.4+ / macOS 14.4+: `in_app_purchase_storekit` 0.4.13 does not pass the offer to StoreKit on older
  versions, so the SDK returns `offer_not_supported` (so that the offer is not silently skipped and the full price
  charged). Win-back offers require iOS 18+.
- Since 1.5.0 StoreKit's in-app refund sheet (`beginRefundRequest`) is opened by the Monaryo plugin's iOS code (iOS 15+); on macOS and
  older iOS refunds are requested on Apple's web page.
- Since 1.5.0 Play in-app messages are shown with `Monaryo.showInAppMessages()`: the plugin's Android code calls Play Billing's
  `showInAppMessages` for transactional messages on the current activity. If the user fixes their payment method the result has
  `subscriptionStatusUpdated: true` and the customer info is refreshed in the background. Without an activity it throws
  `presentation_unavailable`, when Play cannot be reached `store_error`; it does nothing on the web, desktop, Test Store and Amazon.
  On iOS the same method shows the held App Store messages. On iOS StoreKit shows its messages itself;
  since 1.4.2 `Monaryo.deferStoreMessages()` holds them back and `Monaryo.showStoreMessages()` shows them at a suitable moment (iOS 16+,
  no need to wait for `configure`; does nothing outside iOS).
  The in-app App Store subscription management sheet (`showManageSubscriptions`) comes with version 0.4.14 of the plugin and
  requires Flutter 3.41; because the SDK keeps Flutter 3.38 support, this version opens the App Store subscriptions page link.
- Paywall trial length: on iOS only the existence of an introductory offer is checked; the user's eligibility (whether they have used
  a trial before) is not known. On Google Play the base plan is selected, so only the free phases of the selected offer count.
- `{{pricePerMonth}}` is calculated while preserving the format of the store price text (symbol position, separators); for price texts with
  non-Latin digits it falls back to the `<symbol><amount>` format.
- Consumed Google products cannot be restored by Play; they must be read from the `nonSubscriptions`
  record on the server.
