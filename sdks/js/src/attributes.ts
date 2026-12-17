import { MonaryoError } from './errors.js';
import { ParseError, isObject } from './parse.js';
import type { SetAttributesResult, SubscriberAttributes } from './types.js';

/** Sözleşme bölüm 3.5'teki rezerve öznitelik anahtarları. */
export const RESERVED_ATTRIBUTE_KEYS = [
  '$email',
  '$displayName',
  '$phoneNumber',
  '$apnsTokens',
  '$fcmTokens',
  '$idfa',
  '$idfv',
  '$gpsAdId',
  '$attConsentStatus',
  '$refundDataConsent',
] as const;

export type ReservedAttributeKey = (typeof RESERVED_ATTRIBUTE_KEYS)[number];

/** Özel (rezerve olmayan) anahtar deseni. */
export const CUSTOM_ATTRIBUTE_KEY_PATTERN = /^[A-Za-z][A-Za-z0-9_.-]{0,39}$/;
/** Bir öznitelik değerinin en çok karakter (Unicode kod noktası) sayısı. */
export const MAX_ATTRIBUTE_VALUE_LENGTH = 500;
/** Tek çağrıda gönderilebilecek en çok anahtar sayısı (abone başına üst sınır da budur). */
export const MAX_ATTRIBUTES_PER_REQUEST = 50;

const RESERVED = new Set<string>(RESERVED_ATTRIBUTE_KEYS);

/** Karakter sayısı UTF-16 birimi değil kod noktası olarak sayılır; böylece emoji gibi karakterler tek sayılır. */
function codePointLength(value: string): number {
  let count = 0;
  for (const _ of value) count++;
  return count;
}

function invalid(fields: Record<string, string>, message: string): MonaryoError {
  return new MonaryoError({ code: 'validation_failed', status: 0, message: `Monaryo: ${message}`, fields });
}

/**
 * Öznitelikleri istemci tarafında doğrular ve gönderilecek gövdeyi üretir.
 * `$ip` dahil rezerve olmayan `$` anahtarları reddedilir; SDK `$ip` göndermez (sözleşme bölüm 7).
 *
 * @throws {MonaryoError} `validation_failed` (status 0); `fields` hatalı anahtarları içerir.
 */
export function validateAttributes(attributes: unknown): SubscriberAttributes {
  if (!isObject(attributes)) {
    throw invalid({ attributes: 'object' }, 'öznitelikler anahtar-değer nesnesi olmalı');
  }
  const entries = Object.entries(attributes);
  if (entries.length === 0) {
    throw invalid({ attributes: 'required' }, 'en az bir öznitelik gerekli');
  }
  if (entries.length > MAX_ATTRIBUTES_PER_REQUEST) {
    throw invalid({ attributes: 'too_many' }, `tek çağrıda en çok ${MAX_ATTRIBUTES_PER_REQUEST} öznitelik gönderilebilir`);
  }
  const fields: Record<string, string> = {};
  const result: SubscriberAttributes = {};
  for (const [key, value] of entries) {
    if (key.startsWith('$')) {
      if (!RESERVED.has(key)) fields[key] = 'unknown_reserved_key';
    } else if (!CUSTOM_ATTRIBUTE_KEY_PATTERN.test(key)) {
      fields[key] = 'invalid_key';
    }
    if (value === null) {
      result[key] = null;
    } else if (typeof value !== 'string') {
      fields[key] ??= 'invalid_value';
    } else if (codePointLength(value) > MAX_ATTRIBUTE_VALUE_LENGTH) {
      fields[key] ??= 'too_long';
    } else {
      result[key] = value;
    }
  }
  const invalidKeys = Object.keys(fields);
  if (invalidKeys.length > 0) {
    throw invalid(fields, `geçersiz öznitelik: ${invalidKeys.join(', ')}`);
  }
  return result;
}

/** `{ updated, deleted, ignored }` yanıtını çözer. */
export function parseSetAttributesResponse(body: unknown): SetAttributesResult {
  if (!isObject(body)) throw new ParseError('yanıt bir nesne olmalı');
  const updated = body['updated'];
  const deleted = body['deleted'];
  if (typeof updated !== 'number' || !Number.isInteger(updated)) throw new ParseError('updated tamsayı olmalı');
  if (typeof deleted !== 'number' || !Number.isInteger(deleted)) throw new ParseError('deleted tamsayı olmalı');
  const rawIgnored = body['ignored'] ?? [];
  if (!Array.isArray(rawIgnored) || rawIgnored.some((item) => typeof item !== 'string')) {
    throw new ParseError('ignored metin dizisi olmalı');
  }
  return { updated, deleted, ignored: rawIgnored as string[] };
}

/** Öznitelik ucunun yolu; kimlik yüzde-kodlanır. */
export function attributesPath(appUserId: string): string {
  return `/sdk/v1/subscribers/${encodeURIComponent(appUserId)}/attributes`;
}
