// Çerçeveden bağımsız, hafif DOM karşılama akışı çizicisi (sözleşme 7.4). Durum ve olaylar FlowSession'dadır; burada yalnız
// çizim, odak yönetimi ve paywall, bildirim izni, bağlantı gibi dış işler bulunur.
import { MonaryoError } from './errors.js';
import { FlowSession, type FlowEffect } from './flow-session.js';
import { log } from './logging.js';
import { Monaryo } from './monaryo.js';
import { createOverlay } from './overlay.js';
import { isRtlLocale, paletteCssVariables, resolvePaywallString, selectPaywallLocale, type PaywallColorScheme } from './paywall-model.js';
import {
  ICON_GLYPHS,
  isHttpsUrl,
  preferredLanguages,
  renderPlacementPaywall,
  type PaywallEventTracker,
  type PaywallHandle,
  type PaywallPurchaser,
  type PlacementOfferingsSource,
  type RenderPaywallOptions,
  type ViewLike,
} from './paywall-render.js';
import type { FlowButtonComponent, FlowChoiceComponent, FlowComponent, FlowEventInput, FlowIcon, FlowResult, MonaryoFlow } from './types.js';

/** Akış olaylarını gönderebilen istemci; `Monaryo` örneği bu arayüzü sağlar. */
export interface FlowEventTracker {
  trackFlowEvent(input: FlowEventInput): Promise<unknown>;
}

/** Akışın kullandığı istemci; `Monaryo` örneği bu arayüzü sağlar. */
export type FlowClient = FlowEventTracker & PlacementOfferingsSource & PaywallEventTracker & Partial<PaywallPurchaser>;

/** `showPaywall` ile açılan paywall'a iletilen seçenekler. */
export type FlowPaywallOptions = Pick<
  RenderPaywallOptions,
  'prices' | 'onPurchase' | 'purchaseOptions' | 'onPurchaseCompleted' | 'onRestoreCompleted' | 'onError'
>;

export interface RenderFlowOptions {
  /** Olayları gönderecek ve `showPaywall` eyleminde teklifi yükleyecek istemci. Yoksa olay gönderilmez, paywall adımı atlanır. */
  monaryo?: FlowClient;
  /** İstenen yerel ayar(lar). Varsayılan: tarayıcının `navigator.languages` değeri. */
  locale?: string | readonly string[];
  /** `auto` (varsayılan) `prefers-color-scheme` ayarını izler ve değişince paleti günceller. */
  colorScheme?: PaywallColorScheme | 'auto';
  /** `false` ise akış ve paywall olayları gönderilmez. Varsayılan `true`. */
  sendEvents?: boolean;
  /**
   * `requestNotifications` eyleminde çağrılır; izin penceresini uygulama açar ve iznin verilip verilmediğini döndürür. SDK izin
   * istemez. Sonuç ya da hata ne olursa olsun akış sürer; verilmezse hemen sürer.
   */
  onRequestNotifications?: () => boolean | Promise<boolean>;
  /** Verilirse bağlantıyı uygulama açar. Varsayılan: yeni sekme (`rel="noopener noreferrer"`). */
  onOpenUrl?: (url: string) => void;
  /** `showPaywall` ile açılan paywall'un seçenekleri (ör. `purchaseOptions`). */
  paywall?: FlowPaywallOptions;
  /** Akış bitip görünüm kaldırıldıktan sonra bir kez çağrılır. */
  onFinish?: (result: FlowResult) => void;
}

export interface PresentFlowOptions extends Omit<RenderFlowOptions, 'onFinish'> {
  /** Varsayılan: `Monaryo.configure(...)` ile oluşturulan paylaşılan istemci. */
  monaryo?: FlowClient & { getFlow(flowId: string): Promise<MonaryoFlow> };
  /** Katmanın ekleneceği öğe. Varsayılan `document.body`. */
  container?: HTMLElement;
  /** İptal edilince açık akış `dismissed` sonucuyla kapanır; akış henüz açılmadıysa söz iptal nedeniyle reddedilir. */
  signal?: AbortSignal;
}

/** `renderFlow` sonucu. */
export interface FlowHandle {
  /** Seçilen yerel ayar. */
  readonly locale: string;
  readonly screenId: string;
  /** Akış bittiyse sonucu; sürüyorsa `null`. */
  readonly result: FlowResult | null;
  /**
   * Sistem geri hareketi (Escape, Android geri): geçmiş varsa ve belge izin veriyorsa önceki ekran, yoksa belge izin veriyorsa
   * kapatma. Belge ikisine de izin vermiyorsa `false`.
   */
  goBack(): boolean;
  /** Akışı `dismissed` sonucuyla kapatır ve `onFinish` çağırır. */
  close(): void;
  /** Görünümü kaldırır; akış sürüyorsa `flow_dismissed` gönderilir, `onFinish` çağrılmaz. Birden çok çağrılabilir. */
  destroy(): void;
}

// Sabit stil; kullanıcı verisi içermez. Renkler kök öğedeki CSS değişkenlerinden gelir, yazı boyutları `rem`'dir.
const STYLES = `
.monaryo-flow{box-sizing:border-box;display:flex;flex-direction:column;width:100%;height:100%;background:var(--monaryo-background);color:var(--monaryo-text);font-family:system-ui,-apple-system,"Segoe UI",Roboto,sans-serif;font-size:1rem;line-height:1.4;overflow-wrap:anywhere}
.monaryo-flow *,.monaryo-flow *::before,.monaryo-flow *::after{box-sizing:inherit}
.monaryo-flow:focus,.monaryo-flow__label:focus{outline:none}
.monaryo-flow__header,.monaryo-flow__content,.monaryo-flow__footer{width:100%;max-width:560px;margin-inline:auto;padding-inline:max(20px,env(safe-area-inset-left),env(safe-area-inset-right))}
.monaryo-flow__header{flex:none;display:flex;align-items:center;gap:8px;min-height:calc(max(44px,2.75rem) + 8px);padding-top:calc(4px + env(safe-area-inset-top));padding-bottom:4px}
.monaryo-flow__progress{flex:1 1 auto;height:6px;overflow:hidden;border-radius:999px;background:var(--monaryo-border)}
.monaryo-flow__progress-value{height:100%;border-radius:999px;background:var(--monaryo-accent)}
.monaryo-flow__gap{flex:1 1 auto}
.monaryo-flow__back,.monaryo-flow__close{flex:none;display:flex;align-items:center;justify-content:center;width:max(44px,2.75rem);height:max(44px,2.75rem);padding:0;border:0;border-radius:50%;background:var(--monaryo-surface);color:var(--monaryo-text);font-size:1.25rem;line-height:1;cursor:pointer}
.monaryo-flow__chevron{width:.625rem;height:.625rem;border-left:2px solid;border-bottom:2px solid;transform:rotate(45deg)}
.monaryo-flow[dir="rtl"] .monaryo-flow__chevron{transform:rotate(225deg)}
.monaryo-flow__skip{flex:none;min-width:max(44px,2.75rem);min-height:max(44px,2.75rem);padding:4px 8px;border:0;background:none;color:var(--monaryo-secondary-text);font:inherit;font-weight:600;cursor:pointer}
.monaryo-flow__scroll{flex:1 1 auto;min-height:0;overflow-y:auto}
.monaryo-flow__content{display:flex;flex-direction:column;gap:12px;padding-top:12px;padding-bottom:20px}
.monaryo-flow__footer{flex:none;display:flex;flex-direction:column;gap:8px;padding-top:12px;padding-bottom:calc(12px + env(safe-area-inset-bottom))}
.monaryo-flow__icon{font-size:3.5rem;line-height:1.1;text-align:center;color:var(--monaryo-accent)}
.monaryo-flow__image{width:100%;overflow:hidden;border-radius:var(--monaryo-radius)}
.monaryo-flow__image img{display:block;width:100%;height:100%;object-fit:cover}
.monaryo-flow__image--contain img{object-fit:contain}
.monaryo-flow__title{margin:0;font-size:1.75rem;line-height:1.2;font-weight:700}
.monaryo-flow__subtitle{margin:0;font-size:1.0625rem;color:var(--monaryo-secondary-text)}
.monaryo-flow__text{margin:0;color:var(--monaryo-secondary-text)}
.monaryo-flow__features{list-style:none;margin:0;padding:0;display:flex;flex-direction:column;gap:10px}
.monaryo-flow__feature{display:flex;gap:10px;align-items:flex-start}
.monaryo-flow__feature-icon,.monaryo-flow__option-icon{flex:none;width:1.5rem;text-align:center;color:var(--monaryo-accent)}
.monaryo-flow__feature-title{display:block;font-weight:600}
.monaryo-flow__feature-body{display:block;color:var(--monaryo-secondary-text);font-size:.9375rem}
.monaryo-flow__question{margin:0;font-weight:600}
.monaryo-flow__options{display:flex;flex-direction:column;gap:8px}
.monaryo-flow__option{display:flex;align-items:center;gap:10px;width:100%;min-height:max(48px,3rem);padding:12px 14px;border:2px solid var(--monaryo-border);border-radius:var(--monaryo-radius);background:var(--monaryo-surface);color:var(--monaryo-text);font:inherit;text-align:start;cursor:pointer}
.monaryo-flow__option[aria-checked="true"]{border-color:var(--monaryo-accent)}
.monaryo-flow__option-label{flex:1 1 auto;font-weight:600}
.monaryo-flow__mark{flex:none;display:flex;align-items:center;justify-content:center;width:1.375rem;height:1.375rem;border:2px solid var(--monaryo-border);border-radius:50%;color:transparent;font-size:.875rem;line-height:1}
.monaryo-flow__mark--multiChoice{border-radius:6px}
.monaryo-flow__option[aria-checked="true"] .monaryo-flow__mark{border-color:var(--monaryo-accent);background:var(--monaryo-accent);color:var(--monaryo-on-accent)}
.monaryo-flow__button{display:flex;align-items:center;justify-content:center;width:100%;min-height:max(48px,3rem);padding:12px 16px;border:2px solid transparent;border-radius:var(--monaryo-radius);background:var(--monaryo-accent);color:var(--monaryo-on-accent);font:inherit;font-weight:700;text-align:center;text-decoration:none;cursor:pointer}
.monaryo-flow__button--secondary{border-color:var(--monaryo-border);background:var(--monaryo-surface);color:var(--monaryo-text)}
.monaryo-flow__button--link{background:none;color:var(--monaryo-secondary-text);font-weight:600;text-decoration:underline}
.monaryo-flow__button[disabled]{opacity:.5;cursor:not-allowed}
.monaryo-flow[aria-busy="true"] button{cursor:progress}
.monaryo-flow button:focus-visible,.monaryo-flow a:focus-visible{outline:3px solid var(--monaryo-accent);outline-offset:2px}
`;

let instanceCounter = 0;

type LabelComponent = Extract<FlowComponent, { type: 'title' | 'subtitle' | 'text' }>;

function isLabel(component: FlowComponent): component is LabelComponent {
  return component.type === 'title' || component.type === 'subtitle' || component.type === 'text';
}

/**
 * Akışı `container` içine çizer ve bitince kendini kaldırır. Metinler her zaman `textContent` ile yazılır; görseller ve
 * bağlantılar yalnız `https` adreslerdir. Sondaki düğmelerin altta sabit kalması için kapsayıcının yüksekliği belli olmalıdır.
 *
 * @throws {MonaryoError} `container` DOM öğesi değilse ya da akış belgesi yoksa `configuration_error`.
 */
export function renderFlow(container: HTMLElement, flow: MonaryoFlow, options: RenderFlowOptions = {}): FlowHandle {
  return mountFlow(container, flow, options, false);
}

function mountFlow(container: HTMLElement, flow: MonaryoFlow, options: RenderFlowOptions, modal: boolean): FlowHandle {
  const doc = container?.ownerDocument;
  if (!doc || typeof doc.createElement !== 'function') {
    throw new MonaryoError({ code: 'configuration_error', status: 0, message: 'Monaryo: renderFlow bir DOM öğesi bekler' });
  }
  if (!flow?.document?.screens?.length) {
    throw new MonaryoError({ code: 'configuration_error', status: 0, message: 'Monaryo: renderFlow `getFlow` sonucunu bekler' });
  }
  const { document } = flow;
  const view = (doc.defaultView as ViewLike | null) ?? null;
  const locale = selectPaywallLocale(document, options.locale ?? preferredLanguages(view));
  const t = (key: string) => resolvePaywallString(document, locale, key);
  const darkQuery =
    (options.colorScheme ?? 'auto') === 'auto' && typeof view?.matchMedia === 'function'
      ? view.matchMedia('(prefers-color-scheme: dark)')
      : null;

  const client = options.monaryo;
  const session = new FlowSession(flow, {
    locale,
    onEvent: (event) => {
      if (options.sendEvents === false || !client) return;
      client.trackFlowEvent(event).catch((error: unknown) => {
        log.error(`Monaryo: ${event.type} olayı kuyruğa alınamadı`, error);
      });
    },
  });

  const id = `monaryo-flow-${++instanceCounter}`;
  const labelId = `${id}-label`;
  const el = <K extends keyof HTMLElementTagNameMap>(tag: K, className: string): HTMLElementTagNameMap[K] => {
    const element = doc.createElement(tag);
    element.setAttribute('class', className);
    return element;
  };
  const decoration = (className: string, text: string): HTMLElement => {
    const element = el('span', className);
    element.setAttribute('aria-hidden', 'true');
    element.textContent = text;
    return element;
  };
  const iconElement = (className: string, icon: FlowIcon): HTMLElement => {
    const element = decoration(className, ICON_GLYPHS[icon]);
    element.setAttribute('data-icon', icon);
    return element;
  };
  const pushButton = (className: string, onClick: () => void): HTMLButtonElement => {
    const button = el('button', className);
    button.setAttribute('type', 'button');
    button.addEventListener('click', onClick);
    return button;
  };

  const root = el('div', 'monaryo-flow');
  root.setAttribute('id', id);
  root.setAttribute('role', modal ? 'dialog' : 'region');
  if (modal) root.setAttribute('aria-modal', 'true');
  // Boş alana tıklanınca odak kökte kalır; Escape çalışmayı sürdürür.
  root.setAttribute('tabindex', '-1');
  root.setAttribute('dir', isRtlLocale(locale) ? 'rtl' : 'ltr');
  root.setAttribute('lang', locale);
  const style = doc.createElement('style');
  style.textContent = STYLES;
  root.appendChild(style);
  const applyScheme = () => {
    const scheme: PaywallColorScheme =
      options.colorScheme === 'dark' || options.colorScheme === 'light' ? options.colorScheme : darkQuery?.matches ? 'dark' : 'light';
    root.setAttribute('data-color-scheme', scheme);
    for (const [name, value] of Object.entries(paletteCssVariables(document.theme[scheme], document.theme.cornerRadius))) {
      root.style.setProperty(name, value);
    }
  };
  applyScheme();
  if (typeof darkQuery?.addEventListener === 'function') darkQuery.addEventListener('change', applyScheme);

  let removed = false;
  let notified = false;
  let closePaywall: (() => void) | null = null;
  /** Geçerli ekranın seçim ve etkinlik durumunu öğelere yansıtan işlevler. */
  let updaters: Array<() => void> = [];
  let screenNodes: HTMLElement[] = [];

  const refresh = () => {
    root.setAttribute('aria-busy', String(session.isBusy));
    for (const update of updaters) update();
  };

  const remove = () => {
    if (removed) return;
    removed = true;
    if (typeof darkQuery?.removeEventListener === 'function') darkQuery.removeEventListener('change', applyScheme);
    closePaywall?.();
    root.parentNode?.removeChild(root);
  };

  /** Oturumda bir adım çalıştırır, sonra görünümü yeni duruma getirir ve varsa dış işi başlatır. */
  const step = (task: () => FlowEffect | null | void) => {
    const before = session.screen;
    const effect = task();
    if (session.result) {
      remove();
      if (notified) return;
      notified = true;
      try {
        options.onFinish?.(session.result);
      } catch (error) {
        // Uygulamanın geri çağrısındaki hata olay işleyicisini bozmamalı.
        log.error('Monaryo: akış onFinish geri çağrısı hata fırlattı', error);
      }
      return;
    }
    if (session.screen !== before) {
      renderScreen();
      focusScreen();
    } else {
      refresh();
    }
    if (effect) runEffect(effect);
  };

  const runEffect = (effect: FlowEffect) => {
    if (effect.type === 'openUrl') {
      // `onOpenUrl` yoksa düğme zaten bağlantı olarak çizilir.
      try {
        options.onOpenUrl?.(effect.url);
      } catch (error) {
        log.error('Monaryo: akış onOpenUrl geri çağrısı hata fırlattı', error);
      }
      return;
    }
    const task = effect.type === 'showPaywall' ? showPaywall(effect.placement) : requestNotifications();
    // Sonuç ne olursa olsun akış `then` ile sürer; kullanıcı ekranda kilitli kalmaz.
    void task
      .catch((error: unknown) => {
        log.error(`Monaryo: akışta ${effect.type} tamamlanamadı, akış sürüyor`, error);
      })
      .then(() => {
        if (!removed) step(() => session.resume());
      });
  };

  const requestNotifications = async (): Promise<void> => {
    await options.onRequestNotifications?.();
  };

  const showPaywall = async (placement: string): Promise<void> => {
    if (!client) return;
    const { current } = await client.getOfferings({ placement });
    const testStore = client.usesTestStore === true;
    const purchasable = options.paywall?.onPurchase || testStore || current?.packages.some((pkg) => pkg.webProduct);
    // Satın alınabilir paket yoksa CTA'sı çalışmayan bir paywall gösterilmez.
    if (removed || !purchasable) return;
    const overlay = createOverlay(doc.body, 'monaryo-flow-paywall');
    const column = doc.createElement('div');
    for (const [name, value] of Object.entries({ 'max-width': '560px', margin: '0 auto' })) column.style.setProperty(name, value);
    overlay.element.style.setProperty('background', 'rgba(0,0,0,0.5)');
    overlay.element.setAttribute('role', 'dialog');
    overlay.element.setAttribute('aria-modal', 'true');
    overlay.element.setAttribute('tabindex', '-1');
    overlay.element.appendChild(column);

    let handle: PaywallHandle | null = null;
    let finish!: () => void;
    const finished = new Promise<void>((resolve) => {
      finish = resolve;
    });
    // Akışın katmanı kapanmadan önce eşzamanlı kapanır; sayfa kaydırması ve odak ters sırayla geri yüklenir.
    const close = () => {
      handle?.destroy();
      overlay.close();
      finish();
    };
    closePaywall = close;
    try {
      handle = await renderPlacementPaywall(column, placement, {
        ...options.paywall,
        monaryo: client,
        locale: options.locale,
        colorScheme: options.colorScheme,
        sendEvents: options.sendEvents,
        purchaseWithTestStore: testStore,
        onPurchaseCompleted: (result) => {
          finish();
          options.paywall?.onPurchaseCompleted?.(result);
        },
        onRestoreCompleted: (info) => {
          finish();
          options.paywall?.onRestoreCompleted?.(info);
        },
        onClose: finish,
      });
      if (removed) return;
      const labelledBy = column.children[0]?.getAttribute('aria-labelledby');
      if (labelledBy) overlay.element.setAttribute('aria-labelledby', labelledBy);
      overlay.element.addEventListener('keydown', (event) => {
        if (event.key !== 'Escape' || event.defaultPrevented) return;
        event.preventDefault();
        // Odak paywall'un dışındaysa kapatma düğmesi üzerinden kapatılır; böylece paywall_close olayı da gider.
        const button = overlay.element.querySelector<HTMLElement>('.monaryo-paywall__close');
        if (button) button.click();
        else finish();
      });
      overlay.open();
      overlay.element.focus();
      await finished;
    } finally {
      closePaywall = null;
      close();
    }
  };

  const renderChoice = (question: FlowChoiceComponent, parent: HTMLElement, index: number, labelled: boolean) => {
    const single = question.type === 'singleChoice';
    const group = el('div', 'monaryo-flow__options');
    group.setAttribute('role', single ? 'radiogroup' : 'group');
    group.setAttribute('data-question-id', question.id);
    if (single && question.required) group.setAttribute('aria-required', 'true');
    if (question.titleKey) {
      const title = el('p', 'monaryo-flow__question');
      title.setAttribute('id', `${id}-question-${index}`);
      title.textContent = t(question.titleKey);
      parent.appendChild(title);
      group.setAttribute('aria-labelledby', `${id}-question-${index}`);
    } else if (labelled) {
      group.setAttribute('aria-labelledby', labelId);
    }
    const buttons = question.options.map((option) => {
      const button = pushButton('monaryo-flow__option', () => step(() => session.select(question.id, option.id)));
      button.setAttribute('role', single ? 'radio' : 'checkbox');
      button.setAttribute('data-option-id', option.id);
      if (option.icon) button.appendChild(iconElement('monaryo-flow__option-icon', option.icon));
      const label = el('span', 'monaryo-flow__option-label');
      label.textContent = t(option.textKey);
      button.appendChild(label);
      button.appendChild(decoration(`monaryo-flow__mark monaryo-flow__mark--${question.type}`, '✓'));
      group.appendChild(button);
      return button;
    });
    // Radyo grubunda Tab yalnız bir seçeneğe uğrar; gerisi ok tuşlarıyla gezilir.
    const setTabStop = (active: number) => buttons.forEach((button, i) => button.setAttribute('tabindex', i === active ? '0' : '-1'));
    updaters.push(() => {
      const checked = question.options.map((option) => session.isSelected(question.id, option.id));
      buttons.forEach((button, i) => {
        button.setAttribute('aria-checked', String(checked[i]));
        button.setAttribute('aria-disabled', String(session.isBusy));
      });
      if (single) setTabStop(Math.max(0, checked.indexOf(true)));
    });
    if (single) {
      const hasActions = question.options.some((option) => option.action);
      group.addEventListener('keydown', (event) => {
        const position = buttons.findIndex((button) => button === event.target);
        if (position < 0) return;
        const rtl = isRtlLocale(locale);
        let target: number;
        if (event.key === 'ArrowDown' || event.key === (rtl ? 'ArrowLeft' : 'ArrowRight')) target = (position + 1) % buttons.length;
        else if (event.key === 'ArrowUp' || event.key === (rtl ? 'ArrowRight' : 'ArrowLeft')) target = (position - 1 + buttons.length) % buttons.length;
        else if (event.key === 'Home') target = 0;
        else if (event.key === 'End') target = buttons.length - 1;
        else return;
        event.preventDefault();
        // Eylemli seçenek ekranı değiştirir; ok tuşu yalnız odağı taşır, seçim Enter ya da Space ile yapılır.
        if (hasActions) setTabStop(target);
        else step(() => session.select(question.id, question.options[target]!.id));
        buttons[target]!.focus();
      });
    }
    parent.appendChild(group);
  };

  const renderButton = (component: FlowButtonComponent, parent: HTMLElement) => {
    const { action } = component;
    const className = `monaryo-flow__button monaryo-flow__button--${component.style}`;
    if (action.type === 'openUrl' && !options.onOpenUrl) {
      const link = el('a', className);
      link.setAttribute('href', action.url);
      link.setAttribute('target', '_blank');
      link.setAttribute('rel', 'noopener noreferrer');
      link.textContent = t(component.textKey);
      parent.appendChild(link);
      return;
    }
    const button = pushButton(className, () => step(() => session.perform(action)));
    button.setAttribute('data-action', action.type);
    button.textContent = t(component.textKey);
    updaters.push(() => {
      // Süren işte odak kaybolmasın diye `disabled` yalnız zorunlu soru için kullanılır.
      if (session.isEnabled(action)) button.removeAttribute('disabled');
      else button.setAttribute('disabled', '');
      button.setAttribute('aria-disabled', String(session.isBusy || !session.isEnabled(action)));
    });
    parent.appendChild(button);
  };

  const renderHeader = (labelled: boolean): HTMLElement | null => {
    const header = el('div', 'monaryo-flow__header');
    const { screen } = session;
    if (document.backButton && session.canGoBack) {
      const back = pushButton('monaryo-flow__back', () => step(() => void session.back()));
      back.setAttribute('aria-label', t('flow.back'));
      back.appendChild(decoration('monaryo-flow__chevron', ''));
      header.appendChild(back);
    }
    if (document.progressBar) {
      const current = session.screenIndex + 1;
      const progress = el('div', 'monaryo-flow__progress');
      progress.setAttribute('role', 'progressbar');
      progress.setAttribute('aria-valuemin', '0');
      progress.setAttribute('aria-valuemax', String(session.screenCount));
      progress.setAttribute('aria-valuenow', String(current));
      progress.setAttribute('aria-valuetext', `${current} / ${session.screenCount}`);
      if (labelled) progress.setAttribute('aria-labelledby', labelId);
      const value = el('div', 'monaryo-flow__progress-value');
      value.style.setProperty('width', `${(current / session.screenCount) * 100}%`);
      progress.appendChild(value);
      header.appendChild(progress);
    } else {
      header.appendChild(el('div', 'monaryo-flow__gap'));
    }
    if (screen.skip) {
      const skip = pushButton('monaryo-flow__skip', () => step(() => session.skip()));
      skip.textContent = t(screen.skip.textKey ?? 'flow.skip');
      header.appendChild(skip);
    }
    if (document.closeButton) {
      const close = pushButton('monaryo-flow__close', () => step(() => session.close()));
      close.setAttribute('aria-label', t('flow.close'));
      close.appendChild(decoration('monaryo-flow__close-glyph', '×'));
      header.appendChild(close);
    }
    return document.progressBar || header.children.length > 1 ? header : null;
  };

  const renderScreen = () => {
    for (const node of screenNodes) root.removeChild(node);
    updaters = [];
    const { screen } = session;
    root.setAttribute('data-screen-id', screen.id);
    // Ekranın adı başlığıdır; başlık yoksa ilk metin kullanılır.
    const label = screen.components.find((component) => component.type === 'title') ?? screen.components.find(isLabel);
    if (label) root.setAttribute('aria-labelledby', labelId);
    else root.removeAttribute('aria-labelledby');

    const content = el('div', 'monaryo-flow__content');
    const footer = el('div', 'monaryo-flow__footer');
    let pinnedFrom = screen.components.length;
    while (pinnedFrom > 0 && screen.components[pinnedFrom - 1]!.type === 'button') pinnedFrom--;

    screen.components.forEach((component, index) => {
      const parent = index >= pinnedFrom ? footer : content;
      switch (component.type) {
        case 'icon':
          parent.appendChild(iconElement('monaryo-flow__icon', component.icon));
          break;
        case 'image': {
          if (!isHttpsUrl(component.url)) break;
          const frame = el('div', `monaryo-flow__image${component.fit === 'contain' ? ' monaryo-flow__image--contain' : ''}`);
          frame.style.setProperty('aspect-ratio', String(component.aspectRatio));
          const img = doc.createElement('img');
          const alt = component.altKey ? t(component.altKey) : '';
          img.setAttribute('alt', alt);
          if (alt === '') img.setAttribute('aria-hidden', 'true');
          img.setAttribute('decoding', 'async');
          img.addEventListener('error', () => frame.parentNode?.removeChild(frame));
          img.setAttribute('src', component.url);
          frame.appendChild(img);
          parent.appendChild(frame);
          break;
        }
        case 'title':
        case 'subtitle':
        case 'text': {
          const node = el(component.type === 'title' ? 'h2' : 'p', `monaryo-flow__${component.type}${component === label ? ' monaryo-flow__label' : ''}`);
          node.textContent = t(component.textKey);
          if (component === label) {
            node.setAttribute('id', labelId);
            node.setAttribute('tabindex', '-1');
          }
          parent.appendChild(node);
          break;
        }
        case 'features': {
          const list = el('ul', 'monaryo-flow__features');
          for (const item of component.items) {
            const row = el('li', 'monaryo-flow__feature');
            if (item.icon) row.appendChild(iconElement('monaryo-flow__feature-icon', item.icon));
            const texts = doc.createElement('div');
            const title = el('span', 'monaryo-flow__feature-title');
            title.textContent = t(item.titleKey);
            texts.appendChild(title);
            const bodyText = item.bodyKey ? t(item.bodyKey) : '';
            if (bodyText !== '') {
              const body = el('span', 'monaryo-flow__feature-body');
              body.textContent = bodyText;
              texts.appendChild(body);
            }
            row.appendChild(texts);
            list.appendChild(row);
          }
          parent.appendChild(list);
          break;
        }
        case 'spacer': {
          const spacer = el('div', 'monaryo-flow__spacer');
          spacer.setAttribute('aria-hidden', 'true');
          spacer.style.setProperty('flex', 'none');
          spacer.style.setProperty('height', `${component.size}px`);
          parent.appendChild(spacer);
          break;
        }
        case 'singleChoice':
        case 'multiChoice':
          renderChoice(component, parent, index, label !== undefined);
          break;
        case 'button':
          renderButton(component, parent);
          break;
      }
    });

    // Kaydırma alanı her ekranda yeniden kurulur; yeni ekran en üstten başlar.
    const scroll = el('div', 'monaryo-flow__scroll');
    scroll.appendChild(content);
    const header = renderHeader(label !== undefined);
    screenNodes = [...(header ? [header] : []), scroll, ...(pinnedFrom < screen.components.length ? [footer] : [])];
    for (const node of screenNodes) root.appendChild(node);
    refresh();
  };

  const focusScreen = () => {
    const label = screenNodes.flatMap((node) => Array.from(node.querySelectorAll<HTMLElement>('.monaryo-flow__label')))[0];
    (label ?? root).focus({ preventScroll: true });
  };

  const goBack = (): boolean => {
    if (removed) return false;
    if (document.backButton && session.canGoBack) step(() => void session.back());
    else if (document.closeButton) step(() => session.close());
    else return false;
    return true;
  };

  root.addEventListener('keydown', (event) => {
    if (event.key !== 'Escape' || event.defaultPrevented) return;
    if (goBack()) event.preventDefault();
  });

  renderScreen();
  container.appendChild(root);
  if (modal) focusScreen();
  session.start();

  return {
    get locale() {
      return locale;
    },
    get screenId() {
      return session.screen.id;
    },
    get result() {
      return session.result;
    },
    goBack,
    close() {
      if (!removed) step(() => session.dismiss());
    },
    destroy() {
      if (removed) return;
      notified = true;
      session.dismiss();
      remove();
    },
  };
}

/**
 * Yayındaki akışı indirir, sayfanın üstünde tam ekran pencere (`role="dialog"`) olarak açar ve kapanınca sonucu bir kez
 * döndürür. Arka plan kaydırması kilitlenir, odak pencerede kalır ve kapanınca eski yerine döner.
 *
 * @throws {MonaryoError} `getFlow` hataları (ör. `flow_not_found`, `network_error`); sayfa belgesi yoksa ya da istemci
 *   yapılandırılmadıysa `configuration_error`. Uygulama bu durumda kendi ilk ekranıyla sürmelidir.
 */
export async function presentFlow(flowId: string, options: PresentFlowOptions = {}): Promise<FlowResult> {
  const { container, signal, ...renderOptions } = options;
  const host = container ?? (globalThis as { document?: Document }).document?.body;
  if (!host?.ownerDocument?.body) {
    throw new MonaryoError({ code: 'configuration_error', status: 0, message: 'Monaryo: presentFlow için sayfa belgesi (document) gerekli' });
  }
  const client = options.monaryo ?? Monaryo.shared;
  signal?.throwIfAborted();
  const flow = await client.getFlow(flowId);
  signal?.throwIfAborted();

  return new Promise<FlowResult>((resolve, reject) => {
    const overlay = createOverlay(host, 'monaryo-flow-overlay');
    overlay.open();
    const onAbort = () => handle.close();
    let handle: FlowHandle;
    try {
      handle = mountFlow(
        overlay.element,
        flow,
        {
          ...renderOptions,
          monaryo: client,
          onFinish: (result) => {
            signal?.removeEventListener('abort', onAbort);
            overlay.close();
            resolve(result);
          },
        },
        true,
      );
    } catch (error) {
      overlay.close();
      reject(error);
      return;
    }
    signal?.addEventListener('abort', onAbort);
  });
}
