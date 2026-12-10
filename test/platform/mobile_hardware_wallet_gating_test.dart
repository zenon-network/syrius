import 'dart:convert';
import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:share_plus/share_plus.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/decrypt_wallet_file/decrypt_wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/export_wallet/export_wallet.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/lock/bloc/wallet_unlock_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/view/access_wallet_screen.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/exceptions/exceptions.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/new_app_themes.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:znn_ledger_dart/znn_ledger_dart.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

void main() {
  group('Mobile hardware wallet gating', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('mobile_hw_wallet_test_');
    });

    tearDown(() async {
      if (sl.isRegistered<PlatformCapabilities>()) {
        await sl.unregister<PlatformCapabilities>();
      }
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('WalletFile.decrypt rejects Ledger wallet files on mobile without '
        'falling back to software keystore', () async {
      final String ledgerFilePath = path.join(tempDir.path, 'ledger_wallet');
      await WalletFile.write(
        ledgerFilePath,
        'Password123!',
        utf8.encode('Ledger Nano S'),
        metadata: <String, dynamic>{
          baseAddressKey: 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7',
          walletTypeKey: ledgerWalletType,
        },
      );

      await expectLater(
        () => WalletFile.decrypt(
          ledgerFilePath,
          'Password123!',
          capabilities: const RuntimePlatformCapabilities.android(),
        ),
        throwsA(
          isA<WalletFileReadException>()
              .having(
                (WalletFileReadException e) => e.reason,
                'reason',
                WalletFileReadFailureReason.hardwareWalletNotSupportedOnMobile,
              )
              .having(
                (WalletFileReadException e) => e.walletType,
                'walletType',
                ledgerWalletType,
              ),
        ),
      );
    });

    blocTest<DecryptWalletFileBloc, DecryptWalletFileState>(
      'DecryptWalletFileBloc maps mobile hardware wallet error reason',
      build: () => DecryptWalletFileBloc(
        decryptWalletFile: (String walletPath, String password) async {
          throw WalletFileReadException(
            WalletFileReadFailureReason.hardwareWalletNotSupportedOnMobile,
            'Hardware wallets are not yet supported on mobile.',
            walletPath: walletPath,
            walletType: ledgerWalletType,
          );
        },
      ),
      act: (DecryptWalletFileBloc bloc) => bloc.add(
        const DecryptWalletFileRequested(
          path: '/tmp/ledger.json',
          password: 'Password123!',
        ),
      ),
      expect: () => <Matcher>[
        isA<DecryptWalletFileLoading>(),
        isA<DecryptWalletFileFailure>().having(
          (DecryptWalletFileFailure s) => s.reason,
          'reason',
          DecryptWalletFileFailureReason.hardwareWalletNotSupportedOnMobile,
        ),
      ],
    );

    blocTest<WalletUnlockBloc, WalletUnlockState>(
      'WalletUnlockBloc reports localized hardware-wallet mobile error without '
      'incrementing failed unlock attempts',
      build: () {
        final List<int> savedAttempts = <int>[];
        final List<Object> reportedErrors = <Object>[];
        return WalletUnlockBloc(
          afterUnlockCallback: (_) async {},
          afterInitCallback: () {},
          getWalletPath: () => '/tmp/ledger.json',
          decryptWallet: (String _, String _) async {
            throw WalletFileReadException(
              WalletFileReadFailureReason.hardwareWalletNotSupportedOnMobile,
              'Hardware wallets are not yet supported on mobile.',
              walletType: ledgerWalletType,
            );
          },
          getNumFailedAttempts: () => 1,
          saveNumFailedAttempts: (int n) async => savedAttempts.add(n),
          getAutoEraseWalletLimit: () => 3,
          sendErrorNotification: (Object error, String _) async {
            reportedErrors.add(error);
            expect(
              error,
              isA<LocalizedSyriusException>().having(
                (LocalizedSyriusException e) => e.code,
                'code',
                SyriusErrorCode.hardwareWalletsNotSupportedOnMobile,
              ),
            );
          },
        );
      },
      act: (WalletUnlockBloc bloc) => bloc.add(
        WalletUnlockSubmitted(
          password: 'Password123!',
          incorrectPasswordTitle: 'Incorrect password',
          unlockFailedTitle: 'Unlock failed',
          ledgerErrorTitleBuilder: (String d) => d,
        ),
      ),
      expect: () => <Matcher>[
        isA<WalletUnlockState>().having(
          (WalletUnlockState s) => s.status,
          'status',
          WalletUnlockStatus.decrypting,
        ),
        isA<WalletUnlockState>()
            .having(
              (WalletUnlockState s) => s.status,
              'status',
              WalletUnlockStatus.failure,
            )
            .having(
              (WalletUnlockState s) => s.remainingAttempts,
              'remainingAttempts',
              2,
            ),
      ],
    );

    testWidgets(
      'AccessWalletScreen hides Hardware wallet tile on mobile and renders '
      'without overflow on 390x844 phone viewport',
      (WidgetTester tester) async {
        sl.registerSingleton<PlatformCapabilities>(
          const RuntimePlatformCapabilities.ios(),
        );
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const AccessWalletScreen(),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Create wallet'), findsOneWidget);
        expect(find.text('Import wallet'), findsOneWidget);
        expect(find.text('Hardware wallet'), findsNothing);
      },
    );
  });

  group('Mobile ExportWalletBloc via share_plus', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('mobile_export_test_');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test(
      'writes temporary keystore, shares it, and deletes temporary copy',
      () async {
        String? sharedFilePath;
        bool existedDuringShare = false;

        final ExportWalletBloc bloc = ExportWalletBloc(
          capabilities: const RuntimePlatformCapabilities.android(),
          getTempDirectory: () async => tempDir,
          saveKeyStore:
              ({
                required String seed,
                required String password,
                required String filePath,
              }) async {
                File(filePath).writeAsStringSync('{"encrypted":true}');
              },
          shareKeyStore:
              ({
                required String filePath,
                required String suggestedName,
                Rect? sharePositionOrigin,
              }) async {
                sharedFilePath = filePath;
                existedDuringShare = File(filePath).existsSync();
                return const ShareResult('files', ShareResultStatus.success);
              },
          addNotification: (_) async {},
          reportError: (_, _) async {},
          now: () => DateTime(2026, 11, 28, 12),
        );
        addTearDown(bloc.close);

        bloc.add(
          ExportWalletRequested(
            seed: 'seed words',
            password: 'StrongPassword1!',
            backupWalletFlow: true,
            successTitle: 'Exported',
            successDetailsBuilder: (String p) => 'Saved $p',
            errorTitle: 'Export failed',
          ),
        );

        await expectLater(
          bloc.stream,
          emitsInOrder(<Matcher>[
            isA<ExportWalletLoading>(),
            isA<ExportWalletSuccess>(),
          ]),
        );

        expect(existedDuringShare, isTrue);
        expect(sharedFilePath, isNotNull);
        expect(File(sharedFilePath!).existsSync(), isFalse);
      },
    );

    test(
      'emits ExportWalletInitial and cleans up temp file when share dismissed',
      () async {
        String? sharedFilePath;

        final ExportWalletBloc bloc = ExportWalletBloc(
          capabilities: const RuntimePlatformCapabilities.ios(),
          getTempDirectory: () async => tempDir,
          saveKeyStore:
              ({
                required String seed,
                required String password,
                required String filePath,
              }) async {
                File(filePath).writeAsStringSync('{"encrypted":true}');
              },
          shareKeyStore:
              ({
                required String filePath,
                required String suggestedName,
                Rect? sharePositionOrigin,
              }) async {
                sharedFilePath = filePath;
                return const ShareResult('', ShareResultStatus.dismissed);
              },
          addNotification: (_) async {},
          reportError: (_, _) async {},
          now: () => DateTime(2026, 11, 28, 12),
        );
        addTearDown(bloc.close);

        bloc.add(
          ExportWalletRequested(
            seed: 'seed words',
            password: 'StrongPassword1!',
            backupWalletFlow: true,
            successTitle: 'Exported',
            successDetailsBuilder: (String p) => 'Saved $p',
            errorTitle: 'Export failed',
          ),
        );

        await expectLater(
          bloc.stream,
          emitsInOrder(<Matcher>[
            isA<ExportWalletLoading>(),
            isA<ExportWalletInitial>(),
          ]),
        );

        expect(sharedFilePath, isNotNull);
        expect(File(sharedFilePath!).existsSync(), isFalse);
      },
    );
  });
}
