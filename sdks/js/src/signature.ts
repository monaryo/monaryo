// İmzalı yanıt doğrulama (trusted entitlements, sözleşme 3.7). Yalnız Web Crypto kullanır (tarayıcı ve Node ≥ 20'de
// `globalThis.crypto.subtle`); Node yerleşik modülü içermez. Ortam Ed25519 desteklemiyorsa doğrulama yapılamaz ve sonuç
// `notRequested` olur (bkz. `ResponseVerifier`).
import { MonaryoError } from './errors.js';
import { log } from './logging.js';
import { isObject } from './parse.js';
import type { EntitlementVerificationMode, VerificationResult } from './types.js';

/** İmza iletisinin biçim sürümü (ilk satır). */
export const SIGNATURE_VERSION = 'monaryo-sdk-signature-v1';
/** `|şimdi − timestamp|` bu değeri aşarsa yanıt güvenilmezdir (5 dakika). */
export const SIGNATURE_MAX_CLOCK_SKEW_MS = 5 * 60 * 1000;
/** Bilinmeyen bir anahtar kimliği için `/sdk/v1/keys` en çok bu aralıkla yeniden okunur. */
export const SIGNING_KEYS_REFETCH_INTERVAL_MS = 60 * 1000;

export const SIGNATURE_HEADERS = {
  nonce: 'X-Monaryo-Nonce',
  signature: 'X-Monaryo-Signature',
  keyId: 'X-Monaryo-Signature-Key-Id',
  timestamp: 'X-Monaryo-Signature-Timestamp',
} as const;

const VERIFICATION_MODES: readonly EntitlementVerificationMode[] = ['disabled', 'informational', 'enforced'];
const BASE64_ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
const BASE64_PATTERN = /^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/;
const KEY_ID_PATTERN = /^[0-9a-f]{16}$/;
// RFC 8032 test 1 açık anahtarı; yalnız ortamın Ed25519 desteğini yoklamak için içe aktarılır.
const PROBE_PUBLIC_KEY = 'd75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a';

/** Standart base64 (dolgulu). */
export function base64Encode(bytes: Uint8Array): string {
  let out = '';
  for (let i = 0; i < bytes.length; i += 3) {
    const a = bytes[i]!;
    const b = bytes[i + 1];
    const c = bytes[i + 2];
    out += BASE64_ALPHABET[a >> 2]!;
    out += BASE64_ALPHABET[((a & 0x03) << 4) | ((b ?? 0) >> 4)]!;
    out += b === undefined ? '=' : BASE64_ALPHABET[((b & 0x0f) << 2) | ((c ?? 0) >> 6)]!;
    out += c === undefined ? '=' : BASE64_ALPHABET[c & 0x3f]!;
  }
  return out;
}

/** Standart, dolgulu base64 çözer; biçim dışı girdide `null`. */
export function base64Decode(value: string): Uint8Array | null {
  if (typeof value !== 'string' || !BASE64_PATTERN.test(value)) return null;
  const clean = value.replace(/=+$/, '');
  const bytes = new Uint8Array(Math.floor((clean.length * 3) / 4));
  let buffer = 0;
  let bits = 0;
  let index = 0;
  for (const char of clean) {
    buffer = (buffer << 6) | BASE64_ALPHABET.indexOf(char);
    bits += 6;
    if (bits >= 8) {
      bits -= 8;
      bytes[index++] = (buffer >> bits) & 0xff;
    }
  }
  return bytes;
}

function hex(bytes: Uint8Array): string {
  return Array.from(bytes, (byte) => byte.toString(16).padStart(2, '0')).join('');
}

function fromHex(value: string): Uint8Array {
  const bytes = new Uint8Array(value.length / 2);
  for (let i = 0; i < bytes.length; i++) bytes[i] = parseInt(value.slice(i * 2, i * 2 + 2), 16);
  return bytes;
}

function toArrayBuffer(bytes: Uint8Array): ArrayBuffer {
  return bytes.slice().buffer as ArrayBuffer;
}

function toBytes(value: Uint8Array | string): Uint8Array {
  return typeof value === 'string' ? new TextEncoder().encode(value) : value;
}

function subtleCrypto(): SubtleCrypto | null {
  const crypto = (globalThis as { crypto?: { subtle?: SubtleCrypto } }).crypto;
  return crypto?.subtle && typeof crypto.subtle.verify === 'function' ? crypto.subtle : null;
}

function unavailable(): MonaryoError {
  return new MonaryoError({
    code: 'signature_verification_unavailable',
    status: 0,
    message: 'Monaryo: bu ortamda Web Crypto Ed25519 desteği yok; yanıt imzası doğrulanamaz',
  });
}

/** Baytların SHA-256 özeti, küçük harf onaltılık. */
export async function sha256Hex(data: Uint8Array | string): Promise<string> {
  const subtle = subtleCrypto();
  if (!subtle) throw unavailable();
  return hex(new Uint8Array(await subtle.digest('SHA-256', toArrayBuffer(toBytes(data)))));
}

/**
 * Açık anahtarın kimliği: SHA-256 özetinin ilk 8 baytı, küçük harf onaltılık (16 karakter).
 * @param publicKey 32 baytlık anahtar ya da onun standart base64 hâli.
 */
export async function computeSigningKeyId(publicKey: Uint8Array | string): Promise<string> {
  const bytes = typeof publicKey === 'string' ? base64Decode(publicKey) : publicKey;
  if (!bytes || bytes.length !== 32) {
    throw new MonaryoError({ code: 'configuration_error', status: 0, message: 'Monaryo: Ed25519 açık anahtarı 32 bayt olmalı' });
  }
  return (await sha256Hex(bytes)).slice(0, 16);
}

export interface SignatureMessageInput {
  keyId: string;
  /** İstekte gönderilen nonce; gönderilmediyse `null` ya da boş metin. */
  nonce: string | null;
  method: string;
  /** Sunucunun gördüğü tam istek yolu (yüzde kodlu) ve varsa `?ham sorgu`; temel adres ve `#` girmez. */
  pathAndQuery: string;
  status: number;
  /** `X-Monaryo-Signature-Timestamp` başlığı aynen. */
  timestamp: string;
  /** Yanıt gövdesinin baytları (metin verilirse UTF-8). */
  body: Uint8Array | string;
}

/** Sözleşme 3.7.2'deki yedi satırlık imza iletisini kurar (sonda satır sonu yok). */
export async function buildSignatureMessage(input: SignatureMessageInput): Promise<string> {
  return [
    SIGNATURE_VERSION,
    input.keyId,
    input.nonce ?? '',
    `${input.method.toUpperCase()} ${input.pathAndQuery}`,
    String(input.status),
    input.timestamp,
    await sha256Hex(input.body),
  ].join('\n');
}

let ed25519Support: Promise<boolean> | null = null;

/** Ortam Web Crypto ile Ed25519 doğrulaması yapabiliyor mu? Sonuç süreç boyunca önbelleğe alınır. */
export function isEd25519Supported(): Promise<boolean> {
  if (!ed25519Support) {
    const subtle = subtleCrypto();
    ed25519Support = subtle
      ? subtle
          .importKey('raw', toArrayBuffer(fromHex(PROBE_PUBLIC_KEY)), { name: 'Ed25519' }, false, ['verify'])
          .then(
            () => true,
            () => false,
          )
      : Promise.resolve(false);
  }
  return ed25519Support;
}

/** Ed25519 imzasını doğrular. Ortam desteklemiyorsa `signature_verification_unavailable` fırlatır. */
export async function verifyEd25519(publicKey: Uint8Array, signature: Uint8Array, message: Uint8Array | string): Promise<boolean> {
  const subtle = subtleCrypto();
  if (!subtle || !(await isEd25519Supported())) throw unavailable();
  if (publicKey.length !== 32 || signature.length !== 64) return false;
  try {
    const key = await subtle.importKey('raw', toArrayBuffer(publicKey), { name: 'Ed25519' }, false, ['verify']);
    return await subtle.verify({ name: 'Ed25519' }, key, toArrayBuffer(signature), toArrayBuffer(toBytes(message)));
  } catch {
    // Geçersiz nokta kodlaması gibi durumlar doğrulama başarısızlığıdır.
    return false;
  }
}

/** Doğrulamanın başarısız olma (ya da yapılamama) nedeni. */
export type SignatureFailureReason =
  | 'missing_headers'
  | 'invalid_headers'
  | 'clock_skew'
  | 'unknown_key'
  | 'invalid_signature'
  | 'unsupported_environment';

export interface ResponseSignatureInput {
  method: string;
  pathAndQuery: string;
  nonce: string | null;
  status: number;
  /** `X-Monaryo-Signature`, `X-Monaryo-Signature-Key-Id`, `X-Monaryo-Signature-Timestamp` değerleri (yoksa `null`). */
  signature: string | null;
  keyId: string | null;
  timestamp: string | null;
  body: Uint8Array | string;
}

export interface ResponseSignatureOutcome {
  result: 'verified' | 'failed';
  reason: SignatureFailureReason | null;
}

/**
 * Yanıt imzasını tek bir açık anahtar çözücüsüyle doğrular (başlık, saat kayması, anahtar ve imza kontrolleri).
 * Anahtar çözücüsü `keyId` için 32 baytlık anahtarı ya da `null` döndürür.
 *
 * @throws {MonaryoError} Ortam Ed25519 desteklemiyorsa `signature_verification_unavailable`.
 */
export async function verifyResponseSignature(
  input: ResponseSignatureInput,
  resolveKey: (keyId: string) => Promise<Uint8Array | null> | Uint8Array | null,
  now: number = Date.now(),
): Promise<ResponseSignatureOutcome> {
  if (!(await isEd25519Supported())) throw unavailable();
  if (!input.signature || !input.keyId || !input.timestamp) return { result: 'failed', reason: 'missing_headers' };
  const signature = base64Decode(input.signature);
  const timestamp = /^\d{1,16}$/.test(input.timestamp) ? Number(input.timestamp) : NaN;
  if (!signature || signature.length !== 64 || !KEY_ID_PATTERN.test(input.keyId) || !Number.isSafeInteger(timestamp)) {
    return { result: 'failed', reason: 'invalid_headers' };
  }
  if (Math.abs(now - timestamp) > SIGNATURE_MAX_CLOCK_SKEW_MS) return { result: 'failed', reason: 'clock_skew' };
  const publicKey = await resolveKey(input.keyId);
  if (!publicKey) return { result: 'failed', reason: 'unknown_key' };
  const message = await buildSignatureMessage({
    keyId: input.keyId,
    nonce: input.nonce,
    method: input.method,
    pathAndQuery: input.pathAndQuery,
    status: input.status,
    timestamp: input.timestamp,
    body: input.body,
  });
  return (await verifyEd25519(publicKey, signature, message))
    ? { result: 'verified', reason: null }
    : { result: 'failed', reason: 'invalid_signature' };
}

/** `entitlementVerification` değerini doğrular; varsayılan `informational`. */
export function normalizeVerificationMode(value: unknown): EntitlementVerificationMode {
  if (value === undefined) return 'informational';
  if (typeof value === 'string' && (VERIFICATION_MODES as readonly string[]).includes(value)) return value as EntitlementVerificationMode;
  throw new MonaryoError({
    code: 'configuration_error',
    status: 0,
    message: 'Monaryo: entitlementVerification "disabled", "informational" ya da "enforced" olmalı',
  });
}

/** `signingPublicKeys` listesini doğrular (her biri standart base64, 32 bayt). Boş liste ya da `undefined` → `null`. */
export function normalizeSigningPublicKeys(value: unknown): Uint8Array[] | null {
  if (value === undefined || value === null) return null;
  if (!Array.isArray(value)) {
    throw new MonaryoError({ code: 'configuration_error', status: 0, message: 'Monaryo: signingPublicKeys bir dizi olmalı' });
  }
  if (value.length === 0) return null;
  return value.map((entry, index) => {
    const bytes = typeof entry === 'string' ? base64Decode(entry.trim()) : null;
    if (!bytes || bytes.length !== 32) {
      throw new MonaryoError({
        code: 'configuration_error',
        status: 0,
        message: `Monaryo: signingPublicKeys[${index}] standart base64 ile 32 baytlık Ed25519 açık anahtarı olmalı`,
      });
    }
    return bytes;
  });
}

/** Rastgele nonce: 18 kriptografik bayt → 24 karakterlik standart base64. Web Crypto yoksa `null`. */
export function createNonce(): string | null {
  const crypto = (globalThis as { crypto?: { getRandomValues?: <T extends ArrayBufferView>(array: T) => T } }).crypto;
  if (!crypto?.getRandomValues) return null;
  const bytes = new Uint8Array(18);
  crypto.getRandomValues(bytes);
  return base64Encode(bytes);
}

/** `ResponseVerifier`'ın kalıcı anahtar önbelleği için okuma/yazma işlevleri. */
export interface SigningKeyStore {
  read(): Promise<string | null>;
  write(value: string): Promise<void>;
}

export interface ResponseVerifierOptions {
  mode: EntitlementVerificationMode;
  /** Uygulamaya gömülü anahtarlar; verilirse yalnız bunlar kullanılır, `/sdk/v1/keys` çağrılmaz. */
  embeddedKeys: Uint8Array[] | null;
  store: SigningKeyStore;
  /** `GET /sdk/v1/keys` yanıt gövdesini döndürür (imzasız uç). */
  fetchKeys: () => Promise<unknown>;
  now?: () => number;
}

export interface VerificationOutcome {
  result: VerificationResult;
  reason: SignatureFailureReason | null;
}

const warned = new Set<string>();

function warnOnce(key: string, message: string): void {
  // Aynı uyarı süreç boyunca bir kez yazılır; her istekte konsolu doldurmaz.
  if (warned.has(key)) return;
  warned.add(key);
  log.warn(message);
}

/**
 * İstemci yanıtlarının imzasını doğrular ve anahtarları yönetir: gömülü anahtarlar ya da cihazda saklanan,
 * `/sdk/v1/keys` ile ilk kullanımda alınan (TOFU) ve bilinmeyen anahtar kimliğinde yenilenen anahtarlar.
 */
export class ResponseVerifier {
  readonly mode: EntitlementVerificationMode;
  private readonly embeddedKeys: Uint8Array[] | null;
  private readonly store: SigningKeyStore;
  private readonly fetchKeys: () => Promise<unknown>;
  private readonly now: () => number;
  private embeddedMap: Promise<Map<string, Uint8Array>> | null = null;
  private cache: Map<string, Uint8Array> | null = null;
  private readonly lastFetchAt = new Map<string, number>();
  private refreshing: Promise<void> | null = null;

  constructor(options: ResponseVerifierOptions) {
    this.mode = options.mode;
    this.embeddedKeys = options.embeddedKeys;
    this.store = options.store;
    this.fetchKeys = options.fetchKeys;
    this.now = options.now ?? (() => Date.now());
  }

  /** Bu istek için gönderilecek nonce; doğrulama kapalıysa ya da rastgele kaynak yoksa `null`. */
  createNonce(): string | null {
    return this.mode === 'disabled' ? null : createNonce();
  }

  /** Yanıtı doğrular. Kapalı kipte ya da Ed25519 desteklenmeyen ortamda `notRequested` döner. */
  async verify(input: ResponseSignatureInput): Promise<VerificationOutcome> {
    if (this.mode === 'disabled') return { result: 'notRequested', reason: null };
    if (!(await isEd25519Supported()) || input.nonce === null) {
      if (this.mode === 'informational') {
        warnOnce(
          'unsupported',
          'Monaryo: bu ortamda Web Crypto Ed25519 desteği yok; yanıt imzaları doğrulanmıyor (CustomerInfo.verification = "notRequested").',
        );
      }
      return { result: 'notRequested', reason: 'unsupported_environment' };
    }
    const outcome = await verifyResponseSignature(input, (keyId) => this.resolveKey(keyId), this.now());
    if (outcome.result === 'failed' && this.mode === 'informational') {
      warnOnce(`failed:${outcome.reason}`, `Monaryo: yanıt imzası doğrulanamadı (${outcome.reason}); CustomerInfo.verification = "failed".`);
    }
    return outcome;
  }

  private async resolveKey(keyId: string): Promise<Uint8Array | null> {
    if (this.embeddedKeys) return (await this.loadEmbedded()).get(keyId) ?? null;
    const cache = await this.loadCache();
    const known = cache.get(keyId);
    if (known) return known;
    const last = this.lastFetchAt.get(keyId);
    const now = this.now();
    if (last !== undefined && now - last >= 0 && now - last < SIGNING_KEYS_REFETCH_INTERVAL_MS) return null;
    this.lastFetchAt.set(keyId, now);
    await this.refreshKeys();
    return this.cache?.get(keyId) ?? null;
  }

  private loadEmbedded(): Promise<Map<string, Uint8Array>> {
    if (!this.embeddedMap) {
      this.embeddedMap = Promise.all(this.embeddedKeys!.map(async (key) => [await computeSigningKeyId(key), key] as const)).then(
        (entries) => new Map(entries),
      );
    }
    return this.embeddedMap;
  }

  private async loadCache(): Promise<Map<string, Uint8Array>> {
    if (this.cache) return this.cache;
    const map = new Map<string, Uint8Array>();
    try {
      const raw = await this.store.read();
      const parsed: unknown = raw === null ? null : JSON.parse(raw);
      if (isObject(parsed)) {
        for (const [keyId, value] of Object.entries(parsed)) {
          const bytes = typeof value === 'string' ? base64Decode(value) : null;
          // Bozuk ya da değiştirilmiş kayıt kullanılmaz: kimlik anahtardan yeniden hesaplanır.
          if (bytes && bytes.length === 32 && (await computeSigningKeyId(bytes)) === keyId) map.set(keyId, bytes);
        }
      }
    } catch {
      // Okunamayan önbellek boş sayılır; anahtarlar uçtan yeniden alınır.
    }
    this.cache ??= map;
    return this.cache;
  }

  private refreshKeys(): Promise<void> {
    if (!this.refreshing) {
      this.refreshing = this.fetchAndStoreKeys().finally(() => {
        this.refreshing = null;
      });
    }
    return this.refreshing;
  }

  private async fetchAndStoreKeys(): Promise<void> {
    let body: unknown;
    try {
      body = await this.fetchKeys();
    } catch {
      // Uç erişilemezse mevcut önbellek korunur; yanıt bilinmeyen anahtarla doğrulanamaz.
      return;
    }
    const keys = isObject(body) && Array.isArray(body['keys']) ? body['keys'] : [];
    const next = new Map<string, Uint8Array>();
    for (const entry of keys) {
      if (!isObject(entry) || entry['algorithm'] !== 'Ed25519') continue;
      const keyId = entry['keyId'];
      const bytes = typeof entry['publicKey'] === 'string' ? base64Decode(entry['publicKey']) : null;
      if (typeof keyId !== 'string' || !bytes || bytes.length !== 32) continue;
      if ((await computeSigningKeyId(bytes)) !== keyId) continue;
      next.set(keyId, bytes);
    }
    if (next.size === 0) return;
    this.cache = next;
    const serialized: Record<string, string> = {};
    for (const [keyId, bytes] of next) serialized[keyId] = base64Encode(bytes);
    try {
      await this.store.write(JSON.stringify(serialized));
    } catch {
      // Kalıcı yazma başarısızsa anahtarlar bu oturum boyunca bellekte kalır.
    }
  }
}
