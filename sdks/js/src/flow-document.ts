// Karşılama akışı belgesinin (contracts/flow-v1.json) hoşgörülü çözücüsü. Tanınmayan bileşen, eylem ve simgeler akışı
// durdurmaz; yalnız şema sürümü farklıysa ya da çizilecek ekran yoksa hata verilir.
import { MonaryoError } from './errors.js';
import {
  DocumentError,
  HTTPS_URL,
  LOCALE_TAG,
  PAYWALL_FEATURE_ICONS,
  STRING_KEY,
  fail,
  isObj,
  num,
  obj,
  optStr,
  parseStrings,
  parseTheme,
  str,
  type Json,
} from './paywall-document.js';
import type {
  FlowAction,
  FlowActionType,
  FlowChoiceComponent,
  FlowComponent,
  FlowDocument,
  FlowFeatureItem,
  FlowIcon,
  FlowOption,
  FlowScreen,
  FlowThen,
} from './types.js';

/** SDK'nın tanıdığı akış şema sürümü. */
export const FLOW_SCHEMA_VERSION = 1;

const PART_ID = /^[a-z][a-z0-9_-]{0,39}$/;
const OPTION_ID = /^[a-z0-9][a-z0-9_-]{0,39}$/;
const PLACEMENT_KEY = /^[a-z][a-z0-9_-]{0,47}$/;
const ATTRIBUTE_KEY = /^[A-Za-z][A-Za-z0-9_.-]{0,39}$/;

const BUTTON_ACTIONS: readonly FlowActionType[] = ['next', 'goTo', 'back', 'complete', 'close', 'showPaywall', 'openUrl', 'requestNotifications'];
const OPTION_ACTIONS: readonly FlowActionType[] = ['next', 'goTo', 'complete', 'close', 'showPaywall', 'requestNotifications'];
const SKIP_ACTIONS: readonly FlowActionType[] = ['next', 'goTo', 'complete', 'close'];

/** Parçayı çözer; şemaya uymuyorsa `null` döndürür ve parça atlanır. */
function lenient<T>(parse: () => T): T | null {
  try {
    return parse();
  } catch (error) {
    if (error instanceof DocumentError) return null;
    throw error;
  }
}

function flag(o: Json, key: string, fallback: boolean): boolean {
  return typeof o[key] === 'boolean' ? (o[key] as boolean) : fallback;
}

function parseIcon(value: unknown): FlowIcon | null {
  return typeof value === 'string' && (PAYWALL_FEATURE_ICONS as readonly string[]).includes(value) ? (value as FlowIcon) : null;
}

function parseThen(value: unknown): FlowThen {
  return value === 'complete' || value === 'stay' ? value : 'next';
}

/** Tanınmayan, izin verilmeyen ya da hedefi bulunmayan eylem `null` olur. */
function parseAction(value: unknown, allowed: readonly FlowActionType[], targets: ReadonlySet<string>): FlowAction | null {
  return lenient(() => {
    const o = obj(value, 'action');
    const type = o['type'] as FlowActionType;
    if (!allowed.includes(type)) fail('action.type tanınmıyor');
    switch (type) {
      case 'goTo': {
        const screenId = str(o, 'screenId', 'action', PART_ID);
        if (!targets.has(screenId)) fail('action.screenId bulunamadı');
        return { type, screenId };
      }
      case 'showPaywall':
        return { type, placement: str(o, 'placement', 'action', PLACEMENT_KEY), then: parseThen(o['then']) };
      case 'openUrl':
        return { type, url: str(o, 'url', 'action', HTTPS_URL, 2048) };
      case 'requestNotifications':
        return { type, then: parseThen(o['then']) };
      default:
        return { type };
    }
  });
}

function parseOption(value: unknown, single: boolean, targets: ReadonlySet<string>): FlowOption | null {
  return lenient(() => {
    const o = obj(value, 'option');
    const option: FlowOption = { id: str(o, 'id', 'option', OPTION_ID), textKey: str(o, 'textKey', 'option', STRING_KEY) };
    const icon = parseIcon(o['icon']);
    if (icon !== null) option.icon = icon;
    const action = single && o['action'] !== undefined ? parseAction(o['action'], OPTION_ACTIONS, targets) : null;
    if (action !== null) option.action = action;
    return option;
  });
}

function parseChoice(type: FlowChoiceComponent['type'], o: Json, targets: ReadonlySet<string>): FlowChoiceComponent {
  const raw = Array.isArray(o['options']) ? o['options'] : [];
  const options = raw.map((option) => parseOption(option, type === 'singleChoice', targets)).filter((option) => option !== null);
  if (options.length === 0) fail('options boş');
  const titleKey = optStr(o, 'titleKey', type, STRING_KEY);
  const attributeKey = lenient(() => optStr(o, 'attributeKey', type, ATTRIBUTE_KEY)) ?? undefined;
  return {
    type,
    id: str(o, 'id', type, PART_ID),
    ...(titleKey !== undefined ? { titleKey } : {}),
    required: flag(o, 'required', true),
    ...(attributeKey !== undefined ? { attributeKey } : {}),
    options,
  };
}

function parseComponent(value: unknown, targets: ReadonlySet<string>): FlowComponent | null {
  return lenient((): FlowComponent => {
    const o = obj(value, 'component');
    const type = o['type'];
    switch (type) {
      case 'icon':
        return { type, icon: parseIcon(o['icon']) ?? fail('icon tanınmıyor') };
      case 'image': {
        const altKey = optStr(o, 'altKey', type, STRING_KEY);
        return {
          type,
          url: str(o, 'url', type, HTTPS_URL, 2048),
          aspectRatio: num(o, 'aspectRatio', type, 0.25, 4, false),
          fit: o['fit'] === 'contain' ? 'contain' : 'cover',
          ...(altKey !== undefined ? { altKey } : {}),
        };
      }
      case 'title':
      case 'subtitle':
      case 'text':
        return { type, textKey: str(o, 'textKey', type, STRING_KEY) };
      case 'features': {
        const items = (Array.isArray(o['items']) ? o['items'] : [])
          .map((item) =>
            lenient((): FlowFeatureItem => {
              const source = obj(item, 'features.items');
              const bodyKey = optStr(source, 'bodyKey', 'features.items', STRING_KEY);
              return {
                icon: parseIcon(source['icon']),
                titleKey: str(source, 'titleKey', 'features.items', STRING_KEY),
                ...(bodyKey !== undefined ? { bodyKey } : {}),
              };
            }),
          )
          .filter((item) => item !== null);
        if (items.length === 0) fail('items boş');
        return { type, items };
      }
      case 'spacer':
        return { type, size: num(o, 'size', type, 4, 64, true) };
      case 'singleChoice':
      case 'multiChoice':
        return parseChoice(type, o, targets);
      case 'button':
        return {
          type,
          textKey: str(o, 'textKey', type, STRING_KEY),
          style: o['style'] === 'secondary' || o['style'] === 'link' ? o['style'] : 'primary',
          action: parseAction(o['action'], BUTTON_ACTIONS, targets) ?? fail('action tanınmıyor'),
        };
      default:
        return fail('bileşen türü tanınmıyor');
    }
  });
}

/** Eylem ekrandan ilerletir mi (x-monaryo-rules)? */
function isForward(action: FlowAction): boolean {
  switch (action.type) {
    case 'next':
    case 'goTo':
    case 'complete':
    case 'close':
      return true;
    case 'showPaywall':
    case 'requestNotifications':
      return action.then !== 'stay';
    default:
      return false;
  }
}

function hasForwardPath(screen: FlowScreen): boolean {
  if (screen.skip) return true;
  return screen.components.some((component) => {
    if (component.type === 'button') return isForward(component.action);
    if (component.type === 'singleChoice') return component.options.some((option) => option.action && isForward(option.action));
    return false;
  });
}

function parseScreen(id: string, o: Json, screenIds: ReadonlySet<string>): FlowScreen {
  const targets = new Set([...screenIds].filter((target) => target !== id));
  const screen: FlowScreen = {
    id,
    components: (o['components'] as unknown[]).map((component) => parseComponent(component, targets)).filter((component) => component !== null),
  };
  if (isObj(o['skip'])) {
    const skip = o['skip'];
    const action = parseAction(skip['action'], SKIP_ACTIONS, targets);
    const textKey = lenient(() => optStr(skip, 'textKey', 'skip', STRING_KEY)) ?? undefined;
    if (action) screen.skip = { action, ...(textKey !== undefined ? { textKey } : {}) };
  }
  // Tanınmayan parçalar atlanınca ekranda ilerleme yolu kalmadıysa kullanıcı kilitlenmez.
  if (!hasForwardPath(screen)) screen.components.push({ type: 'button', textKey: 'flow.skip', style: 'primary', action: { type: 'next' } });
  return screen;
}

function parseScreens(value: unknown): FlowScreen[] {
  const sources = new Map<string, Json>();
  for (const item of Array.isArray(value) ? value : []) {
    if (!isObj(item) || typeof item['id'] !== 'string' || !PART_ID.test(item['id']) || sources.has(item['id'])) continue;
    if (!Array.isArray(item['components']) || item['components'].length === 0) continue;
    sources.set(item['id'], item);
  }
  if (sources.size === 0) fail('screens içinde kullanılabilir ekran yok');
  const ids = new Set(sources.keys());
  return [...sources].map(([id, source]) => parseScreen(id, source, ids));
}

/**
 * Karşılama akışı belgesini tip güvenli biçimde çözer. Tanınmayan bileşen atlanır, tanınmayan eylemi olan düğme çizilmez,
 * seçenek eylemsiz sayılır; ilerleme yolu kalmayan ekrana `flow.skip` metinli `next` düğmesi eklenir.
 *
 * @throws {MonaryoError} `schemaVersion` 1 değilse `unsupported_flow_schema`; belgede kullanılabilir ekran, tema ya da
 *   `defaultLocale` metinleri yoksa `invalid_flow_document` (ikisinde de `status` 0).
 */
export function parseFlowDocument(value: unknown): FlowDocument {
  try {
    const o = obj(value, 'document');
    if (o['schemaVersion'] !== FLOW_SCHEMA_VERSION) {
      throw new MonaryoError({
        code: 'unsupported_flow_schema',
        status: 0,
        message: `Monaryo: akış şema sürümü ${JSON.stringify(o['schemaVersion'])} desteklenmiyor (beklenen ${FLOW_SCHEMA_VERSION}); SDK'yı güncelleyin`,
      });
    }
    const defaultLocale = str(o, 'defaultLocale', 'document', LOCALE_TAG);
    const strings = parseStrings(o['strings'], 400);
    if (!strings[defaultLocale]) fail(`strings.${defaultLocale} (defaultLocale) zorunlu`);
    return {
      schemaVersion: FLOW_SCHEMA_VERSION,
      defaultLocale,
      progressBar: flag(o, 'progressBar', true),
      backButton: flag(o, 'backButton', true),
      closeButton: flag(o, 'closeButton', true),
      strings,
      theme: parseTheme(o['theme']),
      screens: parseScreens(o['screens']),
    };
  } catch (error) {
    if (error instanceof DocumentError) {
      throw new MonaryoError({
        code: 'invalid_flow_document',
        status: 0,
        message: `Monaryo: akış belgesi geçersiz (${error.message})`,
        cause: error,
      });
    }
    throw error;
  }
}
