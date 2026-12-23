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
  parseSetAttributesResult,
  parseWallet,
  parseWalletOperation,
  parseWalletTransactionPage,
} from './parse';
import type { Spec as NativeMonaryoSpec } from './specs/NativeMonaryoReactNative';
import type {
  AppleAdsAttributionStatus,
  AttConsentStatus,
  ChangeSubscriptionOptions,
  CustomerInfo,
  CustomerCenterOptions,
  CustomerCenterResult,
  CustomerInfoUpdateListener,
  FlowResult,
  MonaryoFlow,
  GetOfferingsOptions,
  LogInResult,
  LogLevel,
  MonaryoConfiguration,
  Offerings,
  Package,
  PaywallResult,
  PaywallVariables,
  PresentationResult,
  PresentFlowOptions,
  PresentPaywallOptions,
  PurchaseIntentDecision,
  PurchaseIntentListener,
  PurchaseOptions,
  PurchaseResult,
  RecordAmazonPurchaseOptions,
  RecordPurchaseOptions,
  RestorePurchasesOptions,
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
  validateAndroidStore,
  validateApiKey,
  validateAppUserId,
  validateAttributes,
  validateBaseUrl,
  validateChangeSubscription,
  validateFlowId,
  validateFlowOptions,
  paywallVariables,
  validateLogLevel,
  validatePlacement,
  validateProductIds,
  validatePurchaseIntentListener,
  validatePurchaseIntentProduct,
  validateRecordAmazonPurchase,
  validateRecordPurchase,
  validateRestoreOptions,
  validateSigningPublicKeys,
  validateSpend,
  validateVerificationMode,
  validateWalletQuery,
} from './validation';

/** Yerel modülü çözen fonksiyon; modül yoksa `null` döner. */
export type NativeModuleResolver = () => NativeMonaryoSpec | null;

const ATT_STATUSES: ReadonlySet<string> = new Set<AttConsentStatus>(['notDetermined', 'restricted', 'denied', 'authorized']);

interface Subscription {
  remove(): void;
}

/**
 * Monaryo React Native istemcisi. Uygulamalar doğrudan bu sınıfı değil, paketin dışa aktardığı
 * `Monaryo` örneğini kullanır; sınıf test ve çoklu ortam senaryoları için dışa açıktır.
 *
 * Tüm ağ, önbellek (5 dk), anonim kimlik, mağaza ve doğrulama işleri yerel SDK'larda
 * (iOS: MonaryoSwift / StoreKit 2, Android: com.monaryo / Play Billing) yapılır. Bu katman girdileri
 * doğrular, yerel hataları tek tip `MonaryoError`'a çevirir ve dinleyicileri yönetir.
 */
export class MonaryoClient {
  private readonly resolveNative: NativeModuleResolver;
  private readonly platform: string;
  private configuration: Promise<void> | null = null;
  private configured = false;
  private nativeSubscription: Subscription | null = null;
  private purchaseIntentSubscription: Subscription | null = null;
  private purchaseIntentListener: PurchaseIntentListener | null = null;
  private latestCustomerInfo: CustomerInfo | null = null;
  private purchaseInFlight = false;
  private presentationInFlight = false;
  private readonly listeners = new Set<CustomerInfoUpdateListener>();
  private readonly configurationListeners = new Set<() => void>();

  constructor(resolveNative: NativeModuleResolver, platform: string) {
    this.resolveNative = resolveNative;
    this.platform = platform;
  }

  // MARK: - Yapılandırma

  /**
   * SDK'yı yapılandırır. Uygulama açılışında bir kez çağrılır; tekrar çağrılırsa önceki yerel örnek kapatılır.
   * Sonucu beklemeden diğer yöntemler çağrılabilir: hepsi yapılandırmanın bitmesini bekler.
   *
   * @throws {MonaryoError} `secret_key_not_allowed`, `invalid_api_key`, `invalid_app_user_id`,
   *   `configuration_error`, `unsupported_platform` ya da `native_module_unavailable`.
   */
  configure(options: MonaryoConfiguration): Promise<void> {
    try {
      if (typeof options !== 'object' || options === null) {
        throw new MonaryoError({ code: MonaryoErrorCode.ConfigurationError, message: 'Monaryo: configure seçenek nesnesi ister.' });
      }
      const apiKey = validateApiKey(options.apiKey);
      const appUserId = options.appUserId === undefined || options.appUserId === null ? null : validateAppUserId(options.appUserId);
      const baseUrl = validateBaseUrl(options.baseUrl);
      const consumables = validateProductIds(options.android?.consumableProductIds);
      const androidStore = validateAndroidStore(options.android?.store);
      const verificationMode = validateVerificationMode(options.entitlementVerification);
      const signingPublicKeys = validateSigningPublicKeys(options.signingPublicKeys);
      if (options.useTestStore !== undefined && typeof options.useTestStore !== 'boolean') {
        throw new MonaryoError({ code: MonaryoErrorCode.ConfigurationError, message: 'Monaryo: useTestStore true ya da false olmalıdır.' });
      }
      const useTestStore = options.useTestStore === true;
      if (options.observerMode !== undefined && typeof options.observerMode !== 'boolean') {
        throw new MonaryoError({ code: MonaryoErrorCode.ConfigurationError, message: 'Monaryo: observerMode true ya da false olmalıdır.' });
      }
      const observerMode = options.observerMode === true;
      if (useTestStore && observerMode) {
        throw new MonaryoError({ code: MonaryoErrorCode.ConfigurationError, message: 'Monaryo: observerMode ve useTestStore birlikte kullanılamaz.' });
      }
      // Verilmezse `null` iletilir: varsayılanı doğrulama kipine göre yerel SDK seçer.
      const offlinePurchaseAccess = options.offlinePurchaseAccess ?? null;
      if (offlinePurchaseAccess !== null && typeof offlinePurchaseAccess !== 'boolean') {
        throw new MonaryoError({ code: MonaryoErrorCode.ConfigurationError, message: 'Monaryo: offlinePurchaseAccess true ya da false olmalıdır.' });
      }
      const onPurchaseIntent = validatePurchaseIntentListener(options.onPurchaseIntent);
      const native = this.requireNative();

      this.subscribeToNativeUpdates(native);
      // Olay, yerel yapılandırmadan önce dinlenir: App Store'dan başlatılan satın alma açılışta hemen gelebilir.
      this.purchaseIntentListener = onPurchaseIntent;
      if (onPurchaseIntent) this.subscribeToPurchaseIntents(native);
      this.configured = false;
      this.latestCustomerInfo = null;
      const pending = native
        .configure(
          apiKey,
          appUserId,
          baseUrl,
          consumables,
          verificationMode,
          signingPublicKeys,
          useTestStore,
          observerMode,
          androidStore,
          onPurchaseIntent !== null,
          offlinePurchaseAccess,
        )
        .then(() => {
          if (this.configuration === pending) {
            this.configured = true;
            this.notifyConfigured();
          }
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

  /**
   * Yerel SDK'nın sistem günlüğüne (iOS `os.Logger`, alt sistem `com.monaryo.sdk`; Android Logcat, `Monaryo` etiketi)
   * yazacağı en ayrıntılı düzeyi ayarlar; varsayılan `warn`. `configure` çağrısından önce de kullanılabilir. Günlük
   * iletileri API anahtarı, jeton, kullanıcı kimliği ya da e-posta içermez.
   *
   * @throws {MonaryoError} geçersiz düzeyde `validation_failed`; ayrıca `unsupported_platform` ve `native_module_unavailable`.
   */
  async setLogLevel(level: LogLevel): Promise<void> {
    const validated = validateLogLevel(level);
    const native = this.requireNative();
    await this.call(() => native.setLogLevel(validated));
  }

  // MARK: - Abone bilgisi

  /**
   * Abonenin haklarını döndürür. Yerel SDK son başarılı yanıtı 5 dakika önbellekte tutar; ağ yoksa
   * önbellekteki değer döner.
   */
  async getCustomerInfo(options?: { forceRefresh?: boolean }): Promise<CustomerInfo> {
    const native = await this.ready();
    const info = parseCustomerInfo(await this.call(() => native.getCustomerInfo(options?.forceRefresh === true)));
    this.accept(info);
    return info;
  }

  /** Bilinen son `CustomerInfo` (ağa çıkmadan); henüz yoksa `null`. */
  getCachedCustomerInfo(): CustomerInfo | null {
    return this.latestCustomerInfo;
  }

  /**
   * `CustomerInfo` her değiştiğinde çağrılacak dinleyiciyi ekler. Bilinen son değer varsa dinleyici
   * hemen (bir sonraki mikro görevde) bu değerle çağrılır.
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
   * `placement` verilirse `current`, konsolda o yerleşime atanmış tekliftir.
   */
  async getOfferings(options?: GetOfferingsOptions): Promise<Offerings> {
    const placement = validatePlacement(options?.placement, 'getOfferings');
    const native = await this.ready();
    return parseOfferings(await this.call(() => native.getOfferings(placement)));
  }

  /**
   * Paketi satın alır. Akış: mağaza satın alması → Monaryo doğrulaması (`POST /sdk/v1/purchases`) →
   * işlemin tamamlanması (Apple `Transaction.finish()` yalnız Monaryo 200 döndükten sonra).
   *
   * Paket yalnız `getOfferings()` sonucundan gelmelidir; yerel taraf paketi teklif ve paket kimliğiyle
   * kendi listesinden yeniden bulur, JS'ten ürün kimliği ya da fiyat kabul edilmez.
   *
   * `options.offer` verilirse paket o teklifle satın alınır (sözleşme 3.8): iOS'ta Apple `promotional` (imzayı
   * SDK sunucudan alır) ve `win_back` (iOS 18+), Android'de Google `developer_offer`. Test Store kipinde
   * paket `POST /sdk/v1/test-store/purchases` ile satın alınır (teklif desteklenmez).
   *
   * Satın almanın sonucunu (`purchase_completed`, `purchase_cancelled`, `purchase_pending`, `purchase_failed`; sözleşme
   * 3.6.1) yerel SDK kendisi raporlar; uygulamanın ayrıca olay göndermesi gerekmez.
   *
   * @throws {MonaryoError} kullanıcı iptal ederse `purchase_cancelled` (`error.userCancelled === true`),
   *   ödeme onay bekliyorsa `payment_pending`, başka satın alma sürüyorsa `purchase_in_progress`; teklif bu
   *   platformda kullanılamıyorsa `offer_not_supported`, abone uygun değilse `offer_not_eligible`, teklif
   *   bulunamazsa `offer_not_found`. Mağaza kaynaklı hatalarda neden `error.failureReason`
   *   (`PurchaseFailureReason`), mağazanın ham kodu `error.storeCode` alanındadır (sözleşme 7.5).
   */
  async purchasePackage(pkg: Package, options?: PurchaseOptions): Promise<PurchaseResult> {
    assertPackage(pkg, 'purchasePackage');
    const offer = options?.offer ?? null;
    const offerJson = offer === null ? null : serializeOffer(offer);
    return this.purchase((native) => native.purchasePackage(pkg.offeringIdentifier, pkg.identifier, offerJson));
  }

  /**
   * Etkin aboneliği başka bir plana geçirir (yükseltme/düşürme). Android'de eski satın alma cihazda otomatik bulunur ve
   * `replacementMode` ile Play'e bildirilir; `deferred` değişimde yeni plan dönem sonunda başlar, dönen `customerInfo` o ana
   * dek eski ürünü gösterir. iOS'ta değişimi App Store'daki abonelik grubu yönetir: yükseltme hemen, düşürme dönem sonunda
   * geçerli olur ve seçenekler yok sayılır.
   *
   * @throws {MonaryoError} Android'de değiştirilecek abonelik yoksa `no_active_subscription`; birden fazla abonelik varken
   *   `oldProductId` verilmediyse `validation_failed`; gözlemci kipinde `observer_mode_enabled`; ayrıca `purchasePackage` hataları.
   */
  async changeSubscription(pkg: Package, options?: ChangeSubscriptionOptions): Promise<PurchaseResult> {
    assertPackage(pkg, 'changeSubscription');
    const { replacementMode, oldProductId } = validateChangeSubscription(options);
    return this.purchase((native) => native.changeSubscription(pkg.offeringIdentifier, pkg.identifier, replacementMode, oldProductId));
  }

  /**
   * Gözlemci kipinde uygulamanın kendi satın almasını Monaryo'ya bildirir. İşlemi bitirme/onaylama uygulamada kalır; iOS'ta
   * tüketilebilir ürünü bildirmeden önce bitirmeyin.
   *
   * @throws {MonaryoError} gözlemci kipi kapalıysa `observer_mode_required`; iOS'ta `transactionId`, Android'de
   *   `purchaseToken` yoksa `validation_failed`; işlem cihazda bulunamazsa `transaction_not_found`.
   */
  async recordPurchase(purchase: RecordPurchaseOptions): Promise<CustomerInfo> {
    const request = JSON.stringify(validateRecordPurchase(purchase, this.platform));
    const native = await this.ready();
    const info = parseCustomerInfo(await this.call(() => native.recordPurchase(request)));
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
    const native = await this.ready();
    const info = parseCustomerInfo(await this.call(() => native.recordPurchase(JSON.stringify(request))));
    this.accept(info);
    return info;
  }

  private async purchase(operation: (native: NativeMonaryoSpec) => Promise<string>): Promise<PurchaseResult> {
    if (this.purchaseInFlight) {
      throw new MonaryoError({ code: MonaryoErrorCode.PurchaseInProgress, message: 'Monaryo: başka bir satın alma sürüyor.' });
    }
    this.purchaseInFlight = true;
    try {
      const native = await this.ready();
      const result = parsePurchaseResult(await this.call(() => operation(native)));
      this.accept(result.customerInfo);
      return result;
    } finally {
      this.purchaseInFlight = false;
    }
  }

  /**
   * Uygulamanın etkin tekliflerini ve geçerli kullanıcının uygunluğunu döndürür (`GET /sdk/v1/offers`,
   * sözleşme 3.8). `productId` verilirse yalnız o ürünün teklifleri döner (Google'da temel plan eki olmadan).
   */
  async getOffers(productId?: string | null): Promise<StoreOffer[]> {
    if (productId !== undefined && productId !== null && (typeof productId !== 'string' || productId.trim().length === 0)) {
      throw new MonaryoError({ code: MonaryoErrorCode.ValidationFailed, message: 'Monaryo: getOffers productId boş olmayan bir metin olmalıdır.' });
    }
    const native = await this.ready();
    const id = productId?.trim() ?? null;
    return parseOffers(await this.call(() => native.getOffers(id)));
  }

  /**
   * Teklif kodu kullanım ekranını açar. iOS'ta App Store kod kullanım ekranı (`offer` gerekmez); Android'de
   * Google `offer_code` teklifinin `redemptionUrl` adresi (yoksa Play kod kullanım adresi) açılır, bu yüzden
   * `offer` zorunludur. Kod kullanılınca işlem yerel SDK tarafından Monaryo'ya bildirilir ve dinleyici tetiklenir.
   *
   * @throws {MonaryoError} Android'de teklif verilmezse `validation_failed`; teklif kodu değilse
   *   `offer_not_supported`; abone uygun değilse `offer_not_eligible`; ekran açılamazsa `presentation_unavailable`.
   */
  async presentOfferCodeRedemption(offer?: StoreOffer | null): Promise<void> {
    const offerJson = offer === undefined || offer === null ? null : serializeOffer(offer);
    if (offerJson === null && this.platform === 'android') {
      throw new MonaryoError({
        code: MonaryoErrorCode.ValidationFailed,
        message: "Monaryo: Android'de presentOfferCodeRedemption, getOffers() sonucundaki bir offer_code teklifini ister.",
      });
    }
    const native = await this.ready();
    await this.call(() => native.presentOfferCodeRedemption(offerJson));
  }

  /**
   * Paywall metinlerindeki özel değişkenlerin (`{{custom.ad}}`) değerlerini belirler; önceki değerlerin yerine geçer.
   * Paywall'u göstermeden önce çağırın ve bitmesini bekleyin. Değerler düz metin olarak yazılır (en çok 200 karakter),
   * yalnız bellekte tutulur, sunucuya gönderilmez ve `logOut` ile silinir. Adı biçime uymayan
   * (`^[a-z][A-Za-z0-9_]{0,31}$`) ya da boş değer yok sayılır; yerine belgedeki varsayılan metin kullanılır.
   *
   * @throws {MonaryoError} değişkenler nesne değilse `validation_failed`; ayrıca `not_configured`.
   */
  async setPaywallVariables(variables: PaywallVariables): Promise<void> {
    const values = paywallVariables(variables);
    const native = await this.ready();
    await this.call(() => native.setPaywallVariables(JSON.stringify(values)));
  }

  /**
   * Teklifin yerel paywall'unu tam ekran modal olarak gösterir (iOS `PaywallViewController`, Android
   * `Monaryo.presentPaywall`). Promise ekran kapandığında bir kez çözülür: `purchased` / `restored` (güncel
   * `customerInfo` ile), `cancelled` ya da `error` (ör. teklifte paywall yok: `paywall_unavailable`).
   *
   * @throws {MonaryoError} yalnız yapılandırma hatalarında (`not_configured`, `native_module_unavailable`) ve başka
   *   bir ekran zaten açıksa (`presentation_unavailable`).
   */
  async presentPaywall(options?: PresentPaywallOptions): Promise<PaywallResult> {
    const offeringId = options?.offeringId ?? null;
    if (offeringId !== null && (typeof offeringId !== 'string' || offeringId.length === 0)) {
      throw new MonaryoError({ code: MonaryoErrorCode.ValidationFailed, message: 'Monaryo: presentPaywall offeringId boş olmayan bir metin olmalıdır.' });
    }
    const placement = validatePlacement(options?.placement, 'presentPaywall');
    return this.present((native) => native.presentPaywall(offeringId, placement));
  }

  /**
   * Hazır abonelik yönetim ekranını (Customer Center) modal olarak gösterir: etkin abonelikler, abonelik yönetimi,
   * geri yükleme, iade isteği (yalnız iOS) ve destek iletişimi. Promise ekran kapandığında çözülür: ekran açıkken
   * geri yükleme yapıldıysa `restored`, değilse `cancelled`; gösterilemezse `error`.
   */
  async presentCustomerCenter(options?: CustomerCenterOptions): Promise<CustomerCenterResult> {
    const optionsJson = JSON.stringify(validateCustomerCenterOptions(options));
    return this.present((native) => native.presentCustomerCenter(optionsJson));
  }

  /**
   * Yayındaki karşılama akışını indirir (sözleşme 3.13.1; iOS ve Android `Monaryo.getFlow`). Önbelleğe alınmaz; akışı
   * kendi ekranınızda çizmek ya da göstermeden önce yayında olduğunu denetlemek için kullanılır. Hazır gösterim için
   * `presentFlow` kullanın.
   *
   * @throws {MonaryoError} akış yayında değilse `flow_not_found`, ağ yoksa `network_error`, kimlik geçersizse
   *   `validation_failed`; yapılandırma hatalarında `not_configured`.
   */
  async getFlow(flowId: string): Promise<MonaryoFlow> {
    const id = validateFlowId(flowId);
    const native = await this.ready();
    return parseFlow(await this.call(() => native.getFlow(id)));
  }

  /**
   * Konsolda yayınlanan karşılama akışını indirir ve tam ekran gösterir (sözleşme 7.4; iOS `Monaryo.presentFlow`,
   * Android `Monaryo.presentFlow`). Promise akış kapandığında bir kez çözülür: `completed` ya da `dismissed`
   * (`answers` ve `lastScreenId` ile); akış indirilemez ya da açılamazsa `error` (ör. `flow_not_found`) — uygulama
   * kendi ilk ekranıyla sürmelidir. Yanıtları ve akış olaylarını yerel SDK gönderir.
   *
   * @throws {MonaryoError} geçersiz `flowId` ya da seçeneklerde `validation_failed`; yapılandırma hatalarında
   *   (`not_configured`, `native_module_unavailable`) ve başka bir ekran zaten açıksa (`presentation_unavailable`).
   */
  async presentFlow(flowId: string, options?: PresentFlowOptions): Promise<FlowResult> {
    const id = validateFlowId(flowId);
    const { onRequestNotifications } = validateFlowOptions(options);
    if (this.presentationInFlight) {
      throw new MonaryoError({ code: MonaryoErrorCode.PresentationUnavailable, message: 'Monaryo: başka bir Monaryo ekranı zaten açık.' });
    }
    this.presentationInFlight = true;
    let subscription: Subscription | null = null;
    try {
      const native = await this.ready();
      if (onRequestNotifications) {
        subscription = native.onFlowNotificationsRequested((requestId) => {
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
            .then((granted) => native.resolveFlowNotifications(requestId, granted))
            .catch((error: unknown) => console.error('[Monaryo] Bildirim izni sonucu akışa iletilemedi.', error));
        });
      }
      return parseFlowResult(await this.call(() => native.presentFlow(id, onRequestNotifications !== null)));
    } finally {
      subscription?.remove();
      this.presentationInFlight = false;
    }
  }

  /**
   * Cihazdaki bütün geçerli işlemleri (Apple `Transaction.currentEntitlements`, Google
   * `queryPurchasesAsync`) Monaryo'ya gönderir ve güncel `CustomerInfo`'yu döndürür.
   *
   * `options.syncWithAppStore` (yalnız iOS, varsayılan `false`) verilirse önce `AppStore.sync()` çağrılır; kullanıcıdan
   * App Store parolası istenebilir ve ekranı kapatırsa `purchase_cancelled` fırlatılır. Android'de yok sayılır.
   */
  async restorePurchases(options?: RestorePurchasesOptions): Promise<CustomerInfo> {
    const { syncWithAppStore } = validateRestoreOptions(options);
    const native = await this.ready();
    const info = parseCustomerInfo(await this.call(() => native.restorePurchases(syncWithAppStore)));
    this.accept(info);
    return info;
  }

  /**
   * Cihazdaki işlemleri kullanıcıya arayüz göstermeden Monaryo ile eşitler. StoreKit 2 ve Play Billing'de
   * geri yükleme zaten sessiz olduğundan `restorePurchases` ile aynı yerel akışı kullanır; uygulama
   * açılışında ya da giriş sonrasında arka planda çağrılmak içindir.
   */
  syncPurchases(): Promise<CustomerInfo> {
    return this.restorePurchases();
  }

  /**
   * Android: Play'in işlemle ilgili uygulama içi iletilerini gösterir (ör. aboneliğin ödemesi reddedildiğinde ödeme
   * yöntemini düzeltme şeridi). Gösterilecek ileti yoksa hiçbir şey olmaz; kullanıcı ödemeyi düzeltirse abonelikler
   * yeniden bildirilir ve `CustomerInfo` dinleyicisi tetiklenir. Ana ekran öne geldiğinde çağırın; Play aynı iletiyi
   * günde en çok bir kez gösterir. Test Store ve Amazon kipinde bir şey yapmaz.
   *
   * iOS: `deferStoreMessages` ile bekletilen App Store iletilerini (ödeme sorunu, fiyat artışı onayı, win-back)
   * gösterir; bekleyen ileti yoksa bir şey yapmadan çözülür.
   *
   * @throws {MonaryoError} etkin Activity ya da pencere yoksa `presentation_unavailable`.
   */
  async showInAppMessages(): Promise<void> {
    const native = await this.ready();
    await this.call(() => native.showInAppMessages());
  }

  /**
   * iOS (16+): App Store iletilerini kendiliğinden göstermek yerine `showInAppMessages` çağrılana kadar bekletir.
   * Çağrılmazsa StoreKit iletileri uygulama öne gelince kendisi gösterir; iletinin uygunsuz bir anda (oyun, ilk kurulum)
   * açılmasını önlemek için `configure` sonrasında bir kez çağırın. Android'de bir şey yapmadan çözülür.
   */
  async deferStoreMessages(): Promise<void> {
    const native = await this.ready();
    await this.call(() => native.deferStoreMessages());
  }

  /**
   * `onPurchaseIntent` dinleyicisinin ertelediği (`'defer'`) App Store satın almasını başlatır, Monaryo'da doğrular ve
   * tamamlar; App Store'un seçtirdiği win-back teklifi varsa uygulanır. Yalnız iOS'ta kullanılır. Ertelenen satın alma
   * başarıyla tamamlanana kadar yerel katmanda tutulur; uygulama yeniden başlatılırsa kaybolur.
   *
   * @throws {MonaryoError} iOS dışında `unsupported_platform`; bu ürün için ertelenmiş satın alma yoksa
   *   `product_not_available`; gözlemci kipinde `observer_mode_enabled`; ayrıca `purchasePackage` hataları.
   */
  async purchaseIntent(productIdentifier: string): Promise<PurchaseResult> {
    const id = validatePurchaseIntentProduct(productIdentifier);
    if (this.platform !== 'ios') {
      throw new MonaryoError({
        code: MonaryoErrorCode.UnsupportedPlatform,
        message: "Monaryo: purchaseIntent yalnız iOS'ta kullanılır; App Store'dan başlatılan satın alma başka platformda yoktur.",
      });
    }
    return this.purchase((native) => native.purchaseIntent(id));
  }

  // MARK: - Kimlik

  /** Geçerli kullanıcı kimliği (anonimse `$anon:<uuid>`). */
  async getAppUserId(): Promise<string> {
    const native = await this.ready();
    return this.call(() => native.getAppUserId());
  }

  /** Geçerli kullanıcı anonim mi? */
  async isAnonymous(): Promise<boolean> {
    const native = await this.ready();
    return this.call(() => native.isAnonymous());
  }

  /** Geçerli (genellikle anonim) kimliği verilen kimliğe bağlar (`/identify`); anonim satın almalar taşınır. */
  async logIn(appUserId: string): Promise<LogInResult> {
    const id = validateAppUserId(appUserId);
    const native = await this.ready();
    const result = parseLogInResult(await this.call(() => native.logIn(id)));
    this.accept(result.customerInfo);
    return result;
  }

  /** Yeni bir anonim kimliğe geçer ve onun `CustomerInfo`'sunu döndürür; önceki kullanıcının önbelleği silinir. */
  async logOut(): Promise<CustomerInfo> {
    const native = await this.ready();
    const info = parseCustomerInfo(await this.call(() => native.logOut()));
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
    const native = await this.ready();
    const info = parseCustomerInfo(await this.call(() => native.redeemWebPurchase(codeOrUrl)));
    this.accept(info);
    return info;
  }

  // MARK: - Uygulamadan web ödemesi (sözleşme 3.11.7)

  /**
   * Paketin bu cihazda uygulamadan web ödemesiyle satılabileceğini söyler: paketin web ürünü var, konsolda uygulamadan
   * web ödemesi açık ve mağaza ülkesi seçilen ülkeler arasında. "Web ile satın al" düğmesini yalnız `true` iken gösterin.
   */
  async isWebPurchaseAvailable(pkg: Package): Promise<boolean> {
    const native = await this.ready();
    return this.call(() => native.isWebPurchaseAvailable(pkg.offeringIdentifier, pkg.identifier));
  }

  /**
   * Paketi mağaza yerine ödeme sağlayıcınızın sayfasında satar; mağaza komisyonu ödenmez. Sayfa uygulama içinde açılır
   * (iOS'ta Safari görünümü, Android'de Custom Tab); ödeme tamamlanınca güncel `CustomerInfo` döner. Kullanıcı ödemeden
   * kapatırsa `purchase_cancelled`. Mağaza kuralları ülkeye göre değişir; hangi ülkelerde sunulacağını konsolda siz seçersiniz.
   *
   * `couponCode` (1.5.0) konsolda tanımlı kupon kodudur; yerel SDK boşlukları kırpar, boşsa göndermez. Uygulanamayan kupon
   * ödeme sayfasını açmaz ve `coupon_…` kodlu `MonaryoError` (ör. `coupon_invalid`, `coupon_expired`) döner.
   */
  async purchaseOnWeb(pkg: Package, couponCode?: string): Promise<CustomerInfo> {
    const native = await this.ready();
    const info = parseCustomerInfo(await this.call(() => native.purchaseOnWeb(pkg.offeringIdentifier, pkg.identifier, couponCode ?? null)));
    this.accept(info);
    return info;
  }

  // MARK: - Oyun cüzdanı (sözleşme 3.10)

  /**
   * Geçerli kullanıcının sanal para bakiyelerini sunucudan okur. Eski bakiye yanıltıcı olacağından önbelleğe alınmaz.
   * Satın almadan sonra bakiyeyi yenilemek için satın alma sonucunda ya da `CustomerInfo` dinleyicisinde yeniden çağırın.
   */
  async getWallet(): Promise<Wallet> {
    const native = await this.ready();
    return parseWallet(await this.call(() => native.getWallet()));
  }

  /** Cüzdan hareketlerini yeniden eskiye sayfalar; sonraki sayfa için `nextCursor` değerini `cursor` olarak verin. */
  async getWalletTransactions(options?: WalletTransactionsOptions): Promise<WalletTransactionPage> {
    const queryJson = JSON.stringify(validateWalletQuery(options));
    const native = await this.ready();
    return parseWalletTransactionPage(await this.call(() => native.getWalletTransactions(queryJson)));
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
    const native = await this.ready();
    try {
      return parseWalletOperation(await this.call(() => native.spendCurrency(JSON.stringify(request))));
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
    const native = await this.ready();
    return parseSetAttributesResult(await this.call(() => native.setAttributes(JSON.stringify(validated))));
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
    const native = await this.ready();
    return parseAppleAdsStatus(await this.call(() => native.collectAppleAdsAttribution()));
  }

  // MARK: - Hook'lar için yardımcılar

  /**
   * `configure` her başarıyla tamamlandığında çağrılır (hook'lar yeniden yükleme için kullanır).
   * @returns Dinleyiciyi kaldıran fonksiyon.
   */
  onConfigured(listener: () => void): () => void {
    this.configurationListeners.add(listener);
    return () => {
      this.configurationListeners.delete(listener);
    };
  }

  // MARK: - İç işleyiş

  private requireNative(): NativeMonaryoSpec {
    if (this.platform !== 'ios' && this.platform !== 'android') {
      throw new MonaryoError({
        code: MonaryoErrorCode.UnsupportedPlatform,
        message: `Monaryo: ${this.platform} platformu desteklenmiyor; yalnız iOS ve Android.`,
      });
    }
    const native = this.resolveNative();
    if (!native) {
      throw new MonaryoError({
        code: MonaryoErrorCode.NativeModuleUnavailable,
        message:
          'Monaryo: yerel modül bulunamadı. Expo Go desteklenmez; development build (npx expo run:ios / run:android ya da EAS) kullanın, bare React Native projesinde pod install ve yeniden derleme yapın.',
      });
    }
    return native;
  }

  private async ready(): Promise<NativeMonaryoSpec> {
    if (!this.configuration) {
      throw new MonaryoError({ code: MonaryoErrorCode.NotConfigured, message: 'Monaryo: önce Monaryo.configure({ apiKey }) çağrılmalıdır.' });
    }
    await this.configuration;
    return this.requireNative();
  }

  private async call<T>(operation: () => Promise<T>): Promise<T> {
    try {
      return await operation();
    } catch (error) {
      throw fromNativeError(error);
    }
  }

  /** Hazır ekranı gösterir; aynı anda tek ekran açılabilir. Sonuçtaki `customerInfo` dinleyicilere iletilir. */
  private async present(show: (native: NativeMonaryoSpec) => Promise<string>): Promise<PresentationResult> {
    if (this.presentationInFlight) {
      throw new MonaryoError({ code: MonaryoErrorCode.PresentationUnavailable, message: 'Monaryo: başka bir Monaryo ekranı zaten açık.' });
    }
    this.presentationInFlight = true;
    try {
      const native = await this.ready();
      const result = parsePresentationResult(await this.call(() => show(native)));
      if (result.customerInfo) this.accept(result.customerInfo);
      return result;
    } finally {
      this.presentationInFlight = false;
    }
  }

  private subscribeToNativeUpdates(native: NativeMonaryoSpec): void {
    if (this.nativeSubscription) return;
    this.nativeSubscription = native.onCustomerInfoUpdated((json) => {
      try {
        this.accept(parseCustomerInfo(json));
      } catch (error) {
        console.error('[Monaryo] Yerel CustomerInfo bildirimi çözülemedi.', error);
      }
    });
  }

  private subscribeToPurchaseIntents(native: NativeMonaryoSpec): void {
    if (this.purchaseIntentSubscription) return;
    this.purchaseIntentSubscription = native.onPurchaseIntent((json) => {
      let event: ReturnType<typeof parsePurchaseIntentEvent>;
      try {
        event = parsePurchaseIntentEvent(json);
      } catch (error) {
        console.error('[Monaryo] Yerel satın alma niyeti bildirimi çözülemedi.', error);
        return;
      }
      const { requestId, intent } = event;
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
        .then((decision) => native.resolvePurchaseIntent(requestId, decision))
        .catch((error: unknown) => console.error('[Monaryo] Satın alma niyeti kararı yerel SDK\'ya iletilemedi.', error));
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

  private notifyConfigured(): void {
    for (const listener of [...this.configurationListeners]) {
      try {
        listener();
      } catch (error) {
        console.error('[Monaryo] Yapılandırma dinleyicisi hata fırlattı.', error);
      }
    }
  }

  private platformAttribute(keys: { ios: string; android: string }, value: string | null): Promise<SetAttributesResult> {
    const key = this.platform === 'ios' ? keys.ios : this.platform === 'android' ? keys.android : null;
    if (!key) {
      return Promise.reject(
        new MonaryoError({ code: MonaryoErrorCode.UnsupportedPlatform, message: `Monaryo: ${this.platform} platformu desteklenmiyor.` }),
      );
    }
    return this.setAttributes({ [key]: value });
  }
}

/**
 * Teklifi köprüye JSON olarak verir. Teklif yalnız `getOffers()` sonucundan gelmelidir; uygunluk ve imza
 * sunucuda yeniden denetlendiği için JS'ten gelen alanlar yetki sağlamaz.
 */
function serializeOffer(offer: StoreOffer): string {
  if (
    typeof offer !== 'object' ||
    offer === null ||
    typeof offer.productId !== 'string' ||
    offer.productId.length === 0 ||
    typeof offer.offerIdentifier !== 'string' ||
    offer.offerIdentifier.length === 0 ||
    typeof offer.kind !== 'string' ||
    typeof offer.store !== 'string'
  ) {
    throw new MonaryoError({ code: MonaryoErrorCode.ValidationFailed, message: 'Monaryo: teklif getOffers() sonucundaki bir StoreOffer olmalıdır.' });
  }
  return JSON.stringify({
    store: offer.store,
    kind: offer.kind,
    productId: offer.productId,
    offerIdentifier: offer.offerIdentifier,
    displayName: typeof offer.displayName === 'string' ? offer.displayName : '',
    isEligible: offer.isEligible === true,
    requiresSignature: offer.requiresSignature === true,
    code: typeof offer.code === 'string' && offer.code.length > 0 ? offer.code : null,
    redemptionUrl: typeof offer.redemptionUrl === 'string' && offer.redemptionUrl.length > 0 ? offer.redemptionUrl : null,
  });
}

const EMAIL_PATTERN = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const LOCALE_PATTERN = /^[A-Za-z]{2,3}([-_][A-Za-z0-9]{2,8})*$/;

/** Customer Center seçeneklerini doğrular ve köprüye gidecek sade nesneye çevirir. */
function validateCustomerCenterOptions(options: CustomerCenterOptions | undefined): Record<string, unknown> {
  const invalid = (field: string, message: string) =>
    new MonaryoError({ code: MonaryoErrorCode.ValidationFailed, message: `Monaryo: ${message}`, fields: { [field]: 'invalid_value' } });
  if (options === undefined || options === null) return {};
  if (typeof options !== 'object') throw invalid('options', 'presentCustomerCenter seçenekleri bir nesne olmalıdır.');
  const result: Record<string, unknown> = {};
  const { supportEmail, supportUrl, locale, strings } = options;
  if (supportEmail !== undefined && supportEmail !== null) {
    if (typeof supportEmail !== 'string' || !EMAIL_PATTERN.test(supportEmail.trim())) throw invalid('supportEmail', 'supportEmail geçerli bir e-posta olmalıdır.');
    result.supportEmail = supportEmail.trim();
  }
  if (supportUrl !== undefined && supportUrl !== null) {
    if (typeof supportUrl !== 'string' || !/^https?:\/\/[^\s/]+/i.test(supportUrl.trim())) {
      throw invalid('supportUrl', 'supportUrl http:// ya da https:// ile başlayan bir adres olmalıdır.');
    }
    result.supportUrl = supportUrl.trim();
  }
  if (locale !== undefined && locale !== null) {
    if (typeof locale !== 'string' || !LOCALE_PATTERN.test(locale)) throw invalid('locale', 'locale geçerli bir dil etiketi olmalıdır (ör. tr, en-US).');
    result.locale = locale;
  }
  if (strings !== undefined && strings !== null) {
    if (typeof strings !== 'object' || Array.isArray(strings) || Object.values(strings).some((value) => typeof value !== 'string')) {
      throw invalid('strings', 'strings anahtarı ve değeri metin olan bir nesne olmalıdır.');
    }
    result.strings = { ...strings };
  }
  return result;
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
