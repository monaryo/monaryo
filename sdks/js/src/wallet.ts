import { MonaryoError } from './errors.js';
import { HttpClient } from './http.js';
import { uuidV4 } from './identity.js';
import { ParseError, parseWalletOperation, parseWalletPage } from './parse.js';
import type { SpendCurrencyInput, WalletOperation, WalletTransactionPage, WalletTransactionsOptions } from './types.js';

/** Tek işlemde hareket edebilecek en büyük tutar (sözleşme 3.10.2). */
export const MAX_WALLET_AMOUNT = 1_000_000_000;
/** Bir sayfada istenebilecek en çok cüzdan işlemi (sözleşme 3.10.3). */
export const MAX_WALLET_PAGE_SIZE = 200;

// Başlık değeri olarak taşınabilen ve sunucunun kabul ettiği anahtar: 1–200 yazdırılabilir ASCII, uçlarda boşluk yok.
const IDEMPOTENCY_KEY_PATTERN = /^[\x21-\x7E](?:[\x20-\x7E]{0,198}[\x21-\x7E])?$/;

/** Bakiyeyi değiştiren isteğin gövdesi. `reason` ve `note` yalnız sunucu SDK'sından gelir. */
interface WalletChangeBody {
  currency: string;
  amount: number;
  reference?: string | undefined;
  reason?: string | undefined;
  note?: string | undefined;
}

function invalid(fields: Record<string, string>): MonaryoError {
  return new MonaryoError({
    code: 'validation_failed',
    status: 0,
    message: `Monaryo: geçersiz cüzdan isteği (${Object.keys(fields).join(', ')})`,
    fields,
  });
}

export function walletPath(root: '/sdk/v1' | '/server/v1', appUserId: string): string {
  return `${root}/subscribers/${encodeURIComponent(appUserId)}/wallet`;
}

/** Sayfalama seçeneklerini doğrular ve sorguya çevirir. */
export function walletTransactionsQuery(options: WalletTransactionsOptions = {}): Record<string, string> {
  const fields: Record<string, string> = {};
  const query: Record<string, string> = {};
  const { currency, limit, cursor } = options;
  if (currency !== undefined) {
    if (typeof currency !== 'string' || currency.trim() === '') fields['currency'] = 'invalid';
    else query['currency'] = currency;
  }
  if (limit !== undefined) {
    if (!Number.isInteger(limit) || limit < 1 || limit > MAX_WALLET_PAGE_SIZE) fields['limit'] = 'invalid';
    else query['limit'] = String(limit);
  }
  if (cursor !== undefined && cursor !== null) {
    if (typeof cursor !== 'string' || cursor === '') fields['cursor'] = 'invalid';
    else query['cursor'] = cursor;
  }
  if (Object.keys(fields).length > 0) throw invalid(fields);
  return query;
}

/** Girdiyi doğrular ve `Idempotency-Key` değerini sabitler. Geçersiz girdide istek gönderilmez. */
export function prepareWalletChange(input: SpendCurrencyInput): { body: WalletChangeBody; idempotencyKey: string } {
  const fields: Record<string, string> = {};
  const { currency, amount, reference, idempotencyKey = uuidV4() } = input ?? ({} as SpendCurrencyInput);
  if (typeof currency !== 'string' || currency.trim() === '') fields['currency'] = 'invalid';
  if (!Number.isInteger(amount) || amount < 1 || amount > MAX_WALLET_AMOUNT) fields['amount'] = 'invalid';
  if (reference !== undefined && typeof reference !== 'string') fields['reference'] = 'invalid';
  if (typeof idempotencyKey !== 'string' || !IDEMPOTENCY_KEY_PATTERN.test(idempotencyKey)) fields['Idempotency-Key'] = 'invalid';
  if (Object.keys(fields).length > 0) throw invalid(fields);
  // JSON.stringify `undefined` alanları gövdeye yazmaz.
  return { body: { currency, amount, reference }, idempotencyKey };
}

/**
 * Bakiyeyi değiştiren isteği gönderir. Bütün denemelerde (429, 502–504, ağ hatası) aynı `Idempotency-Key` gider;
 * hata fırlatılırsa anahtar `MonaryoError.idempotencyKey` alanındadır.
 */
export async function sendWalletChange(http: HttpClient, path: string, body: WalletChangeBody, idempotencyKey: string): Promise<WalletOperation> {
  try {
    const response = await http.requestVerified('POST', path, { body, idempotencyKey, retryNetworkErrors: true });
    return { ...parseWalletBody(() => parseWalletOperation(response.body)), verification: response.verification };
  } catch (error) {
    if (error instanceof MonaryoError) error.idempotencyKey = idempotencyKey;
    throw error;
  }
}

/** Defter sayfasını okur. */
export async function fetchWalletPage(http: HttpClient, path: string, query: Record<string, string>): Promise<WalletTransactionPage> {
  const response = await http.requestVerified('GET', `${path}/transactions`, { query });
  return { ...parseWalletBody(() => parseWalletPage(response.body)), verification: response.verification };
}

export function parseWalletBody<T>(parse: () => T): T {
  try {
    return parse();
  } catch (error) {
    if (error instanceof ParseError) {
      throw new MonaryoError({ code: 'unexpected_response', status: 200, message: `Monaryo: beklenmeyen yanıt şekli (${error.message})`, cause: error });
    }
    throw error;
  }
}
