// Paywall belgesinin DOM'dan bağımsız görüntü modeli: yerel ayar, yazı yönü, palet ve yer tutucular.
// Çizici (paywall-render.ts) bu modeli kullanır; web konsolu önizlemesi de doğrudan kullanabilir.
import { MonaryoError } from './errors.js';
import { formatCountdown, isComponentVisible, sanitizePaywallVariables, type CountdownState, type PaywallConditionContext } from './paywall-blocks.js';
import { PAYWALL_PLACEHOLDERS, type PaywallPlaceholder } from './paywall-document.js';
import type { PaywallDocument, PaywallFeatureIcon, PaywallPalette, PaywallVariables } from './types.js';

/** Sağdan sola yazılan diller (x-monaryo-rules). */
export const RTL_LANGUAGES: readonly string[] = ['ar', 'fa', 'he', 'ur', 'ps', 'sd', 'yi', 'dv', 'ug'];

/** Bir paketin görüntü metinleri. Web'de mağaza olmadığı için uygulama verir; hepsi biçimlendirilmiş metindir. */
export interface PaywallPackagePrice {
  /** Ör. `₺399,99`. */
  price: string;
  /** Ör. `yıl`. */
  period: string;
  /** Ör. `₺33,33/ay`. */
  pricePerMonth?: string;
  /** Ücretsiz deneme gün sayısı; 0 ya da yoksa deneme yok sayılır. */
  trialDays?: number;
  /** Paket satırında gösterilecek ürün adı. */
  productName?: string;
}

export type PaywallColorScheme = 'light' | 'dark';

export interface PaywallModelOptions {
  /** İstenen yerel ayar(lar), öncelik sırasıyla (ör. `navigator.languages`). Yoksa `defaultLocale`. */
  locale?: string | readonly string[] | undefined;
  /** Varsayılan `light`. */
  colorScheme?: PaywallColorScheme | undefined;
  /** Paket kimliği → görüntü metinleri. Verilmeyen paketlerde yer tutucular temizce kaldırılır. */
  prices?: Readonly<Record<string, PaywallPackagePrice>> | undefined;
  /**
   * Teklifte gerçekten bulunan paket kimlikleri. Belgede olup burada olmayan paketler atlanır.
   * Verilmezse belgedeki bütün paketler kullanılır.
   */
  availablePackageIds?: readonly string[] | undefined;
  /** Seçili paket; geçersizse belgenin varsayılanı, o da yoksa ilk paket. */
  selectedPackageId?: string | undefined;
  /** Seçili sekme (`tabs` bileşeni varsa); geçersizse belgenin varsayılanı. */
  selectedTabId?: string | undefined;
  /** Özel değişken değerleri (`{{custom.ad}}`); verilmeyende belgenin varsayılan metni kullanılır. */
  variables?: PaywallVariables | undefined;
  /** Geri sayımın durumu. Verilmezse `until` sayacı şimdiki zamana göre, `duration` sayacı yeni başlamış sayılır. */
  countdown?: CountdownState | undefined;
  /**
   * `true` ise `availablePackageIds` belgenin başvurduğu başka bir teklife aittir: belgedeki paketlerden hiçbiri yoksa
   * o teklifin bütün paketleri gösterilir.
   */
  usesLinkedOffering?: boolean | undefined;
  /** Görünürlük koşulları için ülke (ISO 3166-1 alpha-2) ve platform. Varsayılan platform `web`. */
  country?: string | null | undefined;
  platform?: string | undefined;
}

export interface PaywallModelPackage {
  id: string;
  /** Ürün adı; verilmediyse paket kimliğinden türetilir (`$annual` → `annual`). */
  label: string;
  badge: string | null;
  /** `fiyat / dönem`; fiyat bilinmiyorsa `null`. */
  priceText: string | null;
  /** `showPricePerMonth` açıksa ve değer varsa aylık karşılık. */
  pricePerMonthText: string | null;
  trialDays: number | null;
  selected: boolean;
}

export type PaywallModelComponent =
  | { type: 'image'; url: string; aspectRatio: number; fit: 'cover' | 'contain'; alt: string | null }
  | { type: 'title' | 'subtitle' | 'text'; text: string }
  | { type: 'features'; items: Array<{ icon: PaywallFeatureIcon; title: string; body: string | null }> }
  | { type: 'packages'; style: 'list' | 'cards'; packages: PaywallModelPackage[] }
  | { type: 'cta'; text: string; packageId: string }
  | {
      type: 'legal';
      termsLabel: string;
      termsUrl: string;
      privacyLabel: string;
      privacyUrl: string;
      restoreLabel: string;
      footnote: string | null;
    }
  | { type: 'spacer'; size: number }
  /** `text` kalan süre ya da süre dolduysa bitiş metnidir. */
  | { type: 'countdown'; label: string | null; text: string; remainingSeconds: number; ended: boolean }
  | { type: 'video'; url: string; posterUrl: string; aspectRatio: number; fit: 'cover' | 'contain'; muted: boolean; loop: boolean; alt: string | null }
  | {
      type: 'carousel';
      aspectRatio: number;
      fit: 'cover' | 'contain';
      autoAdvanceSeconds: number | null;
      pages: Array<{ url: string | null; alt: string | null; title: string | null; text: string | null }>;
    }
  | { type: 'tabs'; tabs: Array<{ id: string; label: string; selected: boolean }> };

export interface PaywallModel {
  /** Seçilen yerel ayar (`strings` anahtarlarından biri). */
  locale: string;
  dir: 'ltr' | 'rtl';
  colorScheme: PaywallColorScheme;
  palette: PaywallPalette;
  /** Kök öğeye uygulanacak CSS değişkenleri (`--monaryo-*`). */
  cssVariables: Record<string, string>;
  cornerRadius: number;
  /** Kapatma düğmesi gösterilecekse erişilebilirlik etiketi; gösterilmeyecekse `null`. */
  closeButton: { label: string } | null;
  selectedPackageId: string;
  /** Çizilecek paket kimlikleri (teklifte bulunanlar, belge sırasıyla). */
  packageIds: string[];
  /** Seçili sekme; sekme gösterilmiyorsa `null`. */
  selectedTabId: string | null;
  /** Görünen bileşenler, belge sırasıyla. */
  components: PaywallModelComponent[];
}

/** Çizicinin kullandığı model: gizli bileşenler de bulunur, sıraları değişmez. */
export interface FullPaywallModel extends PaywallModel {
  /** `components` ile aynı sırada görünürlük. */
  visible: boolean[];
}

/** `pt_br`, `PT-br` gibi yazımları `pt-BR` biçimine getirir. */
export function normalizeLocaleTag(tag: string): string {
  return tag
    .trim()
    .replace(/_/g, '-')
    .split('-')
    .filter((part) => part !== '')
    .map((part, index) => {
      if (index === 0) return part.toLowerCase();
      if (/^[A-Za-z]{4}$/.test(part)) return part[0]!.toUpperCase() + part.slice(1).toLowerCase();
      if (/^[A-Za-z]{2}$/.test(part)) return part.toUpperCase();
      return part;
    })
    .join('-');
}

function languageOf(tag: string): string {
  return normalizeLocaleTag(tag).split('-')[0] ?? '';
}

/** Yerel ayar çözümlemesinin kullandığı alanlar; paywall ve akış belgeleri sağlar. */
export type LocalizedDocument = Pick<PaywallDocument, 'defaultLocale' | 'strings'>;

/**
 * Yerel ayar seçimi (x-monaryo-rules): istenen tam etiket → dil alt etiketi → `defaultLocale`.
 * Birden çok istenen etiket verilirse sırayla denenir. Karşılaştırma büyük/küçük harf duyarsızdır.
 */
export function selectPaywallLocale(document: LocalizedDocument, requested?: string | readonly string[]): string {
  const available = Object.keys(document.strings);
  const find = (tag: string) => available.find((locale) => locale.toLowerCase() === tag.toLowerCase());
  const tags = typeof requested === 'string' ? [requested] : (requested ?? []);
  for (const raw of tags) {
    if (typeof raw !== 'string' || raw.trim() === '') continue;
    const tag = normalizeLocaleTag(raw);
    const exact = find(tag);
    if (exact) return exact;
    const language = find(languageOf(tag));
    if (language) return language;
  }
  return document.defaultLocale;
}

/** Yerel ayarın dil alt etiketi sağdan sola yazılan bir dil mi? */
export function isRtlLocale(locale: string): boolean {
  return RTL_LANGUAGES.includes(languageOf(locale));
}

/** Anahtarın metni: seçilen yerel ayar, yoksa `defaultLocale`, o da yoksa boş metin. */
export function resolvePaywallString(document: LocalizedDocument, locale: string, key: string): string {
  return document.strings[locale]?.[key] ?? document.strings[document.defaultLocale]?.[key] ?? '';
}

const SEPARATOR = '[/·•|–—-]';
const MISSING = '\u0000';
const MISSING_WITH_SEPARATORS = new RegExp(`(\\s*${SEPARATOR}\\s*)?${MISSING}(\\s*${SEPARATOR})?`, 'g');
const EDGE_SEPARATORS = new RegExp(`^(?:\\s|${SEPARATOR})+|(?:\\s|${SEPARATOR})+$`, 'g');

/**
 * `{{price}}` gibi yer tutucuları doldurur. Değeri olmayan yer tutucu, bitişiğindeki ayraçla (`/`, `·`, `-` …)
 * birlikte kaldırılır ve boşluklar toparlanır; böylece fiyat verilmeden de metin temiz görünür.
 */
export function fillPaywallPlaceholders(
  text: string,
  values: Partial<Record<PaywallPlaceholder, string | null | undefined>>,
  variables: Readonly<Record<string, string>> = {},
): string {
  let missing = false;
  // Tek geçiş: değerin içindeki `{{…}}` yeniden açılmaz.
  const replaced = text.replace(/\{\{\s*([A-Za-z]+(?:\.[A-Za-z0-9_]+)?)\s*\}\}/g, (match, name: string) => {
    if (name.startsWith('custom.')) {
      const variable = name.slice('custom.'.length);
      if (!Object.hasOwn(variables, variable)) return match;
      if (variables[variable]) return variables[variable];
      missing = true;
      return MISSING;
    }
    // Tanınmayan yer tutucu olduğu gibi bırakılır (belge doğrulaması zaten izin vermez).
    if (!isPlaceholder(name)) return match;
    const value = values[name as PaywallPlaceholder];
    if (typeof value === 'string' && value !== '') return value;
    missing = true;
    return MISSING;
  });
  if (!missing) return replaced;
  return replaced
    .replace(MISSING_WITH_SEPARATORS, (_m, left: string | undefined, right: string | undefined) => (left && right ? left : ' '))
    .replace(/\(\s*\)|\[\s*\]/g, '')
    .replace(/[ \t]{2,}/g, ' ')
    .replace(EDGE_SEPARATORS, '');
}

function isPlaceholder(name: string): name is PaywallPlaceholder {
  return (PAYWALL_PLACEHOLDERS as readonly string[]).includes(name);
}

function humanizePackageId(id: string): string {
  return id.replace(/^\$/, '').replace(/[_.-]+/g, ' ').trim() || id;
}

function formatNumber(value: number, locale: string): string {
  try {
    return new Intl.NumberFormat(locale).format(value);
  } catch {
    return String(value);
  }
}

/** Palet renklerini `--monaryo-*` CSS değişkenlerine çevirir. */
export function paletteCssVariables(palette: PaywallPalette, cornerRadius: number): Record<string, string> {
  return {
    '--monaryo-background': palette.background,
    '--monaryo-surface': palette.surface,
    '--monaryo-text': palette.text,
    '--monaryo-secondary-text': palette.secondaryText,
    '--monaryo-accent': palette.accent,
    '--monaryo-on-accent': palette.onAccent,
    '--monaryo-border': palette.border,
    '--monaryo-radius': `${cornerRadius}px`,
  };
}

/**
 * Belgeden çizime hazır modeli üretir; koşulu sağlanmayan bileşenler modele girmez.
 *
 * @throws {MonaryoError} Teklifte belgedeki paketlerden hiçbiri yoksa `paywall_no_packages`.
 */
export function buildPaywallModel(document: PaywallDocument, options: PaywallModelOptions = {}): PaywallModel {
  const { visible, ...model } = buildFullPaywallModel(document, options);
  return { ...model, components: model.components.filter((_, index) => visible[index]) };
}

function initialCountdown(document: PaywallDocument): CountdownState | null {
  const component = document.components.find((c) => c.type === 'countdown');
  if (!component) return null;
  const seconds = component.mode === 'until' ? (Date.parse(component.endsAt ?? '') - Date.now()) / 1000 : (component.durationSeconds ?? 0);
  return seconds > 0 ? { remainingSeconds: Math.ceil(seconds), ended: false } : { remainingSeconds: 0, ended: true };
}

/** `buildPaywallModel` ile aynı model; gizli bileşenleri de içerir. */
export function buildFullPaywallModel(document: PaywallDocument, options: PaywallModelOptions = {}): FullPaywallModel {
  const locale = selectPaywallLocale(document, options.locale);
  const t = (key: string) => resolvePaywallString(document, locale, key);
  const colorScheme: PaywallColorScheme = options.colorScheme === 'dark' ? 'dark' : 'light';
  const palette = colorScheme === 'dark' ? document.theme.dark : document.theme.light;
  const prices = options.prices ?? {};

  const packagesComponent = document.components.find((c) => c.type === 'packages');
  const available = options.availablePackageIds ? new Set(options.availablePackageIds) : null;
  let packageIds = (packagesComponent?.packageIds ?? []).filter((id) => !available || available.has(id));
  if (packageIds.length === 0 && options.usesLinkedOffering) packageIds = [...(options.availablePackageIds ?? [])];
  if (packageIds.length === 0) {
    throw new MonaryoError({
      code: 'paywall_no_packages',
      status: 0,
      message: 'Monaryo: paywall belgesindeki paketlerin hiçbiri teklifte yok; paywall çizilmedi',
    });
  }
  const tabsComponent = document.components.find((c) => c.type === 'tabs');
  const tabs = (tabsComponent?.tabs ?? []).filter((tab) => tab.packageIds.some((id) => packageIds.includes(id)));
  // Seçilecek tek sekme kaldıysa anahtar anlamsızdır; bütün paketler listelenir.
  const selectedTab =
    tabs.length > 1
      ? (tabs.find((tab) => tab.id === options.selectedTabId) ?? tabs.find((tab) => tab.id === tabsComponent!.defaultTabId) ?? tabs[0]!)
      : null;
  if (selectedTab) packageIds = packageIds.filter((id) => selectedTab.packageIds.includes(id));
  const selectedPackageId =
    options.selectedPackageId !== undefined && packageIds.includes(options.selectedPackageId)
      ? options.selectedPackageId
      : selectedTab
        ? selectedTab.defaultPackageId !== undefined && packageIds.includes(selectedTab.defaultPackageId)
          ? selectedTab.defaultPackageId
          : packageIds[0]!
        : packagesComponent && packageIds.includes(packagesComponent.defaultPackageId)
        ? packagesComponent.defaultPackageId
        : packageIds[0]!;

  const trialDaysOf = (id: string): number | null => {
    const days = prices[id]?.trialDays;
    return typeof days === 'number' && Number.isFinite(days) && days > 0 ? days : null;
  };
  const placeholderValues = (id: string) => {
    const price = prices[id];
    const trialDays = trialDaysOf(id);
    return {
      price: price?.price,
      period: price?.period,
      pricePerMonth: price?.pricePerMonth,
      trialDays: trialDays === null ? undefined : formatNumber(trialDays, locale),
      productName: price?.productName,
    };
  };
  const given = sanitizePaywallVariables(options.variables);
  const variables: Record<string, string> = {};
  for (const [name, { defaultKey }] of Object.entries(document.variables ?? {})) variables[name] = given[name] ?? t(defaultKey);
  const fill = (key: string, id = selectedPackageId) => fillPaywallPlaceholders(t(key), placeholderValues(id), variables);
  const fillOptional = (key: string | undefined) => (key ? fill(key) || null : null);

  const countdown = options.countdown ?? initialCountdown(document);
  const requestedLanguage = typeof options.locale === 'string' ? options.locale : options.locale?.[0];
  const context: PaywallConditionContext = {
    trialEligible: trialDaysOf(selectedPackageId) !== null,
    packageId: selectedPackageId,
    tabId: selectedTab?.id ?? null,
    platform: options.platform ?? 'web',
    language: requestedLanguage ? normalizeLocaleTag(requestedLanguage) : null,
    country: options.country ?? null,
    countdownEnded: countdown?.ended ?? null,
    // Koşul çeviriden etkilenmesin diye varsayılan, ana dildeki metinle karşılaştırılır.
    variable: (name) => given[name] ?? document.strings[document.defaultLocale]?.[document.variables?.[name]?.defaultKey ?? ''] ?? null,
  };
  const visible = document.components.map((component) => {
    if (component.type === 'tabs') return selectedTab !== null;
    if (component.type === 'countdown' && countdown?.ended && component.onEnd !== 'text') return false;
    return isComponentVisible('visibleWhen' in component ? component.visibleWhen : undefined, context);
  });

  const components: PaywallModelComponent[] = document.components.map((component): PaywallModelComponent => {
    switch (component.type) {
      case 'image': {
        const alt = component.altKey ? fill(component.altKey) : '';
        return { type: 'image', url: component.url, aspectRatio: component.aspectRatio, fit: component.fit, alt: alt === '' ? null : alt };
      }
      case 'title':
      case 'subtitle':
      case 'text':
        return { type: component.type, text: fill(component.textKey) };
      case 'features':
        return {
          type: 'features',
          items: component.items.map((item) => {
            const body = item.bodyKey ? fill(item.bodyKey) : '';
            return { icon: item.icon, title: fill(item.titleKey), body: body === '' ? null : body };
          }),
        };
      case 'packages':
        return {
          type: 'packages',
          style: component.style,
          packages: packageIds.map((id) => {
            const price = prices[id];
            const badgeKey = component.badges[id];
            const badge = badgeKey ? fill(badgeKey, id) : '';
            const priceText = price?.price ? (price.period ? `${price.price} / ${price.period}` : price.price) : null;
            return {
              id,
              label: price?.productName || humanizePackageId(id),
              badge: badge === '' ? null : badge,
              priceText,
              pricePerMonthText: component.showPricePerMonth && price?.pricePerMonth ? price.pricePerMonth : null,
              trialDays: trialDaysOf(id),
              selected: id === selectedPackageId,
            };
          }),
        };
      case 'cta': {
        const key = component.trialTextKey && trialDaysOf(selectedPackageId) !== null ? component.trialTextKey : component.textKey;
        return { type: 'cta', text: fill(key), packageId: selectedPackageId };
      }
      case 'legal': {
        const footnote = component.footnoteKey ? fill(component.footnoteKey) : '';
        return {
          type: 'legal',
          termsLabel: t('legal.terms'),
          termsUrl: component.termsUrl,
          privacyLabel: t('legal.privacy'),
          privacyUrl: component.privacyUrl,
          restoreLabel: t('legal.restore'),
          footnote: footnote === '' ? null : footnote,
        };
      }
      case 'spacer':
        return { type: 'spacer', size: component.size };
      case 'countdown': {
        const state = countdown ?? { remainingSeconds: 0, ended: true };
        return {
          type: 'countdown',
          label: state.ended ? null : fillOptional(component.labelKey),
          text: state.ended ? (fillOptional(component.endedTextKey) ?? '') : formatCountdown(state.remainingSeconds, locale),
          ...state,
        };
      }
      case 'video':
        return {
          type: 'video',
          url: component.url,
          posterUrl: component.posterUrl,
          aspectRatio: component.aspectRatio,
          fit: component.fit,
          muted: component.muted,
          loop: component.loop,
          alt: fillOptional(component.altKey),
        };
      case 'carousel':
        return {
          type: 'carousel',
          aspectRatio: component.aspectRatio,
          fit: component.fit,
          autoAdvanceSeconds: component.autoAdvanceSeconds ?? null,
          pages: component.pages.map((page) => ({
            url: page.url ?? null,
            alt: fillOptional(page.altKey),
            title: fillOptional(page.titleKey),
            text: fillOptional(page.textKey),
          })),
        };
      case 'tabs':
        return { type: 'tabs', tabs: tabs.map((tab) => ({ id: tab.id, label: t(tab.labelKey), selected: tab.id === selectedTab?.id })) };
    }
  });

  return {
    locale,
    dir: isRtlLocale(locale) ? 'rtl' : 'ltr',
    colorScheme,
    palette,
    cssVariables: paletteCssVariables(palette, document.theme.cornerRadius),
    cornerRadius: document.theme.cornerRadius,
    closeButton: document.closeButton ? { label: t('close') } : null,
    selectedPackageId,
    packageIds,
    selectedTabId: selectedTab?.id ?? null,
    components,
    visible,
  };
}
