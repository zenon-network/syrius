import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenon_syrius_wallet_flutter/utils/navigation_utils.dart';

void main() {
  const MethodChannel urlLauncher = MethodChannel(
    'plugins.flutter.io/url_launcher',
  );

  late List<Map<Object?, Object?>> launches;

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    launches = <Map<Object?, Object?>>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(urlLauncher, (MethodCall call) async {
          if (call.method == 'launch') {
            launches.add(call.arguments as Map<Object?, Object?>);
          }
          return true;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(urlLauncher, null);
  });

  group('NavigationUtils.openUrl', () {
    test(
      'opens links in the default browser instead of inside the app',
      () async {
        await NavigationUtils.openUrl('https://zenon.network');

        expect(launches, hasLength(1));
        expect(launches.single['url'], 'https://zenon.network');
        expect(launches.single['useSafariVC'], isFalse);
        expect(launches.single['useWebView'], isFalse);
      },
    );

    test('adds https:// when the link has no scheme', () async {
      await NavigationUtils.openUrl('zenon.network');

      expect(launches.single['url'], 'https://zenon.network');
      expect(launches.single['useSafariVC'], isFalse);
      expect(launches.single['useWebView'], isFalse);
    });
  });
}
