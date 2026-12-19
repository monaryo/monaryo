import type { MonaryoError } from './errors';

/**
 * Satın almanın yapıldığı mağaza. Web ödemelerinde ödeme sağlayıcısının adı (`stripe`, `paddle`, `iyzico`; sözleşme 3.11).
 * Promosyonel haklarda `promotional`, Monaryo Test Store işlemlerinde `test`;
 * tanınmayan değerlerde `unknown`.
 */
export type Store = 'apple' | 'google' | 'amazon' | 'stripe' | 'paddle' | 'iyzico' | 'promotional' | 'test' | 'unknown';

/** İmzalı yanıt doğrulama kipi (sözleşme 3.7). */
export type EntitlementVerificationMode = 'disabled' | 'informational' | 'enforced';

/**
 * `CustomerInfo`'nun geldiği yanıtın imza doğrulama sonucu. `disabled` kipinde ve eski önbellek kayıtlarında
 * `notRequested`.
 */
export type VerificationResult = 'notRequested' | 'verified' | 'failed';

/** Dönem tipi. */
export type PeriodType = 'normal' | 'trial' | 'intro' | 'unknown';

/** Aboneliğin sunucudaki durumu. */
export type SubscriptionStatus = 'active' | 'in_grace_period' | 'in_billing_retry' | 'paused' | 'expired' | 'revoked' | 'unknown';

/** Bir hakkın (entitlement) durumu. Zamanlar ISO 8601 UTC metnidir. */
export interface EntitlementInfo {
  identifier: string;
  /** Sunucunun `requestedAt` anındaki hesaplaması. */
  isActive: boolean;
  productId: string;
  store: Store;
  periodType: PeriodType;
  purchasedAt: string | null;
  /** Tek seferlik / ömür boyu haklarda `null`. */
  expiresAt: string | null;
  willRenew: boolean;
  isSandbox: boolean;
  billingIssueDetectedAt: string | null;
  unsubscribeDetectedAt: string | null;
  /**
   * Hak mağazanın cihazda doğruladığı satın almaya dayanıyor, sunucu henüz onaylamadı (sözleşme 7.7). En geç `expiresAt`
   * anında biter; sunucuya ulaşılınca yerini sunucunun yanıtı alır.
   */
  isProvisional: boolean;
}

/** Abonelik kaydı. */
export interface SubscriptionInfo {
  productId: string;
  store: Store;
  status: SubscriptionStatus;
  periodType: PeriodType;
  purchasedAt: string | null;
  originalPurchasedAt: string | null;
  expiresAt: string | null;
  willRenew: boolean;
  isSandbox: boolean;
  /** Birim fiyat × 1.000.000; bilinmiyorsa `null`. */
  priceMicros: number | null;
  /** ISO 4217 para birimi; bilinmiyorsa `null`. */
  currency: string | null;
}

/** Abonelik dışı (tek seferlik) satın alma. */
export interface NonSubscriptionTransaction {
  productId: string;
  store: Store;
  purchasedAt: string | null;
  transactionId: string | null;
  isSandbox: boolean;
}

/** Abonenin hakları ve satın almaları. */
export interface CustomerInfo {
  appUserId: string;
  originalAppUserId: string;
  firstSeenAt: string | null;
  /** Sunucunun bu bilgiyi hesapladığı an. */
  requestedAt: string | null;
  /** Kullanıcının aboneliklerini yönetebileceği adres. */
  managementUrl: string | null;
  /** Uygulamada tanımlı ve en az bir kez satın alınmış bütün haklar (etkin ya da değil). */
  entitlements: Readonly<Record<string, EntitlementInfo>>;
  /** Yalnız etkin haklar (`entitlements` içinden türetilir). */
  activeEntitlements: Readonly<Record<string, EntitlementInfo>>;
  subscriptions: readonly SubscriptionInfo[];
  nonSubscriptions: readonly NonSubscriptionTransaction[];
  /** Yanıt imzası doğrulama sonucu (sözleşme 3.7); önbellekteki değerde kaydedildiği andaki sonuç. */
  verification: VerificationResult;
  /** Etkin haklardan en az biri geçici mi (`isProvisional`)? */
  hasProvisionalEntitlements: boolean;
}

/** Hazır paket tipleri; diğer kimlikler `custom` olur. */
export type PackageType = 'annual' | 'six_month' | 'three_month' | 'two_month' | 'monthly' | 'weekly' | 'lifetime' | 'custom';

/** Mağaza ürününün yerel fiyat bilgisi (StoreKit `Product` / Play `ProductDetails`). */
export interface StoreProduct {
  /** Mağaza ürün kimliği (Google'da `productId`, temel plan ayrı verilir). */
  identifier: string;
  title: string;
  description: string;
  /** Yerel para biriminde fiyat. */
  price: number;
  /** Kullanıcıya gösterilecek biçimlendirilmiş fiyat (ör. "₺599,99"). */
  priceString: string;
  /** Fiyat × 1.000.000 (sözleşmedeki `priceMicros`). */
  priceMicros: number;
  /** ISO 4217 para birimi. */
  currencyCode: string | null;
  /** Abonelikte yineleme dönemi (ISO 8601, ör. `P1Y`); tek seferlik üründe `null`. */
  subscriptionPeriod: string | null;
  /** Google temel plan kimliği; iOS'ta ve tek seferlik üründe `null`. */
  basePlanId: string | null;
  /**
   * Monaryo Test Store ürünü mü (`configure({ useTestStore: true })`, sözleşme 3.9)? Test Store ürünlerinin
   * fiyatı yoktur: `hasPrice` `false`, `price` ve `priceMicros` 0, `priceString` boş, `currencyCode` `null`;
   * `title` ürün kimliğidir.
   */
  isTestStoreProduct: boolean;
  /** Ürünün mağaza fiyatı var mı? Test Store ürünlerinde `false`; fiyat yerine yalnız dönemi gösterin. */
  hasPrice: boolean;
}

/** Satın alınabilir paket. */
export interface Package {
  /** Paket kimliği (ör. `$annual`). */
  identifier: string;
  packageType: PackageType;
  /** Paketin ait olduğu teklif. Satın almada paket bu kimlikle yerel tarafta yeniden bulunur. */
  offeringIdentifier: string;
  product: StoreProduct;
}

/** Bir teklif ve mağazada bulunan paketleri. */
export interface Offering {
  identifier: string;
  description: string | null;
  metadata: Readonly<Record<string, unknown>>;
  /** Mağazada bulunan paketler (sunucudaki sırayla); bulunamayanlar atlanır. */
  availablePackages: readonly Package[];
  annual: Package | null;
  sixMonth: Package | null;
  threeMonth: Package | null;
  twoMonth: Package | null;
  monthly: Package | null;
  weekly: Package | null;
  lifetime: Package | null;
}

/** Uygulamanın bütün teklifleri. */
export interface Offerings {
  /** Paneldeki geçerli teklif. */
  current: Offering | null;
  /** Kimliğe göre bütün teklifler. */
  all: Readonly<Record<string, Offering>>;
}

/** Teklif türü (sözleşme 3.8). Sunucunun sonradan eklediği türler `unknown` olur. */
export type OfferKind = 'promotional' | 'win_back' | 'offer_code' | 'developer_offer' | 'unknown';

/** Konsolda kayıtlı bir mağaza teklifi ve abonenin uygunluğu (`GET /sdk/v1/offers`). */
export interface StoreOffer {
  /** Teklifin mağazası (`apple` ya da `google`). */
  store: Store;
  kind: OfferKind;
  /** Mağaza ürün kimliği (Google'da temel plan eki olmadan). */
  productId: string;
  /** Mağazadaki teklif kimliği. */
  offerIdentifier: string;
  /** Konsolda girilen görünen ad. */
  displayName: string;
  /** Abone sunucu kurallarına göre uygun mu? Apple win-back tekliflerinde nihai kararı StoreKit verir. */
  isEligible: boolean;
  /** Satın almadan önce sunucu imzası gerekir mi (Apple promosyon teklifi; SDK imzayı kendisi alır)? */
  requiresSignature: boolean;
  /** Teklif kodu; yalnız uygun aboneye ve yalnız `offer_code` türünde gelir. */
  code: string | null;
  /** Kod kullanım adresi; yalnız uygun aboneye ve yalnız `offer_code` türünde gelir. */
  redemptionUrl: string | null;
}

/**
 * Google Play plan değişiminin nasıl ücretlendirileceği. `automatic` (varsayılan) Play'in önerisini uygular: daha pahalı
 * plana geçişte `charge_prorated_price`, daha ucuza geçişte `deferred`, aynı fiyatta `with_time_proration`.
 * iOS'ta değişimi App Store'daki abonelik grubu yönetir; değer yok sayılır.
 */
export type SubscriptionReplacementMode =
  | 'automatic'
  | 'with_time_proration'
  | 'charge_prorated_price'
  | 'without_proration'
  | 'charge_full_price'
  | 'deferred';

/** `changeSubscription` seçenekleri; ikisi de yalnız Android'de kullanılır. */
export interface ChangeSubscriptionOptions {
  /** Varsayılan `automatic`. */
  replacementMode?: SubscriptionReplacementMode;
  /** Birden fazla etkin Play aboneliği varsa değiştirilecek olanın ürün kimliği. */
  oldProductId?: string | null;
}

/** Gözlemci kipinde bildirilen satın alma (`recordPurchase`). */
export interface RecordPurchaseOptions {
  /** Mağaza ürün kimliği. */
  productId: string;
  /** iOS'ta zorunlu: StoreKit işlem kimliği (`Transaction.id` ya da `SKPaymentTransaction.transactionIdentifier`). */
  transactionId?: string | null;
  /** Android'de zorunlu: `Purchase.getPurchaseToken()` değeri. */
  purchaseToken?: string | null;
  /** Android: ürün abonelik mi? Verilmezse SDK cihazdaki satın almalardan bulur. */
  isSubscription?: boolean | null;
  /** Satın almanın yapıldığı teklifin kimliği (raporlama için). */
  presentedOfferingId?: string | null;
}

/** Android yapısının satın alma mağazası. */
export type AndroidStore = 'google' | 'amazon';

/** Gözlemci kipinde bildirilen Amazon Appstore satın alması (`recordAmazonPurchase`). */
export interface RecordAmazonPurchaseOptions {
  /** `Receipt.getReceiptId()`. */
  receiptId: string;
  /** Aynı yanıttaki `UserData.getUserId()`. */
  amazonUserId: string;
  /** Birim × 1.000.000; `currency` ile birlikte verilir. Verilmezse satış raporlara tutarsız girer. */
  priceMicros?: number | null;
  /** ISO 4217 para birimi. */
  currency?: string | null;
  /** Satın almanın yapıldığı teklifin kimliği (raporlama için). */
  presentedOfferingId?: string | null;
}

/** `getOfferings` seçenekleri. */
export interface GetOfferingsOptions {
  /**
   * Konsoldaki yerleşim (placement) anahtarı, ör. `onboarding`: `current` bu yerleşime atanmış teklif olur. Önbellek
   * yerleşim başınadır; verilmezse uygulamanın geçerli teklifi döner.
   */
  placement?: string | null;
}

/** `purchasePackage` seçenekleri. */
export interface PurchaseOptions {
  /**
   * Satın almada kullanılacak teklif (`getOffers()` sonucundan). iOS: Apple `promotional` ve `win_back`
   * (iOS 18+); Android: Google `developer_offer`. Teklif kodları satın alma değildir; bkz.
   * `presentOfferCodeRedemption`.
   */
  offer?: StoreOffer | null;
}

/** `restorePurchases` seçenekleri. */
export interface RestorePurchasesOptions {
  /**
   * Yalnız iOS: `true` ise önce `AppStore.sync()` çağrılır. Kullanıcıdan App Store hesabının parolası istenebildiği
   * için varsayılan `false`'tur; yalnız kullanıcı "geri yükle" düğmesine bastığında ve beklenen satın alma görünmüyorsa
   * açın. Kullanıcı parola ekranını kapatırsa `purchase_cancelled` fırlatılır. Android'de yok sayılır.
   */
  syncWithAppStore?: boolean;
}

/** SDK günlük düzeyi (`setLogLevel`). Her düzey kendinden önemli olanları da yazar; varsayılan `warn`. */
export type LogLevel = 'none' | 'error' | 'warn' | 'info' | 'debug';

/**
 * App Store'dan başlatılan satın alma (StoreKit `PurchaseIntent`; iOS 16.4+): kullanıcı App Store ürün sayfasındaki
 * tanıtılan bir uygulama içi ürüne ya da win-back teklifine dokundu.
 */
export interface PurchaseIntent {
  /** Mağaza ürün kimliği; ertelenen satın alma `purchaseIntent(productIdentifier)` ile bu kimlikle başlatılır. */
  productIdentifier: string;
  /** App Store'un seçtirdiği win-back teklifinin kimliği (iOS 18+); yoksa `null`. Satın almada kendiliğinden uygulanır. */
  winBackOfferIdentifier: string | null;
}

/**
 * `onPurchaseIntent` kararı. `purchaseNow`: SDK satın alma ekranını hemen açar, işlemi Monaryo'da doğrular ve tamamlar.
 * `defer`: SDK bir şey yapmaz; uygulama uygun anda `purchaseIntent(productIdentifier)` çağırır.
 */
export type PurchaseIntentDecision = 'purchaseNow' | 'defer';

/** App Store'dan başlatılan her satın alma için çağrılır (yalnız iOS). */
export type PurchaseIntentListener = (intent: PurchaseIntent) => PurchaseIntentDecision | Promise<PurchaseIntentDecision>;

/** Hazır ekranların (paywall, Customer Center) kapanış nedeni. */
export type PresentationOutcome = 'purchased' | 'restored' | 'cancelled' | 'error';

/** `presentPaywall` ve `presentCustomerCenter` sonucu. Promise ekran kapandığında bir kez çözülür. */
export interface PresentationResult {
  result: PresentationOutcome;
  /** `purchased` ve `restored` sonuçlarında güncel abone bilgisi; diğerlerinde `null`. */
  customerInfo: CustomerInfo | null;
  /** Yalnız `error` sonucunda: ekran gösterilemedi ya da çizilemedi (ör. `paywall_unavailable`). */
  error: MonaryoError | null;
}

/** `presentPaywall` sonucu. */
export type PaywallResult = PresentationResult;

/** `presentCustomerCenter` sonucu: `restored` (ekran açıkken geri yükleme yapıldı), `cancelled` ya da `error`. */
export type CustomerCenterResult = PresentationResult;

/** `setPaywallVariables` değerleri; sayı metne çevrilir. */
export type PaywallVariables = Readonly<Record<string, string | number>>;

/** `presentPaywall` seçenekleri. */
export interface PresentPaywallOptions {
  /** Paywall'u gösterilecek teklif; verilmezse geçerli (current) ya da `placement` yerleşimine atanmış teklif. */
  offeringId?: string | null;
  /** Konsoldaki yerleşim (placement) anahtarı, ör. `onboarding`. */
  placement?: string | null;
}

/** Karşılama akışının kapanış durumu; `error` akışın indirilemediğini ya da açılamadığını bildirir. */
export type FlowStatus = 'completed' | 'dismissed' | 'error';

/** `presentFlow` sonucu (sözleşme 7.4). Promise akış kapandığında bir kez çözülür. */
export interface FlowResult {
  status: FlowStatus;
  /** Gönderilen yanıtlar: soru kimliği → belge sırasıyla seçenek kimlikleri. Atlanan ve boş bırakılan sorular yer almaz. */
  answers: Readonly<Record<string, readonly string[]>>;
  /** Akışın bittiği ekran; akış açılamadıysa `null`. */
  lastScreenId: string | null;
  /** Yalnız `error` durumunda (ör. `flow_not_found`, `network_error`); uygulama kendi ilk ekranıyla sürmelidir. */
  error: MonaryoError | null;
}

/**
 * `getFlow` sonucu: yayındaki karşılama akışı (sözleşme 3.13.1). Akışı kendi ekranınızda çizmek ya da göstermeden önce
 * yayında olduğunu denetlemek içindir; hazır gösterim için `presentFlow` kullanılır.
 */
export interface MonaryoFlow {
  /** Konsoldaki kalıcı kimlik. */
  id: string;
  /** Yayınlanmış sürüm numarası. */
  version: number;
  /** Akış belgesi (`contracts/flow-v1.json`), sunucunun gönderdiği haliyle. */
  document: Readonly<Record<string, unknown>>;
}

/** `presentFlow` seçenekleri. */
export interface PresentFlowOptions {
  /**
   * Akıştaki `requestNotifications` eyleminde çağrılır. Bildirim iznini uygulama ister ve verilip verilmediğini
   * döndürür; SDK izin istemez. Verilmezse akış hemen sürer. Hata fırlatırsa izin verilmemiş sayılır.
   */
  onRequestNotifications?: (() => boolean | Promise<boolean>) | null;
}

/** `presentCustomerCenter` seçenekleri. */
export interface CustomerCenterOptions {
  /** Destek e-postası; verilirse "Destekle iletişime geç" konu satırında `appUserId` bulunan `mailto:` açar. */
  supportEmail?: string | null;
  /** Destek adresi (http/https); e-posta verilmediyse kullanılır. İkisi de yoksa destek satırı gizlenir. */
  supportUrl?: string | null;
  /** Metin dili ve tarih biçimi (ör. `tr`, `en-US`); verilmezse cihaz dili (Türkçe → tr, diğer → en). */
  locale?: string | null;
  /** Anahtar bazında metin geçersiz kılmaları (anahtarlar yerel SDK'ların Customer Center metin anahtarlarıdır). */
  strings?: Readonly<Record<string, string>>;
}

/** `purchasePackage` sonucu. */
export interface PurchaseResult {
  /** Monaryo doğrulamasından sonraki güncel durum. */
  customerInfo: CustomerInfo;
  productIdentifier: string;
  /**
   * Mağaza işlem kimliği (Apple `transactionID`, Google `orderId` ya da satın alma jetonu, Test Store'da
   * `test_…` kimliği).
   */
  transactionIdentifier: string;
}

/** `logIn` sonucu. */
export interface LogInResult {
  customerInfo: CustomerInfo;
  /** `true` ise bu kimlikle yeni bir abone oluşturuldu. */
  created: boolean;
}

/** Cüzdan hareketinin nedeni. Sunucu yeni nedenler ekleyebilir; bilinmeyen değer ham haliyle gelir. */
export type WalletTransactionReason = 'purchase' | 'grant' | 'spend' | 'refund' | 'adjustment' | 'expire' | (string & {});

/** Bir sanal para birimindeki bakiye. Tutarlar tamsayıdır ve gerçek para değildir. */
export interface WalletBalance {
  /** Para biriminin konsoldaki anahtarı (ör. `gems`). */
  currency: string;
  name: string;
  balance: number;
  /** Son hareketin zamanı (ISO 8601 UTC); bu birimde henüz hareket yoksa `null`. */
  updatedAt: string | null;
}

/** Abonenin cüzdanı (sözleşme 3.10.1). */
export interface Wallet {
  appUserId: string;
  balances: readonly WalletBalance[];
  /** Yanıt imzası doğrulamasının sonucu (sözleşme 3.7). */
  verification: VerificationResult;
}

/** Cüzdan defterindeki tek hareket. */
export interface WalletTransaction {
  id: string;
  currency: string;
  /** İşaretli tutar; harcamada eksi. */
  amount: number;
  reason: WalletTransactionReason;
  /** Bu hareketten sonraki bakiye. */
  balanceAfter: number;
  reference: string | null;
  /** Mağaza satın almasından doğan harekette mağaza; diğerlerinde `null`. */
  store: Store | null;
  storeTransactionId: string | null;
  createdAt: string;
}

/** Defterin yeniden eskiye sıralı bir sayfası. */
export interface WalletTransactionPage {
  transactions: readonly WalletTransaction[];
  /** Sonraki sayfanın imleci; son sayfada `null`. */
  nextCursor: string | null;
  verification: VerificationResult;
}

/** Bakiyeyi değiştiren bir işlemin sonucu. */
export interface WalletOperation {
  appUserId: string;
  transaction: WalletTransaction;
  /**
   * İşlemden hemen sonraki bakiye (`transaction.currency` biriminde). Aynı `idempotencyKey` ile yinelenen istekte ilk
   * işlemin bakiyesidir; güncel değer için `getWallet` kullanılır.
   */
  balance: number;
  verification: VerificationResult;
}

export interface WalletTransactionsOptions {
  /** Verilirse yalnız bu para biriminin hareketleri döner. */
  currency?: string | null;
  /** Sayfa boyutu, 1–200; varsayılan 50. */
  limit?: number | null;
  /** Önceki sayfanın `nextCursor` değeri. */
  cursor?: string | null;
}

export interface SpendCurrencyOptions {
  /** Para biriminin anahtarı. */
  currency: string;
  /** Pozitif tamsayı, 1–1.000.000.000. */
  amount: number;
  /** Kendi referansınız (ör. ürün kimliği), en çok 120 karakter. */
  reference?: string | null;
  /** 1–200 yazdırılabilir ASCII karakter; verilmezse SDK üretir. Belirsiz kalan harcamayı yinelemek için kullanılır. */
  idempotencyKey?: string | null;
}

/** `setAttributes` sonucu (sözleşme bölüm 3.5). */
export interface SetAttributesResult {
  updated: number;
  deleted: number;
  /** Sunucunun saklamadığı anahtarlar (ör. `$ip`). */
  ignored: readonly string[];
}

/** Abone öznitelikleri; `null` değer özniteliği siler. */
export type SubscriberAttributes = Readonly<Record<string, string | null>>;

/** App Tracking Transparency izin durumu (`$attConsentStatus`). */
export type AttConsentStatus = 'notDetermined' | 'restricted' | 'denied' | 'authorized';

/**
 * Apple Ads ilişkilendirme isteğinin durumu (sözleşme 3.15). `pending`: sunucu kaydı Apple'dan okuyacak, sonuç abonenin
 * `$appleAds…` özniteliklerine yazılır. `unknown`: bu SDK sürümünün tanımadığı bir değer.
 */
export type AppleAdsAttributionStatus = 'pending' | 'attributed' | 'not_attributed' | 'unknown';

/** `configure` seçenekleri. */
export interface MonaryoConfiguration {
  /** Herkese açık anahtar (`mpk_`). Gizli anahtar (`msk_`) reddedilir. */
  apiKey: string;
  /** Kendi kullanıcı kimliğiniz. Verilmezse kalıcı bir anonim kimlik (`$anon:<uuid>`) kullanılır. */
  appUserId?: string | null;
  /** API adresi. Varsayılan `https://api.monaryo.com`. */
  baseUrl?: string | null;
  /**
   * İmzalı yanıt doğrulama kipi (sözleşme 3.7). Varsayılan `informational`: sonuç `CustomerInfo.verification`'a
   * yazılır, haklar yine döner. `enforced`: güvenilmez yanıtta `signature_verification_failed` hatası.
   */
  entitlementVerification?: EntitlementVerificationMode;
  /**
   * Uygulamaya gömülü Ed25519 açık anahtarları (32 bayt, standart base64). Verilirse yalnız bunlar kullanılır;
   * verilmezse anahtarlar `GET /sdk/v1/keys` ile alınıp cihazda saklanır.
   */
  signingPublicKeys?: readonly string[];
  /**
   * `true` ise gerçek mağaza çağrılmaz: teklifler fiyatsız Test Store ürünleriyle döner, satın almalar Monaryo
   * Test Store'una yazılır (sözleşme 3.9; konsolda açılmış olmalı). Yalnız geliştirme ve test içindir.
   */
  useTestStore?: boolean;
  /**
   * Gözlemci kipi: uygulama kendi satın alma kodunu korur, Monaryo işlemleri yalnız kaydeder. SDK işlem bitirmez,
   * onaylamaz (acknowledge) ve tüketmez; satın almayı `recordPurchase` ile bildirin. `purchasePackage`,
   * `changeSubscription` ve `presentPaywall` `observer_mode_enabled` verir. `useTestStore` ile birlikte kullanılamaz.
   */
  observerMode?: boolean;
  /**
   * Monaryo sunucusuna ulaşılamazken (ağ hatası ya da 5xx) yapılan satın alma, mağazanın cihazda doğruladığı işleme ve
   * sunucunun önceden imzalayıp gönderdiği ürün-hak eşlemesine dayanarak geçici hak açsın mı (sözleşme 7.7)? En çok 3 gün
   * sürer, hakta `isProvisional: true` görünür; sunucuya ulaşılınca sunucunun yanıtı geçerli olur. Verilmezse
   * `informational` kipinde açık, `enforced` kipinde kapalıdır. `disabled` kipinde, gözlemci kipinde, Test Store'da ve
   * Amazon'da her zaman kapalıdır.
   */
  offlinePurchaseAccess?: boolean | null;
  /**
   * Yalnız iOS (16.4+): App Store'dan başlatılan satın almalarda çağrılır ve `'purchaseNow'` ya da `'defer'` döndürür
   * (ya da bunlara çözülen bir promise). Verilmezse SDK satın almayı hemen tamamlar. Hata fırlatır ya da geçersiz bir
   * değer döndürürse `'purchaseNow'` sayılır. Ertelenen satın alma `purchaseIntent(productIdentifier)` ile başlatılır.
   * Gözlemci kipinde ve Test Store'da SDK bu satın almaları dinlemez; Android'de çağrılmaz.
   */
  onPurchaseIntent?: PurchaseIntentListener | null;
  /** Android'e özgü seçenekler. */
  android?: {
    /** Satın alındıktan sonra tüketilecek (consume) tek seferlik Play ürün kimlikleri. */
    consumableProductIds?: readonly string[];
    /**
     * Satın almaların yapıldığı mağaza; varsayılan `google`. `amazon` yalnız Amazon Appstore'a çıkan Android yapısında
     * kullanılır ve Gradle'da `monaryoAmazon=true` ister (README "Amazon Appstore"). iOS ve web'de Amazon yoktur; bu
     * seçenek orada yok sayılır.
     */
    store?: AndroidStore;
  };
}

/** `addCustomerInfoUpdateListener` dinleyicisi. */
export type CustomerInfoUpdateListener = (customerInfo: CustomerInfo) => void;
