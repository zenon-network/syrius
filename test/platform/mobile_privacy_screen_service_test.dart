import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel platformChannel = MethodChannel(
    'network.zenon.syrius.mobile/platform',
  );

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(platformChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  group('MobilePrivacyScreenService secure capture protection', () {
    test(
      'invokes native setSecureCaptureProtection on iOS and Android',
      () async {
        final List<MethodCall> calls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(platformChannel, (MethodCall call) async {
              calls.add(call);
              return null;
            });

        final MobilePrivacyScreenService iosService =
            MobilePrivacyScreenService(
              capabilities: const RuntimePlatformCapabilities.ios(),
            );
        await iosService.setSecureCaptureProtection(enabled: true);
        await iosService.setSecureCaptureProtection(enabled: false);

        final MobilePrivacyScreenService androidService =
            MobilePrivacyScreenService(
              capabilities: const RuntimePlatformCapabilities.android(),
            );
        await androidService.setSecureCaptureProtection(enabled: true);

        expect(calls, hasLength(3));
        expect(calls[0].method, 'setSecureCaptureProtection');
        expect(calls[0].arguments, <String, Object>{'enabled': true});
        expect(calls[1].method, 'setSecureCaptureProtection');
        expect(calls[1].arguments, <String, Object>{'enabled': false});
        expect(calls[2].method, 'setSecureCaptureProtection');
        expect(calls[2].arguments, <String, Object>{'enabled': true});
      },
    );

    test('uses injectable callback when provided on mobile', () async {
      final List<bool> states = <bool>[];
      final MobilePrivacyScreenService service = MobilePrivacyScreenService(
        capabilities: const RuntimePlatformCapabilities.ios(),
        applySecureCaptureProtection: ({required bool enabled}) async {
          states.add(enabled);
        },
      );

      await service.setSecureCaptureProtection(enabled: true);
      await service.setSecureCaptureProtection(enabled: false);

      expect(states, <bool>[true, false]);
    });

    test('is a no-op on desktop platforms', () async {
      final List<MethodCall> calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(platformChannel, (MethodCall call) async {
            calls.add(call);
            return null;
          });

      for (final PlatformCapabilities caps in const <PlatformCapabilities>[
        RuntimePlatformCapabilities.macOS(),
        RuntimePlatformCapabilities.windows(),
        RuntimePlatformCapabilities.linux(),
      ]) {
        final MobilePrivacyScreenService service = MobilePrivacyScreenService(
          capabilities: caps,
        );
        await service.setSecureCaptureProtection(enabled: true);
        await service.setSecureCaptureProtection(enabled: false);
      }

      expect(calls, isEmpty);
    });

    test('swallows MissingPluginException cleanly', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(platformChannel, (MethodCall call) async {
            throw MissingPluginException('not registered');
          });

      final MobilePrivacyScreenService service = MobilePrivacyScreenService(
        capabilities: const RuntimePlatformCapabilities.ios(),
      );

      await expectLater(
        service.setSecureCaptureProtection(enabled: true),
        completes,
      );
    });
  });

  group('MobilePrivacyScreenService onScreenshotDetected', () {
    test(
      'broadcasts events received from native platform channel on mobile',
      () async {
        final MobilePrivacyScreenService service = MobilePrivacyScreenService(
          capabilities: const RuntimePlatformCapabilities.ios(),
        );

        int listenerOneCount = 0;
        int listenerTwoCount = 0;
        final StreamSubscription<void> sub1 = service.onScreenshotDetected
            .listen((_) => listenerOneCount += 1);
        final StreamSubscription<void> sub2 = service.onScreenshotDetected
            .listen((_) => listenerTwoCount += 1);
        addTearDown(() async {
          await sub1.cancel();
          await sub2.cancel();
        });

        final ByteData encoded = const StandardMethodCodec().encodeMethodCall(
          const MethodCall('onScreenshotDetected'),
        );
        final Completer<void> delivered = Completer<void>();
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              'network.zenon.syrius.mobile/platform',
              encoded,
              (_) => delivered.complete(),
            );
        await delivered.future;
        await Future<void>.delayed(Duration.zero);

        expect(listenerOneCount, 1);
        expect(listenerTwoCount, 1);
      },
    );

    test('supports notifyScreenshotDetected test trigger', () async {
      final MobilePrivacyScreenService service = MobilePrivacyScreenService(
        capabilities: const RuntimePlatformCapabilities.ios(),
      );

      int count = 0;
      final StreamSubscription<void> sub = service.onScreenshotDetected.listen(
        (_) => count += 1,
      );
      addTearDown(sub.cancel);

      service.notifyScreenshotDetected();
      await Future<void>.delayed(Duration.zero);

      expect(count, 1);
    });

    test('supports injected screenshotDetectedStream', () async {
      final StreamController<void> controller = StreamController<void>();
      addTearDown(controller.close);

      final MobilePrivacyScreenService service = MobilePrivacyScreenService(
        capabilities: const RuntimePlatformCapabilities.ios(),
        screenshotDetectedStream: controller.stream,
      );

      expect(service.onScreenshotDetected.isBroadcast, isTrue);

      int count = 0;
      final StreamSubscription<void> sub = service.onScreenshotDetected.listen(
        (_) => count += 1,
      );
      addTearDown(sub.cancel);

      controller.add(null);
      await Future<void>.delayed(Duration.zero);

      expect(count, 1);
    });
  });

  group('MobilePrivacyScreenService copySensitiveToClipboard', () {
    test(
      'invokes native copySensitiveToClipboard on mobile with TTL',
      () async {
        final List<MethodCall> nativeCalls = <MethodCall>[];
        final List<MethodCall> clipboardCalls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(platformChannel, (MethodCall call) async {
              nativeCalls.add(call);
              return null;
            });
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (
              MethodCall call,
            ) async {
              clipboardCalls.add(call);
              return null;
            });

        final MobilePrivacyScreenService service = MobilePrivacyScreenService(
          capabilities: const RuntimePlatformCapabilities.ios(),
        );

        await service.copySensitiveToClipboard(text: 'secret-value');
        await service.copySensitiveToClipboard(
          text: 'short-ttl',
          ttlSeconds: 30,
        );

        expect(nativeCalls, hasLength(2));
        expect(nativeCalls[0].method, 'copySensitiveToClipboard');
        expect(nativeCalls[0].arguments, <String, Object>{
          'text': 'secret-value',
          'ttlSeconds': 120,
        });
        expect(nativeCalls[1].arguments, <String, Object>{
          'text': 'short-ttl',
          'ttlSeconds': 30,
        });
        expect(clipboardCalls, isEmpty);
      },
    );

    test('falls back to Clipboard.setData on desktop without touching native '
        'mobile channel', () async {
      final List<MethodCall> nativeCalls = <MethodCall>[];
      final List<MethodCall> clipboardCalls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(platformChannel, (MethodCall call) async {
            nativeCalls.add(call);
            return null;
          });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (
            MethodCall call,
          ) async {
            clipboardCalls.add(call);
            return null;
          });

      final MobilePrivacyScreenService service = MobilePrivacyScreenService(
        capabilities: const RuntimePlatformCapabilities.windows(),
      );

      await service.copySensitiveToClipboard(text: 'desktop-secret');

      expect(nativeCalls, isEmpty);
      expect(clipboardCalls, hasLength(1));
      expect(clipboardCalls.first.method, 'Clipboard.setData');
      expect(clipboardCalls.first.arguments, <String, Object>{
        'text': 'desktop-secret',
      });
    });

    test(
      'falls back to Clipboard.setData on mobile when MissingPluginException '
      'occurs',
      () async {
        final List<MethodCall> clipboardCalls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(platformChannel, (MethodCall call) async {
              throw MissingPluginException('missing');
            });
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (
              MethodCall call,
            ) async {
              clipboardCalls.add(call);
              return null;
            });

        final MobilePrivacyScreenService service = MobilePrivacyScreenService(
          capabilities: const RuntimePlatformCapabilities.android(),
        );

        await service.copySensitiveToClipboard(text: 'fallback-secret');

        expect(clipboardCalls, hasLength(1));
        expect(clipboardCalls.first.method, 'Clipboard.setData');
        expect(clipboardCalls.first.arguments, <String, Object>{
          'text': 'fallback-secret',
        });
      },
    );

    test('supports injectable copySensitiveToClipboardHandler', () async {
      String? capturedText;
      int? capturedTtl;
      final MobilePrivacyScreenService service = MobilePrivacyScreenService(
        capabilities: const RuntimePlatformCapabilities.ios(),
        copySensitiveToClipboardHandler:
            ({required String text, required int ttlSeconds}) async {
              capturedText = text;
              capturedTtl = ttlSeconds;
            },
      );

      await service.copySensitiveToClipboard(
        text: 'injected-secret',
        ttlSeconds: 45,
      );

      expect(capturedText, 'injected-secret');
      expect(capturedTtl, 45);
    });
  });
}
