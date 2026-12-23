import type { PluginListenerHandle } from '@capacitor/core';

import type { AndroidStore, LogLevel, MonaryoConfiguration, PurchaseIntentDecision, WebCheckoutOptions } from './types';

/** Yerel/web uygulamanın tek değerli yanıtı. Karmaşık nesneler JSON metni olarak taşınır. */
export interface NativeValue<T> {
  value: T;
}

/** `configure` için köprüye giden, JS katmanında önceden doğrulanmış değerler. */
export interface NativeConfigureOptions {
  apiKey: string;
  appUserId: string | null;
  baseUrl: string | null;
  consumableProductIds: string[];
  entitlementVerification: 'disabled' | 'informational' | 'enforced';
  /** Boşsa anahtarlar `GET /sdk/v1/keys` ile alınır. */
  signingPublicKeys: string[];
  useTestStore: boolean;
  observerMode: boolean;
  /** `null` ise varsayılanı doğrulama kipine göre yerel SDK seçer. Web'de kullanılmaz. */
  offlinePurchaseAccess: boolean | null;
  /** Yalnız Android'de kullanılır. */
  androidStore: AndroidStore;
  /**
   * Yalnız iOS'ta kullanılır: `onPurchaseIntent` dinleyicisi verildi mi? Doğruysa App Store'dan başlatılan satın almada
   * `purchaseIntentRequested` yayılır ve `resolvePurchaseIntent` beklenir; değilse yerel SDK satın almayı kendisi tamamlar.
   */
  handlesPurchaseIntents: boolean;
  /** Yalnız web platformunda gönderilir. */
  web?: NonNullable<MonaryoConfiguration['web']>;
}

/**
 * Teklifin köprüdeki kimliği. Yerel taraf teklifi JS'ten gelen alanlarla değil, bu kimlikle kendi
 * `getOffers` listesinden yeniden bulur (gerekirse yeniden okur); uygunluk ve kod bilgisi JS'ten kabul edilmez.
 */
export interface NativeOfferReference {
  store: string;
  kind: string;
  productId: string;
  offerIdentifier: string;
}

/** Gözlemci kipinde bildirilen satın alma; iOS `transactionId`, Android `purchaseToken` kullanır. */
export interface NativeRecordPurchaseOptions {
  productId: string;
  transactionId: string | null;
  purchaseToken: string | null;
  isSubscription: boolean | null;
  presentedOfferingId: string | null;
}

/** Gözlemci kipinde bildirilen Amazon Appstore satın alması; yalnız Android. */
export interface NativeRecordAmazonPurchaseOptions {
  receiptId: string;
  amazonUserId: string;
  priceMicros: number | null;
  currency: string | null;
  presentedOfferingId: string | null;
}

/**
 * Eklentinin yerel (iOS/Android) ve web uygulamalarının uyduğu ham köprü sözleşmesi.
 *
 * Uygulamalar bunu doğrudan değil, paketin dışa aktardığı `Monaryo` istemcisini (`MonaryoClient`)
 * kullanır. CustomerInfo, Offerings gibi nesneler iki platformda da aynı biçimde üretilen JSON metni
 * olarak gelir ve `parse.ts` ile doğrulanır; böylece köprü yüzeyi küçük kalır ve iki yerel SDK
 * arasındaki model farkları tek yerde kapanır.
 */
export interface MonaryoNativePlugin {
  configure(options: NativeConfigureOptions): Promise<void>;
  getAppUserId(): Promise<NativeValue<string>>;
  isAnonymous(): Promise<NativeValue<boolean>>;
  /** JSON: CustomerInfo */
  getCustomerInfo(options: { forceRefresh: boolean }): Promise<NativeValue<string>>;
  /** JSON: Offerings */
  getOfferings(options: { placement: string | null }): Promise<NativeValue<string>>;
  /** JSON: { customerInfo, productIdentifier, transactionIdentifier } */
  purchasePackage(options: {
    offeringIdentifier: string;
    packageIdentifier: string;
    offer?: NativeOfferReference;
    /** Yalnız web platformunda gönderilir. */
    web?: WebCheckoutOptions;
  }): Promise<NativeValue<string>>;
  /** Yalnız iOS/Android; `replacementMode` ve `oldProductId` yalnız Android'de kullanılır. Çıktı `purchasePackage` ile aynıdır. */
  changeSubscription(options: {
    offeringIdentifier: string;
    packageIdentifier: string;
    replacementMode: string;
    oldProductId: string | null;
  }): Promise<NativeValue<string>>;
  /** Yalnız iOS/Android. JSON: CustomerInfo */
  recordPurchase(options: NativeRecordPurchaseOptions): Promise<NativeValue<string>>;
  /** Yalnız Android (`androidStore: 'amazon'`). JSON: CustomerInfo */
  recordAmazonPurchase(options: NativeRecordAmazonPurchaseOptions): Promise<NativeValue<string>>;
  /** Yalnız web. JSON: { status, productIdentifier, purchase } ya da `null`. */
  resumeCheckout?(): Promise<NativeValue<string>>;
  /** JSON: StoreOffer[] (sözleşme 3.8.1 biçiminde: `eligible`, `redemptionUrl`). */
  getOffers(options: { productId: string | null }): Promise<NativeValue<string>>;
  /** iOS: App Store kod kullanım ekranı; Android/web: teklifin `redemptionUrl` adresi açılır. */
  presentOfferCodeRedemption(options: { offer?: NativeOfferReference }): Promise<void>;
  /** JSON: { result, customerInfo?, error? } */
  presentPaywall(options: { offeringId: string | null; placement: string | null; web?: WebCheckoutOptions }): Promise<NativeValue<string>>;
  /** JSON: { result, customerInfo?, error? } */
  presentCustomerCenter(options: {
    supportEmail: string | null;
    supportUrl: string | null;
    locale: string | null;
    /** Yalnız web platformunda gönderilir. */
    getWebManagementUrl?: () => Promise<string>;
  }): Promise<NativeValue<string>>;
  /**
   * Karşılama akışını indirir ve tam ekran gösterir. iOS/Android'de `handlesNotifications` doğruysa
   * `requestNotifications` eyleminde `flowNotificationsRequested` yayılır ve `resolveFlowNotifications` beklenir.
   * JSON: { status, answers, lastScreenId?, error? }
   */
  presentFlow(options: {
    flowId: string;
    handlesNotifications: boolean;
    /** Yalnız web platformunda gönderilir. */
    onRequestNotifications?: () => boolean | Promise<boolean>;
  }): Promise<NativeValue<string>>;
  /** Yayındaki akışı indirir; önbelleğe alınmaz. JSON: { id, version, document } */
  getFlow(options: { flowId: string }): Promise<NativeValue<string>>;
  /** Yalnız iOS/Android: `flowNotificationsRequested` ile gelen isteğin sonucunu akışa iletir. */
  resolveFlowNotifications(options: { requestId: string; granted: boolean }): Promise<void>;
  /** `syncWithAppStore` yalnız iOS'ta kullanılır (önce `AppStore.sync()`). JSON: CustomerInfo */
  restorePurchases(options: { syncWithAppStore: boolean }): Promise<NativeValue<string>>;
  /** JSON: CustomerInfo. Kullanıcı arayüzü göstermeden eşitler (web'de taze CustomerInfo). */
  syncPurchases(): Promise<NativeValue<string>>;
  /**
   * Alttaki SDK'nın günlük düzeyini ayarlar; `configure` çağrısından önce de kullanılabilir. Web'de kurulu
   * `@monaryo/sdk` günlük düzeyini desteklemiyorsa `unsupported_platform` ile reddedilir.
   */
  setLogLevel(options: { level: LogLevel }): Promise<void>;
  /** Android: Play'in uygulama içi iletilerini gösterir. iOS: bekletilen App Store iletilerini gösterir. Web'de bir şey yapmaz. */
  showInAppMessages(): Promise<void>;
  /** iOS (16+): App Store iletilerini `showInAppMessages` çağrılana kadar bekletir. Android ve web'de bir şey yapmaz. */
  deferStoreMessages(): Promise<void>;
  /** Yalnız iOS: `purchaseIntentRequested` ile gelen isteğin kararını yerel SDK'ya iletir. */
  resolvePurchaseIntent(options: { requestId: string; decision: PurchaseIntentDecision }): Promise<void>;
  /** Yalnız iOS: ertelenen App Store satın almasını başlatır. Çıktı `purchasePackage` ile aynıdır. */
  purchaseIntent(options: { productIdentifier: string }): Promise<NativeValue<string>>;
  /** JSON: { customerInfo, created } */
  logIn(options: { appUserId: string }): Promise<NativeValue<string>>;
  /** JSON: CustomerInfo */
  logOut(): Promise<NativeValue<string>>;
  /** JSON: CustomerInfo (sözleşme 3.16) */
  redeemWebPurchase(options: { codeOrUrl: string }): Promise<NativeValue<string>>;
  /** Uygulamadan web ödemesi (sözleşme 3.11.7); `couponCode` isteğe bağlı kupon (1.5.0). JSON: CustomerInfo */
  purchaseOnWeb(options: { offeringIdentifier: string; packageIdentifier: string; couponCode: string | null }): Promise<NativeValue<string>>;
  /** Paket bu cihazda web ödemesiyle satılabilir mi (sözleşme 3.11.7). */
  isWebPurchaseAvailable(options: { offeringIdentifier: string; packageIdentifier: string }): Promise<NativeValue<boolean>>;
  /** JSON: { appUserId, balances, verification } (sözleşme 3.10.1) */
  getWallet(): Promise<NativeValue<string>>;
  /** Girdi JSON: { currency, limit, cursor } (verilmeyen `null`); çıktı JSON: { transactions, nextCursor?, verification } */
  getWalletTransactions(options: { queryJson: string }): Promise<NativeValue<string>>;
  /** Girdi JSON: { currency, amount, reference, idempotencyKey }; çıktı JSON: { appUserId, transaction, balance, verification } */
  spendCurrency(options: { requestJson: string }): Promise<NativeValue<string>>;
  /** Girdi JSON: { [anahtar]: string | null }; çıktı JSON: { updated, deleted, ignored } */
  setAttributes(options: { attributesJson: string }): Promise<NativeValue<string>>;
  /** AdServices jetonunu gönderir (yalnız iOS). Çıktı: `pending` | `attributed` | `not_attributed` | `unknown` */
  collectAppleAdsAttribution(): Promise<NativeValue<string>>;
  /** Girdi JSON: { [ad]: string }; paywall metinlerindeki `{{custom.ad}}` değerlerinin yerine geçer. */
  setPaywallVariables(options: { variablesJson: string }): Promise<void>;
  /** CustomerInfo her değiştiğinde `{ value: <JSON> }` ile yayılır. */
  addListener(eventName: 'customerInfoUpdated', listener: (event: NativeValue<string>) => void): Promise<PluginListenerHandle>;
  /** Açık akış bildirim izni istediğinde `{ value: <istek kimliği> }` ile yayılır (yalnız iOS/Android). */
  addListener(eventName: 'flowNotificationsRequested', listener: (event: NativeValue<string>) => void): Promise<PluginListenerHandle>;
  /**
   * App Store'dan başlatılan satın almada `{ value: <JSON { requestId, productIdentifier, winBackOfferIdentifier }> }`
   * ile yayılır (yalnız iOS, `handlesPurchaseIntents` doğruyken).
   */
  addListener(eventName: 'purchaseIntentRequested', listener: (event: NativeValue<string>) => void): Promise<PluginListenerHandle>;
  removeAllListeners(): Promise<void>;
}

/** Yerel olay adı. */
export const CUSTOMER_INFO_EVENT = 'customerInfoUpdated';

/** Açık akışın bildirim izni istediğini bildiren yerel olayın adı. */
export const FLOW_NOTIFICATIONS_EVENT = 'flowNotificationsRequested';

/** App Store'dan başlatılan satın almayı bildiren yerel olayın adı (yalnız iOS). */
export const PURCHASE_INTENT_EVENT = 'purchaseIntentRequested';
