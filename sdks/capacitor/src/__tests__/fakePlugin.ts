import type { PluginListenerHandle } from '@capacitor/core';

import type { MonaryoNativePlugin, NativeConfigureOptions, NativeOfferReference, NativeRecordAmazonPurchaseOptions, NativeRecordPurchaseOptions, NativeValue } from '../definitions';
import customerInfoFixture from './fixtures/customerInfo.json';
import offeringsFixture from './fixtures/offerings.json';

/** Capacitor'ın yerel reddini taklit eden hata (`CapacitorException`: code + data). */
export function nativeError(code: string, message: string, data?: Record<string, unknown>): Error {
  return Object.assign(new Error(message), { code, data: data ?? { code } });
}

export function customerInfoJson(overrides: Record<string, unknown> = {}): string {
  return JSON.stringify({ ...customerInfoFixture, ...overrides });
}

export const offeringsJson = JSON.stringify(offeringsFixture);

/** Yerel köprülerin ürettiği, sözleşme 3.8.1 biçimindeki teklif listesi (`eligible`). */
export const offersJson = JSON.stringify([
  {
    store: 'apple',
    kind: 'promotional',
    productId: 'com.acme.premium.annual',
    offerIdentifier: 'winback_50',
    displayName: 'Geri dönüş indirimi',
    eligible: true,
    requiresSignature: true,
  },
  {
    store: 'apple',
    kind: 'offer_code',
    productId: 'com.acme.premium.annual',
    offerIdentifier: 'SPRING',
    displayName: 'Bahar kodu',
    eligible: true,
    requiresSignature: false,
    code: 'SPRING2026',
    redemptionUrl: 'https://apps.apple.com/redeem?ctx=offercodes&id=1&code=SPRING2026',
  },
  { store: 'google', kind: 'future_kind', productId: 'premium_annual', offerIdentifier: 'x', eligible: false },
]);

const value = <T>(item: T): NativeValue<T> => ({ value: item });

type Handler = (event: NativeValue<string>) => void;

export interface FakePlugin {
  configure: jest.Mock<Promise<void>, [NativeConfigureOptions]>;
  getAppUserId: jest.Mock<Promise<NativeValue<string>>, []>;
  isAnonymous: jest.Mock<Promise<NativeValue<boolean>>, []>;
  getCustomerInfo: jest.Mock<Promise<NativeValue<string>>, [{ forceRefresh: boolean }]>;
  getOfferings: jest.Mock<Promise<NativeValue<string>>, [{ placement: string | null }]>;
  purchasePackage: jest.Mock<
    Promise<NativeValue<string>>,
    [{ offeringIdentifier: string; packageIdentifier: string; offer?: NativeOfferReference }]
  >;
  changeSubscription: jest.Mock<
    Promise<NativeValue<string>>,
    [{ offeringIdentifier: string; packageIdentifier: string; replacementMode: string; oldProductId: string | null }]
  >;
  recordPurchase: jest.Mock<Promise<NativeValue<string>>, [NativeRecordPurchaseOptions]>;
  recordAmazonPurchase: jest.Mock<Promise<NativeValue<string>>, [NativeRecordAmazonPurchaseOptions]>;
  getOffers: jest.Mock<Promise<NativeValue<string>>, [{ productId: string | null }]>;
  presentOfferCodeRedemption: jest.Mock<Promise<void>, [{ offer?: NativeOfferReference }]>;
  presentPaywall: jest.Mock<Promise<NativeValue<string>>, [{ offeringId: string | null; placement: string | null }]>;
  presentCustomerCenter: jest.Mock<
    Promise<NativeValue<string>>,
    [{ supportEmail: string | null; supportUrl: string | null; locale: string | null }]
  >;
  presentFlow: jest.Mock<
    Promise<NativeValue<string>>,
    [{ flowId: string; handlesNotifications: boolean; onRequestNotifications?: () => boolean | Promise<boolean> }]
  >;
  resolveFlowNotifications: jest.Mock<Promise<void>, [{ requestId: string; granted: boolean }]>;
  restorePurchases: jest.Mock<Promise<NativeValue<string>>, [{ syncWithAppStore: boolean }]>;
  setLogLevel: jest.Mock<Promise<void>, [{ level: string }]>;
  showInAppMessages: jest.Mock<Promise<void>, []>;
  deferStoreMessages: jest.Mock<Promise<void>, []>;
  getFlow: jest.Mock<Promise<NativeValue<string>>, [{ flowId: string }]>;
  resolvePurchaseIntent: jest.Mock<Promise<void>, [{ requestId: string; decision: string }]>;
  purchaseIntent: jest.Mock<Promise<NativeValue<string>>, [{ productIdentifier: string }]>;
  syncPurchases: jest.Mock<Promise<NativeValue<string>>, []>;
  logIn: jest.Mock<Promise<NativeValue<string>>, [{ appUserId: string }]>;
  logOut: jest.Mock<Promise<NativeValue<string>>, []>;
  redeemWebPurchase: jest.Mock<Promise<NativeValue<string>>, [{ codeOrUrl: string }]>;
  purchaseOnWeb: jest.Mock<Promise<NativeValue<string>>, [{ offeringIdentifier: string; packageIdentifier: string; couponCode: string | null }]>;
  isWebPurchaseAvailable: jest.Mock<Promise<NativeValue<boolean>>, [{ offeringIdentifier: string; packageIdentifier: string }]>;
  getWallet: jest.Mock<Promise<NativeValue<string>>, []>;
  getWalletTransactions: jest.Mock<Promise<NativeValue<string>>, [{ queryJson: string }]>;
  spendCurrency: jest.Mock<Promise<NativeValue<string>>, [{ requestJson: string }]>;
  setAttributes: jest.Mock<Promise<NativeValue<string>>, [{ attributesJson: string }]>;
  collectAppleAdsAttribution: jest.Mock<Promise<NativeValue<string>>, []>;
  setPaywallVariables: jest.Mock<Promise<void>, [{ variablesJson: string }]>;
  addListener: jest.Mock<Promise<PluginListenerHandle>, [string, Handler]>;
  removeAllListeners: jest.Mock<Promise<void>, []>;
  /** Yerel tarafın `customerInfoUpdated` olayını yayar. */
  emit(json: string): void;
  listenerCount(): number;
  /** Yerel tarafın `flowNotificationsRequested` olayını yayar. */
  requestFlowNotifications(requestId: string): void;
  flowListenerCount(): number;
  /** Yerel tarafın `purchaseIntentRequested` olayını yayar. */
  emitPurchaseIntent(event: unknown): void;
  purchaseIntentListenerCount(): number;
}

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

/** Yerel eklentinin sahte uygulaması; varsayılan olarak başarılı yanıtlar döndürür. */
export function createFakePlugin(): FakePlugin {
  const handlers = new Set<Handler>();
  const flowHandlers = new Set<Handler>();
  const intentHandlers = new Set<Handler>();
  const targets: Record<string, Set<Handler>> = { flowNotificationsRequested: flowHandlers, purchaseIntentRequested: intentHandlers };
  const fake: FakePlugin = {
    configure: jest.fn(async (_options: NativeConfigureOptions) => undefined),
    getAppUserId: jest.fn(async () => value('user_42')),
    isAnonymous: jest.fn(async () => value(false)),
    getCustomerInfo: jest.fn(async (_options: { forceRefresh: boolean }) => value(customerInfoJson())),
    getOfferings: jest.fn(async (_options: { placement: string | null }) => value(offeringsJson)),
    purchasePackage: jest.fn(async (_options: { offeringIdentifier: string; packageIdentifier: string }) =>
      value(
        JSON.stringify({
          customerInfo: JSON.parse(customerInfoJson()),
          productIdentifier: 'com.acme.premium.annual',
          transactionIdentifier: '2000000123',
        }),
      ),
    ),
    changeSubscription: jest.fn(async (_options: { offeringIdentifier: string; packageIdentifier: string; replacementMode: string; oldProductId: string | null }) =>
      value(
        JSON.stringify({
          customerInfo: JSON.parse(customerInfoJson()),
          productIdentifier: 'com.acme.premium.annual',
          transactionIdentifier: '2000000124',
        }),
      ),
    ),
    recordPurchase: jest.fn(async (_options: NativeRecordPurchaseOptions) => value(customerInfoJson())),
    recordAmazonPurchase: jest.fn(async (_options: NativeRecordAmazonPurchaseOptions) => value(customerInfoJson())),
    getOffers: jest.fn(async (_options: { productId: string | null }) => value(offersJson)),
    presentOfferCodeRedemption: jest.fn(async (_options: { offer?: NativeOfferReference }) => undefined),
    presentPaywall: jest.fn(async (_options: { offeringId: string | null; placement: string | null }) =>
      value(JSON.stringify({ result: 'purchased', customerInfo: JSON.parse(customerInfoJson()) })),
    ),
    presentCustomerCenter: jest.fn(async (_options: { supportEmail: string | null; supportUrl: string | null; locale: string | null }) =>
      value(JSON.stringify({ result: 'cancelled' })),
    ),
    presentFlow: jest.fn(async (_options: { flowId: string; handlesNotifications: boolean; onRequestNotifications?: () => boolean | Promise<boolean> }) =>
      value(JSON.stringify({ status: 'dismissed', answers: {}, lastScreenId: 'welcome' })),
    ),
    resolveFlowNotifications: jest.fn(async (_options: { requestId: string; granted: boolean }) => undefined),
    restorePurchases: jest.fn(async (_options: { syncWithAppStore: boolean }) => value(customerInfoJson())),
    setLogLevel: jest.fn(async (_options: { level: string }) => undefined),
    showInAppMessages: jest.fn(async () => undefined),
    deferStoreMessages: jest.fn(async () => undefined),
    getFlow: jest.fn(async ({ flowId }: { flowId: string }) => ({
      value: JSON.stringify({ id: flowId, version: 3, document: { schemaVersion: 1, defaultLocale: 'tr', screens: [], 'x-future': true } }),
    })),
    resolvePurchaseIntent: jest.fn(async (_options: { requestId: string; decision: string }) => undefined),
    purchaseIntent: jest.fn(async ({ productIdentifier }: { productIdentifier: string }) =>
      value(JSON.stringify({ customerInfo: JSON.parse(customerInfoJson()), productIdentifier, transactionIdentifier: '2000000125' })),
    ),
    syncPurchases: jest.fn(async () => value(customerInfoJson())),
    logIn: jest.fn(async ({ appUserId }: { appUserId: string }) =>
      value(JSON.stringify({ customerInfo: JSON.parse(customerInfoJson({ appUserId })), created: true })),
    ),
    logOut: jest.fn(async () => value(customerInfoJson({ appUserId: '$anon:9d7a0c4e-0000-4000-8000-000000000000', entitlements: {} }))),
    redeemWebPurchase: jest.fn(async (_options: { codeOrUrl: string }) => value(customerInfoJson())),
    purchaseOnWeb: jest.fn(async (_options: { offeringIdentifier: string; packageIdentifier: string; couponCode: string | null }) => value(customerInfoJson())),
    isWebPurchaseAvailable: jest.fn(async (_options: { offeringIdentifier: string; packageIdentifier: string }) => value(false)),
    getWallet: jest.fn(async () => value(JSON.stringify(walletFixture))),
    getWalletTransactions: jest.fn(async (_options: { queryJson: string }) => value(JSON.stringify({ transactions: [], verification: 'verified' }))),
    spendCurrency: jest.fn(async (_options: { requestJson: string }) => value(JSON.stringify(walletOperationFixture))),
    collectAppleAdsAttribution: jest.fn(async () => value('pending')),
    setPaywallVariables: jest.fn(async (_options: { variablesJson: string }) => undefined),
    setAttributes: jest.fn(async ({ attributesJson }: { attributesJson: string }) =>
      value(JSON.stringify({ updated: Object.keys(JSON.parse(attributesJson) as object).length, deleted: 0, ignored: [] })),
    ),
    addListener: jest.fn(async (event: string, handler: Handler) => {
      const target = targets[event] ?? handlers;
      target.add(handler);
      return { remove: async () => void target.delete(handler) };
    }),
    removeAllListeners: jest.fn(async () => {
      handlers.clear();
      flowHandlers.clear();
      intentHandlers.clear();
    }),
    emitPurchaseIntent(event: unknown) {
      const json = typeof event === 'string' ? event : JSON.stringify(event);
      for (const handler of [...intentHandlers]) handler({ value: json });
    },
    purchaseIntentListenerCount() {
      return intentHandlers.size;
    },
    requestFlowNotifications(requestId: string) {
      for (const handler of [...flowHandlers]) handler({ value: requestId });
    },
    flowListenerCount() {
      return flowHandlers.size;
    },
    emit(json: string) {
      for (const handler of [...handlers]) handler({ value: json });
    },
    listenerCount() {
      return handlers.size;
    },
  };
  return fake;
}

/** Sahte eklentiyi istemcinin beklediği arayüze çevirir. */
export function asPlugin(fake: FakePlugin): MonaryoNativePlugin {
  return fake as unknown as MonaryoNativePlugin;
}

/** Bekleyen mikro görevlerin (promise zincirlerinin) çalışmasını sağlar. */
export async function flushPromises(): Promise<void> {
  for (let index = 0; index < 5; index += 1) await Promise.resolve();
}
