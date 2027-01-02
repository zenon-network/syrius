import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:reown_core/crypto/i_crypto.dart';
import 'package:reown_core/events/models/basic_event.dart';
import 'package:reown_core/relay_client/websocket/i_http_client.dart';
import 'package:reown_core/reown_core.dart';
import 'package:reown_core/store/i_store.dart';
import 'package:reown_core/store/shared_prefs_store.dart';
import 'package:zenon_syrius_wallet_flutter/services/disabled_reown_events.dart';
import 'package:zenon_syrius_wallet_flutter/services/sticky_fallback_secure_store.dart';

class _MockHttpClient extends Mock implements IHttpClient {}

class _MockStore extends Mock implements IStore<Map<String, dynamic>> {}

const String _savedReport = '{"eventId":1,"bundleId":"test","props":{}}';

BasicCoreEvent _event() => BasicCoreEvent(
  event: 'ERROR',
  properties: const CoreEventProperties(topic: 'topic', method: 'method'),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _MockHttpClient httpClient;

  setUp(() => httpClient = _MockHttpClient());

  for (final bool hasCoreStorage in <bool>[false, true]) {
    test('createDesktopReownCore deletes saved reports and never sends any '
        '(coreStorage: $hasCoreStorage)', () async {
      final ReownCore core = createDesktopReownCore(
        projectId: 'test-project',
        memoryStore: true,
        httpClient: httpClient,
        coreStorage: hasCoreStorage
            ? SharedPrefsStores(memoryStore: true)
            : null,
      );
      await core.storage.init();
      await core.storage.set(
        DisabledReownEvents.storedEventsKey,
        <String, dynamic>{
          DisabledReownEvents.storedEventsKey: <String>[_savedReport],
        },
      );

      expect(core.events, isA<DisabledReownEvents>());
      await core.events.init();
      expect(core.storage.has(DisabledReownEvents.storedEventsKey), isFalse);

      core.events.setQueryParams(<String, String>{'projectId': 'test'});
      await core.events.recordEvent(_event());
      await core.events.sendEvent(_event());
      await core.events.sendEventBatch(<BasicCoreEvent>[_event()]);
      await core.events.sendStoredEvents();

      expect(core.storage.has(DisabledReownEvents.storedEventsKey), isFalse);
      verifyZeroInteractions(httpClient);
    });
  }

  test(
    'the key it clears is the one the library saves reports under',
    () async {
      PackageInfo.setMockInitialValues(
      appName: 'test',
      packageName: 'test.package',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    final ReownCore core = ReownCore(
        projectId: 'test-project',
        memoryStore: true,
        httpClient: httpClient,
      );
      await core.storage.init();
      core.crypto = _FakeCrypto();
      await core.events.init();
      await core.events.recordEvent(_event());

      expect(core.storage.has(DisabledReownEvents.storedEventsKey), isTrue);
    },
  );

  test('init still completes when a saved report cannot be deleted', () async {
    final _MockStore store = _MockStore();
    when(() => store.has(any())).thenReturn(true);
    when(() => store.delete(any())).thenThrow(StateError('disk full'));

    await DisabledReownEvents(storage: store).init();

    verify(() => store.delete(DisabledReownEvents.storedEventsKey)).called(1);
  });
}

class _FakeCrypto extends Fake implements ICrypto {
  @override
  Future<String> getClientId() async => 'client-id';
}
