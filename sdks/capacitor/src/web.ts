import { WebPlugin } from '@capacitor/core';
import {
  Monaryo as MonaryoWebClient,
  isMonaryoError as isJsSdkError,
  presentFlow as presentJsFlow,
  renderCustomerCenter,
  renderPaywall,
  type MonaryoConfig,
} from '@monaryo/sdk';
import type {
  CustomerInfo as JsCustomerInfo,
  Offerings as JsOfferings,
  Package as JsPackage,
  PurchaseResult as JsPurchaseResult,
  StoreOffer as JsStoreOffer,
} from '@monaryo/sdk';

import {
  CUSTOMER_INFO_EVENT,
  type MonaryoNativePlugin,
  type NativeConfigureOptions,
  type NativeOfferReference,
  type NativeValue,
} from './definitions';
import { MonaryoError, MonaryoErrorCode, normalizeErrorCode } from './errors';
import type { LogLevel, WebCheckoutOptions } from './types';

/** Web uygulamasına verilebilecek ek seçenekler (test ve SSR için). */
export interface MonaryoWebOptions {
  /** `@monaryo/sdk` istemcisine iletilecek özel `fetch`. */
  fetch?: MonaryoConfig['fetch'];
  /** `@monaryo/sdk` istemcisine iletilecek depolama; varsayılan `localStorage`. */
  storage?: MonaryoConfig['storage'];
  /** Ödeme durumu yoklama aralığı; varsayılan 2 saniye. */
  checkoutPollIntervalMs?: number;
}

/**
 * Eklentinin web uygulaması. Abone bilgisi, teklifler, kimlik ve öznitelikler `@monaryo/sdk` ile
 * doğrudan Monaryo API'sinden gelir. Satın alma, konsolda bağlanan ödeme sağlayıcısının (Stripe, Paddle, iyzico)
 * sayfasında yapılır (sözleşme 3.11); web fiyatı olmayan paketler listelenmez. Test Store açıkken (`useTestStore: true`)
 * web ödemesi kullanılmaz.
 *
 * Paywall ve Customer Center, `@monaryo/sdk`'nın DOM çizicileriyle (`renderPaywall`,
 * `renderCustomerCenter`) sayfanın üstünde tam ekran bir kaplama (overlay, `role="dialog"`) içinde çizilir.
 */
export class MonaryoWeb extends WebPlugin implements MonaryoNativePlugin {
  private client: MonaryoWebClient | null = null;
  private unsubscribe: (() => void) | null = null;
  private offerings: JsOfferings | null = null;
  /** Yerleşimle okunan teklifler; geçerli listenin yerini almaz, yalnız paketlerin bulunması için tutulur. */
  private placementOfferings: JsOfferings['all'] = {};
  private readonly options: MonaryoWebOptions;

  constructor(options: MonaryoWebOptions = {}) {
    super();
    this.options = options;
  }

  async configure(options: NativeConfigureOptions): Promise<void> {
    const client = this.wrap(() =>
      MonaryoWebClient.configure({
        apiKey: options.apiKey,
        appUserId: options.appUserId ?? undefined,
        baseUrl: options.baseUrl ?? undefined,
        entitlementVerification: options.entitlementVerification,
        signingPublicKeys: options.signingPublicKeys.length > 0 ? options.signingPublicKeys : undefined,
        useTestStore: options.useTestStore,
        checkout: options.web?.checkout,
        successUrl: options.web?.successUrl,
        cancelUrl: options.web?.cancelUrl,
        openCheckoutUrl: options.web?.openCheckoutUrl,
        checkoutPollIntervalMs: this.options.checkoutPollIntervalMs,
        fetch: this.options.fetch,
        storage: this.options.storage,
      }),
    );
    this.unsubscribe?.();
    this.client = client;
    this.offerings = null;
    this.placementOfferings = {};
    this.unsubscribe = client.subscribe((info) => {
      this.notifyListeners(CUSTOMER_INFO_EVENT, { value: customerInfoJson(info) });
    });
    // Kimlik çözümlemesi (localStorage) bitmeden configure tamamlanmış sayılmaz.
    await this.call(() => client.getAppUserId());
  }

  async getAppUserId(): Promise<NativeValue<string>> {
    const client = this.requireClient();
    return { value: await this.call(() => client.getAppUserId()) };
  }

  async isAnonymous(): Promise<NativeValue<boolean>> {
    const client = this.requireClient();
    return { value: await this.call(() => client.isAnonymous()) };
  }

  async getCustomerInfo(options: { forceRefresh: boolean }): Promise<NativeValue<string>> {
    const client = this.requireClient();
    return { value: customerInfoJson(await this.call(() => client.getCustomerInfo({ forceRefresh: options.forceRefresh }))) };
  }

  async getOfferings(options: { placement: string | null }): Promise<NativeValue<string>> {
    const client = this.requireClient();
    const offerings = await this.call(() => client.getOfferings({ placement: options.placement }));
    if (options.placement === null) this.offerings = offerings;
    else this.placementOfferings = { ...this.placementOfferings, ...offerings.all };
    return { value: offeringsJson(offerings) };
  }

  async purchasePackage(options: {
    offeringIdentifier: string;
    packageIdentifier: string;
    offer?: NativeOfferReference;
    web?: WebCheckoutOptions;
  }): Promise<NativeValue<string>> {
    const client = this.requireClient();
    if (options.offer) {
      throw new MonaryoError({
        code: MonaryoErrorCode.OfferNotSupported,
        message: client.usesTestStore ? 'Monaryo: Test Store teklifle satın almayı desteklemez.' : "Monaryo: web ödemesi mağaza teklifiyle satın almayı desteklemez.",
      });
    }
    if (!client.usesTestStore) return { value: purchaseResultJson(await this.checkoutOnWeb(client, options)) };
    // Paket JS'ten gelen alanlarla değil, @monaryo/sdk'nın teklif listesinden kimliğiyle yeniden bulunur.
    const offerings = await this.call(() => client.getOfferings());
    const offering = offerings.all[options.offeringIdentifier] ?? this.placementOfferings[options.offeringIdentifier];
    const pkg = offering?.packages.find((item) => item.identifier === options.packageIdentifier);
    if (!pkg || !isTestStorePackage(pkg)) {
      throw new MonaryoError({
        code: MonaryoErrorCode.ProductNotAvailable,
        message: `Monaryo: paket bulunamadı: ${options.offeringIdentifier}/${options.packageIdentifier}`,
      });
    }
    return { value: purchaseResultJson(await this.call(() => client.purchase(pkg))) };
  }

  /** Test Store'da olağan test satın almasıdır; web ödemesinde plan, sağlayıcının yönetim sayfasından değiştirilir. */
  async changeSubscription(options: { offeringIdentifier: string; packageIdentifier: string }): Promise<NativeValue<string>> {
    if (this.requireClient().usesTestStore) return this.purchasePackage(options);
    throw unsupportedOnWeb('changeSubscription', 'plan değişimi ödeme sağlayıcısının abonelik yönetim sayfasında yapılır');
  }

  /** Web ödemeleri Monaryo üzerinden tamamlanır; dışarıdan bildirilecek işlem yoktur. */
  async recordPurchase(): Promise<NativeValue<string>> {
    throw unsupportedOnWeb('recordPurchase', 'web ödemelerini Monaryo kendisi kaydeder');
  }

  async recordAmazonPurchase(): Promise<NativeValue<string>> {
    throw unsupportedOnWeb('recordAmazonPurchase', 'Amazon Appstore yalnız Android uygulamalarında vardır');
  }

  async resumeCheckout(): Promise<NativeValue<string>> {
    const client = this.requireClient();
    const result = await this.call(() => client.resumeCheckout());
    return {
      value: JSON.stringify(
        result && {
          status: result.status,
          productIdentifier: result.checkout.productId,
          purchase: result.purchase ? purchaseResultObject(result.purchase) : null,
        },
      ),
    };
  }

  /**
   * Paket son okunan tekliflerden kimliğiyle bulunur. Liste yeniden istenmez: araya giren ağ isteği tarayıcının
   * kullanıcı hareketi süresini tüketip yeni pencerenin engellenmesine yol açabilir.
   */
  private async checkoutOnWeb(
    client: MonaryoWebClient,
    options: { offeringIdentifier: string; packageIdentifier: string; web?: WebCheckoutOptions },
  ): Promise<JsPurchaseResult> {
    const find = (offerings: JsOfferings | null) =>
      (offerings?.all[options.offeringIdentifier] ?? this.placementOfferings[options.offeringIdentifier])?.packages.find((item) => item.identifier === options.packageIdentifier);
    let pkg = find(this.offerings);
    if (!pkg) {
      this.offerings = await this.call(() => client.getOfferings());
      pkg = find(this.offerings);
    }
    if (!pkg) {
      throw new MonaryoError({
        code: MonaryoErrorCode.ProductNotAvailable,
        message: `Monaryo: paket bulunamadı: ${options.offeringIdentifier}/${options.packageIdentifier}`,
      });
    }
    const found = pkg;
    return this.call(() => client.purchase(found, options.web));
  }

  /** Köprüden gelen `syncWithAppStore` yalnız iOS'a özgüdür; web'de kullanılmaz. */
  async restorePurchases(): Promise<NativeValue<string>> {
    const client = this.requireClient();
    // Web ve Test Store işlemleri sunucudadır; geri yükleme CustomerInfo'yu sunucudan zorla yenilemektir.
    return { value: customerInfoJson(await this.call(() => client.restorePurchases())) };
  }

  async getOffers(options: { productId: string | null }): Promise<NativeValue<string>> {
    const client = this.requireClient();
    const offers = await this.call(() => client.getOffers(options.productId ?? undefined));
    return { value: JSON.stringify(offers.map(offerObject)) };
  }

  async presentOfferCodeRedemption(options: { offer?: NativeOfferReference }): Promise<void> {
    const client = this.requireClient();
    const reference = options.offer;
    if (!reference) {
      throw new MonaryoError({
        code: MonaryoErrorCode.ValidationFailed,
        message: "Monaryo: web'de teklif kodu kullanımı bir offer_code teklifi ister.",
        fields: { offer: 'required' },
      });
    }
    // Uygunluk, kod ve adres JS'ten kabul edilmez; teklif sunucudan yeniden okunur.
    const offers = await this.call(() => client.getOffers(reference.productId));
    const offer = offers.find((item) => sameOffer(item, reference));
    if (!offer) {
      throw new MonaryoError({ code: MonaryoErrorCode.OfferNotFound, message: `Monaryo: teklif bulunamadı: ${reference.productId}/${reference.offerIdentifier}` });
    }
    this.wrap(() => client.openOfferCodeRedemption(offer));
  }

  async presentPaywall(options: { offeringId: string | null; placement: string | null; web?: WebCheckoutOptions }): Promise<NativeValue<string>> {
    const client = this.requireClient();
    const doc = currentDocument();
    if (!doc) return { value: errorResultJson(presentationUnavailable()) };
    const offerings = await this.call(() => client.getOfferings({ placement: options.placement }));
    const offering = options.offeringId ? offerings.all[options.offeringId] : offerings.current;
    if (!offering) {
      return {
        value: errorResultJson(
          new MonaryoError({
            code: MonaryoErrorCode.PaywallNotAvailable,
            message: options.offeringId ? `Monaryo: '${options.offeringId}' teklifi bulunamadı.` : options.placement ? `Monaryo: '${options.placement}' yerleşiminde geçerli teklif yok.` : 'Monaryo: geçerli (current) teklif yok.',
          }),
        ),
      };
    }
    const testStore = client.usesTestStore;
    const canPurchase = testStore || offering.packages.some((pkg) => pkg.webProduct);
    return new Promise((resolve) => {
      const overlay = openOverlay(doc, 'Monaryo paywall');
      let handle: { destroy(): void } | null = null;
      let settled = false;
      const finish = (json: string) => {
        if (settled) return;
        settled = true;
        handle?.destroy();
        overlay.close();
        resolve({ value: json });
      };
      try {
        handle = renderPaywall(overlay.container, offering, {
          monaryo: client,
          purchaseWithTestStore: testStore,
          purchaseOptions: options.web,
          // Web fiyatı olan paket yoksa satın alınacak bir şey yoktur; sonuç açıkça hata olarak döner.
          onPurchase: canPurchase
            ? undefined
            : () =>
                finish(
                  errorResultJson(
                    new MonaryoError({
                      code: MonaryoErrorCode.StoreNotAvailable,
                      message: 'Monaryo: teklifte web fiyatı olan paket yok; konsolda ödeme sağlayıcısını bağlayıp fiyatı eşleyin.',
                    }),
                  ),
                ),
          // Web'de işlemler sunucudadır; geri yükleme CustomerInfo'yu sunucudan zorla yeniler.
          onRestore: canPurchase
            ? undefined
            : () => {
                client
                  .restorePurchases()
                  .then((info) => finish(resultJson('restored', info)))
                  .catch((error: unknown) => finish(errorResultJson(toMonaryoError(error))));
              },
          onPurchaseCompleted: (result) => finish(resultJson('purchased', result.customerInfo)),
          onRestoreCompleted: (info) => finish(resultJson('restored', info)),
          onClose: () => finish(resultJson('cancelled')),
        });
      } catch (error) {
        finish(errorResultJson(toMonaryoError(error)));
      }
    });
  }

  async presentCustomerCenter(options: {
    supportEmail: string | null;
    supportUrl: string | null;
    locale: string | null;
    getWebManagementUrl?: () => Promise<string>;
  }): Promise<NativeValue<string>> {
    const client = this.requireClient();
    const doc = currentDocument();
    if (!doc) return { value: errorResultJson(presentationUnavailable()) };
    return new Promise((resolve) => {
      const overlay = openOverlay(doc, 'Monaryo Customer Center');
      let handle: { destroy(): void } | null = null;
      let settled = false;
      // Ekran açıkken yapılan son başarılı geri yükleme; kapanışta `restored` sonucu olarak bildirilir.
      let restored: JsCustomerInfo | null = null;
      const finish = (json: string) => {
        if (settled) return;
        settled = true;
        handle?.destroy();
        overlay.close();
        resolve({ value: json });
      };
      try {
        handle = renderCustomerCenter(overlay.container, {
          monaryo: client,
          supportEmail: options.supportEmail ?? undefined,
          supportUrl: options.supportUrl ?? undefined,
          locale: options.locale ?? undefined,
          getWebManagementUrl: options.getWebManagementUrl,
          onRestoreCompleted: (info) => {
            restored = info;
          },
          onClose: () => finish(restored ? resultJson('restored', restored) : resultJson('cancelled')),
        });
      } catch (error) {
        finish(errorResultJson(toMonaryoError(error)));
      }
    });
  }

  /**
   * Akışı `@monaryo/sdk` `presentFlow` ile sayfanın üstünde tam ekran açar; akış ve paywall olaylarını, `showPaywall`
   * eylemini ve yanıtları JS SDK'sı yönetir. İndirme ve çizim hataları `status: 'error'` olarak döner.
   */
  async presentFlow(options: {
    flowId: string;
    handlesNotifications: boolean;
    onRequestNotifications?: () => boolean | Promise<boolean>;
  }): Promise<NativeValue<string>> {
    const client = this.requireClient();
    const doc = currentDocument();
    if (!doc) return { value: flowErrorJson(presentationUnavailable()) };
    try {
      const result = await presentJsFlow(options.flowId, {
        monaryo: client,
        container: doc.body,
        ...(options.onRequestNotifications ? { onRequestNotifications: options.onRequestNotifications } : {}),
      });
      return { value: JSON.stringify({ status: result.status, answers: result.answers, lastScreenId: result.lastScreenId }) };
    } catch (error) {
      return { value: flowErrorJson(toMonaryoError(error)) };
    }
  }

  /** Akışı `@monaryo/sdk` `getFlow` ile indirir; belge JS SDK'sının çözdüğü biçimdedir (`renderFlow` ile çizilebilir). */
  async getFlow(options: { flowId: string }): Promise<NativeValue<string>> {
    const client = this.requireClient();
    const flow = await this.call(() => client.getFlow(options.flowId));
    return { value: JSON.stringify({ id: flow.id, version: flow.version, document: flow.document }) };
  }

  /** Web'de bildirim geri çağrısı doğrudan `presentFlow` seçeneğiyle verilir; köprü yanıtı kullanılmaz. */
  async resolveFlowNotifications(): Promise<void> {
    return undefined;
  }

  async syncPurchases(): Promise<NativeValue<string>> {
    return this.getCustomerInfo({ forceRefresh: true });
  }

  /** Düzeyi `@monaryo/sdk`'ya iletir (`Monaryo.logLevel`); kurulu sürüm desteklemiyorsa `unsupported_platform`. */
  async setLogLevel(options: { level: LogLevel }): Promise<void> {
    applyWebLogLevel(MonaryoWebClient, options.level);
  }

  /** Mağaza iletilerinin web'de karşılığı yoktur; bir şey yapmadan çözülür. */
  async showInAppMessages(): Promise<void> {
    return undefined;
  }

  /** App Store iletilerinin web'de karşılığı yoktur; bir şey yapmadan çözülür. */
  async deferStoreMessages(): Promise<void> {
    return undefined;
  }

  /** App Store'dan başlatılan satın alma yalnız iOS'ta vardır; web'de olay yayılmadığından yanıt da kullanılmaz. */
  async resolvePurchaseIntent(): Promise<void> {
    return undefined;
  }

  async purchaseIntent(): Promise<NativeValue<string>> {
    throw unsupportedOnWeb('purchaseIntent', "App Store'dan başlatılan satın alma yalnız iOS'ta vardır");
  }

  async logIn(options: { appUserId: string }): Promise<NativeValue<string>> {
    const client = this.requireClient();
    const result = await this.call(() => client.logIn(options.appUserId));
    return { value: JSON.stringify({ customerInfo: result.customerInfo, created: result.created }) };
  }

  async logOut(): Promise<NativeValue<string>> {
    const client = this.requireClient();
    return { value: customerInfoJson(await this.call(() => client.logOut())) };
  }

  /** Tarayıcıda her satın alma zaten web ödemesidir; Test Store'da web ödemesi yoktur (sözleşme 3.11.7). */
  async purchaseOnWeb(options: { offeringIdentifier: string; packageIdentifier: string; couponCode?: string | null }): Promise<NativeValue<string>> {
    const client = this.requireClient();
    if (client.usesTestStore) throw unsupportedOnWeb('purchaseOnWeb', 'Test Store web ödemesi açmaz');
    // Kupon @monaryo/sdk'ya olduğu gibi verilir; kırpma ve boş kodu atlama orada yapılır.
    const web: WebCheckoutOptions | undefined = typeof options.couponCode === 'string' ? { couponCode: options.couponCode } : undefined;
    const request = { offeringIdentifier: options.offeringIdentifier, packageIdentifier: options.packageIdentifier, ...(web ? { web } : {}) };
    return { value: customerInfoJson((await this.checkoutOnWeb(client, request)).customerInfo) };
  }

  async isWebPurchaseAvailable(): Promise<NativeValue<boolean>> {
    return { value: !this.requireClient().usesTestStore };
  }

  async redeemWebPurchase(options: { codeOrUrl: string }): Promise<NativeValue<string>> {
    const client = this.requireClient();
    return { value: customerInfoJson(await this.call(() => client.redeemWebPurchase(options.codeOrUrl))) };
  }

  async setAttributes(options: { attributesJson: string }): Promise<NativeValue<string>> {
    const client = this.requireClient();
    let attributes: Record<string, string | null>;
    try {
      attributes = JSON.parse(options.attributesJson) as Record<string, string | null>;
    } catch (error) {
      throw new MonaryoError({ code: MonaryoErrorCode.ValidationFailed, message: 'Monaryo: öznitelikler JSON nesnesi olmalıdır.', cause: error });
    }
    const result = await this.call(() => client.setAttributes(attributes));
    return { value: JSON.stringify({ updated: result.updated, deleted: result.deleted, ignored: result.ignored }) };
  }

  async collectAppleAdsAttribution(): Promise<NativeValue<string>> {
    throw unsupportedOnWeb('collectAppleAdsAttribution', "Apple Ads jetonu yalnız iOS uygulamasında üretilir");
  }

  async setPaywallVariables(options: { variablesJson: string }): Promise<void> {
    applyWebPaywallVariables(this.requireClient(), JSON.parse(options.variablesJson) as Record<string, string>);
  }

  async getWallet(): Promise<NativeValue<string>> {
    const client = this.requireClient();
    return { value: JSON.stringify(await this.call(() => client.getWallet())) };
  }

  async getWalletTransactions(options: { queryJson: string }): Promise<NativeValue<string>> {
    const client = this.requireClient();
    const query = JSON.parse(options.queryJson) as { currency: string | null; limit: number | null; cursor: string | null };
    const page = await this.call(() =>
      client.getWalletTransactions({ currency: query.currency ?? undefined, limit: query.limit ?? undefined, cursor: query.cursor }),
    );
    return { value: JSON.stringify(page) };
  }

  async spendCurrency(options: { requestJson: string }): Promise<NativeValue<string>> {
    const client = this.requireClient();
    const request = JSON.parse(options.requestJson) as { currency: string; amount: number; reference: string | null; idempotencyKey: string };
    const result = await this.call(() => client.spendCurrency({ ...request, reference: request.reference ?? undefined }));
    // Köprüde bakiye, yerel SDK'larla aynı sözleşme biçimindedir.
    return { value: JSON.stringify({ ...result, balance: { currency: result.transaction.currency, balance: result.balance } }) };
  }

  private requireClient(): MonaryoWebClient {
    if (!this.client) {
      throw new MonaryoError({ code: MonaryoErrorCode.NotConfigured, message: 'Monaryo: önce Monaryo.configure({ apiKey }) çağrılmalıdır.' });
    }
    return this.client;
  }

  private wrap<T>(operation: () => T): T {
    try {
      return operation();
    } catch (error) {
      throw toMonaryoError(error);
    }
  }

  private async call<T>(operation: () => Promise<T>): Promise<T> {
    try {
      return await operation();
    } catch (error) {
      throw toMonaryoError(error);
    }
  }
}

/** `@monaryo/sdk` hatasını bu paketin tek tip hatasına çevirir. */
export function toMonaryoError(error: unknown): MonaryoError {
  if (error instanceof MonaryoError) return error;
  if (isJsSdkError(error)) {
    const status = error.status > 0 ? error.status : null;
    // `failureReason` ve `storeCode` @monaryo/sdk 1.4.0 ile gelir; eski sürümde alanlar yoktur ve `null` kalır.
    const store = error as { failureReason?: unknown; storeCode?: unknown };
    return new MonaryoError({
      code: normalizeErrorCode(error.code, status),
      message: error.message,
      status,
      traceId: error.traceId,
      detail: error.detail,
      fields: error.fields ?? undefined,
      nativeCode: error.code,
      failureReason: typeof store.failureReason === 'string' ? store.failureReason : null,
      storeCode: typeof store.storeCode === 'string' ? store.storeCode : null,
      cause: error,
    });
  }
  const message = error instanceof Error ? error.message : String(error);
  return new MonaryoError({ code: MonaryoErrorCode.UnknownError, message: `Monaryo: ${message}`, cause: error });
}

/** `verification` dahil bütün alanlar taşınır (JS SDK 1.1.0 `CustomerInfo.verification`). */
function customerInfoJson(info: JsCustomerInfo): string {
  return JSON.stringify(info);
}

function hasProduct(pkg: JsPackage): pkg is JsPackage & { product: NonNullable<JsPackage['product']> } {
  return pkg.product !== undefined;
}

function isTestStorePackage(pkg: JsPackage): pkg is JsPackage & { product: NonNullable<JsPackage['product']> } {
  return pkg.product?.isTestStoreProduct === true;
}

/**
 * Web'de yalnız web fiyatı olan paketler döner (sözleşme bölüm 7: "mağazada bulunamayan paketler atlanır"); Test Store
 * açıkken paketler fiyatsız Test Store ürünüyle döner (sözleşme 3.9).
 */
function offeringsJson(offerings: JsOfferings): string {
  return JSON.stringify({
    currentOfferingId: offerings.currentOfferingId,
    offerings: Object.values(offerings.all).map((offering) => ({
      identifier: offering.identifier,
      description: offering.description,
      metadata: offering.metadata,
      availablePackages: offering.packages.filter(hasProduct).map((pkg) => ({
        identifier: pkg.identifier,
        product: {
          identifier: pkg.product.identifier,
          title: pkg.product.title,
          description: pkg.product.description,
          price: pkg.product.price ?? 0,
          priceString: pkg.product.displayPrice ?? '',
          priceMicros: pkg.product.priceMicros ?? 0,
          currencyCode: pkg.product.currency,
          subscriptionPeriod: pkg.product.subscriptionPeriod,
          basePlanId: null,
          isTestStoreProduct: pkg.product.isTestStoreProduct,
        },
        webProduct: pkg.webProduct ?? null,
      })),
    })),
  });
}

function purchaseResultObject(result: JsPurchaseResult) {
  return {
    customerInfo: result.customerInfo,
    productIdentifier: result.productIdentifier,
    transactionIdentifier: result.transaction.transactionId,
  };
}

function purchaseResultJson(result: JsPurchaseResult): string {
  return JSON.stringify(purchaseResultObject(result));
}

/** Teklif, köprüdeki ortak (sözleşme 3.8.1) biçimde yazılır. */
function offerObject(offer: JsStoreOffer): Record<string, unknown> {
  return {
    store: offer.store,
    kind: offer.kind,
    productId: offer.productId,
    offerIdentifier: offer.offerIdentifier,
    displayName: offer.displayName,
    eligible: offer.isEligible,
    requiresSignature: offer.requiresSignature,
    code: offer.code,
    redemptionUrl: offer.redemptionUrl,
  };
}

function sameOffer(offer: JsStoreOffer, reference: NativeOfferReference): boolean {
  return (
    offer.store === reference.store &&
    offer.kind === reference.kind &&
    offer.productId === reference.productId &&
    offer.offerIdentifier === reference.offerIdentifier
  );
}

function resultJson(result: 'purchased' | 'restored' | 'cancelled', customerInfo?: JsCustomerInfo): string {
  return JSON.stringify(customerInfo ? { result, customerInfo } : { result });
}

function errorResultJson(error: MonaryoError): string {
  return JSON.stringify({
    result: 'error',
    error: {
      code: error.code,
      message: error.message,
      status: error.status,
      traceId: error.traceId,
      detail: error.detail,
      fields: error.fields,
    },
  });
}

function flowErrorJson(error: MonaryoError): string {
  return JSON.stringify({
    status: 'error',
    answers: {},
    error: {
      code: error.code,
      message: error.message,
      status: error.status,
      traceId: error.traceId,
      detail: error.detail,
      fields: error.fields,
    },
  });
}

function presentationUnavailable(): MonaryoError {
  return new MonaryoError({ code: MonaryoErrorCode.PresentationUnavailable, message: 'Monaryo: sayfada çizim yapılacak bir belge (document) yok.' });
}

function currentDocument(): Document | null {
  const doc = (globalThis as { document?: Document }).document;
  return doc && doc.body && typeof doc.createElement === 'function' ? doc : null;
}

/**
 * Sayfanın üstünde tam ekran, kaydırılabilir bir kaplama açar. Arka plan kaydırması kilitlenir, odak kaplamaya
 * taşınır; kapanınca ikisi de eski haline döner. İçerik dar ekranda tam genişlikte, geniş ekranda ortalanmış
 * bir sütunda çizilir; renkleri ve temayı içerideki çizici (paywall / Customer Center) belirler.
 */
function openOverlay(doc: Document, label: string): { container: HTMLElement; close(): void } {
  const overlay = doc.createElement('div');
  overlay.className = 'monaryo-capacitor-overlay';
  overlay.setAttribute('role', 'dialog');
  overlay.setAttribute('aria-modal', 'true');
  overlay.setAttribute('aria-label', label);
  overlay.tabIndex = -1;
  overlay.style.cssText =
    'position:fixed;inset:0;z-index:2147483000;overflow-y:auto;-webkit-overflow-scrolling:touch;background:rgba(0,0,0,0.5);';
  const container = doc.createElement('div');
  container.className = 'monaryo-capacitor-overlay__content';
  container.style.cssText = 'box-sizing:border-box;width:100%;max-width:560px;min-height:100%;margin:0 auto;';
  overlay.appendChild(container);

  const previousFocus = doc.activeElement as HTMLElement | null;
  const previousOverflow = doc.body.style.overflow;
  doc.body.style.overflow = 'hidden';
  doc.body.appendChild(overlay);
  overlay.focus();
  return {
    container,
    close() {
      overlay.remove();
      doc.body.style.overflow = previousOverflow;
      if (previousFocus && typeof previousFocus.focus === 'function') previousFocus.focus();
    },
  };
}

/**
 * Günlük düzeyini `@monaryo/sdk` sınıfının statik `logLevel` ayarlayıcısına yazar. Ayarlayıcı 1.4.0 ile gelir; kurulu
 * sürümde yoksa çağrı sessizce yok sayılmaz, `unsupported_platform` fırlatılır.
 */
export function applyWebLogLevel(sdk: object, level: LogLevel): void {
  if (typeof Object.getOwnPropertyDescriptor(sdk, 'logLevel')?.set !== 'function') {
    throw unsupportedOnWeb('setLogLevel', "kurulu @monaryo/sdk sürümü günlük düzeyini desteklemiyor (1.4.0 ve sonrası gerekir)");
  }
  (sdk as { logLevel: LogLevel }).logLevel = level;
}

/** Paywall değişkenlerini `@monaryo/sdk` istemcisine verir; yöntem 1.4.0 ile gelir, eski sürümde `unsupported_platform`. */
export function applyWebPaywallVariables(client: object, variables: Record<string, string>): void {
  const target = client as { setPaywallVariables?: (variables: Record<string, string>) => void };
  if (typeof target.setPaywallVariables !== 'function') {
    throw unsupportedOnWeb('setPaywallVariables', 'kurulu @monaryo/sdk sürümü özel değişkenleri desteklemiyor (1.4.0 ve sonrası gerekir)');
  }
  target.setPaywallVariables(variables);
}

function unsupportedOnWeb(method: string, reason: string): MonaryoError {
  return new MonaryoError({ code: MonaryoErrorCode.UnsupportedPlatform, message: `Monaryo: ${method} web'de kullanılamaz; ${reason}.` });
}
