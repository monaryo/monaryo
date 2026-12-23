import { attributesPath, parseSetAttributesResponse, validateAttributes } from './attributes.js';
import { CheckoutController } from './checkout.js';
import { parseCustomerCenterConfig } from './customer-center-flow.js';
import { MonaryoError } from './errors.js';
import {
  PaywallEventQueue,
  createCustomerCenterEvent,
  createFlowEvent,
  createPaywallEvent,
  createPurchaseEvent,
  isPurchaseEventInput,
  isPurchaseEventStore,
  purchaseErrorCodeOf,
  purchaseOutcomeOf,
  sanitizeStoreCode,
  type PurchaseEventContext,
} from './events.js';
import { HttpClient, isTransientError, type FetchLike } from './http.js';
import { getLogLevel, log, setLogLevel, type LogLevel } from './logging.js';
import {
  assertAppUserId,
  uuidV4,
  generateAnonymousAppUserId,
  isAnonymousAppUserId,
  isValidAnonymousAppUserId,
  isValidAppUserId,
} from './identity.js';
import {
  ParseError,
  isObject,
  parseFlowResponse,
  parseIdentifyResponse,
  parseOffersResponse,
  parseOfferingsResponse,
  parseSubscriberResponse,
  parseTestStorePurchaseResponse,
  parseWallet,
} from './parse.js';
import { ResponseVerifier, normalizeSigningPublicKeys, normalizeVerificationMode } from './signature.js';
import { createDefaultStorage, type MonaryoStorage } from './storage.js';
import { applyTestStoreProducts, testStorePeriod, testStoreProductId } from './test-store.js';
import { offerRedemptionUrl } from './offers.js';
import { sanitizePaywallVariables } from './paywall-blocks.js';
import { applyWebProducts } from './web-product.js';
import { fetchWalletPage, parseWalletBody, prepareWalletChange, sendWalletChange, walletPath, walletTransactionsQuery } from './wallet.js';
import { webRedemptionCode } from './web-redemption.js';
import type {
  CheckoutMode,
  CustomerCenterConfig,
  CustomerCenterEvent,
  CustomerCenterEventInput,
  CustomerCenterTarget,
  CustomerInfo,
  EntitlementVerificationMode,
  FlowEvent,
  FlowEventInput,
  FlushPaywallEventsResult,
  LogInResult,
  MonaryoFlow,
  Offerings,
  Package,
  PaywallEvent,
  PaywallEventInput,
  PaywallVariables,
  PurchaseEvent,
  PurchaseEventInput,
  PurchaseEventType,
  PurchaseOptions,
  PurchaseResult,
  ResumeCheckoutResult,
  SetAttributesResult,
  SpendCurrencyInput,
  StoreOffer,
  SubscriberAttributes,
  Wallet,
  WalletOperation,
  WalletTransactionPage,
  WalletTransactionsOptions,
} from './types.js';

/** Önbellek ömrü: 5 dakika (sözleşme bölüm 7). */
export const CACHE_TTL_MS = 5 * 60 * 1000;
/** Bu süreden eski önbellek kaydında hakların bitiş zamanı cihaz saatiyle denetlenir: 3 gün (sözleşme bölüm 7). */
const ENTITLEMENT_GRACE_MS = 3 * 24 * 60 * 60 * 1000;

const STORAGE_KEYS = {
  appUserId: 'monaryo.appUserId',
  customerInfo: 'monaryo.customerInfo',
  offerings: 'monaryo.offerings',
  placements: 'monaryo.offerings.placements',
  paywallEvents: 'monaryo.paywallEvents',
  signingKeys: 'monaryo.signingKeys',
  checkout: 'monaryo.checkout',
} as const;

/** Önbelleği tutulan en çok yerleşim; aşılırsa en uzun süredir yenilenmeyen silinir. */
const MAX_CACHED_PLACEMENTS = 20;

/** `purchase_started` olayının paywall bağlamı, hemen ardından gelen satın almaya bu süre içinde eklenir. */
const STARTED_PAYWALL_TTL_MS = 60 * 1000;

const COUNTRY_PATTERN = /^[A-Za-z]{2}$/;
const APP_VERSION_MAX_LENGTH = 64;
const FLOW_ID_PATTERN = /^[a-z][a-z0-9-]{1,62}$/;

export interface MonaryoConfig {
  /** Herkese açık anahtar (`mpk_…`). Gizli anahtar (`msk_…`) reddedilir. */
  apiKey: string;
  /** Verilmezse cihazda saklı kimlik, o da yoksa yeni bir anonim kimlik kullanılır. */
  appUserId?: string;
  /** Varsayılan `https://api.monaryo.com`. */
  baseUrl?: string;
  /** Varsayılan: kullanılabiliyorsa `localStorage`, değilse bellek. */
  storage?: MonaryoStorage;
  /** Özel `fetch` uygulaması (ör. SSR ya da test). Varsayılan `globalThis.fetch`. */
  fetch?: FetchLike;
  /** İstek zaman aşımı; varsayılan 15000 ms. */
  timeoutMs?: number;
  /** Yeniden denemelerde üstel geri çekilmenin taban süresi; varsayılan 500 ms. */
  retryBaseDelayMs?: number;
  /**
   * Deney hedef kitlesi için cihaz bölgesi (ISO 3166-1 alpha-2, ör. `TR`); `getOfferings` sorgusuna eklenir.
   * Verilmezse tarayıcıda `navigator.languages`/`navigator.language` etiketinin bölgesi kullanılır; `null` gönderimi kapatır.
   */
  country?: string | null;
  /** Deney hedef kitlesi için uygulama sürümü (ör. `1.4.0`); `getOfferings` sorgusuna eklenir. */
  appVersion?: string | null;
  /**
   * İmzalı yanıt doğrulama kipi (sözleşme 3.7.3); varsayılan `informational`.
   * - `disabled`: nonce gönderilmez, doğrulama yapılmaz (`verification = "notRequested"`).
   * - `informational`: sonuç `CustomerInfo.verification` alanına yazılır, haklar yine döner.
   * - `enforced`: güvenilmez yanıtta `signature_verification_failed` fırlatılır ve önbellek güncellenmez.
   * Ed25519 desteklemeyen ortamda `informational` sonucu `notRequested` olur, `enforced` hata fırlatır.
   */
  entitlementVerification?: EntitlementVerificationMode;
  /**
   * Uygulamaya gömülü Ed25519 açık anahtarları (standart base64, 32 bayt). Verilirse yalnız bunlar kullanılır ve
   * `/sdk/v1/keys` çağrılmaz; verilmezse anahtar ilk kullanımda uçtan alınıp depolamada saklanır.
   */
  signingPublicKeys?: readonly string[];
  /**
   * Test Store (sözleşme 3.9): `getOfferings` paketleri fiyatsız Test Store ürünleriyle döner ve `purchase`
   * `POST /sdk/v1/test-store/purchases` ile test satın alması oluşturur. Varsayılan `false`.
   */
  useTestStore?: boolean;
  /**
   * Web ödemesinin (sözleşme 3.11) açılış biçimi. `redirect` (varsayılan): aynı sekmede sağlayıcı sayfasına gidilir,
   * dönüşte sonuç `resumeCheckout()` ile alınır. `popup`: yeni pencere açılır ve `purchase` sonucu aynı sayfada bekler;
   * pencere engellenirse `redirect` ile sürer.
   */
  checkout?: CheckoutMode;
  /** Ödeme sonrası varsayılan dönüş adresi; verilmezse `purchase` çağrılan sayfa. Kökeni konsolda izinli olmalıdır. */
  successUrl?: string;
  /** Vazgeçince varsayılan dönüş adresi; verilmezse `successUrl`, o da yoksa `purchase` çağrılan sayfa. */
  cancelUrl?: string;
  /**
   * Masaüstü kabukları (Electron, Tauri) için: ödeme sayfasını sistem tarayıcısında açar; `purchase` sonucu sunucudan
   * sorarak bekler ve `signal` ile iptal edilir. iOS ve Android uygulamalarında dijital ürünler için mağazanın kendi satın
   * alması gerekir; bu seçeneği orada kullanmayın.
   */
  openCheckoutUrl?: (url: string) => void | Promise<void>;
  /** Ödeme durumunu sorma aralığı; varsayılan 2000 ms. */
  checkoutPollIntervalMs?: number;
  /** Ödeme sonucunu en uzun bekleme süresi; varsayılan 10 dakika. */
  checkoutPollTimeoutMs?: number;
  /**
   * Konsola yazılan günlüğün düzeyi: `none`, `error`, `warn` (varsayılan), `info`, `debug`. Ayar süreç geneldir ve hazır
   * paywall, akış ve Customer Center çizicilerini de kapsar; verilmezse geçerli düzey korunur. Sonradan
   * `Monaryo.logLevel` ile değiştirilebilir.
   */
  logLevel?: LogLevel;
}

export interface OpenOfferCodeRedemptionOptions {
  /** `false` ise adres açılmaz, yalnız döndürülür. Varsayılan: tarayıcıda `true`. */
  open?: boolean;
}

export interface FetchOptions {
  /** `true` ise taze önbellek olsa bile ağdan alınır (ağ yoksa yine önbelleğe dönülür). */
  forceRefresh?: boolean;
}

export interface OfferingsOptions extends FetchOptions {
  /**
   * Konsoldaki yerleşim (placement) anahtarı (ör. `onboarding`): `current` bu yerleşime atanmış teklif olur ve
   * `paywall.placement` dolar. Önbellek yerleşim başınadır; verilmezse uygulamanın geçerli teklifi döner.
   */
  placement?: string | null;
  /** Bu çağrı için yapılandırmadaki `country` değerini geçersiz kılar; `null` göndermez. */
  country?: string | null;
  /** Bu çağrı için yapılandırmadaki `appVersion` değerini geçersiz kılar; `null` göndermez. */
  appVersion?: string | null;
}

export type CustomerInfoListener = (customerInfo: CustomerInfo) => void;

interface CacheEntry<T> {
  appUserId: string;
  savedAt: number;
  value: T;
  /** Teklifler için sorgu parametrelerinin (ülke, sürüm) imzası; taze önbellek yalnız aynı sorguda kullanılır. */
  queryKey?: string;
}

/**
 * Kaydın bugünkü değeri. Kayıt üç günden eskiyse süresi dolmuş haklar etkin sayılmaz; aksi halde ağa hiç çıkmayan
 * cihazda bitmiş bir abonelik süresiz açık kalır. Önbellekteki nesne değiştirilmez.
 */
function withoutExpiredEntitlements(entry: CacheEntry<CustomerInfo>): CustomerInfo {
  const now = Date.now();
  if (now - entry.savedAt <= ENTITLEMENT_GRACE_MS) return entry.value;
  const entitlements: CustomerInfo['entitlements'] = {};
  const activeEntitlements: CustomerInfo['activeEntitlements'] = {};
  for (const [key, item] of Object.entries(entry.value.entitlements)) {
    const expired = item.isActive && item.expiresAt !== null && Date.parse(item.expiresAt) <= now;
    const current = expired ? { ...item, isActive: false } : item;
    entitlements[key] = current;
    if (current.isActive) activeEntitlements[key] = current;
  }
  return { ...entry.value, entitlements, activeEntitlements };
}

function cacheKey(kind: 'customerInfo' | 'offerings', placement: string | null): string {
  return placement === null ? STORAGE_KEYS[kind] : `${STORAGE_KEYS[kind]}.placement.${placement}`;
}

function invalidQuery(field: string, message: string): never {
  throw new MonaryoError({ code: 'validation_failed', status: 0, message: `Monaryo: geçersiz ${field} (${message})`, fields: { [field]: message } });
}

function normalizeCountry(value: unknown): string | null {
  if (value === undefined || value === null) return null;
  if (typeof value !== 'string' || !COUNTRY_PATTERN.test(value.trim())) invalidQuery('country', 'ISO 3166-1 alpha-2 olmalı, ör. TR');
  return value.trim().toUpperCase();
}

function normalizeAppVersion(value: unknown): string | null {
  if (value === undefined || value === null) return null;
  if (typeof value !== 'string' || value.trim() === '' || value.trim().length > APP_VERSION_MAX_LENGTH) {
    invalidQuery('appVersion', `1–${APP_VERSION_MAX_LENGTH} karakterlik metin olmalı`);
  }
  return value.trim();
}

/** Tarayıcıda dil etiketlerinin bölge alt etiketinden ülkeyi çıkarır (ör. `tr-TR` → `TR`). Tarayıcı dışında `null`. */
export function detectBrowserCountry(): string | null {
  const g = globalThis as { window?: unknown; document?: unknown; navigator?: { languages?: readonly string[]; language?: string } };
  if (typeof g.window === 'undefined' || typeof g.document === 'undefined' || !g.navigator) return null;
  const tags = [...(g.navigator.languages ?? []), g.navigator.language ?? ''];
  for (const tag of tags) {
    if (typeof tag !== 'string') continue;
    const region = tag
      .replace(/_/g, '-')
      .split('-')
      .slice(1)
      .find((part) => COUNTRY_PATTERN.test(part));
    if (region) return region.toUpperCase();
  }
  return null;
}

/** Herkese açık anahtarı doğrular; gizli anahtarla istemci başlatılmaz. */
function assertPublicKey(apiKey: unknown): string {
  if (typeof apiKey !== 'string' || apiKey.trim() === '') {
    throw new MonaryoError({ code: 'invalid_api_key', status: 0, message: 'Monaryo: apiKey gerekli' });
  }
  if (apiKey.startsWith('msk_')) {
    throw new MonaryoError({
      code: 'secret_key_not_allowed',
      status: 0,
      message: 'Monaryo: gizli anahtar (msk_) istemcide kullanılamaz; herkese açık anahtar (mpk_) kullanın. Sunucu için @monaryo/sdk/server.',
    });
  }
  if (!apiKey.startsWith('mpk_')) {
    throw new MonaryoError({ code: 'invalid_api_key', status: 0, message: 'Monaryo: apiKey "mpk_" ile başlamalı' });
  }
  return apiKey;
}

/** Değişiklik karşılaştırması için istek zamanından bağımsız parmak izi. */
function fingerprint(info: CustomerInfo): string {
  const { requestedAt: _ignored, ...rest } = info;
  return JSON.stringify(rest);
}

function toParseFailure(error: unknown): never {
  if (error instanceof ParseError) {
    throw new MonaryoError({ code: 'unexpected_response', status: 200, message: `Monaryo: beklenmeyen yanıt şekli (${error.message})`, cause: error });
  }
  throw error;
}

/**
 * Tarayıcı ve genel JS ortamları için Monaryo istemcisi.
 * Satın alma, konsolda bağlanan ödeme sağlayıcısının sayfasında yapılır (web ödemesi, sözleşme 3.11) ya da Test Store ile
 * denenir (`useTestStore: true`).
 */
export class Monaryo {
  private static sharedInstance: Monaryo | null = null;

  private readonly http: HttpClient;
  private readonly storage: MonaryoStorage;
  private readonly listeners = new Set<CustomerInfoListener>();
  private readonly ready: Promise<void>;
  private currentAppUserId = '';
  private lastFingerprint: string | null = null;
  private identityQueue: Promise<unknown> = Promise.resolve();
  private inflightCustomerInfo: { appUserId: string; promise: Promise<CustomerInfo> } | null = null;
  /** Depolama anahtarına göre bellekteki önbellek kayıtları. */
  private memoryCache: Record<string, CacheEntry<unknown>> = {};
  private readonly country: string | null;
  private readonly appVersion: string | null;
  private readonly events: PaywallEventQueue;
  private readonly verifier: ResponseVerifier;
  private readonly testStore: boolean;
  private readonly checkouts: CheckoutController;
  /** `offeringId\npackageId` → son `purchase_started` olayının paywall bağlamı. */
  private readonly startedPaywalls = new Map<string, { context: PurchaseEventContext; at: number }>();

  private customPaywallVariables: Record<string, string> = {};

  private constructor(config: MonaryoConfig) {
    if (config.logLevel !== undefined) setLogLevel(config.logLevel);
    const apiKey = assertPublicKey(config.apiKey);
    const appUserId = config.appUserId === undefined ? undefined : assertAppUserId(config.appUserId, { allowAnonymous: true });
    if (config.useTestStore !== undefined && typeof config.useTestStore !== 'boolean') {
      throw new MonaryoError({ code: 'configuration_error', status: 0, message: 'Monaryo: useTestStore boolean olmalı' });
    }
    this.testStore = config.useTestStore === true;
    this.storage = config.storage ?? createDefaultStorage();
    this.verifier = new ResponseVerifier({
      mode: normalizeVerificationMode(config.entitlementVerification),
      embeddedKeys: normalizeSigningPublicKeys(config.signingPublicKeys),
      store: {
        read: () => this.safeGet(STORAGE_KEYS.signingKeys),
        write: (value) => this.safeSet(STORAGE_KEYS.signingKeys, value),
      },
      // Anahtar ucu kimlik doğrulama istemez ve imzasızdır; Authorization başlığı zararsızdır.
      fetchKeys: () => this.http.request('GET', '/sdk/v1/keys', { unsigned: true }),
    });
    this.http = new HttpClient({
      apiKey,
      platform: 'web',
      baseUrl: config.baseUrl,
      fetch: config.fetch,
      timeoutMs: config.timeoutMs,
      retryBaseDelayMs: config.retryBaseDelayMs,
      verifier: this.verifier,
    });
    this.country = config.country === undefined ? detectBrowserCountry() : normalizeCountry(config.country);
    this.appVersion = normalizeAppVersion(config.appVersion);
    this.events = new PaywallEventQueue(this.http, {
      read: () => this.safeGet(STORAGE_KEYS.paywallEvents),
      write: (value) => this.safeSet(STORAGE_KEYS.paywallEvents, value),
    });
    this.checkouts = new CheckoutController(
      {
        http: this.http,
        appUserId: () => this.getAppUserId(),
        read: () => this.safeGet(STORAGE_KEYS.checkout),
        write: (value) => this.safeSet(STORAGE_KEYS.checkout, value),
        remove: () => this.safeRemove(STORAGE_KEYS.checkout),
        exclusive: (task) => this.exclusive(task),
        accept: (info) => this.acceptCheckout(info),
        report: (report) =>
          this.trackPurchaseEvent(report.type, {
            appUserId: report.appUserId,
            store: report.provider,
            productId: report.productId,
            context: report.context,
            error: report.error,
          }),
      },
      {
        checkout: config.checkout,
        successUrl: config.successUrl,
        cancelUrl: config.cancelUrl,
        openCheckoutUrl: config.openCheckoutUrl,
        pollIntervalMs: config.checkoutPollIntervalMs,
        pollTimeoutMs: config.checkoutPollTimeoutMs,
      },
    );
    this.ready = this.initIdentity(appUserId);
    if (!this.testStore) {
      // Ödemeden dönüş ya da yarım kalan oturum. Hata burada yutulur; `resumeCheckout()` yeniden çağrılınca görülür.
      this.checkouts.resume().catch(() => undefined);
    }
    // Önceki oturumlardan kalan olaylar açılışta, sonra bağlantı her geldiğinde yeniden gönderilir.
    void this.ready.then(() => this.flushPendingEvents());
    const target = globalThis as { addEventListener?: (type: string, listener: () => void) => void };
    if (typeof target.addEventListener === 'function') {
      target.addEventListener('online', () => void this.flushPendingEvents());
    }
  }

  /** SDK'yı yapılandırır ve paylaşılan örneği döndürür. Yeniden çağrılırsa paylaşılan örnek değişir. */
  static configure(config: MonaryoConfig): Monaryo {
    const instance = new Monaryo(config);
    Monaryo.sharedInstance = instance;
    return instance;
  }

  /** `configure` ile oluşturulan örnek. Yapılandırılmadıysa hata fırlatır. */
  static get shared(): Monaryo {
    if (!Monaryo.sharedInstance) {
      throw new MonaryoError({ code: 'configuration_error', status: 0, message: 'Monaryo: önce Monaryo.configure(...) çağrılmalı' });
    }
    return Monaryo.sharedInstance;
  }

  static get isConfigured(): boolean {
    return Monaryo.sharedInstance !== null;
  }

  /** Konsola yazılan günlüğün düzeyi; varsayılan `warn`. `configure` öncesinde de ayarlanabilir. */
  static get logLevel(): LogLevel {
    return getLogLevel();
  }

  /** @throws {MonaryoError} Düzey bilinmiyorsa `configuration_error`. */
  static set logLevel(level: LogLevel) {
    setLogLevel(level);
  }

  /** Test Store açık mı (`useTestStore: true`)? */
  get usesTestStore(): boolean {
    return this.testStore;
  }

  /** Etkin imza doğrulama kipi. */
  get entitlementVerification(): EntitlementVerificationMode {
    return this.verifier.mode;
  }

  /** Geçerli kullanıcı kimliği (anonim olabilir). */
  async getAppUserId(): Promise<string> {
    await this.ready;
    return this.currentAppUserId;
  }

  /** Geçerli kimlik anonim mi? */
  async isAnonymous(): Promise<boolean> {
    return isAnonymousAppUserId(await this.getAppUserId());
  }

  /**
   * Abonenin haklarını döndürür. 5 dakikadan taze önbellek varsa ağa gitmez;
   * ağ ya da sunucu geçici olarak erişilemezse önbellekteki son değeri döndürür. Kayıt üç günden
   * eskiyse süresi dolmuş haklar etkin sayılmaz.
   */
  async getCustomerInfo(options: FetchOptions = {}): Promise<CustomerInfo> {
    await this.ready;
    const appUserId = this.currentAppUserId;
    const cached = await this.readCache('customerInfo', appUserId);
    if (!options.forceRefresh && cached && this.isFresh(cached)) return cached.value;
    try {
      return await this.fetchCustomerInfo(appUserId);
    } catch (error) {
      if (cached && isTransientError(error)) {
        const info = withoutExpiredEntitlements(cached);
        // Süresi dolduğu için kapanan hak dinleyicilere de bildirilir.
        if (appUserId === this.currentAppUserId) this.emit(info);
        return info;
      }
      throw error;
    }
  }

  /** Geçerli kullanıcının cihazda saklanan son bilgisi; ağa çıkılmaz ve tazeliğine bakılmaz. Kayıt yoksa `null`. */
  async getCachedCustomerInfo(): Promise<CustomerInfo | null> {
    await this.ready;
    const cached = await this.readCache('customerInfo', this.currentAppUserId);
    return cached ? withoutExpiredEntitlements(cached) : null;
  }

  /**
   * Teklifleri, paketlerin mağaza ürün kimliklerini, web fiyatlarını (`Package.webProduct`) ve varsa paywall belgesini
   * döndürür.
   * Önbellek ve çevrimdışı davranışı `getCustomerInfo` ile aynıdır; taze önbellek yalnız aynı `country`/`appVersion`
   * sorgusu için kullanılır, ağ yoksa son başarılı yanıt (paywall belgesiyle) döner.
   *
   * @throws {MonaryoError} `country`, `appVersion` ya da `placement` geçersizse `validation_failed` (status 0).
   */
  async getOfferings(options: OfferingsOptions = {}): Promise<Offerings> {
    const country = options.country === undefined ? this.country : normalizeCountry(options.country);
    const appVersion = options.appVersion === undefined ? this.appVersion : normalizeAppVersion(options.appVersion);
    const placement = options.placement ?? null;
    if (placement !== null && (typeof placement !== 'string' || placement.trim() === '')) invalidQuery('placement', 'boş olmayan metin olmalı');
    await this.ready;
    const appUserId = this.currentAppUserId;
    const query: Record<string, string> = { appUserId };
    if (country !== null) query['country'] = country;
    if (appVersion !== null) query['appVersion'] = appVersion;
    if (placement !== null) query['placement'] = placement;
    const queryKey = JSON.stringify([country, appVersion]);
    const cached = await this.readCache('offerings', appUserId, placement);
    if (!options.forceRefresh && cached && (cached.queryKey ?? JSON.stringify([null, null])) === queryKey && this.isFresh(cached)) {
      return this.presentOfferings(cached.value);
    }
    try {
      const body = await this.http.request('GET', '/sdk/v1/offerings', { query });
      let offerings: Offerings;
      try {
        offerings = parseOfferingsResponse(body);
      } catch (error) {
        toParseFailure(error);
      }
      if (appUserId === this.currentAppUserId) await this.writeCache('offerings', appUserId, offerings, queryKey, placement);
      return this.presentOfferings(offerings);
    } catch (error) {
      if (cached && isTransientError(error)) return this.presentOfferings(cached.value);
      throw error;
    }
  }

  /**
   * Yayındaki karşılama akışını döndürür (`GET /sdk/v1/flows/{flowId}`, sözleşme 3.13). Önbelleğe alınmaz; hata durumunda
   * uygulama kendi ilk ekranıyla sürmelidir. Çizmek için `renderFlow`, tam ekran açmak için `presentFlow` kullanılır.
   *
   * @throws {MonaryoError} Kimlik geçersizse `validation_failed` (status 0); akış yayında değilse `flow_not_found`; belge
   *   çözülemezse `unsupported_flow_schema` ya da `invalid_flow_document`; ağ yoksa `network_error`.
   */
  async getFlow(flowId: string): Promise<MonaryoFlow> {
    if (typeof flowId !== 'string' || !FLOW_ID_PATTERN.test(flowId)) invalidQuery('flowId', `${FLOW_ID_PATTERN.source} biçiminde olmalı`);
    const body = await this.http.request('GET', `/sdk/v1/flows/${flowId}`);
    try {
      return parseFlowResponse(body);
    } catch (error) {
      toParseFailure(error);
    }
  }

  /**
   * Uygulamada kayıtlı etkin mağaza tekliflerini ve geçerli abonenin uygunluğunu döndürür
   * (`GET /sdk/v1/offers`, sözleşme 3.8.1). Uygunluk aboneye göre değiştiği için önbelleğe alınmaz.
   *
   * Web'de mağaza satın alması olmadığından teklifle satın alma (`purchase(package, offer)`) yoktur; teklif kodu
   * (`offer_code`) için `openOfferCodeRedemption(offer)` kullanılır.
   *
   * @throws {MonaryoError} `productId` boş ya da metin değilse `validation_failed` (status 0).
   */
  async getOffers(productId?: string): Promise<StoreOffer[]> {
    if (productId !== undefined && (typeof productId !== 'string' || productId.trim() === '')) {
      invalidQuery('productId', 'boş olmayan metin olmalı');
    }
    await this.ready;
    const query: Record<string, string> = { appUserId: this.currentAppUserId };
    if (productId !== undefined) query['productId'] = productId.trim();
    const body = await this.http.request('GET', '/sdk/v1/offers', { query });
    try {
      return parseOffersResponse(body);
    } catch (error) {
      toParseFailure(error);
    }
  }

  /**
   * Teklif kodunun (`offer_code`) kullanım adresini döndürür ve tarayıcıda yeni sekmede açar
   * (`noopener,noreferrer`). Adres `redemptionUrl`'dir; Google teklifinde yoksa
   * `https://play.google.com/redeem?code=<kod>` kurulur. Apple imzası gerekmez.
   *
   * @throws {MonaryoError} Teklif `offer_code` değilse `validation_failed`; abone uygun değilse ya da kod/adres
   *   yoksa `offer_not_eligible` (status 0).
   */
  openOfferCodeRedemption(offer: StoreOffer, options: OpenOfferCodeRedemptionOptions = {}): string {
    if (!offer || offer.kind !== 'offer_code') {
      throw new MonaryoError({
        code: 'validation_failed',
        status: 0,
        message: 'Monaryo: yalnız offer_code türündeki teklifler kullanılabilir',
        fields: { kind: 'offer_code_required' },
      });
    }
    const url = offerRedemptionUrl(offer);
    if (!offer.isEligible || url === null) {
      throw new MonaryoError({ code: 'offer_not_eligible', status: 0, message: 'Monaryo: abone bu teklif kodu için uygun değil ya da kullanım adresi yok' });
    }
    const view = globalThis as { window?: unknown; open?: (url: string, target: string, features: string) => unknown };
    if (options.open !== false && typeof view.window !== 'undefined' && typeof view.open === 'function') {
      view.open(url, '_blank', 'noopener,noreferrer');
    }
    return url;
  }

  /**
   * Paketi satın alır.
   *
   * **Web ödemesi** (paketin `webProduct` alanı varsa): ödeme oturumu açılır ve sağlayıcı sayfasına gidilir.
   * - `redirect` (varsayılan): sayfadan ayrılınır, bu yüzden söz (promise) normalde sonuçlanmaz; dönüşte
   *   `resumeCheckout()` sonucu verir. Kullanıcı "geri" ile dönerse `purchase_cancelled` fırlatılır.
   * - `popup` ve `openCheckoutUrl`: sonuç burada beklenir. Yeni pencere için yöntemi doğrudan tıklama işleyicisinde
   *   çağırın. Pencere kapatılırsa ya da `signal` iptal edilirse `purchase_cancelled` fırlatılır.
   *
   * Aynı ödeme için açık oturum varsa yenisi açılmaz. Sonuç her zaman sunucudan doğrulanır.
   *
   * **Test Store** açıkken (`useTestStore: true`) `POST /sdk/v1/test-store/purchases` ile test satın alması yapılır ve
   * `options` yok sayılır. Dönem paket kimliğinden türetilir (`$annual` → `P1Y` … `$weekly` → `P1W`).
   *
   * Denemenin sonucu (`purchase_completed`, `purchase_cancelled`, `purchase_pending`, `purchase_failed`; sözleşme 3.6.1)
   * olay kuyruğuna kendiliğinden yazılır; olayın gönderilememesi satın almanın sonucunu değiştirmez. Hatadaki
   * `failureReason` nedeni verir: `cancelled` ise hata göstermeyin, `pending` ise hak sonra açılır.
   *
   * @throws {MonaryoError} Paketin web fiyatı yoksa `store_not_available`; vazgeçilirse `purchase_cancelled`; ödeme süresi
   *   içinde sonuçlanmazsa `payment_pending`; ödeme başarısızsa `store_error`; sunucu kodları `buyer_required`,
   *   `already_subscribed`, `return_url_not_allowed`, `web_payments_not_configured`; `options.couponCode` uygulanamazsa
   *   `coupon_…` kodları (ör. `coupon_invalid`, `coupon_expired`, `coupon_not_applicable`). Test Store'da
   *   `product_not_available` ve `test_store_disabled`.
   */
  purchase(pkg: Package, options: PurchaseOptions = {}): Promise<PurchaseResult> {
    if (!this.testStore && pkg?.webProduct) return this.checkouts.purchase(pkg, options, this.purchaseContext(pkg));
    if (!this.testStore) {
      return Promise.reject(
        new MonaryoError({
          code: 'store_not_available',
          status: 0,
          message:
            "Monaryo: paketin web fiyatı yok. Konsolda bir ödeme sağlayıcısı bağlayıp ürünü eşleyin ya da test için useTestStore: true kullanın.",
        }),
      );
    }
    const productId = pkg?.product?.identifier ?? (pkg ? testStoreProductId(pkg.platformProductIds ?? {}) : null);
    if (!pkg || productId === null) {
      return Promise.reject(
        new MonaryoError({
          code: 'product_not_available',
          status: 0,
          message: `Monaryo: "${pkg?.identifier ?? ''}" paketinin mağaza ürünü tanımlı değil`,
          failureReason: 'product_not_available',
        }),
      );
    }
    const context = this.purchaseContext(pkg);
    let buyer = '';
    const attempt = this.exclusive(async () => {
      await this.ready;
      const appUserId = this.currentAppUserId;
      buyer = appUserId;
      const body: Record<string, string> = { appUserId, productId, presentedOfferingId: pkg.offeringIdentifier };
      const period = testStorePeriod(pkg.identifier);
      if (period !== null) body['period'] = period;
      const response = await this.http.requestVerified('POST', '/sdk/v1/test-store/purchases', { body, idempotencyKey: uuidV4() });
      let parsed: ReturnType<typeof parseTestStorePurchaseResponse>;
      try {
        parsed = parseTestStorePurchaseResponse(response.body);
      } catch (error) {
        toParseFailure(error);
      }
      const customerInfo: CustomerInfo = { ...parsed.customerInfo, verification: response.verification };
      if (appUserId === this.currentAppUserId) {
        await this.writeCache('customerInfo', appUserId, customerInfo);
        this.emit(customerInfo);
      }
      return { customerInfo, productIdentifier: productId, transaction: parsed.transaction };
    });
    return attempt.then(
      (result) => {
        this.trackPurchaseEvent('purchase_completed', { appUserId: buyer, store: 'test', productId, context });
        return result;
      },
      (error: unknown) => {
        const type = error instanceof MonaryoError ? purchaseOutcomeOf(error) : null;
        if (type !== null) this.trackPurchaseEvent(type, { appUserId: buyer, store: 'test', productId, context, error: error as MonaryoError });
        throw error;
      },
    );
  }

  /**
   * Web ödemesinden dönüşün sonucunu verir (sözleşme 3.11.6). `configure` sırasında kendiliğinden başlar; bu çağrı aynı
   * sonucu döndürür. Dönüş adresindeki `monaryo_checkout` parametresi ödeme kanıtı değildir: durum sunucudan sorulur ve
   * kesinleşince parametre adres çubuğundan kaldırılır.
   *
   * Ödemeden dönülmediyse `null`; yarım kalan bir oturum varsa durumu bir kez sorulur (`pending` olabilir).
   */
  resumeCheckout(): Promise<ResumeCheckoutResult | null> {
    if (this.testStore) return Promise.resolve(null);
    return this.checkouts.resume();
  }

  /**
   * Satın alımları geri yükler. Web'de cihazda mağaza işlemi olmadığı için (Test Store dahil) işlemler sunucudadır;
   * geri yükleme `CustomerInfo` değerini sunucudan zorla yenilemektir.
   *
   * Test Store açıkken sonuç `restore_completed` ya da `restore_failed` olayıyla bildirilir (`store: test`). Web
   * ödemesinde geri yüklemenin mağazası belli olmadığından olay gönderilmez.
   */
  restorePurchases(): Promise<CustomerInfo> {
    const restore = this.getCustomerInfo({ forceRefresh: true });
    if (!this.testStore) return restore;
    return restore.then(
      (info) => {
        this.trackPurchaseEvent('restore_completed', { appUserId: info.appUserId, store: 'test' });
        return info;
      },
      (error: unknown) => {
        if (error instanceof MonaryoError) this.trackPurchaseEvent('restore_failed', { appUserId: this.currentAppUserId, store: 'test', error });
        throw error;
      },
    );
  }

  /**
   * Geçerli (genellikle anonim) kimliği gerçek kimliğe bağlar (`/identify`).
   * Aynı kimlikle çağrılırsa yalnız güncel `CustomerInfo` döner.
   */
  logIn(appUserId: string): Promise<LogInResult> {
    const newAppUserId = assertAppUserId(appUserId, { allowAnonymous: false });
    return this.exclusive(async () => {
      await this.ready;
      const current = this.currentAppUserId;
      if (newAppUserId === current) {
        return { customerInfo: await this.getCustomerInfo(), created: false };
      }
      const response = await this.http.requestVerified('POST', `/sdk/v1/subscribers/${encodeURIComponent(current)}/identify`, {
        body: { newAppUserId },
      });
      let result: LogInResult;
      try {
        result = parseIdentifyResponse(response.body);
      } catch (error) {
        toParseFailure(error);
      }
      result = { ...result, customerInfo: { ...result.customerInfo, verification: response.verification } };
      await this.switchIdentity(newAppUserId);
      await this.writeCache('customerInfo', newAppUserId, result.customerInfo);
      this.emit(result.customerInfo);
      return result;
    });
  }

  /** Yeni bir anonim kimlik üretir, önbelleği temizler ve yeni kimliğin `CustomerInfo` değerini döndürür. */
  logOut(): Promise<CustomerInfo> {
    return this.exclusive(async () => {
      await this.ready;
      await this.switchIdentity(generateAnonymousAppUserId());
      // Yarım kalan ödeme oturumu önceki kullanıcıya aittir; ödenirse hak sunucuda onun hesabına yazılır.
      await this.safeRemove(STORAGE_KEYS.checkout);
      this.checkouts.clearResult();
      this.customPaywallVariables = {};
      return this.fetchCustomerInfo(this.currentAppUserId);
    });
  }

  /**
   * Satın alma bağlantısında kimliksiz ödeyen alıcının hakkını geçerli kullanıcıya bağlar (sözleşme 3.16). Kod tek
   * kullanımlıktır; aynı kullanıcıyla yeniden çağırmak zararsızdır.
   *
   * @param codeOrUrl Alıcının ödeme sonuç sayfasında gördüğü kod ya da o sayfadaki düğmenin açtığı adres (`monaryo_code`
   *   parametresini taşır). Büyük küçük harf, boşluk ve tire fark etmez.
   * @throws {MonaryoError} `redemption_code_invalid`, `redemption_code_expired`, `redemption_code_used`, `rate_limited`;
   *   kod yoksa istek gönderilmeden `validation_failed` (status 0).
   */
  async redeemWebPurchase(codeOrUrl: string): Promise<CustomerInfo> {
    const code = webRedemptionCode(codeOrUrl);
    // Kimlik değişimi sürerken eski kimliğe bağlanmaması için kimlik işlemleriyle sıralanır.
    return this.exclusive(async () => {
      await this.ready;
      const appUserId = this.currentAppUserId;
      const response = await this.http.requestVerified('POST', '/sdk/v1/web-redemptions', {
        body: { appUserId, code },
        retryNetworkErrors: true,
      });
      let info: CustomerInfo;
      try {
        info = { ...parseSubscriberResponse(response.body), verification: response.verification };
      } catch (error) {
        toParseFailure(error);
      }
      await this.writeCache('customerInfo', appUserId, info);
      this.emit(info);
      return info;
    });
  }

  /**
   * Geçerli abonenin sanal para bakiyelerini sunucudan okur (sözleşme 3.10.1). Eski bakiye yanıltıcı olacağından
   * önbelleğe alınmaz ve ağ yoksa hata fırlatılır. Satın almadan sonra bakiyeyi yenilemek için `purchase` sonucunda ya
   * da `subscribe` dinleyicisinde yeniden çağırın.
   */
  async getWallet(): Promise<Wallet> {
    await this.ready;
    const response = await this.http.requestVerified('GET', walletPath('/sdk/v1', this.currentAppUserId));
    return { ...parseWalletBody(() => parseWallet(response.body)), verification: response.verification };
  }

  /**
   * Cüzdan hareketlerini yeniden eskiye sayfalar (sözleşme 3.10.3). Sonraki sayfa için dönen `nextCursor` değeri
   * `cursor` olarak verilir; `null` ise son sayfadır.
   *
   * @throws {MonaryoError} Seçenek geçersizse `validation_failed` (status 0).
   */
  async getWalletTransactions(options: WalletTransactionsOptions = {}): Promise<WalletTransactionPage> {
    const query = walletTransactionsQuery(options);
    await this.ready;
    return fetchWalletPage(this.http, walletPath('/sdk/v1', this.currentAppUserId), query);
  }

  /**
   * Geçerli abonenin cüzdanından harcar (sözleşme 3.10.2). `Idempotency-Key` çağrı başına bir kez üretilir ve otomatik
   * yeniden denemelerde aynı kalır. Harcama çevrimdışı kuyruğa alınmaz ve yerel bakiye tahmin edilmez.
   *
   * Sonuç belirsiz kalırsa (`network_error`, `timeout`, 5xx) aynı girdiyi hatadaki `idempotencyKey` ile, kimlik
   * değişmeden yeniden gönderin; sunucu harcamayı en çok bir kez uygular.
   *
   * @throws {MonaryoError} `insufficient_balance`, `client_spend_disabled`, `currency_not_found`,
   *   `idempotency_key_reused`; geçersiz girdide istek gönderilmeden `validation_failed` (status 0).
   */
  async spendCurrency(input: SpendCurrencyInput): Promise<WalletOperation> {
    const { body, idempotencyKey } = prepareWalletChange(input);
    // Kimlik değişimi sürerken eski kimlikten harcanmaması için kimlik işlemleriyle sıralanır.
    return this.exclusive(async () => {
      await this.ready;
      return sendWalletChange(this.http, `${walletPath('/sdk/v1', this.currentAppUserId)}/spend`, body, idempotencyKey);
    });
  }

  /**
   * Geçerli kimliğin (anonim olabilir) özniteliklerini yazar (sözleşme bölüm 3.5).
   * Değeri `null` olan öznitelik silinir. Rezerve olmayan `$` anahtarları (`$ip` dahil),
   * desene uymayan anahtarlar, 500 karakteri aşan değerler ve 50'den fazla anahtar istemcide reddedilir.
   *
   * @throws {MonaryoError} Doğrulama hatasında `validation_failed` (status 0).
   */
  async setAttributes(attributes: SubscriberAttributes): Promise<SetAttributesResult> {
    const body = { attributes: validateAttributes(attributes) };
    // Kimlik değişimi sürerken eski kimliğe yazılmaması için kimlik işlemleriyle sıralanır.
    return this.exclusive(async () => {
      await this.ready;
      const response = await this.http.request('POST', attributesPath(this.currentAppUserId), { body });
      try {
        return parseSetAttributesResponse(response);
      } catch (error) {
        toParseFailure(error);
      }
    });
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

  /**
   * Paywall metinlerindeki özel değişkenlerin (`{{custom.ad}}`) değerlerini belirler; önceki değerlerin yerine geçer.
   * Değerler düz metin olarak yazılır, yalnız bellekte tutulur, sunucuya gönderilmez ve `logOut` ile silinir. Paywall
   * çizilmeden önce çağırın. Adı biçime uymayan (`^[a-z][A-Za-z0-9_]{0,31}$`) ya da boş değer yok sayılır; onun yerine
   * belgedeki varsayılan metin kullanılır.
   */
  setPaywallVariables(variables: PaywallVariables): void {
    this.customPaywallVariables = sanitizePaywallVariables(variables);
  }

  /** `setPaywallVariables` ile verilen geçerli değerler. */
  get paywallVariables(): Readonly<Record<string, string>> {
    return this.customPaywallVariables;
  }

  /** Paywall görünürlük koşullarının karşılaştırdığı ülke; `getOfferings` isteğinde gönderilenle aynıdır. */
  get paywallCountry(): string | null {
    return this.country;
  }

  /**
   * Paywall olayını (sözleşme 3.6) geçerli kimlikle kuyruğa ekler ve kuyruğu göndermeyi dener.
   * Olay önce cihazda saklanır (en çok 100); ağ yoksa ya da sunucu geçici hata verirse aynı `id` ile sonra
   * yeniden gönderilir. Ağ hatası fırlatılmaz; kuyruğa alınan olay döner.
   *
   * Satın alma denemesi olayları da (`purchase_completed`, `purchase_cancelled`, `purchase_pending`, `purchase_failed`,
   * `restore_completed`, `restore_failed`; sözleşme 3.6.1) buradan gönderilir. `purchase` bu olayları kendisi yazar;
   * yalnız satın almayı kendiniz yürütüyorsanız (ör. `renderPaywall` için `onPurchase`) çağırın, yoksa olay iki kez sayılır.
   *
   * @throws {MonaryoError} Girdi geçersizse `validation_failed` (status 0); ör. `purchase_started` için `packageId`,
   *   `purchase_failed` için `errorCode` yok ya da `store` bilinmiyor.
   */
  trackPaywallEvent(input: PaywallEventInput): Promise<PaywallEvent>;
  trackPaywallEvent(input: PurchaseEventInput): Promise<PurchaseEvent>;
  async trackPaywallEvent(input: PaywallEventInput | PurchaseEventInput): Promise<PaywallEvent | PurchaseEvent> {
    let event: PaywallEvent | PurchaseEvent;
    if (isPurchaseEventInput(input)) {
      await this.ready;
      event = createPurchaseEvent(input, this.currentAppUserId);
    } else {
      // Doğrulama ve bağlamın hatırlanması ilk `await`ten öncedir: hazır paywall bu olayı beklemeden satın almayı başlatır.
      const draft = createPaywallEvent(input, '');
      if (draft.type === 'purchase_started') this.rememberStartedPaywall(draft);
      await this.ready;
      event = { ...draft, appUserId: this.currentAppUserId };
    }
    await this.events.enqueue(event);
    await this.events.flush();
    return event;
  }

  /**
   * Karşılama akışı olayını (sözleşme 3.13.2) paywall olaylarıyla aynı kuyruğa ekler ve göndermeyi dener. `renderFlow` ve
   * `presentFlow` kendiliğinden çağırır; yalnız kendi çizicinizde kullanın.
   *
   * @throws {MonaryoError} Girdi geçersizse `validation_failed` (status 0).
   */
  async trackFlowEvent(input: FlowEventInput): Promise<FlowEvent> {
    await this.ready;
    const event = createFlowEvent(input, this.currentAppUserId);
    await this.events.enqueue(event);
    await this.events.flush();
    return event;
  }

  /**
   * Konsoldaki iptal ve iade akışını bu satın alıma ve kullanıcıya göre çözülmüş olarak okur
   * (`GET /sdk/v1/customer-center`, sözleşme 3.14.1). `renderCustomerCenter` kendiliğinden çağırır. Teklif uygunluğu her
   * istekte yeniden hesaplandığından önbelleğe alınmaz.
   *
   * @throws {MonaryoError} Ağ yoksa `network_error`; girdi geçersizse sunucudan `validation_failed`.
   */
  async getCustomerCenterConfig(options: { target: CustomerCenterTarget; sessionId: string; locale?: string }): Promise<CustomerCenterConfig> {
    await this.ready;
    const query: Record<string, string> = {
      appUserId: this.currentAppUserId,
      store: options.target.store,
      productId: options.target.productId,
      sessionId: options.sessionId,
    };
    if (options.locale) query['locale'] = options.locale;
    const body = await this.http.request('GET', '/sdk/v1/customer-center', { query });
    try {
      return parseCustomerCenterConfig(body);
    } catch (error) {
      toParseFailure(error);
    }
  }

  /**
   * Customer Center olayını (sözleşme 3.14.3) paywall olaylarıyla aynı kalıcı kuyruğa ekler; gönderim arka planda yapılır.
   * `renderCustomerCenter` kendiliğinden çağırır; yalnız kendi çizicinizde kullanın.
   *
   * @throws {MonaryoError} Girdi geçersizse `validation_failed` (status 0).
   */
  async trackCustomerCenterEvent(input: CustomerCenterEventInput): Promise<CustomerCenterEvent> {
    await this.ready;
    const event = createCustomerCenterEvent(input, this.currentAppUserId);
    await this.events.enqueue(event);
    // Kullanıcı hemen mağaza sayfasına gider; ağ beklenmez, gönderilemeyen olay kuyrukta kalır.
    this.events.flush().catch((error: unknown) => log.warn(`Monaryo: ${event.type} olayı gönderilemedi`, error));
    return event;
  }

  /**
   * İade yerine sunulan süreli erişimi ister (sözleşme 3.14.2) ve güncel aboneyi döndürür. Aynı oturumun tekrarı yeni hak
   * vermez.
   *
   * @throws {MonaryoError} Abone uygun değilse `offer_not_eligible` (403).
   */
  async claimCustomerCenterAccess(options: { target: CustomerCenterTarget; sessionId: string; offerId: string }): Promise<CustomerInfo> {
    await this.ready;
    await this.http.request('POST', '/sdk/v1/customer-center/promotional-access', {
      body: {
        appUserId: this.currentAppUserId,
        sessionId: options.sessionId,
        offerId: options.offerId,
        store: options.target.store,
        productId: options.target.productId,
      },
    });
    return this.getCustomerInfo({ forceRefresh: true });
  }

  /** Kuyruktaki paywall, satın alma ve akış olaylarını hemen göndermeyi dener. Hata fırlatmaz; gönderilen/düşürülen/kalan sayıları döndürür. */
  async flushPaywallEvents(): Promise<FlushPaywallEventsResult> {
    await this.ready;
    return this.events.flush();
  }

  /** Gönderilmeyi bekleyen paywall, satın alma ve akış olayı sayısı. */
  async pendingPaywallEventCount(): Promise<number> {
    await this.ready;
    return this.events.size();
  }

  /**
   * `CustomerInfo` değiştiğinde çağrılacak dinleyiciyi ekler. Dönen fonksiyon aboneliği kaldırır.
   * Yalnız içerik değiştiğinde bildirilir; aynı veri tekrar geldiğinde bildirim yapılmaz.
   */
  subscribe(listener: CustomerInfoListener): () => void {
    if (typeof listener !== 'function') {
      throw new MonaryoError({ code: 'configuration_error', status: 0, message: 'Monaryo: subscribe bir fonksiyon bekler' });
    }
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  }

  private async initIdentity(configured: string | undefined): Promise<void> {
    if (configured !== undefined) {
      this.currentAppUserId = configured;
      await this.safeSet(STORAGE_KEYS.appUserId, configured);
      return;
    }
    const stored = await this.safeGet(STORAGE_KEYS.appUserId);
    if (stored !== null && (isValidAppUserId(stored) || isValidAnonymousAppUserId(stored))) {
      this.currentAppUserId = stored;
      return;
    }
    this.currentAppUserId = generateAnonymousAppUserId();
    await this.safeSet(STORAGE_KEYS.appUserId, this.currentAppUserId);
  }

  private rememberStartedPaywall(event: PaywallEvent): void {
    const context: PurchaseEventContext = { paywallId: event.paywallId };
    if (event.paywallVersion !== undefined) context.paywallVersion = event.paywallVersion;
    if (event.experimentId !== undefined) context.experimentId = event.experimentId;
    if (event.variant !== undefined) context.variant = event.variant;
    if (event.placement !== undefined) context.placement = event.placement;
    if (event.locale !== undefined) context.locale = event.locale;
    this.startedPaywalls.set(`${event.offeringId}\n${event.packageId ?? ''}`, { context, at: Date.now() });
  }

  /** Denemenin paket bağlamı; satın alma az önce bir paywall'dan başladıysa o paywall'un bağlamıyla. Bağlam bir kez kullanılır. */
  private purchaseContext(pkg: Package): PurchaseEventContext {
    const key = `${pkg.offeringIdentifier}\n${pkg.identifier}`;
    const started = this.startedPaywalls.get(key);
    this.startedPaywalls.delete(key);
    const age = started ? Date.now() - started.at : -1;
    const context: PurchaseEventContext = started && age >= 0 && age <= STARTED_PAYWALL_TTL_MS ? { ...started.context } : {};
    context.offeringId = pkg.offeringIdentifier;
    context.packageId = pkg.identifier;
    return context;
  }

  /**
   * Satın alma ya da geri yükleme denemesinin sonucunu kuyruğa yazar ve göndermeyi dener (sözleşme 3.6.1). Hata
   * fırlatmaz ve beklenmez: kuyruk süren bir gönderimin arkasında bekleyebilir, olay ise denemenin sonucunu ne
   * değiştirmeli ne geciktirmelidir.
   */
  private trackPurchaseEvent(
    type: PurchaseEventType,
    details: { appUserId: string; store: string; productId?: string; context?: PurchaseEventContext; error?: MonaryoError | undefined },
  ): void {
    const failure = (error: unknown) => log.warn(`Monaryo: ${type} olayı kaydedilemedi`, error);
    try {
      // Sağlayıcı bilinmiyorsa (ör. ileride eklenen bir sağlayıcı) sunucu olayı reddeder; gönderilmez.
      if (!isPurchaseEventStore(details.store) || details.appUserId === '') return;
      const failed = type === 'purchase_failed' || type === 'restore_failed';
      const input: PurchaseEventInput = { ...details.context, type, store: details.store };
      if (details.productId !== undefined) input.productId = details.productId;
      if (failed) {
        input.errorCode = details.error ? purchaseErrorCodeOf(details.error) : 'store_problem';
        const storeCode = sanitizeStoreCode(details.error?.storeCode);
        if (storeCode !== null) input.storeCode = storeCode;
      }
      const event = createPurchaseEvent(input, details.appUserId);
      this.events
        .enqueue(event)
        .then(() => {
          log.debug(`Monaryo: ${type} olayı kuyruğa alındı`);
          return this.events.flush();
        })
        .catch(failure);
    } catch (error) {
      failure(error);
    }
  }

  private async flushPendingEvents(): Promise<void> {
    // Boş kuyrukta istek yapılmaz; gönderim kuyruk sırasına girer, sonraki işlemler bunu bekler.
    await this.events.flush();
  }

  private fetchCustomerInfo(appUserId: string): Promise<CustomerInfo> {
    // Aynı kimlik için eşzamanlı çağrılar tek ağ isteğini paylaşır.
    if (this.inflightCustomerInfo?.appUserId === appUserId) return this.inflightCustomerInfo.promise;
    const promise = (async () => {
      const response = await this.http.requestVerified('GET', `/sdk/v1/subscribers/${encodeURIComponent(appUserId)}`);
      let info: CustomerInfo;
      try {
        info = { ...parseSubscriberResponse(response.body), verification: response.verification };
      } catch (error) {
        toParseFailure(error);
      }
      // İstek sürerken kimlik değiştiyse eski kullanıcının verisi kaydedilmez ve bildirilmez.
      if (appUserId === this.currentAppUserId) {
        // Ödeme tamamlanmadan önce yola çıkan eski yanıt, sonra yazılan güncel hakları ezmemeli.
        const stored = this.memoryCache[STORAGE_KEYS.customerInfo] as CacheEntry<CustomerInfo> | undefined;
        if (stored?.appUserId === appUserId && Date.parse(stored.value.requestedAt) > Date.parse(info.requestedAt)) return stored.value;
        await this.writeCache('customerInfo', appUserId, info);
        this.emit(info);
      }
      return info;
    })();
    this.inflightCustomerInfo = { appUserId, promise };
    const clear = () => {
      if (this.inflightCustomerInfo?.promise === promise) this.inflightCustomerInfo = null;
    };
    promise.then(clear, clear);
    return promise;
  }

  private async switchIdentity(appUserId: string): Promise<void> {
    this.currentAppUserId = appUserId;
    this.memoryCache = {};
    await this.safeSet(STORAGE_KEYS.appUserId, appUserId);
    await this.safeRemove(STORAGE_KEYS.customerInfo);
    await this.safeRemove(STORAGE_KEYS.offerings);
    for (const placement of await this.cachedPlacements()) await this.safeRemove(cacheKey('offerings', placement));
    await this.safeRemove(STORAGE_KEYS.placements);
  }

  /** Teklif önbelleği bulunan yerleşimler, en eskiden en yeniye. */
  private async cachedPlacements(): Promise<string[]> {
    const raw = await this.safeGet(STORAGE_KEYS.placements);
    if (raw === null) return [];
    try {
      const parsed: unknown = JSON.parse(raw);
      return Array.isArray(parsed) ? parsed.filter((item): item is string => typeof item === 'string') : [];
    } catch {
      return [];
    }
  }

  private async rememberPlacement(placement: string): Promise<void> {
    const placements = [...(await this.cachedPlacements()).filter((item) => item !== placement), placement];
    for (const dropped of placements.splice(0, placements.length - MAX_CACHED_PLACEMENTS)) {
      delete this.memoryCache[cacheKey('offerings', dropped)];
      await this.safeRemove(cacheKey('offerings', dropped));
    }
    await this.safeSet(STORAGE_KEYS.placements, JSON.stringify(placements));
  }

  /** Paketlere satın alınabilir ürünü ekler: Test Store açıksa fiyatsız test ürünü, değilse web fiyatı olan ürün. */
  private presentOfferings(offerings: Offerings): Offerings {
    return this.testStore ? applyTestStoreProducts(offerings) : applyWebProducts(offerings);
  }

  private async acceptCheckout(info: CustomerInfo): Promise<CustomerInfo> {
    if (info.appUserId === this.currentAppUserId) {
      await this.writeCache('customerInfo', info.appUserId, info);
      this.emit(info);
      return info;
    }
    // Ödeme sürerken kimlik değişti: başka abonenin verisi önbelleğe yazılmaz, geçerli kimliğin hakları okunur.
    return this.getCustomerInfo({ forceRefresh: true });
  }

  private emit(info: CustomerInfo): void {
    const next = fingerprint(info);
    if (next === this.lastFingerprint) return;
    this.lastFingerprint = next;
    for (const listener of [...this.listeners]) {
      try {
        listener(info);
      } catch (error) {
        // Bir dinleyicinin hatası diğerlerini ve SDK akışını durdurmamalı.
        log.error('Monaryo: CustomerInfo dinleyicisi hata fırlattı', error);
      }
    }
  }

  private exclusive<T>(task: () => Promise<T>): Promise<T> {
    const run = this.identityQueue.then(task, task);
    this.identityQueue = run.catch(() => undefined);
    return run;
  }

  private isFresh(entry: CacheEntry<unknown>): boolean {
    const age = Date.now() - entry.savedAt;
    return age >= 0 && age < CACHE_TTL_MS;
  }

  private async readCache<K extends 'customerInfo' | 'offerings'>(
    kind: K,
    appUserId: string,
    placement: string | null = null,
  ): Promise<CacheEntry<K extends 'customerInfo' ? CustomerInfo : Offerings> | null> {
    type V = K extends 'customerInfo' ? CustomerInfo : Offerings;
    const key = cacheKey(kind, placement);
    const memory = this.memoryCache[key] as CacheEntry<V> | undefined;
    if (memory) return memory.appUserId === appUserId ? memory : null;
    const raw = await this.safeGet(key);
    if (raw === null) return null;
    try {
      const parsed: unknown = JSON.parse(raw);
      if (!isObject(parsed) || parsed['appUserId'] !== appUserId || typeof parsed['savedAt'] !== 'number') return null;
      // Saklanan değer SDK'nın kendi yazdığı, zaten çözülmüş biçimdir.
      const entry = parsed as unknown as CacheEntry<V>;
      // 1.0.0 önbelleğinde doğrulama alanı yoktur; o veri doğrulanmadan saklanmıştır.
      if (kind === 'customerInfo' && isObject(entry.value) && typeof (entry.value as Record<string, unknown>)['verification'] !== 'string') {
        (entry.value as unknown as CustomerInfo).verification = 'notRequested';
      }
      this.memoryCache[key] = entry;
      return entry;
    } catch {
      return null;
    }
  }

  private async writeCache<K extends 'customerInfo' | 'offerings'>(
    kind: K,
    appUserId: string,
    value: K extends 'customerInfo' ? CustomerInfo : Offerings,
    queryKey?: string,
    placement: string | null = null,
  ): Promise<void> {
    const entry: CacheEntry<typeof value> = { appUserId, savedAt: Date.now(), value };
    if (queryKey !== undefined) entry.queryKey = queryKey;
    const key = cacheKey(kind, placement);
    this.memoryCache[key] = entry;
    await this.safeSet(key, JSON.stringify(entry));
    if (placement !== null) await this.rememberPlacement(placement);
  }

  // Depolama hataları ağ işlemlerini engellememeli; değer bellekte kalır ve oturum boyunca kullanılır.
  private async safeGet(key: string): Promise<string | null> {
    try {
      return await this.storage.getItem(key);
    } catch {
      return null;
    }
  }

  private async safeSet(key: string, value: string): Promise<void> {
    try {
      await this.storage.setItem(key, value);
    } catch {
      // Kalıcı yazma başarısız; bellekteki önbellek ve kimlik geçerli kalır.
    }
  }

  private async safeRemove(key: string): Promise<void> {
    try {
      await this.storage.removeItem(key);
    } catch {
      // Silinemeyen kayıt kimlik eşleşmediği için okunurken zaten yok sayılır.
    }
  }
}
