import { Capacitor, registerPlugin } from '@capacitor/core';

import type { MonaryoNativePlugin } from './definitions';
import { MonaryoClient } from './MonaryoClient';

/**
 * Ham Capacitor eklentisi (yerel köprü ya da web uygulaması). Uygulamalar bunun yerine `Monaryo`
 * istemcisini kullanmalıdır; ham eklenti doğrulama ve hata eşleme yapmaz.
 */
export const MonaryoNative = registerPlugin<MonaryoNativePlugin>('Monaryo', {
  web: () => import('./web').then((module) => new module.MonaryoWeb()),
});

/**
 * Monaryo SDK'sının varsayılan örneği.
 *
 * ```ts
 * import { Monaryo } from '@monaryo/capacitor';
 *
 * await Monaryo.configure({ apiKey: 'mpk_ornek_anahtar' }); // örnek anahtar
 * const info = await Monaryo.getCustomerInfo();
 * ```
 */
export const Monaryo = new MonaryoClient(MonaryoNative, Capacitor.getPlatform());

export default Monaryo;

export { MonaryoClient, type MonaryoPlatform } from './MonaryoClient';
export type { MonaryoNativePlugin, NativeConfigureOptions, NativeOfferReference, NativeRecordAmazonPurchaseOptions, NativeRecordPurchaseOptions, NativeValue } from './definitions';
export { appAccountToken, obfuscatedAccountId } from './accountToken';
export {
  MonaryoError,
  MonaryoErrorCode,
  NATIVE_CODE_ALIASES,
  PurchaseFailureReason,
  isMonaryoError,
  type MonaryoErrorOptions,
} from './errors';
export { RESERVED_ATTRIBUTE_KEYS, type ReservedAttributeKey } from './validation';
export type {
  AndroidStore,
  AppleAdsAttributionStatus,
  AttConsentStatus,
  ChangeSubscriptionOptions,
  CustomerInfo,
  CustomerInfoUpdateListener,
  EntitlementInfo,
  EntitlementVerificationMode,
  GetOfferingsOptions,
  GetOffersOptions,
  LogInResult,
  LogLevel,
  MonaryoConfiguration,
  NonSubscriptionTransaction,
  OfferKind,
  Offering,
  Offerings,
  Package,
  PackageType,
  FlowResult,
  MonaryoFlow,
  FlowStatus,
  PaywallResult,
  PaywallVariables,
  PresentFlowOptions,
  PeriodType,
  PresentCustomerCenterOptions,
  PresentOfferCodeRedemptionOptions,
  PresentPaywallOptions,
  PresentationOutcome,
  PresentationResult,
  PurchaseIntent,
  PurchaseIntentDecision,
  PurchaseIntentListener,
  PurchasePackageOptions,
  PurchaseResult,
  RecordAmazonPurchaseOptions,
  RecordPurchaseOptions,
  RestorePurchasesOptions,
  ResumeCheckoutResult,
  SetAttributesResult,
  SpendCurrencyOptions,
  Store,
  StoreOffer,
  StoreProduct,
  SubscriberAttributes,
  SubscriptionInfo,
  SubscriptionReplacementMode,
  SubscriptionStatus,
  VerificationResult,
  Wallet,
  WalletBalance,
  WalletOperation,
  WalletTransaction,
  WalletTransactionPage,
  WalletTransactionReason,
  WalletTransactionsOptions,
  WebCheckoutBuyer,
  WebCheckoutMode,
  WebCheckoutOptions,
  WebProduct,
} from './types';
