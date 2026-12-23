import type { Spec } from '../specs/NativeMonaryoReactNative';
import customerInfoFixture from './fixtures/customerInfo.json';
import offeringsFixture from './fixtures/offerings.json';
import offersFixture from './fixtures/offers.json';

/** React Native'in yerel promise reddini taklit eden hata (code + userInfo). */
export function nativeError(code: string, message: string, userInfo?: Record<string, unknown>): Error {
  return Object.assign(new Error(message), { code, userInfo: userInfo ?? null });
}

export function customerInfoJson(overrides: Record<string, unknown> = {}): string {
  return JSON.stringify({ ...customerInfoFixture, ...overrides });
}

export const offeringsJson = JSON.stringify(offeringsFixture);

export const offersJson = JSON.stringify(offersFixture);

/** Sözleşme 3.10 biçimindeki köprü yanıtları. */
export const walletFixture = {
  appUserId: 'user_42',
  balances: [
    { currency: 'coins', name: 'Coins', balance: 0 },
    { currency: 'gems', name: 'Gems', balance: 350, updatedAt: '2026-12-12T09:30:00Z' },
  ],
  verification: 'verified',
};

export const walletOperationFixture = {
  appUserId: 'user_42',
  transaction: { id: 't1', currency: 'gems', amount: -50, reason: 'spend', balanceAfter: 300, reference: 'sword', createdAt: '2026-12-12T09:31:00Z' },
  balance: { currency: 'gems', balance: 300 },
  verification: 'verified',
};

type Mocked<T> = { [K in keyof T]: T[K] extends (...args: infer A) => infer R ? jest.Mock<R, A> : T[K] };

export interface FakeNative
  extends Mocked<Omit<Spec, 'onCustomerInfoUpdated' | 'onFlowNotificationsRequested' | 'onPurchaseIntent' | 'getConstants'>> {
  onCustomerInfoUpdated: jest.Mock<{ remove: () => void }, [(value: string) => void]>;
  onFlowNotificationsRequested: jest.Mock<{ remove: () => void }, [(value: string) => void]>;
  /** Yerel tarafın `onFlowNotificationsRequested` olayını yayar. */
  requestFlowNotifications(requestId: string): void;
  flowNotificationListenerCount(): number;
  onPurchaseIntent: jest.Mock<{ remove: () => void }, [(value: string) => void]>;
  /** Yerel tarafın `onPurchaseIntent` olayını yayar. */
  emitPurchaseIntent(event: { requestId: string; productIdentifier: string; winBackOfferIdentifier?: string | null }): void;
  purchaseIntentListenerCount(): number;
  /** Yerel tarafın `onCustomerInfoUpdated` olayını yayar. */
  emit(json: string): void;
  listenerCount(): number;
}

/** Yerel Turbo Module'ün sahte uygulaması; varsayılan olarak başarılı yanıtlar döndürür. */
export function createFakeNative(): FakeNative {
  const handlers = new Set<(value: string) => void>();
  const flowHandlers = new Set<(value: string) => void>();
  const intentHandlers = new Set<(value: string) => void>();
  let configured = false;
  const fake: FakeNative = {
    configure: jest.fn(
      async (
        _apiKey: string,
        _appUserId: string | null,
        _baseUrl: string | null,
        _consumables: ReadonlyArray<string>,
        _verification: string,
        _signingPublicKeys: ReadonlyArray<string>,
        _useTestStore: boolean,
        _observerMode: boolean,
        _androidStore: string,
        _handlesPurchaseIntents: boolean,
        _offlinePurchaseAccess: boolean | null,
      ) => {
        configured = true;
      },
    ),
    isConfigured: jest.fn(() => configured),
    setLogLevel: jest.fn(async (_level: string) => undefined),
    getAppUserId: jest.fn(async () => 'user_42'),
    isAnonymous: jest.fn(async () => false),
    getCustomerInfo: jest.fn(async (_forceRefresh: boolean) => customerInfoJson()),
    getOfferings: jest.fn(async (_placement: string | null) => offeringsJson),
    purchasePackage: jest.fn(async (_offeringIdentifier: string, _packageIdentifier: string, _offerJson: string | null) =>
      JSON.stringify({ customerInfo: JSON.parse(customerInfoJson()), productIdentifier: 'com.acme.premium.annual', transactionIdentifier: '2000000123' }),
    ),
    changeSubscription: jest.fn(
      async (_offeringIdentifier: string, _packageIdentifier: string, _replacementMode: string, _oldProductId: string | null) =>
        JSON.stringify({ customerInfo: JSON.parse(customerInfoJson()), productIdentifier: 'com.acme.premium.annual', transactionIdentifier: '2000000124' }),
    ),
    recordPurchase: jest.fn(async (_requestJson: string) => customerInfoJson()),
    restorePurchases: jest.fn(async (_syncWithAppStore: boolean) => customerInfoJson()),
    showInAppMessages: jest.fn(async () => undefined),
    deferStoreMessages: jest.fn(async () => undefined),
    getFlow: jest.fn(async (flowId: string) =>
      JSON.stringify({ id: flowId, version: 3, document: { schemaVersion: 1, defaultLocale: 'tr', screens: [], 'x-future': true } }),
    ),
    resolvePurchaseIntent: jest.fn((_requestId: string, _decision: string) => undefined),
    purchaseIntent: jest.fn(async (productIdentifier: string) =>
      JSON.stringify({ customerInfo: JSON.parse(customerInfoJson()), productIdentifier, transactionIdentifier: '2000000125' }),
    ),
    getOffers: jest.fn(async (_productId: string | null) => offersJson),
    presentOfferCodeRedemption: jest.fn(async (_offerJson: string | null) => undefined),
    presentPaywall: jest.fn(async (_offeringIdentifier: string | null, _placement: string | null) => JSON.stringify({ result: 'cancelled' })),
    presentCustomerCenter: jest.fn(async (_optionsJson: string) => JSON.stringify({ result: 'cancelled' })),
    presentFlow: jest.fn(async (_flowId: string, _handlesNotifications: boolean) =>
      JSON.stringify({ status: 'dismissed', answers: {}, lastScreenId: 'welcome' }),
    ),
    resolveFlowNotifications: jest.fn((_requestId: string, _granted: boolean) => undefined),
    logIn: jest.fn(async (appUserId: string) => JSON.stringify({ customerInfo: JSON.parse(customerInfoJson({ appUserId })), created: true })),
    logOut: jest.fn(async () => customerInfoJson({ appUserId: '$anon:9d7a0c4e-0000-4000-8000-000000000000', entitlements: {} })),
    redeemWebPurchase: jest.fn(async (_codeOrUrl: string) => customerInfoJson()),
    purchaseOnWeb: jest.fn(async (_offering: string, _pkg: string, _couponCode: string | null) => customerInfoJson()),
    isWebPurchaseAvailable: jest.fn(async (_offering: string, _pkg: string) => false),
    getWallet: jest.fn(async () => JSON.stringify(walletFixture)),
    getWalletTransactions: jest.fn(async (_queryJson: string) => JSON.stringify({ transactions: [], verification: 'verified' })),
    spendCurrency: jest.fn(async (_requestJson: string) => JSON.stringify(walletOperationFixture)),
    setAttributes: jest.fn(async (json: string) => JSON.stringify({ updated: Object.keys(JSON.parse(json)).length, deleted: 0, ignored: [] })),
    collectAppleAdsAttribution: jest.fn(async () => 'pending'),
    setPaywallVariables: jest.fn(async (_json: string) => undefined),
    onCustomerInfoUpdated: jest.fn((handler: (value: string) => void) => {
      handlers.add(handler);
      return { remove: () => handlers.delete(handler) };
    }),
    onFlowNotificationsRequested: jest.fn((handler: (value: string) => void) => {
      flowHandlers.add(handler);
      return { remove: () => flowHandlers.delete(handler) };
    }),
    onPurchaseIntent: jest.fn((handler: (value: string) => void) => {
      intentHandlers.add(handler);
      return { remove: () => intentHandlers.delete(handler) };
    }),
    emitPurchaseIntent(event) {
      for (const handler of [...intentHandlers]) handler(JSON.stringify(event));
    },
    purchaseIntentListenerCount() {
      return intentHandlers.size;
    },
    requestFlowNotifications(requestId: string) {
      for (const handler of [...flowHandlers]) handler(requestId);
    },
    flowNotificationListenerCount() {
      return flowHandlers.size;
    },
    emit(json: string) {
      for (const handler of [...handlers]) handler(json);
    },
    listenerCount() {
      return handlers.size;
    },
  };
  return fake;
}

/** Bekleyen mikro görevlerin (promise zincirlerinin) çalışmasını sağlar. */
export async function flushPromises(): Promise<void> {
  for (let index = 0; index < 5; index += 1) await Promise.resolve();
}
