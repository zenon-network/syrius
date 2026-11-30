import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/reusable_widgets/dialogs.dart';

void main() {
  group('showMaterialDialog', () {
    testWidgets('pushes DialogRoute, preserves caller theme, and pops result', (
      WidgetTester tester,
    ) async {
      String? result;
      Color? capturedPrimaryColor;
      const Color scopedPrimary = Color(0xFF123456);

      await tester.pumpWidget(
        MaterialApp(
          home: Theme(
            data: ThemeData(
              colorScheme: const ColorScheme.dark(primary: scopedPrimary),
            ),
            child: Builder(
              builder: (BuildContext context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () async {
                    result = await showMaterialDialog<String>(
                      context: context,
                      builder: (BuildContext dialogContext) {
                        capturedPrimaryColor = Theme.of(
                          dialogContext,
                        ).colorScheme.primary;
                        return AlertDialog(
                          title: const Text('Prompt'),
                          actions: <Widget>[
                            TextButton(
                              onPressed: () =>
                                  Navigator.of(dialogContext).pop('confirmed'),
                              child: const Text('Confirm'),
                            ),
                          ],
                        );
                      },
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.text('Prompt'), findsOneWidget);
      expect(capturedPrimaryColor, scopedPrimary);

      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();

      expect(result, 'confirmed');
      expect(find.text('Prompt'), findsNothing);
    });

    testWidgets('respects barrierDismissible: false', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (BuildContext context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  await showMaterialDialog<void>(
                    context: context,
                    barrierDismissible: false,
                    builder: (_) => const AlertDialog(title: Text('Locked')),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Locked'), findsOneWidget);

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.text('Locked'), findsOneWidget);
    });

    test('lib/ does not call showDialog/showRawDialog directly '
        '(prevents flutter/flutter#191575 macOS AOT crash)', () {
      final Directory libDir = Directory('lib');
      expect(libDir.existsSync(), isTrue);

      final RegExp forbiddenCall = RegExp(
        r'\b(?:showDialog|showRawDialog|showAdaptiveDialog)\s*(?:<|\()',
      );
      final RegExp blockComments = RegExp(r'/\*[\s\S]*?\*/');
      final List<String> violations = <String>[];

      for (final FileSystemEntity entity in libDir.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) {
          continue;
        }
        final String source = entity.readAsStringSync().replaceAll(
          blockComments,
          '',
        );
        final List<String> lines = source.split('\n');
        for (int i = 0; i < lines.length; i++) {
          final String trimmed = lines[i].trimLeft();
          if (trimmed.startsWith('//')) {
            continue;
          }
          if (forbiddenCall.hasMatch(trimmed)) {
            violations.add('${entity.path}:${i + 1}: $trimmed');
          }
        }
      }

      expect(
        violations,
        isEmpty,
        reason:
            'Use showMaterialDialog (or showSyriusBlurredDialog) instead of '
            'showDialog/showRawDialog to avoid Dart 3.13.x macOS AOT crash '
            '(flutter/flutter#191575).',
      );
    });
  });
}
