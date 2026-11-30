import 'dart:async';
import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as path;
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/export_wallet/export_wallet.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/app_theme.dart';

void main() {
  group('ExportWalletBloc', () {
    late List<WalletNotification> notifications;
    late List<String> errorTitles;
    late String? savedFilePath;

    setUp(() {
      notifications = <WalletNotification>[];
      errorTitles = <String>[];
      savedFilePath = null;
    });

    ExportWalletBloc buildBloc({
      Future<String?> Function({required String suggestedName})? pickSavePath,
      Future<void> Function({
        required String seed,
        required String password,
        required String filePath,
      })?
      saveKeyStore,
    }) => ExportWalletBloc(
      pickSavePath:
          pickSavePath ??
          ({required String suggestedName}) async => '/tmp/$suggestedName',
      saveKeyStore:
          saveKeyStore ??
          ({
            required String seed,
            required String password,
            required String filePath,
          }) async {
            savedFilePath = filePath;
          },
      addNotification: (WalletNotification notification) async {
        notifications.add(notification);
      },
      reportError: (Object error, String title) async {
        errorTitles.add(title);
      },
      now: () => DateTime(2026, 11, 24, 10, 30),
    );

    blocTest<ExportWalletBloc, ExportWalletState>(
      'returns to initial when user cancels file save dialog',
      build: () => buildBloc(
        pickSavePath: ({required String suggestedName}) async => null,
      ),
      act: (ExportWalletBloc bloc) => bloc.add(
        ExportWalletRequested(
          seed: 'seed words',
          password: 'Password1!',
          backupWalletFlow: true,
          successTitle: 'Exported',
          successDetailsBuilder: (String p) => 'Saved to $p',
          errorTitle: 'Export failed',
        ),
      ),
      expect: () => const <ExportWalletState>[
        ExportWalletLoading(),
        ExportWalletInitial(),
      ],
      verify: (_) {
        expect(savedFilePath, isNull);
        expect(notifications, isEmpty);
      },
    );

    blocTest<ExportWalletBloc, ExportWalletState>(
      'saves keystore and sends notification in backupWalletFlow',
      build: buildBloc,
      act: (ExportWalletBloc bloc) => bloc.add(
        ExportWalletRequested(
          seed: 'seed words',
          password: 'Password1!',
          backupWalletFlow: true,
          successTitle: 'Exported',
          successDetailsBuilder: (String p) => 'Saved to $p',
          errorTitle: 'Export failed',
        ),
      ),
      expect: () => <Matcher>[
        isA<ExportWalletLoading>(),
        isA<ExportWalletSuccess>().having(
          (ExportWalletSuccess s) => s.backupWalletFlow,
          'backupWalletFlow',
          true,
        ),
      ],
      verify: (_) {
        expect(savedFilePath, isNotNull);
        expect(notifications, hasLength(1));
        expect(notifications.single.details, contains(savedFilePath));
      },
    );

    blocTest<ExportWalletBloc, ExportWalletState>(
      'saves keystore without backup notification during onboarding flow',
      build: buildBloc,
      act: (ExportWalletBloc bloc) => bloc.add(
        ExportWalletRequested(
          seed: 'seed words',
          password: 'Password1!',
          backupWalletFlow: false,
          successTitle: 'Exported',
          successDetailsBuilder: (String p) => 'Saved to $p',
          errorTitle: 'Export failed',
        ),
      ),
      expect: () => <Matcher>[
        isA<ExportWalletLoading>(),
        isA<ExportWalletSuccess>().having(
          (ExportWalletSuccess s) => s.backupWalletFlow,
          'backupWalletFlow',
          false,
        ),
      ],
      verify: (_) {
        expect(savedFilePath, isNotNull);
        expect(notifications, isEmpty);
      },
    );

    blocTest<ExportWalletBloc, ExportWalletState>(
      'reports error and emits failure when saveKeyStore throws',
      build: () => buildBloc(
        saveKeyStore:
            ({
              required String seed,
              required String password,
              required String filePath,
            }) async => throw StateError('permission denied'),
      ),
      act: (ExportWalletBloc bloc) => bloc.add(
        ExportWalletRequested(
          seed: 'seed words',
          password: 'Password1!',
          backupWalletFlow: true,
          successTitle: 'Exported',
          successDetailsBuilder: (String p) => 'Saved to $p',
          errorTitle: 'Export failed',
        ),
      ),
      expect: () => <Matcher>[
        isA<ExportWalletLoading>(),
        isA<ExportWalletFailure>(),
      ],
      verify: (_) {
        expect(errorTitles, <String>['Export failed']);
      },
    );

    test('isolates unique temp files across concurrent mobile exports and '
        'deletes only each export file on completion', () async {
      final Directory tempRoot = Directory.systemTemp.createTempSync(
        'syrius_concurrent_export_',
      );
      addTearDown(() {
        if (tempRoot.existsSync()) {
          tempRoot.deleteSync(recursive: true);
        }
      });

      final Completer<ShareResult> firstShareCompleter =
          Completer<ShareResult>();
      final Completer<ShareResult> secondShareCompleter =
          Completer<ShareResult>();
      final Completer<void> firstShareStarted = Completer<void>();
      final Completer<void> secondShareStarted = Completer<void>();
      String? firstPath;
      String? secondPath;
      Rect? capturedOrigin;

      final ExportWalletBloc firstBloc = ExportWalletBloc(
        capabilities: const RuntimePlatformCapabilities.ios(),
        getTempDirectory: () async => tempRoot,
        saveKeyStore:
            ({
              required String seed,
              required String password,
              required String filePath,
            }) async {
              File(filePath).writeAsStringSync('{"export":1}');
            },
        shareKeyStore:
            ({
              required String filePath,
              required String suggestedName,
              Rect? sharePositionOrigin,
            }) async {
              firstPath = filePath;
              capturedOrigin = sharePositionOrigin;
              firstShareStarted.complete();
              return await firstShareCompleter.future;
            },
        addNotification: (_) async {},
        reportError: (_, _) async {},
        now: () => DateTime(2026, 11, 28, 12),
      );
      final ExportWalletBloc secondBloc = ExportWalletBloc(
        capabilities: const RuntimePlatformCapabilities.ios(),
        getTempDirectory: () async => tempRoot,
        saveKeyStore:
            ({
              required String seed,
              required String password,
              required String filePath,
            }) async {
              File(filePath).writeAsStringSync('{"export":2}');
            },
        shareKeyStore:
            ({
              required String filePath,
              required String suggestedName,
              Rect? sharePositionOrigin,
            }) async {
              secondPath = filePath;
              secondShareStarted.complete();
              return await secondShareCompleter.future;
            },
        addNotification: (_) async {},
        reportError: (_, _) async {},
        now: () => DateTime(2026, 11, 28, 12),
      );
      addTearDown(firstBloc.close);
      addTearDown(secondBloc.close);

      const Rect explicitOrigin = Rect.fromLTWH(100, 200, 120, 44);
      firstBloc.add(
        ExportWalletRequested(
          seed: 'seed one',
          password: 'Password1!',
          backupWalletFlow: true,
          successTitle: 'Exported',
          successDetailsBuilder: (String p) => 'Saved $p',
          errorTitle: 'Export failed',
          sharePositionOrigin: explicitOrigin,
        ),
      );
      await firstShareStarted.future;

      secondBloc.add(
        ExportWalletRequested(
          seed: 'seed two',
          password: 'Password1!',
          backupWalletFlow: true,
          successTitle: 'Exported',
          successDetailsBuilder: (String p) => 'Saved $p',
          errorTitle: 'Export failed',
        ),
      );
      await secondShareStarted.future;

      expect(firstPath, isNotNull);
      expect(secondPath, isNotNull);
      expect(firstPath, isNot(secondPath));
      expect(capturedOrigin, explicitOrigin);
      expect(File(firstPath!).existsSync(), isTrue);
      expect(File(secondPath!).existsSync(), isTrue);

      // Finishing export #1 deletes ONLY export #1's file, leaving export #2
      // intact while its OS share sheet is still open.
      final Future<ExportWalletState> firstDone = firstBloc.stream.firstWhere(
        (ExportWalletState s) => s is ExportWalletSuccess,
      );
      firstShareCompleter.complete(
        const ShareResult('files', ShareResultStatus.success),
      );
      await firstDone;

      expect(File(firstPath!).existsSync(), isFalse);
      expect(File(secondPath!).existsSync(), isTrue);
      expect(File(secondPath!).readAsStringSync(), '{"export":2}');

      // Finishing export #2 deletes its file and removes the now-empty dir.
      final Future<ExportWalletState> secondDone = secondBloc.stream.firstWhere(
        (ExportWalletState s) => s is ExportWalletSuccess,
      );
      secondShareCompleter.complete(
        const ShareResult('files', ShareResultStatus.success),
      );
      await secondDone;

      expect(File(secondPath!).existsSync(), isFalse);
      expect(
        Directory(path.join(tempRoot.path, 'syrius_export')).existsSync(),
        isFalse,
      );
    });
  });

  group('ExportWalletInfoScreen', () {
    testWidgets('enables Continue only after confirming backup checkbox', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const ExportWalletInfoScreen('test seed phrase'),
        ),
      );
      await tester.pumpAndSettle();

      final SyriusCard card = tester.widget<SyriusCard>(
        find.byType(SyriusCard),
      );
      expect(card.bordered, isTrue);
      expect(card.borderRadius, 12);

      final Finder continueButtonFinder = find.byKey(
        const Key('export_wallet_info_continue_button'),
      );
      expect(
        tester.widget<SyriusGradientButton>(continueButtonFinder).onPressed,
        isNull,
      );

      await tester.tap(find.byType(Checkbox));
      await tester.pump();

      expect(
        tester.widget<SyriusGradientButton>(continueButtonFinder).onPressed,
        isNotNull,
      );
    });
  });

  group('ExportWalletPasswordScreen', () {
    testWidgets(
      'enables Export button on matching strong passwords and updates '
      'exported seeds notifier during onboarding flow',
      (WidgetTester tester) async {
        final ValueNotifier<List<String>> exportedSeeds =
            ValueNotifier<List<String>>(<String>[]);
        addTearDown(exportedSeeds.dispose);

        final ExportWalletBloc bloc = ExportWalletBloc(
          pickSavePath: ({required String suggestedName}) async =>
              '/tmp/backup.json',
          saveKeyStore:
              ({
                required String seed,
                required String password,
                required String filePath,
              }) async {},
        );
        addTearDown(bloc.close);

        await tester.pumpWidget(
          ChangeNotifierProvider<ValueNotifier<List<String>>>.value(
            value: exportedSeeds,
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: Builder(
                  builder: (BuildContext context) {
                    return ElevatedButton(
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => ExportWalletPasswordScreen(
                              'test seed phrase',
                              bloc: bloc,
                            ),
                          ),
                        );
                      },
                      child: const Text('Open'),
                    );
                  },
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        final Finder exportButtonFinder = find.byKey(
          const Key('export_wallet_password_submit_button'),
        );
        expect(
          tester.widget<SyriusGradientButton>(exportButtonFinder).onPressed,
          isNull,
        );

        final Finder textFields = find.byType(TextFormField);
        await tester.enterText(textFields.at(0), 'StrongPass1!');
        await tester.enterText(textFields.at(1), 'StrongPass1!');
        await tester.pump();

        expect(
          tester.widget<SyriusGradientButton>(exportButtonFinder).onPressed,
          isNotNull,
        );

        await tester.tap(exportButtonFinder);
        await tester.pumpAndSettle();

        expect(exportedSeeds.value, <String>['test seed phrase']);
      },
    );

    testWidgets(
      'logs errors thrown by onExportSuccess via ExportWalletPasswordScreen '
      'logger',
      (WidgetTester tester) async {
        final List<LogRecord> logs = <LogRecord>[];
        final StreamSubscription<LogRecord> logSub = Logger(
          'ExportWalletPasswordScreen',
        ).onRecord.listen(logs.add);
        addTearDown(logSub.cancel);

        final ExportWalletBloc bloc = ExportWalletBloc(
          pickSavePath: ({required String suggestedName}) async =>
              '/tmp/backup.json',
          saveKeyStore:
              ({
                required String seed,
                required String password,
                required String filePath,
              }) async {},
          addNotification: (_) async {},
        );
        addTearDown(bloc.close);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Builder(
                builder: (BuildContext context) {
                  return ElevatedButton(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => ExportWalletPasswordScreen(
                            'test seed phrase',
                            backupWalletFlow: true,
                            bloc: bloc,
                            onExportSuccess: () async {
                              throw StateError('backup store write failed');
                            },
                          ),
                        ),
                      );
                    },
                    child: const Text('Open'),
                  );
                },
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        final Finder textFields = find.byType(TextFormField);
        await tester.enterText(textFields.at(0), 'StrongPass1!');
        await tester.enterText(textFields.at(1), 'StrongPass1!');
        await tester.pump();

        final Finder exportButtonFinder = find.byKey(
          const Key('export_wallet_password_submit_button'),
        );
        await tester.tap(exportButtonFinder);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          logs.any(
            (LogRecord r) =>
                r.level == Level.WARNING &&
                r.error is StateError &&
                r.error.toString().contains('backup store write failed'),
          ),
          isTrue,
        );
      },
    );

    testWidgets(
      'passes non-zero sharePositionOrigin from Export button on mobile',
      (WidgetTester tester) async {
        final Directory tempRoot = Directory.systemTemp.createTempSync(
          'syrius_export_origin_',
        );
        addTearDown(() {
          if (tempRoot.existsSync()) {
            tempRoot.deleteSync(recursive: true);
          }
        });

        Rect? capturedOrigin;
        final ExportWalletBloc bloc = ExportWalletBloc(
          capabilities: const RuntimePlatformCapabilities.ios(),
          getTempDirectory: () async => tempRoot,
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
                capturedOrigin = sharePositionOrigin;
                return const ShareResult('files', ShareResultStatus.success);
              },
          addNotification: (_) async {},
        );
        addTearDown(bloc.close);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: ExportWalletPasswordScreen(
              'test seed phrase',
              backupWalletFlow: true,
              bloc: bloc,
            ),
          ),
        );

        final Finder textFields = find.byType(TextFormField);
        await tester.enterText(textFields.at(0), 'StrongPass1!');
        await tester.enterText(textFields.at(1), 'StrongPass1!');
        await tester.pump();

        final Finder exportButtonFinder = find.byKey(
          const Key('export_wallet_password_submit_button'),
        );
        await tester.tap(exportButtonFinder);
        await tester.pumpAndSettle();

        expect(capturedOrigin, isNotNull);
        expect(capturedOrigin!.width, greaterThan(0));
        expect(capturedOrigin!.height, greaterThan(0));
      },
    );
  });
}
