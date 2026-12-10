import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/utils/coalescing_rpc_client.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _FakeInnerClient implements Client {
  int callCount = 0;
  final List<String> methods = <String>[];
  final Map<String, Future<dynamic> Function(dynamic params)> handlers =
      <String, Future<dynamic> Function(dynamic params)>{};

  @override
  Future<dynamic> sendRequest(String method, [dynamic parameters]) {
    callCount += 1;
    methods.add(method);
    final Future<dynamic> Function(dynamic params)? handler = handlers[method];
    if (handler != null) {
      return handler(parameters);
    }
    return Future<dynamic>.value(<String, dynamic>{
      'method': method,
      'params': parameters,
      'seq': callCount,
    });
  }
}

class _MockZenon extends Mock implements Zenon {}

void main() {
  group('CoalescingRpcClient', () {
    late _FakeInnerClient inner;
    late int fakeNowMs;
    late CoalescingRpcClient client;

    setUp(() {
      inner = _FakeInnerClient();
      fakeNowMs = 10000;
      client = CoalescingRpcClient(inner, nowMsProvider: () => fakeNowMs);
    });

    test('coalesces concurrent identical read-only RPCs in flight', () async {
      final Completer<dynamic> completer = Completer<dynamic>();
      inner.handlers['ledger.getAccountInfoByAddress'] = (_) =>
          completer.future;

      final Future<dynamic> f1 = client.sendRequest(
        'ledger.getAccountInfoByAddress',
        <String>['z1qq_addr_1'],
      );
      final Future<dynamic> f2 = client.sendRequest(
        'ledger.getAccountInfoByAddress',
        <String>['z1qq_addr_1'],
      );
      final Future<dynamic> f3 = client.sendRequest(
        'ledger.getAccountInfoByAddress',
        <String>['z1qq_addr_2'],
      );

      expect(inner.callCount, 2);
      expect(client.inFlightCount, 2);

      final Map<String, dynamic> payload = <String, dynamic>{'balance': 42};
      completer.complete(payload);

      expect(await f1, same(payload));
      expect(await f2, same(payload));
      expect(await f3, same(payload));
      expect(client.inFlightCount, 0);
    });

    test('serves cached read-only responses until TTL expires', () async {
      final dynamic first = await client.sendRequest(
        'embedded.token.getAll',
        <int>[0, 1024],
      );
      fakeNowMs += 2999;
      final dynamic second = await client.sendRequest(
        'embedded.token.getAll',
        <int>[0, 1024],
      );
      expect(second, same(first));
      expect(inner.callCount, 1);

      // Advance past TTL -> refetches.
      fakeNowMs += 1;
      final dynamic third = await client.sendRequest(
        'embedded.token.getAll',
        <int>[0, 1024],
      );
      expect(third, isNot(same(first)));
      expect(inner.callCount, 2);
    });

    test('never caches errors and allows immediate retry', () async {
      int attempts = 0;
      inner.handlers['stats.syncInfo'] = (_) async {
        attempts += 1;
        if (attempts == 1) {
          throw StateError('transient failure');
        }
        return <String, dynamic>{'state': 2};
      };

      await expectLater(
        client.sendRequest('stats.syncInfo', const <dynamic>[]),
        throwsStateError,
      );
      expect(client.cacheSize, 0);
      expect(client.inFlightCount, 0);

      final dynamic retried = await client.sendRequest(
        'stats.syncInfo',
        const <dynamic>[],
      );
      expect(retried, <String, dynamic>{'state': 2});
      expect(attempts, 2);
    });

    test('never caches or coalesces denied, mutating, subscription, or '
        'signing-critical methods', () async {
      const List<String> deniedMethods = <String>[
        'ledger.publishRawTransaction',
        'ledger.subscribe',
        'ledger.unsubscribe',
        'subscribe.toMomentums',
        'ledger.getFrontierAccountBlock',
        'ledger.getUnconfirmedBlocksByAddress',
        'embedded.plasma.getRequiredPoWForAccountBlock',
        'custom.sendSomething',
      ];

      for (final String method in deniedMethods) {
        expect(CoalescingRpcClient.isCacheableReadOnlyMethod(method), isFalse);
        expect(CoalescingRpcClient.isCoalesceableMethod(method), isFalse);
      }

      await client.sendRequest('ledger.getFrontierAccountBlock', <String>[
        'z1qq_addr',
      ]);
      await client.sendRequest('ledger.getFrontierAccountBlock', <String>[
        'z1qq_addr',
      ]);
      expect(inner.callCount, 2);
      expect(client.cacheSize, 0);
    });

    test(
      'inFlightOnlyMethods coalesce in flight without TTL caching',
      () async {
        final Completer<dynamic> firstCompleter = Completer<dynamic>();
        int calls = 0;
        inner.handlers['ledger.getAccountBlockByHash'] = (_) {
          calls += 1;
          if (calls == 1) {
            return firstCompleter.future;
          }
          return Future<dynamic>.value(<String, dynamic>{'confirmed': true});
        };

        final Future<dynamic> a = client.sendRequest(
          'ledger.getAccountBlockByHash',
          <String>['hash1'],
        );
        final Future<dynamic> b = client.sendRequest(
          'ledger.getAccountBlockByHash',
          <String>['hash1'],
        );
        expect(calls, 1);
        firstCompleter.complete(<String, dynamic>{'confirmed': false});
        expect(await a, <String, dynamic>{'confirmed': false});
        expect(await b, <String, dynamic>{'confirmed': false});

        // Subsequent poll must hit underlying client live (no TTL cache).
        final dynamic c = await client.sendRequest(
          'ledger.getAccountBlockByHash',
          <String>['hash1'],
        );
        expect(c, <String, dynamic>{'confirmed': true});
        expect(calls, 2);
      },
    );

    test('publishRawTransaction invalidates cached reads and fences stale '
        'in-flight reads', () async {
      await client.sendRequest('ledger.getAccountInfoByAddress', <String>[
        'z1qq_addr',
      ]);
      expect(client.cacheSize, 1);

      // Start an in-flight read BEFORE publishRawTransaction.
      final Completer<dynamic> staleRead = Completer<dynamic>();
      inner.handlers['embedded.plasma.get'] = (_) => staleRead.future;
      final Future<dynamic> prePublishRead = client.sendRequest(
        'embedded.plasma.get',
        <String>['z1qq_addr'],
      );

      // Publishing clears existing cache AND bumps cache epoch.
      await client.sendRequest('ledger.publishRawTransaction', <dynamic>[
        const <String, dynamic>{},
      ]);
      expect(client.cacheSize, 0);

      // Pre-publish read completes after publish -> must NOT populate cache.
      staleRead.complete(<String, dynamic>{'currentPlasma': 0});
      await prePublishRead;
      expect(client.cacheSize, 0);

      // Next read fetches fresh data from underlying client.
      inner.handlers.remove('embedded.plasma.get');
      await client.sendRequest('embedded.plasma.get', <String>['z1qq_addr']);
      expect(client.cacheSize, 1);
    });

    test('supports selective method and substring invalidation and LRU '
        'eviction', () async {
      final CoalescingRpcClient bounded = CoalescingRpcClient(
        inner,
        maxCacheEntries: 2,
        nowMsProvider: () => fakeNowMs,
      );
      await bounded.sendRequest('stats.networkInfo', const <dynamic>[]);
      await bounded.sendRequest('stats.processInfo', const <dynamic>[]);
      await bounded.sendRequest('stats.osInfo', const <dynamic>[]);
      expect(bounded.cacheSize, 2);

      bounded.invalidateMethod('stats.osInfo');
      expect(bounded.cacheSize, 1);

      await bounded.sendRequest('ledger.getAccountInfoByAddress', <String>[
        'z1qq_target',
      ]);
      bounded.invalidateContaining('z1qq_target');
      expect(bounded.cacheSize, 1);
    });

    test('installCoalescingRpcClient wraps read-only APIs idempotently and '
        'safely ignores mocked Zenon instances', () {
      final _MockZenon mockZenon = _MockZenon();
      expect(installCoalescingRpcClient(mockZenon), isNull);

      final Zenon realZenon = Zenon();
      final WsClient originalWs = realZenon.wsClient;
      addTearDown(() {
        realZenon.ledger.setClient(originalWs);
        realZenon.stats.setClient(originalWs);
        realZenon.embedded.setClient(originalWs);
        realZenon.subscribe.setClient(originalWs);
      });

      final CoalescingRpcClient? installed1 = installCoalescingRpcClient(
        realZenon,
      );
      final CoalescingRpcClient? installed2 = installCoalescingRpcClient(
        realZenon,
      );
      expect(installed1, isNotNull);
      expect(installed2, same(installed1));
      expect(realZenon.ledger.client, same(installed1));
      expect(realZenon.stats.client, same(installed1));
      expect(realZenon.embedded.client, same(installed1));
      expect(realZenon.subscribe.client, same(originalWs));
      expect(activeCoalescingRpcClient(realZenon), same(installed1));
    });
  });
}
