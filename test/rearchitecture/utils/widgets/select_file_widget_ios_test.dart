import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/new_app_themes.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/widgets/select_file_widget.dart';

void main() {
  group('buildSelectFileTypeGroups', () {
    test('uses non-empty uniformTypeIdentifiers on iOS for json', () {
      final List<XTypeGroup> groups = buildSelectFileTypeGroups(
        fileExtension: 'json',
        label: 'File',
        isIos: true,
      );

      expect(groups, hasLength(1));
      expect(groups.single.allowsAny, isFalse);
      expect(groups.single.uniformTypeIdentifiers, const <String>[
        'public.json',
        'public.plain-text',
      ]);
      expect(groups.single.extensions, isNull);
    });

    test('normalizes leading dots and maps unknown extensions to public.item '
        'on iOS', () {
      final List<XTypeGroup> dottedJson = buildSelectFileTypeGroups(
        fileExtension: '.JSON',
        label: 'File',
        isIos: true,
      );
      expect(dottedJson.single.uniformTypeIdentifiers, const <String>[
        'public.json',
        'public.plain-text',
      ]);

      final List<XTypeGroup> customExt = buildSelectFileTypeGroups(
        fileExtension: 'keystore',
        label: 'File',
        isIos: true,
      );
      expect(customExt, hasLength(1));
      expect(customExt.single.uniformTypeIdentifiers, const <String>[
        'public.item',
      ]);
    });

    test('retains extensions on non-iOS platforms', () {
      final List<XTypeGroup> groups = buildSelectFileTypeGroups(
        fileExtension: 'json',
        label: 'File',
        isIos: false,
      );

      expect(groups, hasLength(1));
      expect(groups.single.extensions, const <String>['json']);
      expect(groups.single.uniformTypeIdentifiers, isNull);
    });

    test('returns empty type groups when fileExtension is null or empty', () {
      expect(
        buildSelectFileTypeGroups(
          fileExtension: null,
          label: 'File',
          isIos: true,
        ),
        isEmpty,
      );
      expect(
        buildSelectFileTypeGroups(
          fileExtension: '   ',
          label: 'File',
          isIos: true,
        ),
        isEmpty,
      );
    });
  });

  group('SelectFileWidget iOS file picker integration', () {
    testWidgets(
      'passes non-empty uniformTypeIdentifiers on iOS without ArgumentError '
      'and invokes callback on selection',
      (WidgetTester tester) async {
        List<XTypeGroup>? capturedGroups;
        String? capturedInitialDirectory;
        final List<String> selectedPaths = <String>[];

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SelectFileWidget(
                fileExtension: 'json',
                isIos: true,
                openFileHandler:
                    ({
                      List<XTypeGroup> acceptedTypeGroups =
                          const <XTypeGroup>[],
                      String? initialDirectory,
                    }) async {
                      capturedGroups = acceptedTypeGroups;
                      capturedInitialDirectory = initialDirectory;
                      // Mimic file_selector_ios invariant check.
                      for (final XTypeGroup group in acceptedTypeGroups) {
                        if (!group.allowsAny &&
                            (group.uniformTypeIdentifiers?.isEmpty ?? true)) {
                          throw ArgumentError(
                            'Missing uniformTypeIdentifiers on iOS',
                          );
                        }
                      }
                      return XFile('/var/mobile/wallet.json');
                    },
                onPathFoundCallback: selectedPaths.add,
              ),
            ),
          ),
        );

        await tester.tap(find.byType(SelectFileWidget));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(capturedInitialDirectory, isNull);
        expect(capturedGroups, isNotNull);
        expect(capturedGroups, hasLength(1));
        expect(capturedGroups!.single.uniformTypeIdentifiers, const <String>[
          'public.json',
          'public.plain-text',
        ]);
        expect(selectedPaths, <String>['/var/mobile/wallet.json']);
        expect(find.text('/var/mobile/wallet.json'), findsOneWidget);
      },
    );

    testWidgets('retains extensions on non-iOS platforms when tapped', (
      WidgetTester tester,
    ) async {
      const MethodChannel pathProviderChannel = MethodChannel(
        'plugins.flutter.io/path_provider',
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            pathProviderChannel,
            (MethodCall call) async => '/tmp/docs',
          );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(pathProviderChannel, null),
      );

      List<XTypeGroup>? capturedGroups;
      String? capturedInitialDirectory;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SelectFileWidget(
              fileExtension: 'json',
              isIos: false,
              openFileHandler:
                  ({
                    List<XTypeGroup> acceptedTypeGroups = const <XTypeGroup>[],
                    String? initialDirectory,
                  }) async {
                    capturedGroups = acceptedTypeGroups;
                    capturedInitialDirectory = initialDirectory;
                    return null;
                  },
              onPathFoundCallback: (_) {},
            ),
          ),
        ),
      );

      await tester.tap(find.byType(SelectFileWidget));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(capturedInitialDirectory, '/tmp/docs');
      expect(capturedGroups, isNotNull);
      expect(capturedGroups, hasLength(1));
      expect(capturedGroups!.single.extensions, const <String>['json']);
    });

    testWidgets(
      'catches openFile errors cleanly without throwing unhandled async '
      'exception',
      (WidgetTester tester) async {
        final List<LogRecord> logs = <LogRecord>[];
        final StreamSubscription<LogRecord> logSub = Logger(
          'SelectFileWidget',
        ).onRecord.listen(logs.add);
        addTearDown(logSub.cancel);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SelectFileWidget(
                fileExtension: 'json',
                isIos: true,
                openFileHandler:
                    ({
                      List<XTypeGroup> acceptedTypeGroups =
                          const <XTypeGroup>[],
                      String? initialDirectory,
                    }) async {
                      throw PlatformException(
                        code: 'PICKER_ERROR',
                        message: 'Document picker unavailable',
                      );
                    },
                onPathFoundCallback: (_) {},
              ),
            ),
          ),
        );

        await tester.tap(find.byType(SelectFileWidget));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Document picker unavailable'), findsOneWidget);
        expect(
          logs.any(
            (LogRecord r) =>
                r.level == Level.WARNING && r.error is PlatformException,
          ),
          isTrue,
        );
      },
    );
  });
}
