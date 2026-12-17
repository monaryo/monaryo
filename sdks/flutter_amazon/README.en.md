# monaryo_flutter_amazon

> Türkçe: [README.md](README.md)

Optional Amazon Appstore store layer for `monaryo_flutter`. Android only. API documentation: [Monaryo Flutter SDK](https://pub.dev/packages/monaryo_flutter).

Optional support for Fire tablets, Fire TV and Android builds distributed through the Amazon Appstore (Amazon Appstore SDK 3.0.9).
The default store is Google Play. Ship separate builds for Amazon and Google Play; the store is chosen in the configuration and is never
guessed from the device. **There is no Amazon Appstore on iOS or the web.** On other platforms `AmazonAppstore()` and `recordAmazonPurchase` fail with `unsupported_platform`.

1. Add the optional package:

   ```yaml
   dependencies:
     monaryo_flutter_amazon: ^1.4.0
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
import 'package:monaryo_flutter/monaryo_flutter.dart';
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
- **Failure reason (1.4.0):** `MonaryoException.failureReason` and the raw Amazon status in `storeCode`: `FAILED` → `cancelled`,
  `PENDING` → `pending`, `INVALID_SKU` → `product_not_available`, `ALREADY_PURCHASED` → `product_already_owned`, `NOT_SUPPORTED`,
  `INVALID_REQUEST` and `INACTIVE_BASE_SUBSCRIPTION` → `store_problem`. Existing `code` values did not change. Amazon does not
  report a network error separately.
- **Purchase attempt events (1.4.0):** `monaryo_flutter` sends the result of purchases and restores with `store: amazon` by itself;
  there is nothing to call in this package.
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

## Development

The Android sources are mirrored from `sdks/android`:

```bash
node tool/sync-native-sources.mjs          # refreshes the mirror
node tool/sync-native-sources.mjs --check  # checks that it is up to date
flutter analyze
flutter test
```
