import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/dump_mnemonic/dump_mnemonic.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/new_app_themes.dart';

class _MockDumpMnemonicBloc
    extends MockBloc<DumpMnemonicEvent, DumpMnemonicState>
    implements DumpMnemonicBloc {}

void main() {
  group('DumpMnemonicScreen', () {
    testWidgets(
      'displays numbered seed phrase and Lock action without a Copy button',
      (WidgetTester tester) async {
        final _MockDumpMnemonicBloc bloc = _MockDumpMnemonicBloc();
        const List<String> words = <String>[
          'alpha',
          'bravo',
          'charlie',
          'delta',
          'echo',
          'foxtrot',
          'golf',
          'hotel',
          'india',
          'juliet',
          'kilo',
          'lima',
        ];
        when(
          () => bloc.state,
        ).thenReturn(const DumpMnemonicUnlocked(seedWords: words));

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: DumpMnemonicScreen(bloc: bloc),
          ),
        );
        await tester.pumpAndSettle();

        for (final String word in words) {
          expect(find.text(word), findsOneWidget);
        }
        expect(find.text('Lock'), findsOneWidget);
        // Never expose a clipboard Copy button for the recovery seed phrase.
        expect(find.text('Copy'), findsNothing);
        expect(find.byIcon(Icons.copy_rounded), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
