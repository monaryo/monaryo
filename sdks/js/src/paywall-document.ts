import { MonaryoError } from './errors.js';
import type {
  PaywallComponent,
  PaywallDocument,
  PaywallExitSurvey,
  PaywallFeatureIcon,
  PaywallFeatureItem,
  PaywallPalette,
  PaywallTheme,
  PaywallVisibility,
} from './types.js';

/** SDK'nın tanıdığı en yüksek paywall şema sürümü. */
export const PAYWALL_SCHEMA_VERSION = 1;

/** Metinlerde kullanılabilecek yer tutucular (x-monaryo-rules). */
export const PAYWALL_PLACEHOLDERS = ['price', 'period', 'pricePerMonth', 'trialDays', 'productName'] as const;
export type PaywallPlaceholder = (typeof PAYWALL_PLACEHOLDERS)[number];

/** Zorunlu yasal metin anahtarları (x-monaryo-rules). */
export const PAYWALL_REQUIRED_STRING_KEYS = ['legal.terms', 'legal.privacy', 'legal.restore', 'close'] as const;

export const PAYWALL_FEATURE_ICONS: readonly PaywallFeatureIcon[] = [
  'check',
  'star',
  'sparkle',
  'lock',
  'bolt',
  'heart',
  'gift',
  'shield',
  'cloud',
  'infinity',
];

export const LOCALE_TAG = /^[a-z]{2,3}(-[A-Z][a-z]{3})?(-[A-Z]{2})?$/;
export const STRING_KEY = /^[A-Za-z][A-Za-z0-9_.-]{0,39}$/;
const HEX_COLOR = /^#[0-9A-Fa-f]{6}([0-9A-Fa-f]{2})?$/;
export const HTTPS_URL = /^https:\/\/[^\s]+$/;
const OFFERING_ID = /^[A-Za-z0-9_.-]{1,64}$/;
const ITEM_ID = /^[a-z][a-z0-9_-]{0,31}$/;
const VARIABLE_NAME = /^[a-z][A-Za-z0-9_]{0,31}$/;
const SURVEY_OPTION_ID = /^[a-z][a-z0-9_]{0,31}$/;
const UTC_INSTANT = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/;
const PACKAGE_ID = /^\$?[A-Za-z0-9_.-]{1,64}$/;
const PLACEHOLDER = /\{\{\s*([^{}]*?)\s*\}\}/g;
const PALETTE_KEYS: ReadonlyArray<keyof PaywallPalette> = [
  'background',
  'surface',
  'text',
  'secondaryText',
  'accent',
  'onAccent',
  'border',
];

const TITLE_MAX = 60;
const SUBTITLE_MAX = 140;

export type Json = Record<string, unknown>;

/** Belge şemaya uymadığında fırlatılır; paywall ve akış çözücüleri kendi hata koduna çevirir. */
export class DocumentError extends Error {}

export function fail(message: string): never {
  throw new DocumentError(message);
}

export function isObj(value: unknown): value is Json {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

export function obj(value: unknown, path: string): Json {
  if (!isObj(value)) fail(`${path} bir nesne olmalı`);
  return value;
}

export function str(o: Json, key: string, path: string, pattern?: RegExp, maxLength?: number): string {
  const value = o[key];
  if (typeof value !== 'string') fail(`${path}.${key} metin olmalı`);
  if (pattern && !pattern.test(value)) fail(`${path}.${key} geçersiz: "${value}"`);
  if (maxLength !== undefined && value.length > maxLength) fail(`${path}.${key} en çok ${maxLength} karakter olabilir`);
  return value;
}

export function optStr(o: Json, key: string, path: string, pattern: RegExp): string | undefined {
  if (o[key] === undefined) return undefined;
  return str(o, key, path, pattern);
}

export function optBool(o: Json, key: string, path: string, fallback: boolean): boolean {
  const value = o[key];
  if (value === undefined) return fallback;
  if (typeof value !== 'boolean') fail(`${path}.${key} boolean olmalı`);
  return value;
}

export function num(o: Json, key: string, path: string, min: number, max: number, integer: boolean): number {
  const value = o[key];
  if (typeof value !== 'number' || !Number.isFinite(value) || (integer && !Number.isInteger(value))) {
    fail(`${path}.${key} ${integer ? 'tamsayı' : 'sayı'} olmalı`);
  }
  if (value < min || value > max) fail(`${path}.${key} ${min}–${max} aralığında olmalı`);
  return value;
}

export function oneOf<T extends string>(o: Json, key: string, path: string, allowed: readonly T[], fallback?: T): T {
  const value = o[key];
  if (value === undefined && fallback !== undefined) return fallback;
  if (typeof value !== 'string' || !(allowed as readonly string[]).includes(value)) {
    fail(`${path}.${key} şunlardan biri olmalı: ${allowed.join(', ')}`);
  }
  return value as T;
}

function parsePalette(value: unknown, path: string): PaywallPalette {
  const o = obj(value, path);
  const palette = {} as PaywallPalette;
  for (const key of PALETTE_KEYS) palette[key] = str(o, key, path, HEX_COLOR);
  return palette;
}

export function parseTheme(value: unknown): PaywallTheme {
  const o = obj(value, 'theme');
  return {
    light: parsePalette(o['light'], 'theme.light'),
    dark: parsePalette(o['dark'], 'theme.dark'),
    cornerRadius: o['cornerRadius'] === undefined ? 12 : num(o, 'cornerRadius', 'theme', 0, 32, true),
  };
}

export function parseStrings(value: unknown, maxKeys = 80): Record<string, Record<string, string>> {
  const o = obj(value, 'strings');
  const locales = Object.keys(o);
  if (locales.length < 1 || locales.length > 40) fail('strings 1–40 yerel ayar içermeli');
  const result: Record<string, Record<string, string>> = {};
  for (const locale of locales) {
    if (!LOCALE_TAG.test(locale)) fail(`strings anahtarı geçerli bir yerel ayar değil: "${locale}"`);
    const table = obj(o[locale], `strings.${locale}`);
    const keys = Object.keys(table);
    if (keys.length > maxKeys) fail(`strings.${locale} en çok ${maxKeys} anahtar içerebilir`);
    const entries: Record<string, string> = {};
    for (const key of keys) {
      if (!STRING_KEY.test(key)) fail(`strings.${locale} içinde geçersiz anahtar: "${key}"`);
      entries[key] = str(table, key, `strings.${locale}`, undefined, 500);
    }
    result[locale] = entries;
  }
  return result;
}

function parseFeatureItem(value: unknown, path: string): PaywallFeatureItem {
  const o = obj(value, path);
  const item: PaywallFeatureItem = {
    icon: oneOf(o, 'icon', path, PAYWALL_FEATURE_ICONS),
    titleKey: str(o, 'titleKey', path, STRING_KEY),
  };
  const bodyKey = optStr(o, 'bodyKey', path, STRING_KEY);
  if (bodyKey !== undefined) item.bodyKey = bodyKey;
  return item;
}

function parsePackageIds(o: Json, path: string): string[] {
  const ids = o['packageIds'];
  if (!Array.isArray(ids) || ids.length < 1 || ids.length > 6) fail(`${path}.packageIds 1–6 öğeli bir dizi olmalı`);
  const packageIds = ids.map((id, i) => {
    if (typeof id !== 'string' || !PACKAGE_ID.test(id)) fail(`${path}.packageIds[${i}] geçersiz paket kimliği`);
    return id;
  });
  if (new Set(packageIds).size !== packageIds.length) fail(`${path}.packageIds tekrarlı kimlik içeremez`);
  return packageIds;
}

function parseArray(o: Json, key: string, path: string, min: number, max: number): unknown[] {
  const value = o[key];
  if (!Array.isArray(value) || value.length < min || value.length > max) fail(`${path}.${key} ${min}–${max} öğeli bir dizi olmalı`);
  return value;
}

/** Alan ve işleç adları denetlenmez: tanınmayan koşul sağlanmamış sayılır (paywall-blocks.ts), belge bozulmaz. */
function parseVisibility(value: unknown, path: string): PaywallVisibility {
  const o = obj(value, path);
  return {
    match: oneOf(o, 'match', path, ['all', 'any'] as const, 'all'),
    conditions: parseArray(o, 'conditions', path, 1, 5).map((item, i) => {
      const at = `${path}.conditions[${i}]`;
      const c = obj(item, at);
      const values = parseArray(c, 'values', at, 1, 50);
      if (!values.every((v): v is string => typeof v === 'string')) fail(`${at}.values metinlerden oluşmalı`);
      const name = optStr(c, 'name', at, VARIABLE_NAME);
      return { field: str(c, 'field', at), operator: str(c, 'operator', at), values, ...(name !== undefined ? { name } : {}) };
    }),
  };
}

/** Bileşeni çözer. Daha yeni bir belgenin tanınmayan bileşeni atlanır (`null`); paywall'un geri kalanı çizilir. */
function parseComponent(value: unknown, path: string): PaywallComponent | null {
  const component = parseKnownComponent(value, path);
  const condition = (value as Json)['visibleWhen'];
  if (!component || condition === undefined || NEVER_CONDITIONAL.includes(component.type)) return component;
  return { ...component, visibleWhen: parseVisibility(condition, `${path}.visibleWhen`) } as PaywallComponent;
}

const NEVER_CONDITIONAL: readonly string[] = ['packages', 'cta', 'legal', 'tabs'];

function parseKnownComponent(value: unknown, path: string): PaywallComponent | null {
  const o = obj(value, path);
  const type = o['type'];
  switch (type) {
    case 'image': {
      const altKey = optStr(o, 'altKey', path, STRING_KEY);
      return {
        type,
        url: str(o, 'url', path, HTTPS_URL, 2048),
        aspectRatio: num(o, 'aspectRatio', path, 0.25, 4, false),
        fit: oneOf(o, 'fit', path, ['cover', 'contain'] as const, 'cover'),
        ...(altKey !== undefined ? { altKey } : {}),
      };
    }
    case 'title':
    case 'subtitle':
    case 'text':
      return { type, textKey: str(o, 'textKey', path, STRING_KEY) };
    case 'features': {
      const items = o['items'];
      if (!Array.isArray(items) || items.length < 1 || items.length > 8) fail(`${path}.items 1–8 öğeli bir dizi olmalı`);
      return { type, items: items.map((item, i) => parseFeatureItem(item, `${path}.items[${i}]`)) };
    }
    case 'packages': {
      const packageIds = parsePackageIds(o, path);
      const defaultPackageId = str(o, 'defaultPackageId', path, PACKAGE_ID);
      if (!packageIds.includes(defaultPackageId)) fail(`${path}.defaultPackageId packageIds içinde olmalı`);
      const badges: Record<string, string> = {};
      if (o['badges'] !== undefined) {
        const raw = obj(o['badges'], `${path}.badges`);
        for (const packageId of Object.keys(raw)) {
          if (!packageIds.includes(packageId)) fail(`${path}.badges anahtarı packageIds içinde olmalı: "${packageId}"`);
          badges[packageId] = str(raw, packageId, `${path}.badges`, STRING_KEY);
        }
      }
      return {
        type,
        packageIds,
        defaultPackageId,
        style: oneOf(o, 'style', path, ['list', 'cards'] as const, 'list'),
        showPricePerMonth: optBool(o, 'showPricePerMonth', path, true),
        badges,
      };
    }
    case 'cta': {
      const trialTextKey = optStr(o, 'trialTextKey', path, STRING_KEY);
      return { type, textKey: str(o, 'textKey', path, STRING_KEY), ...(trialTextKey !== undefined ? { trialTextKey } : {}) };
    }
    case 'legal': {
      if (o['restore'] !== true) fail(`${path}.restore true olmalı`);
      const footnoteKey = optStr(o, 'footnoteKey', path, STRING_KEY);
      return {
        type,
        termsUrl: str(o, 'termsUrl', path, HTTPS_URL, 2048),
        privacyUrl: str(o, 'privacyUrl', path, HTTPS_URL, 2048),
        restore: true,
        ...(footnoteKey !== undefined ? { footnoteKey } : {}),
      };
    }
    case 'spacer':
      return { type, size: num(o, 'size', path, 4, 64, true) };
    case 'countdown': {
      const mode = oneOf(o, 'mode', path, ['until', 'duration'] as const);
      const onEnd = oneOf(o, 'onEnd', path, ['hide', 'text', 'offering'] as const);
      const labelKey = optStr(o, 'labelKey', path, STRING_KEY);
      return {
        type,
        mode,
        onEnd,
        ...(mode === 'until'
          ? { endsAt: str(o, 'endsAt', path, UTC_INSTANT) }
          : { durationSeconds: num(o, 'durationSeconds', path, 60, 2592000, true), id: str(o, 'id', path, ITEM_ID) }),
        ...(labelKey !== undefined ? { labelKey } : {}),
        ...(onEnd === 'text' ? { endedTextKey: str(o, 'endedTextKey', path, STRING_KEY) } : {}),
        ...(onEnd === 'offering' ? { offeringId: str(o, 'offeringId', path, OFFERING_ID) } : {}),
      };
    }
    case 'video': {
      const altKey = optStr(o, 'altKey', path, STRING_KEY);
      return {
        type,
        url: str(o, 'url', path, HTTPS_URL, 2048),
        posterUrl: str(o, 'posterUrl', path, HTTPS_URL, 2048),
        aspectRatio: num(o, 'aspectRatio', path, 0.25, 4, false),
        fit: oneOf(o, 'fit', path, ['cover', 'contain'] as const, 'cover'),
        muted: optBool(o, 'muted', path, true),
        loop: optBool(o, 'loop', path, true),
        ...(altKey !== undefined ? { altKey } : {}),
      };
    }
    case 'carousel':
      return {
        type,
        aspectRatio: num(o, 'aspectRatio', path, 0.25, 4, false),
        fit: oneOf(o, 'fit', path, ['cover', 'contain'] as const, 'cover'),
        ...(o['autoAdvanceSeconds'] !== undefined ? { autoAdvanceSeconds: num(o, 'autoAdvanceSeconds', path, 3, 30, true) } : {}),
        pages: parseArray(o, 'pages', path, 2, 8).map((item, i) => {
          const at = `${path}.pages[${i}]`;
          const page = obj(item, at);
          const url = optStr(page, 'url', at, HTTPS_URL);
          const altKey = optStr(page, 'altKey', at, STRING_KEY);
          const titleKey = optStr(page, 'titleKey', at, STRING_KEY);
          const textKey = optStr(page, 'textKey', at, STRING_KEY);
          return {
            ...(url !== undefined ? { url } : {}),
            ...(altKey !== undefined ? { altKey } : {}),
            ...(titleKey !== undefined ? { titleKey } : {}),
            ...(textKey !== undefined ? { textKey } : {}),
          };
        }),
      };
    case 'tabs': {
      const tabs = parseArray(o, 'tabs', path, 2, 4).map((item, i) => {
        const at = `${path}.tabs[${i}]`;
        const tab = obj(item, at);
        const defaultPackageId = optStr(tab, 'defaultPackageId', at, PACKAGE_ID);
        return {
          id: str(tab, 'id', at, ITEM_ID),
          labelKey: str(tab, 'labelKey', at, STRING_KEY),
          packageIds: parsePackageIds(tab, at),
          ...(defaultPackageId !== undefined ? { defaultPackageId } : {}),
        };
      });
      const defaultTabId = str(o, 'defaultTabId', path, ITEM_ID);
      if (!tabs.some((tab) => tab.id === defaultTabId)) fail(`${path}.defaultTabId sekmelerden biri olmalı`);
      return { type, tabs, defaultTabId };
    }
    default:
      if (typeof type !== 'string') fail(`${path}.type metin olmalı`);
      return null;
  }
}

/** Bileşenlerin başvurduğu metin anahtarlarını toplar. */
function referencedKeys(component: PaywallComponent): string[] {
  switch (component.type) {
    case 'image':
      return component.altKey ? [component.altKey] : [];
    case 'title':
    case 'subtitle':
    case 'text':
      return [component.textKey];
    case 'features':
      return component.items.flatMap((item) => (item.bodyKey ? [item.titleKey, item.bodyKey] : [item.titleKey]));
    case 'packages':
      return Object.values(component.badges);
    case 'cta':
      return component.trialTextKey ? [component.textKey, component.trialTextKey] : [component.textKey];
    case 'legal':
      return component.footnoteKey ? [component.footnoteKey] : [];
    case 'countdown':
      return [component.labelKey, component.endedTextKey].filter((key) => key !== undefined);
    case 'video':
      return component.altKey ? [component.altKey] : [];
    case 'carousel':
      return component.pages.flatMap((page) => [page.altKey, page.titleKey, page.textKey].filter((key) => key !== undefined));
    case 'tabs':
      return component.tabs.map((tab) => tab.labelKey);
    case 'spacer':
      return [];
  }
}

function parseVariables(value: unknown): Record<string, { defaultKey: string }> {
  const o = obj(value, 'variables');
  const result: Record<string, { defaultKey: string }> = {};
  for (const name of Object.keys(o)) {
    if (!VARIABLE_NAME.test(name)) fail(`variables içinde geçersiz ad: "${name}"`);
    result[name] = { defaultKey: str(obj(o[name], `variables.${name}`), 'defaultKey', `variables.${name}`, STRING_KEY) };
  }
  return result;
}

/** Çıkış anketini (1.5.0) çözer; sıklık çıkış teklifiyle aynı biçimdedir. */
function parseExitSurvey(value: unknown): PaywallExitSurvey {
  const path = 'exitSurvey';
  const o = obj(value, path);
  const options = parseArray(o, 'options', path, 2, 6).map((item, i) => {
    const at = `${path}.options[${i}]`;
    const option = obj(item, at);
    return { id: str(option, 'id', at, SURVEY_OPTION_ID), labelKey: str(option, 'labelKey', at, STRING_KEY) };
  });
  if (new Set(options.map((option) => option.id)).size !== options.length) fail(`${path}.options tekrarlı kimlik içeremez`);
  const survey: PaywallExitSurvey = {
    questionKey: str(o, 'questionKey', path, STRING_KEY),
    options,
    sampleRate: o['sampleRate'] === undefined ? 100 : num(o, 'sampleRate', path, 1, 100, true),
  };
  if (o['frequency'] !== undefined) {
    const at = `${path}.frequency`;
    const frequency = obj(o['frequency'], at);
    survey.frequency =
      oneOf(frequency, 'type', at, ['session', 'days'] as const) === 'session'
        ? { type: 'session' }
        : { type: 'days', days: num(frequency, 'days', at, 1, 365, true) };
  }
  return survey;
}

/** Bozuk anket belgeyi geçersiz kılmaz; anket yok sayılır. */
function optionalExitSurvey(value: unknown): { exitSurvey?: PaywallExitSurvey } {
  try {
    return { exitSurvey: parseExitSurvey(value) };
  } catch {
    return {};
  }
}

function checkRules(document: PaywallDocument): void {
  const counts: Record<string, number> = {};
  for (const component of document.components) counts[component.type] = (counts[component.type] ?? 0) + 1;
  if (!counts['title']) fail('components en az bir title içermeli');
  for (const type of ['packages', 'cta', 'legal']) {
    if (counts[type] !== 1) fail(`components tam olarak bir ${type} içermeli`);
  }

  const defaults = document.strings[document.defaultLocale];
  if (!defaults) fail(`strings.${document.defaultLocale} (defaultLocale) zorunlu`);
  // Anket kapatma düğmesi olmadan sorulamaz; kuralına uymayan ya da metni eksik anket (Swift ve Android SDK'larında olduğu gibi)
  // paywall'u bozmaz, yalnız sorulmaz.
  if (document.exitSurvey) {
    const survey = document.exitSurvey;
    if (!document.closeButton || [survey.questionKey, ...survey.options.map((option) => option.labelKey)].some((key) => defaults[key] === undefined)) {
      delete document.exitSurvey;
    }
  }
  const variables = document.variables ?? {};
  const required = [
    ...PAYWALL_REQUIRED_STRING_KEYS,
    ...document.components.flatMap(referencedKeys),
    ...Object.values(variables).map((variable) => variable.defaultKey),
  ];
  for (const key of required) {
    if (defaults[key] === undefined) fail(`strings.${document.defaultLocale} içinde "${key}" anahtarı eksik`);
  }

  const titleKeys = new Set(document.components.flatMap((c) => (c.type === 'title' ? [c.textKey] : [])));
  const subtitleKeys = new Set(document.components.flatMap((c) => (c.type === 'subtitle' ? [c.textKey] : [])));
  const allowed = new Set<string>([...PAYWALL_PLACEHOLDERS, ...Object.keys(variables).map((name) => `custom.${name}`)]);
  for (const [locale, table] of Object.entries(document.strings)) {
    for (const [key, text] of Object.entries(table)) {
      if (defaults[key] === undefined) fail(`strings.${locale}.${key} defaultLocale'de bulunmayan bir anahtar`);
      for (const match of text.matchAll(PLACEHOLDER)) {
        if (!allowed.has(match[1] ?? '')) fail(`strings.${locale}.${key} izin verilmeyen yer tutucu içeriyor: ${match[0]}`);
      }
      if (titleKeys.has(key) && text.length > TITLE_MAX) fail(`strings.${locale}.${key} başlık en çok ${TITLE_MAX} karakter olabilir`);
      if (subtitleKeys.has(key) && text.length > SUBTITLE_MAX) {
        fail(`strings.${locale}.${key} alt başlık en çok ${SUBTITLE_MAX} karakter olabilir`);
      }
    }
  }
}

/**
 * Paywall belgesini (contracts/paywall-v1.json) tip güvenli biçimde çözer ve `x-monaryo-rules` kurallarını uygular.
 * Belgede bilinmeyen ek alanlar yok sayılır.
 *
 * @throws {MonaryoError} `schemaVersion` desteklenenden büyükse `unsupported_paywall_schema`,
 *   belge şemaya ya da kurallara uymuyorsa `invalid_paywall_document` (ikisinde de `status` 0).
 */
export function parsePaywallDocument(value: unknown): PaywallDocument {
  try {
    const o = obj(value, 'document');
    const schemaVersion = o['schemaVersion'];
    if (typeof schemaVersion === 'number' && Number.isInteger(schemaVersion) && schemaVersion > PAYWALL_SCHEMA_VERSION) {
      throw new MonaryoError({
        code: 'unsupported_paywall_schema',
        status: 0,
        message: `Monaryo: paywall şema sürümü ${schemaVersion} desteklenmiyor (en çok ${PAYWALL_SCHEMA_VERSION}); SDK'yı güncelleyin`,
      });
    }
    if (schemaVersion !== PAYWALL_SCHEMA_VERSION) fail('document.schemaVersion 1 olmalı');
    const components = o['components'];
    if (!Array.isArray(components) || components.length < 4 || components.length > 24) {
      fail('document.components 4–24 öğeli bir dizi olmalı');
    }
    const document: PaywallDocument = {
      schemaVersion: PAYWALL_SCHEMA_VERSION,
      defaultLocale: str(o, 'defaultLocale', 'document', LOCALE_TAG),
      closeButton: optBool(o, 'closeButton', 'document', true),
      strings: parseStrings(o['strings']),
      theme: parseTheme(o['theme']),
      components: components.map((c, i) => parseComponent(c, `components[${i}]`)).filter((c) => c !== null),
      ...(o['variables'] !== undefined ? { variables: parseVariables(o['variables']) } : {}),
      ...(o['exitSurvey'] !== undefined ? optionalExitSurvey(o['exitSurvey']) : {}),
    };
    checkRules(document);
    return document;
  } catch (error) {
    if (error instanceof DocumentError) {
      throw new MonaryoError({
        code: 'invalid_paywall_document',
        status: 0,
        message: `Monaryo: paywall belgesi geçersiz (${error.message})`,
        cause: error,
      });
    }
    throw error;
  }
}
