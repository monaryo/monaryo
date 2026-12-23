import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:monaryo_flutter/monaryo_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('App Store iletileri (iOS 16+)', () {
    const MethodChannel channel = MethodChannel(
      'com.monaryo.flutter/store_messages',
    );
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final List<String> calls = <String>[];

    setUp(() {
      calls.clear();
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    });
    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
    });

    test(
      'bekletme ve gösterme yerel kanala gider; yapılandırma beklemez',
      () async {
        messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
          calls.add(call.method);
          return call.method == 'show' ? 2 : null;
        });
        await Monaryo.deferStoreMessages();
        expect(await Monaryo.showStoreMessages(), 2);
        expect(calls, <String>['defer', 'show']);
      },
    );

    test('yerel hatalar MonaryoException olur', () async {
      Future<String?> code(String nativeCode) async {
        messenger.setMockMethodCallHandler(
          channel,
          (_) async => throw PlatformException(code: nativeCode, message: 'x'),
        );
        try {
          await Monaryo.showStoreMessages();
          return null;
        } on MonaryoException catch (e) {
          return e.code;
        }
      }

      expect(
        await code('presentation_unavailable'),
        'presentation_unavailable',
      );
      expect(await code('store_error'), 'store_error');
    });

    test('iOS dışında kanal çağrılmaz', () async {
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        calls.add(call.method);
        return 1;
      });
      for (final TargetPlatform platform in <TargetPlatform>[
        TargetPlatform.android,
        TargetPlatform.macOS,
      ]) {
        debugDefaultTargetPlatformOverride = platform;
        await Monaryo.deferStoreMessages();
        expect(await Monaryo.showStoreMessages(), 0);
      }
      expect(calls, isEmpty);
    });
  });

  group('Mağaza iletileri: showInAppMessages', () {
    const MethodChannel android = MethodChannel(
      'com.monaryo.flutter/in_app_messages',
    );
    const MethodChannel ios = MethodChannel(
      'com.monaryo.flutter/store_messages',
    );
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final List<String> calls = <String>[];

    setUp(calls.clear);
    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(android, null);
      messenger.setMockMethodCallHandler(ios, null);
    });

    test("Android'de Play iletisi yerel kanala gider, sonuç çözülür", () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      messenger.setMockMethodCallHandler(android, (MethodCall call) async {
        calls.add('android.${call.method}');
        return <String, Object?>{
          'subscriptionStatusUpdated': true,
          'purchaseToken': 'tok_1',
        };
      });
      final InAppMessagesResult result = await Monaryo.showInAppMessages();
      expect(calls, <String>['android.show']);
      expect(result.subscriptionStatusUpdated, isTrue);
      expect(result.purchaseToken, 'tok_1');

      messenger.setMockMethodCallHandler(
        android,
        (_) async => <String, Object?>{'subscriptionStatusUpdated': false},
      );
      final InAppMessagesResult none = await Monaryo.showInAppMessages();
      expect(none.subscriptionStatusUpdated, isFalse);
      expect(none.purchaseToken, isNull);
    });

    test(
      'etkinlik yoksa presentation_unavailable, Play hatası store_error',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        Future<String?> code(String nativeCode) async {
          messenger.setMockMethodCallHandler(
            android,
            (_) async =>
                throw PlatformException(code: nativeCode, message: 'x'),
          );
          try {
            await Monaryo.showInAppMessages();
            return null;
          } on MonaryoException catch (e) {
            return e.code;
          }
        }

        expect(
          await code('presentation_unavailable'),
          'presentation_unavailable',
        );
        expect(await code('store_error'), 'store_error');
        expect(await code('bilinmeyen'), 'store_error');
      },
    );

    test('eklentisi olmayan Android derlemesinde bir şey yapmaz', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final InAppMessagesResult result = await Monaryo.showInAppMessages();
      expect(result.subscriptionStatusUpdated, isFalse);
    });

    test("iOS'ta bekleyen App Store iletilerini gösterir", () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      messenger.setMockMethodCallHandler(ios, (MethodCall call) async {
        calls.add('ios.${call.method}');
        return 3;
      });
      messenger.setMockMethodCallHandler(android, (MethodCall call) async {
        calls.add('android.${call.method}');
        return null;
      });
      final InAppMessagesResult result = await Monaryo.showInAppMessages();
      expect(result.storeMessagesShown, 3);
      expect(calls, <String>['ios.show']);

      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      expect((await Monaryo.showInAppMessages()).storeMessagesShown, 0);
      expect(calls, <String>['ios.show']);
    });
  });

  group('App Store iade ekranı', () {
    const MethodChannel channel = MethodChannel('com.monaryo.flutter/refund');
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final List<MethodCall> calls = <MethodCall>[];

    setUp(() {
      calls.clear();
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    });
    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
    });

    void answer(Object? Function(MethodCall call) reply) {
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        calls.add(call);
        return reply(call);
      });
    }

    test(
      'yerel kanal ürün ve işlem kimliğiyle çağrılır, durum çözülür',
      () async {
        answer((_) => 'success');
        expect(
          await Monaryo.beginRefundRequest('premium', transactionId: '2000'),
          RefundRequestStatus.success,
        );
        expect(calls.single.method, 'beginRefundRequest');
        expect(calls.single.arguments, <String, Object>{
          'productId': 'premium',
          'transactionId': '2000',
        });
        answer((_) => 'userCancelled');
        expect(
          await Monaryo.beginRefundRequest('premium'),
          RefundRequestStatus.userCancelled,
        );
        expect(calls.last.arguments, <String, Object>{'productId': 'premium'});
      },
    );

    test('yerel hata, eski sürüm ve eksik eklenti düşüş durumudur', () async {
      answer((_) => throw PlatformException(code: 'store_error'));
      expect(
        await Monaryo.beginRefundRequest('premium'),
        RefundRequestStatus.error,
      );
      answer((_) => throw PlatformException(code: 'unavailable'));
      expect(
        await Monaryo.beginRefundRequest('premium'),
        RefundRequestStatus.unavailable,
      );
      messenger.setMockMethodCallHandler(channel, null);
      expect(
        await Monaryo.beginRefundRequest('premium'),
        RefundRequestStatus.unavailable,
      );
    });

    test('iOS dışında kanal çağrılmaz', () async {
      answer((_) => 'success');
      for (final TargetPlatform platform in <TargetPlatform>[
        TargetPlatform.android,
        TargetPlatform.macOS,
      ]) {
        debugDefaultTargetPlatformOverride = platform;
        expect(
          await Monaryo.beginRefundRequest('premium'),
          RefundRequestStatus.unavailable,
        );
      }
      expect(calls, isEmpty);
    });
  });
}
