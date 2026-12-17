import { attributesPath, parseSetAttributesResponse, validateAttributes } from './attributes.js';
import { MonaryoError } from './errors.js';
import { HttpClient, type FetchLike } from './http.js';
import { ParseError, parseManagementSession, parseSubscriberResponse, parseWallet } from './parse.js';
import { fetchWalletPage, prepareWalletChange, sendWalletChange, walletPath, walletTransactionsQuery } from './wallet.js';
import { webRedemptionCode } from './web-redemption.js';
import type {
  CustomerInfo,
  ManagementSession,
  SetAttributesResult,
  SpendCurrencyInput,
  SubscriberAttributes,
  Wallet,
  WalletOperation,
  WalletTransactionPage,
  WalletTransactionsOptions,
  WebLinkUrl,
} from './types.js';

export interface MonaryoServerConfig {
  /** Gizli anahtar (`msk_…`). Herkese açık anahtar (`mpk_…`) reddedilir. */
  secretKey: string;
  /** Varsayılan `https://api.monaryo.com`. */
  baseUrl?: string;
  /** Özel `fetch` uygulaması. Varsayılan `globalThis.fetch`. */
  fetch?: FetchLike;
  /** İstek zaman aşımı; varsayılan 15000 ms. */
  timeoutMs?: number;
  /** Yeniden denemelerde üstel geri çekilmenin taban süresi; varsayılan 500 ms. */
  retryBaseDelayMs?: number;
}

export interface GrantCurrencyInput extends SpendCurrencyInput {
  /** Yalnız konsolda görünen not, en çok 500 karakter; yanıtlarda dönmez. */
  note?: string;
}

export interface RevokeCurrencyInput extends GrantCurrencyInput {
  /** Varsayılan `adjustment`. */
  reason?: 'adjustment' | 'expire';
}

function assertSecretKey(secretKey: unknown): string {
  if (typeof secretKey !== 'string' || secretKey.trim() === '') {
    throw new MonaryoError({ code: 'invalid_api_key', status: 0, message: 'Monaryo: secretKey gerekli' });
  }
  if (secretKey.startsWith('mpk_')) {
    throw new MonaryoError({
      code: 'public_key_not_allowed',
      status: 0,
      message: 'Monaryo: sunucu SDK\'sı gizli anahtar (msk_) ister; herkese açık anahtar (mpk_) kullanılamaz',
    });
  }
  if (!secretKey.startsWith('msk_')) {
    throw new MonaryoError({ code: 'invalid_api_key', status: 0, message: 'Monaryo: secretKey "msk_" ile başlamalı' });
  }
  return secretKey;
}

/** Node sunucuları için Monaryo istemcisi (gizli anahtar). */
export class MonaryoServer {
  private readonly http: HttpClient;

  constructor(config: MonaryoServerConfig) {
    this.http = new HttpClient({
      apiKey: assertSecretKey(config?.secretKey),
      platform: 'server',
      baseUrl: config.baseUrl,
      fetch: config.fetch,
      timeoutMs: config.timeoutMs,
      retryBaseDelayMs: config.retryBaseDelayMs,
    });
  }

  /**
   * Abonenin haklarını döndürür. Gizli anahtarla yapılan bu çağrı aboneyi oluşturmaz;
   * abone yoksa (`404`) `null` döner.
   */
  async getSubscriber(appUserId: string): Promise<CustomerInfo | null> {
    assertServerAppUserId(appUserId);
    let body: unknown;
    try {
      body = await this.http.request('GET', `/sdk/v1/subscribers/${encodeURIComponent(appUserId)}`);
    } catch (error) {
      if (error instanceof MonaryoError && error.status === 404) return null;
      throw error;
    }
    return parseOrThrow(() => parseSubscriberResponse(body));
  }

  /**
   * Abonenin özniteliklerini yazar (sözleşme bölüm 3.5; istemciyle aynı uç, gizli anahtarla).
   * Değeri `null` olan öznitelik silinir; doğrulama kuralları istemci SDK'sıyla aynıdır.
   *
   * @throws {MonaryoError} Doğrulama hatasında `validation_failed` (status 0).
   */
  async setAttributes(appUserId: string, attributes: SubscriberAttributes): Promise<SetAttributesResult> {
    assertServerAppUserId(appUserId);
    const body = await this.http.request('POST', attributesPath(appUserId), { body: { attributes: validateAttributes(attributes) } });
    return parseOrThrow(() => parseSetAttributesResponse(body));
  }

  /**
   * Web aboneliğinin yönetim adresini oluşturur (sözleşme 3.11.4): iptal, kart güncelleme ve faturalar. Dönen adres
   * kişiye özeldir; yalnız kendi oturumunuzla doğruladığınız kullanıcıya, kendi `appUserId` değeriyle verin.
   *
   * @throws {MonaryoError} Web aboneliği yoksa `no_web_subscription` (404); `returnUrl` tam bir adres değilse
   *   `validation_failed` (status 0).
   */
  async createManagementSession(appUserId: string, options: { returnUrl: string }): Promise<ManagementSession> {
    assertServerAppUserId(appUserId);
    const returnUrl = options?.returnUrl;
    if (typeof returnUrl !== 'string' || !/^https?:\/\/[^/\s]/i.test(returnUrl)) {
      throw new MonaryoError({ code: 'validation_failed', status: 0, message: 'Monaryo: returnUrl tam bir https adresi olmalı', fields: { returnUrl: 'invalid' } });
    }
    const body = await this.http.request('POST', `/sdk/v1/subscribers/${encodeURIComponent(appUserId)}/management-session`, { body: { returnUrl } });
    return parseOrThrow(() => parseManagementSession(body));
  }

  /**
   * Kimlikli satın alma bağlantısı için kullanıcıya özel, imzalı ve süreli adres üretir (sözleşme 4.7). Adresi yalnız kendi
   * oturumunuzla doğruladığınız kullanıcıya verin.
   *
   * @param options.expiresInSeconds 300–2.592.000; verilmezse 24 saat.
   * @throws {MonaryoError} Bağlantı yoksa `web_link_not_found` (404); bağlantı anonimse `web_link_anonymous` (409).
   */
  async createWebLinkUrl(linkId: string, options: { appUserId: string; expiresInSeconds?: number }): Promise<WebLinkUrl> {
    assertServerAppUserId(options?.appUserId);
    const request: Record<string, unknown> = { appUserId: options.appUserId };
    if (options.expiresInSeconds !== undefined) request['expiresInSeconds'] = options.expiresInSeconds;
    const body = await this.http.request('POST', `/server/v1/web-links/${encodeURIComponent(linkId)}/urls`, { body: request });
    return parseOrThrow(() => parseManagementSession(body));
  }

  /**
   * Anonim web satın almasını kullanıcıya bağlar (sözleşme 3.16). Kodu kaybolan alıcı için kod yerine ödeme oturumunun
   * kimliği verilebilir; alıcının kim olduğunu siz doğrulamalısınız.
   *
   * @throws {MonaryoError} `redemption_code_invalid`, `redemption_code_expired`, `redemption_code_used`, `checkout_not_found`
   *   ya da `checkout_not_completed`; kod yoksa istek gönderilmeden `validation_failed` (status 0).
   */
  async redeemWebPurchase(appUserId: string, purchase: { code: string } | { checkoutId: string }): Promise<CustomerInfo> {
    assertServerAppUserId(appUserId);
    const proof = 'checkoutId' in purchase ? { checkoutId: purchase.checkoutId } : { code: webRedemptionCode(purchase.code) };
    const body = await this.http.request('POST', '/server/v1/web-redemptions', { body: { appUserId, ...proof }, retryNetworkErrors: true });
    return parseOrThrow(() => parseSubscriberResponse(body));
  }

  /**
   * Abonenin cüzdanını okur (sözleşme 3.10.1). Gizli anahtar aboneyi oluşturmaz.
   *
   * @throws {MonaryoError} Abone yoksa `subscriber_not_found` (404); diğer cüzdan yöntemlerinde de aynıdır.
   */
  async getWallet(appUserId: string): Promise<Wallet> {
    assertServerAppUserId(appUserId);
    const response = await this.http.requestVerified('GET', walletPath('/server/v1', appUserId));
    return { ...parseOrThrow(() => parseWallet(response.body)), verification: response.verification };
  }

  /** Abonenin cüzdan hareketlerini yeniden eskiye sayfalar (sözleşme 3.10.3). */
  async getWalletTransactions(appUserId: string, options: WalletTransactionsOptions = {}): Promise<WalletTransactionPage> {
    assertServerAppUserId(appUserId);
    return fetchWalletPage(this.http, walletPath('/server/v1', appUserId), walletTransactionsQuery(options));
  }

  /**
   * Abonenin cüzdanından harcar. Uygulamadan harcamaya kapalı para birimlerinde de çalışır.
   *
   * Yazma yöntemlerinde `Idempotency-Key` çağrı başına bir kez üretilir. Sürecin yeniden başlamasına dayanıklı olması
   * için işinize özgü kararlı bir `idempotencyKey` (ör. sipariş kimliği) verin.
   */
  spendCurrency(appUserId: string, input: SpendCurrencyInput): Promise<WalletOperation> {
    return this.changeWallet(appUserId, 'spend', input);
  }

  /**
   * Abonenin cüzdanına sanal para ekler (sözleşme 4.5).
   *
   * @throws {MonaryoError} Cüzdan üst sınırı aşılırsa `balance_limit_exceeded`.
   */
  grantCurrency(appUserId: string, input: GrantCurrencyInput): Promise<WalletOperation> {
    return this.changeWallet(appUserId, 'grant', input, { note: input?.note });
  }

  /**
   * Abonenin cüzdanından sanal para geri alır (sözleşme 4.5).
   *
   * @throws {MonaryoError} Bakiyeden fazlası istenirse `insufficient_balance`; bakiye değişmez.
   */
  revokeCurrency(appUserId: string, input: RevokeCurrencyInput): Promise<WalletOperation> {
    return this.changeWallet(appUserId, 'revoke', input, { note: input?.note, reason: input?.reason });
  }

  private async changeWallet(
    appUserId: string,
    action: 'spend' | 'grant' | 'revoke',
    input: SpendCurrencyInput,
    extra: { note?: string | undefined; reason?: string | undefined } = {},
  ): Promise<WalletOperation> {
    assertServerAppUserId(appUserId);
    const { body, idempotencyKey } = prepareWalletChange(input);
    return sendWalletChange(this.http, `${walletPath('/server/v1', appUserId)}/${action}`, { ...body, ...extra }, idempotencyKey);
  }
}

function assertServerAppUserId(appUserId: unknown): asserts appUserId is string {
  if (typeof appUserId !== 'string' || appUserId.length === 0 || appUserId.length > 128) {
    throw new MonaryoError({ code: 'invalid_app_user_id', status: 0, message: 'Monaryo: appUserId 1–128 karakter olmalı' });
  }
}

function parseOrThrow<T>(parse: () => T): T {
  try {
    return parse();
  } catch (error) {
    if (error instanceof ParseError) {
      throw new MonaryoError({ code: 'unexpected_response', status: 200, message: `Monaryo: beklenmeyen yanıt şekli (${error.message})`, cause: error });
    }
    throw error;
  }
}
