import 'dart:ui' show Locale;

import '../models/customer_info.dart';
import '../store/monaryo_store.dart';
import 'customer_center_flow.dart';
import 'customer_center_strings.dart';

/// Customer Center seçenekleri.
class CustomerCenterOptions {
  /// Yeni seçenekler oluşturur.
  const CustomerCenterOptions({
    this.supportEmail,
    this.supportUrl,
    this.localeOverride,
    this.strings,
    this.androidPackageName,
  });

  /// Destek e-posta adresi; verilirse "Destekle iletişime geç" `mailto:`
  /// bağlantısı açar (konu satırında `appUserId` bulunur).
  final String? supportEmail;

  /// Destek sayfası; [supportEmail] yoksa kullanılır.
  final Uri? supportUrl;

  /// Cihaz dili yerine kullanılacak yerel ayar.
  final Locale? localeOverride;

  /// Metin geçersiz kılmaları; verilmezse dile göre yerleşik metinler.
  final CustomerCenterStrings? strings;

  /// Android uygulama paket adı (ör. `com.acme.app`). Verilirse Google
  /// Play yönetim bağlantısı ilgili aboneliğe (`sku` + `package`) gider.
  final String? androidPackageName;
}

/// Customer Center satırındaki abonelik durumu grubu.
enum CustomerCenterRowKind {
  /// Etkin (ödeme sorunlu ya da duraklatılmış dahil).
  active,

  /// Geçmiş (süresi dolmuş ya da geri alınmış).
  past,
}

/// Customer Center'daki tek abonelik/hak satırı.
class CustomerCenterRow {
  /// Yeni bir satır oluşturur.
  const CustomerCenterRow({
    required this.productId,
    required this.store,
    required this.status,
    required this.kind,
    required this.statusLabel,
    required this.storeLabel,
    this.dateLabel,
    this.badge,
  });

  /// Ürün kimliği.
  final String productId;

  /// Mağaza.
  final Store store;

  /// Abonelik durumu.
  final SubscriptionStatus status;

  /// Etkin ya da geçmiş.
  final CustomerCenterRowKind kind;

  /// Yerelleştirilmiş durum etiketi.
  final String statusLabel;

  /// Yerelleştirilmiş mağaza adı.
  final String storeLabel;

  /// Yenilenme/bitiş tarihi etiketi; yoksa `null`.
  final String? dateLabel;

  /// `Sandbox` ya da `Test` rozeti; yoksa `null`.
  final String? badge;

  /// Ekran okuyucu için tek parça etiket.
  String get semanticLabel => <String>[
    productId,
    statusLabel,
    ?dateLabel,
    storeLabel,
    ?badge,
  ].join(', ');
}

/// Customer Center eylem türü.
enum CustomerCenterActionType {
  /// Aboneliği mağazada yönet.
  manageSubscription,

  /// Web aboneliğini yönet; adres uygulamanın sunucusundan istenir.
  manageWebSubscription,

  /// Aboneliği iptal et; yalnız konsolda iptal akışı açıksa görünür.
  cancelSubscription,

  /// İade iste; yalnız konsolda iade akışı açıksa görünür.
  requestRefund,

  /// Satın alımları geri yükle.
  restorePurchases,

  /// Destekle iletişim.
  contactSupport,
}

/// Customer Center'da görünen bir eylem.
class CustomerCenterAction {
  /// Yeni bir eylem oluşturur.
  const CustomerCenterAction({
    required this.type,
    required this.label,
    this.url,
  });

  /// Eylem türü.
  final CustomerCenterActionType type;

  /// Yerelleştirilmiş etiket.
  final String label;

  /// Açılacak adres (yönetim ve destek eylemlerinde).
  final Uri? url;
}

/// Customer Center'ın platformdan bağımsız, test edilebilir çizim modeli.
class CustomerCenterRenderModel {
  /// Yeni bir model oluşturur; genellikle [build] kullanılır.
  const CustomerCenterRenderModel({
    required this.strings,
    required this.activeRows,
    required this.pastRows,
    required this.actions,
    this.cancelTarget,
    this.refundTarget,
    this.webManagementNotice,
    this.amazonManagementNotice,
  });

  /// Apple abonelik yönetimi adresi (StoreKit yönetim ekranı eklentide
  /// bulunmadığında kullanılır).
  static final Uri appleSubscriptionsUrl = Uri.parse(
    'https://apps.apple.com/account/subscriptions',
  );

  /// Google Play abonelik yönetimi adresi.
  static final Uri googleSubscriptionsUrl = Uri.parse(
    'https://play.google.com/store/account/subscriptions',
  );

  /// Apple'ın iade isteme sayfası.
  static final Uri appleRefundUrl = Uri.parse(
    'https://reportaproblem.apple.com/',
  );

  /// Google'ın "Google Play'de iade isteme" sayfası.
  static final Uri googleRefundUrl = Uri.parse(
    'https://support.google.com/googleplay/answer/15574897',
  );

  /// [info] ve seçeneklerden modeli kurar.
  ///
  /// [canOpenUrls] `false` ise bağlantı gerektiren eylemler (yönetim,
  /// destek) gösterilmez. [canManageWebSubscription], uygulama web aboneliği
  /// için yönetim adresi verebiliyorsa `true` olur. [deviceStore], cihazın
  /// mağazası platformun varsayılanından farklıysa verilir (Amazon Appstore).
  /// [centerConfig], konsoldaki iptal ve iade akışı ayarıdır; verilmezse bu
  /// eylemler gösterilmez. [now], durumu bilinmeyen aboneliklerin bitiş
  /// tarihiyle karşılaştırılır (varsayılan: şimdiki zaman).
  static CustomerCenterRenderModel build({
    required CustomerInfo info,
    required MonaryoPlatform platform,
    required Locale locale,
    CustomerCenterOptions options = const CustomerCenterOptions(),
    bool canOpenUrls = true,
    bool canManageWebSubscription = false,
    Store? deviceStore,
    CustomerCenterConfig? centerConfig,
    DateTime? now,
  }) {
    final DateTime current = (now ?? DateTime.now()).toUtc();
    final CustomerCenterStrings strings =
        options.strings ??
        CustomerCenterStrings.forLanguage(
          (options.localeOverride ?? locale).languageCode,
        );

    // Aynı ürünün birden çok kaydı varsa en yeni satın alma gösterilir.
    final Map<String, SubscriptionInfo> latest = <String, SubscriptionInfo>{};
    for (final SubscriptionInfo s in info.subscriptions) {
      final String key = '${s.store.name}:${s.productId}';
      final SubscriptionInfo? current = latest[key];
      if (current == null || _isNewer(s, current)) latest[key] = s;
    }
    final List<CustomerCenterRow> active = <CustomerCenterRow>[];
    final List<CustomerCenterRow> past = <CustomerCenterRow>[];
    for (final SubscriptionInfo s in latest.values) {
      final CustomerCenterRow row = _subscriptionRow(s, strings, current);
      (row.kind == CustomerCenterRowKind.active ? active : past).add(row);
    }
    // Abonelik olmayan etkin haklar (ör. ömür boyu satın alma).
    final Set<String> subscribed = <String>{
      for (final SubscriptionInfo s in info.subscriptions) s.productId,
    };
    for (final EntitlementInfo e in info.activeEntitlements.values) {
      if (subscribed.contains(e.productId)) continue;
      if (active.any((CustomerCenterRow r) => r.productId == e.productId)) {
        continue;
      }
      active.add(
        CustomerCenterRow(
          productId: e.productId,
          store: e.store,
          status: SubscriptionStatus.active,
          kind: CustomerCenterRowKind.active,
          statusLabel: strings.statusActive,
          storeLabel: _storeLabel(e.store, strings),
          dateLabel: e.expiresAt == null
              ? strings.lifetime
              : strings.expiresOn.replaceAll(
                  '{date}',
                  strings.formatDate(e.expiresAt!),
                ),
          badge: _badge(e.store, e.isSandbox, strings),
        ),
      );
    }
    past.sort((CustomerCenterRow a, CustomerCenterRow b) {
      return a.productId.compareTo(b.productId);
    });

    final bool hasWebSubscription = active.any(
      (CustomerCenterRow r) =>
          r.store.isWeb && subscribed.contains(r.productId),
    );
    final bool canManageWeb =
        hasWebSubscription && canOpenUrls && canManageWebSubscription;
    bool managesWeb = canManageWeb;
    final List<CustomerCenterAction> actions = <CustomerCenterAction>[];
    if (canOpenUrls) {
      final Uri? manage = managementUri(
        info: info,
        platform: platform,
        rows: active,
        androidPackageName: options.androidPackageName,
        deviceStore: deviceStore,
      );
      if (manage != null) {
        // Adres mağazanın değilse web aboneliğinin yönetim sayfasıdır.
        managesWeb = managesWeb || !_isStoreUrl(manage);
        actions.add(
          CustomerCenterAction(
            type: CustomerCenterActionType.manageSubscription,
            label: strings.manageSubscription,
            url: manage,
          ),
        );
      }
    }
    if (canManageWeb) {
      actions.add(
        CustomerCenterAction(
          type: CustomerCenterActionType.manageWebSubscription,
          label: strings.manageWebSubscription,
        ),
      );
    }
    final Store nativeStore =
        deviceStore ??
        (platform == MonaryoPlatform.android ? Store.google : Store.apple);
    final CustomerCenterRow? cancel = canOpenUrls
        ? _cancelRow(info, active, nativeStore, canManageWeb)
        : null;
    final Uri? cancelUrl = cancel == null
        ? null
        : managementUri(
            info: info,
            platform: platform,
            rows: <CustomerCenterRow>[cancel],
            androidPackageName: options.androidPackageName,
            deviceStore: deviceStore,
          );
    final CustomerCenterRow? refund = canOpenUrls
        ? _refundRow(info, active, nativeStore)
        : null;
    if (centerConfig?.cancel != null && cancel != null) {
      actions.add(
        CustomerCenterAction(
          type: CustomerCenterActionType.cancelSubscription,
          label: strings.cancelSubscription,
          url: cancelUrl,
        ),
      );
    }
    actions.add(
      CustomerCenterAction(
        type: CustomerCenterActionType.restorePurchases,
        label: strings.restorePurchases,
      ),
    );
    if (centerConfig?.refund != null && refund != null) {
      actions.add(
        CustomerCenterAction(
          type: CustomerCenterActionType.requestRefund,
          label: strings.requestRefund,
          url: refund.store == Store.apple ? appleRefundUrl : googleRefundUrl,
        ),
      );
    }
    if (canOpenUrls) {
      final Uri? support = supportUri(
        options: options,
        strings: strings,
        appUserId: info.appUserId,
      );
      if (support != null) {
        actions.add(
          CustomerCenterAction(
            type: CustomerCenterActionType.contactSupport,
            label: strings.contactSupport,
            url: support,
          ),
        );
      }
    }
    return CustomerCenterRenderModel(
      strings: strings,
      activeRows: List<CustomerCenterRow>.unmodifiable(active),
      pastRows: List<CustomerCenterRow>.unmodifiable(past),
      actions: List<CustomerCenterAction>.unmodifiable(actions),
      cancelTarget: _target(cancel),
      refundTarget: _target(refund),
      webManagementNotice: hasWebSubscription && !managesWeb
          ? strings.webManagementNotice
          : null,
      amazonManagementNotice:
          active.any(
            (CustomerCenterRow r) =>
                r.store == Store.amazon && subscribed.contains(r.productId),
          )
          ? strings.amazonManagementNotice
          : null,
    );
  }

  /// Kullanılan metinler.
  final CustomerCenterStrings strings;

  /// Etkin abonelik ve haklar.
  final List<CustomerCenterRow> activeRows;

  /// Geçmiş abonelikler.
  final List<CustomerCenterRow> pastRows;

  /// Görünür eylemler (sırasıyla).
  final List<CustomerCenterAction> actions;

  /// İptal akışının konusu olan abonelik; yoksa `null`.
  final CustomerCenterTarget? cancelTarget;

  /// İade akışının konusu olan satın alım; yoksa `null`.
  final CustomerCenterTarget? refundTarget;

  /// Etkin web aboneliği olup yönetim bağlantısı olmadığında gösterilen
  /// açıklama; diğer durumlarda `null`.
  final String? webManagementNotice;

  /// Etkin Amazon aboneliğinin nereden yönetileceği; Amazon uygulamaya yönetim
  /// bağlantısı vermez (sözleşme 3.12). Amazon aboneliği yoksa `null`.
  final String? amazonManagementNotice;

  /// Etkin abonelik/hak yoksa `true`; boş durum çizilir.
  bool get isEmpty => activeRows.isEmpty;

  /// [type] eylemi görünürse onu döndürür.
  CustomerCenterAction? action(CustomerCenterActionType type) {
    for (final CustomerCenterAction a in actions) {
      if (a.type == type) return a;
    }
    return null;
  }

  static CustomerCenterTarget? _target(CustomerCenterRow? row) => row == null
      ? null
      : CustomerCenterTarget(productId: row.productId, store: row.store.name);

  static bool _renews(CustomerInfo info, CustomerCenterRow row) =>
      info.subscriptions.any(
        (SubscriptionInfo s) =>
            s.productId == row.productId && s.store == row.store && s.willRenew,
      );

  /// Yenilenen ve buradan iptal edilebilen abonelik. Önce cihazın mağazası
  /// seçilir; öteki mağazanınki yalnız tek mağaza varsa seçilir, çünkü
  /// sunucunun yönetim adresi tek mağazaya aittir.
  static CustomerCenterRow? _cancelRow(
    CustomerInfo info,
    List<CustomerCenterRow> active,
    Store nativeStore,
    bool canManageWeb,
  ) {
    final List<CustomerCenterRow> renewing = active
        .where((CustomerCenterRow r) => _renews(info, r))
        .toList();
    final CustomerCenterRow? row =
        renewing
            .where((CustomerCenterRow r) => r.store == nativeStore)
            .firstOrNull ??
        renewing.firstOrNull;
    if (row == null) return null;
    if (row.store != nativeStore &&
        active.any((CustomerCenterRow r) => r.store != row.store)) {
      return null;
    }
    if (row.store.isWeb && canManageWeb) return row;
    final bool manageable = switch (row.store) {
      Store.apple || Store.google => true,
      Store.test || Store.unknown => false,
      _ => _parseUrl(info.managementUrl) != null,
    };
    return manageable ? row : null;
  }

  /// İadesi mağaza sayfasından istenebilen satın alım; yenilenen önceliklidir.
  static CustomerCenterRow? _refundRow(
    CustomerInfo info,
    List<CustomerCenterRow> active,
    Store nativeStore,
  ) {
    final List<CustomerCenterRow> rows = active
        .where(
          (CustomerCenterRow r) =>
              r.store == nativeStore &&
              (r.store == Store.apple || r.store == Store.google),
        )
        .toList();
    return rows.where((CustomerCenterRow r) => _renews(info, r)).firstOrNull ??
        rows.firstOrNull;
  }

  /// Aboneliği yönetme adresi.
  ///
  /// Web aboneliği olmayan ilk etkin satırın mağazası esas alınır (etkin satır
  /// yoksa platform):
  /// * Apple: `managementUrl`, yoksa App Store abonelikler sayfası.
  /// * Google: [androidPackageName] verildiyse ilgili aboneliğe giden
  ///   `…/subscriptions?sku=…&package=…`, yoksa `managementUrl`, o da yoksa
  ///   Google Play abonelikler sayfası.
  /// * Yalnız web aboneliği (Stripe, Paddle, iyzico) varsa ya da web ödemesi
  ///   kullanılan platformda: `managementUrl`; App Store ve Google Play
  ///   sayfaları web aboneliğini göstermediğinden bunlar döndürülmez.
  /// * Amazon: sunucu adres vermez; yerine [amazonManagementNotice] gösterilir.
  /// * Test Store: yok (Test Store konsoldan yönetilir).
  static Uri? managementUri({
    required CustomerInfo info,
    required MonaryoPlatform platform,
    required List<CustomerCenterRow> rows,
    String? androidPackageName,
    Store? deviceStore,
  }) {
    final CustomerCenterRow? row =
        rows
            .where(
              (CustomerCenterRow r) =>
                  !r.store.isWeb && r.store != Store.amazon,
            )
            .firstOrNull ??
        rows.firstOrNull;
    final Store store =
        row?.store ??
        deviceStore ??
        switch (platform) {
          MonaryoPlatform.ios => Store.apple,
          MonaryoPlatform.android => Store.google,
          _ => Store.unknown,
        };
    final Uri? fromServer = _parseUrl(info.managementUrl);
    switch (store) {
      case Store.apple:
        return fromServer ?? appleSubscriptionsUrl;
      case Store.google:
        final String? packageName = androidPackageName?.trim();
        if (row != null && packageName != null && packageName.isNotEmpty) {
          return googleSubscriptionsUrl.replace(
            queryParameters: <String, String>{
              'sku': row.productId,
              'package': packageName,
            },
          );
        }
        return fromServer ?? googleSubscriptionsUrl;
      case Store.stripe:
      case Store.paddle:
      case Store.iyzico:
        return fromServer == null || _isStoreUrl(fromServer)
            ? null
            : fromServer;
      case Store.amazon:
      case Store.unknown:
        return fromServer;
      case Store.test:
        return null;
    }
  }

  /// Destek adresi: e-posta varsa `mailto:` (konu satırında `appUserId`),
  /// yoksa destek sayfası; ikisi de yoksa `null`.
  static Uri? supportUri({
    required CustomerCenterOptions options,
    required CustomerCenterStrings strings,
    required String appUserId,
  }) {
    final String? email = options.supportEmail?.trim();
    if (email != null && email.isNotEmpty) {
      final String subject = strings.supportEmailSubject.replaceAll(
        '{appUserId}',
        appUserId,
      );
      // Boşluk `+` yerine `%20` olarak kodlanır; e-posta istemcileri `+`
      // işaretini olduğu gibi gösterir.
      return Uri.parse(
        'mailto:${Uri.encodeComponent(email).replaceAll('%40', '@')}'
        '?subject=${Uri.encodeComponent(subject)}',
      );
    }
    return options.supportUrl;
  }

  static bool _isStoreUrl(Uri url) =>
      url.host == 'apple.com' ||
      url.host.endsWith('.apple.com') ||
      url.host == 'play.google.com';

  static Uri? _parseUrl(String? value) {
    if (value == null || value.isEmpty) return null;
    final Uri? uri = Uri.tryParse(value);
    return uri != null && uri.hasScheme ? uri : null;
  }

  static bool _isNewer(SubscriptionInfo a, SubscriptionInfo b) {
    final DateTime? da = a.purchasedAt;
    final DateTime? db = b.purchasedAt;
    if (da == null) return false;
    if (db == null) return true;
    return da.isAfter(db);
  }

  static CustomerCenterRow _subscriptionRow(
    SubscriptionInfo s,
    CustomerCenterStrings strings,
    DateTime now,
  ) {
    final bool isActive = switch (s.status) {
      SubscriptionStatus.active ||
      SubscriptionStatus.inGracePeriod ||
      SubscriptionStatus.inBillingRetry ||
      SubscriptionStatus.paused => true,
      SubscriptionStatus.expired || SubscriptionStatus.revoked => false,
      // Bilinmeyen durumda bitiş tarihi geçmediyse etkin sayılır.
      SubscriptionStatus.unknown =>
        s.expiresAt != null && s.expiresAt!.isAfter(now),
    };
    final String? date = s.expiresAt == null
        ? null
        : strings.formatDate(s.expiresAt!);
    String? dateLabel;
    if (date != null) {
      if (!isActive) {
        dateLabel = strings.expiredOn.replaceAll('{date}', date);
      } else if (s.status == SubscriptionStatus.active && s.willRenew) {
        dateLabel = strings.renewsOn.replaceAll('{date}', date);
      } else {
        dateLabel = strings.expiresOn.replaceAll('{date}', date);
      }
    }
    return CustomerCenterRow(
      productId: s.productId,
      store: s.store,
      status: s.status,
      kind: isActive
          ? CustomerCenterRowKind.active
          : CustomerCenterRowKind.past,
      statusLabel: switch (s.status) {
        SubscriptionStatus.active => strings.statusActive,
        SubscriptionStatus.inGracePeriod => strings.statusInGracePeriod,
        SubscriptionStatus.inBillingRetry => strings.statusInBillingRetry,
        SubscriptionStatus.paused => strings.statusPaused,
        SubscriptionStatus.expired => strings.statusExpired,
        SubscriptionStatus.revoked => strings.statusRevoked,
        SubscriptionStatus.unknown => strings.statusUnknown,
      },
      storeLabel: _storeLabel(s.store, strings),
      dateLabel: dateLabel,
      badge: _badge(s.store, s.isSandbox, strings),
    );
  }

  static String _storeLabel(Store store, CustomerCenterStrings strings) =>
      switch (store) {
        Store.apple => strings.storeApple,
        Store.google => strings.storeGoogle,
        Store.amazon => strings.storeAmazon,
        Store.stripe => strings.storeStripe,
        Store.paddle || Store.iyzico => strings.storeWeb,
        Store.test => strings.storeTest,
        Store.unknown => strings.storeUnknown,
      };

  static String? _badge(
    Store store,
    bool isSandbox,
    CustomerCenterStrings strings,
  ) {
    if (store == Store.test) return strings.testBadge;
    return isSandbox ? strings.sandboxBadge : null;
  }
}
