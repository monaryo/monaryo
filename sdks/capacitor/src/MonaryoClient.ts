import type { PluginListenerHandle } from '@capacitor/core';

import {
  CUSTOMER_INFO_EVENT,
  FLOW_NOTIFICATIONS_EVENT,
  PURCHASE_INTENT_EVENT,
  type MonaryoNativePlugin,
  type NativeValue,
} from './definitions';
import { MonaryoError, MonaryoErrorCode, fromNativeError } from './errors';
import {
  parseAppleAdsStatus,
  hasSameContent,
  parseCustomerInfo,
  parseFlow,
  parseFlowResult,
  parseLogInResult,
  parseOfferings,
  parseOffers,
  parsePresentationResult,
  parsePurchaseIntentEvent,
  parsePurchaseResult,
  parseResumeCheckoutResult,
  parseSetAttributesResult,
  parseWallet,
  parseWalletOperation,
  parseWalletTransactionPage,
} from './parse';
import type {
  AppleAdsAttributionStatus,
  AttConsentStatus,
  ChangeSubscriptionOptions,
  CustomerInfo,
  CustomerInfoUpdateListener,
  FlowResult,
  MonaryoFlow,
  GetOfferingsOptions,
  GetOffersOptions,
  LogInResult,
  LogLevel,
  MonaryoConfiguration,
  Offerings,
  Package,
  PaywallResult,
  PaywallVariables,
  PresentCustomerCenterOptions,
  PresentFlowOptions,
  PresentOfferCodeRedemptionOptions,
  PresentPaywallOptions,
  PresentationResult,
  PurchaseIntentDecision,
  PurchaseIntentListener,
  PurchasePackageOptions,
  PurchaseResult,
  RecordAmazonPurchaseOptions,
  RecordPurchaseOptions,
  RestorePurchasesOptions,
  ResumeCheckoutResult,
  SetAttributesResult,
  SpendCurrencyOptions,
  StoreOffer,
  SubscriberAttributes,
  Wallet,
  WalletOperation,
  WalletTransactionPage,
  WalletTransactionsOptions,
} from './types';
import {
  offerReference,
  validateAndroidStore,
  validateApiKey,
  validateAppUserId,
  validateAttributes,
  validateBaseUrl,
  validateChangeSubscription,
  validateEntitlementVerification,
  validateFlag,
  validateFlowId,
  validateFlowNotifications,
  paywallVariables,
  validateLogLevel,
  validateOptionalText,
  validatePlacement,
  validateProductIds,
  validatePurchaseIntentListener,
  validatePurchaseIntentProduct,
  validateRecordAmazonPurchase,
  validateRecordPurchase,
  validateRestoreOptions,
  validateSigningPublicKeys,
  validateSpend,
  validateWalletQuery,
} from './validation';

/** Capacitor platformu (`Capacitor.getPlatform()`). */
export type MonaryoPlatform = 'ios' | 'android' | 'web' | (string & {});

const ATT_STATUSES: ReadonlySet<string> = new Set<AttConsentStatus>(['notDetermined', 'restricted', 'denied', 'authorized']);

/**
 * Monaryo Capacitor istemcisi. Uygulamalar doğrudan bu sınıfı değil, paketin dışa aktardığı
 * `Monaryo` örneğini kullanır; sınıf test ve çoklu ortam senaryoları için dışa açıktır.
 *
 * iOS ve Android'de ağ, önbellek (5 dk), anonim kimlik, mağaza ve doğrulama işleri yerel SDK'larda
 * (MonaryoSwift / StoreKit 2, com.monaryo / Play Billing), web'de `@monaryo/sdk`'da yapılır. Bu katman
 * girdileri doğrular, hataları tek tip `MonaryoError`'a çevirir ve dinleyicileri yönetir.
 */
export class MonaryoClient {
  private readonly plugin: MonaryoNativePlugin;
  private readonly platform: MonaryoPlatform;
  private configuration: Promise<void> | null = null;
  private configured = false;
  private nativeSubscription: Promise<PluginListenerHandle> | null = null;
  private purchaseIntentSubscription: Promise<PluginListenerHandle> | null = null;
  private purchaseIntentListener: PurchaseIntentListener | null = null;
  private latestCustomerInfo: CustomerInfo | null = null;
  private purchaseInFlight = false;
  private usesTestStore = false;
  private readonly listeners = new Set<CustomerInfoUpdateListener>();

  constructor(plugin: MonaryoNativePlugin, platform: MonaryoPlatform) {
    this.plugin = plugin;
    this.platform = platform;
  }

  // MARK: - Yapılandırma

  /**
   * SDK'yı yapılandırır. Uygulama açılışında bir kez çağrılır; tekrar çağrılırsa önceki yerel örnek kapatılır.
   * Sonucu beklemeden diğer yöntemler çağrılabilir: hepsi yapılandırmanın bitmesini bekler.
   *
   * 1.1.0 seçenekleri: `entitlementVerification` (imzalı yanıt doğrulama, varsayılan `informational`),
   * `signingPublicKeys` (gömülü Ed25519 anahtarları) ve `useTestStore` (Monaryo Test Store).
   *
   * @throws {MonaryoError} `secret_key_not_allowed`, `invalid_api_key`, `invalid_app_user_id`,
   *   `configuration_error` ya da `native_module_unavailable`.
   */
  configure(options: MonaryoConfiguration): Promise<void> {
    try {
      if (typeof options !== 'object' || options === null) {
        throw new MonaryoError({ code: MonaryoErrorCode.ConfigurationError, message: 'Monaryo: configure seçenek nesnesi ister.' });
      }
      const apiKey = validateApiKey(options.apiKey);
      const appUserId = options.appUserId === undefined || options.appUserId === null ? null : validateAppUserId(options.appUserId);
      const baseUrl = validateBaseUrl(options.baseUrl);
      const consumableProductIds = validateProductIds(options.android?.consumableProductIds);
      const androidStore = validateAndroidStore(options.android?.store);
      const entitlementVerification = validateEntitlementVerification(options.entitlementVerification);
      const signingPublicKeys = validateSigningPublicKeys(options.signingPublicKeys);
      const useTestStore = validateFlag(options.useTestStore, 'useTestStore');
      const observerMode = validateFlag(options.observerMode, 'observerMode');
      // Verilmezse `null` iletilir: varsayılanı doğrulama kipine göre yerel SDK seçer.
      const offlinePurchaseAccess = options.offlinePurchaseAccess == null ? null : validateFlag(options.offlinePurchaseAccess, 'offlinePurchaseAccess');
      if (useTestStore && observerMode) {
        throw new MonaryoError({ code: MonaryoErrorCode.ConfigurationError, message: 'Monaryo: observerMode ve useTestStore birlikte kullanılamaz.' });
      }

      const onPurchaseIntent = validatePurchaseIntentListener(options.onPurchaseIntent);
      // App Store'dan başlatılan satın alma yalnız iOS'ta vardır; diğer platformlarda dinleyici kullanılmaz.
      const handlesPurchaseIntents = onPurchaseIntent !== null && this.platform === 'ios';

      this.subscribeToNativeUpdates();
      // Olay, yerel yapılandırmadan önce dinlenir: App Store'dan başlatılan satın alma açılışta hemen gelebilir.
      this.purchaseIntentListener = onPurchaseIntent;
      if (handlesPurchaseIntents) this.subscribeToPurchaseIntents();
      this.configured = false;
      this.latestCustomerInfo = null;
      this.usesTestStore = useTestStore;
      const web = this.platform === 'web' && options.web ? { web: options.web } : {};
      const pending = this.plugin
        .configure({
          apiKey,
          appUserId,
          baseUrl,
          consumableProductIds,
          entitlementVerification,
          signingPublicKeys,
          useTestStore,
          observerMode,
          offlinePurchaseAccess,
          androidStore,
          handlesPurchaseIntents,
          ...web,
        })
        .then(() => {
          if (this.configuration === pending) this.configured = true;
        })
        .catch((error: unknown) => {
          if (this.configuration === pending) this.configuration = null;
          throw fromNativeError(error);
        });
      this.configuration = pending;
      return pending;
    } catch (error) {
      return Promise.reject(fromNativeError(error));
    }
  }

  /** `configure` başarıyla tamamlandı mı? */
  isConfigured(): boolean {
    return this.configured;
  }

  /** Eklentinin çalıştığı platform (`ios`, `android`, `web`). */
  getPlatform(): MonaryoPlatform {
    return this.platform;
  }

  /**
   * Alttaki SDK'nın yazacağı en ayrıntılı günlük düzeyini ayarlar; varsayılan `warn`. iOS'ta `os.Logger` (alt sistem
   * `com.monaryo.sdk`), Android'de Logcat (`Monaryo` etiketi), web'de `@monaryo/sdk` (`Monaryo.logLevel`, tarayıcı
   * konsolu) kullanılır. `configure` çağrısından önce de kullanılabilir. Günlük iletileri API anahtarı, jeton, kullanıcı
   * kimliği ya da e-posta içermez.
   *
   * @throws {MonaryoError} geçersiz düzeyde `validation_failed`; web'de kurulu `@monaryo/sdk` günlük düzeyini
   *   desteklemiyorsa (1.4.0 öncesi) `unsupported_platform`; ayrıca `native_module_unavailable`.
   */
  async setLogLevel(level: LogLevel): Promise<void> {
    const validated = validateLogLevel(level);
    try {
      await this.plugin.setLogLevel({ level: validated });
    } catch (error) {
      throw fromNativeError(error);
    }
  }

  // MARK: - Abone bilgisi

  /**
   * Abonenin haklarını döndürür. Son başarılı yanıt 5 dakika önbellekte tutulur; ağ yoksa önbellekteki
   * değer döner. `forceRefresh` önbellek tazeliğine bakmadan sunucuya gider.
   */
  async getCustomerInfo(options?: { forceRefresh?: boolean }): Promise<CustomerInfo> {
    const plugin = await this.ready();
    const info = parseCustomerInfo(await this.value(plugin.getCustomerInfo({ forceRefresh: options?.forceRefresh === true })));
    this.accept(info);
    return info;
  }

  /** Bilinen son `CustomerInfo` (ağa çıkmadan); henüz yoksa `null`. */
  getCachedCustomerInfo(): CustomerInfo | null {
    return this.latestCustomerInfo;
  }

  /**
   * `CustomerInfo` her değiştiğinde çağrılacak dinleyiciyi ekler (yenileme, aile paylaşımı, başka cihazdan
   * geri yükleme gibi uygulama dışı değişiklikler dahil). Bilinen son değer varsa dinleyici hemen (bir
   * sonraki mikro görevde) bu değerle çağrılır. Aynı içerikteki tekrar bildirimler bastırılır.
   *
   * @returns Dinleyiciyi kaldıran fonksiyon.
   */
  addCustomerInfoUpdateListener(listener: CustomerInfoUpdateListener): () => void {
    if (typeof listener !== 'function') {
      throw new MonaryoError({ code: MonaryoErrorCode.ConfigurationError, message: 'Monaryo: dinleyici bir fonksiyon olmalıdır.' });
    }
    this.listeners.add(listener);
    const snapshot = this.latestCustomerInfo;
    if (snapshot) {
      void Promise.resolve().then(() => {
        if (this.listeners.has(listener) && this.latestCustomerInfo === snapshot) this.invoke(listener, snapshot);
      });
    }
    return () => this.removeCustomerInfoUpdateListener(listener);
  }

  /** Daha önce eklenen dinleyiciyi kaldırır. */
  removeCustomerInfoUpdateListener(listener: CustomerInfoUpdateListener): void {
    this.listeners.delete(listener);
  }

  // MARK: - Teklifler ve satın alma

  /**
   * Teklifleri mağaza ürünleriyle eşleştirip yerel fiyatlarıyla döndürür. Mağazada bulunamayan paketler atlanır.
   * Web'de yalnız web fiyatı olan paketler (`webProduct`, sözleşme 3.11), sağlayıcıdan okunan gerçek fiyatla döner.
   *
   * `useTestStore: true` iken (her platformda) paketler fiyatsız Test Store ürünleriyle döner
   * (`product.isTestStoreProduct === true`, `product.hasPrice === false`).
   *
   * `placement` verilirse `current`, konsolda o yerleşime atanmış tekliftir.
   */
  async getOfferings(options?: GetOfferingsOptions): Promise<Offerings> {
    const placement = validatePlacement(options?.placement, 'getOfferings');
    const plugin = await this.ready();
    return parseOfferings(await this.value(plugin.getOfferings({ placement })));
  }

  /**
   * Paketi satın alır. Akış: mağaza satın alması → Monaryo doğrulaması (`POST /sdk/v1/purchases`) →
   * işlemin tamamlanması (Apple `Transaction.finish()` yalnız Monaryo 200 döndükten sonra).
   *
   * Paket yalnız `getOfferings()` sonucundan gelmelidir; yerel taraf paketi teklif ve paket kimliğiyle
   * kendi listesinden yeniden bulur, JS'ten ürün kimliği ya da fiyat kabul edilmez.
   *
   * `options.offer` verilirse paket o teklifle satın alınır (sözleşme 3.8): iOS'ta Apple `promotional`
   * (imza `POST /sdk/v1/offers/sign` ile alınır) ve `win_back` (iOS 18+), Android'de Google `developer_offer`.
   * Teklif yerel tarafta `getOffers` listesinden kimliğiyle yeniden bulunur.
   *
   * Test Store açıkken (`useTestStore: true`) mağaza çağrılmaz; satın alma `POST /sdk/v1/test-store/purchases`
   * ile oluşturulur (web dahil). Test Store teklifle satın almayı desteklemez (`offer_not_supported`).
   *
   * Web'de ödeme sağlayıcısının sayfası açılır (sözleşme 3.11). Varsayılan kipte aynı sekme kullanılır: sayfa değiştiği
   * için Promise çözülmez, sonuç dönüşte `resumeCheckout()` ile alınır. `web: { checkout: 'popup' }` yeni pencere açar
   * ve sonucu bekler. iOS ve Android'de web ödemesi hiçbir zaman başlatılmaz.
   *
   * Satın almanın sonucunu (`purchase_completed`, `purchase_cancelled`, `purchase_pending`, `purchase_failed`; sözleşme
   * 3.6.1) alttaki SDK kendisi raporlar; bu paket ve uygulama ayrıca olay göndermez.
   *
   * @throws {MonaryoError} kullanıcı iptal ederse `purchase_cancelled` (`error.userCancelled === true`),
   *   ödeme onay bekliyorsa `payment_pending`, başka satın alma sürüyorsa `purchase_in_progress`,
   *   teklif kullanılamıyorsa `offer_not_supported` / `offer_not_eligible` / `offer_not_found`,
   *   web'de paketin web fiyatı yoksa `store_not_available`. Mağaza kaynaklı hatalarda neden `error.failureReason`
   *   (`PurchaseFailureReason`), mağazanın ham kodu `error.storeCode` alanındadır (sözleşme 7.5).
   */
  async purchasePackage(pkg: Package, options?: PurchasePackageOptions): Promise<PurchaseResult> {
    assertPackage(pkg, 'purchasePackage');
    const offer = options?.offer === undefined || options.offer === null ? undefined : offerReference(options.offer);
    if (offer && offer.kind === 'offer_code') {
      throw new MonaryoError({
        code: MonaryoErrorCode.OfferNotSupported,
        message: 'Monaryo: teklif kodu (offer_code) satın alma değildir; presentOfferCodeRedemption({ offer }) kullanın.',
      });
    }
    // Web'de eşzamanlılığı @monaryo/sdk denetler: yarım kalan yönlendirmenin Promise'i hiç sonuçlanmayabilir.
    const webCheckout = this.platform === 'web' && !this.usesTestStore;
    if (this.purchaseInFlight && !webCheckout) {
      throw new MonaryoError({ code: MonaryoErrorCode.PurchaseInProgress, message: 'Monaryo: başka bir satın alma sürüyor.' });
    }
    this.purchaseInFlight = true;
    try {
      const plugin = await this.ready();
      const request = {
        offeringIdentifier: pkg.offeringIdentifier,
        packageIdentifier: pkg.identifier,
        ...(this.platform === 'web' && options?.web ? { web: options.web } : {}),
      };
      const result = parsePurchaseResult(await this.value(plugin.purchasePackage(offer ? { ...request, offer } : request)));
      this.accept(result.customerInfo);
      return result;
    } finally {
      this.purchaseInFlight = false;
    }
  }

  /**
   * Etkin aboneliği başka bir plana geçirir (yükseltme/düşürme). Android'de eski satın alma cihazda otomatik bulunur ve
   * `replacementMode` ile Play'e bildirilir; `deferred` değişimde yeni plan dönem sonunda başlar, dönen `customerInfo` o ana
   * dek eski ürünü gösterir. iOS'ta değişimi App Store'daki abonelik grubu yönetir: yükseltme hemen, düşürme dönem sonunda
   * geçerli olur ve seçenekler yok sayılır.
   * Web'de karşılığı yoktur (`unsupported_platform`).
   *
   * @throws {MonaryoError} Android'de değiştirilecek abonelik yoksa `no_active_subscription`; birden fazla abonelik varken
   *   `oldProductId` verilmediyse `validation_failed`; gözlemci kipinde `observer_mode_enabled`; ayrıca `purchasePackage` hataları.
   */
  async changeSubscription(pkg: Package, options?: ChangeSubscriptionOptions): Promise<PurchaseResult> {
    assertPackage(pkg, 'changeSubscription');
    const { replacementMode, oldProductId } = validateChangeSubscription(options);
    if (this.purchaseInFlight) {
      throw new MonaryoError({ code: MonaryoErrorCode.PurchaseInProgress, message: 'Monaryo: başka bir satın alma sürüyor.' });
    }
    this.purchaseInFlight = true;
    try {
      const plugin = await this.ready();
      const result = parsePurchaseResult(
        await this.value(
          plugin.changeSubscription({
            offeringIdentifier: pkg.offeringIdentifier,
            packageIdentifier: pkg.identifier,
            replacementMode,
            oldProductId,
          }),
        ),
      );
      this.accept(result.customerInfo);
      return result;
    } finally {
      this.purchaseInFlight = false;
    }
  }

  /**
   * Gözlemci kipinde uygulamanın kendi satın almasını Monaryo'ya bildirir. İşlemi bitirme/onaylama uygulamada kalır; iOS'ta
   * tüketilebilir ürünü bildirmeden önce bitirmeyin.
   * Web'de karşılığı yoktur (`unsupported_platform`).
   *
   * @throws {MonaryoError} gözlemci kipi kapalıysa `observer_mode_required`; iOS'ta `transactionId`, Android'de
   *   `purchaseToken` yoksa `validation_failed`; işlem cihazda bulunamazsa `transaction_not_found`.
   */
  async recordPurchase(purchase: RecordPurchaseOptions): Promise<CustomerInfo> {
    const request = validateRecordPurchase(purchase, this.platform);
    const plugin = await this.ready();
    const info = parseCustomerInfo(await this.value(plugin.recordPurchase(request)));
    this.accept(info);
    return info;
  }

  /**
   * Gözlemci kipinde uygulamanın Amazon Appstore SDK ile yaptığı satın almayı bildirir (sözleşme 3.12). `notifyFulfillment`
   * uygulamada kalır; onu bu çağrı başarıyla döndükten sonra yapın. Yalnız Android'de ve `android.store: 'amazon'` ile kullanılır.
   *
   * @throws {MonaryoError} Android dışında `unsupported_platform`; gözlemci kipi kapalıysa `observer_mode_required`; alanlar
   *   eksikse ya da SDK Amazon ile yapılandırılmadıysa `validation_failed`.
   */
  async recordAmazonPurchase(purchase: RecordAmazonPurchaseOptions): Promise<CustomerInfo> {
    if (this.platform !== 'android') {
      throw new MonaryoError({
        code: MonaryoErrorCode.UnsupportedPlatform,
        message: "Monaryo: recordAmazonPurchase yalnız Android'de kullanılır; Amazon Appstore iOS ve web'de yoktur.",
      });
    }
    const request = validateRecordAmazonPurchase(purchase);
    const plugin = await this.ready();
    const info = parseCustomerInfo(await this.value(plugin.recordAmazonPurchase(request)));
    this.accept(info);
    return info;
  }

  /**
   * Yalnız web: ödeme sayfasından dönüldüğünde (ya da yarım kalmış bir ödeme varken uygulama yeniden açıldığında)
   * sonucu sunucudan sorar (sözleşme 3.11). `configure` bunu kendiliğinden başlatır; bu yöntem aynı sonucu verir.
   * Dönüş adresindeki parametre tek başına başarı sayılmaz.
   *
   * @returns Bekleyen ödeme yoksa, Test Store açıksa ya da platform iOS/Android ise `null`.
   */
  async resumeCheckout(): Promise<ResumeCheckoutResult | null> {
    const plugin = await this.ready();
    if (this.platform !== 'web' || !plugin.resumeCheckout) return null;
    const result = parseResumeCheckoutResult(await this.value(plugin.resumeCheckout()));
    if (result?.purchase) this.accept(result.purchase.customerInfo);
    return result;
  }

  /**
   * Cihazdaki bütün geçerli işlemleri (Apple `Transaction.currentEntitlements`, Google
   * `queryPurchasesAsync`) Monaryo'ya gönderir ve güncel `CustomerInfo`'yu döndürür. Test Store açıkken
   * ve web'de işlemler sunucuda olduğundan `CustomerInfo` sunucudan zorla yenilenir.
   *
   * `options.syncWithAppStore` (yalnız iOS, varsayılan `false`) verilirse önce `AppStore.sync()` çağrılır; kullanıcıdan
   * App Store parolası istenebilir ve ekranı kapatırsa `purchase_cancelled` fırlatılır. Android'de ve web'de yok sayılır.
   */
  async restorePurchases(options?: RestorePurchasesOptions): Promise<CustomerInfo> {
    const { syncWithAppStore } = validateRestoreOptions(options);
    const plugin = await this.ready();
    const info = parseCustomerInfo(await this.value(plugin.restorePurchases({ syncWithAppStore })));
    this.accept(info);
    return info;
  }

  /**
   * Cihazdaki işlemleri kullanıcıya arayüz göstermeden Monaryo ile eşitler; uygulama açılışında ya da
   * giriş sonrasında arka planda çağrılmak içindir. StoreKit 2 ve Play Billing'de geri yükleme zaten
   * sessizdir; web'de sunucudan taze `CustomerInfo` alınır.
   */
  async syncPurchases(): Promise<CustomerInfo> {
    const plugin = await this.ready();
    const info = parseCustomerInfo(await this.value(plugin.syncPurchases()));
    this.accept(info);
    return info;
  }

  /**
   * Android: Play'in işlemle ilgili uygulama içi iletilerini gösterir (ör. aboneliğin ödemesi reddedildiğinde ödeme
   * yöntemini düzeltme şeridi). Gösterilecek ileti yoksa hiçbir şey olmaz; kullanıcı ödemeyi düzeltirse abonelikler
   * yeniden bildirilir ve `CustomerInfo` dinleyicisi tetiklenir. Ana ekran öne geldiğinde çağırın; Play aynı iletiyi
   * günde en çok bir kez gösterir. Test Store ve Amazon kipinde bir şey yapmaz.
   *
   * iOS: `deferStoreMessages` ile bekletilen App Store iletilerini (ödeme sorunu, fiyat artışı onayı, win-back)
   * gösterir; bekleyen ileti yoksa bir şey yapmadan çözülür. Web'de karşılığı yoktur.
   *
   * @throws {MonaryoError} etkin Activity ya da pencere yoksa `presentation_unavailable`.
   */
  async showInAppMessages(): Promise<void> {
    const plugin = await this.ready();
    try {
      await plugin.showInAppMessages();
    } catch (error) {
      throw fromNativeError(error);
    }
  }

  /**
   * iOS (16+): App Store iletilerini kendiliğinden göstermek yerine `showInAppMessages` çağrılana kadar bekletir.
   * Çağrılmazsa StoreKit iletileri uygulama öne gelince kendisi gösterir; iletinin uygunsuz bir anda (oyun, ilk kurulum)
   * açılmasını önlemek için `configure` sonrasında bir kez çağırın. Android'de ve web'de bir şey yapmadan çözülür.
   */
  async deferStoreMessages(): Promise<void> {
    const plugin = await this.ready();
    try {
      await plugin.deferStoreMessages();
    } catch (error) {
      throw fromNativeError(error);
    }
  }

  /**
   * `onPurchaseIntent` dinleyicisinin ertelediği (`'defer'`) App Store satın almasını başlatır, Monaryo'da doğrular ve
   * tamamlar; App Store'un seçtirdiği win-back teklifi varsa uygulanır. Yalnız iOS'ta kullanılır. Ertelenen satın alma
   * başarıyla tamamlanana kadar yerel katmanda tutulur; uygulama yeniden başlatılırsa kaybolur.
   *
   * @throws {MonaryoError} iOS dışında `unsupported_platform`; bu ürün için ertelenmiş satın alma yoksa
   *   `product_not_available`; başka satın alma sürüyorsa `purchase_in_progress`; gözlemci kipinde
   *   `observer_mode_enabled`; ayrıca `purchasePackage` hataları.
   */
  async purchaseIntent(productIdentifier: string): Promise<PurchaseResult> {
    const id = validatePurchaseIntentProduct(productIdentifier);
    if (this.platform !== 'ios') {
      throw new MonaryoError({
        code: MonaryoErrorCode.UnsupportedPlatform,
        message: "Monaryo: purchaseIntent yalnız iOS'ta kullanılır; App Store'dan başlatılan satın alma başka platformda yoktur.",
      });
    }
    if (this.purchaseInFlight) {
      throw new MonaryoError({ code: MonaryoErrorCode.PurchaseInProgress, message: 'Monaryo: başka bir satın alma sürüyor.' });
    }
    this.purchaseInFlight = true;
    try {
      const plugin = await this.ready();
      const result = parsePurchaseResult(await this.value(plugin.purchaseIntent({ productIdentifier: id })));
      this.accept(result.customerInfo);
      return result;
    } finally {
      this.purchaseInFlight = false;
    }
  }

  // MARK: - Teklifler (sözleşme 3.8)

  /**
   * Konsolda kayıtlı etkin mağaza tekliflerini ve geçerli abonenin uygunluğunu döndürür (`GET /sdk/v1/offers`).
   * Uygunluk aboneye göre değiştiği için önbelleğe alınmaz.
   *
   * @throws {MonaryoError} `productId` boş ya da metin değilse `validation_failed`.
   */
  async getOffers(options?: GetOffersOptions): Promise<StoreOffer[]> {
    const productId = validateOptionalText(options?.productId, 'productId');
    if (options?.productId !== undefined && productId === null) {
      throw new MonaryoError({
        code: MonaryoErrorCode.ValidationFailed,
        message: 'Monaryo: productId boş olmayan bir metin olmalıdır.',
        fields: { productId: 'invalid_value' },
      });
    }
    const plugin = await this.ready();
    return parseOffers(await this.value(plugin.getOffers({ productId })));
  }

  /**
   * Teklif kodu kullanım ekranını açar. iOS'ta App Store kod kullanım ekranı (`AppStore.presentOfferCodeRedeemSheet`)
   * gösterilir; kullanılan kod `Transaction.updates` üzerinden Monaryo'ya bildirilir. Android'de teklifin
   * `redemptionUrl` adresi (yoksa `https://play.google.com/redeem?code=<kod>`) Play'de, web'de yeni sekmede açılır.
   *
   * @throws {MonaryoError} teklif `offer_code` değilse `validation_failed`; Android/web'de teklif verilmezse
   *   `validation_failed`; abone uygun değilse ya da kod yoksa `offer_not_eligible`; ekran açılamazsa
   *   `presentation_unavailable`.
   */
  async presentOfferCodeRedemption(options?: PresentOfferCodeRedemptionOptions): Promise<void> {
    const offer = options?.offer === undefined || options.offer === null ? undefined : offerReference(options.offer);
    if (offer && offer.kind !== 'offer_code') {
      throw new MonaryoError({
        code: MonaryoErrorCode.ValidationFailed,
        message: 'Monaryo: yalnız offer_code türündeki teklifler kod kullanım ekranıyla kullanılabilir.',
        fields: { kind: 'offer_code_required' },
      });
    }
    if (!offer && this.platform !== 'ios') {
      throw new MonaryoError({
        code: MonaryoErrorCode.ValidationFailed,
        message: `Monaryo: ${this.platform} platformunda presentOfferCodeRedemption bir offer_code teklifi ister.`,
        fields: { offer: 'required' },
      });
    }
    const plugin = await this.ready();
    try {
      await plugin.presentOfferCodeRedemption(offer ? { offer } : {});
    } catch (error) {
      throw fromNativeError(error);
    }
  }

  // MARK: - Hazır ekranlar

  /**
   * Paywall metinlerindeki özel değişkenlerin (`{{custom.ad}}`) değerlerini belirler; önceki değerlerin yerine geçer.
   * Paywall'u göstermeden önce çağırın ve bitmesini bekleyin. Değerler düz metin olarak yazılır (en çok 200 karakter),
   * yalnız bellekte tutulur, sunucuya gönderilmez ve `logOut` ile silinir. Adı biçime uymayan
   * (`^[a-z][A-Za-z0-9_]{0,31}$`) ya da boş değer yok sayılır; yerine belgedeki varsayılan metin kullanılır.
   *
   * @throws {MonaryoError} değişkenler nesne değilse `validation_failed`; web'de kurulu `@monaryo/sdk` özel değişkenleri
   *   desteklemiyorsa (1.4.0 öncesi) `unsupported_platform`; ayrıca `not_configured`.
   */
  async setPaywallVariables(variables: PaywallVariables): Promise<void> {
    const values = paywallVariables(variables);
    const plugin = await this.ready();
    try {
      await plugin.setPaywallVariables({ variablesJson: JSON.stringify(values) });
    } catch (error) {
      throw fromNativeError(error);
    }
  }

  /**
   * Teklifin paywall'unu tam ekran modal olarak gösterir: iOS'ta MonaryoSwift `PaywallViewController`, Android'de
   * `Monaryo.presentPaywall`, web'de `@monaryo/sdk` `renderPaywall` bir kaplama (overlay) içinde. Satın alma, geri
   * yükleme ya da kapatmada ekran kapanır ve sonuç döner; çizim hatasında `result: 'error'`.
   *
   * Web'de CTA, web fiyatı olan paketi sağlayıcının ödeme sayfasında satın alır (bkz. `purchasePackage`). Teklifte web
   * fiyatı olan paket yoksa CTA'ya basılınca kaplama kapanır ve `result: 'error'` (`store_not_available`) döner.
   */
  async presentPaywall(options?: PresentPaywallOptions): Promise<PaywallResult> {
    const offeringId = validateOptionalText(options?.offeringId, 'offeringId');
    const placement = validatePlacement(options?.placement, 'presentPaywall');
    const plugin = await this.ready();
    return this.acceptPresentation(parsePresentationResult(await this.value(plugin.presentPaywall({ offeringId, placement, ...(this.platform === 'web' && options?.web ? { web: options.web } : {}) }))));
  }

  /**
   * Yayındaki karşılama akışını indirir (sözleşme 3.13.1): iOS'ta MonaryoSwift, Android'de `Monaryo.getFlow`, web'de
   * `@monaryo/sdk` `getFlow`. Önbelleğe alınmaz; akışı kendi ekranınızda çizmek ya da göstermeden önce yayında olduğunu
   * denetlemek için kullanılır. Hazır gösterim için `presentFlow` kullanın.
   *
   * @throws {MonaryoError} akış yayında değilse `flow_not_found`, ağ yoksa `network_error`, kimlik geçersizse
   *   `validation_failed`; yapılandırma hatalarında `not_configured`.
   */
  async getFlow(flowId: string): Promise<MonaryoFlow> {
    const id = validateFlowId(flowId);
    const plugin = await this.ready();
    return parseFlow(await this.value(plugin.getFlow({ flowId: id })));
  }

  /**
   * Konsolda yayınlanan karşılama akışını indirir ve tam ekran gösterir (sözleşme 7.4): iOS'ta MonaryoSwift
   * `presentFlow`, Android'de `Monaryo.presentFlow`, web'de `@monaryo/sdk` `presentFlow`. Akış kapanınca `completed`
   * ya da `dismissed` (`answers` ve `lastScreenId` ile) döner; akış indirilemez ya da açılamazsa `status: 'error'`
   * (ör. `flow_not_found`) — uygulama kendi ilk ekranıyla sürmelidir. Yanıtları ve akış olaylarını alttaki SDK gönderir.
   */
  async presentFlow(flowId: string, options?: PresentFlowOptions): Promise<FlowResult> {
    const id = validateFlowId(flowId);
    const onRequestNotifications = validateFlowNotifications(options);
    const plugin = await this.ready();
    // Web'de geri çağrı doğrudan `@monaryo/sdk`'ya verilir; iOS/Android'de istek olayla gelir, yanıt köprüyle döner.
    const web = this.platform === 'web';
    let subscription: Promise<PluginListenerHandle> | null = null;
    if (onRequestNotifications && !web) {
      subscription = plugin.addListener(FLOW_NOTIFICATIONS_EVENT, (event) => {
        const requestId = event?.value;
        // Geri çağrının hatası akışı durdurmaz: izin verilmemiş sayılır.
        Promise.resolve()
          .then(onRequestNotifications)
          .then(
            (granted) => granted === true,
            (error: unknown) => {
              console.error('[Monaryo] onRequestNotifications hata fırlattı.', error);
              return false;
            },
          )
          .then((granted) => plugin.resolveFlowNotifications({ requestId, granted }))
          .catch((error: unknown) => console.error('[Monaryo] Bildirim izni sonucu akışa iletilemedi.', error));
      });
      try {
        await subscription;
      } catch (error) {
        throw fromNativeError(error);
      }
    }
    try {
      return parseFlowResult(
        await this.value(
          plugin.presentFlow({
            flowId: id,
            handlesNotifications: onRequestNotifications !== null,
            ...(web && onRequestNotifications ? { onRequestNotifications } : {}),
          }),
        ),
      );
    } finally {
      if (subscription) {
        subscription.then((handle) => handle.remove()).catch((error: unknown) => console.error('[Monaryo] Akış olay dinleyicisi kaldırılamadı.', error));
      }
    }
  }

  /**
   * Hazır abonelik yönetim ekranını (Customer Center) modal olarak gösterir: etkin abonelikler ve haklar, aboneliği
   * yönet, satın alımları geri yükle, iade iste (yalnız iOS) ve destekle iletişim. Kullanıcı kapattığında ekran
   * açıkken geri yükleme yapıldıysa `restored`, aksi halde `cancelled` döner. Web'de `@monaryo/sdk`
   * `renderCustomerCenter` bir kaplama içinde çizilir.
   */
  async presentCustomerCenter(options?: PresentCustomerCenterOptions): Promise<PresentationResult> {
    const supportEmail = validateOptionalText(options?.supportEmail, 'supportEmail');
    const supportUrl = validateOptionalText(options?.supportUrl, 'supportUrl');
    if (supportUrl !== null && !/^https:\/\/\S+$/i.test(supportUrl)) {
      throw new MonaryoError({
        code: MonaryoErrorCode.ValidationFailed,
        message: 'Monaryo: supportUrl https:// ile başlayan bir adres olmalıdır.',
        fields: { supportUrl: 'invalid_value' },
      });
    }
    const locale = validateOptionalText(options?.locale, 'locale');
    const plugin = await this.ready();
    return this.acceptPresentation(
      parsePresentationResult(
        await this.value(
          plugin.presentCustomerCenter({
            supportEmail,
            supportUrl,
            locale,
            ...(this.platform === 'web' && options?.getWebManagementUrl ? { getWebManagementUrl: options.getWebManagementUrl } : {}),
          }),
        ),
      ),
    );
  }

  // MARK: - Kimlik

  /** Geçerli kullanıcı kimliği (anonimse `$anon:<uuid>`). */
  async getAppUserId(): Promise<string> {
    const plugin = await this.ready();
    return this.value(plugin.getAppUserId());
  }

  /** Geçerli kullanıcı anonim mi? */
  async isAnonymous(): Promise<boolean> {
    const plugin = await this.ready();
    return this.value(plugin.isAnonymous());
  }

  /** Geçerli (genellikle anonim) kimliği verilen kimliğe bağlar (`/identify`); anonim satın almalar taşınır. */
  async logIn(appUserId: string): Promise<LogInResult> {
    const id = validateAppUserId(appUserId);
    const plugin = await this.ready();
    const result = parseLogInResult(await this.value(plugin.logIn({ appUserId: id })));
    this.accept(result.customerInfo);
    return result;
  }

  /** Yeni bir anonim kimliğe geçer ve onun `CustomerInfo`'sunu döndürür; önceki kullanıcının önbelleği silinir. */
  async logOut(): Promise<CustomerInfo> {
    const plugin = await this.ready();
    const info = parseCustomerInfo(await this.value(plugin.logOut()));
    this.accept(info);
    return info;
  }

  // MARK: - Web satın alması (sözleşme 3.16)

  /**
   * Satın alma bağlantısında kimliksiz ödeyen alıcının hakkını geçerli kullanıcıya bağlar. Kod tek kullanımlıktır; aynı
   * kullanıcıyla yeniden çağırmak zararsızdır.
   *
   * @param codeOrUrl Alıcının ödeme sonuç sayfasında gördüğü kod ya da o sayfadaki düğmenin uygulamayı açtığı adres
   *   (`monaryo_code` parametresini taşır). Büyük küçük harf, boşluk ve tire fark etmez.
   * @throws {MonaryoError} Kod yoksa `validation_failed`; sunucudan `redemption_code_invalid`, `redemption_code_expired`,
   *   `redemption_code_used` ya da `rate_limited`.
   */
  async redeemWebPurchase(codeOrUrl: string): Promise<CustomerInfo> {
    if (typeof codeOrUrl !== 'string' || codeOrUrl.trim() === '') {
      throw new MonaryoError({ code: MonaryoErrorCode.ValidationFailed, message: 'Monaryo: kullanma kodu bulunamadı.', fields: { code: 'required' } });
    }
    const plugin = await this.ready();
    const info = parseCustomerInfo(await this.value(plugin.redeemWebPurchase({ codeOrUrl })));
    this.accept(info);
    return info;
  }

  // MARK: - Uygulamadan web ödemesi (sözleşme 3.11.7)

  /**
   * Paketin bu cihazda uygulamadan web ödemesiyle satılabileceğini söyler: paketin web ürünü var, konsolda uygulamadan
   * web ödemesi açık ve mağaza ülkesi seçilen ülkeler arasında. "Web ile satın al" düğmesini yalnız `true` iken gösterin.
   */
  async isWebPurchaseAvailable(pkg: Package): Promise<boolean> {
    const plugin = await this.ready();
    return this.value(plugin.isWebPurchaseAvailable({ offeringIdentifier: pkg.offeringIdentifier, packageIdentifier: pkg.identifier }));
  }

  /**
   * Paketi mağaza yerine ödeme sağlayıcınızın sayfasında satar; mağaza komisyonu ödenmez. Sayfa uygulama içinde açılır
   * (iOS'ta Safari görünümü, Android'de Custom Tab); ödeme tamamlanınca güncel `CustomerInfo` döner. Kullanıcı ödemeden
   * kapatırsa `purchase_cancelled`. Hangi ülkelerde sunulacağını konsolda siz seçersiniz.
   *
   * `couponCode` (1.5.0) konsolda tanımlı kupon kodudur; boşluklar kırpılır, boşsa gönderilmez. Uygulanamayan kupon ödeme
   * sayfasını açmaz ve `coupon_…` kodlu `MonaryoError` (ör. `coupon_invalid`, `coupon_expired`) döner. Web'de istek
   * `@monaryo/sdk` web ödemesiyle yapılır.
   */
  async purchaseOnWeb(pkg: Package, couponCode?: string): Promise<CustomerInfo> {
    const plugin = await this.ready();
    const info = parseCustomerInfo(
      await this.value(
        plugin.purchaseOnWeb({ offeringIdentifier: pkg.offeringIdentifier, packageIdentifier: pkg.identifier, couponCode: couponCode ?? null }),
      ),
    );
    this.accept(info);
    return info;
  }

  // MARK: - Oyun cüzdanı (sözleşme 3.10)

  /**
   * Geçerli kullanıcının sanal para bakiyelerini sunucudan okur. Eski bakiye yanıltıcı olacağından önbelleğe alınmaz.
   * Satın almadan sonra bakiyeyi yenilemek için satın alma sonucunda ya da `CustomerInfo` dinleyicisinde yeniden çağırın.
   */
  async getWallet(): Promise<Wallet> {
    const plugin = await this.ready();
    return parseWallet(await this.value(plugin.getWallet()));
  }

  /** Cüzdan hareketlerini yeniden eskiye sayfalar; sonraki sayfa için `nextCursor` değerini `cursor` olarak verin. */
  async getWalletTransactions(options?: WalletTransactionsOptions): Promise<WalletTransactionPage> {
    const queryJson = JSON.stringify(validateWalletQuery(options));
    const plugin = await this.ready();
    return parseWalletTransactionPage(await this.value(plugin.getWalletTransactions({ queryJson })));
  }

  /**
   * Geçerli kullanıcının cüzdanından harcar. `Idempotency-Key` çağrı başına bir kez üretilir ve otomatik yeniden
   * denemelerde aynı kalır. Harcama çevrimdışı kuyruğa alınmaz, yerel bakiye tahmin edilmez. Sonuç belirsiz kalırsa
   * (ağ hatası, 5xx) aynı girdiyi `error.idempotencyKey` ile, kimlik değişmeden yeniden gönderin.
   *
   * @throws {MonaryoError} `insufficient_balance`, `client_spend_disabled`, `currency_not_found`,
   *   `idempotency_key_reused`; geçersiz girdide istek gönderilmeden `validation_failed`.
   */
  async spendCurrency(options: SpendCurrencyOptions): Promise<WalletOperation> {
    const request = validateSpend(options);
    const plugin = await this.ready();
    try {
      return parseWalletOperation(await this.value(plugin.spendCurrency({ requestJson: JSON.stringify(request) })));
    } catch (error) {
      const failure = fromNativeError(error);
      failure.idempotencyKey = request.idempotencyKey;
      throw failure;
    }
  }

  // MARK: - Öznitelikler (sözleşme bölüm 3.5)

  /**
   * Geçerli kimliğin (anonim olabilir) özniteliklerini yazar. `null` değer özniteliği siler.
   * Rezerve olmayan `$` anahtarları (`$ip` dahil), desen dışı anahtarlar, 500 karakteri aşan değerler ve
   * 50'den fazla anahtar istek gönderilmeden `validation_failed` ile reddedilir.
   */
  async setAttributes(attributes: SubscriberAttributes): Promise<SetAttributesResult> {
    const validated = validateAttributes(attributes);
    const plugin = await this.ready();
    return parseSetAttributesResult(await this.value(plugin.setAttributes({ attributesJson: JSON.stringify(validated) })));
  }

  /** `$email` özniteliğini yazar; `null` siler. */
  setEmail(email: string | null): Promise<SetAttributesResult> {
    return this.setAttributes({ $email: email });
  }

  /** `$displayName` özniteliğini yazar; `null` siler. */
  setDisplayName(displayName: string | null): Promise<SetAttributesResult> {
    return this.setAttributes({ $displayName: displayName });
  }

  /** `$phoneNumber` özniteliğini yazar (`+` ve 7–15 rakam); `null` siler. */
  setPhoneNumber(phoneNumber: string | null): Promise<SetAttributesResult> {
    return this.setAttributes({ $phoneNumber: phoneNumber });
  }

  /** Push jetonunu yazar: iOS'ta APNs (`$apnsTokens`, onaltılık), Android'de FCM (`$fcmTokens`); `null` siler. */
  setPushToken(token: string | null): Promise<SetAttributesResult> {
    return this.platformAttribute({ ios: '$apnsTokens', android: '$fcmTokens' }, token);
  }

  /** Reklam kimliğini yazar: iOS'ta IDFA (`$idfa`), Android'de GAID (`$gpsAdId`); `null` siler. */
  setAdvertisingId(advertisingId: string | null): Promise<SetAttributesResult> {
    return this.platformAttribute({ ios: '$idfa', android: '$gpsAdId' }, advertisingId);
  }

  /** App Tracking Transparency izin durumunu (`$attConsentStatus`) yazar. Yalnız iOS'ta anlamlıdır. */
  async setAttConsentStatus(status: AttConsentStatus): Promise<SetAttributesResult> {
    if (this.platform !== 'ios') {
      throw new MonaryoError({ code: MonaryoErrorCode.UnsupportedPlatform, message: 'Monaryo: setAttConsentStatus yalnız iOS için geçerlidir.' });
    }
    if (!ATT_STATUSES.has(status)) {
      throw new MonaryoError({
        code: MonaryoErrorCode.ValidationFailed,
        message: 'Monaryo: geçersiz ATT durumu.',
        fields: { $attConsentStatus: 'invalid_value' },
      });
    }
    return this.setAttributes({ $attConsentStatus: status });
  }

  /**
   * AdServices jetonunu alıp Monaryo'ya gönderir; sunucu indirmenin Apple Ads kaydını okuyup abonenin `$appleAds…`
   * özniteliklerine yazar (sözleşme 3.15). SDK bunu kendiliğinden yapmaz: gizlilik bildiriminize uygun bir anda,
   * kullanıcı başına bir kez çağırın. ATT izni gerekmez. Sonuç birkaç saniye ile 24 saat arasında oluşur ve uygulamaya
   * dönmez; sonucu bilinen kullanıcıda yeniden çağırmak zararsızdır.
   * @throws {MonaryoError} iOS dışında `unsupported_platform`; jeton alınamazsa `apple_ads_unavailable` (sonra yeniden
   *   deneyin).
   */
  async collectAppleAdsAttribution(): Promise<AppleAdsAttributionStatus> {
    if (this.platform !== 'ios') {
      throw new MonaryoError({ code: MonaryoErrorCode.UnsupportedPlatform, message: 'Monaryo: collectAppleAdsAttribution yalnız iOS için geçerlidir.' });
    }
    const plugin = await this.ready();
    return parseAppleAdsStatus(await this.value(plugin.collectAppleAdsAttribution()));
  }

  // MARK: - İç işleyiş

  private async ready(): Promise<MonaryoNativePlugin> {
    if (!this.configuration) {
      throw new MonaryoError({ code: MonaryoErrorCode.NotConfigured, message: 'Monaryo: önce Monaryo.configure({ apiKey }) çağrılmalıdır.' });
    }
    await this.configuration;
    return this.plugin;
  }

  /** Köprü çağrısını bekler, `{ value }` sarmalını açar ve hatayı tek tip `MonaryoError`'a çevirir. */
  private async value<T>(call: Promise<NativeValue<T>>): Promise<T> {
    let result: NativeValue<T>;
    try {
      result = await call;
    } catch (error) {
      throw fromNativeError(error);
    }
    if (typeof result !== 'object' || result === null || !('value' in result)) {
      throw new MonaryoError({ code: MonaryoErrorCode.UnexpectedResponse, message: 'Monaryo: yerel eklenti beklenmeyen bir yanıt döndürdü.' });
    }
    return result.value;
  }

  /** Sunum sonucundaki abone bilgisini dinleyicilere iletir. */
  private acceptPresentation(result: PresentationResult): PresentationResult {
    if (result.customerInfo) this.accept(result.customerInfo);
    return result;
  }

  private subscribeToNativeUpdates(): void {
    if (this.nativeSubscription) return;
    const subscription = this.plugin.addListener(CUSTOMER_INFO_EVENT, (event) => {
      try {
        this.accept(parseCustomerInfo(event?.value));
      } catch (error) {
        console.error('[Monaryo] Yerel CustomerInfo bildirimi çözülemedi.', error);
      }
    });
    this.nativeSubscription = subscription;
    subscription.catch((error: unknown) => {
      // Dinleyici kurulamazsa sonraki configure yeniden denesin; hata geliştiriciye görünür kalır.
      if (this.nativeSubscription === subscription) this.nativeSubscription = null;
      console.error('[Monaryo] CustomerInfo olay dinleyicisi kurulamadı.', error);
    });
  }

  private subscribeToPurchaseIntents(): void {
    if (this.purchaseIntentSubscription) return;
    const plugin = this.plugin;
    const subscription = plugin.addListener(PURCHASE_INTENT_EVENT, (event) => {
      let parsed: ReturnType<typeof parsePurchaseIntentEvent>;
      try {
        parsed = parsePurchaseIntentEvent(event?.value);
      } catch (error) {
        console.error('[Monaryo] Yerel satın alma niyeti bildirimi çözülemedi.', error);
        return;
      }
      const { requestId, intent } = parsed;
      const listener = this.purchaseIntentListener;
      // Dinleyici yoksa, hata fırlatırsa ya da geçersiz değer döndürürse yerel varsayılan uygulanır: hemen satın al.
      Promise.resolve()
        .then((): PurchaseIntentDecision | Promise<PurchaseIntentDecision> => (listener ? listener(intent) : 'purchaseNow'))
        .then(
          (decision): PurchaseIntentDecision => {
            if (decision === 'purchaseNow' || decision === 'defer') return decision;
            console.error("[Monaryo] onPurchaseIntent 'purchaseNow' ya da 'defer' döndürmelidir; 'purchaseNow' sayıldı.");
            return 'purchaseNow';
          },
          (error: unknown): PurchaseIntentDecision => {
            console.error("[Monaryo] onPurchaseIntent hata fırlattı; 'purchaseNow' sayıldı.", error);
            return 'purchaseNow';
          },
        )
        .then((decision) => plugin.resolvePurchaseIntent({ requestId, decision }))
        .catch((error: unknown) => console.error("[Monaryo] Satın alma niyeti kararı yerel SDK'ya iletilemedi.", error));
    });
    this.purchaseIntentSubscription = subscription;
    subscription.catch((error: unknown) => {
      // Dinleyici kurulamazsa sonraki configure yeniden denesin; hata geliştiriciye görünür kalır.
      if (this.purchaseIntentSubscription === subscription) this.purchaseIntentSubscription = null;
      console.error('[Monaryo] Satın alma niyeti olay dinleyicisi kurulamadı.', error);
    });
  }

  private accept(info: CustomerInfo): void {
    const previous = this.latestCustomerInfo;
    this.latestCustomerInfo = info;
    if (previous && hasSameContent(previous, info)) return;
    for (const listener of [...this.listeners]) this.invoke(listener, info);
  }

  private invoke(listener: CustomerInfoUpdateListener, info: CustomerInfo): void {
    try {
      listener(info);
    } catch (error) {
      // Bir dinleyicinin hatası diğerlerini ve SDK akışını bozmamalı; geliştiriciye görünür kalır.
      console.error('[Monaryo] CustomerInfo dinleyicisi hata fırlattı.', error);
    }
  }

  private platformAttribute(keys: { ios: string; android: string }, value: string | null): Promise<SetAttributesResult> {
    const key = this.platform === 'ios' ? keys.ios : this.platform === 'android' ? keys.android : null;
    if (!key) {
      return Promise.reject(
        new MonaryoError({ code: MonaryoErrorCode.UnsupportedPlatform, message: `Monaryo: bu öznitelik ${this.platform} platformunda desteklenmiyor.` }),
      );
    }
    return this.setAttributes({ [key]: value });
  }
}

/** Paketin `getOfferings()` sonucundan geldiğini denetler. */
function assertPackage(pkg: Package, method: string): void {
  if (
    typeof pkg !== 'object' ||
    pkg === null ||
    typeof pkg.identifier !== 'string' ||
    pkg.identifier.length === 0 ||
    typeof pkg.offeringIdentifier !== 'string' ||
    pkg.offeringIdentifier.length === 0
  ) {
    throw new MonaryoError({
      code: MonaryoErrorCode.ProductNotAvailable,
      message: `Monaryo: ${method}, getOfferings() sonucundaki bir paketi ister.`,
    });
  }
}
