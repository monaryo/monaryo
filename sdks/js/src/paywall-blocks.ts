// Paywall'un DOM'dan bağımsız davranışları (contracts/paywall-v1.json, SDK 1.4.0): geri sayım, koşullu görünürlük, özel
// değişkenler, çıkış teklifi ve çıkış anketi (1.5.0) sıklığı. Kurallar bütün SDK'larda aynıdır.
import type {
  PaywallCondition,
  PaywallCountdownComponent,
  PaywallExitOfferFrequency,
  PaywallExitSurvey,
  PaywallVariables,
  PaywallVisibility,
} from './types.js';

/** Eşzamanlı anahtar–değer deposu; tarayıcıda `localStorage`. */
export interface PaywallStateStore {
  get(key: string): string | null;
  set(key: string, value: string): void;
}

export interface CountdownState {
  remainingSeconds: number;
  ended: boolean;
}

const COUNTDOWN_KEY = 'monaryo.paywall.countdown.';
const EXIT_KEY = 'monaryo.paywall.exit.';
const SURVEY_KEY = 'monaryo.paywall.survey.';
const ENDED = 'ended';
const DAY_MS = 24 * 60 * 60 * 1000;

function remaining(endsAt: number, now: number): CountdownState {
  const ms = endsAt - now;
  return ms > 0 ? { remainingSeconds: Math.ceil(ms / 1000), ended: false } : { remainingSeconds: 0, ended: true };
}

/**
 * Sayacın anlık durumu. `duration` sayacının başlangıcı ilk çağrıda depoya yazılır; bitince "bitti" işareti yazılır ve
 * cihaz saati geri alınsa da belge yeniden yayınlansa da sayaç bir daha başlamaz.
 */
export function readCountdown(component: PaywallCountdownComponent, paywallId: string, store: PaywallStateStore, now: number): CountdownState {
  if (component.mode === 'until') return remaining(Date.parse(component.endsAt ?? ''), now);
  const key = `${COUNTDOWN_KEY}${paywallId}.${component.id ?? ''}`;
  const stored = store.get(key);
  if (stored === ENDED) return { remainingSeconds: 0, ended: true };
  let start = stored === null ? Number.NaN : Number(stored);
  if (!Number.isFinite(start)) {
    start = now;
    store.set(key, String(now));
  }
  // Saat geri alınmışsa geçen süre sıfır sayılır; sayaç tam süreden uzun görünmez.
  const state = remaining(Math.min(start, now) + (component.durationSeconds ?? 0) * 1000, now);
  if (state.ended) store.set(key, ENDED);
  return state;
}

/** Çıkış teklifinin sıklık sınırı; gösterim `markExitOfferShown` ile yazılır. */
export function canShowExitOffer(frequency: PaywallExitOfferFrequency, paywallId: string, session: Set<string>, store: PaywallStateStore, now: number): boolean {
  if (session.has(paywallId)) return false;
  if (frequency.type === 'session') return true;
  const last = Number(store.get(EXIT_KEY + paywallId) ?? Number.NaN);
  return !Number.isFinite(last) || now - last >= frequency.days * DAY_MS;
}

export function markExitOfferShown(paywallId: string, session: Set<string>, store: PaywallStateStore, now: number): void {
  session.add(paywallId);
  store.set(EXIT_KEY + paywallId, String(now));
}

/**
 * Çıkış anketi bu kapatmada sorulsun mu? Önce sıklık (`session` sayfa oturumunda bir kez, `days` bu tarayıcıda o kadar günde
 * bir kez; yoksa sınır yok), sonra örnekleme: `random()` (0–1) × 100 `sampleRate` değerinden küçükse sorulur. Gösterim
 * `markExitSurveyShown` ile yazılır.
 */
export function shouldShowExitSurvey(
  survey: PaywallExitSurvey,
  paywallId: string,
  session: Set<string>,
  store: PaywallStateStore,
  now: number,
  random: () => number,
): boolean {
  const frequency = survey.frequency;
  if (frequency && session.has(paywallId)) return false;
  if (frequency?.type === 'days') {
    const last = Number(store.get(SURVEY_KEY + paywallId) ?? Number.NaN);
    if (Number.isFinite(last) && now - last < frequency.days * DAY_MS) return false;
  }
  return random() * 100 < survey.sampleRate;
}

export function markExitSurveyShown(paywallId: string, session: Set<string>, store: PaywallStateStore, now: number): void {
  session.add(paywallId);
  store.set(SURVEY_KEY + paywallId, String(now));
}

/** Kalan süre: `1 gün 03:12:45`. Saat bölümü sağdan sola metinde de soldan sağa kalır. */
export function formatCountdown(totalSeconds: number, locale: string): string {
  const seconds = Math.max(0, Math.ceil(totalSeconds));
  const days = Math.floor(seconds / 86400);
  const two = (value: number) => String(value).padStart(2, '0');
  const clock = `\u2066${two(Math.floor((seconds % 86400) / 3600))}:${two(Math.floor((seconds % 3600) / 60))}:${two(seconds % 60)}\u2069`;
  if (days === 0) return clock;
  try {
    return `${new Intl.NumberFormat(locale, { style: 'unit', unit: 'day', unitDisplay: 'long' }).format(days)} ${clock}`;
  } catch {
    return `${days}d ${clock}`;
  }
}

const MAX_VARIABLE_LENGTH = 200;
// Denetim, satır/paragraf ayracı ve yazı yönü karakterleri: metnin geri kalanının görünümünü değiştirebilirler.
// eslint-disable-next-line no-control-regex
const UNSAFE_CHARACTERS = /[\u0000-\u001f\u007f-\u009f\u061c\u200e\u200f\u2028-\u202e\u2066-\u2069]+/g;

/** Uygulamanın verdiği değişkenleri düz metne indirger; adı ya da türü geçersiz olan atlanır. */
export function sanitizePaywallVariables(variables: PaywallVariables | undefined): Record<string, string> {
  const result: Record<string, string> = {};
  for (const [name, value] of Object.entries(variables ?? {})) {
    if (!/^[a-z][A-Za-z0-9_]{0,31}$/.test(name)) continue;
    if (typeof value !== 'string' && !(typeof value === 'number' && Number.isFinite(value))) continue;
    const text = [...String(value).replace(UNSAFE_CHARACTERS, ' ').trim()].slice(0, MAX_VARIABLE_LENGTH).join('');
    if (text !== '') result[name] = text;
  }
  return result;
}

/** Koşulların karşılaştırıldığı değerler; bilinmeyen değer `null`dur. */
export interface PaywallConditionContext {
  trialEligible: boolean;
  packageId: string;
  tabId: string | null;
  platform: string;
  /** Cihazın dil etiketi (ör. `pt-BR`). */
  language: string | null;
  country: string | null;
  countdownEnded: boolean | null;
  variable: (name: string) => string | null;
}

function holds(condition: PaywallCondition, context: PaywallConditionContext): boolean {
  let actual: string[];
  const known = (value: string | null) => (value === null || value === '' ? [] : [value]);
  switch (condition.field) {
    case 'trial':
      actual = [context.trialEligible ? 'eligible' : 'ineligible'];
      break;
    case 'package':
      actual = known(context.packageId);
      break;
    case 'tab':
      actual = known(context.tabId);
      break;
    case 'platform':
      actual = known(context.platform);
      break;
    case 'language':
      actual = known(context.language).flatMap((tag) => [tag, tag.split('-')[0]!]);
      break;
    case 'country':
      actual = known(context.country);
      break;
    case 'countdown':
      actual = context.countdownEnded === null ? [] : [context.countdownEnded ? 'ended' : 'active'];
      break;
    case 'variable':
      actual = known(condition.name === undefined ? null : context.variable(condition.name));
      break;
    default:
      return false;
  }
  const matches = actual.some((value) => condition.values.some((expected) => expected.toLowerCase() === value.toLowerCase()));
  if (condition.operator === 'in') return matches;
  return condition.operator === 'not_in' && !matches;
}

export function isComponentVisible(visibility: PaywallVisibility | undefined, context: PaywallConditionContext): boolean {
  if (!visibility) return true;
  return visibility.match === 'any'
    ? visibility.conditions.some((condition) => holds(condition, context))
    : visibility.conditions.every((condition) => holds(condition, context));
}
