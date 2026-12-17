import 'dart:convert';

import 'package:flutter/foundation.dart' show kDebugMode, visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';

import '../errors.dart';
import '../logging.dart';
import '../models/customer_info.dart';
import '../models/json.dart';
import '../signing/response_verifier.dart' show VerificationResult;
import 'account_token.dart';
import 'monaryo_store.dart';

/// Yalnız ağ hatası ve 5xx: sunucunun açık yanıtı (4xx, 429 dahil), imza ve
/// çözümleme hatası geçici hak açmaz.
bool allowsProvisionalAccess(MonaryoException e) =>
    e.code == MonaryoErrorCode.networkError || (e.status ?? 0) >= 500;

/// Sunucu işlemi açıkça reddetti mi? 408 ve 429 işlem hakkında bir yanıt
/// değildir.
bool rejectsTransaction(MonaryoException e) {
  final int status = e.status ?? 0;
  return status >= 400 && status < 500 && status != 408 && status != 429;
}

/// Sunucuya ulaşılamazken cihazda doğrulanan bir işlemin açtığı süreli hak
/// (sözleşme 7.7).
class ProvisionalGrant {
  const ProvisionalGrant._(this._json);

  final Map<String, dynamic> _json;

  /// İşlemin anahtarı ([StoreTransaction.dedupeKey]).
  String get key => Json.string(_json, 'key');

  /// Mağaza ürün kimliği.
  String get productId => Json.string(_json, 'productId');

  /// Bitiş zamanı.
  DateTime get expiresAt => DateTime.parse(Json.string(_json, 'expiresAt'));

  /// Bildirimin isteğe bağlı alanları; yineleme aynı gövdeyi göndermelidir.
  Map<String, dynamic> get report =>
      Json.objectOrNull(_json, 'report') ?? const <String, dynamic>{};

  Map<String, dynamic> _entitlement(String identifier) => <String, dynamic>{
    'identifier': identifier,
    'isActive': true,
    'productId': productId,
    'store': _json['store'],
    'periodType': null,
    'purchasedAt': _json['purchasedAt'],
    'expiresAt': _json['expiresAt'],
    'willRenew': false,
    'isSandbox': _json['isSandbox'] == true,
    'billingIssueDetectedAt': null,
    'unsubscribeDetectedAt': null,
    'isProvisional': true,
  };

  List<String> get _entitlements =>
      (_json['entitlements'] as List<dynamic>).cast<String>();
}

/// İşlemin geçici hak için okunan, mağazanın cihazda doğruladığı alanları.
class _VerifiedTransaction {
  const _VerifiedTransaction({
    required this.environment,
    required this.purchasedAt,
    required this.accountToken,
    this.expiresAt,
    this.isWithdrawn = false,
    this.isConsumable = false,
  });

  /// Apple'da işlemin ortamı; Play ortamı bildirmediğinden Android'de `null`.
  final String? environment;
  final DateTime purchasedAt;
  final String? accountToken;
  final DateTime? expiresAt;

  /// İade edildi ya da yerini başka plana bıraktı.
  final bool isWithdrawn;
  final bool isConsumable;

  static _VerifiedTransaction? of(StoreTransaction tx) {
    if (!tx.isDeviceVerified) return null;
    final String? jws = tx.signedTransaction;
    if (jws == null) {
      final DateTime? purchasedAt = tx.purchasedAt;
      if (tx.purchaseToken == null || purchasedAt == null || tx.isFinished) {
        return null;
      }
      return _VerifiedTransaction(
        environment: null,
        purchasedAt: purchasedAt,
        accountToken: tx.accountToken,
      );
    }
    try {
      // İmzayı StoreKit cihazda doğruladı; burada yalnız içerik okunur.
      final Object? payload = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(jws.split('.')[1]))),
      );
      if (payload is! Map<String, dynamic>) return null;
      final DateTime? purchasedAt = _millis(payload['purchaseDate']);
      if (purchasedAt == null) return null;
      return _VerifiedTransaction(
        environment: '${payload['environment']}'.toLowerCase(),
        purchasedAt: purchasedAt,
        accountToken: payload['appAccountToken'] is String
            ? (payload['appAccountToken'] as String).toLowerCase()
            : null,
        expiresAt: _millis(payload['expiresDate']),
        isWithdrawn:
            payload['revocationDate'] != null || payload['isUpgraded'] == true,
        isConsumable: payload['type'] == 'Consumable',
      );
    } on Object catch (e) {
      MonaryoLog.warn('StoreKit işlemi okunamadı', e);
      return null;
    }
  }

  static DateTime? _millis(Object? value) => value is num
      ? DateTime.fromMillisecondsSinceEpoch(value.toInt(), isUtc: true)
      : null;
}

/// Geçici hakların kuralları ve kalıcı kaydı. Ürün → hak eşlemesi imzalı
/// `/offerings` yanıtından gelir (sözleşme 3.4.4); eşlemede olmayan ürün hak
/// açmaz.
class ProvisionalAccess {
  /// Yeni bir [ProvisionalAccess] oluşturur.
  ProvisionalAccess({
    required this.isEnabled,
    required SharedPreferences prefs,
    required DateTime Function() clock,
    required String storeName,
    required bool Function(String storeProductId) isConsumable,
  }) : _prefs = prefs,
       _clock = clock,
       _storeName = storeName,
       _isConsumable = isConsumable;

  /// Sunucu daha uzununu bildirse de aşılmayan süre.
  static const Duration maxDuration = Duration(days: 3);

  static const int _maxGrants = 20;
  static const int _maxRejected = 50;

  /// Cihaz saatinin en ileri değeri bu aralıkla yazılır; her okumada depoya
  /// yazılmaz.
  static const Duration _clockWriteInterval = Duration(minutes: 1);
  static const String _keyMap = 'monaryo.productEntitlements';
  static const String _keyState = 'monaryo.provisionalAccess';

  /// Geliştirme derlemesi mi; birim testleri değiştirir.
  @visibleForTesting
  static bool isDebugBuild = kDebugMode;

  /// Geçici hak bu yapılandırmada açılabilir mi.
  final bool isEnabled;
  final SharedPreferences _prefs;
  final DateTime Function() _clock;
  final String _storeName;
  final bool Function(String storeProductId) _isConsumable;

  /// Yalnız imzası doğrulanan yanıtla çağrılır; yanıtta eşleme yoksa eskisi
  /// silinir.
  Future<void> saveMap(Object? map) async {
    if (!isEnabled) return;
    if (map is Map<String, dynamic>) {
      await _prefs.setString(_keyMap, jsonEncode(map));
    } else {
      await _prefs.remove(_keyMap);
    }
  }

  /// [key] işleminin, süresi dolmuş olsa da kapanmamış hakkı.
  ProvisionalGrant? grant(String key, String appUserId) => _grants(
    appUserId,
  ).where((ProvisionalGrant g) => g.key == key).firstOrNull;

  /// Süresi dolmamış geçici haklar.
  List<ProvisionalGrant> activeGrants(String appUserId) {
    final List<ProvisionalGrant> grants = _grants(appUserId);
    if (grants.isEmpty) return grants;
    final DateTime now = _effectiveNow();
    return grants
        .where((ProvisionalGrant g) => g.expiresAt.isAfter(now))
        .toList();
  }

  /// İşlem koşulları sağlıyorsa süreli hak açar. Aynı işlemin hakkı uzamaz:
  /// bitiş, mağazanın bildirdiği satın alma anından hesaplanır.
  ///
  /// İşlemin şu anda etkin bir geçici hakkı varsa `true` döner.
  Future<bool> open(
    StoreTransaction tx,
    String appUserId,
    Map<String, dynamic> report,
  ) async {
    if (!isEnabled) return false;
    final String key = tx.dedupeKey;
    final DateTime now = _effectiveNow();
    final ProvisionalGrant? existing = grant(key, appUserId);
    if (existing != null) return existing.expiresAt.isAfter(now);

    final _VerifiedTransaction? verified = _VerifiedTransaction.of(tx);
    final String expectedAccount = _storeName == 'apple'
        ? monaryoAppAccountToken(appUserId)
        : monaryoObfuscatedAccountId(appUserId);
    if (verified == null ||
        verified.isWithdrawn ||
        verified.isConsumable ||
        _isConsumable(tx.productId) ||
        verified.accountToken != expectedAccount ||
        _rejected.contains(key)) {
      return false;
    }
    final Map<String, dynamic>? map = _decode(_prefs.getString(_keyMap));
    if (map == null) return false;
    final Object? environment = map['environment'];
    if (environment != 'production' && environment != 'sandbox') return false;
    if (verified.environment == null) {
      // Cihaz, Play lisans testi satın almasını gerçeğinden ayıramaz;
      // geliştirme derlemesi canlı ortamda hak açmaz.
      if (environment == 'production' && isDebugBuild) return false;
    } else if (verified.environment != environment) {
      return false;
    }
    final (List<String> entitlements, Duration access, Duration window)?
    product = _product(map, tx.productId);
    if (product == null) return false;

    DateTime expiresAt = _earlier(
      verified.purchasedAt.add(product.$2),
      now.add(product.$3),
    );
    final DateTime? storeExpiry = verified.expiresAt;
    if (storeExpiry != null) expiresAt = _earlier(expiresAt, storeExpiry);
    if (!expiresAt.isAfter(now)) return false;

    final Map<String, dynamic> state = _state();
    final List<dynamic> grants = state['appUserId'] == appUserId
        ? List<dynamic>.of(state['grants'] as List<dynamic>)
        : <dynamic>[];
    grants.add(<String, dynamic>{
      'key': key,
      'productId': tx.productId,
      'store': _storeName,
      'entitlements': product.$1,
      'isSandbox': environment == 'sandbox',
      'purchasedAt': verified.purchasedAt.toUtc().toIso8601String(),
      'expiresAt': expiresAt.toUtc().toIso8601String(),
      'report': report,
    });
    if (grants.length > _maxGrants) {
      grants.removeRange(0, grants.length - _maxGrants);
    }
    await _save(<String, dynamic>{
      ...state,
      'appUserId': appUserId,
      'grants': grants,
    });
    return true;
  }

  /// Mağaza işlemi geri aldı mı (iade, plan yükseltme)?
  bool isWithdrawn(StoreTransaction tx) =>
      _VerifiedTransaction.of(tx)?.isWithdrawn ?? false;

  /// Ürünün hakları, erişim süresi ve en uzun geçici süre.
  (List<String>, Duration, Duration)? _product(
    Map<String, dynamic> map,
    String productId,
  ) {
    final Object? products = map['products'];
    final Object? maxSeconds = map['maxAccessSeconds'];
    if (products is! List<dynamic> || maxSeconds is! num) return null;
    final Map<String, dynamic>? product = products
        .whereType<Map<String, dynamic>>()
        .where(
          (Map<String, dynamic> p) =>
              p['store'] == _storeName && p['productId'] == productId,
        )
        .firstOrNull;
    final Object? entitlements = product?['entitlements'];
    if (entitlements is! List<dynamic> ||
        entitlements.isEmpty ||
        entitlements.any((dynamic e) => e is! String)) {
      return null;
    }
    final Duration limit = Duration(milliseconds: (maxSeconds * 1000).toInt());
    final Duration window = limit < maxDuration ? limit : maxDuration;
    final Object? accessSeconds = product!['accessSeconds'];
    final Duration access = accessSeconds is num
        ? Duration(milliseconds: (accessSeconds * 1000).toInt())
        : window;
    return (
      entitlements.cast<String>(),
      access < window ? access : window,
      window,
    );
  }

  /// Sunucu işlemi yanıtladı ya da mağaza geri aldı: geçici hak biter.
  ///
  /// Kapanan hak varsa `true` döner.
  Future<bool> close(String key, {bool rejected = false}) async {
    if (!isEnabled) return false;
    final Map<String, dynamic> state = _state();
    final List<dynamic> grants = state['grants'] as List<dynamic>;
    final List<dynamic> remaining = grants
        .where((dynamic g) => (g as Map<String, dynamic>)['key'] != key)
        .toList();
    final bool closed = remaining.length != grants.length;
    final List<String> rejectedKeys = _rejected;
    final bool newlyRejected = rejected && !rejectedKeys.contains(key);
    if (!closed && !newlyRejected) return false;
    if (newlyRejected) {
      rejectedKeys.add(key);
      if (rejectedKeys.length > _maxRejected) rejectedKeys.removeAt(0);
    }
    await _save(<String, dynamic>{
      ...state,
      'grants': remaining,
      'rejected': rejectedKeys,
    });
    return closed;
  }

  /// Kullanıcı değişti. Anonim kullanıcı giriş yaptıysa hakları yeni kimliğe
  /// geçer, öteki durumda silinir.
  Future<void> switchUser(String appUserId, {required bool keepsGrants}) async {
    if (!isEnabled) return;
    final Map<String, dynamic> state = _state();
    if ((state['grants'] as List<dynamic>).isEmpty) return;
    await _save(<String, dynamic>{
      ...state,
      'appUserId': appUserId,
      if (!keepsGrants) 'grants': const <dynamic>[],
    });
  }

  /// Etkin geçici hakları sunucunun bilgisine ekler. Sunucuda etkin olan hak
  /// değişmez.
  CustomerInfo apply(CustomerInfo info, String appUserId) {
    final Map<String, dynamic> added = <String, dynamic>{};
    final Map<String, DateTime> until = <String, DateTime>{};
    for (final ProvisionalGrant grant in activeGrants(appUserId)) {
      for (final String identifier in grant._entitlements) {
        if (info.isEntitled(identifier)) continue;
        final DateTime? current = until[identifier];
        if (current != null && !grant.expiresAt.isAfter(current)) continue;
        until[identifier] = grant.expiresAt;
        added[identifier] = grant._entitlement(identifier);
      }
    }
    if (added.isEmpty) return info;
    return CustomerInfo.fromSubscriberJson(
      <String, dynamic>{
        ...info.rawSubscriber,
        'entitlements': <String, dynamic>{
          ...?Json.objectOrNull(info.rawSubscriber, 'entitlements'),
          ...added,
        },
      },
      // Geçici hak sunucunun imzasını taşımaz; başarısız doğrulama gizlenmez.
      verification: info.verification == VerificationResult.verified
          ? VerificationResult.notRequested
          : info.verification,
    );
  }

  List<ProvisionalGrant> _grants(String appUserId) {
    if (!isEnabled) return const <ProvisionalGrant>[];
    final Map<String, dynamic> state = _state();
    if (state['appUserId'] != appUserId) return const <ProvisionalGrant>[];
    return (state['grants'] as List<dynamic>)
        .cast<Map<String, dynamic>>()
        .map(ProvisionalGrant._)
        .toList();
  }

  List<String> get _rejected =>
      List<String>.of((_state()['rejected'] as List<dynamic>).cast<String>());

  /// Cihaz saati geri alınırsa süre yeniden başlamasın diye görülen en ileri
  /// an kullanılır.
  DateTime _effectiveNow() {
    final DateTime now = _clock().toUtc();
    final Map<String, dynamic> state = _state();
    final DateTime latest = DateTime.fromMillisecondsSinceEpoch(
      state['latestClock'] as int,
      isUtc: true,
    );
    if (now.difference(latest) >= _clockWriteInterval) {
      // `SharedPreferences` bellekteki değeri hemen günceller.
      _save(<String, dynamic>{
        ...state,
        'latestClock': now.millisecondsSinceEpoch,
      });
    }
    return now.isAfter(latest) ? now : latest;
  }

  Map<String, dynamic> _state() {
    final Map<String, dynamic>? state = _decode(_prefs.getString(_keyState));
    if (state != null &&
        state['grants'] is List<dynamic> &&
        state['rejected'] is List<dynamic> &&
        state['latestClock'] is int) {
      return state;
    }
    return <String, dynamic>{
      'appUserId': '',
      'grants': const <dynamic>[],
      'rejected': const <dynamic>[],
      'latestClock': 0,
    };
  }

  Future<void> _save(Map<String, dynamic> state) =>
      _prefs.setString(_keyState, jsonEncode(state));

  static Map<String, dynamic>? _decode(String? raw) {
    if (raw == null) return null;
    try {
      final Object? decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : null;
    } on FormatException catch (e) {
      MonaryoLog.warn('Bozuk geçici hak kaydı yok sayıldı', e);
      return null;
    }
  }

  static DateTime _earlier(DateTime a, DateTime b) => a.isBefore(b) ? a : b;
}
