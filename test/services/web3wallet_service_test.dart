import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:mocktail/mocktail.dart';
import 'package:reown_core/crypto/i_crypto.dart';
import 'package:reown_core/events/i_events.dart';
import 'package:reown_core/heartbit/i_heartbeat.dart';
import 'package:reown_core/pairing/i_expirer.dart';
import 'package:reown_core/pairing/i_json_rpc_history.dart';
import 'package:reown_core/pairing/i_pairing.dart';
import 'package:reown_core/relay_client/i_message_tracker.dart';
import 'package:reown_core/relay_client/i_relay_client.dart';
import 'package:reown_core/store/generic_store.dart';
import 'package:reown_core/store/i_generic_store.dart';
import 'package:reown_core/store/i_store.dart';
import 'package:reown_core/store/shared_prefs_store.dart';
import 'package:reown_walletkit/reown_walletkit.dart' hide Address;
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/model/database/wallet_notification.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/notifications/notifications.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/wallet_connect_metadata_utils.dart';
import 'package:zenon_syrius_wallet_flutter/services/desktop_signing_wallet_kit.dart';
import 'package:zenon_syrius_wallet_flutter/services/encrypted_wallet_connect_store.dart';
import 'package:zenon_syrius_wallet_flutter/services/i_web3wallet_service.dart';
import 'package:zenon_syrius_wallet_flutter/services/nom_service.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/services/sticky_fallback_secure_store.dart';
import 'package:zenon_syrius_wallet_flutter/services/web3wallet_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/init_utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _MockWalletKit extends Mock implements ReownWalletKit {}

class _MockCore extends Mock implements IReownCore {}

class _MockRelayClient extends Mock implements IRelayClient {}

class _MockPairing extends Mock implements IPairing {}

class _MockPairingStore extends Mock implements IPairingStore {}

class _MockSessionStore extends Mock implements ISessions {}

class _MockCoreStorage extends Mock implements IStore<Map<String, dynamic>> {}

class _MockCrypto extends Mock implements ICrypto {}

class _MockKeyChainStore extends Mock implements IGenericStore<String> {}

class _MockExpirer extends Mock implements IExpirer {}

class _MockJsonRpcHistory extends Mock implements IJsonRpcHistory {}

class _MockReceiverKeyStore extends Mock
    implements IGenericStore<ReceiverPublicKey> {}

class _MockHeartBeat extends Mock implements IHeartBeat {}

class _MockEvents extends Mock implements IEvents {}

class _MockMessageTracker extends Mock implements IMessageTracker {}

class _FakeNoMService extends Mock implements NoMService {}

class _MockNotificationsBloc extends Mock implements NotificationsBloc {}

class _TestConfirmingRelayClient extends ConfirmingRelayClient {
  _TestConfirmingRelayClient({
    required super.core,
    required super.messageTracker,
    required super.topicMap,
    required this.onSendUnsubscribeRpc,
  });

  bool connected = true;
  final Future<dynamic> Function({
    required String method,
    required Map<String, dynamic> parameters,
    required int id,
  })
  onSendUnsubscribeRpc;

  @override
  bool get isConnected => connected;

  @override
  Future<void> init() async {
    await messageTracker.init();
    await topicMap.init();
    await super.init();
  }

  @override
  Future<void> connect({String? relayUrl}) async {}

  @override
  Future<void> disconnect() async {
    connected = false;
  }

  @override
  Future<dynamic> sendUnsubscribeRpc({
    required String method,
    required Map<String, dynamic> parameters,
    required int id,
  }) {
    return onSendUnsubscribeRpc(method: method, parameters: parameters, id: id);
  }
}

SessionData _buildSession({
  required String topic,
  String chainId = 'zenon:1',
  String selfPublicKey = 'self-key',
  String? pairingTopic,
}) {
  return SessionData(
    topic: topic,
    pairingTopic: pairingTopic ?? 'pairing-$topic',
    relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
    expiry: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
    acknowledged: true,
    controller: 'controller-key',
    namespaces: <String, Namespace>{
      'zenon': Namespace(
        chains: <String>[chainId],
        accounts: <String>['$chainId:z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7'],
        methods: const <String>['znn_info', 'znn_sign', 'znn_send'],
        events: const <String>['chainIdChange', 'addressChange'],
      ),
    },
    self: ConnectionMetadata(
      publicKey: selfPublicKey,
      metadata: const PairingMetadata(
        name: 's y r i u s',
        description: 'Zenon wallet',
        url: 'https://zenon.network',
      ),
    ),
    peer: const ConnectionMetadata(
      publicKey: 'peer-key',
      metadata: PairingMetadata(
        name: 'Test dApp',
        description: 'dApp',
        url: 'https://example.invalid',
      ),
    ),
  );
}

void main() {
  setUpAll(() {
    registerFallbackValue(const JsonRpcResponse<dynamic>(id: 0));
    registerFallbackValue(const ReownSignError(code: 0, message: ''));
    registerFallbackValue(const SessionEventParams(name: '', data: null));
    registerFallbackValue(const PublishOptions(ttl: 0, tag: 0));
    registerFallbackValue(const SubscribeOptions(topic: ''));
    registerFallbackValue(Uri());
  });

  group('Web3WalletService', () {
    late _MockWalletKit walletKit;
    late _MockCore core;
    late _MockRelayClient relayClient;
    late _MockPairing pairing;
    late _MockPairingStore pairingStore;
    late _MockSessionStore sessionStore;
    late _MockCoreStorage coreStorage;
    late _MockCrypto crypto;
    late _MockKeyChainStore keyChainStore;
    late _MockExpirer expirer;
    late _FakeNoMService nomService;
    late Event<SessionRequestEvent> onSessionRequest;
    late Event<SessionProposalEvent> onSessionProposal;
    late Event<SessionConnect> onSessionConnect;
    late Event<SessionProposalErrorEvent> onSessionProposalError;
    late Event<SessionDelete> onSessionDelete;
    late Event<StoreSyncEvent> onPairingsSync;
    late Event<StoreSyncEvent> onSessionsSync;
    late Event<EventArgs> onRelayConnect;
    late Event<EventArgs> onRelayDisconnect;
    late Event<ErrorEvent> onRelayError;
    late Event<PairingEvent> onPairingCreate;
    late Event<PairingActivateEvent> onPairingActivate;
    late Event<PairingEvent> onPairingPing;
    late Event<PairingInvalidEvent> onPairingInvalid;
    late Event<PairingEvent> onPairingDelete;
    late Map<String, SessionData> activeSessions;
    late Map<String, SessionRequest> pendingRequests;
    late Map<String, String> previousAddressMap;
    late int previousChainId;

    Web3WalletService buildService() => Web3WalletService(
      walletKit: walletKit,
      chainResolver: (String _) => nomService,
    );

    setUp(() {
      previousAddressMap = Map<String, String>.from(kAddressLabelMap);
      previousChainId = getChainIdentifier();
      setChainIdentifier();
      kAddressLabelMap = <String, String>{
        'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7': 'Address 1',
      };

      walletKit = _MockWalletKit();
      core = _MockCore();
      relayClient = _MockRelayClient();
      pairing = _MockPairing();
      pairingStore = _MockPairingStore();
      sessionStore = _MockSessionStore();
      coreStorage = _MockCoreStorage();
      crypto = _MockCrypto();
      keyChainStore = _MockKeyChainStore();
      expirer = _MockExpirer();
      nomService = _FakeNoMService();

      onSessionRequest = Event<SessionRequestEvent>();
      onSessionProposal = Event<SessionProposalEvent>();
      onSessionConnect = Event<SessionConnect>();
      onSessionProposalError = Event<SessionProposalErrorEvent>();
      onSessionDelete = Event<SessionDelete>();
      onPairingsSync = Event<StoreSyncEvent>();
      onSessionsSync = Event<StoreSyncEvent>();
      onRelayConnect = Event<EventArgs>();
      onRelayDisconnect = Event<EventArgs>();
      onRelayError = Event<ErrorEvent>();
      onPairingCreate = Event<PairingEvent>();
      onPairingActivate = Event<PairingActivateEvent>();
      onPairingPing = Event<PairingEvent>();
      onPairingInvalid = Event<PairingInvalidEvent>();
      onPairingDelete = Event<PairingEvent>();

      activeSessions = <String, SessionData>{};
      pendingRequests = <String, SessionRequest>{};

      when(() => walletKit.core).thenReturn(core);
      when(() => core.relayClient).thenReturn(relayClient);
      when(() => core.pairing).thenReturn(pairing);
      when(() => core.storage).thenReturn(coreStorage);
      when(() => core.crypto).thenReturn(crypto);
      when(() => core.expirer).thenReturn(expirer);
      when(() => coreStorage.init()).thenAnswer((_) async {});
      when(() => coreStorage.has(any())).thenReturn(false);
      when(() => coreStorage.get(any())).thenReturn(null);
      when(() => coreStorage.set(any(), any())).thenAnswer((_) async {});
      when(() => coreStorage.delete(any())).thenAnswer((_) async {});
      when(() => crypto.keyChain).thenReturn(keyChainStore);
      when(() => crypto.deleteKeyPair(any())).thenAnswer((_) async {});
      when(() => crypto.deleteSymKey(any())).thenAnswer((_) async {});
      when(keyChainStore.persist).thenAnswer((_) async {});
      when(() => expirer.delete(any())).thenAnswer((_) async {});
      when(expirer.persist).thenAnswer((_) async {});
      when(() => relayClient.isConnected).thenReturn(false);
      when(
        () => relayClient.unsubscribe(topic: any(named: 'topic')),
      ).thenAnswer((_) async {});
      when(() => relayClient.disconnect()).thenAnswer((_) async {});
      when(() => relayClient.connect()).thenAnswer((_) async {});
      when(() => pairingStore.delete(any())).thenAnswer((_) async {});
      when(() => pairingStore.persist()).thenAnswer((_) async {});
      when(() => sessionStore.delete(any())).thenAnswer((_) async {});
      when(() => sessionStore.persist()).thenAnswer((_) async {});
      when(() => walletKit.pairings).thenReturn(pairingStore);
      when(() => walletKit.sessions).thenReturn(sessionStore);

      when(() => relayClient.onRelayClientConnect).thenReturn(onRelayConnect);
      when(
        () => relayClient.onRelayClientDisconnect,
      ).thenReturn(onRelayDisconnect);
      when(() => relayClient.onRelayClientError).thenReturn(onRelayError);

      when(() => pairing.onPairingCreate).thenReturn(onPairingCreate);
      when(() => pairing.onPairingActivate).thenReturn(onPairingActivate);
      when(() => pairing.onPairingPing).thenReturn(onPairingPing);
      when(() => pairing.onPairingInvalid).thenReturn(onPairingInvalid);
      when(() => pairing.onPairingDelete).thenReturn(onPairingDelete);

      when(() => pairingStore.onSync).thenReturn(onPairingsSync);
      when(() => sessionStore.onSync).thenReturn(onSessionsSync);
      when(() => pairingStore.getAll()).thenReturn(<PairingInfo>[]);
      when(
        () => sessionStore.getAll(),
      ).thenAnswer((_) => activeSessions.values.toList());

      when(() => walletKit.onSessionProposal).thenReturn(onSessionProposal);
      when(() => walletKit.onSessionConnect).thenReturn(onSessionConnect);
      when(() => walletKit.onSessionRequest).thenReturn(onSessionRequest);
      when(
        () => walletKit.onSessionProposalError,
      ).thenReturn(onSessionProposalError);
      when(() => walletKit.onSessionDelete).thenReturn(onSessionDelete);

      when(() => walletKit.init()).thenAnswer((_) async {});
      when(
        () => walletKit.getPendingSessionProposals(),
      ).thenReturn(<String, ProposalData>{});
      when(
        () => walletKit.getSessionsForPairing(
          pairingTopic: any(named: 'pairingTopic'),
        ),
      ).thenReturn(<String, SessionData>{});
      when(
        () => walletKit.disconnectSession(
          topic: any(named: 'topic'),
          reason: any(named: 'reason'),
        ),
      ).thenAnswer((_) async {});
      when(
        () => walletKit.rejectSession(
          id: any(named: 'id'),
          reason: any(named: 'reason'),
        ),
      ).thenAnswer((_) async {});
      when(
        () => pairing.disconnect(topic: any(named: 'topic')),
      ).thenAnswer((_) async {});
      when(
        () => walletKit.getActiveSessions(),
      ).thenAnswer((_) => Map<String, SessionData>.from(activeSessions));
      when(
        () => walletKit.getPendingSessionRequests(),
      ).thenAnswer((_) => Map<String, SessionRequest>.from(pendingRequests));
      when(
        () => walletKit.respondSessionRequest(
          topic: any(named: 'topic'),
          response: any(named: 'response'),
        ),
      ).thenAnswer((_) async {});
      when(
        () => walletKit.emitSessionEvent(
          topic: any(named: 'topic'),
          chainId: any(named: 'chainId'),
          event: any(named: 'event'),
        ),
      ).thenAnswer((_) async {});
    });

    tearDown(() {
      kAddressLabelMap = previousAddressMap;
      setChainIdentifier(chainIdentifier: previousChainId);
    });

    group('unsupportedRequiredNamespaceReason', () {
      test('accepts conforming Zenon required namespaces', () {
        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);

        expect(
          service.unsupportedRequiredNamespaceReason(
            <String, RequiredNamespace>{
              'zenon': const RequiredNamespace(
                chains: <String>['zenon:1'],
                methods: <String>['znn_info', 'znn_sign', 'znn_send'],
                events: <String>['addressChange', 'chainIdChange'],
              ),
            },
          ),
          isNull,
        );
      });

      test('rejects unsupported namespaces, chains, methods, and events', () {
        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);

        expect(
          service.unsupportedRequiredNamespaceReason(
            <String, RequiredNamespace>{
              'eip155': const RequiredNamespace(
                chains: <String>['eip155:1'],
                methods: <String>['eth_sendTransaction'],
                events: <String>[],
              ),
            },
          ),
          contains('Unsupported namespace'),
        );

        expect(
          service.unsupportedRequiredNamespaceReason(
            <String, RequiredNamespace>{
              'zenon': const RequiredNamespace(
                chains: <String>['zenon:3'],
                methods: <String>['znn_info'],
                events: <String>[],
              ),
            },
          ),
          contains('Unsupported chain(s)'),
        );

        expect(
          service.unsupportedRequiredNamespaceReason(
            <String, RequiredNamespace>{
              'zenon': const RequiredNamespace(
                chains: <String>['zenon:1'],
                methods: <String>['znn_unknown'],
                events: <String>[],
              ),
            },
          ),
          contains('Unsupported method(s)'),
        );

        expect(
          service.unsupportedRequiredNamespaceReason(
            <String, RequiredNamespace>{
              'zenon': const RequiredNamespace(
                chains: <String>['zenon:1'],
                methods: <String>['znn_info'],
                events: <String>['unknownEvent'],
              ),
            },
          ),
          contains('Unsupported event(s)'),
        );
      });
    });

    test('waits for in-flight init before handling live session request and '
        'deduplicates against startup pending backlog', () async {
      final SessionData session = _buildSession(topic: 'session-1');
      activeSessions['session-1'] = session;
      pendingRequests['77'] = const SessionRequest(
        id: 77,
        topic: 'session-1',
        method: 'znn_sign',
        chainId: 'zenon:1',
        params: 'hello',
        verifyContext: VerifyContext(
          origin: 'https://example.invalid',
          validation: Validation.VALID,
          verifyUrl: '',
        ),
      );

      final Completer<void> initGate = Completer<void>();
      when(() => walletKit.init()).thenAnswer((_) => initGate.future);
      when(
        () => nomService.handleZnnSign(
          'session-1',
          'hello',
          requestId: 77,
          verifyContext: any(named: 'verifyContext'),
        ),
      ).thenAnswer((_) async => 'signed-hex');

      final Web3WalletService service = buildService();
      addTearDown(service.onDispose);
      service.create();

      final Future<void> initFuture = service.init();

      // Deliver the live event while init() is still in progress.
      onSessionRequest.broadcast(
        SessionRequestEvent(
          77,
          'session-1',
          'znn_sign',
          'zenon:1',
          'hello',
          TransportType.relay,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      verifyNever(
        () => walletKit.respondSessionRequest(
          topic: any(named: 'topic'),
          response: any(named: 'response'),
        ),
      );

      // Complete init(): both the waiting live listener and the startup
      // backlog drain see request 77, but it must only dispatch/respond once.
      initGate.complete();
      await initFuture;
      await Future<void>.delayed(Duration.zero);

      verify(
        () => nomService.handleZnnSign(
          'session-1',
          'hello',
          requestId: 77,
          verifyContext: any(named: 'verifyContext'),
        ),
      ).called(1);
      final List<dynamic> captured = verify(
        () => walletKit.respondSessionRequest(
          topic: 'session-1',
          response: captureAny(named: 'response'),
        ),
      ).captured;
      expect(captured, hasLength(1));
      final JsonRpcResponse<dynamic> response =
          captured.single as JsonRpcResponse<dynamic>;
      expect(response.id, 77);
      expect(response.result, 'signed-hex');
    });

    test('skips stale session requests without an active session', () async {
      final Web3WalletService service = buildService();
      addTearDown(service.onDispose);
      service.create();
      await service.init();

      onSessionRequest.broadcast(
        SessionRequestEvent(
          88,
          'gone-topic',
          'znn_info',
          'zenon:1',
          null,
          TransportType.relay,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      verifyNever(
        () => nomService.handleZnnInfo(
          any(),
          any(),
          requestId: any(named: 'requestId'),
        ),
      );
      verifyNever(
        () => walletKit.respondSessionRequest(
          topic: any(named: 'topic'),
          response: any(named: 'response'),
        ),
      );
    });

    test(
      'propagates ReownCoreError code/message via respondSessionRequest',
      () async {
        activeSessions['session-1'] = _buildSession(topic: 'session-1');
        when(
          () => nomService.handleZnnInfo(
            'session-1',
            null,
            requestId: 91,
            verifyContext: any(named: 'verifyContext'),
          ),
        ).thenAnswer(
          (_) => Future<dynamic>.error(
            const ReownCoreError(code: 9000, message: 'Wallet is locked'),
          ),
        );

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();

        onSessionRequest.broadcast(
          SessionRequestEvent(
            91,
            'session-1',
            'znn_info',
            'zenon:1',
            null,
            TransportType.relay,
          ),
        );
        await Future<void>.delayed(Duration.zero);

        final JsonRpcResponse<dynamic> response =
            verify(
                  () => walletKit.respondSessionRequest(
                    topic: 'session-1',
                    response: captureAny(named: 'response'),
                  ),
                ).captured.single
                as JsonRpcResponse<dynamic>;
        expect(response.id, 91);
        expect(response.error?.code, 9000);
        expect(response.error?.message, 'Wallet is locked');
      },
    );

    test('absorbs already-responded error without sending duplicate error '
        'response', () async {
      activeSessions['session-1'] = _buildSession(topic: 'session-1');
      when(
        () => nomService.handleZnnInfo(
          'session-1',
          null,
          requestId: 92,
          verifyContext: any(named: 'verifyContext'),
        ),
      ).thenAnswer((_) async => <String, dynamic>{'address': 'z1...'});
      when(
        () => walletKit.respondSessionRequest(
          topic: 'session-1',
          response: any(named: 'response'),
        ),
      ).thenThrow(Exception("Proposal id doesn't exist"));

      final Web3WalletService service = buildService();
      addTearDown(service.onDispose);
      service.create();
      await service.init();

      onSessionRequest.broadcast(
        SessionRequestEvent(
          92,
          'session-1',
          'znn_info',
          'zenon:1',
          null,
          TransportType.relay,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      verify(
        () => walletKit.respondSessionRequest(
          topic: 'session-1',
          response: any(named: 'response'),
        ),
      ).called(1);
    });

    test(
      'deactivatePairing and disconnectSession throw StateError before create '
      'and deactivatePairing rethrows ReownCoreError',
      () async {
        final Web3WalletService uncreated = Web3WalletService();
        addTearDown(uncreated.onDispose);
        await expectLater(
          uncreated.deactivatePairing(topic: 't1'),
          throwsStateError,
        );
        await expectLater(
          uncreated.disconnectSession(topic: 's1'),
          throwsStateError,
        );

        when(() => pairing.disconnect(topic: 'bad-topic')).thenAnswer(
          (_) => Future<void>.error(
            const ReownCoreError(code: 1001, message: 'No matching pairing'),
          ),
        );

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();

        await expectLater(
          service.deactivatePairing(topic: 'bad-topic'),
          throwsA(
            isA<ReownCoreError>().having(
              (ReownCoreError e) => e.code,
              'code',
              1001,
            ),
          ),
        );
      },
    );

    test(
      'emits address/chain events per session using each session chainId and '
      'isolates per-session failures',
      () async {
        activeSessions['session-mainnet'] = _buildSession(
          topic: 'session-mainnet',
        );
        activeSessions['session-testnet'] = _buildSession(
          topic: 'session-testnet',
          chainId: 'zenon:3',
        );

        when(
          () => walletKit.emitSessionEvent(
            topic: 'session-mainnet',
            chainId: 'zenon:1',
            event: any(named: 'event'),
          ),
        ).thenThrow(StateError('transient relay error'));

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();

        await service.emitAddressChangeEvent(
          'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7',
        );

        verify(
          () => walletKit.emitSessionEvent(
            topic: 'session-mainnet',
            chainId: 'zenon:1',
            event: any(named: 'event'),
          ),
        ).called(1);
        verify(
          () => walletKit.emitSessionEvent(
            topic: 'session-testnet',
            chainId: 'zenon:3',
            event: any(named: 'event'),
          ),
        ).called(1);

        // Unauthorized addresses must NOT be broadcast to sessions that did
        // not approve them (F4).
        await service.emitAddressChangeEvent(
          'z1qzal6c5s9rjnnxd2z7dvdhjxpmmj4fmw56a0mz',
        );
        verifyNever(
          () => walletKit.emitSessionEvent(
            topic: any(named: 'topic'),
            chainId: any(named: 'chainId'),
            event: any(named: 'event'),
          ),
        );
      },
    );

    test('rejects proposals on unsupported custom active chain and disconnects '
        'stored sessions bound to unregistered chains on init', () async {
      setChainIdentifier(chainIdentifier: 42);
      final Web3WalletService service = buildService();
      addTearDown(service.onDispose);

      expect(
        service.unsupportedRequiredNamespaceReason(<String, RequiredNamespace>{
          'zenon': const RequiredNamespace(
            chains: <String>['zenon:42'],
            methods: <String>['znn_info'],
            events: <String>[],
          ),
        }),
        contains('Unsupported active chain zenon:42'),
      );
      expect(
        service.unsupportedRequiredNamespaceReason(
          const <String, RequiredNamespace>{},
        ),
        contains('Unsupported active chain zenon:42'),
      );

      setChainIdentifier();
      activeSessions['good'] = _buildSession(topic: 'good');
      activeSessions['bad'] = _buildSession(topic: 'bad', chainId: 'zenon:42');

      service.create();
      await service.init();

      verify(
        () => walletKit.disconnectSession(
          topic: 'bad',
          reason: any(named: 'reason'),
        ),
      ).called(1);
      verifyNever(
        () => walletKit.disconnectSession(
          topic: 'good',
          reason: any(named: 'reason'),
        ),
      );

      // If a session with an unsupported chain somehow remains active,
      // incoming requests return UNSUPPORTED_CHAINS JSON-RPC error cleanly.
      onSessionRequest.broadcast(
        SessionRequestEvent(
          404,
          'bad',
          'znn_info',
          'zenon:42',
          null,
          TransportType.relay,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      final JsonRpcResponse<dynamic> response =
          verify(
                () => walletKit.respondSessionRequest(
                  topic: 'bad',
                  response: captureAny(named: 'response'),
                ),
              ).captured.single
              as JsonRpcResponse<dynamic>;
      expect(response.id, 404);
      expect(
        response.error?.code,
        Errors.getSdkError(Errors.UNSUPPORTED_CHAINS).code,
      );
    });

    test('pair() preserves active reusable pairings and pairings with pending '
        'proposals while cleaning up inactive or expired orphans', () async {
      final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final PairingInfo reusableActive = PairingInfo(
        topic: 'active-reusable',
        expiry: now + 3600,
        relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
        active: true,
      );
      final PairingInfo pendingProposalPairing = PairingInfo(
        topic: 'pending-proposal',
        expiry: now + 3600,
        relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
        active: false,
      );
      final PairingInfo inactiveOrphan = PairingInfo(
        topic: 'inactive-orphan',
        expiry: now + 3600,
        relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
        active: false,
      );
      final PairingInfo expiredActive = PairingInfo(
        topic: 'expired-active',
        expiry: now - 60,
        relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
        active: true,
      );
      final PairingInfo newlyPaired = PairingInfo(
        topic: 'new-pairing',
        expiry: now + 3600,
        relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
        active: false,
      );

      when(() => pairingStore.getAll()).thenReturn(<PairingInfo>[
        reusableActive,
        pendingProposalPairing,
        inactiveOrphan,
        expiredActive,
      ]);
      when(() => walletKit.getPendingSessionProposals()).thenReturn(
        <String, ProposalData>{
          '10': ProposalData(
            id: 10,
            expiry: now + 300,
            relays: <Relay>[Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL)],
            proposer: const ConnectionMetadata(
              publicKey: 'peer',
              metadata: PairingMetadata(
                name: 'dApp',
                description: 'desc',
                url: 'https://example.invalid',
              ),
            ),
            requiredNamespaces: const <String, RequiredNamespace>{},
            optionalNamespaces: const <String, RequiredNamespace>{},
            pairingTopic: 'pending-proposal',
          ),
        },
      );
      final Uri uri = Uri.parse('wc:abcdef@2?relay-protocol=irn&symKey=123456');
      when(() => walletKit.pair(uri: uri)).thenAnswer((_) async => newlyPaired);

      final Web3WalletService service = buildService();
      addTearDown(service.onDispose);
      service.create();
      await service.init();

      await service.pair(uri);

      verifyNever(() => pairing.disconnect(topic: 'active-reusable'));
      verifyNever(() => pairing.disconnect(topic: 'pending-proposal'));
      verify(() => pairing.disconnect(topic: 'inactive-orphan')).called(1);
      verify(() => pairing.disconnect(topic: 'expired-active')).called(1);
    });

    test(
      'disconnectEverything called while init is pending completes without '
      'blocking and wipes persisted sessions and pairings once init finishes',
      () async {
        final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        activeSessions['persisted-s1'] = _buildSession(topic: 'persisted-s1');
        when(() => pairingStore.getAll()).thenReturn(<PairingInfo>[
          PairingInfo(
            topic: 'persisted-p1',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: true,
          ),
        ]);

        final Completer<void> initGate = Completer<void>();
        when(() => walletKit.init()).thenAnswer((_) => initGate.future);

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();

        final Future<void> initFuture = service.init();

        // Must complete promptly while init() is still blocked.
        await service.disconnectEverything().timeout(
          const Duration(seconds: 1),
        );

        verifyNever(
          () => walletKit.disconnectSession(
            topic: 'persisted-s1',
            reason: any(named: 'reason'),
          ),
        );

        initGate.complete();
        await initFuture;

        verify(
          () => walletKit.disconnectSession(
            topic: 'persisted-s1',
            reason: any(named: 'reason'),
          ),
        ).called(1);
        verify(() => pairing.disconnect(topic: 'persisted-p1')).called(1);
      },
    );

    test('retries pending requests on relay reconnect after error-response '
        'send failure', () async {
      activeSessions['session-1'] = _buildSession(topic: 'session-1');
      pendingRequests['301'] = const SessionRequest(
        id: 301,
        topic: 'session-1',
        method: 'znn_info',
        chainId: 'zenon:1',
        params: null,
        verifyContext: VerifyContext(
          origin: 'https://example.invalid',
          validation: Validation.VALID,
          verifyUrl: '',
        ),
      );
      when(
        () => nomService.handleZnnInfo(
          'session-1',
          null,
          requestId: 301,
          verifyContext: any(named: 'verifyContext'),
        ),
      ).thenAnswer(
        (_) => Future<dynamic>.error(
          const ReownCoreError(code: 9000, message: 'Wallet is locked'),
        ),
      );

      int respondAttempts = 0;
      when(
        () => walletKit.respondSessionRequest(
          topic: 'session-1',
          response: any(named: 'response'),
        ),
      ).thenAnswer((_) async {
        respondAttempts++;
        if (respondAttempts == 1) {
          throw StateError('relay disconnected');
        }
      });

      final Web3WalletService service = buildService();
      addTearDown(service.onDispose);
      service.create();
      await service.init();
      await Future<void>.delayed(Duration.zero);

      expect(respondAttempts, 1);

      // Relay reconnect triggers backlog retry, delivering ONLY the cached
      // error response without re-running handleZnnInfo.
      onRelayConnect.broadcast(EventArgs());
      await Future<void>.delayed(Duration.zero);

      expect(respondAttempts, 2);
      verify(
        () => nomService.handleZnnInfo(
          'session-1',
          null,
          requestId: 301,
          verifyContext: any(named: 'verifyContext'),
        ),
      ).called(1);
    });

    test(
      'retries cached znn_send success response on relay reconnect without '
      're-executing handleZnnSend or converting success into an error',
      () async {
        final AccountBlockTemplate sentBlock = AccountBlockTemplate.send(
          Address.parse('z1qzal6c5s9rjnnxd2z7dvdhjxpmmj4fmw56a0mz'),
          znnZts,
          BigInt.from(25),
        );
        activeSessions['session-1'] = _buildSession(topic: 'session-1');
        pendingRequests['405'] = const SessionRequest(
          id: 405,
          topic: 'session-1',
          method: 'znn_send',
          chainId: 'zenon:1',
          params: <String, dynamic>{},
          verifyContext: VerifyContext(
            origin: 'https://example.invalid',
            validation: Validation.VALID,
            verifyUrl: '',
          ),
        );
        when(
          () => nomService.handleZnnSend(
            'session-1',
            any(),
            requestId: 405,
            verifyContext: any(named: 'verifyContext'),
          ),
        ).thenAnswer((_) async => sentBlock);

        int respondAttempts = 0;
        final List<JsonRpcResponse<dynamic>> sentResponses =
            <JsonRpcResponse<dynamic>>[];
        when(
          () => walletKit.respondSessionRequest(
            topic: 'session-1',
            response: any(named: 'response'),
          ),
        ).thenAnswer((Invocation invocation) async {
          final JsonRpcResponse<dynamic> response =
              invocation.namedArguments[#response] as JsonRpcResponse<dynamic>;
          sentResponses.add(response);
          respondAttempts++;
          if (respondAttempts == 1) {
            throw StateError('No internet connection');
          }
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();
        await Future<void>.delayed(Duration.zero);

        // Initial delivery failed offline: must NOT have sent an error response
        // for a succeeded transfer.
        expect(respondAttempts, 1);
        expect(sentResponses.single.error, isNull);
        expect(sentResponses.single.result, sentBlock);

        // Relay reconnect resends the cached success response without
        // re-invoking handleZnnSend.
        onRelayConnect.broadcast(EventArgs());
        await Future<void>.delayed(Duration.zero);

        expect(respondAttempts, 2);
        expect(sentResponses.last.error, isNull);
        expect(sentResponses.last.result, sentBlock);
        verify(
          () => nomService.handleZnnSend(
            'session-1',
            any(),
            requestId: 405,
            verifyContext: any(named: 'verifyContext'),
          ),
        ).called(1);
      },
    );

    test(
      'logs WARNING with request id and block hash when side-effecting '
      'znn_send fails delivery with EXPIRED or stale session error',
      () async {
        final List<LogRecord> warnings = <LogRecord>[];
        final StreamSubscription<LogRecord> sub = Logger('WalletConnectService')
            .onRecord
            .listen((LogRecord record) {
              if (record.level >= Level.WARNING) {
                warnings.add(record);
              }
            });
        addTearDown(sub.cancel);

        final AccountBlockTemplate sentBlock = AccountBlockTemplate.send(
          Address.parse('z1qzal6c5s9rjnnxd2z7dvdhjxpmmj4fmw56a0mz'),
          znnZts,
          BigInt.from(15),
        );
        activeSessions['session-1'] = _buildSession(topic: 'session-1');
        when(
          () => nomService.handleZnnSend(
            'session-1',
            any(),
            requestId: 506,
            verifyContext: any(named: 'verifyContext'),
          ),
        ).thenAnswer((_) async => sentBlock);
        when(
          () => walletKit.respondSessionRequest(
            topic: 'session-1',
            response: any(named: 'response'),
          ),
        ).thenThrow(Exception('Request expired: pending request id: 506'));

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();

        onSessionRequest.broadcast(
          SessionRequestEvent(
            506,
            'session-1',
            'znn_send',
            'zenon:1',
            <String, dynamic>{},
            TransportType.relay,
          ),
        );
        await Future<void>.delayed(Duration.zero);

        expect(
          warnings.any(
            (LogRecord r) =>
                r.message.contains('id=506') &&
                r.message.contains('blockHash=${sentBlock.hash}'),
          ),
          isTrue,
        );
      },
    );

    test('logs WARNING with request id and block hash when a side-effecting '
        'znn_send expires before respondSessionRequest completes', () async {
      final List<LogRecord> warnings = <LogRecord>[];
      final StreamSubscription<LogRecord> sub = Logger('WalletConnectService')
          .onRecord
          .listen((LogRecord record) {
            if (record.level >= Level.WARNING) {
              warnings.add(record);
            }
          });
      addTearDown(sub.cancel);

      final AccountBlockTemplate sentBlock = AccountBlockTemplate.send(
        Address.parse('z1qzal6c5s9rjnnxd2z7dvdhjxpmmj4fmw56a0mz'),
        znnZts,
        BigInt.from(10),
      );
      activeSessions['session-1'] = _buildSession(topic: 'session-1');
      when(
        () => nomService.handleZnnSend(
          'session-1',
          any(),
          requestId: 505,
          verifyContext: any(named: 'verifyContext'),
        ),
      ).thenAnswer((_) async => sentBlock);
      when(
        () => walletKit.respondSessionRequest(
          topic: 'session-1',
          response: any(named: 'response'),
        ),
      ).thenThrow(Exception("No matching key. proposal id doesn't exist: 505"));

      final Web3WalletService service = buildService();
      addTearDown(service.onDispose);
      service.create();
      await service.init();

      onSessionRequest.broadcast(
        SessionRequestEvent(
          505,
          'session-1',
          'znn_send',
          'zenon:1',
          <String, dynamic>{},
          TransportType.relay,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(
        warnings.any(
          (LogRecord r) =>
              r.message.contains('id=505') &&
              r.message.contains('blockHash=${sentBlock.hash}'),
        ),
        isTrue,
      );
    });

    test('blocks session requests flagged as scam by VerifyContext before '
        'dispatching to NoMService', () async {
      activeSessions['session-1'] = _buildSession(topic: 'session-1');
      pendingRequests['606'] = const SessionRequest(
        id: 606,
        topic: 'session-1',
        method: 'znn_sign',
        chainId: 'zenon:1',
        params: 'hello',
        verifyContext: VerifyContext(
          origin: 'https://phishing.invalid',
          validation: Validation.SCAM,
          verifyUrl: 'https://verify.walletconnect.org',
          isScam: true,
        ),
      );

      final Web3WalletService service = buildService();
      addTearDown(service.onDispose);
      service.create();
      await service.init();
      await Future<void>.delayed(Duration.zero);

      verifyNever(
        () => nomService.handleZnnSign(
          any(),
          any(),
          requestId: any(named: 'requestId'),
          verifyContext: any(named: 'verifyContext'),
        ),
      );
      final JsonRpcResponse<dynamic> response =
          verify(
                () => walletKit.respondSessionRequest(
                  topic: 'session-1',
                  response: captureAny(named: 'response'),
                ),
              ).captured.single
              as JsonRpcResponse<dynamic>;
      expect(response.id, 606);
      expect(response.error?.message, contains('scam'));
    });

    group('VerifyContext classification helpers', () {
      test('classifies VALID, INVALID, UNKNOWN, null, and SCAM contexts', () {
        expect(
          describeWalletConnectVerifyContext(null).severity,
          WalletConnectVerifySeverity.unverified,
        );
        expect(
          describeWalletConnectVerifyContext(
            const VerifyContext(
              origin: 'https://app.zenon.org',
              validation: Validation.VALID,
              verifyUrl: '',
            ),
          ).severity,
          WalletConnectVerifySeverity.verified,
        );
        expect(
          describeWalletConnectVerifyContext(
            const VerifyContext(
              origin: 'https://spoof.invalid',
              validation: Validation.INVALID,
              verifyUrl: '',
            ),
          ).severity,
          WalletConnectVerifySeverity.invalid,
        );
        expect(
          isWalletConnectVerifyScam(
            const VerifyContext(
              origin: 'https://evil.invalid',
              validation: Validation.UNKNOWN,
              verifyUrl: '',
              isScam: true,
            ),
          ),
          isTrue,
        );
      });
    });

    test(
      'disconnectEverything persists reset marker across restart and deletes '
      'local session/pairing records verified on cold restore',
      () async {
        final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final Map<String, Map<String, dynamic>> persistedStorage =
            <String, Map<String, dynamic>>{};
        final Map<String, SessionData> persistedSessions =
            <String, SessionData>{
              'offline-s1': _buildSession(topic: 'offline-s1'),
            };
        final Map<String, PairingInfo> persistedPairings =
            <String, PairingInfo>{
              'offline-p1': PairingInfo(
                topic: 'offline-p1',
                expiry: now + 3600,
                relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
                active: true,
              ),
            };

        ({
          Web3WalletService service,
          _MockSessionStore sessionStore,
          _MockPairingStore pairingStore,
          _MockCrypto crypto,
          _MockExpirer expirer,
          _MockRelayClient relayClient,
        })
        createColdLaunch({required bool offline}) {
          final _MockWalletKit kit = _MockWalletKit();
          final _MockCore c = _MockCore();
          final _MockRelayClient rc = _MockRelayClient();
          final _MockPairing p = _MockPairing();
          final _MockPairingStore ps = _MockPairingStore();
          final _MockSessionStore ss = _MockSessionStore();
          final _MockCoreStorage cs = _MockCoreStorage();
          final _MockCrypto cr = _MockCrypto();
          final _MockKeyChainStore kc = _MockKeyChainStore();
          final _MockExpirer ex = _MockExpirer();

          when(() => kit.core).thenReturn(c);
          when(() => c.relayClient).thenReturn(rc);
          when(() => c.pairing).thenReturn(p);
          when(() => c.storage).thenReturn(cs);
          when(() => c.crypto).thenReturn(cr);
          when(() => c.expirer).thenReturn(ex);
          when(() => kit.pairings).thenReturn(ps);
          when(() => kit.sessions).thenReturn(ss);
          when(kit.init).thenAnswer((_) async {});
          when(
            kit.getActiveSessions,
          ).thenAnswer((_) => Map<String, SessionData>.from(persistedSessions));
          when(
            kit.getPendingSessionRequests,
          ).thenReturn(const <String, SessionRequest>{});
          when(
            kit.getPendingSessionProposals,
          ).thenReturn(const <String, ProposalData>{});
          when(
            () => kit.getSessionsForPairing(
              pairingTopic: any(named: 'pairingTopic'),
            ),
          ).thenReturn(const <String, SessionData>{});

          when(() => rc.onRelayClientConnect).thenReturn(Event<EventArgs>());
          when(() => rc.onRelayClientDisconnect).thenReturn(Event<EventArgs>());
          when(() => rc.onRelayClientError).thenReturn(Event<ErrorEvent>());
          when(() => p.onPairingCreate).thenReturn(Event<PairingEvent>());
          when(
            () => p.onPairingActivate,
          ).thenReturn(Event<PairingActivateEvent>());
          when(() => p.onPairingPing).thenReturn(Event<PairingEvent>());
          when(
            () => p.onPairingInvalid,
          ).thenReturn(Event<PairingInvalidEvent>());
          when(() => p.onPairingDelete).thenReturn(Event<PairingEvent>());
          when(() => ps.onSync).thenReturn(Event<StoreSyncEvent>());
          when(() => ss.onSync).thenReturn(Event<StoreSyncEvent>());
          when(
            () => kit.onSessionProposal,
          ).thenReturn(Event<SessionProposalEvent>());
          when(() => kit.onSessionConnect).thenReturn(Event<SessionConnect>());
          when(
            () => kit.onSessionRequest,
          ).thenReturn(Event<SessionRequestEvent>());
          when(
            () => kit.onSessionProposalError,
          ).thenReturn(Event<SessionProposalErrorEvent>());
          when(() => kit.onSessionDelete).thenReturn(Event<SessionDelete>());

          when(cs.init).thenAnswer((_) async {});
          when(() => cs.has(any())).thenAnswer(
            (Invocation i) =>
                persistedStorage.containsKey(i.positionalArguments[0]),
          );
          when(() => cs.get(any())).thenAnswer(
            (Invocation i) => persistedStorage[i.positionalArguments[0]],
          );
          when(() => cs.set(any(), any())).thenAnswer((Invocation i) async {
            persistedStorage[i.positionalArguments[0]
                as String] = Map<String, dynamic>.from(
              i.positionalArguments[1] as Map<String, dynamic>,
            );
          });
          when(() => cs.delete(any())).thenAnswer((Invocation i) async {
            persistedStorage.remove(i.positionalArguments[0] as String);
          });

          when(ss.getAll).thenAnswer((_) => persistedSessions.values.toList());
          when(() => ss.delete(any())).thenAnswer((Invocation i) async {
            persistedSessions.remove(i.positionalArguments[0] as String);
          });
          when(ss.persist).thenAnswer((_) async {});

          when(ps.getAll).thenAnswer((_) => persistedPairings.values.toList());
          when(() => ps.delete(any())).thenAnswer((Invocation i) async {
            persistedPairings.remove(i.positionalArguments[0] as String);
          });
          when(ps.persist).thenAnswer((_) async {});

          when(() => cr.keyChain).thenReturn(kc);
          when(() => cr.deleteKeyPair(any())).thenAnswer((_) async {});
          when(() => cr.deleteSymKey(any())).thenAnswer((_) async {});
          when(kc.persist).thenAnswer((_) async {});
          when(() => ex.delete(any())).thenAnswer((_) async {});
          when(ex.persist).thenAnswer((_) async {});
          when(
            () => rc.unsubscribe(topic: any(named: 'topic')),
          ).thenAnswer((_) async {});

          if (offline) {
            when(
              () => kit.disconnectSession(
                topic: any(named: 'topic'),
                reason: any(named: 'reason'),
              ),
            ).thenThrow(StateError('No internet connection'));
            when(
              () => p.disconnect(topic: any(named: 'topic')),
            ).thenThrow(StateError('No internet connection'));
          } else {
            when(
              () => kit.disconnectSession(
                topic: any(named: 'topic'),
                reason: any(named: 'reason'),
              ),
            ).thenAnswer((_) async {});
            when(
              () => p.disconnect(topic: any(named: 'topic')),
            ).thenAnswer((_) async {});
          }

          return (
            service: Web3WalletService(
              walletKit: kit,
              chainResolver: (String _) => nomService,
            ),
            sessionStore: ss,
            pairingStore: ps,
            crypto: cr,
            expirer: ex,
            relayClient: rc,
          );
        }

        // Launch 1: wallet reset runs before init() ever runs, then disposes.
        final ({
          Web3WalletService service,
          _MockSessionStore sessionStore,
          _MockPairingStore pairingStore,
          _MockCrypto crypto,
          _MockExpirer expirer,
          _MockRelayClient relayClient,
        })
        launch1 = createColdLaunch(offline: true);
        launch1.service.create();
        await launch1.service.disconnectEverything();
        await launch1.service.onDispose();
        expect(
          persistedStorage.containsKey(
            Web3WalletService.pendingResetStorageKey,
          ),
          isTrue,
        );

        // Launch 2: fresh clients & stores initialize offline; persisted reset
        // marker purges sessions & pairings from persistent state and clears
        // the marker.
        final ({
          Web3WalletService service,
          _MockSessionStore sessionStore,
          _MockPairingStore pairingStore,
          _MockCrypto crypto,
          _MockExpirer expirer,
          _MockRelayClient relayClient,
        })
        launch2 = createColdLaunch(offline: true);
        launch2.service.create();
        await launch2.service.init();

        verify(() => launch2.sessionStore.delete('offline-s1')).called(1);
        verify(() => launch2.crypto.deleteKeyPair('self-key')).called(1);
        verify(() => launch2.crypto.deleteSymKey('offline-s1')).called(1);
        verify(() => launch2.expirer.delete('offline-s1')).called(1);
        verify(() => launch2.pairingStore.delete('offline-p1')).called(1);
        verify(() => launch2.crypto.deleteSymKey('offline-p1')).called(1);
        verify(() => launch2.expirer.delete('offline-p1')).called(1);
        verify(
          () => launch2.relayClient.unsubscribe(topic: 'offline-s1'),
        ).called(1);
        verify(
          () => launch2.relayClient.unsubscribe(topic: 'offline-p1'),
        ).called(1);
        expect(persistedSessions, isEmpty);
        expect(persistedPairings, isEmpty);
        expect(launch2.service.sessions.value, isEmpty);
        expect(launch2.service.pairings.value, isEmpty);
        expect(
          persistedStorage.containsKey(
            Web3WalletService.pendingResetStorageKey,
          ),
          isFalse,
        );
        await launch2.service.onDispose();

        // Launch 3: fresh cold restore sees neither old session nor pairing.
        final ({
          Web3WalletService service,
          _MockSessionStore sessionStore,
          _MockPairingStore pairingStore,
          _MockCrypto crypto,
          _MockExpirer expirer,
          _MockRelayClient relayClient,
        })
        launch3 = createColdLaunch(offline: false);
        addTearDown(launch3.service.onDispose);
        launch3.service.create();
        await launch3.service.init();

        expect(launch3.service.sessions.value, isEmpty);
        expect(launch3.service.pairings.value, isEmpty);
        expect(launch3.service.getActiveSessions(), isEmpty);
      },
    );

    test('gates relay-reconnect request draining while a startup reset is '
        'in progress', () async {
      activeSessions['reset-s1'] = _buildSession(topic: 'reset-s1');
      pendingRequests['901'] = const SessionRequest(
        id: 901,
        topic: 'reset-s1',
        method: 'znn_info',
        chainId: 'zenon:1',
        params: null,
        verifyContext: VerifyContext(
          origin: 'https://example.invalid',
          validation: Validation.VALID,
          verifyUrl: '',
        ),
      );
      when(
        () => coreStorage.has(Web3WalletService.pendingResetStorageKey),
      ).thenReturn(true);
      when(
        () => coreStorage.get(Web3WalletService.pendingResetStorageKey),
      ).thenReturn(<String, dynamic>{'pending': true, 'fullReset': true});

      final Completer<void> disconnectGate = Completer<void>();
      when(
        () => walletKit.disconnectSession(
          topic: 'reset-s1',
          reason: any(named: 'reason'),
        ),
      ).thenAnswer((_) async {
        await disconnectGate.future;
        activeSessions.remove('reset-s1');
      });

      final Web3WalletService service = buildService();
      addTearDown(service.onDispose);
      service.create();

      final Future<void> initFuture = service.init();
      await Future<void>.delayed(Duration.zero);

      // Relay reconnect fires while disconnectEverything() is awaiting
      // disconnectSession: pending request 901 must NOT be dispatched.
      onRelayConnect.broadcast(EventArgs());
      await Future<void>.delayed(Duration.zero);

      verifyNever(
        () => nomService.handleZnnInfo(
          any(),
          any(),
          requestId: any(named: 'requestId'),
          verifyContext: any(named: 'verifyContext'),
        ),
      );

      disconnectGate.complete();
      await initFuture;
      await Future<void>.delayed(Duration.zero);

      verifyNever(
        () => nomService.handleZnnInfo(
          any(),
          any(),
          requestId: any(named: 'requestId'),
          verifyContext: any(named: 'verifyContext'),
        ),
      );

      // Once the reset completes and clears its marker, a later session's
      // pending request drains normally on reconnect.
      when(
        () => coreStorage.has(Web3WalletService.pendingResetStorageKey),
      ).thenReturn(false);
      activeSessions['new-s2'] = _buildSession(topic: 'new-s2');
      pendingRequests['902'] = const SessionRequest(
        id: 902,
        topic: 'new-s2',
        method: 'znn_info',
        chainId: 'zenon:1',
        params: null,
        verifyContext: VerifyContext(
          origin: 'https://example.invalid',
          validation: Validation.VALID,
          verifyUrl: '',
        ),
      );
      when(
        () => nomService.handleZnnInfo(
          'new-s2',
          null,
          requestId: 902,
          verifyContext: any(named: 'verifyContext'),
        ),
      ).thenAnswer((_) async => <String, dynamic>{'address': 'z1...'});

      onRelayConnect.broadcast(EventArgs());
      await Future<void>.delayed(Duration.zero);

      verify(
        () => nomService.handleZnnInfo(
          'new-s2',
          null,
          requestId: 902,
          verifyContext: any(named: 'verifyContext'),
        ),
      ).called(1);
    });

    test('retains reset marker with topic and key identifiers when local key '
        'cleanup fails after session record deletion, and finishes cleanup on '
        'restart', () async {
      final Map<String, Map<String, dynamic>> persistedStorage =
          <String, Map<String, dynamic>>{
            Web3WalletService.pendingResetStorageKey: <String, dynamic>{
              'pending': true,
              'fullReset': true,
            },
          };
      when(() => coreStorage.has(any())).thenAnswer(
        (Invocation i) =>
            persistedStorage.containsKey(i.positionalArguments[0]),
      );
      when(() => coreStorage.get(any())).thenAnswer(
        (Invocation i) => persistedStorage[i.positionalArguments[0]],
      );
      when(() => coreStorage.set(any(), any())).thenAnswer((
        Invocation i,
      ) async {
        persistedStorage[i.positionalArguments[0]
            as String] = Map<String, dynamic>.from(
          i.positionalArguments[1] as Map<String, dynamic>,
        );
      });
      when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
        persistedStorage.remove(i.positionalArguments[0] as String);
      });

      activeSessions['partial-s1'] = _buildSession(topic: 'partial-s1');
      when(() => sessionStore.delete('partial-s1')).thenAnswer((_) async {
        activeSessions.remove('partial-s1');
      });
      when(
        () => walletKit.disconnectSession(
          topic: 'partial-s1',
          reason: any(named: 'reason'),
        ),
      ).thenThrow(StateError('offline'));

      bool failKeyPairDelete = true;
      when(() => crypto.deleteKeyPair('self-key')).thenAnswer((_) async {
        if (failKeyPairDelete) {
          throw StateError('keychain busy');
        }
      });

      // Attempt 1: session record is removed, but deleteKeyPair fails.
      // Marker must NOT be cleared and must retain topic + publicKey.
      final Web3WalletService launch1 = buildService()..create();
      await launch1.init();

      expect(activeSessions, isEmpty);
      expect(
        persistedStorage.containsKey(Web3WalletService.pendingResetStorageKey),
        isTrue,
      );
      final Map<String, dynamic> retainedMarker =
          persistedStorage[Web3WalletService.pendingResetStorageKey]!;
      expect(retainedMarker['fullReset'], isFalse);
      expect(
        retainedMarker['pendingSessions'],
        equals(<Map<String, String>>[
          <String, String>{'topic': 'partial-s1', 'publicKey': 'self-key'},
        ]),
      );
      await expectLater(
        launch1.pair(Uri.parse('wc:abc@2?relay-protocol=irn&symKey=def')),
        throwsStateError,
      );
      verifyNever(() => walletKit.pair(uri: any(named: 'uri')));
      verify(() => crypto.deleteKeyPair('self-key')).called(2);
      await launch1.onDispose();

      // Attempt 2: fresh launch with empty live session store still retries
      // key cleanup using the persisted identifiers, then clears the marker.
      failKeyPairDelete = false;
      final Web3WalletService launch2 = buildService();
      addTearDown(launch2.onDispose);
      launch2.create();
      await launch2.init();

      verify(() => crypto.deleteKeyPair('self-key')).called(1);
      expect(
        persistedStorage.containsKey(Web3WalletService.pendingResetStorageKey),
        isFalse,
      );
    });

    test('disconnectEverything propagates marker write failure before init '
        'instead of succeeding silently', () async {
      when(
        () => coreStorage.set(Web3WalletService.pendingResetStorageKey, any()),
      ).thenThrow(StateError('disk full'));

      final Web3WalletService service = buildService();
      addTearDown(service.onDispose);
      service.create();

      await expectLater(service.disconnectEverything(), throwsStateError);
    });

    test('blocks new pairings while pending reset marker deletion fails and '
        'allows pairing once marker removal succeeds', () async {
      final Map<String, Map<String, dynamic>> persistedStorage =
          <String, Map<String, dynamic>>{
            Web3WalletService.pendingResetStorageKey: <String, dynamic>{
              'pending': true,
              'fullReset': true,
            },
          };
      bool failMarkerDelete = true;
      when(() => coreStorage.has(any())).thenAnswer(
        (Invocation i) =>
            persistedStorage.containsKey(i.positionalArguments[0]),
      );
      when(() => coreStorage.get(any())).thenAnswer(
        (Invocation i) => persistedStorage[i.positionalArguments[0]],
      );
      when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
        if (failMarkerDelete) {
          throw StateError('marker delete failed');
        }
        persistedStorage.remove(i.positionalArguments[0] as String);
      });
      final PairingInfo newPairing = PairingInfo(
        topic: 'fresh-pairing',
        expiry: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
        relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
        active: false,
      );
      when(
        () => walletKit.pair(uri: any(named: 'uri')),
      ).thenAnswer((_) async => newPairing);

      final Web3WalletService service = buildService();
      addTearDown(service.onDispose);
      service.create();
      await service.init();

      // Marker delete failed during startup reset -> pair() must refuse so
      // the stale marker cannot wipe a newly created pairing on relaunch.
      await expectLater(
        service.pair(Uri.parse('wc:abc@2?relay-protocol=irn&symKey=def')),
        throwsStateError,
      );
      verifyNever(() => walletKit.pair(uri: any(named: 'uri')));

      // Once marker deletion succeeds, pair() clears the marker and proceeds.
      failMarkerDelete = false;
      final PairingInfo paired = await service.pair(
        Uri.parse('wc:abc@2?relay-protocol=irn&symKey=def'),
      );
      expect(paired.topic, 'fresh-pairing');
      expect(
        persistedStorage.containsKey(Web3WalletService.pendingResetStorageKey),
        isFalse,
      );
    });

    group('buildApprovedNamespaces', () {
      ProposalData buildProposal({
        Map<String, RequiredNamespace> requiredNamespaces =
            const <String, RequiredNamespace>{},
        Map<String, RequiredNamespace> optionalNamespaces =
            const <String, RequiredNamespace>{},
      }) {
        return ProposalData(
          id: 1,
          expiry: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 300,
          relays: <Relay>[Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL)],
          proposer: const ConnectionMetadata(
            publicKey: 'peer-key',
            metadata: PairingMetadata(
              name: 'Test dApp',
              description: 'dApp',
              url: 'https://example.invalid',
            ),
          ),
          requiredNamespaces: requiredNamespaces,
          optionalNamespaces: optionalNamespaces,
          generatedNamespaces: const <String, Namespace>{},
          pairingTopic: 'pairing-1',
        );
      }

      test('grants only the requested subset of methods and events', () {
        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);

        final Map<String, Namespace> approved = service.buildApprovedNamespaces(
          buildProposal(
            requiredNamespaces: <String, RequiredNamespace>{
              'zenon': const RequiredNamespace(
                chains: <String>['zenon:1'],
                methods: <String>['znn_info'],
                events: <String>['addressChange'],
              ),
            },
          ),
        );

        final Namespace? zenon = approved['zenon'];
        expect(zenon, isNotNull);
        expect(zenon!.chains, equals(<String>['zenon:1']));
        expect(zenon.methods, equals(<String>['znn_info']));
        expect(zenon.events, equals(<String>['addressChange']));
      });

      test(
        'includes supported optional permissions for active chain and filters '
        'unsupported optional namespaces, chains, methods, and events',
        () {
          final Web3WalletService service = buildService();
          addTearDown(service.onDispose);

          final Map<String, Namespace> approved = service
              .buildApprovedNamespaces(
                buildProposal(
                  requiredNamespaces: <String, RequiredNamespace>{
                    'zenon': const RequiredNamespace(
                      chains: <String>['zenon:1'],
                      methods: <String>['znn_info'],
                      events: <String>[],
                    ),
                  },
                  optionalNamespaces: <String, RequiredNamespace>{
                    'zenon': const RequiredNamespace(
                      chains: <String>['zenon:1'],
                      methods: <String>['znn_sign', 'znn_unsupported'],
                      events: <String>['chainIdChange', 'unsupportedEvent'],
                    ),
                    'zenon:3': const RequiredNamespace(
                      chains: <String>['zenon:3'],
                      methods: <String>['znn_send'],
                      events: <String>['addressChange'],
                    ),
                    'eip155': const RequiredNamespace(
                      chains: <String>['eip155:1'],
                      methods: <String>['eth_sendTransaction'],
                      events: <String>['accountsChanged'],
                    ),
                  },
                ),
              );

          expect(approved.keys, equals(<String>['zenon']));
          expect(
            approved['zenon']!.methods,
            equals(<String>['znn_info', 'znn_sign']),
          );
          expect(approved['zenon']!.events, equals(<String>['chainIdChange']));
        },
      );

      test('falls back to full supported Zenon capabilities when proposal '
          'declares no matching Zenon namespaces', () {
        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);

        final Map<String, Namespace> approved = service.buildApprovedNamespaces(
          buildProposal(),
        );

        expect(
          approved['zenon']!.methods,
          containsAll(<String>['znn_sign', 'znn_info', 'znn_send']),
        );
        expect(
          approved['zenon']!.events,
          containsAll(<String>['chainIdChange', 'addressChange']),
        );
      });

      test('does not grant full Zenon methods when proposal only declares '
          'non-active-chain or foreign optional namespaces', () {
        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);

        final Map<String, Namespace> approved = service.buildApprovedNamespaces(
          buildProposal(
            optionalNamespaces: <String, RequiredNamespace>{
              'zenon:3': const RequiredNamespace(
                chains: <String>['zenon:3'],
                methods: <String>['znn_send'],
                events: <String>['addressChange'],
              ),
              'eip155': const RequiredNamespace(
                chains: <String>['eip155:1'],
                methods: <String>['eth_sendTransaction'],
                events: <String>[],
              ),
            },
          ),
        );

        expect(approved['zenon']!.methods, isEmpty);
        expect(approved['zenon']!.events, isEmpty);
      });

      test(
        'defaults approved accounts to only the selected address instead of '
        'exposing all wallet addresses (F4)',
        () {
          final String? prevSelected = kSelectedAddress;
          final Map<String, String> prevLabels = Map<String, String>.from(
            kAddressLabelMap,
          );
          final List<String?> prevList = List<String?>.from(
            kDefaultAddressList,
          );
          addTearDown(() {
            kSelectedAddress = prevSelected;
            kAddressLabelMap = prevLabels;
            kDefaultAddressList = prevList;
          });

          const String addr1 = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
          const String addr2 = 'z1qzal6c5s9rjnnxd2z7dvdhjxpmmj4fmw56a0mz';
          kAddressLabelMap = <String, String>{addr1: 'Main', addr2: 'Savings'};
          kDefaultAddressList = <String?>[addr1, addr2];
          kSelectedAddress = addr2;

          final Web3WalletService service = buildService();
          addTearDown(service.onDispose);

          final Map<String, Namespace> defaultApproved = service
              .buildApprovedNamespaces(buildProposal());
          expect(
            defaultApproved['zenon']!.accounts,
            equals(<String>['zenon:1:$addr2']),
          );

          final Map<String, Namespace> explicitApproved = service
              .buildApprovedNamespaces(
                buildProposal(),
                approvedAddresses: <String>[addr1, addr2],
              );
          expect(
            explicitApproved['zenon']!.accounts,
            equals(<String>['zenon:1:$addr1', 'zenon:1:$addr2']),
          );
        },
      );

      test(
        'applySelectedAccountsToPreviewNamespaces preserves previewed chain '
        'and permissions and throws when active chain changed while dialog '
        'was open',
        () {
          final String? prevSelected = kSelectedAddress;
          final Map<String, String> prevLabels = Map<String, String>.from(
            kAddressLabelMap,
          );
          final List<String?> prevList = List<String?>.from(
            kDefaultAddressList,
          );
          final int prevChainId = getChainIdentifier();
          addTearDown(() {
            kSelectedAddress = prevSelected;
            kAddressLabelMap = prevLabels;
            kDefaultAddressList = prevList;
            setChainIdentifier(chainIdentifier: prevChainId);
          });

          const String addr1 = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
          const String addr2 = 'z1qzal6c5s9rjnnxd2z7dvdhjxpmmj4fmw56a0mz';
          kAddressLabelMap = <String, String>{addr1: 'Main', addr2: 'Savings'};
          kDefaultAddressList = <String?>[addr1, addr2];
          kSelectedAddress = addr1;
          setChainIdentifier();

          final Web3WalletService service = buildService();
          addTearDown(service.onDispose);

          const ProposalData optionalMultiChainProposal = ProposalData(
            id: 42,
            expiry: 9999999999,
            relays: <Relay>[],
            proposer: ConnectionMetadata(
              publicKey: 'pk',
              metadata: PairingMetadata(
                name: 'dApp',
                description: 'desc',
                url: 'https://example.invalid',
              ),
            ),
            requiredNamespaces: <String, RequiredNamespace>{},
            optionalNamespaces: <String, RequiredNamespace>{
              'zenon:1': RequiredNamespace(
                methods: <String>['znn_info'],
                events: <String>['addressChange'],
              ),
              'zenon:3': RequiredNamespace(
                methods: <String>['znn_info', 'znn_send'],
                events: <String>['chainIdChange'],
              ),
            },
            pairingTopic: 'pairing-topic',
          );

          final Map<String, Namespace> preview = service
              .buildApprovedNamespaces(
                optionalMultiChainProposal,
                approvedAddresses: <String>[addr1],
              );
          expect(preview['zenon']!.chains, <String>['zenon:1']);
          expect(preview['zenon']!.methods, <String>['znn_info']);

          // Applying updated account selection on the same chain keeps exact
          // previewed chain/methods/events.
          final Map<String, Namespace> updated = service
              .applySelectedAccountsToPreviewNamespaces(
                preview,
                approvedAddresses: <String>[addr1, addr2],
                expectedChainId: 'zenon:1',
              );
          expect(updated['zenon']!.chains, <String>['zenon:1']);
          expect(updated['zenon']!.methods, <String>['znn_info']);
          expect(updated['zenon']!.events, <String>['addressChange']);
          expect(updated['zenon']!.accounts, <String>[
            'zenon:1:$addr1',
            'zenon:1:$addr2',
          ]);

          // If the active chain switches while the dialog is open, applying
          // the preview MUST fail rather than silently approving zenon:3.
          setChainIdentifier(chainIdentifier: 3);
          expect(
            () => service.applySelectedAccountsToPreviewNamespaces(
              preview,
              approvedAddresses: <String>[addr1, addr2],
              expectedChainId: 'zenon:1',
            ),
            throwsStateError,
          );
        },
      );
    });

    test('overlapping disconnectEverything during startup reset does not leave '
        'request handling permanently gated', () async {
      final Map<String, Map<String, dynamic>> persistedStorage =
          <String, Map<String, dynamic>>{
            Web3WalletService.pendingResetStorageKey: <String, dynamic>{
              'pending': true,
              'fullReset': true,
            },
          };
      when(() => coreStorage.has(any())).thenAnswer(
        (Invocation i) =>
            persistedStorage.containsKey(i.positionalArguments[0]),
      );
      when(() => coreStorage.get(any())).thenAnswer(
        (Invocation i) => persistedStorage[i.positionalArguments[0]],
      );
      when(() => coreStorage.set(any(), any())).thenAnswer((
        Invocation i,
      ) async {
        persistedStorage[i.positionalArguments[0]
            as String] = Map<String, dynamic>.from(
          i.positionalArguments[1] as Map<String, dynamic>,
        );
      });
      when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
        persistedStorage.remove(i.positionalArguments[0] as String);
      });

      activeSessions['reset-s1'] = _buildSession(topic: 'reset-s1');
      final Completer<void> disconnectGate = Completer<void>();
      when(
        () => walletKit.disconnectSession(
          topic: 'reset-s1',
          reason: any(named: 'reason'),
        ),
      ).thenAnswer((_) async {
        await disconnectGate.future;
        activeSessions.remove('reset-s1');
      });

      final Web3WalletService service = buildService();
      addTearDown(service.onDispose);
      service.create();

      final Future<void> initFuture = service.init();
      await Future<void>.delayed(Duration.zero);

      // Trigger an overlapping reset while startup reset is in flight.
      final Future<void> overlappingReset = service.disconnectEverything();
      await Future<void>.delayed(Duration.zero);

      disconnectGate.complete();
      await Future.wait<void>(<Future<void>>[initFuture, overlappingReset]);

      // Subsequent session requests must drain normally on reconnect.
      activeSessions['new-s2'] = _buildSession(topic: 'new-s2');
      pendingRequests['905'] = const SessionRequest(
        id: 905,
        topic: 'new-s2',
        method: 'znn_info',
        chainId: 'zenon:1',
        params: null,
        verifyContext: VerifyContext(
          origin: 'https://example.invalid',
          validation: Validation.VALID,
          verifyUrl: '',
        ),
      );
      when(
        () => nomService.handleZnnInfo(
          'new-s2',
          null,
          requestId: 905,
          verifyContext: any(named: 'verifyContext'),
        ),
      ).thenAnswer((_) async => <String, dynamic>{'address': 'z1...'});

      onRelayConnect.broadcast(EventArgs());
      await Future<void>.delayed(Duration.zero);

      verify(
        () => nomService.handleZnnInfo(
          'new-s2',
          null,
          requestId: 905,
          verifyContext: any(named: 'verifyContext'),
        ),
      ).called(1);
    });

    test(
      'flushes sessions.persist() and keeps reset marker pending when remote '
      'disconnectSession evicts in-memory state before persist fails',
      () async {
        final Map<String, Map<String, dynamic>> persistedStorage =
            <String, Map<String, dynamic>>{
              Web3WalletService.pendingResetStorageKey: <String, dynamic>{
                'pending': true,
                'fullReset': true,
              },
            };
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) =>
              persistedStorage.containsKey(i.positionalArguments[0]),
        );
        when(() => coreStorage.get(any())).thenAnswer(
          (Invocation i) => persistedStorage[i.positionalArguments[0]],
        );
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          persistedStorage[i.positionalArguments[0]
              as String] = Map<String, dynamic>.from(
            i.positionalArguments[1] as Map<String, dynamic>,
          );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          persistedStorage.remove(i.positionalArguments[0] as String);
        });

        activeSessions['evicted-s1'] = _buildSession(topic: 'evicted-s1');
        // Simulate reown_sign removing the session in memory before persist()
        // throws inside disconnectSession.
        when(
          () => walletKit.disconnectSession(
            topic: 'evicted-s1',
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((_) async {
          activeSessions.remove('evicted-s1');
          throw StateError('storage persist failed');
        });
        // Follow-up sessions.delete() is a no-op once absent from memory.
        when(() => sessionStore.delete('evicted-s1')).thenAnswer((_) async {});

        bool failPersist = true;
        when(sessionStore.persist).thenAnswer((_) async {
          if (failPersist) {
            throw StateError('storage persist still failing');
          }
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();

        verify(sessionStore.persist).called(1);
        expect(
          persistedStorage.containsKey(
            Web3WalletService.pendingResetStorageKey,
          ),
          isTrue,
        );

        // Once persist recovers, retrying disconnectEverything flushes and
        // clears the marker.
        failPersist = false;
        await service.disconnectEverything();

        verify(sessionStore.persist).called(1);
        expect(
          persistedStorage.containsKey(
            Web3WalletService.pendingResetStorageKey,
          ),
          isFalse,
        );
      },
    );

    test(
      'drains pending requests for surviving sessions after a partial startup '
      'reset completes',
      () async {
        final Map<String, Map<String, dynamic>> persistedStorage =
            <String, Map<String, dynamic>>{
              Web3WalletService.pendingResetStorageKey: <String, dynamic>{
                'pending': true,
                'fullReset': false,
                'pendingSessions': <Map<String, String>>[
                  <String, String>{
                    'topic': 'old-s1',
                    'publicKey': 'old-self-key',
                  },
                ],
              },
            };
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) =>
              persistedStorage.containsKey(i.positionalArguments[0]),
        );
        when(() => coreStorage.get(any())).thenAnswer(
          (Invocation i) => persistedStorage[i.positionalArguments[0]],
        );
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          persistedStorage.remove(i.positionalArguments[0] as String);
        });

        activeSessions['surviving-s2'] = _buildSession(topic: 'surviving-s2');
        pendingRequests['910'] = const SessionRequest(
          id: 910,
          topic: 'surviving-s2',
          method: 'znn_info',
          chainId: 'zenon:1',
          params: null,
          verifyContext: VerifyContext(
            origin: 'https://example.invalid',
            validation: Validation.VALID,
            verifyUrl: '',
          ),
        );
        when(
          () => nomService.handleZnnInfo(
            'surviving-s2',
            null,
            requestId: 910,
            verifyContext: any(named: 'verifyContext'),
          ),
        ).thenAnswer((_) async => <String, dynamic>{'address': 'z1...'});

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();
        await Future<void>.delayed(Duration.zero);

        verify(() => crypto.deleteKeyPair('old-self-key')).called(1);
        verify(
          () => nomService.handleZnnInfo(
            'surviving-s2',
            null,
            requestId: 910,
            verifyContext: any(named: 'verifyContext'),
          ),
        ).called(1);
      },
    );

    test('runtime disconnectEverything persists live session and pairing '
        'targets in reset marker before sweeping', () async {
      final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final List<String> events = <String>[];
      Map<String, dynamic>? persistedPayload;
      final Completer<void> markerWriteStarted = Completer<void>();
      final Completer<void> releaseMarkerWrite = Completer<void>();
      activeSessions['live-s1'] = _buildSession(topic: 'live-s1');
      when(pairingStore.getAll).thenReturn(<PairingInfo>[
        PairingInfo(
          topic: 'live-p1',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: true,
        ),
      ]);
      when(
        () => coreStorage.set(Web3WalletService.pendingResetStorageKey, any()),
      ).thenAnswer((Invocation i) async {
        events.add('persist_marker');
        persistedPayload = Map<String, dynamic>.from(
          i.positionalArguments[1] as Map<String, dynamic>,
        );
        if (!markerWriteStarted.isCompleted) {
          markerWriteStarted.complete();
        }
        await releaseMarkerWrite.future;
      });
      when(
        () => walletKit.disconnectSession(
          topic: 'live-s1',
          reason: any(named: 'reason'),
        ),
      ).thenAnswer((_) async {
        events.add('disconnect_session');
        activeSessions.remove('live-s1');
      });
      when(() => pairing.disconnect(topic: 'live-p1')).thenAnswer((_) async {
        events.add('disconnect_pairing');
      });

      final Web3WalletService service = buildService();
      addTearDown(service.onDispose);
      service.create();
      await service.init();

      final Future<void> resetFuture = service.disconnectEverything();
      await markerWriteStarted.future;
      await Future<void>.delayed(Duration.zero);

      // Neither disconnect may start before the marker write finishes.
      expect(events, equals(<String>['persist_marker']));
      verifyNever(
        () => walletKit.disconnectSession(
          topic: 'live-s1',
          reason: any(named: 'reason'),
        ),
      );
      verifyNever(() => pairing.disconnect(topic: 'live-p1'));

      releaseMarkerWrite.complete();
      await resetFuture;

      expect(
        events,
        equals(<String>[
          'persist_marker',
          'disconnect_session',
          'disconnect_pairing',
        ]),
      );
      expect(persistedPayload?['fullReset'], isTrue);
      expect(
        persistedPayload?['pendingSessions'],
        equals(<Map<String, String>>[
          <String, String>{'topic': 'live-s1', 'publicKey': 'self-key'},
        ]),
      );
      expect(persistedPayload?['pendingPairings'], equals(<String>['live-p1']));
    });

    test('drains pending requests on surviving sessions after pair() finishes '
        'a previously failed partial reset retry', () async {
      final Map<String, Map<String, dynamic>> persistedStorage =
          <String, Map<String, dynamic>>{
            Web3WalletService.pendingResetStorageKey: <String, dynamic>{
              'pending': true,
              'fullReset': false,
              'pendingSessions': <Map<String, String>>[
                <String, String>{'topic': 'old-s1', 'publicKey': 'old-pk'},
              ],
            },
          };
      when(() => coreStorage.has(any())).thenAnswer(
        (Invocation i) =>
            persistedStorage.containsKey(i.positionalArguments[0]),
      );
      when(() => coreStorage.get(any())).thenAnswer(
        (Invocation i) => persistedStorage[i.positionalArguments[0]],
      );
      when(() => coreStorage.set(any(), any())).thenAnswer((
        Invocation i,
      ) async {
        persistedStorage[i.positionalArguments[0]
            as String] = Map<String, dynamic>.from(
          i.positionalArguments[1] as Map<String, dynamic>,
        );
      });
      when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
        persistedStorage.remove(i.positionalArguments[0] as String);
      });

      bool failKeyDelete = true;
      when(() => crypto.deleteKeyPair('old-pk')).thenAnswer((_) async {
        if (failKeyDelete) {
          throw StateError('keychain locked');
        }
      });

      activeSessions['surviving-s2'] = _buildSession(topic: 'surviving-s2');
      pendingRequests['920'] = const SessionRequest(
        id: 920,
        topic: 'surviving-s2',
        method: 'znn_info',
        chainId: 'zenon:1',
        params: null,
        verifyContext: VerifyContext(
          origin: 'https://example.invalid',
          validation: Validation.VALID,
          verifyUrl: '',
        ),
      );
      when(
        () => nomService.handleZnnInfo(
          'surviving-s2',
          null,
          requestId: 920,
          verifyContext: any(named: 'verifyContext'),
        ),
      ).thenAnswer((_) async => <String, dynamic>{'address': 'z1...'});
      when(() => walletKit.pair(uri: any(named: 'uri'))).thenAnswer(
        (_) async => PairingInfo(
          topic: 'new-p',
          expiry: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: false,
        ),
      );

      final Web3WalletService service = buildService();
      addTearDown(service.onDispose);
      service.create();
      await service.init();
      await Future<void>.delayed(Duration.zero);

      // Startup cleanup failed, so surviving-s2 was NOT drained yet.
      verifyNever(
        () => nomService.handleZnnInfo(
          'surviving-s2',
          null,
          requestId: 920,
          verifyContext: any(named: 'verifyContext'),
        ),
      );

      // Once keychain unlocks and pair() retries cleanup, the gate clears
      // and surviving-s2's pending request drains automatically.
      failKeyDelete = false;
      await service.pair(Uri.parse('wc:abc@2?relay-protocol=irn&symKey=def'));
      await Future<void>.delayed(Duration.zero);

      verify(
        () => nomService.handleZnnInfo(
          'surviving-s2',
          null,
          requestId: 920,
          verifyContext: any(named: 'verifyContext'),
        ),
      ).called(1);
    });

    test('keeps pairing topic pending until keychain.persist() succeeds after '
        'a failed deleteSymKey', () async {
      final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final Map<String, Map<String, dynamic>> persistedStorage =
          <String, Map<String, dynamic>>{
            Web3WalletService.pendingResetStorageKey: <String, dynamic>{
              'pending': true,
              'fullReset': true,
            },
          };
      when(() => coreStorage.has(any())).thenAnswer(
        (Invocation i) =>
            persistedStorage.containsKey(i.positionalArguments[0]),
      );
      when(() => coreStorage.get(any())).thenAnswer(
        (Invocation i) => persistedStorage[i.positionalArguments[0]],
      );
      when(() => coreStorage.set(any(), any())).thenAnswer((
        Invocation i,
      ) async {
        persistedStorage[i.positionalArguments[0]
            as String] = Map<String, dynamic>.from(
          i.positionalArguments[1] as Map<String, dynamic>,
        );
      });
      when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
        persistedStorage.remove(i.positionalArguments[0] as String);
      });

      final List<PairingInfo> livePairings = <PairingInfo>[
        PairingInfo(
          topic: 'keychain-p1',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: true,
        ),
      ];
      when(pairingStore.getAll).thenAnswer((_) => livePairings);
      when(() => pairingStore.delete('keychain-p1')).thenAnswer((_) async {
        livePairings.clear();
      });
      when(
        () => pairing.disconnect(topic: 'keychain-p1'),
      ).thenThrow(StateError('offline'));

      int deleteSymKeyCalls = 0;
      when(() => crypto.deleteSymKey('keychain-p1')).thenAnswer((_) async {
        deleteSymKeyCalls++;
        if (deleteSymKeyCalls == 1) {
          // Attempt 1 evicts in memory then fails persist().
          throw StateError('keychain persist failed');
        }
        // Subsequent calls return early (missing from memory).
      });
      bool failKeyChainPersist = true;
      when(keyChainStore.persist).thenAnswer((_) async {
        if (failKeyChainPersist) {
          throw StateError('keychain persist still failing');
        }
      });

      final Web3WalletService service = buildService();
      addTearDown(service.onDispose);
      service.create();
      await service.init();

      expect(
        persistedStorage.containsKey(Web3WalletService.pendingResetStorageKey),
        isTrue,
      );

      // Attempt 2: deleteSymKey is a no-op, so keyChain.persist() is called
      // and still fails -> marker stays pending with keychain-p1.
      await service.disconnectEverything();
      verify(keyChainStore.persist).called(1);
      expect(
        persistedStorage[Web3WalletService
            .pendingResetStorageKey]?['pendingPairings'],
        equals(<String>['keychain-p1']),
      );

      // Attempt 3: keyChain.persist() succeeds -> marker finally clears.
      failKeyChainPersist = false;
      await service.disconnectEverything();
      verify(keyChainStore.persist).called(1);
      expect(
        persistedStorage.containsKey(Web3WalletService.pendingResetStorageKey),
        isFalse,
      );
    });

    test(
      'pre-init disconnectEverything merges existing residual targets into '
      'new full-reset marker without dropping unrecoverable public keys',
      () async {
        final Map<String, Map<String, dynamic>> persistedStorage =
            <String, Map<String, dynamic>>{
              Web3WalletService.pendingResetStorageKey: <String, dynamic>{
                'pending': true,
                'fullReset': false,
                'pendingSessions': <Map<String, String>>[
                  <String, String>{
                    'topic': 'orphan-s1',
                    'publicKey': 'orphan-pk1',
                  },
                ],
                'pendingPairings': <String>['orphan-p1'],
              },
            };
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) =>
              persistedStorage.containsKey(i.positionalArguments[0]),
        );
        when(() => coreStorage.get(any())).thenAnswer(
          (Invocation i) => persistedStorage[i.positionalArguments[0]],
        );
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          persistedStorage[i.positionalArguments[0]
              as String] = Map<String, dynamic>.from(
            i.positionalArguments[1] as Map<String, dynamic>,
          );
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.disconnectEverything();

        final Map<String, dynamic> updated =
            persistedStorage[Web3WalletService.pendingResetStorageKey]!;
        expect(updated['fullReset'], isTrue);
        expect(
          updated['pendingSessions'],
          equals(<Map<String, String>>[
            <String, String>{'topic': 'orphan-s1', 'publicKey': 'orphan-pk1'},
          ]),
        );
        expect(updated['pendingPairings'], equals(<String>['orphan-p1']));
      },
    );

    test('does not delete a newer pre-init full-reset marker written while an '
        'earlier startup partial reset is in flight', () async {
      final Map<String, Map<String, dynamic>> persistedStorage =
          <String, Map<String, dynamic>>{
            Web3WalletService.pendingResetStorageKey: <String, dynamic>{
              'pending': true,
              'fullReset': false,
              'pendingSessions': <Map<String, String>>[
                <String, String>{'topic': 'old-s1', 'publicKey': 'old-pk'},
              ],
            },
          };
      final List<String> markerOps = <String>[];
      when(() => coreStorage.has(any())).thenAnswer(
        (Invocation i) =>
            persistedStorage.containsKey(i.positionalArguments[0]),
      );
      when(() => coreStorage.get(any())).thenAnswer(
        (Invocation i) => persistedStorage[i.positionalArguments[0]],
      );
      when(() => coreStorage.set(any(), any())).thenAnswer((
        Invocation i,
      ) async {
        final Map<String, dynamic> payload = Map<String, dynamic>.from(
          i.positionalArguments[1] as Map<String, dynamic>,
        );
        markerOps.add('set:fullReset=${payload['fullReset']}');
        persistedStorage[i.positionalArguments[0] as String] = payload;
      });
      when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
        markerOps.add('delete');
        persistedStorage.remove(i.positionalArguments[0] as String);
      });

      activeSessions['live-s2'] = _buildSession(topic: 'live-s2');
      final Completer<void> partialCleanupStarted = Completer<void>();
      final Completer<void> partialCleanupGate = Completer<void>();
      when(() => crypto.deleteKeyPair('old-pk')).thenAnswer((_) {
        if (!partialCleanupStarted.isCompleted) {
          partialCleanupStarted.complete();
        }
        return partialCleanupGate.future;
      });
      when(
        () => walletKit.disconnectSession(
          topic: 'live-s2',
          reason: any(named: 'reason'),
        ),
      ).thenAnswer((_) async {
        markerOps.add('disconnect:live-s2');
        activeSessions.remove('live-s2');
      });

      final Web3WalletService service = buildService();
      addTearDown(service.onDispose);
      service.create();

      final Future<void> initFuture = service.init();
      await partialCleanupStarted.future;

      // While the startup partial cleanup is paused on old-pk, user triggers
      // a full reset.
      await service.disconnectEverything();

      partialCleanupGate.complete();
      await initFuture;

      // The partial run must NOT have deleted the marker before the full
      // sweep ran on live-s2; delete must occur ONLY after live-s2 is wiped.
      expect(markerOps.where((String op) => op == 'delete'), hasLength(1));
      expect(
        markerOps.indexOf('disconnect:live-s2'),
        lessThan(markerOps.indexOf('delete')),
      );
      expect(activeSessions, isEmpty);
      expect(
        persistedStorage.containsKey(Web3WalletService.pendingResetStorageKey),
        isFalse,
      );
    });

    test('flushes keychain.persist() after failed disconnectSession even when '
        'deleteSymKey is a no-op', () async {
      final Map<String, Map<String, dynamic>> persistedStorage =
          <String, Map<String, dynamic>>{
            Web3WalletService.pendingResetStorageKey: <String, dynamic>{
              'pending': true,
              'fullReset': true,
            },
          };
      when(() => coreStorage.has(any())).thenAnswer(
        (Invocation i) =>
            persistedStorage.containsKey(i.positionalArguments[0]),
      );
      when(() => coreStorage.get(any())).thenAnswer(
        (Invocation i) => persistedStorage[i.positionalArguments[0]],
      );
      when(() => coreStorage.set(any(), any())).thenAnswer((
        Invocation i,
      ) async {
        persistedStorage[i.positionalArguments[0]
            as String] = Map<String, dynamic>.from(
          i.positionalArguments[1] as Map<String, dynamic>,
        );
      });
      when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
        persistedStorage.remove(i.positionalArguments[0] as String);
      });

      activeSessions['kc-s1'] = _buildSession(topic: 'kc-s1');
      when(
        () => walletKit.disconnectSession(
          topic: 'kc-s1',
          reason: any(named: 'reason'),
        ),
      ).thenThrow(StateError('keychain persist failed inside disconnect'));

      bool failKeyChainPersist = true;
      when(keyChainStore.persist).thenAnswer((_) async {
        if (failKeyChainPersist) {
          throw StateError('keychain persist still failing');
        }
      });

      final Web3WalletService service = buildService();
      addTearDown(service.onDispose);
      service.create();
      await service.init();

      verify(keyChainStore.persist).called(1);
      expect(
        persistedStorage.containsKey(Web3WalletService.pendingResetStorageKey),
        isTrue,
      );

      failKeyChainPersist = false;
      await service.disconnectEverything();
      verify(keyChainStore.persist).called(1);
      expect(
        persistedStorage.containsKey(Web3WalletService.pendingResetStorageKey),
        isFalse,
      );
    });

    test('persists recovered live publicKey when stored marker entry has an '
        'empty publicKey with the same target count', () async {
      final Map<String, Map<String, dynamic>> persistedStorage =
          <String, Map<String, dynamic>>{
            Web3WalletService.pendingResetStorageKey: <String, dynamic>{
              'pending': true,
              'fullReset': true,
              'pendingSessions': <Map<String, String>>[
                <String, String>{'topic': 's1', 'publicKey': ''},
              ],
            },
          };
      final List<Map<String, dynamic>> writtenMarkers =
          <Map<String, dynamic>>[];
      when(() => coreStorage.has(any())).thenAnswer(
        (Invocation i) =>
            persistedStorage.containsKey(i.positionalArguments[0]),
      );
      when(() => coreStorage.get(any())).thenAnswer(
        (Invocation i) => persistedStorage[i.positionalArguments[0]],
      );
      when(() => coreStorage.set(any(), any())).thenAnswer((
        Invocation i,
      ) async {
        final Map<String, dynamic> payload = Map<String, dynamic>.from(
          i.positionalArguments[1] as Map<String, dynamic>,
        );
        writtenMarkers.add(payload);
        persistedStorage[i.positionalArguments[0] as String] = payload;
      });
      when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
        persistedStorage.remove(i.positionalArguments[0] as String);
      });

      activeSessions['s1'] = _buildSession(topic: 's1');
      when(
        () => walletKit.disconnectSession(
          topic: 's1',
          reason: any(named: 'reason'),
        ),
      ).thenAnswer((_) async {
        activeSessions.remove('s1');
      });

      final Web3WalletService service = buildService();
      addTearDown(service.onDispose);
      service.create();
      await service.init();

      expect(writtenMarkers, hasLength(1));
      expect(
        writtenMarkers.single['pendingSessions'],
        equals(<Map<String, String>>[
          <String, String>{'topic': 's1', 'publicKey': 'self-key'},
        ]),
      );
    });

    test('aborts startup cleanup before deleting records if persisting reset '
        'targets fails, and completes cleanup once storage recovers', () async {
      final Map<String, Map<String, dynamic>> persistedStorage =
          <String, Map<String, dynamic>>{
            Web3WalletService.pendingResetStorageKey: <String, dynamic>{
              'pending': true,
              'fullReset': true,
            },
          };
      bool failMarkerWrite = true;
      when(() => coreStorage.has(any())).thenAnswer(
        (Invocation i) =>
            persistedStorage.containsKey(i.positionalArguments[0]),
      );
      when(() => coreStorage.get(any())).thenAnswer(
        (Invocation i) => persistedStorage[i.positionalArguments[0]],
      );
      when(() => coreStorage.set(any(), any())).thenAnswer((
        Invocation i,
      ) async {
        if (failMarkerWrite) {
          throw StateError('storage temporarily read-only');
        }
        persistedStorage[i.positionalArguments[0]
            as String] = Map<String, dynamic>.from(
          i.positionalArguments[1] as Map<String, dynamic>,
        );
      });
      when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
        persistedStorage.remove(i.positionalArguments[0] as String);
      });

      activeSessions['protected-s1'] = _buildSession(topic: 'protected-s1');
      when(
        () => walletKit.disconnectSession(
          topic: 'protected-s1',
          reason: any(named: 'reason'),
        ),
      ).thenAnswer((_) async {
        activeSessions.remove('protected-s1');
      });

      final Web3WalletService service = buildService();
      addTearDown(service.onDispose);
      service.create();
      await service.init();

      // Target persistence failed -> startup must NOT have deleted protected-s1
      // and must keep the reset marker pending and pair() blocked.
      verifyNever(
        () => walletKit.disconnectSession(
          topic: 'protected-s1',
          reason: any(named: 'reason'),
        ),
      );
      verifyNever(() => sessionStore.delete('protected-s1'));
      expect(
        persistedStorage.containsKey(Web3WalletService.pendingResetStorageKey),
        isTrue,
      );
      await expectLater(
        service.pair(Uri.parse('wc:abc@2?relay-protocol=irn&symKey=def')),
        throwsStateError,
      );

      // Once marker write recovers, retry persists targets, sweeps
      // protected-s1, and clears the marker.
      failMarkerWrite = false;
      await service.disconnectEverything();

      verify(
        () => walletKit.disconnectSession(
          topic: 'protected-s1',
          reason: any(named: 'reason'),
        ),
      ).called(1);
      expect(
        persistedStorage.containsKey(Web3WalletService.pendingResetStorageKey),
        isFalse,
      );
    });

    test(
      'successful pairing disconnect during full reset still purges '
      'pairing symKey and expirer and keeps marker pending on key failure',
      () async {
        final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final Map<String, Map<String, dynamic>> persistedStorage =
            <String, Map<String, dynamic>>{};
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) =>
              persistedStorage.containsKey(i.positionalArguments[0]),
        );
        when(() => coreStorage.get(any())).thenAnswer(
          (Invocation i) => persistedStorage[i.positionalArguments[0]],
        );
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          persistedStorage[i.positionalArguments[0]
              as String] = Map<String, dynamic>.from(
            i.positionalArguments[1] as Map<String, dynamic>,
          );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          persistedStorage.remove(i.positionalArguments[0] as String);
        });

        final List<PairingInfo> livePairings = <PairingInfo>[
          PairingInfo(
            topic: 'ok-p1',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: true,
          ),
        ];
        when(
          pairingStore.getAll,
        ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
        when(() => pairing.disconnect(topic: 'ok-p1')).thenAnswer((_) async {
          // Reown removes the pairing record without deleting symKey/expirer.
          livePairings.clear();
        });

        bool failSymKeyDelete = true;
        when(() => crypto.deleteSymKey('ok-p1')).thenAnswer((_) async {
          if (failSymKeyDelete) {
            throw StateError('keychain temporarily locked');
          }
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();

        await service.disconnectEverything();

        // Remote pairing.disconnect succeeded, yet symKey delete failed ->
        // marker must stay pending with ok-p1 instead of clearing.
        verify(() => pairing.disconnect(topic: 'ok-p1')).called(1);
        verify(() => crypto.deleteSymKey('ok-p1')).called(1);
        verify(() => expirer.delete('ok-p1')).called(1);
        expect(
          persistedStorage[Web3WalletService
              .pendingResetStorageKey]?['pendingPairings'],
          equals(<String>['ok-p1']),
        );

        // Once keychain unlocks, retry finishes symKey cleanup and clears
        // marker.
        failSymKeyDelete = false;
        await service.disconnectEverything();

        verify(() => crypto.deleteSymKey('ok-p1')).called(1);
        verify(keyChainStore.persist).called(1);
        expect(
          persistedStorage.containsKey(
            Web3WalletService.pendingResetStorageKey,
          ),
          isFalse,
        );
      },
    );

    test('rewrites unconfirmed marker write before sweeping when failed '
        'storage.set already updated in-memory cache', () async {
      final Map<String, Map<String, dynamic>> cachedStorage =
          <String, Map<String, dynamic>>{
            Web3WalletService.pendingResetStorageKey: <String, dynamic>{
              'pending': true,
              'fullReset': true,
            },
          };
      bool failDiskFlush = true;
      int setAttempts = 0;
      when(() => coreStorage.has(any())).thenAnswer(
        (Invocation i) => cachedStorage.containsKey(i.positionalArguments[0]),
      );
      when(
        () => coreStorage.get(any()),
      ).thenAnswer((Invocation i) => cachedStorage[i.positionalArguments[0]]);
      when(() => coreStorage.set(any(), any())).thenAnswer((
        Invocation i,
      ) async {
        setAttempts++;
        // Mutate the in-memory storage cache BEFORE failing the disk flush,
        // matching Reown's storage behavior.
        cachedStorage[i.positionalArguments[0]
            as String] = Map<String, dynamic>.from(
          i.positionalArguments[1] as Map<String, dynamic>,
        );
        if (failDiskFlush) {
          throw StateError('disk flush failed');
        }
      });
      when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
        cachedStorage.remove(i.positionalArguments[0] as String);
      });

      activeSessions['cached-s1'] = _buildSession(topic: 'cached-s1');
      when(
        () => walletKit.disconnectSession(
          topic: 'cached-s1',
          reason: any(named: 'reason'),
        ),
      ).thenAnswer((_) async {
        activeSessions.remove('cached-s1');
      });
      when(() => walletKit.pair(uri: any(named: 'uri'))).thenAnswer(
        (_) async => PairingInfo(
          topic: 'new-p',
          expiry: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: false,
        ),
      );

      final Web3WalletService service = buildService();
      addTearDown(service.onDispose);
      service.create();
      await service.init();

      // Startup write failed after caching targets -> must abort before sweep.
      expect(setAttempts, equals(1));
      verifyNever(
        () => walletKit.disconnectSession(
          topic: 'cached-s1',
          reason: any(named: 'reason'),
        ),
      );

      // pair() retries with forceFullReset: false. Even though cachedStorage
      // already holds cached-s1, the unconfirmed write flag must force a
      // rewrite and abort again while disk flush is still failing.
      await expectLater(
        service.pair(Uri.parse('wc:abc@2?relay-protocol=irn&symKey=def')),
        throwsStateError,
      );
      expect(setAttempts, equals(2));
      verifyNever(
        () => walletKit.disconnectSession(
          topic: 'cached-s1',
          reason: any(named: 'reason'),
        ),
      );

      // Once disk flush recovers, pair() rewrites and confirms the marker,
      // then sweeps cached-s1, clears the marker, and completes pairing.
      failDiskFlush = false;
      final PairingInfo pairingResult = await service.pair(
        Uri.parse('wc:abc@2?relay-protocol=irn&symKey=def'),
      );
      expect(pairingResult.topic, equals('new-p'));
      expect(setAttempts, equals(3));
      verify(
        () => walletKit.disconnectSession(
          topic: 'cached-s1',
          reason: any(named: 'reason'),
        ),
      ).called(1);
      expect(
        cachedStorage.containsKey(Web3WalletService.pendingResetStorageKey),
        isFalse,
      );
    });

    test('blocks session proposals and approveSession while a reset is active '
        'or unresolved', () async {
      final Completer<void> markerWriteStarted = Completer<void>();
      final Completer<void> releaseMarkerWrite = Completer<void>();
      when(
        () => coreStorage.set(Web3WalletService.pendingResetStorageKey, any()),
      ).thenAnswer((_) async {
        if (!markerWriteStarted.isCompleted) {
          markerWriteStarted.complete();
        }
        await releaseMarkerWrite.future;
      });
      when(
        () => walletKit.approveSession(
          id: any(named: 'id'),
          namespaces: any(named: 'namespaces'),
        ),
      ).thenAnswer(
        (_) async => ApproveResponse(
          topic: 'approved-s1',
          session: _buildSession(topic: 'approved-s1'),
        ),
      );

      final Web3WalletService service = buildService();
      addTearDown(service.onDispose);
      service.create();
      await service.init();

      final Future<void> resetFuture = service.disconnectEverything();
      await markerWriteStarted.future;

      final ProposalData proposal = ProposalData(
        id: 77,
        expiry: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 300,
        relays: <Relay>[Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL)],
        proposer: const ConnectionMetadata(
          publicKey: 'peer-pk',
          metadata: PairingMetadata(
            name: 'dApp',
            description: 'Test',
            url: 'https://example.invalid',
          ),
        ),
        requiredNamespaces: <String, RequiredNamespace>{
          'zenon': const RequiredNamespace(
            chains: <String>['zenon:1'],
            methods: <String>['znn_info'],
            events: <String>['addressChange'],
          ),
        },
        optionalNamespaces: const <String, RequiredNamespace>{},
        pairingTopic: 'p-77',
      );

      // Incoming proposal events must be explicitly rejected (not silently
      // dropped) and direct approveSession calls must throw while the reset
      // marker write is pending.
      onSessionProposal.broadcast(SessionProposalEvent(77, proposal));
      await Future<void>.delayed(Duration.zero);

      await expectLater(
        service.approveSession(
          id: 77,
          namespaces: service.buildApprovedNamespaces(proposal),
          pairingTopic: proposal.pairingTopic,
        ),
        throwsStateError,
      );
      verifyNever(
        () => walletKit.approveSession(
          id: any(named: 'id'),
          namespaces: any(named: 'namespaces'),
        ),
      );
      final VerificationResult rejected = verify(
        () => walletKit.rejectSession(
          id: 77,
          reason: captureAny(named: 'reason'),
        ),
      )..called(1);
      expect(
        (rejected.captured.single as ReownSignError).code,
        equals(Errors.getSdkError(Errors.USER_REJECTED).code),
      );

      releaseMarkerWrite.complete();
      await resetFuture;
    });

    test('commits a post-snapshot live session to the reset marker before '
        'deleting it during a full reset', () async {
      final Map<String, Map<String, dynamic>> persistedStorage =
          <String, Map<String, dynamic>>{};
      final List<String> events = <String>[];
      final List<Map<String, dynamic>> writtenMarkers =
          <Map<String, dynamic>>[];
      final Completer<void> firstWriteStarted = Completer<void>();
      final Completer<void> releaseFirstWrite = Completer<void>();

      when(() => coreStorage.has(any())).thenAnswer(
        (Invocation i) =>
            persistedStorage.containsKey(i.positionalArguments[0]),
      );
      when(() => coreStorage.get(any())).thenAnswer(
        (Invocation i) => persistedStorage[i.positionalArguments[0]],
      );
      when(() => coreStorage.set(any(), any())).thenAnswer((
        Invocation i,
      ) async {
        final Map<String, dynamic> payload = Map<String, dynamic>.from(
          i.positionalArguments[1] as Map<String, dynamic>,
        );
        writtenMarkers.add(payload);
        persistedStorage[i.positionalArguments[0] as String] = payload;
        final List<dynamic> sessionsList =
            (payload['pendingSessions'] as List<dynamic>?) ?? const <dynamic>[];
        final List<String> topics = sessionsList
            .map((dynamic e) => (e as Map<dynamic, dynamic>)['topic'] as String)
            .toList();
        events.add('persist:${topics.join(',')}');
        if (!firstWriteStarted.isCompleted) {
          firstWriteStarted.complete();
          await releaseFirstWrite.future;
        }
      });
      when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
        events.add('clear_marker');
        persistedStorage.remove(i.positionalArguments[0] as String);
      });

      activeSessions['live-s1'] = _buildSession(
        topic: 'live-s1',
        selfPublicKey: 'pk-1',
      );
      when(
        () => walletKit.disconnectSession(
          topic: any(named: 'topic'),
          reason: any(named: 'reason'),
        ),
      ).thenAnswer((Invocation i) async {
        final String topic = i.namedArguments[#topic] as String;
        events.add('disconnect:$topic');
        activeSessions.remove(topic);
      });

      final Web3WalletService service = buildService();
      addTearDown(service.onDispose);
      service.create();
      await service.init();

      final Future<void> resetFuture = service.disconnectEverything();
      await firstWriteStarted.future;

      // Simulate an already-in-flight approveSession completing while the
      // initial reset marker write is pending.
      activeSessions['late-s2'] = _buildSession(
        topic: 'late-s2',
        selfPublicKey: 'pk-2',
      );
      releaseFirstWrite.complete();
      await resetFuture;

      // Pass 1 must only delete live-s1 (the committed target). Pass 2 must
      // persist late-s2's (topic, publicKey) BEFORE deleting late-s2.
      expect(
        events,
        equals(<String>[
          'persist:live-s1',
          'disconnect:live-s1',
          'persist:late-s2',
          'disconnect:late-s2',
          'clear_marker',
        ]),
      );
      expect(
        writtenMarkers[1]['pendingSessions'],
        equals(<Map<String, String>>[
          <String, String>{'topic': 'late-s2', 'publicKey': 'pk-2'},
        ]),
      );
      expect(activeSessions, isEmpty);
      expect(
        persistedStorage.containsKey(Web3WalletService.pendingResetStorageKey),
        isFalse,
      );
    });

    test('blocks pair() paused in _cleanupStalePairings() when a full reset '
        'starts and pauses inside core.storage.delete', () async {
      final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final Map<String, Map<String, dynamic>> persistedStorage =
          <String, Map<String, dynamic>>{};
      final List<PairingInfo> livePairings = <PairingInfo>[
        PairingInfo(
          topic: 'orphan-p1',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: false,
        ),
      ];
      final Completer<void> orphanCleanupStarted = Completer<void>();
      final Completer<void> releaseOrphanCleanup = Completer<void>();
      final Completer<void> markerDeleteStarted = Completer<void>();
      final Completer<void> releaseMarkerDelete = Completer<void>();

      when(() => coreStorage.has(any())).thenAnswer(
        (Invocation i) =>
            persistedStorage.containsKey(i.positionalArguments[0]),
      );
      when(() => coreStorage.get(any())).thenAnswer(
        (Invocation i) => persistedStorage[i.positionalArguments[0]],
      );
      when(() => coreStorage.set(any(), any())).thenAnswer((
        Invocation i,
      ) async {
        persistedStorage[i.positionalArguments[0]
            as String] = Map<String, dynamic>.from(
          i.positionalArguments[1] as Map<String, dynamic>,
        );
      });
      when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
        if (!markerDeleteStarted.isCompleted) {
          markerDeleteStarted.complete();
        }
        await releaseMarkerDelete.future;
        persistedStorage.remove(i.positionalArguments[0] as String);
      });
      when(
        pairingStore.getAll,
      ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
      when(() => pairing.disconnect(topic: 'orphan-p1')).thenAnswer((_) async {
        livePairings.removeWhere((PairingInfo p) => p.topic == 'orphan-p1');
        if (!orphanCleanupStarted.isCompleted) {
          orphanCleanupStarted.complete();
          await releaseOrphanCleanup.future;
        }
      });
      when(() => walletKit.pair(uri: any(named: 'uri'))).thenAnswer((_) async {
        final PairingInfo created = PairingInfo(
          topic: 'leaked-p2',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: false,
        );
        livePairings.add(created);
        return created;
      });

      final Web3WalletService service = buildService();
      addTearDown(service.onDispose);
      service.create();
      await service.init();

      // Start pair() and pause it inside _cleanupStalePairings().
      final Future<PairingInfo> pairFuture = service.pair(
        Uri.parse('wc:abc@2?relay-protocol=irn&symKey=def'),
      );
      await orphanCleanupStarted.future;

      // Start full reset and pause it inside core.storage.delete.
      final Future<void> resetFuture = service.disconnectEverything();
      await markerDeleteStarted.future;

      // Resume pair(); it must fail rather than writing a pairing after the
      // reset's final scan.
      releaseOrphanCleanup.complete();
      await expectLater(pairFuture, throwsStateError);

      // Let the reset finish clearing the marker.
      releaseMarkerDelete.complete();
      await resetFuture;

      verifyNever(() => walletKit.pair(uri: any(named: 'uri')));
      expect(livePairings, isEmpty);
      expect(
        persistedStorage.containsKey(Web3WalletService.pendingResetStorageKey),
        isFalse,
      );
    });

    test(
      'waits for an already-in-flight SDK pair() call, commits its pairing '
      'to the reset marker, and sweeps it before clearing the marker',
      () async {
        final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final Map<String, Map<String, dynamic>> persistedStorage =
            <String, Map<String, dynamic>>{};
        final List<PairingInfo> livePairings = <PairingInfo>[];
        final List<String> events = <String>[];
        final Completer<void> sdkPairStarted = Completer<void>();
        final Completer<void> releaseSdkPair = Completer<void>();

        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) =>
              persistedStorage.containsKey(i.positionalArguments[0]),
        );
        when(() => coreStorage.get(any())).thenAnswer(
          (Invocation i) => persistedStorage[i.positionalArguments[0]],
        );
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          final Map<String, dynamic> payload = Map<String, dynamic>.from(
            i.positionalArguments[1] as Map<String, dynamic>,
          );
          persistedStorage[i.positionalArguments[0] as String] = payload;
          final List<dynamic> pairingsList =
              (payload['pendingPairings'] as List<dynamic>?) ??
              const <dynamic>[];
          events.add('persist:${pairingsList.join(',')}');
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          events.add('clear_marker');
          persistedStorage.remove(i.positionalArguments[0] as String);
        });
        when(
          pairingStore.getAll,
        ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
        when(() => pairing.disconnect(topic: any(named: 'topic'))).thenAnswer((
          Invocation i,
        ) async {
          final String topic = i.namedArguments[#topic] as String;
          events.add('disconnect:$topic');
          livePairings.removeWhere((PairingInfo p) => p.topic == topic);
        });
        when(() => walletKit.pair(uri: any(named: 'uri'))).thenAnswer((
          _,
        ) async {
          if (!sdkPairStarted.isCompleted) {
            sdkPairStarted.complete();
          }
          await releaseSdkPair.future;
          final PairingInfo created = PairingInfo(
            topic: 'in-flight-p1',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: false,
          );
          livePairings.add(created);
          events.add('sdk_pair_saved:in-flight-p1');
          return created;
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();

        final Future<PairingInfo> pairFuture = service.pair(
          Uri.parse('wc:abc@2?relay-protocol=irn&symKey=def'),
        );
        await sdkPairStarted.future;

        final Future<void> resetFuture = service.disconnectEverything();
        await Future<void>.delayed(Duration.zero);

        // Reset must NOT clear the marker while the admitted SDK pair() call is
        // still in flight.
        expect(events, isNot(contains('clear_marker')));

        releaseSdkPair.complete();
        await expectLater(pairFuture, throwsStateError);
        await resetFuture;

        // The pairing written by the in-flight pair() must be persisted in the
        // reset marker BEFORE being disconnected, and only then is the marker
        // cleared.
        expect(
          events,
          equals(<String>[
            'persist:',
            'sdk_pair_saved:in-flight-p1',
            'persist:in-flight-p1',
            'disconnect:in-flight-p1',
            'clear_marker',
          ]),
        );
        expect(livePairings, isEmpty);
        expect(
          persistedStorage.containsKey(
            Web3WalletService.pendingResetStorageKey,
          ),
          isFalse,
        );
      },
    );

    test('partial reset rejects proposals for affected pairings but does not '
        'block proposals on unaffected pairings', () async {
      final _MockNotificationsBloc mockNotifications = _MockNotificationsBloc();
      when(
        () => mockNotifications.addNotification(any()),
      ).thenAnswer((_) async {});
      sl.registerSingleton<NotificationsBloc>(mockNotifications);
      addTearDown(() async {
        if (sl.isRegistered<NotificationsBloc>()) {
          await sl.unregister<NotificationsBloc>();
        }
      });

      final Map<String, Map<String, dynamic>> persistedStorage =
          <String, Map<String, dynamic>>{
            Web3WalletService.pendingResetStorageKey: <String, dynamic>{
              'pending': true,
              'fullReset': false,
              'pendingPairings': <String>['old-p1'],
            },
          };
      when(() => coreStorage.has(any())).thenAnswer(
        (Invocation i) =>
            persistedStorage.containsKey(i.positionalArguments[0]),
      );
      when(() => coreStorage.get(any())).thenAnswer(
        (Invocation i) => persistedStorage[i.positionalArguments[0]],
      );
      when(() => coreStorage.set(any(), any())).thenAnswer((
        Invocation i,
      ) async {
        persistedStorage[i.positionalArguments[0]
            as String] = Map<String, dynamic>.from(
          i.positionalArguments[1] as Map<String, dynamic>,
        );
      });
      when(
        () => crypto.deleteSymKey('old-p1'),
      ).thenThrow(StateError('keychain temporarily locked'));

      final Web3WalletService service = buildService();
      addTearDown(service.onDispose);
      service.create();
      await service.init();

      final int expiry = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 300;
      const ConnectionMetadata proposer = ConnectionMetadata(
        publicKey: 'peer-pk',
        metadata: PairingMetadata(
          name: 'dApp',
          description: 'Test',
          url: 'https://example.invalid',
        ),
      );

      // Affected pairing 'old-p1' -> rejected immediately by reset guard with
      // USER_REJECTED before namespace validation.
      final ProposalData affectedProposal = ProposalData(
        id: 81,
        expiry: expiry,
        relays: <Relay>[Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL)],
        proposer: proposer,
        requiredNamespaces: <String, RequiredNamespace>{
          'eip155': const RequiredNamespace(
            chains: <String>['eip155:1'],
            methods: <String>['eth_sendTransaction'],
            events: <String>[],
          ),
        },
        optionalNamespaces: const <String, RequiredNamespace>{},
        pairingTopic: 'old-p1',
      );
      onSessionProposal.broadcast(SessionProposalEvent(81, affectedProposal));
      await Future<void>.delayed(Duration.zero);

      final VerificationResult affectedReject = verify(
        () => walletKit.rejectSession(
          id: 81,
          reason: captureAny(named: 'reason'),
        ),
      )..called(1);
      expect(
        (affectedReject.captured.single as ReownSignError).code,
        equals(Errors.getSdkError(Errors.USER_REJECTED).code),
      );

      // Unaffected pairing 'surviving-p2' -> passes the reset guard and enters
      // normal proposal processing (e.g. rejects with UNSUPPORTED_NAMESPACE_KEY
      // instead of being dropped or reset-rejected).
      final ProposalData unaffectedProposal = ProposalData(
        id: 82,
        expiry: expiry,
        relays: <Relay>[Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL)],
        proposer: proposer,
        requiredNamespaces: <String, RequiredNamespace>{
          'eip155': const RequiredNamespace(
            chains: <String>['eip155:1'],
            methods: <String>['eth_sendTransaction'],
            events: <String>[],
          ),
        },
        optionalNamespaces: const <String, RequiredNamespace>{},
        pairingTopic: 'surviving-p2',
      );
      onSessionProposal.broadcast(SessionProposalEvent(82, unaffectedProposal));
      await Future<void>.delayed(Duration.zero);

      final VerificationResult unaffectedReject = verify(
        () => walletKit.rejectSession(
          id: 82,
          reason: captureAny(named: 'reason'),
        ),
      )..called(1);
      expect(
        (unaffectedReject.captured.single as ReownSignError).code,
        equals(Errors.getSdkError(Errors.UNSUPPORTED_NAMESPACE_KEY).code),
      );
    });

    test('finalizeApprovedSession skips reporting a reset-deleted session and '
        'uses the live stored session when still present', () async {
      final _MockNotificationsBloc mockNotifications = _MockNotificationsBloc();
      when(
        () => mockNotifications.addNotification(any()),
      ).thenAnswer((_) async {});
      sl.registerSingleton<NotificationsBloc>(mockNotifications);
      addTearDown(() async {
        if (sl.isRegistered<NotificationsBloc>()) {
          await sl.unregister<NotificationsBloc>();
        }
      });

      final Web3WalletService service = buildService();
      addTearDown(service.onDispose);
      service.create();
      await service.init();

      const PairingMetadata dAppMetadata = PairingMetadata(
        name: 'Test dApp',
        description: 'dApp',
        url: 'https://example.invalid',
      );

      // Case 1: Session was deleted from SDK store by a concurrent reset
      // before approveSession returned its saved SessionData.
      final bool finalizedDeleted = await service.finalizeApprovedSession(
        proposalId: 91,
        approveResponse: ApproveResponse(
          topic: 'reset-deleted-s1',
          session: _buildSession(topic: 'reset-deleted-s1'),
        ),
        dAppMetadata: dAppMetadata,
      );
      expect(finalizedDeleted, isFalse);
      expect(service.sessions.value, isEmpty);
      verifyNever(() => mockNotifications.addNotification(any()));

      // Case 2: Session remains in the SDK store -> uses the live stored
      // record and notifies success.
      activeSessions['live-s2'] = _buildSession(
        topic: 'live-s2',
        selfPublicKey: 'live-store-pk',
      );
      final bool finalizedLive = await service.finalizeApprovedSession(
        proposalId: 92,
        approveResponse: ApproveResponse(
          topic: 'live-s2',
          session: _buildSession(
            topic: 'live-s2',
            selfPublicKey: 'stale-response-pk',
          ),
        ),
        dAppMetadata: dAppMetadata,
      );
      expect(finalizedLive, isTrue);
      expect(service.sessions.value, hasLength(1));
      expect(
        service.sessions.value.single.self.publicKey,
        equals('live-store-pk'),
      );
      verify(() => mockNotifications.addNotification(any())).called(1);
    });

    test('stops stale-pairing cleanup when reset completes and a new pair() '
        'recreates the next orphan topic', () async {
      final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final Map<String, Map<String, dynamic>> persistedStorage =
          <String, Map<String, dynamic>>{};
      final List<PairingInfo> livePairings = <PairingInfo>[
        PairingInfo(
          topic: 'orphan-a',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: false,
        ),
        PairingInfo(
          topic: 'orphan-b',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: false,
        ),
      ];
      final Completer<void> orphanADisconnectStarted = Completer<void>();
      final Completer<void> releaseOrphanADisconnect = Completer<void>();
      int orphanBDisconnects = 0;

      when(() => coreStorage.has(any())).thenAnswer(
        (Invocation i) =>
            persistedStorage.containsKey(i.positionalArguments[0]),
      );
      when(() => coreStorage.get(any())).thenAnswer(
        (Invocation i) => persistedStorage[i.positionalArguments[0]],
      );
      when(() => coreStorage.set(any(), any())).thenAnswer((
        Invocation i,
      ) async {
        persistedStorage[i.positionalArguments[0]
            as String] = Map<String, dynamic>.from(
          i.positionalArguments[1] as Map<String, dynamic>,
        );
      });
      when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
        persistedStorage.remove(i.positionalArguments[0] as String);
      });
      when(
        pairingStore.getAll,
      ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
      when(() => pairing.disconnect(topic: 'orphan-a')).thenAnswer((_) async {
        livePairings.removeWhere((PairingInfo p) => p.topic == 'orphan-a');
        if (!orphanADisconnectStarted.isCompleted) {
          orphanADisconnectStarted.complete();
          await releaseOrphanADisconnect.future;
        }
      });
      when(() => pairing.disconnect(topic: 'orphan-b')).thenAnswer((_) async {
        orphanBDisconnects++;
        livePairings.removeWhere((PairingInfo p) => p.topic == 'orphan-b');
      });
      when(() => walletKit.pair(uri: any(named: 'uri'))).thenAnswer((_) async {
        final PairingInfo recreated = PairingInfo(
          topic: 'orphan-b',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: false,
        );
        livePairings.add(recreated);
        return recreated;
      });

      final Web3WalletService service = buildService();
      addTearDown(service.onDispose);
      service.create();
      await service.init();

      // Old pair() pauses while disconnecting orphan-a (with orphan-b next in
      // its snapshot of stale pairings).
      final Future<PairingInfo> stalePairFuture = service.pair(
        Uri.parse('wc:old@2?relay-protocol=irn&symKey=def'),
      );
      await orphanADisconnectStarted.future;

      // Full reset completes and wipes the old orphan-b (disconnect count = 1).
      await service.disconnectEverything();
      expect(orphanBDisconnects, equals(1));
      expect(livePairings, isEmpty);

      // New post-reset pair() saves a fresh pairing with topic orphan-b.
      final PairingInfo freshPairing = await service.pair(
        Uri.parse('wc:orphan-b@2?relay-protocol=irn&symKey=ghi'),
      );
      expect(freshPairing.topic, equals('orphan-b'));
      expect(livePairings.map((PairingInfo p) => p.topic), <String>[
        'orphan-b',
      ]);

      // Resume old pair(): stale cleanup must stop before disconnecting the
      // recreated orphan-b, and the old pair() call must fail with StateError.
      releaseOrphanADisconnect.complete();
      await expectLater(stalePairFuture, throwsStateError);

      expect(orphanBDisconnects, equals(1));
      expect(livePairings.map((PairingInfo p) => p.topic), <String>[
        'orphan-b',
      ]);
    });

    test(
      'waits for an admitted SDK pair() call before purging its visible '
      'pairing record so delayed symKey and expirer writes are purged',
      () async {
        final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final Map<String, Map<String, dynamic>> persistedStorage =
            <String, Map<String, dynamic>>{};
        final List<PairingInfo> livePairings = <PairingInfo>[];
        final Set<String> storedSymKeys = <String>{};
        final Set<String> storedExpirers = <String>{};
        final Completer<void> recordVisible = Completer<void>();
        final Completer<void> releaseDelayedWrites = Completer<void>();

        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) =>
              persistedStorage.containsKey(i.positionalArguments[0]),
        );
        when(() => coreStorage.get(any())).thenAnswer(
          (Invocation i) => persistedStorage[i.positionalArguments[0]],
        );
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          persistedStorage[i.positionalArguments[0]
              as String] = Map<String, dynamic>.from(
            i.positionalArguments[1] as Map<String, dynamic>,
          );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          persistedStorage.remove(i.positionalArguments[0] as String);
        });
        when(
          pairingStore.getAll,
        ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
        when(() => pairing.disconnect(topic: 'partial-p1')).thenAnswer((
          _,
        ) async {
          livePairings.removeWhere((PairingInfo p) => p.topic == 'partial-p1');
        });
        when(() => crypto.deleteSymKey('partial-p1')).thenAnswer((_) async {
          storedSymKeys.remove('partial-p1');
        });
        when(() => expirer.delete('partial-p1')).thenAnswer((_) async {
          storedExpirers.remove('partial-p1');
        });
        when(() => walletKit.pair(uri: any(named: 'uri'))).thenAnswer((
          _,
        ) async {
          // Reown writes the pairing record BEFORE symKey and expirer.
          final PairingInfo created = PairingInfo(
            topic: 'partial-p1',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: false,
          );
          livePairings.add(created);
          if (!recordVisible.isCompleted) {
            recordVisible.complete();
          }
          await releaseDelayedWrites.future;
          storedSymKeys.add('partial-p1');
          storedExpirers.add('partial-p1');
          return created;
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();

        final Future<PairingInfo> pairFuture = service.pair(
          Uri.parse('wc:partial-p1@2?relay-protocol=irn&symKey=def'),
        );
        await recordVisible.future;

        // Start full reset while the record is visible but symKey/expirer have
        // not been written yet.
        final Future<void> resetFuture = service.disconnectEverything();
        await Future<void>.delayed(Duration.zero);

        // Reset must persist the marker with partial-p1 and wait for pair() to
        // settle BEFORE purging partial-p1 or clearing the marker.
        expect(
          persistedStorage[Web3WalletService
              .pendingResetStorageKey]?['pendingPairings'],
          equals(<String>['partial-p1']),
        );
        verifyNever(() => pairing.disconnect(topic: 'partial-p1'));
        verifyNever(() => crypto.deleteSymKey('partial-p1'));

        // Release pair()'s delayed symKey + expirer writes.
        releaseDelayedWrites.complete();
        await expectLater(pairFuture, throwsStateError);
        await resetFuture;

        expect(livePairings, isEmpty);
        expect(storedSymKeys, isEmpty);
        expect(storedExpirers, isEmpty);
        verify(() => crypto.deleteSymKey('partial-p1')).called(1);
        verify(() => expirer.delete('partial-p1')).called(1);
        expect(
          persistedStorage.containsKey(
            Web3WalletService.pendingResetStorageKey,
          ),
          isFalse,
        );
      },
    );

    test(
      'bounds wait for a hung admitted SDK pair() call, propagates '
      'TimeoutException, and keeps the full-reset marker pending until retry',
      () async {
        final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final Map<String, Map<String, dynamic>> persistedStorage =
            <String, Map<String, dynamic>>{};
        final List<PairingInfo> livePairings = <PairingInfo>[];
        final Set<String> storedSymKeys = <String>{};
        final Completer<void> sdkPairStarted = Completer<void>();
        final Completer<void> releaseHungPair = Completer<void>();

        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) =>
              persistedStorage.containsKey(i.positionalArguments[0]),
        );
        when(() => coreStorage.get(any())).thenAnswer(
          (Invocation i) => persistedStorage[i.positionalArguments[0]],
        );
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          persistedStorage[i.positionalArguments[0]
              as String] = Map<String, dynamic>.from(
            i.positionalArguments[1] as Map<String, dynamic>,
          );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          persistedStorage.remove(i.positionalArguments[0] as String);
        });
        when(
          pairingStore.getAll,
        ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
        when(() => pairing.disconnect(topic: 'hung-p1')).thenAnswer((_) async {
          livePairings.removeWhere((PairingInfo p) => p.topic == 'hung-p1');
        });
        when(() => crypto.deleteSymKey('hung-p1')).thenAnswer((_) async {
          storedSymKeys.remove('hung-p1');
        });
        when(() => walletKit.pair(uri: any(named: 'uri'))).thenAnswer((
          _,
        ) async {
          if (!sdkPairStarted.isCompleted) {
            sdkPairStarted.complete();
          }
          await releaseHungPair.future;
          final PairingInfo created = PairingInfo(
            topic: 'hung-p1',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: false,
          );
          livePairings.add(created);
          storedSymKeys.add('hung-p1');
          return created;
        });

        final Web3WalletService service = Web3WalletService(
          walletKit: walletKit,
          chainResolver: (String _) => nomService,
          inFlightPairWaitTimeout: const Duration(milliseconds: 50),
        );
        addTearDown(() async {
          if (!releaseHungPair.isCompleted) {
            releaseHungPair.complete();
          }
          await service.onDispose();
        });
        service.create();
        await service.init();

        final Future<PairingInfo> hungPairFuture = service.pair(
          Uri.parse('wc:hung-p1@2?relay-protocol=irn&symKey=def'),
        );
        await sdkPairStarted.future;

        // Full reset must time out rather than hanging forever, propagate
        // TimeoutException to the caller, and keep the full-reset marker on
        // disk.
        await expectLater(
          service.disconnectEverything(),
          throwsA(isA<TimeoutException>()),
        );
        expect(
          persistedStorage[Web3WalletService
              .pendingResetStorageKey]?['fullReset'],
          isTrue,
        );

        // New pairings must remain blocked while the timed-out reset is
        // pending.
        await expectLater(
          service.pair(Uri.parse('wc:other@2?relay-protocol=irn&symKey=xyz')),
          throwsStateError,
        );

        // Once the hung pair() settles later and writes hung-p1, a retry sweeps
        // it (including its symKey) and clears the reset marker.
        releaseHungPair.complete();
        await expectLater(hungPairFuture, throwsStateError);

        await service.disconnectEverything();

        expect(livePairings, isEmpty);
        expect(storedSymKeys, isEmpty);
        verify(() => crypto.deleteSymKey('hung-p1')).called(1);
        expect(
          persistedStorage.containsKey(
            Web3WalletService.pendingResetStorageKey,
          ),
          isFalse,
        );
      },
    );

    test(
      'bounds hung relayClient.unsubscribe during pairing purge so full reset '
      'completes and clears the reset marker',
      () async {
        final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final Map<String, Map<String, dynamic>> persistedStorage =
            <String, Map<String, dynamic>>{};
        final List<PairingInfo> livePairings = <PairingInfo>[
          PairingInfo(
            topic: 'unsub-p1',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: true,
          ),
        ];
        final Completer<void> neverCompletingUnsubscribe = Completer<void>();

        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) =>
              persistedStorage.containsKey(i.positionalArguments[0]),
        );
        when(() => coreStorage.get(any())).thenAnswer(
          (Invocation i) => persistedStorage[i.positionalArguments[0]],
        );
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          persistedStorage[i.positionalArguments[0]
              as String] = Map<String, dynamic>.from(
            i.positionalArguments[1] as Map<String, dynamic>,
          );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          persistedStorage.remove(i.positionalArguments[0] as String);
        });
        when(
          pairingStore.getAll,
        ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
        when(() => pairing.disconnect(topic: 'unsub-p1')).thenAnswer((_) async {
          livePairings.clear();
        });
        when(
          () => relayClient.unsubscribe(topic: 'unsub-p1'),
        ).thenAnswer((_) => neverCompletingUnsubscribe.future);

        final Web3WalletService service = Web3WalletService(
          walletKit: walletKit,
          chainResolver: (String _) => nomService,
          inFlightPairWaitTimeout: const Duration(milliseconds: 50),
        );
        addTearDown(() async {
          if (!neverCompletingUnsubscribe.isCompleted) {
            neverCompletingUnsubscribe.complete();
          }
          await service.onDispose();
        });
        service.create();
        await service.init();

        await service.disconnectEverything().timeout(
          const Duration(seconds: 2),
        );

        verify(() => pairing.disconnect(topic: 'unsub-p1')).called(1);
        verify(() => crypto.deleteSymKey('unsub-p1')).called(1);
        verify(() => expirer.delete('unsub-p1')).called(1);
        expect(livePairings, isEmpty);
        expect(
          persistedStorage.containsKey(
            Web3WalletService.pendingResetStorageKey,
          ),
          isFalse,
        );
      },
    );

    test(
      'reset retry disconnects the relay to terminate a hung SDK pair() call, '
      'confirms settlement, sweeps local state, and clears the marker',
      () async {
        final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final Map<String, Map<String, dynamic>> persistedStorage =
            <String, Map<String, dynamic>>{};
        final List<PairingInfo> livePairings = <PairingInfo>[];
        final Set<String> storedSymKeys = <String>{};
        final Completer<void> sdkPairStarted = Completer<void>();
        final Completer<void> relaySubscribeResponse = Completer<void>();

        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) =>
              persistedStorage.containsKey(i.positionalArguments[0]),
        );
        when(() => coreStorage.get(any())).thenAnswer(
          (Invocation i) => persistedStorage[i.positionalArguments[0]],
        );
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          persistedStorage[i.positionalArguments[0]
              as String] = Map<String, dynamic>.from(
            i.positionalArguments[1] as Map<String, dynamic>,
          );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          persistedStorage.remove(i.positionalArguments[0] as String);
        });
        when(
          pairingStore.getAll,
        ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
        when(() => pairing.disconnect(topic: 'stuck-p1')).thenAnswer((_) async {
          // Relay is disconnected during retry recovery, so remote disconnect
          // throws and local purge cleans up the record + symKey + expirer.
          throw StateError('relay disconnected');
        });
        when(() => pairingStore.delete('stuck-p1')).thenAnswer((_) async {
          livePairings.removeWhere((PairingInfo p) => p.topic == 'stuck-p1');
        });
        when(() => crypto.deleteSymKey('stuck-p1')).thenAnswer((_) async {
          storedSymKeys.remove('stuck-p1');
        });
        when(() => relayClient.disconnect()).thenAnswer((_) async {
          // Mirrors Reown RelayClient._disconnect() closing jsonRPC, which
          // immediately fails the unanswered relay subscribe request.
          if (!relaySubscribeResponse.isCompleted) {
            relaySubscribeResponse.completeError(
              StateError('relay socket closed'),
            );
          }
        });
        when(() => walletKit.pair(uri: any(named: 'uri'))).thenAnswer((
          _,
        ) async {
          // Reown writes pairing record and symKey before awaiting relay
          // subscribe.
          final PairingInfo created = PairingInfo(
            topic: 'stuck-p1',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: false,
          );
          livePairings.add(created);
          storedSymKeys.add('stuck-p1');
          if (!sdkPairStarted.isCompleted) {
            sdkPairStarted.complete();
          }
          await relaySubscribeResponse.future;
          return created;
        });

        final Web3WalletService service = Web3WalletService(
          walletKit: walletKit,
          chainResolver: (String _) => nomService,
          inFlightPairWaitTimeout: const Duration(milliseconds: 50),
        );
        addTearDown(() async {
          if (!relaySubscribeResponse.isCompleted) {
            relaySubscribeResponse.complete();
          }
          await service.onDispose();
        });
        service.create();
        await service.init();

        final Future<PairingInfo> hungPairFuture = service.pair(
          Uri.parse('wc:stuck-p1@2?relay-protocol=irn&symKey=def'),
        );
        final Future<void> hungPairExpectation = expectLater(
          hungPairFuture,
          throwsStateError,
        );
        await sdkPairStarted.future;

        // First attempt times out without disconnecting the relay, keeping the
        // durable full-reset marker on disk so the splash flow can retry.
        await expectLater(
          service.disconnectEverything(),
          throwsA(isA<TimeoutException>()),
        );
        verifyNever(() => relayClient.disconnect());
        expect(
          persistedStorage[Web3WalletService
              .pendingResetStorageKey]?['fullReset'],
          isTrue,
        );

        // Retry recovers WITHOUT external intervention by disconnecting the
        // relay to terminate the hung subscribe call, confirming settlement,
        // purging local state + symKey, clearing the marker, and reconnecting.
        await service.disconnectEverything();
        await hungPairExpectation;
        await Future<void>.delayed(Duration.zero);

        verify(() => relayClient.disconnect()).called(1);
        verify(() => relayClient.connect()).called(1);
        verify(() => crypto.deleteSymKey('stuck-p1')).called(1);
        verify(() => expirer.delete('stuck-p1')).called(1);
        expect(livePairings, isEmpty);
        expect(storedSymKeys, isEmpty);
        expect(
          persistedStorage.containsKey(
            Web3WalletService.pendingResetStorageKey,
          ),
          isFalse,
        );
      },
    );

    test(
      'bounds hung live disconnectSession so local purge runs, later sessions '
      'still sweep, and late completion does not corrupt state',
      () async {
        final Map<String, Map<String, dynamic>> persistedStorage =
            <String, Map<String, dynamic>>{};
        final Completer<void> hungDisconnectCompleter = Completer<void>();

        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) =>
              persistedStorage.containsKey(i.positionalArguments[0]),
        );
        when(() => coreStorage.get(any())).thenAnswer(
          (Invocation i) => persistedStorage[i.positionalArguments[0]],
        );
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          persistedStorage[i.positionalArguments[0]
              as String] = Map<String, dynamic>.from(
            i.positionalArguments[1] as Map<String, dynamic>,
          );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          persistedStorage.remove(i.positionalArguments[0] as String);
        });

        activeSessions['hung-s1'] = _buildSession(
          topic: 'hung-s1',
          selfPublicKey: 'pk-hung-1',
        );
        activeSessions['ok-s2'] = _buildSession(
          topic: 'ok-s2',
          selfPublicKey: 'pk-ok-2',
        );
        when(
          () => walletKit.disconnectSession(
            topic: 'hung-s1',
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((_) => hungDisconnectCompleter.future);
        when(() => sessionStore.delete('hung-s1')).thenAnswer((_) async {
          activeSessions.remove('hung-s1');
        });
        when(
          () => walletKit.disconnectSession(
            topic: 'ok-s2',
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((_) async {
          activeSessions.remove('ok-s2');
        });

        final Web3WalletService service = Web3WalletService(
          walletKit: walletKit,
          chainResolver: (String _) => nomService,
          inFlightPairWaitTimeout: const Duration(milliseconds: 50),
        );
        addTearDown(() async {
          if (!hungDisconnectCompleter.isCompleted) {
            hungDisconnectCompleter.complete();
          }
          await service.onDispose();
        });
        service.create();
        await service.init();

        await service.disconnectEverything().timeout(
          const Duration(seconds: 2),
        );

        verify(() => sessionStore.delete('hung-s1')).called(1);
        verify(() => crypto.deleteKeyPair('pk-hung-1')).called(1);
        verify(() => crypto.deleteSymKey('hung-s1')).called(1);
        verify(() => expirer.delete('hung-s1')).called(1);
        verify(
          () => walletKit.disconnectSession(
            topic: 'ok-s2',
            reason: any(named: 'reason'),
          ),
        ).called(1);
        // Should not wait a second timeout on a duplicate unsubscribe for the
        // already timed-out disconnectSession topic.
        verifyNever(() => relayClient.unsubscribe(topic: 'hung-s1'));
        expect(activeSessions, isEmpty);
        expect(
          persistedStorage.containsKey(
            Web3WalletService.pendingResetStorageKey,
          ),
          isFalse,
        );

        // Late completion/error of the timed-out disconnectSession must not
        // throw unhandled errors or disturb newer sessions, and onSessionDelete
        // must still refresh sessions.value from the live SDK store.
        activeSessions['fresh-s3'] = _buildSession(topic: 'fresh-s3');
        onSessionDelete.broadcast(SessionDelete('hung-s1'));
        hungDisconnectCompleter.completeError(StateError('late relay timeout'));
        await Future<void>.delayed(Duration.zero);

        expect(
          service.sessions.value.map((SessionData s) => s.topic),
          equals(<String>['fresh-s3']),
        );
      },
    );

    test(
      'defers topic readmission in pair() while a timed-out relay unsubscribe '
      'is still pending and allows reuse once it settles',
      () async {
        final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final Map<String, Map<String, dynamic>> persistedStorage =
            <String, Map<String, dynamic>>{};
        final List<PairingInfo> livePairings = <PairingInfo>[
          PairingInfo(
            topic: 'reused-p1',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: true,
          ),
        ];
        final Completer<void> pendingUnsubscribe = Completer<void>();

        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) =>
              persistedStorage.containsKey(i.positionalArguments[0]),
        );
        when(() => coreStorage.get(any())).thenAnswer(
          (Invocation i) => persistedStorage[i.positionalArguments[0]],
        );
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          persistedStorage[i.positionalArguments[0]
              as String] = Map<String, dynamic>.from(
            i.positionalArguments[1] as Map<String, dynamic>,
          );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          persistedStorage.remove(i.positionalArguments[0] as String);
        });
        when(
          pairingStore.getAll,
        ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
        when(() => pairing.disconnect(topic: 'reused-p1')).thenAnswer((
          _,
        ) async {
          livePairings.clear();
        });
        when(
          () => relayClient.unsubscribe(topic: 'reused-p1'),
        ).thenAnswer((_) => pendingUnsubscribe.future);
        when(() => walletKit.pair(uri: any(named: 'uri'))).thenAnswer((
          Invocation i,
        ) async {
          final Uri uri = i.namedArguments[#uri] as Uri;
          final String topic = uri.path.split('@').first;
          final PairingInfo created = PairingInfo(
            topic: topic,
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: false,
          );
          livePairings.add(created);
          return created;
        });

        final Web3WalletService service = Web3WalletService(
          walletKit: walletKit,
          chainResolver: (String _) => nomService,
          inFlightPairWaitTimeout: const Duration(milliseconds: 50),
        );
        addTearDown(() async {
          if (!pendingUnsubscribe.isCompleted) {
            pendingUnsubscribe.complete();
          }
          await service.onDispose();
        });
        service.create();
        await service.init();

        // Reset finishes within the timeout bound even while unsubscribe hangs.
        await service.disconnectEverything().timeout(
          const Duration(seconds: 2),
        );

        // Reusing the same topic must be blocked until unsubscribe settles.
        await expectLater(
          service.pair(
            Uri.parse('wc:reused-p1@2?relay-protocol=irn&symKey=def'),
          ),
          throwsStateError,
        );

        // A different topic is unaffected and allowed immediately.
        final PairingInfo other = await service.pair(
          Uri.parse('wc:other-p2@2?relay-protocol=irn&symKey=ghi'),
        );
        expect(other.topic, equals('other-p2'));

        // Once the timed-out unsubscribe settles, reusing reused-p1 succeeds.
        pendingUnsubscribe.complete();
        await Future<void>.delayed(Duration.zero);

        final PairingInfo reused = await service.pair(
          Uri.parse('wc:reused-p1@2?relay-protocol=irn&symKey=def'),
        );
        expect(reused.topic, equals('reused-p1'));
      },
    );

    test('waits for a timed-out recovery relay disconnect to settle before '
        'reconnecting after reset', () async {
      final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final Map<String, Map<String, dynamic>> persistedStorage =
          <String, Map<String, dynamic>>{};
      final List<PairingInfo> livePairings = <PairingInfo>[];
      final Completer<void> sdkPairStarted = Completer<void>();
      final Completer<void> relaySubscribeResponse = Completer<void>();
      final Completer<void> relayDisconnectCompleter = Completer<void>();

      when(() => coreStorage.has(any())).thenAnswer(
        (Invocation i) =>
            persistedStorage.containsKey(i.positionalArguments[0]),
      );
      when(() => coreStorage.get(any())).thenAnswer(
        (Invocation i) => persistedStorage[i.positionalArguments[0]],
      );
      when(() => coreStorage.set(any(), any())).thenAnswer((
        Invocation i,
      ) async {
        persistedStorage[i.positionalArguments[0]
            as String] = Map<String, dynamic>.from(
          i.positionalArguments[1] as Map<String, dynamic>,
        );
      });
      when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
        persistedStorage.remove(i.positionalArguments[0] as String);
      });
      when(
        pairingStore.getAll,
      ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
      when(() => pairing.disconnect(topic: 'slow-close-p1')).thenAnswer((
        _,
      ) async {
        livePairings.clear();
      });
      when(() => relayClient.disconnect()).thenAnswer((_) {
        // Rejects the stuck subscribe request immediately while the socket
        // close future itself takes longer than the timeout to settle.
        if (!relaySubscribeResponse.isCompleted) {
          relaySubscribeResponse.completeError(
            StateError('relay socket closing'),
          );
        }
        return relayDisconnectCompleter.future;
      });
      when(() => walletKit.pair(uri: any(named: 'uri'))).thenAnswer((_) async {
        final PairingInfo created = PairingInfo(
          topic: 'slow-close-p1',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: false,
        );
        livePairings.add(created);
        if (!sdkPairStarted.isCompleted) {
          sdkPairStarted.complete();
        }
        await relaySubscribeResponse.future;
        return created;
      });

      final Web3WalletService service = Web3WalletService(
        walletKit: walletKit,
        chainResolver: (String _) => nomService,
        inFlightPairWaitTimeout: const Duration(milliseconds: 50),
      );
      addTearDown(() async {
        if (!relaySubscribeResponse.isCompleted) {
          relaySubscribeResponse.complete();
        }
        if (!relayDisconnectCompleter.isCompleted) {
          relayDisconnectCompleter.complete();
        }
        await service.onDispose();
      });
      service.create();
      await service.init();

      final Future<PairingInfo> hungPairFuture = service.pair(
        Uri.parse('wc:slow-close-p1@2?relay-protocol=irn&symKey=def'),
      );
      final Future<void> hungPairExpectation = expectLater(
        hungPairFuture,
        throwsStateError,
      );
      await sdkPairStarted.future;

      await expectLater(
        service.disconnectEverything(),
        throwsA(isA<TimeoutException>()),
      );

      // Retry times out awaiting relayClient.disconnect() (50ms), sees pair()
      // already settled, completes the sweep and clears the marker, yet must
      // NOT call relayClient.connect() while disconnect() is still pending.
      await service.disconnectEverything();
      await hungPairExpectation;
      await Future<void>.delayed(Duration.zero);

      verify(() => relayClient.disconnect()).called(1);
      verifyNever(() => relayClient.connect());

      // Once the slow disconnect future finally settles, reconnect runs.
      relayDisconnectCompleter.complete();
      await Future<void>.delayed(Duration.zero);

      verify(() => relayClient.connect()).called(1);
    });

    test('retries unconfirmed reset-marker delete after cache eviction before '
        'throw until delete succeeds', () async {
      final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final Map<String, Map<String, dynamic>> cachedStorage =
          <String, Map<String, dynamic>>{};
      final Map<String, Map<String, dynamic>> diskStorage =
          <String, Map<String, dynamic>>{};
      int remainingDeleteFailures = 2;
      int deleteAttempts = 0;

      when(() => coreStorage.has(any())).thenAnswer(
        (Invocation i) => cachedStorage.containsKey(i.positionalArguments[0]),
      );
      when(
        () => coreStorage.get(any()),
      ).thenAnswer((Invocation i) => cachedStorage[i.positionalArguments[0]]);
      when(() => coreStorage.set(any(), any())).thenAnswer((
        Invocation i,
      ) async {
        final String key = i.positionalArguments[0] as String;
        final Map<String, dynamic> copy = Map<String, dynamic>.from(
          i.positionalArguments[1] as Map<String, dynamic>,
        );
        cachedStorage[key] = copy;
        diskStorage[key] = Map<String, dynamic>.from(copy);
      });
      when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
        final String key = i.positionalArguments[0] as String;
        deleteAttempts++;
        // Simulate SharedPrefsStore.delete evicting from in-memory _map
        // before prefs.remove flushes to disk.
        cachedStorage.remove(key);
        if (remainingDeleteFailures > 0) {
          remainingDeleteFailures--;
          throw StateError('prefs.remove failed after cache eviction');
        }
        diskStorage.remove(key);
      });
      when(() => walletKit.pair(uri: any(named: 'uri'))).thenAnswer(
        (_) async => PairingInfo(
          topic: 'after-clear-p1',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: false,
        ),
      );

      final Web3WalletService service = buildService();
      addTearDown(service.onDispose);
      service.create();
      await service.init();

      // First reset writes marker, sweeps, then fails during marker delete
      // AFTER evicting the key from the in-memory cache.
      await service.disconnectEverything();
      expect(deleteAttempts, equals(1));
      expect(
        cachedStorage.containsKey(Web3WalletService.pendingResetStorageKey),
        isFalse,
      );
      expect(
        diskStorage.containsKey(Web3WalletService.pendingResetStorageKey),
        isTrue,
      );

      // First pair() retry must still invoke delete() unconditionally even
      // though coreStorage.has() returns false, and keep blocking when
      // delete() throws again.
      await expectLater(
        service.pair(
          Uri.parse('wc:after-clear-p1@2?relay-protocol=irn&symKey=def'),
        ),
        throwsStateError,
      );
      expect(deleteAttempts, equals(2));
      expect(
        diskStorage.containsKey(Web3WalletService.pendingResetStorageKey),
        isTrue,
      );
      verifyNever(() => walletKit.pair(uri: any(named: 'uri')));

      // Second pair() retry succeeds once delete() flushes to disk.
      final PairingInfo created = await service.pair(
        Uri.parse('wc:after-clear-p1@2?relay-protocol=irn&symKey=def'),
      );
      expect(created.topic, equals('after-clear-p1'));
      expect(deleteAttempts, equals(3));
      expect(
        diskStorage.containsKey(Web3WalletService.pendingResetStorageKey),
        isFalse,
      );
    });

    test(
      'waits for an admitted approveSession() call during full reset, aborts '
      'approval, and sweeps the newly written session',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        const MethodChannel windowManagerChannel = MethodChannel(
          'window_manager',
        );
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(windowManagerChannel, (
              MethodCall call,
            ) async {
              if (call.method == 'isFocused' || call.method == 'isVisible') {
                return true;
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(windowManagerChannel, null);
        });

        final Map<String, Map<String, dynamic>> persistedStorage =
            <String, Map<String, dynamic>>{};
        final Completer<void> sdkApproveStarted = Completer<void>();
        final Completer<void> releaseSdkApprove = Completer<void>();
        final List<String> events = <String>[];

        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) =>
              persistedStorage.containsKey(i.positionalArguments[0]),
        );
        when(() => coreStorage.get(any())).thenAnswer(
          (Invocation i) => persistedStorage[i.positionalArguments[0]],
        );
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          final Map<String, dynamic> payload = Map<String, dynamic>.from(
            i.positionalArguments[1] as Map<String, dynamic>,
          );
          persistedStorage[i.positionalArguments[0] as String] = payload;
          final List<dynamic> sessionsList =
              (payload['pendingSessions'] as List<dynamic>?) ??
              const <dynamic>[];
          final List<String> topics = sessionsList
              .map(
                (dynamic e) => (e as Map<dynamic, dynamic>)['topic'] as String,
              )
              .toList();
          events.add('persist:${topics.join(',')}');
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          events.add('clear_marker');
          persistedStorage.remove(i.positionalArguments[0] as String);
        });
        when(
          () => walletKit.disconnectSession(
            topic: any(named: 'topic'),
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((Invocation i) async {
          final String topic = i.namedArguments[#topic] as String;
          events.add('disconnect:$topic');
          activeSessions.remove(topic);
        });
        when(
          () => walletKit.approveSession(
            id: any(named: 'id'),
            namespaces: any(named: 'namespaces'),
          ),
        ).thenAnswer((_) async {
          if (!sdkApproveStarted.isCompleted) {
            sdkApproveStarted.complete();
          }
          await releaseSdkApprove.future;
          final SessionData created = _buildSession(
            topic: 'in-flight-s1',
            selfPublicKey: 'pk-in-flight-1',
          );
          activeSessions['in-flight-s1'] = created;
          events.add('sdk_approve_saved:in-flight-s1');
          return ApproveResponse(topic: 'in-flight-s1', session: created);
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();

        final Future<ApproveResponse> approveFuture = service.approveSession(
          id: 501,
          namespaces: const <String, Namespace>{},
          pairingTopic: 'p-501',
        );
        await sdkApproveStarted.future;

        final Future<void> resetFuture = service.disconnectEverything();
        await Future<void>.delayed(Duration.zero);

        expect(events, isNot(contains('clear_marker')));

        releaseSdkApprove.complete();
        await expectLater(approveFuture, throwsStateError);
        await resetFuture;

        expect(
          events,
          equals(<String>[
            'persist:',
            'sdk_approve_saved:in-flight-s1',
            'persist:in-flight-s1',
            'disconnect:in-flight-s1',
            'clear_marker',
          ]),
        );
        expect(activeSessions, isEmpty);
        expect(
          persistedStorage.containsKey(
            Web3WalletService.pendingResetStorageKey,
          ),
          isFalse,
        );
      },
    );

    test('finalizeApprovedSession rejects a pre-reset approval when '
        'resetGeneration has advanced', () async {
      final _MockNotificationsBloc mockNotifications = _MockNotificationsBloc();
      when(
        () => mockNotifications.addNotification(any()),
      ).thenAnswer((_) async {});
      sl.registerSingleton<NotificationsBloc>(mockNotifications);
      addTearDown(() async {
        if (sl.isRegistered<NotificationsBloc>()) {
          await sl.unregister<NotificationsBloc>();
        }
      });

      final Web3WalletService service = buildService();
      addTearDown(service.onDispose);
      service.create();
      await service.init();

      final int preResetGeneration = service.resetGeneration;
      await service.disconnectEverything();

      // Simulate a late session write that landed after reset finished.
      final SessionData lateSession = _buildSession(topic: 'late-s1');
      activeSessions['late-s1'] = lateSession;

      final bool finalized = await service.finalizeApprovedSession(
        proposalId: 601,
        approveResponse: ApproveResponse(
          topic: 'late-s1',
          session: lateSession,
        ),
        dAppMetadata: const PairingMetadata(
          name: 'Test dApp',
          description: 'dApp',
          url: 'https://example.invalid',
        ),
        expectedResetGeneration: preResetGeneration,
      );

      expect(finalized, isFalse);
      expect(service.sessions.value, isEmpty);
      verifyNever(() => mockNotifications.addNotification(any()));
    });

    test('queued disconnectEverything() behind a running partial reset '
        'immediately gates proposals and preserves the reset marker', () async {
      final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final Map<String, Map<String, dynamic>> persistedStorage =
          <String, Map<String, dynamic>>{
            Web3WalletService.pendingResetStorageKey: <String, dynamic>{
              'pending': true,
              'fullReset': false,
              'pendingPairings': <String>['old-p1'],
            },
          };
      final List<PairingInfo> livePairings = <PairingInfo>[
        PairingInfo(
          topic: 'other-p2',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: true,
        ),
      ];
      activeSessions['live-s1'] = _buildSession(topic: 'live-s1');

      final Completer<void> partialCleanupStarted = Completer<void>();
      final Completer<void> releasePartialCleanup = Completer<void>();
      bool failInitialPartialCleanup = true;
      int deleteCallsBeforeFullSweep = 0;
      bool fullSweepStarted = false;

      when(() => coreStorage.has(any())).thenAnswer(
        (Invocation i) =>
            persistedStorage.containsKey(i.positionalArguments[0]),
      );
      when(() => coreStorage.get(any())).thenAnswer(
        (Invocation i) => persistedStorage[i.positionalArguments[0]],
      );
      when(() => coreStorage.set(any(), any())).thenAnswer((
        Invocation i,
      ) async {
        persistedStorage[i.positionalArguments[0]
            as String] = Map<String, dynamic>.from(
          i.positionalArguments[1] as Map<String, dynamic>,
        );
      });
      when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
        if (!fullSweepStarted) {
          deleteCallsBeforeFullSweep++;
        }
        persistedStorage.remove(i.positionalArguments[0] as String);
      });
      when(
        pairingStore.getAll,
      ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
      when(() => pairing.disconnect(topic: any(named: 'topic'))).thenAnswer((
        Invocation i,
      ) async {
        final String topic = i.namedArguments[#topic] as String;
        if (topic == 'other-p2') {
          fullSweepStarted = true;
        }
        livePairings.removeWhere((PairingInfo p) => p.topic == topic);
      });
      when(
        () => walletKit.disconnectSession(
          topic: 'live-s1',
          reason: any(named: 'reason'),
        ),
      ).thenAnswer((_) async {
        fullSweepStarted = true;
        activeSessions.remove('live-s1');
      });
      when(() => crypto.deleteSymKey('old-p1')).thenAnswer((_) async {
        if (failInitialPartialCleanup) {
          failInitialPartialCleanup = false;
          throw StateError('transient keychain lock');
        }
        if (!partialCleanupStarted.isCompleted) {
          partialCleanupStarted.complete();
          await releasePartialCleanup.future;
        }
      });

      final Web3WalletService service = buildService();
      addTearDown(service.onDispose);
      service.create();
      await service.init();

      // Trigger a partial reset retry via pair() and pause it mid-cleanup.
      final Future<PairingInfo> retryingPair = service.pair(
        Uri.parse('wc:retry@2?relay-protocol=irn&symKey=def'),
      );
      final Future<void> retryingPairExpectation = expectLater(
        retryingPair,
        throwsStateError,
      );
      await partialCleanupStarted.future;

      // Queue a full disconnectEverything() behind the running partial reset.
      final Future<void> fullResetFuture = service.disconnectEverything();

      // An incoming proposal on an unrelated pairing must be IMMEDIATELY
      // rejected even while the partial reset is still running.
      final ProposalData proposal = ProposalData(
        id: 701,
        expiry: now + 300,
        relays: <Relay>[Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL)],
        proposer: const ConnectionMetadata(
          publicKey: 'peer-pk',
          metadata: PairingMetadata(
            name: 'dApp',
            description: 'Test',
            url: 'https://example.invalid',
          ),
        ),
        requiredNamespaces: <String, RequiredNamespace>{
          'zenon': const RequiredNamespace(
            chains: <String>['zenon:1'],
            methods: <String>['znn_info'],
            events: <String>['addressChange'],
          ),
        },
        optionalNamespaces: const <String, RequiredNamespace>{},
        pairingTopic: 'other-p2',
      );
      onSessionProposal.broadcast(SessionProposalEvent(701, proposal));
      await Future<void>.delayed(Duration.zero);

      final VerificationResult rejected = verify(
        () => walletKit.rejectSession(
          id: 701,
          reason: captureAny(named: 'reason'),
        ),
      )..called(1);
      expect(
        (rejected.captured.single as ReownSignError).code,
        equals(Errors.getSdkError(Errors.USER_REJECTED).code),
      );
      // Queued full reset must also persist fullReset: true to disk while the
      // partial reset is still running so a crash cannot lose the request.
      expect(
        persistedStorage[Web3WalletService
            .pendingResetStorageKey]?['fullReset'],
        isTrue,
      );

      // Release the partial reset: it must NOT delete the reset marker before
      // the queued full reset sweeps live-s1 and other-p2.
      releasePartialCleanup.complete();
      await fullResetFuture;
      await retryingPairExpectation;

      expect(deleteCallsBeforeFullSweep, equals(0));
      expect(activeSessions, isEmpty);
      expect(livePairings, isEmpty);
      expect(
        persistedStorage.containsKey(Web3WalletService.pendingResetStorageKey),
        isFalse,
      );
    });

    test(
      'does not abort an in-flight pair() when a real unrelated non-full '
      'partial reset runs concurrently, but still aborts if its topic is swept',
      () async {
        final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final Map<String, Map<String, dynamic>> persistedStorage =
            <String, Map<String, dynamic>>{};
        final Completer<void> pairNewStarted = Completer<void>();
        final Completer<void> releasePairNew = Completer<void>();
        final Completer<void> partialCleanupStarted = Completer<void>();
        final Completer<void> releasePartialCleanup = Completer<void>();

        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) =>
              persistedStorage.containsKey(i.positionalArguments[0]),
        );
        when(() => coreStorage.get(any())).thenAnswer(
          (Invocation i) => persistedStorage[i.positionalArguments[0]],
        );
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          persistedStorage[i.positionalArguments[0]
              as String] = Map<String, dynamic>.from(
            i.positionalArguments[1] as Map<String, dynamic>,
          );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          persistedStorage.remove(i.positionalArguments[0] as String);
        });
        when(() => crypto.deleteSymKey('old-p1')).thenAnswer((_) async {
          if (!partialCleanupStarted.isCompleted) {
            partialCleanupStarted.complete();
            await releasePartialCleanup.future;
          }
        });
        when(() => walletKit.pair(uri: any(named: 'uri'))).thenAnswer((
          Invocation i,
        ) async {
          final Uri uri = i.namedArguments[#uri] as Uri;
          final String topic = uri.path.split('@').first;
          if (topic == 'new-p2') {
            if (!pairNewStarted.isCompleted) {
              pairNewStarted.complete();
            }
            await releasePairNew.future;
          }
          return PairingInfo(
            topic: topic,
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: false,
          );
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();

        // Start pair() for 'new-p2' and pause inside walletKit.pair().
        final Future<PairingInfo> pairNewFuture = service.pair(
          Uri.parse('wc:new-p2@2?relay-protocol=irn&symKey=def'),
        );
        await pairNewStarted.future;

        // Trigger a REAL non-full partial reset targeting 'old-p1' via a second
        // pair() call while 'new-p2' is in flight (_isResetting == true).
        persistedStorage[Web3WalletService.pendingResetStorageKey] =
            <String, dynamic>{
              'pending': true,
              'fullReset': false,
              'pendingPairings': <String>['old-p1'],
            };
        final Future<PairingInfo> triggeringPair = service.pair(
          Uri.parse('wc:other-p3@2?relay-protocol=irn&symKey=ghi'),
        );
        await partialCleanupStarted.future;

        // Release 'new-p2' WHILE the partial reset is actively running
        // (_isResetting == true): it must succeed instead of aborting.
        releasePairNew.complete();
        final PairingInfo result = await pairNewFuture;
        expect(result.topic, equals('new-p2'));

        releasePartialCleanup.complete();
        final PairingInfo triggerResult = await triggeringPair;
        expect(triggerResult.topic, equals('other-p3'));

        // Opposite case: if a real partial reset sweeps the SAME topic
        // ('swept-p1') and completes while pair('swept-p1') is in flight,
        // pair('swept-p1') MUST abort via sweptTopicsDuringPair.
        final Completer<void> sweptPairStarted = Completer<void>();
        final Completer<void> releaseSweptPair = Completer<void>();
        when(() => walletKit.pair(uri: any(named: 'uri'))).thenAnswer((
          Invocation i,
        ) async {
          final Uri uri = i.namedArguments[#uri] as Uri;
          final String topic = uri.path.split('@').first;
          if (topic == 'swept-p1') {
            if (!sweptPairStarted.isCompleted) {
              sweptPairStarted.complete();
            }
            await releaseSweptPair.future;
          }
          return PairingInfo(
            topic: topic,
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: false,
          );
        });

        final Future<PairingInfo> sweptPairFuture = service.pair(
          Uri.parse('wc:swept-p1@2?relay-protocol=irn&symKey=jkl'),
        );
        await sweptPairStarted.future;

        persistedStorage[Web3WalletService.pendingResetStorageKey] =
            <String, dynamic>{
              'pending': true,
              'fullReset': false,
              'pendingPairings': <String>['swept-p1'],
            };
        // Complete a real partial reset targeting 'swept-p1' (marker cleared).
        final PairingInfo otherAfterSweep = await service.pair(
          Uri.parse('wc:after-sweep@2?relay-protocol=irn&symKey=mno'),
        );
        expect(otherAfterSweep.topic, equals('after-sweep'));
        expect(
          persistedStorage.containsKey(
            Web3WalletService.pendingResetStorageKey,
          ),
          isFalse,
        );

        releaseSweptPair.complete();
        await expectLater(sweptPairFuture, throwsStateError);
      },
    );

    test('overlapping pair() stale-pairing cleanup does not disconnect a topic '
        'recreated by a concurrent pair()', () async {
      final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final List<PairingInfo> livePairings = <PairingInfo>[
        PairingInfo(
          topic: 'orphan-a',
          expiry: now + 300,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: false,
        ),
        PairingInfo(
          topic: 'orphan-b',
          expiry: now + 300,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: false,
        ),
      ];
      final Completer<void> orphanADisconnectStarted = Completer<void>();
      final Completer<void> releaseOrphanADisconnect = Completer<void>();
      int orphanBDisconnects = 0;

      when(
        pairingStore.getAll,
      ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
      when(() => pairing.disconnect(topic: 'orphan-a')).thenAnswer((_) async {
        livePairings.removeWhere((PairingInfo p) => p.topic == 'orphan-a');
        if (!orphanADisconnectStarted.isCompleted) {
          orphanADisconnectStarted.complete();
          await releaseOrphanADisconnect.future;
        }
      });
      when(() => pairing.disconnect(topic: 'orphan-b')).thenAnswer((_) async {
        orphanBDisconnects++;
        livePairings.removeWhere((PairingInfo p) => p.topic == 'orphan-b');
      });
      when(() => walletKit.pair(uri: any(named: 'uri'))).thenAnswer((
        Invocation i,
      ) async {
        final Uri uri = i.namedArguments[#uri] as Uri;
        final String topic = uri.path.split('@').first;
        final PairingInfo created = PairingInfo(
          topic: topic,
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: false,
        );
        livePairings
          ..removeWhere((PairingInfo p) => p.topic == topic)
          ..add(created);
        return created;
      });

      final Web3WalletService service = buildService();
      addTearDown(service.onDispose);
      service.create();
      await service.init();

      // Call A snapshots [orphan-a, orphan-b] and pauses while disconnecting
      // orphan-a.
      final Future<PairingInfo> callAFuture = service.pair(
        Uri.parse('wc:fresh-a@2?relay-protocol=irn&symKey=111'),
      );
      await orphanADisconnectStarted.future;

      // Call B recreates orphan-b (still inactive until proposal arrives) and
      // completes while Call A is still paused.
      final PairingInfo recreatedB = await service.pair(
        Uri.parse('wc:orphan-b@2?relay-protocol=irn&symKey=222'),
      );
      expect(recreatedB.topic, equals('orphan-b'));
      final int orphanBDisconnectsAfterCallB = orphanBDisconnects;

      // Resume Call A: it must skip the newly recreated orphan-b instead of
      // disconnecting it based on its stale snapshot.
      releaseOrphanADisconnect.complete();
      final PairingInfo createdA = await callAFuture;
      expect(createdA.topic, equals('fresh-a'));

      expect(orphanBDisconnects, equals(orphanBDisconnectsAfterCallB));
      expect(
        livePairings.map((PairingInfo p) => p.topic),
        containsAll(<String>['orphan-b', 'fresh-a']),
      );
    });

    test('overlapping pair() stale-pairing cleanup skips a topic with an '
        'active in-flight pair() call', () async {
      final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final List<PairingInfo> livePairings = <PairingInfo>[
        PairingInfo(
          topic: 'orphan-a',
          expiry: now + 300,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: false,
        ),
        PairingInfo(
          topic: 'orphan-c',
          expiry: now + 300,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: false,
        ),
      ];
      final Completer<void> orphanADisconnectStarted = Completer<void>();
      final Completer<void> releaseOrphanADisconnect = Completer<void>();
      final Completer<void> callCPairStarted = Completer<void>();
      final Completer<void> releaseCallCPair = Completer<void>();
      int orphanCDisconnects = 0;

      when(
        pairingStore.getAll,
      ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
      when(() => pairing.disconnect(topic: 'orphan-a')).thenAnswer((_) async {
        livePairings.removeWhere((PairingInfo p) => p.topic == 'orphan-a');
        if (!orphanADisconnectStarted.isCompleted) {
          orphanADisconnectStarted.complete();
          await releaseOrphanADisconnect.future;
        }
      });
      when(() => pairing.disconnect(topic: 'orphan-c')).thenAnswer((_) async {
        orphanCDisconnects++;
        livePairings.removeWhere((PairingInfo p) => p.topic == 'orphan-c');
      });
      when(() => walletKit.pair(uri: any(named: 'uri'))).thenAnswer((
        Invocation i,
      ) async {
        final Uri uri = i.namedArguments[#uri] as Uri;
        final String topic = uri.path.split('@').first;
        final PairingInfo created = PairingInfo(
          topic: topic,
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: false,
        );
        livePairings
          ..removeWhere((PairingInfo p) => p.topic == topic)
          ..add(created);
        if (topic == 'orphan-c') {
          if (!callCPairStarted.isCompleted) {
            callCPairStarted.complete();
          }
          await releaseCallCPair.future;
        }
        return created;
      });

      final Web3WalletService service = buildService();
      addTearDown(service.onDispose);
      service.create();
      await service.init();

      final Future<PairingInfo> callAFuture = service.pair(
        Uri.parse('wc:fresh-a@2?relay-protocol=irn&symKey=111'),
      );
      await orphanADisconnectStarted.future;

      final Future<PairingInfo> callCFuture = service.pair(
        Uri.parse('wc:orphan-c@2?relay-protocol=irn&symKey=333'),
      );
      await callCPairStarted.future;
      final int orphanCDisconnectsAfterCallCStart = orphanCDisconnects;

      releaseOrphanADisconnect.complete();
      final PairingInfo createdA = await callAFuture;
      expect(createdA.topic, equals('fresh-a'));

      releaseCallCPair.complete();
      final PairingInfo createdC = await callCFuture;
      expect(createdC.topic, equals('orphan-c'));

      expect(orphanCDisconnects, equals(orphanCDisconnectsAfterCallCStart));
      expect(
        livePairings.map((PairingInfo p) => p.topic),
        containsAll(<String>['orphan-c', 'fresh-a']),
      );
    });

    test(
      'preserves relay reconnect flag when a second reset starts while '
      'recovery disconnect is pending and awaits reconnect before pair()',
      () async {
        final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final Map<String, Map<String, dynamic>> persistedStorage =
            <String, Map<String, dynamic>>{};
        final List<PairingInfo> livePairings = <PairingInfo>[];
        final Completer<void> sdkPairStarted = Completer<void>();
        final Completer<void> relaySubscribeResponse = Completer<void>();
        final Completer<void> relayDisconnectCompleter = Completer<void>();
        final Completer<void> secondResetWriteStarted = Completer<void>();
        final Completer<void> releaseSecondResetWrite = Completer<void>();
        final Completer<void> relayConnectCompleter = Completer<void>();
        bool holdNextMarkerWrite = false;
        bool walletKitPairCalledAfterReset = false;

        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) =>
              persistedStorage.containsKey(i.positionalArguments[0]),
        );
        when(() => coreStorage.get(any())).thenAnswer(
          (Invocation i) => persistedStorage[i.positionalArguments[0]],
        );
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          persistedStorage[i.positionalArguments[0]
              as String] = Map<String, dynamic>.from(
            i.positionalArguments[1] as Map<String, dynamic>,
          );
          if (holdNextMarkerWrite) {
            holdNextMarkerWrite = false;
            if (!secondResetWriteStarted.isCompleted) {
              secondResetWriteStarted.complete();
            }
            await releaseSecondResetWrite.future;
          }
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          persistedStorage.remove(i.positionalArguments[0] as String);
        });
        when(
          pairingStore.getAll,
        ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
        when(() => pairing.disconnect(topic: 'hung-r1')).thenAnswer((_) async {
          livePairings.clear();
        });
        when(() => relayClient.disconnect()).thenAnswer((_) {
          if (!relaySubscribeResponse.isCompleted) {
            relaySubscribeResponse.completeError(
              StateError('relay socket closing'),
            );
          }
          return relayDisconnectCompleter.future;
        });
        when(
          () => relayClient.connect(),
        ).thenAnswer((_) => relayConnectCompleter.future);
        when(() => walletKit.pair(uri: any(named: 'uri'))).thenAnswer((
          Invocation i,
        ) async {
          final Uri uri = i.namedArguments[#uri] as Uri;
          final String topic = uri.path.split('@').first;
          final PairingInfo created = PairingInfo(
            topic: topic,
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: false,
          );
          if (topic == 'hung-r1') {
            livePairings.add(created);
            if (!sdkPairStarted.isCompleted) {
              sdkPairStarted.complete();
            }
            await relaySubscribeResponse.future;
          } else {
            walletKitPairCalledAfterReset = true;
          }
          return created;
        });

        final Web3WalletService service = Web3WalletService(
          walletKit: walletKit,
          chainResolver: (String _) => nomService,
          inFlightPairWaitTimeout: const Duration(milliseconds: 50),
        );
        addTearDown(() async {
          if (!relaySubscribeResponse.isCompleted) {
            relaySubscribeResponse.complete();
          }
          if (!relayDisconnectCompleter.isCompleted) {
            relayDisconnectCompleter.complete();
          }
          if (!releaseSecondResetWrite.isCompleted) {
            releaseSecondResetWrite.complete();
          }
          if (!relayConnectCompleter.isCompleted) {
            relayConnectCompleter.complete();
          }
          await service.onDispose();
        });
        service.create();
        await service.init();

        final Future<PairingInfo> hungPairFuture = service.pair(
          Uri.parse('wc:hung-r1@2?relay-protocol=irn&symKey=def'),
        );
        final Future<void> hungPairExpectation = expectLater(
          hungPairFuture,
          throwsStateError,
        );
        await sdkPairStarted.future;

        await expectLater(
          service.disconnectEverything(),
          throwsA(isA<TimeoutException>()),
        );

        // Recovery reset completes while relayClient.disconnect() is still
        // pending, leaving _reconnectRelayAfterRecovery waiting on it.
        await service.disconnectEverything();
        await hungPairExpectation;
        await Future<void>.delayed(Duration.zero);
        verifyNever(() => relayClient.connect());

        // Start a second disconnectEverything() while recovery disconnect is
        // still pending, and let recovery disconnect settle mid-reset.
        holdNextMarkerWrite = true;
        final Future<void> secondResetFuture = service.disconnectEverything();
        await secondResetWriteStarted.future;

        relayDisconnectCompleter.complete();
        await Future<void>.delayed(Duration.zero);
        // Must NOT reconnect while the second reset is active.
        verifyNever(() => relayClient.connect());

        // Once the second reset completes, it must reconnect the relay because
        // _needsRelayReconnectAfterRecovery was preserved.
        releaseSecondResetWrite.complete();
        await secondResetFuture;
        await Future<void>.delayed(Duration.zero);
        verify(() => relayClient.connect()).called(1);

        // A pair() started while relayClient.connect() is still in flight must
        // await reconnection before calling walletKit.pair().
        final Future<PairingInfo> postResetPair = service.pair(
          Uri.parse('wc:after-reconnect@2?relay-protocol=irn&symKey=xyz'),
        );
        await Future<void>.delayed(Duration.zero);
        expect(walletKitPairCalledAfterReset, isFalse);

        relayConnectCompleter.complete();
        final PairingInfo created = await postResetPair;
        expect(created.topic, equals('after-reconnect'));
        expect(walletKitPairCalledAfterReset, isTrue);
      },
    );

    test(
      'bounds hung disconnectSession in _disconnectUnsupportedSessions so '
      'init() completes, purges locally, and drains pending requests',
      () async {
        final Completer<void> hungUnsupportedDisconnect = Completer<void>();
        activeSessions['bad-hung'] = _buildSession(
          topic: 'bad-hung',
          chainId: 'zenon:42',
          selfPublicKey: 'pk-bad-hung',
        );
        activeSessions['good-s1'] = _buildSession(topic: 'good-s1');
        pendingRequests['901'] = const SessionRequest(
          id: 901,
          topic: 'good-s1',
          method: 'znn_info',
          chainId: 'zenon:1',
          params: null,
          verifyContext: VerifyContext(
            origin: 'https://example.invalid',
            validation: Validation.VALID,
            verifyUrl: '',
          ),
        );

        when(
          () => walletKit.disconnectSession(
            topic: 'bad-hung',
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((_) => hungUnsupportedDisconnect.future);
        when(() => sessionStore.delete('bad-hung')).thenAnswer((_) async {
          activeSessions.remove('bad-hung');
        });
        when(
          () => nomService.handleZnnInfo(
            'good-s1',
            null,
            requestId: 901,
            verifyContext: any(named: 'verifyContext'),
          ),
        ).thenAnswer((_) async => <String, dynamic>{'address': 'z1...'});

        final Web3WalletService service = Web3WalletService(
          walletKit: walletKit,
          chainResolver: (String _) => nomService,
          inFlightPairWaitTimeout: const Duration(milliseconds: 50),
        );
        addTearDown(() async {
          if (!hungUnsupportedDisconnect.isCompleted) {
            hungUnsupportedDisconnect.complete();
          }
          await service.onDispose();
        });
        service.create();

        await service.init().timeout(const Duration(seconds: 2));
        await Future<void>.delayed(Duration.zero);

        verify(() => sessionStore.delete('bad-hung')).called(1);
        verify(() => crypto.deleteKeyPair('pk-bad-hung')).called(1);
        verify(() => crypto.deleteSymKey('bad-hung')).called(1);
        verify(() => expirer.delete('bad-hung')).called(1);
        verifyNever(() => relayClient.unsubscribe(topic: 'bad-hung'));
        expect(activeSessions.keys, equals(<String>['good-s1']));
        verify(
          () => walletKit.respondSessionRequest(
            topic: 'good-s1',
            response: any(named: 'response'),
          ),
        ).called(1);
      },
    );

    test(
      'bounds hung single-session disconnectSession with local purge fallback '
      'and rethrows if local purge fails',
      () async {
        final Completer<void> hungSingleDisconnect = Completer<void>();
        activeSessions['single-hung'] = _buildSession(
          topic: 'single-hung',
          selfPublicKey: 'pk-single-hung',
        );
        activeSessions['single-purge-fail'] = _buildSession(
          topic: 'single-purge-fail',
          selfPublicKey: 'pk-single-fail',
        );

        when(
          () => walletKit.disconnectSession(
            topic: 'single-hung',
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((_) => hungSingleDisconnect.future);
        when(() => sessionStore.delete('single-hung')).thenAnswer((_) async {
          activeSessions.remove('single-hung');
        });
        when(
          () => walletKit.disconnectSession(
            topic: 'single-purge-fail',
            reason: any(named: 'reason'),
          ),
        ).thenThrow(StateError('relay offline'));
        when(
          () => sessionStore.delete('single-purge-fail'),
        ).thenThrow(StateError('storage write error'));

        final Web3WalletService service = Web3WalletService(
          walletKit: walletKit,
          chainResolver: (String _) => nomService,
          inFlightPairWaitTimeout: const Duration(milliseconds: 50),
        );
        addTearDown(() async {
          if (!hungSingleDisconnect.isCompleted) {
            hungSingleDisconnect.complete();
          }
          await service.onDispose();
        });
        service.create();
        await service.init();

        await service
            .disconnectSession(topic: 'single-hung')
            .timeout(const Duration(seconds: 2));

        verify(() => sessionStore.delete('single-hung')).called(1);
        verify(() => crypto.deleteKeyPair('pk-single-hung')).called(1);
        verify(() => crypto.deleteSymKey('single-hung')).called(1);
        verify(() => expirer.delete('single-hung')).called(1);
        verifyNever(() => relayClient.unsubscribe(topic: 'single-hung'));
        expect(
          service.sessions.value.map((SessionData s) => s.topic),
          equals(<String>['single-purge-fail']),
        );

        await expectLater(
          service.disconnectSession(topic: 'single-purge-fail'),
          throwsStateError,
        );
      },
    );

    test(
      'full reset shares a single relay timeout budget across many hung '
      'sessions and pairings instead of waiting N * timeout serially',
      () async {
        final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final Map<String, Map<String, dynamic>> persistedStorage =
            <String, Map<String, dynamic>>{};
        final List<PairingInfo> livePairings = <PairingInfo>[];
        final List<Completer<void>> hungOps = <Completer<void>>[];

        for (int i = 0; i < 6; i++) {
          final String sTopic = 'hung-s-$i';
          activeSessions[sTopic] = _buildSession(
            topic: sTopic,
            selfPublicKey: 'pk-$i',
          );
          final String pTopic = 'hung-p-$i';
          livePairings.add(
            PairingInfo(
              topic: pTopic,
              expiry: now + 3600,
              relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
              active: true,
            ),
          );
        }

        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) =>
              persistedStorage.containsKey(i.positionalArguments[0]),
        );
        when(() => coreStorage.get(any())).thenAnswer(
          (Invocation i) => persistedStorage[i.positionalArguments[0]],
        );
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          persistedStorage[i.positionalArguments[0]
              as String] = Map<String, dynamic>.from(
            i.positionalArguments[1] as Map<String, dynamic>,
          );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          persistedStorage.remove(i.positionalArguments[0] as String);
        });
        when(
          pairingStore.getAll,
        ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
        int disconnectStarts = 0;
        when(
          () => walletKit.disconnectSession(
            topic: any(named: 'topic'),
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((_) {
          disconnectStarts++;
          final Completer<void> c = Completer<void>();
          hungOps.add(c);
          return c.future;
        });
        when(() => sessionStore.delete(any())).thenAnswer((Invocation i) async {
          // By the time the first local purge runs, all 6 remote disconnects
          // must have already been launched concurrently in parallel.
          expect(disconnectStarts, equals(6));
          activeSessions.remove(i.positionalArguments[0] as String);
        });
        when(() => pairing.disconnect(topic: any(named: 'topic'))).thenAnswer((
          Invocation i,
        ) async {
          final String topic = i.namedArguments[#topic] as String;
          livePairings.removeWhere((PairingInfo p) => p.topic == topic);
        });
        when(() => pairingStore.delete(any())).thenAnswer((Invocation i) async {
          final String topic = i.positionalArguments[0] as String;
          livePairings.removeWhere((PairingInfo p) => p.topic == topic);
        });
        when(
          () => relayClient.unsubscribe(topic: any(named: 'topic')),
        ).thenAnswer((_) {
          final Completer<void> c = Completer<void>();
          hungOps.add(c);
          return c.future;
        });

        final Web3WalletService service = Web3WalletService(
          walletKit: walletKit,
          chainResolver: (String _) => nomService,
          inFlightPairWaitTimeout: const Duration(milliseconds: 80),
        );
        addTearDown(() async {
          for (final Completer<void> c in hungOps) {
            if (!c.isCompleted) {
              c.complete();
            }
          }
          await service.onDispose();
        });
        service.create();
        await service.init();

        final Stopwatch sw = Stopwatch()..start();
        await service.disconnectEverything();
        sw.stop();

        // 12 hung items serially would take >= 960ms; under a single shared
        // 80ms budget it completes well below 500ms.
        expect(sw.elapsedMilliseconds, lessThan(500));
        expect(activeSessions, isEmpty);
        expect(livePairings, isEmpty);
        expect(
          persistedStorage.containsKey(
            Web3WalletService.pendingResetStorageKey,
          ),
          isFalse,
        );
      },
    );

    test(
      'refreshes sessions.value on late onSessionDelete even while timed-out '
      'disconnectSession operation is still tracked',
      () async {
        final Completer<void> hungDisconnect = Completer<void>();
        activeSessions['stale-s1'] = _buildSession(
          topic: 'stale-s1',
          selfPublicKey: 'pk-stale-1',
        );

        when(
          () => walletKit.disconnectSession(
            topic: 'stale-s1',
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((_) => hungDisconnect.future);
        // Simulate local purge failing so stale-s1 remains in activeSessions
        // and service.sessions.value after disconnectSession times out.
        when(
          () => sessionStore.delete('stale-s1'),
        ).thenThrow(StateError('local delete failed'));

        final Web3WalletService service = Web3WalletService(
          walletKit: walletKit,
          chainResolver: (String _) => nomService,
          inFlightPairWaitTimeout: const Duration(milliseconds: 50),
        );
        addTearDown(() async {
          if (!hungDisconnect.isCompleted) {
            hungDisconnect.complete();
          }
          await service.onDispose();
        });
        service.create();
        await service.init();

        await expectLater(
          service.disconnectSession(topic: 'stale-s1'),
          throwsA(isA<TimeoutException>()),
        );
        expect(
          service.sessions.value.map((SessionData s) => s.topic),
          equals(<String>['stale-s1']),
        );

        // Late SDK _deleteSession removes the session from the store and
        // broadcasts onSessionDelete BEFORE hungDisconnect completes.
        activeSessions.remove('stale-s1');
        onSessionDelete.broadcast(SessionDelete('stale-s1'));

        expect(service.sessions.value, isEmpty);

        hungDisconnect.complete();
        await Future<void>.delayed(Duration.zero);
        expect(service.sessions.value, isEmpty);
      },
    );

    test(
      'bounds wait for a hung approveSession() call and recovers on retry by '
      'disconnecting the relay, sweeping the session, and reconnecting',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        const MethodChannel windowManagerChannel = MethodChannel(
          'window_manager',
        );
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(windowManagerChannel, (
              MethodCall call,
            ) async {
              if (call.method == 'isFocused' || call.method == 'isVisible') {
                return true;
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(windowManagerChannel, null);
        });

        final Map<String, Map<String, dynamic>> persistedStorage =
            <String, Map<String, dynamic>>{};
        final Completer<void> sdkApproveStarted = Completer<void>();
        final Completer<void> relaySubscribeResponse = Completer<void>();

        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) =>
              persistedStorage.containsKey(i.positionalArguments[0]),
        );
        when(() => coreStorage.get(any())).thenAnswer(
          (Invocation i) => persistedStorage[i.positionalArguments[0]],
        );
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          persistedStorage[i.positionalArguments[0]
              as String] = Map<String, dynamic>.from(
            i.positionalArguments[1] as Map<String, dynamic>,
          );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          persistedStorage.remove(i.positionalArguments[0] as String);
        });
        when(() => relayClient.disconnect()).thenAnswer((_) async {
          if (!relaySubscribeResponse.isCompleted) {
            relaySubscribeResponse.completeError(
              StateError('relay socket closed'),
            );
          }
        });
        when(
          () => walletKit.disconnectSession(
            topic: 'stuck-s1',
            reason: any(named: 'reason'),
          ),
        ).thenThrow(StateError('relay disconnected'));
        when(() => sessionStore.delete('stuck-s1')).thenAnswer((_) async {
          activeSessions.remove('stuck-s1');
        });
        when(
          () => walletKit.approveSession(
            id: any(named: 'id'),
            namespaces: any(named: 'namespaces'),
          ),
        ).thenAnswer((_) async {
          final SessionData created = _buildSession(
            topic: 'stuck-s1',
            selfPublicKey: 'pk-stuck-s1',
          );
          activeSessions['stuck-s1'] = created;
          if (!sdkApproveStarted.isCompleted) {
            sdkApproveStarted.complete();
          }
          await relaySubscribeResponse.future;
          return ApproveResponse(topic: 'stuck-s1', session: created);
        });

        final Web3WalletService service = Web3WalletService(
          walletKit: walletKit,
          chainResolver: (String _) => nomService,
          inFlightPairWaitTimeout: const Duration(milliseconds: 50),
        );
        addTearDown(() async {
          if (!relaySubscribeResponse.isCompleted) {
            relaySubscribeResponse.complete();
          }
          await service.onDispose();
        });
        service.create();
        await service.init();

        final Future<ApproveResponse> hungApprove = service.approveSession(
          id: 801,
          namespaces: const <String, Namespace>{},
          pairingTopic: 'p-801',
        );
        final Future<void> hungApproveExpectation = expectLater(
          hungApprove,
          throwsStateError,
        );
        await sdkApproveStarted.future;

        await expectLater(
          service.disconnectEverything(),
          throwsA(isA<TimeoutException>()),
        );
        verifyNever(() => relayClient.disconnect());
        expect(
          persistedStorage[Web3WalletService
              .pendingResetStorageKey]?['fullReset'],
          isTrue,
        );

        await service.disconnectEverything();
        await hungApproveExpectation;
        await Future<void>.delayed(Duration.zero);

        verify(() => relayClient.disconnect()).called(1);
        verify(() => relayClient.connect()).called(1);
        verify(() => crypto.deleteKeyPair('pk-stuck-s1')).called(1);
        verify(() => crypto.deleteSymKey('stuck-s1')).called(1);
        verify(() => expirer.delete('stuck-s1')).called(1);
        expect(activeSessions, isEmpty);
        expect(
          persistedStorage.containsKey(
            Web3WalletService.pendingResetStorageKey,
          ),
          isFalse,
        );
      },
    );

    test('pair() waits for an in-flight stale-pairing disconnect on the same '
        'topic so cleanup cannot delete the newly created pairing', () async {
      final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final List<PairingInfo> livePairings = <PairingInfo>[
        PairingInfo(
          topic: 'race-topic',
          expiry: now + 300,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: false,
        ),
      ];
      final Completer<void> disconnectStarted = Completer<void>();
      final Completer<void> releaseDisconnect = Completer<void>();
      bool walletKitPairStartedForRaceTopic = false;

      when(
        pairingStore.getAll,
      ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
      when(() => pairing.disconnect(topic: 'race-topic')).thenAnswer((_) async {
        if (!disconnectStarted.isCompleted) {
          disconnectStarted.complete();
          await releaseDisconnect.future;
        }
        // Mirrors Reown deleting the topic AFTER awaiting _isValidDisconnect.
        livePairings.removeWhere((PairingInfo p) => p.topic == 'race-topic');
      });
      when(() => walletKit.pair(uri: any(named: 'uri'))).thenAnswer((
        Invocation i,
      ) async {
        final Uri uri = i.namedArguments[#uri] as Uri;
        final String topic = uri.path.split('@').first;
        if (topic == 'race-topic') {
          walletKitPairStartedForRaceTopic = true;
        }
        final PairingInfo created = PairingInfo(
          topic: topic,
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: false,
        );
        livePairings
          ..removeWhere((PairingInfo p) => p.topic == topic)
          ..add(created);
        return created;
      });

      final Web3WalletService service = buildService();
      addTearDown(service.onDispose);
      service.create();
      await service.init();

      // Call A starts stale-pairing disconnect for 'race-topic' and pauses
      // mid-disconnect (before Reown removes 'race-topic' from pairings).
      final Future<PairingInfo> callAFuture = service.pair(
        Uri.parse('wc:other-a@2?relay-protocol=irn&symKey=111'),
      );
      await disconnectStarted.future;

      // Call B attempts to pair 'race-topic' while Call A's disconnect is
      // still in flight: Call B must wait for Call A's disconnect to settle
      // BEFORE invoking walletKit.pair('race-topic').
      final Future<PairingInfo> callBFuture = service.pair(
        Uri.parse('wc:race-topic@2?relay-protocol=irn&symKey=222'),
      );
      await Future<void>.delayed(Duration.zero);
      expect(walletKitPairStartedForRaceTopic, isFalse);

      releaseDisconnect.complete();
      await callAFuture;
      final PairingInfo createdB = await callBFuture;
      expect(createdB.topic, equals('race-topic'));
      expect(walletKitPairStartedForRaceTopic, isTrue);
      expect(
        livePairings.map((PairingInfo p) => p.topic),
        contains('race-topic'),
      );
    });

    test(
      'starts the shared relay sweep budget lazily after in-flight pair() '
      'settlement so session disconnects still get the full timeout budget',
      () async {
        final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final Map<String, Map<String, dynamic>> persistedStorage =
            <String, Map<String, dynamic>>{};
        final Completer<void> sdkPairStarted = Completer<void>();
        bool sessionDisconnectCompletedRemotely = false;

        activeSessions['slow-ok-s1'] = _buildSession(
          topic: 'slow-ok-s1',
          selfPublicKey: 'pk-slow-ok',
        );

        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) =>
              persistedStorage.containsKey(i.positionalArguments[0]),
        );
        when(() => coreStorage.get(any())).thenAnswer(
          (Invocation i) => persistedStorage[i.positionalArguments[0]],
        );
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          persistedStorage[i.positionalArguments[0]
              as String] = Map<String, dynamic>.from(
            i.positionalArguments[1] as Map<String, dynamic>,
          );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          persistedStorage.remove(i.positionalArguments[0] as String);
        });
        when(() => walletKit.pair(uri: any(named: 'uri'))).thenAnswer((
          _,
        ) async {
          if (!sdkPairStarted.isCompleted) {
            sdkPairStarted.complete();
          }
          // Consumes most of a single 300ms timeout before settling.
          await Future<void>.delayed(const Duration(milliseconds: 220));
          return PairingInfo(
            topic: 'slow-pair',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: false,
          );
        });
        when(
          () => walletKit.disconnectSession(
            topic: 'slow-ok-s1',
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((_) async {
          // Takes 160ms: would time out if the 300ms budget had started before
          // waiting 220ms on the in-flight pair() call (220 + 160 = 380ms >
          // 300ms), while leaving 140ms of CI headroom when lazy.
          await Future<void>.delayed(const Duration(milliseconds: 160));
          activeSessions.remove('slow-ok-s1');
          sessionDisconnectCompletedRemotely = true;
        });

        final Web3WalletService service = Web3WalletService(
          walletKit: walletKit,
          chainResolver: (String _) => nomService,
          inFlightPairWaitTimeout: const Duration(milliseconds: 300),
        );
        addTearDown(service.onDispose);
        service.create();
        await service.init();

        final Future<PairingInfo> slowPair = service.pair(
          Uri.parse('wc:slow-pair@2?relay-protocol=irn&symKey=def'),
        );
        final Future<void> slowPairExpectation = expectLater(
          slowPair,
          throwsStateError,
        );
        await sdkPairStarted.future;

        await service.disconnectEverything();
        await slowPairExpectation;

        expect(sessionDisconnectCompletedRemotely, isTrue);
        verifyNever(() => sessionStore.delete('slow-ok-s1'));
        expect(activeSessions, isEmpty);
      },
    );

    test(
      'registers requested topic before pre-pair awaits so a concurrent '
      'stale-pairing cleanup resuming mid-microtask cannot delete it',
      () async {
        final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final List<PairingInfo> livePairings = <PairingInfo>[
          PairingInfo(
            topic: 'orphan-x',
            expiry: now + 300,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: false,
          ),
          PairingInfo(
            topic: 'topic-t',
            expiry: now + 300,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: false,
          ),
        ];
        final Completer<void> orphanXDisconnectStarted = Completer<void>();
        final Completer<void> releaseOrphanXDisconnect = Completer<void>();
        final Completer<void> topicTDisconnectFinish = Completer<void>();
        bool protectTopicTWithProposal = true;
        bool releaseOrphanXOnNextReload = false;
        int topicTDisconnectCalls = 0;

        when(pairingStore.getAll).thenAnswer((_) {
          // _cleanupStalePairings ends with _reloadStores(), which calls
          // pairingStore.getAll(). Schedule two microtasks later so Call B
          // resumes from _cleanupStalePairings and is yielding inside its
          // pre-pair awaits (_awaitPendingRecoveryRelayReconnect /
          // _awaitInFlightStaleCleanupDisconnects) when Call A wakes up and
          // advances to topic-t.
          if (releaseOrphanXOnNextReload &&
              !releaseOrphanXDisconnect.isCompleted) {
            releaseOrphanXOnNextReload = false;
            scheduleMicrotask(
              () => scheduleMicrotask(() {
                protectTopicTWithProposal = false;
                if (!releaseOrphanXDisconnect.isCompleted) {
                  releaseOrphanXDisconnect.complete();
                }
              }),
            );
          }
          return List<PairingInfo>.from(livePairings);
        });
        when(() => walletKit.getPendingSessionProposals()).thenAnswer((_) {
          if (!protectTopicTWithProposal) {
            return const <String, ProposalData>{};
          }
          // Call B skips topic-t during its own cleanup; mark next getAll()
          // (_reloadStores() at end of Call B's cleanup) to release Call A.
          if (orphanXDisconnectStarted.isCompleted) {
            releaseOrphanXOnNextReload = true;
          }
          return <String, ProposalData>{
            '99': ProposalData(
              id: 99,
              expiry: now + 300,
              relays: <Relay>[Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL)],
              proposer: const ConnectionMetadata(
                publicKey: 'peer',
                metadata: PairingMetadata(
                  name: 'dApp',
                  description: 'desc',
                  url: 'https://example.invalid',
                ),
              ),
              requiredNamespaces: const <String, RequiredNamespace>{},
              optionalNamespaces: const <String, RequiredNamespace>{},
              pairingTopic: 'topic-t',
            ),
          };
        });
        when(() => pairing.disconnect(topic: 'orphan-x')).thenAnswer((_) async {
          livePairings.removeWhere((PairingInfo p) => p.topic == 'orphan-x');
          if (!orphanXDisconnectStarted.isCompleted) {
            orphanXDisconnectStarted.complete();
            await releaseOrphanXDisconnect.future;
          }
        });
        when(() => pairing.disconnect(topic: 'topic-t')).thenAnswer((_) async {
          topicTDisconnectCalls++;
          await topicTDisconnectFinish.future;
          livePairings.removeWhere((PairingInfo p) => p.topic == 'topic-t');
        });
        when(() => walletKit.pair(uri: any(named: 'uri'))).thenAnswer((
          Invocation i,
        ) async {
          final Uri uri = i.namedArguments[#uri] as Uri;
          final String topic = uri.path.split('@').first;
          if (topic == 'topic-t') {
            expect(releaseOrphanXDisconnect.isCompleted, isTrue);
          }
          final PairingInfo created = PairingInfo(
            topic: topic,
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: false,
          );
          livePairings
            ..removeWhere((PairingInfo p) => p.topic == topic)
            ..add(created);
          return created;
        });

        final Web3WalletService service = buildService();
        addTearDown(() async {
          if (!releaseOrphanXDisconnect.isCompleted) {
            releaseOrphanXDisconnect.complete();
          }
          if (!topicTDisconnectFinish.isCompleted) {
            topicTDisconnectFinish.complete();
          }
          await service.onDispose();
        });
        service.create();
        await service.init();

        // Call A snapshots [orphan-x, topic-t] and pauses on orphan-x.
        final Future<PairingInfo> callAFuture = service.pair(
          Uri.parse('wc:other-a@2?relay-protocol=irn&symKey=111'),
        );
        unawaited(callAFuture.then<void>((_) {}, onError: (Object _) {}));
        await orphanXDisconnectStarted.future;

        // Call B targets topic-t. As Call B finishes _cleanupStalePairings and
        // yields on its pre-pair awaits, Call A resumes and reaches topic-t.
        final PairingInfo createdB = await service.pair(
          Uri.parse('wc:topic-t@2?relay-protocol=irn&symKey=222'),
        );
        if (!topicTDisconnectFinish.isCompleted) {
          topicTDisconnectFinish.complete();
        }
        await callAFuture;

        expect(createdB.topic, equals('topic-t'));
        expect(topicTDisconnectCalls, equals(0));
        expect(
          livePairings.map((PairingInfo p) => p.topic),
          contains('topic-t'),
        );
      },
    );

    test('blocks pair() before SDK admission when disconnectEverything() '
        'starts during a no-op pre-pair await microtask', () async {
      final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final Map<String, Map<String, dynamic>> persistedStorage =
          <String, Map<String, dynamic>>{};
      late final Web3WalletService service;
      int getAllCallsDuringPair = 0;
      bool armed = false;
      Future<void>? resetFuture;

      when(() => coreStorage.has(any())).thenAnswer(
        (Invocation i) =>
            persistedStorage.containsKey(i.positionalArguments[0]),
      );
      when(() => coreStorage.get(any())).thenAnswer(
        (Invocation i) => persistedStorage[i.positionalArguments[0]],
      );
      when(() => coreStorage.set(any(), any())).thenAnswer((
        Invocation i,
      ) async {
        persistedStorage[i.positionalArguments[0]
            as String] = Map<String, dynamic>.from(
          i.positionalArguments[1] as Map<String, dynamic>,
        );
      });
      when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
        persistedStorage.remove(i.positionalArguments[0] as String);
      });
      when(() => walletKit.pair(uri: any(named: 'uri'))).thenAnswer(
        (_) async => PairingInfo(
          topic: 'pre-pair-reset',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: false,
        ),
      );
      when(pairingStore.getAll).thenAnswer((_) {
        // Call 1 is the opening snapshot in _cleanupStalePairings; Call 2 is
        // _reloadStores() at the tail of _cleanupStalePairings. Scheduling two
        // microtasks from Call 2 fires disconnectEverything() AFTER pair()'s
        // post-cleanup guard passes and while pair() yields inside its no-op
        // pre-pair awaits (directly exercising the final admission guard).
        if (armed) {
          getAllCallsDuringPair++;
          if (getAllCallsDuringPair == 2) {
            armed = false;
            scheduleMicrotask(
              () => scheduleMicrotask(() {
                resetFuture = service.disconnectEverything();
              }),
            );
          }
        }
        return const <PairingInfo>[];
      });

      service = buildService();
      addTearDown(service.onDispose);
      service.create();
      await service.init();

      armed = true;
      await expectLater(
        service.pair(
          Uri.parse('wc:pre-pair-reset@2?relay-protocol=irn&symKey=def'),
        ),
        throwsStateError,
      );
      expect(getAllCallsDuringPair, equals(2));
      expect(resetFuture, isNotNull);
      await resetFuture;

      verifyNever(() => walletKit.pair(uri: any(named: 'uri')));
    });

    test(
      'blocks SDK admission when disconnectAllPairings() sweeps the requested '
      'topic during pre-pair waits, but allows unrelated topic sweeps',
      () async {
        final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final Map<String, Map<String, dynamic>> persistedStorage =
            <String, Map<String, dynamic>>{};
        final List<PairingInfo> livePairings = <PairingInfo>[];
        final Completer<void> sdkPairStarted = Completer<void>();
        final Completer<void> relaySubscribeResponse = Completer<void>();
        Completer<void> relayConnectCompleter = Completer<void>();
        int sdkPairCallsForTarget = 0;

        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) =>
              persistedStorage.containsKey(i.positionalArguments[0]),
        );
        when(() => coreStorage.get(any())).thenAnswer(
          (Invocation i) => persistedStorage[i.positionalArguments[0]],
        );
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          persistedStorage[i.positionalArguments[0]
              as String] = Map<String, dynamic>.from(
            i.positionalArguments[1] as Map<String, dynamic>,
          );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          persistedStorage.remove(i.positionalArguments[0] as String);
        });
        when(
          pairingStore.getAll,
        ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
        when(() => pairing.disconnect(topic: any(named: 'topic'))).thenAnswer((
          Invocation i,
        ) async {
          final String topic = i.namedArguments[#topic] as String;
          livePairings.removeWhere((PairingInfo p) => p.topic == topic);
        });
        when(() => pairingStore.delete(any())).thenAnswer((Invocation i) async {
          final String topic = i.positionalArguments[0] as String;
          livePairings.removeWhere((PairingInfo p) => p.topic == topic);
        });
        when(() => relayClient.disconnect()).thenAnswer((_) async {
          if (!relaySubscribeResponse.isCompleted) {
            relaySubscribeResponse.completeError(
              StateError('relay socket closed'),
            );
          }
        });
        when(
          () => relayClient.connect(),
        ).thenAnswer((_) => relayConnectCompleter.future);
        when(() => walletKit.pair(uri: any(named: 'uri'))).thenAnswer((
          Invocation i,
        ) async {
          final Uri uri = i.namedArguments[#uri] as Uri;
          final String topic = uri.path.split('@').first;
          final PairingInfo created = PairingInfo(
            topic: topic,
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: false,
          );
          if (topic == 'hung-seed') {
            livePairings.add(created);
            if (!sdkPairStarted.isCompleted) {
              sdkPairStarted.complete();
            }
            await relaySubscribeResponse.future;
          } else if (topic == 'swept-t' || topic == 'allowed-t') {
            sdkPairCallsForTarget++;
            livePairings.add(created);
          }
          return created;
        });

        final Web3WalletService service = Web3WalletService(
          walletKit: walletKit,
          chainResolver: (String _) => nomService,
          inFlightPairWaitTimeout: const Duration(milliseconds: 50),
        );
        addTearDown(() async {
          if (!relaySubscribeResponse.isCompleted) {
            relaySubscribeResponse.complete();
          }
          if (!relayConnectCompleter.isCompleted) {
            relayConnectCompleter.complete();
          }
          await service.onDispose();
        });
        service.create();
        await service.init();

        // Trigger a recovery reset that leaves relayClient.connect() pending so
        // the next pair() pauses inside _awaitPendingRecoveryRelayReconnect().
        final Future<PairingInfo> hungSeed = service.pair(
          Uri.parse('wc:hung-seed@2?relay-protocol=irn&symKey=def'),
        );
        final Future<void> hungSeedExpectation = expectLater(
          hungSeed,
          throwsStateError,
        );
        await sdkPairStarted.future;
        await expectLater(
          service.disconnectEverything(),
          throwsA(isA<TimeoutException>()),
        );
        await service.disconnectEverything();
        await hungSeedExpectation;

        // Case 1: Sweeping the requested topic 'swept-t' during the reconnect
        // wait must stop pair() before SDK admission.
        livePairings.add(
          PairingInfo(
            topic: 'swept-t',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: true,
          ),
        );
        final Future<PairingInfo> sweptPairFuture = service.pair(
          Uri.parse('wc:swept-t@2?relay-protocol=irn&symKey=aaa'),
        );
        await Future<void>.delayed(Duration.zero);

        await service.disconnectAllPairings();
        relayConnectCompleter.complete();

        await expectLater(
          sweptPairFuture,
          throwsA(
            isA<StateError>().having(
              (StateError e) => e.message,
              'message',
              contains('pairing was aborted'),
            ),
          ),
        );
        expect(sdkPairCallsForTarget, equals(0));
        expect(livePairings, isEmpty);

        // Case 2: Sweeping an unrelated topic 'unrelated-u' during the wait
        // must NOT stop pair() for 'allowed-t'.
        final Completer<void> secondSubscribe = Completer<void>();
        final Completer<void> secondSeedStarted = Completer<void>();
        relayConnectCompleter = Completer<void>();
        when(() => relayClient.disconnect()).thenAnswer((_) async {
          if (!secondSubscribe.isCompleted) {
            secondSubscribe.completeError(StateError('relay socket closed'));
          }
        });
        when(() => walletKit.pair(uri: any(named: 'uri'))).thenAnswer((
          Invocation i,
        ) async {
          final Uri uri = i.namedArguments[#uri] as Uri;
          final String topic = uri.path.split('@').first;
          final PairingInfo created = PairingInfo(
            topic: topic,
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: false,
          );
          if (topic == 'hung-seed-2') {
            livePairings.add(created);
            if (!secondSeedStarted.isCompleted) {
              secondSeedStarted.complete();
            }
            await secondSubscribe.future;
          } else if (topic == 'allowed-t') {
            sdkPairCallsForTarget++;
            livePairings.add(created);
          }
          return created;
        });

        final Future<PairingInfo> hungSeed2 = service.pair(
          Uri.parse('wc:hung-seed-2@2?relay-protocol=irn&symKey=def'),
        );
        final Future<void> hungSeed2Expectation = expectLater(
          hungSeed2,
          throwsStateError,
        );
        await secondSeedStarted.future;
        await expectLater(
          service.disconnectEverything(),
          throwsA(isA<TimeoutException>()),
        );
        await service.disconnectEverything();
        await hungSeed2Expectation;

        livePairings.add(
          PairingInfo(
            topic: 'unrelated-u',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: true,
          ),
        );
        final Future<PairingInfo> allowedPairFuture = service.pair(
          Uri.parse('wc:allowed-t@2?relay-protocol=irn&symKey=bbb'),
        );
        await Future<void>.delayed(Duration.zero);

        await service.disconnectAllPairings();
        relayConnectCompleter.complete();

        final PairingInfo created = await allowedPairFuture;
        expect(created.topic, equals('allowed-t'));
        expect(sdkPairCallsForTarget, equals(1));
      },
    );

    test(
      'blocks topic reuse while disconnectAllPairings() owns the topic before '
      'batch unsubscribe finishes, then allows reuse afterward',
      () async {
        final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final List<PairingInfo> livePairings = <PairingInfo>[
          PairingInfo(
            topic: 'sweep-t',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: true,
          ),
          PairingInfo(
            topic: 'sweep-u',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: false,
          ),
        ];
        final Completer<void> uDisconnectStarted = Completer<void>();
        final Completer<void> releaseUDisconnect = Completer<void>();
        final Completer<void> tUnsubscribeStarted = Completer<void>();
        final Completer<void> releaseTUnsubscribe = Completer<void>();
        int uDisconnectCalls = 0;

        when(
          pairingStore.getAll,
        ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
        when(() => pairing.disconnect(topic: 'sweep-t')).thenAnswer((_) async {
          livePairings.removeWhere((PairingInfo p) => p.topic == 'sweep-t');
        });
        when(() => pairing.disconnect(topic: 'sweep-u')).thenAnswer((_) async {
          uDisconnectCalls++;
          if (!uDisconnectStarted.isCompleted) {
            uDisconnectStarted.complete();
            await releaseUDisconnect.future;
          }
          livePairings.removeWhere((PairingInfo p) => p.topic == 'sweep-u');
        });
        when(() => relayClient.unsubscribe(topic: 'sweep-t')).thenAnswer((
          _,
        ) async {
          if (!tUnsubscribeStarted.isCompleted) {
            tUnsubscribeStarted.complete();
            await releaseTUnsubscribe.future;
          }
        });
        when(() => walletKit.pair(uri: any(named: 'uri'))).thenAnswer((
          Invocation i,
        ) async {
          final Uri uri = i.namedArguments[#uri] as Uri;
          final String topic = uri.path.split('@').first;
          final PairingInfo created = PairingInfo(
            topic: topic,
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: false,
          );
          livePairings.add(created);
          return created;
        });

        final Web3WalletService service = buildService();
        addTearDown(() async {
          if (!releaseUDisconnect.isCompleted) {
            releaseUDisconnect.complete();
          }
          if (!releaseTUnsubscribe.isCompleted) {
            releaseTUnsubscribe.complete();
          }
          await service.onDispose();
        });
        service.create();
        await service.init();

        // Start sweep: removes sweep-t locally and pauses on inactive sweep-u
        // (still visible in store) BEFORE the batch unsubscribe for sweep-t
        // has run.
        final Future<void> sweepFuture = service.disconnectAllPairings();
        await uDisconnectStarted.future;

        // Re-pairing sweep-t must be rejected while owned by the active sweep.
        await expectLater(
          service.pair(Uri.parse('wc:sweep-t@2?relay-protocol=irn&symKey=aaa')),
          throwsStateError,
        );
        verifyNever(() => walletKit.pair(uri: any(named: 'uri')));

        // Unrelated topic must skip sweep-owned inactive sweep-u during stale
        // cleanup (no duplicate disconnect) and proceed immediately.
        final PairingInfo other = await service.pair(
          Uri.parse('wc:unrelated-v@2?relay-protocol=irn&symKey=bbb'),
        );
        expect(other.topic, equals('unrelated-v'));
        expect(uDisconnectCalls, equals(1));

        // Release sweep-u so the batch unsubscribe for sweep-t begins and stays
        // pending: sweep-t must still be rejected before SDK admission.
        releaseUDisconnect.complete();
        await tUnsubscribeStarted.future;
        await expectLater(
          service.pair(Uri.parse('wc:sweep-t@2?relay-protocol=irn&symKey=aaa')),
          throwsStateError,
        );
        verifyNever(
          () => walletKit.pair(
            uri: Uri.parse('wc:sweep-t@2?relay-protocol=irn&symKey=aaa'),
          ),
        );

        // Once the sweep finishes its batch unsubscribe, sweep-t can be reused.
        releaseTUnsubscribe.complete();
        await sweepFuture;

        final PairingInfo reused = await service.pair(
          Uri.parse('wc:sweep-t@2?relay-protocol=irn&symKey=aaa'),
        );
        expect(reused.topic, equals('sweep-t'));
      },
    );

    test(
      'retries pending single-session local cleanup with the saved public key '
      'when the session record was already deleted',
      () async {
        activeSessions['keyfail-s1'] = _buildSession(
          topic: 'keyfail-s1',
          selfPublicKey: 'pk-saved-1',
        );
        bool failKeyPairDeleteOnce = true;

        when(
          () => walletKit.disconnectSession(
            topic: 'keyfail-s1',
            reason: any(named: 'reason'),
          ),
        ).thenThrow(StateError('relay offline'));
        when(() => sessionStore.delete('keyfail-s1')).thenAnswer((_) async {
          activeSessions.remove('keyfail-s1');
        });
        when(() => crypto.deleteKeyPair('pk-saved-1')).thenAnswer((_) async {
          if (failKeyPairDeleteOnce) {
            failKeyPairDeleteOnce = false;
            throw StateError('keychain temporarily locked');
          }
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();

        // Attempt 1 deletes the session record but fails deleting the key pair.
        await expectLater(
          service.disconnectSession(topic: 'keyfail-s1'),
          throwsStateError,
        );
        expect(activeSessions, isEmpty);

        // Attempt 2 must retry local cleanup directly with the saved public key
        // without repeating the remote disconnectSession call or skipping
        // deleteKeyPair.
        await service.disconnectSession(topic: 'keyfail-s1');
        verify(() => crypto.deleteKeyPair('pk-saved-1')).called(2);
        verify(
          () => walletKit.disconnectSession(
            topic: 'keyfail-s1',
            reason: any(named: 'reason'),
          ),
        ).called(1);

        // Once retry succeeds, the pending entry is cleared so a subsequent
        // call does not repeat deleteKeyPair for the already-deleted key.
        await service.disconnectSession(topic: 'keyfail-s1');
        verifyNever(() => crypto.deleteKeyPair('pk-saved-1'));
      },
    );

    test('rejects a pre-reset proposal when a full reset completes while '
        'windowManager.isFocused() is pending', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const MethodChannel windowManagerChannel = MethodChannel(
        'window_manager',
      );
      final Completer<void> focusCheckStarted = Completer<void>();
      final Completer<bool> releaseFocusCheck = Completer<bool>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(windowManagerChannel, (
            MethodCall call,
          ) async {
            if (call.method == 'isFocused') {
              if (!focusCheckStarted.isCompleted) {
                focusCheckStarted.complete();
              }
              return await releaseFocusCheck.future;
            }
            if (call.method == 'isVisible') {
              return true;
            }
            return null;
          });
      addTearDown(() {
        if (!releaseFocusCheck.isCompleted) {
          releaseFocusCheck.complete(true);
        }
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(windowManagerChannel, null);
      });

      final Web3WalletService service = buildService();
      addTearDown(service.onDispose);
      service.create();
      await service.init();

      final ProposalData proposal = ProposalData(
        id: 951,
        expiry: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 300,
        relays: <Relay>[Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL)],
        proposer: const ConnectionMetadata(
          publicKey: 'peer-pk',
          metadata: PairingMetadata(
            name: 'dApp',
            description: 'Test',
            url: 'https://example.invalid',
          ),
        ),
        requiredNamespaces: <String, RequiredNamespace>{
          'zenon': const RequiredNamespace(
            chains: <String>['zenon:1'],
            methods: <String>['znn_info'],
            events: <String>['addressChange'],
          ),
        },
        optionalNamespaces: const <String, RequiredNamespace>{},
        pairingTopic: 'p-951',
      );

      onSessionProposal.broadcast(SessionProposalEvent(951, proposal));
      await focusCheckStarted.future;

      // Complete a full reset while windowManager.isFocused() is pending.
      await service.disconnectEverything();

      // Release focus check: stale pre-reset proposal must be rejected.
      releaseFocusCheck.complete(true);
      await Future<void>.delayed(Duration.zero);

      final VerificationResult rejected = verify(
        () => walletKit.rejectSession(
          id: 951,
          reason: captureAny(named: 'reason'),
        ),
      )..called(1);
      expect(
        (rejected.captured.single as ReownSignError).code,
        equals(Errors.getSdkError(Errors.USER_REJECTED).code),
      );
    });

    test(
      'preserves unresolved full-reset flags when a second '
      'disconnectEverything arrives while the first reset clears its marker',
      () async {
        final Map<String, Map<String, dynamic>> persistedStorage =
            <String, Map<String, dynamic>>{};
        final Completer<void> firstDeleteStarted = Completer<void>();
        final Completer<void> releaseFirstDelete = Completer<void>();
        final Completer<void> secondPersistStarted = Completer<void>();
        final Completer<void> releaseSecondPersist = Completer<void>();
        int setCalls = 0;

        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) =>
              persistedStorage.containsKey(i.positionalArguments[0]),
        );
        when(() => coreStorage.get(any())).thenAnswer(
          (Invocation i) => persistedStorage[i.positionalArguments[0]],
        );
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          setCalls++;
          if (setCalls == 2) {
            if (!secondPersistStarted.isCompleted) {
              secondPersistStarted.complete();
            }
            await releaseSecondPersist.future;
          }
          persistedStorage[i.positionalArguments[0]
              as String] = Map<String, dynamic>.from(
            i.positionalArguments[1] as Map<String, dynamic>,
          );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          if (!firstDeleteStarted.isCompleted) {
            firstDeleteStarted.complete();
            await releaseFirstDelete.future;
          }
          persistedStorage.remove(i.positionalArguments[0] as String);
        });

        final Web3WalletService service = buildService();
        addTearDown(() async {
          if (!releaseFirstDelete.isCompleted) {
            releaseFirstDelete.complete();
          }
          if (!releaseSecondPersist.isCompleted) {
            releaseSecondPersist.complete();
          }
          await service.onDispose();
        });
        service.create();
        await service.init();

        final Future<void> firstReset = service.disconnectEverything();
        await firstDeleteStarted.future;

        // Queue a second full reset while the first is awaiting marker delete.
        final Future<void> secondReset = service.disconnectEverything();

        // Release first delete: it must NOT clear _hasUnresolvedFullReset while
        // the second reset is waiting to persist its marker.
        releaseFirstDelete.complete();
        await firstReset;
        await secondPersistStarted.future;

        final ProposalData proposal = ProposalData(
          id: 961,
          expiry: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 300,
          relays: <Relay>[Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL)],
          proposer: const ConnectionMetadata(
            publicKey: 'peer-pk',
            metadata: PairingMetadata(
              name: 'dApp',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
          requiredNamespaces: <String, RequiredNamespace>{
            'zenon': const RequiredNamespace(
              chains: <String>['zenon:1'],
              methods: <String>['znn_info'],
              events: <String>['addressChange'],
            ),
          },
          optionalNamespaces: const <String, RequiredNamespace>{},
          pairingTopic: 'p-961',
        );
        onSessionProposal.broadcast(SessionProposalEvent(961, proposal));
        await Future<void>.delayed(Duration.zero);

        verify(
          () => walletKit.rejectSession(id: 961, reason: any(named: 'reason')),
        ).called(1);

        releaseSecondPersist.complete();
        await secondReset;
      },
    );

    test(
      'flushes pending keychain persist on online disconnectSession retry and '
      'keeps retry state if persist fails',
      () async {
        activeSessions['kc-s1'] = _buildSession(
          topic: 'kc-s1',
          selfPublicKey: 'pk-kc-1',
        );
        bool failRemoteOnce = true;
        int remainingKeyChainPersistFailures = 2;

        when(
          () => walletKit.disconnectSession(
            topic: 'kc-s1',
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((_) async {
          if (failRemoteOnce) {
            failRemoteOnce = false;
            throw StateError('relay offline');
          }
          // Online retry removes session without flushing keychain.
          activeSessions.remove('kc-s1');
        });
        when(() => sessionStore.delete('kc-s1')).thenAnswer((_) async {});
        when(keyChainStore.persist).thenAnswer((_) async {
          if (remainingKeyChainPersistFailures > 0) {
            remainingKeyChainPersistFailures--;
            throw StateError('keychain flush failed');
          }
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();

        // Attempt 1 (offline): fallback evicts keys in memory, fails persist
        // -> leaves _needsKeyChainPersist = true and saves pending cleanup.
        await expectLater(
          service.disconnectSession(topic: 'kc-s1'),
          throwsStateError,
        );
        // Attempt 2 (online): remote disconnect succeeds, keychain persist
        // fails once -> fallback local purge also fails persist and rethrows
        // while keeping the pending cleanup entry.
        remainingKeyChainPersistFailures = 2;
        await expectLater(
          service.disconnectSession(topic: 'kc-s1'),
          throwsStateError,
        );
        // Attempt 3: session record is gone, saved-key local retry runs and
        // succeeds once keychain persist succeeds.
        await service.disconnectSession(topic: 'kc-s1');
        verify(() => crypto.deleteKeyPair('pk-kc-1')).called(3);
      },
    );

    test('SafeDisconnectPairing wired by createDesktopReownCore absorbs async '
        'sendRequest errors without leaking secrets or isolating shared '
        'futures across error zones', () async {
      final ReownCore desktopCore = createDesktopReownCore(
        projectId: 'test-project',
        memoryStore: true,
      );
      expect(desktopCore.pairing, isA<SafeDisconnectPairing>());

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

      final _MockJsonRpcHistory mockHistory = _MockJsonRpcHistory();
      final _MockReceiverKeyStore mockReceiverKeys = _MockReceiverKeyStore();
      final _MockHeartBeat mockHeartBeat = _MockHeartBeat();
      final _MockEvents mockEvents = _MockEvents();
      final Event<MessageEvent> onRelayMessage = Event<MessageEvent>();
      final Event<MessageEvent> onLinkModeMessage = Event<MessageEvent>();
      final Event<ExpirationEvent> onExpire = Event<ExpirationEvent>();
      final Event<EventArgs> onPulse = Event<EventArgs>();
      final Set<String> storedTopics = <String>{
        'encode-fail',
        'publish-fail',
        'shared-connect-fail',
      };

      when(() => core.logger).thenReturn(desktopCore.logger);
      when(() => core.heartbeat).thenReturn(mockHeartBeat);
      when(() => core.events).thenReturn(mockEvents);
      when(() => relayClient.onRelayClientMessage).thenReturn(onRelayMessage);
      when(() => relayClient.onLinkModeMessage).thenReturn(onLinkModeMessage);
      when(() => relayClient.isConnected).thenReturn(false);
      when(() => expirer.onExpire).thenReturn(onExpire);
      when(() => expirer.init()).thenAnswer((_) async {});
      when(() => expirer.checkAndExpire(any())).thenAnswer((_) async => false);
      when(() => mockHeartBeat.onPulse).thenReturn(onPulse);
      when(() => pairingStore.init()).thenAnswer((_) async {});
      when(() => pairingStore.getAll()).thenReturn(<PairingInfo>[]);
      when(() => pairingStore.has(any())).thenAnswer(
        (Invocation i) => storedTopics.contains(i.positionalArguments[0]),
      );
      when(() => pairingStore.delete(any())).thenAnswer((Invocation i) async {
        storedTopics.remove(i.positionalArguments[0] as String);
      });
      when(mockHistory.init).thenAnswer((_) async {});
      when(mockHistory.getAll).thenReturn(<JsonRpcRecord>[]);
      when(mockReceiverKeys.init).thenAnswer((_) async {});
      when(mockReceiverKeys.getAll).thenReturn(<ReceiverPublicKey>[]);

      when(
        () =>
            crypto.encode('encode-fail', any(), options: any(named: 'options')),
      ).thenAnswer(
        (_) => Future<String?>.error(
          StateError('encode failed symKey=super-secret-encode'),
        ),
      );
      when(
        () => crypto.encode(
          'publish-fail',
          any(),
          options: any(named: 'options'),
        ),
      ).thenAnswer((_) async => 'encoded-payload');
      when(
        () => crypto.encode(
          'shared-connect-fail',
          any(),
          options: any(named: 'options'),
        ),
      ).thenAnswer((_) async => 'encoded-payload');

      when(
        () => relayClient.publish(
          topic: 'publish-fail',
          message: any(named: 'message'),
          options: any(named: 'options'),
        ),
      ).thenAnswer(
        (_) => Future<void>.error(
          const ReownCoreError(
            code: 9001,
            message: 'wc:secret-uri@2?symKey=super-secret-publish',
          ),
        ),
      );

      // Mirrors RelayClient._sendJsonRpcRequest creating a shared
      // _connectingFuture inside publish() that an outer caller also awaits.
      Future<void>? sharedReconnectFuture;
      when(
        () => relayClient.publish(
          topic: 'shared-connect-fail',
          message: any(named: 'message'),
          options: any(named: 'options'),
        ),
      ).thenAnswer((_) {
        sharedReconnectFuture = Future<void>.delayed(
          const Duration(milliseconds: 10),
          () => throw StateError('shared reconnect failed'),
        );
        return sharedReconnectFuture!;
      });

      final SafeDisconnectPairing safePairing = SafeDisconnectPairing(
        core: core,
        pairings: pairingStore,
        history: mockHistory,
        topicToReceiverPublicKey: mockReceiverKeys,
      );

      // Uninitialized disconnect still throws NOT_INITIALIZED.
      await expectLater(
        safePairing.disconnect(topic: 'encode-fail'),
        throwsA(
          isA<ReownCoreError>().having(
            (ReownCoreError e) => e.code,
            'code',
            Errors.getInternalError(Errors.NOT_INITIALIZED).code,
          ),
        ),
      );

      await safePairing.init();

      final List<String> deletedEvents = <String>[];
      safePairing.onPairingDelete.subscribe((PairingEvent? event) {
        if (event?.topic != null) {
          deletedEvents.add(event!.topic!);
        }
      });

      final Completer<void> bodyDone = Completer<void>();
      runZonedGuarded<void>(
        () {
          unawaited(() async {
            try {
              // Direct validation errors still propagate to the caller.
              await expectLater(
                safePairing.disconnect(topic: 'missing-topic'),
                throwsA(
                  isA<ReownCoreError>().having(
                    (ReownCoreError e) => e.code,
                    'code',
                    Errors.getInternalError(Errors.NO_MATCHING_KEY).code,
                  ),
                ),
              );

              // Async crypto.encode and relayClient.publish errors in unawaited
              // sendRequest are absorbed while local delete & broadcast
              // succeed.
              await safePairing.disconnect(topic: 'encode-fail');
              await safePairing.disconnect(topic: 'publish-fail');

              // Shared future created during publish() must stay in the
              // caller's error zone so another normal caller awaiting it
              // receives the error cleanly instead of hanging across an
              // error-zone boundary.
              await safePairing.disconnect(topic: 'shared-connect-fail');
              expect(sharedReconnectFuture, isNotNull);
              await expectLater(
                sharedReconnectFuture!.timeout(const Duration(seconds: 1)),
                throwsA(
                  isA<StateError>().having(
                    (StateError e) => e.message,
                    'message',
                    'shared reconnect failed',
                  ),
                ),
              );

              await Future<void>.delayed(const Duration(milliseconds: 20));
              if (!bodyDone.isCompleted) {
                bodyDone.complete();
              }
            } on Object catch (error, stackTrace) {
              if (!bodyDone.isCompleted) {
                bodyDone.completeError(error, stackTrace);
              }
            }
          }());
        },
        (Object error, StackTrace _) {
          uncaughtErrors.add(error);
        },
      );
      await bodyDone.future;

      expect(uncaughtErrors, isEmpty);
      expect(storedTopics, isEmpty);
      expect(
        deletedEvents,
        equals(<String>['encode-fail', 'publish-fail', 'shared-connect-fail']),
      );

      final List<String> suppressedMessages = logs
          .where(
            (LogRecord r) => r.message.contains(
              'Suppressed unawaited wc_pairingDelete sendRequest error',
            ),
          )
          .map((LogRecord r) => r.message)
          .toList();
      expect(suppressedMessages, hasLength(3));
      expect(
        suppressedMessages.any(
          (String m) => m.contains('encode-fail') && m.contains('StateError'),
        ),
        isTrue,
      );
      expect(
        suppressedMessages.any(
          (String m) =>
              m.contains('publish-fail') &&
              m.contains('ReownCoreError(code=9001)'),
        ),
        isTrue,
      );
      expect(
        suppressedMessages.any(
          (String m) =>
              m.contains('shared-connect-fail') && m.contains('StateError'),
        ),
        isTrue,
      );
      for (final LogRecord record in logs) {
        expect(record.message, isNot(contains('super-secret')));
        expect(record.message, isNot(contains('symKey=')));
      }
    });

    test('gates standalone disconnectSession against pending and in-flight '
        'full resets without touching stores or reloading', () async {
      final Map<String, Map<String, dynamic>> persistedStorage =
          <String, Map<String, dynamic>>{};
      when(() => coreStorage.has(any())).thenAnswer(
        (Invocation i) =>
            persistedStorage.containsKey(i.positionalArguments[0]),
      );
      when(() => coreStorage.get(any())).thenAnswer(
        (Invocation i) => persistedStorage[i.positionalArguments[0]],
      );
      when(() => coreStorage.set(any(), any())).thenAnswer((
        Invocation i,
      ) async {
        persistedStorage[i.positionalArguments[0]
            as String] = Map<String, dynamic>.from(
          i.positionalArguments[1] as Map<String, dynamic>,
        );
      });
      when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
        persistedStorage.remove(i.positionalArguments[0] as String);
      });

      // Case 1: Pre-init disconnectEverything() leaves a pending reset;
      // standalone disconnectSession must be rejected immediately.
      final Web3WalletService preInitService = buildService();
      addTearDown(preInitService.onDispose);
      preInitService.create();
      await preInitService.disconnectEverything();

      await expectLater(
        preInitService.disconnectSession(topic: 'pre-init-s1'),
        throwsStateError,
      );
      verifyNever(
        () => walletKit.disconnectSession(
          topic: 'pre-init-s1',
          reason: any(named: 'reason'),
        ),
      );
      verifyNever(() => sessionStore.delete('pre-init-s1'));

      // Case 2: In-flight initialized full reset rejects concurrent standalone
      // disconnectSession without overlapping store deletes or _reloadStores().
      persistedStorage.clear();
      activeSessions['reset-s1'] = _buildSession(
        topic: 'reset-s1',
        selfPublicKey: 'pk-reset-1',
      );
      activeSessions['other-s2'] = _buildSession(
        topic: 'other-s2',
        selfPublicKey: 'pk-other-2',
      );
      final Completer<void> resetRemoteStarted = Completer<void>();
      final Completer<void> releaseResetRemote = Completer<void>();

      when(
        () => walletKit.disconnectSession(
          topic: 'reset-s1',
          reason: any(named: 'reason'),
        ),
      ).thenAnswer((_) async {
        if (!resetRemoteStarted.isCompleted) {
          resetRemoteStarted.complete();
        }
        await releaseResetRemote.future;
        activeSessions.remove('reset-s1');
      });
      when(
        () => walletKit.disconnectSession(
          topic: 'other-s2',
          reason: any(named: 'reason'),
        ),
      ).thenAnswer((_) async {
        activeSessions.remove('other-s2');
      });

      final Web3WalletService service = buildService();
      addTearDown(() async {
        if (!releaseResetRemote.isCompleted) {
          releaseResetRemote.complete();
        }
        await service.onDispose();
      });
      service.create();
      await service.init();

      int sessionsReloadNotifications = 0;
      void onSessionsReloaded() {
        sessionsReloadNotifications++;
      }

      service.sessions.addListener(onSessionsReloaded);
      addTearDown(() => service.sessions.removeListener(onSessionsReloaded));

      final Future<void> resetFuture = service.disconnectEverything();
      await resetRemoteStarted.future;

      final int notificationsBeforeStandalone = sessionsReloadNotifications;
      await expectLater(
        service.disconnectSession(topic: 'other-s2'),
        throwsStateError,
      );
      expect(
        sessionsReloadNotifications,
        equals(notificationsBeforeStandalone),
      );

      releaseResetRemote.complete();
      await resetFuture;

      // Only the full reset invoked disconnectSession for other-s2 (once).
      verify(
        () => walletKit.disconnectSession(
          topic: 'other-s2',
          reason: any(named: 'reason'),
        ),
      ).called(1);
      expect(activeSessions, isEmpty);

      // Case 3: Once reset completes, standalone disconnectSession works again.
      activeSessions['post-s3'] = _buildSession(
        topic: 'post-s3',
        selfPublicKey: 'pk-post-3',
      );
      when(
        () => walletKit.disconnectSession(
          topic: 'post-s3',
          reason: any(named: 'reason'),
        ),
      ).thenAnswer((_) async {
        activeSessions.remove('post-s3');
      });
      await service.disconnectSession(topic: 'post-s3');
      expect(activeSessions, isEmpty);
    });

    test('interrupts an in-flight standalone disconnectSession when '
        'disconnectEverything starts and hands off cleanup cleanly', () async {
      final Map<String, Map<String, dynamic>> persistedStorage =
          <String, Map<String, dynamic>>{};
      when(() => coreStorage.has(any())).thenAnswer(
        (Invocation i) =>
            persistedStorage.containsKey(i.positionalArguments[0]),
      );
      when(() => coreStorage.get(any())).thenAnswer(
        (Invocation i) => persistedStorage[i.positionalArguments[0]],
      );
      when(() => coreStorage.set(any(), any())).thenAnswer((
        Invocation i,
      ) async {
        persistedStorage[i.positionalArguments[0]
            as String] = Map<String, dynamic>.from(
          i.positionalArguments[1] as Map<String, dynamic>,
        );
      });
      when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
        persistedStorage.remove(i.positionalArguments[0] as String);
      });

      activeSessions['s-race'] = _buildSession(
        topic: 's-race',
        selfPublicKey: 'pk-race',
      );
      final Completer<void> remoteStarted = Completer<void>();
      final Completer<void> hungRemote = Completer<void>();

      when(
        () => walletKit.disconnectSession(
          topic: 's-race',
          reason: any(named: 'reason'),
        ),
      ).thenAnswer((_) {
        // Evict the session record from the store before hanging so the full
        // reset can ONLY recover 'pk-race' and purge keys/expirer via the
        // _pendingSessionCleanups hand-off from the interrupted standalone
        // call.
        activeSessions.remove('s-race');
        if (!remoteStarted.isCompleted) {
          remoteStarted.complete();
        }
        return hungRemote.future;
      });
      when(() => sessionStore.delete('s-race')).thenAnswer((_) async {
        activeSessions.remove('s-race');
      });

      final Web3WalletService service = Web3WalletService(
        walletKit: walletKit,
        chainResolver: (String _) => nomService,
        inFlightPairWaitTimeout: const Duration(seconds: 2),
      );
      addTearDown(() async {
        if (!hungRemote.isCompleted) {
          hungRemote.completeError(StateError('late hung disconnect'));
        }
        await service.onDispose();
      });
      service.create();
      await service.init();

      final Future<void> standaloneFuture = service.disconnectSession(
        topic: 's-race',
      );
      final Future<void> standaloneExpectation = expectLater(
        standaloneFuture,
        throwsStateError,
      );
      await remoteStarted.future;

      final Stopwatch sw = Stopwatch()..start();
      await service.disconnectEverything();
      sw.stop();
      await standaloneExpectation;

      // Reset interrupted standalone disconnectSession immediately rather than
      // waiting for its 2s relay timeout or firing a duplicate remote call.
      expect(sw.elapsedMilliseconds, lessThan(1500));
      verify(
        () => walletKit.disconnectSession(
          topic: 's-race',
          reason: any(named: 'reason'),
        ),
      ).called(1);
      verify(() => sessionStore.delete('s-race')).called(1);
      verify(() => crypto.deleteKeyPair('pk-race')).called(1);
      verify(() => crypto.deleteSymKey('s-race')).called(1);
      verify(() => expirer.delete('s-race')).called(1);
      expect(activeSessions, isEmpty);
      expect(service.sessions.value, isEmpty);
      expect(
        persistedStorage.containsKey(Web3WalletService.pendingResetStorageKey),
        isFalse,
      );
    });

    test(
      'serializes disconnectEverything behind an in-flight standalone '
      'disconnectSession local purge so store deletes never overlap',
      () async {
        final Map<String, Map<String, dynamic>> persistedStorage =
            <String, Map<String, dynamic>>{};
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) =>
              persistedStorage.containsKey(i.positionalArguments[0]),
        );
        when(() => coreStorage.get(any())).thenAnswer(
          (Invocation i) => persistedStorage[i.positionalArguments[0]],
        );
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          persistedStorage[i.positionalArguments[0]
              as String] = Map<String, dynamic>.from(
            i.positionalArguments[1] as Map<String, dynamic>,
          );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          persistedStorage.remove(i.positionalArguments[0] as String);
        });

        activeSessions['s-purge'] = _buildSession(
          topic: 's-purge',
          selfPublicKey: 'pk-purge',
        );
        activeSessions['s-second'] = _buildSession(
          topic: 's-second',
          selfPublicKey: 'pk-second',
        );
        final Completer<void> deleteStarted = Completer<void>();
        final Completer<void> releaseDelete = Completer<void>();
        int activeStoreDeletes = 0;
        int maxConcurrentStoreDeletes = 0;

        when(
          () => walletKit.disconnectSession(
            topic: 's-purge',
            reason: any(named: 'reason'),
          ),
        ).thenThrow(StateError('relay offline'));
        when(
          () => walletKit.disconnectSession(
            topic: 's-second',
            reason: any(named: 'reason'),
          ),
        ).thenThrow(StateError('relay offline'));
        when(() => sessionStore.delete(any())).thenAnswer((Invocation i) async {
          final String topic = i.positionalArguments[0] as String;
          activeStoreDeletes++;
          if (activeStoreDeletes > maxConcurrentStoreDeletes) {
            maxConcurrentStoreDeletes = activeStoreDeletes;
          }
          try {
            if (topic == 's-purge' && !deleteStarted.isCompleted) {
              deleteStarted.complete();
              await releaseDelete.future;
            }
            activeSessions.remove(topic);
          } finally {
            activeStoreDeletes--;
          }
        });

        final Web3WalletService service = buildService();
        addTearDown(() async {
          if (!releaseDelete.isCompleted) {
            releaseDelete.complete();
          }
          await service.onDispose();
        });
        service.create();
        await service.init();

        final Future<void> standaloneFuture = service.disconnectSession(
          topic: 's-purge',
        );
        final Future<void> standaloneExpectation = expectLater(
          standaloneFuture,
          throwsStateError,
        );
        await deleteStarted.future;

        // Start full reset while standalone disconnectSession is inside
        // sessionStore.delete('s-purge'). Full reset must wait before sweeping
        // any sessions.
        final Future<void> resetFuture = service.disconnectEverything();
        await Future<void>.delayed(Duration.zero);
        verifyNever(
          () => walletKit.disconnectSession(
            topic: 's-second',
            reason: any(named: 'reason'),
          ),
        );
        expect(maxConcurrentStoreDeletes, equals(1));

        releaseDelete.complete();
        await resetFuture;
        await standaloneExpectation;

        expect(maxConcurrentStoreDeletes, equals(1));
        expect(activeSessions, isEmpty);
        expect(service.sessions.value, isEmpty);
      },
    );

    test('bounds hung core.pairing.disconnect in _cleanupStalePairings so '
        'pair() does not stall and blocks reuse of the hung topic until '
        'settled', () async {
      final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final List<PairingInfo> livePairings = <PairingInfo>[
        for (int i = 0; i < 4; i++)
          PairingInfo(
            topic: 'stale-$i',
            expiry: now + 300,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: false,
          ),
      ];
      final Completer<Error?> hungStaleDisconnect = Completer<Error?>();

      when(
        pairingStore.getAll,
      ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
      when(() => pairing.disconnect(topic: 'stale-0')).thenAnswer((_) async {
        final Error? error = await hungStaleDisconnect.future;
        if (error != null) {
          throw error;
        }
      });
      when(() => walletKit.pair(uri: any(named: 'uri'))).thenAnswer((
        Invocation i,
      ) async {
        final Uri uri = i.namedArguments[#uri] as Uri;
        final String topic = uri.path.split('@').first;
        final PairingInfo created = PairingInfo(
          topic: topic,
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: false,
        );
        livePairings
          ..removeWhere((PairingInfo p) => p.topic == topic)
          ..add(created);
        return created;
      });

      final Web3WalletService service = Web3WalletService(
        walletKit: walletKit,
        chainResolver: (String _) => nomService,
        inFlightPairWaitTimeout: const Duration(milliseconds: 60),
      );
      addTearDown(() async {
        if (!hungStaleDisconnect.isCompleted) {
          hungStaleDisconnect.complete(null);
        }
        await service.onDispose();
      });
      service.create();
      await service.init();

      final Stopwatch sw = Stopwatch()..start();
      final PairingInfo paired = await service.pair(
        Uri.parse('wc:fresh-p1@2?relay-protocol=irn&symKey=111'),
      );
      sw.stop();

      expect(paired.topic, equals('fresh-p1'));
      expect(sw.elapsedMilliseconds, lessThan(1500));
      verify(() => pairing.disconnect(topic: 'stale-0')).called(1);
      verifyNever(() => pairing.disconnect(topic: 'stale-1'));
      verifyNever(() => pairing.disconnect(topic: 'stale-2'));
      verifyNever(() => pairing.disconnect(topic: 'stale-3'));

      // Re-pairing the hung topic while its disconnect is still pending must
      // be rejected without admitting walletKit.pair('stale-0').
      await expectLater(
        service.pair(Uri.parse('wc:stale-0@2?relay-protocol=irn&symKey=222')),
        throwsStateError,
      );
      verifyNever(
        () => walletKit.pair(
          uri: Uri.parse('wc:stale-0@2?relay-protocol=irn&symKey=222'),
        ),
      );
      // Subsequent stale cleanup must skip stale-0 rather than launching a
      // duplicate disconnect while the first one is still in flight.
      verifyNever(() => pairing.disconnect(topic: 'stale-0'));

      // Once the hung disconnect settles (even with an error), no unhandled
      // error escapes and stale-0 can be paired cleanly.
      livePairings.removeWhere((PairingInfo p) => p.topic == 'stale-0');
      hungStaleDisconnect.complete(StateError('late stale failure'));
      await Future<void>.delayed(Duration.zero);

      final PairingInfo repaired = await service.pair(
        Uri.parse('wc:stale-0@2?relay-protocol=irn&symKey=222'),
      );
      expect(repaired.topic, equals('stale-0'));
    });

    test('tracks skipped relay unsubscriptions separately from local reset '
        'cleanup when shared budget is exhausted and reconciles them on relay '
        'reconnect', () async {
      final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final Map<String, Map<String, dynamic>> persistedStorage =
          <String, Map<String, dynamic>>{};
      final List<PairingInfo> livePairings = <PairingInfo>[
        PairingInfo(
          topic: 'budget-p1',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: true,
        ),
        PairingInfo(
          topic: 'budget-p2',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: true,
        ),
      ];
      activeSessions['budget-s1'] = _buildSession(
        topic: 'budget-s1',
        selfPublicKey: 'pk-bs1',
      );
      activeSessions['budget-s2'] = _buildSession(
        topic: 'budget-s2',
        selfPublicKey: 'pk-bs2',
      );

      final Completer<void> s1Completer = Completer<void>();
      final Completer<void> s2Completer = Completer<void>();

      when(() => coreStorage.has(any())).thenAnswer(
        (Invocation i) =>
            persistedStorage.containsKey(i.positionalArguments[0]),
      );
      when(() => coreStorage.get(any())).thenAnswer(
        (Invocation i) => persistedStorage[i.positionalArguments[0]],
      );
      when(() => coreStorage.set(any(), any())).thenAnswer((
        Invocation i,
      ) async {
        persistedStorage[i.positionalArguments[0]
            as String] = Map<String, dynamic>.from(
          i.positionalArguments[1] as Map<String, dynamic>,
        );
      });
      when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
        persistedStorage.remove(i.positionalArguments[0] as String);
      });
      when(
        pairingStore.getAll,
      ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
      when(
        () => walletKit.disconnectSession(
          topic: 'budget-s1',
          reason: any(named: 'reason'),
        ),
      ).thenAnswer((_) => s1Completer.future);
      when(
        () => walletKit.disconnectSession(
          topic: 'budget-s2',
          reason: any(named: 'reason'),
        ),
      ).thenAnswer((_) => s2Completer.future);
      when(() => sessionStore.delete(any())).thenAnswer((Invocation i) async {
        activeSessions.remove(i.positionalArguments[0] as String);
      });
      when(() => pairing.disconnect(topic: any(named: 'topic'))).thenAnswer((
        Invocation i,
      ) async {
        final String topic = i.namedArguments[#topic] as String;
        livePairings.removeWhere((PairingInfo p) => p.topic == topic);
      });
      when(() => pairingStore.delete(any())).thenAnswer((Invocation i) async {
        final String topic = i.positionalArguments[0] as String;
        livePairings.removeWhere((PairingInfo p) => p.topic == topic);
      });

      final Web3WalletService service = Web3WalletService(
        walletKit: walletKit,
        chainResolver: (String _) => nomService,
        inFlightPairWaitTimeout: const Duration(milliseconds: 60),
      );
      addTearDown(() async {
        if (!s1Completer.isCompleted) s1Completer.complete();
        if (!s2Completer.isCompleted) s2Completer.complete();
        await service.onDispose();
      });
      service.create();
      await service.init();

      await service.disconnectEverything();

      // Local deletion succeeded and reset marker is cleared, while all 4
      // skipped relay unsubscriptions are tracked separately for reconnect.
      expect(activeSessions, isEmpty);
      expect(livePairings, isEmpty);
      expect(
        persistedStorage.containsKey(Web3WalletService.pendingResetStorageKey),
        isFalse,
      );
      verifyNever(() => relayClient.unsubscribe(topic: any(named: 'topic')));
      expect(
        service.pendingRelayUnsubscriptionTopics,
        equals(<String>{'budget-s1', 'budget-s2', 'budget-p1', 'budget-p2'}),
      );

      // Settle s1's timed-out disconnectSession while s2 remains pending.
      s1Completer.completeError(StateError('socket closed'));
      await Future<void>.delayed(Duration.zero);

      // Reconnect 1 reconciles p1, p2, and s1, while deferring s2 until its
      // timed-out operation settles.
      onRelayConnect.broadcast(EventArgs());
      await Future<void>.delayed(Duration.zero);

      verify(() => relayClient.unsubscribe(topic: 'budget-p1')).called(1);
      verify(() => relayClient.unsubscribe(topic: 'budget-p2')).called(1);
      verify(() => relayClient.unsubscribe(topic: 'budget-s1')).called(1);
      verifyNever(() => relayClient.unsubscribe(topic: 'budget-s2'));
      expect(
        service.pendingRelayUnsubscriptionTopics,
        equals(<String>{'budget-s2'}),
      );

      // Settle s2 and reconnect again: s2 is now reconciled and previously
      // reconciled topics are not unsubscribed a second time.
      s2Completer.completeError(StateError('socket closed'));
      await Future<void>.delayed(Duration.zero);

      onRelayConnect.broadcast(EventArgs());
      await Future<void>.delayed(Duration.zero);

      verify(() => relayClient.unsubscribe(topic: 'budget-s2')).called(1);
      verifyNever(() => relayClient.unsubscribe(topic: 'budget-p1'));
      verifyNever(() => relayClient.unsubscribe(topic: 'budget-p2'));
      verifyNever(() => relayClient.unsubscribe(topic: 'budget-s1'));
      expect(service.pendingRelayUnsubscriptionTopics, isEmpty);
    });

    test('never unsubscribes a replacement pairing or session of the same '
        'topic during delayed reconnect reconciliation', () async {
      final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final List<PairingInfo> livePairings = <PairingInfo>[
        PairingInfo(
          topic: 'reused-p',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: true,
        ),
        PairingInfo(
          topic: 'stale-p',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: true,
        ),
      ];
      activeSessions['reused-s'] = _buildSession(
        topic: 'reused-s',
        selfPublicKey: 'pk-rs1',
      );
      final Completer<void> hungSession = Completer<void>();

      when(
        pairingStore.getAll,
      ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
      when(
        () => walletKit.disconnectSession(
          topic: 'reused-s',
          reason: any(named: 'reason'),
        ),
      ).thenAnswer((_) => hungSession.future);
      when(() => sessionStore.delete('reused-s')).thenAnswer((_) async {
        activeSessions.remove('reused-s');
      });
      when(() => pairing.disconnect(topic: any(named: 'topic'))).thenAnswer((
        Invocation i,
      ) async {
        final String topic = i.namedArguments[#topic] as String;
        livePairings.removeWhere((PairingInfo p) => p.topic == topic);
      });
      when(() => pairingStore.delete(any())).thenAnswer((Invocation i) async {
        final String topic = i.positionalArguments[0] as String;
        livePairings.removeWhere((PairingInfo p) => p.topic == topic);
      });
      when(() => walletKit.pair(uri: any(named: 'uri'))).thenAnswer((
        Invocation i,
      ) async {
        final Uri uri = i.namedArguments[#uri] as Uri;
        final String topic = uri.path.split('@').first;
        final PairingInfo created = PairingInfo(
          topic: topic,
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: false,
        );
        livePairings.add(created);
        return created;
      });

      final Web3WalletService service = Web3WalletService(
        walletKit: walletKit,
        chainResolver: (String _) => nomService,
        inFlightPairWaitTimeout: const Duration(milliseconds: 60),
      );
      addTearDown(() async {
        if (!hungSession.isCompleted) hungSession.complete();
        await service.onDispose();
      });
      service.create();
      await service.init();

      await service.disconnectEverything();
      expect(
        service.pendingRelayUnsubscriptionTopics,
        equals(<String>{'reused-s', 'reused-p', 'stale-p'}),
      );

      // Old hung disconnect settles before replacement session connects.
      hungSession.completeError(StateError('old socket closed'));
      await Future<void>.delayed(Duration.zero);

      // Create a replacement pairing for 'reused-p' and replacement session
      // for 'reused-s' before the relay reconnects.
      await service.pair(
        Uri.parse('wc:reused-p@2?relay-protocol=irn&symKey=replacement-key'),
      );
      final SessionData replacementSession = _buildSession(
        topic: 'reused-s',
        selfPublicKey: 'pk-rs-replacement',
      );
      activeSessions['reused-s'] = replacementSession;
      onSessionConnect.broadcast(SessionConnect(replacementSession));

      // Reconnect must only unsubscribe 'stale-p' and NEVER touch 'reused-p'
      // or 'reused-s'.
      onRelayConnect.broadcast(EventArgs());
      await Future<void>.delayed(Duration.zero);

      verify(() => relayClient.unsubscribe(topic: 'stale-p')).called(1);
      verifyNever(() => relayClient.unsubscribe(topic: 'reused-p'));
      verifyNever(() => relayClient.unsubscribe(topic: 'reused-s'));
      expect(service.pendingRelayUnsubscriptionTopics, isEmpty);
    });

    test('waits for an in-flight reconcile unsubscribe before admitting '
        'replacement pair() on the same topic and does not re-queue failed '
        'obsolete unsubscribes', () async {
      final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final List<PairingInfo> livePairings = <PairingInfo>[
        PairingInfo(
          topic: 'race-reconcile',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: true,
        ),
      ];
      activeSessions['budget-burn-s'] = _buildSession(
        topic: 'budget-burn-s',
        selfPublicKey: 'pk-burn',
      );
      final Completer<void> burnSession = Completer<void>();
      final Completer<void> reconcileStarted = Completer<void>();
      final Completer<void> releaseReconcile = Completer<void>();
      bool walletKitPairStarted = false;

      when(
        pairingStore.getAll,
      ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
      when(
        () => walletKit.disconnectSession(
          topic: 'budget-burn-s',
          reason: any(named: 'reason'),
        ),
      ).thenAnswer((_) => burnSession.future);
      when(() => sessionStore.delete('budget-burn-s')).thenAnswer((_) async {
        activeSessions.remove('budget-burn-s');
      });
      when(() => pairing.disconnect(topic: 'race-reconcile')).thenAnswer((
        _,
      ) async {
        livePairings.clear();
      });
      when(() => pairingStore.delete('race-reconcile')).thenAnswer((_) async {
        livePairings.removeWhere(
          (PairingInfo p) => p.topic == 'race-reconcile',
        );
      });
      when(() => relayClient.unsubscribe(topic: 'race-reconcile')).thenAnswer((
        _,
      ) async {
        if (!reconcileStarted.isCompleted) {
          reconcileStarted.complete();
        }
        await releaseReconcile.future;
      });
      when(() => walletKit.pair(uri: any(named: 'uri'))).thenAnswer((
        Invocation i,
      ) async {
        walletKitPairStarted = true;
        final Uri uri = i.namedArguments[#uri] as Uri;
        final String topic = uri.path.split('@').first;
        final PairingInfo created = PairingInfo(
          topic: topic,
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: false,
        );
        livePairings.add(created);
        return created;
      });

      final Web3WalletService service = Web3WalletService(
        walletKit: walletKit,
        chainResolver: (String _) => nomService,
        inFlightPairWaitTimeout: const Duration(milliseconds: 200),
      );
      addTearDown(() async {
        if (!burnSession.isCompleted) burnSession.complete();
        if (!releaseReconcile.isCompleted) releaseReconcile.complete();
        await service.onDispose();
      });
      service.create();
      await service.init();

      await service.disconnectEverything();
      expect(
        service.pendingRelayUnsubscriptionTopics,
        contains('race-reconcile'),
      );

      // Start reconnect reconciliation and pause mid-unsubscribe.
      onRelayConnect.broadcast(EventArgs());
      await reconcileStarted.future;

      // Replacement pair() for the same topic must wait for the in-flight
      // unsubscribe to finish before calling walletKit.pair().
      final Future<PairingInfo> replacementPair = service.pair(
        Uri.parse('wc:race-reconcile@2?relay-protocol=irn&symKey=new'),
      );
      await Future<void>.delayed(Duration.zero);
      expect(walletKitPairStarted, isFalse);

      // Fail the old in-flight unsubscribe: replacement pair() proceeds and
      // the obsolete failed unsubscribe must NOT be re-queued.
      releaseReconcile.completeError(StateError('transient relay error'));
      final PairingInfo created = await replacementPair;
      expect(created.topic, equals('race-reconcile'));
      expect(walletKitPairStarted, isTrue);

      onRelayConnect.broadcast(EventArgs());
      await Future<void>.delayed(Duration.zero);
      verify(() => relayClient.unsubscribe(topic: 'race-reconcile')).called(1);
      expect(
        service.pendingRelayUnsubscriptionTopics,
        isNot(contains('race-reconcile')),
      );
    });

    test('retries transient reconcile unsubscribe failure on subsequent '
        'reconnect and preserves pending topic epochs across >256 unrelated '
        'pairings', () async {
      final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final List<PairingInfo> livePairings = <PairingInfo>[
        PairingInfo(
          topic: 'retry-p',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: true,
        ),
      ];
      activeSessions['burn-s'] = _buildSession(
        topic: 'burn-s',
        selfPublicKey: 'pk-burn',
      );
      final Completer<void> burnSession = Completer<void>();
      bool failFirstReconcile = true;

      when(
        pairingStore.getAll,
      ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
      when(
        () => walletKit.disconnectSession(
          topic: 'burn-s',
          reason: any(named: 'reason'),
        ),
      ).thenAnswer((_) => burnSession.future);
      when(() => sessionStore.delete('burn-s')).thenAnswer((_) async {
        activeSessions.remove('burn-s');
      });
      when(() => pairing.disconnect(topic: 'retry-p')).thenAnswer((_) async {
        livePairings.clear();
      });
      when(() => pairingStore.delete('retry-p')).thenAnswer((_) async {
        livePairings.removeWhere((PairingInfo p) => p.topic == 'retry-p');
      });
      when(() => relayClient.unsubscribe(topic: 'retry-p')).thenAnswer((
        _,
      ) async {
        if (failFirstReconcile) {
          failFirstReconcile = false;
          throw StateError('transient reconnect drop');
        }
      });

      final Web3WalletService service = Web3WalletService(
        walletKit: walletKit,
        chainResolver: (String _) => nomService,
        inFlightPairWaitTimeout: const Duration(milliseconds: 60),
      );
      addTearDown(() async {
        if (!burnSession.isCompleted) burnSession.complete();
        await service.onDispose();
      });
      service.create();
      await service.init();

      await service.disconnectEverything();
      expect(service.pendingRelayUnsubscriptionTopics, contains('retry-p'));

      // Exceed _maxTrackedPairingEpochs (256) with unrelated pairings.
      for (int i = 0; i < 270; i++) {
        onPairingCreate.broadcast(PairingEvent(topic: 'unrelated-$i'));
      }

      // First reconnect fails transiently -> topic remains pending.
      onRelayConnect.broadcast(EventArgs());
      await Future<void>.delayed(Duration.zero);
      verify(() => relayClient.unsubscribe(topic: 'retry-p')).called(1);
      expect(service.pendingRelayUnsubscriptionTopics, contains('retry-p'));

      // Second reconnect succeeds -> topic is reconciled and cleared.
      onRelayConnect.broadcast(EventArgs());
      await Future<void>.delayed(Duration.zero);
      verify(() => relayClient.unsubscribe(topic: 'retry-p')).called(1);
      expect(
        service.pendingRelayUnsubscriptionTopics,
        isNot(contains('retry-p')),
      );
    });

    test('interrupts standalone disconnectSession fallback relay unsubscribe '
        'when disconnectEverything starts so reset does not time '
        'out', () async {
      activeSessions['unsub-race'] = _buildSession(
        topic: 'unsub-race',
        selfPublicKey: 'pk-unsub-race',
      );
      final Completer<void> unsubStarted = Completer<void>();
      final Completer<void> hungUnsub = Completer<void>();

      when(
        () => walletKit.disconnectSession(
          topic: 'unsub-race',
          reason: any(named: 'reason'),
        ),
      ).thenThrow(StateError('relay offline'));
      when(() => sessionStore.delete('unsub-race')).thenAnswer((_) async {
        activeSessions.remove('unsub-race');
      });
      when(() => relayClient.unsubscribe(topic: 'unsub-race')).thenAnswer((_) {
        if (!unsubStarted.isCompleted) {
          unsubStarted.complete();
        }
        return hungUnsub.future;
      });

      final Web3WalletService service = Web3WalletService(
        walletKit: walletKit,
        chainResolver: (String _) => nomService,
        inFlightPairWaitTimeout: const Duration(milliseconds: 80),
      );
      addTearDown(() async {
        if (!hungUnsub.isCompleted) {
          hungUnsub.completeError(StateError('late unsub fail'));
        }
        await service.onDispose();
      });
      service.create();
      await service.init();

      final Future<void> standaloneFuture = service.disconnectSession(
        topic: 'unsub-race',
      );
      final Future<void> standaloneExpectation = expectLater(
        standaloneFuture,
        throwsStateError,
      );
      await unsubStarted.future;

      // Full reset must interrupt the hung fallback unsubscribe immediately and
      // complete without throwing TimeoutException.
      await service.disconnectEverything();
      await standaloneExpectation;
      expect(activeSessions, isEmpty);
      expect(service.pendingRelayUnsubscriptionTopics, contains('unsub-race'));
    });

    test(
      'preserves pending relay unsubscription when a replacement pair() '
      'aborts or fails while postponing concurrent reconnect reconcile',
      () async {
        final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final List<PairingInfo> livePairings = <PairingInfo>[
          PairingInfo(
            topic: 'aborted-p',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: true,
          ),
        ];
        activeSessions['burn-s'] = _buildSession(
          topic: 'burn-s',
          selfPublicKey: 'pk-burn',
        );
        final Completer<void> burnSession = Completer<void>();
        final Completer<void> pairStarted = Completer<void>();
        final Completer<void> failPair = Completer<void>();

        when(
          pairingStore.getAll,
        ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
        when(
          () => walletKit.disconnectSession(
            topic: 'burn-s',
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((_) => burnSession.future);
        when(() => sessionStore.delete('burn-s')).thenAnswer((_) async {
          activeSessions.remove('burn-s');
        });
        when(() => pairing.disconnect(topic: 'aborted-p')).thenAnswer((
          _,
        ) async {
          livePairings.clear();
        });
        when(() => pairingStore.delete('aborted-p')).thenAnswer((_) async {
          livePairings.removeWhere((PairingInfo p) => p.topic == 'aborted-p');
        });
        when(() => walletKit.pair(uri: any(named: 'uri'))).thenAnswer((
          _,
        ) async {
          if (!pairStarted.isCompleted) {
            pairStarted.complete();
          }
          await failPair.future;
          throw StateError('pair failed');
        });

        final Web3WalletService service = Web3WalletService(
          walletKit: walletKit,
          chainResolver: (String _) => nomService,
          inFlightPairWaitTimeout: const Duration(milliseconds: 60),
        );
        addTearDown(() async {
          if (!burnSession.isCompleted) burnSession.complete();
          if (!failPair.isCompleted) failPair.complete();
          await service.onDispose();
        });
        service.create();
        await service.init();

        await service.disconnectEverything();
        expect(service.pendingRelayUnsubscriptionTopics, contains('aborted-p'));

        final Future<PairingInfo> failingPair = service.pair(
          Uri.parse('wc:aborted-p@2?relay-protocol=irn&symKey=abc'),
        );
        final Future<void> failingPairExpectation = expectLater(
          failingPair,
          throwsStateError,
        );
        await pairStarted.future;

        // Reconnect while pair('aborted-p') is in flight must postpone (NOT
        // unsubscribe and NOT drop) the pending unsubscription.
        onRelayConnect.broadcast(EventArgs());
        await Future<void>.delayed(Duration.zero);
        verifyNever(() => relayClient.unsubscribe(topic: 'aborted-p'));
        expect(service.pendingRelayUnsubscriptionTopics, contains('aborted-p'));

        // Once pair('aborted-p') fails, the entry must STILL be pending and
        // reconcile cleanly on the next reconnect.
        failPair.complete();
        await failingPairExpectation;
        expect(service.pendingRelayUnsubscriptionTopics, contains('aborted-p'));

        onRelayConnect.broadcast(EventArgs());
        await Future<void>.delayed(Duration.zero);
        verify(() => relayClient.unsubscribe(topic: 'aborted-p')).called(1);
        expect(
          service.pendingRelayUnsubscriptionTopics,
          isNot(contains('aborted-p')),
        );
      },
    );

    test('clears pending relay unsubscription when a timed-out reset '
        'unsubscribe succeeds late and handles reconcile timeout plus active '
        'reset gating', () async {
      final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final List<PairingInfo> livePairings = <PairingInfo>[
        PairingInfo(
          topic: 'late-ok-p',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: true,
        ),
        PairingInfo(
          topic: 'reconcile-timeout-p',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: true,
        ),
      ];
      final Completer<void> lateOkUnsub = Completer<void>();
      final Completer<void> hungReconcileUnsub = Completer<void>();
      int reconcileTimeoutAttempts = 0;

      when(
        pairingStore.getAll,
      ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
      when(() => pairing.disconnect(topic: any(named: 'topic'))).thenAnswer((
        Invocation i,
      ) async {
        final String topic = i.namedArguments[#topic] as String;
        livePairings.removeWhere((PairingInfo p) => p.topic == topic);
      });
      when(() => pairingStore.delete(any())).thenAnswer((Invocation i) async {
        final String topic = i.positionalArguments[0] as String;
        livePairings.removeWhere((PairingInfo p) => p.topic == topic);
      });
      when(
        () => relayClient.unsubscribe(topic: 'late-ok-p'),
      ).thenAnswer((_) => lateOkUnsub.future);
      when(
        () => relayClient.unsubscribe(topic: 'reconcile-timeout-p'),
      ).thenAnswer((_) {
        reconcileTimeoutAttempts++;
        if (reconcileTimeoutAttempts == 1) {
          return hungReconcileUnsub.future;
        }
        return Future<void>.value();
      });

      final Web3WalletService service = Web3WalletService(
        walletKit: walletKit,
        chainResolver: (String _) => nomService,
        inFlightPairWaitTimeout: const Duration(milliseconds: 60),
      );
      addTearDown(() async {
        if (!lateOkUnsub.isCompleted) lateOkUnsub.complete();
        if (!hungReconcileUnsub.isCompleted) hungReconcileUnsub.complete();
        await service.onDispose();
      });
      service.create();
      await service.init();

      // Part 1: Reset unsubscribe for late-ok-p times out, then succeeds late.
      // reconcile-timeout-p also hangs in this reset; simulate it settling on
      // reconnect below.
      await service.disconnectEverything();
      expect(service.pendingRelayUnsubscriptionTopics, contains('late-ok-p'));

      // Complete lateOkUnsub successfully: onSuccess hook must remove late-ok-p
      // so a subsequent reconnect does NOT issue a duplicate unsubscribe.
      lateOkUnsub.complete();
      await Future<void>.delayed(Duration.zero);
      expect(
        service.pendingRelayUnsubscriptionTopics,
        isNot(contains('late-ok-p')),
      );

      // Part 2: Reconcile TimeoutException branch on a separate topic.
      // First settle the initial hung unsubscribe with error, then re-arm a
      // hanging reconcile attempt.
      final Completer<void> secondHungReconcile = Completer<void>();
      addTearDown(() {
        if (!secondHungReconcile.isCompleted) secondHungReconcile.complete();
      });
      hungReconcileUnsub.completeError(StateError('reset socket closed'));
      await Future<void>.delayed(Duration.zero);

      reconcileTimeoutAttempts = 0;
      when(
        () => relayClient.unsubscribe(topic: 'reconcile-timeout-p'),
      ).thenAnswer((_) {
        reconcileTimeoutAttempts++;
        if (reconcileTimeoutAttempts == 1) {
          return secondHungReconcile.future;
        }
        return Future<void>.value();
      });

      // Reconnect 1 hits TimeoutException in reconcile -> keeps topic pending
      // and tracks the timed-out op.
      onRelayConnect.broadcast(EventArgs());
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(reconcileTimeoutAttempts, equals(1));
      expect(
        service.pendingRelayUnsubscriptionTopics,
        contains('reconcile-timeout-p'),
      );
      verify(() => relayClient.unsubscribe(topic: 'late-ok-p')).called(1);

      // Fail the hung reconcile op so it clears from _pendingTimedOutTopicOps.
      secondHungReconcile.completeError(StateError('reconcile socket closed'));
      await Future<void>.delayed(Duration.zero);

      // Part 3: Reconcile is skipped while another reset is active, then runs
      // on the first reconnect after the reset completes.
      activeSessions['gate-s'] = _buildSession(
        topic: 'gate-s',
        selfPublicKey: 'pk-gate',
      );
      final Completer<void> gateResetStarted = Completer<void>();
      final Completer<void> releaseGateReset = Completer<void>();
      addTearDown(() {
        if (!releaseGateReset.isCompleted) releaseGateReset.complete();
      });
      when(
        () => walletKit.disconnectSession(
          topic: 'gate-s',
          reason: any(named: 'reason'),
        ),
      ).thenAnswer((_) async {
        if (!gateResetStarted.isCompleted) gateResetStarted.complete();
        await releaseGateReset.future;
        activeSessions.remove('gate-s');
      });

      final Future<void> activeReset = service.disconnectEverything();
      await gateResetStarted.future;

      onRelayConnect.broadcast(EventArgs());
      await Future<void>.delayed(Duration.zero);
      expect(reconcileTimeoutAttempts, equals(1));

      releaseGateReset.complete();
      await activeReset;

      onRelayConnect.broadcast(EventArgs());
      await Future<void>.delayed(Duration.zero);
      expect(reconcileTimeoutAttempts, equals(2));
      expect(
        service.pendingRelayUnsubscriptionTopics,
        isNot(contains('reconcile-timeout-p')),
      );
    });

    test('terminates cleanly and sweeps newly added pending session cleanups '
        'that arrive mid-reset after record eviction without '
        'looping', () async {
      final Map<String, Map<String, dynamic>> persistedStorage =
          <String, Map<String, dynamic>>{};
      when(() => coreStorage.has(any())).thenAnswer(
        (Invocation i) =>
            persistedStorage.containsKey(i.positionalArguments[0]),
      );
      when(() => coreStorage.get(any())).thenAnswer(
        (Invocation i) => persistedStorage[i.positionalArguments[0]],
      );
      when(() => coreStorage.set(any(), any())).thenAnswer((
        Invocation i,
      ) async {
        persistedStorage[i.positionalArguments[0]
            as String] = Map<String, dynamic>.from(
          i.positionalArguments[1] as Map<String, dynamic>,
        );
      });
      when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
        persistedStorage.remove(i.positionalArguments[0] as String);
      });

      // Unsupported session being cleaned up during init() whose record is
      // evicted before a concurrent reset snapshots live sessions, and whose
      // local key deletion fails while the reset sweep is in flight.
      activeSessions['bad-s'] = _buildSession(
        topic: 'bad-s',
        chainId: 'zenon:42',
        selfPublicKey: 'pk-bad-s',
      );
      activeSessions['good-s'] = _buildSession(
        topic: 'good-s',
        selfPublicKey: 'pk-good-s',
      );

      final Completer<void> badLocalPurgePaused = Completer<void>();
      final Completer<void> releaseBadLocalPurge = Completer<void>();
      final Completer<void> goodResetPaused = Completer<void>();
      final Completer<void> releaseGoodReset = Completer<void>();
      bool failBadKeyPairOnce = true;
      int getAllCalls = 0;

      when(sessionStore.getAll).thenAnswer((_) {
        getAllCalls++;
        if (getAllCalls > 200) {
          throw StateError('Infinite reset loop detected ($getAllCalls calls)');
        }
        return activeSessions.values.toList();
      });
      when(
        () => walletKit.disconnectSession(
          topic: 'bad-s',
          reason: any(named: 'reason'),
        ),
      ).thenThrow(StateError('relay offline'));
      when(() => sessionStore.delete('bad-s')).thenAnswer((_) async {
        activeSessions.remove('bad-s');
      });
      when(() => crypto.deleteKeyPair('pk-bad-s')).thenAnswer((_) async {
        if (failBadKeyPairOnce) {
          failBadKeyPairOnce = false;
          if (!badLocalPurgePaused.isCompleted) {
            badLocalPurgePaused.complete();
          }
          await releaseBadLocalPurge.future;
          throw StateError('transient keychain lock');
        }
      });
      when(
        () => walletKit.disconnectSession(
          topic: 'good-s',
          reason: any(named: 'reason'),
        ),
      ).thenAnswer((_) async {
        if (!goodResetPaused.isCompleted) {
          goodResetPaused.complete();
        }
        await releaseGoodReset.future;
        activeSessions.remove('good-s');
      });

      final Web3WalletService service = buildService();
      addTearDown(() async {
        if (!releaseBadLocalPurge.isCompleted) releaseBadLocalPurge.complete();
        if (!releaseGoodReset.isCompleted) releaseGoodReset.complete();
        await service.onDispose();
      });
      service.create();

      // Step 1: init() enters _disconnectUnsupportedSessions() for 'bad-s',
      // evicts 'bad-s' from activeSessions, and pauses inside deleteKeyPair.
      final Future<void> initFuture = service.init();
      await badLocalPurgePaused.future;

      // Step 2: Relay event reloads stores so 'bad-s' disappears from
      // service.sessions.value before the reset snapshot runs.
      onRelayDisconnect.broadcast(EventArgs());
      expect(
        service.sessions.value.map((SessionData s) => s.topic),
        equals(<String>['good-s']),
      );

      // Step 3: Full reset serializes behind the in-flight
      // _disconnectUnsupportedSessions() local purge and must not start
      // sweeping 'good-s' until 'bad-s' settles.
      final Future<void> resetFuture = service.disconnectEverything();
      await Future<void>.delayed(Duration.zero);
      expect(goodResetPaused.isCompleted, isFalse);

      // Step 4: Release 'bad-s' local purge so it fails, records
      // _pendingSessionCleanups['bad-s'] = 'pk-bad-s', and yields to the
      // waiting reset, which then sweeps both 'good-s' and 'bad-s'.
      releaseBadLocalPurge.complete();
      await initFuture;
      await goodResetPaused.future;
      bool timerFired = false;
      Timer.run(() {
        timerFired = true;
      });
      releaseGoodReset.complete();

      await resetFuture.timeout(const Duration(seconds: 2));
      await Future<void>.delayed(Duration.zero);

      expect(timerFired, isTrue);
      expect(getAllCalls, lessThan(50));
      // The reset waited for _disconnectUnsupportedSessions() to record
      // 'bad-s' into _pendingSessionCleanups, retried deleteKeyPair, and
      // cleared the marker without looping.
      verify(() => crypto.deleteKeyPair('pk-bad-s')).called(2);
      expect(
        persistedStorage.containsKey(Web3WalletService.pendingResetStorageKey),
        isFalse,
      );
    });

    test('protects in-flight unsubscribe epochs from LRU eviction and '
        'preserves newly allocated epochs past 256 protected entries while '
        'still rejecting replaced epochs', () async {
      final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final List<PairingInfo> livePairings = <PairingInfo>[
        PairingInfo(
          topic: 'in-flight-unsub',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: true,
        ),
        PairingInfo(
          topic: 'in-flight-replaced',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: true,
        ),
      ];
      final Completer<void> unsubStarted = Completer<void>();
      final Completer<void> releaseUnsub = Completer<void>();
      final Completer<void> replacedStarted = Completer<void>();
      final Completer<void> releaseReplaced = Completer<void>();

      when(
        pairingStore.getAll,
      ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
      when(() => pairing.disconnect(topic: any(named: 'topic'))).thenAnswer((
        Invocation i,
      ) async {
        final String topic = i.namedArguments[#topic] as String;
        livePairings.removeWhere((PairingInfo p) => p.topic == topic);
      });
      when(() => pairingStore.delete(any())).thenAnswer((Invocation i) async {
        final String topic = i.positionalArguments[0] as String;
        livePairings.removeWhere((PairingInfo p) => p.topic == topic);
      });
      int inFlightAttempts = 0;
      when(() => relayClient.unsubscribe(topic: 'in-flight-unsub')).thenAnswer((
        _,
      ) async {
        inFlightAttempts++;
        if (inFlightAttempts == 1) {
          if (!unsubStarted.isCompleted) unsubStarted.complete();
          await releaseUnsub.future;
          throw StateError('transient relay error');
        }
      });
      when(
        () => relayClient.unsubscribe(topic: 'in-flight-replaced'),
      ).thenAnswer((_) async {
        if (!replacedStarted.isCompleted) replacedStarted.complete();
        await releaseReplaced.future;
        throw StateError('old unsubscribe failed');
      });

      final Web3WalletService service = Web3WalletService(
        walletKit: walletKit,
        chainResolver: (String _) => nomService,
        inFlightPairWaitTimeout: const Duration(milliseconds: 250),
      );
      addTearDown(() async {
        if (!releaseUnsub.isCompleted) releaseUnsub.complete();
        if (!releaseReplaced.isCompleted) releaseReplaced.complete();
        await service.onDispose();
      });
      service.create();
      await service.init();

      // Part 1: While both initial unsubscribes are in flight (not yet in
      // _pendingRelayUnsubscriptions), create >256 unrelated topics to trigger
      // LRU trimming, and confirm a replacement for 'in-flight-replaced'.
      final Future<void> disconnectFuture = service.disconnectAllPairings();
      await Future.wait<void>(<Future<void>>[
        unsubStarted.future,
        replacedStarted.future,
      ]);

      for (int i = 0; i < 270; i++) {
        onPairingCreate.broadcast(PairingEvent(topic: 'unrelated-evict-$i'));
      }
      onPairingCreate.broadcast(PairingEvent(topic: 'in-flight-replaced'));

      releaseUnsub.complete();
      releaseReplaced.complete();
      await disconnectFuture;

      // 'in-flight-unsub' survived trimming and was queued;
      // 'in-flight-replaced' was rejected as stale because a confirmed
      // replacement advanced its epoch.
      expect(
        service.pendingRelayUnsubscriptionTopics,
        contains('in-flight-unsub'),
      );
      expect(
        service.pendingRelayUnsubscriptionTopics,
        isNot(contains('in-flight-replaced')),
      );

      onRelayConnect.broadcast(EventArgs());
      await Future<void>.delayed(Duration.zero);
      expect(inFlightAttempts, equals(2));
      expect(
        service.pendingRelayUnsubscriptionTopics,
        isNot(contains('in-flight-unsub')),
      );

      // Part 2: 257 queued topics (exceeding _maxTrackedPairingEpochs = 256)
      // must all survive epoch allocation and queue insertion without the
      // 257th epoch being evicted before its first insertion.
      final Completer<void> hungSession = Completer<void>();
      addTearDown(() {
        if (!hungSession.isCompleted) hungSession.complete();
      });
      activeSessions['burn-257'] = _buildSession(
        topic: 'burn-257',
        selfPublicKey: 'pk-burn-257',
      );
      when(
        () => walletKit.disconnectSession(
          topic: 'burn-257',
          reason: any(named: 'reason'),
        ),
      ).thenAnswer((_) => hungSession.future);
      when(() => sessionStore.delete('burn-257')).thenAnswer((_) async {
        activeSessions.remove('burn-257');
      });

      final List<String> all257Topics = List<String>.generate(
        257,
        (int i) => 'protected-topic-$i',
      );
      livePairings
        ..clear()
        ..addAll(
          all257Topics.map(
            (String topic) => PairingInfo(
              topic: topic,
              expiry: now + 3600,
              relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
              active: true,
            ),
          ),
        );

      final Web3WalletService service257 = Web3WalletService(
        walletKit: walletKit,
        chainResolver: (String _) => nomService,
        inFlightPairWaitTimeout: const Duration(milliseconds: 60),
      );
      addTearDown(service257.onDispose);
      service257.create();
      await service257.init();

      await service257.disconnectEverything();
      for (final String topic in all257Topics) {
        expect(
          service257.pendingRelayUnsubscriptionTopics,
          contains(topic),
          reason: 'Topic $topic must not be evicted before queue insertion',
        );
      }
      expect(
        service257.pendingRelayUnsubscriptionTopics.length,
        equals(258), // 257 pairings + 'burn-257' session
      );
    });

    test('defers reconciliation while pair() is in flight after writing a '
        'provisional pairing record and retains the retry after pair() '
        'fails without subscribing', () async {
      final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final List<PairingInfo> livePairings = <PairingInfo>[
        PairingInfo(
          topic: 'provisional-p',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: true,
        ),
      ];
      activeSessions['burn-prov'] = _buildSession(
        topic: 'burn-prov',
        selfPublicKey: 'pk-burn-prov',
      );
      final Completer<void> burnSession = Completer<void>();
      final Completer<void> provisionalWritten = Completer<void>();
      final Completer<void> failAfterWrite = Completer<void>();
      bool failPairOnce = true;

      when(
        pairingStore.getAll,
      ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
      when(
        () => walletKit.disconnectSession(
          topic: 'burn-prov',
          reason: any(named: 'reason'),
        ),
      ).thenAnswer((_) => burnSession.future);
      when(() => sessionStore.delete('burn-prov')).thenAnswer((_) async {
        activeSessions.remove('burn-prov');
      });
      when(() => pairing.disconnect(topic: 'provisional-p')).thenAnswer((
        _,
      ) async {
        livePairings.clear();
      });
      when(() => pairingStore.delete('provisional-p')).thenAnswer((_) async {
        livePairings.removeWhere((PairingInfo p) => p.topic == 'provisional-p');
      });
      final List<String> resubscribedTopics = <String>[];
      when(
        () => relayClient.subscribe(options: any(named: 'options')),
      ).thenAnswer((Invocation i) async {
        final SubscribeOptions opts =
            i.namedArguments[#options] as SubscribeOptions;
        resubscribedTopics.add(opts.topic);
        return 'resub-${opts.topic}';
      });
      // Mirrors reown_core 1.5.1 Pairing.pair: writes pairings.set() BEFORE
      // crypto.setSymKey() / relayClient.subscribe(), and leaves that
      // provisional record behind if key persistence throws.
      when(() => walletKit.pair(uri: any(named: 'uri'))).thenAnswer((
        Invocation i,
      ) async {
        final Uri uri = i.namedArguments[#uri] as Uri;
        final String topic = uri.path.split('@').first;
        final PairingInfo provisional = PairingInfo(
          topic: topic,
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: false,
        );
        livePairings
          ..removeWhere((PairingInfo p) => p.topic == topic)
          ..add(provisional);
        if (failPairOnce) {
          failPairOnce = false;
          if (!provisionalWritten.isCompleted) {
            provisionalWritten.complete();
          }
          await failAfterWrite.future;
          throw StateError('setSymKey failed after provisional pairing write');
        }
        onPairingCreate.broadcast(PairingEvent(topic: topic));
        return provisional;
      });

      final Web3WalletService service = Web3WalletService(
        walletKit: walletKit,
        chainResolver: (String _) => nomService,
        inFlightPairWaitTimeout: const Duration(milliseconds: 60),
      );
      addTearDown(() async {
        if (!burnSession.isCompleted) burnSession.complete();
        if (!failAfterWrite.isCompleted) failAfterWrite.complete();
        await service.onDispose();
      });
      service.create();
      await service.init();

      // Mirror reown_core 1.5.1 Pairing._resubscribeAll registered AFTER
      // service.create() (as in Pairing.init()): resubscribes every topic in
      // pairingStore.getAll() on each onRelayConnect.
      onRelayConnect.subscribe((EventArgs? _) {
        for (final PairingInfo p in pairingStore.getAll()) {
          unawaited(
            relayClient.subscribe(options: SubscribeOptions(topic: p.topic)),
          );
        }
      });

      await service.disconnectEverything();
      expect(
        service.pendingRelayUnsubscriptionTopics,
        contains('provisional-p'),
      );

      final Future<PairingInfo> failingPair = service.pair(
        Uri.parse('wc:provisional-p@2?relay-protocol=irn&symKey=abc'),
      );
      final Future<void> failingPairExpectation = expectLater(
        failingPair,
        throwsStateError,
      );
      await provisionalWritten.future;

      // Provisional record is already in pairingStore while pair() is in
      // flight.
      expect(
        pairingStore.getAll().any(
          (PairingInfo p) => p.topic == 'provisional-p',
        ),
        isTrue,
      );

      // Reconnect during in-flight pair must defer (neither unsubscribe nor
      // drop the queued entry despite the provisional record in store).
      onRelayConnect.broadcast(EventArgs());
      await Future<void>.delayed(Duration.zero);
      verifyNever(() => relayClient.unsubscribe(topic: 'provisional-p'));
      expect(
        service.pendingRelayUnsubscriptionTopics,
        contains('provisional-p'),
      );
      resubscribedTopics.clear();

      // Failing pair purges the provisional record locally (pairingStore,
      // symKey, expirer) so Pairing._resubscribeAll will NOT resubscribe it on
      // reconnect, while retaining the pending relay unsubscription.
      failAfterWrite.complete();
      await failingPairExpectation;
      expect(
        pairingStore.getAll().any(
          (PairingInfo p) => p.topic == 'provisional-p',
        ),
        isFalse,
      );
      verify(() => pairingStore.delete('provisional-p')).called(greaterThan(1));
      verify(() => crypto.deleteSymKey('provisional-p')).called(greaterThan(1));
      verify(() => expirer.delete('provisional-p')).called(greaterThan(1));
      expect(
        service.pendingRelayUnsubscriptionTopics,
        contains('provisional-p'),
      );

      // Subsequent reconnect unsubscribes 'provisional-p' and Pairing does NOT
      // resubscribe it because the provisional record was purged.
      onRelayConnect.broadcast(EventArgs());
      await Future<void>.delayed(Duration.zero);
      verify(() => relayClient.unsubscribe(topic: 'provisional-p')).called(1);
      expect(resubscribedTopics, isNot(contains('provisional-p')));
      expect(
        service.pendingRelayUnsubscriptionTopics,
        isNot(contains('provisional-p')),
      );

      // Even if local pairingStore.delete() fails during provisional cleanup,
      // _provisionalPairingTopics still prevents the leftover record from
      // dropping the queued unsubscribe on reconnect.
      when(
        () => pairingStore.delete('provisional-p'),
      ).thenThrow(StateError('disk full'));
      livePairings.add(
        PairingInfo(
          topic: 'provisional-p',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: true,
        ),
      );
      when(
        () => relayClient.unsubscribe(topic: 'provisional-p'),
      ).thenThrow(StateError('offline'));
      await service.disconnectAllPairings();
      expect(
        service.pendingRelayUnsubscriptionTopics,
        contains('provisional-p'),
      );

      failPairOnce = true;
      when(
        () => relayClient.unsubscribe(topic: 'provisional-p'),
      ).thenAnswer((_) async {});
      final Completer<void> secondProvisionalWritten = Completer<void>();
      final Completer<void> secondFail = Completer<void>();
      addTearDown(() {
        if (!secondFail.isCompleted) secondFail.complete();
      });
      when(() => walletKit.pair(uri: any(named: 'uri'))).thenAnswer((
        Invocation i,
      ) async {
        final Uri uri = i.namedArguments[#uri] as Uri;
        final String topic = uri.path.split('@').first;
        final PairingInfo provisional = PairingInfo(
          topic: topic,
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: false,
        );
        livePairings
          ..removeWhere((PairingInfo p) => p.topic == topic)
          ..add(provisional);
        if (failPairOnce) {
          failPairOnce = false;
          secondProvisionalWritten.complete();
          await secondFail.future;
          throw StateError('setSymKey failed again');
        }
        onPairingCreate.broadcast(PairingEvent(topic: topic));
        return provisional;
      });

      final Future<PairingInfo> secondFailingPair = service.pair(
        Uri.parse('wc:provisional-p@2?relay-protocol=irn&symKey=abc2'),
      );
      final Future<void> secondExpectation = expectLater(
        secondFailingPair,
        throwsStateError,
      );
      await secondProvisionalWritten.future;
      secondFail.complete();
      await secondExpectation;

      // Record survived because pairingStore.delete threw, yet reconnect still
      // unsubscribes rather than dropping it as obsolete.
      expect(
        pairingStore.getAll().any(
          (PairingInfo p) => p.topic == 'provisional-p',
        ),
        isTrue,
      );
      onRelayConnect.broadcast(EventArgs());
      await Future<void>.delayed(Duration.zero);
      verify(() => relayClient.unsubscribe(topic: 'provisional-p')).called(2);
      expect(
        service.pendingRelayUnsubscriptionTopics,
        isNot(contains('provisional-p')),
      );

      // A subsequent confirmed pair() clears provisional tracking cleanly.
      final PairingInfo confirmed = await service.pair(
        Uri.parse('wc:provisional-p@2?relay-protocol=irn&symKey=def'),
      );
      expect(confirmed.topic, equals('provisional-p'));
    });

    test('does not advance subscription epoch or drop queued relay '
        'unsubscriptions on activatePairing or onPairingActivate', () async {
      final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final List<PairingInfo> livePairings = <PairingInfo>[
        PairingInfo(
          topic: 'activate-fail-p',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: true,
        ),
        PairingInfo(
          topic: 'activate-ok-p',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: true,
        ),
      ];
      activeSessions['burn-act'] = _buildSession(
        topic: 'burn-act',
        selfPublicKey: 'pk-burn-act',
      );
      final Completer<void> burnSession = Completer<void>();

      when(
        pairingStore.getAll,
      ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
      when(
        () => walletKit.disconnectSession(
          topic: 'burn-act',
          reason: any(named: 'reason'),
        ),
      ).thenAnswer((_) => burnSession.future);
      when(() => sessionStore.delete('burn-act')).thenAnswer((_) async {
        activeSessions.remove('burn-act');
      });
      when(() => pairing.disconnect(topic: any(named: 'topic'))).thenAnswer((
        Invocation i,
      ) async {
        final String topic = i.namedArguments[#topic] as String;
        livePairings.removeWhere((PairingInfo p) => p.topic == topic);
      });
      when(() => pairingStore.delete(any())).thenAnswer((Invocation i) async {
        final String topic = i.positionalArguments[0] as String;
        livePairings.removeWhere((PairingInfo p) => p.topic == topic);
      });
      // Mirrors reown_core 1.5.1 Pairing.activate: broadcasts onPairingActivate
      // BEFORE checking/updating pairingStore.
      when(() => pairing.activate(topic: 'activate-fail-p')).thenAnswer((
        _,
      ) async {
        onPairingActivate.broadcast(
          PairingActivateEvent(topic: 'activate-fail-p', expiry: now + 3600),
        );
        // ReownCoreError does not implement Error/Exception upstream.
        // ignore: only_throw_errors
        throw Errors.getInternalError(Errors.NO_MATCHING_KEY);
      });
      when(() => pairing.activate(topic: 'activate-ok-p')).thenAnswer((
        _,
      ) async {
        onPairingActivate.broadcast(
          PairingActivateEvent(topic: 'activate-ok-p', expiry: now + 3600),
        );
      });

      final Web3WalletService service = Web3WalletService(
        walletKit: walletKit,
        chainResolver: (String _) => nomService,
        inFlightPairWaitTimeout: const Duration(milliseconds: 60),
      );
      addTearDown(() async {
        if (!burnSession.isCompleted) burnSession.complete();
        await service.onDispose();
      });
      service.create();
      await service.init();

      await service.disconnectEverything();
      expect(
        service.pendingRelayUnsubscriptionTopics,
        containsAll(<String>['activate-fail-p', 'activate-ok-p']),
      );

      await expectLater(
        service.activatePairing(topic: 'activate-fail-p'),
        throwsA(isA<ReownCoreError>()),
      );
      await service.activatePairing(topic: 'activate-ok-p');
      onPairingActivate.broadcast(
        PairingActivateEvent(topic: 'activate-fail-p', expiry: now + 7200),
      );

      // Neither failing nor succeeding activation creates a relay subscription,
      // so both queued unsubscriptions remain pending and reconcile on connect.
      expect(
        service.pendingRelayUnsubscriptionTopics,
        containsAll(<String>['activate-fail-p', 'activate-ok-p']),
      );

      onRelayConnect.broadcast(EventArgs());
      await Future<void>.delayed(Duration.zero);

      verify(() => relayClient.unsubscribe(topic: 'activate-fail-p')).called(1);
      verify(() => relayClient.unsubscribe(topic: 'activate-ok-p')).called(1);
      expect(
        service.pendingRelayUnsubscriptionTopics,
        isNot(contains('activate-fail-p')),
      );
      expect(
        service.pendingRelayUnsubscriptionTopics,
        isNot(contains('activate-ok-p')),
      );
    });

    test('ConfirmingRelayClient wired by createDesktopReownCore preserves '
        'subscription ID across failed RPCs while completing local cleanup and '
        'retries on reconnect until relay confirms', () async {
      final ReownCore desktopCore = createDesktopReownCore(
        projectId: 'test-project-id',
        memoryStore: true,
      );
      expect(desktopCore.relayClient, isA<ConfirmingRelayClient>());

      final SharedPrefsStores memStorage = SharedPrefsStores(memoryStore: true);
      await memStorage.init();
      final GenericStore<String> topicMap = GenericStore<String>(
        storage: memStorage,
        context: StoreVersions.CONTEXT_TOPIC_MAP,
        version: StoreVersions.VERSION_TOPIC_MAP,
        fromJson: (dynamic value) => value as String,
      );
      final _MockMessageTracker messageTracker = _MockMessageTracker();
      when(messageTracker.init).thenAnswer((_) async {});
      when(() => messageTracker.delete(any())).thenAnswer((_) async {});
      when(() => core.logger).thenReturn(desktopCore.logger);
      when(() => core.heartbeat).thenReturn(desktopCore.heartbeat);

      final List<Map<String, dynamic>> sentUnsubscribeParams =
          <Map<String, dynamic>>[];
      bool failFirstRpc = true;
      final _TestConfirmingRelayClient confirmingRelay =
          _TestConfirmingRelayClient(
            core: core,
            messageTracker: messageTracker,
            topicMap: topicMap,
            onSendUnsubscribeRpc:
                ({
                  required String method,
                  required Map<String, dynamic> parameters,
                  required int id,
                }) async {
                  expect(method, equals('irn_unsubscribe'));
                  sentUnsubscribeParams.add(
                    Map<String, dynamic>.from(parameters),
                  );
                  if (failFirstRpc) {
                    failFirstRpc = false;
                    throw StateError('socket dropped before relay ACK');
                  }
                  return true;
                },
          );
      await confirmingRelay.init();
      await topicMap.set('rpc-fail-p', 'sub-id-999');

      final List<ErrorEvent?> observedRelayErrors = <ErrorEvent?>[];
      confirmingRelay.onRelayClientError.subscribe(observedRelayErrors.add);

      final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final List<PairingInfo> livePairings = <PairingInfo>[
        PairingInfo(
          topic: 'rpc-fail-p',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: true,
        ),
      ];
      when(() => core.relayClient).thenReturn(confirmingRelay);
      when(
        pairingStore.getAll,
      ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
      when(() => pairing.disconnect(topic: 'rpc-fail-p')).thenAnswer((_) async {
        livePairings.clear();
      });

      final Web3WalletService service = Web3WalletService(
        walletKit: walletKit,
        chainResolver: (String _) => nomService,
        inFlightPairWaitTimeout: const Duration(milliseconds: 100),
      );
      addTearDown(service.onDispose);
      service.create();
      await service.init();

      // Disconnect pairing: ConfirmingRelayClient sends irn_unsubscribe with
      // 'sub-id-999', RPC fails, onRelayClientError fires, SDK local cleanup
      // deletes topicMap and messageTracker, and the topic remains queued.
      await service.disconnectAllPairings();

      expect(sentUnsubscribeParams, hasLength(1));
      expect(
        sentUnsubscribeParams.first,
        equals(<String, dynamic>{'topic': 'rpc-fail-p', 'id': 'sub-id-999'}),
      );
      expect(observedRelayErrors, hasLength(1));
      expect(topicMap.has('rpc-fail-p'), isFalse);
      verify(() => messageTracker.delete('rpc-fail-p')).called(1);
      expect(
        confirmingRelay.preservedUnsubscribeId('rpc-fail-p'),
        equals('sub-id-999'),
      );
      expect(service.pendingRelayUnsubscriptionTopics, contains('rpc-fail-p'));

      // Reconnect reconciles using the preserved 'sub-id-999' (NOT '') and
      // clears the pending entry once the relay confirms.
      confirmingRelay.onRelayClientConnect.broadcast(EventArgs());
      await Future<void>.delayed(Duration.zero);

      expect(sentUnsubscribeParams, hasLength(2));
      expect(
        sentUnsubscribeParams.last,
        equals(<String, dynamic>{'topic': 'rpc-fail-p', 'id': 'sub-id-999'}),
      );
      expect(confirmingRelay.preservedUnsubscribeId('rpc-fail-p'), isNull);
      expect(
        service.pendingRelayUnsubscriptionTopics,
        isNot(contains('rpc-fail-p')),
      );

      // Also verify disconnectSession queues an unconfirmed unsubscribe when
      // SignEngine._deleteSession's inner relayClient.unsubscribe fails RPC
      // while completing local deletion.
      await topicMap.set('sess-unconfirmed', 'sub-id-sess-1');
      activeSessions['sess-unconfirmed'] = _buildSession(
        topic: 'sess-unconfirmed',
        selfPublicKey: 'pk-sess-unconfirmed',
      );
      failFirstRpc = true;
      when(
        () => walletKit.disconnectSession(
          topic: 'sess-unconfirmed',
          reason: any(named: 'reason'),
        ),
      ).thenAnswer((_) async {
        // Mirrors SignEngine._deleteSession calling
        // core.relayClient.unsubscribe followed by local deletion without
        // throwing on RPC failure.
        await confirmingRelay.unsubscribe(topic: 'sess-unconfirmed');
        activeSessions.remove('sess-unconfirmed');
      });

      await service.disconnectSession(topic: 'sess-unconfirmed');
      expect(activeSessions, isEmpty);
      expect(topicMap.has('sess-unconfirmed'), isFalse);
      expect(
        service.pendingRelayUnsubscriptionTopics,
        contains('sess-unconfirmed'),
      );

      confirmingRelay.onRelayClientConnect.broadcast(EventArgs());
      await Future<void>.delayed(Duration.zero);

      expect(
        sentUnsubscribeParams.last,
        equals(<String, dynamic>{
          'topic': 'sess-unconfirmed',
          'id': 'sub-id-sess-1',
        }),
      );
      expect(
        service.pendingRelayUnsubscriptionTopics,
        isNot(contains('sess-unconfirmed')),
      );
    });

    test('retains queued relay unsubscribe when a non-ConfirmingRelayClient '
        'swallows RPC errors via onRelayClientError and returns '
        'normally', () async {
      final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final List<PairingInfo> livePairings = <PairingInfo>[
        PairingInfo(
          topic: 'swallowed-err-p',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: true,
        ),
      ];
      bool emitErrorOnce = true;

      when(
        pairingStore.getAll,
      ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
      when(() => pairing.disconnect(topic: 'swallowed-err-p')).thenAnswer((
        _,
      ) async {
        livePairings.clear();
      });
      when(() => relayClient.unsubscribe(topic: 'swallowed-err-p')).thenAnswer((
        _,
      ) async {
        if (emitErrorOnce) {
          emitErrorOnce = false;
          onRelayError.broadcast(ErrorEvent(StateError('swallowed RPC error')));
        }
      });

      final Web3WalletService service = Web3WalletService(
        walletKit: walletKit,
        chainResolver: (String _) => nomService,
        inFlightPairWaitTimeout: const Duration(milliseconds: 80),
      );
      addTearDown(service.onDispose);
      service.create();
      await service.init();

      await service.disconnectAllPairings();
      verify(() => relayClient.unsubscribe(topic: 'swallowed-err-p')).called(1);
      expect(
        service.pendingRelayUnsubscriptionTopics,
        contains('swallowed-err-p'),
      );

      // Next reconnect succeeds without error and clears the entry.
      onRelayConnect.broadcast(EventArgs());
      await Future<void>.delayed(Duration.zero);
      verify(() => relayClient.unsubscribe(topic: 'swallowed-err-p')).called(1);
      expect(
        service.pendingRelayUnsubscriptionTopics,
        isNot(contains('swallowed-err-p')),
      );
    });

    test('starts pending relay unsubscription reconciliation when a reset '
        'ends on an already-connected relay without needing another connect '
        'event, while preserving unresolved-reset guards', () async {
      final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final List<PairingInfo> livePairings = <PairingInfo>[
        PairingInfo(
          topic: 'reset-exit-p',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: true,
        ),
      ];
      activeSessions['burn-exit'] = _buildSession(
        topic: 'burn-exit',
        selfPublicKey: 'pk-burn-exit',
      );
      final Completer<void> burnSession = Completer<void>();

      when(
        pairingStore.getAll,
      ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
      when(
        () => walletKit.disconnectSession(
          topic: 'burn-exit',
          reason: any(named: 'reason'),
        ),
      ).thenAnswer((_) => burnSession.future);
      when(() => sessionStore.delete('burn-exit')).thenAnswer((_) async {
        activeSessions.remove('burn-exit');
      });
      when(() => pairing.disconnect(topic: 'reset-exit-p')).thenAnswer((
        _,
      ) async {
        livePairings.clear();
      });

      final Web3WalletService service = Web3WalletService(
        walletKit: walletKit,
        chainResolver: (String _) => nomService,
        inFlightPairWaitTimeout: const Duration(milliseconds: 60),
      );
      addTearDown(() async {
        if (!burnSession.isCompleted) burnSession.complete();
        await service.onDispose();
      });
      service.create();
      await service.init();

      // Queue 'reset-exit-p' while relay is offline.
      when(() => relayClient.isConnected).thenReturn(false);
      await service.disconnectEverything();
      expect(
        service.pendingRelayUnsubscriptionTopics,
        contains('reset-exit-p'),
      );
      verifyNever(() => relayClient.unsubscribe(topic: 'reset-exit-p'));

      // Start a second reset that pauses mid-sweep. Relay connects during the
      // reset, so _onRelayClientConnect skips reconciliation.
      activeSessions['gate-exit-s'] = _buildSession(
        topic: 'gate-exit-s',
        selfPublicKey: 'pk-gate-exit',
      );
      final Completer<void> gateStarted = Completer<void>();
      final Completer<void> releaseGate = Completer<void>();
      addTearDown(() {
        if (!releaseGate.isCompleted) releaseGate.complete();
      });
      when(
        () => walletKit.disconnectSession(
          topic: 'gate-exit-s',
          reason: any(named: 'reason'),
        ),
      ).thenAnswer((_) async {
        if (!gateStarted.isCompleted) gateStarted.complete();
        await releaseGate.future;
        activeSessions.remove('gate-exit-s');
      });

      final Future<void> secondReset = service.disconnectEverything();
      await gateStarted.future;

      when(() => relayClient.isConnected).thenReturn(true);
      onRelayConnect.broadcast(EventArgs());
      await Future<void>.delayed(Duration.zero);
      verifyNever(() => relayClient.unsubscribe(topic: 'reset-exit-p'));

      // Ending the reset on an already-connected relay (with
      // _needsRelayReconnectAfterRecovery == false) must automatically kick off
      // reconciliation without waiting for another onRelayConnect event.
      releaseGate.complete();
      await secondReset;
      await Future<void>.delayed(Duration.zero);

      verify(() => relayClient.unsubscribe(topic: 'reset-exit-p')).called(1);
      expect(
        service.pendingRelayUnsubscriptionTopics,
        isNot(contains('reset-exit-p')),
      );

      // Negative guard: if a reset exits unresolved (failed local cleanup),
      // reconciliation must NOT start even when relay is connected.
      when(() => relayClient.isConnected).thenReturn(false);
      livePairings.add(
        PairingInfo(
          topic: 'unresolved-exit-p',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: true,
        ),
      );
      when(() => pairing.disconnect(topic: 'unresolved-exit-p')).thenAnswer((
        _,
      ) async {
        livePairings.clear();
      });
      when(
        () => relayClient.unsubscribe(topic: 'unresolved-exit-p'),
      ).thenThrow(StateError('offline'));
      await service.disconnectAllPairings();
      verify(
        () => relayClient.unsubscribe(topic: 'unresolved-exit-p'),
      ).called(1);
      expect(
        service.pendingRelayUnsubscriptionTopics,
        contains('unresolved-exit-p'),
      );

      activeSessions['stuck-s'] = _buildSession(
        topic: 'stuck-s',
        selfPublicKey: 'pk-stuck',
      );
      when(
        () => walletKit.disconnectSession(
          topic: 'stuck-s',
          reason: any(named: 'reason'),
        ),
      ).thenThrow(StateError('remote failed'));
      when(
        () => sessionStore.delete('stuck-s'),
      ).thenThrow(StateError('storage failed'));
      when(
        () => relayClient.unsubscribe(topic: 'unresolved-exit-p'),
      ).thenAnswer((_) async {});
      when(() => relayClient.isConnected).thenReturn(true);

      await service.disconnectEverything();
      await Future<void>.delayed(Duration.zero);
      verifyNever(() => relayClient.unsubscribe(topic: 'unresolved-exit-p'));
      expect(
        service.pendingRelayUnsubscriptionTopics,
        contains('unresolved-exit-p'),
      );
    });

    test('ConfirmingRelayClient handles offline unsubscribes, in-flight '
        'replacement subscribes, subscribe() bookkeeping, concurrent '
        'unsubscribes, and upstream unconfirmed pickup', () async {
      final ReownCore desktopCore = createDesktopReownCore(
        projectId: 'test-project-id',
        memoryStore: true,
      );
      final SharedPrefsStores memStorage = SharedPrefsStores(memoryStore: true);
      await memStorage.init();
      final GenericStore<String> topicMap = GenericStore<String>(
        storage: memStorage,
        context: StoreVersions.CONTEXT_TOPIC_MAP,
        version: StoreVersions.VERSION_TOPIC_MAP,
        fromJson: (dynamic value) => value as String,
      );
      final _MockMessageTracker messageTracker = _MockMessageTracker();
      when(messageTracker.init).thenAnswer((_) async {});
      when(() => messageTracker.delete(any())).thenAnswer((_) async {});
      when(() => core.logger).thenReturn(desktopCore.logger);
      when(() => core.heartbeat).thenReturn(desktopCore.heartbeat);
      when(() => core.crypto).thenReturn(desktopCore.crypto);
      await desktopCore.storage.init();
      await desktopCore.secureStorage.init();
      await desktopCore.crypto.init();

      final List<Map<String, dynamic>> sentParams = <Map<String, dynamic>>[];
      Future<dynamic> Function({
        required String method,
        required Map<String, dynamic> parameters,
        required int id,
      })
      rpcHandler =
          ({
            required String method,
            required Map<String, dynamic> parameters,
            required int id,
          }) async {
            sentParams.add(Map<String, dynamic>.from(parameters));
            return true;
          };

      final _TestConfirmingRelayClient confirmingRelay =
          _TestConfirmingRelayClient(
            core: core,
            messageTracker: messageTracker,
            topicMap: topicMap,
            onSendUnsubscribeRpc:
                ({
                  required String method,
                  required Map<String, dynamic> parameters,
                  required int id,
                }) =>
                    rpcHandler(method: method, parameters: parameters, id: id),
          );
      await confirmingRelay.init();

      // (a) Offline branch: no RPC sent, returns false, preserves ID, deletes
      // topicMap and messageTracker, marks unconfirmed; next connect sends the
      // preserved ID and clears state.
      await topicMap.set('offline-t', 'sub-offline');
      confirmingRelay.connected = false;

      final bool offlineResult = await confirmingRelay
          .unsubscribeWithConfirmation(topic: 'offline-t');
      expect(offlineResult, isFalse);
      expect(sentParams, isEmpty);
      expect(topicMap.has('offline-t'), isFalse);
      verify(() => messageTracker.delete('offline-t')).called(1);
      expect(
        confirmingRelay.preservedUnsubscribeId('offline-t'),
        equals('sub-offline'),
      );
      expect(confirmingRelay.hasUnconfirmedUnsubscribe('offline-t'), isTrue);

      confirmingRelay.connected = true;
      final bool onlineRetry = await confirmingRelay
          .unsubscribeWithConfirmation(topic: 'offline-t');
      expect(onlineRetry, isTrue);
      expect(
        sentParams,
        equals(<Map<String, dynamic>>[
          <String, dynamic>{'topic': 'offline-t', 'id': 'sub-offline'},
        ]),
      );
      expect(confirmingRelay.preservedUnsubscribeId('offline-t'), isNull);
      expect(confirmingRelay.hasUnconfirmedUnsubscribe('offline-t'), isFalse);

      // (b) Replacement subscribe() completing while unsubscribe RPC is still
      // pending: topicMap keeps the new ID, messageTracker.delete is NOT
      // called, and nothing is flagged unconfirmed.
      await topicMap.set('race-t', 'sub-old');
      final Completer<void> rpcStarted = Completer<void>();
      final Completer<void> releaseRpc = Completer<void>();
      addTearDown(() {
        if (!releaseRpc.isCompleted) releaseRpc.complete();
      });
      rpcHandler =
          ({
            required String method,
            required Map<String, dynamic> parameters,
            required int id,
          }) async {
            sentParams.add(Map<String, dynamic>.from(parameters));
            if (!rpcStarted.isCompleted) rpcStarted.complete();
            await releaseRpc.future;
            throw StateError('old unsubscribe failed after replacement');
          };

      final Future<bool> inFlightUnsub = confirmingRelay
          .unsubscribeWithConfirmation(topic: 'race-t');
      await rpcStarted.future;

      final String newSubId = await confirmingRelay.subscribe(
        options: const SubscribeOptions(topic: 'race-t', skipSubscribe: true),
      );
      expect(newSubId, isNotEmpty);
      expect(topicMap.get('race-t'), equals(newSubId));

      releaseRpc.complete();
      expect(await inFlightUnsub, isFalse);
      expect(topicMap.get('race-t'), equals(newSubId));
      verifyNever(() => messageTracker.delete('race-t'));
      expect(confirmingRelay.hasUnconfirmedUnsubscribe('race-t'), isFalse);
      expect(confirmingRelay.preservedUnsubscribeId('race-t'), isNull);

      // (c) subscribe() bookkeeping: empty-result subscribe preserves state;
      // non-empty subscribe clears preserved ID and unconfirmed flag.
      await topicMap.set('resub-t', 'sub-resub-old');
      confirmingRelay.connected = false;
      expect(
        await confirmingRelay.unsubscribeWithConfirmation(topic: 'resub-t'),
        isFalse,
      );
      expect(
        confirmingRelay.preservedUnsubscribeId('resub-t'),
        equals('sub-resub-old'),
      );
      expect(confirmingRelay.hasUnconfirmedUnsubscribe('resub-t'), isTrue);

      final String failedSub = await confirmingRelay.subscribe(
        options: const SubscribeOptions(
          topic: 'resub-t',
          transportType: TransportType.linkMode,
        ),
      );
      expect(failedSub, isEmpty);
      expect(
        confirmingRelay.preservedUnsubscribeId('resub-t'),
        equals('sub-resub-old'),
      );
      expect(confirmingRelay.hasUnconfirmedUnsubscribe('resub-t'), isTrue);

      final String succeededSub = await confirmingRelay.subscribe(
        options: const SubscribeOptions(topic: 'resub-t', skipSubscribe: true),
      );
      expect(succeededSub, isNotEmpty);
      expect(confirmingRelay.preservedUnsubscribeId('resub-t'), isNull);
      expect(confirmingRelay.hasUnconfirmedUnsubscribe('resub-t'), isFalse);

      // (d) Concurrent unsubscribes for the same topic: if one confirms and
      // clears the kept ID while another fails, the topic is NOT left flagged
      // unconfirmed with an empty ID.
      confirmingRelay.connected = true;
      await topicMap.set('concurrent-t', 'sub-conc');
      final Completer<void> firstPaused = Completer<void>();
      final Completer<void> releaseFirstFail = Completer<void>();
      addTearDown(() {
        if (!releaseFirstFail.isCompleted) releaseFirstFail.complete();
      });
      int concurrentCalls = 0;
      rpcHandler =
          ({
            required String method,
            required Map<String, dynamic> parameters,
            required int id,
          }) async {
            concurrentCalls++;
            sentParams.add(Map<String, dynamic>.from(parameters));
            if (concurrentCalls == 1) {
              if (!firstPaused.isCompleted) firstPaused.complete();
              await releaseFirstFail.future;
              throw StateError('first call timed out');
            }
            return true;
          };

      final Future<bool> failingFirst = confirmingRelay
          .unsubscribeWithConfirmation(topic: 'concurrent-t');
      await firstPaused.future;
      final bool confirmedSecond = await confirmingRelay
          .unsubscribeWithConfirmation(topic: 'concurrent-t');
      expect(confirmedSecond, isTrue);

      releaseFirstFail.complete();
      expect(await failingFirst, isFalse);
      expect(
        confirmingRelay.hasUnconfirmedUnsubscribe('concurrent-t'),
        isFalse,
      );
      expect(confirmingRelay.preservedUnsubscribeId('concurrent-t'), isNull);

      // (e) Upstream unconfirmed unsubscribe (e.g. Pairing._deletePairing on
      // expiry) is picked up and reconciled on the next onRelayClientConnect.
      sentParams.clear();
      await topicMap.set('expired-upstream-t', 'sub-expired-1');
      confirmingRelay.connected = false;
      await confirmingRelay.unsubscribe(topic: 'expired-upstream-t');
      expect(
        confirmingRelay.hasUnconfirmedUnsubscribe('expired-upstream-t'),
        isTrue,
      );

      when(() => core.relayClient).thenReturn(confirmingRelay);
      final Web3WalletService service = Web3WalletService(
        walletKit: walletKit,
        chainResolver: (String _) => nomService,
        inFlightPairWaitTimeout: const Duration(milliseconds: 100),
      );
      addTearDown(service.onDispose);
      service.create();
      await service.init();

      rpcHandler =
          ({
            required String method,
            required Map<String, dynamic> parameters,
            required int id,
          }) async {
            sentParams.add(Map<String, dynamic>.from(parameters));
            return true;
          };
      confirmingRelay.connected = true;
      confirmingRelay.onRelayClientConnect.broadcast(EventArgs());
      await Future<void>.delayed(Duration.zero);

      expect(
        sentParams,
        equals(<Map<String, dynamic>>[
          <String, dynamic>{
            'topic': 'expired-upstream-t',
            'id': 'sub-expired-1',
          },
        ]),
      );
      expect(
        confirmingRelay.hasUnconfirmedUnsubscribe('expired-upstream-t'),
        isFalse,
      );
      expect(
        service.pendingRelayUnsubscriptionTopics,
        isNot(contains('expired-upstream-t')),
      );
    });

    test('bounds hung core.pairing.disconnect in _disconnectPairingsInternal '
        'with shared timeout budget and skips topics already in '
        '_pendingTimedOutTopicOps', () async {
      final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final List<PairingInfo> livePairings = <PairingInfo>[
        PairingInfo(
          topic: 'hung-p1',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: true,
        ),
        PairingInfo(
          topic: 'skipped-p2',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: true,
        ),
      ];
      final Completer<void> hungP1 = Completer<void>();

      when(
        pairingStore.getAll,
      ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
      when(
        () => pairing.disconnect(topic: 'hung-p1'),
      ).thenAnswer((_) => hungP1.future);
      when(() => pairingStore.delete(any())).thenAnswer((Invocation i) async {
        final String topic = i.positionalArguments[0] as String;
        livePairings.removeWhere((PairingInfo p) => p.topic == topic);
      });

      final Web3WalletService service = Web3WalletService(
        walletKit: walletKit,
        chainResolver: (String _) => nomService,
        inFlightPairWaitTimeout: const Duration(milliseconds: 60),
      );
      addTearDown(() async {
        if (!hungP1.isCompleted) hungP1.complete();
        await service.onDispose();
      });
      service.create();
      await service.init();

      // disconnectAllPairings() times out on hung-p1, marks the shared budget
      // exhausted so skipped-p2 skips core.pairing.disconnect(), purges both
      // locally (flushing pairings.persist() for hung-p1), and records both
      // for deferred relay unsubscription.
      await service.disconnectAllPairings();

      verify(() => pairing.disconnect(topic: 'hung-p1')).called(1);
      verifyNever(() => pairing.disconnect(topic: 'skipped-p2'));
      verify(() => pairingStore.delete('hung-p1')).called(1);
      verify(() => pairingStore.delete('skipped-p2')).called(1);
      verify(() => pairingStore.persist()).called(1);
      verifyNever(() => relayClient.unsubscribe(topic: any(named: 'topic')));
      expect(livePairings, isEmpty);
      expect(
        service.pendingRelayUnsubscriptionTopics,
        equals(<String>{'hung-p1', 'skipped-p2'}),
      );

      // Re-add hung-p1 while its original timed-out disconnect is still
      // pending: a subsequent pairing sweep MUST skip core.pairing.disconnect
      // for hung-p1 instead of launching a duplicate remote disconnect, while
      // still purging locally and deferring relay unsubscribe.
      livePairings.add(
        PairingInfo(
          topic: 'hung-p1',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: true,
        ),
      );
      await service.disconnectAllPairings();

      verifyNever(() => pairing.disconnect(topic: 'hung-p1'));
      verify(() => pairingStore.delete('hung-p1')).called(1);
      verify(() => pairingStore.persist()).called(1);
      expect(livePairings, isEmpty);

      // Once hung-p1 settles, reconnect reconciles both topics.
      hungP1.completeError(StateError('socket closed'));
      await Future<void>.delayed(Duration.zero);

      onRelayConnect.broadcast(EventArgs());
      await Future<void>.delayed(Duration.zero);

      verify(() => relayClient.unsubscribe(topic: 'hung-p1')).called(1);
      verify(() => relayClient.unsubscribe(topic: 'skipped-p2')).called(1);
      expect(service.pendingRelayUnsubscriptionTopics, isEmpty);
    });

    test(
      'skips duplicate core.pairing.disconnect in _disconnectPairingsInternal '
      'after _cleanupStalePairings times out on the same topic',
      () async {
        final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final List<PairingInfo> livePairings = <PairingInfo>[
          PairingInfo(
            topic: 'stale-hung-p',
            expiry: now - 10,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: false,
          ),
        ];
        final Completer<void> staleDisconnect = Completer<void>();

        when(
          pairingStore.getAll,
        ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
        when(
          () => pairing.disconnect(topic: 'stale-hung-p'),
        ).thenAnswer((_) => staleDisconnect.future);
        when(() => pairingStore.delete(any())).thenAnswer((Invocation i) async {
          final String topic = i.positionalArguments[0] as String;
          livePairings.removeWhere((PairingInfo p) => p.topic == topic);
        });
        when(() => walletKit.pair(uri: any(named: 'uri'))).thenAnswer((
          _,
        ) async {
          final PairingInfo created = PairingInfo(
            topic: 'fresh-p',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: false,
          );
          livePairings.add(created);
          return created;
        });

        final Web3WalletService service = Web3WalletService(
          walletKit: walletKit,
          chainResolver: (String _) => nomService,
          inFlightPairWaitTimeout: const Duration(milliseconds: 60),
        );
        addTearDown(() async {
          if (!staleDisconnect.isCompleted) staleDisconnect.complete();
          await service.onDispose();
        });
        service.create();
        await service.init();

        // pair() runs _cleanupStalePairings(), timing out on 'stale-hung-p'
        // and tracking it in _pendingTimedOutTopicOps.
        await service.pair(
          Uri.parse('wc:fresh-p@2?relay-protocol=irn&symKey=abc'),
        );
        verify(() => pairing.disconnect(topic: 'stale-hung-p')).called(1);

        // A subsequent disconnectEverything() must NOT call
        // core.pairing.disconnect('stale-hung-p') again, while still calling it
        // for 'fresh-p' and locally purging both.
        await service.disconnectEverything();

        verifyNever(() => pairing.disconnect(topic: 'stale-hung-p'));
        verify(() => pairing.disconnect(topic: 'fresh-p')).called(1);
        verify(() => pairingStore.delete('stale-hung-p')).called(1);
        verify(() => pairingStore.delete('fresh-p')).called(1);
        expect(livePairings, isEmpty);
        expect(
          service.pendingRelayUnsubscriptionTopics,
          contains('stale-hung-p'),
        );
      },
    );

    test(
      'gates disconnectSessions, disconnectAllPairings, and '
      'deactivatePairing against pending and in-flight full resets',
      () async {
        final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final Map<String, Map<String, dynamic>> persistedStorage =
            <String, Map<String, dynamic>>{
              Web3WalletService.pendingResetStorageKey: <String, dynamic>{
                'pending': true,
                'fullReset': true,
              },
            };
        final List<PairingInfo> livePairings = <PairingInfo>[
          PairingInfo(
            topic: 'gated-p',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: true,
          ),
        ];
        activeSessions['gated-s'] = _buildSession(
          topic: 'gated-s',
          selfPublicKey: 'pk-gated',
        );

        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) =>
              persistedStorage.containsKey(i.positionalArguments[0]),
        );
        when(() => coreStorage.get(any())).thenAnswer(
          (Invocation i) => persistedStorage[i.positionalArguments[0]],
        );
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          persistedStorage[i.positionalArguments[0]
              as String] = Map<String, dynamic>.from(
            i.positionalArguments[1] as Map<String, dynamic>,
          );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          persistedStorage.remove(i.positionalArguments[0] as String);
        });
        when(
          pairingStore.getAll,
        ).thenAnswer((_) => List<PairingInfo>.from(livePairings));

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();

        // With a pending reset marker present before init, all three methods
        // must throw StateError without touching SDK disconnect or stores.
        await expectLater(service.disconnectSessions(), throwsStateError);
        await expectLater(service.disconnectAllPairings(), throwsStateError);
        await expectLater(
          service.deactivatePairing(topic: 'gated-p'),
          throwsStateError,
        );
        verifyNever(
          () => walletKit.disconnectSession(
            topic: any(named: 'topic'),
            reason: any(named: 'reason'),
          ),
        );
        verifyNever(() => pairing.disconnect(topic: any(named: 'topic')));
        verifyNever(() => sessionStore.delete(any()));
        verifyNever(() => pairingStore.delete(any()));

        // Clear marker and initialize, then pause an active full reset and
        // confirm all three methods remain gated while reset is in flight.
        persistedStorage.clear();
        await service.init();

        final Completer<void> resetPaused = Completer<void>();
        final Completer<void> releaseReset = Completer<void>();
        addTearDown(() {
          if (!releaseReset.isCompleted) releaseReset.complete();
        });
        when(
          () => walletKit.disconnectSession(
            topic: 'gated-s',
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((_) async {
          if (!resetPaused.isCompleted) resetPaused.complete();
          await releaseReset.future;
          activeSessions.remove('gated-s');
        });
        when(() => pairing.disconnect(topic: 'gated-p')).thenAnswer((_) async {
          livePairings.clear();
        });
        when(() => pairingStore.delete('gated-p')).thenAnswer((_) async {
          livePairings.clear();
        });

        final Future<void> activeReset = service.disconnectEverything();
        await resetPaused.future;

        await expectLater(service.disconnectSessions(), throwsStateError);
        await expectLater(service.disconnectAllPairings(), throwsStateError);
        await expectLater(
          service.deactivatePairing(topic: 'gated-p'),
          throwsStateError,
        );

        releaseReset.complete();
        await activeReset;

        verify(
          () => walletKit.disconnectSession(
            topic: 'gated-s',
            reason: any(named: 'reason'),
          ),
        ).called(1);
        verify(() => pairing.disconnect(topic: 'gated-p')).called(1);
      },
    );

    test('interrupts in-flight disconnectSessions, disconnectAllPairings, '
        'deactivatePairing, and _disconnectUnsupportedSessions when '
        'disconnectEverything starts and hands off cleanup cleanly', () async {
      final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final Map<String, Map<String, dynamic>> persistedStorage =
          <String, Map<String, dynamic>>{};

      when(() => coreStorage.has(any())).thenAnswer(
        (Invocation i) =>
            persistedStorage.containsKey(i.positionalArguments[0]),
      );
      when(() => coreStorage.get(any())).thenAnswer(
        (Invocation i) => persistedStorage[i.positionalArguments[0]],
      );
      when(() => coreStorage.set(any(), any())).thenAnswer((
        Invocation i,
      ) async {
        persistedStorage[i.positionalArguments[0]
            as String] = Map<String, dynamic>.from(
          i.positionalArguments[1] as Map<String, dynamic>,
        );
      });
      when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
        persistedStorage.remove(i.positionalArguments[0] as String);
      });

      // (1) Interrupt in-flight disconnectSessions().
      activeSessions['ds-s1'] = _buildSession(
        topic: 'ds-s1',
        selfPublicKey: 'pk-ds-1',
      );
      final Completer<void> dsStarted = Completer<void>();
      final Completer<void> dsHung = Completer<void>();
      when(
        () => walletKit.disconnectSession(
          topic: 'ds-s1',
          reason: any(named: 'reason'),
        ),
      ).thenAnswer((_) {
        if (!dsStarted.isCompleted) dsStarted.complete();
        return dsHung.future;
      });
      when(() => sessionStore.delete('ds-s1')).thenAnswer((_) async {
        activeSessions.remove('ds-s1');
      });

      final Web3WalletService service = Web3WalletService(
        walletKit: walletKit,
        chainResolver: (String _) => nomService,
        inFlightPairWaitTimeout: const Duration(milliseconds: 200),
      );
      addTearDown(() async {
        if (!dsHung.isCompleted) dsHung.complete();
        await service.onDispose();
      });
      service.create();
      await service.init();

      final Future<void> dsFuture = service.disconnectSessions();
      final Future<void> dsExpectation = expectLater(
        dsFuture,
        throwsStateError,
      );
      await dsStarted.future;

      await service.disconnectEverything();
      await dsExpectation;

      expect(activeSessions, isEmpty);
      verify(() => crypto.deleteKeyPair('pk-ds-1')).called(1);
      expect(
        persistedStorage.containsKey(Web3WalletService.pendingResetStorageKey),
        isFalse,
      );

      // (2) Interrupt in-flight disconnectAllPairings().
      final List<PairingInfo> livePairings = <PairingInfo>[
        PairingInfo(
          topic: 'dap-p1',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: true,
        ),
      ];
      final Completer<void> dapStarted = Completer<void>();
      final Completer<void> dapHung = Completer<void>();
      addTearDown(() {
        if (!dapHung.isCompleted) dapHung.complete();
      });
      when(
        pairingStore.getAll,
      ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
      when(() => pairing.disconnect(topic: 'dap-p1')).thenAnswer((_) {
        if (!dapStarted.isCompleted) dapStarted.complete();
        return dapHung.future;
      });
      when(() => pairingStore.delete('dap-p1')).thenAnswer((_) async {
        livePairings.removeWhere((PairingInfo p) => p.topic == 'dap-p1');
      });

      final Future<void> dapFuture = service.disconnectAllPairings();
      final Future<void> dapExpectation = expectLater(
        dapFuture,
        throwsStateError,
      );
      await dapStarted.future;

      await service.disconnectEverything();
      await dapExpectation;

      expect(livePairings, isEmpty);
      verify(() => crypto.deleteSymKey('dap-p1')).called(1);
      expect(
        persistedStorage.containsKey(Web3WalletService.pendingResetStorageKey),
        isFalse,
      );

      // (3) Interrupt in-flight deactivatePairing().
      livePairings.add(
        PairingInfo(
          topic: 'deact-p1',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: true,
        ),
      );
      final Completer<void> deactStarted = Completer<void>();
      final Completer<void> deactHung = Completer<void>();
      addTearDown(() {
        if (!deactHung.isCompleted) deactHung.complete();
      });
      when(() => pairing.disconnect(topic: 'deact-p1')).thenAnswer((_) {
        if (!deactStarted.isCompleted) deactStarted.complete();
        return deactHung.future;
      });
      when(() => pairingStore.delete('deact-p1')).thenAnswer((_) async {
        livePairings.removeWhere((PairingInfo p) => p.topic == 'deact-p1');
      });

      final Future<void> deactFuture = service.deactivatePairing(
        topic: 'deact-p1',
      );
      final Future<void> deactExpectation = expectLater(
        deactFuture,
        throwsStateError,
      );
      await deactStarted.future;

      await service.disconnectEverything();
      await deactExpectation;

      expect(livePairings, isEmpty);
      verify(() => crypto.deleteSymKey('deact-p1')).called(1);
      expect(
        persistedStorage.containsKey(Web3WalletService.pendingResetStorageKey),
        isFalse,
      );

      // (4) Interrupt _disconnectUnsupportedSessions() mid-remote-disconnect
      // on a fresh service instance.
      final Web3WalletService service2 = Web3WalletService(
        walletKit: walletKit,
        chainResolver: (String _) => nomService,
        inFlightPairWaitTimeout: const Duration(milliseconds: 200),
      );
      final Completer<void> unsupStarted = Completer<void>();
      final Completer<void> unsupHung = Completer<void>();
      addTearDown(() async {
        if (!unsupHung.isCompleted) unsupHung.complete();
        await service2.onDispose();
      });
      activeSessions['unsup-s1'] = _buildSession(
        topic: 'unsup-s1',
        chainId: 'zenon:999',
        selfPublicKey: 'pk-unsup-1',
      );
      when(
        () => walletKit.disconnectSession(
          topic: 'unsup-s1',
          reason: any(named: 'reason'),
        ),
      ).thenAnswer((_) {
        if (!unsupStarted.isCompleted) unsupStarted.complete();
        return unsupHung.future;
      });
      when(() => sessionStore.delete('unsup-s1')).thenAnswer((_) async {
        activeSessions.remove('unsup-s1');
      });

      service2.create();
      final Future<void> initFuture = service2.init();
      await unsupStarted.future;

      await service2.disconnectEverything();
      await initFuture;

      expect(activeSessions, isEmpty);
      verify(() => crypto.deleteKeyPair('pk-unsup-1')).called(1);
      expect(
        persistedStorage.containsKey(Web3WalletService.pendingResetStorageKey),
        isFalse,
      );
    });

    test('disconnectSessions and disconnectAllPairings merge pending cleanup '
        'entries instead of clearing entries added concurrently', () async {
      final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      activeSessions['bulk-s1'] = _buildSession(
        topic: 'bulk-s1',
        selfPublicKey: 'pk-bulk-1',
      );
      final Completer<void> bulkSessionPaused = Completer<void>();
      final Completer<void> releaseBulkSession = Completer<void>();
      addTearDown(() {
        if (!releaseBulkSession.isCompleted) releaseBulkSession.complete();
      });

      when(
        () => walletKit.disconnectSession(
          topic: 'bulk-s1',
          reason: any(named: 'reason'),
        ),
      ).thenAnswer((_) async {
        if (!bulkSessionPaused.isCompleted) bulkSessionPaused.complete();
        await releaseBulkSession.future;
        activeSessions.remove('bulk-s1');
      });

      final Web3WalletService service = buildService();
      addTearDown(service.onDispose);
      service.create();
      await service.init();

      // Start disconnectSessions() and pause it mid-flight.
      final Future<void> bulkSessionsFuture = service.disconnectSessions();
      await bulkSessionPaused.future;

      // While disconnectSessions() is in flight, a separate disconnectSession()
      // fails local cleanup for 'late-s2' and adds it to pending cleanups.
      activeSessions['late-s2'] = _buildSession(
        topic: 'late-s2',
        selfPublicKey: 'pk-late-2',
      );
      when(
        () => walletKit.disconnectSession(
          topic: 'late-s2',
          reason: any(named: 'reason'),
        ),
      ).thenThrow(StateError('remote failed'));
      when(() => sessionStore.delete('late-s2')).thenAnswer((_) async {
        activeSessions.remove('late-s2');
      });
      bool failLateKeyOnce = true;
      when(() => crypto.deleteKeyPair('pk-late-2')).thenAnswer((_) async {
        if (failLateKeyOnce) {
          failLateKeyOnce = false;
          throw StateError('transient keychain error');
        }
      });

      await expectLater(
        service.disconnectSession(topic: 'late-s2'),
        throwsStateError,
      );

      // Now finish disconnectSessions(): it must NOT clear 'late-s2' from
      // _pendingSessionCleanups.
      releaseBulkSession.complete();
      await bulkSessionsFuture;

      // A subsequent disconnectSessions() must pick up 'late-s2' from
      // _pendingSessionCleanups and retry deleteKeyPair('pk-late-2').
      await service.disconnectSessions();
      verify(() => crypto.deleteKeyPair('pk-late-2')).called(2);

      // Now verify the same non-destructive merge for disconnectAllPairings().
      final List<PairingInfo> livePairings = <PairingInfo>[
        PairingInfo(
          topic: 'bulk-p1',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: true,
        ),
      ];
      final Completer<void> bulkPairingPaused = Completer<void>();
      final Completer<void> releaseBulkPairing = Completer<void>();
      addTearDown(() {
        if (!releaseBulkPairing.isCompleted) releaseBulkPairing.complete();
      });

      when(
        pairingStore.getAll,
      ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
      when(() => pairing.disconnect(topic: 'bulk-p1')).thenAnswer((_) async {
        if (!bulkPairingPaused.isCompleted) bulkPairingPaused.complete();
        await releaseBulkPairing.future;
        livePairings.removeWhere((PairingInfo p) => p.topic == 'bulk-p1');
      });
      when(() => pairingStore.delete(any())).thenAnswer((Invocation i) async {
        final String topic = i.positionalArguments[0] as String;
        livePairings.removeWhere((PairingInfo p) => p.topic == topic);
      });

      final Future<void> firstPairSweep = service.disconnectAllPairings();
      await bulkPairingPaused.future;

      // While firstPairSweep is in flight, a second pairing 'late-p2' appears
      // and a second disconnectAllPairings() fails local symKey cleanup for it.
      livePairings.add(
        PairingInfo(
          topic: 'late-p2',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: true,
        ),
      );
      when(() => pairing.disconnect(topic: 'late-p2')).thenAnswer((_) async {
        livePairings.removeWhere((PairingInfo p) => p.topic == 'late-p2');
      });
      bool failLateSymKeyOnce = true;
      when(() => crypto.deleteSymKey('late-p2')).thenAnswer((_) async {
        if (failLateSymKeyOnce) {
          failLateSymKeyOnce = false;
          throw StateError('transient symKey error');
        }
      });

      await service.disconnectAllPairings();

      // Now finish firstPairSweep: it must NOT wipe 'late-p2' from
      // _pendingPairingCleanups.
      releaseBulkPairing.complete();
      await firstPairSweep;

      // Next disconnectAllPairings() retries 'late-p2' and succeeds.
      await service.disconnectAllPairings();
      verify(() => crypto.deleteSymKey('late-p2')).called(2);
    });

    test('persists pending relay unsubscriptions across cold restarts '
        'separately from reset marker, reconciles on reconnect, and protects '
        'live/restored topics', () async {
      final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final Map<String, Map<String, dynamic>> persistedStorage =
          <String, Map<String, dynamic>>{};
      final List<PairingInfo> livePairings = <PairingInfo>[
        PairingInfo(
          topic: 'cold-p1',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: true,
        ),
        PairingInfo(
          topic: 'restored-live-p',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: true,
        ),
      ];
      activeSessions['cold-s1'] = _buildSession(
        topic: 'cold-s1',
        selfPublicKey: 'pk-cold-s1',
      );
      final Completer<void> hungColdSession = Completer<void>();

      when(() => coreStorage.has(any())).thenAnswer(
        (Invocation i) =>
            persistedStorage.containsKey(i.positionalArguments[0]),
      );
      when(() => coreStorage.get(any())).thenAnswer(
        (Invocation i) => persistedStorage[i.positionalArguments[0]],
      );
      when(() => coreStorage.set(any(), any())).thenAnswer((
        Invocation i,
      ) async {
        persistedStorage[i.positionalArguments[0]
            as String] = Map<String, dynamic>.from(
          i.positionalArguments[1] as Map<String, dynamic>,
        );
      });
      when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
        persistedStorage.remove(i.positionalArguments[0] as String);
      });
      when(
        pairingStore.getAll,
      ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
      when(
        () => walletKit.disconnectSession(
          topic: 'cold-s1',
          reason: any(named: 'reason'),
        ),
      ).thenAnswer((_) => hungColdSession.future);
      when(() => sessionStore.delete(any())).thenAnswer((Invocation i) async {
        activeSessions.remove(i.positionalArguments[0] as String);
      });
      when(() => pairingStore.delete(any())).thenAnswer((Invocation i) async {
        final String topic = i.positionalArguments[0] as String;
        livePairings.removeWhere((PairingInfo p) => p.topic == topic);
      });

      // Run 1: full reset exhausts timeout budget -> reset marker cleared,
      // pending relay unsubscriptions persisted separately.
      final Web3WalletService firstRun = Web3WalletService(
        walletKit: walletKit,
        chainResolver: (String _) => nomService,
        inFlightPairWaitTimeout: const Duration(milliseconds: 60),
      );
      addTearDown(() async {
        if (!hungColdSession.isCompleted) hungColdSession.complete();
        await firstRun.onDispose();
      });
      firstRun.create();
      await firstRun.init();
      await firstRun.disconnectEverything();

      expect(
        persistedStorage.containsKey(Web3WalletService.pendingResetStorageKey),
        isFalse,
      );
      expect(
        persistedStorage[Web3WalletService
            .pendingRelayUnsubscriptionsStorageKey]?['topics'],
        equals(<String>['cold-p1', 'cold-s1', 'restored-live-p']),
      );

      // Simulating app exit via onDispose() MUST preserve persisted pending
      // relay unsubscriptions on disk.
      await firstRun.onDispose();
      expect(
        persistedStorage.containsKey(
          Web3WalletService.pendingRelayUnsubscriptionsStorageKey,
        ),
        isTrue,
      );

      // Run 2 (cold restart): 'restored-live-p' is restored as a live pairing
      // and 'cold-s1' is restored as a live session in stores; neither may be
      // unsubscribed, while 'cold-p1' must reconcile on reconnect and clear
      // persisted storage only after confirmation.
      livePairings.add(
        PairingInfo(
          topic: 'restored-live-p',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: true,
        ),
      );
      activeSessions['cold-s1'] = _buildSession(
        topic: 'cold-s1',
        selfPublicKey: 'pk-cold-s1-live',
      );
      when(() => relayClient.isConnected).thenReturn(false);

      final Web3WalletService secondRun = Web3WalletService(
        walletKit: walletKit,
        chainResolver: (String _) => nomService,
        inFlightPairWaitTimeout: const Duration(milliseconds: 60),
      );
      addTearDown(secondRun.onDispose);
      secondRun.create();
      await secondRun.init();

      // Live/restored topics were pruned immediately; only 'cold-p1' remains.
      expect(
        secondRun.pendingRelayUnsubscriptionTopics,
        equals(<String>{'cold-p1'}),
      );
      expect(
        persistedStorage[Web3WalletService
            .pendingRelayUnsubscriptionsStorageKey]?['topics'],
        equals(<String>['cold-p1']),
      );

      // Pending relay unsubscriptions must NOT block pair() (no reset marker).
      when(() => walletKit.pair(uri: any(named: 'uri'))).thenAnswer((_) async {
        final PairingInfo created = PairingInfo(
          topic: 'new-cold-pair',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: false,
        );
        livePairings.add(created);
        return created;
      });
      final PairingInfo paired = await secondRun.pair(
        Uri.parse('wc:new-cold-pair@2?relay-protocol=irn&symKey=abc'),
      );
      expect(paired.topic, equals('new-cold-pair'));

      // First reconnect fails -> 'cold-p1' MUST remain persisted on disk!
      bool failFirstUnsub = true;
      when(() => relayClient.unsubscribe(topic: 'cold-p1')).thenAnswer((
        _,
      ) async {
        if (failFirstUnsub) {
          failFirstUnsub = false;
          throw StateError('relay error');
        }
      });
      when(() => relayClient.isConnected).thenReturn(true);
      onRelayConnect.broadcast(EventArgs());
      await Future<void>.delayed(Duration.zero);

      verify(() => relayClient.unsubscribe(topic: 'cold-p1')).called(1);
      verifyNever(() => relayClient.unsubscribe(topic: 'restored-live-p'));
      verifyNever(() => relayClient.unsubscribe(topic: 'cold-s1'));
      expect(
        persistedStorage[Web3WalletService
            .pendingRelayUnsubscriptionsStorageKey]?['topics'],
        equals(<String>['cold-p1']),
      );

      // Second reconnect confirms -> persisted storage key is deleted.
      onRelayConnect.broadcast(EventArgs());
      await Future<void>.delayed(Duration.zero);

      verify(() => relayClient.unsubscribe(topic: 'cold-p1')).called(1);
      expect(secondRun.pendingRelayUnsubscriptionTopics, isEmpty);
      expect(
        persistedStorage.containsKey(
          Web3WalletService.pendingRelayUnsubscriptionsStorageKey,
        ),
        isFalse,
      );
    });

    test('persists ConfirmingRelayClient subscription IDs across cold restart '
        'and reconciles automatically when relay connects '
        'during init', () async {
      final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final ReownCore desktopCore = createDesktopReownCore(
        projectId: 'test-project-id',
        memoryStore: true,
      );
      final SharedPrefsStores memStorage = SharedPrefsStores(memoryStore: true);
      await memStorage.init();
      final GenericStore<String> topicMap = GenericStore<String>(
        storage: memStorage,
        context: StoreVersions.CONTEXT_TOPIC_MAP,
        version: StoreVersions.VERSION_TOPIC_MAP,
        fromJson: (dynamic value) => value as String,
      );
      final _MockMessageTracker messageTracker = _MockMessageTracker();
      when(messageTracker.init).thenAnswer((_) async {});
      when(() => messageTracker.delete(any())).thenAnswer((_) async {});
      when(() => core.logger).thenReturn(desktopCore.logger);
      when(() => core.heartbeat).thenReturn(desktopCore.heartbeat);
      when(() => core.crypto).thenReturn(desktopCore.crypto);
      await desktopCore.storage.init();
      await desktopCore.secureStorage.init();
      await desktopCore.crypto.init();

      final Map<String, Map<String, dynamic>> persistedStorage =
          <String, Map<String, dynamic>>{};
      when(() => coreStorage.has(any())).thenAnswer(
        (Invocation i) =>
            persistedStorage.containsKey(i.positionalArguments[0]),
      );
      when(() => coreStorage.get(any())).thenAnswer(
        (Invocation i) => persistedStorage[i.positionalArguments[0]],
      );
      when(() => coreStorage.set(any(), any())).thenAnswer((
        Invocation i,
      ) async {
        persistedStorage[i.positionalArguments[0]
            as String] = Map<String, dynamic>.from(
          i.positionalArguments[1] as Map<String, dynamic>,
        );
      });
      when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
        persistedStorage.remove(i.positionalArguments[0] as String);
      });

      final List<Map<String, dynamic>> sentParams = <Map<String, dynamic>>[];
      final _TestConfirmingRelayClient firstRelay = _TestConfirmingRelayClient(
        core: core,
        messageTracker: messageTracker,
        topicMap: topicMap,
        onSendUnsubscribeRpc:
            ({
              required String method,
              required Map<String, dynamic> parameters,
              required int id,
            }) async {
              sentParams.add(Map<String, dynamic>.from(parameters));
              return true;
            },
      );
      await firstRelay.init();
      await topicMap.set('cold-sub-p', 'sub-id-cold-123');
      firstRelay.connected = false;

      final List<PairingInfo> livePairings = <PairingInfo>[
        PairingInfo(
          topic: 'cold-sub-p',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: true,
        ),
      ];
      when(() => core.relayClient).thenReturn(firstRelay);
      when(
        pairingStore.getAll,
      ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
      when(() => pairing.disconnect(topic: 'cold-sub-p')).thenAnswer((_) async {
        livePairings.clear();
      });
      when(() => pairingStore.delete('cold-sub-p')).thenAnswer((_) async {
        livePairings.clear();
      });

      final Web3WalletService firstService = Web3WalletService(
        walletKit: walletKit,
        chainResolver: (String _) => nomService,
        inFlightPairWaitTimeout: const Duration(milliseconds: 100),
      );
      addTearDown(firstService.onDispose);
      firstService.create();
      await firstService.init();

      // Offline disconnect deletes topicMap locally while preserving
      // 'sub-id-cold-123' in persisted pending relay unsubscriptions.
      await firstService.disconnectAllPairings();
      expect(topicMap.has('cold-sub-p'), isFalse);
      expect(sentParams, isEmpty);
      expect(
        persistedStorage[Web3WalletService
            .pendingRelayUnsubscriptionsStorageKey]?['subscriptionIds'],
        equals(<String, String>{'cold-sub-p': 'sub-id-cold-123'}),
      );
      await firstService.onDispose();

      // Cold restart with a brand new ConfirmingRelayClient (empty in-memory
      // _preservedUnsubscribeIds) that is ALREADY connected by the time init()
      // completes -> must restore 'sub-id-cold-123', send irn_unsubscribe with
      // that exact ID, and delete the persisted storage entry.
      final _TestConfirmingRelayClient secondRelay = _TestConfirmingRelayClient(
        core: core,
        messageTracker: messageTracker,
        topicMap: topicMap,
        onSendUnsubscribeRpc:
            ({
              required String method,
              required Map<String, dynamic> parameters,
              required int id,
            }) async {
              sentParams.add(Map<String, dynamic>.from(parameters));
              return true;
            },
      );
      await secondRelay.init();
      secondRelay.connected = true;
      when(() => core.relayClient).thenReturn(secondRelay);

      final Web3WalletService secondService = Web3WalletService(
        walletKit: walletKit,
        chainResolver: (String _) => nomService,
        inFlightPairWaitTimeout: const Duration(milliseconds: 100),
      );
      addTearDown(secondService.onDispose);
      secondService.create();
      await secondService.init();
      await Future<void>.delayed(Duration.zero);

      expect(
        sentParams,
        equals(<Map<String, dynamic>>[
          <String, dynamic>{'topic': 'cold-sub-p', 'id': 'sub-id-cold-123'},
        ]),
      );
      expect(secondService.pendingRelayUnsubscriptionTopics, isEmpty);
      expect(
        persistedStorage.containsKey(
          Web3WalletService.pendingRelayUnsubscriptionsStorageKey,
        ),
        isFalse,
      );
    });

    test('preserves previously persisted pending relay unsubscriptions when '
        'cold restart also executes a pending reset marker', () async {
      final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final Map<String, Map<String, dynamic>> persistedStorage =
          <String, Map<String, dynamic>>{
            Web3WalletService.pendingResetStorageKey: <String, dynamic>{
              'pending': true,
              'fullReset': true,
            },
            Web3WalletService.pendingRelayUnsubscriptionsStorageKey:
                <String, dynamic>{
                  'topics': <String>['prior-cold-topic'],
                },
          };
      final List<PairingInfo> livePairings = <PairingInfo>[
        PairingInfo(
          topic: 'new-reset-p',
          expiry: now + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: true,
        ),
      ];
      final Completer<void> hungResetPairing = Completer<void>();

      when(() => coreStorage.has(any())).thenAnswer(
        (Invocation i) =>
            persistedStorage.containsKey(i.positionalArguments[0]),
      );
      when(() => coreStorage.get(any())).thenAnswer(
        (Invocation i) => persistedStorage[i.positionalArguments[0]],
      );
      when(() => coreStorage.set(any(), any())).thenAnswer((
        Invocation i,
      ) async {
        persistedStorage[i.positionalArguments[0]
            as String] = Map<String, dynamic>.from(
          i.positionalArguments[1] as Map<String, dynamic>,
        );
      });
      when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
        persistedStorage.remove(i.positionalArguments[0] as String);
      });
      when(
        pairingStore.getAll,
      ).thenAnswer((_) => List<PairingInfo>.from(livePairings));
      when(
        () => pairing.disconnect(topic: 'new-reset-p'),
      ).thenAnswer((_) => hungResetPairing.future);
      when(() => pairingStore.delete('new-reset-p')).thenAnswer((_) async {
        livePairings.clear();
      });

      final Web3WalletService service = Web3WalletService(
        walletKit: walletKit,
        chainResolver: (String _) => nomService,
        inFlightPairWaitTimeout: const Duration(milliseconds: 60),
      );
      addTearDown(() async {
        if (!hungResetPairing.isCompleted) hungResetPairing.complete();
        await service.onDispose();
      });
      service.create();
      await service.init();

      // Both the previously persisted topic AND the newly budget-exhausted
      // topic must be present in memory and on disk.
      expect(
        persistedStorage.containsKey(Web3WalletService.pendingResetStorageKey),
        isFalse,
      );
      expect(
        service.pendingRelayUnsubscriptionTopics,
        equals(<String>{'prior-cold-topic', 'new-reset-p'}),
      );
      expect(
        persistedStorage[Web3WalletService
            .pendingRelayUnsubscriptionsStorageKey]?['topics'],
        equals(<String>['new-reset-p', 'prior-cold-topic']),
      );

      // Settle hung reset pairing and reconnect: both topics reconcile and
      // persisted storage is cleaned up.
      hungResetPairing.completeError(StateError('socket closed'));
      await Future<void>.delayed(Duration.zero);

      onRelayConnect.broadcast(EventArgs());
      await Future<void>.delayed(Duration.zero);

      verify(
        () => relayClient.unsubscribe(topic: 'prior-cold-topic'),
      ).called(1);
      verify(() => relayClient.unsubscribe(topic: 'new-reset-p')).called(1);
      expect(service.pendingRelayUnsubscriptionTopics, isEmpty);
      expect(
        persistedStorage.containsKey(
          Web3WalletService.pendingRelayUnsubscriptionsStorageKey,
        ),
        isFalse,
      );
    });

    test(
      'declinePendingSessionRequest returns false without rejecting when '
      'approval/signing is already in flight',
      () async {
        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();

        // Populate pending request after init() so reviewPendingSessionRequest
        // drives the in-flight approval rather than startup backlog drain.
        final SessionData session = _buildSession(topic: 'session-inflight');
        activeSessions['session-inflight'] = session;
        pendingRequests['88'] = const SessionRequest(
          id: 88,
          topic: 'session-inflight',
          method: 'znn_sign',
          chainId: 'zenon:1',
          params: 'sign-me',
          verifyContext: VerifyContext(
            origin: 'https://example.invalid',
            validation: Validation.VALID,
            verifyUrl: '',
          ),
        );

        final Completer<String> signingGate = Completer<String>();
        when(
          () => nomService.handleZnnSign(
            'session-inflight',
            'sign-me',
            requestId: 88,
            verifyContext: any(named: 'verifyContext'),
          ),
        ).thenAnswer((_) => signingGate.future);
        when(
          () => walletKit.respondSessionRequest(
            topic: 'session-inflight',
            response: any(named: 'response'),
          ),
        ).thenAnswer((_) async {
          pendingRequests.remove('88');
        });

        // Start approval (now paused mid-signing/PoW).
        final Future<bool> reviewFuture = service.reviewPendingSessionRequest(
          '88',
        );
        await Future<void>.delayed(Duration.zero);

        // Concurrent decline from Notifications Drawer MUST abort immediately
        // and return false without sending USER_REJECTED to the dApp!
        final bool declinedWhileInFlight = await service
            .declinePendingSessionRequest('88');
        expect(declinedWhileInFlight, isFalse);
        verifyNever(
          () => walletKit.respondSessionRequest(
            topic: any(named: 'topic'),
            response: any(named: 'response'),
          ),
        );

        // Complete signing -> dApp receives ONLY the signed result.
        signingGate.complete('sig-ok');
        expect(await reviewFuture, isTrue);

        final List<dynamic> captured = verify(
          () => walletKit.respondSessionRequest(
            topic: 'session-inflight',
            response: captureAny(named: 'response'),
          ),
        ).captured;
        expect(captured, hasLength(1));
        final JsonRpcResponse<dynamic> response =
            captured.single as JsonRpcResponse<dynamic>;
        expect(response.id, 88);
        expect(response.result, 'sig-ok');
        expect(response.error, isNull);
      },
    );

    test(
      'declinePendingSessionProposal returns false while proposal approval is '
      'in flight, and rejects cleanly when idle',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        const MethodChannel windowManagerChannel = MethodChannel(
          'window_manager',
        );
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(windowManagerChannel, (
              MethodCall call,
            ) async {
              if (call.method == 'isFocused' || call.method == 'isVisible') {
                return true;
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(windowManagerChannel, null);
        });

        final ProposalData proposal = ProposalData(
          id: 91,
          expiry: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
          relays: <Relay>[Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL)],
          proposer: const ConnectionMetadata(
            publicKey: 'peer-pub',
            metadata: PairingMetadata(
              name: 'Bridge dApp',
              description: 'Bridge',
              url: 'https://bridge.example',
            ),
          ),
          requiredNamespaces: const <String, RequiredNamespace>{
            'zenon': RequiredNamespace(
              chains: <String>['zenon:1'],
              methods: <String>['znn_info'],
              events: <String>['addressChange'],
            ),
          },
          optionalNamespaces: const <String, RequiredNamespace>{},
          pairingTopic: 'pair-91',
        );
        final Map<String, ProposalData> pendingProposals =
            <String, ProposalData>{'91': proposal};
        when(
          () => walletKit.getPendingSessionProposals(),
        ).thenAnswer((_) => Map<String, ProposalData>.from(pendingProposals));

        final Completer<ApproveResponse> approveGate =
            Completer<ApproveResponse>();
        when(
          () => walletKit.approveSession(
            id: 91,
            namespaces: any(named: 'namespaces'),
          ),
        ).thenAnswer((_) => approveGate.future);
        when(
          () => walletKit.rejectSession(
            id: 91,
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((_) async {
          pendingProposals.remove('91');
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();

        // Start approval (paused inside walletKit.approveSession).
        final Future<ApproveResponse> approveFuture = service.approveSession(
          id: 91,
          namespaces: <String, Namespace>{
            'zenon': const Namespace(
              chains: <String>['zenon:1'],
              accounts: <String>[
                'zenon:1:z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7',
              ],
              methods: <String>['znn_info'],
              events: <String>['addressChange'],
            ),
          },
          pairingTopic: 'pair-91',
        );
        await Future<void>.delayed(Duration.zero);

        // Concurrent decline MUST return false and MUST NOT call rejectSession.
        expect(await service.declinePendingSessionProposal('91'), isFalse);
        verifyNever(
          () => walletKit.rejectSession(
            id: any(named: 'id'),
            reason: any(named: 'reason'),
          ),
        );

        // If approval errors out (not finalized), idle decline now succeeds.
        approveGate.completeError(StateError('relay timeout'));
        await expectLater(approveFuture, throwsStateError);

        expect(await service.declinePendingSessionProposal('91'), isTrue);
        verify(
          () => walletKit.rejectSession(
            id: 91,
            reason: any(named: 'reason'),
          ),
        ).called(1);
      },
    );

    test(
      'automatically migrates pre-existing authoritative:true macOS fallback '
      'entries into scoped login Keychain during init without firing error '
      'notification or dropping active sessions',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final List<WalletNotification> notifications = <WalletNotification>[];
        final _MockNotificationsBloc mockNotifications =
            _MockNotificationsBloc();
        when(() => mockNotifications.addNotification(any())).thenAnswer((
          Invocation i,
        ) async {
          notifications.add(i.positionalArguments[0] as WalletNotification);
        });
        sl.registerSingleton<NotificationsBloc>(mockNotifications);
        addTearDown(() async {
          if (sl.isRegistered<NotificationsBloc>()) {
            await sl.unregister<NotificationsBloc>();
          }
        });

        final SharedPrefsStores fallbackStorage = SharedPrefsStores(
          memoryStore: true,
        );
        await fallbackStorage.init();
        await fallbackStorage.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{
            'enabled': true,
            'authoritative': true,
            'keys': <String>['0.3//keychain', 'keychain'],
          },
        );
        await fallbackStorage.set('0.3//keychain', <String, dynamic>{
          'sess-mac-1': 'sym-key-mac-1',
        });
        await fallbackStorage.set('keychain', <String, dynamic>{
          'version': StoreVersions.VERSION_KEYCHAIN,
        });

        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(dpkEntitled: false);
        final MacOsKeychainFallbackSecureStorage macStorage =
            MacOsKeychainFallbackSecureStorage(
              delegate: darwinFake,
              isMacOsOverride: true,
            );
        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: macStorage,
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: stickyStore,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore.attachedKeyChain = liveKeyChain;

        final SessionData existingSession = _buildSession(topic: 'sess-mac-1');
        activeSessions['sess-mac-1'] = existingSession;

        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
          await liveKeyChain.init();
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();
        await service.startupSecureStorageRecoveryInFlight;

        expect(service.isUsingInsecureFallbackStorage.value, isFalse);
        expect(stickyStore.isUsingFallback, isFalse);
        expect(macStorage.isUsingLegacyLoginKeychain, isTrue);
        expect(notifications, isEmpty);
        expect(
          fallbackStorage.has(StickyFallbackSecureStore.fallbackFlagKey),
          isFalse,
        );
        expect(
          fallbackStorage.has(
            StickyFallbackSecureStore.pendingFallbackCleanupKey,
          ),
          isFalse,
        );
        expect(fallbackStorage.has('0.3//keychain'), isFalse);
        expect(fallbackStorage.has('keychain'), isFalse);
        expect(liveKeyChain.get('sess-mac-1'), equals('sym-key-mac-1'));
        expect(
          service.sessions.value.map((SessionData s) => s.topic),
          equals(<String>['sess-mac-1']),
        );
        expect(
          jsonDecode(
            darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                .macOsServiceName]!['${prefix}0.3//keychain']!,
          ),
          equals(<String, dynamic>{'sess-mac-1': 'sym-key-mac-1'}),
        );
      },
    );

    test(
      'emits fallback warning once when OS keychain stays unavailable on '
      'startup and clears banner + plaintext copies when Retry OS Keychain '
      'succeeds',
      () async {
        final List<WalletNotification> notifications = <WalletNotification>[];
        final _MockNotificationsBloc mockNotifications =
            _MockNotificationsBloc();
        when(() => mockNotifications.addNotification(any())).thenAnswer((
          Invocation i,
        ) async {
          notifications.add(i.positionalArguments[0] as WalletNotification);
        });
        sl.registerSingleton<NotificationsBloc>(mockNotifications);
        addTearDown(() async {
          if (sl.isRegistered<NotificationsBloc>()) {
            await sl.unregister<NotificationsBloc>();
          }
        });

        final SharedPrefsStores fallbackStorage = SharedPrefsStores(
          memoryStore: true,
        );
        await fallbackStorage.init();
        await fallbackStorage.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{
            'enabled': true,
            'authoritative': true,
            'keys': <String>['0.3//keychain', 'keychain'],
          },
        );
        await fallbackStorage.set('0.3//keychain', <String, dynamic>{
          'sess-retry-1': 'sym-key-retry-1',
        });
        await fallbackStorage.set('keychain', <String, dynamic>{
          'version': StoreVersions.VERSION_KEYCHAIN,
        });

        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              failLegacyLogin: true,
            );
        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: stickyStore,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore.attachedKeyChain = liveKeyChain;

        final SessionData existingSession = _buildSession(
          topic: 'sess-retry-1',
        );
        activeSessions['sess-retry-1'] = existingSession;

        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
          await liveKeyChain.init();
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();
        await service.startupSecureStorageRecoveryInFlight;

        expect(service.isUsingInsecureFallbackStorage.value, isTrue);
        expect(notifications, hasLength(1));
        expect(
          notifications.single.title,
          equals('WalletConnect OS keychain unavailable'),
        );

        // Retrying while keychain is still locked returns false and does not
        // emit duplicate error notifications.
        expect(await service.retrySecureStorage(), isFalse);
        expect(service.isUsingInsecureFallbackStorage.value, isTrue);
        expect(notifications, hasLength(1));

        // Once macOS login Keychain becomes available, Retry OS Keychain
        // migrates entries, removes plaintext copies + marker, and dismisses
        // the fallback warning while preserving active sessions.
        darwinFake.failLegacyLogin = false;
        expect(await service.retrySecureStorage(), isTrue);
        expect(service.isUsingInsecureFallbackStorage.value, isFalse);
        expect(stickyStore.isUsingFallback, isFalse);
        expect(
          fallbackStorage.has(StickyFallbackSecureStore.fallbackFlagKey),
          isFalse,
        );
        expect(fallbackStorage.has('0.3//keychain'), isFalse);
        expect(liveKeyChain.get('sess-retry-1'), equals('sym-key-retry-1'));
        expect(
          service.sessions.value.map((SessionData s) => s.topic),
          equals(<String>['sess-retry-1']),
        );
      },
    );

    test(
      'runs pending wallet reset before startup OS keychain recovery so doomed '
      'fallback keys are wiped rather than migrated',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final SharedPrefsStores fallbackStorage = SharedPrefsStores(
          memoryStore: true,
        );
        await fallbackStorage.init();
        await fallbackStorage.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{
            'enabled': true,
            'authoritative': true,
            'keys': <String>['0.3//keychain', 'keychain'],
          },
        );
        await fallbackStorage.set('0.3//keychain', <String, dynamic>{
          'doomed-topic': 'doomed-secret',
        });
        await fallbackStorage.set('keychain', <String, dynamic>{
          'version': StoreVersions.VERSION_KEYCHAIN,
        });

        final Map<String, Map<String, dynamic>> coreData =
            <String, Map<String, dynamic>>{
              Web3WalletService.pendingResetStorageKey: <String, dynamic>{
                'pending': true,
                'fullReset': true,
              },
            };
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) => coreData.containsKey(i.positionalArguments[0]),
        );
        when(
          () => coreStorage.get(any()),
        ).thenAnswer((Invocation i) => coreData[i.positionalArguments[0]]);
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          coreData[i.positionalArguments[0] as String] =
              Map<String, dynamic>.from(
                i.positionalArguments[1] as Map<String, dynamic>,
              );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          coreData.remove(i.positionalArguments[0] as String);
        });

        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(dpkEntitled: false);
        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: stickyStore,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore.attachedKeyChain = liveKeyChain;

        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => crypto.keyChain).thenReturn(liveKeyChain);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
          await liveKeyChain.init();
        });
        final SessionData doomedSession = _buildSession(topic: 'doomed-topic');
        activeSessions['doomed-topic'] = doomedSession;
        when(
          () => sessionStore.get('doomed-topic'),
        ).thenAnswer((_) => activeSessions['doomed-topic']);
        when(() => sessionStore.delete('doomed-topic')).thenAnswer((_) async {
          activeSessions.remove('doomed-topic');
        });
        when(() => crypto.deleteSymKey('doomed-topic')).thenAnswer((_) async {
          await liveKeyChain.delete('doomed-topic');
        });
        when(
          () => walletKit.disconnectSession(
            topic: 'doomed-topic',
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((_) async {
          activeSessions.remove('doomed-topic');
          await liveKeyChain.delete('doomed-topic');
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();
        await service.startupSecureStorageRecoveryInFlight;

        expect(service.isUsingInsecureFallbackStorage.value, isFalse);
        expect(
          fallbackStorage.has(StickyFallbackSecureStore.fallbackFlagKey),
          isFalse,
        );
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );
        // Verify recovery NEVER wrote doomed-topic to the OS Keychain at any
        // point (not merely that disconnect removed it afterward).
        expect(
          darwinFake.recordedLegacyWrites.any(
            (({String key, String value}) w) =>
                w.key.contains('doomed-topic') ||
                w.value.contains('doomed-topic'),
          ),
          isFalse,
        );
        final String? storedBucket =
            darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                .macOsServiceName]?['${prefix}0.3//keychain'];
        expect(
          storedBucket == null ||
              !(jsonDecode(storedBucket) as Map<String, dynamic>).containsKey(
                'doomed-topic',
              ),
          isTrue,
        );
      },
    );

    test(
      'emits fallback warning immediately when walletKit.init() throws with '
      'authoritative fallback and a pending reset marker',
      () async {
        final List<WalletNotification> notifications = <WalletNotification>[];
        final _MockNotificationsBloc mockNotifications =
            _MockNotificationsBloc();
        when(() => mockNotifications.addNotification(any())).thenAnswer((
          Invocation i,
        ) async {
          notifications.add(i.positionalArguments[0] as WalletNotification);
        });
        sl.registerSingleton<NotificationsBloc>(mockNotifications);
        addTearDown(() async {
          if (sl.isRegistered<NotificationsBloc>()) {
            await sl.unregister<NotificationsBloc>();
          }
        });

        final SharedPrefsStores fallbackStorage = SharedPrefsStores(
          memoryStore: true,
        );
        await fallbackStorage.init();
        await fallbackStorage.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{
            'enabled': true,
            'authoritative': true,
            'keys': <String>['0.3//keychain', 'keychain'],
          },
        );
        await fallbackStorage.set('0.3//keychain', <String, dynamic>{
          'sess-err': 'secret-err',
        });
        await fallbackStorage.set('keychain', <String, dynamic>{
          'version': StoreVersions.VERSION_KEYCHAIN,
        });

        final Map<String, Map<String, dynamic>> coreData =
            <String, Map<String, dynamic>>{
              Web3WalletService.pendingResetStorageKey: <String, dynamic>{
                'pending': true,
                'fullReset': true,
              },
            };
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) => coreData.containsKey(i.positionalArguments[0]),
        );
        when(
          () => coreStorage.get(any()),
        ).thenAnswer((Invocation i) => coreData[i.positionalArguments[0]]);

        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(dpkEntitled: false);
        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
        );
        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
          throw StateError('relay init failed');
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();

        await expectLater(service.init(), throwsA(isA<StateError>()));
        expect(service.startupSecureStorageRecoveryInFlight, isNull);
        expect(service.isUsingInsecureFallbackStorage.value, isTrue);
        expect(notifications, hasLength(1));
        expect(
          notifications.single.title,
          equals('WalletConnect OS keychain unavailable'),
        );
        expect(darwinFake.recordedLegacyWrites, isEmpty);
      },
    );

    test(
      'keeps WalletConnect init, fallback writes, and disconnectEverything '
      'unblocked by an unanswered Keychain prompt, and aborts stale recovery '
      'after a reset',
      () async {
        final List<WalletNotification> notifications = <WalletNotification>[];
        final _MockNotificationsBloc mockNotifications =
            _MockNotificationsBloc();
        when(() => mockNotifications.addNotification(any())).thenAnswer((
          Invocation i,
        ) async {
          notifications.add(i.positionalArguments[0] as WalletNotification);
        });
        sl.registerSingleton<NotificationsBloc>(mockNotifications);
        addTearDown(() async {
          if (sl.isRegistered<NotificationsBloc>()) {
            await sl.unregister<NotificationsBloc>();
          }
        });

        final SharedPrefsStores fallbackStorage = SharedPrefsStores(
          memoryStore: true,
        );
        await fallbackStorage.init();
        await fallbackStorage.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{
            'enabled': true,
            'authoritative': true,
            'keys': <String>['0.3//keychain', 'keychain'],
          },
        );
        await fallbackStorage.set('0.3//keychain', <String, dynamic>{
          'prompt-topic': 'prompt-secret',
        });
        await fallbackStorage.set('keychain', <String, dynamic>{
          'version': StoreVersions.VERSION_KEYCHAIN,
        });

        final Map<String, Map<String, dynamic>> coreData =
            <String, Map<String, dynamic>>{};
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) => coreData.containsKey(i.positionalArguments[0]),
        );
        when(
          () => coreStorage.get(any()),
        ).thenAnswer((Invocation i) => coreData[i.positionalArguments[0]]);
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          coreData[i.positionalArguments[0] as String] =
              Map<String, dynamic>.from(
                i.positionalArguments[1] as Map<String, dynamic>,
              );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          coreData.remove(i.positionalArguments[0] as String);
        });

        final Completer<void> promptGate = Completer<void>();
        final Completer<void> reachedBlockedRead = Completer<void>();
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              legacyReadGate: promptGate,
              onLegacyReadBlocked: reachedBlockedRead,
            );
        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: stickyStore,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore.attachedKeyChain = liveKeyChain;

        final SessionData liveSession = _buildSession(topic: 'prompt-topic');
        activeSessions['prompt-topic'] = liveSession;
        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => crypto.keyChain).thenReturn(liveKeyChain);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
          await liveKeyChain.init();
        });
        when(
          () => sessionStore.get('prompt-topic'),
        ).thenAnswer((_) => activeSessions['prompt-topic']);
        when(() => sessionStore.delete('prompt-topic')).thenAnswer((_) async {
          activeSessions.remove('prompt-topic');
        });
        when(() => crypto.deleteSymKey('prompt-topic')).thenAnswer((_) async {
          await liveKeyChain.delete('prompt-topic');
        });
        when(
          () => walletKit.disconnectSession(
            topic: 'prompt-topic',
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((_) async {
          activeSessions.remove('prompt-topic');
          await liveKeyChain.delete('prompt-topic');
        });

        final Web3WalletService service = Web3WalletService(
          walletKit: walletKit,
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: const Duration(milliseconds: 20),
        );
        addTearDown(service.onDispose);
        service.create();

        // 1. init() MUST finish immediately even though the Keychain prompt is
        //    still unanswered.
        await service.init().timeout(const Duration(seconds: 2));
        final Future<void>? inFlightRecovery =
            service.startupSecureStorageRecoveryInFlight;
        expect(inFlightRecovery, isNotNull);
        await reachedBlockedRead.future.timeout(const Duration(seconds: 2));
        expect(
          service.sessions.value.map((SessionData s) => s.topic),
          equals(<String>['prompt-topic']),
        );

        // 2. Fallback writes MUST NOT block on the hung Keychain prompt.
        await stickyStore
            .set('0.3//keychain', <String, dynamic>{
              'prompt-topic': 'prompt-secret',
              'live-topic': 'live-secret',
            })
            .timeout(const Duration(seconds: 2));

        // 3. After notification grace elapses, warning is emitted rather than
        //    staying suppressed indefinitely.
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(notifications, hasLength(1));
        expect(
          notifications.single.title,
          equals('WalletConnect OS keychain unavailable'),
        );

        // 4. disconnectEverything() runs immediately (never blocked by the
        //    unanswered prompt or queued as uninitialized) and clears the
        //    session.
        await service.disconnectEverything().timeout(
          const Duration(seconds: 2),
        );
        expect(service.sessions.value, isEmpty);
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );

        // 5. Once the user finally answers the prompt, stale startup recovery
        //    MUST abort without retiring the fallback marker and without
        //    writing any doomed key to the OS Keychain.
        promptGate.complete();
        await inFlightRecovery;
        expect(
          fallbackStorage.has(StickyFallbackSecureStore.fallbackFlagKey),
          isTrue,
        );
        expect(stickyStore.isUsingFallback, isTrue);
        expect(
          darwinFake.recordedLegacyWrites.any(
            (({String key, String value}) w) =>
                w.value.contains('prompt-topic'),
          ),
          isFalse,
        );
      },
    );

    test(
      'preserves pending reset deletions for OS-only keys that were '
      'unavailable during non-authoritative transient fallback startup',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final SharedPrefsStores fallbackStorage = SharedPrefsStores(
          memoryStore: true,
        );
        await fallbackStorage.init();

        final Map<String, Map<String, dynamic>> coreData =
            <String, Map<String, dynamic>>{
              Web3WalletService.pendingResetStorageKey: <String, dynamic>{
                'pending': true,
                'fullReset': true,
              },
            };
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) => coreData.containsKey(i.positionalArguments[0]),
        );
        when(
          () => coreStorage.get(any()),
        ).thenAnswer((Invocation i) => coreData[i.positionalArguments[0]]);
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          coreData[i.positionalArguments[0] as String] =
              Map<String, dynamic>.from(
                i.positionalArguments[1] as Map<String, dynamic>,
              );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          coreData.remove(i.positionalArguments[0] as String);
        });

        // Pre-populate OS Keychain with an OS-only session key pair + symKey
        // plus an unrelated key, then make legacy login Keychain unavailable
        // during initial startup so StickyFallbackSecureStore enters
        // non-authoritative transient fallback with an empty liveKeyChain.
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              failLegacyLogin: true,
            );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain', '${prefix}keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            'os-only-topic': 'os-only-sym-key',
            'os-only-pub': 'os-only-priv-key',
            'keep-topic': 'keep-sym-key',
          }),
          '${prefix}keychain': jsonEncode(<String, dynamic>{
            'version': StoreVersions.VERSION_KEYCHAIN,
          }),
        };

        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: stickyStore,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore.attachedKeyChain = liveKeyChain;

        final SessionData osOnlySession = _buildSession(
          topic: 'os-only-topic',
          selfPublicKey: 'os-only-pub',
        );
        activeSessions['os-only-topic'] = osOnlySession;

        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => crypto.keyChain).thenReturn(liveKeyChain);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
          await liveKeyChain.init();
        });
        when(
          () => sessionStore.get('os-only-topic'),
        ).thenAnswer((_) => activeSessions['os-only-topic']);
        when(() => sessionStore.delete('os-only-topic')).thenAnswer((_) async {
          activeSessions.remove('os-only-topic');
        });
        when(() => crypto.deleteSymKey('os-only-topic')).thenAnswer((_) async {
          // Mirrors Reown Core 1.5.1: deleting a missing key is a no-op.
          await liveKeyChain.delete('os-only-topic');
        });
        when(() => crypto.deleteKeyPair('os-only-pub')).thenAnswer((_) async {
          await liveKeyChain.delete('os-only-pub');
        });
        when(
          () => walletKit.disconnectSession(
            topic: 'os-only-topic',
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((_) async {
          activeSessions.remove('os-only-topic');
          await liveKeyChain.delete('os-only-topic');
          await liveKeyChain.delete('os-only-pub');
          // Keychain unlocks right after reset completes (before recovery).
          darwinFake.failLegacyLogin = false;
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();
        await service.startupSecureStorageRecoveryInFlight;

        expect(service.isUsingInsecureFallbackStorage.value, isFalse);
        expect(stickyStore.isUsingFallback, isFalse);
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );
        expect(
          fallbackStorage.has(StickyFallbackSecureStore.fallbackFlagKey),
          isFalse,
        );
        final Map<String, dynamic> finalOsBucket =
            jsonDecode(
                  darwinFake
                      .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                      .macOsServiceName]!['${prefix}0.3//keychain']!,
                )
                as Map<String, dynamic>;
        expect(finalOsBucket.containsKey('os-only-topic'), isFalse);
        expect(finalOsBucket.containsKey('os-only-pub'), isFalse);
        expect(finalOsBucket['keep-topic'], equals('keep-sym-key'));
        expect(liveKeyChain.has('os-only-topic'), isFalse);
        expect(liveKeyChain.has('os-only-pub'), isFalse);
        expect(liveKeyChain.get('keep-topic'), equals('keep-sym-key'));
      },
    );

    test(
      'defers empty-keychain transient fallback reconciliation until pending '
      'reset runs even when deletedSubKeys tombstones exist',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final SharedPrefsStores fallbackStorage = SharedPrefsStores(
          memoryStore: true,
        );
        await fallbackStorage.init();
        await fallbackStorage.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{
            'enabled': true,
            'authoritative': false,
            'keys': <String>['0.3//keychain', 'keychain'],
            'deletedSubKeys': <String, dynamic>{
              '0.3//keychain': <String>['unrelated-deleted-topic'],
            },
          },
        );
        await fallbackStorage.set('0.3//keychain', <String, dynamic>{
          'doomed-session-a': 'secret-a',
        });
        await fallbackStorage.set('keychain', <String, dynamic>{
          'version': StoreVersions.VERSION_KEYCHAIN,
        });

        final Map<String, Map<String, dynamic>> coreData =
            <String, Map<String, dynamic>>{
              Web3WalletService.pendingResetStorageKey: <String, dynamic>{
                'pending': true,
                'fullReset': true,
              },
            };
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) => coreData.containsKey(i.positionalArguments[0]),
        );
        when(
          () => coreStorage.get(any()),
        ).thenAnswer((Invocation i) => coreData[i.positionalArguments[0]]);
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          coreData[i.positionalArguments[0] as String] =
              Map<String, dynamic>.from(
                i.positionalArguments[1] as Map<String, dynamic>,
              );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          coreData.remove(i.positionalArguments[0] as String);
        });

        // Empty readable OS Keychain (no existing keys on macOS login tier).
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(dpkEntitled: false);
        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: stickyStore,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore.attachedKeyChain = liveKeyChain;

        final SessionData doomedSession = _buildSession(
          topic: 'doomed-session-a',
        );
        activeSessions['doomed-session-a'] = doomedSession;

        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => crypto.keyChain).thenReturn(liveKeyChain);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
          await liveKeyChain.init();
        });
        when(
          () => sessionStore.get('doomed-session-a'),
        ).thenAnswer((_) => activeSessions['doomed-session-a']);
        when(
          () => sessionStore.delete('doomed-session-a'),
        ).thenAnswer((_) async {
          activeSessions.remove('doomed-session-a');
        });
        when(
          () => crypto.deleteSymKey('doomed-session-a'),
        ).thenAnswer((_) async {
          await liveKeyChain.delete('doomed-session-a');
        });
        when(
          () => walletKit.disconnectSession(
            topic: 'doomed-session-a',
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((_) async {
          activeSessions.remove('doomed-session-a');
          await liveKeyChain.delete('doomed-session-a');
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();
        await service.startupSecureStorageRecoveryInFlight;

        expect(service.isUsingInsecureFallbackStorage.value, isFalse);
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );
        expect(
          fallbackStorage.has(StickyFallbackSecureStore.fallbackFlagKey),
          isFalse,
        );
        // Session A MUST NEVER have been written to the OS Keychain during
        // init() before the pending reset wiped it.
        expect(
          darwinFake.recordedLegacyWrites.any(
            (({String key, String value}) w) =>
                w.value.contains('doomed-session-a'),
          ),
          isFalse,
        );
        final String? storedBucket =
            darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                .macOsServiceName]?['${prefix}0.3//keychain'];
        expect(
          storedBucket == null ||
              !(jsonDecode(storedBucket) as Map<String, dynamic>).containsKey(
                'doomed-session-a',
              ),
          isTrue,
        );
      },
    );

    test(
      'manual Retry OS Keychain does not block fallback writes behind a '
      'pending startup preflight and allows a fresh retry after settlement',
      () async {
        final SharedPrefsStores fallbackStorage = SharedPrefsStores(
          memoryStore: true,
        );
        await fallbackStorage.init();
        await fallbackStorage.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{
            'enabled': true,
            'authoritative': true,
            'keys': <String>['0.3//keychain', 'keychain'],
          },
        );
        await fallbackStorage.set('0.3//keychain', <String, dynamic>{
          'sess-1': 'secret-1',
        });
        await fallbackStorage.set('keychain', <String, dynamic>{
          'version': StoreVersions.VERSION_KEYCHAIN,
        });

        final Completer<void> promptGate = Completer<void>();
        final Completer<void> reachedBlockedRead = Completer<void>();
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              legacyReadGate: promptGate,
              onLegacyReadBlocked: reachedBlockedRead,
            );
        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: stickyStore,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore.attachedKeyChain = liveKeyChain;

        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => crypto.keyChain).thenReturn(liveKeyChain);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
          await liveKeyChain.init();
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();
        final Future<void>? inFlightStartup =
            service.startupSecureStorageRecoveryInFlight;
        expect(inFlightStartup, isNotNull);
        await reachedBlockedRead.future.timeout(const Duration(seconds: 2));

        // Click manual Retry OS Keychain while startup preflight is blocked.
        final Future<bool> manualRetryWhileBlocked =
            service.retrySecureStorage();
        await Future<void>.delayed(Duration.zero);

        // Subsequent fallback writes MUST still succeed immediately (manual
        // Retry must NOT have acquired _mutationQueue while waiting on the
        // Keychain prompt).
        await stickyStore
            .set('0.3//keychain', <String, dynamic>{
              'sess-1': 'secret-1',
              'sess-2': 'secret-2',
            })
            .timeout(const Duration(seconds: 2));

        // Simulate user denying the prompt so both pending attempts settle as
        // failed.
        darwinFake.failLegacyLogin = true;
        promptGate.completeError(
          PlatformException(
            code: 'Unexpected security result code',
            message: 'Code: -128, Message: User canceled.',
            details: -128,
          ),
        );
        await inFlightStartup;
        expect(await manualRetryWhileBlocked, isFalse);
        expect(service.isUsingInsecureFallbackStorage.value, isTrue);

        // Once the Keychain unlocks, a fresh manual Retry OS Keychain starts a
        // new preflight and migrates both sessions cleanly.
        darwinFake
          ..legacyReadGate = null
          ..onLegacyReadBlocked = null
          ..failLegacyLogin = false;
        expect(await service.retrySecureStorage(), isTrue);
        expect(service.isUsingInsecureFallbackStorage.value, isFalse);
        expect(liveKeyChain.get('sess-1'), equals('secret-1'));
        expect(liveKeyChain.get('sess-2'), equals('secret-2'));
      },
    );

    test(
      'does not migrate past an unrecorded unsupported-session OS-only key '
      'deletion, retains targets across restart, and cuts over cleanly once '
      'tombstone write succeeds',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _FailFlagSharedPrefsStore fallbackStorage =
            _FailFlagSharedPrefsStore();
        await fallbackStorage.init();

        final Map<String, Map<String, dynamic>> coreData =
            <String, Map<String, dynamic>>{};
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) => coreData.containsKey(i.positionalArguments[0]),
        );
        when(
          () => coreStorage.get(any()),
        ).thenAnswer((Invocation i) => coreData[i.positionalArguments[0]]);
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          coreData[i.positionalArguments[0] as String] =
              Map<String, dynamic>.from(
                i.positionalArguments[1] as Map<String, dynamic>,
              );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          coreData.remove(i.positionalArguments[0] as String);
        });

        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              failLegacyLogin: true,
            );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain', '${prefix}keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            'unsup-topic': 'unsup-sym-key',
            'unsup-pub': 'unsup-priv-key',
            'good-topic': 'good-sym-key',
          }),
          '${prefix}keychain': jsonEncode(<String, dynamic>{
            'version': StoreVersions.VERSION_KEYCHAIN,
          }),
        };

        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: stickyStore,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore.attachedKeyChain = liveKeyChain;

        activeSessions['good-topic'] = _buildSession(topic: 'good-topic');
        activeSessions['unsup-topic'] = _buildSession(
          topic: 'unsup-topic',
          chainId: 'zenon:42',
          selfPublicKey: 'unsup-pub',
        );

        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => crypto.keyChain).thenReturn(liveKeyChain);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
          await liveKeyChain.init();
          // Fail fallbackFlagKey writes during unsupported-session cleanup and
          // initial recovery retry.
          fallbackStorage.failFlagWrites = true;
        });
        when(
          () => walletKit.disconnectSession(
            topic: 'unsup-topic',
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((_) async {
          activeSessions.remove('unsup-topic');
          // Mirrors Reown Core 1.5.1: deleting absent transient keys is a
          // silent no-op.
          await liveKeyChain.delete('unsup-topic');
          await liveKeyChain.delete('unsup-pub');
          // Keychain becomes readable right after disconnect, while fallback
          // marker writes are still failing.
          darwinFake.failLegacyLogin = false;
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();
        await service.startupSecureStorageRecoveryInFlight;

        // 1. Recovery MUST stay pending because tombstone write still failed:
        //    OS-only unsupported keys MUST NOT be loaded into liveKeyChain,
        //    and the exact cleanup target MUST be retained in
        //    pendingResetStorageKey (without escalating to fullReset: true).
        expect(service.isUsingInsecureFallbackStorage.value, isTrue);
        expect(stickyStore.isUsingFallback, isTrue);
        expect(liveKeyChain.has('unsup-topic'), isFalse);
        expect(liveKeyChain.has('unsup-pub'), isFalse);
        final Map<String, dynamic>? persistedMarker =
            coreData[Web3WalletService.pendingResetStorageKey];
        expect(persistedMarker, isNotNull);
        expect(persistedMarker!['fullReset'], isFalse);
        expect(
          persistedMarker['pendingSessions'],
          equals(<Map<String, String>>[
            <String, String>{'topic': 'unsup-topic', 'publicKey': 'unsup-pub'},
          ]),
        );

        // 2. Once fallback marker writes succeed again, Retry OS Keychain
        //    flushes the pending tombstone, clears the partial marker, prunes
        //    the unsupported session's OS-only keys, and preserves good-topic.
        fallbackStorage.failFlagWrites = false;
        expect(await service.retrySecureStorage(), isTrue);
        expect(service.isUsingInsecureFallbackStorage.value, isFalse);
        expect(stickyStore.isUsingFallback, isFalse);
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );
        final Map<String, dynamic> finalOsBucket =
            jsonDecode(
                  darwinFake
                      .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                      .macOsServiceName]!['${prefix}0.3//keychain']!,
                )
                as Map<String, dynamic>;
        expect(finalOsBucket.containsKey('unsup-topic'), isFalse);
        expect(finalOsBucket.containsKey('unsup-pub'), isFalse);
        expect(finalOsBucket['good-topic'], equals('good-sym-key'));
        expect(liveKeyChain.has('unsup-topic'), isFalse);
        expect(liveKeyChain.has('unsup-pub'), isFalse);
        expect(liveKeyChain.get('good-topic'), equals('good-sym-key'));
      },
    );

    test(
      'retries a transient unsupported-session tombstone write failure before '
      'startup recovery cutover and completes immediately once it succeeds',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _FailFlagSharedPrefsStore fallbackStorage =
            _FailFlagSharedPrefsStore();
        await fallbackStorage.init();

        final Map<String, Map<String, dynamic>> coreData =
            <String, Map<String, dynamic>>{};
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) => coreData.containsKey(i.positionalArguments[0]),
        );
        when(
          () => coreStorage.get(any()),
        ).thenAnswer((Invocation i) => coreData[i.positionalArguments[0]]);
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          coreData[i.positionalArguments[0] as String] =
              Map<String, dynamic>.from(
                i.positionalArguments[1] as Map<String, dynamic>,
              );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          coreData.remove(i.positionalArguments[0] as String);
        });

        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              failLegacyLogin: true,
            );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain', '${prefix}keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            'unsup-topic': 'unsup-sym-key',
            'unsup-pub': 'unsup-priv-key',
            'good-topic': 'good-sym-key',
          }),
          '${prefix}keychain': jsonEncode(<String, dynamic>{
            'version': StoreVersions.VERSION_KEYCHAIN,
          }),
        };

        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: stickyStore,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore.attachedKeyChain = liveKeyChain;

        activeSessions['good-topic'] = _buildSession(topic: 'good-topic');
        activeSessions['unsup-topic'] = _buildSession(
          topic: 'unsup-topic',
          chainId: 'zenon:42',
          selfPublicKey: 'unsup-pub',
        );

        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => crypto.keyChain).thenReturn(liveKeyChain);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
          await liveKeyChain.init();
          // Fail only the first tombstone write during unsupported-session
          // cleanup so startup recovery retries and succeeds immediately.
          fallbackStorage.failFlagWritesRemaining = 1;
        });
        when(
          () => walletKit.disconnectSession(
            topic: 'unsup-topic',
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((_) async {
          activeSessions.remove('unsup-topic');
          await liveKeyChain.delete('unsup-topic');
          await liveKeyChain.delete('unsup-pub');
          darwinFake.failLegacyLogin = false;
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();
        await service.startupSecureStorageRecoveryInFlight;

        expect(service.isUsingInsecureFallbackStorage.value, isFalse);
        expect(stickyStore.isUsingFallback, isFalse);
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );
        final Map<String, dynamic> finalOsBucket =
            jsonDecode(
                  darwinFake
                      .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                      .macOsServiceName]!['${prefix}0.3//keychain']!,
                )
                as Map<String, dynamic>;
        expect(finalOsBucket.containsKey('unsup-topic'), isFalse);
        expect(finalOsBucket.containsKey('unsup-pub'), isFalse);
        expect(finalOsBucket['good-topic'], equals('good-sym-key'));
        expect(liveKeyChain.has('unsup-topic'), isFalse);
        expect(liveKeyChain.has('unsup-pub'), isFalse);
        expect(liveKeyChain.get('good-topic'), equals('good-sym-key'));
      },
    );

    test(
      'checks SharedPreferences setString/remove booleans for partial cleanup '
      'markers, aborts unsupported disconnect on write failure, and lets '
      'Retry OS Keychain retry a failed tombstone-only marker clear',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        const MethodChannel prefsChannel = MethodChannel(
          'plugins.flutter.io/shared_preferences',
        );
        final Map<String, Object> diskPrefs = <String, Object>{};
        bool failSetString = true;
        bool failRemove = false;

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(prefsChannel, (MethodCall call) async {
              switch (call.method) {
                case 'getAll':
                case 'getAllWithParameters':
                  return Map<String, Object>.from(diskPrefs);
                case 'setString':
                  final Map<Object?, Object?> args =
                      call.arguments as Map<Object?, Object?>;
                  final String key = args['key']! as String;
                  if (failSetString &&
                      key.endsWith(Web3WalletService.pendingResetStorageKey)) {
                    return false;
                  }
                  diskPrefs[key] = args['value']! as String;
                  return true;
                case 'remove':
                  final Map<Object?, Object?> args =
                      call.arguments as Map<Object?, Object?>;
                  final String key = args['key']! as String;
                  if (failRemove &&
                      key.endsWith(Web3WalletService.pendingResetStorageKey)) {
                    return false;
                  }
                  diskPrefs.remove(key);
                  return true;
                case 'clear':
                case 'clearWithParameters':
                  diskPrefs.clear();
                  return true;
                default:
                  return null;
              }
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(prefsChannel, null);
        });

        final SharedPrefsStores realCoreStorage = SharedPrefsStores();
        await realCoreStorage.init();
        await realCoreStorage.prefs.reload();
        when(() => core.storage).thenReturn(realCoreStorage);

        final _FailFlagSharedPrefsStore fallbackStorage =
            _FailFlagSharedPrefsStore();
        await fallbackStorage.init();

        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              failLegacyLogin: true,
            );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain', '${prefix}keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            'unsup-topic': 'unsup-sym-key',
            'unsup-pub': 'unsup-priv-key',
            'good-topic': 'good-sym-key',
          }),
          '${prefix}keychain': jsonEncode(<String, dynamic>{
            'version': StoreVersions.VERSION_KEYCHAIN,
          }),
        };

        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: stickyStore,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore.attachedKeyChain = liveKeyChain;

        activeSessions['good-topic'] = _buildSession(topic: 'good-topic');
        activeSessions['unsup-topic'] = _buildSession(
          topic: 'unsup-topic',
          chainId: 'zenon:42',
          selfPublicKey: 'unsup-pub',
        );

        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => crypto.keyChain).thenReturn(liveKeyChain);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
          await liveKeyChain.init();
        });

        // 1. Pre-disconnect marker write returns false -> MUST abort before
        //    calling walletKit.disconnectSession and MUST NOT treat the marker
        //    as persisted in memory.
        final Web3WalletService service1 = buildService();
        addTearDown(service1.onDispose);
        service1.create();
        await service1.init();
        await service1.startupSecureStorageRecoveryInFlight;

        verifyNever(
          () => walletKit.disconnectSession(
            topic: 'unsup-topic',
            reason: any(named: 'reason'),
          ),
        );
        expect(activeSessions.containsKey('unsup-topic'), isTrue);
        expect(
          realCoreStorage.has(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );

        // 2. Now allow marker setString, fail tombstone writes during init,
        //    and fail marker remove on first Retry OS Keychain attempt.
        failSetString = false;
        final StickyFallbackSecureStore stickyStore2 =
            StickyFallbackSecureStore(
              fallbackStorage: fallbackStorage,
              secureStorage: MacOsKeychainFallbackSecureStorage(
                delegate: darwinFake,
                isMacOsOverride: true,
              ),
            );
        final GenericStore<String> liveKeyChain2 = GenericStore<String>(
          storage: stickyStore2,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore2.attachedKeyChain = liveKeyChain2;
        when(() => core.secureStorage).thenReturn(stickyStore2);
        when(() => crypto.keyChain).thenReturn(liveKeyChain2);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore2.init();
          await liveKeyChain2.init();
          fallbackStorage.failFlagWrites = true;
        });
        when(
          () => walletKit.disconnectSession(
            topic: 'unsup-topic',
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((_) async {
          activeSessions.remove('unsup-topic');
          await liveKeyChain2.delete('unsup-topic');
          await liveKeyChain2.delete('unsup-pub');
          darwinFake.failLegacyLogin = false;
        });

        final Web3WalletService service2 = buildService();
        addTearDown(service2.onDispose);
        service2.create();
        await service2.init();
        await service2.startupSecureStorageRecoveryInFlight;
        expect(
          realCoreStorage.has(Web3WalletService.pendingResetStorageKey),
          isTrue,
        );
        expect(stickyStore2.isUsingFallback, isTrue);

        // Retry #1: tombstone succeeds, but SharedPreferences.remove returns
        // false -> MUST fail closed and remain retryable.
        fallbackStorage.failFlagWrites = false;
        failRemove = true;
        expect(await service2.retrySecureStorage(), isFalse);
        expect(stickyStore2.isUsingFallback, isTrue);
        expect(service2.isUsingInsecureFallbackStorage.value, isTrue);

        // Retry #2: SharedPreferences.remove recovers -> retries marker clear,
        // migrates OS keychain, and prunes unsupported keys.
        failRemove = false;
        expect(await service2.retrySecureStorage(), isTrue);
        expect(stickyStore2.isUsingFallback, isFalse);
        expect(service2.isUsingInsecureFallbackStorage.value, isFalse);
        expect(
          realCoreStorage.has(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );
        final Map<String, dynamic> finalOsBucket =
            jsonDecode(
                  darwinFake
                      .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                      .macOsServiceName]!['${prefix}0.3//keychain']!,
                )
                as Map<String, dynamic>;
        expect(finalOsBucket.containsKey('unsup-topic'), isFalse);
        expect(finalOsBucket.containsKey('unsup-pub'), isFalse);
        expect(finalOsBucket['good-topic'], equals('good-sym-key'));
      },
    );

    test(
      'flushes multiple unsupported-session pending tombstone targets in a '
      'single Retry OS Keychain pass without the first blocking the second',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _FailFlagSharedPrefsStore fallbackStorage =
            _FailFlagSharedPrefsStore();
        await fallbackStorage.init();

        final Map<String, Map<String, dynamic>> coreData =
            <String, Map<String, dynamic>>{};
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) => coreData.containsKey(i.positionalArguments[0]),
        );
        when(
          () => coreStorage.get(any()),
        ).thenAnswer((Invocation i) => coreData[i.positionalArguments[0]]);
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          coreData[i.positionalArguments[0] as String] =
              Map<String, dynamic>.from(
                i.positionalArguments[1] as Map<String, dynamic>,
              );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          coreData.remove(i.positionalArguments[0] as String);
        });

        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              failLegacyLogin: true,
            );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain', '${prefix}keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            'unsup-1': 'unsup-sym-1',
            'unsup-pub-1': 'unsup-priv-1',
            'unsup-2': 'unsup-sym-2',
            'unsup-pub-2': 'unsup-priv-2',
            'good-topic': 'good-sym-key',
          }),
          '${prefix}keychain': jsonEncode(<String, dynamic>{
            'version': StoreVersions.VERSION_KEYCHAIN,
          }),
        };

        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: stickyStore,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore.attachedKeyChain = liveKeyChain;

        activeSessions['good-topic'] = _buildSession(topic: 'good-topic');
        activeSessions['unsup-1'] = _buildSession(
          topic: 'unsup-1',
          chainId: 'zenon:42',
          selfPublicKey: 'unsup-pub-1',
        );
        activeSessions['unsup-2'] = _buildSession(
          topic: 'unsup-2',
          chainId: 'zenon:99',
          selfPublicKey: 'unsup-pub-2',
        );

        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => crypto.keyChain).thenReturn(liveKeyChain);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
          await liveKeyChain.init();
          fallbackStorage.failFlagWrites = true;
        });
        when(
          () => walletKit.disconnectSession(
            topic: any(named: 'topic'),
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((Invocation i) async {
          final String topic = i.namedArguments[#topic] as String;
          activeSessions.remove(topic);
          darwinFake.failLegacyLogin = false;
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();
        await service.startupSecureStorageRecoveryInFlight;

        expect(stickyStore.isUsingFallback, isTrue);
        final Map<String, dynamic> persistedMarker =
            coreData[Web3WalletService.pendingResetStorageKey]!;
        final List<dynamic> persistedPending =
            persistedMarker['pendingSessions'] as List<dynamic>;
        expect(persistedPending.length, equals(2));

        // A single Retry OS Keychain pass must flush BOTH targets and cut over.
        fallbackStorage.failFlagWrites = false;
        expect(await service.retrySecureStorage(), isTrue);
        expect(stickyStore.isUsingFallback, isFalse);
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );
        final Map<String, dynamic> finalOsBucket =
            jsonDecode(
                  darwinFake
                      .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                      .macOsServiceName]!['${prefix}0.3//keychain']!,
                )
                as Map<String, dynamic>;
        expect(finalOsBucket.containsKey('unsup-1'), isFalse);
        expect(finalOsBucket.containsKey('unsup-pub-1'), isFalse);
        expect(finalOsBucket.containsKey('unsup-2'), isFalse);
        expect(finalOsBucket.containsKey('unsup-pub-2'), isFalse);
        expect(finalOsBucket['good-topic'], equals('good-sym-key'));
      },
    );

    test(
      'keeps full unsupported-session local purge pending after tombstone '
      'succeeds when session record deletion fails',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _FailFlagSharedPrefsStore fallbackStorage =
            _FailFlagSharedPrefsStore();
        await fallbackStorage.init();

        final Map<String, Map<String, dynamic>> coreData =
            <String, Map<String, dynamic>>{};
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) => coreData.containsKey(i.positionalArguments[0]),
        );
        when(
          () => coreStorage.get(any()),
        ).thenAnswer((Invocation i) => coreData[i.positionalArguments[0]]);
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          coreData[i.positionalArguments[0] as String] =
              Map<String, dynamic>.from(
                i.positionalArguments[1] as Map<String, dynamic>,
              );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          coreData.remove(i.positionalArguments[0] as String);
        });

        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              failLegacyLogin: true,
            );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain', '${prefix}keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            'unsup-topic': 'unsup-sym-key',
            'unsup-pub': 'unsup-priv-key',
            'good-topic': 'good-sym-key',
          }),
          '${prefix}keychain': jsonEncode(<String, dynamic>{
            'version': StoreVersions.VERSION_KEYCHAIN,
          }),
        };

        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: stickyStore,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore.attachedKeyChain = liveKeyChain;

        activeSessions['good-topic'] = _buildSession(topic: 'good-topic');
        activeSessions['unsup-topic'] = _buildSession(
          topic: 'unsup-topic',
          chainId: 'zenon:42',
          selfPublicKey: 'unsup-pub',
        );

        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => crypto.keyChain).thenReturn(liveKeyChain);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
          await liveKeyChain.init();
        });
        // Remote disconnect fails AND local session store delete fails, while
        // tombstone write succeeds!
        when(
          () => walletKit.disconnectSession(
            topic: 'unsup-topic',
            reason: any(named: 'reason'),
          ),
        ).thenThrow(Exception('relay offline'));
        when(
          () => sessionStore.delete('unsup-topic'),
        ).thenThrow(Exception('session store disk error'));

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();
        await service.startupSecureStorageRecoveryInFlight;

        // Session record is still unpurged, so pendingResetStorageKey MUST stay
        // persisted and Retry OS Keychain MUST NOT clear it or cut over.
        darwinFake.failLegacyLogin = false;
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isTrue,
        );
        expect(await service.retrySecureStorage(), isFalse);
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isTrue,
        );
        expect(activeSessions.containsKey('unsup-topic'), isTrue);
      },
    );

    test(
      'persists unsupported-session targets before SDK disconnect and prunes '
      'OS-only keys on a fresh cold restart without touching valid sessions',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _FailFlagSharedPrefsStore fallbackStorage =
            _FailFlagSharedPrefsStore();
        await fallbackStorage.init();

        final Map<String, Map<String, dynamic>> coreData =
            <String, Map<String, dynamic>>{};
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) => coreData.containsKey(i.positionalArguments[0]),
        );
        when(
          () => coreStorage.get(any()),
        ).thenAnswer((Invocation i) => coreData[i.positionalArguments[0]]);
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          coreData[i.positionalArguments[0] as String] =
              Map<String, dynamic>.from(
                i.positionalArguments[1] as Map<String, dynamic>,
              );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          coreData.remove(i.positionalArguments[0] as String);
        });

        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              failLegacyLogin: true,
            );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain', '${prefix}keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            'unsup-topic': 'unsup-sym-key',
            'unsup-pub': 'unsup-priv-key',
            'good-topic': 'good-sym-key',
          }),
          '${prefix}keychain': jsonEncode(<String, dynamic>{
            'version': StoreVersions.VERSION_KEYCHAIN,
          }),
        };

        final StickyFallbackSecureStore stickyStore1 =
            StickyFallbackSecureStore(
              fallbackStorage: fallbackStorage,
              secureStorage: MacOsKeychainFallbackSecureStorage(
                delegate: darwinFake,
                isMacOsOverride: true,
              ),
            );
        final GenericStore<String> liveKeyChain1 = GenericStore<String>(
          storage: stickyStore1,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore1.attachedKeyChain = liveKeyChain1;

        activeSessions['good-topic'] = _buildSession(topic: 'good-topic');
        activeSessions['unsup-topic'] = _buildSession(
          topic: 'unsup-topic',
          chainId: 'zenon:42',
          selfPublicKey: 'unsup-pub',
        );

        bool markerExistedBeforeDisconnect = false;
        when(() => core.secureStorage).thenReturn(stickyStore1);
        when(() => crypto.keyChain).thenReturn(liveKeyChain1);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore1.init();
          await liveKeyChain1.init();
          fallbackStorage.failFlagWrites = true;
        });
        when(
          () => walletKit.disconnectSession(
            topic: 'unsup-topic',
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((_) async {
          markerExistedBeforeDisconnect = coreData.containsKey(
            Web3WalletService.pendingResetStorageKey,
          );
          activeSessions.remove('unsup-topic');
        });

        // Process 1: disconnects unsupported session after persisting targets
        // on disk, then exits before tombstone writes succeed.
        final Web3WalletService service1 = buildService()..create();
        await service1.init();
        await service1.startupSecureStorageRecoveryInFlight;
        expect(markerExistedBeforeDisconnect, isTrue);
        expect(activeSessions.containsKey('unsup-topic'), isFalse);
        await service1.onDispose();

        // Process 2 (real cold restart): brand-new Web3WalletService, fresh
        // StickyFallbackSecureStore, and fresh GenericStore over persisted
        // coreData + fallbackStorage + OS Keychain.
        fallbackStorage.failFlagWrites = false;
        final StickyFallbackSecureStore stickyStore2 =
            StickyFallbackSecureStore(
              fallbackStorage: fallbackStorage,
              secureStorage: MacOsKeychainFallbackSecureStorage(
                delegate: darwinFake,
                isMacOsOverride: true,
              ),
            );
        final GenericStore<String> liveKeyChain2 = GenericStore<String>(
          storage: stickyStore2,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore2.attachedKeyChain = liveKeyChain2;
        when(() => core.secureStorage).thenReturn(stickyStore2);
        when(() => crypto.keyChain).thenReturn(liveKeyChain2);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore2.init();
          await liveKeyChain2.init();
        });
        when(() => crypto.deleteKeyPair(any())).thenAnswer((
          Invocation i,
        ) async {
          await liveKeyChain2.delete(i.positionalArguments[0] as String);
        });
        when(() => crypto.deleteSymKey(any())).thenAnswer((
          Invocation i,
        ) async {
          await liveKeyChain2.delete(i.positionalArguments[0] as String);
        });

        // OS Keychain stays unavailable during cold init so Process 2 records
        // tombstones from the persisted marker during startup reset, then
        // recovers once OS Keychain unlocks.
        final Web3WalletService service2 = buildService();
        addTearDown(service2.onDispose);
        service2.create();
        await service2.init();
        await service2.startupSecureStorageRecoveryInFlight;

        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );
        expect(activeSessions.containsKey('good-topic'), isTrue);

        darwinFake.failLegacyLogin = false;
        expect(await service2.retrySecureStorage(), isTrue);
        expect(stickyStore2.isUsingFallback, isFalse);
        final Map<String, dynamic> finalOsBucket =
            jsonDecode(
                  darwinFake
                      .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                      .macOsServiceName]!['${prefix}0.3//keychain']!,
                )
                as Map<String, dynamic>;
        expect(finalOsBucket.containsKey('unsup-topic'), isFalse);
        expect(finalOsBucket.containsKey('unsup-pub'), isFalse);
        expect(finalOsBucket['good-topic'], equals('good-sym-key'));
        expect(liveKeyChain2.get('good-topic'), equals('good-sym-key'));
      },
    );

    test(
      'disconnectSessions, disconnectAllPairings, and disconnectSession block '
      'recovery and persist partial targets on tombstone failure',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _FailFlagSharedPrefsStore fallbackStorage =
            _FailFlagSharedPrefsStore();
        await fallbackStorage.init();

        final Map<String, Map<String, dynamic>> coreData =
            <String, Map<String, dynamic>>{};
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) => coreData.containsKey(i.positionalArguments[0]),
        );
        when(
          () => coreStorage.get(any()),
        ).thenAnswer((Invocation i) => coreData[i.positionalArguments[0]]);
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          coreData[i.positionalArguments[0] as String] =
              Map<String, dynamic>.from(
                i.positionalArguments[1] as Map<String, dynamic>,
              );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          coreData.remove(i.positionalArguments[0] as String);
        });

        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              failLegacyLogin: true,
            );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain', '${prefix}keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            's-all': 's-all-sym',
            's-all-pub': 's-all-priv',
            's-single-ok': 's-single-ok-sym',
            's-single-ok-pub': 's-single-ok-priv',
            's-single-fail': 's-single-fail-sym',
            's-single-fail-pub': 's-single-fail-priv',
            'p-all': 'p-all-sym',
            'keep-session': 'keep-sym',
          }),
          '${prefix}keychain': jsonEncode(<String, dynamic>{
            'version': StoreVersions.VERSION_KEYCHAIN,
          }),
        };

        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: stickyStore,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore.attachedKeyChain = liveKeyChain;

        final List<PairingInfo> livePairings = <PairingInfo>[
          PairingInfo(
            topic: 'p-all',
            expiry: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: true,
          ),
        ];
        when(() => pairingStore.getAll()).thenAnswer((_) => livePairings);
        when(() => pairingStore.delete(any())).thenAnswer((Invocation i) async {
          final String topic = i.positionalArguments[0] as String;
          livePairings.removeWhere((PairingInfo p) => p.topic == topic);
        });
        when(
          () => pairing.disconnect(topic: any(named: 'topic')),
        ).thenAnswer((Invocation i) async {
          final String topic = i.namedArguments[#topic] as String;
          livePairings.removeWhere((PairingInfo p) => p.topic == topic);
        });

        activeSessions['s-single-ok'] = _buildSession(
          topic: 's-single-ok',
          selfPublicKey: 's-single-ok-pub',
        );
        activeSessions['s-single-fail'] = _buildSession(
          topic: 's-single-fail',
          selfPublicKey: 's-single-fail-pub',
        );
        activeSessions['s-all'] = _buildSession(
          topic: 's-all',
          selfPublicKey: 's-all-pub',
        );

        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => crypto.keyChain).thenReturn(liveKeyChain);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
          await liveKeyChain.init();
        });
        when(
          () => walletKit.disconnectSession(
            topic: any(named: 'topic'),
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((Invocation i) async {
          final String topic = i.namedArguments[#topic] as String;
          activeSessions.remove(topic);
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();
        await service.startupSecureStorageRecoveryInFlight;

        // 1. Standalone disconnectSession happy path records tombstone cleanly
        //    and clears its partial marker.
        await service.disconnectSession(topic: 's-single-ok');
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );

        // 2. Standalone disconnectSession with failing tombstone write persists
        //    partial target (fullReset: false) and blocks recovery!
        fallbackStorage.failFlagWrites = true;
        await expectLater(
          service.disconnectSession(topic: 's-single-fail'),
          throwsA(isA<StateError>()),
        );
        expect(
          coreData[Web3WalletService.pendingResetStorageKey]?['fullReset'],
          isFalse,
        );
        darwinFake.failLegacyLogin = false;
        expect(await service.retrySecureStorage(), isFalse);
        expect(stickyStore.isUsingFallback, isTrue);

        // 3. disconnectSessions() with failing tombstone write ALSO persists
        //    s-all and keeps recovery blocked!
        await service.disconnectSessions();
        expect(await service.retrySecureStorage(), isFalse);
        expect(stickyStore.isUsingFallback, isTrue);

        // 4. disconnectAllPairings() with failing tombstone write ALSO persists
        //    p-all and keeps recovery blocked!
        await service.disconnectAllPairings();
        expect(
          coreData[Web3WalletService
              .pendingResetStorageKey]?['pendingPairings'],
          contains('p-all'),
        );
        expect(await service.retrySecureStorage(), isFalse);
        expect(stickyStore.isUsingFallback, isTrue);

        // 5. Once fallbackFlagKey writes recover, Retry OS Keychain flushes
        //    all pending session + pairing tombstones, clears the marker, and
        //    prunes every disconnected key from OS Keychain while preserving
        //    keep-session.
        fallbackStorage.failFlagWrites = false;
        expect(await service.retrySecureStorage(), isTrue);
        expect(stickyStore.isUsingFallback, isFalse);
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );
        final Map<String, dynamic> finalOsBucket =
            jsonDecode(
                  darwinFake
                      .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                      .macOsServiceName]!['${prefix}0.3//keychain']!,
                )
                as Map<String, dynamic>;
        expect(finalOsBucket.containsKey('s-single-ok'), isFalse);
        expect(finalOsBucket.containsKey('s-single-ok-pub'), isFalse);
        expect(finalOsBucket.containsKey('s-single-fail'), isFalse);
        expect(finalOsBucket.containsKey('s-single-fail-pub'), isFalse);
        expect(finalOsBucket.containsKey('s-all'), isFalse);
        expect(finalOsBucket.containsKey('s-all-pub'), isFalse);
        expect(finalOsBucket.containsKey('p-all'), isFalse);
        expect(finalOsBucket['keep-session'], equals('keep-sym'));
      },
    );

    test(
      'deactivatePairing, peer onSessionDelete, peer onPairingDelete, '
      'onSessionExpire, and onPairingExpire tombstone OS-only symKeys and '
      'keyPairs under real Reown sync-before-event ordering',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _FailFlagSharedPrefsStore fallbackStorage =
            _FailFlagSharedPrefsStore();
        await fallbackStorage.init();

        final Map<String, Map<String, dynamic>> coreData =
            <String, Map<String, dynamic>>{};
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) => coreData.containsKey(i.positionalArguments[0]),
        );
        when(
          () => coreStorage.get(any()),
        ).thenAnswer((Invocation i) => coreData[i.positionalArguments[0]]);
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          coreData[i.positionalArguments[0] as String] =
              Map<String, dynamic>.from(
                i.positionalArguments[1] as Map<String, dynamic>,
              );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          coreData.remove(i.positionalArguments[0] as String);
        });

        final Event<SessionExpire> onSessionExpire = Event<SessionExpire>();
        final Event<PairingEvent> onPairingExpire = Event<PairingEvent>();
        when(() => walletKit.onSessionExpire).thenReturn(onSessionExpire);
        when(() => pairing.onPairingExpire).thenReturn(onPairingExpire);

        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              failLegacyLogin: true,
            );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain', '${prefix}keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            'p-deact': 'p-deact-sym',
            's-casc': 's-casc-sym',
            's-casc-pub': 's-casc-priv',
            'p-peer': 'p-peer-sym',
            's-pdel': 's-pdel-sym',
            's-pdel-pub': 's-pdel-priv',
            's-peer': 's-peer-sym',
            's-peer-pub': 's-peer-priv',
            's-exp': 's-exp-sym',
            's-exp-pub': 's-exp-priv',
            'p-exp': 'p-exp-sym',
            'keep-topic': 'keep-sym',
          }),
          '${prefix}keychain': jsonEncode(<String, dynamic>{
            'version': StoreVersions.VERSION_KEYCHAIN,
          }),
        };

        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: stickyStore,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore.attachedKeyChain = liveKeyChain;

        activeSessions['s-casc'] = _buildSession(
          topic: 's-casc',
          pairingTopic: 'p-deact',
          selfPublicKey: 's-casc-pub',
        );
        activeSessions['s-pdel'] = _buildSession(
          topic: 's-pdel',
          pairingTopic: 'p-peer',
          selfPublicKey: 's-pdel-pub',
        );
        activeSessions['s-peer'] = _buildSession(
          topic: 's-peer',
          selfPublicKey: 's-peer-pub',
        );
        activeSessions['s-exp'] = _buildSession(
          topic: 's-exp',
          selfPublicKey: 's-exp-pub',
        );
        activeSessions['keep-topic'] = _buildSession(topic: 'keep-topic');

        bool markerPersistedBeforeDeactivate = false;
        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => crypto.keyChain).thenReturn(liveKeyChain);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
          await liveKeyChain.init();
        });
        when(
          () => pairing.disconnect(topic: 'p-deact'),
        ).thenAnswer((_) async {
          markerPersistedBeforeDeactivate = coreData.containsKey(
            Web3WalletService.pendingResetStorageKey,
          );
          activeSessions.remove('s-casc');
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();
        await service.startupSecureStorageRecoveryInFlight;

        await service.deactivatePairing(topic: 'p-deact');
        expect(markerPersistedBeforeDeactivate, isTrue);

        // Emulate real Reown SDK ordering: sessions.delete() fires onSync ->
        // _reloadStores() BEFORE onSessionDelete / onSessionExpire /
        // onPairingDelete broadcast!
        activeSessions.remove('s-peer');
        onSessionsSync.broadcast(StoreSyncEvent());
        onSessionDelete.broadcast(SessionDelete('s-peer'));

        activeSessions.remove('s-exp');
        onSessionsSync.broadcast(StoreSyncEvent());
        onSessionExpire.broadcast(SessionExpire('s-exp'));

        activeSessions.remove('s-pdel');
        onSessionsSync.broadcast(StoreSyncEvent());
        onPairingDelete.broadcast(PairingEvent(topic: 'p-peer'));

        onPairingExpire.broadcast(PairingEvent(topic: 'p-exp'));
        await Future<void>.delayed(const Duration(milliseconds: 30));

        darwinFake.failLegacyLogin = false;
        expect(await service.retrySecureStorage(), isTrue);
        expect(stickyStore.isUsingFallback, isFalse);

        final Map<String, dynamic> finalOsBucket =
            jsonDecode(
                  darwinFake
                      .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                      .macOsServiceName]!['${prefix}0.3//keychain']!,
                )
                as Map<String, dynamic>;
        expect(finalOsBucket.containsKey('p-deact'), isFalse);
        expect(finalOsBucket.containsKey('s-casc'), isFalse);
        expect(finalOsBucket.containsKey('s-casc-pub'), isFalse);
        expect(finalOsBucket.containsKey('p-peer'), isFalse);
        expect(finalOsBucket.containsKey('s-pdel'), isFalse);
        expect(finalOsBucket.containsKey('s-pdel-pub'), isFalse);
        expect(finalOsBucket.containsKey('s-peer'), isFalse);
        expect(finalOsBucket.containsKey('s-peer-pub'), isFalse);
        expect(finalOsBucket.containsKey('s-exp'), isFalse);
        expect(finalOsBucket.containsKey('s-exp-pub'), isFalse);
        expect(finalOsBucket.containsKey('p-exp'), isFalse);
        expect(finalOsBucket['keep-topic'], equals('keep-sym'));
      },
    );

    test(
      'steady-state init bounds unanswered legacy prompt, in-queue retry hang '
      'does not block disconnectEverything, forceIfCutOver prunes concurrent '
      'cutover, and mid-retry tombstone failure aborts recovery',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _FailFlagSharedPrefsStore fallbackStorage =
            _FailFlagSharedPrefsStore();
        await fallbackStorage.init();

        final Map<String, Map<String, dynamic>> coreData =
            <String, Map<String, dynamic>>{};
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) => coreData.containsKey(i.positionalArguments[0]),
        );
        when(
          () => coreStorage.get(any()),
        ).thenAnswer((Invocation i) => coreData[i.positionalArguments[0]]);
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          coreData[i.positionalArguments[0] as String] =
              Map<String, dynamic>.from(
                i.positionalArguments[1] as Map<String, dynamic>,
              );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          coreData.remove(i.positionalArguments[0] as String);
        });

        // 1. Steady-state post-migration init (NO fallback marker!) with gated
        //    legacy read completes init() promptly and recovers once answered.
        final Completer<void> steadyReadGate = Completer<void>();
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              legacyReadGate: steadyReadGate,
            );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain', '${prefix}keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            'steady-topic': 'steady-sym',
            'cutover-topic': 'cutover-sym',
            'cutover-pub': 'cutover-priv',
            'abort-topic': 'abort-sym',
            'abort-pub': 'abort-priv',
          }),
          '${prefix}keychain': jsonEncode(<String, dynamic>{
            'version': StoreVersions.VERSION_KEYCHAIN,
          }),
        };

        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
          secureStorageIoTimeout: const Duration(milliseconds: 50),
          startupReadTimeout: const Duration(milliseconds: 50),
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: stickyStore,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore.attachedKeyChain = liveKeyChain;

        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => crypto.keyChain).thenReturn(liveKeyChain);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
          await liveKeyChain.init();
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init().timeout(const Duration(seconds: 1));
        expect(stickyStore.isInitialized, isTrue);
        expect(stickyStore.isUsingNonAuthoritativeFallback, isTrue);

        // 2. While startup recovery preflight is blocked on steadyReadGate,
        //    simulate an external session delete whose tombstone write fails ->
        //    releasing steadyReadGate must trigger shouldAbort instead of
        //    cutting over!
        activeSessions['abort-topic'] = _buildSession(
          topic: 'abort-topic',
          selfPublicKey: 'abort-pub',
        );
        fallbackStorage.failFlagWrites = true;
        onSessionDelete.broadcast(SessionDelete('abort-topic'));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        steadyReadGate.complete();
        darwinFake.legacyReadGate = null;
        await service.startupSecureStorageRecoveryInFlight;
        expect(stickyStore.isUsingFallback, isTrue);
        expect(liveKeyChain.has('steady-topic'), isFalse);
        expect(
          jsonDecode(
            darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                .macOsServiceName]!['${prefix}0.3//keychain']!,
          ),
          containsPair('abort-topic', 'abort-sym'),
        );

        // Allow tombstone writes again, flush via retrySecureStorage, then test
        // forceIfCutOver when OS cuts over concurrently during
        // disconnectSession!
        fallbackStorage.failFlagWrites = false;
        expect(await service.retrySecureStorage(), isTrue);
        expect(stickyStore.isUsingFallback, isFalse);
        expect(liveKeyChain.get('steady-topic'), equals('steady-sym'));
        expect(liveKeyChain.has('abort-topic'), isFalse);

        // 3. Test forceIfCutOver: start a fresh store in non-authoritative
        //    fallback, start disconnectSession('cutover-topic'), let OS cut
        //    over while disconnectSession awaits, and verify forceIfCutOver
        //    still prunes cutover-topic/cutover-pub from OS Keychain!
        final _FailFlagSharedPrefsStore fb2 = _FailFlagSharedPrefsStore();
        await fb2.init();
        darwinFake.failLegacyLogin = true;
        final StickyFallbackSecureStore store2 = StickyFallbackSecureStore(
          fallbackStorage: fb2,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
          secureStorageIoTimeout: const Duration(milliseconds: 50),
        );
        final GenericStore<String> kc2 = GenericStore<String>(
          storage: store2,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        store2.attachedKeyChain = kc2;
        when(() => core.secureStorage).thenReturn(store2);
        when(() => crypto.keyChain).thenReturn(kc2);
        when(() => walletKit.init()).thenAnswer((_) async {
          await store2.init();
          await kc2.init();
        });
        activeSessions
          ..clear()
          ..['cutover-topic'] = _buildSession(
            topic: 'cutover-topic',
            selfPublicKey: 'cutover-pub',
          );
        final Completer<void> disconnectGate = Completer<void>();
        when(
          () => walletKit.disconnectSession(
            topic: 'cutover-topic',
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((_) async {
          activeSessions.remove('cutover-topic');
          await disconnectGate.future;
        });

        final Web3WalletService service2 = buildService();
        addTearDown(service2.onDispose);
        service2.create();
        await service2.init();
        await service2.startupSecureStorageRecoveryInFlight;
        expect(store2.isUsingNonAuthoritativeFallback, isTrue);

        final Future<void> disconnectFuture = service2.disconnectSession(
          topic: 'cutover-topic',
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        // Cut over store2 directly while disconnectSession is in flight!
        darwinFake.failLegacyLogin = false;
        expect(await store2.retrySecureStorage(), isTrue);
        expect(store2.isUsingFallback, isFalse);
        expect(kc2.has('cutover-topic'), isTrue);

        disconnectGate.complete();
        await disconnectFuture;

        expect(kc2.has('cutover-topic'), isFalse);
        expect(kc2.has('cutover-pub'), isFalse);
        final Map<String, dynamic> postCutoverBucket =
            jsonDecode(
                  darwinFake
                      .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                      .macOsServiceName]!['${prefix}0.3//keychain']!,
                )
                as Map<String, dynamic>;
        expect(postCutoverBucket.containsKey('cutover-topic'), isFalse);
        expect(postCutoverBucket.containsKey('cutover-pub'), isFalse);
        expect(postCutoverBucket['steady-topic'], equals('steady-sym'));

        // 4. Test Fable #2 end-to-end: in-queue Keychain prompt hang during
        //    retrySecureStorage (2nd bucket read gated) does NOT hang
        //    disconnectEverything!
        final _FailFlagSharedPrefsStore fb3 = _FailFlagSharedPrefsStore();
        await fb3.init();
        darwinFake.failLegacyLogin = true;
        final StickyFallbackSecureStore store3 = StickyFallbackSecureStore(
          fallbackStorage: fb3,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
          secureStorageIoTimeout: const Duration(milliseconds: 50),
        );
        final GenericStore<String> kc3 = GenericStore<String>(
          storage: store3,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        store3.attachedKeyChain = kc3;
        when(() => core.secureStorage).thenReturn(store3);
        when(() => crypto.keyChain).thenReturn(kc3);
        when(() => walletKit.init()).thenAnswer((_) async {
          await store3.init();
          await kc3.init();
        });
        activeSessions
          ..clear()
          ..['s-hang'] = _buildSession(topic: 's-hang');
        when(
          () => walletKit.disconnectSession(
            topic: 's-hang',
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((_) async {
          activeSessions.remove('s-hang');
          await kc3.set('s-hang', 'temp');
          await kc3.delete('s-hang');
        });

        final Web3WalletService service3 = buildService();
        addTearDown(service3.onDispose);
        service3.create();
        await service3.init();
        await service3.startupSecureStorageRecoveryInFlight;
        await kc3.set('local-fb', 'fb-val');

        darwinFake.failLegacyLogin = false;
        int bucketReads = 0;
        final Completer<void> secondReadGate = Completer<void>();
        final Completer<void> secondReadBlocked = Completer<void>();
        darwinFake.onLegacyRead = (String key) async {
          if (key == '${prefix}0.3//keychain') {
            bucketReads++;
            if (bucketReads == 2 && !secondReadGate.isCompleted) {
              if (!secondReadBlocked.isCompleted) {
                secondReadBlocked.complete();
              }
              await secondReadGate.future;
            }
          }
        };

        final Future<bool> retryFuture = service3.retrySecureStorage();
        await secondReadBlocked.future.timeout(const Duration(seconds: 1));
        final Future<void> resetFuture = service3.disconnectEverything();

        expect(
          await retryFuture.timeout(const Duration(seconds: 1)),
          isFalse,
        );
        await resetFuture.timeout(const Duration(seconds: 2));
        secondReadGate.complete();
        darwinFake.onLegacyRead = null;
      },
    );

    test(
      'records OS-only tombstones through _purgeSessionLocally when remote '
      'disconnect fails and never clears a fullReset:true marker on reconcile',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _FailFlagSharedPrefsStore fallbackStorage =
            _FailFlagSharedPrefsStore();
        await fallbackStorage.init();

        final Map<String, Map<String, dynamic>> coreData =
            <String, Map<String, dynamic>>{};
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) => coreData.containsKey(i.positionalArguments[0]),
        );
        when(
          () => coreStorage.get(any()),
        ).thenAnswer((Invocation i) => coreData[i.positionalArguments[0]]);
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          coreData[i.positionalArguments[0] as String] =
              Map<String, dynamic>.from(
                i.positionalArguments[1] as Map<String, dynamic>,
              );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          coreData.remove(i.positionalArguments[0] as String);
        });

        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              failLegacyLogin: true,
            );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain', '${prefix}keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            's-local-purge': 's-local-sym',
            's-local-pub': 's-local-priv',
            'keep-topic': 'keep-sym',
          }),
          '${prefix}keychain': jsonEncode(<String, dynamic>{
            'version': StoreVersions.VERSION_KEYCHAIN,
          }),
        };

        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: stickyStore,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore.attachedKeyChain = liveKeyChain;

        activeSessions['s-local-purge'] = _buildSession(
          topic: 's-local-purge',
          selfPublicKey: 's-local-pub',
        );
        activeSessions['keep-topic'] = _buildSession(topic: 'keep-topic');

        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => crypto.keyChain).thenReturn(liveKeyChain);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
          await liveKeyChain.init();
        });
        // Remote disconnect throws -> forces _purgeSessionLocally path!
        when(
          () => walletKit.disconnectSession(
            topic: 's-local-purge',
            reason: any(named: 'reason'),
          ),
        ).thenThrow(Exception('relay offline'));

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();
        await service.startupSecureStorageRecoveryInFlight;

        await service.disconnectSession(topic: 's-local-purge');
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );

        darwinFake.failLegacyLogin = false;
        expect(await service.retrySecureStorage(), isTrue);
        final Map<String, dynamic> finalOsBucket =
            jsonDecode(
                  darwinFake
                      .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                      .macOsServiceName]!['${prefix}0.3//keychain']!,
                )
                as Map<String, dynamic>;
        expect(finalOsBucket.containsKey('s-local-purge'), isFalse);
        expect(finalOsBucket.containsKey('s-local-pub'), isFalse);
        expect(finalOsBucket['keep-topic'], equals('keep-sym'));

        // Also verify a persisted fullReset:true marker is never cleared or
        // downgraded by retrySecureStorage() or tombstone flush.
        coreData[Web3WalletService.pendingResetStorageKey] = <String, dynamic>{
          'pending': true,
          'fullReset': true,
        };
        expect(await service.retrySecureStorage(), isFalse);
        expect(
          coreData[Web3WalletService.pendingResetStorageKey]?['fullReset'],
          isTrue,
        );
      },
    );

    test(
      'failed local purge in disconnectSessions, disconnectAllPairings, and '
      '_disconnectUnsupportedSessions does not self-interrupt or wedge later '
      'disconnects while keeping OS Keychain recovery blocked until purged',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _FailFlagSharedPrefsStore fallbackStorage =
            _FailFlagSharedPrefsStore();
        await fallbackStorage.init();

        final Map<String, Map<String, dynamic>> coreData =
            <String, Map<String, dynamic>>{};
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) => coreData.containsKey(i.positionalArguments[0]),
        );
        when(
          () => coreStorage.get(any()),
        ).thenAnswer((Invocation i) => coreData[i.positionalArguments[0]]);
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          coreData[i.positionalArguments[0] as String] =
              Map<String, dynamic>.from(
                i.positionalArguments[1] as Map<String, dynamic>,
              );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          coreData.remove(i.positionalArguments[0] as String);
        });

        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              failLegacyLogin: true,
            );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain', '${prefix}keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            'unsup-fail': 'uf-sym',
            'unsup-fail-pub': 'uf-priv',
            'unsup-ok': 'uo-sym',
            'unsup-ok-pub': 'uo-priv',
            's-fail': 'sf-sym',
            's-fail-pub': 'sf-priv',
            's-ok': 'so-sym',
            's-ok-pub': 'so-priv',
            'p-fail': 'pf-sym',
            'p-ok': 'po-sym',
            's-casc-all': 'sca-sym',
            's-casc-all-pub': 'sca-priv',
            'keep-topic': 'keep-sym',
          }),
          '${prefix}keychain': jsonEncode(<String, dynamic>{
            'version': StoreVersions.VERSION_KEYCHAIN,
          }),
        };

        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: stickyStore,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore.attachedKeyChain = liveKeyChain;

        final List<PairingInfo> livePairings = <PairingInfo>[
          PairingInfo(
            topic: 'p-fail',
            expiry: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: true,
          ),
          PairingInfo(
            topic: 'p-ok',
            expiry: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: true,
          ),
        ];
        bool failPairingDelete = true;
        bool failSessionDelete = true;
        when(() => pairingStore.getAll()).thenAnswer((_) => livePairings);
        when(() => pairingStore.delete(any())).thenAnswer((Invocation i) async {
          final String topic = i.positionalArguments[0] as String;
          if (failPairingDelete && topic == 'p-fail') {
            // Also fail the tombstone write for p-fail so p-fail lands in BOTH
            // _pendingPairingCleanups and _pendingTransientPairingKeyDeletions!
            fallbackStorage.failFlagWritesRemaining = 1;
            throw Exception('pairing store delete failed');
          }
          livePairings.removeWhere((PairingInfo p) => p.topic == topic);
        });
        when(
          () => pairing.disconnect(topic: any(named: 'topic')),
        ).thenAnswer((Invocation i) async {
          final String topic = i.namedArguments[#topic] as String;
          expect(
            coreData.containsKey(Web3WalletService.pendingResetStorageKey),
            isTrue,
          );
          if (topic == 'p-fail') {
            throw Exception('relay offline for pairing');
          }
          livePairings.removeWhere((PairingInfo p) => p.topic == topic);
          activeSessions.removeWhere(
            (_, SessionData s) => s.pairingTopic == topic,
          );
        });

        activeSessions['unsup-fail'] = _buildSession(
          topic: 'unsup-fail',
          chainId: 'zenon:42',
          selfPublicKey: 'unsup-fail-pub',
        );
        activeSessions['unsup-ok'] = _buildSession(
          topic: 'unsup-ok',
          chainId: 'zenon:42',
          selfPublicKey: 'unsup-ok-pub',
        );
        activeSessions['s-fail'] = _buildSession(
          topic: 's-fail',
          selfPublicKey: 's-fail-pub',
        );
        activeSessions['s-ok'] = _buildSession(
          topic: 's-ok',
          selfPublicKey: 's-ok-pub',
        );

        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => crypto.keyChain).thenReturn(liveKeyChain);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
          await liveKeyChain.init();
        });
        when(() => sessionStore.delete(any())).thenAnswer((Invocation i) async {
          final String topic = i.positionalArguments[0] as String;
          if (failSessionDelete &&
              (topic == 'unsup-fail' || topic == 's-fail')) {
            if (topic == 's-fail') {
              // Also fail the tombstone write for s-fail so s-fail lands in
              // BOTH _pendingSessionCleanups and
              // _pendingTransientSessionKeyDeletions!
              fallbackStorage.failFlagWritesRemaining = 1;
            }
            throw Exception('session store delete failed');
          }
          activeSessions.remove(topic);
        });
        when(
          () => walletKit.disconnectSession(
            topic: any(named: 'topic'),
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((Invocation i) async {
          final String topic = i.namedArguments[#topic] as String;
          expect(
            coreData.containsKey(Web3WalletService.pendingResetStorageKey),
            isTrue,
          );
          if (topic == 'unsup-fail' || topic == 's-fail') {
            throw Exception('relay offline');
          }
          activeSessions.remove(topic);
        });

        // 1. Startup _disconnectUnsupportedSessions: unsup-fail fails local
        //    purge, yet unsup-ok MUST still be disconnected and removed from
        //    the partial marker!
        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();
        await service.startupSecureStorageRecoveryInFlight;

        expect(activeSessions.containsKey('unsup-ok'), isFalse);
        expect(activeSessions.containsKey('unsup-fail'), isTrue);
        final Map<String, dynamic> initMarker =
            coreData[Web3WalletService.pendingResetStorageKey]!;
        final List<dynamic> afterInitPending =
            initMarker['pendingSessions'] as List<dynamic>;
        expect(
          afterInitPending.map(
            (dynamic e) => (e as Map<dynamic, dynamic>)['topic'],
          ),
          equals(<String>['unsup-fail']),
        );

        // 2. disconnectSessions() with BOTH local purge failure AND tombstone
        //    failure on s-fail (while s-ok succeeds): must NOT self-interrupt,
        //    must drop s-ok from marker, and retrySecureStorage() must stay
        //    blocked EVEN AFTER tombstone writes recover (kills A4 session
        //    predicate mutation)!
        await service.disconnectSessions();
        expect(activeSessions.containsKey('s-ok'), isFalse);
        expect(activeSessions.containsKey('s-fail'), isTrue);
        final Map<String, dynamic> bulkSessionsMarker =
            coreData[Web3WalletService.pendingResetStorageKey]!;
        final List<dynamic> afterBulkSessions =
            bulkSessionsMarker['pendingSessions'] as List<dynamic>;
        expect(
          afterBulkSessions
              .map((dynamic e) => (e as Map<dynamic, dynamic>)['topic'])
              .toSet(),
          equals(<String>{'unsup-fail', 's-fail'}),
        );

        darwinFake.failLegacyLogin = false;
        expect(await service.retrySecureStorage(), isFalse);
        expect(stickyStore.isUsingFallback, isTrue);

        // Finish session cleanup BEFORE testing the pairing recovery guard so
        // pendingSessions is empty and p-fail alone blocks retrySecureStorage!
        failSessionDelete = false;
        await service.disconnectSessions();
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );

        // 3. disconnectAllPairings() with BOTH local purge failure AND
        //    tombstone failure on p-fail (while p-ok + cascaded s-casc-all
        //    succeed): must NOT throw or wedge, must drop p-ok from marker,
        //    and retrySecureStorage() must stay blocked by p-fail alone EVEN
        //    AFTER tombstone writes recover (kills A4 pairing predicate
        //    mutation)!
        activeSessions['s-casc-all'] = _buildSession(
          topic: 's-casc-all',
          pairingTopic: 'p-ok',
          selfPublicKey: 's-casc-all-pub',
        );
        await service.disconnectAllPairings();
        final Map<String, dynamic> bulkPairingsMarker =
            coreData[Web3WalletService.pendingResetStorageKey]!;
        expect(
          bulkPairingsMarker['pendingSessions'] as List<dynamic>? ??
              const <dynamic>[],
          isEmpty,
        );
        final List<dynamic> afterBulkPairings =
            bulkPairingsMarker['pendingPairings'] as List<dynamic>;
        expect(afterBulkPairings, equals(<String>['p-fail']));
        expect(await service.retrySecureStorage(), isFalse);
        expect(stickyStore.isUsingFallback, isTrue);

        // 4. Once pairing storage recovers, retrying disconnectAllPairings()
        //    is NOT wedged, clears the partial marker, and lets
        //    retrySecureStorage() cut over with all targets (including
        //    cascaded s-casc-all) pruned!
        failPairingDelete = false;
        await service.disconnectAllPairings();
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );
        expect(await service.retrySecureStorage(), isTrue);
        expect(stickyStore.isUsingFallback, isFalse);
        final Map<String, dynamic> finalOsBucket =
            jsonDecode(
                  darwinFake
                      .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                      .macOsServiceName]!['${prefix}0.3//keychain']!,
                )
                as Map<String, dynamic>;
        expect(finalOsBucket.containsKey('unsup-fail'), isFalse);
        expect(finalOsBucket.containsKey('unsup-ok'), isFalse);
        expect(finalOsBucket.containsKey('s-fail'), isFalse);
        expect(finalOsBucket.containsKey('s-ok'), isFalse);
        expect(finalOsBucket.containsKey('p-fail'), isFalse);
        expect(finalOsBucket.containsKey('p-ok'), isFalse);
        expect(finalOsBucket.containsKey('s-casc-all'), isFalse);
        expect(finalOsBucket.containsKey('s-casc-all-pub'), isFalse);
        expect(finalOsBucket['keep-topic'], equals('keep-sym'));
      },
    );

    test(
      'normal OS-keychain mode failed unsupported-session local purge does '
      'not persist a reset marker or block later disconnectSession calls',
      () async {
        final Map<String, Map<String, dynamic>> coreData =
            <String, Map<String, dynamic>>{};
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) => coreData.containsKey(i.positionalArguments[0]),
        );
        when(
          () => coreStorage.get(any()),
        ).thenAnswer((Invocation i) => coreData[i.positionalArguments[0]]);
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          coreData[i.positionalArguments[0] as String] =
              Map<String, dynamic>.from(
                i.positionalArguments[1] as Map<String, dynamic>,
              );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          coreData.remove(i.positionalArguments[0] as String);
        });

        final _FailFlagSharedPrefsStore fallbackStorage =
            _FailFlagSharedPrefsStore();
        await fallbackStorage.init();
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(dpkEntitled: true);
        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
        );
        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
        });

        activeSessions['unsup-normal'] = _buildSession(
          topic: 'unsup-normal',
          chainId: 'zenon:42',
        );
        activeSessions['good-normal'] = _buildSession(topic: 'good-normal');
        when(
          () => walletKit.disconnectSession(
            topic: 'unsup-normal',
            reason: any(named: 'reason'),
          ),
        ).thenThrow(Exception('relay offline'));
        when(
          () => sessionStore.delete('unsup-normal'),
        ).thenThrow(Exception('session store error'));
        when(
          () => walletKit.disconnectSession(
            topic: 'good-normal',
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((_) async {
          activeSessions.remove('good-normal');
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();

        expect(stickyStore.isUsingFallback, isFalse);
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );
        await service.disconnectSession(topic: 'good-normal');
        expect(activeSessions.containsKey('good-normal'), isFalse);
      },
    );

    test(
      'retrySecureStorage defers while a disconnect call is in flight, '
      'aborts user retry on mid-preflight tombstone failure, rolls back '
      'deactivatePairing errors and failed pre-persist, and preserves '
      'fullReset:true during reconcile',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _FailFlagSharedPrefsStore fallbackStorage =
            _FailFlagSharedPrefsStore();
        await fallbackStorage.init();

        final Map<String, Map<String, dynamic>> coreData =
            <String, Map<String, dynamic>>{};
        bool failMarkerPersist = false;
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) => coreData.containsKey(i.positionalArguments[0]),
        );
        when(
          () => coreStorage.get(any()),
        ).thenAnswer((Invocation i) => coreData[i.positionalArguments[0]]);
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          if (failMarkerPersist &&
              i.positionalArguments[0] ==
                  Web3WalletService.pendingResetStorageKey) {
            throw StateError('marker persist failed');
          }
          coreData[i.positionalArguments[0] as String] =
              Map<String, dynamic>.from(
                i.positionalArguments[1] as Map<String, dynamic>,
              );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          coreData.remove(i.positionalArguments[0] as String);
        });

        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              failLegacyLogin: true,
            );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain', '${prefix}keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            's-inflight': 'si-sym',
            's-inflight-pub': 'si-priv',
            's-mid-retry': 'sm-sym',
            's-mid-retry-pub': 'sm-priv',
            'p-rollback': 'pr-sym',
            'p-gone': 'pg-sym',
            's-fullreset': 'sfr-sym',
            'keep-topic': 'keep-sym',
          }),
          '${prefix}keychain': jsonEncode(<String, dynamic>{
            'version': StoreVersions.VERSION_KEYCHAIN,
          }),
        };

        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: stickyStore,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore.attachedKeyChain = liveKeyChain;

        activeSessions['s-inflight'] = _buildSession(
          topic: 's-inflight',
          selfPublicKey: 's-inflight-pub',
        );
        activeSessions['s-mid-retry'] = _buildSession(
          topic: 's-mid-retry',
          selfPublicKey: 's-mid-retry-pub',
        );
        activeSessions['s-fullreset'] = _buildSession(topic: 's-fullreset');

        final Set<String> existingPairings = <String>{'p-rollback', 'p-gone'};
        when(() => pairingStore.has(any())).thenAnswer(
          (Invocation i) => existingPairings.contains(i.positionalArguments[0]),
        );

        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => crypto.keyChain).thenReturn(liveKeyChain);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
          await liveKeyChain.init();
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();
        await service.startupSecureStorageRecoveryInFlight;

        // 1. Defect 3: retrySecureStorage() called while disconnectSession is
        //    in flight MUST return false without tombstoning early or clearing
        //    the pre-persisted marker!
        final Completer<void> disconnectGate = Completer<void>();
        bool markerExistedBeforeSingleDisconnect = false;
        when(
          () => walletKit.disconnectSession(
            topic: 's-inflight',
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((_) async {
          markerExistedBeforeSingleDisconnect = coreData.containsKey(
            Web3WalletService.pendingResetStorageKey,
          );
          await disconnectGate.future;
          activeSessions.remove('s-inflight');
        });

        final Future<void> inflightFuture = service.disconnectSession(
          topic: 's-inflight',
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(markerExistedBeforeSingleDisconnect, isTrue);

        darwinFake.failLegacyLogin = false;
        expect(await service.retrySecureStorage(), isFalse);
        expect(stickyStore.isUsingFallback, isTrue);
        // Marker must still be present and no early deletedSubKeys written!
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isTrue,
        );
        expect(
          fallbackStorage.get(
            StickyFallbackSecureStore.fallbackFlagKey,
          )?['deletedSubKeys'],
          isNull,
        );

        disconnectGate.complete();
        await inflightFuture;
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );

        // 2. Failed pre-persist on deactivatePairing aborts before calling SDK
        //    and rolls back _pendingTransientPairingKeyDeletions so recovery is
        //    not wedged.
        failMarkerPersist = true;
        await expectLater(
          service.deactivatePairing(topic: 'p-rollback'),
          throwsA(isA<StateError>()),
        );
        verifyNever(() => pairing.disconnect(topic: 'p-rollback'));
        failMarkerPersist = false;

        // 3. deactivatePairing error rollback: when pairing.disconnect throws
        //    while pairing is still live, the pre-staged marker MUST be rolled
        //    back; when pairing was already removed before error, its tombstone
        //    is recorded instead.
        when(() => pairing.disconnect(topic: 'p-rollback')).thenThrow(
          const ReownCoreError(code: 1, message: 'pre-delete error'),
        );
        await expectLater(
          service.deactivatePairing(topic: 'p-rollback'),
          throwsA(isA<ReownCoreError>()),
        );
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );

        when(() => pairing.disconnect(topic: 'p-gone')).thenAnswer((_) async {
          existingPairings.remove('p-gone');
          Error.throwWithStackTrace(
            const ReownCoreError(code: 2, message: 'post-delete error'),
            StackTrace.current,
          );
        });
        await expectLater(
          service.deactivatePairing(topic: 'p-gone'),
          throwsA(isA<ReownCoreError>()),
        );
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );

        // 4. User retrySecureStorage() shouldAbort checks
        //    _hasPendingTransientKeyDeletions when an external delete fails its
        //    tombstone while preflight is blocked.
        final Completer<void> preflightGate = Completer<void>();
        final Completer<void> preflightBlocked = Completer<void>();
        darwinFake
          ..legacyReadGate = preflightGate
          ..onLegacyReadBlocked = preflightBlocked;

        final Future<bool> userRetryFuture = service.retrySecureStorage();
        await preflightBlocked.future.timeout(const Duration(seconds: 1));
        fallbackStorage.failFlagWrites = true;
        activeSessions.remove('s-mid-retry');
        onSessionsSync.broadcast(StoreSyncEvent());
        onSessionDelete.broadcast(SessionDelete('s-mid-retry'));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        preflightGate.complete();
        darwinFake
          ..legacyReadGate = null
          ..onLegacyReadBlocked = null;
        expect(await userRetryFuture, isFalse);
        expect(stickyStore.isUsingFallback, isTrue);

        // Flush the pending tombstone via retry after flag writes recover.
        fallbackStorage.failFlagWrites = false;
        expect(await service.retrySecureStorage(), isTrue);
        expect(stickyStore.isUsingFallback, isFalse);

        final Map<String, dynamic> osBucket =
            jsonDecode(
                  darwinFake
                      .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                      .macOsServiceName]!['${prefix}0.3//keychain']!,
                )
                as Map<String, dynamic>;
        expect(osBucket.containsKey('s-inflight'), isFalse);
        expect(osBucket.containsKey('s-mid-retry'), isFalse);
        expect(osBucket.containsKey('s-mid-retry-pub'), isFalse);
        expect(osBucket.containsKey('p-gone'), isFalse);
        // p-rollback was still live when deactivatePairing threw -> preserved!
        expect(osBucket['p-rollback'], equals('pr-sym'));
        expect(osBucket['keep-topic'], equals('keep-sym'));

        // 5. fullReset:true guard inside _reconcilePartialPendingCleanups:
        //    boot a fresh service in non-authoritative fallback, mutate marker
        //    to fullReset:true during disconnectSession, and verify reconcile
        //    NEVER clears or downgrades fullReset:true!
        final _FailFlagSharedPrefsStore fb2 = _FailFlagSharedPrefsStore();
        await fb2.init();
        darwinFake.failLegacyLogin = true;
        final StickyFallbackSecureStore store2 = StickyFallbackSecureStore(
          fallbackStorage: fb2,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
        );
        when(() => core.secureStorage).thenReturn(store2);
        when(() => walletKit.init()).thenAnswer((_) async {
          await store2.init();
        });
        activeSessions
          ..clear()
          ..['s-fullreset'] = _buildSession(topic: 's-fullreset');
        when(
          () => walletKit.disconnectSession(
            topic: 's-fullreset',
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((_) async {
          activeSessions.remove('s-fullreset');
          // Mutate marker to fullReset:true mid-disconnect AFTER passing the
          // entry guard.
          coreData[Web3WalletService.pendingResetStorageKey] =
              <String, dynamic>{'pending': true, 'fullReset': true};
        });

        final Web3WalletService service2 = buildService();
        addTearDown(service2.onDispose);
        service2.create();
        await service2.init();
        await service2.startupSecureStorageRecoveryInFlight;

        await expectLater(
          service2.disconnectSession(topic: 's-fullreset'),
          throwsA(isA<StateError>()),
        );
        expect(
          coreData[Web3WalletService.pendingResetStorageKey]?['fullReset'],
          isTrue,
        );
      },
    );

    test(
      'retrying a residual single-session purge whose record is already gone '
      'clears the partial marker without self-interrupting or wedging later '
      'disconnects',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _FailFlagSharedPrefsStore fallbackStorage =
            _FailFlagSharedPrefsStore();
        await fallbackStorage.init();

        final Map<String, Map<String, dynamic>> coreData =
            <String, Map<String, dynamic>>{};
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) => coreData.containsKey(i.positionalArguments[0]),
        );
        when(
          () => coreStorage.get(any()),
        ).thenAnswer((Invocation i) => coreData[i.positionalArguments[0]]);
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          coreData[i.positionalArguments[0] as String] =
              Map<String, dynamic>.from(
                i.positionalArguments[1] as Map<String, dynamic>,
              );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          coreData.remove(i.positionalArguments[0] as String);
        });

        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              failLegacyLogin: true,
            );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain', '${prefix}keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            's-x': 'sx-sym',
            's-x-pub': 'sx-priv',
            's-y': 'sy-sym',
            's-y-pub': 'sy-priv',
            'keep-topic': 'keep-sym',
          }),
          '${prefix}keychain': jsonEncode(<String, dynamic>{
            'version': StoreVersions.VERSION_KEYCHAIN,
          }),
        };

        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: stickyStore,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore.attachedKeyChain = liveKeyChain;

        activeSessions['s-x'] = _buildSession(
          topic: 's-x',
          selfPublicKey: 's-x-pub',
        );
        activeSessions['s-y'] = _buildSession(
          topic: 's-y',
          selfPublicKey: 's-y-pub',
        );

        bool failExpirerDelete = true;
        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => crypto.keyChain).thenReturn(liveKeyChain);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
          await liveKeyChain.init();
        });
        when(
          () => walletKit.disconnectSession(
            topic: 's-x',
            reason: any(named: 'reason'),
          ),
        ).thenThrow(Exception('relay offline'));
        when(
          () => walletKit.disconnectSession(
            topic: 's-y',
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((_) async {
          activeSessions.remove('s-y');
        });
        when(() => sessionStore.delete('s-x')).thenAnswer((_) async {
          activeSessions.remove('s-x');
        });
        when(() => expirer.delete('s-x')).thenAnswer((_) async {
          if (failExpirerDelete) {
            throw Exception('expirer delete failed');
          }
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();
        await service.startupSecureStorageRecoveryInFlight;

        // 1. First disconnectSession('s-x'): remote fails, session record is
        //    deleted, tombstone succeeds, expirer.delete fails -> marker is
        //    owned ONLY by _pendingSessionCleanups.
        await expectLater(
          service.disconnectSession(topic: 's-x'),
          throwsA(isA<Exception>()),
        );
        expect(activeSessions.containsKey('s-x'), isFalse);
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isTrue,
        );
        darwinFake.failLegacyLogin = false;
        expect(await service.retrySecureStorage(), isFalse);

        // 2. Expirer recovers -> retrying residual disconnectSession('s-x')
        //    MUST succeed without self-interrupting, clear the marker, leave
        //    disconnectSession('s-y') unblocked, and let retrySecureStorage
        //    succeed!
        failExpirerDelete = false;
        await service.disconnectSession(topic: 's-x');
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );

        await service.disconnectSession(topic: 's-y');
        expect(activeSessions.containsKey('s-y'), isFalse);

        expect(await service.retrySecureStorage(), isTrue);
        expect(stickyStore.isUsingFallback, isFalse);
        final Map<String, dynamic> finalOsBucket =
            jsonDecode(
                  darwinFake
                      .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                      .macOsServiceName]!['${prefix}0.3//keychain']!,
                )
                as Map<String, dynamic>;
        expect(finalOsBucket.containsKey('s-x'), isFalse);
        expect(finalOsBucket.containsKey('s-x-pub'), isFalse);
        expect(finalOsBucket.containsKey('s-y'), isFalse);
        expect(finalOsBucket.containsKey('s-y-pub'), isFalse);
        expect(finalOsBucket['keep-topic'], equals('keep-sym'));
      },
    );

    test(
      'retrySecureStorage bounds preflight behind hung startup legacy read '
      'and succeeds once prompt completes',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _FailFlagSharedPrefsStore fallbackStorage =
            _FailFlagSharedPrefsStore();
        await fallbackStorage.init();
        final Completer<void> startupReadGate = Completer<void>();
        final Completer<void> startupReadBlocked = Completer<void>();
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              legacyReadGate: startupReadGate,
              onLegacyReadBlocked: startupReadBlocked,
            );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            'keep-topic': 'keep-sym',
          }),
        };

        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
          secureStorageIoTimeout: const Duration(milliseconds: 40),
          startupReadTimeout: const Duration(milliseconds: 40),
        );
        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();
        await startupReadBlocked.future.timeout(const Duration(seconds: 1));
        expect(stickyStore.isUsingFallback, isTrue);

        // A fallback write creates the manifest while startup's original
        // readAll() still holds the MacOsKeychainFallbackSecureStorage queue.
        await stickyStore.set('0.3//keychain', <String, dynamic>{
          'new-topic': 'new-sym',
        });

        // User-initiated Retry OS Keychain MUST return false promptly instead
        // of hanging indefinitely behind the unanswered startup Keychain read.
        expect(
          await service.retrySecureStorage().timeout(
            const Duration(seconds: 1),
          ),
          isFalse,
        );
        expect(service.isUsingInsecureFallbackStorage.value, isTrue);

        // Once the prompt completes and startup read finishes, retry succeeds!
        startupReadGate.complete();
        darwinFake.legacyReadGate = null;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(
          await service.retrySecureStorage().timeout(
            const Duration(seconds: 1),
          ),
          isTrue,
        );
        expect(stickyStore.isUsingFallback, isFalse);
        expect(service.isUsingInsecureFallbackStorage.value, isFalse);
      },
    );

    test(
      'user-initiated retrySecureStorage uses retryPreflightTimeout instead '
      'of the shorter secureStorageIoTimeout so interactive macOS Keychain '
      'password approval succeeds on the first click and abandoned prompts '
      'still time out',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _FailFlagSharedPrefsStore fallbackStorage =
            _FailFlagSharedPrefsStore();
        await fallbackStorage.init();
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              failLegacyLogin: true,
            );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            'keep-topic': 'keep-sym',
          }),
        };

        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
          secureStorageIoTimeout: const Duration(milliseconds: 40),
          retryPreflightTimeout: const Duration(milliseconds: 250),
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: stickyStore,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore.attachedKeyChain = liveKeyChain;
        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => crypto.keyChain).thenReturn(liveKeyChain);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
          await liveKeyChain.init();
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();
        await service.startupSecureStorageRecoveryInFlight;
        expect(stickyStore.isUsingFallback, isTrue);
        expect(service.isUsingInsecureFallbackStorage.value, isTrue);

        // 1. An abandoned interactive prompt still bounds at
        //    retryPreflightTimeout (250ms) and returns false cleanly.
        final Completer<void> abandonedGate = Completer<void>();
        final Completer<void> abandonedShown = Completer<void>();
        darwinFake
          ..failLegacyLogin = false
          ..legacyReadGate = abandonedGate
          ..onLegacyReadBlocked = abandonedShown;
        final Future<bool> abandonedRetry = service.retrySecureStorage();
        await abandonedShown.future.timeout(const Duration(seconds: 1));
        expect(
          await abandonedRetry.timeout(const Duration(seconds: 1)),
          isFalse,
        );
        expect(stickyStore.isUsingFallback, isTrue);
        expect(service.isUsingInsecureFallbackStorage.value, isTrue);
        abandonedGate.complete();
        darwinFake
          ..legacyReadGate = null
          ..onLegacyReadBlocked = null;
        await Future<void>.delayed(const Duration(milliseconds: 20));

        // 2. A prompt answered after secureStorageIoTimeout (40ms) — here
        //    ~90ms — but before retryPreflightTimeout (250ms) succeeds on the
        //    first click and clears the fallback banner automatically.
        final Completer<void> promptGate = Completer<void>();
        final Completer<void> promptShown = Completer<void>();
        darwinFake
          ..legacyReadGate = promptGate
          ..onLegacyReadBlocked = promptShown;

        final Future<bool> retryFuture = service.retrySecureStorage();
        await promptShown.future.timeout(const Duration(seconds: 1));
        await Future<void>.delayed(const Duration(milliseconds: 90));
        promptGate.complete();
        darwinFake
          ..legacyReadGate = null
          ..onLegacyReadBlocked = null;

        expect(
          await retryFuture.timeout(const Duration(seconds: 1)),
          isTrue,
        );
        expect(stickyStore.isUsingFallback, isFalse);
        expect(service.isUsingInsecureFallbackStorage.value, isFalse);
        expect(liveKeyChain.get('keep-topic'), equals('keep-sym'));
      },
    );

    test(
      'peer deletion arriving during marker clear stays owned and peer '
      'deletion during fallbackFlagKey retirement keeps warning until flushed',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final Map<String, Map<String, dynamic>> coreData =
            <String, Map<String, dynamic>>{};
        Completer<void>? deleteMarkerGate;
        Completer<void>? deleteMarkerEntered;
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) => coreData.containsKey(i.positionalArguments[0]),
        );
        when(
          () => coreStorage.get(any()),
        ).thenAnswer((Invocation i) => coreData[i.positionalArguments[0]]);
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          coreData[i.positionalArguments[0] as String] =
              Map<String, dynamic>.from(
                i.positionalArguments[1] as Map<String, dynamic>,
              );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          final String key = i.positionalArguments[0] as String;
          if (key == Web3WalletService.pendingResetStorageKey &&
              deleteMarkerGate != null &&
              !deleteMarkerGate.isCompleted) {
            if (deleteMarkerEntered != null &&
                !deleteMarkerEntered.isCompleted) {
              deleteMarkerEntered.complete();
            }
            await deleteMarkerGate.future;
          }
          coreData.remove(key);
        });

        final _FailFlagSharedPrefsStore fallbackStorage =
            _FailFlagSharedPrefsStore();
        await fallbackStorage.init();
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              failLegacyLogin: true,
            );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            's-a': 'sym-a',
            's-a-pub': 'priv-a',
            's-b': 'sym-b',
            's-b-pub': 'priv-b',
            's-c': 'sym-c',
            's-c-pub': 'priv-c',
            'keep-topic': 'keep-sym',
          }),
        };

        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
          secureStorageIoTimeout: const Duration(milliseconds: 50),
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: stickyStore,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore.attachedKeyChain = liveKeyChain;

        activeSessions['s-a'] = _buildSession(
          topic: 's-a',
          selfPublicKey: 's-a-pub',
        );
        activeSessions['s-b'] = _buildSession(
          topic: 's-b',
          selfPublicKey: 's-b-pub',
        );
        activeSessions['s-c'] = _buildSession(
          topic: 's-c',
          selfPublicKey: 's-c-pub',
        );
        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => crypto.keyChain).thenReturn(liveKeyChain);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
          await liveKeyChain.init();
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();
        await service.startupSecureStorageRecoveryInFlight;

        // 1. Fail tombstone write for peer deletion of s-a so s-a lands in
        //    both _pendingTransientSessionKeyDeletions and the marker.
        fallbackStorage.failFlagWrites = true;
        activeSessions.remove('s-a');
        onSessionsSync.broadcast(StoreSyncEvent());
        onSessionDelete.broadcast(SessionDelete('s-a'));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isTrue,
        );

        // 2. Allow s-a's tombstone to succeed during retrySecureStorage(), but
        //    pause while clearing s-a's marker so peer deletion for s-b arrives
        //    with a failing tombstone write mid-clear!
        fallbackStorage.failFlagWrites = false;
        deleteMarkerGate = Completer<void>();
        deleteMarkerEntered = Completer<void>();
        darwinFake.failLegacyLogin = false;

        final Future<bool> retryDuringClear = service.retrySecureStorage();
        await deleteMarkerEntered.future.timeout(const Duration(seconds: 1));

        fallbackStorage.failFlagWrites = true;
        activeSessions.remove('s-b');
        onSessionsSync.broadcast(StoreSyncEvent());
        onSessionDelete.broadcast(SessionDelete('s-b'));
        await Future<void>.delayed(const Duration(milliseconds: 20));

        deleteMarkerGate.complete();
        deleteMarkerGate = null;
        expect(await retryDuringClear, isFalse);
        await Future<void>.delayed(const Duration(milliseconds: 20));

        // s-b MUST remain owned and persisted (not wiped by s-a's clear).
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isTrue,
        );
        final List<dynamic> persistedAfterClear =
            coreData[Web3WalletService
                    .pendingResetStorageKey]!['pendingSessions']
                as List<dynamic>;
        expect(
          persistedAfterClear,
          contains(
            equals(<String, dynamic>{'topic': 's-b', 'publicKey': 's-b-pub'}),
          ),
        );

        // 3. Re-enable tombstone writes; pause while store.retrySecureStorage()
        //    retires fallbackFlagKey so peer deletion for s-c arrives DURING
        //    fallbackFlagKey removal, then fail OS writes so s-c's post-cutover
        //    direct delete fails!
        fallbackStorage.failFlagWrites = false;
        bool triggeredMidCutoverDelete = false;
        fallbackStorage.onBeforeDelete = (String key) async {
          if (key == StickyFallbackSecureStore.fallbackFlagKey &&
              !triggeredMidCutoverDelete) {
            triggeredMidCutoverDelete = true;
            // Make post-cutover OS keychain update fail for s-c!
            darwinFake.failLegacyLogin = true;
            activeSessions.remove('s-c');
            onSessionsSync.broadcast(StoreSyncEvent());
            onSessionDelete.broadcast(SessionDelete('s-c'));
          }
        };

        // Retry MUST return false and signal pending OS keychain key cleanup
        // (WITHOUT falsely claiming plaintext fallback storage is still active)
        // because s-c's post-cutover OS deletion is still unsettled!
        expect(await service.retrySecureStorage(), isFalse);
        expect(stickyStore.isUsingFallback, isFalse);
        expect(service.isUsingInsecureFallbackStorage.value, isFalse);
        expect(service.hasPendingKeychainKeyDeletion.value, isTrue);

        // 4. Once OS keychain writes recover, a follow-up retry flushes s-c
        //    directly against the OS keychain, clears the pending cleanup
        //    state, and prunes s-a, s-b, and s-c!
        darwinFake.failLegacyLogin = false;
        expect(await service.retrySecureStorage(), isTrue);
        expect(service.isUsingInsecureFallbackStorage.value, isFalse);
        expect(service.hasPendingKeychainKeyDeletion.value, isFalse);
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );

        final Map<String, dynamic> finalOsBucket =
            jsonDecode(
                  darwinFake
                      .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                      .macOsServiceName]!['${prefix}0.3//keychain']!,
                )
                as Map<String, dynamic>;
        expect(finalOsBucket.containsKey('s-a'), isFalse);
        expect(finalOsBucket.containsKey('s-a-pub'), isFalse);
        expect(finalOsBucket.containsKey('s-b'), isFalse);
        expect(finalOsBucket.containsKey('s-b-pub'), isFalse);
        expect(finalOsBucket.containsKey('s-c'), isFalse);
        expect(finalOsBucket.containsKey('s-c-pub'), isFalse);
        expect(finalOsBucket['keep-topic'], equals('keep-sym'));
      },
    );

    test(
      'surviving cascaded sessions are not tombstoned on pairing events or '
      'deactivation and failed deactivation rollback never tombstones live '
      'pairing on Retry',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final Map<String, Map<String, dynamic>> coreData =
            <String, Map<String, dynamic>>{};
        bool failMarkerDelete = false;
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) => coreData.containsKey(i.positionalArguments[0]),
        );
        when(
          () => coreStorage.get(any()),
        ).thenAnswer((Invocation i) => coreData[i.positionalArguments[0]]);
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          coreData[i.positionalArguments[0] as String] =
              Map<String, dynamic>.from(
                i.positionalArguments[1] as Map<String, dynamic>,
              );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          final String key = i.positionalArguments[0] as String;
          if (key == Web3WalletService.pendingResetStorageKey &&
              failMarkerDelete) {
            throw StateError('marker delete failed');
          }
          coreData.remove(key);
        });

        final _FailFlagSharedPrefsStore fallbackStorage =
            _FailFlagSharedPrefsStore();
        await fallbackStorage.init();
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              failLegacyLogin: true,
            );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            'p-live': 'sym-p-live',
            's-live': 'sym-s-live',
            's-live-pub': 'priv-s-live',
            'p-cascade': 'sym-p-cascade',
            's-gone': 'sym-s-gone',
            's-gone-pub': 'priv-s-gone',
            's-survive': 'sym-s-survive',
            's-survive-pub': 'priv-s-survive',
            'p-peer-surv': 'sym-p-peer-surv',
            's-peer-surv': 'sym-s-peer-surv',
            's-peer-surv-pub': 'priv-s-peer-surv',
            'keep-topic': 'keep-sym',
          }),
        };

        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
          secureStorageIoTimeout: const Duration(milliseconds: 50),
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: stickyStore,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore.attachedKeyChain = liveKeyChain;

        final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final List<PairingInfo> livePairings = <PairingInfo>[
          PairingInfo(
            topic: 'p-live',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: true,
          ),
          PairingInfo(
            topic: 'p-cascade',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: true,
          ),
        ];
        when(() => pairingStore.getAll()).thenAnswer((_) => livePairings);
        when(() => pairingStore.has(any())).thenAnswer(
          (Invocation i) => livePairings.any(
            (PairingInfo p) => p.topic == i.positionalArguments[0],
          ),
        );
        when(() => pairingStore.delete(any())).thenAnswer((Invocation i) async {
          livePairings.removeWhere(
            (PairingInfo p) => p.topic == i.positionalArguments[0],
          );
        });
        when(() => pairing.disconnect(topic: 'p-live')).thenThrow(
          const ReownCoreError(code: 1, message: 'failed before deleting'),
        );
        when(() => pairing.disconnect(topic: 'p-cascade')).thenAnswer((
          _,
        ) async {
          livePairings.removeWhere((PairingInfo p) => p.topic == 'p-cascade');
          // Simulate sequential cascade deleting s-gone, then throwing before
          // deleting s-survive (so s-survive remains in activeSessions!).
          activeSessions.remove('s-gone');
        });
        when(
          () => walletKit.disconnectSession(
            topic: any(named: 'topic'),
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((Invocation i) async {
          activeSessions.remove(i.namedArguments[#topic] as String);
        });

        activeSessions['s-live'] = _buildSession(
          topic: 's-live',
          pairingTopic: 'p-live',
          selfPublicKey: 's-live-pub',
        );
        activeSessions['s-gone'] = _buildSession(
          topic: 's-gone',
          pairingTopic: 'p-cascade',
          selfPublicKey: 's-gone-pub',
        );
        activeSessions['s-survive'] = _buildSession(
          topic: 's-survive',
          pairingTopic: 'p-cascade',
          selfPublicKey: 's-survive-pub',
        );
        activeSessions['s-peer-surv'] = _buildSession(
          topic: 's-peer-surv',
          pairingTopic: 'p-peer-surv',
          selfPublicKey: 's-peer-surv-pub',
        );

        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => crypto.keyChain).thenReturn(liveKeyChain);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
          await liveKeyChain.init();
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();
        await service.startupSecureStorageRecoveryInFlight;

        // 1. Finding #6: deactivatePairing('p-live') fails BEFORE deleting
        //    p-live AND marker removal fails too -> Retry MUST clear the
        //    rollback-only marker WITHOUT tombstoning p-live or s-live!
        failMarkerDelete = true;
        await expectLater(
          service.deactivatePairing(topic: 'p-live'),
          throwsA(isA<ReownCoreError>()),
        );
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isTrue,
        );

        // 2. Finding #5 (peer pairing event): onPairingDelete for p-peer-surv
        //    while s-peer-surv is STILL in activeSessions must tombstone only
        //    p-peer-surv and preserve s-peer-surv's keys!
        onPairingDelete.broadcast(PairingEvent(topic: 'p-peer-surv'));
        await Future<void>.delayed(const Duration(milliseconds: 20));

        // 3. Finding #5 (deactivatePairing partial cascade): p-cascade deletes
        //    p-cascade and s-gone, leaving s-survive alive -> s-survive MUST
        //    stay pending in pendingResetStorageKey (blocking recovery!) and
        //    NOT be tombstoned while live!
        failMarkerDelete = false;
        await service.deactivatePairing(topic: 'p-cascade');
        expect(activeSessions.containsKey('s-survive'), isTrue);
        final Map<String, dynamic> markerAfterCascade =
            coreData[Web3WalletService.pendingResetStorageKey]!;
        expect(
          (markerAfterCascade['pendingSessions'] as List<dynamic>).map(
            (dynamic e) => (e as Map<dynamic, dynamic>)['topic'],
          ),
          contains('s-survive'),
        );
        darwinFake.failLegacyLogin = false;
        expect(await service.retrySecureStorage(), isFalse);
        expect(stickyStore.isUsingFallback, isTrue);

        // Once s-survive is actually deleted via disconnectSession, Retry
        // clears both s-survive AND p-live/s-live's rollback-only marker,
        // restores OS Keychain, and preserves live p-live, s-live, and
        // s-peer-surv intact!
        await service.disconnectSession(topic: 's-survive');
        expect(await service.retrySecureStorage(), isTrue);
        expect(stickyStore.isUsingFallback, isFalse);

        final Map<String, dynamic> finalOsBucket =
            jsonDecode(
                  darwinFake
                      .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                      .macOsServiceName]!['${prefix}0.3//keychain']!,
                )
                as Map<String, dynamic>;
        // Live pairing & surviving sessions MUST NOT have been tombstoned!
        expect(finalOsBucket['p-live'], equals('sym-p-live'));
        expect(finalOsBucket['s-live'], equals('sym-s-live'));
        expect(finalOsBucket['s-live-pub'], equals('priv-s-live'));
        expect(finalOsBucket['s-peer-surv'], equals('sym-s-peer-surv'));
        expect(finalOsBucket['s-peer-surv-pub'], equals('priv-s-peer-surv'));
        // Confirmed-deleted pairing & sessions MUST be pruned!
        expect(finalOsBucket.containsKey('p-cascade'), isFalse);
        expect(finalOsBucket.containsKey('s-gone'), isFalse);
        expect(finalOsBucket.containsKey('s-gone-pub'), isFalse);
        expect(finalOsBucket.containsKey('s-survive'), isFalse);
        expect(finalOsBucket.containsKey('s-survive-pub'), isFalse);
        expect(finalOsBucket.containsKey('p-peer-surv'), isFalse);
        expect(finalOsBucket['keep-topic'], equals('keep-sym'));
      },
    );

    test(
      'bulk disconnects only sweep pre-committed marker targets and repeat '
      'disconnectSession preserves saved publicKey',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final Map<String, Map<String, dynamic>> coreData =
            <String, Map<String, dynamic>>{};
        Completer<void>? markerPersistGate;
        Completer<void>? markerPersistEntered;
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) => coreData.containsKey(i.positionalArguments[0]),
        );
        when(
          () => coreStorage.get(any()),
        ).thenAnswer((Invocation i) => coreData[i.positionalArguments[0]]);
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          final String key = i.positionalArguments[0] as String;
          if (key == Web3WalletService.pendingResetStorageKey &&
              markerPersistGate != null &&
              !markerPersistGate.isCompleted) {
            if (markerPersistEntered != null &&
                !markerPersistEntered.isCompleted) {
              markerPersistEntered.complete();
            }
            await markerPersistGate.future;
          }
          coreData[key] = Map<String, dynamic>.from(
            i.positionalArguments[1] as Map<String, dynamic>,
          );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          coreData.remove(i.positionalArguments[0] as String);
        });

        final _FailFlagSharedPrefsStore fallbackStorage =
            _FailFlagSharedPrefsStore();
        await fallbackStorage.init();
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              failLegacyLogin: true,
            );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            's-initial': 'sym-s-initial',
            's-initial-pub': 'priv-s-initial',
            's-late': 'sym-s-late',
            's-late-pub': 'priv-s-late',
            'p-initial': 'sym-p-initial',
            'p-late': 'sym-p-late',
            's-repeat': 'sym-s-repeat',
            's-repeat-pub': 'priv-s-repeat',
            'keep-topic': 'keep-sym',
          }),
        };

        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
          secureStorageIoTimeout: const Duration(milliseconds: 50),
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: stickyStore,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore.attachedKeyChain = liveKeyChain;

        final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final List<PairingInfo> livePairings = <PairingInfo>[
          PairingInfo(
            topic: 'p-initial',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: true,
          ),
        ];
        when(() => pairingStore.getAll()).thenAnswer((_) => livePairings);
        when(() => pairingStore.delete(any())).thenAnswer((Invocation i) async {
          livePairings.removeWhere(
            (PairingInfo p) => p.topic == i.positionalArguments[0],
          );
        });
        when(
          () => pairing.disconnect(topic: any(named: 'topic')),
        ).thenAnswer((Invocation i) async {
          livePairings.removeWhere(
            (PairingInfo p) => p.topic == i.namedArguments[#topic],
          );
        });
        when(() => sessionStore.delete(any())).thenAnswer((Invocation i) async {
          activeSessions.remove(i.positionalArguments[0] as String);
        });
        when(
          () => walletKit.disconnectSession(
            topic: any(named: 'topic'),
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((Invocation i) async {
          final String topic = i.namedArguments[#topic] as String;
          if (!activeSessions.containsKey(topic)) {
            throw StateError('session already deleted');
          }
          activeSessions.remove(topic);
        });

        activeSessions['s-initial'] = _buildSession(
          topic: 's-initial',
          selfPublicKey: 's-initial-pub',
        );

        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => crypto.keyChain).thenReturn(liveKeyChain);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
          await liveKeyChain.init();
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();
        await service.startupSecureStorageRecoveryInFlight;

        // 1. Finding #7 (disconnectSessions): while pre-persist marker write
        //    is pending, s-late arrives -> disconnectSessions MUST only sweep
        //    committed s-initial, leaving s-late untouched!
        markerPersistGate = Completer<void>();
        markerPersistEntered = Completer<void>();
        final Future<void> bulkSessionsFuture = service.disconnectSessions();
        await markerPersistEntered.future.timeout(const Duration(seconds: 1));
        activeSessions['s-late'] = _buildSession(
          topic: 's-late',
          selfPublicKey: 's-late-pub',
        );
        markerPersistGate.complete();
        markerPersistGate = null;
        await bulkSessionsFuture;
        expect(activeSessions.containsKey('s-initial'), isFalse);
        expect(activeSessions.containsKey('s-late'), isTrue);

        // 2. Finding #7 (disconnectAllPairings): while pre-persist marker write
        //    is pending, p-late arrives -> disconnectAllPairings MUST only
        //    sweep committed p-initial, leaving p-late untouched!
        markerPersistGate = Completer<void>();
        markerPersistEntered = Completer<void>();
        final Future<void> bulkPairingsFuture = service.disconnectAllPairings();
        await markerPersistEntered.future.timeout(const Duration(seconds: 1));
        livePairings.add(
          PairingInfo(
            topic: 'p-late',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: true,
          ),
        );
        markerPersistGate.complete();
        markerPersistGate = null;
        await bulkPairingsFuture;
        expect(
          livePairings.any((PairingInfo p) => p.topic == 'p-initial'),
          isFalse,
        );
        expect(
          livePairings.any((PairingInfo p) => p.topic == 'p-late'),
          isTrue,
        );

        // 3. Finding #8: disconnectSession('s-repeat') deletes the session
        //    record while its tombstone write fails -> repeating
        //    disconnectSession('s-repeat') MUST preserve 's-repeat-pub' (not
        //    overwrite it with '') and prune BOTH 's-repeat' and 's-repeat-pub'
        //    on recovery!
        activeSessions['s-repeat'] = _buildSession(
          topic: 's-repeat',
          selfPublicKey: 's-repeat-pub',
        );
        fallbackStorage.failFlagWrites = true;
        await expectLater(
          service.disconnectSession(topic: 's-repeat'),
          throwsA(isA<StateError>()),
        );
        expect(activeSessions.containsKey('s-repeat'), isFalse);

        // Repeat disconnectSession('s-repeat') once fallbackFlagKey writes
        // recover (live session record is already gone, publicKey is saved only
        // in _pendingTransientSessionKeyDeletions and the marker).
        fallbackStorage.failFlagWrites = false;
        await service.disconnectSession(topic: 's-repeat');
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );

        darwinFake.failLegacyLogin = false;
        expect(await service.retrySecureStorage(), isTrue);
        expect(stickyStore.isUsingFallback, isFalse);

        final Map<String, dynamic> finalOsBucket =
            jsonDecode(
                  darwinFake
                      .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                      .macOsServiceName]!['${prefix}0.3//keychain']!,
                )
                as Map<String, dynamic>;
        expect(finalOsBucket.containsKey('s-initial'), isFalse);
        expect(finalOsBucket.containsKey('s-initial-pub'), isFalse);
        expect(finalOsBucket.containsKey('p-initial'), isFalse);
        expect(finalOsBucket['s-late'], equals('sym-s-late'));
        expect(finalOsBucket['s-late-pub'], equals('priv-s-late'));
        expect(finalOsBucket['p-late'], equals('sym-p-late'));
        expect(finalOsBucket.containsKey('s-repeat'), isFalse);
        expect(finalOsBucket.containsKey('s-repeat-pub'), isFalse);
        expect(finalOsBucket['keep-topic'], equals('keep-sym'));
      },
    );

    test(
      'async pairing cascade onSessionDelete during disconnectAllPairings, '
      'transient tombstone failure on delayed cascade after deactivatePairing, '
      'and store-query failure fail-closed',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final Map<String, Map<String, dynamic>> coreData =
            <String, Map<String, dynamic>>{};
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) => coreData.containsKey(i.positionalArguments[0]),
        );
        when(
          () => coreStorage.get(any()),
        ).thenAnswer((Invocation i) => coreData[i.positionalArguments[0]]);
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          coreData[i.positionalArguments[0] as String] =
              Map<String, dynamic>.from(
                i.positionalArguments[1] as Map<String, dynamic>,
              );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          coreData.remove(i.positionalArguments[0] as String);
        });

        final _FailFlagSharedPrefsStore fallbackStorage =
            _FailFlagSharedPrefsStore();
        await fallbackStorage.init();
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              failLegacyLogin: true,
            );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            'p1': 'sym-p1',
            'p2': 'sym-p2',
            's1': 'sym-s1',
            's1-pub': 'priv-s1',
            'p-late': 'sym-p-late',
            's-late-ok': 'sym-s-late-ok',
            's-late-ok-pub': 'priv-s-late-ok',
            'p-late-fail': 'sym-p-late-fail',
            's-late-fail': 'sym-s-late-fail',
            's-late-fail-pub': 'priv-s-late-fail',
            'p-query-err': 'sym-p-query-err',
            's-query-err': 'sym-s-query-err',
            's-query-err-pub': 'priv-s-query-err',
            'keep-topic': 'keep-sym',
          }),
        };

        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
          secureStorageIoTimeout: const Duration(milliseconds: 50),
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: stickyStore,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore.attachedKeyChain = liveKeyChain;

        final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final List<PairingInfo> livePairings = <PairingInfo>[
          PairingInfo(
            topic: 'p1',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: true,
          ),
          PairingInfo(
            topic: 'p2',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: true,
          ),
        ];
        int failSessionQueryRemaining = 0;
        when(() => sessionStore.getAll()).thenAnswer((_) {
          if (failSessionQueryRemaining > 0) {
            failSessionQueryRemaining--;
            throw StateError('sessions store query failed');
          }
          return activeSessions.values.toList();
        });
        when(() => pairingStore.getAll()).thenAnswer((_) => livePairings);
        when(() => pairingStore.has(any())).thenAnswer(
          (Invocation i) => livePairings.any(
            (PairingInfo p) => p.topic == i.positionalArguments[0],
          ),
        );
        when(() => pairingStore.delete(any())).thenAnswer((Invocation i) async {
          livePairings.removeWhere(
            (PairingInfo p) => p.topic == i.positionalArguments[0],
          );
        });
        when(
          () => pairing.disconnect(topic: any(named: 'topic')),
        ).thenAnswer((Invocation i) async {
          final String topic = i.namedArguments[#topic] as String;
          livePairings.removeWhere((PairingInfo p) => p.topic == topic);
          if (topic == 'p2') {
            // Real Reown Sign ordering: p1's async cascade finishes and fires
            // onSessionDelete('s1') WHILE p2 is disconnecting!
            activeSessions.remove('s1');
            onSessionsSync.broadcast(StoreSyncEvent());
            onSessionDelete.broadcast(SessionDelete('s1'));
          }
        });

        activeSessions['s1'] = _buildSession(
          topic: 's1',
          pairingTopic: 'p1',
          selfPublicKey: 's1-pub',
        );

        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => crypto.keyChain).thenReturn(liveKeyChain);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
          await liveKeyChain.init();
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();
        await service.startupSecureStorageRecoveryInFlight;

        // 1. disconnectAllPairings with async cascade onSessionDelete('s1')
        //    arriving during p2: marker MUST clear cleanly (not wedge Retry)!
        await service.disconnectAllPairings();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );

        // 2. deactivatePairing('p-late') where s-late-ok is still live at
        //    return, then delayed onSessionDelete('s-late-ok') fires cleanly ->
        //    late event reconciles and clears the marker automatically!
        livePairings.add(
          PairingInfo(
            topic: 'p-late',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: true,
          ),
        );
        activeSessions['s-late-ok'] = _buildSession(
          topic: 's-late-ok',
          pairingTopic: 'p-late',
          selfPublicKey: 's-late-ok-pub',
        );
        await service.deactivatePairing(topic: 'p-late');
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isTrue,
        );
        activeSessions.remove('s-late-ok');
        onSessionsSync.broadcast(StoreSyncEvent());
        onSessionDelete.broadcast(SessionDelete('s-late-ok'));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );

        // 3. deactivatePairing('p-late-fail') where delayed
        //    onSessionDelete('s-late-fail') hits a transient tombstone write
        //    failure -> marker MUST remain tombstone-only so Retry flushes it
        //    cleanly once fallbackFlagKey writes recover!
        livePairings.add(
          PairingInfo(
            topic: 'p-late-fail',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: true,
          ),
        );
        activeSessions['s-late-fail'] = _buildSession(
          topic: 's-late-fail',
          pairingTopic: 'p-late-fail',
          selfPublicKey: 's-late-fail-pub',
        );
        await service.deactivatePairing(topic: 'p-late-fail');
        fallbackStorage.failFlagWrites = true;
        activeSessions.remove('s-late-fail');
        onSessionsSync.broadcast(StoreSyncEvent());
        onSessionDelete.broadcast(SessionDelete('s-late-fail'));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isTrue,
        );
        fallbackStorage.failFlagWrites = false;

        // 4. Store query exception on peer onPairingDelete MUST fail closed
        //    (do NOT tombstone s-query-err while sessions.getAll() throws!).
        activeSessions['s-query-err'] = _buildSession(
          topic: 's-query-err',
          pairingTopic: 'p-query-err',
          selfPublicKey: 's-query-err-pub',
        );
        onSessionsSync.broadcast(StoreSyncEvent());
        // Fail both _collectLiveSessionsForPairing and _sessionMayStillExist
        // queries, then allow _reloadStores() to succeed.
        failSessionQueryRemaining = 2;
        onPairingDelete.broadcast(PairingEvent(topic: 'p-query-err'));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(failSessionQueryRemaining, equals(0));

        // Retry OS Keychain MUST flush s-late-fail (not wedged!), clear the
        // marker, cut over cleanly, prune s1/s-late-ok/s-late-fail, and
        // preserve s-query-err intact!
        darwinFake.failLegacyLogin = false;
        expect(await service.retrySecureStorage(), isTrue);
        expect(stickyStore.isUsingFallback, isFalse);
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );

        final Map<String, dynamic> finalOsBucket =
            jsonDecode(
                  darwinFake
                      .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                      .macOsServiceName]!['${prefix}0.3//keychain']!,
                )
                as Map<String, dynamic>;
        expect(finalOsBucket.containsKey('p1'), isFalse);
        expect(finalOsBucket.containsKey('p2'), isFalse);
        expect(finalOsBucket.containsKey('s1'), isFalse);
        expect(finalOsBucket.containsKey('s1-pub'), isFalse);
        expect(finalOsBucket.containsKey('p-late'), isFalse);
        expect(finalOsBucket.containsKey('s-late-ok'), isFalse);
        expect(finalOsBucket.containsKey('s-late-ok-pub'), isFalse);
        expect(finalOsBucket.containsKey('p-late-fail'), isFalse);
        expect(finalOsBucket.containsKey('s-late-fail'), isFalse);
        expect(finalOsBucket.containsKey('s-late-fail-pub'), isFalse);
        expect(finalOsBucket.containsKey('p-query-err'), isFalse);
        expect(finalOsBucket['s-query-err'], equals('sym-s-query-err'));
        expect(finalOsBucket['s-query-err-pub'], equals('priv-s-query-err'));
        expect(finalOsBucket['keep-topic'], equals('keep-sym'));
      },
    );

    test(
      'overlapping disconnect staging preserves session target after first '
      'marker write fails, and unconfirmed deactivation markers preserve live '
      'pairings across restart while still purging deleted pairings and full '
      'resets',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final Map<String, Map<String, dynamic>> coreData =
            <String, Map<String, dynamic>>{};
        Completer<void>? firstStageGate;
        Completer<void>? firstStageEntered;
        bool failFirstStageWrite = false;
        bool failMarkerDelete = false;
        int stageWriteCount = 0;
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) => coreData.containsKey(i.positionalArguments[0]),
        );
        when(
          () => coreStorage.get(any()),
        ).thenAnswer((Invocation i) => coreData[i.positionalArguments[0]]);
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          final String key = i.positionalArguments[0] as String;
          if (key == Web3WalletService.pendingResetStorageKey &&
              firstStageGate != null &&
              !firstStageGate.isCompleted) {
            stageWriteCount++;
            if (stageWriteCount == 1) {
              if (firstStageEntered != null &&
                  !firstStageEntered.isCompleted) {
                firstStageEntered.complete();
              }
              await firstStageGate.future;
              if (failFirstStageWrite) {
                failFirstStageWrite = false;
                throw StateError('first staged marker write failed');
              }
            }
          }
          coreData[key] = Map<String, dynamic>.from(
            i.positionalArguments[1] as Map<String, dynamic>,
          );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          final String key = i.positionalArguments[0] as String;
          if (key == Web3WalletService.pendingResetStorageKey &&
              failMarkerDelete) {
            throw StateError('marker delete failed');
          }
          coreData.remove(key);
        });

        final _FailFlagSharedPrefsStore fallbackStorage =
            _FailFlagSharedPrefsStore();
        await fallbackStorage.init();
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              failLegacyLogin: true,
            );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            's-overlap': 'sym-s-overlap',
            's-overlap-pub': 'priv-s-overlap',
            'p-live': 'sym-p-live',
            's-live': 'sym-s-live',
            's-live-pub': 'priv-s-live',
            'p-crashed': 'sym-p-crashed',
            's-crashed': 'sym-s-crashed',
            's-crashed-pub': 'priv-s-crashed',
            'keep-topic': 'keep-sym',
          }),
        };

        final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final List<PairingInfo> livePairings = <PairingInfo>[
          PairingInfo(
            topic: 'p-live',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: true,
          ),
        ];
        when(() => pairingStore.getAll()).thenAnswer((_) => livePairings);
        when(() => pairingStore.has(any())).thenAnswer(
          (Invocation i) => livePairings.any(
            (PairingInfo p) => p.topic == i.positionalArguments[0],
          ),
        );
        when(() => pairingStore.delete(any())).thenAnswer((Invocation i) async {
          livePairings.removeWhere(
            (PairingInfo p) => p.topic == i.positionalArguments[0],
          );
        });
        when(() => sessionStore.delete(any())).thenAnswer((Invocation i) async {
          activeSessions.remove(i.positionalArguments[0] as String);
        });

        Map<String, dynamic>? markerBeforeSecondDisconnect;
        when(
          () => walletKit.disconnectSession(
            topic: any(named: 'topic'),
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((Invocation i) async {
          final String topic = i.namedArguments[#topic] as String;
          if (topic == 's-overlap') {
            markerBeforeSecondDisconnect = coreData[
                Web3WalletService.pendingResetStorageKey] ==
                    null
                ? null
                : Map<String, dynamic>.from(
                    coreData[Web3WalletService.pendingResetStorageKey]!,
                  );
          }
          activeSessions.remove(topic);
        });
        when(() => pairing.disconnect(topic: 'p-live')).thenThrow(
          const ReownCoreError(code: 1, message: 'failed before deleting'),
        );

        activeSessions['s-overlap'] = _buildSession(
          topic: 's-overlap',
          selfPublicKey: 's-overlap-pub',
        );

        StickyFallbackSecureStore buildStickyStore() {
          final StickyFallbackSecureStore store = StickyFallbackSecureStore(
            fallbackStorage: fallbackStorage,
            secureStorage: MacOsKeychainFallbackSecureStorage(
              delegate: darwinFake,
              isMacOsOverride: true,
            ),
            secureStorageIoTimeout: const Duration(milliseconds: 50),
          );
          final GenericStore<String> liveKeyChain = GenericStore<String>(
            storage: store,
            context: StoreVersions.CONTEXT_KEYCHAIN,
            version: StoreVersions.VERSION_KEYCHAIN,
            fromJson: (dynamic value) => value as String,
          );
          store.attachedKeyChain = liveKeyChain;
          when(() => core.secureStorage).thenReturn(store);
          when(() => crypto.keyChain).thenReturn(liveKeyChain);
          when(() => walletKit.init()).thenAnswer((_) async {
            await store.init();
            await liveKeyChain.init();
          });
          return store;
        }

        buildStickyStore();
        final Web3WalletService service1 = buildService();
        addTearDown(service1.onDispose);
        service1.create();
        await service1.init();
        await service1.startupSecureStorageRecoveryInFlight;

        // 1. Finding #3: hold first disconnect's marker write, start a second
        //    overlapping disconnect for the same session 's-overlap', fail the
        //    first write -> second disconnect's committed marker MUST still
        //    contain 's-overlap' before SDK disconnect runs!
        firstStageGate = Completer<void>();
        firstStageEntered = Completer<void>();
        failFirstStageWrite = true;
        final Future<void> firstDisconnect = service1.disconnectSession(
          topic: 's-overlap',
        );
        await firstStageEntered.future.timeout(const Duration(seconds: 1));
        final Future<void> secondDisconnect = service1.disconnectSessions();
        firstStageGate.complete();
        firstStageGate = null;

        await expectLater(firstDisconnect, throwsA(isA<StateError>()));
        await secondDisconnect;
        expect(markerBeforeSecondDisconnect, isNotNull);
        expect(
          markerBeforeSecondDisconnect!['pendingSessions'] as List<dynamic>,
          contains(
            equals(<String, dynamic>{
              'topic': 's-overlap',
              'publicKey': 's-overlap-pub',
            }),
          ),
        );

        // 2. Finding #5: deactivatePairing('p-live') fails BEFORE deleting
        //    p-live AND marker removal ALSO fails -> restart into a fresh
        //    Web3WalletService instance!
        activeSessions['s-live'] = _buildSession(
          topic: 's-live',
          pairingTopic: 'p-live',
          selfPublicKey: 's-live-pub',
        );
        failMarkerDelete = true;
        await expectLater(
          service1.deactivatePairing(topic: 'p-live'),
          throwsA(isA<ReownCoreError>()),
        );
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isTrue,
        );
        service1.onDispose();

        // Add a second unconfirmed deactivation entry for a pairing that WAS
        // already deleted before the crash ('p-crashed' + 's-crashed' absent
        // from live stores), alongside live 'p-live' + 's-live'!
        final List<dynamic> persistedUnconfirmed = List<dynamic>.from(
          coreData[Web3WalletService
                  .pendingResetStorageKey]!['unconfirmedDeactivations']
              as List<dynamic>,
        )..add(<String, dynamic>{
            'pairing': 'p-crashed',
            'sessions': <Map<String, String>>[
              <String, String>{
                'topic': 's-crashed',
                'publicKey': 's-crashed-pub',
              },
            ],
          });
        coreData[Web3WalletService
                .pendingResetStorageKey]!['unconfirmedDeactivations'] =
            persistedUnconfirmed;

        // Cold restart: fresh service sees 'p-live' still live -> MUST NOT
        // purge p-live or s-live; sees 'p-crashed' absent -> MUST purge
        // p-crashed + s-crashed + s-crashed-pub!
        failMarkerDelete = false;
        final StickyFallbackSecureStore stickyStore2 = buildStickyStore();
        final Web3WalletService service2 = buildService();
        addTearDown(service2.onDispose);
        service2.create();
        await service2.init();
        await service2.startupSecureStorageRecoveryInFlight;

        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );
        expect(
          livePairings.any((PairingInfo p) => p.topic == 'p-live'),
          isTrue,
        );
        expect(activeSessions.containsKey('s-live'), isTrue);

        darwinFake.failLegacyLogin = false;
        expect(await service2.retrySecureStorage(), isTrue);
        expect(stickyStore2.isUsingFallback, isFalse);

        final Map<String, dynamic> finalOsBucket =
            jsonDecode(
                  darwinFake
                      .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                      .macOsServiceName]!['${prefix}0.3//keychain']!,
                )
                as Map<String, dynamic>;
        // Live p-live & s-live survived the restart untouched!
        expect(finalOsBucket['p-live'], equals('sym-p-live'));
        expect(finalOsBucket['s-live'], equals('sym-s-live'));
        expect(finalOsBucket['s-live-pub'], equals('priv-s-live'));
        // Crashed/deleted p-crashed & s-crashed and s-overlap were pruned!
        expect(finalOsBucket.containsKey('s-overlap'), isFalse);
        expect(finalOsBucket.containsKey('s-overlap-pub'), isFalse);
        expect(finalOsBucket.containsKey('p-crashed'), isFalse);
        expect(finalOsBucket.containsKey('s-crashed'), isFalse);
        expect(finalOsBucket.containsKey('s-crashed-pub'), isFalse);
        expect(finalOsBucket['keep-topic'], equals('keep-sym'));

        // 3. Explicit full reset (disconnectEverything) STILL sweeps
        //    unconfirmedDeactivations even for non-live OS-only targets that
        //    are already absent from live stores!
        darwinFake.failLegacyLogin = true;
        final StickyFallbackSecureStore stickyStore3 = buildStickyStore();
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName]!['${prefix}0.3//keychain'] = jsonEncode(
          <String, dynamic>{
            'p-unconf-only': 'sym-p-unconf-only',
            's-unconf-only': 'sym-s-unconf-only',
            's-unconf-only-pub': 'priv-s-unconf-only',
            'keep-topic': 'keep-sym',
          },
        );
        final Web3WalletService service3 = buildService();
        addTearDown(service3.onDispose);
        service3.create();
        await service3.init();
        await service3.startupSecureStorageRecoveryInFlight;
        coreData[Web3WalletService.pendingResetStorageKey] = <String, dynamic>{
          'pending': true,
          'fullReset': false,
          'unconfirmedDeactivations': <Map<String, dynamic>>[
            <String, dynamic>{
              'pairing': 'p-unconf-only',
              'sessions': <Map<String, String>>[
                <String, String>{
                  'topic': 's-unconf-only',
                  'publicKey': 's-unconf-only-pub',
                },
              ],
            },
          ],
        };
        await service3.disconnectEverything();
        expect(livePairings, isEmpty);
        expect(activeSessions, isEmpty);
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );
        darwinFake.failLegacyLogin = false;
        expect(await service3.retrySecureStorage(), isTrue);
        expect(stickyStore3.isUsingFallback, isFalse);
        final Map<String, dynamic> postFullResetOsBucket =
            jsonDecode(
                  darwinFake
                      .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                      .macOsServiceName]!['${prefix}0.3//keychain']!,
                )
                as Map<String, dynamic>;
        expect(postFullResetOsBucket.containsKey('p-unconf-only'), isFalse);
        expect(postFullResetOsBucket.containsKey('s-unconf-only'), isFalse);
        expect(postFullResetOsBucket.containsKey('s-unconf-only-pub'), isFalse);
        expect(postFullResetOsBucket['keep-topic'], equals('keep-sym'));
      },
    );

    test(
      'confirming cascaded session during active unconfirmed deactivation, '
      'retrying deactivatePairing after failed marker clear while writes fail, '
      'and unreadable pairing store on error all preserve invariants',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final Map<String, Map<String, dynamic>> coreData =
            <String, Map<String, dynamic>>{};
        bool failMarkerWrite = false;
        bool failMarkerDelete = false;
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) => coreData.containsKey(i.positionalArguments[0]),
        );
        when(
          () => coreStorage.get(any()),
        ).thenAnswer((Invocation i) => coreData[i.positionalArguments[0]]);
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          final String key = i.positionalArguments[0] as String;
          if (key == Web3WalletService.pendingResetStorageKey &&
              failMarkerWrite) {
            throw StateError('marker write failed');
          }
          coreData[key] = Map<String, dynamic>.from(
            i.positionalArguments[1] as Map<String, dynamic>,
          );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          final String key = i.positionalArguments[0] as String;
          if (key == Web3WalletService.pendingResetStorageKey &&
              failMarkerDelete) {
            throw StateError('marker delete failed');
          }
          coreData.remove(key);
        });

        final _FailFlagSharedPrefsStore fallbackStorage =
            _FailFlagSharedPrefsStore();
        await fallbackStorage.init();
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              failLegacyLogin: true,
            );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            'p-conc': 'sym-p-conc',
            's-conc': 'sym-s-conc',
            's-conc-pub': 'priv-s-conc',
            'p-retry-rb': 'sym-p-retry-rb',
            's-retry-rb': 'sym-s-retry-rb',
            's-retry-rb-pub': 'priv-s-retry-rb',
            'p-unread': 'sym-p-unread',
            's-unread': 'sym-s-unread',
            's-unread-pub': 'priv-s-unread',
            'keep-topic': 'keep-sym',
          }),
        };

        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
          secureStorageIoTimeout: const Duration(milliseconds: 50),
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: stickyStore,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore.attachedKeyChain = liveKeyChain;

        final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final List<PairingInfo> livePairings = <PairingInfo>[
          PairingInfo(
            topic: 'p-conc',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: true,
          ),
          PairingInfo(
            topic: 'p-retry-rb',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: true,
          ),
          PairingInfo(
            topic: 'p-unread',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: true,
          ),
        ];
        bool failPairingQueries = false;
        when(() => pairingStore.getAll()).thenAnswer((_) {
          if (failPairingQueries) {
            throw StateError('pairings.getAll unreadable');
          }
          return livePairings;
        });
        when(() => pairingStore.has(any())).thenAnswer((Invocation i) {
          if (failPairingQueries) {
            throw StateError('pairings.has unreadable');
          }
          return livePairings.any(
            (PairingInfo p) => p.topic == i.positionalArguments[0],
          );
        });
        when(() => pairingStore.delete(any())).thenAnswer((Invocation i) async {
          livePairings.removeWhere(
            (PairingInfo p) => p.topic == i.positionalArguments[0],
          );
        });
        when(() => sessionStore.delete(any())).thenAnswer((Invocation i) async {
          activeSessions.remove(i.positionalArguments[0] as String);
        });

        final Completer<void> pConcGate = Completer<void>();
        final Completer<void> pConcEntered = Completer<void>();
        when(() => pairing.disconnect(topic: 'p-conc')).thenAnswer((_) async {
          pConcEntered.complete();
          await pConcGate.future;
          livePairings.removeWhere((PairingInfo p) => p.topic == 'p-conc');
        });
        when(() => pairing.disconnect(topic: 'p-retry-rb')).thenThrow(
          const ReownCoreError(code: 1, message: 'failed before deleting'),
        );
        when(() => pairing.disconnect(topic: 'p-unread')).thenAnswer((_) {
          failPairingQueries = true;
          return Future<void>.error(
            const ReownCoreError(code: 2, message: 'failed with bad store'),
          );
        });
        when(
          () => walletKit.disconnectSession(
            topic: any(named: 'topic'),
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((Invocation i) async {
          activeSessions.remove(i.namedArguments[#topic] as String);
        });

        activeSessions['s-conc'] = _buildSession(
          topic: 's-conc',
          pairingTopic: 'p-conc',
          selfPublicKey: 's-conc-pub',
        );
        activeSessions['s-retry-rb'] = _buildSession(
          topic: 's-retry-rb',
          pairingTopic: 'p-retry-rb',
          selfPublicKey: 's-retry-rb-pub',
        );
        activeSessions['s-unread'] = _buildSession(
          topic: 's-unread',
          pairingTopic: 'p-unread',
          selfPublicKey: 's-unread-pub',
        );

        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => crypto.keyChain).thenReturn(liveKeyChain);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
          await liveKeyChain.init();
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();
        await service.startupSecureStorageRecoveryInFlight;

        // 1. Major 1 repro: deactivatePairing('p-conc') stages
        //    {p-conc:{s-conc}} and pauses while concurrent
        //    disconnectSession('s-conc') completes -> MUST prune s-conc from
        //    unconfirmedDeactivations so NEITHER call self-interrupts or
        //    wedges the service!
        final Future<void> pConcFuture = service.deactivatePairing(
          topic: 'p-conc',
        );
        await pConcEntered.future.timeout(const Duration(seconds: 1));
        await service.disconnectSession(topic: 's-conc');
        pConcGate.complete();
        await pConcFuture;
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );

        // 2. Major 2 repro: deactivatePairing('p-retry-rb') fails before
        //    deleting p-retry-rb AND marker clear fails (rollback-only), then
        //    user retries deactivatePairing('p-retry-rb') while marker write
        //    ALSO fails -> rollback-only ownership MUST be restored so Retry
        //    alone clears the marker WITHOUT tombstoning live p-retry-rb or
        //    s-retry-rb!
        failMarkerDelete = true;
        await expectLater(
          service.deactivatePairing(topic: 'p-retry-rb'),
          throwsA(isA<ReownCoreError>()),
        );
        failMarkerWrite = true;
        await expectLater(
          service.deactivatePairing(topic: 'p-retry-rb'),
          throwsA(isA<StateError>()),
        );
        failMarkerWrite = false;
        failMarkerDelete = false;

        // Retry alone (without any reset/pair) MUST clear the rollback-only
        // marker and preserve live p-retry-rb / s-retry-rb / s-retry-rb-pub in
        // OS Keychain while pruning confirmed-deleted p-conc / s-conc!
        darwinFake.failLegacyLogin = false;
        expect(await service.retrySecureStorage(), isTrue);
        expect(stickyStore.isUsingFallback, isFalse);
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );
        final Map<String, dynamic> postRetryOsBucket =
            jsonDecode(
                  darwinFake
                      .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                      .macOsServiceName]!['${prefix}0.3//keychain']!,
                )
                as Map<String, dynamic>;
        expect(postRetryOsBucket.containsKey('p-conc'), isFalse);
        expect(postRetryOsBucket.containsKey('s-conc'), isFalse);
        expect(postRetryOsBucket.containsKey('s-conc-pub'), isFalse);
        expect(postRetryOsBucket['p-retry-rb'], equals('sym-p-retry-rb'));
        expect(postRetryOsBucket['s-retry-rb'], equals('sym-s-retry-rb'));
        expect(
          postRetryOsBucket['s-retry-rb-pub'],
          equals('priv-s-retry-rb'),
        );
        expect(postRetryOsBucket['keep-topic'], equals('keep-sym'));
        expect(
          livePairings.any((PairingInfo p) => p.topic == 'p-retry-rb'),
          isTrue,
        );
        expect(activeSessions.containsKey('s-retry-rb'), isTrue);

        // 3. Minor 1 repro (fresh fallback session):
        //    deactivatePairing('p-unread') fails while BOTH pairings.has and
        //    pairings.getAll throw -> MUST fail closed in-process (Retry
        //    returns false and does NOT tombstone p-unread or s-unread!), then
        //    recover once pairings store is readable again.
        await service.onDispose();
        darwinFake.failLegacyLogin = true;
        final _FailFlagSharedPrefsStore fallbackStorage2 =
            _FailFlagSharedPrefsStore();
        await fallbackStorage2.init();
        final StickyFallbackSecureStore stickyStore2 =
            StickyFallbackSecureStore(
              fallbackStorage: fallbackStorage2,
              secureStorage: MacOsKeychainFallbackSecureStorage(
                delegate: darwinFake,
                isMacOsOverride: true,
              ),
              secureStorageIoTimeout: const Duration(milliseconds: 50),
            );
        final GenericStore<String> liveKeyChain2 = GenericStore<String>(
          storage: stickyStore2,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore2.attachedKeyChain = liveKeyChain2;
        when(() => core.secureStorage).thenReturn(stickyStore2);
        when(() => crypto.keyChain).thenReturn(liveKeyChain2);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore2.init();
          await liveKeyChain2.init();
        });

        final Web3WalletService service2 = buildService();
        addTearDown(service2.onDispose);
        service2.create();
        await service2.init();
        await service2.startupSecureStorageRecoveryInFlight;

        await expectLater(
          service2.deactivatePairing(topic: 'p-unread'),
          throwsA(isA<ReownCoreError>()),
        );
        darwinFake.failLegacyLogin = false;
        expect(await service2.retrySecureStorage(), isFalse);
        expect(stickyStore2.isUsingFallback, isTrue);

        failPairingQueries = false;
        when(() => walletKit.pair(uri: any(named: 'uri'))).thenAnswer(
          (_) async => PairingInfo(
            topic: 'p-new',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: false,
          ),
        );
        kAddressLabelMap['z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7'] = 'Main';
        await service2.pair(
          Uri.parse(
            'wc:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
            'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa@2?relay-protocol=irn&symKey='
            '1111111111111111111111111111111111111111111111111111111111111111',
          ),
        );
        expect(
          livePairings.any((PairingInfo p) => p.topic == 'p-unread'),
          isTrue,
        );
        expect(activeSessions.containsKey('s-unread'), isTrue);

        expect(await service2.retrySecureStorage(), isTrue);
        expect(stickyStore2.isUsingFallback, isFalse);

        final Map<String, dynamic> finalOsBucket =
            jsonDecode(
                  darwinFake
                      .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                      .macOsServiceName]!['${prefix}0.3//keychain']!,
                )
                as Map<String, dynamic>;
        expect(finalOsBucket['p-unread'], equals('sym-p-unread'));
        expect(finalOsBucket['s-unread'], equals('sym-s-unread'));
        expect(finalOsBucket['s-unread-pub'], equals('priv-s-unread'));
        expect(finalOsBucket['keep-topic'], equals('keep-sym'));
      },
    );

    test(
      'concurrent disconnectSession + failing deactivatePairing never promotes '
      'in-flight unconfirmed deactivation into confirmed pendingPairings, and '
      'proposals for a deactivating pairing are blocked while pending',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final Map<String, Map<String, dynamic>> coreData =
            <String, Map<String, dynamic>>{};
        int markerWriteCalls = 0;
        final Completer<void> firstMarkerWriteEntered = Completer<void>();
        final Completer<void> releaseFirstMarkerWrite = Completer<void>();
        bool failSecondMarkerWrite = false;
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) => coreData.containsKey(i.positionalArguments[0]),
        );
        when(
          () => coreStorage.get(any()),
        ).thenAnswer((Invocation i) => coreData[i.positionalArguments[0]]);
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          final String key = i.positionalArguments[0] as String;
          if (key == Web3WalletService.pendingResetStorageKey) {
            markerWriteCalls++;
            if (markerWriteCalls == 1) {
              firstMarkerWriteEntered.complete();
              await releaseFirstMarkerWrite.future;
            } else if (markerWriteCalls == 2 && failSecondMarkerWrite) {
              throw StateError('deactivatePairing marker write failed');
            }
          }
          coreData[key] = Map<String, dynamic>.from(
            i.positionalArguments[1] as Map<String, dynamic>,
          );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          coreData.remove(i.positionalArguments[0] as String);
        });

        final _FailFlagSharedPrefsStore fallbackStorage =
            _FailFlagSharedPrefsStore();
        await fallbackStorage.init();
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              failLegacyLogin: true,
            );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            's-other': 'sym-s-other',
            's-other-pub': 'priv-s-other',
            'p-live': 'sym-p-live',
            's-under-p': 'sym-s-under-p',
            's-under-p-pub': 'priv-s-under-p',
            'p-block': 'sym-p-block',
          }),
        };

        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
          secureStorageIoTimeout: const Duration(milliseconds: 50),
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: stickyStore,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore.attachedKeyChain = liveKeyChain;

        final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final List<PairingInfo> livePairings = <PairingInfo>[
          PairingInfo(
            topic: 'p-live',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: true,
          ),
          PairingInfo(
            topic: 'p-block',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: true,
          ),
        ];
        when(() => pairingStore.getAll()).thenAnswer((_) => livePairings);
        when(() => pairingStore.has(any())).thenAnswer(
          (Invocation i) => livePairings.any(
            (PairingInfo p) => p.topic == i.positionalArguments[0],
          ),
        );
        when(() => pairingStore.delete(any())).thenAnswer((Invocation i) async {
          livePairings.removeWhere(
            (PairingInfo p) => p.topic == i.positionalArguments[0],
          );
        });
        when(() => sessionStore.delete(any())).thenAnswer((Invocation i) async {
          activeSessions.remove(i.positionalArguments[0] as String);
        });
        when(
          () => walletKit.disconnectSession(
            topic: any(named: 'topic'),
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((Invocation i) async {
          activeSessions.remove(i.namedArguments[#topic] as String);
        });

        final Completer<void> pBlockDisconnectEntered = Completer<void>();
        final Completer<void> releasePBlockDisconnect = Completer<void>();
        when(() => pairing.disconnect(topic: 'p-block')).thenAnswer((_) async {
          pBlockDisconnectEntered.complete();
          await releasePBlockDisconnect.future;
          livePairings.removeWhere((PairingInfo p) => p.topic == 'p-block');
        });

        activeSessions['s-other'] = _buildSession(
          topic: 's-other',
          pairingTopic: 'p-unrelated',
          selfPublicKey: 's-other-pub',
        );
        activeSessions['s-under-p'] = _buildSession(
          topic: 's-under-p',
          pairingTopic: 'p-live',
          selfPublicKey: 's-under-p-pub',
        );

        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => crypto.keyChain).thenReturn(liveKeyChain);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
          await liveKeyChain.init();
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();
        await service.startupSecureStorageRecoveryInFlight;

        // 1. Start disconnectSession('s-other') so its marker write runs first
        //    and pauses, then start deactivatePairing('p-live') in the same
        //    window while failing p-live's own marker write.
        failSecondMarkerWrite = true;
        final Future<void> disconnectOtherFuture = service.disconnectSession(
          topic: 's-other',
        );
        await firstMarkerWriteEntered.future.timeout(
          const Duration(seconds: 1),
        );
        final Future<void> deactivateLiveFuture = service.deactivatePairing(
          topic: 'p-live',
        );
        final Future<void> deactivateLiveExpectation = expectLater(
          deactivateLiveFuture,
          throwsA(isA<StateError>()),
        );

        // Even BEFORE p-live's marker write settles, proposals for p-live MUST
        // be blocked while its staging is in flight!
        kAddressLabelMap['z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7'] = 'Main';
        final ProposalData liveProposal = ProposalData(
          id: 901,
          expiry: now + 3600,
          relays: <Relay>[Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL)],
          proposer: const ConnectionMetadata(
            publicKey: 'pub-901',
            metadata: PairingMetadata(
              name: 'dApp',
              description: 'desc',
              url: 'https://example.com',
            ),
          ),
          requiredNamespaces: const <String, RequiredNamespace>{
            'zenon': RequiredNamespace(
              chains: <String>['zenon:1'],
              methods: <String>['znn_info'],
              events: <String>['addressChange'],
            ),
          },
          optionalNamespaces: const <String, RequiredNamespace>{},
          pairingTopic: 'p-live',
        );
        await expectLater(
          service.approveSession(
            id: 901,
            namespaces: service.buildApprovedNamespaces(liveProposal),
            pairingTopic: 'p-live',
          ),
          throwsStateError,
        );

        releaseFirstMarkerWrite.complete();
        await disconnectOtherFuture;
        await deactivateLiveExpectation;

        // p-live was never disconnected and MUST NOT have been promoted into
        // confirmed pendingPairings or left in pendingResetStorageKey!
        verifyNever(() => pairing.disconnect(topic: 'p-live'));
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );

        // 2. While deactivatePairing('p-block') has persisted p-block under
        //    unconfirmedDeactivations and is executing disconnect, proposals
        //    and approveSession for p-block MUST be blocked!
        failSecondMarkerWrite = false;
        final Future<void> deactivateBlockFuture = service.deactivatePairing(
          topic: 'p-block',
        );
        await pBlockDisconnectEntered.future.timeout(
          const Duration(seconds: 1),
        );
        final ProposalData blockProposal = ProposalData(
          id: 902,
          expiry: now + 3600,
          relays: <Relay>[Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL)],
          proposer: const ConnectionMetadata(
            publicKey: 'pub-902',
            metadata: PairingMetadata(
              name: 'dApp',
              description: 'desc',
              url: 'https://example.com',
            ),
          ),
          requiredNamespaces: const <String, RequiredNamespace>{
            'zenon': RequiredNamespace(
              chains: <String>['zenon:1'],
              methods: <String>['znn_info'],
              events: <String>['addressChange'],
            ),
          },
          optionalNamespaces: const <String, RequiredNamespace>{},
          pairingTopic: 'p-block',
        );
        onSessionProposal.broadcast(SessionProposalEvent(902, blockProposal));
        await Future<void>.delayed(Duration.zero);
        await expectLater(
          service.approveSession(
            id: 902,
            namespaces: service.buildApprovedNamespaces(blockProposal),
            pairingTopic: 'p-block',
          ),
          throwsStateError,
        );
        verify(
          () => walletKit.rejectSession(
            id: 902,
            reason: any(named: 'reason'),
          ),
        ).called(1);
        verifyNever(
          () => walletKit.approveSession(
            id: any(named: 'id'),
            namespaces: any(named: 'namespaces'),
          ),
        );

        releasePBlockDisconnect.complete();
        await deactivateBlockFuture;

        // Retry OS Keychain MUST succeed, preserve live p-live & s-under-p,
        // and prune only confirmed-deleted s-other and p-block!
        darwinFake.failLegacyLogin = false;
        expect(await service.retrySecureStorage(), isTrue);
        expect(stickyStore.isUsingFallback, isFalse);
        final Map<String, dynamic> finalOsBucket =
            jsonDecode(
                  darwinFake
                      .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                      .macOsServiceName]!['${prefix}0.3//keychain']!,
                )
                as Map<String, dynamic>;
        expect(finalOsBucket.containsKey('s-other'), isFalse);
        expect(finalOsBucket.containsKey('s-other-pub'), isFalse);
        expect(finalOsBucket.containsKey('p-block'), isFalse);
        expect(finalOsBucket['p-live'], equals('sym-p-live'));
        expect(finalOsBucket['s-under-p'], equals('sym-s-under-p'));
        expect(finalOsBucket['s-under-p-pub'], equals('priv-s-under-p'));
      },
    );

    test(
      'in-flight approveSession racing with a failing deactivatePairing '
      'disconnects the just-established session cleanly before aborting',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        const MethodChannel windowManagerChannel = MethodChannel(
          'window_manager',
        );
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(windowManagerChannel, (
              MethodCall call,
            ) async {
              if (call.method == 'isFocused' || call.method == 'isVisible') {
                return true;
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(windowManagerChannel, null);
        });
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final Map<String, Map<String, dynamic>> coreData =
            <String, Map<String, dynamic>>{};
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) => coreData.containsKey(i.positionalArguments[0]),
        );
        when(
          () => coreStorage.get(any()),
        ).thenAnswer((Invocation i) => coreData[i.positionalArguments[0]]);
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          coreData[i.positionalArguments[0] as String] =
              Map<String, dynamic>.from(
                i.positionalArguments[1] as Map<String, dynamic>,
              );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          coreData.remove(i.positionalArguments[0] as String);
        });

        final _FailFlagSharedPrefsStore fallbackStorage =
            _FailFlagSharedPrefsStore();
        await fallbackStorage.init();
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              failLegacyLogin: true,
            );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            'p-race': 'sym-p-race',
            's-race': 'sym-s-race',
            's-race-pub': 'priv-s-race',
          }),
        };

        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
          secureStorageIoTimeout: const Duration(milliseconds: 50),
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: stickyStore,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore.attachedKeyChain = liveKeyChain;

        final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final List<PairingInfo> livePairings = <PairingInfo>[
          PairingInfo(
            topic: 'p-race',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: true,
          ),
        ];
        when(() => pairingStore.getAll()).thenAnswer((_) => livePairings);
        when(() => pairingStore.has(any())).thenAnswer(
          (Invocation i) => livePairings.any(
            (PairingInfo p) => p.topic == i.positionalArguments[0],
          ),
        );

        final Completer<void> approveEntered = Completer<void>();
        final Completer<void> releaseApprove = Completer<void>();
        final Completer<void> deactivateEntered = Completer<void>();
        final Completer<void> releaseDeactivate = Completer<void>();
        final Completer<void> disconnectEntered = Completer<void>();
        final Completer<void> releaseDisconnect = Completer<void>();
        addTearDown(() {
          if (!releaseApprove.isCompleted) {
            releaseApprove.complete();
          }
          if (!releaseDeactivate.isCompleted) {
            releaseDeactivate.complete();
          }
          if (!releaseDisconnect.isCompleted) {
            releaseDisconnect.complete();
          }
        });
        final SessionData racedSession = _buildSession(
          topic: 's-race',
          pairingTopic: 'p-race',
          selfPublicKey: 's-race-pub',
        );
        when(
          () => walletKit.approveSession(
            id: 903,
            namespaces: any(named: 'namespaces'),
          ),
        ).thenAnswer((_) async {
          approveEntered.complete();
          await releaseApprove.future;
          activeSessions['s-race'] = racedSession;
          return ApproveResponse(
            topic: 's-race',
            session: racedSession,
          );
        });

        when(() => pairing.disconnect(topic: 'p-race')).thenAnswer((_) async {
          deactivateEntered.complete();
          await releaseDeactivate.future;
          await Future<void>.error(
            const ReownCoreError(code: 1, message: 'deactivation failed'),
          );
        });
        when(
          () => walletKit.disconnectSession(
            topic: any(named: 'topic'),
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((Invocation i) async {
          if (!disconnectEntered.isCompleted) {
            disconnectEntered.complete();
          }
          await releaseDisconnect.future;
          activeSessions.remove(i.namedArguments[#topic] as String);
        });

        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => crypto.keyChain).thenReturn(liveKeyChain);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
          await liveKeyChain.init();
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();
        await service.startupSecureStorageRecoveryInFlight;

        kAddressLabelMap['z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7'] = 'Main';
        final ProposalData raceProposal = ProposalData(
          id: 903,
          expiry: now + 3600,
          relays: <Relay>[Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL)],
          proposer: const ConnectionMetadata(
            publicKey: 'pub-903',
            metadata: PairingMetadata(
              name: 'dApp',
              description: 'desc',
              url: 'https://example.com',
            ),
          ),
          requiredNamespaces: const <String, RequiredNamespace>{
            'zenon': RequiredNamespace(
              chains: <String>['zenon:1'],
              methods: <String>['znn_info'],
              events: <String>['addressChange'],
            ),
          },
          optionalNamespaces: const <String, RequiredNamespace>{},
          pairingTopic: 'p-race',
        );

        // 1. Start approveSession and pause inside walletKit.approveSession.
        bool approveSettled = false;
        final Future<ApproveResponse> approveFuture = service
            .approveSession(
              id: 903,
              namespaces: service.buildApprovedNamespaces(raceProposal),
              pairingTopic: 'p-race',
            )
            .whenComplete(() {
              approveSettled = true;
            });
        final Future<void> approveExpectation = expectLater(
          approveFuture,
          throwsStateError,
        );
        await approveEntered.future.timeout(const Duration(seconds: 1));

        // 2. While approval is in flight, start deactivatePairing('p-race') so
        //    it stages p-race and pauses before failing.
        final Future<void> deactivateFuture = service.deactivatePairing(
          topic: 'p-race',
        );
        final Future<void> deactivateExpectation = expectLater(
          deactivateFuture,
          throwsA(isA<ReownCoreError>()),
        );
        await deactivateEntered.future.timeout(const Duration(seconds: 1));

        // 3. Complete approval -> aborted approval MUST await the compensating
        //    disconnect of s-race before aborting, so approveSession stays
        //    pending while disconnect is gated and then aborts once released!
        releaseApprove.complete();
        await disconnectEntered.future.timeout(const Duration(seconds: 1));
        await Future<void>.delayed(Duration.zero);
        expect(approveSettled, isFalse);
        releaseDisconnect.complete();
        await approveExpectation;
        releaseDeactivate.complete();
        await deactivateExpectation;

        expect(activeSessions.containsKey('s-race'), isFalse);
        expect(service.sessions.value, isEmpty);
        verify(
          () => walletKit.disconnectSession(
            topic: 's-race',
            reason: any(named: 'reason'),
          ),
        ).called(1);

        // Retry OS Keychain preserves rolled-back live p-race while pruning
        // the aborted & disconnected s-race keys!
        darwinFake.failLegacyLogin = false;
        expect(await service.retrySecureStorage(), isTrue);
        final Map<String, dynamic> finalOsBucket =
            jsonDecode(
                  darwinFake
                      .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                      .macOsServiceName]!['${prefix}0.3//keychain']!,
                )
                as Map<String, dynamic>;
        expect(finalOsBucket['p-race'], equals('sym-p-race'));
        expect(finalOsBucket.containsKey('s-race'), isFalse);
        expect(finalOsBucket.containsKey('s-race-pub'), isFalse);
      },
    );

    test(
      'failed compensating disconnect after approval-abort retains topic and '
      'publicKey for retry once storage recovers',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        const MethodChannel windowManagerChannel = MethodChannel(
          'window_manager',
        );
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(windowManagerChannel, (
              MethodCall call,
            ) async {
              if (call.method == 'isFocused' || call.method == 'isVisible') {
                return true;
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(windowManagerChannel, null);
        });
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final Map<String, Map<String, dynamic>> coreData =
            <String, Map<String, dynamic>>{};
        bool failMarkerWrites = false;
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) => coreData.containsKey(i.positionalArguments[0]),
        );
        when(
          () => coreStorage.get(any()),
        ).thenAnswer((Invocation i) => coreData[i.positionalArguments[0]]);
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          final String key = i.positionalArguments[0] as String;
          if (key == Web3WalletService.pendingResetStorageKey &&
              failMarkerWrites) {
            throw StateError('marker write unavailable');
          }
          coreData[key] = Map<String, dynamic>.from(
            i.positionalArguments[1] as Map<String, dynamic>,
          );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          coreData.remove(i.positionalArguments[0] as String);
        });

        final _FailFlagSharedPrefsStore fallbackStorage =
            _FailFlagSharedPrefsStore();
        await fallbackStorage.init();
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              failLegacyLogin: true,
            );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            'p-race': 'sym-p-race',
            's-race': 'sym-s-race',
            's-race-pub': 'priv-s-race',
          }),
        };

        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
          secureStorageIoTimeout: const Duration(milliseconds: 50),
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: stickyStore,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore.attachedKeyChain = liveKeyChain;

        final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final List<PairingInfo> livePairings = <PairingInfo>[
          PairingInfo(
            topic: 'p-race',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: true,
          ),
        ];
        when(() => pairingStore.getAll()).thenAnswer((_) => livePairings);
        when(() => pairingStore.has(any())).thenAnswer(
          (Invocation i) => livePairings.any(
            (PairingInfo p) => p.topic == i.positionalArguments[0],
          ),
        );

        final Completer<void> approveEntered = Completer<void>();
        final Completer<void> releaseApprove = Completer<void>();
        final Completer<void> deactivateEntered = Completer<void>();
        final Completer<void> releaseDeactivate = Completer<void>();
        addTearDown(() {
          if (!releaseApprove.isCompleted) {
            releaseApprove.complete();
          }
          if (!releaseDeactivate.isCompleted) {
            releaseDeactivate.complete();
          }
        });
        final SessionData racedSession = _buildSession(
          topic: 's-race',
          pairingTopic: 'p-race',
          selfPublicKey: 's-race-pub',
        );
        when(
          () => walletKit.approveSession(
            id: 904,
            namespaces: any(named: 'namespaces'),
          ),
        ).thenAnswer((_) async {
          approveEntered.complete();
          await releaseApprove.future;
          activeSessions['s-race'] = racedSession;
          return ApproveResponse(topic: 's-race', session: racedSession);
        });

        when(() => pairing.disconnect(topic: 'p-race')).thenAnswer((_) async {
          deactivateEntered.complete();
          await releaseDeactivate.future;
          await Future<void>.error(
            const ReownCoreError(code: 1, message: 'deactivation failed'),
          );
        });
        when(
          () => walletKit.disconnectSession(
            topic: any(named: 'topic'),
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((Invocation i) async {
          activeSessions.remove(i.namedArguments[#topic] as String);
        });

        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => crypto.keyChain).thenReturn(liveKeyChain);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
          await liveKeyChain.init();
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();
        await service.startupSecureStorageRecoveryInFlight;

        kAddressLabelMap['z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7'] = 'Main';
        final ProposalData raceProposal = ProposalData(
          id: 904,
          expiry: now + 3600,
          relays: <Relay>[Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL)],
          proposer: const ConnectionMetadata(
            publicKey: 'pub-904',
            metadata: PairingMetadata(
              name: 'dApp',
              description: 'desc',
              url: 'https://example.com',
            ),
          ),
          requiredNamespaces: const <String, RequiredNamespace>{
            'zenon': RequiredNamespace(
              chains: <String>['zenon:1'],
              methods: <String>['znn_info'],
              events: <String>['addressChange'],
            ),
          },
          optionalNamespaces: const <String, RequiredNamespace>{},
          pairingTopic: 'p-race',
        );

        final Future<ApproveResponse> approveFuture = service.approveSession(
          id: 904,
          namespaces: service.buildApprovedNamespaces(raceProposal),
          pairingTopic: 'p-race',
        );
        final Future<void> approveExpectation = expectLater(
          approveFuture,
          throwsStateError,
        );
        await approveEntered.future.timeout(const Duration(seconds: 1));

        final Future<void> deactivateFuture = service.deactivatePairing(
          topic: 'p-race',
        );
        final Future<void> deactivateExpectation = expectLater(
          deactivateFuture,
          throwsA(isA<ReownCoreError>()),
        );
        await deactivateEntered.future.timeout(const Duration(seconds: 1));

        // Fail marker writes right before approval aborts so the compensating
        // disconnectSession('s-race') fails during staging and leaves s-race
        // live in SDK storage.
        failMarkerWrites = true;
        releaseApprove.complete();
        await approveExpectation;
        releaseDeactivate.complete();
        await deactivateExpectation;

        // SDK disconnect did NOT run yet, so s-race is still live in the SDK
        // store, but MUST be hidden from sessions.value, MUST NOT serve
        // incoming session requests, and Retry MUST refuse to cut over while
        // marker writes are still failing!
        verifyNever(
          () => walletKit.disconnectSession(
            topic: 's-race',
            reason: any(named: 'reason'),
          ),
        );
        expect(activeSessions.containsKey('s-race'), isTrue);
        expect(service.sessions.value, isEmpty);
        onSessionRequest.broadcast(
          SessionRequestEvent(
            999,
            's-race',
            'znn_info',
            'zenon:1',
            null,
            TransportType.relay,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        verifyNever(
          () => walletKit.respondSessionRequest(
            topic: 's-race',
            response: any(named: 'response'),
          ),
        );
        darwinFake.failLegacyLogin = false;
        expect(await service.retrySecureStorage(), isFalse);
        expect(stickyStore.isUsingFallback, isTrue);

        // Once marker storage recovers, Retry MUST retry disconnecting s-race,
        // prune both s-race and s-race-pub from OS Keychain, preserve live
        // p-race, and cut over cleanly!
        failMarkerWrites = false;
        expect(await service.retrySecureStorage(), isTrue);
        expect(stickyStore.isUsingFallback, isFalse);
        expect(activeSessions.containsKey('s-race'), isFalse);
        expect(service.sessions.value, isEmpty);
        verify(
          () => walletKit.disconnectSession(
            topic: 's-race',
            reason: any(named: 'reason'),
          ),
        ).called(1);
        final Map<String, dynamic> finalOsBucket =
            jsonDecode(
                  darwinFake
                      .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                      .macOsServiceName]!['${prefix}0.3//keychain']!,
                )
                as Map<String, dynamic>;
        expect(finalOsBucket['p-race'], equals('sym-p-race'));
        expect(finalOsBucket.containsKey('s-race'), isFalse);
        expect(finalOsBucket.containsKey('s-race-pub'), isFalse);
      },
    );

    testWidgets(
      'unrelated pair() does not wait on stalled aborted-session cleanup, '
      'authoritative OS mode exposes visible retryable cleanup status for '
      'hidden aborted sessions, and saved marker survives cold restart',
      (WidgetTester tester) async {
        const MethodChannel windowManagerChannel = MethodChannel(
          'window_manager',
        );
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(windowManagerChannel, (
              MethodCall call,
            ) async {
              if (call.method == 'isFocused' || call.method == 'isVisible') {
                return true;
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(windowManagerChannel, null);
        });

        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final Map<String, Map<String, dynamic>> coreData =
            <String, Map<String, dynamic>>{};
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) => coreData.containsKey(i.positionalArguments[0]),
        );
        when(
          () => coreStorage.get(any()),
        ).thenAnswer((Invocation i) => coreData[i.positionalArguments[0]]);
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          coreData[i.positionalArguments[0]
              as String] = Map<String, dynamic>.from(
            i.positionalArguments[1] as Map<String, dynamic>,
          );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          coreData.remove(i.positionalArguments[0] as String);
        });

        // Authoritative OS Keychain mode (NO fallback!).
        final _FailFlagSharedPrefsStore fallbackStorage =
            _FailFlagSharedPrefsStore();
        await fallbackStorage.init();
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(dpkEntitled: false);
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            'p-os': 'sym-p-os',
            's-os': 'sym-s-os',
            's-os-pub': 'priv-s-os',
          }),
        };
        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
          secureStorageIoTimeout: const Duration(milliseconds: 50),
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: stickyStore,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore.attachedKeyChain = liveKeyChain;

        final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final List<PairingInfo> livePairings = <PairingInfo>[
          PairingInfo(
            topic: 'p-os',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: true,
          ),
        ];
        when(() => pairingStore.getAll()).thenAnswer((_) => livePairings);
        when(() => pairingStore.has(any())).thenAnswer(
          (Invocation i) => livePairings.any(
            (PairingInfo p) => p.topic == i.positionalArguments[0],
          ),
        );
        when(() => sessionStore.delete(any())).thenAnswer((Invocation i) async {
          activeSessions.remove(i.positionalArguments[0] as String);
        });

        final Completer<void> approveEntered = Completer<void>();
        final Completer<void> releaseApprove = Completer<void>();
        final Completer<void> deactivateEntered = Completer<void>();
        final Completer<void> releaseDeactivate = Completer<void>();
        addTearDown(() {
          if (!releaseApprove.isCompleted) {
            releaseApprove.complete();
          }
          if (!releaseDeactivate.isCompleted) {
            releaseDeactivate.complete();
          }
        });
        final SessionData racedSession = _buildSession(
          topic: 's-os',
          pairingTopic: 'p-os',
          selfPublicKey: 's-os-pub',
        );
        when(
          () => walletKit.approveSession(
            id: 905,
            namespaces: any(named: 'namespaces'),
          ),
        ).thenAnswer((_) async {
          approveEntered.complete();
          await releaseApprove.future;
          activeSessions['s-os'] = racedSession;
          return ApproveResponse(topic: 's-os', session: racedSession);
        });
        when(() => pairing.disconnect(topic: 'p-os')).thenAnswer((_) async {
          deactivateEntered.complete();
          await releaseDeactivate.future;
          await Future<void>.error(
            const ReownCoreError(code: 1, message: 'deactivation failed'),
          );
        });

        final Event<SessionExpire> onSessionExpire = Event<SessionExpire>();
        when(() => walletKit.onSessionExpire).thenReturn(onSessionExpire);

        // Simulate SDK evicting s-os during disconnectSession while local
        // session-store persist fails (so compensating disconnect fails and
        // retains s-os + s-os-pub in the persisted marker in OS mode!).
        bool failSessionPersist = true;
        int sessionPersistCalls = 0;
        Completer<void>? cleanupPersistEntered;
        Completer<void>? releaseCleanupPersist;
        addTearDown(() {
          final Completer<void>? gate = releaseCleanupPersist;
          if (gate != null && !gate.isCompleted) {
            gate.complete();
          }
        });
        when(() => sessionStore.persist()).thenAnswer((_) async {
          sessionPersistCalls++;
          final Completer<void>? entered = cleanupPersistEntered;
          if (entered != null && !entered.isCompleted) {
            entered.complete();
          }
          final Completer<void>? gate = releaseCleanupPersist;
          if (gate != null && !gate.isCompleted) {
            await gate.future;
          }
          if (failSessionPersist) {
            throw StateError('sessionStore persist failed');
          }
        });
        when(
          () => walletKit.disconnectSession(
            topic: 's-os',
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((_) async {
          activeSessions.remove('s-os');
          throw StateError('remote disconnect failed after eviction');
        });
        when(() => walletKit.pair(uri: any(named: 'uri'))).thenAnswer(
          (_) async => PairingInfo(
            topic: 'p-unrelated',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: false,
          ),
        );

        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => crypto.keyChain).thenReturn(liveKeyChain);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
          await liveKeyChain.init();
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();
        expect(stickyStore.isUsingFallback, isFalse);

        kAddressLabelMap['z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7'] = 'Main';
        final ProposalData osProposal = ProposalData(
          id: 905,
          expiry: now + 3600,
          relays: <Relay>[Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL)],
          proposer: const ConnectionMetadata(
            publicKey: 'pub-905',
            metadata: PairingMetadata(
              name: 'dApp',
              description: 'desc',
              url: 'https://example.com',
            ),
          ),
          requiredNamespaces: const <String, RequiredNamespace>{
            'zenon': RequiredNamespace(
              chains: <String>['zenon:1'],
              methods: <String>['znn_info'],
              events: <String>['addressChange'],
            ),
          },
          optionalNamespaces: const <String, RequiredNamespace>{},
          pairingTopic: 'p-os',
        );

        final Future<ApproveResponse> approveFuture = service.approveSession(
          id: 905,
          namespaces: service.buildApprovedNamespaces(osProposal),
          pairingTopic: 'p-os',
        );
        final Future<void> approveExpectation = expectLater(
          approveFuture,
          throwsStateError,
        );
        await approveEntered.future.timeout(const Duration(seconds: 1));

        final Future<void> deactivateFuture = service.deactivatePairing(
          topic: 'p-os',
        );
        final Future<void> deactivateExpectation = expectLater(
          deactivateFuture,
          throwsA(isA<ReownCoreError>()),
        );
        await deactivateEntered.future.timeout(const Duration(seconds: 1));

        releaseApprove.complete();
        await approveExpectation;
        releaseDeactivate.complete();
        await deactivateExpectation;

        // Even in authoritative OS mode with NO plaintext fallback, the hidden
        // aborted-session cleanup MUST surface hasPendingKeychainKeyDeletion so
        // the Retry OS Keychain banner is immediately reachable!
        expect(service.isUsingInsecureFallbackStorage.value, isFalse);
        expect(service.hasPendingKeychainKeyDeletion.value, isTrue);
        expect(service.sessions.value, isEmpty);

        // Saved marker MUST contain BOTH topic ('s-os') AND publicKey
        // ('s-os-pub')!
        final Map<String, dynamic> savedMarker =
            coreData[Web3WalletService.pendingResetStorageKey]!;
        final List<dynamic> savedPendingSessions =
            savedMarker['pendingSessions'] as List<dynamic>;
        expect(
          savedPendingSessions,
          contains(equals(<String, String>{
            'topic': 's-os',
            'publicKey': 's-os-pub',
          })),
        );

        // Delete/expire events MUST NOT drop an unfinished _pendingSessionCleanups
        // entry or prematurely clear hasPendingKeychainKeyDeletion!
        onSessionDelete.broadcast(SessionDelete('s-os'));
        onSessionExpire.broadcast(SessionExpire('s-os'));
        await tester.pump();
        expect(service.hasPendingKeychainKeyDeletion.value, isTrue);

        // First verify a manual Retry that starts its OWN cleanup pass while
        // sessionStore.persist() is stalled stays pending until the configured
        // 50 ms deadline and returns false at 50 ms (leaving the pass in flight
        // with zero duplicate disconnects).
        final int persistCallsBeforeDirectRetry = sessionPersistCalls;
        final Completer<void> directEntered = Completer<void>();
        final Completer<void> directRelease = Completer<void>();
        cleanupPersistEntered = directEntered;
        releaseCleanupPersist = directRelease;
        bool? directRetryResult;
        final Future<bool> directRetryFuture = service.retrySecureStorage();
        unawaited(
          directRetryFuture.then((bool value) {
            directRetryResult = value;
          }),
        );
        await tester.pump();
        expect(directEntered.isCompleted, isTrue);
        await tester.pump(const Duration(milliseconds: 49));
        expect(directRetryResult, isNull);
        await tester.pump(const Duration(milliseconds: 1));
        expect(directRetryResult, isFalse);
        expect(await directRetryFuture, isFalse);
        expect(directRelease.isCompleted, isFalse);
        expect(sessionPersistCalls - persistCallsBeforeDirectRetry, equals(1));
        expect(service.hasPendingKeychainKeyDeletion.value, isTrue);
        // Release that first stalled pass while failSessionPersist is still
        // true so it fails cleanly and lets the pair() test below start a
        // fresh background pass.
        directRelease.complete();
        await tester.pump();
        expect(service.hasPendingKeychainKeyDeletion.value, isTrue);

        // Unrelated pair() MUST NOT wait on a stalled aborted-session cleanup
        // even while the persisted aborted-session marker stays in coreData.
        // Start pair() without awaiting it so a regression that awaits the
        // stalled cleanup fails immediately after pumping instead of stalling.
        final int persistCallsBeforePair = sessionPersistCalls;
        final Completer<void> enteredGate1 = Completer<void>();
        final Completer<void> releaseGate1 = Completer<void>();
        cleanupPersistEntered = enteredGate1;
        releaseCleanupPersist = releaseGate1;
        final Uri unrelatedPairUri = Uri.parse(
          'wc:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'
          'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb@2?relay-protocol=irn&symKey='
          '22222222222222222222222222222222'
          '22222222222222222222222222222222',
        );
        PairingInfo? paired;
        unawaited(
          service.pair(unrelatedPairUri).then((PairingInfo value) {
            paired = value;
          }),
        );
        await tester.pump();
        expect(paired?.topic, equals('p-unrelated'));
        expect(enteredGate1.isCompleted, isTrue);
        expect(releaseGate1.isCompleted, isFalse);

        // Verify a SINGLE 50 ms budget spans both joining the existing
        // background pass and waiting on a follow-up pass: release pass 1 with
        // failure at 40 ms so Retry launches pass 2, then verify Retry stays
        // pending at 49 ms total and completes false at exactly 50 ms total
        // while pass 2 stays held!
        bool? joinedRetryResult;
        final Future<bool> joinedRetryFuture = service.retrySecureStorage();
        unawaited(
          joinedRetryFuture.then((bool value) {
            joinedRetryResult = value;
          }),
        );
        await tester.pump(const Duration(milliseconds: 40));
        expect(joinedRetryResult, isNull);
        final Completer<void> enteredGate2 = Completer<void>();
        final Completer<void> releaseGate2 = Completer<void>();
        cleanupPersistEntered = enteredGate2;
        releaseCleanupPersist = releaseGate2;
        releaseGate1.complete();
        await tester.pump();
        expect(enteredGate2.isCompleted, isTrue);
        expect(joinedRetryResult, isNull);
        await tester.pump(const Duration(milliseconds: 9));
        expect(joinedRetryResult, isNull);
        await tester.pump(const Duration(milliseconds: 1));
        expect(joinedRetryResult, isFalse);
        expect(await joinedRetryFuture, isFalse);
        expect(releaseGate2.isCompleted, isFalse);
        expect(sessionPersistCalls - persistCallsBeforePair, equals(2));
        expect(service.hasPendingKeychainKeyDeletion.value, isTrue);

        // Overlap Retry OS Keychain and release the stalled pass 2 BEFORE the
        // 50 ms deadline with recovered sessionStore.persist: Retry joins the
        // single in-flight cleanup pass, clears the marker, and returns true
        // with zero duplicate calls!
        failSessionPersist = false;
        bool? overlappedRetryResult;
        final Future<bool> overlappedRetry = service.retrySecureStorage();
        unawaited(
          overlappedRetry.then((bool value) {
            overlappedRetryResult = value;
          }),
        );
        await tester.pump(const Duration(milliseconds: 10));
        expect(overlappedRetryResult, isNull);
        releaseGate2.complete();
        await tester.pump();
        expect(overlappedRetryResult, isTrue);
        expect(await overlappedRetry, isTrue);
        expect(sessionPersistCalls - persistCallsBeforePair, equals(2));
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );
        expect(service.hasPendingKeychainKeyDeletion.value, isFalse);

        // Cold restart Fixture 1 (restored-record restart): seeded with BOTH
        // the saved marker AND the unpersisted s-os session record -> removes
        // s-os from session storage and passes both identifiers to crypto!
        cleanupPersistEntered = null;
        releaseCleanupPersist = null;
        activeSessions['s-os'] = racedSession;
        coreData[Web3WalletService.pendingResetStorageKey] = savedMarker;
        clearInteractions(crypto);
        clearInteractions(sessionStore);
        final Web3WalletService freshService = buildService();
        addTearDown(freshService.onDispose);
        freshService.create();
        await freshService.init();
        expect(activeSessions.containsKey('s-os'), isFalse);
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );
        verify(() => sessionStore.delete('s-os')).called(1);
        verify(() => crypto.deleteSymKey('s-os')).called(1);
        verify(() => crypto.deleteKeyPair('s-os-pub')).called(1);

        // Cold restart Fixture 2 (marker-only restart): seeded ONLY with the
        // saved marker (no s-os record in activeSessions) -> still passes both
        // identifiers saved in the marker to crypto cleanup!
        activeSessions.clear();
        coreData[Web3WalletService.pendingResetStorageKey] = savedMarker;
        clearInteractions(crypto);
        clearInteractions(sessionStore);
        final Web3WalletService markerOnlyService = buildService();
        addTearDown(markerOnlyService.onDispose);
        markerOnlyService.create();
        await markerOnlyService.init();
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );
        verify(() => crypto.deleteSymKey('s-os')).called(1);
        verify(() => crypto.deleteKeyPair('s-os-pub')).called(1);
      },
    );

    test(
      'aborted-approval cleanup handles all-stale retry without throwing '
      'LateInitializationError and supports non-sticky secure stores',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        const MethodChannel windowManagerChannel = MethodChannel(
          'window_manager',
        );
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(windowManagerChannel, (
              MethodCall call,
            ) async {
              if (call.method == 'isFocused' || call.method == 'isVisible') {
                return true;
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(windowManagerChannel, null);
        });

        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final Map<String, Map<String, dynamic>> coreData =
            <String, Map<String, dynamic>>{};
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) => coreData.containsKey(i.positionalArguments[0]),
        );
        when(
          () => coreStorage.get(any()),
        ).thenAnswer((Invocation i) => coreData[i.positionalArguments[0]]);
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          coreData[i.positionalArguments[0]
              as String] = Map<String, dynamic>.from(
            i.positionalArguments[1] as Map<String, dynamic>,
          );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          coreData.remove(i.positionalArguments[0] as String);
        });

        // Case 1: All-stale _abortedApprovalSessionCleanupTopics after partial
        // purge (nonTombstoneSucceeded && !tombstoneSucceeded drops
        // _pendingSessionCleanups while leaving the topic in the aborted set).
        final _FailFlagSharedPrefsStore fallbackStorage =
            _FailFlagSharedPrefsStore();
        await fallbackStorage.init();
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              failLegacyLogin: true,
            );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            'p-stale': 'sym-p-stale',
            's-stale': 'sym-s-stale',
            's-stale-pub': 'priv-s-stale',
          }),
        };
        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
          secureStorageIoTimeout: const Duration(milliseconds: 50),
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: stickyStore,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore.attachedKeyChain = liveKeyChain;

        final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final List<PairingInfo> livePairings = <PairingInfo>[
          PairingInfo(
            topic: 'p-stale',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: true,
          ),
        ];
        when(() => pairingStore.getAll()).thenAnswer((_) => livePairings);
        when(() => pairingStore.has(any())).thenAnswer(
          (Invocation i) => livePairings.any(
            (PairingInfo p) => p.topic == i.positionalArguments[0],
          ),
        );
        when(() => sessionStore.delete(any())).thenAnswer((Invocation i) async {
          activeSessions.remove(i.positionalArguments[0] as String);
        });

        bool failSessionPersist = true;
        when(() => sessionStore.persist()).thenAnswer((_) async {
          if (failSessionPersist) {
            throw StateError('sessionStore persist failed');
          }
        });
        final Completer<void> approveEntered = Completer<void>();
        final Completer<void> releaseApprove = Completer<void>();
        final Completer<void> deactivateEntered = Completer<void>();
        final Completer<void> releaseDeactivate = Completer<void>();
        addTearDown(() {
          if (!releaseApprove.isCompleted) {
            releaseApprove.complete();
          }
          if (!releaseDeactivate.isCompleted) {
            releaseDeactivate.complete();
          }
        });
        final SessionData racedSession = _buildSession(
          topic: 's-stale',
          pairingTopic: 'p-stale',
          selfPublicKey: 's-stale-pub',
        );
        when(
          () => walletKit.approveSession(
            id: 907,
            namespaces: any(named: 'namespaces'),
          ),
        ).thenAnswer((_) async {
          approveEntered.complete();
          await releaseApprove.future;
          activeSessions['s-stale'] = racedSession;
          return ApproveResponse(topic: 's-stale', session: racedSession);
        });
        when(() => pairing.disconnect(topic: 'p-stale')).thenAnswer((_) async {
          deactivateEntered.complete();
          await releaseDeactivate.future;
          await Future<void>.error(
            const ReownCoreError(code: 1, message: 'deactivation failed'),
          );
        });
        when(
          () => walletKit.disconnectSession(
            topic: 's-stale',
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((_) async {
          activeSessions.remove('s-stale');
          throw StateError('remote disconnect failed');
        });
        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => crypto.keyChain).thenReturn(liveKeyChain);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
          await liveKeyChain.init();
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();
        await service.startupSecureStorageRecoveryInFlight;

        final ProposalData staleProposal = ProposalData(
          id: 907,
          expiry: now + 3600,
          relays: <Relay>[Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL)],
          proposer: const ConnectionMetadata(
            publicKey: 'pub-907',
            metadata: PairingMetadata(
              name: 'dApp',
              description: 'desc',
              url: 'https://example.com',
            ),
          ),
          requiredNamespaces: const <String, RequiredNamespace>{
            'zenon': RequiredNamespace(
              chains: <String>['zenon:1'],
              methods: <String>['znn_info'],
              events: <String>['addressChange'],
            ),
          },
          optionalNamespaces: const <String, RequiredNamespace>{},
          pairingTopic: 'p-stale',
        );
        final Future<ApproveResponse> approveFuture = service.approveSession(
          id: 907,
          namespaces: service.buildApprovedNamespaces(staleProposal),
          pairingTopic: 'p-stale',
        );
        final Future<void> approveExpectation = expectLater(
          approveFuture,
          throwsStateError,
        );
        await approveEntered.future.timeout(const Duration(seconds: 1));
        final Future<void> deactivateFuture = service.deactivatePairing(
          topic: 'p-stale',
        );
        final Future<void> deactivateExpectation = expectLater(
          deactivateFuture,
          throwsA(isA<ReownCoreError>()),
        );
        await deactivateEntered.future.timeout(const Duration(seconds: 1));
        releaseApprove.complete();
        await approveExpectation;
        releaseDeactivate.complete();
        await deactivateExpectation;

        // First retry: unlock OS Keychain and recover sessionStore.persist so
        // the tombstone flag write failure is the ONLY reason Retry can fail ->
        // runs the local purge (calling sessionStore.delete('s-stale')) and
        // drops _pendingSessionCleanups['s-stale'] while keeping 's-stale' in
        // _abortedApprovalSessionCleanupTopics (all-stale set!).
        clearInteractions(sessionStore);
        darwinFake.failLegacyLogin = false;
        failSessionPersist = false;
        fallbackStorage.failFlagWrites = true;
        expect(await service.retrySecureStorage(), isFalse);
        verify(() => sessionStore.delete('s-stale')).called(1);

        // Second retry with recovered flag: MUST take the all-stale branch
        // synchronously without LateInitializationError (NOT repeating
        // sessionStore.delete('s-stale')), cut over to OS Keychain, remove both
        // s-stale keys from OS storage, and clear the banner!
        clearInteractions(sessionStore);
        fallbackStorage.failFlagWrites = false;
        expect(await service.retrySecureStorage(), isTrue);
        verifyNever(() => sessionStore.delete('s-stale'));
        expect(stickyStore.isUsingFallback, isFalse);
        expect(service.hasPendingKeychainKeyDeletion.value, isFalse);
        final Map<String, dynamic> staleFinalOsBucket =
            jsonDecode(
                  darwinFake
                      .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                      .macOsServiceName]!['${prefix}0.3//keychain']!,
                )
                as Map<String, dynamic>;
        expect(staleFinalOsBucket['p-stale'], equals('sym-p-stale'));
        expect(staleFinalOsBucket.containsKey('s-stale'), isFalse);
        expect(staleFinalOsBucket.containsKey('s-stale-pub'), isFalse);
        // Subsequent retry also succeeds (proves in-flight field was cleared).
        expect(await service.retrySecureStorage(), isTrue);

        // Case 2: Non-sticky secure store (_attachedSecureStore == null) still
        // exposes hasPendingKeychainKeyDeletion and retries aborted-approval
        // cleanups via retrySecureStorage().
        final SharedPrefsStores plainStore = SharedPrefsStores(
          memoryStore: true,
        );
        await plainStore.init();
        when(() => core.secureStorage).thenReturn(plainStore);
        when(() => crypto.keyChain).thenReturn(keyChainStore);
        when(() => walletKit.init()).thenAnswer((_) async {});
        coreData.clear();
        activeSessions.clear();

        final Completer<void> plainApproveEntered = Completer<void>();
        final Completer<void> plainReleaseApprove = Completer<void>();
        final Completer<void> plainDeactivateEntered = Completer<void>();
        final Completer<void> plainReleaseDeactivate = Completer<void>();
        addTearDown(() {
          if (!plainReleaseApprove.isCompleted) {
            plainReleaseApprove.complete();
          }
          if (!plainReleaseDeactivate.isCompleted) {
            plainReleaseDeactivate.complete();
          }
        });
        final SessionData plainSession = _buildSession(
          topic: 's-plain',
          pairingTopic: 'p-stale',
          selfPublicKey: 's-plain-pub',
        );
        when(
          () => walletKit.approveSession(
            id: 908,
            namespaces: any(named: 'namespaces'),
          ),
        ).thenAnswer((_) async {
          plainApproveEntered.complete();
          await plainReleaseApprove.future;
          activeSessions['s-plain'] = plainSession;
          return ApproveResponse(topic: 's-plain', session: plainSession);
        });
        when(() => pairing.disconnect(topic: 'p-stale')).thenAnswer((_) async {
          plainDeactivateEntered.complete();
          await plainReleaseDeactivate.future;
          await Future<void>.error(
            const ReownCoreError(code: 1, message: 'deactivation failed'),
          );
        });
        when(
          () => walletKit.disconnectSession(
            topic: 's-plain',
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((_) async {
          activeSessions.remove('s-plain');
          throw StateError('remote disconnect failed');
        });
        failSessionPersist = true;

        final Web3WalletService plainService = buildService();
        addTearDown(plainService.onDispose);
        plainService.create();
        await plainService.init();

        final Future<ApproveResponse> plainApprove = plainService
            .approveSession(
              id: 908,
              namespaces: plainService.buildApprovedNamespaces(staleProposal),
              pairingTopic: 'p-stale',
            );
        final Future<void> plainApproveExp = expectLater(
          plainApprove,
          throwsStateError,
        );
        await plainApproveEntered.future.timeout(const Duration(seconds: 1));
        final Future<void> plainDeactivate = plainService.deactivatePairing(
          topic: 'p-stale',
        );
        final Future<void> plainDeactivateExp = expectLater(
          plainDeactivate,
          throwsA(isA<ReownCoreError>()),
        );
        await plainDeactivateEntered.future.timeout(const Duration(seconds: 1));
        plainReleaseApprove.complete();
        await plainApproveExp;
        plainReleaseDeactivate.complete();
        await plainDeactivateExp;

        expect(plainService.isUsingInsecureFallbackStorage.value, isFalse);
        expect(plainService.hasPendingKeychainKeyDeletion.value, isTrue);
        expect(await plainService.retrySecureStorage(), isFalse);
        failSessionPersist = false;
        expect(await plainService.retrySecureStorage(), isTrue);
        expect(plainService.hasPendingKeychainKeyDeletion.value, isFalse);
      },
    );

    test(
      'retrySecureStorage returns false and keeps banner visible when an '
      'aborted approval fails cleanup during fallback-flag retirement',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        const MethodChannel windowManagerChannel = MethodChannel(
          'window_manager',
        );
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(windowManagerChannel, (
              MethodCall call,
            ) async {
              if (call.method == 'isFocused' || call.method == 'isVisible') {
                return true;
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(windowManagerChannel, null);
        });

        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final Map<String, Map<String, dynamic>> coreData =
            <String, Map<String, dynamic>>{};
        bool failMarkerWrites = false;
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) => coreData.containsKey(i.positionalArguments[0]),
        );
        when(
          () => coreStorage.get(any()),
        ).thenAnswer((Invocation i) => coreData[i.positionalArguments[0]]);
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          final String key = i.positionalArguments[0] as String;
          if (failMarkerWrites &&
              key == Web3WalletService.pendingResetStorageKey) {
            throw StateError('marker write failed');
          }
          coreData[key] = Map<String, dynamic>.from(
            i.positionalArguments[1] as Map<String, dynamic>,
          );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          coreData.remove(i.positionalArguments[0] as String);
        });

        final _FailFlagSharedPrefsStore fallbackStorage =
            _FailFlagSharedPrefsStore();
        await fallbackStorage.init();
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              failLegacyLogin: true,
            );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            'p-flag': 'sym-p-flag',
          }),
        };
        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
          secureStorageIoTimeout: const Duration(milliseconds: 50),
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: stickyStore,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore.attachedKeyChain = liveKeyChain;

        final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final List<PairingInfo> livePairings = <PairingInfo>[
          PairingInfo(
            topic: 'p-flag',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: true,
          ),
        ];
        when(() => pairingStore.getAll()).thenAnswer((_) => livePairings);
        when(() => pairingStore.has(any())).thenAnswer(
          (Invocation i) => livePairings.any(
            (PairingInfo p) => p.topic == i.positionalArguments[0],
          ),
        );
        when(() => sessionStore.delete(any())).thenAnswer((Invocation i) async {
          activeSessions.remove(i.positionalArguments[0] as String);
        });

        bool failSessionPersist = true;
        when(() => sessionStore.persist()).thenAnswer((_) async {
          if (failSessionPersist) {
            throw StateError('sessionStore persist failed');
          }
        });
        final Completer<void> approveEntered = Completer<void>();
        final Completer<void> releaseApprove = Completer<void>();
        final Completer<void> deactivateEntered = Completer<void>();
        final Completer<void> releaseDeactivate = Completer<void>();
        final Completer<void> flagDeleteEntered = Completer<void>();
        final Completer<void> releaseFlagDelete = Completer<void>();
        addTearDown(() {
          if (!releaseApprove.isCompleted) {
            releaseApprove.complete();
          }
          if (!releaseDeactivate.isCompleted) {
            releaseDeactivate.complete();
          }
          if (!releaseFlagDelete.isCompleted) {
            releaseFlagDelete.complete();
          }
        });
        final SessionData racedSession = _buildSession(
          topic: 's-flag',
          pairingTopic: 'p-flag',
          selfPublicKey: 's-flag-pub',
        );
        when(
          () => walletKit.approveSession(
            id: 906,
            namespaces: any(named: 'namespaces'),
          ),
        ).thenAnswer((_) async {
          approveEntered.complete();
          await releaseApprove.future;
          activeSessions['s-flag'] = racedSession;
          return ApproveResponse(topic: 's-flag', session: racedSession);
        });
        when(() => pairing.disconnect(topic: 'p-flag')).thenAnswer((_) async {
          deactivateEntered.complete();
          await releaseDeactivate.future;
          await Future<void>.error(
            const ReownCoreError(code: 1, message: 'deactivation failed'),
          );
        });
        when(
          () => walletKit.disconnectSession(
            topic: 's-flag',
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((_) async {
          activeSessions.remove('s-flag');
          throw StateError('remote disconnect failed during flag retirement');
        });

        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => crypto.keyChain).thenReturn(liveKeyChain);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
          await liveKeyChain.init();
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();
        await service.startupSecureStorageRecoveryInFlight;
        expect(stickyStore.isUsingFallback, isTrue);

        // Write a fallback key so stickyStore is authoritative and writes
        // fallbackFlagKey (which retrySecureStorage() must later retire).
        await liveKeyChain.set('fallback-key', 'fallback-val');
        expect(
          fallbackStorage.has(StickyFallbackSecureStore.fallbackFlagKey),
          isTrue,
        );

        // Start an approval on p-flag while fallback mode is active.
        final ProposalData proposal = ProposalData(
          id: 906,
          expiry: now + 3600,
          relays: <Relay>[Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL)],
          proposer: const ConnectionMetadata(
            publicKey: 'pub-906',
            metadata: PairingMetadata(
              name: 'dApp',
              description: 'desc',
              url: 'https://example.com',
            ),
          ),
          requiredNamespaces: const <String, RequiredNamespace>{
            'zenon': RequiredNamespace(
              chains: <String>['zenon:1'],
              methods: <String>['znn_info'],
              events: <String>['addressChange'],
            ),
          },
          optionalNamespaces: const <String, RequiredNamespace>{},
          pairingTopic: 'p-flag',
        );
        final Future<ApproveResponse> approveFuture = service.approveSession(
          id: 906,
          namespaces: service.buildApprovedNamespaces(proposal),
          pairingTopic: 'p-flag',
        );
        final Future<void> approveExpectation = expectLater(
          approveFuture,
          throwsStateError,
        );
        await approveEntered.future.timeout(
          const Duration(seconds: 1),
          onTimeout: () => throw TimeoutException('approveEntered'),
        );

        // Now recover OS Keychain and pause retrySecureStorage() right at
        // fallbackFlagKey retirement.
        darwinFake.failLegacyLogin = false;
        fallbackStorage.onBeforeDelete = (String key) async {
          if (key == StickyFallbackSecureStore.fallbackFlagKey &&
              !flagDeleteEntered.isCompleted) {
            flagDeleteEntered.complete();
            await releaseFlagDelete.future;
          }
        };
        final Future<bool> retryFuture = service.retrySecureStorage();
        await flagDeleteEntered.future.timeout(
          const Duration(seconds: 1),
          onTimeout: () => throw TimeoutException('flagDeleteEntered'),
        );

        // While fallbackFlagKey deletion is paused, start deactivatePairing so
        // the in-flight approval aborts and its compensating disconnect fails.
        final Future<void> deactivateFuture = service.deactivatePairing(
          topic: 'p-flag',
        );
        final Future<void> deactivateExpectation = expectLater(
          deactivateFuture,
          throwsA(isA<ReownCoreError>()),
        );
        await deactivateEntered.future.timeout(
          const Duration(seconds: 1),
          onTimeout: () => throw TimeoutException('deactivateEntered'),
        );
        failMarkerWrites = true;
        releaseApprove.complete();
        await approveExpectation;
        releaseDeactivate.complete();
        await deactivateExpectation;

        // Release fallbackFlagKey deletion: cutover finishes, but
        // retrySecureStorage() MUST return false and keep the retry banner
        // visible because s-flag's cleanup is still pending!
        releaseFlagDelete.complete();
        expect(await retryFuture, isFalse);
        expect(stickyStore.isUsingFallback, isFalse);
        expect(service.isUsingInsecureFallbackStorage.value, isFalse);
        expect(service.hasPendingKeychainKeyDeletion.value, isTrue);

        // Once marker + sessionStore writes recover, if OS Keychain fails
        // again during the follow-up aborted-approval cleanup (so
        // liveKeyChain.persist() falls back to authoritative fallback and
        // returns normally), retrySecureStorage() MUST recheck
        // store.isUsingFallback and return false rather than claiming OS
        // Keychain was restored!
        final Completer<void> approveEntered2 = Completer<void>();
        final Completer<void> releaseApprove2 = Completer<void>();
        final Completer<void> deactivateEntered2 = Completer<void>();
        final Completer<void> releaseDeactivate2 = Completer<void>();
        final Completer<void> flagDeleteEntered2 = Completer<void>();
        final Completer<void> releaseFlagDelete2 = Completer<void>();
        addTearDown(() {
          if (!releaseApprove2.isCompleted) {
            releaseApprove2.complete();
          }
          if (!releaseDeactivate2.isCompleted) {
            releaseDeactivate2.complete();
          }
          if (!releaseFlagDelete2.isCompleted) {
            releaseFlagDelete2.complete();
          }
        });

        // Complete the first cleanup cleanly first.
        failMarkerWrites = false;
        failSessionPersist = false;
        expect(await service.retrySecureStorage(), isTrue);
        expect(service.hasPendingKeychainKeyDeletion.value, isFalse);

        // Fresh service in non-authoritative fallback: if follow-up cleanup
        // after cutover completes by falling back to authoritative fallback
        // (via liveKeyChain.persist() when OS Keychain fails again),
        // retrySecureStorage() MUST recheck store.isUsingFallback and return
        // false instead of falsely claiming OS Keychain was restored!
        final _FailFlagSharedPrefsStore fallbackStorage2 =
            _FailFlagSharedPrefsStore();
        await fallbackStorage2.init();
        final _MacOsServiceFakeSecureStorage darwinFake2 =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              failLegacyLogin: true,
            );
        darwinFake2.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            'p-flag': 'sym-p-flag',
          }),
        };
        final StickyFallbackSecureStore stickyStore2 =
            StickyFallbackSecureStore(
              fallbackStorage: fallbackStorage2,
              secureStorage: MacOsKeychainFallbackSecureStorage(
                delegate: darwinFake2,
                isMacOsOverride: true,
              ),
              secureStorageIoTimeout: const Duration(milliseconds: 50),
            );
        final GenericStore<String> liveKeyChain2 = GenericStore<String>(
          storage: stickyStore2,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore2.attachedKeyChain = liveKeyChain2;
        when(() => core.secureStorage).thenReturn(stickyStore2);
        when(() => crypto.keyChain).thenReturn(liveKeyChain2);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore2.init();
          await liveKeyChain2.init();
        });
        coreData.clear();
        activeSessions.clear();

        final Web3WalletService service2 = buildService();
        addTearDown(service2.onDispose);
        service2.create();
        await service2.init();
        await service2.startupSecureStorageRecoveryInFlight;
        await liveKeyChain2.set('fallback-key-2', 'fallback-val-2');
        expect(stickyStore2.isUsingNonAuthoritativeFallback, isTrue);

        final SessionData racedSession2 = _buildSession(
          topic: 's-flag-2',
          pairingTopic: 'p-flag',
          selfPublicKey: 's-flag-2-pub',
        );
        when(
          () => walletKit.approveSession(
            id: 909,
            namespaces: any(named: 'namespaces'),
          ),
        ).thenAnswer((_) async {
          approveEntered2.complete();
          await releaseApprove2.future;
          activeSessions['s-flag-2'] = racedSession2;
          return ApproveResponse(topic: 's-flag-2', session: racedSession2);
        });
        when(() => pairing.disconnect(topic: 'p-flag')).thenAnswer((_) async {
          deactivateEntered2.complete();
          await releaseDeactivate2.future;
          await Future<void>.error(
            const ReownCoreError(code: 1, message: 'deactivation failed'),
          );
        });
        bool disconnect2PersistCompleted = false;
        when(
          () => walletKit.disconnectSession(
            topic: 's-flag-2',
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((_) async {
          activeSessions.remove('s-flag-2');
          await liveKeyChain2.persist();
          disconnect2PersistCompleted = true;
        });

        final Future<ApproveResponse> approveFuture2 = service2.approveSession(
          id: 909,
          namespaces: service2.buildApprovedNamespaces(proposal),
          pairingTopic: 'p-flag',
        );
        final Future<void> approveExpectation2 = expectLater(
          approveFuture2,
          throwsStateError,
        );
        await approveEntered2.future.timeout(const Duration(seconds: 1));

        darwinFake2.failLegacyLogin = false;
        fallbackStorage2.onBeforeDelete = (String key) async {
          if (key == StickyFallbackSecureStore.fallbackFlagKey &&
              !flagDeleteEntered2.isCompleted) {
            flagDeleteEntered2.complete();
            await releaseFlagDelete2.future;
          }
        };
        final Future<bool> retryFuture2 = service2.retrySecureStorage();
        await flagDeleteEntered2.future.timeout(const Duration(seconds: 1));

        final Future<void> deactivateFuture2 = service2.deactivatePairing(
          topic: 'p-flag',
        );
        final Future<void> deactivateExpectation2 = expectLater(
          deactivateFuture2,
          throwsA(isA<ReownCoreError>()),
        );
        await deactivateEntered2.future.timeout(const Duration(seconds: 1));
        failMarkerWrites = true;
        releaseApprove2.complete();
        await approveExpectation2;
        releaseDeactivate2.complete();
        await deactivateExpectation2;

        expect(
          service2.pendingAbortedApprovalCleanupTopics,
          equals(<String>{'s-flag-2'}),
        );

        // Re-enable marker/session writes, but fail OS Keychain so the
        // post-cutover follow-up disconnectSession('s-flag-2') succeeds by
        // falling back to authoritative fallback via liveKeyChain2.persist()!
        failMarkerWrites = false;
        failSessionPersist = false;
        darwinFake2.failLegacyLogin = true;
        releaseFlagDelete2.complete();
        expect(await retryFuture2, isFalse);
        // Confirm follow-up cleanup itself completed cleanly, released s-flag-2
        // from the aborted-cleanup set, and cleared the session + marker before
        // checking that store.isUsingFallback drove the false return!
        expect(disconnect2PersistCompleted, isTrue);
        expect(service2.pendingAbortedApprovalCleanupTopics, isEmpty);
        expect(activeSessions.containsKey('s-flag-2'), isFalse);
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );
        expect(stickyStore2.isUsingFallback, isTrue);
        expect(service2.isUsingInsecureFallbackStorage.value, isTrue);
        expect(service2.hasPendingKeychainKeyDeletion.value, isFalse);

        // Once OS Keychain recovers again, a follow-up Retry restores OS
        // storage cleanly without touching s-flag-2 again (proving the aborted
        // cleanup no longer owned s-flag-2 after retryFuture2).
        clearInteractions(walletKit);
        clearInteractions(sessionStore);
        darwinFake2.failLegacyLogin = false;
        expect(await service2.retrySecureStorage(), isTrue);
        verifyNever(
          () => walletKit.disconnectSession(
            topic: 's-flag-2',
            reason: any(named: 'reason'),
          ),
        );
        verifyNever(() => sessionStore.delete('s-flag-2'));
        expect(stickyStore2.isUsingFallback, isFalse);
        expect(service2.isUsingInsecureFallbackStorage.value, isFalse);
        expect(service2.hasPendingKeychainKeyDeletion.value, isFalse);
      },
    );

    test(
      'overlapping deactivatePairing calls whose marker writes both fail roll '
      'back shared staging targets without deleting live keys on Retry, while '
      'preserving committed targets when one call succeeds',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _FailFlagSharedPrefsStore fallbackStorage =
            _FailFlagSharedPrefsStore();
        await fallbackStorage.init();
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              failLegacyLogin: true,
            );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            'p-overlap': 'sym-p-overlap',
            's-overlap': 'sym-s-overlap',
            's-overlap-pub': 'priv-s-overlap',
          }),
        };
        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
          secureStorageIoTimeout: const Duration(milliseconds: 50),
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: stickyStore,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore.attachedKeyChain = liveKeyChain;

        final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final List<PairingInfo> livePairings = <PairingInfo>[
          PairingInfo(
            topic: 'p-overlap',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: true,
          ),
        ];
        activeSessions['s-overlap'] = _buildSession(
          topic: 's-overlap',
          pairingTopic: 'p-overlap',
          selfPublicKey: 's-overlap-pub',
        );
        when(() => pairingStore.getAll()).thenAnswer((_) => livePairings);
        when(() => pairingStore.has(any())).thenAnswer(
          (Invocation i) => livePairings.any(
            (PairingInfo p) => p.topic == i.positionalArguments[0],
          ),
        );

        final Map<String, Map<String, dynamic>> coreData =
            <String, Map<String, dynamic>>{};
        final Completer<void> firstMarkerEntered = Completer<void>();
        final Completer<void> releaseFirstMarker = Completer<void>();
        addTearDown(() {
          if (!releaseFirstMarker.isCompleted) {
            releaseFirstMarker.complete();
          }
        });
        int markerSetCalls = 0;
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) => coreData.containsKey(i.positionalArguments[0]),
        );
        when(() => coreStorage.get(any())).thenAnswer(
          (Invocation i) => coreData[i.positionalArguments[0] as String],
        );
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          final String key = i.positionalArguments[0] as String;
          if (key == Web3WalletService.pendingResetStorageKey) {
            markerSetCalls++;
            if (markerSetCalls == 1) {
              firstMarkerEntered.complete();
              await releaseFirstMarker.future;
            }
            throw StateError('marker write failed #$markerSetCalls');
          }
          coreData[key] = Map<String, dynamic>.from(
            i.positionalArguments[1] as Map<String, dynamic>,
          );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          coreData.remove(i.positionalArguments[0] as String);
        });
        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => crypto.keyChain).thenReturn(liveKeyChain);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
          await liveKeyChain.init();
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();
        await service.startupSecureStorageRecoveryInFlight;
        expect(stickyStore.isUsingNonAuthoritativeFallback, isTrue);

        // Start two overlapping deactivatePairing calls on the same live
        // pairing; hold Call 1 inside its marker write so Call 2 joins the
        // same staging cohort, then fail BOTH marker writes.
        final Future<void> call1 = service.deactivatePairing(
          topic: 'p-overlap',
        );
        final Future<void> expectCall1 = expectLater(call1, throwsStateError);
        await firstMarkerEntered.future.timeout(const Duration(seconds: 1));

        final Future<void> call2 = service.deactivatePairing(
          topic: 'p-overlap',
        );
        final Future<void> expectCall2 = expectLater(call2, throwsStateError);
        await Future<void>.delayed(Duration.zero);

        releaseFirstMarker.complete();
        await expectCall1;
        await expectCall2;

        // Neither call reached SDK disconnect.
        verifyNever(() => pairing.disconnect(topic: 'p-overlap'));

        // Retry OS Keychain MUST NOT delete keys for the still-live pairing or
        // its cascaded session!
        darwinFake.failLegacyLogin = false;
        expect(await service.retrySecureStorage(), isTrue);
        expect(stickyStore.isUsingFallback, isFalse);
        expect(
          jsonDecode(
            darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                .macOsServiceName]!['${prefix}0.3//keychain']!,
          ),
          equals(<String, dynamic>{
            'p-overlap': 'sym-p-overlap',
            's-overlap': 'sym-s-overlap',
            's-overlap-pub': 'priv-s-overlap',
          }),
        );

        // Second subcase: Call 1 commits staging while overlapping Call 2's
        // marker write fails -> committedByAnyCall preserves Call 1's
        // committed targets so Retry still prunes deleted keys cleanly!
        final _FailFlagSharedPrefsStore fallbackStorage2 =
            _FailFlagSharedPrefsStore();
        await fallbackStorage2.init();
        darwinFake.failLegacyLogin = true;
        final StickyFallbackSecureStore stickyStore2 =
            StickyFallbackSecureStore(
              fallbackStorage: fallbackStorage2,
              secureStorage: MacOsKeychainFallbackSecureStorage(
                delegate: darwinFake,
                isMacOsOverride: true,
              ),
              secureStorageIoTimeout: const Duration(milliseconds: 50),
            );
        final GenericStore<String> liveKeyChain2 = GenericStore<String>(
          storage: stickyStore2,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore2.attachedKeyChain = liveKeyChain2;
        when(() => core.secureStorage).thenReturn(stickyStore2);
        when(() => crypto.keyChain).thenReturn(liveKeyChain2);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore2.init();
          await liveKeyChain2.init();
        });

        final Completer<void> commitMarkerEntered = Completer<void>();
        final Completer<void> releaseCommitMarker = Completer<void>();
        final Completer<void> disconnectGate = Completer<void>();
        addTearDown(() {
          if (!releaseCommitMarker.isCompleted) {
            releaseCommitMarker.complete();
          }
          if (!disconnectGate.isCompleted) {
            disconnectGate.complete();
          }
        });
        int markerWrites2 = 0;
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          final String key = i.positionalArguments[0] as String;
          if (key == Web3WalletService.pendingResetStorageKey) {
            markerWrites2++;
            if (markerWrites2 == 1) {
              commitMarkerEntered.complete();
              await releaseCommitMarker.future;
              coreData[key] = Map<String, dynamic>.from(
                i.positionalArguments[1] as Map<String, dynamic>,
              );
              return;
            }
            if (markerWrites2 == 2) {
              throw StateError('overlapping call 2 marker write failed');
            }
          }
          coreData[key] = Map<String, dynamic>.from(
            i.positionalArguments[1] as Map<String, dynamic>,
          );
        });
        when(() => pairing.disconnect(topic: 'p-overlap')).thenAnswer((
          _,
        ) async {
          await disconnectGate.future;
          livePairings.removeWhere((PairingInfo p) => p.topic == 'p-overlap');
          activeSessions.remove('s-overlap');
        });

        final Web3WalletService service2 = buildService();
        addTearDown(service2.onDispose);
        service2.create();
        await service2.init();
        await service2.startupSecureStorageRecoveryInFlight;
        expect(stickyStore2.isUsingNonAuthoritativeFallback, isTrue);

        // Block fallbackFlagKey writes during Call 1's post-disconnect
        // tombstone recording so Call 1 relies on its committed in-memory
        // transient deletion sets (which Call 2 MUST NOT wipe on failure).
        final Future<void> commitCall1 = service2.deactivatePairing(
          topic: 'p-overlap',
        );
        await commitMarkerEntered.future.timeout(const Duration(seconds: 1));
        final Future<void> failCall2 = service2.deactivatePairing(
          topic: 'p-overlap',
        );
        final Future<void> expectFailCall2 = expectLater(
          failCall2,
          throwsStateError,
        );
        await Future<void>.delayed(Duration.zero);

        fallbackStorage2.failFlagWrites = true;
        releaseCommitMarker.complete();
        await expectFailCall2;

        disconnectGate.complete();
        await commitCall1;

        fallbackStorage2.failFlagWrites = false;
        darwinFake.failLegacyLogin = false;
        expect(await service2.retrySecureStorage(), isTrue);
        expect(stickyStore2.isUsingFallback, isFalse);
        expect(
          jsonDecode(
            darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                .macOsServiceName]!['${prefix}0.3//keychain']!,
          ),
          isEmpty,
        );
      },
    );

    test(
      'retrySecureStorage revalidates orphaned unconfirmed deactivation once '
      'SDK pairings store recovers, preserving live pairings and pruning '
      'deleted pairings while keeping fullReset blocked',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _FailFlagSharedPrefsStore fallbackStorage =
            _FailFlagSharedPrefsStore();
        await fallbackStorage.init();
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              failLegacyLogin: true,
            );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            'p-live': 'sym-p-live',
            's-live': 'sym-s-live',
            's-live-pub': 'priv-s-live',
          }),
        };
        final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
          fallbackStorage: fallbackStorage,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
          secureStorageIoTimeout: const Duration(milliseconds: 50),
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: stickyStore,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        stickyStore.attachedKeyChain = liveKeyChain;

        final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final List<PairingInfo> livePairings = <PairingInfo>[
          PairingInfo(
            topic: 'p-live',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: true,
          ),
        ];
        activeSessions['s-live'] = _buildSession(
          topic: 's-live',
          pairingTopic: 'p-live',
          selfPublicKey: 's-live-pub',
        );
        bool failPairingQueries = false;
        when(() => pairingStore.getAll()).thenAnswer((_) {
          if (failPairingQueries) {
            throw StateError('pairings.getAll unavailable');
          }
          return livePairings;
        });
        when(() => pairingStore.has(any())).thenAnswer((Invocation i) {
          if (failPairingQueries) {
            throw StateError('pairings.has unavailable');
          }
          return livePairings.any(
            (PairingInfo p) => p.topic == i.positionalArguments[0],
          );
        });

        final Map<String, Map<String, dynamic>> coreData =
            <String, Map<String, dynamic>>{};
        when(() => coreStorage.has(any())).thenAnswer(
          (Invocation i) => coreData.containsKey(i.positionalArguments[0]),
        );
        when(() => coreStorage.get(any())).thenAnswer(
          (Invocation i) => coreData[i.positionalArguments[0] as String],
        );
        when(() => coreStorage.set(any(), any())).thenAnswer((
          Invocation i,
        ) async {
          coreData[i.positionalArguments[0] as String] =
              Map<String, dynamic>.from(
                i.positionalArguments[1] as Map<String, dynamic>,
              );
        });
        when(() => coreStorage.delete(any())).thenAnswer((Invocation i) async {
          coreData.remove(i.positionalArguments[0] as String);
        });
        when(() => core.secureStorage).thenReturn(stickyStore);
        when(() => crypto.keyChain).thenReturn(liveKeyChain);
        when(() => walletKit.init()).thenAnswer((_) async {
          await stickyStore.init();
          await liveKeyChain.init();
        });
        when(() => pairing.disconnect(topic: 'p-live')).thenAnswer((_) async {
          failPairingQueries = true;
          await Future<void>.error(
            const ReownCoreError(code: 1, message: 'disconnect failed'),
          );
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();
        await service.startupSecureStorageRecoveryInFlight;
        expect(stickyStore.isUsingNonAuthoritativeFallback, isTrue);

        // deactivatePairing fails while both pairing queries throw -> leaves
        // unconfirmed deactivation on disk without in-memory tombstone owner.
        await expectLater(
          service.deactivatePairing(topic: 'p-live'),
          throwsA(isA<ReownCoreError>()),
        );
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isTrue,
        );

        // While pairing queries still throw, Retry OS Keychain stays blocked!
        darwinFake.failLegacyLogin = false;
        expect(await service.retrySecureStorage(), isFalse);
        expect(stickyStore.isUsingFallback, isTrue);

        // Once pairing queries recover (and confirm p-live is still live),
        // Retry revalidates the orphaned unconfirmed deactivation, retires the
        // marker, cuts over to OS Keychain, and preserves p-live and s-live!
        failPairingQueries = false;
        expect(await service.retrySecureStorage(), isTrue);
        expect(stickyStore.isUsingFallback, isFalse);
        expect(
          coreData.containsKey(Web3WalletService.pendingResetStorageKey),
          isFalse,
        );
        expect(
          jsonDecode(
            darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                .macOsServiceName]!['${prefix}0.3//keychain']!,
          ),
          equals(<String, dynamic>{
            'p-live': 'sym-p-live',
            's-live': 'sym-s-live',
            's-live-pub': 'priv-s-live',
          }),
        );

        // Full reset marker must still keep Retry OS Keychain blocked!
        coreData[Web3WalletService.pendingResetStorageKey] = <String, dynamic>{
          'pending': true,
          'fullReset': true,
          'unconfirmedDeactivations': <String, dynamic>{
            'p-live': <String, dynamic>{},
          },
        };
        expect(await service.retrySecureStorage(), isFalse);
      },
    );

    test(
      'approveSession disconnects raced session via compensation path when '
      'pairing deactivation completes cleanly during SDK approveSession',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        const MethodChannel windowManagerChannel = MethodChannel(
          'window_manager',
        );
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(windowManagerChannel, (
              MethodCall call,
            ) async {
              if (call.method == 'isFocused' || call.method == 'isVisible') {
                return true;
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(windowManagerChannel, null);
        });

        final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final List<PairingInfo> livePairings = <PairingInfo>[
          PairingInfo(
            topic: 'p-raced',
            expiry: now + 3600,
            relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
            active: true,
          ),
        ];
        when(() => pairingStore.getAll()).thenAnswer((_) => livePairings);
        when(() => pairingStore.has(any())).thenAnswer(
          (Invocation i) => livePairings.any(
            (PairingInfo p) => p.topic == i.positionalArguments[0],
          ),
        );
        when(() => pairing.disconnect(topic: 'p-raced')).thenAnswer((_) async {
          livePairings.removeWhere((PairingInfo p) => p.topic == 'p-raced');
        });
        when(() => sessionStore.delete(any())).thenAnswer((Invocation i) async {
          activeSessions.remove(i.positionalArguments[0] as String);
        });
        when(() => sessionStore.persist()).thenAnswer((_) async {});

        final Completer<void> approveEntered = Completer<void>();
        final Completer<void> releaseApprove = Completer<void>();
        addTearDown(() {
          if (!releaseApprove.isCompleted) {
            releaseApprove.complete();
          }
        });
        final SessionData racedSession = _buildSession(
          topic: 's-raced',
          pairingTopic: 'p-raced',
          selfPublicKey: 's-raced-pub',
        );
        when(
          () => walletKit.approveSession(
            id: 950,
            namespaces: any(named: 'namespaces'),
          ),
        ).thenAnswer((_) async {
          approveEntered.complete();
          await releaseApprove.future;
          activeSessions['s-raced'] = racedSession;
          return ApproveResponse(topic: 's-raced', session: racedSession);
        });
        when(
          () => walletKit.disconnectSession(
            topic: 's-raced',
            reason: any(named: 'reason'),
          ),
        ).thenAnswer((_) async {
          activeSessions.remove('s-raced');
        });

        final Web3WalletService service = buildService();
        addTearDown(service.onDispose);
        service.create();
        await service.init();

        final ProposalData proposal = ProposalData(
          id: 950,
          expiry: now + 3600,
          relays: <Relay>[Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL)],
          proposer: const ConnectionMetadata(
            publicKey: 'proposer-key',
            metadata: PairingMetadata(
              name: 'Test dApp',
              description: 'Test',
              url: 'https://example.com',
            ),
          ),
          requiredNamespaces: const <String, RequiredNamespace>{
            'zenon': RequiredNamespace(
              chains: <String>['zenon:1'],
              methods: <String>['znn_info'],
              events: <String>['chainIdChange'],
            ),
          },
          optionalNamespaces: const <String, RequiredNamespace>{},
          pairingTopic: 'p-raced',
          generatedNamespaces: const <String, Namespace>{},
        );

        // Admit approveSession while p-raced is live, then let
        // deactivatePairing('p-raced') run to completion (clearing sweep and
        // marker state without bumping _resetGeneration) before SDK
        // approveSession returns!
        final Future<ApproveResponse> approveFuture = service.approveSession(
          id: 950,
          namespaces: service.buildApprovedNamespaces(proposal),
          pairingTopic: 'p-raced',
        );
        final Future<void> approveExpectation = expectLater(
          approveFuture,
          throwsStateError,
        );
        await approveEntered.future.timeout(const Duration(seconds: 1));

        await service.deactivatePairing(topic: 'p-raced');
        expect(livePairings, isEmpty);

        releaseApprove.complete();
        await approveExpectation;

        verify(
          () => walletKit.disconnectSession(
            topic: 's-raced',
            reason: any(named: 'reason'),
          ),
        ).called(1);
        expect(activeSessions.containsKey('s-raced'), isFalse);
        expect(service.pendingAbortedApprovalCleanupTopics, isEmpty);
      },
    );

    test(
      'unsigned macOS unlock defaults silently to per-wallet encrypted store '
      '(no legacy login Keychain prompts, no warning notification) and '
      'isolates lock/switch/rekey/delete and signed DPK upgrade',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_service_lifecycle_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        const String walletB = 'z1qzlytaqdahg5t02nz5096frflfv7dm3y7yxmg7';
        final List<int> keyA = List<int>.generate(32, (int i) => i + 5);
        final List<int> keyARotated = List<int>.generate(
          32,
          (int i) => 240 - i,
        );
        final List<int> keyB = List<int>.generate(32, (int i) => 90 + i);

        final List<WalletNotification> emittedNotifications =
            <WalletNotification>[];
        final _MockNotificationsBloc notificationsBloc =
            _MockNotificationsBloc();
        when(() => notificationsBloc.addNotification(any())).thenAnswer((
          Invocation inv,
        ) async {
          final WalletNotification? n =
              inv.positionalArguments.first as WalletNotification?;
          if (n != null) {
            emittedNotifications.add(n);
          }
        });
        if (sl.isRegistered<NotificationsBloc>()) {
          await sl.unregister<NotificationsBloc>();
        }
        sl.registerSingleton<NotificationsBloc>(notificationsBloc);
        addTearDown(() async {
          if (sl.isRegistered<NotificationsBloc>()) {
            await sl.unregister<NotificationsBloc>();
          }
        });

        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              failLegacyLogin: true,
            );

        ReownWalletKit buildOfflineWalletKit(IReownCore builtCore) {
          (builtCore as ReownCore).relayClient = relayClient;
          final _MockWalletKit kit = _MockWalletKit();
          final _MockSessionStore localSessionStore = _MockSessionStore();
          when(() => kit.core).thenReturn(builtCore);
          when(() => kit.pairings).thenReturn(builtCore.pairing.getStore());
          when(() => kit.sessions).thenReturn(localSessionStore);
          when(
            () => localSessionStore.onSync,
          ).thenReturn(Event<StoreSyncEvent>());
          when(localSessionStore.getAll).thenReturn(<SessionData>[]);
          when(localSessionStore.persist).thenAnswer((_) async {});
          when(() => localSessionStore.delete(any())).thenAnswer((_) async {});
          when(kit.getActiveSessions).thenReturn(<String, SessionData>{});
          when(
            () => kit.registerEventEmitter(
              chainId: any(named: 'chainId'),
              event: any(named: 'event'),
            ),
          ).thenReturn(null);
          when(
            () => kit.registerRequestHandler(
              chainId: any(named: 'chainId'),
              method: any(named: 'method'),
              handler: any(named: 'handler'),
            ),
          ).thenReturn(null);
          when(
            () => kit.registerAccount(
              chainId: any(named: 'chainId'),
              accountAddress: any(named: 'accountAddress'),
            ),
          ).thenReturn(null);
          when(
            () => kit.onSessionProposal,
          ).thenReturn(Event<SessionProposalEvent>());
          when(() => kit.onSessionConnect).thenReturn(Event<SessionConnect>());
          when(
            () => kit.onSessionRequest,
          ).thenReturn(Event<SessionRequestEvent>());
          when(
            () => kit.onSessionProposalError,
          ).thenReturn(Event<SessionProposalErrorEvent>());
          when(() => kit.onSessionDelete).thenReturn(Event<SessionDelete>());
          when(() => kit.onSessionExpire).thenReturn(Event<SessionExpire>());
          when(kit.init).thenAnswer((_) async {
            await builtCore.storage.init();
            await builtCore.secureStorage.init();
            await builtCore.crypto.init();
            await builtCore.expirer.init();
            await builtCore.pairing.getStore().init();
          });
          return kit;
        }

        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        addTearDown(service.onDispose);

        // Before unlock: locked state, no insecure fallback warning.
        expect(service.activeWalletId, isNull);
        expect(service.isUsingInsecureFallbackStorage.value, isFalse);

        // 1. Unlock Wallet A on unsigned macOS (-34018) and run init().
        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          startBackgroundInit: false,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: buildOfflineWalletKit,
        );
        await service.init();
        await service.startupSecureStorageRecoveryInFlight;
        await service.getWeb3Wallet().core.secureStorage.set(
          '0.3//keychain',
          <String, dynamic>{'topic-a': 'secret-symkey-a'},
        );

        expect(service.activeWalletId, walletA);
        expect(darwinFake.recordedLegacyWrites, isEmpty);
        expect(darwinFake.legacyLoginEntries, isEmpty);
        expect(service.isUsingInsecureFallbackStorage.value, isFalse);
        expect(emittedNotifications, isEmpty);

        // 2. Soft-lock Wallet A -> activeWalletId cleared in memory, persisted
        // encrypted file remains on disk.
        await service.lockWalletSession();
        expect(service.activeWalletId, isNull);
        expect(
          EncryptedWalletConnectStore.storeFileForWallet(
            walletA,
            cacheDirectory: tempDir,
          ).existsSync(),
          isTrue,
        );

        // 3. Switch to Wallet B -> isolated from Wallet A.
        await service.unlockForWallet(
          walletId: walletB,
          encryptionKey: keyB,
          cacheDirectory: tempDir,
          startBackgroundInit: false,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: buildOfflineWalletKit,
        );
        await service.init();
        await service.startupSecureStorageRecoveryInFlight;
        final Map<String, dynamic>? walletBKeychain = service
            .getWeb3Wallet()
            .core
            .secureStorage
            .get('0.3//keychain');
        expect(walletBKeychain?.containsKey('topic-a') ?? false, isFalse);
        await service.getWeb3Wallet().core.secureStorage.set(
          '0.3//keychain',
          <String, dynamic>{'topic-b': 'secret-symkey-b'},
        );

        // 4. Switch back to Wallet A -> restores Wallet A's encrypted keys,
        // then rotate Wallet A's password key via 2-phase rekey.
        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          startBackgroundInit: false,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: buildOfflineWalletKit,
        );
        await service.init();
        await service.startupSecureStorageRecoveryInFlight;
        expect(
          service.getWeb3Wallet().core.secureStorage.get('0.3//keychain'),
          equals(<String, dynamic>{'topic-a': 'secret-symkey-a'}),
        );

        await service.beginRekeyActiveWalletStore(
          oldEncryptionKey: keyA,
          newEncryptionKey: keyARotated,
        );
        await service.commitRekeyActiveWalletStore();
        await service.lockWalletSession();

        // Re-unlock Wallet A with rotated key.
        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyARotated,
          cacheDirectory: tempDir,
          startBackgroundInit: false,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: buildOfflineWalletKit,
        );
        await service.init();
        await service.startupSecureStorageRecoveryInFlight;
        expect(
          service.getWeb3Wallet().core.secureStorage.get('0.3//keychain'),
          equals(<String, dynamic>{'topic-a': 'secret-symkey-a'}),
        );

        // 5. Reset/delete Wallet A -> deletes Wallet A's encrypted store and
        // locks Wallet A while preserving Wallet B's encrypted store intact.
        await service.deleteWalletStore(
          walletA,
          cacheDirectory: tempDir,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
        );

        expect(service.activeWalletId, isNull);
        expect(
          EncryptedWalletConnectStore.storeFileForWallet(
            walletA,
            cacheDirectory: tempDir,
          ).existsSync(),
          isFalse,
        );
        expect(
          EncryptedWalletConnectStore.storeFileForWallet(
            walletB,
            cacheDirectory: tempDir,
          ).existsSync(),
          isTrue,
        );
      },
    );

    test(
      'unlockForWallet fails closed without blocking unlock or falling back '
      'to plaintext when opening the encrypted store hits an I/O error',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_io_fail_unlock_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        final List<int> keyA = List<int>.generate(32, (int i) => i + 1);
        // Point cacheDirectory at a regular file so encryptedStore.init() hits
        // a deterministic FileSystemException across all platforms.
        final File blockingFile = File(
          '${tempDir.path}${Platform.pathSeparator}blocked_cache_dir',
        )..writeAsStringSync('not-a-directory');
        final Directory blockedCacheDir = Directory(blockingFile.path);

        final _MockNotificationsBloc notificationsBloc =
            _MockNotificationsBloc();
        final List<WalletNotification> emittedNotifications =
            <WalletNotification>[];
        when(() => notificationsBloc.addNotification(any())).thenAnswer((
          Invocation inv,
        ) async {
          final WalletNotification? n =
              inv.positionalArguments.first as WalletNotification?;
          if (n != null) {
            emittedNotifications.add(n);
          }
        });
        if (sl.isRegistered<NotificationsBloc>()) {
          await sl.unregister<NotificationsBloc>();
        }
        sl.registerSingleton<NotificationsBloc>(notificationsBloc);
        addTearDown(() async {
          if (sl.isRegistered<NotificationsBloc>()) {
            await sl.unregister<NotificationsBloc>();
          }
        });

        bool builderCalled = false;
        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        addTearDown(service.onDispose);

        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: blockedCacheDir,
          startBackgroundInit: false,
          walletKitBuilder: (IReownCore core) {
            builderCalled = true;
            return DesktopSigningWalletKit(
              core: core,
              metadata: const PairingMetadata(
                name: 'Test',
                description: 'Test',
                url: 'https://example.invalid',
              ),
            );
          },
        );

        expect(builderCalled, isFalse);
        expect(service.activeWalletId, isNull);
        expect(service.isUsingInsecureFallbackStorage.value, isFalse);
        expect(
          emittedNotifications.any(
            (WalletNotification n) => n.title == 'WalletConnect unavailable',
          ),
          isTrue,
        );
      },
    );

    test(
      'unlockForWallet closes locally owned encrypted store if onDispose() '
      'wins the race while store init is in flight',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_dispose_race_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        final List<int> keyA = List<int>.generate(32, (int i) => i + 1);
        final SharedPrefsStores legacyPrefs = SharedPrefsStores(
          memoryStore: true,
        );
        await legacyPrefs.init();
        await legacyPrefs.set('0.3//keychain', <String, dynamic>{
          'topic-race': 'symkey-race',
        });

        final Completer<void> scrubEntered = Completer<void>();
        final Completer<void> releaseScrub = Completer<void>();
        bool builderCalled = false;

        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );

        final Future<void> unlockFuture = service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          allowLegacyPlaintextMigration: true,
          startBackgroundInit: false,
          legacyPrefsStoreOverride: legacyPrefs,
          legacyScrubberOverride: ({required bool reloadPrefs}) async {
            if (!scrubEntered.isCompleted) {
              scrubEntered.complete();
            }
            await releaseScrub.future;
            return true;
          },
          walletKitBuilder: (IReownCore core) {
            builderCalled = true;
            return DesktopSigningWalletKit(
              core: core,
              metadata: const PairingMetadata(
                name: 'Test',
                description: 'Test',
                url: 'https://example.invalid',
              ),
            );
          },
        );

        await scrubEntered.future;
        await service.onDispose();
        releaseScrub.complete();
        await unlockFuture;

        expect(builderCalled, isFalse);
        expect(service.activeWalletId, isNull);
      },
    );

    test(
      'deleteWalletStore persists pending OS keychain purge on non-entitlement '
      'error, exposes pending status, and drains on retrySecureStorage',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_pending_os_purge_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        const String walletB = 'z1qzlytaqdahg5t02nz5096frflfv7dm3y7yxmg7';
        final List<int> keyA = List<int>.generate(32, (int i) => i + 1);

        final EncryptedWalletConnectStore storeA = EncryptedWalletConnectStore(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
        );
        await storeA.init();
        await storeA.set('0.3//session', <String, dynamic>{'w': 'A'});
        await storeA.close();

        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(dpkEntitled: true);
        final Map<String, String> dpkBucket = darwinFake.dataProtectionEntries
            .putIfAbsent(
              AppleOptions.defaultAccountName,
              () => <String, String>{},
            );
        const String keyAEntry =
            'wc_wallet_$walletA:${ReownConstants.CORE_STORAGE_PREFIX}'
            '0.3//keychain';
        const String keyBEntry =
            'wc_wallet_$walletB:${ReownConstants.CORE_STORAGE_PREFIX}'
            '0.3//keychain';
        dpkBucket[keyAEntry] = '{"topic-a":"symkey-a"}';
        dpkBucket[keyBEntry] = '{"topic-b":"symkey-b"}';

        // Simulate locked keychain (-25308) during deleteWalletStore.
        darwinFake.dpkErrorOverride = PlatformException(
          code: 'Unexpected security result code',
          message: 'Code: -25308, Message: User interaction is not allowed.',
          details: -25308,
        );

        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        addTearDown(service.onDispose);

        await service.deleteWalletStore(
          walletA,
          cacheDirectory: tempDir,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
        );

        // Local `.enc` file deleted, pending marker persisted, warning
        // surfaced, and Wallet A's OS keychain key still tracked for cleanup.
        expect(storeA.storeFile.existsSync(), isFalse);
        final File pendingMarker = File(
          '${tempDir.path}${Platform.pathSeparator}'
          'wc_pending_os_purges.json',
        );
        expect(pendingMarker.existsSync(), isTrue);
        expect(service.hasPendingKeychainKeyDeletion.value, isTrue);
        expect(dpkBucket.containsKey(keyAEntry), isTrue);

        // Once keychain unlocks, retrySecureStorage drains Wallet A's pending
        // OS keychain purge while leaving Wallet B untouched.
        darwinFake.dpkErrorOverride = null;
        expect(await service.retrySecureStorage(), isTrue);
        expect(dpkBucket.containsKey(keyAEntry), isFalse);
        expect(dpkBucket.containsKey(keyBEntry), isTrue);
        expect(pendingMarker.existsSync(), isFalse);
        expect(service.hasPendingKeychainKeyDeletion.value, isFalse);
      },
    );

    test(
      'rekey transaction blocks lockWalletSession until commit/rollback and '
      'fails closed on mismatched walletId or missing active store',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_rekey_lock_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        const String walletB = 'z1qzlytaqdahg5t02nz5096frflfv7dm3y7yxmg7';
        final List<int> keyA = List<int>.generate(32, (int i) => i + 1);
        final List<int> keyARotated = List<int>.generate(
          32,
          (int i) => i + 50,
        );

        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              failLegacyLogin: true,
            );
        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        addTearDown(service.onDispose);

        // Locked service must fail closed on all rekey lifecycle calls.
        await expectLater(
          service.beginRekeyActiveWalletStore(
            oldEncryptionKey: keyA,
            newEncryptionKey: keyARotated,
            expectedWalletId: walletA,
          ),
          throwsStateError,
        );
        await expectLater(
          service.commitRekeyActiveWalletStore(),
          throwsStateError,
        );
        await expectLater(
          service.rollbackRekeyActiveWalletStore(keyA),
          throwsStateError,
        );

        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          startBackgroundInit: false,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );

        // Mismatched walletId fails closed.
        await expectLater(
          service.beginRekeyActiveWalletStore(
            oldEncryptionKey: keyA,
            newEncryptionKey: keyARotated,
            expectedWalletId: walletB,
          ),
          throwsStateError,
        );

        // While rekey is active, lockWalletSession() waits instead of tearing
        // down the store underneath the password rotation.
        await service.beginRekeyActiveWalletStore(
          oldEncryptionKey: keyA,
          newEncryptionKey: keyARotated,
          expectedWalletId: walletA,
        );
        bool lockCompleted = false;
        final Future<void> lockFuture = service.lockWalletSession().then((_) {
          lockCompleted = true;
        });
        await Future<void>.delayed(const Duration(milliseconds: 25));
        expect(lockCompleted, isFalse);
        expect(service.activeWalletId, walletA);

        await service.commitRekeyActiveWalletStore();
        await lockFuture;
        expect(lockCompleted, isTrue);
        expect(service.activeWalletId, isNull);
      },
    );

    test(
      'disconnectEverything() while locked preserves per-wallet stores, while '
      'purgeAllWalletStores() wipes all stores and OS keychain namespace '
      'without starting the relay (and retries on OS failure)',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_global_purge_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        const String walletB = 'z1qzlytaqdahg5t02nz5096frflfv7dm3y7yxmg7';
        final List<int> keyA = List<int>.generate(32, (int i) => i + 1);
        final List<int> keyB = List<int>.generate(32, (int i) => i + 90);

        final EncryptedWalletConnectStore storeA = EncryptedWalletConnectStore(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
        );
        final EncryptedWalletConnectStore storeB = EncryptedWalletConnectStore(
          walletId: walletB,
          encryptionKey: keyB,
          cacheDirectory: tempDir,
        );
        await storeA.init();
        await storeB.init();
        await storeA.set('0.3//session', <String, dynamic>{'w': 'A'});
        await storeB.set('0.3//session', <String, dynamic>{'w': 'B'});
        await storeA.close();
        await storeB.close();

        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(dpkEntitled: true);
        final Map<String, String> dpkBucket = darwinFake.dataProtectionEntries
            .putIfAbsent(
              AppleOptions.defaultAccountName,
              () => <String, String>{},
            );
        const String keyAEntry =
            'wc_wallet_$walletA:${ReownConstants.CORE_STORAGE_PREFIX}'
            '0.3//keychain';
        const String keyBEntry =
            'wc_wallet_$walletB:${ReownConstants.CORE_STORAGE_PREFIX}'
            '0.3//keychain';
        const String legacyEntry =
            '${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain';
        dpkBucket[keyAEntry] = '{"a":"1"}';
        dpkBucket[keyBEntry] = '{"b":"2"}';
        dpkBucket[legacyEntry] = '{"legacy":"3"}';
        dpkBucket['unrelated_app_key'] = 'keep-me';

        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        addTearDown(service.onDispose);

        // Calling disconnectEverything() while locked must NOT sweep any
        // per-wallet `.enc` files or OS keychain entries.
        await service.disconnectEverything();
        expect(storeA.storeFile.existsSync(), isTrue);
        expect(storeB.storeFile.existsSync(), isTrue);
        expect(dpkBucket.containsKey(keyAEntry), isTrue);
        expect(dpkBucket.containsKey(keyBEntry), isTrue);

        // Inject transient OS keychain failure during full purge -> `.enc`
        // files are wiped, full purge marker is persisted, warning surfaced.
        darwinFake.dpkErrorOverride = PlatformException(
          code: 'Unexpected security result code',
          message: 'Code: -25308, Message: User interaction is not allowed.',
          details: -25308,
        );
        await service.purgeAllWalletStores(
          cacheDirectory: tempDir,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          legacyScrubberOverride: ({required bool reloadPrefs}) async => true,
        );
        expect(storeA.storeFile.existsSync(), isFalse);
        expect(storeB.storeFile.existsSync(), isFalse);
        expect(service.hasPendingKeychainKeyDeletion.value, isTrue);
        expect(dpkBucket.containsKey(keyAEntry), isTrue);

        // Once OS keychain unlocks, retrySecureStorage drains the full purge,
        // removes all `wc_wallet_*` and `wc@2:core:*` entries without touching
        // unrelated keys, and clears the warning.
        darwinFake.dpkErrorOverride = null;
        expect(await service.retrySecureStorage(), isTrue);
        expect(dpkBucket.containsKey(keyAEntry), isFalse);
        expect(dpkBucket.containsKey(keyBEntry), isFalse);
        expect(dpkBucket.containsKey(legacyEntry), isFalse);
        expect(dpkBucket['unrelated_app_key'], 'keep-me');
        expect(service.hasPendingKeychainKeyDeletion.value, isFalse);
      },
    );

    test(
      'retrySecureStorage retries active encrypted store pending plaintext '
      'cleanup even when _wcClient is null (missing projectId)',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_no_client_scrub_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        final List<int> keyA = List<int>.generate(32, (int i) => i + 1);
        final SharedPrefsStores legacyPrefs = SharedPrefsStores(
          memoryStore: true,
        );
        await legacyPrefs.init();
        await legacyPrefs.set('0.3//keychain', <String, dynamic>{
          'topic-no-client': 'symkey-no-client',
        });

        bool allowScrub = false;
        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        addTearDown(service.onDispose);

        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          allowLegacyPlaintextMigration: true,
          startBackgroundInit: false,
          projectIdOverride: '',
          legacyPrefsStoreOverride: legacyPrefs,
          legacyScrubberOverride: ({required bool reloadPrefs}) async =>
              allowScrub,
        );

        expect(service.activeWalletId, walletA);
        expect(service.hasPendingKeychainKeyDeletion.value, isTrue);
        expect(await service.retrySecureStorage(), isFalse);

        allowScrub = true;
        expect(await service.retrySecureStorage(), isTrue);
        expect(service.hasPendingKeychainKeyDeletion.value, isFalse);
      },
    );

    test(
      'deleteWalletStore retains failed OS purge in memory when marker '
      'persistence fails, and concurrent purge recorded during an in-flight '
      'drain is never overwritten by the stale drain',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_purge_race_and_marker_fail_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        const String walletB = 'z1qzlytaqdahg5t02nz5096frflfv7dm3y7yxmg7';
        const String keyAEntry =
            'wc_wallet_$walletA:${ReownConstants.CORE_STORAGE_PREFIX}'
            '0.3//keychain';
        const String keyBEntry =
            'wc_wallet_$walletB:${ReownConstants.CORE_STORAGE_PREFIX}'
            '0.3//keychain';

        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(dpkEntitled: true);
        final Map<String, String> dpkBucket = darwinFake.dataProtectionEntries
            .putIfAbsent(
              AppleOptions.defaultAccountName,
              () => <String, String>{},
            );
        dpkBucket[keyAEntry] = '{"a":"1"}';
        dpkBucket[keyBEntry] = '{"b":"2"}';

        // 1. Force BOTH OS delete AND marker rename failure (directory at
        // marker path -> EISDIR on rename).
        final Directory blockingMarkerDir = Directory(
          '${tempDir.path}${Platform.pathSeparator}wc_pending_os_purges.json',
        )..createSync(recursive: true);
        darwinFake.dpkDeleteErrorOverride = PlatformException(
          code: 'Unexpected security result code',
          message: 'Code: -25308, Message: User interaction is not allowed.',
          details: -25308,
        );

        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        addTearDown(service.onDispose);

        final LegacyWalletConnectCleanupStatus unpersistedScopedStatus =
            await service.deleteWalletStore(
              walletA,
              cacheDirectory: tempDir,
              secureStorageOverride: MacOsKeychainFallbackSecureStorage(
                delegate: darwinFake,
                isMacOsOverride: true,
                allowLegacyLoginKeychain: false,
              ),
            );
        expect(
          unpersistedScopedStatus,
          LegacyWalletConnectCleanupStatus.inMemoryRetryOnly,
        );
        expect(service.hasPendingKeychainKeyDeletion.value, isTrue);

        // Remove blocking marker dir, allow Wallet A's delete to enter and
        // pause so Wallet B's failed delete records concurrently during drain.
        blockingMarkerDir.deleteSync(recursive: true);
        final Completer<void> walletADeleteEntered = Completer<void>();
        final Completer<void> releaseWalletADelete = Completer<void>();
        bool failWalletBDelete = true;
        darwinFake
          ..dpkDeleteErrorOverride = null
          ..onDpkDelete = (String key) async {
            if (key == keyAEntry) {
              if (!walletADeleteEntered.isCompleted) {
                walletADeleteEntered.complete();
              }
              await releaseWalletADelete.future;
            } else if (key == keyBEntry && failWalletBDelete) {
              throw PlatformException(
                code: 'Unexpected security result code',
                message:
                    'Code: -25308, Message: User interaction is not allowed.',
                details: -25308,
              );
            }
          };

        final Future<bool> firstRetry = service.retrySecureStorage();
        await walletADeleteEntered.future;

        // While Wallet A's drain is in flight, Wallet B's deletion fails and
        // records Wallet B in the marker.
        await service.deleteWalletStore(
          walletB,
          cacheDirectory: tempDir,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
        );

        releaseWalletADelete.complete();
        expect(await firstRetry, isFalse);
        expect(dpkBucket.containsKey(keyAEntry), isFalse);
        expect(dpkBucket.containsKey(keyBEntry), isTrue);
        expect(service.hasPendingKeychainKeyDeletion.value, isTrue);

        // Next retry drains Wallet B cleanly.
        failWalletBDelete = false;
        expect(await service.retrySecureStorage(), isTrue);
        expect(dpkBucket.containsKey(keyBEntry), isFalse);
        expect(service.hasPendingKeychainKeyDeletion.value, isFalse);
      },
    );

    test(
      'upgraded unsigned macOS install migrates pre-upgrade legacy login '
      'Keychain transport keys once into EncryptedWalletConnectStore without '
      'prompting on subsequent unlocks',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_legacy_login_upgrade_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        final List<int> keyA = List<int>.generate(32, (int i) => i + 1);
        final SharedPrefsStores legacyPrefs = SharedPrefsStores(
          memoryStore: true,
        );
        await legacyPrefs.init();
        await legacyPrefs.set('0.3//session', <String, dynamic>{
          'topic-legacy': <String, dynamic>{'topic': 'topic-legacy'},
        });

        int legacyReadCount = 0;
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(dpkEntitled: false)
              ..onLegacyRead = (_) async {
                legacyReadCount++;
              };
        final Map<String, String> legacyBucket = darwinFake.legacyLoginEntries
            .putIfAbsent(
              MacOsKeychainFallbackSecureStorage.macOsServiceName,
              () => <String, String>{},
            );
        const String legacyKeyChainKey =
            '${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain';
        legacyBucket[legacyKeyChainKey] =
            '{"topic-legacy":"symkey-from-login"}';

        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        addTearDown(service.onDispose);

        // 1. Upgrade unlock: migrates legacy login Keychain transport keys once
        // into EncryptedWalletConnectStore and deletes the legacy copy.
        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          allowLegacyPlaintextMigration: true,
          startBackgroundInit: false,
          legacyPrefsStoreOverride: legacyPrefs,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        await service.legacyLoginKeychainMigrationInFlight;

        expect(legacyReadCount, greaterThan(0));
        expect(legacyBucket.containsKey(legacyKeyChainKey), isFalse);
        expect(
          service.activeEncryptedStore?.get('0.3//keychain'),
          <String, dynamic>{'topic-legacy': 'symkey-from-login'},
        );
        await service.lockWalletSession();

        // 2. Subsequent unlock: ZERO legacy login Keychain reads or prompts.
        legacyReadCount = 0;
        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          allowLegacyPlaintextMigration: true,
          startBackgroundInit: false,
          legacyPrefsStoreOverride: legacyPrefs,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        expect(service.legacyLoginKeychainMigrationInFlight, isNull);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await service.legacyLoginKeychainMigrationInFlight;
        expect(legacyReadCount, 0);
        expect(
          service.activeEncryptedStore?.get('0.3//keychain'),
          <String, dynamic>{'topic-legacy': 'symkey-from-login'},
        );
      },
    );

    test(
      'unlockForWallet blocks OS namespace access for a wallet covered by an '
      'unresolved purge without blocking wallet access or unrelated wallets',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_purge_gated_unlock_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        const String walletB = 'z1qzlytaqdahg5t02nz5096frflfv7dm3y7yxmg7';
        final List<int> keyA = List<int>.generate(32, (int i) => i + 1);
        final List<int> keyB = List<int>.generate(32, (int i) => i + 50);
        const String keyAEntry =
            'wc_wallet_$walletA:${ReownConstants.CORE_STORAGE_PREFIX}'
            '0.3//keychain';
        const String keyBEntry =
            'wc_wallet_$walletB:${ReownConstants.CORE_STORAGE_PREFIX}'
            '0.3//keychain';

        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(dpkEntitled: true);
        final Map<String, String> dpkBucket = darwinFake.dataProtectionEntries
            .putIfAbsent(
              AppleOptions.defaultAccountName,
              () => <String, String>{},
            );
        dpkBucket[keyAEntry] = '{"erased-topic":"must-not-resurrect"}';
        dpkBucket[keyBEntry] = '{"wallet-b-topic":"wallet-b-symkey"}';

        // Deletes fail while reads still work: Wallet A's purge stays pending.
        darwinFake.dpkDeleteErrorOverride = PlatformException(
          code: 'Unexpected security result code',
          message: 'Code: -25308, Message: User interaction is not allowed.',
          details: -25308,
        );

        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        addTearDown(service.onDispose);

        await service.deleteWalletStore(
          walletA,
          cacheDirectory: tempDir,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
        );

        // Unlock Wallet A while its purge is unresolved: wallet unlocks cleanly
        // on encrypted storage, NEVER reads erased OS keychain entry.
        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          startBackgroundInit: false,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        await service.getWeb3Wallet().core.secureStorage.init();
        expect(
          service.getWeb3Wallet().core.secureStorage.has('0.3//keychain'),
          isFalse,
        );
        expect(service.hasPendingKeychainKeyDeletion.value, isTrue);

        // Unlock unrelated Wallet B: NOT blocked by Wallet A's pending purge!
        await service.unlockForWallet(
          walletId: walletB,
          encryptionKey: keyB,
          cacheDirectory: tempDir,
          startBackgroundInit: false,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        await service.getWeb3Wallet().core.secureStorage.init();
        expect(
          service.getWeb3Wallet().core.secureStorage.get('0.3//keychain'),
          equals(<String, dynamic>{'wallet-b-topic': 'wallet-b-symkey'}),
        );
      },
    );

    test(
      'lockWalletSession rechecks rekey gate under session mutex during '
      'in-flight beginRekey, and onDispose during beginRekey never publishes '
      'a stale gate',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_rekey_mutex_dispose_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        final List<int> keyA = List<int>.generate(32, (int i) => i + 1);
        final List<int> keyARotated = List<int>.generate(
          32,
          (int i) => i + 50,
        );

        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              failLegacyLogin: true,
            );
        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        addTearDown(service.onDispose);

        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          startBackgroundInit: false,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        await service.activeEncryptedStore!.set(
          '0.3//session',
          <String, dynamic>{'v': '1'},
        );

        // 1. Start beginRekey and immediately queue lockWalletSession() before
        // beginRekey finishes publishing _activeRekeyDone.
        final Future<void> beginFuture = service.beginRekeyActiveWalletStore(
          oldEncryptionKey: keyA,
          newEncryptionKey: keyARotated,
          expectedWalletId: walletA,
        );
        bool lockCompleted = false;
        final Future<void> lockFuture = service.lockWalletSession().then((_) {
          lockCompleted = true;
        });

        await beginFuture;
        await Future<void>.delayed(const Duration(milliseconds: 25));
        expect(lockCompleted, isFalse);
        expect(service.activeWalletId, walletA);

        await service.commitRekeyActiveWalletStore();
        await lockFuture;
        expect(lockCompleted, isTrue);

        // 2. Disposal racing with in-flight beginRekey fails closed and never
        // leaves a stale rekey gate that blocks later lock/unlock calls.
        final Web3WalletService disposingService = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        await disposingService.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyARotated,
          cacheDirectory: tempDir,
          startBackgroundInit: false,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );

        final Future<void> racedBegin = disposingService
            .beginRekeyActiveWalletStore(
              oldEncryptionKey: keyARotated,
              newEncryptionKey: keyA,
              expectedWalletId: walletA,
            );
        await disposingService.onDispose();
        await expectLater(racedBegin, throwsStateError);
        // Must return promptly instead of deadlocking on a stale gate.
        await disposingService.lockWalletSession();
      },
    );

    test(
      'transient locked legacy login Keychain read (-25308) keeps wallet '
      'eligible for import on later unlock even after Reown writes a fresh '
      'CLIENT_SEED',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_legacy_login_locked_retry_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        final List<int> keyA = List<int>.generate(32, (int i) => i + 1);
        final SharedPrefsStores legacyPrefs = SharedPrefsStores(
          memoryStore: true,
        );
        await legacyPrefs.init();
        await legacyPrefs.set('0.3//session', <String, dynamic>{
          'topic-legacy': <String, dynamic>{'topic': 'topic-legacy'},
        });

        bool failLegacyReadTransient = true;
        int transientReadCount = 0;
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(dpkEntitled: false)
              ..onLegacyRead = (_) async {
                if (failLegacyReadTransient) {
                  transientReadCount++;
                  throw PlatformException(
                    code: 'Unexpected security result code',
                    message:
                        'Code: -25308, Message: User interaction is not '
                        'allowed.',
                    details: -25308,
                  );
                }
              };
        final Map<String, String> legacyBucket = darwinFake.legacyLoginEntries
            .putIfAbsent(
              MacOsKeychainFallbackSecureStorage.macOsServiceName,
              () => <String, String>{},
            );
        const String legacyKeyChainKey =
            '${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain';
        legacyBucket[legacyKeyChainKey] =
            '{"CLIENT_SEED":"legacy-seed","topic-legacy":"legacy-symkey"}';

        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        addTearDown(service.onDispose);

        // 1. First unlock: login Keychain is locked (-25308), and Reown writes
        // a fresh CLIENT_SEED into 0.3//keychain.
        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          allowLegacyPlaintextMigration: true,
          startBackgroundInit: false,
          legacyPrefsStoreOverride: legacyPrefs,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        expect(service.legacyLoginKeychainMigrationInFlight, isNotNull);
        await service.legacyLoginKeychainMigrationInFlight;
        expect(transientReadCount, greaterThan(0));
        await service.activeEncryptedStore!.set(
          '0.3//keychain',
          <String, dynamic>{'CLIENT_SEED': 'temp-seed', 'new-topic': 'new-key'},
        );
        expect(
          service.activeEncryptedStore!.hasPendingLegacyLoginKeychainMigration,
          isTrue,
        );
        await service.lockWalletSession();

        // 2. Second unlock: login Keychain is unlocked -> legacy transport keys
        // and legacy CLIENT_SEED are imported while keeping new-topic, and the
        // legacy login Keychain copy is deleted.
        failLegacyReadTransient = false;
        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          allowLegacyPlaintextMigration: true,
          startBackgroundInit: false,
          legacyPrefsStoreOverride: legacyPrefs,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        await service.legacyLoginKeychainMigrationInFlight;

        expect(
          service.activeEncryptedStore!.hasPendingLegacyLoginKeychainMigration,
          isFalse,
        );
        expect(
          service.activeEncryptedStore!.get('0.3//keychain'),
          <String, dynamic>{
            'CLIENT_SEED': 'legacy-seed',
            'topic-legacy': 'legacy-symkey',
            'new-topic': 'new-key',
          },
        );
        expect(legacyBucket.containsKey(legacyKeyChainKey), isFalse);
      },
    );

    test(
      'unanswered legacy login Keychain prompt runs outside session mutex so '
      'lock and wallet switch never block, and stale results are discarded '
      'without deleting legacy keys',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_legacy_login_nonblocking_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        const String walletB = 'z1qzlytaqdahg5t02nz5096frflfv7dm3y7yxmg7';
        final List<int> keyA = List<int>.generate(32, (int i) => i + 1);
        final List<int> keyB = List<int>.generate(32, (int i) => i + 90);
        final SharedPrefsStores legacyPrefs = SharedPrefsStores(
          memoryStore: true,
        );
        await legacyPrefs.init();
        await legacyPrefs.set('0.3//session', <String, dynamic>{
          'topic-legacy': <String, dynamic>{'topic': 'topic-legacy'},
        });

        final Completer<void> promptBlocked = Completer<void>();
        final Completer<void> releasePrompt = Completer<void>();
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              legacyReadGate: releasePrompt,
              onLegacyReadBlocked: promptBlocked,
            );
        final Map<String, String> legacyBucket = darwinFake.legacyLoginEntries
            .putIfAbsent(
              MacOsKeychainFallbackSecureStorage.macOsServiceName,
              () => <String, String>{},
            );
        const String legacyKeyChainKey =
            '${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain';
        legacyBucket[legacyKeyChainKey] = '{"topic-legacy":"keep-intact"}';

        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        addTearDown(service.onDispose);

        // Unlock Wallet A -> returns immediately while legacy prompt is open.
        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          allowLegacyPlaintextMigration: true,
          startBackgroundInit: false,
          legacyPrefsStoreOverride: legacyPrefs,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        final Future<void>? migrationTask =
            service.legacyLoginKeychainMigrationInFlight;
        expect(migrationTask, isNotNull);
        await promptBlocked.future;

        // Switching to Wallet B (and locking) completes IMMEDIATELY while the
        // prompt for Wallet A is still unanswered.
        await service.unlockForWallet(
          walletId: walletB,
          encryptionKey: keyB,
          cacheDirectory: tempDir,
          startBackgroundInit: false,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        expect(service.activeWalletId, walletB);

        // Answering the stale prompt later discards Wallet A's result without
        // mutating Wallet B or deleting Wallet A's legacy login Keychain entry.
        releasePrompt.complete();
        await migrationTask;
        expect(service.activeWalletId, walletB);
        expect(
          service.activeEncryptedStore!.has('0.3//keychain'),
          isFalse,
        );
        expect(
          legacyBucket[legacyKeyChainKey],
          '{"topic-legacy":"keep-intact"}',
        );
      },
    );

    test(
      'pending OS purge drain runs outside session mutex with controllable '
      'deadline so Wallet B unlocks while drain is pending, and timed-out '
      'namespaces stay gated until the stalled delete settles',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_purge_drain_nonblocking_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        const String walletB = 'z1qzlytaqdahg5t02nz5096frflfv7dm3y7yxmg7';
        final List<int> keyA = List<int>.generate(32, (int i) => i + 1);
        final List<int> keyB = List<int>.generate(32, (int i) => i + 90);
        const String keyAEntry =
            'wc_wallet_$walletA:${ReownConstants.CORE_STORAGE_PREFIX}'
            '0.3//keychain';

        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(dpkEntitled: true);
        final Map<String, String> dpkBucket = darwinFake.dataProtectionEntries
            .putIfAbsent(
              AppleOptions.defaultAccountName,
              () => <String, String>{},
            );
        dpkBucket[keyAEntry] = '{"erased-topic":"must-stay-gated"}';

        // Seed a persisted pending OS purge marker for walletA.
        final File pendingMarker = File(
          '${tempDir.path}${Platform.pathSeparator}wc_pending_os_purges.json',
        );
        await pendingMarker.writeAsString(
          jsonEncode(<String, dynamic>{
            'fullPurge': false,
            'legacyLoginPurge': false,
            'wallets': <String>[walletA],
          }),
        );

        int deleteCallCount = 0;
        final Completer<void> deleteStarted = Completer<void>();
        final Completer<void> releaseStalledDelete = Completer<void>();
        darwinFake.onDpkDelete = (String key) async {
          if (key == keyAEntry) {
            deleteCallCount++;
            if (!deleteStarted.isCompleted) {
              deleteStarted.complete();
            }
            await releaseStalledDelete.future;
          }
        };

        final List<_ControllableTimer> purgeTimers = <_ControllableTimer>[];
        Completer<void>? nextTimerCreated;
        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
          osPurgeIoTimeout: const Duration(seconds: 5),
          timerFactory: (Duration duration, void Function() callback) {
            final _ControllableTimer timer = _ControllableTimer(
              duration,
              callback,
            );
            purgeTimers.add(timer);
            final Completer<void>? waiter = nextTimerCreated;
            if (waiter != null && !waiter.isCompleted) {
              waiter.complete();
            }
            return timer;
          },
        );
        addTearDown(service.onDispose);

        // 1. Unlock walletA while delete is stalled: unlock returns
        // immediately, schedules background drain outside _walletSessionMutex,
        // and immediately gates walletA's OS namespace.
        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          startBackgroundInit: false,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        final Future<void>? drainTask = service.pendingOsPurgeDrainInFlight;
        expect(drainTask, isNotNull);
        bool drainCompleted = false;
        unawaited(
          drainTask!.whenComplete(() {
            drainCompleted = true;
          }),
        );
        await deleteStarted.future;
        expect(purgeTimers, hasLength(1));

        // While the drain is STILL pending (deadline timer has NOT fired!),
        // walletA's OS namespace is gated and Wallet B unlocks immediately.
        await service.getWeb3Wallet().core.secureStorage.init();
        expect(
          service.getWeb3Wallet().core.secureStorage.has('0.3//keychain'),
          isFalse,
        );
        await service.unlockForWallet(
          walletId: walletB,
          encryptionKey: keyB,
          cacheDirectory: tempDir,
          startBackgroundInit: false,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        expect(service.activeWalletId, walletB);
        expect(drainCompleted, isFalse);

        // 2. Fire the controllable purge deadline -> drain times out cleanly
        // while keeping the purge pending and warning surfaced.
        purgeTimers.last.fire();
        await drainTask;
        expect(drainCompleted, isTrue);
        expect(service.hasPendingKeychainKeyDeletion.value, isTrue);
        expect(pendingMarker.existsSync(), isTrue);
        expect(dpkBucket.containsKey(keyAEntry), isTrue);

        // 3. Even if retrySecureStorage() runs while the timed-out delete is
        // still unsettled, it MUST NOT launch an overlapping delete or reopen
        // the namespace.
        nextTimerCreated = Completer<void>();
        final Future<bool> overlappingRetry = service.retrySecureStorage();
        await nextTimerCreated.future;
        expect(deleteCallCount, 1);
        expect(purgeTimers.length, greaterThanOrEqualTo(2));
        purgeTimers.last.fire();
        expect(await overlappingRetry, isFalse);
        expect(deleteCallCount, 1);
        expect(pendingMarker.existsSync(), isTrue);
        expect(service.hasPendingKeychainKeyDeletion.value, isTrue);

        // 4. Once the stalled OS delete settles, retrySecureStorage runs a
        // fresh verified delete and clears the pending purge.
        darwinFake.onDpkDelete = null;
        releaseStalledDelete.complete();
        await Future<void>.delayed(Duration.zero);
        expect(await service.retrySecureStorage(), isTrue);
        expect(dpkBucket.containsKey(keyAEntry), isFalse);
        expect(pendingMarker.existsSync(), isFalse);
        expect(service.hasPendingKeychainKeyDeletion.value, isFalse);
      },
    );

    test(
      'delayed legacy login Keychain import syncs the running Reown keyChain '
      'so live lookups succeed and later keyChain writes preserve imported '
      'transport keys',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_legacy_login_live_keychain_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        final List<int> keyA = List<int>.generate(32, (int i) => i + 1);
        final SharedPrefsStores legacyPrefs = SharedPrefsStores(
          memoryStore: true,
        );
        await legacyPrefs.init();
        await legacyPrefs.set('0.3//session', <String, dynamic>{
          'topic-legacy': <String, dynamic>{'topic': 'topic-legacy'},
        });

        final Completer<void> promptBlocked = Completer<void>();
        final Completer<void> releasePrompt = Completer<void>();
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              legacyReadGate: releasePrompt,
              onLegacyReadBlocked: promptBlocked,
            );
        final Map<String, String> legacyBucket = darwinFake.legacyLoginEntries
            .putIfAbsent(
              MacOsKeychainFallbackSecureStorage.macOsServiceName,
              () => <String, String>{},
            );
        const String legacyKeyChainKey =
            '${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain';
        legacyBucket[legacyKeyChainKey] =
            '{"CLIENT_SEED":"legacy-seed","topic-legacy":"symkey-from-login"}';

        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        addTearDown(service.onDispose);

        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          allowLegacyPlaintextMigration: true,
          startBackgroundInit: false,
          legacyPrefsStoreOverride: legacyPrefs,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        final Future<void>? migrationTask =
            service.legacyLoginKeychainMigrationInFlight;
        expect(migrationTask, isNotNull);
        await promptBlocked.future;

        // Initialize Reown's live Crypto keyChain BEFORE the user answers the
        // legacy login Keychain prompt, and write a temporary CLIENT_SEED.
        final IGenericStore<String> liveKeyChain =
            service.getWeb3Wallet().core.crypto.keyChain;
        await liveKeyChain.init();
        await liveKeyChain.set('CLIENT_SEED', 'temp-seed');
        expect(liveKeyChain.get('topic-legacy'), isNull);

        // User allows the prompt -> migration imports and syncs live keyChain.
        releasePrompt.complete();
        await migrationTask;

        expect(liveKeyChain.get('topic-legacy'), 'symkey-from-login');
        expect(liveKeyChain.get('CLIENT_SEED'), 'legacy-seed');
        expect(legacyBucket.containsKey(legacyKeyChainKey), isFalse);

        // Subsequent writes through Reown's live keyChain must persist the
        // imported legacy key alongside new topics without overwriting it.
        await liveKeyChain.set('later-topic', 'later-symkey');
        expect(liveKeyChain.get('topic-legacy'), 'symkey-from-login');
        expect(
          service.activeEncryptedStore!.get('0.3//keychain'),
          <String, dynamic>{
            'CLIENT_SEED': 'legacy-seed',
            'topic-legacy': 'symkey-from-login',
            'later-topic': 'later-symkey',
          },
        );
      },
    );

    test(
      'purgeAllWalletStores closes and zeroizes active encrypted store even '
      'when _wcClient is null (missing projectId)',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_purge_no_client_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        final List<int> keyA = List<int>.generate(32, (int i) => i + 1);
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(dpkEntitled: true);
        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        addTearDown(service.onDispose);

        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          startBackgroundInit: false,
          projectIdOverride: '',
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
        );
        final EncryptedWalletConnectStore? openedStore =
            service.activeEncryptedStore;
        expect(openedStore, isNotNull);
        await openedStore!.set('0.3//session', <String, dynamic>{'k': 'v'});
        expect(openedStore.storeFile.existsSync(), isTrue);

        await service.purgeAllWalletStores(
          cacheDirectory: tempDir,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          legacyScrubberOverride: ({required bool reloadPrefs}) async => true,
        );

        expect(openedStore.isClosed, isTrue);
        expect(service.activeEncryptedStore, isNull);
        expect(service.activeWalletId, isNull);
        expect(openedStore.storeFile.existsSync(), isFalse);
      },
    );

    test(
      'purgeAllWalletStores purges macOS legacy login Keychain entries on full '
      'reset and retries via legacyLoginPurge marker if legacy Keychain denies '
      'access',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_legacy_login_full_purge_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              failLegacyLogin: true,
            );
        final Map<String, String> legacyBucket = darwinFake.legacyLoginEntries
            .putIfAbsent(
              MacOsKeychainFallbackSecureStorage.macOsServiceName,
              () => <String, String>{},
            );
        const String legacyKeyChainKey =
            '${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain';
        const String legacyBackupKey =
            '${MacOsKeychainFallbackSecureStorage.legacyBackupKeyPrefix}'
            '$legacyKeyChainKey';
        legacyBucket[legacyKeyChainKey] = '{"topic-secret":"must-erase"}';
        legacyBucket[legacyBackupKey] = '{"topic-secret":"backup-erase"}';

        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        addTearDown(service.onDispose);

        // 1. Legacy login Keychain denies access (-25308) during reset:
        // persists legacyLoginPurge: true and surfaces pending cleanup warning.
        await service.purgeAllWalletStores(
          cacheDirectory: tempDir,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          legacyScrubberOverride: ({required bool reloadPrefs}) async => true,
        );
        final File pendingMarker = File(
          '${tempDir.path}${Platform.pathSeparator}wc_pending_os_purges.json',
        );
        expect(pendingMarker.existsSync(), isTrue);
        final Map<String, dynamic> markerJson =
            jsonDecode(await pendingMarker.readAsString())
                as Map<String, dynamic>;
        expect(markerJson['legacyLoginPurge'], isTrue);
        expect(service.hasPendingKeychainKeyDeletion.value, isTrue);
        expect(legacyBucket.containsKey(legacyKeyChainKey), isTrue);
        expect(legacyBucket.containsKey(legacyBackupKey), isTrue);

        // 2. Once legacy login Keychain unlocks, retrySecureStorage erases both
        // primary and backup entries, clears legacyLoginPurge, and clears the
        // actionable warning even while DPK stays unentitled (-34018).
        darwinFake.failLegacyLogin = false;
        expect(await service.retrySecureStorage(), isTrue);
        expect(legacyBucket.containsKey(legacyKeyChainKey), isFalse);
        expect(legacyBucket.containsKey(legacyBackupKey), isFalse);
        expect(service.hasPendingKeychainKeyDeletion.value, isFalse);
        final Map<String, dynamic> updatedMarker =
            jsonDecode(await pendingMarker.readAsString())
                as Map<String, dynamic>;
        expect(updatedMarker['legacyLoginPurge'], isFalse);
      },
    );

    test(
      'old wallet startup recovery completion does not cancel the next '
      'wallet startup recovery grace timer',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_startup_recovery_timer_epoch_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        const String walletB = 'z1qzlytaqdahg5t02nz5096frflfv7dm3y7yxmg7';
        final List<int> keyA = List<int>.generate(32, (int i) => i + 1);
        final List<int> keyB = List<int>.generate(32, (int i) => i + 90);

        final _MacOsServiceFakeSecureStorage fakeA =
            _MacOsServiceFakeSecureStorage(dpkEntitled: true)
              ..dpkErrorOverride = PlatformException(
                code: 'Unexpected security result code',
                message: 'Code: -25308, Message: Locked.',
                details: -25308,
              );
        final _MacOsServiceFakeSecureStorage fakeB =
            _MacOsServiceFakeSecureStorage(dpkEntitled: true)
              ..dpkErrorOverride = PlatformException(
                code: 'Unexpected security result code',
                message: 'Code: -25308, Message: Locked.',
                details: -25308,
              );

        ReownWalletKit buildMockKit(IReownCore builtCore) {
          final _MockRelayClient localRelay = _MockRelayClient();
          when(() => localRelay.isConnected).thenReturn(false);
          when(
            () => localRelay.onRelayClientConnect,
          ).thenReturn(Event<EventArgs>());
          when(
            () => localRelay.onRelayClientDisconnect,
          ).thenReturn(Event<EventArgs>());
          when(
            () => localRelay.onRelayClientError,
          ).thenReturn(Event<ErrorEvent>());
          when(
            () => localRelay.onRelayClientMessage,
          ).thenReturn(Event<MessageEvent>());
          (builtCore as ReownCore).relayClient = localRelay;
          final _MockWalletKit kit = _MockWalletKit();
          final _MockSessionStore localSessionStore = _MockSessionStore();
          when(() => kit.core).thenReturn(builtCore);
          when(() => kit.pairings).thenReturn(builtCore.pairing.getStore());
          when(() => kit.sessions).thenReturn(localSessionStore);
          when(
            () => localSessionStore.onSync,
          ).thenReturn(Event<StoreSyncEvent>());
          when(localSessionStore.getAll).thenReturn(<SessionData>[]);
          when(localSessionStore.persist).thenAnswer((_) async {});
          when(() => localSessionStore.delete(any())).thenAnswer((_) async {});
          when(kit.getActiveSessions).thenReturn(<String, SessionData>{});
          when(
            () => kit.registerEventEmitter(
              chainId: any(named: 'chainId'),
              event: any(named: 'event'),
            ),
          ).thenReturn(null);
          when(
            () => kit.registerRequestHandler(
              chainId: any(named: 'chainId'),
              method: any(named: 'method'),
              handler: any(named: 'handler'),
            ),
          ).thenReturn(null);
          when(
            () => kit.registerAccount(
              chainId: any(named: 'chainId'),
              accountAddress: any(named: 'accountAddress'),
            ),
          ).thenReturn(null);
          when(
            () => kit.onSessionProposal,
          ).thenReturn(Event<SessionProposalEvent>());
          when(() => kit.onSessionConnect).thenReturn(Event<SessionConnect>());
          when(
            () => kit.onSessionRequest,
          ).thenReturn(Event<SessionRequestEvent>());
          when(
            () => kit.onSessionProposalError,
          ).thenReturn(Event<SessionProposalErrorEvent>());
          when(() => kit.onSessionDelete).thenReturn(Event<SessionDelete>());
          when(() => kit.onSessionExpire).thenReturn(Event<SessionExpire>());
          when(kit.init).thenAnswer((_) async {
            await builtCore.storage.init();
            await builtCore.secureStorage.init();
            await builtCore.crypto.init();
            await builtCore.expirer.init();
            await builtCore.pairing.getStore().init();
          });
          return kit;
        }

        final List<_ControllableTimer> graceTimers = <_ControllableTimer>[];
        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: const Duration(seconds: 5),
          timerFactory: (Duration duration, void Function() callback) {
            final _ControllableTimer timer = _ControllableTimer(
              duration,
              callback,
            );
            graceTimers.add(timer);
            return timer;
          },
        );
        addTearDown(service.onDispose);

        // 1. Unlock Wallet A -> init() falls back on a one-shot -25308 error
        // and launches background startup recovery, which pauses in
        // onDpkReadAll across the wallet switch.
        final Completer<void> walletARecoveryStarted = Completer<void>();
        final Completer<void> releaseWalletARecovery = Completer<void>();
        fakeA.dpkErrorMaxThrows = 1;
        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          startBackgroundInit: false,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: fakeA,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: buildMockKit,
        );
        fakeA.onDpkReadAll = () async {
          if (!walletARecoveryStarted.isCompleted) {
            walletARecoveryStarted.complete();
          }
          await releaseWalletARecovery.future;
        };
        await service.init();
        final Future<void>? recoveryA =
            service.startupSecureStorageRecoveryInFlight;
        expect(recoveryA, isNotNull);
        expect(graceTimers, hasLength(1));
        final _ControllableTimer timerA = graceTimers.first;
        await walletARecoveryStarted.future;

        // 2. Switch to Wallet B while Wallet A's recovery is in flight.
        // Pause Wallet B's recovery too so Wallet B's controllable grace timer
        // stays active with zero wall-clock time elapsing.
        final Completer<void> walletBRecoveryStarted = Completer<void>();
        final Completer<void> releaseWalletBRecovery = Completer<void>();
        fakeB.dpkErrorMaxThrows = 1;
        await service.unlockForWallet(
          walletId: walletB,
          encryptionKey: keyB,
          cacheDirectory: tempDir,
          startBackgroundInit: false,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: fakeB,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: buildMockKit,
        );
        expect(timerA.cancelled, isTrue);
        fakeB.onDpkReadAll = () async {
          if (!walletBRecoveryStarted.isCompleted) {
            walletBRecoveryStarted.complete();
          }
          await releaseWalletBRecovery.future;
        };
        await service.init();
        final Future<void>? recoveryB =
            service.startupSecureStorageRecoveryInFlight;
        expect(recoveryB, isNotNull);
        expect(graceTimers, hasLength(2));
        final _ControllableTimer timerB = graceTimers[1];
        expect(timerB.isActive, isTrue);
        expect(timerB.cancelled, isFalse);
        expect(service.isStartupRecoveryGraceTimerActive, isTrue);
        await walletBRecoveryStarted.future;

        // 3. Complete Wallet A's stale recovery -> MUST NOT cancel Wallet B's
        // controllable grace timer or clear recoveryB's reference!
        releaseWalletARecovery.complete();
        await recoveryA;
        expect(timerB.isActive, isTrue);
        expect(timerB.cancelled, isFalse);
        expect(service.isStartupRecoveryGraceTimerActive, isTrue);
        expect(service.startupSecureStorageRecoveryInFlight, same(recoveryB));

        // 4. Completing Wallet B's own recovery cancels Wallet B's timer.
        releaseWalletBRecovery.complete();
        await recoveryB;
        expect(timerB.cancelled, isTrue);
        expect(timerB.isActive, isFalse);
        expect(service.isStartupRecoveryGraceTimerActive, isFalse);
        expect(service.activeWalletId, walletB);
      },
    );

    test(
      'retrySecureStorage rechecks session ownership immediately after '
      'awaiting an in-flight OS purge drain',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_retry_epoch_after_drain_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        const String walletB = 'z1qzlytaqdahg5t02nz5096frflfv7dm3y7yxmg7';
        final List<int> keyA = List<int>.generate(32, (int i) => i + 1);
        final List<int> keyB = List<int>.generate(32, (int i) => i + 90);
        const String keyAEntry =
            'wc_wallet_$walletA:${ReownConstants.CORE_STORAGE_PREFIX}'
            '0.3//keychain';

        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(dpkEntitled: true);
        final Map<String, String> dpkBucket = darwinFake.dataProtectionEntries
            .putIfAbsent(
              AppleOptions.defaultAccountName,
              () => <String, String>{},
            );
        dpkBucket[keyAEntry] = '{"erased":"1"}';

        final File pendingMarker = File(
          '${tempDir.path}${Platform.pathSeparator}wc_pending_os_purges.json',
        );
        await pendingMarker.writeAsString(
          jsonEncode(<String, dynamic>{
            'fullPurge': false,
            'legacyLoginPurge': false,
            'wallets': <String>[walletA],
          }),
        );

        final Completer<void> deleteEntered = Completer<void>();
        final Completer<void> releaseDelete = Completer<void>();
        darwinFake.onDpkDelete = (String key) async {
          if (key == keyAEntry) {
            if (!deleteEntered.isCompleted) {
              deleteEntered.complete();
            }
            await releaseDelete.future;
          }
        };

        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        addTearDown(service.onDispose);

        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          startBackgroundInit: false,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        await deleteEntered.future;

        // Start retrySecureStorage() while Wallet A owns the session; it awaits
        // activeDrain. Before activeDrain completes, switch to Wallet B.
        final Future<bool> staleRetry = service.retrySecureStorage();
        await service.unlockForWallet(
          walletId: walletB,
          encryptionKey: keyB,
          cacheDirectory: tempDir,
          startBackgroundInit: false,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        releaseDelete.complete();

        // Wallet A's retry MUST abort cleanly with false instead of acting on
        // Wallet B's session.
        expect(await staleRetry, isFalse);
        expect(service.activeWalletId, walletB);
      },
    );

    test(
      'keeps namespace blocked until OS purge marker retirement persists '
      'durably',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_purge_retire_persist_first_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        final List<int> keyA = List<int>.generate(32, (int i) => i + 1);
        const String keyAEntry =
            'wc_wallet_$walletA:${ReownConstants.CORE_STORAGE_PREFIX}'
            '0.3//keychain';

        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(dpkEntitled: true);
        final Map<String, String> dpkBucket = darwinFake.dataProtectionEntries
            .putIfAbsent(
              AppleOptions.defaultAccountName,
              () => <String, String>{},
            );
        dpkBucket[keyAEntry] = '{"erased":"1"}';

        final File pendingMarker = File(
          '${tempDir.path}${Platform.pathSeparator}wc_pending_os_purges.json',
        );
        await pendingMarker.writeAsString(
          jsonEncode(<String, dynamic>{
            'fullPurge': false,
            'legacyLoginPurge': false,
            'wallets': <String>[walletA],
          }),
        );

        bool allowRetireWrite = false;
        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
          pendingOsPurgeMarkerWriterOverride: ({
            required bool fullPurge,
            required bool legacyLoginPurge,
            required Set<String> wallets,
            Directory? cacheDirectory,
          }) async {
            if (!fullPurge && !legacyLoginPurge && wallets.isEmpty) {
              if (!allowRetireWrite) {
                return false;
              }
              if (pendingMarker.existsSync()) {
                await pendingMarker.delete();
              }
              return true;
            }
            await pendingMarker.writeAsString(
              jsonEncode(<String, dynamic>{
                'fullPurge': fullPurge,
                'legacyLoginPurge': legacyLoginPurge,
                'wallets': wallets.toList()..sort(),
              }),
            );
            return true;
          },
        );
        addTearDown(service.onDispose);

        // 1. Unlock walletA -> background drain deletes OS entry, but marker
        // retirement write fails! Wallet A's namespace MUST stay gated and
        // warning MUST stay active!
        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          startBackgroundInit: false,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        await service.pendingOsPurgeDrainInFlight;
        expect(dpkBucket.containsKey(keyAEntry), isFalse);
        expect(pendingMarker.existsSync(), isTrue);
        expect(service.hasPendingKeychainKeyDeletion.value, isTrue);

        // Namespace is still gated: initializing secureStorage falls back to
        // encrypted store instead of admitting writes into OS keychain.
        await service.getWeb3Wallet().core.secureStorage.init();
        await service.getWeb3Wallet().core.secureStorage.set(
          '0.3//keychain',
          <String, dynamic>{'new-topic': 'kept-out-of-os'},
        );
        expect(dpkBucket.containsKey(keyAEntry), isFalse);
        expect(await service.retrySecureStorage(), isFalse);

        // 2. Once marker retirement persistence recovers, retrySecureStorage
        // durably removes the marker, reopens the namespace, and cuts over.
        allowRetireWrite = true;
        expect(await service.retrySecureStorage(), isTrue);
        expect(pendingMarker.existsSync(), isFalse);
        expect(service.hasPendingKeychainKeyDeletion.value, isFalse);

        // Verify the previously fallback-stored key remains readable after
        // cutover and subsequent writes now land in the reopened DPK namespace.
        final Map<String, dynamic>? afterCutover = service
            .getWeb3Wallet()
            .core
            .secureStorage
            .get('0.3//keychain');
        expect(afterCutover, isNotNull);
        expect(afterCutover!['new-topic'], 'kept-out-of-os');

        await service.getWeb3Wallet().core.secureStorage.set(
          '0.3//keychain',
          <String, dynamic>{
            'new-topic': 'kept-out-of-os',
            'after-retire': 'reaches-dpk',
          },
        );
        expect(dpkBucket.containsKey(keyAEntry), isTrue);
        final Map<String, dynamic> dpkDecoded =
            jsonDecode(dpkBucket[keyAEntry]!) as Map<String, dynamic>;
        expect(dpkDecoded['new-topic'], 'kept-out-of-os');
        expect(dpkDecoded['after-retire'], 'reaches-dpk');
      },
    );

    test(
      'cold targeted deleteWalletStore purges legacy macOS login Keychain '
      'entries for a wallet with persisted pending legacy migration',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_cold_delete_legacy_login_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        final List<int> keyA = List<int>.generate(32, (int i) => i + 1);
        final SharedPrefsStores legacyPrefs = SharedPrefsStores(
          memoryStore: true,
        );
        await legacyPrefs.init();
        await legacyPrefs.set('0.3//session', <String, dynamic>{
          'topic-legacy': <String, dynamic>{'topic': 'topic-legacy'},
        });

        bool cancelLegacyRead = true;
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(dpkEntitled: false)
              ..onLegacyRead = (_) async {
                if (cancelLegacyRead) {
                  throw PlatformException(
                    code: 'Unexpected security result code',
                    message:
                        'Code: -128, Message: User canceled the operation.',
                    details: -128,
                  );
                }
              };
        final Map<String, String> legacyBucket = darwinFake.legacyLoginEntries
            .putIfAbsent(
              MacOsKeychainFallbackSecureStorage.macOsServiceName,
              () => <String, String>{},
            );
        const String legacyKeyChainKey =
            '${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain';
        legacyBucket[legacyKeyChainKey] =
            '{"topic-legacy":"must-erase-on-cold-delete"}';

        // 1. First session unlocks Wallet A and cancels the legacy prompt ->
        // wc_pending_legacy_login_owners.json durably tracks Wallet A.
        final Web3WalletService service1 = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        addTearDown(service1.onDispose);
        await service1.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          allowLegacyPlaintextMigration: true,
          startBackgroundInit: false,
          legacyPrefsStoreOverride: legacyPrefs,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        await service1.legacyLoginKeychainMigrationInFlight;
        await service1.lockWalletSession();

        // 2. Cold restart on a fresh Web3WalletService instance
        // (_activeWalletId and _activeEncryptedStore are null): targeted
        // deleteWalletStore MUST record legacyLoginPurge BEFORE deleting `.enc`
        // and purge the legacy login Keychain entries (or retain
        // legacyLoginPurge on denial).
        final File encFile = EncryptedWalletConnectStore.storeFileForWallet(
          walletA,
          cacheDirectory: tempDir,
        );
        expect(encFile.existsSync(), isTrue);

        bool sawLegacyPurgeWriteWhileEncExisted = false;
        final File pendingMarker = File(
          '${tempDir.path}${Platform.pathSeparator}wc_pending_os_purges.json',
        );
        darwinFake.failLegacyLogin = true;
        final Web3WalletService coldService = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
          pendingOsPurgeMarkerWriterOverride:
              ({
                required bool fullPurge,
                required bool legacyLoginPurge,
                required Set<String> wallets,
                Directory? cacheDirectory,
              }) async {
                if (legacyLoginPurge && !sawLegacyPurgeWriteWhileEncExisted) {
                  expect(encFile.existsSync(), isTrue);
                  sawLegacyPurgeWriteWhileEncExisted = true;
                }
                if (!fullPurge && !legacyLoginPurge && wallets.isEmpty) {
                  if (pendingMarker.existsSync()) {
                    await pendingMarker.delete();
                  }
                  return true;
                }
                await pendingMarker.writeAsString(
                  jsonEncode(<String, dynamic>{
                    'fullPurge': fullPurge,
                    'legacyLoginPurge': legacyLoginPurge,
                    'wallets': wallets.toList()..sort(),
                  }),
                );
                return true;
              },
        );
        addTearDown(coldService.onDispose);

        await coldService.deleteWalletStore(
          walletA,
          cacheDirectory: tempDir,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
        );
        expect(sawLegacyPurgeWriteWhileEncExisted, isTrue);
        expect(encFile.existsSync(), isFalse);
        expect(pendingMarker.existsSync(), isTrue);
        final Map<String, dynamic> markerJson =
            jsonDecode(await pendingMarker.readAsString())
                as Map<String, dynamic>;
        expect(markerJson['legacyLoginPurge'], isTrue);
        expect(coldService.hasPendingKeychainKeyDeletion.value, isTrue);
        expect(legacyBucket.containsKey(legacyKeyChainKey), isTrue);

        // Once legacy Keychain is unlocked, retrySecureStorage erases the
        // legacy login Keychain entry and clears the warning.
        cancelLegacyRead = false;
        darwinFake.failLegacyLogin = false;
        expect(await coldService.retrySecureStorage(), isTrue);
        expect(legacyBucket.containsKey(legacyKeyChainKey), isFalse);
        expect(coldService.hasPendingKeychainKeyDeletion.value, isFalse);
      },
    );

    test(
      'purgeAllWalletStores records fullPurge before waiting on an in-flight '
      'per-wallet OS purge so another wallet cannot write fresh credentials '
      'into OS Keychain before the full wipe runs',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_full_purge_blocks_wait_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        const String walletB = 'z1qzlytaqdahg5t02nz5096frflfv7dm3y7yxmg7';
        final List<int> keyB = List<int>.generate(32, (int i) => i + 2);

        final Completer<void> walletADeleteStarted = Completer<void>();
        final Completer<void> releaseWalletADelete = Completer<void>();
        addTearDown(() {
          if (!releaseWalletADelete.isCompleted) {
            releaseWalletADelete.complete();
          }
        });

        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(dpkEntitled: true);
        final Map<String, String> dpkBucket = darwinFake.dataProtectionEntries
            .putIfAbsent(
              AppleOptions.defaultAccountName,
              () => <String, String>{},
            );
        final WalletScopedSecureStorage scopedA = WalletScopedSecureStorage(
          walletId: walletA,
          delegate: darwinFake,
        );
        final WalletScopedSecureStorage scopedB = WalletScopedSecureStorage(
          walletId: walletB,
          delegate: darwinFake,
        );
        final String keyAEntry =
            '${scopedA.keyPrefix}${ReownConstants.CORE_STORAGE_PREFIX}'
            '0.3//keychain';
        final String keyBEntry =
            '${scopedB.keyPrefix}${ReownConstants.CORE_STORAGE_PREFIX}'
            '0.3//keychain';
        dpkBucket[keyAEntry] = '{"stale-a":"erase"}';
        darwinFake.onDpkDelete = (String key) async {
          if (key == keyAEntry && !walletADeleteStarted.isCompleted) {
            walletADeleteStarted.complete();
            await releaseWalletADelete.future;
          }
        };

        final Completer<void> fullPurgeRecorded = Completer<void>();
        final File pendingMarker = File(
          '${tempDir.path}${Platform.pathSeparator}wc_pending_os_purges.json',
        );
        final List<_ControllableTimer> purgeTimers = <_ControllableTimer>[];
        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
          timerFactory: (Duration duration, void Function() callback) {
            final _ControllableTimer timer = _ControllableTimer(
              duration,
              callback,
            );
            purgeTimers.add(timer);
            return timer;
          },
          pendingOsPurgeMarkerWriterOverride:
              ({
                required bool fullPurge,
                required bool legacyLoginPurge,
                required Set<String> wallets,
                Directory? cacheDirectory,
              }) async {
                if (!fullPurge && !legacyLoginPurge && wallets.isEmpty) {
                  if (pendingMarker.existsSync()) {
                    await pendingMarker.delete();
                  }
                  return true;
                }
                await pendingMarker.writeAsString(
                  jsonEncode(<String, dynamic>{
                    'fullPurge': fullPurge,
                    'legacyLoginPurge': legacyLoginPurge,
                    'wallets': wallets.toList()..sort(),
                  }),
                );
                if (fullPurge && !fullPurgeRecorded.isCompleted) {
                  fullPurgeRecorded.complete();
                }
                return true;
              },
        );
        addTearDown(service.onDispose);

        // 1. Start a targeted delete of walletA that stalls mid-DPK delete.
        bool walletADeleteCompleted = false;
        final Future<LegacyWalletConnectCleanupStatus> deleteAFuture = service
            .deleteWalletStore(
              walletA,
              cacheDirectory: tempDir,
              secureStorageOverride: MacOsKeychainFallbackSecureStorage(
                delegate: darwinFake,
                isMacOsOverride: true,
                allowLegacyLoginKeychain: false,
              ),
            )
            .then((LegacyWalletConnectCleanupStatus status) {
              walletADeleteCompleted = true;
              return status;
            });
        await walletADeleteStarted.future;

        // 2. Start purgeAllWalletStores() while walletA's purge is in flight:
        // it must record fullPurge BEFORE waiting on walletA's purge, with the
        // purge deadline held by _ControllableTimer.
        final Future<void> purgeAllFuture = service.purgeAllWalletStores(
          cacheDirectory: tempDir,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
        );
        await fullPurgeRecorded.future;
        expect(walletADeleteCompleted, isFalse);
        expect(purgeTimers, isNotEmpty);

        // 3. Unlock walletB while purgeAllWalletStores() is waiting on walletA:
        // walletB MUST already be gated out of DPK so fresh credentials never
        // land in DPK only to be wiped when the waiting full purge starts.
        await service.unlockForWallet(
          walletId: walletB,
          encryptionKey: keyB,
          cacheDirectory: tempDir,
          startBackgroundInit: false,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        await service.getWeb3Wallet().core.secureStorage.init();
        await service.getWeb3Wallet().core.secureStorage.set(
          '0.3//keychain',
          <String, dynamic>{'fresh-b': 'stays-in-encrypted-fallback'},
        );
        expect(dpkBucket.containsKey(keyBEntry), isFalse);

        // 4. Release walletA's delete so both deleteWalletStore and
        // purgeAllWalletStores complete cleanly without wiping walletB's
        // encrypted fallback data.
        releaseWalletADelete.complete();
        await deleteAFuture;
        await purgeAllFuture;
        expect(dpkBucket.containsKey(keyAEntry), isFalse);
        expect(dpkBucket.containsKey(keyBEntry), isFalse);
        expect(
          service.getWeb3Wallet().core.secureStorage.get(
            '0.3//keychain',
          )!['fresh-b'],
          'stays-in-encrypted-fallback',
        );
      },
    );

    test(
      'stale OS purge drain revalidates each wallet before running deleteAll '
      'so a wallet retired and re-unlocked by another call keeps its fresh '
      'DPK credentials',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_stale_drain_revalidate_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        const String walletB = 'z1qzlytaqdahg5t02nz5096frflfv7dm3y7yxmg7';
        const String walletC = 'z1qq9n7fpaqd8lpcljandzmx4xtku9w4ftwyg0mq';
        final List<int> keyB = List<int>.generate(32, (int i) => i + 2);
        final List<int> keyC = List<int>.generate(32, (int i) => i + 3);

        final Completer<void> walletADeleteStarted = Completer<void>();
        final Completer<void> releaseWalletADelete = Completer<void>();
        addTearDown(() {
          if (!releaseWalletADelete.isCompleted) {
            releaseWalletADelete.complete();
          }
        });

        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(dpkEntitled: true);
        final Map<String, String> dpkBucket = darwinFake.dataProtectionEntries
            .putIfAbsent(
              AppleOptions.defaultAccountName,
              () => <String, String>{},
            );
        final WalletScopedSecureStorage scopedA = WalletScopedSecureStorage(
          walletId: walletA,
          delegate: darwinFake,
        );
        final WalletScopedSecureStorage scopedB = WalletScopedSecureStorage(
          walletId: walletB,
          delegate: darwinFake,
        );
        final String keyAEntry =
            '${scopedA.keyPrefix}${ReownConstants.CORE_STORAGE_PREFIX}'
            '0.3//keychain';
        final String keyBEntry =
            '${scopedB.keyPrefix}${ReownConstants.CORE_STORAGE_PREFIX}'
            '0.3//keychain';
        dpkBucket[keyAEntry] = '{"stale-a":"erase"}';
        dpkBucket[keyBEntry] = '{"stale-b":"erase"}';

        final File pendingMarker = File(
          '${tempDir.path}${Platform.pathSeparator}wc_pending_os_purges.json',
        );
        await pendingMarker.writeAsString(
          jsonEncode(<String, dynamic>{
            'fullPurge': false,
            'legacyLoginPurge': false,
            'wallets': <String>[walletA, walletB],
          }),
        );

        darwinFake.onDpkDelete = (String key) async {
          if (key == keyAEntry && !walletADeleteStarted.isCompleted) {
            walletADeleteStarted.complete();
            await releaseWalletADelete.future;
          }
        };

        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        addTearDown(service.onDispose);

        // 1. Unlock walletC -> background Drain #1 snapshots {walletA, walletB}
        // and stalls inside walletA's DPK deleteAll.
        await service.unlockForWallet(
          walletId: walletC,
          encryptionKey: keyC,
          cacheDirectory: tempDir,
          startBackgroundInit: false,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        final Future<void>? drain1 = service.pendingOsPurgeDrainInFlight;
        expect(drain1, isNotNull);
        await walletADeleteStarted.future;

        // 2. While Drain #1 is stuck on walletA, deleteWalletStore(walletB)
        // purges and retires walletB cleanly, then walletB unlocks and writes
        // fresh credentials into DPK!
        await service.deleteWalletStore(
          walletB,
          cacheDirectory: tempDir,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
        );
        expect(dpkBucket.containsKey(keyBEntry), isFalse);

        await service.unlockForWallet(
          walletId: walletB,
          encryptionKey: keyB,
          cacheDirectory: tempDir,
          startBackgroundInit: false,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        await service.getWeb3Wallet().core.secureStorage.init();
        await service.getWeb3Wallet().core.secureStorage.set(
          '0.3//keychain',
          <String, dynamic>{'fresh-b': 'must-survive-stale-drain'},
        );
        expect(dpkBucket.containsKey(keyBEntry), isTrue);

        // 3. Release walletA's delete -> Drain #1 advances to walletB,
        // revalidates that walletB is no longer pending, skips deleteAll, and
        // preserves walletB's fresh DPK credentials!
        releaseWalletADelete.complete();
        await drain1;
        expect(dpkBucket.containsKey(keyAEntry), isFalse);
        expect(dpkBucket.containsKey(keyBEntry), isTrue);
        final Map<String, dynamic> survivingB =
            jsonDecode(dpkBucket[keyBEntry]!) as Map<String, dynamic>;
        expect(survivingB['fresh-b'], 'must-survive-stale-drain');
      },
    );

    test(
      'failed legacy macOS login Keychain source delete after import retries '
      'source-only cleanup on next unlock without re-importing',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_legacy_source_cleanup_retry_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        final List<int> keyA = List<int>.generate(32, (int i) => i + 1);
        final SharedPrefsStores legacyPrefs = SharedPrefsStores(
          memoryStore: true,
        );
        await legacyPrefs.init();
        await legacyPrefs.set('0.3//session', <String, dynamic>{
          'topic-legacy': <String, dynamic>{'topic': 'topic-legacy'},
        });

        bool failLegacyDelete = true;
        bool readLegacyKeyWhilePresent = false;
        late final Map<String, String> legacyBucket;
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(dpkEntitled: false)
              ..onLegacyRead = (String key) async {
                if (legacyBucket.containsKey(key)) {
                  readLegacyKeyWhilePresent = true;
                }
              }
              ..onLegacyDelete = (_) async {
                if (failLegacyDelete) {
                  throw PlatformException(
                    code: 'Unexpected security result code',
                    message:
                        'Code: -128, Message: User canceled the operation.',
                    details: -128,
                  );
                }
              };
        legacyBucket = darwinFake.legacyLoginEntries.putIfAbsent(
          MacOsKeychainFallbackSecureStorage.macOsServiceName,
          () => <String, String>{},
        );
        const String legacyKeyChainKey =
            '${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain';
        legacyBucket[legacyKeyChainKey] =
            '{"CLIENT_SEED":"legacy-seed","topic-legacy":"symkey-imported"}';

        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        addTearDown(service.onDispose);

        // 1. First unlock imports keys into EncryptedWalletConnectStore, then
        // fails deleting the legacy login Keychain source bucket.
        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          allowLegacyPlaintextMigration: true,
          startBackgroundInit: false,
          legacyPrefsStoreOverride: legacyPrefs,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        await service.legacyLoginKeychainMigrationInFlight;
        expect(
          service.activeEncryptedStore!.hasPendingLegacyLoginKeychainMigration,
          isFalse,
        );
        expect(
          service.activeEncryptedStore!.get('0.3//keychain')!['topic-legacy'],
          'symkey-imported',
        );
        expect(legacyBucket.containsKey(legacyKeyChainKey), isTrue);

        final File ownersFile = File(
          '${tempDir.path}${Platform.pathSeparator}'
          'wc_pending_legacy_login_owners.json',
        );
        expect(ownersFile.existsSync(), isTrue);
        final Map<String, dynamic> ownersJson =
            jsonDecode(await ownersFile.readAsString()) as Map<String, dynamic>;
        expect(ownersJson['pendingImportOwners'], isEmpty);
        expect(
          (ownersJson['pendingSourceCleanup'] as Map<String, dynamic>)[walletA],
          contains(legacyKeyChainKey),
        );

        await service.lockWalletSession();

        // 2. Next unlock retries ONLY source deletion without re-reading or
        // re-importing legacy login Keychain buckets.
        readLegacyKeyWhilePresent = false;
        failLegacyDelete = false;
        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          allowLegacyPlaintextMigration: true,
          startBackgroundInit: false,
          legacyPrefsStoreOverride: legacyPrefs,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        await service.legacyLoginKeychainMigrationInFlight;
        // Source-only cleanup deletes first and only verifies absence on
        // read-back, so no legacy key is ever read while present for import.
        expect(legacyBucket.containsKey(legacyKeyChainKey), isFalse);
        expect(ownersFile.existsSync(), isFalse);
        expect(readLegacyKeyWhilePresent, isFalse);
        expect(
          service.activeEncryptedStore!.get('0.3//keychain')!['topic-legacy'],
          'symkey-imported',
        );
      },
    );

    test(
      'legacy macOS login Keychain migration waits for an in-flight '
      'deactivatePairing and preserves transport keys if remote disconnect '
      'fails and rolls back',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_legacy_migration_unconfirmed_deactivate_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        final List<int> keyA = List<int>.generate(32, (int i) => i + 1);
        const String pairingTopic = 'topic-survive-rollback';
        final SharedPrefsStores legacyPrefs = SharedPrefsStores(
          memoryStore: true,
        );
        await legacyPrefs.init();
        await legacyPrefs.set('0.3//pairing', <String, dynamic>{
          pairingTopic: <String, dynamic>{
            'topic': pairingTopic,
            'expiry': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
            'relay': <String, dynamic>{'protocol': 'irn'},
            'active': true,
          },
        });

        final Completer<void> promptBlocked = Completer<void>();
        final Completer<void> releasePrompt = Completer<void>();
        final Completer<void> disconnectEntered = Completer<void>();
        final Completer<void> releaseDisconnect = Completer<void>();
        addTearDown(() {
          if (!releasePrompt.isCompleted) {
            releasePrompt.complete();
          }
          if (!releaseDisconnect.isCompleted) {
            releaseDisconnect.complete();
          }
        });

        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              legacyReadGate: releasePrompt,
              onLegacyReadBlocked: promptBlocked,
            );
        final Map<String, String> legacyBucket = darwinFake.legacyLoginEntries
            .putIfAbsent(
              MacOsKeychainFallbackSecureStorage.macOsServiceName,
              () => <String, String>{},
            );
        const String legacyKeyChainKey =
            '${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain';
        legacyBucket[legacyKeyChainKey] =
            '{"CLIENT_SEED":"legacy-seed","$pairingTopic":"symkey-survive"}';

        final _MockPairing mockPairing = _MockPairing();
        final _MockPairingStore mockPairingStore = _MockPairingStore();
        final PairingInfo survivingInfo = PairingInfo(
          topic: pairingTopic,
          expiry: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
          relay: Relay(ReownConstants.RELAYER_DEFAULT_PROTOCOL),
          active: true,
        );
        when(() => mockPairing.onPairingCreate).thenReturn(
          Event<PairingEvent>(),
        );
        when(() => mockPairing.onPairingActivate).thenReturn(
          Event<PairingActivateEvent>(),
        );
        when(() => mockPairing.onPairingPing).thenReturn(
          Event<PairingEvent>(),
        );
        when(() => mockPairing.onPairingInvalid).thenReturn(
          Event<PairingInvalidEvent>(),
        );
        when(() => mockPairing.onPairingDelete).thenReturn(
          Event<PairingEvent>(),
        );
        when(() => mockPairing.onPairingExpire).thenReturn(
          Event<PairingEvent>(),
        );
        when(() => mockPairingStore.onSync).thenReturn(
          Event<StoreSyncEvent>(),
        );
        when(mockPairing.getStore).thenReturn(mockPairingStore);
        when(() => mockPairingStore.has(pairingTopic)).thenReturn(true);
        when(mockPairingStore.getAll).thenReturn(<PairingInfo>[
          survivingInfo,
        ]);
        when(mockPairing.getPairings).thenReturn(<PairingInfo>[
          survivingInfo,
        ]);
        when(() => mockPairing.disconnect(topic: pairingTopic)).thenAnswer((
          _,
        ) async {
          if (!disconnectEntered.isCompleted) {
            disconnectEntered.complete();
          }
          await releaseDisconnect.future;
          await Future<void>.error(
            const ReownCoreError(code: 1, message: 'remote relay failure'),
          );
        });

        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        addTearDown(service.onDispose);

        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          allowLegacyPlaintextMigration: true,
          startBackgroundInit: false,
          legacyPrefsStoreOverride: legacyPrefs,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) {
            (core as ReownCore).pairing = mockPairing;
            return DesktopSigningWalletKit(
              core: core,
              metadata: const PairingMetadata(
                name: 'Test',
                description: 'Test',
                url: 'https://example.invalid',
              ),
            );
          },
        );
        final Future<void>? migrationTask =
            service.legacyLoginKeychainMigrationInFlight;
        expect(migrationTask, isNotNull);
        await promptBlocked.future;

        // Initialize secureStorage/keyChain (fallback active on unsigned macOS)
        // so deactivatePairing stages an unconfirmed deactivation.
        await service.getWeb3Wallet().core.crypto.keyChain.init();

        // Start deactivatePairing while legacy migration is still pending.
        final Future<void> deactivateFuture = service.deactivatePairing(
          topic: pairingTopic,
        );
        final Future<void> deactivateExpectation = expectLater(
          deactivateFuture,
          throwsA(isA<ReownCoreError>()),
        );
        await disconnectEntered.future;

        // Release legacy prompt while deactivatePairing is still unconfirmed:
        // migration MUST wait instead of excluding pairingTopic and deleting
        // the legacy source bucket.
        releasePrompt.complete();
        await Future<void>.delayed(const Duration(milliseconds: 25));
        expect(legacyBucket.containsKey(legacyKeyChainKey), isTrue);

        // Remote disconnect fails and rolls back -> migration resumes and
        // preserves pairingTopic's transport key in both encrypted store and
        // live keyChain before removing the legacy login Keychain source.
        releaseDisconnect.complete();
        await deactivateExpectation;
        await migrationTask;

        expect(
          service.activeEncryptedStore!.get('0.3//keychain')![pairingTopic],
          'symkey-survive',
        );
        expect(
          service.getWeb3Wallet().core.crypto.keyChain.get(pairingTopic),
          'symkey-survive',
        );
        expect(legacyBucket.containsKey(legacyKeyChainKey), isFalse);
      },
    );

    test(
      'retrySecureStorage transient key deletion flush aborts mid-loop on '
      'wallet switch without mutating the next wallet',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_flush_transient_wallet_switch_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        const String walletB = 'z1qzlytaqdahg5t02nz5096frflfv7dm3y7yxmg7';
        final List<int> keyA = List<int>.generate(32, (int i) => i + 1);
        final List<int> keyB = List<int>.generate(32, (int i) => i + 2);

        final _MacOsServiceFakeSecureStorage fakeA =
            _MacOsServiceFakeSecureStorage(dpkEntitled: true)
              ..dpkErrorOverride = PlatformException(
                code: 'Unexpected security result code',
                message: 'Code: -25308, Message: Locked.',
                details: -25308,
              );
        final _MacOsServiceFakeSecureStorage fakeB =
            _MacOsServiceFakeSecureStorage(dpkEntitled: true);

        final Completer<void> flushLoopEntered = Completer<void>();
        final Completer<void> releaseFlushLoop = Completer<void>();
        addTearDown(() {
          if (!releaseFlushLoop.isCompleted) {
            releaseFlushLoop.complete();
          }
        });

        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        addTearDown(service.onDispose);

        // Unlock Wallet A with a hooked fallback store wrapping core.storage so
        // we can pause inside _flushPendingTransientKeyDeletions() on the first
        // pairing's tombstone write.
        _HookedStoreDelegate? hookedA;
        bool failTombstoneWrite = false;
        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          startBackgroundInit: false,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: fakeA,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) {
            final ReownCore realCore = core as ReownCore;
            final _HookedStoreDelegate delegate = _HookedStoreDelegate(
              realCore.storage,
              onBeforeSet: (String key) async {
                if (key == StickyFallbackSecureStore.fallbackFlagKey) {
                  if (failTombstoneWrite) {
                    throw StateError('transient tombstone write failure');
                  }
                  if (!flushLoopEntered.isCompleted) {
                    flushLoopEntered.complete();
                    await releaseFlushLoop.future;
                  }
                }
              },
            );
            hookedA = delegate;
            final StickyFallbackSecureStore wrappedSecure =
                StickyFallbackSecureStore(
                  fallbackStorage: delegate,
                  fallbackIsEncrypted: true,
                  secureStorage: WalletScopedSecureStorage(
                    walletId: walletA,
                    delegate: MacOsKeychainFallbackSecureStorage(
                      delegate: fakeA,
                      isMacOsOverride: true,
                      allowLegacyLoginKeychain: false,
                    ),
                  ),
                );
            realCore.secureStorage = wrappedSecure;
            return DesktopSigningWalletKit(
              core: realCore,
              metadata: const PairingMetadata(
                name: 'Test',
                description: 'Test',
                url: 'https://example.invalid',
              ),
            );
          },
        );
        // Initialize Wallet A's secureStorage (enters non-authoritative
        // fallback while DPK is locked).
        await service.getWeb3Wallet().core.secureStorage.init();
        // Seed _pendingTransientPairingKeyDeletions via deactivatePairing on
        // two topics while tombstone persistence throws first!
        final _MockPairing mockPairingA = _MockPairing();
        final _MockPairingStore mockPairingStoreA = _MockPairingStore();
        when(() => mockPairingA.onPairingCreate).thenReturn(
          Event<PairingEvent>(),
        );
        when(() => mockPairingA.onPairingActivate).thenReturn(
          Event<PairingActivateEvent>(),
        );
        when(() => mockPairingA.onPairingPing).thenReturn(
          Event<PairingEvent>(),
        );
        when(() => mockPairingA.onPairingInvalid).thenReturn(
          Event<PairingInvalidEvent>(),
        );
        when(() => mockPairingA.onPairingDelete).thenReturn(
          Event<PairingEvent>(),
        );
        when(() => mockPairingA.onPairingExpire).thenReturn(
          Event<PairingEvent>(),
        );
        when(() => mockPairingStoreA.onSync).thenReturn(
          Event<StoreSyncEvent>(),
        );
        when(mockPairingA.getStore).thenReturn(mockPairingStoreA);
        when(() => mockPairingStoreA.has(any())).thenReturn(false);
        when(mockPairingStoreA.getAll).thenReturn(const <PairingInfo>[]);
        when(mockPairingA.getPairings).thenReturn(const <PairingInfo>[]);
        when(
          () => mockPairingA.disconnect(topic: any(named: 'topic')),
        ).thenAnswer((_) async {});
        (service.getWeb3Wallet().core as ReownCore).pairing = mockPairingA;

        // First trigger deactivatePairing while tombstone write throws so
        // _pendingTransientPairingKeyDeletions holds 'p-flush-1' and
        // 'p-flush-2'.
        expect(hookedA, isNotNull);
        failTombstoneWrite = true;
        await service.deactivatePairing(topic: 'p-flush-1');
        await service.deactivatePairing(topic: 'p-flush-2');
        final Map<String, dynamic>? pendingMarker = service
            .activeEncryptedStore!
            .get(Web3WalletService.pendingResetStorageKey);
        expect(pendingMarker, isNotNull);
        expect(
          pendingMarker!['pendingPairings'],
          containsAll(<String>['p-flush-1', 'p-flush-2']),
        );

        // Now allow tombstone writes (pausing on the first loop iteration) and
        // recover DPK so retrySecureStorage() enters
        // _flushPendingTransientKeyDeletions().
        failTombstoneWrite = false;
        fakeA.dpkErrorOverride = null;
        final Future<bool> retryAFuture = service.retrySecureStorage();
        await flushLoopEntered.future;

        // Switch to Wallet B while Wallet A's flush loop is paused mid-loop!
        await service.unlockForWallet(
          walletId: walletB,
          encryptionKey: keyB,
          cacheDirectory: tempDir,
          startBackgroundInit: false,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: fakeB,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        await service.getWeb3Wallet().core.crypto.keyChain.init();
        await service.getWeb3Wallet().core.crypto.keyChain.set(
          'p-flush-2',
          'wallet-b-secret',
        );

        // Release Wallet A's paused loop -> MUST detect epoch change and abort
        // BEFORE processing 'p-flush-2' or reconciling against Wallet B!
        releaseFlushLoop.complete();
        expect(await retryAFuture, isFalse);
        expect(service.activeWalletId, walletB);
        expect(
          service.getWeb3Wallet().core.crypto.keyChain.get('p-flush-2'),
          'wallet-b-secret',
        );
        expect(
          service.activeEncryptedStore!.has(
            StickyFallbackSecureStore.fallbackFlagKey,
          ),
          isFalse,
        );
      },
    );

    test(
      'deleteWalletStore scrubs legacy plaintext SharedPreferences, returns '
      'inMemoryRetryOnly when scrub or marker write fails, and blocks '
      'migration until retrySecureStorage succeeds',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_delete_legacy_plaintext_scrub_',
        );
        final SharedPrefsService? originalPrefs = sharedPrefsService;
        final _InMemorySharedPrefsService fakePrefs =
            _InMemorySharedPrefsService();
        sharedPrefsService = fakePrefs;
        addTearDown(() {
          sharedPrefsService = originalPrefs;
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        const String walletB = 'z1qzlytaqdahg5t02nz5096frflfv7dm3y7yxmg7';
        final List<int> keyB = List<int>.generate(32, (int i) => i + 2);

        // Seed unscoped legacy plaintext SharedPreferences + another wallet's
        // scoped `.enc` store (which must NOT be touched).
        final EncryptedWalletConnectStore storeB = EncryptedWalletConnectStore(
          walletId: walletB,
          encryptionKey: keyB,
          cacheDirectory: tempDir,
        );
        await storeB.init();
        await storeB.set('0.3//session', <String, dynamic>{
          'b-session': <String, dynamic>{'topic': 'b-session'},
        });
        await storeB.close();
        final File encB = EncryptedWalletConnectStore.storeFileForWallet(
          walletB,
          cacheDirectory: tempDir,
        );

        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(dpkEntitled: true);

        bool allowScrub = false;
        bool allowMarkerWrite = true;
        final File pendingMarker = File(
          '${tempDir.path}${Platform.pathSeparator}wc_pending_os_purges.json',
        );
        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
          pendingOsPurgeMarkerWriterOverride:
              ({
                required bool fullPurge,
                required bool legacyLoginPurge,
                required Set<String> wallets,
                Directory? cacheDirectory,
              }) async {
                if (!allowMarkerWrite) {
                  return false;
                }
                if (!fullPurge && !legacyLoginPurge && wallets.isEmpty) {
                  if (pendingMarker.existsSync()) {
                    await pendingMarker.delete();
                  }
                  return true;
                }
                await pendingMarker.writeAsString(
                  jsonEncode(<String, dynamic>{
                    'fullPurge': fullPurge,
                    'legacyLoginPurge': legacyLoginPurge,
                    'wallets': wallets.toList()..sort(),
                  }),
                );
                return true;
              },
        );
        addTearDown(service.onDispose);

        // 1. Failed plaintext scrub -> returns inMemoryRetryOnly, durably
        // blocks legacy migration for EVERY wallet, and preserves walletB.
        final LegacyWalletConnectCleanupStatus scrubFailedStatus = await service
            .deleteWalletStore(
              walletA,
              cacheDirectory: tempDir,
              purgeLegacyLoginKeychain: true,
              legacyScrubberOverride: ({required bool reloadPrefs}) async =>
                  allowScrub,
              secureStorageOverride: MacOsKeychainFallbackSecureStorage(
                delegate: darwinFake,
                isMacOsOverride: true,
                allowLegacyLoginKeychain: false,
              ),
            );
        expect(
          scrubFailedStatus,
          LegacyWalletConnectCleanupStatus.inMemoryRetryOnly,
        );
        expect(InitUtils.hasPendingLegacyWalletConnectPlaintextScrub, isTrue);
        expect(
          await InitUtils.shouldAllowLegacyWalletConnectMigration(
            walletPath: '/tmp/wallets/WalletB',
            baseAddress: walletB,
          ),
          isFalse,
        );
        expect(encB.existsSync(), isTrue);

        // 2. Once plaintext scrub recovers, retrySecureStorage clears the
        // durable block.
        allowScrub = true;
        expect(await service.retrySecureStorage(), isTrue);
        expect(InitUtils.hasPendingLegacyWalletConnectPlaintextScrub, isFalse);

        // 3. When legacy Keychain fails AND marker write fails ->
        // inMemoryRetryOnly; once marker write recovers ->
        // durableRetryRecorded.
        darwinFake.failLegacyLogin = true;
        allowMarkerWrite = false;
        final LegacyWalletConnectCleanupStatus inMemStatus = await service
            .deleteWalletStore(
              walletA,
              cacheDirectory: tempDir,
              purgeLegacyLoginKeychain: true,
              legacyScrubberOverride: ({required bool reloadPrefs}) async =>
                  true,
              secureStorageOverride: MacOsKeychainFallbackSecureStorage(
                delegate: darwinFake,
                isMacOsOverride: true,
                allowLegacyLoginKeychain: false,
              ),
            );
        expect(
          inMemStatus,
          LegacyWalletConnectCleanupStatus.inMemoryRetryOnly,
        );

        allowMarkerWrite = true;
        final LegacyWalletConnectCleanupStatus durableStatus = await service
            .deleteWalletStore(
              walletA,
              cacheDirectory: tempDir,
              purgeLegacyLoginKeychain: true,
              skipLocalStoreDeletion: true,
              legacyScrubberOverride: ({required bool reloadPrefs}) async =>
                  true,
              secureStorageOverride: MacOsKeychainFallbackSecureStorage(
                delegate: darwinFake,
                isMacOsOverride: true,
                allowLegacyLoginKeychain: false,
              ),
            );
        expect(
          durableStatus,
          LegacyWalletConnectCleanupStatus.durableRetryRecorded,
        );
        expect(encB.existsSync(), isTrue);
      },
    );

    test(
      'legacy macOS login Keychain migration stages keys before import and '
      'keeps migration retryable if durable source-cleanup promotion fails',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_legacy_stage_promote_failure_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        final List<int> keyA = List<int>.generate(32, (int i) => i + 1);
        final SharedPrefsStores legacyPrefs = SharedPrefsStores(
          memoryStore: true,
        );
        await legacyPrefs.init();
        await legacyPrefs.set('0.3//session', <String, dynamic>{
          'topic-stage': <String, dynamic>{'topic': 'topic-stage'},
        });

        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(dpkEntitled: false);
        final Map<String, String> legacyBucket = darwinFake.legacyLoginEntries
            .putIfAbsent(
              MacOsKeychainFallbackSecureStorage.macOsServiceName,
              () => <String, String>{},
            );
        const String legacyKeyChainKey =
            '${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain';
        legacyBucket[legacyKeyChainKey] =
            '{"CLIENT_SEED":"legacy-seed","topic-stage":"symkey-stage"}';

        final File ownersFile = File(
          '${tempDir.path}${Platform.pathSeparator}'
          'wc_pending_legacy_login_owners.json',
        );
        bool sawStageWrite = false;
        bool failPromoteWrite = true;
        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
          pendingLegacyLoginStateWriterOverride:
              ({
                required Set<String> pendingImportOwners,
                required Set<String> declinedLegacyOwners,
                required Set<String> pausedImportOwners,
                required Map<String, Set<String>> stagedSourceCleanup,
                required Map<String, Set<String>> pendingSourceCleanup,
                Directory? cacheDirectory,
              }) async {
                if (stagedSourceCleanup[walletA]?.contains(legacyKeyChainKey) ??
                    false) {
                  sawStageWrite = true;
                }
                if (failPromoteWrite &&
                    (pendingSourceCleanup[walletA]?.isNotEmpty ?? false)) {
                  return false;
                }
                if (pendingImportOwners.isEmpty &&
                    declinedLegacyOwners.isEmpty &&
                    pausedImportOwners.isEmpty &&
                    stagedSourceCleanup.isEmpty &&
                    pendingSourceCleanup.isEmpty) {
                  if (ownersFile.existsSync()) {
                    await ownersFile.delete();
                  }
                  return true;
                }
                await ownersFile.writeAsString(
                  jsonEncode(<String, dynamic>{
                    'pendingImportOwners': pendingImportOwners.toList()..sort(),
                    if (declinedLegacyOwners.isNotEmpty)
                      'declinedLegacyOwners': declinedLegacyOwners.toList()
                        ..sort(),
                    if (pausedImportOwners.isNotEmpty)
                      'pausedImportOwners': pausedImportOwners.toList()..sort(),
                    'stagedSourceCleanup': <String, List<String>>{
                      for (final MapEntry<String, Set<String>> e
                          in stagedSourceCleanup.entries)
                        e.key: (e.value.toList()..sort()),
                    },
                    'pendingSourceCleanup': <String, List<String>>{
                      for (final MapEntry<String, Set<String>> e
                          in pendingSourceCleanup.entries)
                        e.key: (e.value.toList()..sort()),
                    },
                  }),
                );
                return true;
              },
        );
        addTearDown(service.onDispose);

        // 1. Phase-1 stage succeeds, import writes encrypted keys (with
        // markMigrationComplete: false), Phase-2 promote fails -> migration
        // MUST stay pending and legacy Keychain source MUST remain untouched.
        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          allowLegacyPlaintextMigration: true,
          startBackgroundInit: false,
          legacyPrefsStoreOverride: legacyPrefs,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        await service.legacyLoginKeychainMigrationInFlight;
        expect(sawStageWrite, isTrue);
        expect(
          service.activeEncryptedStore!.hasPendingLegacyLoginKeychainMigration,
          isTrue,
        );
        expect(legacyBucket.containsKey(legacyKeyChainKey), isTrue);
        await service.lockWalletSession();

        // 2. Once sidecar writes recover, next unlock promotes durably, marks
        // migration complete, deletes legacy Keychain source, and cleans up
        // the sidecar file.
        failPromoteWrite = false;
        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          allowLegacyPlaintextMigration: true,
          startBackgroundInit: false,
          legacyPrefsStoreOverride: legacyPrefs,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        await service.legacyLoginKeychainMigrationInFlight;
        expect(
          service.activeEncryptedStore!.hasPendingLegacyLoginKeychainMigration,
          isFalse,
        );
        expect(legacyBucket.containsKey(legacyKeyChainKey), isFalse);
        expect(ownersFile.existsSync(), isFalse);
      },
    );

    test(
      'legacy macOS login Keychain migration keeps migration pending and '
      'preserves legacy source when live keyChain sync fails',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_legacy_live_sync_fail_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        final List<int> keyA = List<int>.generate(32, (int i) => i + 1);
        final SharedPrefsStores legacyPrefs = SharedPrefsStores(
          memoryStore: true,
        );
        await legacyPrefs.init();
        await legacyPrefs.set('0.3//session', <String, dynamic>{
          'topic-live': <String, dynamic>{'topic': 'topic-live'},
        });

        final Completer<void> promptBlocked = Completer<void>();
        final Completer<void> releasePrompt = Completer<void>();
        addTearDown(() {
          if (!releasePrompt.isCompleted) {
            releasePrompt.complete();
          }
        });
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(
              dpkEntitled: false,
              legacyReadGate: releasePrompt,
              onLegacyReadBlocked: promptBlocked,
            );
        final Map<String, String> legacyBucket = darwinFake.legacyLoginEntries
            .putIfAbsent(
              MacOsKeychainFallbackSecureStorage.macOsServiceName,
              () => <String, String>{},
            );
        const String legacyKeyChainKey =
            '${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain';
        legacyBucket[legacyKeyChainKey] =
            '{"CLIENT_SEED":"legacy-seed","topic-live":"symkey-live"}';

        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        addTearDown(service.onDispose);

        bool failLiveFallbackWrite = false;
        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          allowLegacyPlaintextMigration: true,
          startBackgroundInit: false,
          legacyPrefsStoreOverride: legacyPrefs,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) {
            final ReownCore realCore = core as ReownCore;
            final _HookedStoreDelegate hookedFallback = _HookedStoreDelegate(
              realCore.storage,
              onBeforeSet: (String key) async {
                if (failLiveFallbackWrite && key == '0.3//keychain') {
                  throw StateError('live sync fallback write failed');
                }
              },
            );
            realCore.secureStorage = StickyFallbackSecureStore(
              fallbackStorage: hookedFallback,
              fallbackIsEncrypted: true,
              secureStorage: WalletScopedSecureStorage(
                walletId: walletA,
                delegate: MacOsKeychainFallbackSecureStorage(
                  delegate: darwinFake,
                  isMacOsOverride: true,
                  allowLegacyLoginKeychain: false,
                ),
              ),
            );
            return DesktopSigningWalletKit(
              core: realCore,
              metadata: const PairingMetadata(
                name: 'Test',
                description: 'Test',
                url: 'https://example.invalid',
              ),
            );
          },
        );
        await promptBlocked.future;

        // Initialize both the hooked StickyFallbackSecureStore and live
        // keyChain, and stage an in-memory live key that differs from the
        // imported snapshot so syncImportedFallbackBuckets() must persist the
        // merged bucket to fallbackStorage (which we inject a failure on).
        await service.getWeb3Wallet().core.secureStorage.init();
        final GenericStore<String> liveKeyChain =
            service.getWeb3Wallet().core.crypto.keyChain
                as GenericStore<String>;
        await liveKeyChain.init();
        liveKeyChain.data['live-only'] = 'live-val';
        failLiveFallbackWrite = true;
        releasePrompt.complete();
        await service.legacyLoginKeychainMigrationInFlight;

        // Live sync returned false -> migration MUST stay pending on disk and
        // legacy Keychain source MUST stay intact!
        expect(
          service.activeEncryptedStore!.hasPendingLegacyLoginKeychainMigration,
          isTrue,
        );
        expect(legacyBucket.containsKey(legacyKeyChainKey), isTrue);
        await service.lockWalletSession();

        // Next unlock opens a fresh client, completes migration + live sync,
        // and cleans up the legacy Keychain source.
        darwinFake
          ..legacyReadGate = null
          ..onLegacyReadBlocked = null;
        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          allowLegacyPlaintextMigration: true,
          startBackgroundInit: false,
          legacyPrefsStoreOverride: legacyPrefs,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        await service.legacyLoginKeychainMigrationInFlight;
        expect(
          service.activeEncryptedStore!.hasPendingLegacyLoginKeychainMigration,
          isFalse,
        );
        expect(
          service.activeEncryptedStore!.get('0.3//keychain')!['topic-live'],
          'symkey-live',
        );
        expect(legacyBucket.containsKey(legacyKeyChainKey), isFalse);
      },
    );

    test(
      'unlockForWallet contains post-init setup failures without throwing or '
      'leaving half-wired session state',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_unlock_contains_setup_err_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        final List<int> keyA = List<int>.generate(32, (int i) => i + 1);
        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        addTearDown(service.onDispose);

        await expectLater(
          service.unlockForWallet(
            walletId: walletA,
            encryptionKey: keyA,
            cacheDirectory: tempDir,
            startBackgroundInit: false,
            walletKitBuilder: (IReownCore _) =>
                throw StateError('walletKit constructor failed'),
          ),
          completes,
        );
        expect(service.activeWalletId, isNull);
        expect(service.activeEncryptedStore, isNull);
        expect(service.unavailableStoreWalletId, walletA);

        // Locking clears unavailableStoreWalletId so a lock race still fails
        // closed during password rotation.
        await service.lockWalletSession();
        expect(service.unavailableStoreWalletId, isNull);
      },
    );

    test(
      'explicit user Cancel (-128) on legacy macOS login Keychain import '
      'drops keyless migrated sessions and pairings, notifies re-pair, stops '
      're-prompting on future unlocks, and retains cold-delete legacy purge '
      'eligibility',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_legacy_login_user_cancel_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        final List<WalletNotification> notifications = <WalletNotification>[];
        final _MockNotificationsBloc mockNotifications =
            _MockNotificationsBloc();
        when(() => mockNotifications.addNotification(any())).thenAnswer((
          Invocation i,
        ) async {
          notifications.add(i.positionalArguments[0] as WalletNotification);
        });
        sl.registerSingleton<NotificationsBloc>(mockNotifications);
        addTearDown(() async {
          if (sl.isRegistered<NotificationsBloc>()) {
            await sl.unregister<NotificationsBloc>();
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        final List<int> keyA = List<int>.generate(32, (int i) => i + 1);
        final SharedPrefsStores legacyPrefs = SharedPrefsStores(
          memoryStore: true,
        );
        await legacyPrefs.init();
        await legacyPrefs.set('0.3//session', <String, dynamic>{
          'topic-legacy-session': <String, dynamic>{
            'topic': 'topic-legacy-session',
          },
        });
        await legacyPrefs.set('0.3//pairing', <String, dynamic>{
          'topic-legacy-pairing': <String, dynamic>{
            'topic': 'topic-legacy-pairing',
          },
        });

        int legacyReadAttempts = 0;
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(dpkEntitled: false)
              ..onLegacyRead = (_) async {
                legacyReadAttempts++;
                throw PlatformException(
                  code: 'Unexpected security result code',
                  message: 'Code: -128, Message: User canceled the operation.',
                  details: -128,
                );
              };
        final Map<String, String> legacyBucket = darwinFake.legacyLoginEntries
            .putIfAbsent(
              MacOsKeychainFallbackSecureStorage.macOsServiceName,
              () => <String, String>{},
            );
        const String legacyKeyChainKey =
            '${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain';
        legacyBucket[legacyKeyChainKey] =
            '{"CLIENT_SEED":"legacy-seed","topic-legacy-session":"sym-1"}';

        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        addTearDown(service.onDispose);

        // 1. First unlock: user clicks Deny (-25293) on the ad-hoc macOS login
        // Keychain prompt.
        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          allowLegacyPlaintextMigration: true,
          startBackgroundInit: false,
          legacyPrefsStoreOverride: legacyPrefs,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        expect(service.legacyLoginKeychainMigrationInFlight, isNotNull);
        await service.legacyLoginKeychainMigrationInFlight;

        expect(legacyReadAttempts, greaterThan(0));
        expect(
          service.activeEncryptedStore!.hasPendingLegacyLoginKeychainMigration,
          isFalse,
        );
        expect(service.activeEncryptedStore!.has('0.3//session'), isFalse);
        expect(service.activeEncryptedStore!.has('0.3//pairing'), isFalse);
        expect(
          notifications.any(
            (WalletNotification n) =>
                n.title == 'WalletConnect sessions need re-pairing',
          ),
          isTrue,
        );
        await service.lockWalletSession();

        // 2. Subsequent unlock must NOT prompt the legacy login Keychain again.
        legacyReadAttempts = 0;
        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          allowLegacyPlaintextMigration: true,
          startBackgroundInit: false,
          legacyPrefsStoreOverride: legacyPrefs,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        expect(service.legacyLoginKeychainMigrationInFlight, isNull);
        expect(legacyReadAttempts, 0);
        await service.lockWalletSession();

        // 3. Cold targeted deleteWalletStore still purges legacy login
        // Keychain entries via declinedLegacyOwners.
        darwinFake.onLegacyRead = null;
        final Web3WalletService coldService = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        addTearDown(coldService.onDispose);
        await coldService.deleteWalletStore(
          walletA,
          cacheDirectory: tempDir,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
        );
        expect(legacyBucket.containsKey(legacyKeyChainKey), isFalse);
      },
    );

    test(
      'unlockForWallet tracks unavailableStoreWalletId on store init failure '
      'and clears it on deleteWalletStore or clean unlock',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_unavailable_store_id_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        final List<int> keyA = List<int>.generate(32, (int i) => i + 1);
        // Place a regular file at the cacheDirectory path so
        // `encryptedStore.init()` fails cross-platform with a
        // FileSystemException when creating its parent directory.
        final File blockingFile = File(
          '${tempDir.path}${Platform.pathSeparator}not_a_directory',
        )..writeAsStringSync('blocker');
        final Directory blockedCacheDir = Directory(blockingFile.path);

        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        addTearDown(service.onDispose);

        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: blockedCacheDir,
          startBackgroundInit: false,
        );
        expect(service.activeWalletId, isNull);
        expect(service.activeEncryptedStore, isNull);
        expect(service.unavailableStoreWalletId, walletA);

        // Removing the wallet store clears unavailableStoreWalletId too.
        blockingFile.deleteSync();
        blockedCacheDir.createSync(recursive: true);
        await service.deleteWalletStore(
          walletA,
          cacheDirectory: blockedCacheDir,
          secureStorageOverride: _MacOsServiceFakeSecureStorage(
            dpkEntitled: true,
          ),
        );
        expect(service.unavailableStoreWalletId, isNull);

        // Fail init once more, then confirm a clean unlock resets
        // unavailableStoreWalletId back to null.
        blockedCacheDir.deleteSync(recursive: true);
        blockingFile.writeAsStringSync('blocker');
        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: blockedCacheDir,
          startBackgroundInit: false,
        );
        expect(service.unavailableStoreWalletId, walletA);

        blockingFile.deleteSync();
        blockedCacheDir.createSync(recursive: true);
        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: blockedCacheDir,
          startBackgroundInit: false,
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        expect(service.activeWalletId, walletA);
        expect(service.unavailableStoreWalletId, isNull);
      },
    );

    test(
      'retrySecureStorage runs reset-level plaintext cleanup even when an OS '
      'purge remains pending for the active WalletConnect client',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_retry_prefs_while_os_purge_pending_',
        );
        final SharedPrefsService? originalPrefs = sharedPrefsService;
        final _InMemorySharedPrefsService fakePrefs =
            _InMemorySharedPrefsService();
        sharedPrefsService = fakePrefs;
        addTearDown(() {
          sharedPrefsService = originalPrefs;
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        final List<int> keyA = List<int>.generate(32, (int i) => i + 1);
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(dpkEntitled: true)
              ..dpkErrorOverride = PlatformException(
                code: 'Unexpected security result code',
                message: 'Code: -25308, Message: Keychain is locked.',
                details: -25308,
              );

        bool allowScrub = false;
        int scrubAttempts = 0;
        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        addTearDown(service.onDispose);

        // Full purge leaves BOTH a durable full OS purge AND a pending
        // reset-level plaintext SharedPreferences scrub.
        final LegacyWalletConnectCleanupStatus purgeStatus = await service
            .purgeAllWalletStores(
              cacheDirectory: tempDir,
              legacyScrubberOverride: ({required bool reloadPrefs}) async {
                scrubAttempts++;
                return allowScrub;
              },
              secureStorageOverride: MacOsKeychainFallbackSecureStorage(
                delegate: darwinFake,
                isMacOsOverride: true,
                allowLegacyLoginKeychain: false,
              ),
            );
        expect(
          purgeStatus,
          LegacyWalletConnectCleanupStatus.durableRetryRecorded,
        );
        expect(InitUtils.hasPendingLegacyWalletConnectPlaintextScrub, isTrue);

        // Unlock a wallet with an active client while the full OS purge is
        // still failing; allow SharedPreferences scrub to succeed.
        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          startBackgroundInit: false,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        allowScrub = true;
        scrubAttempts = 0;

        // retrySecureStorage MUST still return false (OS purge unfinished)
        // while independently completing the reset-level plaintext scrub.
        expect(await service.retrySecureStorage(), isFalse);
        expect(scrubAttempts, greaterThan(0));
        expect(InitUtils.hasPendingLegacyWalletConnectPlaintextScrub, isFalse);
        expect(service.hasPendingKeychainKeyDeletion.value, isTrue);
      },
    );

    test(
      'deleteWalletStore retains stagedSourceCleanup legacy owner record if '
      'local store deletion throws so default retry still scrubs plaintext '
      'SharedPreferences',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_delete_retains_owner_on_unlink_err_',
        );
        final SharedPrefsService? originalPrefs = sharedPrefsService;
        final _InMemorySharedPrefsService fakePrefs =
            _InMemorySharedPrefsService();
        sharedPrefsService = fakePrefs;
        addTearDown(() {
          sharedPrefsService = originalPrefs;
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        final List<int> keyA = List<int>.generate(32, (int i) => i + 1);
        final EncryptedWalletConnectStore storeA = EncryptedWalletConnectStore(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
        );
        await storeA.init();
        await storeA.set('0.3//session', <String, dynamic>{'s': 'v'});
        await storeA.close();

        // Seed legacy owner state solely via stagedSourceCleanup.
        final File ownersFile = File(
          '${tempDir.path}${Platform.pathSeparator}'
          'wc_pending_legacy_login_owners.json',
        );
        await ownersFile.writeAsString(
          jsonEncode(<String, dynamic>{
            'pendingImportOwners': <String>[],
            'stagedSourceCleanup': <String, List<String>>{
              walletA: <String>[
                '${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain',
              ],
            },
            'pendingSourceCleanup': <String, List<String>>{},
          }),
        );

        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(dpkEntitled: true);
        int scrubCount = 0;
        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        addTearDown(service.onDispose);

        // First attempt throws during local `.enc` deletion: owner record must
        // stay intact and plaintext scrub has not run yet.
        await expectLater(
          service.deleteWalletStore(
            walletA,
            cacheDirectory: tempDir,
            legacyScrubberOverride: ({required bool reloadPrefs}) async {
              scrubCount++;
              return true;
            },
            deleteFileOverride: (File file) async {
              throw FileSystemException(
                'injected unlink error',
                file.path,
                const OSError('Permission denied', 13),
              );
            },
            secureStorageOverride: MacOsKeychainFallbackSecureStorage(
              delegate: darwinFake,
              isMacOsOverride: true,
              allowLegacyLoginKeychain: false,
            ),
          ),
          throwsA(isA<FileSystemException>()),
        );
        expect(scrubCount, 0);
        expect(ownersFile.existsSync(), isTrue);

        // Default retry (`purgeLegacyLoginKeychain: false`) MUST still detect
        // the wallet as legacy owner and scrub plaintext SharedPreferences.
        final LegacyWalletConnectCleanupStatus retryStatus = await service
            .deleteWalletStore(
              walletA,
              cacheDirectory: tempDir,
              legacyScrubberOverride: ({required bool reloadPrefs}) async {
                scrubCount++;
                return true;
              },
              secureStorageOverride: MacOsKeychainFallbackSecureStorage(
                delegate: darwinFake,
                isMacOsOverride: true,
                allowLegacyLoginKeychain: false,
              ),
            );
        expect(retryStatus, LegacyWalletConnectCleanupStatus.completed);
        expect(scrubCount, 1);
        expect(ownersFile.existsSync(), isFalse);
      },
    );

    test(
      'purgeAllWalletStores propagates local unlink errors, returns '
      'inMemoryRetryOnly when legacy Keychain or scrub marker fails to '
      'persist, and reopens closed SharedPrefs box to persist scrub-pending',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_purge_all_status_and_box_',
        );
        final SharedPrefsService? originalPrefs = sharedPrefsService;
        final _ReopenableSharedPrefsService fakePrefs =
            _ReopenableSharedPrefsService()..isBoxOpen = false;
        sharedPrefsService = fakePrefs;
        addTearDown(() {
          sharedPrefsService = originalPrefs;
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        final List<int> keyA = List<int>.generate(32, (int i) => i + 1);
        final EncryptedWalletConnectStore storeA = EncryptedWalletConnectStore(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
        );
        await storeA.init();
        await storeA.set('0.3//session', <String, dynamic>{'s': 'v'});
        await storeA.close();

        bool allowOsMarkerWrite = true;
        final File pendingMarker = File(
          '${tempDir.path}${Platform.pathSeparator}wc_pending_os_purges.json',
        );
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(dpkEntitled: true);
        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
          pendingOsPurgeMarkerWriterOverride:
              ({
                required bool fullPurge,
                required bool legacyLoginPurge,
                required Set<String> wallets,
                Directory? cacheDirectory,
              }) async {
                if (!allowOsMarkerWrite) {
                  return false;
                }
                if (!fullPurge && !legacyLoginPurge && wallets.isEmpty) {
                  if (pendingMarker.existsSync()) {
                    await pendingMarker.delete();
                  }
                  return true;
                }
                await pendingMarker.writeAsString(
                  jsonEncode(<String, dynamic>{
                    'fullPurge': fullPurge,
                    'legacyLoginPurge': legacyLoginPurge,
                    'wallets': wallets.toList()..sort(),
                  }),
                );
                return true;
              },
        );
        addTearDown(service.onDispose);

        // 1. Local `.enc` unlink error propagates instead of reporting
        // complete.
        await expectLater(
          service.purgeAllWalletStores(
            cacheDirectory: tempDir,
            deleteFileOverride: (File file) async {
              throw FileSystemException(
                'injected unlink failure',
                file.path,
                const OSError('Permission denied', 13),
              );
            },
            legacyScrubberOverride: ({required bool reloadPrefs}) async => true,
            secureStorageOverride: MacOsKeychainFallbackSecureStorage(
              delegate: darwinFake,
              isMacOsOverride: true,
              allowLegacyLoginKeychain: false,
            ),
          ),
          throwsA(isA<FileSystemException>()),
        );

        // 2. When SharedPrefs box was closed by _deleteCache() and plaintext
        // scrub fails, markLegacyWalletConnectPlaintextScrubPending reopens
        // the box and persists durably -> durableRetryRecorded.
        final LegacyWalletConnectCleanupStatus reopenedStatus = await service
            .purgeAllWalletStores(
              cacheDirectory: tempDir,
              legacyScrubberOverride: ({required bool reloadPrefs}) async =>
                  false,
              secureStorageOverride: MacOsKeychainFallbackSecureStorage(
                delegate: darwinFake,
                isMacOsOverride: true,
                allowLegacyLoginKeychain: false,
              ),
            );
        expect(
          reopenedStatus,
          LegacyWalletConnectCleanupStatus.durableRetryRecorded,
        );
        expect(fakePrefs.isBoxOpen, isTrue);
        expect(fakePrefs.reopenCount, 1);
        expect(InitUtils.hasPendingLegacyWalletConnectPlaintextScrub, isTrue);

        // 3. When SharedPrefs reopen/write fails -> inMemoryRetryOnly (never
        // silently swallowed).
        fakePrefs
          ..isBoxOpen = false
          ..failReopen = true
          ..store.clear();
        final LegacyWalletConnectCleanupStatus failedPrefsMarker = await service
            .purgeAllWalletStores(
              cacheDirectory: tempDir,
              legacyScrubberOverride: ({required bool reloadPrefs}) async =>
                  false,
              secureStorageOverride: MacOsKeychainFallbackSecureStorage(
                delegate: darwinFake,
                isMacOsOverride: true,
                allowLegacyLoginKeychain: false,
              ),
            );
        expect(
          failedPrefsMarker,
          LegacyWalletConnectCleanupStatus.inMemoryRetryOnly,
        );

        // 4. When legacy login Keychain denies purge AND OS marker write fails
        // -> inMemoryRetryOnly.
        fakePrefs.failReopen = false;
        darwinFake.failLegacyLogin = true;
        allowOsMarkerWrite = false;
        final LegacyWalletConnectCleanupStatus inMemLegacy = await service
            .purgeAllWalletStores(
              cacheDirectory: tempDir,
              legacyScrubberOverride: ({required bool reloadPrefs}) async =>
                  true,
              secureStorageOverride: MacOsKeychainFallbackSecureStorage(
                delegate: darwinFake,
                isMacOsOverride: true,
                allowLegacyLoginKeychain: false,
              ),
            );
        expect(
          inMemLegacy,
          LegacyWalletConnectCleanupStatus.inMemoryRetryOnly,
        );
      },
    );

    test(
      'ambiguous errSecAuthFailed (-25293) pauses legacy macOS Keychain import '
      'without discarding sessions, suppresses auto-prompt on subsequent '
      'unlock, retains cold-delete eligibility, and succeeds on explicit '
      'retryLegacyKeychainImport()',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_legacy_login_auth_failed_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        final List<int> keyA = List<int>.generate(32, (int i) => i + 1);
        final SharedPrefsStores legacyPrefs = SharedPrefsStores(
          memoryStore: true,
        );
        await legacyPrefs.init();
        await legacyPrefs.set('0.3//session', <String, dynamic>{
          'topic-auth-session': <String, dynamic>{
            'topic': 'topic-auth-session',
          },
        });
        await legacyPrefs.set('0.3//pairing', <String, dynamic>{
          'topic-auth-pairing': <String, dynamic>{
            'topic': 'topic-auth-pairing',
          },
        });

        int legacyReadAttempts = 0;
        bool failAuth = true;
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(dpkEntitled: false)
              ..onLegacyRead = (_) async {
                legacyReadAttempts++;
                if (failAuth) {
                  throw PlatformException(
                    code: 'Unexpected security result code',
                    message:
                        'Code: -25293, Message: The user name or passphrase '
                        'you entered is not correct.',
                    details: -25293,
                  );
                }
              };
        final Map<String, String> legacyBucket = darwinFake.legacyLoginEntries
            .putIfAbsent(
              MacOsKeychainFallbackSecureStorage.macOsServiceName,
              () => <String, String>{},
            );
        const String legacyKeyChainKey =
            '${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain';
        legacyBucket[legacyKeyChainKey] =
            '{"CLIENT_SEED":"legacy-seed-auth",'
            '"topic-auth-session":"sym-auth"}';

        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        addTearDown(service.onDispose);

        // 1. Unlock hits -25293 -> sessions/pairings and pending flag stay
        // intact, banner state becomes paused.
        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          allowLegacyPlaintextMigration: true,
          startBackgroundInit: false,
          legacyPrefsStoreOverride: legacyPrefs,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        await service.legacyLoginKeychainMigrationInFlight;
        expect(legacyReadAttempts, greaterThan(0));
        expect(service.hasPausedLegacyKeychainImport.value, isTrue);
        expect(
          service.activeEncryptedStore!.hasPendingLegacyLoginKeychainMigration,
          isTrue,
        );
        expect(service.activeEncryptedStore!.has('0.3//session'), isTrue);
        expect(service.activeEncryptedStore!.has('0.3//pairing'), isTrue);
        await service.lockWalletSession();
        expect(service.hasPausedLegacyKeychainImport.value, isFalse);

        // 2. Subsequent unlock MUST NOT auto-prompt legacy Keychain, but MUST
        // surface hasPausedLegacyKeychainImport == true for explicit retry.
        legacyReadAttempts = 0;
        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          allowLegacyPlaintextMigration: true,
          startBackgroundInit: false,
          legacyPrefsStoreOverride: legacyPrefs,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        expect(service.legacyLoginKeychainMigrationInFlight, isNull);
        expect(legacyReadAttempts, 0);
        expect(service.hasPausedLegacyKeychainImport.value, isTrue);

        // 3. Explicit retry while still failing returns false and keeps paused.
        expect(await service.retryLegacyKeychainImport(), isFalse);
        expect(legacyReadAttempts, greaterThan(0));
        expect(service.hasPausedLegacyKeychainImport.value, isTrue);
        expect(service.activeEncryptedStore!.has('0.3//session'), isTrue);

        // 4. Cold delete on a separate wallet copy verifies pausedImportOwners
        // preserves cold-delete legacy Keychain cleanup before retrying import.
        final Directory coldCopyDir = Directory.systemTemp.createTempSync(
          'syrius_wc_legacy_login_paused_cold_',
        );
        addTearDown(() {
          if (coldCopyDir.existsSync()) {
            coldCopyDir.deleteSync(recursive: true);
          }
        });
        final File ownersFile = File(
          '${tempDir.path}${Platform.pathSeparator}'
          'wc_pending_legacy_login_owners.json',
        );
        expect(ownersFile.existsSync(), isTrue);
        await File(
          '${coldCopyDir.path}${Platform.pathSeparator}'
          'wc_pending_legacy_login_owners.json',
        ).writeAsString(await ownersFile.readAsString());
        final _MacOsServiceFakeSecureStorage coldDarwin =
            _MacOsServiceFakeSecureStorage(dpkEntitled: false);
        coldDarwin.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          legacyKeyChainKey: legacyBucket[legacyKeyChainKey]!,
        };
        final Web3WalletService coldService = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        addTearDown(coldService.onDispose);
        await coldService.deleteWalletStore(
          walletA,
          cacheDirectory: coldCopyDir,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: coldDarwin,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
        );
        expect(
          coldDarwin
              .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                  .macOsServiceName]!
              .containsKey(legacyKeyChainKey),
          isFalse,
        );

        // 5. Once authentication succeeds, explicit retry imports transport
        // keys, clears paused state, and removes the legacy Keychain bucket.
        failAuth = false;
        expect(await service.retryLegacyKeychainImport(), isTrue);
        expect(service.hasPausedLegacyKeychainImport.value, isFalse);
        expect(
          service.activeEncryptedStore!.hasPendingLegacyLoginKeychainMigration,
          isFalse,
        );
        expect(
          service.activeEncryptedStore!.get(
            '0.3//keychain',
          )?['topic-auth-session'],
          'sym-auth',
        );
        expect(legacyBucket.containsKey(legacyKeyChainKey), isFalse);
      },
    );

    test(
      'user cancel (-128) leaves migration pending and skips keyless discard '
      'when declinedLegacyOwners persistence fails, and resumed unlock with '
      'durable declinedLegacyOwners finishes local discard without reading '
      'legacy Keychain',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_legacy_decline_durability_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        final List<int> keyA = List<int>.generate(32, (int i) => i + 1);
        final SharedPrefsStores legacyPrefs = SharedPrefsStores(
          memoryStore: true,
        );
        await legacyPrefs.init();
        await legacyPrefs.set('0.3//session', <String, dynamic>{
          'topic-decline-session': <String, dynamic>{
            'topic': 'topic-decline-session',
          },
        });

        int legacyReadAttempts = 0;
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(dpkEntitled: false)
              ..onLegacyRead = (_) async {
                legacyReadAttempts++;
                throw PlatformException(
                  code: 'Unexpected security result code',
                  message: 'Code: -128, Message: User canceled the operation.',
                  details: -128,
                );
              };

        // 1. Inject failure when persisting declinedLegacyOwners -> must NOT
        // drop sessions or clear pendingLegacyLoginKeychainMigration.
        final Web3WalletService failingService = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
          pendingLegacyLoginStateWriterOverride:
              ({
                required Set<String> pendingImportOwners,
                required Set<String> declinedLegacyOwners,
                required Set<String> pausedImportOwners,
                required Map<String, Set<String>> stagedSourceCleanup,
                required Map<String, Set<String>> pendingSourceCleanup,
                Directory? cacheDirectory,
              }) async => !declinedLegacyOwners.contains(walletA),
        );
        addTearDown(failingService.onDispose);

        await failingService.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          allowLegacyPlaintextMigration: true,
          startBackgroundInit: false,
          legacyPrefsStoreOverride: legacyPrefs,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        await failingService.legacyLoginKeychainMigrationInFlight;
        expect(legacyReadAttempts, greaterThan(0));
        expect(
          failingService
              .activeEncryptedStore!
              .hasPendingLegacyLoginKeychainMigration,
          isTrue,
        );
        expect(
          failingService.activeEncryptedStore!.has('0.3//session'),
          isTrue,
        );
        await failingService.lockWalletSession();

        // 2. Simulate crash after declinedLegacyOwners WAS durably written
        // while `.enc` still has pendingLegacyLoginKeychainMigration == true.
        final File ownersFile = File(
          '${tempDir.path}${Platform.pathSeparator}'
          'wc_pending_legacy_login_owners.json',
        );
        await ownersFile.writeAsString(
          jsonEncode(<String, dynamic>{
            'pendingImportOwners': <String>[],
            'declinedLegacyOwners': <String>[walletA],
            'pendingSourceCleanup': <String, List<String>>{},
          }),
        );

        legacyReadAttempts = 0;
        final Web3WalletService resumedService = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        addTearDown(resumedService.onDispose);

        await resumedService.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          allowLegacyPlaintextMigration: true,
          startBackgroundInit: false,
          legacyPrefsStoreOverride: legacyPrefs,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        expect(resumedService.legacyLoginKeychainMigrationInFlight, isNull);
        expect(legacyReadAttempts, 0);
        expect(
          resumedService
              .activeEncryptedStore!
              .hasPendingLegacyLoginKeychainMigration,
          isFalse,
        );
        expect(
          resumedService.activeEncryptedStore!.has('0.3//session'),
          isFalse,
        );
        // declinedLegacyOwners stays on disk for future cold-delete cleanup.
        final Map<String, dynamic> persistedOwners =
            jsonDecode(await ownersFile.readAsString()) as Map<String, dynamic>;
        expect(persistedOwners['declinedLegacyOwners'], contains(walletA));
      },
    );

    test(
      'deleteWalletStore returns durableRetryRecorded on unsigned macOS '
      '-34018 with durable marker without raising fallback warning',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_delete_unsigned_34018_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(dpkEntitled: false);
        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        addTearDown(service.onDispose);

        final LegacyWalletConnectCleanupStatus status = await service
            .deleteWalletStore(
              walletA,
              cacheDirectory: tempDir,
              secureStorageOverride: MacOsKeychainFallbackSecureStorage(
                delegate: darwinFake,
                isMacOsOverride: true,
                allowLegacyLoginKeychain: false,
              ),
            );
        expect(status, LegacyWalletConnectCleanupStatus.durableRetryRecorded);
        expect(service.hasPendingKeychainKeyDeletion.value, isFalse);
      },
    );

    test(
      'superseded overlapping purgeAllWalletStores does not report completed '
      'or clear a newer wallet legacy owner record',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_superseded_purge_all_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletNew = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        final File ownersFile = File(
          '${tempDir.path}${Platform.pathSeparator}'
          'wc_pending_legacy_login_owners.json',
        );
        final Completer<void> firstScrubEntered = Completer<void>();
        final Completer<void> releaseFirstScrub = Completer<void>();
        final Completer<void> secondDeleteStarted = Completer<void>();
        final Completer<void> releaseSecondDelete = Completer<void>();

        final _MacOsServiceFakeSecureStorage darwinFake =
            _MacOsServiceFakeSecureStorage(dpkEntitled: true)
              ..onDpkReadAll = () async {
                if (!secondDeleteStarted.isCompleted) {
                  secondDeleteStarted.complete();
                  await releaseSecondDelete.future;
                }
              };

        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        addTearDown(service.onDispose);

        // 1. Start purgeAllWalletStores #1 and pause during plaintext scrub so
        // its fullPurgeEpoch (1) is recorded before purge #2 starts.
        final Future<LegacyWalletConnectCleanupStatus> purge1Future = service
            .purgeAllWalletStores(
              cacheDirectory: tempDir,
              legacyScrubberOverride: ({required bool reloadPrefs}) async {
                if (!firstScrubEntered.isCompleted) {
                  firstScrubEntered.complete();
                }
                await releaseFirstScrub.future;
                return true;
              },
              secureStorageOverride: MacOsKeychainFallbackSecureStorage(
                delegate: darwinFake,
                isMacOsOverride: true,
                allowLegacyLoginKeychain: false,
              ),
            );
        await firstScrubEntered.future;

        // 2. Start purgeAllWalletStores #2 which records a newer epoch (2) and
        // pauses inside its OS purge.
        final Future<LegacyWalletConnectCleanupStatus> purge2Future = service
            .purgeAllWalletStores(
              cacheDirectory: tempDir,
              legacyScrubberOverride: ({required bool reloadPrefs}) async =>
                  true,
              secureStorageOverride: MacOsKeychainFallbackSecureStorage(
                delegate: darwinFake,
                isMacOsOverride: true,
                allowLegacyLoginKeychain: false,
              ),
            );
        await secondDeleteStarted.future;

        // Seed a newer legacy owner record while purge #2 is paused.
        await ownersFile.writeAsString(
          jsonEncode(<String, dynamic>{
            'pendingImportOwners': <String>[walletNew],
            'pendingSourceCleanup': <String, List<String>>{},
          }),
        );

        // 3. Release purge #1 -> its epoch is superseded (ran == false), so it
        // MUST NOT report completed and MUST NOT wipe the owners file!
        releaseFirstScrub.complete();
        final LegacyWalletConnectCleanupStatus purge1Status =
            await purge1Future;
        expect(
          purge1Status,
          LegacyWalletConnectCleanupStatus.durableRetryRecorded,
        );
        expect(ownersFile.existsSync(), isTrue);

        // 4. Release purge #2 -> executes the real OS purge and completes.
        releaseSecondDelete.complete();
        final LegacyWalletConnectCleanupStatus purge2Status =
            await purge2Future;
        expect(purge2Status, LegacyWalletConnectCleanupStatus.completed);
      },
    );

    test(
      'unlockForWallet honors isSessionStillValid without tearing down a '
      'newer session or wiring a cancelled WalletConnect client',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_unlock_session_guard_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        const String walletB = 'z1qq9n7fpaowgyudcp3m63hq37uddc0000000000';
        final List<int> keyA = List<int>.generate(32, (int i) => i + 1);
        final List<int> keyB = List<int>.generate(32, (int i) => i + 2);
        final Web3WalletService service = Web3WalletService(
          chainResolver: (String _) => nomService,
          startupRecoveryNotificationGrace: Duration.zero,
        );
        addTearDown(service.onDispose);

        // Establish active Wallet B session first.
        await service.unlockForWallet(
          walletId: walletB,
          encryptionKey: keyB,
          cacheDirectory: tempDir,
          startBackgroundInit: false,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: _MacOsServiceFakeSecureStorage(dpkEntitled: true),
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        expect(service.activeWalletId, walletB);

        // Stale Wallet A unlock whose session guard is already false MUST NOT
        // tear down Wallet B or open Wallet A.
        await service.unlockForWallet(
          walletId: walletA,
          encryptionKey: keyA,
          cacheDirectory: tempDir,
          startBackgroundInit: false,
          isSessionStillValid: () => false,
          secureStorageOverride: MacOsKeychainFallbackSecureStorage(
            delegate: _MacOsServiceFakeSecureStorage(dpkEntitled: true),
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
          walletKitBuilder: (IReownCore core) => DesktopSigningWalletKit(
            core: core,
            metadata: const PairingMetadata(
              name: 'Test',
              description: 'Test',
              url: 'https://example.invalid',
            ),
          ),
        );
        expect(service.activeWalletId, walletB);
        expect(service.unavailableStoreWalletId, isNull);
      },
    );
  });
}

class _ControllableTimer implements Timer {
  _ControllableTimer(this.duration, this._callback);

  final Duration duration;
  final void Function() _callback;
  bool _active = true;
  bool cancelled = false;
  int _tick = 0;

  void fire() {
    if (!_active) {
      return;
    }
    _active = false;
    _tick++;
    _callback();
  }

  @override
  void cancel() {
    _active = false;
    cancelled = true;
  }

  @override
  bool get isActive => _active;

  @override
  int get tick => _tick;
}

class _FailFlagSharedPrefsStore extends SharedPrefsStores {
  _FailFlagSharedPrefsStore() : super(memoryStore: true);

  bool failFlagWrites = false;
  int failFlagWritesRemaining = 0;
  Future<void> Function(String key)? onBeforeDelete;

  @override
  Future<void> set(String key, Map<String, dynamic> value) async {
    if (key == StickyFallbackSecureStore.fallbackFlagKey) {
      if (failFlagWrites) {
        throw StateError('injected fallbackFlagKey write failure');
      }
      if (failFlagWritesRemaining > 0) {
        failFlagWritesRemaining--;
        throw StateError('injected transient fallbackFlagKey write failure');
      }
    }
    await super.set(key, value);
  }

  @override
  Future<void> delete(String key) async {
    await onBeforeDelete?.call(key);
    await super.delete(key);
  }
}

class _MacOsServiceFakeSecureStorage extends FlutterSecureStorage {
  _MacOsServiceFakeSecureStorage({
    required this.dpkEntitled,
    this.failLegacyLogin = false,
    this.legacyReadGate,
    this.onLegacyReadBlocked,
  });

  bool dpkEntitled;
  bool failLegacyLogin;
  Exception? dpkErrorOverride;
  int? dpkErrorMaxThrows;
  Exception? dpkDeleteErrorOverride;
  Future<void> Function(String key)? onDpkDelete;
  Future<void> Function()? onDpkReadAll;
  Completer<void>? legacyReadGate;
  Completer<void>? onLegacyReadBlocked;
  Future<void> Function(String key)? onLegacyRead;
  Future<void> Function(String key)? onLegacyDelete;

  final List<({String key, String value})> recordedLegacyWrites =
      <({String key, String value})>[];
  final Map<String, Map<String, String>> dataProtectionEntries =
      <String, Map<String, String>>{};
  final Map<String, Map<String, String>> legacyLoginEntries =
      <String, Map<String, String>>{};

  static PlatformException _minus34018() => PlatformException(
    code: 'Unexpected security result code',
    message: "Code: -34018, Message: A required entitlement isn't present.",
    details: -34018,
  );

  bool _usesDpk(AppleOptions? mOptions) =>
      mOptions is! MacOsOptions || mOptions.usesDataProtectionKeychain;

  String _service(AppleOptions? mOptions) =>
      mOptions?.accountName ?? AppleOptions.defaultAccountName;

  Map<String, String> _bucket(AppleOptions? mOptions) {
    final Map<String, Map<String, String>> tier = _usesDpk(mOptions)
        ? dataProtectionEntries
        : legacyLoginEntries;
    return tier.putIfAbsent(_service(mOptions), () => <String, String>{});
  }

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      await delete(key: key, mOptions: mOptions);
      return;
    }
    if (_usesDpk(mOptions)) {
      if (dpkErrorOverride != null) {
        final int? remaining = dpkErrorMaxThrows;
        if (remaining == null) {
          throw dpkErrorOverride!;
        }
        if (remaining > 0) {
          dpkErrorMaxThrows = remaining - 1;
          if (dpkErrorMaxThrows == 0) {
            final Exception error = dpkErrorOverride!;
            dpkErrorOverride = null;
            throw error;
          }
          throw dpkErrorOverride!;
        }
      }
      if (!dpkEntitled) {
        throw _minus34018();
      }
    } else if (failLegacyLogin) {
      throw PlatformException(
        code: 'Unexpected security result code',
        message: 'Code: -25308, Message: User interaction is not allowed.',
        details: -25308,
      );
    }
    if (!_usesDpk(mOptions)) {
      recordedLegacyWrites.add((key: key, value: value));
    }
    _bucket(mOptions)[key] = value;
  }

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (_usesDpk(mOptions)) {
      if (dpkErrorOverride != null) {
        throw dpkErrorOverride!;
      }
      if (!dpkEntitled) {
        return null;
      }
    } else if (failLegacyLogin) {
      throw PlatformException(
        code: 'Unexpected security result code',
        message: 'Code: -25308, Message: User interaction is not allowed.',
        details: -25308,
      );
    } else if (legacyReadGate != null && !key.contains('secure_store_probe')) {
      if (onLegacyReadBlocked != null && !onLegacyReadBlocked!.isCompleted) {
        onLegacyReadBlocked!.complete();
      }
      await legacyReadGate!.future;
    } else if (onLegacyRead != null) {
      await onLegacyRead!(key);
    }
    return _bucket(mOptions)[key];
  }

  @override
  Future<Map<String, String>> readAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (_usesDpk(mOptions)) {
      if (dpkErrorOverride != null) {
        throw dpkErrorOverride!;
      }
      if (!dpkEntitled) {
        return <String, String>{};
      }
      if (onDpkReadAll != null) {
        await onDpkReadAll!();
      }
    } else if (failLegacyLogin) {
      throw PlatformException(
        code: 'Unexpected security result code',
        message: 'Code: -25308, Message: User interaction is not allowed.',
        details: -25308,
      );
    } else {
      throw PlatformException(
        code: 'Unexpected security result code',
        message:
            'Code: -50, Message: One or more parameters passed to a function '
            'were not valid.',
        details: -50,
      );
    }
    return Map<String, String>.from(_bucket(mOptions));
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (_usesDpk(mOptions)) {
      if (dpkErrorOverride != null) {
        throw dpkErrorOverride!;
      }
      if (dpkDeleteErrorOverride != null) {
        throw dpkDeleteErrorOverride!;
      }
      if (!dpkEntitled) {
        throw _minus34018();
      }
      if (onDpkDelete != null) {
        await onDpkDelete!(key);
      }
      _bucket(mOptions).remove(key);
      return;
    }
    if (failLegacyLogin) {
      throw PlatformException(
        code: 'Unexpected security result code',
        message: 'Code: -25308, Message: User interaction is not allowed.',
        details: -25308,
      );
    }
    if (onLegacyDelete != null) {
      await onLegacyDelete!(key);
    }
    final bool existed = _bucket(mOptions).remove(key) != null;
    if (!existed) {
      throw _minus34018();
    }
  }
}

class _HookedStoreDelegate implements IStore<Map<String, dynamic>> {
  _HookedStoreDelegate(this._inner, {this.onBeforeSet});

  final IStore<Map<String, dynamic>> _inner;
  Future<void> Function(String key)? onBeforeSet;

  @override
  Map<String, Map<String, dynamic>> get map => _inner.map;

  @override
  List<String> get keys => _inner.keys;

  @override
  List<Map<String, dynamic>> get values => _inner.values;

  @override
  String get storagePrefix => _inner.storagePrefix;

  @override
  Future<void> init() => _inner.init();

  @override
  bool has(String key) => _inner.has(key);

  @override
  Map<String, dynamic>? get(String key) => _inner.get(key);

  @override
  List<Map<String, dynamic>> getAll() =>
      _inner.getAll().cast<Map<String, dynamic>>();

  @override
  Future<void> set(String key, Map<String, dynamic> value) async {
    if (onBeforeSet != null) {
      await onBeforeSet!(key);
    }
    await _inner.set(key, value);
  }

  @override
  Future<void> update(String key, Map<String, dynamic> value) =>
      _inner.update(key, value);

  @override
  Future<void> delete(String key) => _inner.delete(key);

  @override
  Future<void> deleteAll() => _inner.deleteAll();
}

class _InMemorySharedPrefsService extends SharedPrefsService {
  final Map<String, dynamic> store = <String, dynamic>{};

  @override
  Future<void> checkIfBoxIsOpen() async {}

  @override
  dynamic get(String key, {dynamic defaultValue}) =>
      store.containsKey(key) ? store[key] : defaultValue;

  @override
  Future<void> put(String key, dynamic value) async {
    if (value == null) {
      store.remove(key);
    } else {
      store[key] = value;
    }
  }
}

class _ReopenableSharedPrefsService extends SharedPrefsService {
  final Map<String, dynamic> store = <String, dynamic>{};
  bool isBoxOpen = true;
  bool failReopen = false;
  int reopenCount = 0;

  @override
  Future<void> checkIfBoxIsOpen() async {
    if (isBoxOpen) {
      return;
    }
    if (failReopen) {
      throw StateError('injected Hive box reopen failure');
    }
    reopenCount++;
    isBoxOpen = true;
  }

  @override
  dynamic get(String key, {dynamic defaultValue}) {
    if (!isBoxOpen) {
      return defaultValue;
    }
    return store.containsKey(key) ? store[key] : defaultValue;
  }

  @override
  Future<void> put(String key, dynamic value) async {
    if (!isBoxOpen) {
      throw StateError('Hive box is closed');
    }
    if (value == null) {
      store.remove(key);
    } else {
      store[key] = value;
    }
  }
}
