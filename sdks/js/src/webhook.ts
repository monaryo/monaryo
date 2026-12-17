import { createHmac, timingSafeEqual } from 'node:crypto';
import { MonaryoWebhookError } from './errors.js';
import { ParseError, isObject, parseEntitlements, reqSafeInteger } from './parse.js';
import type {
  Environment,
  Store,
  SubscriberUpdatedData,
  WalletEventData,
  WalletEventType,
  WebhookEvent,
  WebhookCommitment,
  WebhookPriceChange,
  WebhookReason,
  WebhookTransaction,
} from './types.js';

export const DEFAULT_WEBHOOK_TOLERANCE_SECONDS = 300;

export const WEBHOOK_HEADERS = {
  eventId: 'monaryo-event-id',
  timestamp: 'monaryo-timestamp',
  signature: 'monaryo-signature',
} as const;

/** Fetch `Headers` nesnesi ya da Node `IncomingHttpHeaders` benzeri düz nesne. */
export type WebhookHeaders =
  | { get(name: string): string | null }
  | Record<string, string | string[] | undefined>;

export interface VerifyWebhookOptions {
  /** Kabul edilen saat farkı (saniye); varsayılan 300. */
  toleranceSeconds?: number;
}

function readHeader(headers: WebhookHeaders, name: string): string | null {
  if (typeof (headers as { get?: unknown }).get === 'function') {
    return (headers as { get(name: string): string | null }).get(name);
  }
  for (const [key, value] of Object.entries(headers as Record<string, string | string[] | undefined>)) {
    if (key.toLowerCase() !== name) continue;
    if (value === undefined) return null;
    return Array.isArray(value) ? value.join(',') : value;
  }
  return null;
}

function requireHeader(headers: WebhookHeaders, name: string): string {
  const value = readHeader(headers, name)?.trim();
  if (!value) throw new MonaryoWebhookError('missing_header', `Monaryo webhook: ${name} başlığı eksik`);
  return value;
}

/** `v1=<hex>` imzalarını çıkarır; anahtar döndürme sırasında birden çok imza gelebilir. */
function parseSignatures(header: string): Buffer[] {
  const signatures: Buffer[] = [];
  for (const part of header.split(/[\s,]+/)) {
    if (!part.startsWith('v1=')) continue;
    const hex = part.slice(3);
    if (/^[0-9a-fA-F]{64}$/.test(hex)) signatures.push(Buffer.from(hex, 'hex'));
  }
  return signatures;
}

const ENVIRONMENTS: readonly string[] = ['sandbox', 'production'];

function requireString(obj: Record<string, unknown>, key: string, path: string): string {
  const value = obj[key];
  if (typeof value !== 'string') throw new ParseError(`${path}.${key} metin olmalı`);
  return value;
}

function optionalString(obj: Record<string, unknown>, key: string, path: string): string | null {
  const value = obj[key];
  if (value === undefined || value === null) return null;
  if (typeof value !== 'string') throw new ParseError(`${path}.${key} metin ya da null olmalı`);
  return value;
}

function parseStringArray(obj: Record<string, unknown>, key: string, path: string): string[] {
  const value = obj[key];
  if (!Array.isArray(value) || value.some((item) => typeof item !== 'string')) {
    throw new ParseError(`${path}.${key} metin dizisi olmalı`);
  }
  return value as string[];
}

function parseAttributes(value: unknown, path: string): Record<string, string> {
  if (!isObject(value)) throw new ParseError(`${path} bir nesne olmalı`);
  const attributes: Record<string, string> = {};
  for (const [key, item] of Object.entries(value)) {
    if (typeof item !== 'string') throw new ParseError(`${path}.${key} metin olmalı`);
    attributes[key] = item;
  }
  return attributes;
}

const TRANSACTION_TEXT_FIELDS = [
  'transactionId',
  'productId',
  'store',
  'productType',
  'periodType',
  'purchasedAt',
  'expiresAt',
  'currency',
  'country',
  'offerId',
  'offerType',
  'basePlanId',
  'cancelReason',
  'cancelSurveyReason',
  'nextProductId',
  'pausedUntil',
  'offerPeriod',
  'refundReason',
  'refundSource',
  'purchaseType',
] as const;
const COMMITMENT_NUMBER_FIELDS = ['paymentNumber', 'totalPayments', 'remainingPayments', 'totalPriceMicros'] as const;
const PRICE_CHANGE_TEXT_FIELDS = ['status', 'currency', 'effectiveAt'] as const;

function copyTexts<K extends string>(source: Record<string, unknown>, fields: readonly K[], target: Partial<Record<K, string>>): void {
  for (const field of fields) {
    const value = source[field];
    if (typeof value === 'string') target[field] = value;
  }
}

/**
 * `data.transaction` özetini çözer. Bütün alanlar isteğe bağlıdır ve sunucu yeni alan ya da değer ekleyebilir; bu yüzden
 * tanınmayan alan ve beklenmeyen tipteki değer olayı reddettirmez, yalnız sonuca alınmaz.
 */
function parseTransaction(value: unknown): WebhookTransaction | undefined {
  if (!isObject(value)) return undefined;
  const transaction: WebhookTransaction = {};
  copyTexts(value, TRANSACTION_TEXT_FIELDS, transaction);
  if (Number.isSafeInteger(value['priceMicros'])) transaction.priceMicros = value['priceMicros'] as number;
  if (typeof value['recoveredFromBillingIssue'] === 'boolean') transaction.recoveredFromBillingIssue = value['recoveredFromBillingIssue'];
  const change = value['priceChange'];
  if (isObject(change)) {
    const priceChange: WebhookPriceChange = {};
    copyTexts(change, PRICE_CHANGE_TEXT_FIELDS, priceChange);
    if (Number.isSafeInteger(change['priceMicros'])) priceChange.priceMicros = change['priceMicros'] as number;
    transaction.priceChange = priceChange;
  }
  if (Number.isSafeInteger(value['refundedMicros'])) transaction.refundedMicros = value['refundedMicros'] as number;
  if (Number.isFinite(value['refundPercentage'])) transaction.refundPercentage = value['refundPercentage'] as number;
  if (typeof value['cancellationScheduled'] === 'boolean') transaction.cancellationScheduled = value['cancellationScheduled'];
  const commitment = value['commitment'];
  if (isObject(commitment)) {
    const parsed: WebhookCommitment = {};
    copyTexts(commitment, ['plan', 'endsAt', 'currency'], parsed);
    for (const field of COMMITMENT_NUMBER_FIELDS) {
      if (Number.isSafeInteger(commitment[field])) parsed[field] = commitment[field] as number;
    }
    transaction.commitment = parsed;
  }
  const addOns = value['addOnProductIds'];
  if (Array.isArray(addOns)) transaction.addOnProductIds = addOns.filter((id): id is string => typeof id === 'string');
  return transaction;
}

/** Bütün `subscriber.*` türlerinde ortak olan veri gövdesini çözer; isteğe bağlı alanlar yalnız gövdede varsa eklenir. */
function parseSubscriberData(data: Record<string, unknown>): SubscriberUpdatedData {
  const path = 'event.data';
  const result: SubscriberUpdatedData = {
    appUserId: requireString(data, 'appUserId', path),
    reason: requireString(data, 'reason', path) as WebhookReason,
    store: optionalString(data, 'store', path) as Store | null,
    productId: optionalString(data, 'productId', path),
    entitlements: parseEntitlements(data['entitlements'], `${path}.entitlements`),
  };
  if (data['attributes'] !== undefined && data['attributes'] !== null) {
    result.attributes = parseAttributes(data['attributes'], `${path}.attributes`);
  }
  if (data['transferredFrom'] !== undefined && data['transferredFrom'] !== null) {
    result.transferredFrom = parseStringArray(data, 'transferredFrom', path);
  }
  if (data['transferredTo'] !== undefined && data['transferredTo'] !== null) {
    result.transferredTo = parseStringArray(data, 'transferredTo', path);
  }
  if ('entitlementId' in data) result.entitlementId = optionalString(data, 'entitlementId', path);
  if ('expiresAt' in data) result.expiresAt = optionalString(data, 'expiresAt', path);
  const transaction = parseTransaction(data['transaction']);
  if (transaction !== undefined) result.transaction = transaction;
  return result;
}

const SUBSCRIBER_EVENT_PREFIX = 'subscriber.';
const WALLET_EVENT_TYPES: readonly string[] = ['wallet.credited', 'wallet.debited', 'wallet.refunded'] satisfies WalletEventType[];

function parseWalletData(data: Record<string, unknown>): WalletEventData {
  const path = 'event.data';
  const result: WalletEventData = {
    appUserId: requireString(data, 'appUserId', path),
    currency: requireString(data, 'currency', path),
    amount: reqSafeInteger(data, 'amount', path),
    reason: requireString(data, 'reason', path),
    balance: reqSafeInteger(data, 'balance', path),
    source: requireString(data, 'source', path),
    transactionId: optionalString(data, 'transactionId', path),
    reference: optionalString(data, 'reference', path),
    store: optionalString(data, 'store', path) as Store | null,
    storeTransactionId: optionalString(data, 'storeTransactionId', path),
  };
  if (data['shortfall'] !== undefined && data['shortfall'] !== null) result.shortfall = reqSafeInteger(data, 'shortfall', path);
  return result;
}

function parseEvent(payload: unknown): WebhookEvent {
  if (!isObject(payload)) throw new ParseError('gövde bir nesne olmalı');
  const base = {
    id: requireString(payload, 'id', 'event'),
    createdAt: requireString(payload, 'createdAt', 'event'),
    appId: requireString(payload, 'appId', 'event'),
    environment: requireString(payload, 'environment', 'event') as Environment,
  };
  if (!ENVIRONMENTS.includes(base.environment)) throw new ParseError(`event.environment bilinmiyor: ${base.environment}`);
  const type = requireString(payload, 'type', 'event');
  const data = payload['data'] ?? {};
  if (!isObject(data)) throw new ParseError('event.data bir nesne olmalı');

  if (type === 'test') return { ...base, type, data };
  // Bilinmeyen `subscriber.*` türleri de reddedilmez; gövde biçimi aynı olduğundan ileriye uyum için aynı şekilde çözülür.
  if (type.startsWith(SUBSCRIBER_EVENT_PREFIX) && type.length > SUBSCRIBER_EVENT_PREFIX.length) {
    return { ...base, type: type as `subscriber.${string}`, data: parseSubscriberData(data) };
  }
  if (WALLET_EVENT_TYPES.includes(type)) return { ...base, type: type as WalletEventType, data: parseWalletData(data) };
  if (type === '') throw new ParseError('event.type boş olamaz');
  // Sunucu yeni olay aileleri ekleyebilir; imzası doğrulanmış olay reddedilmez, verisi ham olarak verilir.
  return { ...base, type: 'unknown', rawType: type, data };
}

/**
 * Monaryo webhook isteğini doğrular ve tiplenmiş olayı döndürür (sözleşme bölüm 5 ve 5.1).
 *
 * İmza: `v1=hex(HMAC-SHA256(secret, timestamp + "." + gövde))`. Gövde, çerçevenin
 * JSON ayrıştırıcısından önceki **ham** haliyle verilmelidir.
 *
 * @throws {MonaryoWebhookError} Gizli anahtar, başlıklar, imza, zaman damgası ya da gövde geçersizse.
 */
export function verifyWebhook(
  rawBody: string | Buffer | Uint8Array,
  headers: WebhookHeaders,
  secret: string,
  options: VerifyWebhookOptions = {},
): WebhookEvent {
  if (typeof secret !== 'string' || !secret.startsWith('whsec_')) {
    throw new MonaryoWebhookError('invalid_secret', 'Monaryo webhook: gizli anahtar "whsec_" ile başlamalı');
  }
  const toleranceSeconds = options.toleranceSeconds ?? DEFAULT_WEBHOOK_TOLERANCE_SECONDS;
  if (!Number.isFinite(toleranceSeconds) || toleranceSeconds < 0) {
    throw new RangeError('Monaryo webhook: toleranceSeconds sıfır ya da pozitif bir sayı olmalı');
  }
  if (typeof rawBody !== 'string' && !(rawBody instanceof Uint8Array)) {
    throw new MonaryoWebhookError('invalid_payload', 'Monaryo webhook: gövde ham metin ya da Buffer olmalı (ayrıştırılmış nesne değil)');
  }

  const timestampHeader = requireHeader(headers, WEBHOOK_HEADERS.timestamp);
  const signatureHeader = requireHeader(headers, WEBHOOK_HEADERS.signature);
  if (!/^\d{1,15}$/.test(timestampHeader)) {
    throw new MonaryoWebhookError('invalid_header', 'Monaryo webhook: Monaryo-Timestamp unix saniye olmalı');
  }
  const signatures = parseSignatures(signatureHeader);
  if (signatures.length === 0) {
    throw new MonaryoWebhookError('invalid_header', 'Monaryo webhook: Monaryo-Signature içinde v1 imzası yok');
  }

  const body = typeof rawBody === 'string' ? Buffer.from(rawBody, 'utf8') : Buffer.from(rawBody.buffer, rawBody.byteOffset, rawBody.byteLength);
  const expected = createHmac('sha256', secret).update(`${timestampHeader}.`, 'utf8').update(body).digest();

  // Erken çıkış yapılmaz; her aday imza sabit zamanlı karşılaştırılır.
  let matched = false;
  for (const signature of signatures) {
    if (signature.length === expected.length && timingSafeEqual(signature, expected)) matched = true;
  }
  if (!matched) throw new MonaryoWebhookError('invalid_signature', 'Monaryo webhook: imza doğrulanamadı');

  const nowSeconds = Math.floor(Date.now() / 1000);
  if (Math.abs(nowSeconds - Number(timestampHeader)) > toleranceSeconds) {
    throw new MonaryoWebhookError('timestamp_out_of_tolerance', `Monaryo webhook: zaman damgası ±${toleranceSeconds} sn dışında`);
  }

  let payload: unknown;
  try {
    payload = JSON.parse(body.toString('utf8'));
  } catch (cause) {
    throw new MonaryoWebhookError('invalid_payload', 'Monaryo webhook: gövde geçerli JSON değil', { cause });
  }
  try {
    return parseEvent(payload);
  } catch (cause) {
    const reason = cause instanceof Error ? cause.message : String(cause);
    throw new MonaryoWebhookError('invalid_payload', `Monaryo webhook: beklenmeyen olay şekli (${reason})`, { cause });
  }
}
