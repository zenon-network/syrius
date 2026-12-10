import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/views/mobile_receive_sheet.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/wallet_backup/wallet_backup.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/new_app_themes.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';

class _InMemoryPrefs implements SharedPrefsService {
  final Map<String, dynamic> _data = <String, dynamic>{};

  @override
  Future<void> checkIfBoxIsOpen() async {}

  @override
  dynamic get(String key, {dynamic defaultValue}) =>
      _data.containsKey(key) ? _data[key] : defaultValue;

  @override
  Future<void> put(String key, dynamic value) async {
    _data[key] = value;
  }

  @override
  Future<void> close() async {}
}

void main() {
  const MethodChannel shareChannel = MethodChannel(
    'dev.fluttercommunity.plus/share',
  );
  const String testAddress = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(shareChannel, null);
  });

  testWidgets(
    'MobileReceiveSheet passes non-zero sharePositionOrigin to SharePlus so '
    'iPad popover never crashes',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(768, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final List<MethodCall> shareCalls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(shareChannel, (MethodCall call) async {
            shareCalls.add(call);
            return 'com.apple.UIKit.activity.CopyToPasteboard';
          });

      final WalletBackupStore store = WalletBackupStore(
        prefsService: _InMemoryPrefs(),
        walletPathProvider: () => '/wallets/ipad_receive_test',
      );
      await store.markBackedUp();

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: MobileReceiveSheet(address: testAddress, backupStore: store),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final Finder shareButton = find.byKey(
        const Key('mobile_receive_share_button'),
      );
      await tester.ensureVisible(shareButton);
      await tester.tap(shareButton);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(shareCalls, hasLength(1));
      expect(shareCalls.single.method, 'share');
      final Map<Object?, Object?> args =
          shareCalls.single.arguments as Map<Object?, Object?>;
      expect(args['text'], testAddress);
      expect((args['originWidth']! as num).toDouble(), greaterThan(0));
      expect((args['originHeight']! as num).toDouble(), greaterThan(0));
      expect((args['originX']! as num).toDouble(), greaterThanOrEqualTo(0));
      expect((args['originY']! as num).toDouble(), greaterThanOrEqualTo(0));
    },
  );
}
