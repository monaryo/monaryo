import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:monaryo_flutter/monaryo_flutter.dart';
import 'package:monaryo_flutter/src/api_client.dart';
import 'package:monaryo_flutter/src/models/offerings.dart';

import 'test_helpers.dart';

void main() {
  group('CustomerInfo', () {
    test('sözleşmedeki örnek yanıtı çözer', () {
      final CustomerInfo info = CustomerInfo.fromResponseJson(
        jsonDecode(subscriberResponse()) as Map<String, dynamic>,
      );

      expect(info.appUserId, 'user_42');
      expect(info.originalAppUserId, startsWith(r'$anon:'));
      expect(info.firstSeenAt, DateTime.utc(2026, 12, 1, 10));
      expect(info.managementUrl, contains('apps.apple.com'));

      final EntitlementInfo premium = info.entitlements['premium']!;
      expect(premium.isActive, isTrue);
      expect(premium.store, Store.apple);
      expect(premium.periodType, PeriodType.normal);
      expect(premium.expiresAt, DateTime.utc(2027, 12, 1, 10, 5));
      expect(premium.billingIssueDetectedAt, isNull);
      expect(info.isEntitled('premium'), isTrue);
      expect(info.activeEntitlements.keys, <String>['premium']);

      final SubscriptionInfo sub = info.subscriptions.single;
      expect(sub.status, SubscriptionStatus.active);
      expect(sub.priceMicros, 59990000);
      expect(sub.currency, 'USD');

      final NonSubscriptionTransaction coins = info.nonSubscriptions.single;
      expect(coins.store, Store.google);
      expect(coins.transactionId, 'GPA.1234-5678');
    });

    test('etkin olmayan hak activeEntitlements içinde yer almaz', () {
      final CustomerInfo info = CustomerInfo.fromSubscriberJson(
        subscriberJson(premiumActive: false),
      );
      expect(info.entitlements, contains('premium'));
      expect(info.activeEntitlements, isEmpty);
      expect(info.isEntitled('premium'), isFalse);
    });

    test('bilinmeyen enum değerleri unknown olur', () {
      final Map<String, dynamic> json = subscriberJson();
      (json['subscriptions'] as List<Map<String, dynamic>>).first['status'] =
          'future_status';
      final CustomerInfo info = CustomerInfo.fromSubscriberJson(json);
      expect(info.subscriptions.single.status, SubscriptionStatus.unknown);
    });

    test('in_grace_period durumu çözülür', () {
      final Map<String, dynamic> json = subscriberJson();
      (json['subscriptions'] as List<Map<String, dynamic>>).first['status'] =
          'in_grace_period';
      expect(
        CustomerInfo.fromSubscriberJson(json).subscriptions.single.status,
        SubscriptionStatus.inGracePeriod,
      );
    });

    test('bozuk gövde unexpected_response hatası verir', () {
      expect(
        () => CustomerInfo.fromResponseJson(<String, dynamic>{'x': 1}),
        throwsA(
          isA<MonaryoException>().having(
            (MonaryoException e) => e.code,
            'code',
            MonaryoErrorCode.unexpectedResponse,
          ),
        ),
      );
    });

    test('requestedAt farkı içerik özetini değiştirmez', () {
      final CustomerInfo a = CustomerInfo.fromSubscriberJson(
        subscriberJson(requestedAt: '2026-12-12T09:30:00Z'),
      );
      final CustomerInfo b = CustomerInfo.fromSubscriberJson(
        subscriberJson(requestedAt: '2026-12-12T10:30:00Z'),
      );
      expect(a.contentFingerprint, b.contentFingerprint);
    });
  });

  group('RawOfferings', () {
    test('sözleşmedeki örnek teklifleri çözer', () {
      final RawOfferings raw = RawOfferings.fromJson(
        jsonDecode(offeringsResponse) as Map<String, dynamic>,
      );
      expect(raw.currentOfferingId, 'default');
      final RawOffering offering = raw.offerings.single;
      expect(offering.description, 'Standart teklif');
      expect(offering.metadata['theme'], 'dark');
      expect(offering.packages.first.identifier, r'$annual');
      expect(
        offering.packages.first.platformProductIds['google'],
        'premium_annual:annual-base',
      );
    });
  });

  group('Hata gövdesi', () {
    test('code, status, trace_id ve fields alanlarını taşır', () {
      final MonaryoException e = MonaryoApiClient.errorFromBody(
        422,
        '{ "status": 422, "code": "validation_failed", '
        '"title": "Unprocessable Entity", "detail": "", '
        '"fields": { "appUserId": "required" }, "trace_id": "6a94abc" }',
      );
      expect(e.code, MonaryoErrorCode.validationFailed);
      expect(e.status, 422);
      expect(e.traceId, '6a94abc');
      expect(e.title, 'Unprocessable Entity');
      expect(e.fields, <String, String>{'appUserId': 'required'});
      expect(e.message, 'Unprocessable Entity');
      expect(e.isRetryable, isFalse);
    });

    test('JSON olmayan gövde durum koduna göre kod üretir', () {
      final MonaryoException e = MonaryoApiClient.errorFromBody(401, '<html>');
      expect(e.code, MonaryoErrorCode.invalidApiKey);
      expect(e.status, 401);
      expect(e.traceId, isNull);
    });

    test('store_unavailable yeniden denenebilir sayılır', () {
      final MonaryoException e = MonaryoApiClient.errorFromBody(
        503,
        '{"status":503,"code":"store_unavailable","trace_id":"t1"}',
      );
      expect(e.code, MonaryoErrorCode.storeUnavailable);
      expect(e.isRetryable, isTrue);
    });
  });
}
