import type { NativeOfferReference } from './definitions';
import { MonaryoError, MonaryoErrorCode } from './errors';
import type { AndroidStore, LogLevel, PurchaseIntentListener, SubscriberAttributes, SubscriptionReplacementMode } from './types';

/** Sözleşme bölüm 3.5'teki, istemcinin gönderebileceği rezerve öznitelik anahtarları. `$ip` bilinçli olarak yoktur. */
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

const RESERVED = new Set<string>(RESERVED_ATTRIBUTE_KEYS);
const CUSTOM_ATTRIBUTE_KEY_PATTERN = /^[A-Za-z][A-Za-z0-9_.-]{0,39}$/;
const MAX_ATTRIBUTE_VALUE_LENGTH = 500;
const MAX_ATTRIBUTES_PER_REQUEST = 50;
const APP_USER_ID_PATTERN = /^[A-Za-z0-9._:@-]{1,128}$/;
const ANONYMOUS_PREFIX = '$anon:';

function configurationError(code: MonaryoErrorCode, message: string): MonaryoError {
  return new MonaryoError({ code, message: `Monaryo: ${message}` });
}

/**
 * Herkese açık anahtarı doğrular. Gizli anahtar (`msk_`) mobil uygulamaya gömülmemelidir;
 * yerel katmana hiç iletilmeden reddedilir.
 */
export function validateApiKey(apiKey: unknown): string {
  if (typeof apiKey !== 'string' || apiKey.trim().length === 0) {
    throw configurationError(MonaryoErrorCode.ConfigurationError, 'apiKey zorunludur.');
  }
  if (apiKey.trim().startsWith('msk_')) {
    throw configurationError(
      MonaryoErrorCode.SecretKeyNotAllowed,
      'gizli anahtar (msk_) mobil uygulamada kullanılamaz; herkese açık anahtar (mpk_) kullanın.',
    );
  }
  if (apiKey !== apiKey.trim() || !apiKey.startsWith('mpk_') || apiKey.length <= 'mpk_'.length) {
    throw configurationError(MonaryoErrorCode.InvalidApiKey, "geçersiz API anahtarı; 'mpk_' ile başlayan herkese açık anahtar bekleniyor.");
  }
  return apiKey;
}

/** Temel adresi doğrular; yalnız http(s) kabul edilir. Sondaki `/` kaldırılır. */
export function validateBaseUrl(baseUrl: unknown): string | null {
  if (baseUrl === undefined || baseUrl === null) return null;
  if (typeof baseUrl !== 'string' || !/^https?:\/\/[^\s/]+/i.test(baseUrl.trim())) {
    throw configurationError(MonaryoErrorCode.ConfigurationError, 'baseUrl http:// ya da https:// ile başlayan geçerli bir adres olmalıdır.');
  }
  return baseUrl.trim().replace(/\/+$/, '');
}

/**
 * `appUserId` biçimini doğrular (sözleşme bölüm 2: 1–128 karakter, `[A-Za-z0-9._:@-]`).
 * `$anon:` önekli kimlikler SDK'ya aittir; geliştirici tarafından verilemez.
 */
export function validateAppUserId(appUserId: unknown): string {
  if (typeof appUserId !== 'string' || !APP_USER_ID_PATTERN.test(appUserId)) {
    if (typeof appUserId === 'string' && appUserId.startsWith(ANONYMOUS_PREFIX)) {
      throw configurationError(MonaryoErrorCode.InvalidAppUserId, "'$anon:' önekli kimlikler SDK tarafından üretilir; logIn/configure ile verilemez.");
    }
    throw configurationError(MonaryoErrorCode.InvalidAppUserId, 'appUserId 1–128 karakter olmalı ve yalnız [A-Za-z0-9._:@-] içermelidir.');
  }
  return appUserId;
}

/** Ürün kimliği listesini doğrular (Android tüketilebilir ürünleri). */
export function validateProductIds(ids: unknown): string[] {
  if (ids === undefined || ids === null) return [];
  if (!Array.isArray(ids) || ids.some((id) => typeof id !== 'string' || id.trim().length === 0)) {
    throw configurationError(MonaryoErrorCode.ConfigurationError, 'android.consumableProductIds boş olmayan metinlerden oluşan bir dizi olmalıdır.');
  }
  return [...new Set(ids as string[])];
}

/** Karakter sayısı UTF-16 birimi değil kod noktası olarak sayılır (sunucu ve diğer SDK'larla aynı). */
function codePointLength(value: string): number {
  return Array.from(value).length;
}

/**
 * Öznitelikleri istemci tarafında doğrular (sözleşme bölüm 3.5 / 7). Yerel SDK'lar da aynı kuralları
 * uygular; burada erken doğrulama, hatanın köprüye gitmeden ve tek tip `fields` ile dönmesini sağlar.
 *
 * @throws {MonaryoError} `validation_failed`; `fields` hatalı anahtarları içerir.
 */
export function validateAttributes(attributes: unknown): SubscriberAttributes {
  const invalid = (fields: Record<string, string>, message: string) =>
    new MonaryoError({ code: MonaryoErrorCode.ValidationFailed, message: `Monaryo: ${message}`, fields });

  if (typeof attributes !== 'object' || attributes === null || Array.isArray(attributes)) {
    throw invalid({ attributes: 'object' }, 'öznitelikler anahtar-değer nesnesi olmalı.');
  }
  const entries = Object.entries(attributes);
  if (entries.length === 0) throw invalid({ attributes: 'required' }, 'en az bir öznitelik gerekli.');
  if (entries.length > MAX_ATTRIBUTES_PER_REQUEST) {
    throw invalid({ attributes: 'too_many' }, `tek çağrıda en çok ${MAX_ATTRIBUTES_PER_REQUEST} öznitelik gönderilebilir.`);
  }
  const fields: Record<string, string> = {};
  const result: Record<string, string | null> = {};
  for (const [key, value] of entries) {
    if (key.startsWith('$')) {
      if (!RESERVED.has(key)) fields[key] = 'unknown_reserved_key';
    } else if (!CUSTOM_ATTRIBUTE_KEY_PATTERN.test(key)) {
      fields[key] = 'invalid_key';
    }
    if (value === null || value === undefined) {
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
  if (invalidKeys.length > 0) throw invalid(fields, `geçersiz öznitelik: ${invalidKeys.join(', ')}`);
  return result;
}

const VERIFICATION_MODES: ReadonlySet<string> = new Set(['disabled', 'informational', 'enforced']);
/** 32 baytlık anahtarın standart base64 biçimi: 43 karakter + tek `=`; son karakterin alt 2 biti sıfırdır. */
const ED25519_PUBLIC_KEY_PATTERN = /^[A-Za-z0-9+/]{42}[AEIMQUYcgkosw048]=$/;

/** İmza doğrulama kipini doğrular; verilmezse `informational`. */
export function validateEntitlementVerification(mode: unknown): 'disabled' | 'informational' | 'enforced' {
  if (mode === undefined || mode === null) return 'informational';
  if (typeof mode !== 'string' || !VERIFICATION_MODES.has(mode)) {
    throw configurationError(MonaryoErrorCode.ConfigurationError, "entitlementVerification 'disabled', 'informational' ya da 'enforced' olmalıdır.");
  }
  return mode as 'disabled' | 'informational' | 'enforced';
}

/** Gömülü Ed25519 açık anahtarlarını doğrular (standart base64, 32 bayt). */
export function validateSigningPublicKeys(keys: unknown): string[] {
  if (keys === undefined || keys === null) return [];
  if (!Array.isArray(keys) || keys.some((key) => typeof key !== 'string' || !ED25519_PUBLIC_KEY_PATTERN.test(key.trim()))) {
    throw configurationError(
      MonaryoErrorCode.ConfigurationError,
      'signingPublicKeys standart base64 ile yazılmış 32 baytlık Ed25519 açık anahtarlarından oluşmalıdır.',
    );
  }
  return [...new Set((keys as string[]).map((key) => key.trim()))];
}

/** `true`/`false` dışındaki değerleri reddeder; verilmezse `false`. */
export function validateFlag(value: unknown, name: string): boolean {
  if (value === undefined || value === null) return false;
  if (typeof value !== 'boolean') throw configurationError(MonaryoErrorCode.ConfigurationError, `${name} true ya da false olmalıdır.`);
  return value;
}

/** İsteğe bağlı metin seçeneğini doğrular; boş metin `null` sayılır. */
export function validateOptionalText(value: unknown, name: string): string | null {
  if (value === undefined || value === null) return null;
  if (typeof value !== 'string') {
    throw new MonaryoError({ code: MonaryoErrorCode.ValidationFailed, message: `Monaryo: ${name} metin olmalıdır.`, fields: { [name]: 'invalid_value' } });
  }
  const trimmed = value.trim();
  return trimmed.length > 0 ? trimmed : null;
}

/** `getOffers()` sonucundaki teklifin köprüye giden kimliğini çıkarır. */
export function offerReference(offer: unknown): NativeOfferReference {
  const raw = (typeof offer === 'object' && offer !== null ? offer : {}) as Record<string, unknown>;
  const text = (key: string) => (typeof raw[key] === 'string' && (raw[key] as string).length > 0 ? (raw[key] as string) : null);
  const store = text('store');
  const kind = text('kind');
  const productId = text('productId');
  const offerIdentifier = text('offerIdentifier');
  if (!store || !kind || !productId || !offerIdentifier) {
    throw new MonaryoError({
      code: MonaryoErrorCode.ValidationFailed,
      message: 'Monaryo: teklif getOffers() sonucundan gelmelidir (store, kind, productId, offerIdentifier).',
      fields: { offer: 'invalid_value' },
    });
  }
  return { store, kind, productId, offerIdentifier };
}

const MAX_WALLET_AMOUNT = 1_000_000_000;
const MAX_WALLET_PAGE_SIZE = 200;
// Başlık değeri olarak taşınabilen ve sunucunun kabul ettiği anahtar: 1–200 yazdırılabilir ASCII, uçlarda boşluk yok.
const IDEMPOTENCY_KEY_PATTERN = /^[\x21-\x7E](?:[\x20-\x7E]{0,198}[\x21-\x7E])?$/;

function rejectInvalidWalletRequest(fields: Record<string, string>): void {
  const names = Object.keys(fields);
  if (names.length === 0) return;
  throw new MonaryoError({ code: MonaryoErrorCode.ValidationFailed, message: `Monaryo: geçersiz cüzdan isteği: ${names.join(', ')}`, fields });
}

function isText(value: unknown): value is string {
  return typeof value === 'string' && value.trim().length > 0;
}

const REPLACEMENT_MODES: ReadonlySet<string> = new Set<SubscriptionReplacementMode>([
  'automatic',
  'with_time_proration',
  'charge_prorated_price',
  'without_proration',
  'charge_full_price',
  'deferred',
]);

function invalidFields(method: string, fields: Record<string, string>): MonaryoError {
  return new MonaryoError({
    code: MonaryoErrorCode.ValidationFailed,
    message: `Monaryo: ${method} için geçersiz değer: ${Object.keys(fields).join(', ')}`,
    fields,
  });
}

/** Yerleşim anahtarını doğrular; verilmezse `null`. */
export function validatePlacement(placement: unknown, method: string): string | null {
  if (placement === undefined || placement === null) return null;
  if (!isText(placement)) throw invalidFields(method, { placement: 'invalid_value' });
  return placement;
}

const FLOW_ID_PATTERN = /^[a-z][a-z0-9-]{1,62}$/;

/** Akış kimliğini doğrular (sözleşme 3.13.1); geçersizse köprüye gidilmez. */
export function validateFlowId(flowId: unknown): string {
  if (typeof flowId !== 'string' || !FLOW_ID_PATTERN.test(flowId)) throw invalidFields('presentFlow', { flowId: 'invalid' });
  return flowId;
}

/** `presentFlow` bildirim geri çağrısını doğrular; verilmediyse `null`. */
export function validateFlowNotifications(options: unknown): (() => boolean | Promise<boolean>) | null {
  const raw = (typeof options === 'object' && options !== null ? options : {}) as Record<string, unknown>;
  const callback = raw.onRequestNotifications ?? null;
  if (callback !== null && typeof callback !== 'function') throw invalidFields('presentFlow', { onRequestNotifications: 'invalid_value' });
  return callback as (() => boolean | Promise<boolean>) | null;
}

const LOG_LEVELS: ReadonlySet<string> = new Set<LogLevel>(['none', 'error', 'warn', 'info', 'debug']);

/** Günlük düzeyini doğrular; geçersizse köprüye gidilmez. */
export function validateLogLevel(level: unknown): LogLevel {
  if (typeof level !== 'string' || !LOG_LEVELS.has(level)) throw invalidFields('setLogLevel', { level: 'invalid_value' });
  return level as LogLevel;
}

/** `restorePurchases` seçeneklerini doğrular; `syncWithAppStore` verilmezse `false`. */
export function validateRestoreOptions(options: unknown): { syncWithAppStore: boolean } {
  const raw = (typeof options === 'object' && options !== null ? options : {}) as Record<string, unknown>;
  const syncWithAppStore = raw.syncWithAppStore ?? false;
  if (typeof syncWithAppStore !== 'boolean') throw invalidFields('restorePurchases', { syncWithAppStore: 'invalid_value' });
  return { syncWithAppStore };
}

/** `configure` içindeki `onPurchaseIntent` dinleyicisini doğrular; verilmediyse `null`. */
export function validatePurchaseIntentListener(listener: unknown): PurchaseIntentListener | null {
  if (listener === undefined || listener === null) return null;
  if (typeof listener !== 'function') throw configurationError(MonaryoErrorCode.ConfigurationError, 'onPurchaseIntent bir fonksiyon olmalıdır.');
  return listener as PurchaseIntentListener;
}

/** Ertelenen App Store satın almasının ürün kimliğini doğrular. */
export function validatePurchaseIntentProduct(productIdentifier: unknown): string {
  if (!isText(productIdentifier)) throw invalidFields('purchaseIntent', { productIdentifier: 'invalid_value' });
  return productIdentifier;
}

/** Plan değişimi seçeneklerini doğrular; verilmeyen kip `automatic` olur. */
export function validateChangeSubscription(options: unknown): { replacementMode: SubscriptionReplacementMode; oldProductId: string | null } {
  const raw = (typeof options === 'object' && options !== null ? options : {}) as Record<string, unknown>;
  const replacementMode = raw.replacementMode ?? 'automatic';
  const oldProductId = raw.oldProductId ?? null;
  const fields: Record<string, string> = {};
  if (typeof replacementMode !== 'string' || !REPLACEMENT_MODES.has(replacementMode)) fields.replacementMode = 'invalid_value';
  if (oldProductId !== null && !isText(oldProductId)) fields.oldProductId = 'invalid_value';
  if (Object.keys(fields).length > 0) throw invalidFields('changeSubscription', fields);
  return { replacementMode: replacementMode as SubscriptionReplacementMode, oldProductId: oldProductId as string | null };
}

/** Gözlemci kipi kaydını doğrular: iOS işlem kimliği, Android satın alma jetonu ister. */
export function validateRecordPurchase(
  options: unknown,
  platform: string,
): { productId: string; transactionId: string | null; purchaseToken: string | null; isSubscription: boolean | null; presentedOfferingId: string | null } {
  const raw = (typeof options === 'object' && options !== null ? options : {}) as Record<string, unknown>;
  const fields: Record<string, string> = {};
  const optional = (key: string): string | null => {
    const value = raw[key] ?? null;
    if (value !== null && !isText(value)) fields[key] = 'invalid_value';
    return value as string | null;
  };
  if (!isText(raw.productId)) fields.productId = 'required';
  const transactionId = optional('transactionId');
  const purchaseToken = optional('purchaseToken');
  const presentedOfferingId = optional('presentedOfferingId');
  const isSubscription = raw.isSubscription ?? null;
  if (isSubscription !== null && typeof isSubscription !== 'boolean') fields.isSubscription = 'invalid_value';
  if (platform === 'ios' && transactionId === null) fields.transactionId = 'required';
  if (platform === 'android' && purchaseToken === null) fields.purchaseToken = 'required';
  if (Object.keys(fields).length > 0) throw invalidFields('recordPurchase', fields);
  return { productId: raw.productId as string, transactionId, purchaseToken, isSubscription: isSubscription as boolean | null, presentedOfferingId };
}

/** Cüzdan geçmişi süzgeçlerini doğrular (sözleşme 3.10.3); verilmeyen alanlar `null` olur. */
export function validateWalletQuery(options: unknown): { currency: string | null; limit: number | null; cursor: string | null } {
  const raw = (typeof options === 'object' && options !== null ? options : {}) as Record<string, unknown>;
  const currency = raw.currency ?? null;
  const limit = raw.limit ?? null;
  const cursor = raw.cursor ?? null;
  const fields: Record<string, string> = {};
  if (currency !== null && !isText(currency)) fields.currency = 'invalid';
  if (limit !== null && (!Number.isInteger(limit) || (limit as number) < 1 || (limit as number) > MAX_WALLET_PAGE_SIZE)) fields.limit = 'invalid';
  if (cursor !== null && !isText(cursor)) fields.cursor = 'invalid';
  rejectInvalidWalletRequest(fields);
  return { currency: currency as string | null, limit: limit as number | null, cursor: cursor as string | null };
}

/** Harcama girdisini doğrular (sözleşme 3.10.2) ve çağrının `Idempotency-Key` değerini sabitler. */
export function validateSpend(options: unknown): { currency: string; amount: number; reference: string | null; idempotencyKey: string } {
  const raw = (typeof options === 'object' && options !== null ? options : {}) as Record<string, unknown>;
  const { currency, amount } = raw;
  const reference = raw.reference ?? null;
  const idempotencyKey = raw.idempotencyKey ?? uuidV4();
  const fields: Record<string, string> = {};
  if (!isText(currency)) fields.currency = 'invalid';
  if (!Number.isInteger(amount) || (amount as number) < 1 || (amount as number) > MAX_WALLET_AMOUNT) fields.amount = 'invalid';
  if (reference !== null && typeof reference !== 'string') fields.reference = 'invalid';
  if (typeof idempotencyKey !== 'string' || !IDEMPOTENCY_KEY_PATTERN.test(idempotencyKey)) fields['Idempotency-Key'] = 'invalid';
  rejectInvalidWalletRequest(fields);
  return { currency: currency as string, amount: amount as number, reference: reference as string | null, idempotencyKey: idempotencyKey as string };
}

interface CryptoLike {
  randomUUID?: () => string;
  getRandomValues?: (array: Uint8Array) => Uint8Array;
}

/**
 * RFC 4122 v4 UUID. Web Crypto olmayan ortamda Math.random kullanılır: idempotency anahtarı sır değildir ve sunucuda
 * abone kimliğine bağlıdır; yalnız çakışmaması gerekir.
 */
function uuidV4(): string {
  const crypto = (globalThis as { crypto?: CryptoLike }).crypto;
  if (crypto?.randomUUID) return crypto.randomUUID();
  const bytes = new Uint8Array(16);
  if (crypto?.getRandomValues) crypto.getRandomValues(bytes);
  else for (let index = 0; index < bytes.length; index += 1) bytes[index] = Math.floor(Math.random() * 256);
  const hex = Array.from(bytes, (byte, index) => {
    const value = index === 6 ? (byte & 0x0f) | 0x40 : index === 8 ? (byte & 0x3f) | 0x80 : byte;
    return value.toString(16).padStart(2, '0');
  }).join('');
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
}

/** Android mağazasını doğrular; verilmezse `google`. */
export function validateAndroidStore(value: unknown): AndroidStore {
  if (value === undefined || value === null) return 'google';
  if (value !== 'google' && value !== 'amazon') throw configurationError(MonaryoErrorCode.ConfigurationError, "android.store 'google' ya da 'amazon' olmalıdır.");
  return value;
}

/** Gözlemci kipindeki Amazon satın almasını doğrular (sözleşme 3.12). */
export function validateRecordAmazonPurchase(options: unknown): {
  receiptId: string;
  amazonUserId: string;
  priceMicros: number | null;
  currency: string | null;
  presentedOfferingId: string | null;
} {
  const raw = (typeof options === 'object' && options !== null ? options : {}) as Record<string, unknown>;
  const fields: Record<string, string> = {};
  if (!isText(raw.receiptId)) fields.receiptId = 'required';
  if (!isText(raw.amazonUserId)) fields.amazonUserId = 'required';
  const priceMicros = raw.priceMicros ?? null;
  const currency = raw.currency ?? null;
  const presentedOfferingId = raw.presentedOfferingId ?? null;
  if (priceMicros !== null && !(Number.isSafeInteger(priceMicros) && (priceMicros as number) >= 0)) fields.priceMicros = 'invalid_value';
  else if (priceMicros === null && currency !== null) fields.priceMicros = 'required';
  if (currency !== null && !(typeof currency === 'string' && /^[A-Z]{3}$/.test(currency))) fields.currency = 'invalid_value';
  else if (currency === null && priceMicros !== null) fields.currency = 'required';
  if (presentedOfferingId !== null && !isText(presentedOfferingId)) fields.presentedOfferingId = 'invalid_value';
  if (Object.keys(fields).length > 0) throw invalidFields('recordAmazonPurchase', fields);
  return {
    receiptId: raw.receiptId as string,
    amazonUserId: raw.amazonUserId as string,
    priceMicros: priceMicros as number | null,
    currency: currency as string | null,
    presentedOfferingId: presentedOfferingId as string | null,
  };
}

/**
 * Paywall değişkenlerini köprüye metin olarak hazırlar; metin ya da sonlu sayı olmayan değer atlanır. Ad biçimini ve
 * uzunluğu alttaki SDK denetler.
 */
export function paywallVariables(variables: unknown): Record<string, string> {
  if (typeof variables !== 'object' || variables === null || Array.isArray(variables)) {
    throw invalidFields('setPaywallVariables', { variables: 'object' });
  }
  const result: Record<string, string> = {};
  for (const [name, value] of Object.entries(variables)) {
    if (typeof value === 'string' || (typeof value === 'number' && Number.isFinite(value))) result[name] = String(value);
  }
  return result;
}
