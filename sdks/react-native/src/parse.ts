import { MonaryoError, MonaryoErrorCode, normalizeErrorCode } from './errors';
import type {
  AppleAdsAttributionStatus,
  CustomerInfo,
  EntitlementInfo,
  FlowResult,
  LogInResult,
  MonaryoFlow,
  NonSubscriptionTransaction,
  OfferKind,
  Offering,
  Offerings,
  Package,
  PackageType,
  PeriodType,
  PresentationOutcome,
  PresentationResult,
  PurchaseIntent,
  PurchaseResult,
  SetAttributesResult,
  Store,
  StoreOffer,
  StoreProduct,
  SubscriptionInfo,
  SubscriptionStatus,
  VerificationResult,
  Wallet,
  WalletOperation,
  WalletTransaction,
  WalletTransactionPage,
} from './types';

type JsonObject = Record<string, unknown>;

/** Yerel katmandan gelen JSON beklenen biçimde değilse fırlatılır; `unexpected_response` olarak raporlanır. */
class PayloadError extends Error {}

function fail(path: string, expected: string): never {
  throw new PayloadError(`${path}: ${expected} bekleniyordu`);
}

function isObject(value: unknown): value is JsonObject {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function object(value: unknown, path: string): JsonObject {
  return isObject(value) ? value : fail(path, 'nesne');
}

function string(value: unknown, path: string): string {
  return typeof value === 'string' ? value : fail(path, 'metin');
}

function optionalString(value: unknown, path: string): string | null {
  if (value === undefined || value === null) return null;
  return string(value, path);
}

function boolean(value: unknown, path: string, fallback?: boolean): boolean {
  if (typeof value === 'boolean') return value;
  if ((value === undefined || value === null) && fallback !== undefined) return fallback;
  return fail(path, 'mantıksal değer');
}

function number(value: unknown, path: string): number {
  return typeof value === 'number' && Number.isFinite(value) ? value : fail(path, 'sayı');
}

function optionalNumber(value: unknown, path: string): number | null {
  if (value === undefined || value === null) return null;
  return number(value, path);
}

function array(value: unknown, path: string): unknown[] {
  if (value === undefined || value === null) return [];
  return Array.isArray(value) ? value : fail(path, 'dizi');
}

const STORES: ReadonlySet<string> = new Set(['apple', 'google', 'amazon', 'stripe', 'paddle', 'iyzico', 'promotional', 'test']);
const PERIOD_TYPES: ReadonlySet<string> = new Set(['normal', 'trial', 'intro']);
const STATUSES: ReadonlySet<string> = new Set(['active', 'in_grace_period', 'in_billing_retry', 'paused', 'expired', 'revoked']);
const VERIFICATION_RESULTS: ReadonlySet<string> = new Set(['notRequested', 'verified', 'failed']);
const OFFER_KINDS: ReadonlySet<string> = new Set(['promotional', 'win_back', 'offer_code', 'developer_offer']);
const OUTCOMES: ReadonlySet<string> = new Set(['purchased', 'restored', 'cancelled', 'error']);

// İleriye uyum: sözleşmeye sonradan eklenen değerler hata değil `unknown` olur.
function store(value: unknown): Store {
  return typeof value === 'string' && STORES.has(value) ? (value as Store) : 'unknown';
}

function periodType(value: unknown): PeriodType {
  if (value === undefined || value === null) return 'normal';
  return typeof value === 'string' && PERIOD_TYPES.has(value) ? (value as PeriodType) : 'unknown';
}

function subscriptionStatus(value: unknown): SubscriptionStatus {
  return typeof value === 'string' && STATUSES.has(value) ? (value as SubscriptionStatus) : 'unknown';
}

// Alan yoksa (1.0.0 yerel SDK'sı, eski önbellek) ya da tanınmıyorsa doğrulama istenmemiş sayılır.
function verificationResult(value: unknown): VerificationResult {
  return typeof value === 'string' && VERIFICATION_RESULTS.has(value) ? (value as VerificationResult) : 'notRequested';
}

function offerKind(value: unknown): OfferKind {
  return typeof value === 'string' && OFFER_KINDS.has(value) ? (value as OfferKind) : 'unknown';
}

function entitlement(value: unknown, path: string): EntitlementInfo {
  const raw = object(value, path);
  return {
    identifier: string(raw.identifier, `${path}.identifier`),
    isActive: boolean(raw.isActive, `${path}.isActive`),
    productId: string(raw.productId, `${path}.productId`),
    store: store(raw.store),
    periodType: periodType(raw.periodType),
    purchasedAt: optionalString(raw.purchasedAt, `${path}.purchasedAt`),
    expiresAt: optionalString(raw.expiresAt, `${path}.expiresAt`),
    willRenew: boolean(raw.willRenew, `${path}.willRenew`, false),
    isSandbox: boolean(raw.isSandbox, `${path}.isSandbox`, false),
    billingIssueDetectedAt: optionalString(raw.billingIssueDetectedAt, `${path}.billingIssueDetectedAt`),
    unsubscribeDetectedAt: optionalString(raw.unsubscribeDetectedAt, `${path}.unsubscribeDetectedAt`),
    isProvisional: boolean(raw.isProvisional, `${path}.isProvisional`, false),
  };
}

function subscription(value: unknown, path: string): SubscriptionInfo {
  const raw = object(value, path);
  return {
    productId: string(raw.productId, `${path}.productId`),
    store: store(raw.store),
    status: subscriptionStatus(raw.status),
    periodType: periodType(raw.periodType),
    purchasedAt: optionalString(raw.purchasedAt, `${path}.purchasedAt`),
    originalPurchasedAt: optionalString(raw.originalPurchasedAt, `${path}.originalPurchasedAt`),
    expiresAt: optionalString(raw.expiresAt, `${path}.expiresAt`),
    willRenew: boolean(raw.willRenew, `${path}.willRenew`, false),
    isSandbox: boolean(raw.isSandbox, `${path}.isSandbox`, false),
    priceMicros: optionalNumber(raw.priceMicros, `${path}.priceMicros`),
    currency: optionalString(raw.currency, `${path}.currency`),
  };
}

function nonSubscription(value: unknown, path: string): NonSubscriptionTransaction {
  const raw = object(value, path);
  return {
    productId: string(raw.productId, `${path}.productId`),
    store: store(raw.store),
    purchasedAt: optionalString(raw.purchasedAt, `${path}.purchasedAt`),
    transactionId: optionalString(raw.transactionId, `${path}.transactionId`),
    isSandbox: boolean(raw.isSandbox, `${path}.isSandbox`, false),
  };
}

function customerInfoFromObject(value: unknown, path: string): CustomerInfo {
  const raw = object(value, path);
  // Sunucu yanıtı `{ subscriber: … }` sarmalıyla da gelebilir.
  const body = isObject(raw.subscriber) ? raw.subscriber : raw;
  const appUserId = string(body.appUserId, `${path}.appUserId`);
  const entitlementsRaw = body.entitlements === undefined || body.entitlements === null ? {} : object(body.entitlements, `${path}.entitlements`);
  const entitlements: Record<string, EntitlementInfo> = {};
  const activeEntitlements: Record<string, EntitlementInfo> = {};
  for (const [key, item] of Object.entries(entitlementsRaw)) {
    const parsed = entitlement(item, `${path}.entitlements.${key}`);
    entitlements[key] = parsed;
    if (parsed.isActive) activeEntitlements[key] = parsed;
  }
  return {
    appUserId,
    originalAppUserId: optionalString(body.originalAppUserId, `${path}.originalAppUserId`) ?? appUserId,
    firstSeenAt: optionalString(body.firstSeenAt, `${path}.firstSeenAt`),
    requestedAt: optionalString(body.requestedAt, `${path}.requestedAt`),
    managementUrl: optionalString(body.managementUrl, `${path}.managementUrl`) || null,
    entitlements,
    activeEntitlements,
    subscriptions: array(body.subscriptions, `${path}.subscriptions`).map((item, index) => subscription(item, `${path}.subscriptions[${index}]`)),
    nonSubscriptions: array(body.nonSubscriptions, `${path}.nonSubscriptions`).map((item, index) =>
      nonSubscription(item, `${path}.nonSubscriptions[${index}]`),
    ),
    verification: verificationResult(body.verification ?? raw.verification),
    hasProvisionalEntitlements: Object.values(activeEntitlements).some((item) => item.isProvisional),
  };
}

const PACKAGE_TYPES: Readonly<Record<string, PackageType>> = {
  $annual: 'annual',
  $six_month: 'six_month',
  $three_month: 'three_month',
  $two_month: 'two_month',
  $monthly: 'monthly',
  $weekly: 'weekly',
  $lifetime: 'lifetime',
};

/** Sözleşmedeki hazır paket kimliğinden paket tipini türetir. */
export function packageTypeFor(identifier: string): PackageType {
  return PACKAGE_TYPES[identifier] ?? 'custom';
}

function storeProduct(value: unknown, path: string): StoreProduct {
  const raw = object(value, path);
  const isTestStoreProduct = boolean(raw.isTestStoreProduct, `${path}.isTestStoreProduct`, false);
  return {
    identifier: string(raw.identifier, `${path}.identifier`),
    title: optionalString(raw.title, `${path}.title`) ?? '',
    description: optionalString(raw.description, `${path}.description`) ?? '',
    price: number(raw.price, `${path}.price`),
    priceString: string(raw.priceString, `${path}.priceString`),
    priceMicros: number(raw.priceMicros, `${path}.priceMicros`),
    currencyCode: optionalString(raw.currencyCode, `${path}.currencyCode`),
    subscriptionPeriod: optionalString(raw.subscriptionPeriod, `${path}.subscriptionPeriod`),
    basePlanId: optionalString(raw.basePlanId, `${path}.basePlanId`),
    isTestStoreProduct,
    hasPrice: !isTestStoreProduct,
  };
}

function packageFrom(value: unknown, offeringIdentifier: string, path: string): Package {
  const raw = object(value, path);
  const identifier = string(raw.identifier, `${path}.identifier`);
  return Object.freeze({
    identifier,
    packageType: packageTypeFor(identifier),
    offeringIdentifier,
    product: Object.freeze(storeProduct(raw.product, `${path}.product`)),
  });
}

function offering(value: unknown, path: string): Offering {
  const raw = object(value, path);
  const identifier = string(raw.identifier, `${path}.identifier`);
  const packages = array(raw.availablePackages, `${path}.availablePackages`).map((item, index) =>
    packageFrom(item, identifier, `${path}.availablePackages[${index}]`),
  );
  const byType = (type: PackageType): Package | null => packages.find((item) => item.packageType === type) ?? null;
  return {
    identifier,
    description: optionalString(raw.description, `${path}.description`),
    metadata: isObject(raw.metadata) ? raw.metadata : {},
    availablePackages: packages,
    annual: byType('annual'),
    sixMonth: byType('six_month'),
    threeMonth: byType('three_month'),
    twoMonth: byType('two_month'),
    monthly: byType('monthly'),
    weekly: byType('weekly'),
    lifetime: byType('lifetime'),
  };
}

function decode<T>(json: unknown, what: string, build: (value: unknown) => T): T {
  try {
    if (typeof json !== 'string') fail(what, 'JSON metni');
    return build(JSON.parse(json) as unknown);
  } catch (error) {
    throw new MonaryoError({
      code: MonaryoErrorCode.UnexpectedResponse,
      message: `Monaryo: yerel modülden gelen ${what} çözülemedi (${error instanceof Error ? error.message : String(error)})`,
      cause: error,
    });
  }
}

export function parseCustomerInfo(json: unknown): CustomerInfo {
  return decode(json, 'CustomerInfo', (value) => customerInfoFromObject(value, 'customerInfo'));
}

export function parseOfferings(json: unknown): Offerings {
  return decode(json, 'Offerings', (value) => {
    const raw = object(value, 'offerings');
    const list = array(raw.offerings, 'offerings.offerings').map((item, index) => offering(item, `offerings.offerings[${index}]`));
    const all: Record<string, Offering> = {};
    for (const item of list) all[item.identifier] = item;
    const currentId = optionalString(raw.currentOfferingId, 'offerings.currentOfferingId');
    return { current: currentId ? (all[currentId] ?? null) : null, all };
  });
}

export function parsePurchaseResult(json: unknown): PurchaseResult {
  return decode(json, 'PurchaseResult', (value) => {
    const raw = object(value, 'purchase');
    return {
      customerInfo: customerInfoFromObject(raw.customerInfo, 'purchase.customerInfo'),
      productIdentifier: string(raw.productIdentifier, 'purchase.productIdentifier'),
      transactionIdentifier: string(raw.transactionIdentifier, 'purchase.transactionIdentifier'),
    };
  });
}

export function parseLogInResult(json: unknown): LogInResult {
  return decode(json, 'LogInResult', (value) => {
    const raw = object(value, 'logIn');
    return {
      customerInfo: customerInfoFromObject(raw.customerInfo, 'logIn.customerInfo'),
      created: boolean(raw.created, 'logIn.created', false),
    };
  });
}

export function parseSetAttributesResult(json: unknown): SetAttributesResult {
  return decode(json, 'SetAttributesResult', (value) => {
    const raw = object(value, 'attributes');
    return {
      updated: number(raw.updated, 'attributes.updated'),
      deleted: number(raw.deleted, 'attributes.deleted'),
      ignored: array(raw.ignored, 'attributes.ignored').map((item, index) => string(item, `attributes.ignored[${index}]`)),
    };
  });
}

const APPLE_ADS_STATUSES: ReadonlySet<string> = new Set(['pending', 'attributed', 'not_attributed']);

export function parseAppleAdsStatus(value: unknown): AppleAdsAttributionStatus {
  return typeof value === 'string' && APPLE_ADS_STATUSES.has(value) ? (value as AppleAdsAttributionStatus) : 'unknown';
}

function storeOffer(value: unknown, path: string): StoreOffer {
  const raw = object(value, path);
  return Object.freeze({
    store: store(raw.store),
    kind: offerKind(raw.kind),
    productId: string(raw.productId, `${path}.productId`),
    offerIdentifier: string(raw.offerIdentifier, `${path}.offerIdentifier`),
    displayName: optionalString(raw.displayName, `${path}.displayName`) ?? '',
    // Sunucu biçimi `eligible`, köprü biçimi `isEligible`; ikisi de kabul edilir.
    isEligible: boolean(raw.isEligible ?? raw.eligible, `${path}.isEligible`, false),
    requiresSignature: boolean(raw.requiresSignature, `${path}.requiresSignature`, false),
    code: optionalString(raw.code, `${path}.code`) || null,
    redemptionUrl: optionalString(raw.redemptionUrl, `${path}.redemptionUrl`) || null,
  });
}

export function parseOffers(json: unknown): StoreOffer[] {
  return decode(json, 'StoreOffer listesi', (value) => {
    const raw = object(value, 'offers');
    return array(raw.offers, 'offers.offers').map((item, index) => storeOffer(item, `offers.offers[${index}]`));
  });
}

export function parsePresentationResult(json: unknown): PresentationResult {
  return decode(json, 'PresentationResult', (value) => {
    const raw = object(value, 'presentation');
    const outcome = string(raw.result, 'presentation.result');
    if (!OUTCOMES.has(outcome)) fail('presentation.result', 'purchased | restored | cancelled | error');
    const customerInfo =
      raw.customerInfo === undefined || raw.customerInfo === null ? null : customerInfoFromObject(raw.customerInfo, 'presentation.customerInfo');
    let error: MonaryoError | null = null;
    if (outcome === 'error') {
      const rawError = isObject(raw.error) ? raw.error : {};
      const nativeCode = optionalString(rawError.code, 'presentation.error.code');
      const status = optionalNumber(rawError.status, 'presentation.error.status');
      const code = normalizeErrorCode(nativeCode, status);
      error = new MonaryoError({
        code,
        message: optionalString(rawError.message, 'presentation.error.message') ?? `Monaryo: ${code}`,
        status,
        traceId: optionalString(rawError.traceId, 'presentation.error.traceId'),
        nativeCode,
      });
    }
    return { result: outcome as PresentationOutcome, customerInfo, error };
  });
}

/** Yerel `onPurchaseIntent` olayı: yanıt bekleyen isteğin kimliği ve App Store'dan başlatılan satın alma. */
export function parsePurchaseIntentEvent(json: unknown): { requestId: string; intent: PurchaseIntent } {
  return decode(json, 'PurchaseIntent', (value) => {
    const raw = object(value, 'purchaseIntent');
    return {
      requestId: string(raw.requestId, 'purchaseIntent.requestId'),
      intent: Object.freeze({
        productIdentifier: string(raw.productIdentifier, 'purchaseIntent.productIdentifier'),
        winBackOfferIdentifier: optionalString(raw.winBackOfferIdentifier, 'purchaseIntent.winBackOfferIdentifier'),
      }),
    };
  });
}

const FLOW_STATUSES: ReadonlySet<string> = new Set(['completed', 'dismissed', 'error']);

/** `getFlow` yanıtı: `{ id, version, document }`; belge olduğu gibi taşınır. */
export function parseFlow(json: unknown): MonaryoFlow {
  return decode(json, 'MonaryoFlow', (value) => {
    const raw = object(value, 'flow');
    const version = number(raw.version, 'flow.version');
    if (!Number.isInteger(version) || version < 1) fail('flow.version', 'pozitif tamsayı');
    return { id: string(raw.id, 'flow.id'), version, document: object(raw.document, 'flow.document') };
  });
}

export function parseFlowResult(json: unknown): FlowResult {
  return decode(json, 'FlowResult', (value) => {
    const raw = object(value, 'flow');
    const status = string(raw.status, 'flow.status');
    if (!FLOW_STATUSES.has(status)) fail('flow.status', 'completed | dismissed | error');
    const answers: Record<string, readonly string[]> = {};
    if (raw.answers !== undefined && raw.answers !== null) {
      for (const [questionId, optionIds] of Object.entries(object(raw.answers, 'flow.answers'))) {
        answers[questionId] = Object.freeze(
          array(optionIds, `flow.answers.${questionId}`).map((item, index) => string(item, `flow.answers.${questionId}[${index}]`)),
        );
      }
    }
    let error: MonaryoError | null = null;
    if (status === 'error') {
      const rawError = isObject(raw.error) ? raw.error : {};
      const nativeCode = optionalString(rawError.code, 'flow.error.code');
      const errorStatus = optionalNumber(rawError.status, 'flow.error.status');
      const code = normalizeErrorCode(nativeCode, errorStatus);
      error = new MonaryoError({
        code,
        message: optionalString(rawError.message, 'flow.error.message') ?? `Monaryo: ${code}`,
        status: errorStatus,
        traceId: optionalString(rawError.traceId, 'flow.error.traceId'),
        nativeCode,
      });
    }
    return {
      status: status as FlowResult['status'],
      answers: Object.freeze(answers),
      lastScreenId: optionalString(raw.lastScreenId, 'flow.lastScreenId') ?? null,
      error,
    };
  });
}

/** Bakiyede yalnız güvenli tamsayı kabul edilir; sınırın dışındaki değer JavaScript'te sessizce yuvarlanmış olurdu. */
function safeInteger(value: unknown, path: string): number {
  return Number.isSafeInteger(value) ? (value as number) : fail(path, 'güvenli tamsayı');
}

function requiredArray(value: unknown, path: string): unknown[] {
  return Array.isArray(value) ? value : fail(path, 'dizi');
}

function walletTransaction(value: unknown, path: string): WalletTransaction {
  const raw = object(value, path);
  return {
    id: string(raw.id, `${path}.id`),
    currency: string(raw.currency, `${path}.currency`),
    amount: safeInteger(raw.amount, `${path}.amount`),
    reason: string(raw.reason, `${path}.reason`),
    balanceAfter: safeInteger(raw.balanceAfter, `${path}.balanceAfter`),
    reference: optionalString(raw.reference, `${path}.reference`),
    store: raw.store === undefined || raw.store === null ? null : store(raw.store),
    storeTransactionId: optionalString(raw.storeTransactionId, `${path}.storeTransactionId`),
    createdAt: string(raw.createdAt, `${path}.createdAt`),
  };
}

/** Köprüdeki cüzdan JSON'ları sözleşme 3.10 biçimindedir; `verification` alanı eklenir. */
export function parseWallet(json: unknown): Wallet {
  return decode(json, 'Wallet', (value) => {
    const raw = object(value, 'wallet');
    return {
      appUserId: string(raw.appUserId, 'wallet.appUserId'),
      balances: requiredArray(raw.balances, 'wallet.balances').map((item, index) => {
        const path = `wallet.balances[${index}]`;
        const balance = object(item, path);
        return {
          currency: string(balance.currency, `${path}.currency`),
          name: string(balance.name, `${path}.name`),
          balance: safeInteger(balance.balance, `${path}.balance`),
          updatedAt: optionalString(balance.updatedAt, `${path}.updatedAt`),
        };
      }),
      verification: verificationResult(raw.verification),
    };
  });
}

export function parseWalletTransactionPage(json: unknown): WalletTransactionPage {
  return decode(json, 'WalletTransactionPage', (value) => {
    const raw = object(value, 'page');
    return {
      transactions: requiredArray(raw.transactions, 'page.transactions').map((item, index) =>
        walletTransaction(item, `page.transactions[${index}]`),
      ),
      nextCursor: optionalString(raw.nextCursor, 'page.nextCursor'),
      verification: verificationResult(raw.verification),
    };
  });
}

export function parseWalletOperation(json: unknown): WalletOperation {
  return decode(json, 'WalletOperation', (value) => {
    const raw = object(value, 'operation');
    return {
      appUserId: string(raw.appUserId, 'operation.appUserId'),
      transaction: walletTransaction(raw.transaction, 'operation.transaction'),
      balance: safeInteger(object(raw.balance, 'operation.balance').balance, 'operation.balance.balance'),
      verification: verificationResult(raw.verification),
    };
  });
}

/** İki `CustomerInfo` değerinin `requestedAt` dışında aynı olup olmadığı; dinleyicilere gereksiz bildirim gitmesini önler. */
export function hasSameContent(a: CustomerInfo, b: CustomerInfo): boolean {
  return canonical({ ...a, requestedAt: null }) === canonical({ ...b, requestedAt: null });
}

/** Anahtar sırasından bağımsız JSON (Swift `JSONEncoder` sözlük sırasını korumaz). */
function canonical(value: unknown): string {
  if (Array.isArray(value)) return `[${value.map(canonical).join(',')}]`;
  if (isObject(value)) {
    return `{${Object.keys(value)
      .sort()
      .map((key) => `${JSON.stringify(key)}:${canonical(value[key])}`)
      .join(',')}}`;
  }
  return JSON.stringify(value) ?? 'null';
}
