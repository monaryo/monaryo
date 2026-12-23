import { TurboModuleRegistry, type CodegenTypes, type TurboModule } from 'react-native';

/**
 * Yerel köprünün Turbo Module sözleşmesi (codegen girdisi).
 *
 * Karmaşık nesneler (CustomerInfo, Offerings vb.) iki platformda da aynı biçimde üretilen JSON
 * metni olarak taşınır; JS katmanı bunları `parse.ts` ile doğrular. Böylece köprü yüzeyi küçük
 * kalır ve iki yerel SDK arasındaki model farkları tek yerde (yerel serileştiricide) kapanır.
 */
export interface Spec extends TurboModule {
  /**
   * `entitlementVerification`: `disabled` | `informational` | `enforced`. `androidStore` (`google` | `amazon`) iOS'ta yok sayılır.
   * `handlesPurchaseIntents` doğruysa iOS'ta App Store'dan başlatılan satın almalarda `onPurchaseIntent` yayılır ve
   * `resolvePurchaseIntent` beklenir; değilse yerel SDK satın almayı kendisi tamamlar. Android'de yok sayılır.
   */
  configure(
    apiKey: string,
    appUserId: string | null,
    baseUrl: string | null,
    consumableProductIds: ReadonlyArray<string>,
    entitlementVerification: string,
    signingPublicKeys: ReadonlyArray<string>,
    useTestStore: boolean,
    observerMode: boolean,
    androidStore: string,
    handlesPurchaseIntents: boolean,
    offlinePurchaseAccess: boolean | null,
  ): Promise<void>;
  isConfigured(): boolean;
  /** `level`: `none` | `error` | `warn` | `info` | `debug`. `configure` çağrısından önce de kullanılabilir. */
  setLogLevel(level: string): Promise<void>;
  getAppUserId(): Promise<string>;
  isAnonymous(): Promise<boolean>;
  /** JSON: CustomerInfo */
  getCustomerInfo(forceRefresh: boolean): Promise<string>;
  /** JSON: Offerings */
  getOfferings(placement: string | null): Promise<string>;
  /**
   * Girdi `offerJson`: StoreOffer ya da `null` (teklifsiz satın alma).
   * Çıktı JSON: { customerInfo, productIdentifier, transactionIdentifier }
   */
  purchasePackage(offeringIdentifier: string, packageIdentifier: string, offerJson: string | null): Promise<string>;
  /** `replacementMode` ve `oldProductId` yalnız Android'de kullanılır. Çıktı `purchasePackage` ile aynıdır. */
  changeSubscription(
    offeringIdentifier: string,
    packageIdentifier: string,
    replacementMode: string,
    oldProductId: string | null,
  ): Promise<string>;
  /**
   * Girdi JSON: { productId, transactionId, purchaseToken, isSubscription, presentedOfferingId } ya da Amazon için
   * { receiptId, amazonUserId, priceMicros, currency, presentedOfferingId }; çıktı JSON: CustomerInfo
   */
  recordPurchase(requestJson: string): Promise<string>;
  /** JSON: { offers: StoreOffer[] } */
  getOffers(productId: string | null): Promise<string>;
  /** iOS: App Store teklif kodu ekranı (`offerJson` kullanılmaz); Android: teklifin `redemptionUrl` adresi. */
  presentOfferCodeRedemption(offerJson: string | null): Promise<void>;
  /** JSON: { result, customerInfo?, error?: { code, message } } — ekran kapanınca çözülür. */
  presentPaywall(offeringIdentifier: string | null, placement: string | null): Promise<string>;
  /**
   * Girdi JSON: { supportEmail?, supportUrl?, locale?, strings? }.
   * Çıktı JSON: { result, customerInfo?, error?: { code, message } } — ekran kapanınca çözülür.
   */
  presentCustomerCenter(optionsJson: string): Promise<string>;
  /**
   * Karşılama akışını indirir ve tam ekran gösterir. `handlesNotifications` doğruysa `requestNotifications`
   * eyleminde `onFlowNotificationsRequested` yayılır ve `resolveFlowNotifications` beklenir.
   * Çıktı JSON: { status, answers, lastScreenId?, error?: { code, message } } — akış kapanınca çözülür.
   */
  presentFlow(flowId: string, handlesNotifications: boolean): Promise<string>;
  /** Yayındaki akışı indirir; önbelleğe alınmaz. Çıktı JSON: { id, version, document } */
  getFlow(flowId: string): Promise<string>;
  /** `onFlowNotificationsRequested` ile gelen isteğin sonucunu akışa iletir. */
  resolveFlowNotifications(requestId: string, granted: boolean): void;
  /** `syncWithAppStore` yalnız iOS'ta kullanılır (`AppStore.sync()`). JSON: CustomerInfo */
  restorePurchases(syncWithAppStore: boolean): Promise<string>;
  /** Android: Play'in uygulama içi iletilerini etkin Activity ile gösterir. iOS: bekletilen App Store iletilerini gösterir. */
  showInAppMessages(): Promise<void>;
  /** iOS (16+): App Store iletilerini `showInAppMessages` çağrılana kadar bekletir. Android'de bir şey yapmadan çözülür. */
  deferStoreMessages(): Promise<void>;
  /** `onPurchaseIntent` ile gelen isteğin kararını (`purchaseNow` | `defer`) yerel SDK'ya iletir. Yalnız iOS'ta anlamlıdır. */
  resolvePurchaseIntent(requestId: string, decision: string): void;
  /** Ertelenen App Store satın almasını başlatır (yalnız iOS). Çıktı `purchasePackage` ile aynıdır. */
  purchaseIntent(productIdentifier: string): Promise<string>;
  /** JSON: { customerInfo, created } */
  logIn(appUserId: string): Promise<string>;
  /** JSON: CustomerInfo */
  logOut(): Promise<string>;
  /** JSON: CustomerInfo (sözleşme 3.16) */
  redeemWebPurchase(codeOrUrl: string): Promise<string>;
  /** Uygulamadan web ödemesi (sözleşme 3.11.7); `couponCode` isteğe bağlı kupon (1.5.0). Çıktı JSON: CustomerInfo. */
  purchaseOnWeb(offeringIdentifier: string, packageIdentifier: string, couponCode: string | null): Promise<string>;
  /** Paket bu cihazda web ödemesiyle satılabilir mi (sözleşme 3.11.7). */
  isWebPurchaseAvailable(offeringIdentifier: string, packageIdentifier: string): Promise<boolean>;
  /** JSON: { appUserId, balances, verification } (sözleşme 3.10.1) */
  getWallet(): Promise<string>;
  /** Girdi JSON: { currency, limit, cursor } (verilmeyen `null`); çıktı JSON: { transactions, nextCursor?, verification } */
  getWalletTransactions(queryJson: string): Promise<string>;
  /** Girdi JSON: { currency, amount, reference, idempotencyKey }; çıktı JSON: { appUserId, transaction, balance, verification } */
  spendCurrency(requestJson: string): Promise<string>;
  /** Girdi JSON: { [anahtar]: string | null }; çıktı JSON: { updated, deleted, ignored } */
  setAttributes(attributesJson: string): Promise<string>;
  /** AdServices jetonunu gönderir (yalnız iOS). Çıktı: `pending` | `attributed` | `not_attributed` | `unknown` */
  collectAppleAdsAttribution(): Promise<string>;
  /** Girdi JSON: { [ad]: string }; paywall metinlerindeki `{{custom.ad}}` değerlerinin yerine geçer. */
  setPaywallVariables(variablesJson: string): Promise<void>;

  /** CustomerInfo her değiştiğinde JSON metniyle yayılır. */
  readonly onCustomerInfoUpdated: CodegenTypes.EventEmitter<string>;
  /** Açık akış bildirim izni istediğinde istek kimliğiyle yayılır; yanıt `resolveFlowNotifications` ile verilir. */
  readonly onFlowNotificationsRequested: CodegenTypes.EventEmitter<string>;
  /**
   * App Store'dan başlatılan satın almada JSON metniyle yayılır (yalnız iOS): { requestId, productIdentifier,
   * winBackOfferIdentifier }. Karar `resolvePurchaseIntent` ile verilir.
   */
  readonly onPurchaseIntent: CodegenTypes.EventEmitter<string>;
}

/**
 * Modül yoksa (Expo Go, yerel derleme yapılmamış uygulama ya da test ortamı) `null` döner;
 * çağıran taraf anlaşılır bir `native_module_unavailable` hatası üretir.
 */
export default TurboModuleRegistry.get<Spec>('MonaryoReactNative');
