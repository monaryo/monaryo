// Çerçeveden bağımsız, hafif DOM Customer Center çizicisi. Abonelik durumunu, yönetim bağlantısını, geri yüklemeyi
// ve destek iletişimini gösterir. Konsolda açıksa iptal ve iade akışını (neden anketi, teklif) yürütür; iade mağazanın
// kendi sayfasında istenir.
import { CustomerCenterFlowSession } from './customer-center-flow.js';
import {
  buildCustomerCenterModel,
  customerCenterRefundUrl,
  customerCenterTarget,
  resolveCustomerCenterStrings,
  type CustomerCenterColorScheme,
  type CustomerCenterModel,
  type CustomerCenterRestoreState,
  type CustomerCenterState,
  type CustomerCenterStrings,
} from './customer-center-model.js';
import { MonaryoError } from './errors.js';
import { uuidV4 } from './identity.js';
import { log } from './logging.js';
import type {
  CustomerCenterConfig,
  CustomerCenterEventInput,
  CustomerCenterFlowKind,
  CustomerCenterOffer,
  CustomerCenterTarget,
  CustomerInfo,
} from './types.js';
import { isWebStore } from './web-product.js';

/** Akış ayarının beklendiği en uzun süre; dolarsa kullanıcı doğrudan mağazaya geçer. */
const CONFIG_TIMEOUT_MS = 3000;

/** Customer Center'ın kullandığı istemci; `Monaryo` örneği bu arayüzü sağlar. */
export interface CustomerCenterClient {
  getCustomerInfo(options?: { forceRefresh?: boolean }): Promise<CustomerInfo>;
  restorePurchases(): Promise<CustomerInfo>;
  getAppUserId?(): Promise<string>;
  subscribe?(listener: (customerInfo: CustomerInfo) => void): () => void;
  /** İptal ve iade akışı için (sözleşme 3.14); üçü de yoksa akış kullanılmaz. */
  getCustomerCenterConfig?(options: { target: CustomerCenterTarget; sessionId: string; locale?: string }): Promise<CustomerCenterConfig>;
  trackCustomerCenterEvent?(event: CustomerCenterEventInput): Promise<unknown>;
  claimCustomerCenterAccess?(options: { target: CustomerCenterTarget; sessionId: string; offerId: string }): Promise<CustomerInfo>;
}

export interface RenderCustomerCenterOptions {
  /** Yapılandırılmış istemci (ör. `Monaryo.configure(...)` sonucu). */
  monaryo: CustomerCenterClient;
  /** İstenen yerel ayar(lar); ilk etiketin dili kullanılır, SDK'da yoksa İngilizce. Varsayılan: `navigator.languages`. */
  locale?: string | readonly string[];
  /** Seçilen dilin metinlerini geçersiz kılar. */
  strings?: Partial<CustomerCenterStrings>;
  /** Destek e-postası (`mailto:`, konu satırında `appUserId`). */
  supportEmail?: string;
  /** Destek adresi (yalnız `https`); e-posta verilmediyse kullanılır. */
  supportUrl?: string;
  /** `auto` (varsayılan) `prefers-color-scheme` ayarını izler. */
  colorScheme?: CustomerCenterColorScheme | 'auto';
  /** Tarih biçimlendirme saat dilimi (IANA). Varsayılan: cihazın saat dilimi. */
  timeZone?: string;
  /** Verilirse kapatma düğmesi gösterilir ve Escape ile de çağrılır. */
  onClose?: () => void;
  /**
   * Web aboneliği için yönetim adresini kendi sunucunuzdan alır (sunucuda `createManagementSession`). Verilirse "Web
   * aboneliğini yönet" düğmesi gösterilir ve dönen `https` adrese gidilir. Gizli anahtarı tarayıcıya koymayın; adresi
   * sunucunuz, oturumu doğrulanmış kullanıcı için üretmelidir.
   */
  getWebManagementUrl?: () => Promise<string>;
  /** Geri yükleme tamamlanınca çağrılır. */
  onRestoreCompleted?: (customerInfo: CustomerInfo) => void;
}

/** `renderCustomerCenter` sonucu. */
export interface CustomerCenterHandle {
  /** Dinleyicileri kaldırır ve görünümü kapsayıcıdan siler. Birden çok çağrılabilir. */
  destroy(): void;
  /** `CustomerInfo` değerini sunucudan yeniden okur. */
  refresh(): Promise<void>;
  /** Son çizilen model. */
  readonly model: CustomerCenterModel;
}

// Sabit stil; kullanıcı verisi içermez. Renkler kök öğedeki `--monaryo-cc-*` değişkenlerinden gelir.
const STYLES = `
.monaryo-cc{box-sizing:border-box;position:relative;display:flex;flex-direction:column;gap:16px;padding:20px;background:var(--monaryo-cc-background);color:var(--monaryo-cc-text);font-family:system-ui,-apple-system,"Segoe UI",Roboto,sans-serif;font-size:1rem;line-height:1.4;border-radius:12px;max-width:100%;overflow-wrap:anywhere}
.monaryo-cc *,.monaryo-cc *::before,.monaryo-cc *::after{box-sizing:inherit}
.monaryo-cc__header{display:flex;align-items:center;justify-content:space-between;gap:12px}
.monaryo-cc__title{margin:0;font-size:1.5rem;line-height:1.2;font-weight:700}
.monaryo-cc__close{flex:none;width:2.5rem;height:2.5rem;border:0;border-radius:50%;background:var(--monaryo-cc-surface);color:var(--monaryo-cc-text);font-size:1.25rem;line-height:1;cursor:pointer}
.monaryo-cc__message{display:flex;flex-direction:column;gap:4px;padding:16px;border-radius:12px;background:var(--monaryo-cc-surface)}
.monaryo-cc__message-title{margin:0;font-weight:600}
.monaryo-cc__message-body{margin:0;color:var(--monaryo-cc-secondary-text)}
.monaryo-cc__message--error .monaryo-cc__message-title{color:var(--monaryo-cc-danger)}
.monaryo-cc__notice{margin:0;font-size:.875rem;color:var(--monaryo-cc-secondary-text)}
.monaryo-cc__section{display:flex;flex-direction:column;gap:8px}
.monaryo-cc__heading{margin:0;font-size:.875rem;font-weight:600;text-transform:uppercase;letter-spacing:.04em;color:var(--monaryo-cc-secondary-text)}
.monaryo-cc__list{list-style:none;margin:0;padding:0;display:flex;flex-direction:column;gap:8px}
.monaryo-cc__row{display:flex;flex-wrap:wrap;align-items:center;gap:4px 8px;padding:12px 14px;border:1px solid var(--monaryo-cc-border);border-radius:12px;background:var(--monaryo-cc-surface)}
.monaryo-cc__row-title{flex:1 1 auto;font-weight:600}
.monaryo-cc__status{font-size:.875rem;font-weight:600;color:var(--monaryo-cc-success)}
.monaryo-cc__status[data-status="in_grace_period"],.monaryo-cc__status[data-status="in_billing_retry"],.monaryo-cc__status[data-status="paused"]{color:var(--monaryo-cc-danger)}
.monaryo-cc__detail{width:100%;font-size:.875rem;color:var(--monaryo-cc-secondary-text)}
.monaryo-cc__badge{padding:2px 8px;border-radius:999px;border:1px solid var(--monaryo-cc-border);font-size:.75rem;font-weight:700;color:var(--monaryo-cc-secondary-text)}
.monaryo-cc__actions{display:flex;flex-direction:column;gap:8px}
.monaryo-cc__action{display:block;width:100%;min-height:2.75rem;padding:10px 16px;border:1px solid var(--monaryo-cc-border);border-radius:12px;background:var(--monaryo-cc-surface);color:var(--monaryo-cc-text);font:inherit;font-weight:600;text-align:center;text-decoration:none;cursor:pointer}
.monaryo-cc__action--primary{border-color:var(--monaryo-cc-accent);background:var(--monaryo-cc-accent);color:var(--monaryo-cc-on-accent)}
.monaryo-cc__action[disabled]{opacity:.6;cursor:progress}
.monaryo-cc__action:focus-visible,.monaryo-cc__close:focus-visible{outline:3px solid var(--monaryo-cc-accent);outline-offset:2px}
.monaryo-cc__flow{display:flex;flex-direction:column;gap:10px}
.monaryo-cc__flow-title{margin:0;font-size:1.25rem;line-height:1.3;font-weight:700}
.monaryo-cc__flow-title:focus{outline:none}
.monaryo-cc__flow-text{margin:0;color:var(--monaryo-cc-secondary-text)}
.monaryo-cc__reason{text-align:start}
.monaryo-cc__reason[aria-pressed="true"]{border-color:var(--monaryo-cc-accent)}
.monaryo-cc__comment{display:flex;flex-direction:column;gap:6px;font-size:.875rem;color:var(--monaryo-cc-secondary-text)}
.monaryo-cc__comment textarea{width:100%;min-height:5.5rem;padding:10px;border:1px solid var(--monaryo-cc-border);border-radius:10px;background:var(--monaryo-cc-background);color:var(--monaryo-cc-text);font:inherit;font-size:1rem}
.monaryo-cc__action--plain{background:transparent}
.monaryo-cc__live{margin:0;font-size:.875rem;color:var(--monaryo-cc-secondary-text)}
.monaryo-cc__live[data-tone="success"]{color:var(--monaryo-cc-success)}
.monaryo-cc__live[data-tone="error"]{color:var(--monaryo-cc-danger)}
`;

let instanceCounter = 0;

interface ViewLike {
  matchMedia?: (query: string) => MediaQueryList;
  navigator?: { languages?: readonly string[]; language?: string };
  location?: { assign(url: string): void };
}

function preferredLanguages(view: ViewLike | null): string[] {
  const navigator = view?.navigator ?? (globalThis as { navigator?: ViewLike['navigator'] }).navigator;
  if (!navigator) return [];
  const languages = [...(navigator.languages ?? [])];
  if (navigator.language) languages.push(navigator.language);
  return languages.filter((tag) => typeof tag === 'string' && tag !== '');
}

function callSafely(name: string, callback: () => void): void {
  try {
    callback();
  } catch (error) {
    // Uygulamanın geri çağrısındaki hata görünümün çalışmasını durdurmamalı.
    log.error(`Monaryo: Customer Center ${name} geri çağrısı hata fırlattı`, error);
  }
}

/**
 * Customer Center'ı `container` içine çizer ve `CustomerInfo` değerini istemciden okur. Metinler yalnız
 * `textContent` ile yazılır; bağlantılar yalnız `https` (yeni sekmede, `rel="noopener noreferrer"`) ve `mailto:`.
 *
 * @throws {MonaryoError} `container` DOM öğesi değilse ya da `monaryo` istemcisi yoksa `configuration_error`.
 */
export function renderCustomerCenter(container: HTMLElement, options: RenderCustomerCenterOptions): CustomerCenterHandle {
  const doc = container?.ownerDocument;
  if (!doc || typeof doc.createElement !== 'function') {
    throw new MonaryoError({ code: 'configuration_error', status: 0, message: 'Monaryo: renderCustomerCenter bir DOM öğesi bekler' });
  }
  const client = options?.monaryo;
  if (!client || typeof client.getCustomerInfo !== 'function' || typeof client.restorePurchases !== 'function') {
    throw new MonaryoError({ code: 'configuration_error', status: 0, message: 'Monaryo: renderCustomerCenter için monaryo istemcisi gerekli' });
  }
  const view = (doc.defaultView as ViewLike | null) ?? null;
  const locale = options.locale ?? preferredLanguages(view);
  const darkQuery =
    (options.colorScheme ?? 'auto') === 'auto' && typeof view?.matchMedia === 'function' ? view.matchMedia('(prefers-color-scheme: dark)') : null;
  const currentScheme = (): CustomerCenterColorScheme =>
    options.colorScheme === 'dark' || options.colorScheme === 'light' ? options.colorScheme : darkQuery?.matches ? 'dark' : 'light';

  let state: CustomerCenterState = { status: 'loading' };
  let restoreState: CustomerCenterRestoreState = 'idle';
  let manageState: 'idle' | 'inProgress' | 'failed' = 'idle';
  let appUserId: string | null = null;
  let destroyed = false;
  const requestedLocale = typeof locale === 'string' ? locale : locale[0];
  const centerAvailable = typeof client.getCustomerCenterConfig === 'function' && typeof client.trackCustomerCenterEvent === 'function';
  let centerConfig: CustomerCenterConfig | null = null;
  /** Ekran açılınca okunan ayar; aynı satın alımda başlatılan ilk akış beklemeden bununla açılır. */
  let prepared: { target: CustomerCenterTarget; sessionId: string; config: CustomerCenterConfig } | null = null;
  let flow: CustomerCenterFlowSession | null = null;
  let flowBusy = false;
  let flowMessage: { text: string; tone: 'success' | 'error' } | null = null;
  let selectedReason: string | null = null;
  let comment = '';
  const compute = (): CustomerCenterModel =>
    buildCustomerCenterModel(state, {
      locale,
      strings: options.strings,
      supportEmail: options.supportEmail,
      supportUrl: options.supportUrl,
      appUserId,
      restoreState,
      canManageWebSubscription: typeof options.getWebManagementUrl === 'function',
      manageState,
      centerConfig,
      colorScheme: currentScheme(),
      timeZone: options.timeZone,
      closeButton: typeof options.onClose === 'function',
    });
  let model = compute();

  const id = `monaryo-cc-${++instanceCounter}`;
  const cleanups: Array<() => void> = [];
  let renderCleanups: Array<() => void> = [];
  const listen = (target: EventTarget, type: string, handler: (event: Event) => void, scoped: boolean) => {
    target.addEventListener(type, handler);
    (scoped ? renderCleanups : cleanups).push(() => target.removeEventListener(type, handler));
  };
  const el = <K extends keyof HTMLElementTagNameMap>(tag: K, className?: string): HTMLElementTagNameMap[K] => {
    const element = doc.createElement(tag);
    if (className) element.setAttribute('class', className);
    return element;
  };
  const clear = (node: HTMLElement) => {
    while (node.firstChild) node.removeChild(node.firstChild);
  };

  const root = el('div', 'monaryo-cc');
  root.setAttribute('id', id);
  root.setAttribute('role', 'region');
  root.setAttribute('aria-labelledby', `${id}-title`);
  const style = el('style');
  style.textContent = STYLES;
  root.appendChild(style);

  const header = el('div', 'monaryo-cc__header');
  const title = el('h2', 'monaryo-cc__title');
  title.setAttribute('id', `${id}-title`);
  header.appendChild(title);
  let closeButton: HTMLButtonElement | null = null;
  if (options.onClose) {
    const onClose = options.onClose;
    closeButton = el('button', 'monaryo-cc__close');
    closeButton.setAttribute('type', 'button');
    const glyph = el('span');
    glyph.setAttribute('aria-hidden', 'true');
    glyph.textContent = '×';
    closeButton.appendChild(glyph);
    listen(closeButton, 'click', () => callSafely('onClose', onClose), false);
    listen(
      root,
      'keydown',
      (event) => {
        if ((event as KeyboardEvent).key === 'Escape') {
          event.preventDefault();
          callSafely('onClose', onClose);
        }
      },
      false,
    );
    header.appendChild(closeButton);
  }
  root.appendChild(header);

  const body = el('div', 'monaryo-cc__body');
  root.appendChild(body);
  // Geri yükleme sonucu ekran okuyucuya kibarca bildirilir.
  const live = el('p', 'monaryo-cc__live');
  live.setAttribute('role', 'status');
  live.setAttribute('aria-live', 'polite');
  root.appendChild(live);

  const actionButton = (label: string, key: string, className: string, handler: () => void): HTMLButtonElement => {
    const button = el('button', `monaryo-cc__action ${className}`);
    button.setAttribute('type', 'button');
    button.setAttribute('data-action', key);
    button.textContent = label;
    if (flowBusy) {
      button.setAttribute('disabled', '');
      button.setAttribute('aria-disabled', 'true');
    }
    listen(button, 'click', handler, true);
    return button;
  };

  /** Akışın adımını çizer: neden anketi ya da teklif. "Devam et" her adımda aynı yerdedir. */
  const renderFlowStep = (session: CustomerCenterFlowSession) => {
    const strings = resolveCustomerCenterStrings(model.locale, options.strings);
    const step = session.step;
    const box = el('section', 'monaryo-cc__flow');
    box.setAttribute('data-step', step.type);
    const heading = el('h3', 'monaryo-cc__flow-title');
    heading.setAttribute('id', `${id}-flow`);
    heading.setAttribute('tabindex', '-1');
    box.setAttribute('aria-labelledby', `${id}-flow`);
    box.appendChild(heading);
    if (step.type === 'survey') {
      heading.textContent = session.flow.title ?? (session.kind === 'cancel' ? strings.cancelFlowTitle : strings.refundFlowTitle);
      for (const reason of session.flow.reasons) {
        const label = reason.title ?? strings.flowReasons[`${session.kind}.${reason.id}`] ?? reason.id;
        const button = actionButton(label, `reason:${reason.id}`, 'monaryo-cc__reason', () => {
          if (!reason.freeText) return answer(reason.id);
          selectedReason = reason.id;
          render();
        });
        box.appendChild(button);
        if (!reason.freeText) continue;
        button.setAttribute('aria-pressed', String(selectedReason === reason.id));
        if (selectedReason !== reason.id) continue;
        const wrapper = el('label', 'monaryo-cc__comment');
        const caption = el('span');
        caption.textContent = strings.flowComment;
        const area = el('textarea');
        area.setAttribute('maxlength', '500');
        area.setAttribute('rows', '3');
        area.value = comment;
        listen(area, 'input', () => (comment = area.value), true);
        wrapper.appendChild(caption);
        wrapper.appendChild(area);
        box.appendChild(wrapper);
        box.appendChild(actionButton(strings.flowNext, 'flowNext', 'monaryo-cc__action--primary', () => answer(reason.id, comment)));
      }
    } else if (step.type === 'offer') {
      const texts = strings.flowOffers[step.offer.type];
      heading.textContent = step.offer.title ?? texts?.title ?? '';
      const text = el('p', 'monaryo-cc__flow-text');
      text.textContent = step.offer.message ?? texts?.message ?? '';
      box.appendChild(text);
      if (step.offer.type !== 'message') {
        const label = step.offer.buttonTitle ?? texts?.button ?? '';
        box.appendChild(actionButton(label, 'acceptOffer', 'monaryo-cc__action--primary', () => void accept(step.offer)));
      }
    }
    const proceed = session.kind === 'cancel' ? strings.continueToCancel : strings.continueToRefund;
    box.appendChild(actionButton(proceed, 'flowContinue', 'monaryo-cc__action--plain', skip));
    box.appendChild(actionButton(strings.flowBack, 'flowBack', 'monaryo-cc__action--plain', closeFlow));
    body.appendChild(box);
  };

  /** Adım değişince odak yeni başlığa taşınır; ekran okuyucu yeni soruyu okur. */
  const focusFlow = () => {
    const heading = body.querySelector<HTMLElement>('.monaryo-cc__flow-title');
    heading?.focus();
  };

  const render = () => {
    model = compute();
    for (const cleanup of renderCleanups.splice(0)) cleanup();
    root.setAttribute('lang', model.formattingLocale);
    root.setAttribute('dir', model.dir);
    root.setAttribute('data-color-scheme', model.colorScheme);
    root.setAttribute('data-state', model.status);
    root.setAttribute('aria-busy', String(model.status === 'loading' || restoreState === 'inProgress' || flowBusy));
    for (const [name, value] of Object.entries(model.cssVariables)) root.style.setProperty(name, value);
    title.textContent = model.title;
    if (closeButton) closeButton.setAttribute('aria-label', model.closeLabel ?? '');
    const notice = flowMessage ?? model.restoreMessage;
    live.textContent = notice?.text ?? '';
    if (notice) live.setAttribute('data-tone', notice.tone);
    else live.removeAttribute('data-tone');

    clear(body);
    if (flow && flow.step.type !== 'store') {
      renderFlowStep(flow);
      return;
    }
    if (model.message) {
      const box = el('div', `monaryo-cc__message monaryo-cc__message--${model.status}`);
      // Hata hemen bildirilir; yükleniyor ve boş durumları kibar canlı bölgedir.
      box.setAttribute('role', model.status === 'error' ? 'alert' : 'status');
      const heading = el('p', 'monaryo-cc__message-title');
      heading.textContent = model.message.title;
      box.appendChild(heading);
      if (model.message.body) {
        const text = el('p', 'monaryo-cc__message-body');
        text.textContent = model.message.body;
        box.appendChild(text);
      }
      body.appendChild(box);
    }

    const section = (headingText: string, key: string, rows: Array<{ title: string; status?: { value: string; label: string }; badge: string | null; details: Array<string | null> }>) => {
      if (rows.length === 0) return;
      const wrapper = el('section', 'monaryo-cc__section');
      const heading = el('h3', 'monaryo-cc__heading');
      heading.setAttribute('id', `${id}-${key}`);
      heading.textContent = headingText;
      const list = el('ul', 'monaryo-cc__list');
      list.setAttribute('aria-labelledby', `${id}-${key}`);
      for (const row of rows) {
        const item = el('li', 'monaryo-cc__row');
        const name = el('span', 'monaryo-cc__row-title');
        name.textContent = row.title;
        item.appendChild(name);
        if (row.status) {
          const status = el('span', 'monaryo-cc__status');
          status.setAttribute('data-status', row.status.value);
          status.textContent = row.status.label;
          item.appendChild(status);
        }
        if (row.badge) {
          const badge = el('span', 'monaryo-cc__badge');
          badge.textContent = row.badge;
          item.appendChild(badge);
        }
        for (const detail of row.details) {
          if (!detail) continue;
          const span = el('span', 'monaryo-cc__detail');
          span.textContent = detail;
          item.appendChild(span);
        }
        list.appendChild(item);
      }
      wrapper.appendChild(heading);
      wrapper.appendChild(list);
      body.appendChild(wrapper);
    };
    section(
      model.subscriptionsHeading,
      'subscriptions',
      model.subscriptions.map((row) => ({
        title: row.title,
        status: { value: row.status, label: row.statusLabel },
        badge: row.badge,
        details: [row.dateLabel, row.storeLabel],
      })),
    );
    section(
      model.entitlementsHeading,
      'entitlements',
      model.entitlements.map((row) => ({ title: row.identifier, badge: row.badge, details: [row.dateLabel, row.storeLabel] })),
    );

    if (model.webManagementNotice) {
      const notice = el('p', 'monaryo-cc__notice');
      notice.textContent = model.webManagementNotice;
      body.appendChild(notice);
    }

    if (model.actions.length > 0) {
      const actions = el('div', 'monaryo-cc__actions');
      model.actions.forEach((action, index) => {
        const className = `monaryo-cc__action monaryo-cc__action--${action.id}${index === 0 ? ' monaryo-cc__action--primary' : ''}`;
        if (action.url !== null) {
          const anchor = el('a', className);
          anchor.setAttribute('href', action.url);
          anchor.setAttribute('data-action', action.id);
          if (action.url.startsWith('https:')) {
            anchor.setAttribute('target', '_blank');
            anchor.setAttribute('rel', 'noopener noreferrer');
          }
          anchor.textContent = action.label;
          actions.appendChild(anchor);
          return;
        }
        const button = el('button', className);
        button.setAttribute('type', 'button');
        button.setAttribute('data-action', action.id);
        button.textContent = action.label;
        if (action.disabled) {
          button.setAttribute('disabled', '');
          button.setAttribute('aria-disabled', 'true');
        }
        listen(button, 'click', () => (action.id === 'retry' ? void load(true) : action.id === 'restore' ? void restore() : action.id === 'manageWeb' ? void manageWeb() : action.target ? void startFlow(action.id === 'refund' ? 'refund' : 'cancel', action.target) : undefined), true);
        actions.appendChild(button);
      });
      body.appendChild(actions);
    }
  };

  const currentInfo = (): CustomerInfo | null => (state.status === 'loaded' ? state.customerInfo : null);

  /** Ayarı kısa bir süre bekler; gecikme ya da hata kullanıcıyı mağazaya gitmekten alıkoymaz. */
  const fetchCenter = async (target: CustomerCenterTarget, sessionId: string): Promise<CustomerCenterConfig | null> => {
    let timer: ReturnType<typeof setTimeout> | undefined;
    const timeout = new Promise<null>((resolve) => {
      timer = setTimeout(() => resolve(null), CONFIG_TIMEOUT_MS);
    });
    try {
      const request = requestedLocale ? { target, sessionId, locale: requestedLocale } : { target, sessionId };
      return await Promise.race([client.getCustomerCenterConfig!(request), timeout]);
    } catch (error) {
      log.debug('Monaryo: Customer Center akış ayarı okunamadı', error);
      return null;
    } finally {
      clearTimeout(timer);
    }
  };

  const prepareCenter = async (): Promise<void> => {
    const info = currentInfo();
    const target = info && centerAvailable ? customerCenterTarget(info) : null;
    prepared = null;
    if (!target) return;
    const sessionId = uuidV4();
    const config = await fetchCenter(target, sessionId);
    if (destroyed || config === null || currentInfo() === null) return;
    prepared = { target, sessionId, config };
    centerConfig = config;
    if (flow === null && (config.cancel !== null || config.refund !== null)) render();
  };

  const track = (event: CustomerCenterEventInput): void => {
    client.trackCustomerCenterEvent!(event).catch((error: unknown) => log.warn(`Monaryo: ${event.type} olayı kaydedilemedi`, error));
  };

  const startFlow = async (kind: CustomerCenterFlowKind, target: CustomerCenterTarget): Promise<void> => {
    if (destroyed || flowBusy || flow !== null) return;
    flowMessage = null;
    let ready = prepared?.target.productId === target.productId && prepared.target.store === target.store ? prepared : null;
    if (!ready) {
      const sessionId = uuidV4();
      flowBusy = true;
      render();
      const config = await fetchCenter(target, sessionId);
      if (destroyed) return;
      flowBusy = false;
      if (config !== null) ready = { target, sessionId, config };
    }
    prepared = null;
    selectedReason = null;
    comment = '';
    const session = ready
      ? CustomerCenterFlowSession.start({ kind, target, sessionId: ready.sessionId, config: ready.config, locale: requestedLocale, onEvent: track })
      : null;
    if (!session) {
      render();
      return openStore(kind, target);
    }
    advance(session);
  };

  const advance = (session: CustomerCenterFlowSession): void => {
    if (session.step.type === 'store') {
      flow = null;
      render();
      openStore(session.kind, session.target);
      void prepareCenter();
      return;
    }
    flow = session;
    render();
    focusFlow();
  };

  const answer = (reasonId: string, text?: string): void => {
    if (!flow || flowBusy) return;
    flow.answer(reasonId, text);
    advance(flow);
  };

  const skip = (): void => {
    if (!flow || flowBusy) return;
    flowMessage = null;
    flow.skip();
    advance(flow);
  };

  const closeFlow = (): void => {
    if (flowBusy) return;
    flow = null;
    flowMessage = null;
    render();
    void prepareCenter();
  };

  const accept = async (offer: CustomerCenterOffer): Promise<void> => {
    const session = flow;
    if (!session || flowBusy) return;
    flowMessage = null;
    session.accept();
    if (offer.type !== 'promotional_access') {
      const support = centerConfig?.support;
      const fromConsole = support && (support.email !== null || support.url !== null);
      flow = null;
      render();
      const url =
        offer.type === 'pause'
          ? offer.url
          : buildCustomerCenterModel(state, {
              locale,
              strings: options.strings,
              appUserId,
              supportEmail: fromConsole ? support.email : options.supportEmail,
              supportUrl: fromConsole ? support.url : options.supportUrl,
            }).actions.find((action) => action.id === 'support')?.url;
      if (url) navigate(url);
      void prepareCenter();
      return;
    }
    const strings = resolveCustomerCenterStrings(model.locale, options.strings);
    flowBusy = true;
    render();
    try {
      if (typeof client.claimCustomerCenterAccess !== 'function') throw new Error('istemci süreli erişimi desteklemiyor');
      const customerInfo = await client.claimCustomerCenterAccess({ target: session.target, sessionId: session.sessionId, offerId: offer.id });
      if (destroyed) return;
      state = { status: 'loaded', customerInfo };
      flow = null;
      flowMessage = { text: strings.flowAccessGranted, tone: 'success' };
    } catch (error) {
      if (destroyed) return;
      log.warn('Monaryo: süreli erişim alınamadı', error);
      flowMessage = { text: strings.flowOfferFailed, tone: 'error' };
    }
    flowBusy = false;
    render();
    if (flow === null) void prepareCenter();
  };

  const navigate = (url: string): void => {
    const location = view?.location ?? (globalThis as { location?: ViewLike['location'] }).location;
    if (location) location.assign(url);
    else log.error('Monaryo: bu ortamda sayfa yönlendirilemiyor');
  };

  /** Akıştan sonra mağazanın iptal ya da iade sayfasını açar. */
  const openStore = (kind: CustomerCenterFlowKind, target: CustomerCenterTarget): void => {
    const management = currentInfo()?.managementUrl;
    if (kind === 'refund') {
      const url = customerCenterRefundUrl(target.store);
      if (url !== null) navigate(url);
    } else if (isWebStore(target.store) && options.getWebManagementUrl) {
      void manageWeb();
    } else if (management) {
      navigate(management);
    }
  };

  let loadToken = 0;
  const load = async (forceRefresh: boolean): Promise<void> => {
    if (destroyed) return;
    const token = ++loadToken;
    state = { status: 'loading' };
    restoreState = 'idle';
    manageState = 'idle';
    flow = null;
    flowMessage = null;
    render();
    try {
      if (appUserId === null && typeof client.getAppUserId === 'function') appUserId = await client.getAppUserId();
      const customerInfo = await client.getCustomerInfo(forceRefresh ? { forceRefresh: true } : {});
      if (destroyed || token !== loadToken) return;
      state = { status: 'loaded', customerInfo };
    } catch (error) {
      if (destroyed || token !== loadToken) return;
      state = { status: 'error', error };
    }
    render();
    void prepareCenter();
  };

  const restore = async (): Promise<void> => {
    if (destroyed || restoreState === 'inProgress') return;
    restoreState = 'inProgress';
    manageState = 'idle';
    flowMessage = null;
    render();
    try {
      const customerInfo = await client.restorePurchases();
      if (destroyed) return;
      state = { status: 'loaded', customerInfo };
      restoreState = 'succeeded';
      render();
      if (options.onRestoreCompleted) callSafely('onRestoreCompleted', () => options.onRestoreCompleted!(customerInfo));
    } catch {
      if (destroyed) return;
      restoreState = 'failed';
      render();
    }
  };

  const manageWeb = async (): Promise<void> => {
    if (destroyed || manageState === 'inProgress' || !options.getWebManagementUrl) return;
    manageState = 'inProgress';
    restoreState = 'idle';
    flowMessage = null;
    render();
    try {
      const url = await options.getWebManagementUrl();
      if (destroyed) return;
      if (typeof url !== 'string' || new URL(url).protocol !== 'https:') throw new Error('yönetim adresi https olmalı');
      const location = view?.location ?? (globalThis as { location?: ViewLike['location'] }).location;
      if (!location) throw new Error('bu ortamda sayfa yönlendirilemiyor');
      manageState = 'idle';
      render();
      location.assign(url);
    } catch (error) {
      if (destroyed) return;
      log.error('Monaryo: web aboneliği yönetim sayfası açılamadı', error);
      manageState = 'failed';
      render();
    }
  };

  if (typeof client.subscribe === 'function') {
    // Başka bir yerden gelen güncelleme (ör. Test Store satın alması) görünüme yansır.
    const unsubscribe = client.subscribe((customerInfo) => {
      if (destroyed || state.status === 'loading') return;
      state = { status: 'loaded', customerInfo };
      // Akış açıkken yeniden çizim, yazılan açıklamanın odağını düşürürdü; liste akış kapanınca güncellenir.
      if (flow === null) render();
    });
    cleanups.push(unsubscribe);
  }
  if (darkQuery && typeof darkQuery.addEventListener === 'function') {
    const onSchemeChange = () => render();
    darkQuery.addEventListener('change', onSchemeChange);
    cleanups.push(() => darkQuery.removeEventListener('change', onSchemeChange));
  }

  container.appendChild(root);
  const initial = load(false);

  return {
    destroy() {
      if (destroyed) return;
      destroyed = true;
      for (const cleanup of [...renderCleanups.splice(0), ...cleanups.splice(0)]) cleanup();
      root.parentNode?.removeChild(root);
    },
    async refresh() {
      await initial;
      await load(true);
    },
    get model() {
      return model;
    },
  };
}
