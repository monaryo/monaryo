// Paywall, satın alma denemesi, karşılama akışı ve Customer Center olayları (sözleşme 3.6, 3.6.1, 3.13.2, 3.14.3): doğrulama, çevrimdışı kuyruk ve gönderim.
import { MonaryoError, isMonaryoError } from './errors.js';
import type { HttpClient } from './http.js';
import { uuidV4 } from './identity.js';
import { log } from './logging.js';
import { isObject } from './parse.js';
import type {
  CustomerCenterEvent,
  CustomerCenterEventInput,
  CustomerCenterEventType,
  FlowEvent,
  FlowEventInput,
  FlowEventType,
  FlushPaywallEventsResult,
  PaywallEvent,
  PaywallEventInput,
  PaywallEventType,
  PurchaseEvent,
  PurchaseEventInput,
  PurchaseEventStore,
  PurchaseEventType,
} from './types.js';

/** Cihazda tutulan en çok olay sayısı; aşılırsa en eskiler atılır. */
export const MAX_QUEUED_PAYWALL_EVENTS = 100;
/** İstek başına en çok olay. */
export const MAX_EVENTS_PER_REQUEST = 50;
/** Sunucu 30 günden eski olayları reddeder; sınıra yakın olanlar göndermeden düşürülür. */
const MAX_EVENT_AGE_MS = 30 * 24 * 60 * 60 * 1000 - 60 * 60 * 1000;
const EVENT_TYPES: readonly PaywallEventType[] = ['paywall_impression', 'paywall_close', 'purchase_started', 'paywall_survey_response'];
const SURVEY_OPTION = /^[a-z][a-z0-9_]{0,31}$/;
const FLOW_EVENT_TYPES: readonly FlowEventType[] = ['flow_viewed', 'flow_screen_viewed', 'flow_answer', 'flow_completed', 'flow_dismissed'];
const CENTER_EVENT_TYPES: readonly CustomerCenterEventType[] = (['cancel', 'refund'] as const).flatMap((kind) =>
  (['flow_started', 'survey_answered', 'offer_shown', 'offer_accepted', 'offer_declined', 'flow_continued'] as const).map(
    (name): CustomerCenterEventType => `${kind}_${name}`,
  ),
);
const MAX_FLOW_OPTIONS = 10;
const PURCHASE_EVENT_TYPES: readonly PurchaseEventType[] = [
  'purchase_completed',
  'purchase_cancelled',
  'purchase_pending',
  'purchase_failed',
  'restore_completed',
  'restore_failed',
];
const PURCHASE_EVENT_STORES: readonly PurchaseEventStore[] = ['apple', 'google', 'amazon', 'stripe', 'paddle', 'iyzico', 'test'];
const MAX_PRODUCT_ID_LENGTH = 255;
const ERROR_CODE_PATTERN = /^[a-z][a-z0-9_]{1,47}$/;
/** 1–80 yazdırılabilir ASCII karakter; sunucu boşlukla başlayan kodu kabul etmez. */
const STORE_CODE_PATTERN = /^[\x21-\x7e][\x20-\x7e]{0,79}$/;

/** Kuyrukta tutulabilen olay. */
export type QueuedEvent = PaywallEvent | PurchaseEvent | FlowEvent | CustomerCenterEvent;

/** Satın alma denemesi olayına eklenen paket ve paywall bağlamı. */
export type PurchaseEventContext = Pick<
  PurchaseEventInput,
  'offeringId' | 'packageId' | 'paywallId' | 'paywallVersion' | 'experimentId' | 'variant' | 'placement' | 'locale'
>;

/** Girdi bir satın alma denemesi olayı mı (`purchase_*`, `restore_*`; `purchase_started` değil)? */
export function isPurchaseEventInput(input: unknown): input is PurchaseEventInput {
  return isObject(input) && PURCHASE_EVENT_TYPES.includes(input['type'] as PurchaseEventType);
}

export function isPurchaseEventStore(value: unknown): value is PurchaseEventStore {
  return PURCHASE_EVENT_STORES.includes(value as PurchaseEventStore);
}

/** Ham mağaza kodu olaya yazılabilir biçimdeyse kendisi, değilse `null`. Kod kısaltılmaz: yarım kod yanıltıcıdır. */
export function sanitizeStoreCode(value: string | null | undefined): string | null {
  return typeof value === 'string' && STORE_CODE_PATTERN.test(value) ? value : null;
}

/**
 * Satın alma hatasının bildirilecek sonucu. Deneme başlamadan dönen yerel ön koşul hatası (ör. `purchase_in_progress`)
 * deneme sayılmaz ve `null` döner.
 */
export function purchaseOutcomeOf(error: MonaryoError): 'purchase_cancelled' | 'purchase_pending' | 'purchase_failed' | null {
  if (error.failureReason === 'cancelled' || error.code === 'purchase_cancelled') return 'purchase_cancelled';
  if (error.failureReason === 'pending' || error.code === 'payment_pending') return 'purchase_pending';
  const precondition = ['purchase_in_progress', 'validation_failed', 'configuration_error', 'store_not_available', 'invalid_app_user_id'];
  if (error.failureReason === null && error.status === 0 && precondition.includes(error.code)) return null;
  return 'purchase_failed';
}

/** `*_failed` olayının `errorCode` değeri: mağaza nedeni, yoksa sunucunun hata kodu; Monaryo'ya ulaşılamadıysa `network_error`. */
export function purchaseErrorCodeOf(error: MonaryoError): string {
  if (error.failureReason !== null && ERROR_CODE_PATTERN.test(error.failureReason)) return error.failureReason;
  if (error.code === 'timeout') return 'network_error';
  return error.code !== 'store_error' && ERROR_CODE_PATTERN.test(error.code) ? error.code : 'store_problem';
}

export interface EventStore {
  read(): Promise<string | null>;
  write(value: string): Promise<void>;
}

function invalid(field: string, message: string): never {
  throw new MonaryoError({
    code: 'validation_failed',
    status: 0,
    message: `Monaryo: geçersiz olay (${field}: ${message})`,
    fields: { [field]: message },
  });
}

function optionalText(value: unknown, field: string, maxLength: number): string | undefined {
  if (value === undefined || value === null) return undefined;
  if (typeof value !== 'string' || value.trim() === '' || value.length > maxLength) invalid(field, `1–${maxLength} karakterlik metin olmalı`);
  return value;
}

function isoTime(value: Date | string | undefined, now: number): string {
  if (value === undefined) return new Date(now).toISOString();
  const time = value instanceof Date ? value.getTime() : Date.parse(value);
  if (!Number.isFinite(time)) invalid('occurredAt', 'geçerli bir zaman olmalı');
  return new Date(time).toISOString();
}

/** Girdiyi doğrulayıp gönderilecek olaya çevirir. */
export function createPaywallEvent(input: PaywallEventInput, appUserId: string, now: number = Date.now()): PaywallEvent {
  if (!isObject(input)) invalid('event', 'nesne olmalı');
  if (!EVENT_TYPES.includes(input.type)) invalid('type', `şunlardan biri olmalı: ${EVENT_TYPES.join(', ')}`);
  const offeringId = optionalText(input.offeringId, 'offeringId', 128) ?? invalid('offeringId', 'zorunlu');
  const paywallId = optionalText(input.paywallId, 'paywallId', 128) ?? invalid('paywallId', 'zorunlu');
  const packageId = optionalText(input.packageId, 'packageId', 128);
  if (input.type === 'purchase_started' && packageId === undefined) invalid('packageId', 'purchase_started için zorunlu');

  const occurredAt = isoTime(input.occurredAt, now);

  const event: PaywallEvent = { id: uuidV4(), type: input.type, appUserId, occurredAt, offeringId, paywallId };
  if (input.paywallVersion !== undefined && input.paywallVersion !== null) {
    if (!Number.isInteger(input.paywallVersion)) invalid('paywallVersion', 'tamsayı olmalı');
    event.paywallVersion = input.paywallVersion;
  }
  const experimentId = optionalText(input.experimentId, 'experimentId', 128);
  const variant = optionalText(input.variant, 'variant', 64);
  const locale = optionalText(input.locale, 'locale', 35);
  if (experimentId !== undefined) event.experimentId = experimentId;
  if (variant !== undefined) event.variant = variant;
  if (packageId !== undefined) event.packageId = packageId;
  if (locale !== undefined) event.locale = locale;
  const placement = optionalText(input.placement, 'placement', 128);
  if (placement !== undefined) event.placement = placement;
  if (input.exitOffer === true) event.exitOffer = true;
  const surveyOption: unknown = input.surveyOption ?? undefined;
  if (input.type === 'paywall_survey_response') {
    if (typeof surveyOption !== 'string' || !SURVEY_OPTION.test(surveyOption)) invalid('surveyOption', `${SURVEY_OPTION.source} biçiminde olmalı`);
    event.surveyOption = surveyOption;
  } else if (surveyOption !== undefined) {
    invalid('surveyOption', `yalnız paywall_survey_response için gönderilir`);
  }
  return event;
}

/**
 * Satın alma denemesi olayının girdisini doğrulayıp gönderilecek olaya çevirir (sözleşme 3.6.1). Paywall bağlamı isteğe
 * bağlıdır: satın alma bir paywall'dan başlamamış olabilir.
 */
export function createPurchaseEvent(input: PurchaseEventInput, appUserId: string, now: number = Date.now()): PurchaseEvent {
  if (!isObject(input)) invalid('event', 'nesne olmalı');
  if (!PURCHASE_EVENT_TYPES.includes(input.type)) invalid('type', `şunlardan biri olmalı: ${PURCHASE_EVENT_TYPES.join(', ')}`);
  if (!isPurchaseEventStore(input.store)) invalid('store', `şunlardan biri olmalı: ${PURCHASE_EVENT_STORES.join(', ')}`);
  const restore = input.type === 'restore_completed' || input.type === 'restore_failed';
  const failed = input.type === 'purchase_failed' || input.type === 'restore_failed';

  const productId = optionalText(input.productId, 'productId', MAX_PRODUCT_ID_LENGTH);
  if (restore && productId !== undefined) invalid('productId', `${input.type} için gönderilmez`);
  if (!restore && productId === undefined) invalid('productId', `${input.type} için zorunlu`);

  const errorCode: unknown = input.errorCode ?? undefined;
  if (failed && errorCode === undefined) invalid('errorCode', `${input.type} için zorunlu`);
  if (!failed && errorCode !== undefined) invalid('errorCode', `${input.type} için gönderilmez`);
  if (errorCode !== undefined && (typeof errorCode !== 'string' || !ERROR_CODE_PATTERN.test(errorCode))) {
    invalid('errorCode', `${ERROR_CODE_PATTERN.source} biçiminde olmalı`);
  }
  const storeCode: unknown = input.storeCode ?? undefined;
  if (storeCode !== undefined && (typeof storeCode !== 'string' || !STORE_CODE_PATTERN.test(storeCode))) {
    invalid('storeCode', '1–80 yazdırılabilir ASCII karakter olmalı');
  }

  const event: PurchaseEvent = { id: uuidV4(), type: input.type, appUserId, occurredAt: isoTime(input.occurredAt, now), store: input.store };
  if (productId !== undefined) event.productId = productId;
  if (errorCode !== undefined) event.errorCode = errorCode as string;
  if (storeCode !== undefined) event.storeCode = storeCode as string;
  const offeringId = optionalText(input.offeringId, 'offeringId', 128);
  const packageId = optionalText(input.packageId, 'packageId', 128);
  const paywallId = optionalText(input.paywallId, 'paywallId', 128);
  if (offeringId !== undefined) event.offeringId = offeringId;
  if (packageId !== undefined) event.packageId = packageId;
  if (paywallId !== undefined) event.paywallId = paywallId;
  if (input.paywallVersion !== undefined && input.paywallVersion !== null) {
    if (!Number.isInteger(input.paywallVersion)) invalid('paywallVersion', 'tamsayı olmalı');
    event.paywallVersion = input.paywallVersion;
  }
  const experimentId = optionalText(input.experimentId, 'experimentId', 128);
  const variant = optionalText(input.variant, 'variant', 64);
  const placement = optionalText(input.placement, 'placement', 128);
  const locale = optionalText(input.locale, 'locale', 35);
  if (experimentId !== undefined) event.experimentId = experimentId;
  if (variant !== undefined) event.variant = variant;
  if (placement !== undefined) event.placement = placement;
  if (locale !== undefined) event.locale = locale;
  return event;
}

/** Akış olayı girdisini doğrulayıp gönderilecek olaya çevirir (sözleşme 3.13.2). */
export function createFlowEvent(input: FlowEventInput, appUserId: string, now: number = Date.now()): FlowEvent {
  if (!isObject(input)) invalid('event', 'nesne olmalı');
  if (!FLOW_EVENT_TYPES.includes(input.type)) invalid('type', `şunlardan biri olmalı: ${FLOW_EVENT_TYPES.join(', ')}`);
  const flowId = optionalText(input.flowId, 'flowId', 63) ?? invalid('flowId', 'zorunlu');
  const sessionId = optionalText(input.sessionId, 'sessionId', 36) ?? invalid('sessionId', 'zorunlu');
  if (!Number.isInteger(input.flowVersion) || input.flowVersion < 1) invalid('flowVersion', 'pozitif tamsayı olmalı');
  if (!Number.isInteger(input.sequence) || input.sequence < 0) invalid('sequence', '0 ya da pozitif tamsayı olmalı');
  const event: FlowEvent = {
    id: uuidV4(),
    type: input.type,
    appUserId,
    occurredAt: isoTime(input.occurredAt, now),
    flowId,
    flowVersion: input.flowVersion,
    sessionId,
    sequence: input.sequence,
  };
  if (input.type !== 'flow_viewed') event.screenId = optionalText(input.screenId, 'screenId', 40) ?? invalid('screenId', 'zorunlu');
  if (input.type === 'flow_answer') {
    event.questionId = optionalText(input.questionId, 'questionId', 40) ?? invalid('questionId', 'zorunlu');
    const optionIds: unknown = input.optionIds;
    if (!Array.isArray(optionIds) || optionIds.length > MAX_FLOW_OPTIONS || optionIds.some((id) => typeof id !== 'string')) {
      invalid('optionIds', `en çok ${MAX_FLOW_OPTIONS} kimlikli bir dizi olmalı`);
    }
    event.optionIds = [...(optionIds as string[])];
  }
  const locale = optionalText(input.locale, 'locale', 35);
  if (locale !== undefined) event.locale = locale;
  return event;
}

/** Customer Center olayının girdisini doğrulayıp gönderilecek olaya çevirir (sözleşme 3.14.3). */
export function createCustomerCenterEvent(input: CustomerCenterEventInput, appUserId: string, now: number = Date.now()): CustomerCenterEvent {
  if (!isObject(input)) invalid('event', 'nesne olmalı');
  if (!CENTER_EVENT_TYPES.includes(input.type)) invalid('type', `şunlardan biri olmalı: ${CENTER_EVENT_TYPES.join(', ')}`);
  if (!isPurchaseEventStore(input.store)) invalid('store', `şunlardan biri olmalı: ${PURCHASE_EVENT_STORES.join(', ')}`);
  const event: CustomerCenterEvent = {
    id: uuidV4(),
    type: input.type,
    appUserId,
    occurredAt: isoTime(input.occurredAt, now),
    sessionId: optionalText(input.sessionId, 'sessionId', 36) ?? invalid('sessionId', 'zorunlu'),
    store: input.store,
    productId: optionalText(input.productId, 'productId', MAX_PRODUCT_ID_LENGTH) ?? invalid('productId', 'zorunlu'),
  };
  const answered = input.type.endsWith('_survey_answered');
  const offered = input.type.includes('_offer_');
  const reasonId = optionalText(input.reasonId, 'reasonId', 64);
  if (answered && reasonId === undefined) invalid('reasonId', `${input.type} için zorunlu`);
  if (reasonId !== undefined) event.reasonId = reasonId;
  // 500 kod noktası en çok 1000 UTF-16 birimidir.
  const comment = optionalText(input.comment, 'comment', 1000);
  if (comment !== undefined) {
    if (!answered || [...comment].length > 500) invalid('comment', 'yalnız anket yanıtında, en çok 500 karakter olmalı');
    event.comment = comment;
  }
  const offerId = optionalText(input.offerId, 'offerId', 64);
  if (offered !== (offerId !== undefined)) invalid('offerId', offered ? `${input.type} için zorunlu` : `${input.type} için gönderilmez`);
  if (offerId !== undefined) event.offerId = offerId;
  const locale = optionalText(input.locale, 'locale', 35);
  if (locale !== undefined) event.locale = locale;
  return event;
}

function isStoredEvent(value: unknown): value is QueuedEvent {
  return (
    isObject(value) &&
    typeof value['id'] === 'string' &&
    typeof value['type'] === 'string' &&
    typeof value['appUserId'] === 'string' &&
    typeof value['occurredAt'] === 'string' &&
    ((typeof value['offeringId'] === 'string' && typeof value['paywallId'] === 'string') ||
      (PURCHASE_EVENT_TYPES.includes(value['type'] as PurchaseEventType) && isPurchaseEventStore(value['store'])) ||
      (CENTER_EVENT_TYPES.includes(value['type'] as CustomerCenterEventType) && typeof value['sessionId'] === 'string') ||
      (typeof value['flowId'] === 'string' && typeof value['sessionId'] === 'string' && typeof value['sequence'] === 'number'))
  );
}

/**
 * Olay kuyruğu. Olaylar önce depolamaya yazılır, sonra 50'şerlik gruplar halinde gönderilir:
 * başarıda silinir, kalıcı 4xx (429 hariç) yanıtında düşürülür, geçici hatada aynı `id` ile sonra yeniden denenir.
 * Bütün kuyruk işlemleri sıralı yürür; aynı anda iki gönderim aynı olayları göndermez.
 */
export class PaywallEventQueue {
  private chain: Promise<unknown> = Promise.resolve();

  constructor(
    private readonly http: HttpClient,
    private readonly store: EventStore,
  ) {}

  /** Olayı kuyruğa ekler; kuyruk 100'ü aşarsa en eski olaylar atılır. */
  enqueue(event: QueuedEvent): Promise<void> {
    return this.serial(async () => {
      const queue = await this.load();
      queue.push(event);
      await this.save(queue.slice(-MAX_QUEUED_PAYWALL_EVENTS));
    });
  }

  /** Kuyruktaki olay sayısı. */
  size(): Promise<number> {
    return this.serial(async () => (await this.load()).length);
  }

  /** Kuyruğu gönderir. Hata fırlatmaz; sonucu sayılarla döndürür. */
  flush(): Promise<FlushPaywallEventsResult> {
    return this.serial(async () => {
      const result: FlushPaywallEventsResult = { sent: 0, dropped: 0, pending: 0 };
      let queue = await this.load();
      const cutoff = Date.now() - MAX_EVENT_AGE_MS;
      const fresh = queue.filter((event) => {
        const time = Date.parse(event.occurredAt);
        return Number.isFinite(time) && time >= cutoff;
      });
      if (fresh.length !== queue.length) {
        result.dropped += queue.length - fresh.length;
        queue = fresh;
        await this.save(queue);
      }
      while (queue.length > 0) {
        const batch = queue.slice(0, MAX_EVENTS_PER_REQUEST);
        try {
          await this.http.request('POST', '/sdk/v1/events', { body: { events: batch } });
          result.sent += batch.length;
        } catch (error) {
          const permanent = isMonaryoError(error) && error.status >= 400 && error.status < 500 && error.status !== 429;
          if (!permanent) break;
          result.dropped += batch.length;
          log.error('Monaryo: olaylar sunucu tarafından reddedildi ve düşürüldü', error);
        }
        const done = new Set(batch.map((event) => event.id));
        queue = queue.filter((event) => !done.has(event.id));
        await this.save(queue);
      }
      result.pending = queue.length;
      return result;
    });
  }

  private serial<T>(task: () => Promise<T>): Promise<T> {
    const run = this.chain.then(task, task);
    this.chain = run.catch(() => undefined);
    return run;
  }

  private async load(): Promise<QueuedEvent[]> {
    const raw = await this.store.read();
    if (raw === null) return [];
    try {
      const parsed: unknown = JSON.parse(raw);
      return Array.isArray(parsed) ? parsed.filter(isStoredEvent) : [];
    } catch {
      return [];
    }
  }

  private save(queue: QueuedEvent[]): Promise<void> {
    return this.store.write(JSON.stringify(queue));
  }
}
