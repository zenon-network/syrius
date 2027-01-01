import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:zenon_syrius_wallet_flutter/services/wakelock_coordinator.dart';

import '../helpers/fake_wakelock.dart';

void main() {
  group('WakelockCoordinator', () {
    test('enables the wakelock once for repeated acquires', () async {
      final List<String> calls = <String>[];
      final WakelockCoordinator wakelock = fakeWakelock(calls);

      for (int i = 0; i < 3; i++) {
        wakelock.acquire(WakelockHolder.p2pSwaps);
        await pumpEventQueue();
      }
      wakelock.release(WakelockHolder.p2pSwaps);
      await pumpEventQueue();

      expect(calls, <String>['enable', 'disable']);
    });

    for (final (WakelockHolder first, WakelockHolder last)
        in <(WakelockHolder, WakelockHolder)>[
          (WakelockHolder.p2pSwaps, WakelockHolder.embeddedNode),
          (WakelockHolder.embeddedNode, WakelockHolder.p2pSwaps),
        ]) {
      test('stays enabled for ${last.name} after ${first.name} releases '
          'it', () async {
        final List<String> calls = <String>[];
        final WakelockCoordinator wakelock = fakeWakelock(calls)
          ..acquire(first)
          ..acquire(last);
        await pumpEventQueue();

        wakelock.release(first);
        await pumpEventQueue();
        expect(calls, <String>['enable']);

        wakelock.release(last);
        await pumpEventQueue();
        expect(calls, <String>['enable', 'disable']);
      });
    }

    test('does nothing when a holder that never acquired releases', () async {
      final List<String> calls = <String>[];

      fakeWakelock(calls).release(WakelockHolder.embeddedNode);
      await pumpEventQueue();

      expect(calls, isEmpty);
    });

    test('disables the wakelock if it is released while enabling', () async {
      final List<String> calls = <String>[];
      final Completer<void> enabling = Completer<void>();
      final WakelockCoordinator wakelock =
          WakelockCoordinator(
              enable: () {
                calls.add('enable');
                return enabling.future;
              },
              disable: () async => calls.add('disable'),
            )
            ..acquire(WakelockHolder.p2pSwaps)
            ..acquire(WakelockHolder.embeddedNode)
            ..release(WakelockHolder.p2pSwaps)
            ..release(WakelockHolder.embeddedNode);
      await pumpEventQueue();
      expect(calls, <String>['enable']);

      enabling.complete();
      await pumpEventQueue();
      expect(calls, <String>['enable', 'disable']);

      wakelock.release(WakelockHolder.p2pSwaps);
      await pumpEventQueue();
      expect(calls, <String>['enable', 'disable']);
    });

    test('retries a failed change on the next call', () async {
      final List<String> calls = <String>[];
      bool fail = true;
      Future<void> record(String call) async {
        calls.add(call);
        if (fail) {
          throw StateError('portal unavailable');
        }
      }

      final WakelockCoordinator wakelock = WakelockCoordinator(
        enable: () => record('enable'),
        disable: () => record('disable'),
      )..acquire(WakelockHolder.p2pSwaps);
      await pumpEventQueue();
      expect(calls, <String>['enable']);

      fail = false;
      wakelock.acquire(WakelockHolder.p2pSwaps);
      await pumpEventQueue();
      expect(calls, <String>['enable', 'enable']);

      fail = true;
      wakelock.release(WakelockHolder.p2pSwaps);
      await pumpEventQueue();
      fail = false;
      wakelock.release(WakelockHolder.p2pSwaps);
      await pumpEventQueue();
      expect(calls, <String>['enable', 'enable', 'disable', 'disable']);
    });

    for (final bool retrySucceeds in <bool>[true, false]) {
      test('retries a failed disable before enabling again, and enables '
          'when the retry ${retrySucceeds ? 'succeeds' : 'fails'}', () async {
        final List<String> calls = <String>[];
        int disables = 0;
        final WakelockCoordinator wakelock = WakelockCoordinator(
          enable: () async => calls.add('enable'),
          disable: () async {
            calls.add('disable');
            disables += 1;
            if (disables == 1 || (disables == 2 && !retrySucceeds)) {
              throw StateError('portal unavailable');
            }
          },
        )..acquire(WakelockHolder.p2pSwaps);
        await pumpEventQueue();
        wakelock.release(WakelockHolder.p2pSwaps);
        await pumpEventQueue();

        wakelock.acquire(WakelockHolder.p2pSwaps);
        await pumpEventQueue();
        expect(calls, <String>['enable', 'disable', 'disable', 'enable']);

        // The next cycle starts clean.
        calls.clear();
        wakelock.release(WakelockHolder.p2pSwaps);
        await pumpEventQueue();
        wakelock.acquire(WakelockHolder.p2pSwaps);
        await pumpEventQueue();
        expect(calls, <String>['disable', 'enable']);
      });
    }
  });
}
