import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/init_utils.dart';

void main() {
  group('InitUtils embedded-node single-flight warmup', () {
    late String? previousNode;
    late bool previousEmbeddedRunning;

    setUp(() {
      previousNode = kCurrentNode;
      previousEmbeddedRunning = kEmbeddedNodeRunning;
    });

    tearDown(() {
      kCurrentNode = previousNode;
      kEmbeddedNodeRunning = previousEmbeddedRunning;
    });

    test(
      'deduplicates concurrent warmup calls and lets ensureSelectedNodeStarted '
      'await in-flight boot without duplicate setNode()',
      () async {
        kCurrentNode = kEmbeddedNode;
        kEmbeddedNodeRunning = false;

        int startCalls = 0;
        int fallbackEnsureCalls = 0;
        final Completer<void> warmupCompleter = Completer<void>();

        final Future<void> first = InitUtils.warmUpEmbeddedNodeSingleFlight(
          startNode: () async {
            startCalls += 1;
            await warmupCompleter.future;
            kEmbeddedNodeRunning = true;
          },
        );
        final Future<void> second = InitUtils.warmUpEmbeddedNodeSingleFlight(
          startNode: () async {
            startCalls += 1;
          },
        );

        expect(identical(first, second), isTrue);
        expect(startCalls, 1);

        bool ensureFinished = false;
        final Future<void> ensureFuture =
            InitUtils.ensureSelectedNodeStarted(
              ensureSelectedNode: () async {
                fallbackEnsureCalls += 1;
              },
              isAlreadyConnectedToCurrentNode: () => false,
            ).then((_) {
              ensureFinished = true;
            });

        await Future<void>.delayed(Duration.zero);
        expect(ensureFinished, isFalse);

        warmupCompleter.complete();
        await Future.wait<void>(<Future<void>>[first, ensureFuture]);

        expect(ensureFinished, isTrue);
        expect(startCalls, 1);
        expect(fallbackEnsureCalls, 0);
      },
    );

    test(
      'clears single-flight state on warmup failure so unlock retries cleanly',
      () async {
        kCurrentNode = kEmbeddedNode;
        kEmbeddedNodeRunning = false;

        int startCalls = 0;
        int fallbackEnsureCalls = 0;
        final Completer<void> warmupCompleter = Completer<void>();

        final Future<void> failingWarmup =
            InitUtils.warmUpEmbeddedNodeSingleFlight(
              startNode: () async {
                startCalls += 1;
                await warmupCompleter.future;
                throw StateError('transient localhost probe failure');
              },
            );
        unawaited(failingWarmup.catchError((Object _) {}));

        final Future<void> ensureFuture = InitUtils.ensureSelectedNodeStarted(
          ensureSelectedNode: () async {
            fallbackEnsureCalls += 1;
            kEmbeddedNodeRunning = true;
          },
          isAlreadyConnectedToCurrentNode: () => false,
        );

        warmupCompleter.complete();
        await ensureFuture;

        expect(startCalls, 1);
        expect(fallbackEnsureCalls, 1);

        // Subsequent warmup after failure starts a fresh future.
        int retryCalls = 0;
        await InitUtils.warmUpEmbeddedNodeSingleFlight(
          startNode: () async {
            retryCalls += 1;
          },
        );
        expect(retryCalls, 1);
      },
    );

    test(
      'skips duplicate setNode when in-flight warmup connected to standalone '
      'localhost node',
      () async {
        kCurrentNode = kEmbeddedNode;
        kEmbeddedNodeRunning = false;

        int fallbackEnsureCalls = 0;
        bool connected = false;
        final Completer<void> warmupCompleter = Completer<void>();

        final Future<void> warmup = InitUtils.warmUpEmbeddedNodeSingleFlight(
          startNode: () async {
            await warmupCompleter.future;
            connected = true;
          },
        );

        final Future<void> ensureFuture = InitUtils.ensureSelectedNodeStarted(
          ensureSelectedNode: () async {
            fallbackEnsureCalls += 1;
          },
          isAlreadyConnectedToCurrentNode: () => connected,
        );

        warmupCompleter.complete();
        await Future.wait<void>(<Future<void>>[warmup, ensureFuture]);

        expect(fallbackEnsureCalls, 0);
      },
    );
  });
}
