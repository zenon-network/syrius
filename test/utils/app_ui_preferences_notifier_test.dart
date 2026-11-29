import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart' as app;
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/app_ui_preferences_notifier.dart';

class _MockSharedPrefsService extends Mock implements SharedPrefsService {}

void main() {
  group('AppUiPreferencesNotifier Phase 7 concurrency & rollback safety', () {
    late _MockSharedPrefsService mockPrefs;
    late Map<String, Object?> disk;
    late SharedPrefsService? previousPrefs;

    setUp(() {
      previousPrefs = app.sharedPrefsService;
      mockPrefs = _MockSharedPrefsService();
      disk = <String, Object?>{};
      app.sharedPrefsService = mockPrefs;

      when(
        () => mockPrefs.get(
          any(),
          defaultValue: any<dynamic>(named: 'defaultValue'),
        ),
      ).thenAnswer((Invocation inv) {
        final String key = inv.positionalArguments.first as String;
        if (disk.containsKey(key)) {
          return disk[key];
        }
        return inv.namedArguments[#defaultValue];
      });
      when(() => mockPrefs.put(any(), any<dynamic>())).thenAnswer((
        Invocation inv,
      ) async {
        final String key = inv.positionalArguments[0] as String;
        disk[key] = inv.positionalArguments[1];
      });
    });

    tearDown(() {
      app.sharedPrefsService = previousPrefs;
    });

    test('setAutoCheckUpdates overlapping On -> Off where BOTH writes fail '
        'stays false (last persisted value) instead of rolling back to unsaved '
        'true', () async {
      final Completer<void> firstWrite = Completer<void>();
      final Completer<void> secondWrite = Completer<void>();
      int callCount = 0;

      when(
        () => mockPrefs.put(kAutoCheckUpdatesKey, any<dynamic>()),
      ).thenAnswer((Invocation inv) {
        callCount++;
        if (callCount == 1) {
          return firstWrite.future;
        }
        return secondWrite.future;
      });

      final AppUiPreferencesNotifier notifier = AppUiPreferencesNotifier();
      addTearDown(notifier.dispose);
      expect(notifier.autoCheckUpdates, isFalse);

      // User toggles On and immediately toggles Off before first save finishes.
      final Future<void> f1 = notifier.setAutoCheckUpdates(true);
      final Future<void> f2 = notifier.setAutoCheckUpdates(false);
      expect(notifier.autoCheckUpdates, isFalse);

      // Both saves fail.
      firstWrite.completeError(StateError('disk error 1'));
      await Future<void>.delayed(Duration.zero);
      secondWrite.completeError(StateError('disk error 2'));
      await Future.wait<void>(<Future<void>>[f1, f2]);

      expect(notifier.autoCheckUpdates, isFalse);
      expect(disk[kAutoCheckUpdatesKey], isNull);
    });

    test(
      'setAutoCheckUpdates overlapping On -> Off where first write succeeds '
      'and second fails rolls back to true (last successfully persisted value)',
      () async {
        final Completer<void> firstWrite = Completer<void>();
        final Completer<void> secondWrite = Completer<void>();
        int callCount = 0;

        when(
          () => mockPrefs.put(kAutoCheckUpdatesKey, any<dynamic>()),
        ).thenAnswer((Invocation inv) async {
          callCount++;
          final Object? val = inv.positionalArguments[1];
          if (callCount == 1) {
            await firstWrite.future;
            disk[kAutoCheckUpdatesKey] = val;
            return;
          }
          await secondWrite.future;
        });

        final AppUiPreferencesNotifier notifier = AppUiPreferencesNotifier();
        addTearDown(notifier.dispose);
        expect(notifier.autoCheckUpdates, isFalse);

        final Future<void> f1 = notifier.setAutoCheckUpdates(true);
        final Future<void> f2 = notifier.setAutoCheckUpdates(false);
        expect(notifier.autoCheckUpdates, isFalse);

        // First write persists true; second write fails.
        firstWrite.complete();
        await Future<void>.delayed(Duration.zero);
        secondWrite.completeError(StateError('disk error 2'));
        await Future.wait<void>(<Future<void>>[f1, f2]);

        expect(notifier.autoCheckUpdates, isTrue);
        expect(disk[kAutoCheckUpdatesKey], isTrue);
      },
    );

    test('sibling boolean setters (showFiatValues / hideBalances) serialize '
        'writes and roll back strictly to last persisted value', () async {
      final Completer<void> firstFiatWrite = Completer<void>();
      final Completer<void> secondFiatWrite = Completer<void>();
      int fiatCalls = 0;

      when(() => mockPrefs.put(kShowFiatValuesKey, any<dynamic>())).thenAnswer((
        Invocation inv,
      ) {
        fiatCalls++;
        if (fiatCalls == 1) {
          return firstFiatWrite.future;
        }
        return secondFiatWrite.future;
      });

      final AppUiPreferencesNotifier notifier = AppUiPreferencesNotifier();
      addTearDown(notifier.dispose);
      expect(notifier.showFiatValues, isFalse);

      // Both writes fail -> stays false (never rolls back to unsaved true).
      notifier
        ..showFiatValues = true
        ..showFiatValues = false;
      firstFiatWrite.completeError(StateError('fiat fail 1'));
      await Future<void>.delayed(Duration.zero);
      secondFiatWrite.completeError(StateError('fiat fail 2'));
      await Future<void>.delayed(Duration.zero);

      expect(notifier.showFiatValues, isFalse);

      // Now hideBalances: first write succeeds, second fails -> rolls back
      // to true.
      final Completer<void> firstHideWrite = Completer<void>();
      final Completer<void> secondHideWrite = Completer<void>();
      int hideCalls = 0;
      when(() => mockPrefs.put(kHideBalancesKey, any<dynamic>())).thenAnswer((
        Invocation inv,
      ) async {
        hideCalls++;
        if (hideCalls == 1) {
          await firstHideWrite.future;
          disk[kHideBalancesKey] = inv.positionalArguments[1];
          return;
        }
        await secondHideWrite.future;
      });

      notifier
        ..hideBalances = true
        ..hideBalances = false;
      firstHideWrite.complete();
      await Future<void>.delayed(Duration.zero);
      secondHideWrite.completeError(StateError('hide fail 2'));
      await Future<void>.delayed(Duration.zero);

      expect(notifier.hideBalances, isTrue);
      expect(disk[kHideBalancesKey], isTrue);
    });

    test('concurrent markZapHashesSeen calls serialize and persist BOTH hashes '
        'without dropping either when the first write is delayed', () async {
      const String addr = 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d';
      final Completer<void> firstWrite = Completer<void>();
      int zapWriteCalls = 0;
      final List<Map<String, List<String>>> writtenSnapshots =
          <Map<String, List<String>>>[];

      when(() => mockPrefs.put(kSeenZapHashesKey, any<dynamic>())).thenAnswer((
        Invocation inv,
      ) async {
        zapWriteCalls++;
        final Map<String, List<String>> payload =
            Map<String, List<String>>.from(
              (inv.positionalArguments[1] as Map<String, List<String>>).map(
                (String k, List<String> v) =>
                    MapEntry<String, List<String>>(k, List<String>.of(v)),
              ),
            );
        if (zapWriteCalls == 1) {
          await firstWrite.future;
        }
        writtenSnapshots.add(payload);
        disk[kSeenZapHashesKey] = payload;
      });

      final AppUiPreferencesNotifier notifier = AppUiPreferencesNotifier();
      addTearDown(notifier.dispose);

      // Launch two concurrent markZapHashesSeen calls (e.g. immediate
      // known-contact write + post-frame unknown-sender write).
      final Future<bool> f1 = notifier.markZapHashesSeen(addr, const <String>[
        'hash-known-1',
      ]);
      final Future<bool> f2 = notifier.markZapHashesSeen(addr, const <String>[
        'hash-unknown-2',
      ]);

      // Second call must wait for the first write to complete before reading
      // and merging _seenZapHashes.
      await Future<void>.delayed(Duration.zero);
      expect(zapWriteCalls, 1);

      firstWrite.complete();
      final List<bool> results = await Future.wait<bool>(<Future<bool>>[
        f1,
        f2,
      ]);

      expect(results, <bool>[true, true]);
      expect(zapWriteCalls, 2);
      expect(notifier.hasSeenZapHash(addr, 'hash-known-1'), isTrue);
      expect(notifier.hasSeenZapHash(addr, 'hash-unknown-2'), isTrue);
      expect(
        notifier.seenZapHashesFor(addr),
        containsAll(<String>['hash-known-1', 'hash-unknown-2']),
      );

      final Map<String, List<String>> persisted =
          disk[kSeenZapHashesKey]! as Map<String, List<String>>;
      expect(
        persisted[addr],
        containsAll(<String>['hash-known-1', 'hash-unknown-2']),
      );
      expect(writtenSnapshots.first[addr], <String>['hash-known-1']);
      expect(
        writtenSnapshots.last[addr],
        containsAll(<String>['hash-known-1', 'hash-unknown-2']),
      );
    });

    test(
      'concurrent seedSeenZapHashes followed by markZapHashesSeen merges both '
      'without deadlocking or dropping hashes',
      () async {
        const String addr = 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d';
        final Completer<void> firstSeedWrite = Completer<void>();
        int seedCalls = 0;

        when(() => mockPrefs.put(kSeenZapHashesKey, any<dynamic>())).thenAnswer(
          (Invocation inv) async {
            seedCalls++;
            if (seedCalls == 1) {
              await firstSeedWrite.future;
            }
            disk[kSeenZapHashesKey] = inv.positionalArguments[1];
          },
        );

        final AppUiPreferencesNotifier notifier = AppUiPreferencesNotifier();
        addTearDown(notifier.dispose);

        final Future<bool> seedFuture = notifier.seedSeenZapHashes(
          addr,
          const <String>['hash-historic-1'],
          baselineHeight: 42,
          baselineTimestampMs: 1700000000000,
        );
        final Future<bool> secondSeedFuture = notifier.seedSeenZapHashes(
          addr,
          const <String>['hash-live-2'],
          baselineHeight: 99,
        );
        final Future<bool> markFuture = notifier.markZapHashesSeen(
          addr,
          const <String>['hash-live-3'],
        );

        firstSeedWrite.complete();
        final List<bool> results = await Future.wait<bool>(<Future<bool>>[
          seedFuture,
          secondSeedFuture,
          markFuture,
        ]);

        expect(results, <bool>[true, true, true]);
        expect(notifier.zapBaselineHeightFor(addr), 42);
        expect(
          notifier.seenZapHashesFor(addr),
          containsAll(<String>[
            'hash-historic-1',
            'hash-live-2',
            'hash-live-3',
          ]),
        );
        final Map<String, List<String>> persisted =
            disk[kSeenZapHashesKey]! as Map<String, List<String>>;
        expect(
          persisted[addr],
          containsAll(<String>[
            'hash-historic-1',
            'hash-live-2',
            'hash-live-3',
          ]),
        );
      },
    );

    test(
      're-entrant synchronous listener flipping setAutoCheckUpdates(true) '
      'back to false persists false in order (matching in-memory state)',
      () async {
        final List<bool> writeOrder = <bool>[];
        when(
          () => mockPrefs.put(kAutoCheckUpdatesKey, any<dynamic>()),
        ).thenAnswer((Invocation inv) async {
          final bool val = inv.positionalArguments[1] as bool;
          writeOrder.add(val);
          disk[kAutoCheckUpdatesKey] = val;
        });

        final AppUiPreferencesNotifier notifier = AppUiPreferencesNotifier();
        addTearDown(notifier.dispose);
        Future<void>? listenerFlip;
        notifier.addListener(() {
          if (notifier.autoCheckUpdates) {
            listenerFlip = notifier.setAutoCheckUpdates(false);
          }
        });

        await notifier.setAutoCheckUpdates(true);
        await listenerFlip;

        expect(notifier.autoCheckUpdates, isFalse);
        expect(disk[kAutoCheckUpdatesKey], isFalse);
        expect(writeOrder, <bool>[true, false]);
      },
    );

    test(
      're-entrant synchronous listener flipping showFiatValues = true back to '
      'false persists false in order (matching in-memory state)',
      () async {
        final List<bool> writeOrder = <bool>[];
        when(
          () => mockPrefs.put(kShowFiatValuesKey, any<dynamic>()),
        ).thenAnswer((Invocation inv) async {
          final bool val = inv.positionalArguments[1] as bool;
          writeOrder.add(val);
          disk[kShowFiatValuesKey] = val;
        });

        final AppUiPreferencesNotifier notifier = AppUiPreferencesNotifier();
        addTearDown(notifier.dispose);
        notifier.addListener(() {
          if (notifier.showFiatValues) {
            notifier.showFiatValues = false;
          }
        });

        notifier.showFiatValues = true;
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);

        expect(notifier.showFiatValues, isFalse);
        expect(disk[kShowFiatValuesKey], isFalse);
        expect(writeOrder, <bool>[true, false]);
      },
    );
  });
}
