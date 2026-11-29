import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/settings_display/settings_display.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';

class MockSharedPrefsService extends Mock implements SharedPrefsService {}

void main() {
  group('SettingsDisplayCubit', () {
    late MockSharedPrefsService prefs;
    late List<String> errorTitles;

    setUp(() {
      prefs = MockSharedPrefsService();
      errorTitles = <String>[];
      when(() => prefs.put(any(), any<dynamic>())).thenAnswer((_) async {});
    });

    SettingsDisplayCubit buildCubit() => SettingsDisplayCubit(
      prefsService: prefs,
      reportError: (Object error, String title) async {
        errorTitles.add(title);
      },
    );

    test('initial state defaults to english and idle', () {
      final SettingsDisplayCubit cubit = buildCubit();
      addTearDown(cubit.close);

      expect(cubit.state, const SettingsDisplayState());
    });

    blocTest<SettingsDisplayCubit, SettingsDisplayState>(
      'confirmThemeMode persists theme mode quietly without notification',
      build: buildCubit,
      act: (SettingsDisplayCubit cubit) => cubit.confirmThemeMode(
        themeMode: ThemeMode.light,
        errorTitle: 'Theme mode change failed',
      ),
      expect: () => const <SettingsDisplayState>[
        SettingsDisplayState(isSavingTheme: true),
        SettingsDisplayState(),
      ],
      verify: (_) {
        verify(
          () => prefs.put(kThemeModeKey, ThemeMode.light.toString()),
        ).called(1);
        expect(errorTitles, isEmpty);
      },
    );

    blocTest<SettingsDisplayCubit, SettingsDisplayState>(
      'confirmTextScaling persists text scaling and reports error on throw',
      setUp: () {
        when(
          () => prefs.put(kTextScalingKey, any<dynamic>()),
        ).thenThrow(StateError('disk full'));
      },
      build: buildCubit,
      act: (SettingsDisplayCubit cubit) => cubit.confirmTextScaling(
        textScaling: TextScaling.large,
        notificationTitle: 'Text scale changed',
        notificationDetails: 'Changed to Large',
        errorTitle: 'Text scale change failed',
      ),
      expect: () => const <SettingsDisplayState>[
        SettingsDisplayState(isSavingTextScaling: true),
        SettingsDisplayState(),
      ],
      verify: (_) {
        expect(errorTitles, <String>['Text scale change failed']);
      },
    );

    test(
      'does not throw when closed while theme or text scale save is pending',
      () async {
        final Completer<void> themeGate = Completer<void>();
        final Completer<void> scaleGate = Completer<void>();
        when(
          () => prefs.put(kThemeModeKey, any<dynamic>()),
        ).thenAnswer((_) => themeGate.future);
        when(
          () => prefs.put(kTextScalingKey, any<dynamic>()),
        ).thenAnswer((_) => scaleGate.future);

        final SettingsDisplayCubit cubit = buildCubit();
        final Future<void> themeFuture = cubit.confirmThemeMode(
          themeMode: ThemeMode.dark,
          notificationTitle: 'Theme',
          notificationDetails: 'Dark',
          errorTitle: 'Theme error',
        );
        final Future<void> scaleFuture = cubit.confirmTextScaling(
          textScaling: TextScaling.large,
          notificationTitle: 'Scale',
          notificationDetails: 'Large',
          errorTitle: 'Scale error',
        );

        await cubit.close();
        themeGate.complete();
        scaleGate.completeError(StateError('disk error'));

        await expectLater(themeFuture, completes);
        await expectLater(scaleFuture, completes);
      },
    );
  });
}
