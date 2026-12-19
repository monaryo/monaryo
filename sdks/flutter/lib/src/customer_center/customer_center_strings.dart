import '../sdk_language.dart';
import 'customer_center_translations.dart';

/// Customer Center ekranının SDK içindeki metinleri.
///
/// Cihaz dilinin metinleri, dil SDK'da yoksa İngilizce metinler kullanılır.
/// Uygulama [copyWith] ile tek tek metinleri geçersiz kılabilir.
/// `{date}` ve `{appUserId}` yer tutucuları çalışma anında doldurulur.
class CustomerCenterStrings {
  /// Tüm metinleri vererek yeni bir metin kümesi oluşturur.
  const CustomerCenterStrings({
    required this.languageCode,
    required this.title,
    required this.activeHeader,
    required this.pastHeader,
    required this.emptyTitle,
    required this.emptyMessage,
    required this.loading,
    required this.loadFailed,
    required this.retry,
    required this.close,
    required this.manageSubscription,
    required this.restorePurchases,
    required this.restoreSucceeded,
    required this.restoreNothingFound,
    required this.restoreFailed,
    required this.contactSupport,
    required this.supportEmailSubject,
    required this.statusActive,
    required this.statusInGracePeriod,
    required this.statusInBillingRetry,
    required this.statusPaused,
    required this.statusExpired,
    required this.statusRevoked,
    required this.statusUnknown,
    required this.renewsOn,
    required this.expiresOn,
    required this.expiredOn,
    required this.lifetime,
    required this.storeApple,
    required this.storeGoogle,
    required this.storeStripe,
    required this.storeTest,
    required this.storeUnknown,
    required this.sandboxBadge,
    required this.testBadge,
    required this.months,
    required this.dateTemplate,
    this.storeWeb = 'Web',
    this.manageWebSubscription = _englishManageWeb,
    this.webManagementNotice = _englishWebNotice,
    this.manageFailed = _englishManageFailed,
    this.storeAmazon = 'Amazon Appstore',
    this.amazonManagementNotice = _englishAmazonNotice,
    this.cancelSubscription = 'Cancel subscription',
    this.requestRefund = 'Request a refund',
    this.cancelFlowTitle = 'Why do you want to cancel?',
    this.refundFlowTitle = 'Why do you want a refund?',
    this.continueToCancel = 'Continue to cancel',
    this.continueToRefund = 'Continue to refund',
    this.flowBack = 'Back',
    this.flowNext = 'Next',
    this.flowComment = 'Anything to add? (optional)',
    this.flowOfferApplied = 'The offer has been applied to your subscription.',
    this.flowOfferPending = 'The purchase is waiting for approval.',
    this.flowOfferFailed =
        'The offer couldn’t be applied. You can try again or continue.',
    this.flowPlanChanged = 'Your plan change has been received.',
    this.flowAccessGranted = 'Extra access has been added to your account.',
    this.flowReasons = _englishReasons,
    this.flowOffers = _englishOffers,
  });

  // Alanlar sonradan eklendi; kendi metin kümesini kuran uygulamalar bozulmasın
  // diye İngilizce varsayılanları vardır.
  static const String _englishManageWeb = 'Manage web subscription';
  static const String _englishWebNotice =
      'This subscription was purchased on the web. To cancel it or change your '
      'card, use your account on the website or contact support.';
  static const String _englishAmazonNotice =
      'This subscription was purchased from the Amazon Appstore. To change or '
      'cancel it, open the subscriptions section of the Amazon Appstore or '
      'your Amazon account.';
  static const String _englishManageFailed =
      'Couldn’t open the management page. Please try again.';

  static const Map<String, String> _englishReasons = <String, String>{
    'cancel.too_expensive': 'Too expensive',
    'cancel.not_using': 'I don’t use it enough',
    'cancel.missing_features': 'Missing a feature I need',
    'cancel.technical_issues': 'Technical issues',
    'cancel.found_alternative': 'Found another app',
    'cancel.temporary': 'I only needed it for a while',
    'cancel.other': 'Another reason',
    'refund.accidental_purchase': 'I bought it by accident',
    'refund.not_as_expected': 'Not what I expected',
    'refund.technical_issues': 'Technical issues',
    'refund.forgot_to_cancel': 'I forgot to cancel',
    'refund.other': 'Another reason',
  };
  static const Map<String, CustomerCenterOfferStrings>
  _englishOffers = <String, CustomerCenterOfferStrings>{
    'promotional': CustomerCenterOfferStrings(
      title: 'We have an offer for you',
      message: 'You can keep your subscription at a discounted price.',
      button: 'Use offer',
    ),
    'win_back': CustomerCenterOfferStrings(
      title: 'Welcome back',
      message: 'You can restart your subscription at a discounted price.',
      button: 'Use offer',
    ),
    'google_offer': CustomerCenterOfferStrings(
      title: 'We have an offer for you',
      message: 'You can keep your subscription at a discounted price.',
      button: 'Use offer',
    ),
    'pause': CustomerCenterOfferStrings(
      title: 'Want to take a break?',
      message:
          'You can pause your subscription for a while instead of cancelling.',
      button: 'Pause subscription',
    ),
    'switch_plan': CustomerCenterOfferStrings(
      title: 'There is a plan that may fit better',
      message: 'You can switch to another plan instead of cancelling.',
      button: 'Switch plan',
    ),
    'support': CustomerCenterOfferStrings(
      title: 'We can help',
      message: 'Tell us what went wrong and we will do our best to fix it.',
      button: 'Contact support',
    ),
    'message': CustomerCenterOfferStrings(title: 'Good to know'),
    'promotional_access': CustomerCenterOfferStrings(
      title: 'Let us give you extra time',
      message: 'You can get free extra access instead of a refund.',
      button: 'Get extra time',
    ),
  };

  /// Dil koduna göre metinleri döndürür (ör. `de`, `pt-BR`, `iw`); SDK'da
  /// metni olmayan dilde İngilizce döner.
  factory CustomerCenterStrings.forLanguage(String languageCode) {
    final String? language = matchSdkLanguage(languageCode);
    if (language == 'tr') return turkish;
    return customerCenterTranslations[language] ?? english;
  }

  /// Metinlerin dili.
  final String languageCode;

  /// Ekran başlığı.
  final String title;

  /// Etkin abonelikler bölüm başlığı.
  final String activeHeader;

  /// Geçmiş abonelikler bölüm başlığı.
  final String pastHeader;

  /// Etkin abonelik yokken başlık.
  final String emptyTitle;

  /// Etkin abonelik yokken açıklama.
  final String emptyMessage;

  /// Yükleniyor durumunun ekran okuyucu etiketi.
  final String loading;

  /// Bilgiler alınamadığında gösterilen mesaj.
  final String loadFailed;

  /// Yeniden dene düğmesi.
  final String retry;

  /// Kapat düğmesi.
  final String close;

  /// Aboneliği yönet eylemi.
  final String manageSubscription;

  /// Satın alımları geri yükle eylemi.
  final String restorePurchases;

  /// Geri yükleme sonrası etkin hak varsa mesaj.
  final String restoreSucceeded;

  /// Geri yükleme sonrası etkin hak yoksa mesaj.
  final String restoreNothingFound;

  /// Geri yükleme başarısız olduğunda mesaj.
  final String restoreFailed;

  /// Destekle iletişim eylemi.
  final String contactSupport;

  /// Destek e-postasının konu satırı; `{appUserId}` içerir.
  final String supportEmailSubject;

  /// Durum: etkin.
  final String statusActive;

  /// Durum: ek süre içinde.
  final String statusInGracePeriod;

  /// Durum: ödeme yeniden deneniyor.
  final String statusInBillingRetry;

  /// Durum: duraklatıldı.
  final String statusPaused;

  /// Durum: süresi doldu.
  final String statusExpired;

  /// Durum: geri alındı.
  final String statusRevoked;

  /// Durum: bilinmiyor.
  final String statusUnknown;

  /// Yenilenme tarihi; `{date}` içerir.
  final String renewsOn;

  /// Bitiş tarihi (yenilenmeyecek); `{date}` içerir.
  final String expiresOn;

  /// Sona erme tarihi (geçmiş); `{date}` içerir.
  final String expiredOn;

  /// Süresiz (tek seferlik) hak etiketi.
  final String lifetime;

  /// Mağaza adı: App Store.
  final String storeApple;

  /// Mağaza adı: Google Play.
  final String storeGoogle;

  /// Mağaza adı: Stripe (web).
  final String storeStripe;

  /// Mağaza adı: Stripe dışındaki web ödeme sağlayıcıları (Paddle, iyzico).
  final String storeWeb;

  /// Web aboneliğini yönet eylemi (`getWebManagementUrl` verilince).
  final String manageWebSubscription;

  /// Web aboneliği olup yönetim bağlantısı olmadığında gösterilen açıklama.
  final String webManagementNotice;

  /// Web yönetim sayfası açılamadığında mesaj.
  final String manageFailed;

  /// Mağaza adı: Amazon Appstore.
  final String storeAmazon;

  /// Etkin Amazon aboneliğinin nereden yönetileceğini anlatan açıklama.
  final String amazonManagementNotice;

  /// Aboneliği iptal et eylemi (konsolda iptal akışı açıksa).
  final String cancelSubscription;

  /// İade iste eylemi (konsolda iade akışı açıksa).
  final String requestRefund;

  /// İptal anketinin başlığı.
  final String cancelFlowTitle;

  /// İade anketinin başlığı.
  final String refundFlowTitle;

  /// Mağazanın iptal sayfasına geç.
  final String continueToCancel;

  /// Mağazanın iade sayfasına geç.
  final String continueToRefund;

  /// Abonelik listesine dön.
  final String flowBack;

  /// Anketteki açıklamayı gönder.
  final String flowNext;

  /// Açıklama alanının etiketi.
  final String flowComment;

  /// Teklif uygulandığında mesaj.
  final String flowOfferApplied;

  /// Teklif satın alması onay beklerken mesaj.
  final String flowOfferPending;

  /// Teklif uygulanamadığında mesaj.
  final String flowOfferFailed;

  /// Plan değişikliği alındığında mesaj.
  final String flowPlanChanged;

  /// Süreli erişim verildiğinde mesaj.
  final String flowAccessGranted;

  /// Hazır neden metinleri; anahtar `cancel.<kimlik>` ya da `refund.<kimlik>`.
  final Map<String, String> flowReasons;

  /// Hazır teklif metinleri; anahtar teklif türüdür.
  final Map<String, CustomerCenterOfferStrings> flowOffers;

  /// Mağaza adı: Test Store.
  final String storeTest;

  /// Mağaza adı: bilinmeyen.
  final String storeUnknown;

  /// Sandbox rozeti.
  final String sandboxBadge;

  /// Test Store rozeti.
  final String testBadge;

  /// Ay adları (Ocak/January … ), 12 öğe.
  final List<String> months;

  /// Tarih şablonu; `{day}`, `{month}`, `{year}` içerir.
  final String dateTemplate;

  /// [date] değerini cihaz saat diliminde bu dilin biçimiyle yazar.
  String formatDate(DateTime date) {
    final DateTime local = date.toLocal();
    return dateTemplate
        .replaceAll('{day}', '${local.day}')
        .replaceAll('{month}', months[local.month - 1])
        .replaceAll('{year}', '${local.year}');
  }

  /// Verilen alanları değiştirilmiş bir kopya döndürür.
  CustomerCenterStrings copyWith({
    String? title,
    String? activeHeader,
    String? pastHeader,
    String? emptyTitle,
    String? emptyMessage,
    String? loading,
    String? loadFailed,
    String? retry,
    String? close,
    String? manageSubscription,
    String? restorePurchases,
    String? restoreSucceeded,
    String? restoreNothingFound,
    String? restoreFailed,
    String? contactSupport,
    String? supportEmailSubject,
    String? statusActive,
    String? statusInGracePeriod,
    String? statusInBillingRetry,
    String? statusPaused,
    String? statusExpired,
    String? statusRevoked,
    String? statusUnknown,
    String? renewsOn,
    String? expiresOn,
    String? expiredOn,
    String? lifetime,
    String? storeApple,
    String? storeGoogle,
    String? storeStripe,
    String? storeTest,
    String? storeUnknown,
    String? sandboxBadge,
    String? testBadge,
    String? storeWeb,
    String? manageWebSubscription,
    String? webManagementNotice,
    String? manageFailed,
    String? storeAmazon,
    String? amazonManagementNotice,
    String? cancelSubscription,
    String? requestRefund,
    String? cancelFlowTitle,
    String? refundFlowTitle,
    String? continueToCancel,
    String? continueToRefund,
    String? flowBack,
    String? flowNext,
    String? flowComment,
    String? flowOfferApplied,
    String? flowOfferPending,
    String? flowOfferFailed,
    String? flowPlanChanged,
    String? flowAccessGranted,
    Map<String, String>? flowReasons,
    Map<String, CustomerCenterOfferStrings>? flowOffers,
  }) => CustomerCenterStrings(
    languageCode: languageCode,
    title: title ?? this.title,
    activeHeader: activeHeader ?? this.activeHeader,
    pastHeader: pastHeader ?? this.pastHeader,
    emptyTitle: emptyTitle ?? this.emptyTitle,
    emptyMessage: emptyMessage ?? this.emptyMessage,
    loading: loading ?? this.loading,
    loadFailed: loadFailed ?? this.loadFailed,
    retry: retry ?? this.retry,
    close: close ?? this.close,
    manageSubscription: manageSubscription ?? this.manageSubscription,
    restorePurchases: restorePurchases ?? this.restorePurchases,
    restoreSucceeded: restoreSucceeded ?? this.restoreSucceeded,
    restoreNothingFound: restoreNothingFound ?? this.restoreNothingFound,
    restoreFailed: restoreFailed ?? this.restoreFailed,
    contactSupport: contactSupport ?? this.contactSupport,
    supportEmailSubject: supportEmailSubject ?? this.supportEmailSubject,
    statusActive: statusActive ?? this.statusActive,
    statusInGracePeriod: statusInGracePeriod ?? this.statusInGracePeriod,
    statusInBillingRetry: statusInBillingRetry ?? this.statusInBillingRetry,
    statusPaused: statusPaused ?? this.statusPaused,
    statusExpired: statusExpired ?? this.statusExpired,
    statusRevoked: statusRevoked ?? this.statusRevoked,
    statusUnknown: statusUnknown ?? this.statusUnknown,
    renewsOn: renewsOn ?? this.renewsOn,
    expiresOn: expiresOn ?? this.expiresOn,
    expiredOn: expiredOn ?? this.expiredOn,
    lifetime: lifetime ?? this.lifetime,
    storeApple: storeApple ?? this.storeApple,
    storeGoogle: storeGoogle ?? this.storeGoogle,
    storeStripe: storeStripe ?? this.storeStripe,
    storeTest: storeTest ?? this.storeTest,
    storeUnknown: storeUnknown ?? this.storeUnknown,
    sandboxBadge: sandboxBadge ?? this.sandboxBadge,
    testBadge: testBadge ?? this.testBadge,
    storeWeb: storeWeb ?? this.storeWeb,
    manageWebSubscription: manageWebSubscription ?? this.manageWebSubscription,
    webManagementNotice: webManagementNotice ?? this.webManagementNotice,
    manageFailed: manageFailed ?? this.manageFailed,
    storeAmazon: storeAmazon ?? this.storeAmazon,
    amazonManagementNotice:
        amazonManagementNotice ?? this.amazonManagementNotice,
    cancelSubscription: cancelSubscription ?? this.cancelSubscription,
    requestRefund: requestRefund ?? this.requestRefund,
    cancelFlowTitle: cancelFlowTitle ?? this.cancelFlowTitle,
    refundFlowTitle: refundFlowTitle ?? this.refundFlowTitle,
    continueToCancel: continueToCancel ?? this.continueToCancel,
    continueToRefund: continueToRefund ?? this.continueToRefund,
    flowBack: flowBack ?? this.flowBack,
    flowNext: flowNext ?? this.flowNext,
    flowComment: flowComment ?? this.flowComment,
    flowOfferApplied: flowOfferApplied ?? this.flowOfferApplied,
    flowOfferPending: flowOfferPending ?? this.flowOfferPending,
    flowOfferFailed: flowOfferFailed ?? this.flowOfferFailed,
    flowPlanChanged: flowPlanChanged ?? this.flowPlanChanged,
    flowAccessGranted: flowAccessGranted ?? this.flowAccessGranted,
    flowReasons: flowReasons == null
        ? this.flowReasons
        : <String, String>{...this.flowReasons, ...flowReasons},
    flowOffers: flowOffers == null
        ? this.flowOffers
        : <String, CustomerCenterOfferStrings>{
            ...this.flowOffers,
            ...flowOffers,
          },
    months: months,
    dateTemplate: dateTemplate,
  );

  /// Türkçe metinler.
  static const CustomerCenterStrings turkish = CustomerCenterStrings(
    languageCode: 'tr',
    title: 'Aboneliğim',
    activeHeader: 'Etkin abonelikler',
    pastHeader: 'Geçmiş abonelikler',
    emptyTitle: 'Etkin aboneliğiniz yok',
    emptyMessage:
        'Daha önce satın aldıysanız satın alımlarınızı geri yükleyebilirsiniz.',
    loading: 'Abonelik bilgileri yükleniyor',
    loadFailed: 'Abonelik bilgileri alınamadı. Bağlantınızı kontrol edin.',
    retry: 'Yeniden dene',
    close: 'Kapat',
    manageSubscription: 'Aboneliği yönet',
    restorePurchases: 'Satın alımları geri yükle',
    restoreSucceeded: 'Satın alımlarınız geri yüklendi.',
    restoreNothingFound: 'Geri yüklenecek etkin bir satın alım bulunamadı.',
    restoreFailed: 'Satın alımlar geri yüklenemedi. Lütfen tekrar deneyin.',
    contactSupport: 'Destekle iletişime geç',
    supportEmailSubject: 'Abonelik desteği ({appUserId})',
    statusActive: 'Etkin',
    statusInGracePeriod: 'Ödeme sorunu (ek süre)',
    statusInBillingRetry: 'Ödeme yeniden deneniyor',
    statusPaused: 'Duraklatıldı',
    statusExpired: 'Süresi doldu',
    statusRevoked: 'İptal edildi',
    statusUnknown: 'Bilinmiyor',
    renewsOn: 'Yenilenme: {date}',
    expiresOn: 'Bitiş: {date}',
    expiredOn: 'Sona erdi: {date}',
    lifetime: 'Süresiz',
    storeApple: 'App Store',
    storeGoogle: 'Google Play',
    storeStripe: 'Web',
    storeTest: 'Test Store',
    storeUnknown: 'Diğer',
    storeWeb: 'Web',
    manageWebSubscription: 'Web aboneliğini yönet',
    webManagementNotice:
        'Bu abonelik web üzerinden satın alındı. İptal etmek ya da kartınızı '
        'değiştirmek için web sitesindeki hesabınızı kullanın veya destekle '
        'iletişime geçin.',
    manageFailed: 'Yönetim sayfası açılamadı. Lütfen yeniden deneyin.',
    amazonManagementNotice:
        'Bu abonelik Amazon Appstore’dan satın alındı. Değiştirmek ya da iptal '
        'etmek için Amazon Appstore’un veya Amazon hesabınızın abonelikler '
        'bölümünü açın.',
    cancelSubscription: 'Aboneliği iptal et',
    requestRefund: 'İade iste',
    cancelFlowTitle: 'Neden iptal etmek istiyorsunuz?',
    refundFlowTitle: 'Neden iade istiyorsunuz?',
    continueToCancel: 'İptal etmeye devam et',
    continueToRefund: 'İade istemeye devam et',
    flowBack: 'Geri',
    flowNext: 'İleri',
    flowComment: 'Eklemek istediğiniz bir şey var mı? (isteğe bağlı)',
    flowOfferApplied: 'Teklif aboneliğinize uygulandı.',
    flowOfferPending: 'Satın alma onay bekliyor.',
    flowOfferFailed:
        'Teklif uygulanamadı. Yeniden deneyebilir ya da devam edebilirsiniz.',
    flowPlanChanged: 'Plan değişikliğiniz alındı.',
    flowAccessGranted: 'Hesabınıza ek süre tanımlandı.',
    flowReasons: <String, String>{
      'cancel.too_expensive': 'Çok pahalı',
      'cancel.not_using': 'Yeterince kullanmıyorum',
      'cancel.missing_features': 'Aradığım özellik yok',
      'cancel.technical_issues': 'Teknik sorun yaşıyorum',
      'cancel.found_alternative': 'Başka bir uygulama buldum',
      'cancel.temporary': 'Yalnız kısa süre lazımdı',
      'cancel.other': 'Başka bir neden',
      'refund.accidental_purchase': 'Yanlışlıkla satın aldım',
      'refund.not_as_expected': 'Beklediğim gibi değil',
      'refund.technical_issues': 'Teknik sorun yaşıyorum',
      'refund.forgot_to_cancel': 'İptal etmeyi unuttum',
      'refund.other': 'Başka bir neden',
    },
    flowOffers: <String, CustomerCenterOfferStrings>{
      'promotional': CustomerCenterOfferStrings(
        title: 'Size özel bir teklifimiz var',
        message: 'Aboneliğinize indirimli fiyatla devam edebilirsiniz.',
        button: 'Teklifi kullan',
      ),
      'win_back': CustomerCenterOfferStrings(
        title: 'Tekrar hoş geldiniz',
        message: 'Aboneliğinizi indirimli fiyatla yeniden başlatabilirsiniz.',
        button: 'Teklifi kullan',
      ),
      'google_offer': CustomerCenterOfferStrings(
        title: 'Size özel bir teklifimiz var',
        message: 'Aboneliğinize indirimli fiyatla devam edebilirsiniz.',
        button: 'Teklifi kullan',
      ),
      'pause': CustomerCenterOfferStrings(
        title: 'Ara vermek ister misiniz?',
        message:
            'Aboneliğinizi iptal etmek yerine bir süre duraklatabilirsiniz.',
        button: 'Duraklatmayı aç',
      ),
      'switch_plan': CustomerCenterOfferStrings(
        title: 'Daha uygun bir plan var',
        message: 'İptal etmek yerine başka bir plana geçebilirsiniz.',
        button: 'Planı değiştir',
      ),
      'support': CustomerCenterOfferStrings(
        title: 'Yardımcı olabiliriz',
        message:
            'Yaşadığınız sorunu bize yazın, çözmek için elimizden geleni yapalım.',
        button: 'Desteğe yaz',
      ),
      'message': CustomerCenterOfferStrings(title: 'Bilmenizi isteriz'),
      'promotional_access': CustomerCenterOfferStrings(
        title: 'Size ek süre verelim',
        message: 'İade yerine ücretsiz ek erişim alabilirsiniz.',
        button: 'Ek süreyi al',
      ),
    },
    sandboxBadge: 'Sandbox',
    testBadge: 'Test',
    months: <String>[
      'Ocak',
      'Şubat',
      'Mart',
      'Nisan',
      'Mayıs',
      'Haziran',
      'Temmuz',
      'Ağustos',
      'Eylül',
      'Ekim',
      'Kasım',
      'Aralık',
    ],
    dateTemplate: '{day} {month} {year}',
  );

  /// İngilizce metinler.
  static const CustomerCenterStrings english = CustomerCenterStrings(
    languageCode: 'en',
    title: 'My subscription',
    activeHeader: 'Active subscriptions',
    pastHeader: 'Past subscriptions',
    emptyTitle: 'No active subscription',
    emptyMessage: 'If you purchased before, you can restore your purchases.',
    loading: 'Loading subscription details',
    loadFailed:
        'Couldn’t load your subscription details. Check your connection.',
    retry: 'Try again',
    close: 'Close',
    manageSubscription: 'Manage subscription',
    restorePurchases: 'Restore purchases',
    restoreSucceeded: 'Your purchases have been restored.',
    restoreNothingFound: 'No active purchases were found to restore.',
    restoreFailed: 'Couldn’t restore purchases. Please try again.',
    contactSupport: 'Contact support',
    supportEmailSubject: 'Subscription support ({appUserId})',
    statusActive: 'Active',
    statusInGracePeriod: 'Payment issue (grace period)',
    statusInBillingRetry: 'Retrying payment',
    statusPaused: 'Paused',
    statusExpired: 'Expired',
    statusRevoked: 'Revoked',
    statusUnknown: 'Unknown',
    renewsOn: 'Renews on {date}',
    expiresOn: 'Expires on {date}',
    expiredOn: 'Expired on {date}',
    lifetime: 'Lifetime',
    storeApple: 'App Store',
    storeGoogle: 'Google Play',
    storeStripe: 'Web',
    storeTest: 'Test Store',
    storeUnknown: 'Other',
    sandboxBadge: 'Sandbox',
    testBadge: 'Test',
    months: <String>[
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ],
    dateTemplate: '{month} {day}, {year}',
  );
}

/// Bir teklif türünün hazır metinleri; konsolda metin verilirse o gösterilir.
class CustomerCenterOfferStrings {
  /// Yeni bir metin kümesi oluşturur.
  const CustomerCenterOfferStrings({
    required this.title,
    this.message = '',
    this.button = '',
  });

  /// Başlık.
  final String title;

  /// Açıklama.
  final String message;

  /// Teklifi kullan düğmesi.
  final String button;
}
