import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:mocktail/mocktail.dart';
import 'package:reown_core/crypto/i_crypto.dart';
import 'package:reown_core/heartbit/i_heartbeat.dart';
import 'package:reown_core/pairing/i_expirer.dart';
import 'package:reown_core/pairing/i_pairing.dart';
import 'package:reown_core/relay_client/i_relay_client.dart';
import 'package:reown_core/store/i_generic_store.dart';
import 'package:reown_core/store/i_store.dart';
import 'package:reown_core/verify/i_verify.dart';
import 'package:reown_walletkit/reown_walletkit.dart';
import 'package:zenon_syrius_wallet_flutter/services/desktop_signing_wallet_kit.dart';
import 'package:zenon_syrius_wallet_flutter/services/sticky_fallback_secure_store.dart';

class _MockCore extends Mock implements IReownCore {}

class _MockStore extends Mock implements IStore<Map<String, dynamic>> {}

class _MockRelayClient extends Mock implements IRelayClient {}

class _MockCrypto extends Mock implements ICrypto {}

class _MockExpirer extends Mock implements IExpirer {}

class _MockHeartBeat extends Mock implements IHeartBeat {}

class _MockVerify extends Mock implements IVerify {}

class _MockPairing extends Mock implements IPairing {}

class _MockProposalStore extends Mock implements IGenericStore<ProposalData> {}

class _MockSessionStore extends Mock implements ISessions {}

class _MockPendingRequestStore extends Mock
    implements IGenericStore<SessionRequest> {}

class _MockAuthRequestStore extends Mock
    implements IGenericStore<PendingSessionAuthRequest> {}

class _MockAuthKeyStore extends Mock implements IGenericStore<AuthPublicKey> {}

class _MockStringStore extends Mock implements IGenericStore<String> {}

void main() {
  setUpAll(() {
    registerFallbackValue(const SubscribeOptions(topic: 'fallback'));
    registerFallbackValue(ProtocolType.sign);
  });

  test(
    'desktop core guards every ReownSign internal event source and preserves '
    'the resolved encrypted expirer storage',
    () {
      final _MockStore coreStorage = _MockStore();
      final ReownCore core = createDesktopReownCore(
        projectId: 'test-project',
        coreStorage: coreStorage,
      );

      expect(core.expirer.onExpire, isA<GuardedEvent<ExpirationEvent>>());
      expect(core.expirer.onExpire, same(core.expirer.onExpire));
      expect(core.expirer.storage, same(coreStorage));
      expect(
        core.relayClient.onRelayClientConnect,
        isA<GuardedEvent<EventArgs>>(),
      );
      expect(
        core.relayClient.onRelayClientConnect,
        same(core.relayClient.onRelayClientConnect),
      );
      expect(core.heartbeat.onPulse, isA<GuardedEvent<EventArgs>>());
      expect(core.heartbeat.onPulse, same(core.heartbeat.onPulse));
      expect(core.heartbeat.interval, 5);
      expect(core.pairing.onPairingDelete, isA<GuardedEvent<PairingEvent>>());
      expect(core.pairing.onPairingDelete, same(core.pairing.onPairingDelete));
      expect(core.pairing.onPairingExpire, isA<GuardedEvent<PairingEvent>>());
      expect(core.pairing.onPairingExpire, same(core.pairing.onPairingExpire));
    },
  );

  test(
    'async ReownSign expiry, reconnect, and heartbeat listener failures stay '
    'out of the zone and produce redacted warnings',
    () async {
      final ReownCore desktopCore = createDesktopReownCore(
        projectId: 'test-project',
        memoryStore: true,
      );
      final Event<EventArgs> onRelayConnect =
          desktopCore.relayClient.onRelayClientConnect;
      final Event<ExpirationEvent> onExpire = desktopCore.expirer.onExpire;
      final Event<EventArgs> onPulse = desktopCore.heartbeat.onPulse;

      final List<Object> uncaughtErrors = <Object>[];
      final List<LogRecord> logs = <LogRecord>[];
      final Logger logger = Logger('WalletConnectService');
      final Level previousLevel = logger.level;
      final bool previousHierarchical = hierarchicalLoggingEnabled;
      hierarchicalLoggingEnabled = true;
      logger.level = Level.ALL;
      final StreamSubscription<LogRecord> logSub = logger.onRecord.listen(
        logs.add,
      );
      addTearDown(() async {
        await logSub.cancel();
        logger.level = previousLevel;
        hierarchicalLoggingEnabled = previousHierarchical;
      });

      final _MockCore core = _MockCore();
      final _MockRelayClient relay = _MockRelayClient();
      final _MockCrypto crypto = _MockCrypto();
      final _MockExpirer expirer = _MockExpirer();
      final _MockHeartBeat heartbeat = _MockHeartBeat();
      final _MockVerify mockVerify = _MockVerify();
      final _MockPairing pairing = _MockPairing();
      final _MockProposalStore proposals = _MockProposalStore();
      final _MockSessionStore sessions = _MockSessionStore();
      final _MockPendingRequestStore pendingRequests =
          _MockPendingRequestStore();
      final _MockAuthRequestStore authRequests = _MockAuthRequestStore();
      final _MockAuthKeyStore authKeys = _MockAuthKeyStore();
      final _MockStringStore pairingTopics = _MockStringStore();

      const String topic = 'session-listener-guard';
      final SessionData session = SessionData(
        topic: topic,
        pairingTopic: 'pairing-listener-guard',
        relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
        expiry: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
        acknowledged: true,
        controller: 'self-public-key',
        namespaces: const <String, Namespace>{},
        self: const ConnectionMetadata(
          publicKey: 'self-public-key',
          metadata: PairingMetadata(
            name: 'Wallet',
            description: 'Test',
            url: 'https://example.invalid',
          ),
        ),
        peer: const ConnectionMetadata(
          publicKey: 'peer-public-key',
          metadata: PairingMetadata(
            name: 'dApp',
            description: 'Test',
            url: 'https://example.invalid',
          ),
        ),
      );
      final Map<String, SessionData> storedSessions = <String, SessionData>{
        topic: session,
      };
      bool relayConnected = false;

      when(() => core.logger).thenReturn(desktopCore.logger);
      when(() => core.relayClient).thenReturn(relay);
      when(() => core.crypto).thenReturn(crypto);
      when(() => core.expirer).thenReturn(expirer);
      when(() => core.heartbeat).thenReturn(heartbeat);
      when(() => core.verify).thenReturn(mockVerify);
      when(() => core.pairing).thenReturn(pairing);
      when(
        () => pairing.onPairingDelete,
      ).thenReturn(desktopCore.pairing.onPairingDelete);
      when(
        () => pairing.onPairingExpire,
      ).thenReturn(desktopCore.pairing.onPairingExpire);

      when(() => relay.isConnected).thenAnswer((_) => relayConnected);
      when(() => relay.onRelayClientConnect).thenReturn(onRelayConnect);
      when(() => expirer.onExpire).thenReturn(onExpire);
      when(() => heartbeat.onPulse).thenReturn(onPulse);
      when(mockVerify.init).thenAnswer((_) async {});
      when(pairing.init).thenAnswer((_) async {});
      when(
        () => pairing.register(
          method: any(named: 'method'),
          function: any(named: 'function'),
          type: any(named: 'type'),
        ),
      ).thenReturn(null);

      when(proposals.init).thenAnswer((_) async {});
      when(proposals.getAll).thenReturn(<ProposalData>[]);
      when(sessions.init).thenAnswer((_) async {});
      when(sessions.getAll).thenAnswer((_) => storedSessions.values.toList());
      when(() => sessions.has(any())).thenAnswer(
        (Invocation i) => storedSessions.containsKey(i.positionalArguments[0]),
      );
      when(
        () => sessions.get(any()),
      ).thenAnswer((Invocation i) => storedSessions[i.positionalArguments[0]]);
      when(() => sessions.delete(any())).thenAnswer((Invocation i) async {
        storedSessions.remove(i.positionalArguments[0] as String);
      });
      when(pendingRequests.init).thenAnswer((_) async {});
      when(authRequests.init).thenAnswer((_) async {});
      when(authKeys.init).thenAnswer((_) async {});
      when(pairingTopics.init).thenAnswer((_) async {});
      when(() => crypto.deleteKeyPair(any())).thenAnswer((_) async {});
      when(() => crypto.deleteSymKey(any())).thenAnswer((_) async {});

      when(() => relay.unsubscribe(topic: topic)).thenAnswer(
        (_) => Future<void>.error(
          StateError('expiry failed symKey=secret-expiry-listener'),
        ),
      );
      when(() => expirer.checkAndExpire(topic)).thenAnswer(
        (_) => Future<bool>.error(
          StateError('pulse failed symKey=secret-pulse-listener'),
        ),
      );
      when(() => relay.subscribe(options: any(named: 'options'))).thenAnswer(
        (_) => Future<String>.error(
          StateError('reconnect failed symKey=secret-reconnect-listener'),
        ),
      );

      final SafeDisconnectReownSign sign = SafeDisconnectReownSign(
        core: core,
        metadata: const PairingMetadata(
          name: 'Wallet',
          description: 'Test',
          url: 'https://example.invalid',
        ),
        proposals: proposals,
        sessions: sessions,
        pendingRequests: pendingRequests,
        sessionAuthRequests: authRequests,
        authKeys: authKeys,
        pairingTopics: pairingTopics,
      );
      await sign.init();

      final Completer<void> bodyDone = Completer<void>();
      runZonedGuarded<void>(
        () {
          unawaited(() async {
            try {
              onExpire.broadcast(ExpirationEvent(target: topic, expiry: 1));
              relayConnected = true;
              onRelayConnect.broadcast();
              onPulse.broadcast();
              await Future<void>.delayed(const Duration(milliseconds: 30));
              bodyDone.complete();
            } on Object catch (error, stackTrace) {
              bodyDone.completeError(error, stackTrace);
            }
          }());
        },
        (Object error, StackTrace _) {
          uncaughtErrors.add(error);
        },
      );
      await bodyDone.future.timeout(const Duration(seconds: 1));

      verify(() => relay.unsubscribe(topic: topic)).called(1);
      verify(() => relay.subscribe(options: any(named: 'options'))).called(1);
      verify(() => expirer.checkAndExpire(topic)).called(1);
      expect(storedSessions, contains(topic));

      expect(
        uncaughtErrors,
        isEmpty,
        reason: uncaughtErrors.map((Object e) => e.runtimeType).toString(),
      );

      for (final String eventName in <String>[
        'onExpire',
        'onRelayClientConnect',
        'onPulse',
      ]) {
        final List<LogRecord> eventLogs = logs
            .where(
              (LogRecord record) =>
                  record.message.contains('async $eventName listener error'),
            )
            .toList();
        expect(eventLogs, hasLength(1), reason: eventName);
        expect(eventLogs.single.level, Level.WARNING, reason: eventName);
        expect(eventLogs.single.message, contains('StateError'));
      }
      for (final LogRecord record in logs) {
        final String rendered =
            '${record.message} ${record.error} ${record.stackTrace}';
        expect(rendered, isNot(contains('symKey=')));
        expect(rendered, isNot(contains('secret-expiry-listener')));
        expect(rendered, isNot(contains('secret-pulse-listener')));
        expect(rendered, isNot(contains('secret-reconnect-listener')));
      }
    },
  );
}
