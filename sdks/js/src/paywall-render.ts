// Çerçeveden bağımsız, hafif DOM paywall çizicisi (sözleşme 7.1). Web fiyatı olan paketlerde gerçek fiyat gösterilir ve
// CTA web ödemesini başlatır. Web fiyatı yoksa CTA yalnız önizleme yapar, `onPurchase` ile uygulamanın kendi akışına
// yönlendirir ya da açıkça istenirse (`purchaseWithTestStore`) Test Store satın alması yapar.
import { MonaryoError, isMonaryoError } from './errors.js';
import { log } from './logging.js';
import {
  canShowExitOffer,
  formatCountdown,
  markExitOfferShown,
  markExitSurveyShown,
  readCountdown,
  sanitizePaywallVariables,
  shouldShowExitSurvey,
  type CountdownState,
  type PaywallStateStore,
} from './paywall-blocks.js';
import {
  buildFullPaywallModel,
  fillPaywallPlaceholders,
  resolvePaywallString,
  selectPaywallLocale,
  type PaywallColorScheme,
  type FullPaywallModel,
  type PaywallModelComponent,
  type PaywallPackagePrice,
} from './paywall-model.js';
import type {
  CustomerInfo,
  Offering,
  Offerings,
  Package,
  PaywallEventInput,
  PaywallEventType,
  PaywallExitSurvey,
  PaywallFeatureIcon,
  PaywallVariables,
  PurchaseOptions,
  PurchaseResult,
} from './types.js';
import { createOverlay } from './overlay.js';
import { paywallSdkStrings } from './paywall-sdk-strings.js';
import { createDefaultStorage, type LocalStorageAdapter, type MemoryStorage } from './storage.js';
import { webPaywallPrices } from './web-product.js';

/** Paywall olaylarını gönderebilen istemci; `Monaryo` örneği bu arayüzü sağlar. */
export interface PaywallEventTracker {
  trackPaywallEvent(input: PaywallEventInput): Promise<unknown>;
  /** `Monaryo.setPaywallVariables` ile verilen değerler. */
  readonly paywallVariables?: Readonly<Record<string, string>>;
  /** Görünürlük koşulları için ülke. */
  readonly paywallCountry?: string | null;
}

/** Satın alma yapabilen istemci (web ödemesi ya da Test Store); `Monaryo` örneği bu arayüzü sağlar. */
export interface PaywallPurchaser {
  readonly usesTestStore: boolean;
  purchase(pkg: Package, options?: PurchaseOptions): Promise<PurchaseResult>;
  restorePurchases(): Promise<CustomerInfo>;
}

/** `PaywallPurchaser` için 1.1.0'daki ad. */
export type PaywallTestStorePurchaser = PaywallPurchaser;

export interface RenderPaywallOptions {
  /** İstenen yerel ayar(lar). Varsayılan: tarayıcının `navigator.languages` değeri. */
  locale?: string | readonly string[];
  /** `auto` (varsayılan) `prefers-color-scheme` ayarını izler ve değişince paleti günceller. */
  colorScheme?: PaywallColorScheme | 'auto';
  /**
   * Paket kimliği → görüntü metinleri. Verilmeyen paketlerde web fiyatı (`Package.webProduct`) kullanılır; o da yoksa yer
   * tutucular temizce kaldırılır.
   */
  prices?: Readonly<Record<string, PaywallPackagePrice>>;
  /**
   * Teklif kimliği → paket kimliği → görüntü metinleri. Geri sayım bitince geçilen teklif ve çıkış teklifi aynı paket
   * kimliğini başka fiyatla kullanabildiğinden `prices` onlara uygulanmaz; fiyatlarını buradan verin.
   */
  offeringPrices?: Readonly<Record<string, Readonly<Record<string, PaywallPackagePrice>>>>;
  /** Özel değişken değerleri (`{{custom.ad}}`); `monaryo.setPaywallVariables` ile verilenlerin önüne geçer. */
  variables?: PaywallVariables;
  /**
   * CTA'ya basılınca seçili paket kimliğiyle çağrılır (ör. kendi ödeme sayfanıza yönlendirme) ve hazır satın almanın yerine
   * geçer. Yoksa ve `monaryo` verilmişse web fiyatı olan paket web ödemesiyle satın alınır; aksi halde CTA önizlemedir.
   */
  onPurchase?: (packageId: string) => void;
  /** "Satın alımları geri yükle" düğmesine basılınca çağrılır. */
  onRestore?: () => void;
  /**
   * Kapatma düğmesine ya da Escape'e basılınca çağrılır. Verilmezse paywall kendini kaldırır. Çıkış teklifi
   * gösterilecekse paywall yerinde onunla değişir ve bu geri çağrı çıkış teklifi kapatılınca çağrılır. Belgede
   * çıkış anketi (`exitSurvey`) varsa ve sırası geldiyse geri çağrı anket kapanınca bir kez çağrılır.
   */
  onClose?: () => void;
  /** Olaylar `monaryo` istemcisi verildiyse gönderilir; `false` ise hiç gönderilmez. Varsayılan `true`. */
  sendEvents?: boolean;
  /** Olayları gönderecek ve satın almayı yapacak yapılandırılmış istemci (ör. `Monaryo.configure(...)` sonucu). */
  monaryo?: PaywallEventTracker & Partial<PaywallPurchaser>;
  /** Web ödemesine iletilen seçenekler (ör. `checkout: 'popup'`, `successUrl`, `buyer`). CTA'ya basıldığı anda okunur. */
  purchaseOptions?: PurchaseOptions;
  /**
   * `true` ise ve `monaryo` istemcisi Test Store ile yapılandırıldıysa (`useTestStore: true`): `onPurchase` verilmemişse
   * CTA seçili paketi `monaryo.purchase(package)` ile Test Store'dan satın alır, `onRestore` verilmemişse
   * "Geri yükle" `monaryo.restorePurchases()` çağırır. Varsayılan `false` (CTA yalnız önizleme).
   */
  purchaseWithTestStore?: boolean;
  /**
   * Satın alma bu sayfada tamamlanınca çağrılır (ör. paywall'u kapatmak için). Aynı sekmede yapılan ödemede sayfa yeniden
   * açılır; sonuç `monaryo.resumeCheckout()` ile alınır.
   */
  onPurchaseCompleted?: (result: PurchaseResult) => void;
  /** Geri yükleme tamamlanınca çağrılır. */
  onRestoreCompleted?: (customerInfo: CustomerInfo) => void;
  /**
   * Satın alma ya da geri yükleme hata verince çağrılır. Verilmezse hata konsola yazılır. Kullanıcının vazgeçmesi
   * (`purchase_cancelled`) hata sayılmaz ve bildirilmez.
   */
  onError?: (error: unknown, action: 'purchase' | 'restore') => void;
}

/** `renderPaywall` sonucu. */
export interface PaywallHandle {
  /** Dinleyicileri kaldırır ve paywall'u kapsayıcıdan siler. Birden çok çağrılabilir. */
  destroy(): void;
  /**
   * Paketi seçer ve metinleri günceller.
   * @throws {MonaryoError} Paket çizilen paketler arasında değilse `validation_failed`.
   */
  selectPackage(packageId: string): void;
  readonly selectedPackageId: string;
  /** Seçilen yerel ayar. */
  readonly locale: string;
}

/** Simge adı → karakter; akış çizicisi de kullanır. */
export const ICON_GLYPHS: Record<PaywallFeatureIcon, string> = {
  check: '✓',
  star: '★',
  sparkle: '✦',
  lock: '🔒',
  bolt: '⚡',
  heart: '♥',
  gift: '🎁',
  shield: '⛨',
  cloud: '☁',
  infinity: '∞',
};

// Sabit stil; kullanıcı verisi içermez. Renkler ve köşe yarıçapı kök öğedeki CSS değişkenlerinden gelir.
// Yazı boyutları `rem` ile verilir; tarayıcının yazı boyutu ayarını izler.
const STYLES = `
.monaryo-paywall{box-sizing:border-box;position:relative;display:flex;flex-direction:column;gap:12px;padding:20px;background:var(--monaryo-background);color:var(--monaryo-text);font-family:system-ui,-apple-system,"Segoe UI",Roboto,sans-serif;font-size:1rem;line-height:1.4;border-radius:var(--monaryo-radius);max-width:100%;overflow-wrap:anywhere}
.monaryo-paywall *,.monaryo-paywall *::before,.monaryo-paywall *::after{box-sizing:inherit}
.monaryo-paywall--closable{padding-top:56px}
.monaryo-paywall__close{position:absolute;inset-inline-end:8px;top:8px;width:2.5rem;height:2.5rem;border:0;border-radius:50%;background:var(--monaryo-surface);color:var(--monaryo-text);font-size:1.25rem;line-height:1;cursor:pointer}
.monaryo-paywall__image{width:100%;overflow:hidden;border-radius:var(--monaryo-radius)}
.monaryo-paywall__image img{display:block;width:100%;height:100%;object-fit:cover}
.monaryo-paywall__image--contain img{object-fit:contain}
.monaryo-paywall__title{margin:0;font-size:1.75rem;line-height:1.2;font-weight:700}
.monaryo-paywall__subtitle{margin:0;font-size:1.0625rem;color:var(--monaryo-secondary-text)}
.monaryo-paywall__text{margin:0;color:var(--monaryo-secondary-text)}
.monaryo-paywall [hidden]{display:none!important}
.monaryo-paywall__video{position:relative;width:100%;overflow:hidden;border-radius:var(--monaryo-radius);background:var(--monaryo-surface)}
.monaryo-paywall__video video,.monaryo-paywall__video img{display:block;width:100%;height:100%;object-fit:cover}
.monaryo-paywall__image--contain video{object-fit:contain}
.monaryo-paywall__countdown{display:flex;flex-direction:column;align-items:center;gap:2px;padding:10px 14px;border-radius:var(--monaryo-radius);background:var(--monaryo-surface);text-align:center}
.monaryo-paywall__countdown-label{color:var(--monaryo-secondary-text);font-size:.875rem}
.monaryo-paywall__countdown-value{font-size:1.375rem;font-weight:700;font-variant-numeric:tabular-nums}
.monaryo-paywall__countdown-value--ended{font-size:1rem}
.monaryo-paywall__carousel{display:flex;flex-direction:column;gap:8px}
.monaryo-paywall__pages{display:flex;overflow-x:auto;scroll-snap-type:x mandatory;scrollbar-width:none;border-radius:var(--monaryo-radius)}
.monaryo-paywall__pages::-webkit-scrollbar{display:none}
.monaryo-paywall__page{flex:0 0 100%;min-width:0;scroll-snap-align:center;display:flex;flex-direction:column;justify-content:center;gap:6px;text-align:center}
.monaryo-paywall__page-title{margin:0;font-weight:700;font-size:1.125rem}
.monaryo-paywall__page-text{margin:0;color:var(--monaryo-secondary-text)}
.monaryo-paywall__dots{display:flex;justify-content:center;gap:2px}
.monaryo-paywall__dot{width:1.5rem;height:1.5rem;padding:0;border:0;background:none;cursor:pointer}
.monaryo-paywall__dot::before{content:"";display:block;width:.5rem;height:.5rem;margin:auto;border-radius:50%;background:var(--monaryo-secondary-text);opacity:.4}
.monaryo-paywall__dot[aria-current="true"]::before{background:var(--monaryo-accent);opacity:1}
.monaryo-paywall__tabs{display:flex;gap:4px;padding:4px;border-radius:var(--monaryo-radius);background:var(--monaryo-surface)}
.monaryo-paywall__tab{flex:1 1 0;min-width:0;min-height:2.5rem;padding:6px 10px;border:0;border-radius:var(--monaryo-radius);background:none;color:var(--monaryo-text);font:inherit;font-weight:600;cursor:pointer}
.monaryo-paywall__tab[aria-selected="true"]{background:var(--monaryo-accent);color:var(--monaryo-on-accent)}
.monaryo-paywall__pages:focus-visible,.monaryo-paywall__dot:focus-visible,.monaryo-paywall__tab:focus-visible{outline:3px solid var(--monaryo-accent);outline-offset:2px}
.monaryo-paywall__features{list-style:none;margin:0;padding:0;display:flex;flex-direction:column;gap:10px}
.monaryo-paywall__feature{display:flex;gap:10px;align-items:flex-start}
.monaryo-paywall__feature-icon{flex:none;width:1.5rem;text-align:center;color:var(--monaryo-accent)}
.monaryo-paywall__feature-title{display:block;font-weight:600}
.monaryo-paywall__feature-body{display:block;color:var(--monaryo-secondary-text);font-size:.9375rem}
.monaryo-paywall__packages{display:flex;flex-direction:column;gap:8px}
.monaryo-paywall__packages--cards{flex-direction:row;flex-wrap:wrap}
.monaryo-paywall__packages--cards .monaryo-paywall__package{flex:1 1 0;min-width:8rem;flex-direction:column;align-items:flex-start}
.monaryo-paywall__package{display:flex;flex-wrap:wrap;align-items:center;gap:4px 8px;padding:12px 14px;border:2px solid var(--monaryo-border);border-radius:var(--monaryo-radius);background:var(--monaryo-surface);cursor:pointer;outline:none}
.monaryo-paywall__package[aria-checked="true"]{border-color:var(--monaryo-accent)}
.monaryo-paywall__package:focus-visible{box-shadow:0 0 0 3px var(--monaryo-accent)}
.monaryo-paywall__package-label{font-weight:600;flex:1 1 auto}
.monaryo-paywall__badge{padding:2px 8px;border-radius:999px;background:var(--monaryo-accent);color:var(--monaryo-on-accent);font-size:.75rem;font-weight:700}
.monaryo-paywall__price{width:100%;color:var(--monaryo-text)}
.monaryo-paywall__price-per-month{width:100%;color:var(--monaryo-secondary-text);font-size:.875rem}
.monaryo-paywall__cta{width:100%;min-height:3rem;padding:12px 16px;border:0;border-radius:var(--monaryo-radius);background:var(--monaryo-accent);color:var(--monaryo-on-accent);font:inherit;font-weight:700;cursor:pointer}
.monaryo-paywall__cta[disabled],.monaryo-paywall__link[disabled]{opacity:.6;cursor:progress}
.monaryo-paywall__cta:focus-visible,.monaryo-paywall__close:focus-visible,.monaryo-paywall__link:focus-visible{outline:3px solid var(--monaryo-accent);outline-offset:2px}
.monaryo-paywall__legal{display:flex;flex-direction:column;gap:8px;font-size:.8125rem;color:var(--monaryo-secondary-text);text-align:center}
.monaryo-paywall__footnote{margin:0}
.monaryo-paywall__links{display:flex;flex-wrap:wrap;justify-content:center;gap:4px 16px}
.monaryo-paywall__link{padding:0;border:0;background:none;color:inherit;font:inherit;text-decoration:underline;cursor:pointer}
`;

// Çıkış anketi paywall'un dışında, sayfanın üstündeki katmanda çizilir; stilleri ayrıdır.
const SURVEY_STYLES = `
.monaryo-paywall-survey{box-sizing:border-box;width:100%;max-width:560px;display:flex;flex-direction:column;gap:12px;padding:20px 20px max(20px,env(safe-area-inset-bottom));background:var(--monaryo-background);color:var(--monaryo-text);font-family:system-ui,-apple-system,"Segoe UI",Roboto,sans-serif;font-size:1rem;line-height:1.4;border-radius:var(--monaryo-radius) var(--monaryo-radius) 0 0;overflow-wrap:anywhere;text-align:start}
.monaryo-paywall-survey *,.monaryo-paywall-survey *::before,.monaryo-paywall-survey *::after{box-sizing:inherit}
.monaryo-paywall-survey__question{margin:0 0 4px;font-size:1.25rem;line-height:1.25;font-weight:700;outline:none}
.monaryo-paywall-survey__options{display:flex;flex-direction:column;gap:8px}
.monaryo-paywall-survey__option{width:100%;min-height:3rem;padding:12px 14px;border:2px solid var(--monaryo-border);border-radius:var(--monaryo-radius);background:var(--monaryo-surface);color:var(--monaryo-text);font:inherit;font-weight:600;text-align:start;cursor:pointer}
.monaryo-paywall-survey__skip{align-self:center;min-height:2.75rem;padding:8px 16px;border:0;background:none;color:var(--monaryo-secondary-text);font:inherit;font-weight:600;cursor:pointer}
.monaryo-paywall-survey__option:focus-visible,.monaryo-paywall-survey__skip:focus-visible{outline:3px solid var(--monaryo-accent);outline-offset:2px}
`;

let instanceCounter = 0;

export function isHttpsUrl(value: string): boolean {
  try {
    return new URL(value).protocol === 'https:';
  } catch {
    return false;
  }
}

function callSafely(name: string, callback: (() => void) | undefined): void {
  if (!callback) return;
  try {
    callback();
  } catch (error) {
    // Uygulamanın geri çağrısındaki hata paywall'un çalışmasını durdurmamalı.
    log.error(`Monaryo: paywall ${name} geri çağrısı hata fırlattı`, error);
  }
}

export interface ViewLike {
  matchMedia?: (query: string) => MediaQueryList;
  navigator?: { languages?: readonly string[]; language?: string; connection?: { saveData?: boolean } };
}

// Sayaç başlangıcı ve çıkış teklifi sıklığı tarayıcıda saklanır; oturum sınırı sayfa açık kaldıkça geçerlidir.
let stateStore: PaywallStateStore | null = null;
const exitOffersThisSession = new Set<string>();
const exitSurveysThisSession = new Set<string>();

function browserState(): PaywallStateStore {
  if (stateStore) return stateStore;
  const storage = createDefaultStorage() as MemoryStorage | LocalStorageAdapter;
  stateStore = { get: (key) => storage.getItem(key), set: (key, value) => storage.setItem(key, value) };
  return stateStore;
}

const REDUCED_MOTION = '(prefers-reduced-motion: reduce)';
const REDUCED_DATA = '(prefers-reduced-data: reduce)';

/** Çizilen ekranın paywall akışındaki yeri. */
interface Presentation {
  isExitOffer: boolean;
  /** Kapatma yerine çıkış teklifine geçildiyse `true` döner. */
  showExitOffer: () => boolean;
  /** Çıkış anketi açıldıysa `true` döner; `finish` anket kapanınca bir kez çağrılır. */
  showExitSurvey: (finish: () => void) => boolean;
  /** Anket açıkken kapatma yok sayılır. */
  isSurveyOpen: () => boolean;
}

/** `drawPaywall` sonucu: çıkış anketi ana paywall'un olay alanlarını, görünümünü ve metinlerini buradan alır. */
interface DrawnPaywall extends PaywallHandle {
  eventInput(type: PaywallEventType): PaywallEventInput;
  readonly model: FullPaywallModel;
  /** Belgenin metni, özel değişkenleri doldurulmuş. */
  text(key: string): string;
}

/** Açık anket; `dismiss` geri çağrı olmadan kaldırır. */
interface OpenSurvey {
  dismiss(): void;
}

export function preferredLanguages(view: ViewLike | null): string[] {
  const navigator = view?.navigator ?? (globalThis as { navigator?: ViewLike['navigator'] }).navigator;
  if (!navigator) return [];
  const languages = [...(navigator.languages ?? [])];
  if (navigator.language) languages.push(navigator.language);
  return languages.filter((tag) => typeof tag === 'string' && tag !== '');
}

/**
 * Teklifin paywall belgesini `container` içine çizer. Metinler her zaman `textContent` ile yazılır (HTML yorumlanmaz);
 * bağlantılar yalnız `https` adreslerdir ve yeni sekmede `rel="noopener noreferrer"` ile açılır.
 *
 * @throws {MonaryoError} Teklifte paywall yoksa `paywall_not_found`; belge desteklenmeyen şemadaysa
 *   `unsupported_paywall_schema`, geçersizse `invalid_paywall_document`; teklifte belgedeki paketlerden hiçbiri
 *   yoksa `paywall_no_packages`.
 */
export function renderPaywall(container: HTMLElement, offering: Offering, options: RenderPaywallOptions = {}): PaywallHandle {
  let survey: OpenSurvey | null = null;
  // Anket ana paywall'undur: çıkış teklifinden sonra sorulsa da olayı ve metinleri ana belgeden gelir.
  const showExitSurvey = (finish: () => void): boolean => {
    const definition = offering.paywall?.document?.exitSurvey;
    const host = container.ownerDocument?.body;
    const paywallId = offering.paywall!.id;
    if (!definition || !host || survey) return false;
    if (!shouldShowExitSurvey(definition, paywallId, exitSurveysThisSession, browserState(), Date.now(), Math.random)) return false;
    markExitSurveyShown(paywallId, exitSurveysThisSession, browserState(), Date.now());
    survey = openExitSurvey(host, definition, main, options, () => {
      survey = null;
      finish();
    });
    return true;
  };
  const isSurveyOpen = () => survey !== null;
  const showExitOffer = (): boolean => {
    const exit = offering.paywall?.exitOffer;
    if (!exit || !canShowExitOffer(exit.frequency, offering.paywall!.id, exitOffersThisSession, browserState(), Date.now())) return false;
    const previous = current;
    try {
      current = drawPaywall(container, exit.offering, options, { isExitOffer: true, showExitOffer: () => false, showExitSurvey, isSurveyOpen });
    } catch (error) {
      // İkinci ekran çizilemiyorsa (ör. paket kalmadı) kullanıcı bekletilmeden kapatılır.
      log.error('Monaryo: çıkış teklifi çizilemedi', error);
      return false;
    }
    markExitOfferShown(offering.paywall!.id, exitOffersThisSession, browserState(), Date.now());
    previous.destroy();
    return true;
  };
  const main = drawPaywall(container, offering, options, { isExitOffer: false, showExitOffer, showExitSurvey, isSurveyOpen });
  let current: DrawnPaywall = main;
  return {
    destroy: () => {
      survey?.dismiss();
      survey = null;
      current.destroy();
    },
    selectPackage: (packageId) => current.selectPackage(packageId),
    get selectedPackageId() {
      return current.selectedPackageId;
    },
    get locale() {
      return current.locale;
    },
  };
}

function drawPaywall(container: HTMLElement, offering: Offering, options: RenderPaywallOptions, presentation: Presentation): DrawnPaywall {
  const paywall = offering?.paywall;
  if (!paywall) {
    throw new MonaryoError({ code: 'paywall_not_found', status: 0, message: `Monaryo: "${offering?.identifier ?? ''}" teklifinde paywall yok` });
  }
  if (!paywall.document) {
    const reason = paywall.documentError ?? { code: 'invalid_paywall_document' as const, message: 'Monaryo: paywall belgesi yok' };
    throw new MonaryoError({ code: reason.code, status: 0, message: reason.message });
  }
  // Çıkış teklifi kullanıcıyı ekranda tutamaz: kapatma düğmesi belgede kapalı olsa da gösterilir.
  const document = presentation.isExitOffer ? { ...paywall.document, closeButton: true } : paywall.document;
  const doc = container?.ownerDocument;
  if (!doc || typeof doc.createElement !== 'function') {
    throw new MonaryoError({ code: 'configuration_error', status: 0, message: 'Monaryo: renderPaywall bir DOM öğesi bekler' });
  }
  const view = (doc.defaultView as ViewLike | null) ?? null;
  const requestedLocale = options.locale ?? preferredLanguages(view);

  const darkQuery =
    (options.colorScheme ?? 'auto') === 'auto' && typeof view?.matchMedia === 'function'
      ? view.matchMedia('(prefers-color-scheme: dark)')
      : null;
  const currentScheme = (): PaywallColorScheme =>
    options.colorScheme === 'dark' || options.colorScheme === 'light' ? options.colorScheme : darkQuery?.matches ? 'dark' : 'light';

  const purchaser =
    typeof options.monaryo?.purchase === 'function' && typeof options.monaryo.restorePurchases === 'function'
      ? (options.monaryo as PaywallPurchaser)
      : null;
  const usesTestStore = purchaser?.usesTestStore === true;
  // Test Store'da ödeme alınmaz; gerçek fiyat gösterilmez.
  const pricesOf = (shown: Offering) => ({
    ...(usesTestStore ? {} : webPaywallPrices(shown, selectPaywallLocale(document, requestedLocale))),
    ...(shown === offering && !presentation.isExitOffer ? options.prices : {}),
    ...options.offeringPrices?.[shown.identifier],
  });

  const countdownComponent = document.components.find((c) => c.type === 'countdown');
  const readTimer = (): CountdownState | undefined =>
    countdownComponent ? readCountdown(countdownComponent, paywall.id, browserState(), Date.now()) : undefined;
  let countdown = readTimer();
  // Süre dolunca paketler, fiyatlar, satın alma ve olaylar belgenin gösterdiği teklife geçer.
  const shownOffering = (): Offering =>
    (countdown?.ended && countdownComponent?.offeringId ? paywall.linkedOfferings?.[countdownComponent.offeringId] : undefined) ?? offering;

  let selectedPackageId: string | undefined;
  let selectedTabId: string | undefined;
  const compute = (): FullPaywallModel => {
    const shown = shownOffering();
    return buildFullPaywallModel(document, {
      locale: requestedLocale,
      colorScheme: currentScheme(),
      prices: pricesOf(shown),
      availablePackageIds: shown.packages.map((pkg) => pkg.identifier),
      usesLinkedOffering: shown !== offering,
      selectedPackageId,
      selectedTabId,
      variables: { ...options.monaryo?.paywallVariables, ...options.variables },
      countdown,
      country: options.monaryo?.paywallCountry,
    });
  };
  let model = compute();
  selectedPackageId = model.selectedPackageId;
  selectedTabId = model.selectedTabId ?? undefined;
  const refresh = () => {
    model = compute();
    for (const update of updaters) update(model);
  };

  const id = `monaryo-paywall-${++instanceCounter}`;
  const cleanups: Array<() => void> = [];
  const updaters: Array<(m: FullPaywallModel) => void> = [];
  const listen = (target: EventTarget, type: string, handler: (event: Event) => void) => {
    target.addEventListener(type, handler);
    cleanups.push(() => target.removeEventListener(type, handler));
  };
  const el = <K extends keyof HTMLElementTagNameMap>(tag: K, className?: string): HTMLElementTagNameMap[K] => {
    const element = doc.createElement(tag);
    if (className) element.setAttribute('class', className);
    return element;
  };

  const eventInput = (type: PaywallEventType): PaywallEventInput => {
    const input: PaywallEventInput = {
      type,
      offeringId: shownOffering().identifier,
      paywallId: paywall.id,
      paywallVersion: paywall.version,
      locale: model.locale,
    };
    if (paywall.experimentId !== undefined) input.experimentId = paywall.experimentId;
    if (paywall.variant !== undefined) input.variant = paywall.variant;
    if (paywall.placement !== undefined) input.placement = paywall.placement;
    if (presentation.isExitOffer) input.exitOffer = true;
    if (type === 'purchase_started') input.packageId = model.selectedPackageId;
    return input;
  };
  const sendEvent = (type: PaywallEventType) => trackEvent(options, eventInput(type));

  const root = el('div', 'monaryo-paywall');
  root.setAttribute('id', id);
  root.setAttribute('role', 'region');
  const style = el('style');
  style.textContent = STYLES;
  root.appendChild(style);
  updaters.push((m) => {
    root.setAttribute('dir', m.dir);
    root.setAttribute('lang', m.locale);
    root.setAttribute('data-color-scheme', m.colorScheme);
    for (const [name, value] of Object.entries(m.cssVariables)) root.style.setProperty(name, value);
  });

  let destroyed = false;
  const testStoreClient = options.purchaseWithTestStore === true && usesTestStore ? purchaser : null;
  const purchaserFor = (pkg: Package): PaywallPurchaser | null => testStoreClient ?? (!usesTestStore && pkg.webProduct ? purchaser : null);
  const restorer = testStoreClient ?? (!usesTestStore && offering.packages.some((pkg) => pkg.webProduct) ? purchaser : null);
  // Paywall kaldırılınca süren ödeme bekleyişi biter; ödeme yine de yapılırsa hak sunucuda açılır.
  const lifetime = new AbortController();
  const outerSignal = options.purchaseOptions?.signal;
  if (outerSignal) {
    if (outerSignal.aborted) lifetime.abort();
    else outerSignal.addEventListener('abort', () => lifetime.abort(), { once: true });
  }
  const fail = (error: unknown, action: 'purchase' | 'restore') => {
    if (options.onError) callSafely('onError', () => options.onError!(error, action));
    else log.error(`Monaryo: ${action === 'purchase' ? 'satın alma' : 'geri yükleme'} başarısız`, error);
  };
  // Sürmekte olan işlem varken CTA ve geri yükleme yeniden tetiklenmez.
  let busy = false;
  const busyTargets: HTMLElement[] = [];
  const setBusy = (value: boolean) => {
    busy = value;
    root.setAttribute('aria-busy', String(value));
    for (const target of busyTargets) {
      if (value) target.setAttribute('disabled', '');
      else target.removeAttribute('disabled');
    }
  };
  const runPurchaser = <T>(action: 'purchase' | 'restore', task: () => Promise<T>, done: (value: T) => void) => {
    if (busy || destroyed) return;
    setBusy(true);
    task().then(
      (value) => {
        if (!destroyed) setBusy(false);
        done(value);
      },
      (error: unknown) => {
        if (!destroyed) setBusy(false);
        if (isMonaryoError(error) && error.code === 'purchase_cancelled') return;
        fail(error, action);
      },
    );
  };
  // Satın alan ya da alımını geri yükleyen kullanıcıya çıkış teklifi gösterilmez.
  let acquired = false;
  const finishClose = () => {
    if (options.onClose) callSafely('onClose', options.onClose);
    else handle.destroy();
  };
  const close = () => {
    if (destroyed || presentation.isSurveyOpen()) return;
    sendEvent('paywall_close');
    if (!acquired && !busy && presentation.showExitOffer()) return;
    // Çıkış teklifi yoksa ya da o da satın alınmadan kapatıldıysa anket sorulur; kapatma geri çağrısı anketten sonra gelir.
    if (!acquired && !busy && presentation.showExitSurvey(finishClose)) return;
    finishClose();
  };

  if (model.closeButton) {
    const button = el('button', 'monaryo-paywall__close');
    // Üst boşluk, uzun başlığın düğmenin altına girmesini önler.
    root.className += ' monaryo-paywall--closable';
    button.setAttribute('type', 'button');
    const glyph = el('span');
    glyph.setAttribute('aria-hidden', 'true');
    glyph.textContent = '×';
    button.appendChild(glyph);
    updaters.push((m) => button.setAttribute('aria-label', m.closeButton?.label ?? ''));
    listen(button, 'click', close);
    listen(root, 'keydown', (event) => {
      if ((event as KeyboardEvent).key === 'Escape') {
        event.preventDefault();
        close();
      }
    });
    root.appendChild(button);
  }

  const titleId = `${id}-title`;
  const hasTitle = model.components.some((c) => c.type === 'title');
  if (hasTitle) root.setAttribute('aria-labelledby', titleId);
  let titleAssigned = false;
  let radios: Array<{ id: string; element: HTMLElement }> = [];

  const select = (packageId: string, focus: boolean) => {
    selectedPackageId = packageId;
    refresh();
    if (focus) radios.find((radio) => radio.id === packageId)?.element.focus();
  };

  const prefers = (query: string) => typeof view?.matchMedia === 'function' && view.matchMedia(query).matches;
  const reducedMotion = prefers(REDUCED_MOTION);

  const videoElement = (component: Extract<PaywallModelComponent, { type: 'video' }>, index: number): HTMLElement => {
    const frame = el('div', `monaryo-paywall__video${component.fit === 'contain' ? ' monaryo-paywall__image--contain' : ''}`);
    frame.style.setProperty('aspect-ratio', String(component.aspectRatio));
    const label = (node: HTMLElement, m: FullPaywallModel) => {
      const { alt } = m.components[index] as Extract<PaywallModelComponent, { type: 'video' }>;
      if (node === video) {
        if (alt === null) video.removeAttribute('aria-label');
        else video.setAttribute('aria-label', alt);
        return;
      }
      node.setAttribute('alt', alt ?? '');
    };
    const video = el('video');
    video.muted = component.muted;
    video.loop = component.loop;
    for (const name of ['playsinline', 'controls', 'disablepictureinpicture', ...(component.muted ? ['muted'] : []), ...(component.loop ? ['loop'] : [])]) {
      video.setAttribute(name, '');
    }
    video.setAttribute('poster', component.posterUrl);
    video.setAttribute('src', component.url);
    // Sesli video, azaltılmış hareket ve veri tasarrufu kullanıcının başlatmasını bekler; dosya da o ana dek indirilmez.
    const autoplay = component.muted && !reducedMotion && !prefers(REDUCED_DATA) && view?.navigator?.connection?.saveData !== true;
    video.setAttribute('preload', autoplay ? 'auto' : 'none');
    if (autoplay) video.setAttribute('autoplay', '');
    let shown: HTMLElement = video;
    listen(video, 'error', () => {
      if (shown !== video) return;
      const poster = el('img');
      poster.setAttribute('src', component.posterUrl);
      shown = poster;
      label(poster, model);
      frame.removeChild(video);
      frame.appendChild(poster);
    });
    updaters.push((m) => {
      label(shown, m);
      if (!m.visible[index]) video.pause?.();
    });
    cleanups.push(() => video.pause?.());
    frame.appendChild(video);
    return frame;
  };

  const carouselElement = (component: Extract<PaywallModelComponent, { type: 'carousel' }>, index: number): HTMLElement => {
    const total = component.pages.length;
    const box = el('div', 'monaryo-paywall__carousel');
    const track = el('div', 'monaryo-paywall__pages');
    track.setAttribute('tabindex', '0');
    track.setAttribute('role', 'group');
    const dots = el('div', 'monaryo-paywall__dots');
    let position = 0;
    const mark = (next: number) => {
      position = next;
      track.setAttribute('aria-label', `${next + 1} / ${total}`);
      dotButtons.forEach((dot, i) => dot.setAttribute('aria-current', String(i === next)));
    };
    const goTo = (next: number) => {
      // Sağdan sola düzende kaydırma konumu sıfırdan eksiye gider.
      const left = next * track.clientWidth * (model.dir === 'rtl' ? -1 : 1);
      track.scrollTo?.({ left, behavior: reducedMotion ? 'auto' : 'smooth' });
      mark(next);
    };
    const slides = component.pages.map((page, pageIndex) => {
      const slide = el('div', 'monaryo-paywall__page');
      slide.setAttribute('role', 'group');
      slide.setAttribute('aria-label', `${pageIndex + 1} / ${total}`);
      const img = el('img');
      if (page.url !== null && isHttpsUrl(page.url)) {
        const frame = el('div', `monaryo-paywall__image${component.fit === 'contain' ? ' monaryo-paywall__image--contain' : ''}`);
        frame.style.setProperty('aspect-ratio', String(component.aspectRatio));
        img.setAttribute('src', page.url);
        img.setAttribute('decoding', 'async');
        frame.appendChild(img);
        slide.appendChild(frame);
      }
      const title = el('p', 'monaryo-paywall__page-title');
      const text = el('p', 'monaryo-paywall__page-text');
      if (page.title !== null) slide.appendChild(title);
      if (page.text !== null) slide.appendChild(text);
      track.appendChild(slide);
      return { img, title, text };
    });
    const dotButtons = component.pages.map((_, pageIndex) => {
      const dot = el('button', 'monaryo-paywall__dot');
      dot.setAttribute('type', 'button');
      dot.setAttribute('aria-label', `${pageIndex + 1} / ${total}`);
      listen(dot, 'click', () => {
        stop();
        goTo(pageIndex);
      });
      dots.appendChild(dot);
      return dot;
    });
    updaters.push((m) => {
      const { pages } = m.components[index] as Extract<PaywallModelComponent, { type: 'carousel' }>;
      pages.forEach((page, pageIndex) => {
        const slide = slides[pageIndex]!;
        slide.img.setAttribute('alt', page.alt ?? '');
        slide.title.textContent = page.title ?? '';
        slide.text.textContent = page.text ?? '';
      });
    });
    listen(track, 'scroll', () => {
      if (track.clientWidth > 0) mark(Math.min(total - 1, Math.round(Math.abs(track.scrollLeft) / track.clientWidth)));
    });
    let timer: ReturnType<typeof setInterval> | undefined;
    const stop = () => clearInterval(timer);
    if (component.autoAdvanceSeconds !== null && !reducedMotion) {
      timer = setInterval(() => goTo((position + 1) % total), component.autoAdvanceSeconds * 1000);
      // Kullanıcı sayfayla ilgilenince ya da klavye odağı gelince sayfalar altından kaymaz.
      for (const type of ['pointerdown', 'touchstart', 'wheel', 'keydown', 'focusin']) listen(box, type, stop);
      cleanups.push(stop);
    }
    mark(0);
    box.appendChild(track);
    box.appendChild(dots);
    return box;
  };

  model.components.forEach((component, index) => {
    // Bileşen modeli her güncellemede aynı sırada üretilir; dizinle eşleştirilir.
    const current = <T extends PaywallModelComponent['type']>(m: FullPaywallModel, _type: T) =>
      m.components[index] as Extract<PaywallModelComponent, { type: T }>;
    const add = (node: HTMLElement) => {
      updaters.push((m) => {
        if (m.visible[index]) node.removeAttribute('hidden');
        else node.setAttribute('hidden', '');
      });
      root.appendChild(node);
    };
    switch (component.type) {
      case 'image': {
        if (!isHttpsUrl(component.url)) break;
        const frame = el('div', `monaryo-paywall__image${component.fit === 'contain' ? ' monaryo-paywall__image--contain' : ''}`);
        frame.style.setProperty('aspect-ratio', String(component.aspectRatio));
        const img = el('img');
        img.setAttribute('src', component.url);
        img.setAttribute('loading', 'lazy');
        img.setAttribute('decoding', 'async');
        updaters.push((m) => {
          const alt = current(m, 'image').alt;
          img.setAttribute('alt', alt ?? '');
          if (alt === null) img.setAttribute('aria-hidden', 'true');
          else img.removeAttribute('aria-hidden');
        });
        frame.appendChild(img);
        add(frame);
        break;
      }
      case 'title':
      case 'subtitle':
      case 'text': {
        const node = component.type === 'title' ? el('h2', 'monaryo-paywall__title') : el('p', `monaryo-paywall__${component.type}`);
        if (component.type === 'title' && !titleAssigned) {
          node.setAttribute('id', titleId);
          titleAssigned = true;
        }
        const type = component.type;
        updaters.push((m) => {
          node.textContent = current(m, type).text;
        });
        add(node);
        break;
      }
      case 'features': {
        const list = el('ul', 'monaryo-paywall__features');
        component.items.forEach((item, itemIndex) => {
          const li = el('li', 'monaryo-paywall__feature');
          const icon = el('span', 'monaryo-paywall__feature-icon');
          icon.setAttribute('aria-hidden', 'true');
          icon.setAttribute('data-icon', item.icon);
          icon.textContent = ICON_GLYPHS[item.icon];
          const content = el('div');
          const title = el('span', 'monaryo-paywall__feature-title');
          const body = el('span', 'monaryo-paywall__feature-body');
          content.appendChild(title);
          updaters.push((m) => {
            const next = current(m, 'features').items[itemIndex]!;
            title.textContent = next.title;
            body.textContent = next.body ?? '';
            if (next.body === null) body.parentNode?.removeChild(body);
            else if (body.parentNode !== content) content.appendChild(body);
          });
          li.appendChild(icon);
          li.appendChild(content);
          list.appendChild(li);
        });
        add(list);
        break;
      }
      case 'packages': {
        const group = el('div', `monaryo-paywall__packages monaryo-paywall__packages--${component.style}`);
        group.setAttribute('role', 'radiogroup');
        if (hasTitle) group.setAttribute('aria-labelledby', titleId);
        group.setAttribute('id', `${id}-packages`);
        let radioUpdaters: Array<(m: FullPaywallModel) => void> = [];
        let drawnIds = '';
        // Sekme ya da teklif değişince liste baştan kurulur; yalnız seçim değişince satırlar yerinde güncellenir.
        const drawRadios = (packages: typeof component.packages) => {
          for (const radio of radios) group.removeChild(radio.element);
          radioUpdaters = [];
          radios = packages.map((pkg, pkgIndex) => {
            const radio = el('div', 'monaryo-paywall__package');
            radio.setAttribute('role', 'radio');
            radio.setAttribute('id', `${id}-package-${pkgIndex}`);
            radio.setAttribute('data-package-id', pkg.id);
            const label = el('span', 'monaryo-paywall__package-label');
            const badge = el('span', 'monaryo-paywall__badge');
            const price = el('span', 'monaryo-paywall__price');
            const perMonth = el('span', 'monaryo-paywall__price-per-month');
            radio.appendChild(label);
            radioUpdaters.push((m) => {
              const next = current(m, 'packages').packages[pkgIndex]!;
              radio.setAttribute('aria-checked', String(next.selected));
              radio.setAttribute('tabindex', next.selected ? '0' : '-1');
              label.textContent = next.label;
              // Boş metinli öğeler eklenmez; yer tutucusuz önizleme temiz kalır.
              const optional: Array<[HTMLElement, string | null]> = [
                [badge, next.badge],
                [price, next.priceText],
                [perMonth, next.pricePerMonthText],
              ];
              for (const [node, text] of optional) {
                node.textContent = text ?? '';
                if (text === null) node.parentNode?.removeChild(node);
                else if (node.parentNode !== radio) radio.appendChild(node);
              }
            });
            listen(radio, 'click', () => select(pkg.id, true));
            group.appendChild(radio);
            return { id: pkg.id, element: radio };
          });
        };
        updaters.push((m) => {
          const { packages } = current(m, 'packages');
          const ids = packages.map((pkg) => pkg.id).join('\n');
          if (ids !== drawnIds) drawRadios(packages);
          drawnIds = ids;
          for (const update of radioUpdaters) update(m);
        });
        listen(group, 'keydown', (event) => {
          const key = (event as KeyboardEvent).key;
          const position = radios.findIndex((radio) => radio.id === model.selectedPackageId);
          const rtl = model.dir === 'rtl';
          let target: number | null = null;
          if (key === 'ArrowDown' || key === (rtl ? 'ArrowLeft' : 'ArrowRight')) target = (position + 1) % radios.length;
          else if (key === 'ArrowUp' || key === (rtl ? 'ArrowRight' : 'ArrowLeft')) target = (position - 1 + radios.length) % radios.length;
          else if (key === 'Home') target = 0;
          else if (key === 'End') target = radios.length - 1;
          else if (key === 'Enter' || key === ' ' || key === 'Spacebar') {
            const focused = radios.find((radio) => radio.element === event.target);
            if (focused) {
              event.preventDefault();
              select(focused.id, true);
            }
            return;
          }
          if (target === null) return;
          event.preventDefault();
          select(radios[target]!.id, true);
        });
        root.appendChild(group);
        break;
      }
      case 'cta': {
        const button = el('button', 'monaryo-paywall__cta');
        button.setAttribute('type', 'button');
        updaters.push((m) => {
          button.textContent = current(m, 'cta').text;
        });
        busyTargets.push(button);
        listen(button, 'click', () => {
          if (busy) return;
          sendEvent('purchase_started');
          const packageId = model.selectedPackageId;
          if (options.onPurchase) {
            callSafely('onPurchase', () => options.onPurchase!(packageId));
            return;
          }
          const pkg = shownOffering().packages.find((candidate) => candidate.identifier === packageId);
          const client = pkg ? purchaserFor(pkg) : null;
          if (client && pkg) {
            runPurchaser(
              'purchase',
              () => client.purchase(pkg, { ...options.purchaseOptions, signal: lifetime.signal }),
              (result) => {
                acquired = true;
                if (options.onPurchaseCompleted) callSafely('onPurchaseCompleted', () => options.onPurchaseCompleted!(result));
              },
            );
          }
        });
        root.appendChild(button);
        break;
      }
      case 'legal': {
        const legal = el('div', 'monaryo-paywall__legal');
        const footnote = el('p', 'monaryo-paywall__footnote');
        const links = el('div', 'monaryo-paywall__links');
        const link = (url: string): HTMLElement => {
          if (!isHttpsUrl(url)) return el('span', 'monaryo-paywall__link');
          const anchor = el('a', 'monaryo-paywall__link');
          anchor.setAttribute('href', url);
          anchor.setAttribute('target', '_blank');
          anchor.setAttribute('rel', 'noopener noreferrer');
          return anchor;
        };
        const terms = link(component.termsUrl);
        const privacy = link(component.privacyUrl);
        const restore = el('button', 'monaryo-paywall__link monaryo-paywall__restore');
        restore.setAttribute('type', 'button');
        busyTargets.push(restore);
        listen(restore, 'click', () => {
          if (busy) return;
          if (options.onRestore || !restorer) {
            callSafely('onRestore', options.onRestore);
            return;
          }
          runPurchaser(
            'restore',
            () => restorer.restorePurchases(),
            (info) => {
              acquired = Object.keys(info.activeEntitlements).length > 0;
              if (options.onRestoreCompleted) callSafely('onRestoreCompleted', () => options.onRestoreCompleted!(info));
            },
          );
        });
        links.appendChild(terms);
        links.appendChild(privacy);
        links.appendChild(restore);
        legal.appendChild(links);
        updaters.push((m) => {
          const next = current(m, 'legal');
          terms.textContent = next.termsLabel;
          privacy.textContent = next.privacyLabel;
          restore.textContent = next.restoreLabel;
          footnote.textContent = next.footnote ?? '';
          if (next.footnote === null) footnote.parentNode?.removeChild(footnote);
          else if (footnote.parentNode !== legal) legal.insertBefore(footnote, links);
        });
        root.appendChild(legal);
        break;
      }
      case 'spacer': {
        const spacer = el('div', 'monaryo-paywall__spacer');
        spacer.setAttribute('aria-hidden', 'true');
        spacer.style.setProperty('height', `${component.size}px`);
        add(spacer);
        break;
      }
      case 'countdown': {
        const box = el('div', 'monaryo-paywall__countdown');
        const label = el('span', 'monaryo-paywall__countdown-label');
        label.setAttribute('id', `${id}-countdown`);
        const value = el('span', 'monaryo-paywall__countdown-value');
        box.appendChild(value);
        updaters.push((m) => {
          const next = current(m, 'countdown');
          label.textContent = next.label ?? '';
          if (next.label === null) label.parentNode?.removeChild(label);
          else if (label.parentNode !== box) box.insertBefore(label, value);
          // `timer` rolü kendiliğinden duyurulmaz; ekran okuyucu her saniye konuşmaz.
          if (next.ended) value.removeAttribute('role');
          else value.setAttribute('role', 'timer');
          if (next.label === null) value.removeAttribute('aria-describedby');
          else value.setAttribute('aria-describedby', `${id}-countdown`);
          value.setAttribute('class', `monaryo-paywall__countdown-value${next.ended ? ' monaryo-paywall__countdown-value--ended' : ''}`);
          value.textContent = next.text;
        });
        add(box);
        if (countdown?.ended) break;
        const timer = setInterval(() => {
          countdown = readTimer();
          if (!countdown?.ended) {
            value.textContent = formatCountdown(countdown?.remainingSeconds ?? 0, model.locale);
            return;
          }
          clearInterval(timer);
          refresh();
        }, 1000);
        cleanups.push(() => clearInterval(timer));
        break;
      }
      case 'video': {
        if (!isHttpsUrl(component.url) || !isHttpsUrl(component.posterUrl)) break;
        add(videoElement(component, index));
        break;
      }
      case 'carousel': {
        add(carouselElement(component, index));
        break;
      }
      case 'tabs': {
        const list = el('div', 'monaryo-paywall__tabs');
        list.setAttribute('role', 'tablist');
        let buttons: Array<{ id: string; element: HTMLElement }> = [];
        const choose = (tabId: string, focus: boolean) => {
          if (tabId !== model.selectedTabId) {
            selectedTabId = tabId;
            selectedPackageId = undefined;
            refresh();
            selectedPackageId = model.selectedPackageId;
          }
          if (focus) buttons.find((button) => button.id === tabId)?.element.focus();
        };
        let drawnTabs = '';
        updaters.push((m) => {
          const { tabs } = current(m, 'tabs');
          const ids = tabs.map((tab) => tab.id).join('\n');
          if (ids !== drawnTabs) {
            for (const button of buttons) list.removeChild(button.element);
            buttons = tabs.map((tab) => {
              const button = el('button', 'monaryo-paywall__tab');
              button.setAttribute('type', 'button');
              button.setAttribute('role', 'tab');
              button.setAttribute('aria-controls', `${id}-packages`);
              button.setAttribute('data-tab-id', tab.id);
              listen(button, 'click', () => choose(tab.id, false));
              list.appendChild(button);
              return { id: tab.id, element: button };
            });
            drawnTabs = ids;
          }
          tabs.forEach((tab, tabIndex) => {
            const button = buttons[tabIndex]!.element;
            button.textContent = tab.label;
            button.setAttribute('aria-selected', String(tab.selected));
            button.setAttribute('tabindex', tab.selected ? '0' : '-1');
          });
        });
        listen(list, 'keydown', (event) => {
          const key = (event as KeyboardEvent).key;
          const step = key === (model.dir === 'rtl' ? 'ArrowLeft' : 'ArrowRight') ? 1 : key === (model.dir === 'rtl' ? 'ArrowRight' : 'ArrowLeft') ? -1 : 0;
          if (step === 0) return;
          event.preventDefault();
          const position = buttons.findIndex((button) => button.id === model.selectedTabId);
          choose(buttons[(position + step + buttons.length) % buttons.length]!.id, true);
        });
        add(list);
        break;
      }
    }
  });

  for (const update of updaters) update(model);

  if (darkQuery) {
    const onSchemeChange = refresh;
    if (typeof darkQuery.addEventListener === 'function') {
      darkQuery.addEventListener('change', onSchemeChange);
      cleanups.push(() => darkQuery.removeEventListener('change', onSchemeChange));
    }
  }

  container.appendChild(root);

  const surveyVariables = (): Record<string, string> => {
    const given = sanitizePaywallVariables({ ...options.monaryo?.paywallVariables, ...options.variables });
    const values: Record<string, string> = {};
    for (const [name, { defaultKey }] of Object.entries(document.variables ?? {})) {
      values[name] = given[name] ?? resolvePaywallString(document, model.locale, defaultKey);
    }
    return values;
  };
  const handle: DrawnPaywall = {
    eventInput,
    get model() {
      return model;
    },
    text: (key) => fillPaywallPlaceholders(resolvePaywallString(document, model.locale, key), {}, surveyVariables()),
    destroy() {
      if (destroyed) return;
      destroyed = true;
      lifetime.abort();
      for (const cleanup of cleanups.splice(0)) cleanup();
      root.parentNode?.removeChild(root);
    },
    selectPackage(packageId: string) {
      if (destroyed) return;
      if (!model.packageIds.includes(packageId)) {
        // Paket başka bir sekmedeyse o sekmeye geçilir.
        const tab = document.components.find((c) => c.type === 'tabs')?.tabs.find((candidate) => candidate.packageIds.includes(packageId));
        const available = shownOffering().packages.some((pkg) => pkg.identifier === packageId);
        if (tab && available && model.selectedTabId !== null) {
          selectedTabId = tab.id;
          select(packageId, false);
          return;
        }
        throw new MonaryoError({
          code: 'validation_failed',
          status: 0,
          message: `Monaryo: "${packageId}" paketi bu paywall'da yok`,
          fields: { packageId: 'unknown' },
        });
      }
      select(packageId, false);
    },
    get selectedPackageId() {
      return model.selectedPackageId;
    },
    get locale() {
      return model.locale;
    },
  };

  if (presentation.isExitOffer) {
    root.setAttribute('tabindex', '-1');
    root.focus();
  }
  sendEvent('paywall_impression');
  return handle;
}

function trackEvent(options: RenderPaywallOptions, input: PaywallEventInput): void {
  if (options.sendEvents === false || !options.monaryo) return;
  options.monaryo.trackPaywallEvent(input).catch((error: unknown) => {
    log.error(`Monaryo: ${input.type} olayı kuyruğa alınamadı`, error);
  });
}

/**
 * Çıkış anketini (sözleşme 7.1, 1.5.0) sayfanın üstünde `role="dialog"` katmanında açar: odak soruya gelir, Tab katmanın
 * içinde döner, Escape ve "Geç" olay göndermeden kapatır. Seçenek `paywall_survey_response` olayını ana paywall'un
 * alanlarıyla gönderir. `done` anket kapanınca bir kez çağrılır.
 */
function openExitSurvey(host: HTMLElement, survey: PaywallExitSurvey, main: DrawnPaywall, options: RenderPaywallOptions, done: () => void): OpenSurvey {
  const doc = host.ownerDocument;
  const model = main.model;
  const el = <K extends keyof HTMLElementTagNameMap>(tag: K, className: string): HTMLElementTagNameMap[K] => {
    const element = doc.createElement(tag);
    element.setAttribute('class', className);
    return element;
  };
  const overlay = createOverlay(host, 'monaryo-paywall-survey-layer');
  const layout = { display: 'flex', 'align-items': 'flex-end', 'justify-content': 'center', background: 'rgba(0,0,0,0.5)' };
  for (const [name, value] of Object.entries(layout)) overlay.element.style.setProperty(name, value);

  const id = `monaryo-paywall-survey-${++instanceCounter}`;
  const panel = el('div', 'monaryo-paywall-survey');
  panel.setAttribute('id', id);
  panel.setAttribute('role', 'dialog');
  panel.setAttribute('aria-modal', 'true');
  panel.setAttribute('aria-labelledby', `${id}-question`);
  panel.setAttribute('dir', model.dir);
  panel.setAttribute('lang', model.locale);
  panel.setAttribute('data-color-scheme', model.colorScheme);
  for (const [name, value] of Object.entries(model.cssVariables)) panel.style.setProperty(name, value);
  const style = doc.createElement('style');
  style.textContent = SURVEY_STYLES;
  panel.appendChild(style);

  const question = el('h2', 'monaryo-paywall-survey__question');
  question.setAttribute('id', `${id}-question`);
  question.setAttribute('tabindex', '-1');
  question.textContent = main.text(survey.questionKey);
  panel.appendChild(question);

  let closed = false;
  const finish = (optionId: string | null) => {
    if (closed) return;
    closed = true;
    overlay.close();
    if (optionId !== null) trackEvent(options, { ...main.eventInput('paywall_survey_response'), surveyOption: optionId });
    done();
  };

  const list = el('div', 'monaryo-paywall-survey__options');
  list.setAttribute('role', 'group');
  list.setAttribute('aria-labelledby', `${id}-question`);
  for (const option of survey.options) {
    const button = el('button', 'monaryo-paywall-survey__option');
    button.setAttribute('type', 'button');
    button.setAttribute('data-survey-option', option.id);
    button.textContent = main.text(option.labelKey);
    button.addEventListener('click', () => finish(option.id));
    list.appendChild(button);
  }
  panel.appendChild(list);

  const skip = el('button', 'monaryo-paywall-survey__skip');
  skip.setAttribute('type', 'button');
  skip.textContent = paywallSdkStrings(model.locale).surveySkip;
  skip.addEventListener('click', () => finish(null));
  panel.appendChild(skip);

  overlay.element.addEventListener('keydown', (event) => {
    if (event.key !== 'Escape') return;
    event.preventDefault();
    finish(null);
  });
  overlay.element.appendChild(panel);
  overlay.open();
  question.focus();
  return {
    dismiss() {
      if (closed) return;
      closed = true;
      overlay.close();
    },
  };
}

/** Teklif okuyabilen istemci; `Monaryo` örneği bu arayüzü sağlar. */
export interface PlacementOfferingsSource {
  getOfferings(options: { placement: string }): Promise<Offerings>;
}

export interface RenderPlacementPaywallOptions extends RenderPaywallOptions {
  monaryo: PlacementOfferingsSource & PaywallEventTracker & Partial<PaywallPurchaser>;
}

/**
 * Bir yerleşimin (placement) teklifini yükleyip paywall'unu `renderPaywall` ile çizer. Yerleşimin hangi teklifi ve paywall'u
 * göstereceği Monaryo konsolunda belirlenir.
 *
 * @throws {MonaryoError} Yerleşimde geçerli teklif yoksa `paywall_not_found`; ayrıca `getOfferings` ve `renderPaywall` hataları.
 */
export async function renderPlacementPaywall(
  container: HTMLElement,
  placement: string,
  options: RenderPlacementPaywallOptions,
): Promise<PaywallHandle> {
  const { current } = await options.monaryo.getOfferings({ placement });
  if (!current) {
    throw new MonaryoError({ code: 'paywall_not_found', status: 0, message: `Monaryo: '${placement}' yerleşiminde geçerli teklif yok` });
  }
  return renderPaywall(container, current, options);
}
