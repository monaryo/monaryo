import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import 'errors.dart';
import 'signing/response_verifier.dart';
import 'store/monaryo_store.dart';

/// Doğrulama sonucuyla birlikte çözülmüş bir API yanıtı.
class MonaryoApiResponse {
  /// Yeni bir [MonaryoApiResponse] oluşturur.
  const MonaryoApiResponse(this.json, this.verification);

  /// Yanıt gövdesi.
  final Map<String, dynamic> json;

  /// İmza doğrulama sonucu (sözleşme 3.7).
  final VerificationResult verification;
}

/// [error] hatasının [idempotencyKey] taşıyan kopyasını döndürür.
MonaryoException withIdempotencyKey(
  MonaryoException error,
  String idempotencyKey,
) => MonaryoException(
  code: error.code,
  message: error.message,
  status: error.status,
  traceId: error.traceId,
  title: error.title,
  fields: error.fields,
  cause: error.cause,
  idempotencyKey: idempotencyKey,
  failureReason: error.failureReason,
  storeCode: error.storeCode,
);

/// SDK sürümü; `X-Monaryo-SDK` başlığında gönderilir.
const String monaryoSdkVersion = '1.5.0';

/// Monaryo HTTP istemcisi: başlıklar, zaman aşımı, yeniden deneme ve hata
/// gövdesi çözümlemesi burada yapılır.
class MonaryoApiClient {
  /// Yeni bir [MonaryoApiClient] oluşturur.
  MonaryoApiClient({
    required this.apiKey,
    required String baseUrl,
    required this.platform,
    http.Client? httpClient,
    this.timeout = const Duration(seconds: 15),
    this.retryBaseDelay = const Duration(milliseconds: 500),
    this.maxAttempts = 3,
    ResponseVerifier? verifier,
  }) : _verifier = verifier,
       baseUrl = baseUrl.endsWith('/')
           ? baseUrl.substring(0, baseUrl.length - 1)
           : baseUrl,
       _client = httpClient ?? http.Client(),
       _ownsClient = httpClient == null;

  /// Herkese açık anahtar.
  final String apiKey;

  /// Sondaki `/` atılmış temel adres.
  final String baseUrl;

  /// `X-Monaryo-Platform` başlığı için platform.
  final MonaryoPlatform platform;

  /// İstek başına zaman aşımı.
  final Duration timeout;

  /// Üstel geri çekilmenin taban süresi.
  final Duration retryBaseDelay;

  /// Toplam deneme sayısı (ilk istek dahil).
  final int maxAttempts;

  final http.Client _client;
  final bool _ownsClient;
  final ResponseVerifier? _verifier;

  /// Açık anahtar ucu; imzalanmaz ve nonce gönderilmez.
  static const String keysPath = '/sdk/v1/keys';
  static const Uuid _uuid = Uuid();

  static const Set<int> _retryableStatuses = <int>{429, 502, 503, 504};

  /// `appUserId` değerini URL yol parçası olarak yüzde-kodlar.
  static String encodeUserId(String appUserId) =>
      Uri.encodeComponent(appUserId);

  /// `GET` isteği yapar ve JSON nesnesi döndürür.
  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, String>? query,
  }) async => (await getVerified(path, query: query)).json;

  /// `POST` isteği yapar ve JSON nesnesi döndürür.
  ///
  /// Tüm denemelerde aynı `Idempotency-Key` gönderilir.
  Future<Map<String, dynamic>> post(
    String path,
    Map<String, dynamic> body,
  ) async => (await postVerified(path, body)).json;

  /// `GET` isteği yapar; gövdeyi imza doğrulama sonucuyla döndürür.
  ///
  /// `enforced` kipte güvenilmez yanıt `signature_verification_failed`
  /// hatası fırlatır; yalnız doğrulanamayan 429/5xx, gövdesi okunmadan geçici
  /// sunucu hatası olur (sözleşme 3.7.3).
  Future<MonaryoApiResponse> getVerified(
    String path, {
    Map<String, String>? query,
  }) => _send('GET', path, query: query);

  /// `POST` isteği yapar; gövdeyi imza doğrulama sonucuyla döndürür.
  ///
  /// [idempotencyKey] verilmezse üretilir; tüm denemelerde aynısı gider.
  Future<MonaryoApiResponse> postVerified(
    String path,
    Map<String, dynamic> body, {
    String? idempotencyKey,
  }) => _send(
    'POST',
    path,
    body: body,
    idempotencyKey: idempotencyKey ?? _uuid.v4(),
  );

  /// `GET /sdk/v1/keys`: kimlik doğrulamasız ve imzasız açık anahtar ucu.
  Future<Map<String, dynamic>> fetchSigningKeys() async =>
      (await _send('GET', keysPath, verify: false)).json;

  Future<MonaryoApiResponse> _send(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, dynamic>? body,
    String? idempotencyKey,
    bool verify = true,
  }) async {
    final ResponseVerifier? verifier = verify && path != keysPath
        ? _verifier
        : null;
    Uri uri = Uri.parse('$baseUrl$path');
    if (query != null && query.isNotEmpty) {
      uri = uri.replace(queryParameters: query);
    }
    final Map<String, String> headers = <String, String>{
      'Authorization': 'Bearer $apiKey',
      'Accept': 'application/json',
      'X-Monaryo-SDK': 'flutter/$monaryoSdkVersion',
      'X-Monaryo-Platform': platform.headerValue,
      if (body != null) 'Content-Type': 'application/json',
      'Idempotency-Key': ?idempotencyKey,
    };
    final String? encodedBody = body == null ? null : jsonEncode(body);

    for (int attempt = 1; ; attempt++) {
      http.Response response;
      // Her denemede yeni nonce üretilir (yeniden oynatma koruması).
      final String? nonce = verifier?.newNonce();
      final http.Request request = http.Request(method, uri)
        ..headers.addAll(headers);
      if (nonce != null) request.headers[ResponseVerifier.nonceHeader] = nonce;
      try {
        if (encodedBody != null) request.body = encodedBody;
        final http.StreamedResponse streamed = await _client
            .send(request)
            .timeout(timeout);
        response = await http.Response.fromStream(streamed).timeout(timeout);
      } on TimeoutException catch (e) {
        if (attempt < maxAttempts) {
          await _backoff(attempt, null);
          continue;
        }
        throw MonaryoException(
          code: MonaryoErrorCode.networkError,
          message: 'İstek zaman aşımına uğradı.',
          cause: e,
        );
      } on http.ClientException catch (e) {
        if (attempt < maxAttempts) {
          await _backoff(attempt, null);
          continue;
        }
        throw MonaryoException(
          code: MonaryoErrorCode.networkError,
          message: e.message,
          cause: e,
        );
      }

      final bool success =
          response.statusCode >= 200 && response.statusCode < 300;
      if (!success &&
          _retryableStatuses.contains(response.statusCode) &&
          attempt < maxAttempts) {
        await _backoff(attempt, response.headers['retry-after']);
        continue;
      }
      final VerificationResult verification = verifier == null
          ? VerificationResult.notRequested
          : await verifier.verify(
              method: method,
              uri: request.url,
              nonce: nonce,
              status: response.statusCode,
              headers: response.headers,
              body: response.bodyBytes,
              fetchKeys: fetchSigningKeys,
            );
      if (verification == VerificationResult.failed &&
          verifier?.mode == EntitlementVerificationMode.enforced) {
        // Aradaki vekil sunucu imzasız 502/503 döndürebilir; gövdesine
        // güvenilmez, yalnız durum kodu taşınır.
        if (response.statusCode == 429 || response.statusCode >= 500) {
          throw errorFromBody(response.statusCode, '');
        }
        throw MonaryoException(
          code: MonaryoErrorCode.signatureVerificationFailed,
          status: response.statusCode,
          message: 'Yanıt imzası doğrulanamadı: $method ${request.url.path}',
        );
      }
      if (success) {
        return MonaryoApiResponse(_decodeObject(response), verification);
      }
      throw _errorFrom(response);
    }
  }

  Future<void> _backoff(int attempt, String? retryAfter) async {
    final int? seconds = retryAfter == null ? null : int.tryParse(retryAfter);
    Duration delay = retryBaseDelay * math.pow(2, attempt - 1).toInt();
    if (seconds != null && seconds > 0) {
      final Duration serverDelay = Duration(seconds: seconds);
      // Sunucunun istediği süre üst sınırla (10 sn) dikkate alınır.
      const Duration cap = Duration(seconds: 10);
      final Duration bounded = serverDelay > cap ? cap : serverDelay;
      if (bounded > delay) delay = bounded;
    }
    if (delay > Duration.zero) await Future<void>.delayed(delay);
  }

  Map<String, dynamic> _decodeObject(http.Response response) {
    try {
      final Object? decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map<String, dynamic>) return decoded;
    } on FormatException catch (e) {
      throw MonaryoException(
        code: MonaryoErrorCode.unexpectedResponse,
        status: response.statusCode,
        message: 'Yanıt JSON olarak çözülemedi.',
        cause: e,
      );
    }
    throw MonaryoException(
      code: MonaryoErrorCode.unexpectedResponse,
      status: response.statusCode,
      message: 'Yanıt bir JSON nesnesi değil.',
    );
  }

  /// Sözleşmedeki hata gövdesinden [MonaryoException] üretir.
  static MonaryoException errorFromBody(int statusCode, String body) {
    Map<String, dynamic>? json;
    try {
      final Object? decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) json = decoded;
    } on FormatException {
      json = null;
    }
    if (json == null) {
      return MonaryoException(
        code: _fallbackCode(statusCode),
        status: statusCode,
        message: 'Sunucu $statusCode döndürdü.',
      );
    }
    final Object? code = json['code'];
    final Object? status = json['status'];
    final Object? detail = json['detail'];
    final Object? title = json['title'];
    final Object? traceId = json['trace_id'] ?? json['traceId'];
    final Object? fields = json['fields'];
    return MonaryoException(
      code: code is String && code.isNotEmpty
          ? code
          : _fallbackCode(statusCode),
      status: status is int ? status : statusCode,
      message: detail is String && detail.isNotEmpty
          ? detail
          : (title is String ? title : ''),
      title: title is String ? title : null,
      traceId: traceId is String ? traceId : null,
      fields: fields is Map
          ? fields.map(
              (Object? k, Object? v) => MapEntry(k.toString(), v.toString()),
            )
          : const <String, String>{},
    );
  }

  static String _fallbackCode(int statusCode) => switch (statusCode) {
    401 => MonaryoErrorCode.invalidApiKey,
    429 => MonaryoErrorCode.rateLimited,
    _ => MonaryoErrorCode.unexpectedResponse,
  };

  MonaryoException _errorFrom(http.Response response) =>
      errorFromBody(response.statusCode, utf8.decode(response.bodyBytes));

  /// Kaynakları serbest bırakır; dışarıdan verilen istemci kapatılmaz.
  void close() {
    if (_ownsClient) _client.close();
  }
}
