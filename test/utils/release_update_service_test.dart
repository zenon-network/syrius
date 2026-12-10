import 'package:flutter_test/flutter_test.dart';
import 'package:zenon_syrius_wallet_flutter/utils/release_update_service.dart';

void main() {
  group('ReleaseUpdateService lock-screen deferral', () {
    test(
      'defers automatic checks while locked and runs after onWalletUnlocked',
      () async {
        bool locked = true;
        int fetchCalls = 0;

        final ReleaseUpdateService service = ReleaseUpdateService(
          isLockedProvider: () => locked,
          deferredCheckDelay: Duration.zero,
          fetcher: (String repo) async {
            fetchCalls += 1;
            return ReleaseInfo(
              repo: repo,
              tagName: 'v0.3.1',
              version: '0.3.1',
              htmlUrl: 'https://github.com/zenon-network/syrius/releases',
              isNewer: false,
            );
          },
        );
        addTearDown(service.dispose);

        // Pre-unlock: periodic start and non-forced checkNow must not hit
        // GitHub while on the Lock screen.
        service.startPeriodicChecks();
        await service.checkNow();
        expect(fetchCalls, 0);
        expect(service.hasPendingDeferredCheck, isTrue);

        // Forced manual check still runs if explicitly requested.
        await service.checkNow(force: true);
        expect(fetchCalls, 2);
        expect(service.hasPendingDeferredCheck, isFalse);

        // Next lock-deferred check fires once unlocked via onWalletUnlocked().
        fetchCalls = 0;
        final ReleaseUpdateService deferredService = ReleaseUpdateService(
          isLockedProvider: () => locked,
          deferredCheckDelay: Duration.zero,
          fetcher: (String repo) async {
            fetchCalls += 1;
            return ReleaseInfo(
              repo: repo,
              tagName: 'v0.3.1',
              version: '0.3.1',
              htmlUrl: 'https://github.com/zenon-network/syrius/releases',
              isNewer: false,
            );
          },
        );
        addTearDown(deferredService.dispose);

        deferredService.startPeriodicChecks();
        expect(fetchCalls, 0);
        expect(deferredService.hasPendingDeferredCheck, isTrue);

        locked = false;
        deferredService.onWalletUnlocked();
        await Future<void>.delayed(Duration.zero);

        expect(fetchCalls, 2);
        expect(deferredService.hasPendingDeferredCheck, isFalse);
      },
    );
  });
}
