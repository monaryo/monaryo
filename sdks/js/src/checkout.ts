// Web ödemesi (sözleşme 3.11): ödeme oturumu açma, sağlayıcı sayfasına gitme ve sonucu sunucudan doğrulama.
// Dönüş adresindeki parametreler yalnız hangi oturumun sorulacağını söyler; sonuç her zaman
// `GET /sdk/v1/checkouts/{id}` yanıtından okunur.
import { MonaryoError } from './errors.js';
import { isPurchaseEventStore, purchaseOutcomeOf, type PurchaseEventContext } from './events.js';
import { isTransientError, type HttpClient } from './http.js';
import { uuidV4 } from './identity.js';
import { log } from './logging.js';
import { ParseError, isObject, parseCheckoutResponse } from './parse.js';
import type {
  Checkout,
  CheckoutBuyer,
  CustomerInfo,
  Package,
  PurchaseOptions,
  PurchaseResult,
  ResumeCheckoutResult,
  Store,
  StoreTransaction,
  VerificationResult,
} from './types.js';

/** Durum sorgulama aralığı ve en uzun bekleme (sözleşme 3.11.3). */
export const CHECKOUT_POLL_INTERVAL_MS = 2_000;
export const CHECKOUT_POLL_TIMEOUT_MS = 10 * 60 * 1000;

/** Sonucu bilinmeyen bir oturum açma isteğinin `Idempotency-Key` değeri bu süre boyunca yeniden kullanılır. */
const UNRESOLVED_CREATE_TTL_MS = 24 * 60 * 60 * 1000;

/** Sunucunun dönüş adresine eklediği oturum kimliği. */
const CHECKOUT_PARAM = 'monaryo_checkout';
/** SDK'nın `cancelUrl` adresine eklediği işaret (`cancelled`). */
const RESULT_PARAM = 'monaryo_checkout_result';
/** SDK'nın yeni pencere kipinde dönüş adreslerine eklediği işaret. */
const POPUP_PARAM = 'monaryo_checkout_popup';
const CHANNEL_NAME = 'monaryo.checkout';
const POPUP_NAME = 'monaryo_checkout';
const POPUP_FEATURES = 'popup=yes,width=480,height=760';

const BUYER_FIELDS = ['name', 'surname', 'email', 'phone', 'identityNumber', 'address', 'city', 'country'] as const;

/** Ödeme denemesinin olaylarda kullanılan bilgisi (sağlayıcı, ürün, paket ve paywall bağlamı). Kişisel veri içermez. */
interface CheckoutEventInfo extends PurchaseEventContext {
  store: string;
  productId: string;
}

/** Cihazda saklanan son ödeme oturumu. Alıcı bilgisi yazılmaz; gövdenin yalnız özeti tutulur. */
interface PendingCheckout {
  idempotencyKey: string;
  appUserId: string;
  fingerprint: string;
  createdAt: number;
  checkoutId?: string;
  /** Denemenin olay bağlamı; 1.4.0 öncesinin yazdığı kayıtta yoktur. */
  event?: CheckoutEventInfo;
  /** Bu oturum için bir sonuç olayı gönderildi. */
  reported?: boolean;
}

interface ActivePurchase {
  controller: AbortController;
  /** Sağlayıcı sayfasına gidildi; bu sayfada yeni ödeme bunun yerine geçebilir. */
  replaceable: boolean;
  event: CheckoutEventInfo;
  /** Oturumu açan kullanıcı ve açılan oturum; oturum açılmadan önce `null`. */
  appUserId: string | null;
  checkoutId: string | null;
}

type CheckoutResultStatus = ResumeCheckoutResult['status'];

/** Web ödemesi denemesinin bildirilen sonucu (sözleşme 3.6.1). */
export interface CheckoutReport {
  type: 'purchase_completed' | 'purchase_cancelled' | 'purchase_pending' | 'purchase_failed';
  /** Ödemeyi başlatan kullanıcı. */
  appUserId: string;
  /** Ödeme sağlayıcısı (`stripe`, `paddle`, `iyzico`). */
  provider: string;
  productId: string;
  context: PurchaseEventContext;
  /** `purchase_failed` olayının hatası. */
  error?: MonaryoError;
}

interface CheckoutSnapshot {
  checkout: Checkout;
  customerInfo: CustomerInfo | null;
}

interface PopupLike {
  closed: boolean;
  opener?: unknown;
  location: { href: string };
  close(): void;
  focus?(): void;
}

interface ChannelLike {
  onmessage: ((event: { data: unknown }) => void) | null;
  postMessage(data: unknown): void;
  close(): void;
}

/** SDK'nın kullandığı tarayıcı yüzeyi; tarayıcı dışında yoktur. */
interface BrowserView {
  location: { href: string; assign(url: string): void };
  history?: { state: unknown; replaceState(state: unknown, title: string, url: string): void };
  document?: { hasFocus?(): boolean };
  navigator?: { language?: string };
  open?(url: string, name: string, features: string): PopupLike | null;
  close?(): void;
  addEventListener?(type: string, listener: (event: { persisted?: boolean }) => void): void;
  removeEventListener?(type: string, listener: (event: { persisted?: boolean }) => void): void;
  BroadcastChannel?: new (name: string) => ChannelLike;
}

export interface CheckoutSettings {
  checkout?: 'redirect' | 'popup' | undefined;
  successUrl?: string | undefined;
  cancelUrl?: string | undefined;
  openCheckoutUrl?: ((url: string) => void | Promise<void>) | undefined;
  pollIntervalMs?: number | undefined;
  pollTimeoutMs?: number | undefined;
}

export interface CheckoutHost {
  readonly http: HttpClient;
  appUserId(): Promise<string>;
  read(): Promise<string | null>;
  write(value: string): Promise<void>;
  remove(): Promise<void>;
  /** Kimlik işlemleriyle sıralı çalıştırır. */
  exclusive<T>(task: () => Promise<T>): Promise<T>;
  /** Ödemesi tamamlanan abonenin bilgisini önbelleğe yazar, dinleyicilere bildirir ve geçerli bilgiyi döndürür. */
  accept(info: CustomerInfo): Promise<CustomerInfo>;
  /** Ödeme denemesinin sonucunu olay olarak bildirir. Hata fırlatmaz ve beklenmez: olay ödemenin sonucunu etkilemez. */
  report(report: CheckoutReport): void;
}

function browserView(): BrowserView | null {
  const view = (globalThis as { window?: BrowserView }).window;
  return view && typeof view.location?.href === 'string' ? view : null;
}

function configurationError(message: string): MonaryoError {
  return new MonaryoError({ code: 'configuration_error', status: 0, message: `Monaryo: ${message}` });
}

function cancelled(detail: string, message = 'kullanıcı ödemeden vazgeçti'): MonaryoError {
  return new MonaryoError({ code: 'purchase_cancelled', status: 0, message: `Monaryo: ${message}`, detail, failureReason: 'cancelled' });
}

function paymentFailed(): MonaryoError {
  return new MonaryoError({
    code: 'store_error',
    status: 0,
    message: 'Monaryo: ödeme başarısız oldu',
    detail: 'checkout_failed',
    failureReason: 'store_problem',
  });
}

function eventTypeOf(status: CheckoutResultStatus): CheckoutReport['type'] {
  switch (status) {
    case 'completed':
      return 'purchase_completed';
    case 'failed':
      return 'purchase_failed';
    case 'pending':
      return 'purchase_pending';
    case 'cancelled':
    case 'expired':
      return 'purchase_cancelled';
  }
}

function contextOf(event: CheckoutEventInfo | undefined): PurchaseEventContext {
  if (!event) return {};
  const { store: _store, productId: _productId, ...context } = event;
  return context;
}

/** 53 bitlik özet (cyrb53): yalnız aynı gövdeyi tanımak içindir, gövde cihazda saklanmaz. */
function fingerprintOf(text: string): string {
  let a = 0xdeadbeef;
  let b = 0x41c6ce57;
  for (let i = 0; i < text.length; i++) {
    const code = text.charCodeAt(i);
    a = Math.imul(a ^ code, 2654435761);
    b = Math.imul(b ^ code, 1597334677);
  }
  a = Math.imul(a ^ (a >>> 16), 2246822507) ^ Math.imul(b ^ (b >>> 13), 3266489909);
  b = Math.imul(b ^ (b >>> 16), 2246822507) ^ Math.imul(a ^ (a >>> 13), 3266489909);
  return (4294967296 * (2097151 & b) + (a >>> 0)).toString(36);
}

function withParam(url: string, name: string, value: string): string {
  const parsed = new URL(url);
  parsed.searchParams.set(name, value);
  return parsed.toString();
}

function withoutCheckoutParams(url: string): string {
  const parsed = new URL(url);
  if (![CHECKOUT_PARAM, RESULT_PARAM, POPUP_PARAM].some((name) => parsed.searchParams.has(name))) return url;
  for (const name of [CHECKOUT_PARAM, RESULT_PARAM, POPUP_PARAM]) parsed.searchParams.delete(name);
  return parsed.toString();
}

/** Aynı anahtarlı istek sunucuda sürerken (`checkout_in_progress`) yapılacak en çok ek deneme. */
const IN_PROGRESS_RETRIES = 5;

/**
 * Tarayıcı dilinin sunucunun kabul ettiği biçimi (`tr`, `pt-BR`, `zh-Hans`). Uymayan dil (ör. `fil`) gönderilmez;
 * kendiliğinden bulunan dil ödemeyi doğrulama hatasına düşürmemelidir.
 */
function checkoutLocale(tag: string | undefined): string | undefined {
  const [language = '', region] = (tag ?? '').split('-');
  if (!/^[a-z]{2}$/i.test(language)) return undefined;
  return language.toLowerCase() + (region && /^[a-z0-9]{2,4}$/i.test(region) ? `-${region}` : '');
}

function isWebUrl(value: string): boolean {
  try {
    return ['https:', 'http:'].includes(new URL(value).protocol);
  } catch {
    return false;
  }
}

/** Sağlayıcı sayfası yalnız `https` olabilir; `http` yalnız yerel geliştirme sunucusunda kabul edilir. */
function isSafeCheckoutUrl(value: string | null): value is string {
  if (value === null) return false;
  try {
    const url = new URL(value);
    return url.protocol === 'https:' || (url.protocol === 'http:' && ['localhost', '127.0.0.1', '[::1]'].includes(url.hostname));
  } catch {
    return false;
  }
}

/** Kupon kodu kırpılır; boşsa gönderilmez. Büyük/küçük harf sunucuya olduğu gibi gider (sözleşme 3.11.2). */
function normalizeCouponCode(code: string | undefined): string | undefined {
  if (code === undefined || code === null) return undefined;
  if (typeof code !== 'string') {
    throw new MonaryoError({ code: 'validation_failed', status: 0, message: 'Monaryo: couponCode metin olmalı', fields: { couponCode: 'invalid' } });
  }
  const trimmed = code.trim();
  return trimmed === '' ? undefined : trimmed;
}

function normalizeBuyer(buyer: CheckoutBuyer | undefined): Record<string, string> | undefined {
  if (buyer === undefined || buyer === null) return undefined;
  if (!isObject(buyer)) throw configurationError('buyer bir nesne olmalı');
  const result: Record<string, string> = {};
  for (const field of BUYER_FIELDS) {
    const value = (buyer as Record<string, unknown>)[field];
    if (value === undefined || value === null) continue;
    if (typeof value !== 'string') {
      throw new MonaryoError({ code: 'validation_failed', status: 0, message: `Monaryo: buyer.${field} metin olmalı`, fields: { [field]: 'invalid' } });
    }
    if (value.trim() !== '') result[field] = value.trim();
  }
  return Object.keys(result).length > 0 ? result : undefined;
}

/** Adres çubuğundaki dönüş parametreleri. Yalnız sorgulanacak oturumu belirler; ödeme kanıtı değildir. */
function readReturn(view: BrowserView | null): { checkoutId: string; cancelled: boolean; popup: boolean } | null {
  if (!view) return null;
  try {
    const params = new URL(view.location.href).searchParams;
    const checkoutId = params.get(CHECKOUT_PARAM);
    if (!checkoutId || !/^[A-Za-z0-9_-]{1,128}$/.test(checkoutId)) return null;
    return { checkoutId, cancelled: params.get(RESULT_PARAM) === 'cancelled', popup: params.get(POPUP_PARAM) === '1' };
  } catch {
    return null;
  }
}

function cleanAddressBar(view: BrowserView | null): void {
  if (!view?.history) return;
  try {
    const clean = withoutCheckoutParams(view.location.href);
    if (clean !== view.location.href) view.history.replaceState(view.history.state, '', clean);
  } catch {
    // Adres temizlenemezse (ör. korumalı iframe) sonuç değişmez; parametre bir sonraki açılışta yeniden sorgulanır.
  }
}

function openChannel(view: BrowserView | null): ChannelLike | null {
  const Channel = view?.BroadcastChannel ?? (view ? (globalThis as { BroadcastChannel?: BrowserView['BroadcastChannel'] }).BroadcastChannel : undefined);
  if (!Channel) return null;
  try {
    return new Channel(CHANNEL_NAME);
  } catch {
    return null;
  }
}

/** Bekleme sırasında dışarıdan gelen işaretler (geri dönüş, pencere kapanması, iptal sinyali). */
class WaitState {
  /** Kullanıcı sağlayıcı sayfasından kesin olarak ayrıldı (iptal adresi ya da geri düğmesi). */
  abandoned = false;
  private wakeUp: (() => void) | null = null;

  constructor(readonly signal: AbortSignal | undefined) {}

  wake(): void {
    this.wakeUp?.();
  }

  sleep(ms: number): Promise<void> {
    return new Promise((resolve) => {
      const done = () => {
        clearTimeout(timer);
        this.wakeUp = null;
        this.signal?.removeEventListener('abort', done);
        resolve();
      };
      const timer = setTimeout(done, ms);
      this.wakeUp = done;
      if (this.signal?.aborted) done();
      else this.signal?.addEventListener('abort', done);
    });
  }
}

/** Tamamlanan ödemenin işlem kaydı; ayrıntılar sunucudan gelen abone kaydından okunur. */
function webTransaction(checkout: Checkout, info: CustomerInfo): StoreTransaction {
  const transactionId = checkout.transactionId ?? checkout.id;
  const base = {
    store: checkout.provider as Store,
    productId: checkout.productId,
    transactionId,
    originalTransactionId: transactionId,
    revokedAt: null,
  };
  const subscription = info.subscriptions.find((item) => item.productId === checkout.productId && item.store === checkout.provider);
  if (subscription) {
    return {
      ...base,
      environment: subscription.isSandbox ? 'sandbox' : 'production',
      productType: 'subscription',
      status: subscription.status,
      purchasedAt: subscription.purchasedAt,
      expiresAt: subscription.expiresAt,
      willRenew: subscription.willRenew,
      priceMicros: subscription.priceMicros,
      currency: subscription.currency,
    };
  }
  const single =
    info.nonSubscriptions.find((item) => item.transactionId === checkout.transactionId) ??
    info.nonSubscriptions.find((item) => item.productId === checkout.productId && item.store === checkout.provider);
  return {
    ...base,
    environment: single?.isSandbox ? 'sandbox' : 'production',
    productType: 'non_subscription',
    status: 'active',
    purchasedAt: single?.purchasedAt ?? info.requestedAt,
    expiresAt: null,
    willRenew: false,
    priceMicros: null,
    currency: null,
  };
}

/** Web ödeme akışını yürütür; `Monaryo` istemcisi tarafından kullanılır. */
export class CheckoutController {
  private readonly intervalMs: number;
  private readonly timeoutMs: number;
  private resuming: Promise<ResumeCheckoutResult | null> | null = null;
  private lastResume: ResumeCheckoutResult | null = null;
  private active: ActivePurchase | null = null;
  /** Oturum kimliği → bu örnekte olayı bildirilen son durum. */
  private readonly reported = new Map<string, CheckoutResultStatus>();

  constructor(
    private readonly host: CheckoutHost,
    private readonly settings: CheckoutSettings,
  ) {
    const mode = settings.checkout;
    if (mode !== undefined && mode !== 'redirect' && mode !== 'popup') throw configurationError('checkout "redirect" ya da "popup" olmalı');
    if (settings.openCheckoutUrl !== undefined && typeof settings.openCheckoutUrl !== 'function') throw configurationError('openCheckoutUrl bir fonksiyon olmalı');
    this.intervalMs = settings.pollIntervalMs ?? CHECKOUT_POLL_INTERVAL_MS;
    this.timeoutMs = settings.pollTimeoutMs ?? CHECKOUT_POLL_TIMEOUT_MS;
  }

  /**
   * Yeni pencere açılacaksa tarayıcının kullanıcı hareketi kuralı gereği **senkron** açılır; bu yüzden yöntem ilk
   * `await`ten önce pencereyi oluşturur.
   */
  purchase(pkg: Package, options: PurchaseOptions = {}, context: PurchaseEventContext = {}): Promise<PurchaseResult> {
    const web = pkg.webProduct;
    if (!web) return Promise.reject(new MonaryoError({ code: 'store_not_available', status: 0, message: 'Monaryo: paketin web fiyatı yok' }));
    if (options.signal?.aborted) return Promise.reject(cancelled('aborted'));
    if (this.active && !this.active.replaceable) {
      return Promise.reject(new MonaryoError({ code: 'purchase_in_progress', status: 0, message: 'Monaryo: başka bir ödeme sürüyor' }));
    }
    const view = browserView();
    const external = this.settings.openCheckoutUrl;
    if (!view && !external) {
      return Promise.reject(
        new MonaryoError({
          code: 'store_not_available',
          status: 0,
          message: 'Monaryo: web ödemesi tarayıcı ister; tarayıcı dışı ortamda openCheckoutUrl verin',
        }),
      );
    }

    let popup: PopupLike | null = null;
    let urls: { successUrl?: string; cancelUrl?: string };
    let buyer: Record<string, string> | undefined;
    let couponCode: string | undefined;
    const wantsPopup = !external && (options.checkout ?? this.settings.checkout) === 'popup';
    try {
      buyer = normalizeBuyer(options.buyer);
      couponCode = normalizeCouponCode(options.couponCode);
      urls = this.returnUrls(view, options, wantsPopup, external !== undefined);
      if (wantsPopup) {
        popup = this.openPopup(view!);
        // Pencere engellendiyse ödeme aynı sekmede sürer; dönüşte sonuç `resumeCheckout` ile alınır.
        if (!popup) urls = this.returnUrls(view, options, false, false);
      }
    } catch (error) {
      return Promise.reject(error);
    }

    this.active?.controller.abort();
    const controller = new AbortController();
    const active: ActivePurchase = {
      controller,
      replaceable: false,
      event: { ...context, store: web.provider, productId: web.productId },
      appUserId: null,
      checkoutId: null,
    };
    const onAbort = () => controller.abort();
    options.signal?.addEventListener('abort', onAbort);
    this.active = active;
    this.lastResume = null;

    const body: Record<string, unknown> = { productId: web.productId, presentedOfferingId: pkg.offeringIdentifier, ...urls };
    const locale = options.locale ?? checkoutLocale(view?.navigator?.language);
    if (locale) body['locale'] = locale;
    if (buyer) body['buyer'] = buyer;
    if (couponCode) body['couponCode'] = couponCode;

    return this.attempt(view, popup, external, body, active).finally(() => {
      options.signal?.removeEventListener('abort', onAbort);
      if (this.active === active) this.active = null;
      if (popup) closeQuietly(popup);
    });
  }

  /** Ödemeyi yürütür ve denemenin sonucunu, başarılı da başarısız da olsa, bir kez bildirir. */
  private async attempt(
    view: BrowserView | null,
    popup: PopupLike | null,
    external: CheckoutSettings['openCheckoutUrl'],
    request: Record<string, unknown>,
    active: ActivePurchase,
  ): Promise<PurchaseResult> {
    let outcome: ResumeCheckoutResult;
    try {
      outcome = await this.run(view, popup, external, request, active);
    } catch (error) {
      const type = error instanceof MonaryoError ? purchaseOutcomeOf(error) : null;
      if (type !== null) {
        await this.report(type, active.event, active.appUserId, error as MonaryoError);
        if (active.checkoutId !== null) {
          await this.markReported(active.checkoutId, type === 'purchase_cancelled' ? 'cancelled' : type === 'purchase_pending' ? 'pending' : 'failed');
        }
      }
      throw error;
    }
    // Başka bir yoldan (dönüş sayfası) tamamlandığı zaten bildirilen oturum ikinci kez bildirilmez.
    if (!(outcome.status === 'completed' && this.reported.get(outcome.checkout.id) === 'completed')) {
      await this.report(eventTypeOf(outcome.status), active.event, active.appUserId);
      await this.markReported(outcome.checkout.id, outcome.status);
    }
    return this.toPurchase(outcome);
  }

  private async run(
    view: BrowserView | null,
    popup: PopupLike | null,
    external: CheckoutSettings['openCheckoutUrl'],
    request: Record<string, unknown>,
    active: ActivePurchase,
  ): Promise<ResumeCheckoutResult> {
    const signal = active.controller.signal;
    const { appUserId, snapshot } = await this.host.exclusive(async () => {
      const id = await this.host.appUserId();
      active.appUserId = id;
      return { appUserId: id, snapshot: await this.openSession({ appUserId: id, ...request }, id, signal, active.event) };
    });
    active.checkoutId = snapshot.checkout.id;
    if (signal.aborted) throw cancelled('aborted');
    const { checkout } = snapshot;
    if (checkout.status === 'completed' && snapshot.customerInfo) return this.settle(snapshot, true);

    const wait = new WaitState(signal);
    const cleanups: Array<() => void> = [];
    let popupAbandoned: (() => boolean) | undefined;
    // Ödemesi zaten işlenen oturumda sayfa yeniden açılmaz; yalnız sonuç beklenir.
    if (checkout.status !== 'processing' && checkout.status !== 'completed') {
      if (!isSafeCheckoutUrl(checkout.url)) {
        throw new MonaryoError({ code: 'unexpected_response', status: 200, message: 'Monaryo: ödeme sayfası adresi yok ya da https değil' });
      }
      if (external) {
        await external(checkout.url);
      } else if (popup) {
        if (popup.closed) throw cancelled('popup_closed');
        const target = popup;
        target.location.href = checkout.url;
        target.focus?.();
        // Sağlayıcı sayfası pencere bağını koparabilir (COOP) ve pencere açıkken `closed` görünebilir. Bu yüzden
        // kapanma, odak bu sayfaya dönmeden vazgeçme sayılmaz.
        popupAbandoned = () => target.closed && view?.document?.hasFocus?.() !== false;
        cleanups.push(this.listenToPopup(view, checkout.id, wait));
      } else {
        cleanups.push(listenToBackNavigation(view!, wait));
        active.replaceable = true;
        view!.location.assign(checkout.url);
      }
    }
    try {
      return await this.waitForResult([appUserId], checkout, wait, { abandoned: popupAbandoned, timeoutMs: this.timeoutMs, delayFirst: checkout.status !== 'completed' });
    } finally {
      for (const cleanup of cleanups) cleanup();
    }
  }

  /** Çıkışta çağrılır: saklanan sonuç önceki kullanıcının haklarını taşır, yeni kimliğe gösterilmez. */
  clearResult(): void {
    this.lastResume = null;
  }

  /** Dönüş adresindeki ya da cihazda saklanan oturumun sonucunu döndürür; oturum yoksa `null`. */
  resume(): Promise<ResumeCheckoutResult | null> {
    if (this.resuming) return this.resuming;
    if (this.lastResume) return Promise.resolve(this.lastResume);
    const run = this.resumeOnce().then((result) => {
      // Kesin sonuç saklanır: `configure` sırasındaki kendiliğinden çağrının sonucu sonra da okunabilir.
      if (result && result.status !== 'pending') this.lastResume = result;
      return result;
    });
    this.resuming = run;
    const clear = () => {
      this.resuming = null;
    };
    run.then(clear, clear);
    return run;
  }

  private async resumeOnce(): Promise<ResumeCheckoutResult | null> {
    const view = browserView();
    const returned = readReturn(view);
    if (returned?.popup) {
      // Ödeme penceresindeyiz: açan sayfaya haber verilir ve pencere kapanır. Kapanamazsa sonuç burada da izlenir.
      const channel = openChannel(view);
      channel?.postMessage({ checkoutId: returned.checkoutId, cancelled: returned.cancelled });
      channel?.close();
      view?.close?.();
    }
    const current = await this.host.appUserId();
    const pending = await this.load();
    const checkoutId = returned?.checkoutId ?? pending?.checkoutId;
    if (!checkoutId) return null;
    const owners = [...new Set([...(pending?.checkoutId === checkoutId ? [pending.appUserId] : []), current])];
    const wait = new WaitState(undefined);
    wait.abandoned = returned?.cancelled === true;
    try {
      const result = await this.waitForResult(owners, { id: checkoutId }, wait, {
        // Adreste parametre yoksa kullanıcı ödemeden dönmemiştir; durum bir kez sorulur, sayfa bekletilmez.
        timeoutMs: returned ? this.timeoutMs : 0,
        delayFirst: false,
      });
      // Ödeme penceresinin sonucunu açan sayfadaki `purchase` bildirir.
      if (!returned?.popup) await this.reportResumed(result, pending?.checkoutId === checkoutId ? pending : null, current, returned !== null);
      return result;
    } catch (error) {
      if (!(error instanceof MonaryoError) || error.code !== 'checkout_not_found') throw error;
      await this.forget(checkoutId);
      cleanAddressBar(view);
      return null;
    }
  }

  /**
   * Durumu kesinleşene, kullanıcı vazgeçene ya da süre dolana kadar sorar. Ağ hatası ve geçici sunucu hatası
   * beklemeyi bitirmez.
   */
  private async waitForResult(
    owners: readonly string[],
    session: Pick<Checkout, 'id'> & Partial<Checkout>,
    wait: WaitState,
    options: { abandoned?: (() => boolean) | undefined; timeoutMs: number; delayFirst: boolean },
  ): Promise<ResumeCheckoutResult> {
    const deadline = Date.now() + options.timeoutMs;
    let last: Checkout | null = 'status' in session ? (session as Checkout) : null;
    let closedChecks = 0;
    if (options.delayFirst) await wait.sleep(this.intervalMs);
    for (;;) {
      if (wait.signal?.aborted) return this.settle({ checkout: last ?? unknownCheckout(session.id), customerInfo: null }, false);
      const closed = options.abandoned?.() === true;
      const abandoned = wait.abandoned;
      try {
        const snapshot = await this.fetch(owners, session.id);
        last = snapshot.checkout;
        if (['completed', 'expired', 'failed'].includes(last.status)) return await this.settle(snapshot, true);
        closedChecks = closed && last.status === 'open' ? closedChecks + 1 : 0;
        // Ödeme açıkken ayrılan kullanıcı vazgeçmiştir; `processing` durumunda ödeme alınmış olabilir, beklenir.
        if (last.status === 'open' && (abandoned || closedChecks >= 2)) return await this.settle({ checkout: last, customerInfo: null }, false);
      } catch (error) {
        if (!isTransientError(error)) throw error;
      }
      if (Date.now() >= deadline) return { status: 'pending', checkout: last ?? unknownCheckout(session.id), customerInfo: null, purchase: null };
      await wait.sleep(this.intervalMs);
    }
  }

  /** Kesinleşen sonucu işler. `final` ise saklanan oturum silinir; vazgeçilen açık oturum yeniden kullanılmak üzere kalır. */
  private async settle(snapshot: CheckoutSnapshot, final: boolean): Promise<ResumeCheckoutResult> {
    const { checkout } = snapshot;
    if (checkout.status === 'completed' && !snapshot.customerInfo) {
      throw new MonaryoError({ code: 'unexpected_response', status: 200, message: 'Monaryo: tamamlanan ödemede abone bilgisi yok' });
    }
    if (final) await this.forget(checkout.id);
    cleanAddressBar(browserView());
    if (checkout.status === 'completed' && snapshot.customerInfo) {
      const purchase = {
        customerInfo: await this.host.accept(snapshot.customerInfo),
        productIdentifier: checkout.productId,
        transaction: webTransaction(checkout, snapshot.customerInfo),
      };
      return { status: 'completed', checkout, customerInfo: purchase.customerInfo, purchase };
    }
    return { status: final ? (checkout.status === 'expired' ? 'expired' : 'failed') : 'cancelled', checkout, customerInfo: null, purchase: null };
  }

  /**
   * Dönüşte ya da açılışta okunan sonucu bildirir: daha önce bildirilmemişse sonucun kendisini, bildirilmişse yalnız
   * sonradan tamamlanmayı. Kullanıcı ödemeden dönmediyse süren ödeme sonuç sayılmaz.
   */
  private async reportResumed(result: ResumeCheckoutResult, pending: PendingCheckout | null, current: string, returned: boolean): Promise<void> {
    const { status, checkout } = result;
    const previous = this.reported.get(checkout.id) ?? (pending?.reported ? 'pending' : null);
    const isNews = previous === null ? status !== 'pending' || returned : status === 'completed' && previous !== 'completed';
    if (!isNews) return;
    const stored = pending?.event;
    await this.report(
      eventTypeOf(status),
      {
        ...contextOf(stored),
        // Oturum hiç okunamadıysa sağlayıcı yer tutucudur; saklanan kullanılır.
        store: isPurchaseEventStore(checkout.provider) ? checkout.provider : (stored?.store ?? ''),
        productId: checkout.productId || (stored?.productId ?? ''),
      },
      pending?.appUserId ?? current,
    );
    await this.markReported(checkout.id, status);
  }

  private async report(type: CheckoutReport['type'], event: CheckoutEventInfo, appUserId: string | null, error?: MonaryoError): Promise<void> {
    const report: CheckoutReport = {
      type,
      appUserId: appUserId ?? (await this.host.appUserId()),
      provider: event.store,
      productId: event.productId,
      context: contextOf(event),
    };
    if (type === 'purchase_failed') report.error = error ?? paymentFailed();
    this.host.report(report);
  }

  /**
   * Bildirilen sonucu hatırlar. Oturum cihazda saklı kalıyorsa (vazgeçilen ya da süren ödeme) işaret kayda da yazılır ki
   * sayfa yenilenince aynı sonuç yeniden bildirilmesin.
   */
  private async markReported(checkoutId: string, status: CheckoutResultStatus): Promise<void> {
    this.reported.set(checkoutId, status);
    try {
      const record = await this.load();
      if (record && record.checkoutId === checkoutId && !record.reported) await this.host.write(JSON.stringify({ ...record, reported: true }));
    } catch (error) {
      log.warn('Monaryo: ödeme kaydı güncellenemedi', error);
    }
  }

  private toPurchase(result: ResumeCheckoutResult): PurchaseResult {
    switch (result.status) {
      case 'completed':
        return result.purchase;
      case 'cancelled':
        throw cancelled('cancelled');
      case 'expired':
        throw cancelled('checkout_expired', 'ödeme oturumunun süresi doldu');
      case 'failed':
        throw paymentFailed();
      case 'pending':
        throw new MonaryoError({
          code: 'payment_pending',
          status: 0,
          message: 'Monaryo: ödeme henüz sonuçlanmadı; sonucu resumeCheckout() ile yeniden sorun',
          detail: result.checkout.id,
          failureReason: 'pending',
        });
    }
  }

  /**
   * Aynı istek için bekleyen oturum varsa onu kullanır; yoksa yenisini açar. `Idempotency-Key` istekten **önce**
   * saklanır: yanıt kaybolsa ya da sayfa kapansa bile sonraki deneme aynı anahtarla aynı oturumu alır.
   */
  private async openSession(body: Record<string, unknown>, appUserId: string, signal: AbortSignal, event: CheckoutEventInfo): Promise<CheckoutSnapshot> {
    const fingerprint = fingerprintOf(JSON.stringify(body));
    let pending = await this.load();
    if (pending && (pending.fingerprint !== fingerprint || pending.appUserId !== appUserId)) pending = null;
    if (pending?.checkoutId) {
      const reused = await this.fetch([appUserId], pending.checkoutId).catch((error: unknown) => {
        if (error instanceof MonaryoError && error.code === 'checkout_not_found') return null;
        throw error;
      });
      if (reused && !['expired', 'failed'].includes(reused.checkout.status)) {
        // Yeni deneme kendi bağlamını yazar ve önceki bildirim işaretini siler.
        const { reported: _reported, ...record } = pending;
        await this.host.write(JSON.stringify({ ...record, event }));
        return reused;
      }
      pending = null;
    } else if (pending && Date.now() - pending.createdAt > UNRESOLVED_CREATE_TTL_MS) {
      pending = null;
    }

    let busy = 0;
    for (let attempt = 1; ; attempt++) {
      pending = { idempotencyKey: pending?.idempotencyKey ?? uuidV4(), appUserId, fingerprint, createdAt: pending?.createdAt ?? Date.now(), event };
      await this.host.write(JSON.stringify(pending));
      const { idempotencyKey } = pending;
      let snapshot: CheckoutSnapshot;
      try {
        const response = await this.host.http.requestVerified('POST', '/sdk/v1/checkouts', { body, idempotencyKey, retryNetworkErrors: true });
        snapshot = parseSnapshot(response.body, response.verification);
      } catch (error) {
        if (error instanceof MonaryoError) {
          error.idempotencyKey = idempotencyKey;
          // Yanıtı kaybolan önceki istek sunucuda sürüyor; aynı anahtar o oturumu verecektir.
          if (error.code === 'checkout_in_progress') {
            if (busy++ < IN_PROGRESS_RETRIES && !signal.aborted) {
              await new WaitState(signal).sleep(this.intervalMs);
              if (!signal.aborted) {
                attempt--;
                continue;
              }
            }
            throw error;
          }
          // Kesin ret: oturum açılmadı, anahtar bir daha kullanılmaz. Belirsiz sonuçta anahtar korunur.
          if (error.status >= 400 && error.status < 500 && error.status !== 429) await this.host.remove();
        }
        throw error;
      }
      const { checkout } = snapshot;
      if (['expired', 'failed'].includes(checkout.status) && attempt === 1) {
        pending = null;
        continue;
      }
      await this.host.write(JSON.stringify({ ...pending, checkoutId: checkout.id }));
      return snapshot;
    }
  }

  private async fetch(owners: readonly string[], checkoutId: string): Promise<CheckoutSnapshot> {
    for (let index = 0; ; index++) {
      try {
        const response = await this.host.http.requestVerified('GET', `/sdk/v1/checkouts/${encodeURIComponent(checkoutId)}`, {
          query: { appUserId: owners[index]! },
        });
        return parseSnapshot(response.body, response.verification);
      } catch (error) {
        // Ödeme sürerken kimlik değişmiş olabilir; oturum önce açan, sonra geçerli kimlikle aranır.
        const retry = error instanceof MonaryoError && error.code === 'checkout_not_found' && index + 1 < owners.length;
        if (!retry) throw error;
      }
    }
  }

  private returnUrls(
    view: BrowserView | null,
    options: PurchaseOptions,
    popup: boolean,
    external: boolean,
  ): { successUrl?: string; cancelUrl?: string } {
    const configuredSuccess = options.successUrl ?? this.settings.successUrl;
    const configuredCancel = options.cancelUrl ?? this.settings.cancelUrl;
    // Sistem tarayıcısında açılan ödeme uygulamaya adresle dönemez; adres verilmezse Monaryo'nun dönüş sayfası açılır.
    const page = external || !view || !isWebUrl(view.location.href) ? undefined : withoutCheckoutParams(view.location.href);
    const success = configuredSuccess ?? page;
    const cancel = configuredCancel ?? configuredSuccess ?? page;
    if (!external && (success === undefined || cancel === undefined)) {
      throw configurationError('sayfa adresi http(s) değil; successUrl ya da openCheckoutUrl verin');
    }
    for (const [name, value] of Object.entries({ successUrl: success, cancelUrl: cancel })) {
      if (value !== undefined && !isWebUrl(value)) {
        throw new MonaryoError({ code: 'validation_failed', status: 0, message: `Monaryo: ${name} tam bir https adresi olmalı`, fields: { [name]: 'invalid' } });
      }
    }
    if (success === undefined || cancel === undefined) return {};
    const mark = (url: string) => (popup ? withParam(url, POPUP_PARAM, '1') : url);
    return { successUrl: mark(success), cancelUrl: mark(withParam(cancel, RESULT_PARAM, 'cancelled')) };
  }

  private openPopup(view: BrowserView): PopupLike | null {
    if (typeof view.open !== 'function') return null;
    try {
      const popup = view.open('', POPUP_NAME, POPUP_FEATURES);
      if (!popup || popup.closed) return null;
      // Sağlayıcı sayfası açan sayfayı yönlendirememeli.
      popup.opener = null;
      return popup;
    } catch {
      return null;
    }
  }

  private listenToPopup(view: BrowserView | null, checkoutId: string, wait: WaitState): () => void {
    const channel = openChannel(view);
    if (!channel) return () => undefined;
    channel.onmessage = (event) => {
      if (!isObject(event.data) || event.data['checkoutId'] !== checkoutId) return;
      if (event.data['cancelled'] === true) wait.abandoned = true;
      wait.wake();
    };
    return () => channel.close();
  }

  private async load(): Promise<PendingCheckout | null> {
    const raw = await this.host.read();
    if (raw === null) return null;
    try {
      const value: unknown = JSON.parse(raw);
      if (
        isObject(value) &&
        typeof value['idempotencyKey'] === 'string' &&
        typeof value['appUserId'] === 'string' &&
        typeof value['fingerprint'] === 'string' &&
        typeof value['createdAt'] === 'number' &&
        (value['checkoutId'] === undefined || typeof value['checkoutId'] === 'string')
      ) {
        const record = value as unknown as PendingCheckout;
        const event: unknown = value['event'];
        // Olay bağlamı bozuksa yalnız bağlam atılır; oturum yine kullanılır.
        if (!isObject(event) || typeof event['store'] !== 'string' || typeof event['productId'] !== 'string') delete record.event;
        if (record.reported !== true) delete record.reported;
        return record;
      }
    } catch {
      // Bozuk kayıt yok sayılır; yeni oturum açılır.
    }
    return null;
  }

  /** Yalnız bu oturumun kaydını siler; başka sekmenin yazdığı daha yeni kayıt korunur. */
  private async forget(checkoutId: string): Promise<void> {
    if ((await this.load())?.checkoutId === checkoutId) await this.host.remove();
  }
}

function closeQuietly(popup: PopupLike): void {
  try {
    if (!popup.closed) popup.close();
  } catch {
    // Bağı kopmuş pencere kapatılamaz; kullanıcı kendisi kapatır.
  }
}

/** Sağlayıcı sayfasından "geri" ile dönülünce sayfa bellekten (bfcache) canlanır; bekleyen ödeme hemen sorgulanır. */
function listenToBackNavigation(view: BrowserView, wait: WaitState): () => void {
  if (typeof view.addEventListener !== 'function') return () => undefined;
  const onPageShow = (event: { persisted?: boolean }) => {
    if (!event.persisted) return;
    wait.abandoned = true;
    wait.wake();
  };
  view.addEventListener('pageshow', onPageShow);
  return () => view.removeEventListener?.('pageshow', onPageShow);
}

function unknownCheckout(id: string): Checkout {
  return { id, provider: 'unknown', status: 'open', url: null, expiresAt: null, productId: '', transactionId: null };
}

function parseSnapshot(body: unknown, verification: VerificationResult): CheckoutSnapshot {
  try {
    const { checkout, customerInfo } = parseCheckoutResponse(body);
    return { checkout, customerInfo: customerInfo ? { ...customerInfo, verification } : null };
  } catch (error) {
    if (error instanceof ParseError) {
      throw new MonaryoError({ code: 'unexpected_response', status: 200, message: `Monaryo: beklenmeyen yanıt şekli (${error.message})`, cause: error });
    }
    throw error;
  }
}
