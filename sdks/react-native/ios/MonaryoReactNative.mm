#import "MonaryoReactNative.h"

// Swift köprüsünün üretilmiş başlığı; statik kütüphane ve framework kurulumlarında yolu farklıdır.
#if __has_include(<MonaryoReactNative/MonaryoReactNative-Swift.h>)
#import <MonaryoReactNative/MonaryoReactNative-Swift.h>
#else
#import "MonaryoReactNative-Swift.h"
#endif

@implementation MonaryoReactNative {
  MonaryoRNBridge *_bridge;
}

+ (NSString *)moduleName
{
  return @"MonaryoReactNative";
}

+ (BOOL)requiresMainQueueSetup
{
  return NO;
}

- (instancetype)init
{
  if (self = [super init]) {
    _bridge = [MonaryoRNBridge new];
    __weak MonaryoReactNative *weakSelf = self;
    _bridge.customerInfoHandler = ^(NSString *json) {
      MonaryoReactNative *strongSelf = weakSelf;
      if (strongSelf != nil) {
        [strongSelf emitOnCustomerInfoUpdated:json];
      }
    };
    _bridge.flowNotificationsHandler = ^(NSString *requestId) {
      MonaryoReactNative *strongSelf = weakSelf;
      if (strongSelf != nil) {
        [strongSelf emitOnFlowNotificationsRequested:requestId];
      }
    };
    _bridge.purchaseIntentHandler = ^(NSString *json) {
      MonaryoReactNative *strongSelf = weakSelf;
      if (strongSelf != nil) {
        [strongSelf emitOnPurchaseIntent:json];
      }
    };
  }
  return self;
}

- (std::shared_ptr<facebook::react::TurboModule>)getTurboModule:
    (const facebook::react::ObjCTurboModule::InitParams &)params
{
  return std::make_shared<facebook::react::NativeMonaryoReactNativeSpecJSI>(params);
}

- (void)invalidate
{
  _bridge.customerInfoHandler = nil;
  _bridge.flowNotificationsHandler = nil;
  _bridge.purchaseIntentHandler = nil;
}

// Codegen boş gelebilen boolean'ı işaretsiz NSNumber olarak üretir; burada _Nullable yazmak derlemeyi durdurur. Değer yine nil olabilir.
- (void)configure:(NSString *)apiKey
                  appUserId:(NSString *_Nullable)appUserId
                    baseUrl:(NSString *_Nullable)baseUrl
       consumableProductIds:(NSArray *)consumableProductIds
    entitlementVerification:(NSString *)entitlementVerification
          signingPublicKeys:(NSArray *)signingPublicKeys
               useTestStore:(BOOL)useTestStore
               observerMode:(BOOL)observerMode
               androidStore:(NSString *)androidStore
     handlesPurchaseIntents:(BOOL)handlesPurchaseIntents
      offlinePurchaseAccess:(NSNumber *)offlinePurchaseAccess
                    resolve:(RCTPromiseResolveBlock)resolve
                     reject:(RCTPromiseRejectBlock)reject
{
  // Tüketilebilir ürün listesi yalnız Play Billing'de anlamlıdır; StoreKit tüketimi kendisi yönetir.
  (void)consumableProductIds;
  // Amazon Appstore yalnız Android'dedir.
  (void)androidStore;
  NSMutableArray<NSString *> *keys = [NSMutableArray arrayWithCapacity:signingPublicKeys.count];
  for (id key in signingPublicKeys) {
    if ([key isKindOfClass:[NSString class]]) {
      [keys addObject:key];
    }
  }
  [_bridge configureWithApiKey:apiKey
                     appUserId:appUserId
                       baseUrl:baseUrl
       entitlementVerification:entitlementVerification
             signingPublicKeys:keys
                  useTestStore:useTestStore
                  observerMode:observerMode
        handlesPurchaseIntents:handlesPurchaseIntents
         offlinePurchaseAccess:offlinePurchaseAccess
                       resolve:resolve
                        reject:reject];
}

- (NSNumber *)isConfigured
{
  return @(_bridge.isConfigured);
}

- (void)setLogLevel:(NSString *)level resolve:(RCTPromiseResolveBlock)resolve reject:(RCTPromiseRejectBlock)reject
{
  [_bridge setLogLevelWithLevel:level resolve:resolve reject:reject];
}

- (void)getAppUserId:(RCTPromiseResolveBlock)resolve reject:(RCTPromiseRejectBlock)reject
{
  [_bridge getAppUserIdWithResolve:resolve reject:reject];
}

- (void)isAnonymous:(RCTPromiseResolveBlock)resolve reject:(RCTPromiseRejectBlock)reject
{
  [_bridge isAnonymousWithResolve:resolve reject:reject];
}

- (void)getCustomerInfo:(BOOL)forceRefresh resolve:(RCTPromiseResolveBlock)resolve reject:(RCTPromiseRejectBlock)reject
{
  [_bridge getCustomerInfoWithForceRefresh:forceRefresh resolve:resolve reject:reject];
}

- (void)getOfferings:(NSString *_Nullable)placement resolve:(RCTPromiseResolveBlock)resolve reject:(RCTPromiseRejectBlock)reject
{
  [_bridge getOfferingsWithPlacement:placement resolve:resolve reject:reject];
}

- (void)purchasePackage:(NSString *)offeringIdentifier
      packageIdentifier:(NSString *)packageIdentifier
              offerJson:(NSString *_Nullable)offerJson
                resolve:(RCTPromiseResolveBlock)resolve
                 reject:(RCTPromiseRejectBlock)reject
{
  [_bridge purchasePackageWithOfferingIdentifier:offeringIdentifier
                               packageIdentifier:packageIdentifier
                                       offerJson:offerJson
                                         resolve:resolve
                                          reject:reject];
}

- (void)changeSubscription:(NSString *)offeringIdentifier
         packageIdentifier:(NSString *)packageIdentifier
           replacementMode:(NSString *)replacementMode
              oldProductId:(NSString *_Nullable)oldProductId
                   resolve:(RCTPromiseResolveBlock)resolve
                    reject:(RCTPromiseRejectBlock)reject
{
  // Değişim kipi ve eski ürün yalnız Google Play'de anlamlıdır; App Store değişimi abonelik grubuyla yönetir.
  (void)replacementMode;
  (void)oldProductId;
  [_bridge changeSubscriptionWithOfferingIdentifier:offeringIdentifier
                                  packageIdentifier:packageIdentifier
                                            resolve:resolve
                                             reject:reject];
}

- (void)recordPurchase:(NSString *)requestJson resolve:(RCTPromiseResolveBlock)resolve reject:(RCTPromiseRejectBlock)reject
{
  [_bridge recordPurchaseWithRequestJson:requestJson resolve:resolve reject:reject];
}

- (void)getOffers:(NSString *_Nullable)productId resolve:(RCTPromiseResolveBlock)resolve reject:(RCTPromiseRejectBlock)reject
{
  [_bridge getOffersWithProductId:productId resolve:resolve reject:reject];
}

- (void)presentOfferCodeRedemption:(NSString *_Nullable)offerJson
                           resolve:(RCTPromiseResolveBlock)resolve
                            reject:(RCTPromiseRejectBlock)reject
{
  [_bridge presentOfferCodeRedemptionWithOfferJson:offerJson resolve:resolve reject:reject];
}

- (void)presentPaywall:(NSString *_Nullable)offeringIdentifier
             placement:(NSString *_Nullable)placement
               resolve:(RCTPromiseResolveBlock)resolve
                reject:(RCTPromiseRejectBlock)reject
{
  [_bridge presentPaywallWithOfferingIdentifier:offeringIdentifier placement:placement resolve:resolve reject:reject];
}

- (void)presentCustomerCenter:(NSString *)optionsJson
                      resolve:(RCTPromiseResolveBlock)resolve
                       reject:(RCTPromiseRejectBlock)reject
{
  [_bridge presentCustomerCenterWithOptionsJson:optionsJson resolve:resolve reject:reject];
}

- (void)presentFlow:(NSString *)flowId
    handlesNotifications:(BOOL)handlesNotifications
                 resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject
{
  [_bridge presentFlowWithFlowId:flowId handlesNotifications:handlesNotifications resolve:resolve reject:reject];
}

- (void)getFlow:(NSString *)flowId resolve:(RCTPromiseResolveBlock)resolve reject:(RCTPromiseRejectBlock)reject
{
  [_bridge getFlowWithFlowId:flowId resolve:resolve reject:reject];
}

- (void)resolveFlowNotifications:(NSString *)requestId granted:(BOOL)granted
{
  [_bridge resolveFlowNotificationsWithRequestId:requestId granted:granted];
}

- (void)restorePurchases:(BOOL)syncWithAppStore resolve:(RCTPromiseResolveBlock)resolve reject:(RCTPromiseRejectBlock)reject
{
  [_bridge restorePurchasesWithSyncWithAppStore:syncWithAppStore resolve:resolve reject:reject];
}

- (void)showInAppMessages:(RCTPromiseResolveBlock)resolve reject:(RCTPromiseRejectBlock)reject
{
  [_bridge showInAppMessagesWithResolve:resolve reject:reject];
}

- (void)deferStoreMessages:(RCTPromiseResolveBlock)resolve reject:(RCTPromiseRejectBlock)reject
{
  [_bridge deferStoreMessagesWithResolve:resolve reject:reject];
}

- (void)resolvePurchaseIntent:(NSString *)requestId decision:(NSString *)decision
{
  [_bridge resolvePurchaseIntentWithRequestId:requestId decision:decision];
}

- (void)purchaseIntent:(NSString *)productIdentifier
               resolve:(RCTPromiseResolveBlock)resolve
                reject:(RCTPromiseRejectBlock)reject
{
  [_bridge purchaseIntentWithProductIdentifier:productIdentifier resolve:resolve reject:reject];
}

- (void)logIn:(NSString *)appUserId resolve:(RCTPromiseResolveBlock)resolve reject:(RCTPromiseRejectBlock)reject
{
  [_bridge logInWithAppUserId:appUserId resolve:resolve reject:reject];
}

- (void)logOut:(RCTPromiseResolveBlock)resolve reject:(RCTPromiseRejectBlock)reject
{
  [_bridge logOutWithResolve:resolve reject:reject];
}

- (void)redeemWebPurchase:(NSString *)codeOrUrl
                  resolve:(RCTPromiseResolveBlock)resolve
                   reject:(RCTPromiseRejectBlock)reject
{
  [_bridge redeemWebPurchaseWithCodeOrUrl:codeOrUrl resolve:resolve reject:reject];
}

- (void)purchaseOnWeb:(NSString *)offeringIdentifier
    packageIdentifier:(NSString *)packageIdentifier
           couponCode:(NSString *_Nullable)couponCode
              resolve:(RCTPromiseResolveBlock)resolve
               reject:(RCTPromiseRejectBlock)reject
{
  [_bridge purchaseOnWebWithOfferingIdentifier:offeringIdentifier
                             packageIdentifier:packageIdentifier
                                    couponCode:couponCode
                                       resolve:resolve
                                        reject:reject];
}

- (void)isWebPurchaseAvailable:(NSString *)offeringIdentifier
             packageIdentifier:(NSString *)packageIdentifier
                       resolve:(RCTPromiseResolveBlock)resolve
                        reject:(RCTPromiseRejectBlock)reject
{
  [_bridge isWebPurchaseAvailableWithOfferingIdentifier:offeringIdentifier packageIdentifier:packageIdentifier resolve:resolve reject:reject];
}

- (void)getWallet:(RCTPromiseResolveBlock)resolve reject:(RCTPromiseRejectBlock)reject
{
  [_bridge getWalletWithResolve:resolve reject:reject];
}

- (void)getWalletTransactions:(NSString *)queryJson
                      resolve:(RCTPromiseResolveBlock)resolve
                       reject:(RCTPromiseRejectBlock)reject
{
  [_bridge getWalletTransactionsWithQueryJson:queryJson resolve:resolve reject:reject];
}

- (void)spendCurrency:(NSString *)requestJson
              resolve:(RCTPromiseResolveBlock)resolve
               reject:(RCTPromiseRejectBlock)reject
{
  [_bridge spendCurrencyWithRequestJson:requestJson resolve:resolve reject:reject];
}

- (void)setAttributes:(NSString *)attributesJson
              resolve:(RCTPromiseResolveBlock)resolve
               reject:(RCTPromiseRejectBlock)reject
{
  [_bridge setAttributesWithAttributesJson:attributesJson resolve:resolve reject:reject];
}

- (void)collectAppleAdsAttribution:(RCTPromiseResolveBlock)resolve reject:(RCTPromiseRejectBlock)reject
{
  [_bridge collectAppleAdsAttributionWithResolve:resolve reject:reject];
}

- (void)setPaywallVariables:(NSString *)variablesJson
                    resolve:(RCTPromiseResolveBlock)resolve
                     reject:(RCTPromiseRejectBlock)reject
{
  [_bridge setPaywallVariablesWithVariablesJson:variablesJson resolve:resolve reject:reject];
}

@end
