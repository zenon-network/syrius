import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/widgets/redesign/syrius_controls.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/widgets/redesign/syrius_modal.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/widgets/redesign/syrius_surface.dart';
import 'package:zenon_syrius_wallet_flutter/utils/app_theme.dart';
import 'package:zenon_syrius_wallet_flutter/utils/fiat_price_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/in_flight_tx_tracker.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/app_ui_preferences_notifier.dart';
import 'package:zenon_syrius_wallet_flutter/utils/release_update_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/zap_message_codec.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/reusable_widgets/dialogs.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

Widget _wrapApp(Widget child, {ThemeData? theme}) {
  return MaterialApp(
    theme: theme ?? AppTheme.darkTheme,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  );
}

void main() {
  group('ZapMessageCodec', () {
    test('encodes and decodes canonical 7a617001 UTF-8 payloads', () {
      final List<int> encoded = ZapMessageCodec.encode(
        'You got zapped. Have a great day, alien.',
      );
      expect(encoded.sublist(0, 4), kZapMagicPrefix);
      expect(ZapMessageCodec.hasMagicPrefix(encoded), isTrue);

      final ZapDecodeResult? decoded = ZapMessageCodec.decode(encoded);
      expect(decoded, isNotNull);
      expect(decoded!.hasMagicPrefix, isTrue);
      expect(decoded.message, 'You got zapped. Have a great day, alien.');
    });

    test('encodes empty message as marker-only payload for QSR block tag', () {
      final List<int> encoded = ZapMessageCodec.encode('   ');
      expect(encoded, kZapMagicPrefix);
      final ZapDecodeResult? decoded = ZapMessageCodec.decode(encoded);
      expect(decoded, isNotNull);
      expect(decoded!.hasMagicPrefix, isTrue);
      expect(decoded.hasMessage, isFalse);
    });

    test('truncates multi-byte UTF-8 safely at 140 bytes', () {
      final String emojis = List<String>.filled(50, '👽').join(); // 200 bytes
      expect(ZapMessageCodec.utf8ByteLength(emojis), 200);
      final String truncated = ZapMessageCodec.truncateToMaxBytes(emojis);
      expect(ZapMessageCodec.utf8ByteLength(truncated), 140);
      final List<int> encoded = ZapMessageCodec.encode(emojis);
      expect(encoded.length, 4 + 140);
      expect(ZapMessageCodec.decode(encoded)!.message, truncated);
    });

    test('decodes legacy printable UTF-8 and rejects binary ABI payloads', () {
      final ZapDecodeResult? legacy = ZapMessageCodec.decode(
        'Hello alien'.codeUnits,
      );
      expect(legacy, isNotNull);
      expect(legacy!.hasMagicPrefix, isFalse);
      expect(legacy.message, 'Hello alien');

      expect(
        ZapMessageCodec.decode(<int>[0x00, 0x01, 0xFE, 0xFF, 0x10]),
        isNull,
      );
    });
  });

  group('FiatPriceService', () {
    test('fetches prices, keeps cache on failure, and formats USD', () async {
      int calls = 0;
      bool shouldFail = false;
      DateTime clock = DateTime(2026, 11, 28, 12);
      final FiatPriceService service = FiatPriceService(
        now: () => clock,
        fetcher: () async {
          calls += 1;
          if (shouldFail) {
            throw Exception('offline');
          }
          return FiatPriceSnapshot(
            znnUsd: 0.62,
            qsrUsd: 0.031,
            updatedAt: clock,
          );
        },
      );
      addTearDown(service.dispose);

      await service.refresh();
      expect(calls, 1);
      expect(service.znnUsd, 0.62);
      expect(service.qsrUsd, 0.031);

      // Fresh within 60s -> no redundant fetch.
      await service.refresh();
      expect(calls, 1);

      // Stale + offline failure -> retains cached snapshot.
      clock = clock.add(const Duration(seconds: 65));
      shouldFail = true;
      await service.refresh();
      expect(calls, 2);
      expect(service.znnUsd, 0.62);
      expect(service.qsrUsd, 0.031);

      // Formatting rules: 4 decimals under $1, 2 decimals >= $1, masked hidden.
      expect(FiatPriceService.formatUsd(0.0412), r'$0.0412');
      expect(
        FiatPriceService.formatUsd(0.93, approximate: true),
        r'≈ $0.9300',
      );
      expect(
        FiatPriceService.formatUsd(1146.07, approximate: true),
        r'≈ $1,146.07',
      );
      expect(
        FiatPriceService.formatUsd(1146.07, approximate: true, hidden: true),
        '≈ ••••',
      );
    });
  });

  group('InFlightTxTracker', () {
    test('tracks broadcast block until momentum confirmation', () async {
      final Hash hash = Hash.parse(
        '0000000000000000000000000000000000000000000000000000000000000001',
      );
      bool confirmedOnChain = false;
      InFlightTx? callbackTx;

      final InFlightTxTracker tracker = InFlightTxTracker(
        pollInterval: const Duration(hours: 1),
        blockFetcher: (Hash requested) async {
          if (!confirmedOnChain) {
            return null;
          }
          return AccountBlock.fromJson(<String, dynamic>{
            'version': 1,
            'chainIdentifier': 1,
            'blockType': 2,
            'hash': requested.toString(),
            'previousHash': emptyHash.toString(),
            'height': 1,
            'momentumAcknowledged': <String, dynamic>{
              'hash': emptyHash.toString(),
              'height': 100,
            },
            'address': 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d',
            'toAddress': 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7',
            'amount': '100000000',
            'tokenStandard': znnTokenStandard,
            'fromBlockHash': emptyHash.toString(),
            'descendantBlocks': const <dynamic>[],
            'data': '',
            'fusedPlasma': 21000,
            'difficulty': 0,
            'nonce': '0000000000000000',
            'basePlasma': 21000,
            'usedPlasma': 21000,
            'changesHash': emptyHash.toString(),
            'publicKey': '',
            'signature': '',
            'confirmationDetail': <String, dynamic>{
              'numConfirmations': 1,
              'momentumHeight': 3281880,
              'momentumHash': emptyHash.toString(),
              'momentumTimestamp': 1700000000,
            },
          });
        },
      );
      addTearDown(tracker.dispose);

      final String id = tracker.trackSending(
        fromAddress: 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d',
        label: 'Sending 12.5 ZNN',
        amountDisplay: '12.5',
        symbol: 'ZNN',
      );
      expect(tracker.hasActive, isTrue);
      expect(tracker.primaryActive?.status, InFlightTxStatus.sending);

      tracker.markBroadcast(
        id,
        hash: hash,
        onConfirmed: (InFlightTx tx) => callbackTx = tx,
      );
      expect(tracker.primaryActive?.status, InFlightTxStatus.waitingMomentum);

      await tracker.pollNow();
      expect(tracker.hasActive, isTrue);
      expect(callbackTx, isNull);

      confirmedOnChain = true;
      await tracker.pollNow();
      expect(tracker.hasActive, isFalse);
      expect(callbackTx, isNotNull);
      expect(callbackTx!.momentumHeight, 3281880);
    });
  });

  group('ReleaseUpdateService', () {
    test('detects newer semver releases and survives offline errors', () async {
      final ReleaseUpdateService service = ReleaseUpdateService(
        currentSyriusVersion: '0.2.5',
        currentEmbeddedNodeVersion: 'v0.0.8',
        fetcher: (String repo) async {
          if (repo == ReleaseUpdateService.kSyriusRepo) {
            return const ReleaseInfo(
              repo: ReleaseUpdateService.kSyriusRepo,
              tagName: 'v0.3.0',
              version: '0.3.0',
              htmlUrl: 'https://github.com/zenon-network/syrius/releases/v0.3.0',
              isNewer: false,
            );
          }
          return const ReleaseInfo(
            repo: ReleaseUpdateService.kGoZenonRepo,
            tagName: 'v0.0.10-alphanet',
            version: '0.0.10',
            htmlUrl:
                'https://github.com/zenon-network/go-zenon/releases/v0.0.10-alphanet',
            isNewer: false,
          );
        },
      );
      addTearDown(service.dispose);

      await service.checkNow();
      expect(service.hasSyriusUpdate, isTrue);
      expect(service.syriusRelease?.version, '0.3.0');
      expect(service.hasEmbeddedNodeUpdate, isTrue);
      expect(service.embeddedNodeRelease?.version, '0.0.10');

      service.setCurrentEmbeddedNodeVersion('v0.0.10-alphanet');
      expect(service.hasEmbeddedNodeUpdate, isFalse);
    });
  });

  group('AppUiPreferencesNotifier extensions', () {
    test('persists seen zap hashes and recent recipient timestamps', () async {
      final AppUiPreferencesNotifier prefs = AppUiPreferencesNotifier();
      const String addr = 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d';
      const String alice = 'z1qr4pm3x9ue2a6kz0t2g8s3x5c7q1wl4r9d2a';
      const String bob = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';

      expect(prefs.hasSeenZapHash(addr, 'hash1'), isFalse);
      await prefs.markZapHashSeen(addr, 'hash1');
      expect(prefs.hasSeenZapHash(addr, 'hash1'), isTrue);

      await prefs.recordRecipientUsed(alice, timestampMs: 1000);
      await prefs.recordRecipientUsed(bob, timestampMs: 2000);
      expect(prefs.recentRecipientAddresses(), <String>[bob, alice]);
      expect(prefs.lastUsedTimestampFor(alice), 1000);
    });
  });

  group('Foundation design kit widgets & dialogs', () {
    testWidgets('showWarningDialog Cancel does not invoke confirm callback', (
      WidgetTester tester,
    ) async {
      bool actionCalled = false;
      bool? result;

      await tester.pumpWidget(
        _wrapApp(
          Builder(
            builder: (BuildContext context) => ElevatedButton(
              onPressed: () async {
                result = await showWarningDialog(
                  context: context,
                  title: 'Danger',
                  description: 'Proceed carefully.',
                  buttonText: 'Delete',
                  onActionButtonPressed: () {
                    actionCalled = true;
                    Navigator.of(context).pop();
                  },
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('dialog_cancel_button')));
      await tester.pumpAndSettle();

      expect(actionCalled, isFalse);
      expect(result, isFalse);
    });

    testWidgets('showSyriusPasswordConfirmDialog validates & double-confirms', (
      WidgetTester tester,
    ) async {
      bool? outcome;
      await tester.pumpWidget(
        _wrapApp(
          Builder(
            builder: (BuildContext context) => ElevatedButton(
              onPressed: () async {
                outcome = await showSyriusPasswordConfirmDialog(
                  context: context,
                  title: 'Disassemble pillar',
                  requireDoubleConfirm: true,
                  secondStepTitle: 'Confirm disassemble',
                  secondStepConfirmLabel: 'Disassemble',
                  verifyPassword: (String pw) async => pw == 'secret',
                );
              },
              child: const Text('Launch'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Launch'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'wrong');
      await tester.pump();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Incorrect password'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'secret');
      await tester.pump();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Confirm disassemble'), findsOneWidget);

      await tester.tap(find.text('Disassemble'));
      await tester.pumpAndSettle();
      expect(outcome, isTrue);
    });

    testWidgets('new design kit controls render cleanly in dark and light', (
      WidgetTester tester,
    ) async {
      bool checked = false;
      for (final ThemeData theme in <ThemeData>[
        AppTheme.darkTheme,
        AppTheme.lightTheme,
      ]) {
        await tester.pumpWidget(
          _wrapApp(
            StatefulBuilder(
              builder: (BuildContext context, StateSetter setState) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const SyriusHeroBanner(child: Text('Hero')),
                  const SizedBox(height: 8),
                  const SyriusGlassCard(
                    padding: EdgeInsets.all(12),
                    child: Text('Glass'),
                  ),
                  const SizedBox(height: 8),
                  const SyriusVoteBreakdownBar(
                    yesCount: 12,
                    noCount: 3,
                    abstainCount: 2,
                    showCounts: true,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: <Widget>[
                      const SyriusRadioDot(selected: true),
                      const SizedBox(width: 8),
                      SyriusCheckControl(
                        value: checked,
                        label: 'Select row',
                        onChanged: (bool v) => setState(() => checked = v),
                      ),
                    ],
                  ),
                  const SyriusInlineEmptyStrip(
                    leadingTitle: 'Rewards',
                    message: 'None yet',
                  ),
                  const Expanded(
                    child: SyriusSplitStepperScaffold(
                      steps: <String>['Details', 'Review'],
                      currentStep: 0,
                      stepContent: Text('Step body'),
                    ),
                  ),
                ],
              ),
            ),
            theme: theme,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Hero'), findsOneWidget);
        expect(find.text('Glass'), findsOneWidget);
        expect(find.text('Step body'), findsOneWidget);
      }
    });
  });
}
