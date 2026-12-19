import { Platform } from 'react-native';

import { bindDefaultClient } from './hooks';
import { MonaryoClient } from './MonaryoClient';
import NativeMonaryo from './specs/NativeMonaryoReactNative';

/**
 * Monaryo SDK'sının varsayılan örneği.
 *
 * ```ts
 * import { Monaryo } from '@monaryo/react-native';
 *
 * await Monaryo.configure({ apiKey: 'mpk_ornek_anahtar' }); // örnek anahtar
 * const info = await Monaryo.getCustomerInfo();
 * ```
 */
export const Monaryo = new MonaryoClient(() => NativeMonaryo ?? null, Platform.OS);
bindDefaultClient(Monaryo);

export default Monaryo;

export { MonaryoClient, type NativeModuleResolver } from './MonaryoClient';
export { appAccountToken, obfuscatedAccountId } from './accountToken';
export {
  MonaryoError,
  MonaryoErrorCode,
  NATIVE_CODE_ALIASES,
  PurchaseFailureReason,
  isMonaryoError,
  type MonaryoErrorOptions,
} from './errors';
export {
  useCustomerInfo,
  useEntitlement,
  useOfferings,
  useOffers,
  type MonaryoHookOptions,
  type UseOfferingsOptions,
  type UseCustomerInfoResult,
  type UseEntitlementResult,
  type UseOfferingsResult,
  type UseOffersResult,
} from './hooks';
export { RESERVED_ATTRIBUTE_KEYS, type ReservedAttributeKey } from './validation';
export type {
  AndroidStore,
  AppleAdsAttributionStatus,
  AttConsentStatus,
  ChangeSubscriptionOptions,
  CustomerCenterOptions,
  CustomerCenterResult,
  CustomerInfo,
  CustomerInfoUpdateListener,
  EntitlementInfo,
  EntitlementVerificationMode,
  FlowResult,
  MonaryoFlow,
  FlowStatus,
  GetOfferingsOptions,
  LogInResult,
  LogLevel,
  MonaryoConfiguration,
  NonSubscriptionTransaction,
  OfferKind,
  Offering,
  Offerings,
  Package,
  PackageType,
  PaywallResult,
  PaywallVariables,
  PeriodType,
  PresentationOutcome,
  PresentationResult,
  PresentFlowOptions,
  PresentPaywallOptions,
  PurchaseIntent,
  PurchaseIntentDecision,
  PurchaseIntentListener,
  PurchaseOptions,
  PurchaseResult,
  RecordAmazonPurchaseOptions,
  RecordPurchaseOptions,
  RestorePurchasesOptions,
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
} from './types';
