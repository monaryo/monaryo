import { MonaryoError } from './errors.js';
import { isObject } from './parse.js';
import { SIGNATURE_HEADERS, type ResponseVerifier, type SignatureFailureReason } from './signature.js';
import type { VerificationResult } from './types.js';
import { SDK_HEADER_VALUE } from './version.js';

export const DEFAULT_BASE_URL = 'https://api.monaryo.com';
export const DEFAULT_TIMEOUT_MS = 15_000;
export const DEFAULT_RETRY_BASE_DELAY_MS = 500;
/** Sözleşme: en çok 3 deneme (ilk istek dahil). */
export const MAX_ATTEMPTS = 3;
const MAX_RETRY_DELAY_MS = 10_000;
const RETRYABLE_STATUSES = new Set([429, 502, 503, 504]);

export type FetchLike = (input: string, init: RequestInit) => Promise<Response>;

export interface HttpClientOptions {
  apiKey: string;
  platform: 'web' | 'server';
  baseUrl?: string | undefined;
  fetch?: FetchLike | undefined;
  timeoutMs?: number | undefined;
  retryBaseDelayMs?: number | undefined;
  /** Verilirse `/sdk/v1` istekleri nonce ile gönderilir ve yanıt imzaları doğrulanır (yalnız istemci SDK'sı). */
  verifier?: ResponseVerifier | undefined;
}

export interface RequestOptions {
  query?: Record<string, string>;
  body?: unknown;
  idempotencyKey?: string;
  /** Ağ hatası ve zaman aşımı da yeniden denenir; yalnız `Idempotency-Key` ile tekrarı güvenli isteklerde kullanılır. */
  retryNetworkErrors?: boolean;
  /** İmzasız uç (`/sdk/v1/keys`): nonce gönderilmez, doğrulama yapılmaz. */
  unsigned?: boolean;
}

/** Gövde ve imza doğrulama sonucu. */
export interface VerifiedResponse {
  body: unknown;
  verification: VerificationResult;
}

const SIGNATURE_FAILURE_MESSAGES: Record<SignatureFailureReason, string> = {
  missing_headers: 'imza başlıkları yok',
  invalid_headers: 'imza başlıkları biçim dışı',
  clock_skew: 'imza zamanı ile cihaz saati arasındaki fark 5 dakikadan büyük',
  unknown_key: 'imzalayan anahtar bulunamadı',
  invalid_signature: 'imza geçersiz',
  unsupported_environment: 'bu ortamda Web Crypto Ed25519 desteği yok',
};

/** Temel adresi doğrular ve sondaki `/` karakterlerini kaldırır. */
export function normalizeBaseUrl(baseUrl: string | undefined): string {
  const value = (baseUrl ?? DEFAULT_BASE_URL).trim();
  let url: URL;
  try {
    url = new URL(value);
  } catch {
    throw new MonaryoError({ code: 'configuration_error', status: 0, message: `Monaryo: geçersiz baseUrl "${value}"` });
  }
  if (url.protocol !== 'https:' && url.protocol !== 'http:') {
    throw new MonaryoError({ code: 'configuration_error', status: 0, message: 'Monaryo: baseUrl http ya da https olmalı' });
  }
  return value.replace(/\/+$/, '');
}

function resolveFetch(custom: FetchLike | undefined): FetchLike {
  if (custom) return custom;
  if (typeof globalThis.fetch !== 'function') {
    throw new MonaryoError({
      code: 'configuration_error',
      status: 0,
      message: 'Monaryo: bu ortamda fetch yok; yapılandırmada `fetch` verin',
    });
  }
  // Tarayıcılarda "Illegal invocation" hatasını önlemek için globalThis'e bağlanır.
  return globalThis.fetch.bind(globalThis);
}

const sleep = (ms: number) => new Promise<void>((resolve) => setTimeout(resolve, ms));

/** Sözleşmedeki hata gövdesini `MonaryoError`'a çevirir. */
export function errorFromResponse(status: number, body: unknown): MonaryoError {
  if (isObject(body) && typeof body['code'] === 'string') {
    const fields = isObject(body['fields'])
      ? Object.fromEntries(Object.entries(body['fields']).map(([k, v]) => [k, String(v)]))
      : null;
    return new MonaryoError({
      code: body['code'],
      status: typeof body['status'] === 'number' ? body['status'] : status,
      traceId: typeof body['trace_id'] === 'string' ? body['trace_id'] : null,
      title: typeof body['title'] === 'string' ? body['title'] : null,
      detail: typeof body['detail'] === 'string' && body['detail'] !== '' ? body['detail'] : null,
      fields,
    });
  }
  return new MonaryoError({ code: 'http_error', status, message: `Monaryo: beklenmeyen HTTP ${status} yanıtı` });
}

/** Hız sınırı ya da sunucu tarafı (5xx) hatası mı? */
function isTransientStatus(status: number): boolean {
  return status === 429 || status >= 500;
}

function retryAfterMs(response: Response): number | null {
  const header = response.headers.get('retry-after');
  if (!header) return null;
  const seconds = Number(header);
  if (Number.isFinite(seconds) && seconds >= 0) return seconds * 1000;
  const date = Date.parse(header);
  return Number.isNaN(date) ? null : Math.max(0, date - Date.now());
}

function parseJsonText(text: string): unknown {
  if (text === '') return null;
  try {
    return JSON.parse(text);
  } catch {
    return undefined;
  }
}

/** Kimlik doğrulama, ortak başlıklar, zaman aşımı ve yeniden denemeyi yöneten küçük HTTP istemcisi. */
export class HttpClient {
  readonly baseUrl: string;
  private readonly apiKey: string;
  private readonly platform: 'web' | 'server';
  private readonly fetchFn: FetchLike;
  private readonly timeoutMs: number;
  private readonly retryBaseDelayMs: number;
  private readonly verifier: ResponseVerifier | undefined;

  constructor(options: HttpClientOptions) {
    this.apiKey = options.apiKey;
    this.platform = options.platform;
    this.baseUrl = normalizeBaseUrl(options.baseUrl);
    this.fetchFn = resolveFetch(options.fetch);
    this.timeoutMs = options.timeoutMs ?? DEFAULT_TIMEOUT_MS;
    this.retryBaseDelayMs = options.retryBaseDelayMs ?? DEFAULT_RETRY_BASE_DELAY_MS;
    this.verifier = options.verifier;
  }

  /** İsteği gönderir; 2xx gövdesini JSON olarak döndürür, diğer durumlarda `MonaryoError` fırlatır. */
  async request(method: 'GET' | 'POST', path: string, options: RequestOptions = {}): Promise<unknown> {
    return (await this.requestVerified(method, path, options)).body;
  }

  /**
   * `request` ile aynıdır; ek olarak yanıt imzasının doğrulama sonucunu döndürür. `enforced` kipte güvenilmez
   * yanıt (hata yanıtları dahil) `signature_verification_failed` fırlatır; yalnız doğrulanamayan 429/5xx, gövdesi
   * okunmadan geçici sunucu hatası olur (sözleşme 3.7.3).
   */
  async requestVerified(method: 'GET' | 'POST', path: string, options: RequestOptions = {}): Promise<VerifiedResponse> {
    let url = this.baseUrl + path;
    if (options.query) {
      const search = new URLSearchParams(options.query).toString();
      if (search) url += `?${search}`;
    }
    const headers: Record<string, string> = {
      Authorization: `Bearer ${this.apiKey}`,
      Accept: 'application/json',
      'X-Monaryo-SDK': SDK_HEADER_VALUE,
      'X-Monaryo-Platform': this.platform,
    };
    let body: string | undefined;
    if (options.body !== undefined) {
      headers['Content-Type'] = 'application/json';
      body = JSON.stringify(options.body);
    }
    if (options.idempotencyKey) headers['Idempotency-Key'] = options.idempotencyKey;
    const verifier = options.unsigned ? undefined : this.verifier;
    // İmzaya sunucunun gördüğü tam yol girer (temel adresteki yol öneki dahil); fetch aynı ayrıştırılmış adresi gönderir.
    const parsedUrl = new URL(url);
    const pathAndQuery = parsedUrl.pathname + parsedUrl.search;

    for (let attempt = 1; ; attempt++) {
      // Her denemede yeni nonce üretilir (yeniden oynatma koruması).
      const nonce = verifier ? verifier.createNonce() : null;
      if (nonce !== null) headers[SIGNATURE_HEADERS.nonce] = nonce;
      let response: Response;
      try {
        response = await this.send(url, { method, headers: { ...headers }, ...(body !== undefined ? { body } : {}) });
      } catch (error) {
        if (!options.retryNetworkErrors || attempt >= MAX_ATTEMPTS) throw error;
        await sleep(this.backoffMs(attempt));
        continue;
      }
      if (RETRYABLE_STATUSES.has(response.status) && attempt < MAX_ATTEMPTS) {
        // Bağlantının yeniden kullanılabilmesi için gövde tüketilir; yalnız son yanıt doğrulanır.
        await response.text().catch(() => undefined);
        await sleep(Math.min(Math.max(this.backoffMs(attempt), retryAfterMs(response) ?? 0), MAX_RETRY_DELAY_MS));
        continue;
      }
      const bytes = new Uint8Array(await response.arrayBuffer().catch(() => new ArrayBuffer(0)));
      let verification: VerificationResult = 'notRequested';
      if (verifier) {
        const outcome = await verifier.verify({
          method,
          pathAndQuery,
          nonce,
          status: response.status,
          signature: response.headers.get(SIGNATURE_HEADERS.signature),
          keyId: response.headers.get(SIGNATURE_HEADERS.keyId),
          timestamp: response.headers.get(SIGNATURE_HEADERS.timestamp),
          body: bytes,
        });
        verification = outcome.result;
        if (verifier.mode === 'enforced' && verification !== 'verified') {
          // Aradaki vekil sunucu imzasız 502/503 döndürebilir; gövdesine güvenilmez, yalnız durum kodu taşınır.
          if (isTransientStatus(response.status)) throw errorFromResponse(response.status, undefined);
          const reason = outcome.reason ?? 'invalid_signature';
          throw new MonaryoError({
            code: 'signature_verification_failed',
            status: 0,
            message: `Monaryo: yanıt güvenilmez, ${SIGNATURE_FAILURE_MESSAGES[reason]} (HTTP ${response.status})`,
            detail: reason,
          });
        }
      }
      const json = parseJsonText(new TextDecoder().decode(bytes));
      if (!response.ok) throw errorFromResponse(response.status, json);
      if (json === undefined) {
        throw new MonaryoError({ code: 'unexpected_response', status: response.status, message: 'Monaryo: yanıt JSON değil' });
      }
      return { body: json, verification };
    }
  }

  /** Üstel geri çekilme süresi (rastgele sapmayla). */
  private backoffMs(attempt: number): number {
    const jitter = Math.random() * this.retryBaseDelayMs * 0.25;
    return Math.min(this.retryBaseDelayMs * 2 ** (attempt - 1) + jitter, MAX_RETRY_DELAY_MS);
  }

  private async send(url: string, init: RequestInit): Promise<Response> {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), this.timeoutMs);
    try {
      return await this.fetchFn(url, { ...init, signal: controller.signal });
    } catch (cause) {
      if (controller.signal.aborted) {
        throw new MonaryoError({ code: 'timeout', status: 0, message: `Monaryo: istek ${this.timeoutMs} ms içinde yanıtlanmadı`, cause });
      }
      throw new MonaryoError({ code: 'network_error', status: 0, message: 'Monaryo: ağ hatası, sunucuya ulaşılamadı', cause });
    } finally {
      clearTimeout(timer);
    }
  }
}

/**
 * Önbellekteki değere dönülebilecek geçici hatalar: ağ hatası, zaman aşımı,
 * hız sınırı ve sunucu tarafı (5xx) hatalar.
 */
export function isTransientError(error: unknown): boolean {
  if (!(error instanceof MonaryoError)) return false;
  return error.code === 'network_error' || error.code === 'timeout' || isTransientStatus(error.status);
}
