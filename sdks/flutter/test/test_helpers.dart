import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart' as cg;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:monaryo_flutter/monaryo_flutter.dart';
import 'package:monaryo_flutter/src/models/offerings.dart';
import 'package:monaryo_flutter/src/signing/response_verifier.dart';

/// [ResponseVerifier] statik yardımcılarına kısa erişim.
typedef ResponseVerifierTestAccess = ResponseVerifier;

/// Testlerde kullanılan geçerli herkese açık anahtar.
const String testApiKey = 'mpk_test_123';

/// Sözleşme 3.1'deki örnek `subscriber` nesnesini üretir.
Map<String, dynamic> subscriberJson({
  String appUserId = 'user_42',
  bool premiumActive = true,
  String requestedAt = '2026-12-12T09:30:00Z',
}) {
  return <String, dynamic>{
    'appUserId': appUserId,
    'originalAppUserId': r'$anon:3f1c0000-0000-4000-8000-000000000000',
    'firstSeenAt': '2026-12-01T10:00:00Z',
    'requestedAt': requestedAt,
    'managementUrl': 'https://apps.apple.com/account/subscriptions',
    'entitlements': <String, dynamic>{
      'premium': <String, dynamic>{
        'identifier': 'premium',
        'isActive': premiumActive,
        'productId': 'com.acme.premium.annual',
        'store': 'apple',
        'periodType': 'normal',
        'purchasedAt': '2026-12-01T10:05:00Z',
        'expiresAt': '2027-12-01T10:05:00Z',
        'willRenew': true,
        'isSandbox': false,
        'billingIssueDetectedAt': null,
        'unsubscribeDetectedAt': null,
      },
    },
    'subscriptions': <Map<String, dynamic>>[
      <String, dynamic>{
        'productId': 'com.acme.premium.annual',
        'store': 'apple',
        'status': 'active',
        'periodType': 'normal',
        'purchasedAt': '2026-12-01T10:05:00Z',
        'originalPurchasedAt': '2026-12-01T10:05:00Z',
        'expiresAt': '2027-12-01T10:05:00Z',
        'willRenew': true,
        'isSandbox': false,
        'priceMicros': 59990000,
        'currency': 'USD',
      },
    ],
    'nonSubscriptions': <Map<String, dynamic>>[
      <String, dynamic>{
        'productId': 'com.acme.coins.100',
        'store': 'google',
        'purchasedAt': '2026-12-03T08:00:00Z',
        'transactionId': 'GPA.1234-5678',
        'isSandbox': false,
      },
    ],
  };
}

/// `{ "subscriber": … }` yanıt gövdesi.
String subscriberResponse({
  String appUserId = 'user_42',
  bool premiumActive = true,
  Map<String, dynamic> extra = const <String, dynamic>{},
}) => jsonEncode(<String, dynamic>{
  'subscriber': subscriberJson(
    appUserId: appUserId,
    premiumActive: premiumActive,
  ),
  ...extra,
});

/// Sözleşme 3.4'teki örnek teklif yanıtı.
const String offeringsResponse = '''
{
  "currentOfferingId": "default",
  "offerings": [
    {
      "identifier": "default",
      "description": "Standart teklif",
      "metadata": {"theme": "dark"},
      "packages": [
        { "identifier": "\$annual", "platformProductIds": { "apple": "com.acme.premium.annual", "google": "premium_annual:annual-base" } },
        { "identifier": "\$monthly", "platformProductIds": { "apple": "com.acme.premium.monthly", "google": "premium_monthly:monthly-base" } },
        { "identifier": "coins", "platformProductIds": { "apple": "com.acme.coins.100", "google": "coins_100" } }
      ]
    }
  ]
}
''';

/// Test ürünü oluşturur.
ProductDetails product(String id, {double rawPrice = 59.99}) => ProductDetails(
  id: id,
  title: id,
  description: id,
  price: '\$$rawPrice',
  rawPrice: rawPrice,
  currencyCode: 'USD',
  currencySymbol: r'$',
);

/// HTTP isteklerini kaydeden ve sırayla yanıt veren sahte sunucu.
class FakeServer {
  /// Yeni bir sahte sunucu oluşturur.
  FakeServer(this.events);

  /// Ortak olay günlüğü (istek ve mağaza çağrılarının sırası).
  final List<String> events;

  /// Alınan istekler.
  final List<http.Request> requests = <http.Request>[];

  /// Yol → yanıt üreticisi. Anahtar `METHOD path` biçimindedir.
  final Map<String, FutureOr<http.Response> Function(http.Request)> routes =
      <String, FutureOr<http.Response> Function(http.Request)>{};

  /// Hiçbir yola uymayan istekler için yanıt üreticisi.
  FutureOr<http.Response> Function(http.Request)? fallback;

  /// `MockClient` örneği.
  late final MockClient client = MockClient((http.Request request) async {
    requests.add(request);
    final String key = '${request.method} ${request.url.path}';
    events.add(key);
    final FutureOr<http.Response> Function(http.Request)? handler = routes[key];
    if (handler == null) {
      if (fallback != null) return fallback!(request);
      return http.Response('{"status":404,"code":"not_found"}', 404);
    }
    return handler(request);
  });

  /// Belirli bir yola giden istekleri döndürür.
  List<http.Request> requestsTo(String method, String path) => requests
      .where((http.Request r) => r.method == method && r.url.path == path)
      .toList();
}

/// JSON yanıtı üretir.
http.Response jsonResponse(String body, [int status = 200]) => http.Response(
  body,
  status,
  headers: <String, String>{'content-type': 'application/json'},
);

/// `InAppPurchase` olmadan çalışan sahte mağaza.
class FakeStore implements MonaryoStore {
  /// Yeni bir sahte mağaza oluşturur.
  FakeStore(this.events, {this.platform = MonaryoPlatform.ios});

  /// Ortak olay günlüğü.
  final List<String> events;

  @override
  final MonaryoPlatform platform;

  /// Akışa işlem göndermek için denetleyici.
  final StreamController<List<StoreTransaction>> controller =
      StreamController<List<StoreTransaction>>.broadcast();

  /// Sorgulanabilir ürünler (Monaryo platform kimliğiyle).
  Map<String, ProductDetails> products = <String, ProductDetails>{};

  /// `restore` sonucu.
  List<StoreTransaction> restoreResult = <StoreTransaction>[];

  /// `unfinishedTransactions` sonucu.
  List<StoreTransaction> unfinished = <StoreTransaction>[];

  /// `buy` çağrıldığında akışa gönderilecek işlemleri üretir.
  List<StoreTransaction> Function(ProductDetails product)? onBuy;

  /// Son `buy` çağrısındaki tüketilebilirlik bayrağı.
  bool? lastBuyConsumable;

  /// Tamamlanan işlemler.
  final List<StoreTransaction> finished = <StoreTransaction>[];

  /// İşlemi akışa gönderir.
  void emit(List<StoreTransaction> transactions) =>
      controller.add(transactions);

  @override
  Stream<List<StoreTransaction>> get transactions => controller.stream;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<Map<String, ProductDetails>> queryProducts(
    Set<String> productIds,
  ) async {
    events.add('store.query');
    return <String, ProductDetails>{
      for (final String id in productIds)
        if (products[id] != null) id: products[id]!,
    };
  }

  @override
  Future<void> buy(ProductDetails product, {required bool consumable}) async {
    events.add('store.buy:${product.id}');
    lastBuyConsumable = consumable;
    final List<StoreTransaction> result =
        onBuy?.call(product) ?? const <StoreTransaction>[];
    if (result.isNotEmpty) {
      scheduleMicrotask(() => controller.add(result));
    }
  }

  @override
  Future<List<StoreTransaction>> restore() async {
    events.add('store.restore');
    return restoreResult;
  }

  @override
  Future<List<StoreTransaction>> unfinishedTransactions() async => unfinished;

  @override
  Future<void> finish(
    StoreTransaction transaction, {
    required bool consume,
  }) async {
    events.add('store.finish:${transaction.productId}:consume=$consume');
    finished.add(transaction);
  }

  @override
  Future<void> dispose() async {
    await controller.close();
  }
}

/// Örnek bir StoreKit 2 JWS değeri (yalnız biçim olarak geçerli).
const String sampleJws =
    'eyJhbGciOiJFUzI1NiJ9.eyJ0cmFuc2FjdGlvbklkIjoiMSJ9.c2ln';

/// Bekleyen mikro görevlerin ve zamanlayıcısız işlerin bitmesini bekler.
Future<void> settle() async {
  for (int i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

/// Sözleşmedeki örnek paywall belgesi
/// (`contracts/examples/paywall-v1.example.json`); her çağrıda yeni kopya.
Map<String, dynamic> examplePaywallDocument() =>
    jsonDecode(
          File(
            '../../contracts/examples/paywall-v1.example.json',
          ).readAsStringSync(),
        )
        as Map<String, dynamic>;

/// Geri sayım, video, karusel, sekme, koşul ve değişken içeren örnek belge
/// (`contracts/examples/paywall-v1.blocks.example.json`); her çağrıda yeni
/// kopya.
Map<String, dynamic> exampleBlocksDocument() =>
    jsonDecode(
          File(
            '../../contracts/examples/paywall-v1.blocks.example.json',
          ).readAsStringSync(),
        )
        as Map<String, dynamic>;

/// Sözleşmedeki örnek akış belgesi
/// (`contracts/examples/flow-v1.example.json`); her çağrıda yeni kopya.
/// [screens] verilirse ekranlar, [overrides] verilirse üst alanlar değiştirilir.
Map<String, dynamic> exampleFlowDocument({
  List<Map<String, dynamic>>? screens,
  Map<String, dynamic> overrides = const <String, dynamic>{},
}) => <String, dynamic>{
  ...jsonDecode(
        File(
          '../../contracts/examples/flow-v1.example.json',
        ).readAsStringSync(),
      )
      as Map<String, dynamic>,
  'screens': ?screens,
  ...overrides,
};

/// `GET /sdk/v1/flows/{flowId}` yanıt gövdesi.
String flowResponse({Map<String, dynamic>? document}) =>
    jsonEncode(<String, dynamic>{
      'flow': <String, dynamic>{
        'id': 'onboarding',
        'version': 3,
        'document': document ?? exampleFlowDocument(),
      },
    });

/// Örnek belgeden (ya da verilen ekranlardan) çözülmüş akış.
MonaryoFlow exampleFlow({
  List<Map<String, dynamic>>? screens,
  Map<String, dynamic> overrides = const <String, dynamic>{},
}) => MonaryoFlow.fromJson(<String, dynamic>{
  'id': 'onboarding',
  'version': 3,
  'document': exampleFlowDocument(screens: screens, overrides: overrides),
});

/// Akış testlerinde ekran tanımı.
Map<String, dynamic> flowScreen(
  String id,
  List<Map<String, dynamic>> components, {
  Map<String, dynamic>? skip,
}) => <String, dynamic>{
  'id': id,
  'skip': ?(skip == null ? null : <String, dynamic>{'action': skip}),
  'components': components,
};

/// Akış testlerinde düğme tanımı.
Map<String, dynamic> flowButton(
  Map<String, dynamic> action, {
  String textKey = 'start',
}) => <String, dynamic>{'type': 'button', 'textKey': textKey, 'action': action};

/// `a`, `b`, `c` seçenekli soru tanımı.
Map<String, dynamic> flowChoice(
  String type,
  String id, {
  Map<String, dynamic> extra = const <String, dynamic>{},
}) => <String, dynamic>{
  'type': type,
  'id': id,
  'options': <Map<String, dynamic>>[
    for (final String option in <String>['a', 'b', 'c'])
      <String, dynamic>{'id': option, 'textKey': 'goalWork'},
  ],
  ...extra,
};

/// `next` eylemi.
const Map<String, dynamic> flowNext = <String, dynamic>{'type': 'next'};

/// Sözleşme 3.4.1'deki gibi paywall ve deney alanları içeren teklif yanıtı.
String offeringsWithPaywallResponse({
  Map<String, dynamic>? document,
  bool withExperiment = true,
}) => jsonEncode(<String, dynamic>{
  'currentOfferingId': 'default',
  'offerings': <Map<String, dynamic>>[
    <String, dynamic>{
      'identifier': 'default',
      'description': 'Standart teklif',
      'metadata': <String, dynamic>{},
      'packages': <Map<String, dynamic>>[
        <String, dynamic>{
          'identifier': r'$annual',
          'platformProductIds': <String, String>{
            'apple': 'com.acme.premium.annual',
            'google': 'premium_annual:annual-base',
          },
        },
        <String, dynamic>{
          'identifier': r'$monthly',
          'platformProductIds': <String, String>{
            'apple': 'com.acme.premium.monthly',
            'google': 'premium_monthly:monthly-base',
          },
        },
      ],
      'paywall': <String, dynamic>{
        'id': 'default',
        'version': 3,
        if (withExperiment) 'experimentId': 'exp_1',
        if (withExperiment) 'variant': 'b',
        'document': document ?? examplePaywallDocument(),
      },
    },
  ],
  if (withExperiment)
    'experiment': <String, String>{'id': 'exp_1', 'variant': 'b'},
});

/// Türk lirası fiyatlı test ürünü.
ProductDetails tryProduct(
  String id, {
  String price = '₺399,99',
  double rawPrice = 399.99,
}) => ProductDetails(
  id: id,
  title: '$id (Acme)',
  description: id,
  price: price,
  rawPrice: rawPrice,
  currencyCode: 'TRY',
  currencySymbol: '₺',
);

/// Paywall'u olan, paketleri doğrudan verilen bir teklif kurar.
Offering paywallOffering({
  Map<String, dynamic>? document,
  Map<String, ProductDetails>? products,
  String? experimentId = 'exp_1',
  String? variant = 'b',
}) {
  final Map<String, ProductDetails> byPackage =
      products ??
      <String, ProductDetails>{
        r'$annual': product('com.acme.premium.annual'),
        r'$monthly': product('com.acme.premium.monthly', rawPrice: 7.99),
      };
  return Offering(
    identifier: 'default',
    description: 'Standart teklif',
    metadata: const <String, dynamic>{},
    availablePackages: <Package>[
      for (final MapEntry<String, ProductDetails> e in byPackage.entries)
        Package(
          identifier: e.key,
          offeringIdentifier: 'default',
          platformProductId: e.value.id,
          productDetails: e.value,
        ),
    ],
    paywall: OfferingPaywall.fromRaw(
      RawPaywall(
        id: 'default',
        version: 3,
        experimentId: experimentId,
        variant: variant,
        document: document ?? examplePaywallDocument(),
      ),
    ),
  );
}

/// Sözleşme imza test vektörleri
/// (`contracts/examples/sdk-signature-v1.vectors.json`).
Map<String, dynamic> signatureVectors() =>
    jsonDecode(
          File(
            '../../contracts/examples/sdk-signature-v1.vectors.json',
          ).readAsStringSync(),
        )
        as Map<String, dynamic>;

/// Test yanıtlarını Ed25519 ile imzalayan yardımcı (yalnız testler için).
class TestSigner {
  TestSigner._(this.keyPair, this.publicKey, this.keyId);

  /// Tohumdan imzalayıcı üretir.
  static Future<TestSigner> fromSeed(List<int> seed) async {
    final cg.SimpleKeyPair pair = await cg.Ed25519().newKeyPairFromSeed(seed);
    final List<int> pk = (await pair.extractPublicKey()).bytes;
    return TestSigner._(pair, pk, ResponseVerifierTestAccess.keyIdFor(pk));
  }

  /// İmzalama anahtar çifti.
  final cg.SimpleKeyPair keyPair;

  /// Açık anahtar baytları.
  final List<int> publicKey;

  /// Anahtar kimliği.
  final String keyId;

  /// Açık anahtarın standart base64 biçimi.
  String get publicKeyBase64 => base64.encode(publicKey);

  /// `/sdk/v1/keys` yanıt gövdesi.
  String keysResponse() => jsonEncode(<String, dynamic>{
    'signatureVersion': 'monaryo-sdk-signature-v1',
    'keys': <Map<String, String>>[
      <String, String>{
        'keyId': keyId,
        'algorithm': 'Ed25519',
        'publicKey': publicKeyBase64,
      },
    ],
  });

  /// [request] için imzalı yanıt üretir.
  Future<http.Response> respond(
    http.Request request,
    String body, {
    int status = 200,
    required DateTime signedAt,
    String? nonceOverride,
  }) async {
    final String timestamp = '${signedAt.millisecondsSinceEpoch}';
    final String message = ResponseVerifierTestAccess.buildMessage(
      keyId: keyId,
      nonce: nonceOverride ?? request.headers['X-Monaryo-Nonce'] ?? '',
      method: request.method,
      pathAndQuery: ResponseVerifierTestAccess.pathAndQueryOf(request.url),
      status: status,
      timestamp: timestamp,
      body: utf8.encode(body),
    );
    final cg.Signature signature = await cg.Ed25519().sign(
      utf8.encode(message),
      keyPair: keyPair,
    );
    return http.Response(
      body,
      status,
      headers: <String, String>{
        'content-type': 'application/json',
        'x-monaryo-signature': base64.encode(signature.bytes),
        'x-monaryo-signature-key-id': keyId,
        'x-monaryo-signature-timestamp': timestamp,
      },
    );
  }
}

/// Teklif arayüzünü de uygulayan sahte mağaza.
class FakeOfferStore extends FakeStore implements MonaryoOfferStore {
  /// Yeni bir sahte teklif mağazası oluşturur.
  FakeOfferStore(super.events, {super.platform});

  /// Son teklifli satın alma.
  StoreOfferPurchase? lastOffer;

  /// `buyWithOffer` çağrısında fırlatılacak hata.
  Object? buyWithOfferError;

  @override
  Future<void> buyWithOffer(
    ProductDetails product, {
    required StoreOfferPurchase offer,
    required bool consumable,
  }) async {
    events.add('store.buyWithOffer:${product.id}:${offer.offerIdentifier}');
    if (buyWithOfferError != null) throw buyWithOfferError!;
    lastOffer = offer;
    final List<StoreTransaction> result =
        onBuy?.call(product) ?? const <StoreTransaction>[];
    if (result.isNotEmpty) {
      scheduleMicrotask(() => controller.add(result));
    }
  }

  @override
  Future<void> presentCodeRedemptionSheet() async {
    events.add('store.presentCodeRedemptionSheet');
  }
}
