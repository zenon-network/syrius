import 'package:flutter_test/flutter_test.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/release_update_service.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/main_app_container.dart'
    show Tabs;

void main() {
  group('ReleaseUpdateService lock-screen deferral', () {
    ReleaseInfo fakeRelease(String repo) => ReleaseInfo(
      repo: repo,
      tagName: 'v0.3.1',
      version: '0.3.1',
      htmlUrl: 'https://github.com/zenon-network/syrius/releases',
      isNewer: false,
    );

    test('defers unsolicited periodic checks while locked without blocking '
        'explicit checkNow', () async {
      bool locked = true;
      int fetchCalls = 0;

      final ReleaseUpdateService service = ReleaseUpdateService(
        isLockedProvider: () => locked,
        deferredCheckDelay: Duration.zero,
        fetcher: (String repo) async {
          fetchCalls += 1;
          return fakeRelease(repo);
        },
      );
      addTearDown(service.dispose);

      // Pre-unlock: periodic start must not hit GitHub while locked.
      service.startPeriodicChecks();
      expect(fetchCalls, 0);
      expect(service.hasPendingDeferredCheck, isTrue);

      // Explicit checkNow() (e.g. Lock screen opted-in banner or manual
      // button) is never blocked by the Lock screen.
      await service.checkNow();
      expect(fetchCalls, 2);
      expect(service.hasPendingDeferredCheck, isFalse);

      // Subsequent startPeriodicChecks while unlocked flushes deferred work
      // independently of WebSocket connectivity.
      locked = false;
      service.startPeriodicChecks();
      await Future<void>.delayed(Duration.zero);
      expect(fetchCalls, 2); // still within 6h cache TTL
    });

    testWidgets(
      'runs deferred check after unlock even when onWalletUnlocked fires '
      'before lock tab transitions or when WS is unreachable',
      (WidgetTester tester) async {
        bool locked = true;
        int fetchCalls = 0;

        final ReleaseUpdateService service = ReleaseUpdateService(
          isLockedProvider: () => locked,
          fetcher: (String repo) async {
            fetchCalls += 1;
            return fakeRelease(repo);
          },
        );
        try {
          service.startPeriodicChecks();
          expect(fetchCalls, 0);
          expect(service.hasPendingDeferredCheck, isTrue);

          // Simulate WalletUnlockBloc calling onWalletUnlocked() right before
          // MainAppContainer flips kCurrentPage away from Tabs.lock.
          service.onWalletUnlocked();
          locked = false;

          await tester.pump(const Duration(seconds: 4));
          expect(fetchCalls, 0);

          await tester.pump(const Duration(seconds: 1));
          expect(fetchCalls, 2);
          expect(service.hasPendingDeferredCheck, isFalse);
        } finally {
          service.dispose();
        }
      },
    );

    testWidgets(
      'flushes pending deferred check when startPeriodicChecks is re-invoked '
      'after unlock without WS',
      (WidgetTester tester) async {
        bool locked = true;
        int fetchCalls = 0;

        final ReleaseUpdateService service = ReleaseUpdateService(
          isLockedProvider: () => locked,
          fetcher: (String repo) async {
            fetchCalls += 1;
            return fakeRelease(repo);
          },
        );
        try {
          service.startPeriodicChecks();
          expect(fetchCalls, 0);
          expect(service.hasPendingDeferredCheck, isTrue);

          // Unlock occurs without WS connecting; MainAppContainer invokes
          // startPeriodicChecks() once unlocked.
          locked = false;
          service.startPeriodicChecks();
          await tester.pump(const Duration(seconds: 5));

          expect(fetchCalls, 2);
          expect(service.hasPendingDeferredCheck, isFalse);
        } finally {
          service.dispose();
        }
      },
    );

    testWidgets('defaults to unlocked when isLockedProvider is omitted', (
      WidgetTester tester,
    ) async {
      final Tabs? prevCurrentPage = kCurrentPage;
      kCurrentPage = Tabs.lock;
      addTearDown(() => kCurrentPage = prevCurrentPage);

      int fetchCalls = 0;

      final ReleaseUpdateService service = ReleaseUpdateService(
        fetcher: (String repo) async {
          fetchCalls += 1;
          return fakeRelease(repo);
        },
      );
      try {
        service.startPeriodicChecks();
        expect(fetchCalls, 0);
        expect(service.hasPendingDeferredCheck, isTrue);

        await tester.pump(const Duration(seconds: 5));
        expect(fetchCalls, 2);
        expect(service.hasPendingDeferredCheck, isFalse);
      } finally {
        service.dispose();
      }
    });
  });
}
