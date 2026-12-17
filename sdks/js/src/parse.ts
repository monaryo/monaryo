import { isMonaryoError } from './errors.js';
import { parseFlowDocument } from './flow-document.js';
import { parsePaywallDocument } from './paywall-document.js';
import type {
  Checkout,
  CustomerInfo,
  EntitlementInfo,
  ExperimentAssignment,
  MonaryoFlow,
  NonSubscriptionTransaction,
  Offering,
  OfferingPaywall,
  PaywallExitOfferFrequency,
  Offerings,
  Package,
  PackageType,
  PeriodType,
  PlatformProductIds,
  Store,
  StoreOffer,
  StoreTransaction,
  SubscriptionInfo,
  SubscriptionStatus,
  Wallet,
  WalletOperation,
  WalletTransaction,
  WalletTransactionPage,
  WebProduct,
} from './types.js';

/** Yanıt şekli sözleşmeye uymadığında fırlatılır; çağıran uygun hata türüne çevirir. */
export class ParseError extends Error {
  override readonly name = 'ParseError';
}

type Json = Record<string, unknown>;

export function isObject(value: unknown): value is Json {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function asObject(value: unknown, path: string): Json {
  if (!isObject(value)) throw new ParseError(`${path} bir nesne olmalı`);
  return value;
}

function reqString(obj: Json, key: string, path: string): string {
  const value = obj[key];
  if (typeof value !== 'string') throw new ParseError(`${path}.${key} metin olmalı`);
  return value;
}

/** Eksik ya da `null` alanlar `null` olarak okunur. */
function optString(obj: Json, key: string, path: string): string | null {
  const value = obj[key];
  if (value === undefined || value === null) return null;
  if (typeof value !== 'string') throw new ParseError(`${path}.${key} metin ya da null olmalı`);
  return value;
}

function reqBoolean(obj: Json, key: string, path: string): boolean {
  const value = obj[key];
  if (typeof value !== 'boolean') throw new ParseError(`${path}.${key} boolean olmalı`);
  return value;
}

function optInteger(obj: Json, key: string, path: string): number | null {
  const value = obj[key];
  if (value === undefined || value === null) return null;
  if (typeof value !== 'number' || !Number.isInteger(value)) throw new ParseError(`${path}.${key} tamsayı olmalı`);
  return value;
}

/** Cüzdan tutarı. JS'in tam gösteremediği (±2^53−1 dışı) değer yuvarlanmış olabileceğinden reddedilir. */
export function reqSafeInteger(obj: Json, key: string, path: string): number {
  const value = obj[key];
  if (typeof value !== 'number' || !Number.isSafeInteger(value)) throw new ParseError(`${path}.${key} güvenli aralıkta bir tamsayı olmalı`);
  return value;
}

function reqArray(obj: Json, key: string, path: string): unknown[] {
  const value = obj[key];
  if (value === undefined || value === null) return [];
  if (!Array.isArray(value)) throw new ParseError(`${path}.${key} dizi olmalı`);
  return value;
}

// Mağaza, dönem ve durum değerleri ileride genişleyebileceği için çalışma zamanında
// yalnız metin olduğu doğrulanır; tipler sözleşmedeki değer kümesini belgeler.
const asStore = (value: string) => value as Store;
const asPeriodType = (value: string) => value as PeriodType;
const asStatus = (value: string) => value as SubscriptionStatus;

export function parseEntitlement(value: unknown, path: string): EntitlementInfo {
  const obj = asObject(value, path);
  return {
    identifier: reqString(obj, 'identifier', path),
    isActive: reqBoolean(obj, 'isActive', path),
    productId: reqString(obj, 'productId', path),
    store: asStore(reqString(obj, 'store', path)),
    periodType: asPeriodType(reqString(obj, 'periodType', path)),
    purchasedAt: reqString(obj, 'purchasedAt', path),
    expiresAt: optString(obj, 'expiresAt', path),
    willRenew: reqBoolean(obj, 'willRenew', path),
    isSandbox: reqBoolean(obj, 'isSandbox', path),
    billingIssueDetectedAt: optString(obj, 'billingIssueDetectedAt', path),
    unsubscribeDetectedAt: optString(obj, 'unsubscribeDetectedAt', path),
  };
}

export function parseEntitlements(value: unknown, path: string): Record<string, EntitlementInfo> {
  if (value === undefined || value === null) return {};
  const obj = asObject(value, path);
  const result: Record<string, EntitlementInfo> = {};
  for (const [key, entry] of Object.entries(obj)) {
    result[key] = parseEntitlement(entry, `${path}.${key}`);
  }
  return result;
}

function parseSubscription(value: unknown, path: string): SubscriptionInfo {
  const obj = asObject(value, path);
  return {
    productId: reqString(obj, 'productId', path),
    store: asStore(reqString(obj, 'store', path)),
    status: asStatus(reqString(obj, 'status', path)),
    periodType: asPeriodType(reqString(obj, 'periodType', path)),
    purchasedAt: reqString(obj, 'purchasedAt', path),
    originalPurchasedAt: reqString(obj, 'originalPurchasedAt', path),
    expiresAt: optString(obj, 'expiresAt', path),
    willRenew: reqBoolean(obj, 'willRenew', path),
    isSandbox: reqBoolean(obj, 'isSandbox', path),
    priceMicros: optInteger(obj, 'priceMicros', path),
    currency: optString(obj, 'currency', path),
  };
}

function parseNonSubscription(value: unknown, path: string): NonSubscriptionTransaction {
  const obj = asObject(value, path);
  return {
    productId: reqString(obj, 'productId', path),
    store: asStore(reqString(obj, 'store', path)),
    purchasedAt: reqString(obj, 'purchasedAt', path),
    transactionId: reqString(obj, 'transactionId', path),
    isSandbox: reqBoolean(obj, 'isSandbox', path),
  };
}

/** `subscriber` nesnesini `CustomerInfo` biçimine çevirir. */
export function parseSubscriber(value: unknown, path = 'subscriber'): CustomerInfo {
  const obj = asObject(value, path);
  const entitlements = parseEntitlements(obj['entitlements'], `${path}.entitlements`);
  const activeEntitlements: Record<string, EntitlementInfo> = {};
  for (const [key, entitlement] of Object.entries(entitlements)) {
    if (entitlement.isActive) activeEntitlements[key] = entitlement;
  }
  return {
    appUserId: reqString(obj, 'appUserId', path),
    originalAppUserId: reqString(obj, 'originalAppUserId', path),
    firstSeenAt: reqString(obj, 'firstSeenAt', path),
    requestedAt: reqString(obj, 'requestedAt', path),
    managementUrl: optString(obj, 'managementUrl', path),
    entitlements,
    activeEntitlements,
    subscriptions: reqArray(obj, 'subscriptions', path).map((s, i) => parseSubscription(s, `${path}.subscriptions[${i}]`)),
    nonSubscriptions: reqArray(obj, 'nonSubscriptions', path).map((s, i) =>
      parseNonSubscription(s, `${path}.nonSubscriptions[${i}]`),
    ),
    // Doğrulama sonucu yanıtı alan istemci tarafından yazılır; çözücü imza bilgisi görmez.
    verification: 'notRequested',
  };
}

/** `{ "subscriber": … }` yanıt gövdesini çözer. */
export function parseSubscriberResponse(body: unknown): CustomerInfo {
  return parseSubscriber(asObject(body, 'body')['subscriber']);
}

/** `identify` yanıtını (`{ subscriber, created }`) çözer. */
export function parseIdentifyResponse(body: unknown): { customerInfo: CustomerInfo; created: boolean } {
  const obj = asObject(body, 'body');
  const created = obj['created'];
  if (typeof created !== 'boolean') throw new ParseError('body.created boolean olmalı');
  return { customerInfo: parseSubscriber(obj['subscriber']), created };
}

const PACKAGE_TYPES: Record<string, PackageType> = {
  $annual: 'annual',
  $six_month: 'six_month',
  $three_month: 'three_month',
  $two_month: 'two_month',
  $monthly: 'monthly',
  $weekly: 'weekly',
  $lifetime: 'lifetime',
};

/** Paket kimliğinden paket türünü çıkarır; hazır kimliklerin dışındakiler `custom` olur. */
export function packageTypeOf(identifier: string): PackageType {
  return PACKAGE_TYPES[identifier] ?? 'custom';
}

function parsePlatformProductIds(value: unknown, path: string): PlatformProductIds {
  if (value === undefined || value === null) return {};
  const obj = asObject(value, path);
  const result: PlatformProductIds = {};
  for (const [store, productId] of Object.entries(obj)) {
    if (productId === null || productId === undefined) continue;
    if (typeof productId !== 'string') throw new ParseError(`${path}.${store} metin olmalı`);
    result[store] = productId;
  }
  return result;
}

/**
 * Paketin `products.web` alanını (sözleşme 3.11.1) çözer. Alan ek bilgidir: yoksa, `null` ise ya da beklenmeyen
 * biçimdeyse teklif bozulmaz, paket web'de satın alınamaz sayılır.
 */
function parseWebProduct(products: unknown): WebProduct | null {
  const web = isObject(products) ? products['web'] : null;
  if (!isObject(web)) return null;
  const { productId, provider, priceMicros, currency, period, trialPeriod } = web;
  if (typeof productId !== 'string' || productId === '' || typeof provider !== 'string' || typeof currency !== 'string') return null;
  if (typeof priceMicros !== 'number' || !Number.isSafeInteger(priceMicros) || priceMicros < 0) return null;
  return {
    productId,
    provider,
    priceMicros,
    currency,
    period: typeof period === 'string' && period !== '' ? period : null,
    trialPeriod: typeof trialPeriod === 'string' && trialPeriod !== '' ? trialPeriod : null,
  };
}

function parsePackage(value: unknown, offeringIdentifier: string, path: string): Package {
  const obj = asObject(value, path);
  const identifier = reqString(obj, 'identifier', path);
  const webProduct = parseWebProduct(obj['products']);
  return {
    identifier,
    packageType: packageTypeOf(identifier),
    offeringIdentifier,
    platformProductIds: parsePlatformProductIds(obj['platformProductIds'], `${path}.platformProductIds`),
    ...(webProduct ? { webProduct } : {}),
  };
}

/**
 * `offerings[].paywall` alanını çözer. Kapsayıcı alanlar (`id`, `version`, deney bilgisi) sözleşme v1'in parçası
 * olduğundan katı doğrulanır. Belge ayrı sürümlendiği için çözülemezse teklif bozulmaz: `document` `null` olur
 * ve neden `documentError` alanına yazılır (çizici bu durumda tipli hata fırlatır).
 */
function parseOfferingPaywall(value: unknown, path: string): OfferingPaywall {
  const obj = asObject(value, path);
  const version = obj['version'];
  if (typeof version !== 'number' || !Number.isInteger(version)) throw new ParseError(`${path}.version tamsayı olmalı`);
  const paywall: OfferingPaywall = { id: reqString(obj, 'id', path), version, document: null };
  const experimentId = optString(obj, 'experimentId', path);
  const variant = optString(obj, 'variant', path);
  if (experimentId !== null) paywall.experimentId = experimentId;
  if (variant !== null) paywall.variant = variant;
  const placement = optString(obj, 'placement', path);
  if (placement !== null) paywall.placement = placement;
  try {
    paywall.document = parsePaywallDocument(obj['document']);
  } catch (error) {
    if (!isMonaryoError(error)) throw error;
    paywall.documentError = {
      code: error.code === 'unsupported_paywall_schema' ? 'unsupported_paywall_schema' : 'invalid_paywall_document',
      message: error.message,
    };
  }
  return paywall;
}

/**
 * Paywall belgesinin başvurduğu öteki teklifleri (geri sayım bitişi, çıkış teklifi) bağlar. Bağlanan teklifler paywall'sız
 * kopyadır; nesne ağacında döngü oluşmaz ve `JSON.stringify` çalışır.
 */
function linkPaywallOfferings(offering: Offering, rawPaywall: unknown, all: Record<string, Offering>): void {
  const paywall = offering.paywall;
  if (!paywall?.document) return;
  const bare = (identifier: string): Offering | null => {
    const source = all[identifier];
    if (!source || source.packages.length === 0) return null;
    const { paywall: _paywall, ...rest } = source;
    return rest;
  };
  const link = (target: OfferingPaywall, ownId: string) => {
    for (const component of target.document?.components ?? []) {
      if (component.type !== 'countdown' || component.offeringId === undefined || component.offeringId === ownId) continue;
      const linked = bare(component.offeringId);
      if (linked) target.linkedOfferings = { [linked.identifier]: linked };
    }
  };
  link(paywall, offering.identifier);

  const raw = isObject(rawPaywall) ? rawPaywall['exitOffer'] : undefined;
  if (!isObject(raw) || typeof raw['offeringId'] !== 'string' || !isObject(raw['frequency'])) return;
  const target = bare(raw['offeringId']);
  if (!target) return;
  const { type, days } = raw['frequency'];
  const frequency: PaywallExitOfferFrequency | null =
    type === 'session' ? { type } : type === 'days' && typeof days === 'number' && days >= 1 ? { type, days } : null;
  // Tanınmayan sıklıkta sınır bilinemeyeceğinden ikinci ekran hiç gösterilmez.
  if (!frequency) return;
  let exitPaywall: OfferingPaywall = { id: paywall.id, version: paywall.version, document: paywall.document };
  if (raw['paywall'] !== undefined && raw['paywall'] !== null) {
    exitPaywall = parseOfferingPaywall(raw['paywall'], 'exitOffer.paywall');
    if (!exitPaywall.document) return;
  }
  if (paywall.placement !== undefined) exitPaywall.placement = paywall.placement;
  link(exitPaywall, target.identifier);
  paywall.exitOffer = { offering: { ...target, paywall: exitPaywall }, frequency };
}

function parseOffering(value: unknown, path: string): Offering {
  const obj = asObject(value, path);
  const identifier = reqString(obj, 'identifier', path);
  const metadata = obj['metadata'];
  const offering: Offering = {
    identifier,
    description: optString(obj, 'description', path) ?? '',
    metadata: isObject(metadata) ? metadata : {},
    packages: reqArray(obj, 'packages', path).map((p, i) => parsePackage(p, identifier, `${path}.packages[${i}]`)),
  };
  // Paywall yoksa alan hiç eklenmez (eski yanıtlarla birebir aynı sonuç).
  if (obj['paywall'] !== undefined && obj['paywall'] !== null) {
    offering.paywall = parseOfferingPaywall(obj['paywall'], `${path}.paywall`);
  }
  return offering;
}

function parseExperiment(value: unknown, path: string): ExperimentAssignment {
  const obj = asObject(value, path);
  return { id: reqString(obj, 'id', path), variant: reqString(obj, 'variant', path) };
}

/** `GET /sdk/v1/offerings` yanıtını çözer. */
export function parseOfferingsResponse(body: unknown): Offerings {
  const obj = asObject(body, 'body');
  const currentOfferingId = optString(obj, 'currentOfferingId', 'body');
  const all: Record<string, Offering> = {};
  const raw = reqArray(obj, 'offerings', 'body');
  raw.forEach((o, i) => {
    const offering = parseOffering(o, `body.offerings[${i}]`);
    all[offering.identifier] = offering;
  });
  for (const o of raw) {
    const offering = isObject(o) ? all[String(o['identifier'])] : undefined;
    if (offering?.paywall) linkPaywallOfferings(offering, (o as Record<string, unknown>)['paywall'], all);
  }
  const offerings: Offerings = {
    currentOfferingId,
    current: currentOfferingId !== null ? (all[currentOfferingId] ?? null) : null,
    all,
  };
  if (obj['experiment'] !== undefined && obj['experiment'] !== null) {
    offerings.experiment = parseExperiment(obj['experiment'], 'body.experiment');
  }
  return offerings;
}

function parseOffer(value: unknown, path: string): StoreOffer {
  const obj = asObject(value, path);
  return {
    store: asStore(reqString(obj, 'store', path)),
    kind: reqString(obj, 'kind', path),
    productId: reqString(obj, 'productId', path),
    offerIdentifier: reqString(obj, 'offerIdentifier', path),
    displayName: optString(obj, 'displayName', path) ?? '',
    isEligible: reqBoolean(obj, 'eligible', path),
    requiresSignature: obj['requiresSignature'] === undefined ? false : reqBoolean(obj, 'requiresSignature', path),
    code: optString(obj, 'code', path),
    redemptionUrl: optString(obj, 'redemptionUrl', path),
  };
}

/** `GET /sdk/v1/offers` yanıtını (`{ offers: [...] }`) çözer. */
export function parseOffersResponse(body: unknown): StoreOffer[] {
  const obj = asObject(body, 'body');
  return reqArray(obj, 'offers', 'body').map((o, i) => parseOffer(o, `body.offers[${i}]`));
}

function parseTransaction(value: unknown, path: string): StoreTransaction {
  const obj = asObject(value, path);
  const transactionId = reqString(obj, 'transactionId', path);
  return {
    store: asStore(reqString(obj, 'store', path)),
    environment: (optString(obj, 'environment', path) ?? 'sandbox') as StoreTransaction['environment'],
    productId: reqString(obj, 'productId', path),
    productType: optString(obj, 'productType', path) ?? 'subscription',
    transactionId,
    originalTransactionId: optString(obj, 'originalTransactionId', path) ?? transactionId,
    status: asStatus(reqString(obj, 'status', path)),
    purchasedAt: reqString(obj, 'purchasedAt', path),
    expiresAt: optString(obj, 'expiresAt', path),
    revokedAt: optString(obj, 'revokedAt', path),
    willRenew: obj['willRenew'] === undefined ? false : reqBoolean(obj, 'willRenew', path),
    priceMicros: optInteger(obj, 'priceMicros', path),
    currency: optString(obj, 'currency', path),
  };
}

/** `POST /sdk/v1/test-store/purchases` yanıtını (`{ subscriber, transaction }`) çözer. */
export function parseTestStorePurchaseResponse(body: unknown): { customerInfo: CustomerInfo; transaction: StoreTransaction } {
  const obj = asObject(body, 'body');
  return { customerInfo: parseSubscriber(obj['subscriber']), transaction: parseTransaction(obj['transaction'], 'body.transaction') };
}

/** `POST /sdk/v1/checkouts` ve `GET /sdk/v1/checkouts/{id}` yanıtını (`{ checkout, subscriber? }`) çözer. */
export function parseCheckoutResponse(body: unknown): { checkout: Checkout; customerInfo: CustomerInfo | null } {
  const root = asObject(body, 'body');
  const obj = asObject(root['checkout'], 'body.checkout');
  const path = 'body.checkout';
  const id = reqString(obj, 'id', path);
  if (id === '') throw new ParseError(`${path}.id boş olamaz`);
  const subscriber = root['subscriber'];
  return {
    checkout: {
      id,
      provider: reqString(obj, 'provider', path),
      status: reqString(obj, 'status', path),
      url: optString(obj, 'url', path),
      expiresAt: optString(obj, 'expiresAt', path),
      productId: reqString(obj, 'productId', path),
      transactionId: optString(obj, 'transactionId', path),
    },
    customerInfo: subscriber === undefined || subscriber === null ? null : parseSubscriber(subscriber),
  };
}

/** Yönetim oturumu yanıtını (sözleşme 3.11.4) çözer. */
export function parseManagementSession(body: unknown): { url: string; expiresAt: string } {
  const obj = asObject(body, 'body');
  return { url: reqString(obj, 'url', 'body'), expiresAt: reqString(obj, 'expiresAt', 'body') };
}

function parseWalletTransaction(value: unknown, path: string): WalletTransaction {
  const obj = asObject(value, path);
  return {
    id: reqString(obj, 'id', path),
    currency: reqString(obj, 'currency', path),
    amount: reqSafeInteger(obj, 'amount', path),
    reason: reqString(obj, 'reason', path),
    balanceAfter: reqSafeInteger(obj, 'balanceAfter', path),
    reference: optString(obj, 'reference', path),
    store: optString(obj, 'store', path) as Store | null,
    storeTransactionId: optString(obj, 'storeTransactionId', path),
    createdAt: reqString(obj, 'createdAt', path),
  };
}

/** Cüzdan yanıtı (sözleşme 3.10.1). Doğrulama sonucunu çağıran ekler. */
export function parseWallet(value: unknown): Omit<Wallet, 'verification'> {
  const obj = asObject(value, 'wallet');
  return {
    appUserId: reqString(obj, 'appUserId', 'wallet'),
    balances: reqArray(obj, 'balances', 'wallet').map((item, i) => {
      const path = `wallet.balances[${i}]`;
      const balance = asObject(item, path);
      return {
        currency: reqString(balance, 'currency', path),
        name: reqString(balance, 'name', path),
        balance: reqSafeInteger(balance, 'balance', path),
        updatedAt: optString(balance, 'updatedAt', path),
      };
    }),
  };
}

/** Harcama, ekleme ve geri alma yanıtı (sözleşme 3.10.2 ve 4.5). */
export function parseWalletOperation(value: unknown): Omit<WalletOperation, 'verification'> {
  const obj = asObject(value, 'operation');
  return {
    appUserId: reqString(obj, 'appUserId', 'operation'),
    transaction: parseWalletTransaction(obj['transaction'], 'operation.transaction'),
    balance: reqSafeInteger(asObject(obj['balance'], 'operation.balance'), 'balance', 'operation.balance'),
  };
}

/** Defter sayfası (sözleşme 3.10.3). */
export function parseWalletPage(value: unknown): Omit<WalletTransactionPage, 'verification'> {
  const obj = asObject(value, 'page');
  return {
    transactions: reqArray(obj, 'transactions', 'page').map((item, i) => parseWalletTransaction(item, `page.transactions[${i}]`)),
    nextCursor: optString(obj, 'nextCursor', 'page') || null,
  };
}

/**
 * `GET /sdk/v1/flows/{flowId}` yanıtı.
 *
 * @throws {MonaryoError} Belge çözülemezse `unsupported_flow_schema` ya da `invalid_flow_document`.
 */
export function parseFlowResponse(body: unknown): MonaryoFlow {
  const flow = asObject(asObject(body, 'yanıt')['flow'], 'flow');
  const version = optInteger(flow, 'version', 'flow');
  if (version === null) throw new ParseError('flow.version tamsayı olmalı');
  return { id: reqString(flow, 'id', 'flow'), version, document: parseFlowDocument(flow['document']) };
}
