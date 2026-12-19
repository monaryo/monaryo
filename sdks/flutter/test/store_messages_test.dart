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
}
