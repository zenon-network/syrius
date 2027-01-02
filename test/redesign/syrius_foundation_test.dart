import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart' as app;
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/account_block_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/address_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/fiat_price_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/in_flight_tx_tracker.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/app_ui_preferences_notifier.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/default_address_notifier.dart';
import 'package:zenon_syrius_wallet_flutter/utils/release_update_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/zap_message_codec.dart';
import 'package:zenon_syrius_wallet_flutter/utils/zts_utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _MockZenon extends Mock implements Zenon {}

class _MockWsClient extends Mock implements WsClient {}

class _MockLedgerApi extends Mock implements LedgerApi {}

class _MockEmbeddedApi extends Mock implements EmbeddedApi {}

class _MockPillarApi extends Mock implements PillarApi {}

class _MockSentinelApi extends Mock implements SentinelApi {}

class _MockStakeApi extends Mock implements StakeApi {}

class _MockLatestTransactionsBloc
    extends MockBloc<InfiniteListEvent, InfiniteListState<AccountBlock>>
    implements LatestTransactionsBloc {}

class _MockPendingTransactionsBloc
    extends MockBloc<InfiniteListEvent, InfiniteListState<AccountBlock>>
    implements PendingTransactionsBloc {}

class _MockSendTransactionBloc
    extends MockBloc<SendTransactionEvent, SendTransactionState>
    implements SendTransactionBloc {}

class _MockAccountBlockUtils extends Mock implements AccountBlockUtils {}

class _MockZenonAddressUtils extends Mock implements ZenonAddressUtils {}

class _FakeAddress extends Fake implements Address {}

class _FakeAccountBlockTemplate extends Fake implements AccountBlockTemplate {}

class _AllowLocalHttpOverrides extends HttpOverrides {}

class _EmptyNotificationsRepository implements NotificationsRepository {
  @override
  Future<List<StoredWalletNotification>> loadNotifications({
    int limit = kNotificationsResultLimit,
  }) async => const <StoredWalletNotification>[];

  @override
  Future<void> addNotification(
    WalletNotification notification, {
    int maxEntries = kNotificationsEntriesLimit,
  }) async {}

  @override
  Future<void> deleteNotification(dynamic key) async {}

  @override
  Future<void> clearAllNotifications() async {}

  @override
  Stream<void> watchChanges() => const Stream<void>.empty();
}

class _RecordingNotificationsRepository extends _EmptyNotificationsRepository {
  final List<WalletNotification> added = <WalletNotification>[];

  @override
  Future<void> addNotification(
    WalletNotification notification, {
    int maxEntries = kNotificationsEntriesLimit,
  }) async {
    added.add(notification);
  }
}

class _DelayedSeedUiPreferencesNotifier extends AppUiPreferencesNotifier {
  Completer<void>? seedGate;
  Completer<void>? seedStarted;

  @override
  Future<bool> seedSeenZapHashes(
    String address,
    Iterable<String> hashes, {
    int baselineHeight = 0,
    int baselineTimestampMs = 0,
  }) async {
    final Completer<void>? started = seedStarted;
    if (started != null && !started.isCompleted) {
      started.complete();
    }
    final Completer<void>? gate = seedGate;
    if (gate != null) {
      await gate.future;
    }
    return await super.seedSeenZapHashes(
      address,
      hashes,
      baselineHeight: baselineHeight,
      baselineTimestampMs: baselineTimestampMs,
    );
  }
}

AccountBlock _buildConfirmedBlock({
  required Hash hash,
  int momentumHeight = 3281999,
}) => AccountBlock.fromJson(<String, dynamic>{
  'version': 1,
  'chainIdentifier': 1,
  'blockType': 2,
  'hash': hash.toString(),
  'previousHash': emptyHash.toString(),
  'height': 1,
  'momentumAcknowledged': <String, dynamic>{
    'hash': emptyHash.toString(),
    'height': 100,
  },
  'address': 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d',
  'toAddress': 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7',
  'amount': '100000000',
  'tokenStandard': znnTokenStandard,
  'fromBlockHash': emptyHash.toString(),
  'descendantBlocks': const <dynamic>[],
  'data': '',
  'fusedPlasma': 21000,
  'difficulty': 0,
  'nonce': '0000000000000000',
  'basePlasma': 21000,
  'usedPlasma': 21000,
  'changesHash': emptyHash.toString(),
  'publicKey': '',
  'signature': '',
  'confirmationDetail': <String, dynamic>{
    'numConfirmations': 1,
    'momentumHeight': momentumHeight,
    'momentumHash': emptyHash.toString(),
    'momentumTimestamp': 1700000000,
  },
});

Widget _wrapApp(Widget child, {ThemeData? theme}) {
  return MaterialApp(
    theme: theme ?? AppTheme.darkTheme,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  );
}

AccountBlock _buildIncomingZapBlock({
  required String hashHex,
  required String fromAddress,
  required String toAddress,
  required String message,
  int height = 1,
  int momentumHeight = 3281900,
  int? momentumTimestampSec,
  Token? token,
  String amountRaw = '100000000',
  bool confirmed = true,
}) {
  final Token resolvedToken = token ?? kZnnCoin;
  final int tsSec =
      momentumTimestampSec ??
      (DateTime.now().millisecondsSinceEpoch ~/ 1000 - 60);
  final String dataBase64 = base64Encode(ZapMessageCodec.encode(message));
  final Map<String, dynamic> pairedSend = <String, dynamic>{
    'version': 1,
    'chainIdentifier': 1,
    'blockType': 2,
    'hash': hashHex,
    'previousHash': emptyHash.toString(),
    'height': 1,
    'momentumAcknowledged': <String, dynamic>{
      'hash': emptyHash.toString(),
      'height': momentumHeight,
    },
    'address': fromAddress,
    'toAddress': toAddress,
    'amount': amountRaw,
    'tokenStandard': resolvedToken.tokenStandard.toString(),
    'fromBlockHash': emptyHash.toString(),
    'descendantBlocks': const <dynamic>[],
    'data': dataBase64,
    'fusedPlasma': 21000,
    'difficulty': 0,
    'nonce': '0000000000000000',
    'basePlasma': 21000,
    'usedPlasma': 21000,
    'changesHash': emptyHash.toString(),
    'publicKey': '',
    'signature': '',
    'token': resolvedToken.toJson(),
    if (confirmed)
      'confirmationDetail': <String, dynamic>{
        'numConfirmations': 2,
        'momentumHeight': momentumHeight,
        'momentumHash': emptyHash.toString(),
        'momentumTimestamp': tsSec,
      },
  };
  return AccountBlock.fromJson(<String, dynamic>{
    ...pairedSend,
    'blockType': 3,
    'height': height,
    'address': toAddress,
    'toAddress': emptyAddress.toString(),
    'pairedAccountBlock': pairedSend,
  });
}

AccountBlock _buildTransferBlock({
  required String hashHex,
  required int blockType,
  required String address,
  required String toAddress,
  required String amountRaw,
  int height = 1,
  AccountBlock? pairedBlock,
}) {
  final int tsSec = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 60;
  final Map<String, dynamic> raw = <String, dynamic>{
    'version': 1,
    'chainIdentifier': 1,
    'blockType': blockType,
    'hash': hashHex,
    'previousHash': emptyHash.toString(),
    'height': height,
    'momentumAcknowledged': <String, dynamic>{
      'hash': emptyHash.toString(),
      'height': 3281900,
    },
    'address': address,
    'toAddress': toAddress,
    'amount': amountRaw,
    'tokenStandard': znnTokenStandard,
    'fromBlockHash': emptyHash.toString(),
    'descendantBlocks': const <dynamic>[],
    'data': '',
    'fusedPlasma': 21000,
    'difficulty': 0,
    'nonce': '0000000000000000',
    'basePlasma': 21000,
    'usedPlasma': 21000,
    'changesHash': emptyHash.toString(),
    'publicKey': '',
    'signature': '',
    'token': kZnnCoin.toJson(),
    'confirmationDetail': <String, dynamic>{
      'numConfirmations': 2,
      'momentumHeight': 3281900,
      'momentumHash': emptyHash.toString(),
      'momentumTimestamp': tsSec,
    },
  };
  if (pairedBlock != null) {
    raw['pairedAccountBlock'] = pairedBlock.toJson();
  }
  return AccountBlock.fromJson(raw);
}

void main() {
  setUpAll(() {
    registerFallbackValue(_FakeAddress());
    registerFallbackValue(_FakeAccountBlockTemplate());
  });

  group('ZapMessageCodec', () {
    test('encodes and decodes canonical 7a617001 UTF-8 payloads', () {
      final List<int> encoded = ZapMessageCodec.encode(
        'You got zapped. Have a great day, alien.',
      );
      expect(encoded.sublist(0, 4), kZapMagicPrefix);
      expect(ZapMessageCodec.hasMagicPrefix(encoded), isTrue);

      final ZapDecodeResult? decoded = ZapMessageCodec.decode(encoded);
      expect(decoded, isNotNull);
      expect(decoded!.hasMagicPrefix, isTrue);
      expect(decoded.message, 'You got zapped. Have a great day, alien.');
    });

    test('encodes empty message as marker-only payload for QSR block tag', () {
      final List<int> encoded = ZapMessageCodec.encode('   ');
      expect(encoded, kZapMagicPrefix);
      final ZapDecodeResult? decoded = ZapMessageCodec.decode(encoded);
      expect(decoded, isNotNull);
      expect(decoded!.hasMagicPrefix, isTrue);
      expect(decoded.hasMessage, isFalse);
    });

    test('truncates multi-byte UTF-8 safely at 140 bytes', () {
      final String emojis = List<String>.filled(50, '👽').join(); // 200 bytes
      expect(ZapMessageCodec.utf8ByteLength(emojis), 200);
      final String truncated = ZapMessageCodec.truncateToMaxBytes(emojis);
      expect(ZapMessageCodec.utf8ByteLength(truncated), 140);
      final List<int> encoded = ZapMessageCodec.encode(emojis);
      expect(encoded.length, 4 + 140);
      expect(ZapMessageCodec.decode(encoded)!.message, truncated);
    });

    test(
      'enforces strict 140-byte max on decode and strips spoofing chars',
      () {
        final List<int> oversizedMagic = <int>[
          ...kZapMagicPrefix,
          ...List<int>.filled(kZapMaxMessageBytes + 1, 0x61),
        ];
        expect(ZapMessageCodec.decode(oversizedMagic), isNull);

        final List<int> oversizedLegacy = List<int>.filled(
          kZapMaxMessageBytes + 1,
          0x61,
        );
        expect(ZapMessageCodec.decode(oversizedLegacy), isNull);

        // Bidi overrides/isolates, zero-width space, BOM, and C1 controls are
        // stripped cleanly so senders cannot spoof display text, while U+200C
        // (ZWNJ) and U+200D (ZWJ) are preserved for emoji ZWJ sequences and
        // Indic/Arabic scripts.
        const String spoofed =
            'Hello\u202E\u2066\u200B\u200F\u061C\u2060\uFEFF\u0085\u009F world';
        final List<int> rawMagic = <int>[
          ...kZapMagicPrefix,
          ...utf8.encode(spoofed),
        ];
        final ZapDecodeResult? decoded = ZapMessageCodec.decode(rawMagic);
        expect(decoded, isNotNull);
        expect(decoded!.message, 'Hello world');

        const String emojiAndZwnj = 'Hi \u{1F469}\u200D\u{1F680} می\u200Cخواهم';
        final List<int> encodedZwj = ZapMessageCodec.encode(
          '$emojiAndZwnj\u202E',
        );
        final ZapDecodeResult? decodedZwj = ZapMessageCodec.decode(encodedZwj);
        expect(decodedZwj, isNotNull);
        expect(decodedZwj!.message, emojiAndZwnj);
        expect(decodedZwj.message.contains('\u200D'), isTrue);
        expect(decodedZwj.message.contains('\u200C'), isTrue);
        expect(decodedZwj.message.contains('\u202E'), isFalse);
      },
    );

    test('decodes legacy printable UTF-8 and rejects binary ABI payloads', () {
      final ZapDecodeResult? legacy = ZapMessageCodec.decode(
        'Hello alien'.codeUnits,
      );
      expect(legacy, isNotNull);
      expect(legacy!.hasMagicPrefix, isFalse);
      expect(legacy.message, 'Hello alien');

      expect(
        ZapMessageCodec.decode(<int>[0x00, 0x01, 0xFE, 0xFF, 0x10]),
        isNull,
      );
    });
  });

  group('FiatPriceService', () {
    test('fetches prices, keeps cache on failure, and formats USD', () async {
      int calls = 0;
      bool shouldFail = false;
      DateTime clock = DateTime(2026, 11, 28, 12);
      final FiatPriceService service = FiatPriceService(
        now: () => clock,
        fetcher: () async {
          calls += 1;
          if (shouldFail) {
            throw Exception('offline');
          }
          return FiatPriceSnapshot(
            znnUsd: 0.62,
            qsrUsd: 0.031,
            updatedAt: clock,
          );
        },
      );
      addTearDown(service.dispose);

      await service.refresh();
      expect(calls, 1);
      expect(service.znnUsd, 0.62);
      expect(service.qsrUsd, 0.031);

      // Fresh within 60s -> no redundant fetch.
      await service.refresh();
      expect(calls, 1);

      // Stale + offline failure -> retains cached snapshot.
      clock = clock.add(const Duration(seconds: 65));
      shouldFail = true;
      await service.refresh();
      expect(calls, 2);
      expect(service.znnUsd, 0.62);
      expect(service.qsrUsd, 0.031);

      // Formatting rules: 4 decimals under $1, 2 decimals >= $1, masked hidden.
      expect(FiatPriceService.formatUsd(0.0412), r'$0.0412');
      expect(FiatPriceService.formatUsd(0.93, approximate: true), r'≈ $0.9300');
      expect(
        FiatPriceService.formatUsd(1146.07, approximate: true),
        r'≈ $1,146.07',
      );
      expect(
        FiatPriceService.formatUsd(1146.07, approximate: true, hidden: true),
        '≈ ••••',
      );
    });

    test(
      'fetchFromUri uses only zenon-2 (ignores ambiguous IDs) and times out '
      'stalled HTTP bodies',
      () => HttpOverrides.runWithHttpOverrides(() async {
        final HttpServer server = await HttpServer.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        addTearDown(() => server.close(force: true));

        server.listen((HttpRequest req) async {
          if (req.uri.path == '/prices') {
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..write(
                jsonEncode(const <String, dynamic>{
                  'zenon-2': <String, num>{'usd': 0.75},
                  'zenon': <String, num>{'usd': 999},
                  'quasar-2': <String, num>{'usd': 12.34},
                  'quasar': <String, num>{'usd': 56.78},
                }),
              );
            await req.response.close();
          } else if (req.uri.path == '/stall') {
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..write('{"zenon-2":');
            await req.response.flush();
            // Intentionally never close so body read stalls.
          }
        });

        final Uri priceUri = Uri.parse(
          'http://${server.address.address}:${server.port}/prices',
        );
        final FiatPriceSnapshot? snap = await FiatPriceService.fetchFromUri(
          priceUri,
        );
        expect(snap, isNotNull);
        expect(snap!.znnUsd, 0.75);
        expect(snap.qsrUsd, isNull);

        final FiatPriceService znnOnlyService = FiatPriceService()
          ..setPricesForTesting(znnUsd: 0.75);
        addTearDown(znnOnlyService.dispose);
        // Zero QSR + priced ZNN -> honest total.
        expect(
          znnOnlyService.totalDualCoinUsd(
            znnRaw: BigInt.from(100) * BigInt.from(10).pow(coinDecimals),
            qsrRaw: BigInt.zero,
          ),
          closeTo(75.0, 0.001),
        );
        // Nonzero QSR with null qsrUsd -> must return null so QSR-heavy
        // wallets never display a misleading ZNN-only combined total.
        expect(
          znnOnlyService.totalDualCoinUsd(
            znnRaw: BigInt.from(100) * BigInt.from(10).pow(coinDecimals),
            qsrRaw: BigInt.from(50000) * BigInt.from(10).pow(coinDecimals),
          ),
          isNull,
        );
        expect(
          znnOnlyService.totalDualCoinUsd(
            znnRaw: BigInt.zero,
            qsrRaw: BigInt.from(50000) * BigInt.from(10).pow(coinDecimals),
          ),
          isNull,
        );

        final Uri stallUri = Uri.parse(
          'http://${server.address.address}:${server.port}/stall',
        );
        final FiatPriceService service = FiatPriceService(
          fetcher: () => FiatPriceService.fetchFromUri(
            stallUri,
            timeout: const Duration(milliseconds: 120),
          ),
        );
        addTearDown(service.dispose);

        await service.refresh(force: true);
        expect(service.isFetching, isFalse);
        expect(service.hasPrices, isFalse);
      }, _AllowLocalHttpOverrides()),
    );
  });

  group('InFlightTxTracker & root SendTransactionBloc tracking', () {
    test('tracks broadcast block until momentum confirmation', () async {
      final Hash hash = Hash.parse(
        '0000000000000000000000000000000000000000000000000000000000000001',
      );
      bool confirmedOnChain = false;
      InFlightTx? callbackTx;

      final InFlightTxTracker tracker = InFlightTxTracker(
        pollInterval: const Duration(hours: 1),
        blockFetcher: (Hash requested) async {
          if (!confirmedOnChain) {
            return null;
          }
          return AccountBlock.fromJson(<String, dynamic>{
            'version': 1,
            'chainIdentifier': 1,
            'blockType': 2,
            'hash': requested.toString(),
            'previousHash': emptyHash.toString(),
            'height': 1,
            'momentumAcknowledged': <String, dynamic>{
              'hash': emptyHash.toString(),
              'height': 100,
            },
            'address': 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d',
            'toAddress': 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7',
            'amount': '100000000',
            'tokenStandard': znnTokenStandard,
            'fromBlockHash': emptyHash.toString(),
            'descendantBlocks': const <dynamic>[],
            'data': '',
            'fusedPlasma': 21000,
            'difficulty': 0,
            'nonce': '0000000000000000',
            'basePlasma': 21000,
            'usedPlasma': 21000,
            'changesHash': emptyHash.toString(),
            'publicKey': '',
            'signature': '',
            'confirmationDetail': <String, dynamic>{
              'numConfirmations': 1,
              'momentumHeight': 3281880,
              'momentumHash': emptyHash.toString(),
              'momentumTimestamp': 1700000000,
            },
          });
        },
      );
      addTearDown(tracker.dispose);

      final String id = tracker.trackSending(
        fromAddress: 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d',
        label: 'Sending 12.5 ZNN',
        amountDisplay: '12.5',
        symbol: 'ZNN',
      );
      expect(tracker.hasActive, isTrue);
      expect(tracker.primaryActive?.status, InFlightTxStatus.sending);

      tracker.markBroadcast(
        id,
        hash: hash,
        onConfirmed: (InFlightTx tx) => callbackTx = tx,
      );
      expect(tracker.primaryActive?.status, InFlightTxStatus.waitingMomentum);

      await tracker.pollNow();
      expect(tracker.hasActive, isTrue);
      expect(callbackTx, isNull);

      confirmedOnChain = true;
      await tracker.pollNow();
      expect(tracker.hasActive, isFalse);
      expect(callbackTx, isNotNull);
      expect(callbackTx!.momentumHeight, 3281880);
    });

    test('expires stalled sending entries after sendingTimeout', () async {
      DateTime clock = DateTime(2026, 11, 28, 12);
      final InFlightTxTracker tracker = InFlightTxTracker(
        pollInterval: const Duration(hours: 1),
        now: () => clock,
        blockFetcher: (_) async => null,
      );
      addTearDown(tracker.dispose);

      tracker.trackSending(
        fromAddress: 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d',
        label: 'Sending 1 ZNN',
      );
      expect(tracker.hasActive, isTrue);

      clock = clock.add(const Duration(minutes: 4));
      await tracker.pollNow();
      expect(tracker.hasActive, isTrue);

      clock = clock.add(const Duration(minutes: 2));
      await tracker.pollNow();
      expect(tracker.hasActive, isFalse);
    });

    test('measures maxWatchDuration from broadcastAt and discards stale '
        'confirmations after clear()', () async {
      DateTime clock = DateTime(2026, 11, 29, 12);
      final Hash hash = Hash.parse(
        '0000000000000000000000000000000000000000000000000000000000000002',
      );
      final AccountBlock confirmedBlock = AccountBlock.fromJson(
        <String, dynamic>{
          'version': 1,
          'chainIdentifier': 1,
          'blockType': 2,
          'hash': hash.toString(),
          'previousHash': emptyHash.toString(),
          'height': 1,
          'momentumAcknowledged': <String, dynamic>{
            'hash': emptyHash.toString(),
            'height': 100,
          },
          'address': 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d',
          'toAddress': 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7',
          'amount': '100000000',
          'tokenStandard': znnTokenStandard,
          'fromBlockHash': emptyHash.toString(),
          'descendantBlocks': const <dynamic>[],
          'data': '',
          'fusedPlasma': 21000,
          'difficulty': 0,
          'nonce': '0000000000000000',
          'basePlasma': 21000,
          'usedPlasma': 21000,
          'changesHash': emptyHash.toString(),
          'publicKey': '',
          'signature': '',
          'confirmationDetail': <String, dynamic>{
            'numConfirmations': 1,
            'momentumHeight': 3281999,
            'momentumHash': emptyHash.toString(),
            'momentumTimestamp': 1700000000,
          },
        },
      );

      // Part 1: slow 4-min PoW + 3-min momentum wait (7 min since createdAt,
      // only 3 min since broadcastAt) must NOT expire before 5 min post-tx.
      bool confirmNow = false;
      final InFlightTxTracker watchTracker = InFlightTxTracker(
        pollInterval: const Duration(hours: 1),
        now: () => clock,
        blockFetcher: (_) async => confirmNow ? confirmedBlock : null,
      );
      addTearDown(watchTracker.dispose);

      final String slowId = watchTracker.trackSending(
        fromAddress: 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d',
        label: 'Sending 1 ZNN',
      );
      clock = clock.add(const Duration(minutes: 4));
      watchTracker.markBroadcast(slowId, hash: hash);
      expect(watchTracker.findById(slowId)?.broadcastAt, clock);

      clock = clock.add(const Duration(minutes: 3));
      await watchTracker.pollNow();
      expect(watchTracker.hasActive, isTrue);

      confirmNow = true;
      await watchTracker.pollNow();
      expect(watchTracker.hasActive, isFalse);

      // Part 2: clear() while _blockFetcher is suspended discards stale
      // confirmation and never fires onAnyConfirmed / per-tx callback.
      final Completer<AccountBlock?> fetchGate = Completer<AccountBlock?>();
      int anyConfirmedCalls = 0;
      int txConfirmedCalls = 0;
      final InFlightTxTracker genTracker = InFlightTxTracker(
        pollInterval: const Duration(hours: 1),
        now: () => clock,
        onAnyConfirmed: (_) => anyConfirmedCalls += 1,
        blockFetcher: (_) => fetchGate.future,
      );
      addTearDown(genTracker.dispose);

      genTracker.trackPublishedBlock(
        hash: hash,
        fromAddress: 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d',
        label: 'Sending 2 ZNN',
        onConfirmed: (_) => txConfirmedCalls += 1,
      );
      final Future<void> pollFuture = genTracker.pollNow();
      genTracker.clear();
      fetchGate.complete(confirmedBlock);
      await pollFuture;

      expect(anyConfirmedCalls, 0);
      expect(txConfirmedCalls, 0);
      expect(genTracker.hasActive, isFalse);
    });

    test('SendTransactionBloc updates InFlightTxTracker directly on broadcast '
        'and failure even without a mounted TransferTabChild', () async {
      const String from = 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d';
      const String to = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
      final Hash publishedHash = Hash.parse(
        '0000000000000000000000000000000000000000000000000000000000000077',
      );

      final _MockAccountBlockUtils mockBlockUtils = _MockAccountBlockUtils();
      final _MockZenonAddressUtils mockAddrUtils = _MockZenonAddressUtils();
      when(mockAddrUtils.refreshBalance).thenReturn(null);

      final AccountBlockTemplate publishedBlock = AccountBlockTemplate.send(
        Address.parse(to),
        kZnnCoin.tokenStandard,
        BigInt.from(100000000),
      )..hash = publishedHash;

      final InFlightTxTracker tracker = InFlightTxTracker(
        pollInterval: const Duration(hours: 1),
        blockFetcher: (_) async => null,
      );
      addTearDown(tracker.dispose);

      final SendTransactionBloc bloc = SendTransactionBloc(
        accountBlockUtilsHelper: mockBlockUtils,
        zenonAddressUtils: mockAddrUtils,
        inFlightTxTracker: tracker,
      );
      addTearDown(bloc.close);

      when(
        () => mockBlockUtils.createAccountBlock(
          any(),
          any(),
          address: any(named: 'address'),
          waitForRequiredPlasma: any(named: 'waitForRequiredPlasma'),
        ),
      ).thenAnswer((_) async => publishedBlock);

      final String okId = tracker.trackSending(
        fromAddress: from,
        label: 'Sending 1 ZNN',
      );
      bloc.add(
        SendTransactionInitiate(
          fromAddress: from,
          toAddress: to,
          amount: BigInt.from(100000000),
          token: kZnnCoin,
          inFlightTrackerId: okId,
        ),
      );
      await bloc.stream.firstWhere(
        (SendTransactionState s) => s.status == SendTransactionStatus.success,
      );
      expect(tracker.findById(okId)?.status, InFlightTxStatus.waitingMomentum);
      expect(tracker.findById(okId)?.hash, publishedHash);

      when(
        () => mockBlockUtils.createAccountBlock(
          any(),
          any(),
          address: any(named: 'address'),
          waitForRequiredPlasma: any(named: 'waitForRequiredPlasma'),
        ),
      ).thenThrow(SyriusException('PoW failed'));

      final String failId = tracker.trackSending(
        fromAddress: from,
        label: 'Sending 2 ZNN',
      );
      bloc.add(
        SendTransactionInitiate(
          fromAddress: from,
          toAddress: to,
          amount: BigInt.from(200000000),
          token: kZnnCoin,
          inFlightTrackerId: failId,
        ),
      );
      await bloc.stream.firstWhere(
        (SendTransactionState s) => s.status == SendTransactionStatus.failure,
      );
      expect(tracker.findById(failId), isNull);
    });

    test(
      'generation-owned polling lets post-clear() session poll, confirm, and '
      'expire while pre-clear() RPC hangs, and bounds RPCs with timeout',
      () async {
        DateTime clock = DateTime(2026, 11, 29, 12);
        final Hash hashGen0 = Hash.parse(
          '0000000000000000000000000000000000000000000000000000000000000011',
        );
        final Hash hashGen1A = Hash.parse(
          '0000000000000000000000000000000000000000000000000000000000000012',
        );
        final Hash hashGen1B = Hash.parse(
          '0000000000000000000000000000000000000000000000000000000000000013',
        );

        final Completer<AccountBlock?> gen0Hang = Completer<AccountBlock?>();
        final Completer<AccountBlock?> gen1BHang = Completer<AccountBlock?>();
        int gen1BFetchCount = 0;
        final List<String> confirmedIds = <String>[];
        final List<String> anyConfirmedIds = <String>[];

        final InFlightTxTracker tracker = InFlightTxTracker(
          pollInterval: const Duration(hours: 1),
          blockFetchTimeout: const Duration(seconds: 10),
          now: () => clock,
          onAnyConfirmed: (InFlightTx tx) => anyConfirmedIds.add(tx.id),
          blockFetcher: (Hash hash) {
            if (hash == hashGen0) {
              return gen0Hang.future;
            }
            if (hash == hashGen1A) {
              return Future<AccountBlock?>.value(
                _buildConfirmedBlock(hash: hashGen1A, momentumHeight: 4000001),
              );
            }
            if (hash == hashGen1B) {
              gen1BFetchCount += 1;
              return gen1BHang.future;
            }
            return Future<AccountBlock?>.value();
          },
        );
        addTearDown(tracker.dispose);

        // Gen 0: start a poll whose RPC hangs indefinitely on an open socket.
        tracker.trackPublishedBlock(
          hash: hashGen0,
          fromAddress: 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d',
          label: 'Gen 0 tx',
          onConfirmed: (InFlightTx tx) => confirmedIds.add(tx.id),
        );
        final Future<void> gen0Poll = tracker.pollNow();

        // Lock clears gen 0 -> gen 1 starts with a fresh transaction + an
        // expired stalled sending entry.
        tracker.clear();
        final String stalledSendingId = tracker.trackSending(
          fromAddress: 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d',
          label: 'Stalled sending',
        );
        clock = clock.add(const Duration(minutes: 6));
        final String gen1AId = tracker.trackPublishedBlock(
          hash: hashGen1A,
          fromAddress: 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d',
          label: 'Gen 1 tx A',
          onConfirmed: (InFlightTx tx) => confirmedIds.add(tx.id),
        );

        // Even while gen0Poll is still suspended, gen 1 polls, confirms
        // gen1AId, and expires stalledSendingId!
        await tracker.pollNow();
        expect(tracker.findById(stalledSendingId), isNull);
        expect(tracker.findById(gen1AId), isNull);
        expect(confirmedIds, <String>[gen1AId]);
        expect(anyConfirmedIds, <String>[gen1AId]);

        // Start a hung poll in gen 1, then release gen0Hang so gen 0's finally
        // executes while gen 1 is actively polling. Gen 0's finally MUST NOT
        // clear gen 1's lock!
        tracker.trackPublishedBlock(
          hash: hashGen1B,
          fromAddress: 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d',
          label: 'Gen 1 tx B',
        );
        final Future<void> gen1BPoll = tracker.pollNow();
        expect(gen1BFetchCount, 1);

        gen0Hang.complete(_buildConfirmedBlock(hash: hashGen0));
        await gen0Poll;

        // Because gen 1's lock stayed intact, a concurrent pollNow() is skipped
        // instead of double-fetching hashGen1B.
        await tracker.pollNow();
        expect(gen1BFetchCount, 1);

        gen1BHang.complete(_buildConfirmedBlock(hash: hashGen1B));
        await gen1BPoll;
        expect(tracker.hasActive, isFalse);

        // Silent RPC exceeding blockFetchTimeout fails cleanly without wedging
        // subsequent polls.
        int timeoutCalls = 0;
        final Hash hashTimeout = Hash.parse(
          '0000000000000000000000000000000000000000000000000000000000000014',
        );
        final InFlightTxTracker timeoutTracker = InFlightTxTracker(
          pollInterval: const Duration(hours: 1),
          blockFetchTimeout: const Duration(milliseconds: 50),
          blockFetcher: (Hash hash) {
            timeoutCalls += 1;
            if (timeoutCalls == 1) {
              return Completer<AccountBlock?>().future;
            }
            return Future<AccountBlock?>.value(
              _buildConfirmedBlock(hash: hash, momentumHeight: 4000002),
            );
          },
        );
        addTearDown(timeoutTracker.dispose);

        timeoutTracker.trackPublishedBlock(
          hash: hashTimeout,
          fromAddress: 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d',
          label: 'Timeout recovery tx',
        );
        await timeoutTracker.pollNow();
        expect(timeoutCalls, 1);
        expect(timeoutTracker.hasActive, isTrue);

        await timeoutTracker.pollNow();
        expect(timeoutCalls, 2);
        expect(timeoutTracker.hasActive, isFalse);
      },
    );

    test('stops confirmation delivery immediately if clear() or dispose() runs '
        'during notifyListeners(), onConfirmed, or onAnyConfirmed', () async {
      final Hash h1 = Hash.parse(
        '0000000000000000000000000000000000000000000000000000000000000021',
      );
      final Hash h2 = Hash.parse(
        '0000000000000000000000000000000000000000000000000000000000000022',
      );

      // Case 1: clear() inside notifyListeners() suppresses all callbacks.
      int c1Confirmed = 0;
      int c1Any = 0;
      late final InFlightTxTracker t1;
      t1 = InFlightTxTracker(
        pollInterval: const Duration(hours: 1),
        onAnyConfirmed: (_) => c1Any += 1,
        blockFetcher: (Hash h) async => _buildConfirmedBlock(hash: h),
      );
      addTearDown(t1.dispose);
      t1.trackPublishedBlock(
        hash: h1,
        fromAddress: 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d',
        label: 'Tx 1',
        onConfirmed: (_) => c1Confirmed += 1,
      );
      t1.addListener(t1.clear);
      await t1.pollNow();
      expect(c1Confirmed, 0);
      expect(c1Any, 0);

      // Case 2: clear() inside tx1's onConfirmed suppresses onAnyConfirmed
      // for tx1 AND suppresses tx2 entirely.
      final List<String> c2Events = <String>[];
      late final InFlightTxTracker t2;
      t2 = InFlightTxTracker(
        pollInterval: const Duration(hours: 1),
        onAnyConfirmed: (InFlightTx tx) => c2Events.add('any:${tx.label}'),
        blockFetcher: (Hash h) async => _buildConfirmedBlock(hash: h),
      );
      addTearDown(t2.dispose);
      t2
        ..trackPublishedBlock(
          hash: h1,
          fromAddress: 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d',
          label: 'Tx 1',
          onConfirmed: (InFlightTx tx) {
            c2Events.add('cb:${tx.label}');
            t2.clear();
          },
        )
        ..trackPublishedBlock(
          hash: h2,
          fromAddress: 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d',
          label: 'Tx 2',
          onConfirmed: (InFlightTx tx) => c2Events.add('cb:${tx.label}'),
        );
      await t2.pollNow();
      expect(c2Events, <String>['cb:Tx 1']);

      // Case 3: clear() inside tx1's onAnyConfirmed suppresses tx2.
      final List<String> c3Events = <String>[];
      late final InFlightTxTracker t3;
      t3 = InFlightTxTracker(
        pollInterval: const Duration(hours: 1),
        onAnyConfirmed: (InFlightTx tx) {
          c3Events.add('any:${tx.label}');
          t3.clear();
        },
        blockFetcher: (Hash h) async => _buildConfirmedBlock(hash: h),
      );
      addTearDown(t3.dispose);
      t3
        ..trackPublishedBlock(
          hash: h1,
          fromAddress: 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d',
          label: 'Tx 1',
          onConfirmed: (InFlightTx tx) => c3Events.add('cb:${tx.label}'),
        )
        ..trackPublishedBlock(
          hash: h2,
          fromAddress: 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d',
          label: 'Tx 2',
          onConfirmed: (InFlightTx tx) => c3Events.add('cb:${tx.label}'),
        );
      await t3.pollNow();
      expect(c3Events, <String>['cb:Tx 1', 'any:Tx 1']);

      // Case 4: dispose() inside tx1's onConfirmed (after notifyListeners()
      // returns) suppresses onAnyConfirmed for tx1 AND suppresses tx2.
      final List<String> c4Events = <String>[];
      late final InFlightTxTracker t4;
      t4 = InFlightTxTracker(
        pollInterval: const Duration(hours: 1),
        onAnyConfirmed: (InFlightTx tx) => c4Events.add('any:${tx.label}'),
        blockFetcher: (Hash h) async => _buildConfirmedBlock(hash: h),
      );
      t4
        ..trackPublishedBlock(
          hash: h1,
          fromAddress: 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d',
          label: 'Tx 1',
          onConfirmed: (InFlightTx tx) {
            c4Events.add('cb:${tx.label}');
            t4.dispose();
          },
        )
        ..trackPublishedBlock(
          hash: h2,
          fromAddress: 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d',
          label: 'Tx 2',
          onConfirmed: (InFlightTx tx) => c4Events.add('cb:${tx.label}'),
        );
      await t4.pollNow();
      expect(c4Events, <String>['cb:Tx 1']);
    });
  });

  group('ReleaseUpdateService', () {
    test('compares pre-release semver versions accurately', () {
      expect(
        ReleaseUpdateService.normalizeVersionString('v0.3.0-rc1'),
        '0.3.0-rc1',
      );
      expect(
        ReleaseUpdateService.isRemoteVersionNewer(
          remoteVersion: '0.3.0',
          localVersion: '0.3.0-rc1',
        ),
        isTrue,
      );
      expect(
        ReleaseUpdateService.isRemoteVersionNewer(
          remoteVersion: '0.3.0-rc1',
          localVersion: '0.3.0',
        ),
        isFalse,
      );
      expect(
        ReleaseUpdateService.isRemoteVersionNewer(
          remoteVersion: '0.3.0-rc2',
          localVersion: '0.3.0-rc1',
        ),
        isTrue,
      );
      expect(
        ReleaseUpdateService.isRemoteVersionNewer(
          remoteVersion: '0.3.0-rc10',
          localVersion: '0.3.0-rc2',
        ),
        isTrue,
      );
      expect(
        ReleaseUpdateService.syriusReleasesUri.toString(),
        'https://api.github.com/repos/zenon-network/syrius/releases?per_page=20',
      );
      expect(
        ReleaseUpdateService.goZenonReleasesUri.toString(),
        'https://api.github.com/repos/zenon-network/go-zenon/releases?per_page=20',
      );
      expect(
        ReleaseUpdateService.isRemoteVersionNewer(
          remoteVersion: 'v0.0.10-alphanet',
          localVersion: '0.0.10-alphanet',
        ),
        isFalse,
      );
      // Zenon -alphanet channel ordering & pre-release gating:
      // 0.2.5-alphanet > 0.2.4-alphanet
      // 0.3.0-rc.1 < 0.3.0-rc.2 < 0.3.0-alphanet <= 0.3.0
      expect(
        ReleaseUpdateService.isRemoteVersionNewer(
          remoteVersion: '0.2.5-alphanet',
          localVersion: '0.2.4-alphanet',
        ),
        isTrue,
      );
      expect(
        ReleaseUpdateService.isRemoteVersionNewer(
          remoteVersion: '0.3.0-rc.2',
          localVersion: '0.3.0-rc.1',
        ),
        isTrue,
      );
      expect(
        ReleaseUpdateService.isRemoteVersionNewer(
          remoteVersion: '0.3.0-alphanet',
          localVersion: '0.3.0-rc.2',
        ),
        isTrue,
      );
      expect(
        ReleaseUpdateService.isRemoteVersionNewer(
          remoteVersion: '0.3.0',
          localVersion: '0.3.0-alphanet',
        ),
        isTrue,
      );
      // Stable / -alphanet builds ignore -rc / -beta / -alpha pre-releases.
      expect(
        ReleaseUpdateService.isRemoteVersionNewer(
          remoteVersion: '0.3.0-rc.1',
          localVersion: '0.2.5-alphanet',
        ),
        isFalse,
      );
      expect(
        ReleaseUpdateService.isRemoteVersionNewer(
          remoteVersion: '0.3.0-beta.1',
          localVersion: '0.2.5',
        ),
        isFalse,
      );
      expect(
        ReleaseUpdateService.isRemoteVersionNewer(
          remoteVersion: '0.3.0-alpha.1',
          localVersion: '0.2.5-alphanet',
        ),
        isFalse,
      );
    });

    test(
      'parses /releases JSON arrays skipping drafts and ranking -alphanet '
      'above RCs',
      () => HttpOverrides.runWithHttpOverrides(() async {
        final HttpServer server = await HttpServer.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        addTearDown(() => server.close(force: true));

        server.listen((HttpRequest req) async {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode(<Map<String, dynamic>>[
                <String, dynamic>{
                  'tag_name': 'v9.9.9-alphanet',
                  'draft': true,
                  'prerelease': false,
                  'html_url': 'https://example.invalid/draft',
                },
                <String, dynamic>{
                  'tag_name': 'v0.3.0-rc.2',
                  'draft': false,
                  'prerelease': true,
                  'html_url': 'https://example.invalid/rc2',
                },
                <String, dynamic>{
                  'tag_name': 'v0.2.4-alphanet',
                  'draft': false,
                  'prerelease': true,
                  'html_url': 'https://example.invalid/024',
                },
                <String, dynamic>{
                  'tag_name': 'v0.2.5-alphanet',
                  'draft': false,
                  'prerelease': true,
                  'html_url': 'https://example.invalid/025',
                },
              ]),
            );
          await req.response.close();
        });

        final Uri releasesUri = Uri.parse(
          'http://${server.address.address}:${server.port}/releases?per_page=20',
        );

        // On -alphanet build: skips draft & v0.3.0-rc.2, picks v0.2.5-alphanet.
        final ReleaseInfo? stablePick = await ReleaseUpdateService.fetchFromUri(
          releasesUri,
          repo: ReleaseUpdateService.kSyriusRepo,
          localVersion: '0.2.4-alphanet',
        );
        expect(stablePick, isNotNull);
        expect(stablePick!.tagName, 'v0.2.5-alphanet');
        expect(stablePick.version, '0.2.5-alphanet');

        // On RC build: sees v0.3.0-rc.2 (skipping draft).
        final ReleaseInfo? rcPick = await ReleaseUpdateService.fetchFromUri(
          releasesUri,
          repo: ReleaseUpdateService.kSyriusRepo,
          localVersion: '0.3.0-rc.1',
        );
        expect(rcPick, isNotNull);
        expect(rcPick!.tagName, 'v0.3.0-rc.2');

        // When 0.3.0-alphanet ships, RC build picks 0.3.0-alphanet over rc.2.
        final ReleaseInfo? rcToAlphanet =
            ReleaseUpdateService.selectBestReleaseFromJson(
              const <Map<String, dynamic>>[
                <String, dynamic>{
                  'tag_name': 'v0.3.0-rc.2',
                  'draft': false,
                  'prerelease': true,
                },
                <String, dynamic>{
                  'tag_name': 'v0.3.0-alphanet',
                  'draft': false,
                  'prerelease': true,
                },
              ],
              repo: ReleaseUpdateService.kSyriusRepo,
              localVersion: '0.3.0-rc.1',
            );
        expect(rcToAlphanet?.version, '0.3.0-alphanet');
      }, _AllowLocalHttpOverrides()),
    );

    test('detects newer semver releases and survives offline errors', () async {
      final ReleaseUpdateService service = ReleaseUpdateService(
        currentSyriusVersion: '0.2.5',
        currentEmbeddedNodeVersion: 'v0.0.8',
        fetcher: (String repo) async {
          if (repo == ReleaseUpdateService.kSyriusRepo) {
            return const ReleaseInfo(
              repo: ReleaseUpdateService.kSyriusRepo,
              tagName: 'v0.3.0',
              version: '0.3.0',
              htmlUrl:
                  'https://github.com/zenon-network/syrius/releases/v0.3.0',
              isNewer: false,
            );
          }
          return const ReleaseInfo(
            repo: ReleaseUpdateService.kGoZenonRepo,
            tagName: 'v0.0.10-alphanet',
            version: '0.0.10-alphanet',
            htmlUrl:
                'https://github.com/zenon-network/go-zenon/releases/v0.0.10-alphanet',
            isNewer: false,
          );
        },
      );
      addTearDown(service.dispose);

      await service.checkNow();
      expect(service.hasSyriusUpdate, isTrue);
      expect(service.syriusRelease?.version, '0.3.0');
      expect(service.hasEmbeddedNodeUpdate, isTrue);
      expect(service.embeddedNodeRelease?.version, '0.0.10-alphanet');

      service.setCurrentEmbeddedNodeVersion('v0.0.10-alphanet');
      expect(service.hasEmbeddedNodeUpdate, isFalse);
    });

    test(
      'times out stalled HTTP response bodies without sticking',
      () => HttpOverrides.runWithHttpOverrides(() async {
        final HttpServer server = await HttpServer.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        addTearDown(() => server.close(force: true));

        server.listen((HttpRequest req) async {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write('{"tag_name":');
          await req.response.flush();
        });

        final Uri stallUri = Uri.parse(
          'http://${server.address.address}:${server.port}/latest',
        );
        final ReleaseUpdateService service = ReleaseUpdateService(
          fetcher: (String repo) => ReleaseUpdateService.fetchFromUri(
            stallUri,
            repo: repo,
            timeout: const Duration(milliseconds: 120),
          ),
        );
        addTearDown(service.dispose);

        await service.checkNow(force: true);
        expect(service.isChecking, isFalse);
        expect(service.hasSyriusUpdate, isFalse);
      }, _AllowLocalHttpOverrides()),
    );

    test(
      'follows Link rel="next" pagination to find eligible releases and '
      'reports incomplete when page cap is exhausted',
      () => HttpOverrides.runWithHttpOverrides(() async {
        final HttpServer server = await HttpServer.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        addTearDown(() => server.close(force: true));

        final List<String> fetchedPaths = <String>[];
        server.listen((HttpRequest req) async {
          fetchedPaths.add(req.uri.toString());
          final String page = req.uri.queryParameters['page'] ?? '1';
          final String path = req.uri.path;
          final String base = 'http://${server.address.address}:${server.port}';

          if (path == '/paged-ok') {
            if (page == '1') {
              req.response
                ..statusCode = HttpStatus.ok
                ..headers.contentType = ContentType.json
                ..headers.set(
                  'link',
                  '<$base/paged-ok?page=2>; rel="next", '
                      '<$base/paged-ok?page=3>; rel="last"',
                )
                ..write(
                  jsonEncode(<Map<String, dynamic>>[
                    for (int i = 1; i <= 5; i++)
                      <String, dynamic>{
                        'tag_name': 'v0.3.0-rc.$i',
                        'draft': false,
                        'prerelease': true,
                      },
                    const <String, dynamic>{
                      'tag_name': 'v9.9.9-alphanet',
                      'draft': true,
                      'prerelease': false,
                    },
                  ]),
                );
            } else if (page == '2') {
              req.response
                ..statusCode = HttpStatus.ok
                ..headers.contentType = ContentType.json
                ..headers.set('link', '<$base/paged-ok?page=3>; rel="next"')
                ..write(
                  jsonEncode(const <Map<String, dynamic>>[
                    <String, dynamic>{
                      'tag_name': 'v0.2.5-alphanet',
                      'draft': false,
                      'prerelease': true,
                      'html_url': 'https://example.invalid/025',
                    },
                  ]),
                );
            } else {
              req.response
                ..statusCode = HttpStatus.internalServerError
                ..write('should not fetch page 3 once eligible found');
            }
          } else {
            // /paged-incomplete: endless RC-only pages with rel="next".
            final int nextPage = (int.tryParse(page) ?? 1) + 1;
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..headers.set(
                'link',
                '<$base/paged-incomplete?page=$nextPage>; rel="next"',
              )
              ..write(
                jsonEncode(<Map<String, dynamic>>[
                  <String, dynamic>{
                    'tag_name': 'v0.3.0-rc.$page',
                    'draft': false,
                    'prerelease': true,
                  },
                ]),
              );
          }
          await req.response.close();
        });

        final String base = 'http://${server.address.address}:${server.port}';

        // 1. Multi-page discovery skips RC-only page 1, discovers
        //    v0.2.5-alphanet on page 2, and stops before page 3.
        final ReleaseInfo? discovered = await ReleaseUpdateService.fetchFromUri(
          Uri.parse('$base/paged-ok?page=1'),
          repo: ReleaseUpdateService.kSyriusRepo,
          localVersion: '0.2.4-alphanet',
        );
        expect(discovered?.version, '0.2.5-alphanet');
        expect(fetchedPaths, <String>['/paged-ok?page=1', '/paged-ok?page=2']);

        // 2. Exhausting maxPages while rel="next" remains reports incomplete
        //    instead of falsely claiming up to date.
        fetchedPaths.clear();
        final ReleaseFetchResult capped =
            await ReleaseUpdateService.fetchCandidatesFromUri(
              Uri.parse('$base/paged-incomplete?page=1'),
              repo: ReleaseUpdateService.kSyriusRepo,
              localVersion: '0.2.4-alphanet',
              maxPages: 2,
            );
        expect(capped.incomplete, isTrue);
        expect(fetchedPaths, <String>[
          '/paged-incomplete?page=1',
          '/paged-incomplete?page=2',
        ]);

        final ReleaseInfo? cappedFetch =
            await ReleaseUpdateService.fetchFromUri(
              Uri.parse('$base/paged-incomplete?page=1'),
              repo: ReleaseUpdateService.kSyriusRepo,
              localVersion: '0.2.4-alphanet',
              maxPages: 2,
            );
        expect(cappedFetch, isNull);

        final ReleaseUpdateService service = ReleaseUpdateService(
          currentSyriusVersion: '0.2.4-alphanet',
          currentEmbeddedNodeVersion: '1.4.0-alphanet',
          maxPages: 2,
          releasesUriBuilder: (String repo) =>
              repo == ReleaseUpdateService.kSyriusRepo
              ? Uri.parse('$base/paged-incomplete?page=1')
              : Uri.parse('$base/paged-ok?page=1'),
        );
        addTearDown(service.dispose);

        await service.checkNow(force: true);
        expect(service.lastCheckIncomplete, isTrue);
        expect(service.lastCheckedAt, isNull);
      }, _AllowLocalHttpOverrides()),
    );

    test(
      'retains parsed release candidates so updating local embedded node '
      'version re-selects eligible channel without another HTTP fetch',
      () => HttpOverrides.runWithHttpOverrides(() async {
        final HttpServer server = await HttpServer.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        addTearDown(() => server.close(force: true));

        int nodeFetchCount = 0;
        server.listen((HttpRequest req) async {
          if (req.uri.path == '/go-zenon') {
            nodeFetchCount += 1;
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..write(
                jsonEncode(const <Map<String, dynamic>>[
                  <String, dynamic>{
                    'tag_name': 'v1.5.0-rc.2',
                    'draft': false,
                    'prerelease': true,
                    'html_url': 'https://example.invalid/node-rc2',
                  },
                  <String, dynamic>{
                    'tag_name': 'v1.4.0-alphanet',
                    'draft': false,
                    'prerelease': true,
                    'html_url': 'https://example.invalid/node-140',
                  },
                ]),
              );
          } else {
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..write(
                jsonEncode(const <Map<String, dynamic>>[
                  <String, dynamic>{
                    'tag_name': 'v0.2.5-alphanet',
                    'draft': false,
                    'prerelease': true,
                  },
                ]),
              );
          }
          await req.response.close();
        });

        final String base = 'http://${server.address.address}:${server.port}';
        final ReleaseUpdateService service = ReleaseUpdateService(
          currentSyriusVersion: '0.2.5-alphanet',
          releasesUriBuilder: (String repo) => Uri.parse(
            repo == ReleaseUpdateService.kGoZenonRepo
                ? '$base/go-zenon'
                : '$base/syrius',
          ),
        );
        addTearDown(service.dispose);

        // Initially local embedded node version is unknown (null): RC is
        // excluded and 1.4.0-alphanet is selected without flagging an update.
        await service.checkNow(force: true);
        expect(nodeFetchCount, 1);
        expect(service.lastCheckIncomplete, isFalse);
        expect(service.lastCheckedAt, isNotNull);
        expect(service.embeddedNodeRelease?.version, '1.4.0-alphanet');
        expect(service.hasEmbeddedNodeUpdate, isFalse);

        // Local node version detected later as 1.5.0-rc.1 -> immediately
        // re-selects retained 1.5.0-rc.2 with ZERO additional HTTP requests!
        service.setCurrentEmbeddedNodeVersion('1.5.0-rc.1');
        expect(nodeFetchCount, 1);
        expect(service.embeddedNodeRelease?.version, '1.5.0-rc.2');
        expect(service.hasEmbeddedNodeUpdate, isTrue);

        // Switching to a stable/-alphanet local version excludes RC again.
        service.setCurrentEmbeddedNodeVersion('1.4.0-alphanet');
        expect(nodeFetchCount, 1);
        expect(service.embeddedNodeRelease?.version, '1.4.0-alphanet');
        expect(service.hasEmbeddedNodeUpdate, isFalse);

        service.setCurrentEmbeddedNodeVersion('1.3.0-alphanet');
        expect(nodeFetchCount, 1);
        expect(service.embeddedNodeRelease?.version, '1.4.0-alphanet');
        expect(service.hasEmbeddedNodeUpdate, isTrue);
      }, _AllowLocalHttpOverrides()),
    );

    test(
      'keeps successful repo update on partial timeout throw without advancing '
      'lastCheckedAt',
      () => HttpOverrides.runWithHttpOverrides(() async {
        final HttpServer server = await HttpServer.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        addTearDown(() => server.close(force: true));

        server.listen((HttpRequest req) async {
          if (req.uri.path == '/syrius') {
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..write(
                jsonEncode(const <Map<String, dynamic>>[
                  <String, dynamic>{
                    'tag_name': 'v0.2.6-alphanet',
                    'draft': false,
                    'prerelease': true,
                    'html_url': 'https://example.invalid/syrius-026',
                  },
                ]),
              );
            await req.response.close();
            return;
          }
          // Stall response past requestTimeout to trigger TimeoutException.
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write('[{"tag_name":');
          await req.response.flush();
        });

        final String base = 'http://${server.address.address}:${server.port}';
        final ReleaseUpdateService service = ReleaseUpdateService(
          currentSyriusVersion: '0.2.5-alphanet',
          currentEmbeddedNodeVersion: '1.3.0-alphanet',
          maxPages: 1,
          requestTimeout: const Duration(milliseconds: 120),
          releasesUriBuilder: (String repo) => Uri.parse(
            repo == ReleaseUpdateService.kGoZenonRepo
                ? '$base/go-zenon?page=1'
                : '$base/syrius',
          ),
        );
        addTearDown(service.dispose);

        await service.checkNow(force: true);
        expect(service.hasSyriusUpdate, isTrue);
        expect(service.syriusRelease?.version, '0.2.6-alphanet');
        expect(service.lastCheckIncomplete, isTrue);
        expect(service.lastCheckedAt, isNull);
      }, _AllowLocalHttpOverrides()),
    );

    test(
      'preserves complete candidates across incomplete checks and marks '
      'mid-flight channel switch incomplete when next page exists',
      () => HttpOverrides.runWithHttpOverrides(() async {
        final HttpServer server = await HttpServer.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        addTearDown(() => server.close(force: true));

        String nodeMode = 'complete';
        Completer<void>? midFlightGate;
        Completer<void>? midFlightEntered;
        final String base = 'http://${server.address.address}:${server.port}';

        server.listen((HttpRequest req) async {
          if (req.uri.path == '/syrius') {
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..write(
                jsonEncode(const <Map<String, dynamic>>[
                  <String, dynamic>{
                    'tag_name': 'v0.2.6-alphanet',
                    'draft': false,
                    'prerelease': true,
                    'html_url': 'https://example.invalid/syrius-026',
                  },
                ]),
              );
            await req.response.close();
            return;
          }

          if (nodeMode == 'complete') {
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..write(
                jsonEncode(const <Map<String, dynamic>>[
                  <String, dynamic>{
                    'tag_name': 'v1.5.0-rc.2',
                    'draft': false,
                    'prerelease': true,
                    'html_url': 'https://example.invalid/node-rc2',
                  },
                  <String, dynamic>{
                    'tag_name': 'v1.4.0-alphanet',
                    'draft': false,
                    'prerelease': true,
                    'html_url': 'https://example.invalid/node-140',
                  },
                ]),
              );
            await req.response.close();
            return;
          }
          if (nodeMode == 'rc-only-next') {
            final Completer<void>? entered = midFlightEntered;
            if (entered != null && !entered.isCompleted) {
              entered.complete();
            }
            final Completer<void>? gate = midFlightGate;
            if (gate != null) {
              await gate.future;
            }
            final int page =
                int.tryParse(req.uri.queryParameters['page'] ?? '1') ?? 1;
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..headers.set(
                'link',
                '<$base/go-zenon?page=${page + 1}>; rel="next"',
              )
              ..write(
                jsonEncode(<Map<String, dynamic>>[
                  <String, dynamic>{
                    'tag_name': 'v1.5.0-rc.${page + 1}',
                    'draft': false,
                    'prerelease': true,
                  },
                ]),
              );
            await req.response.close();
            return;
          }
          await req.response.close();
        });

        final ReleaseUpdateService service = ReleaseUpdateService(
          currentSyriusVersion: '0.2.5-alphanet',
          currentEmbeddedNodeVersion: '1.3.0-alphanet',
          maxPages: 1,
          releasesUriBuilder: (String repo) => Uri.parse(
            repo == ReleaseUpdateService.kGoZenonRepo
                ? '$base/go-zenon?page=1'
                : '$base/syrius',
          ),
        );
        addTearDown(service.dispose);

        // 1. Complete check succeeds for both repos -> caches full candidates.
        await service.checkNow(force: true);
        expect(service.lastCheckIncomplete, isFalse);
        final DateTime? firstCompleteAt = service.lastCheckedAt;
        expect(firstCompleteAt, isNotNull);
        expect(service.embeddedNodeRelease?.version, '1.4.0-alphanet');
        expect(service.hasEmbeddedNodeUpdate, isTrue);

        // 2. Thread Nlwc: subsequent capped RC-only fetch with rel="next"
        //    is incomplete and MUST preserve previously complete candidates so
        //    later local-version updates still see v1.4.0-alphanet!
        nodeMode = 'rc-only-next';
        await service.checkNow(force: true);
        expect(service.lastCheckIncomplete, isTrue);
        expect(service.lastCheckedAt, firstCompleteAt);
        expect(service.embeddedNodeRelease?.version, '1.4.0-alphanet');
        service.setCurrentEmbeddedNodeVersion('1.4.0-alphanet');
        expect(service.hasEmbeddedNodeUpdate, isFalse);
        service.setCurrentEmbeddedNodeVersion('1.3.0-alphanet');
        expect(service.embeddedNodeRelease?.version, '1.4.0-alphanet');
        expect(service.hasEmbeddedNodeUpdate, isTrue);

        // 3. Thread Nlwf: check starts on RC channel ('1.5.0-rc.1'), page 1
        //    returns RC-only with rel="next" (hasNextPage == true), and BEFORE
        //    the fetch settles the local node channel switches to stable
        //    ('1.3.0-alphanet'). Must be treated as incomplete, preserve prior
        //    complete candidates/release, and NOT advance lastCheckedAt!
        service.setCurrentEmbeddedNodeVersion('1.5.0-rc.1');
        expect(service.embeddedNodeRelease?.version, '1.5.0-rc.2');
        final Completer<void> entered = Completer<void>();
        final Completer<void> gate = Completer<void>();
        midFlightEntered = entered;
        midFlightGate = gate;
        final Future<void> raceCheck = service.checkNow(force: true);
        await entered.future;
        service.setCurrentEmbeddedNodeVersion('1.3.0-alphanet');
        gate.complete();
        await raceCheck;
        expect(service.lastCheckIncomplete, isTrue);
        expect(service.lastCheckedAt, firstCompleteAt);
        expect(service.syriusCandidates, isNotEmpty);
        expect(service.embeddedNodeCandidates, hasLength(2));
        expect(service.embeddedNodeRelease?.version, '1.4.0-alphanet');
        expect(service.hasEmbeddedNodeUpdate, isTrue);

        // Unchanged RC channel still completes normally on page 1 RC hit.
        midFlightEntered = null;
        midFlightGate = null;
        service.setCurrentEmbeddedNodeVersion('1.5.0-rc.1');
        await service.checkNow(force: true);
        expect(service.lastCheckIncomplete, isFalse);
        expect(service.embeddedNodeRelease?.version, '1.5.0-rc.2');
        expect(service.hasEmbeddedNodeUpdate, isTrue);
      }, _AllowLocalHttpOverrides()),
    );
  });

  group('AppUiPreferencesNotifier extensions', () {
    test('persists seen zap hashes and recent recipient timestamps', () async {
      final AppUiPreferencesNotifier prefs = AppUiPreferencesNotifier();
      const String addr = 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d';
      const String alice = 'z1qr4pm3x9ue2a6kz0t2g8s3x5c7q1wl4r9d2a';
      const String bob = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';

      expect(prefs.hasInitializedSeenZapsFor(addr), isFalse);
      expect(prefs.hasSeenZapHash(addr, 'hash1'), isFalse);
      await prefs.seedSeenZapHashes(
        addr,
        const <String>[],
        baselineHeight: 10,
        baselineTimestampMs: 1700000000000,
      );
      expect(prefs.hasInitializedSeenZapsFor(addr), isTrue);
      expect(prefs.zapBaselineHeightFor(addr), 10);
      expect(prefs.zapBaselineTimestampMsFor(addr), 1700000000000);
      expect(prefs.isAtOrBelowZapBaseline(addr, blockHeight: 5), isTrue);
      expect(prefs.isAtOrBelowZapBaseline(addr, blockHeight: 10), isTrue);
      expect(prefs.isAtOrBelowZapBaseline(addr, blockHeight: 11), isFalse);
      expect(
        prefs.isAtOrBelowZapBaseline(
          addr,
          blockHeight: 0,
          timestampMs: 1699999999000,
        ),
        isTrue,
      );

      await prefs.markZapHashSeen(addr, 'hash1');
      expect(prefs.hasSeenZapHash(addr, 'hash1'), isTrue);

      await prefs.recordRecipientUsed(alice, timestampMs: 1000);
      await prefs.recordRecipientUsed(bob, timestampMs: 2000);
      expect(prefs.recentRecipientAddresses(), <String>[bob, alice]);
      expect(prefs.lastUsedTimestampFor(alice), 1000);
    });
  });

  group('Phase 4 Shell, Home & Transfer regression fixes', () {
    testWidgets(
      'DashboardTabChild gates CoinGecko polling on showFiatValues and seeds '
      'historical zaps silently before celebrating live arrivals',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1400, 950);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const String selfAddress = 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d';
        const String sender = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';

        final Zenon? prevZenon = app.zenon;
        final String? prevSelected = kSelectedAddress;
        final List<String?> prevList = List<String?>.from(kDefaultAddressList);
        final Map<String, String> prevLabels = Map<String, String>.from(
          kAddressLabelMap,
        );
        addTearDown(() {
          app.zenon = prevZenon;
          kSelectedAddress = prevSelected;
          kDefaultAddressList = prevList;
          kAddressLabelMap = prevLabels;
        });

        final _MockZenon mockZenon = _MockZenon();
        final _MockWsClient mockWs = _MockWsClient();
        final _MockLedgerApi mockLedger = _MockLedgerApi();
        final _MockEmbeddedApi mockEmbedded = _MockEmbeddedApi();
        final _MockPillarApi mockPillar = _MockPillarApi();
        final _MockSentinelApi mockSentinel = _MockSentinelApi();
        final _MockStakeApi mockStake = _MockStakeApi();
        when(() => mockZenon.wsClient).thenReturn(mockWs);
        when(() => mockZenon.ledger).thenReturn(mockLedger);
        when(() => mockZenon.embedded).thenReturn(mockEmbedded);
        when(() => mockEmbedded.pillar).thenReturn(mockPillar);
        when(() => mockEmbedded.sentinel).thenReturn(mockSentinel);
        when(() => mockEmbedded.stake).thenReturn(mockStake);
        when(
          () => mockWs.restartedStream,
        ).thenAnswer((_) => const Stream<bool>.empty());
        when(() => mockLedger.getAccountInfoByAddress(any())).thenAnswer(
          (_) async => AccountInfo(
            address: selfAddress,
            blockCount: 1,
            balanceInfoList: <BalanceInfoListItem>[
              BalanceInfoListItem(
                token: kZnnCoin,
                balance: BigInt.from(10) * BigInt.from(10).pow(coinDecimals),
              ),
            ],
          ),
        );
        final UncollectedReward zero = UncollectedReward.fromJson(
          const <String, dynamic>{
            'address': selfAddress,
            'znnAmount': '0',
            'qsrAmount': '0',
          },
        );
        when(
          () => mockPillar.getUncollectedReward(any()),
        ).thenAnswer((_) async => zero);
        when(
          () => mockSentinel.getUncollectedReward(any()),
        ).thenAnswer((_) async => zero);
        when(
          () => mockStake.getUncollectedReward(any()),
        ).thenAnswer((_) async => zero);

        app.zenon = mockZenon;
        kSelectedAddress = selfAddress;
        kDefaultAddressList = <String?>[selfAddress];
        kAddressLabelMap = <String, String>{selfAddress: 'Address 1'};

        final int nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final AccountBlock historicalZap = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '000000000000000000000000000000a1',
          fromAddress: sender,
          toAddress: selfAddress,
          message: 'Old historical zap',
          height: 10,
          momentumTimestampSec: nowSec - 600,
        );
        final AccountBlock page2HistoricalZap = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '000000000000000000000000000000a0',
          fromAddress: sender,
          toAddress: selfAddress,
          message: 'Page 2 old historical zap',
          height: 3,
          momentumHeight: 3281000,
          momentumTimestampSec: nowSec - 86400,
        );
        final AccountBlock liveZap = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '000000000000000000000000000000b2',
          fromAddress: sender,
          toAddress: selfAddress,
          message: 'Brand new live zap',
          height: 11,
          momentumHeight: 3281910,
          momentumTimestampSec: nowSec - 10,
        );

        final StreamController<InfiniteListState<AccountBlock>> txStream =
            StreamController<InfiniteListState<AccountBlock>>.broadcast();
        addTearDown(txStream.close);
        final InfiniteListState<AccountBlock> initialState =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[historicalZap],
              hasReachedMax: true,
            );
        final _MockLatestTransactionsBloc latestBloc =
            _MockLatestTransactionsBloc();
        when(() => latestBloc.state).thenReturn(initialState);
        when(
          () => latestBloc.isLoadingMoreListenable,
        ).thenReturn(ValueNotifier<bool>(false));
        whenListen<InfiniteListState<AccountBlock>>(
          latestBloc,
          txStream.stream,
          initialState: initialState,
        );

        final _MockPendingTransactionsBloc pendingBloc =
            _MockPendingTransactionsBloc();
        const InfiniteListState<AccountBlock> emptyPending =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[],
              hasReachedMax: true,
            );
        when(() => pendingBloc.state).thenReturn(emptyPending);
        whenListen<InfiniteListState<AccountBlock>>(
          pendingBloc,
          const Stream<InfiniteListState<AccountBlock>>.empty(),
          initialState: emptyPending,
        );

        final MultipleBalanceBloc balanceBloc = MultipleBalanceBloc(
          zenon: mockZenon,
        )..add(const MultipleBalanceFetch(addresses: <String>[selfAddress]));
        addTearDown(balanceBloc.close);

        final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
        final SelectedAddressNotifier addrNotifier = SelectedAddressNotifier();
        final FiatPriceService fiatService = FiatPriceService(
          fetcher: () async => FiatPriceSnapshot(
            znnUsd: 1,
            updatedAt: DateTime(2026, 11, 28, 12),
          ),
        );
        addTearDown(() {
          uiPrefs.dispose();
          addrNotifier.dispose();
        });

        await tester.pumpWidget(
          MultiProvider(
            providers: <SingleChildWidget>[
              ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
                value: uiPrefs,
              ),
              ChangeNotifierProvider<SelectedAddressNotifier>.value(
                value: addrNotifier,
              ),
              ChangeNotifierProvider<FiatPriceService>.value(
                value: fiatService,
              ),
              BlocProvider<MultipleBalanceBloc>.value(value: balanceBloc),
              BlocProvider<LatestTransactionsBloc>.value(value: latestBloc),
              BlocProvider<PendingTransactionsBloc>.value(value: pendingBloc),
            ],
            child: _wrapApp(const DashboardTabChild()),
          ),
        );
        await tester.pumpAndSettle();

        // Edge Thread 7 / M8: fiat polling is OFF by default (opt-in) and
        // activates/deactivates dynamically with uiPrefs.showFiatValues.
        expect(uiPrefs.showFiatValues, isFalse);
        expect(fiatService.activeConsumerCount, 0);
        expect(fiatService.isPolling, isFalse);

        uiPrefs.showFiatValues = true;
        await tester.pumpAndSettle();
        expect(fiatService.activeConsumerCount, 1);
        expect(fiatService.isPolling, isTrue);

        uiPrefs.showFiatValues = false;
        await tester.pumpAndSettle();
        expect(fiatService.activeConsumerCount, 0);
        expect(fiatService.isPolling, isFalse);

        // Historical zap was seeded silently — no celebration modal popped!
        expect(find.text('Old historical zap'), findsNothing);
        expect(
          uiPrefs.hasSeenZapHash(selfAddress, historicalZap.hash.toString()),
          isTrue,
        );
        expect(uiPrefs.zapBaselineHeightFor(selfAddress), 10);

        // Minor g: loading page 2 containing an older historical zap below the
        // baseline watermark (height 3 <= 10) MUST NOT celebrate it as new!
        final InfiniteListState<AccountBlock> page2State =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[historicalZap, page2HistoricalZap],
              hasReachedMax: true,
            );
        when(() => latestBloc.state).thenReturn(page2State);
        txStream.add(page2State);
        await tester.pumpAndSettle();
        expect(find.text('Page 2 old historical zap'), findsNothing);

        // Edge Thread 3: live zap from an UNKNOWN sender MUST stay quietly in
        // Activity (NO auto-opened modal), yet remains clickable via Message
        // pill where it is clearly labeled 'Unknown address'.
        final InfiniteListState<AccountBlock> unknownLiveState =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[liveZap, historicalZap, page2HistoricalZap],
              hasReachedMax: true,
            );
        when(() => latestBloc.state).thenReturn(unknownLiveState);
        txStream.add(unknownLiveState);
        await tester.pumpAndSettle();
        expect(find.text('Brand new live zap'), findsNothing);

        // Tap the Message pill in Activity to view the unknown sender's zap.
        await tester.tap(find.text('Message').first);
        await tester.pumpAndSettle();
        expect(find.text('Brand new live zap'), findsOneWidget);
        expect(find.text('Unknown address'), findsOneWidget);
        expect(find.text(sender), findsOneWidget);
        await tester.tap(find.text('Nice'));
        await tester.pumpAndSettle();

        // Live zap from a SAVED CONTACT above baseline DOES auto-open modal!
        await uiPrefs.saveContact(sender, 'Alice');
        final AccountBlock contactLiveZap = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '000000000000000000000000000000b3',
          fromAddress: sender,
          toAddress: selfAddress,
          message: 'Zap from Alice',
          height: 12,
          momentumHeight: 3281912,
          momentumTimestampSec: nowSec - 5,
        );
        final InfiniteListState<AccountBlock> contactLiveState =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[
                contactLiveZap,
                liveZap,
                historicalZap,
                page2HistoricalZap,
              ],
              hasReachedMax: true,
            );
        when(() => latestBloc.state).thenReturn(contactLiveState);
        txStream.add(contactLiveState);
        await tester.pumpAndSettle();
        expect(find.text('Zap from Alice'), findsOneWidget);
        expect(find.text('Unknown address'), findsNothing);
        expect(find.text('Alice'), findsWidgets);

        // Thread PRRT_kwDOGcNZys69NKMy: while Zap #1's modal is open, Zap #2
        // from Alice arrives in Activity -> must be retained and open
        // immediately when Zap #1 is dismissed, with ZERO extra emissions!
        final AccountBlock secondLiveZap = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '000000000000000000000000000000b4',
          fromAddress: sender,
          toAddress: selfAddress,
          message: 'Deferred second zap from Alice',
          height: 13,
          momentumHeight: 3281915,
          momentumTimestampSec: nowSec - 2,
        );
        final InfiniteListState<AccountBlock> secondLiveState =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[
                secondLiveZap,
                contactLiveZap,
                liveZap,
                historicalZap,
                page2HistoricalZap,
              ],
              hasReachedMax: true,
            );
        when(() => latestBloc.state).thenReturn(secondLiveState);
        txStream.add(secondLiveState);
        await tester.pumpAndSettle();

        // Modal #1 is still open; Modal #2 has not stacked on top.
        expect(find.text('Zap from Alice'), findsOneWidget);
        expect(find.text('Deferred second zap from Alice'), findsNothing);

        // Thread PRRT_kwDOGcNZys69Nlwn: a subsequent snapshot arriving while
        // Modal #1 is still open that omits Zap #2 (e.g. contains only Zap #3)
        // MUST merge with deferred Zap #2 rather than overwriting & losing it!
        final AccountBlock thirdLiveZap = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '000000000000000000000000000000b5',
          fromAddress: sender,
          toAddress: selfAddress,
          message: 'Deferred third zap from Alice',
          height: 14,
          momentumHeight: 3281918,
          // >2 minutes after secondLiveZap so the two are distinct zaps rather
          // than a paired ZNN+QSR zap burst.
          momentumTimestampSec: nowSec + 180,
        );
        final InfiniteListState<AccountBlock> thirdLiveState =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[
                thirdLiveZap,
                contactLiveZap,
                liveZap,
                historicalZap,
                page2HistoricalZap,
              ],
              hasReachedMax: true,
            );
        when(() => latestBloc.state).thenReturn(thirdLiveState);
        txStream.add(thirdLiveState);
        await tester.pumpAndSettle();

        // Dismiss Modal #1 -> opens Zap #3, then dismissing Zap #3 MUST still
        // open merged Zap #2 with zero extra emissions!
        await tester.tap(find.text('Nice'));
        await tester.pumpAndSettle();
        expect(find.text('Zap from Alice'), findsNothing);
        expect(find.text('Deferred third zap from Alice'), findsOneWidget);

        await tester.tap(find.text('Nice'));
        await tester.pumpAndSettle();
        expect(find.text('Deferred third zap from Alice'), findsNothing);
        expect(find.text('Deferred second zap from Alice'), findsOneWidget);

        await tester.tap(find.text('Nice'));
        await tester.pumpAndSettle();
        expect(find.text('Deferred second zap from Alice'), findsNothing);

        // Thread PRRT_kwDOGcNZys69Nlwr: if selected address changes from A -> B
        // BEFORE the queued post-frame callback runs, A's zap dialog MUST NOT
        // open over B and A's zap MUST remain unseen until returning to A!
        const String otherAddress = 'z1qqjn9cc6qqqqqqqqqqqqqqqqqqqqqqqqjvsww7';
        kDefaultAddressList = <String?>[selfAddress, otherAddress];
        final AccountBlock switchRaceZap = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '000000000000000000000000000000b7',
          fromAddress: sender,
          toAddress: selfAddress,
          message: 'Pre-frame switch zap for A',
          height: 15,
          momentumHeight: 3281922,
          momentumTimestampSec: nowSec + 360,
        );
        final InfiniteListState<AccountBlock> switchRaceState =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[
                switchRaceZap,
                thirdLiveZap,
                secondLiveZap,
                contactLiveZap,
                liveZap,
                historicalZap,
                page2HistoricalZap,
              ],
              hasReachedMax: true,
            );
        when(() => latestBloc.state).thenReturn(switchRaceState);
        txStream.add(switchRaceState);
        // Flush microtasks so BlocListener queues addPostFrameCallback while
        // kSelectedAddress is still selfAddress, then switch selected address
        // BEFORE the frame + post-frame callback executes!
        await Future<void>.microtask(() {});
        kSelectedAddress = otherAddress;
        await tester.pumpAndSettle();

        // Modal for A did NOT open over B, and switchRaceZap is STILL unseen!
        expect(find.text('Pre-frame switch zap for A'), findsNothing);
        expect(
          uiPrefs.hasSeenZapHash(selfAddress, switchRaceZap.hash.toString()),
          isFalse,
        );

        // Returning to A and re-emitting A's Activity opens switchRaceZap!
        kSelectedAddress = selfAddress;
        final InfiniteListState<AccountBlock> returnToAState =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: List<AccountBlock>.of(switchRaceState.data!),
              hasReachedMax: true,
            );
        when(() => latestBloc.state).thenReturn(returnToAState);
        txStream.add(returnToAState);
        await tester.pumpAndSettle();
        expect(find.text('Pre-frame switch zap for A'), findsOneWidget);
        expect(
          uiPrefs.hasSeenZapHash(selfAddress, switchRaceZap.hash.toString()),
          isTrue,
        );
        await tester.tap(find.text('Nice'));
        await tester.pumpAndSettle();

        await tester.pumpWidget(const SizedBox.shrink());
        fiatService.dispose();
      },
    );

    testWidgets(
      'DashboardTabChild retains live Zaps arriving during async baseline '
      'seeding and schedules a frame for post-frame Zap handoff',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1400, 950);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const String selfAddress = 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d';
        const String otherAddress = 'z1qqjn9cc6qqqqqqqqqqqqqqqqqqqqqqqqjvsww7';
        const String aliceAddress = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';

        final Zenon? prevZenon = app.zenon;
        final String? prevSelected = kSelectedAddress;
        final List<String?> prevList = List<String?>.from(kDefaultAddressList);
        final Map<String, String> prevLabels = Map<String, String>.from(
          kAddressLabelMap,
        );
        addTearDown(() {
          app.zenon = prevZenon;
          kSelectedAddress = prevSelected;
          kDefaultAddressList = prevList;
          kAddressLabelMap = prevLabels;
        });

        final _MockZenon mockZenon = _MockZenon();
        final _MockWsClient mockWs = _MockWsClient();
        final _MockLedgerApi mockLedger = _MockLedgerApi();
        final _MockEmbeddedApi mockEmbedded = _MockEmbeddedApi();
        final _MockPillarApi mockPillar = _MockPillarApi();
        final _MockSentinelApi mockSentinel = _MockSentinelApi();
        final _MockStakeApi mockStake = _MockStakeApi();
        when(() => mockZenon.wsClient).thenReturn(mockWs);
        when(() => mockZenon.ledger).thenReturn(mockLedger);
        when(() => mockZenon.embedded).thenReturn(mockEmbedded);
        when(() => mockEmbedded.pillar).thenReturn(mockPillar);
        when(() => mockEmbedded.sentinel).thenReturn(mockSentinel);
        when(() => mockEmbedded.stake).thenReturn(mockStake);
        when(
          () => mockWs.restartedStream,
        ).thenAnswer((_) => const Stream<bool>.empty());
        when(() => mockLedger.getAccountInfoByAddress(any())).thenAnswer(
          (_) async => AccountInfo(
            address: selfAddress,
            blockCount: 1,
            balanceInfoList: <BalanceInfoListItem>[
              BalanceInfoListItem(
                token: kZnnCoin,
                balance: BigInt.from(10) * BigInt.from(10).pow(coinDecimals),
              ),
            ],
          ),
        );
        final UncollectedReward zero = UncollectedReward.fromJson(
          const <String, dynamic>{
            'address': selfAddress,
            'znnAmount': '0',
            'qsrAmount': '0',
          },
        );
        when(
          () => mockPillar.getUncollectedReward(any()),
        ).thenAnswer((_) async => zero);
        when(
          () => mockSentinel.getUncollectedReward(any()),
        ).thenAnswer((_) async => zero);
        when(
          () => mockStake.getUncollectedReward(any()),
        ).thenAnswer((_) async => zero);

        app.zenon = mockZenon;
        kSelectedAddress = selfAddress;
        kDefaultAddressList = <String?>[selfAddress, otherAddress];
        kAddressLabelMap = <String, String>{
          selfAddress: 'Address 1',
          otherAddress: 'Address 2',
        };

        final int nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final AccountBlock historicalZap = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '000000000000000000000000000000e1',
          fromAddress: aliceAddress,
          toAddress: selfAddress,
          message: 'Seeded baseline zap',
          height: 10,
          momentumTimestampSec: nowSec - 600,
        );
        final AccountBlock midSeedLiveZap = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '000000000000000000000000000000e2',
          fromAddress: aliceAddress,
          toAddress: selfAddress,
          message: 'Live zap during seed',
          height: 11,
          momentumHeight: 3281910,
          momentumTimestampSec: nowSec - 5,
        );

        final StreamController<InfiniteListState<AccountBlock>> txStream =
            StreamController<InfiniteListState<AccountBlock>>.broadcast();
        addTearDown(txStream.close);
        final InfiniteListState<AccountBlock> initialState =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[historicalZap],
              hasReachedMax: true,
            );
        final _MockLatestTransactionsBloc latestBloc =
            _MockLatestTransactionsBloc();
        when(() => latestBloc.state).thenReturn(initialState);
        when(
          () => latestBloc.isLoadingMoreListenable,
        ).thenReturn(ValueNotifier<bool>(false));
        whenListen<InfiniteListState<AccountBlock>>(
          latestBloc,
          txStream.stream,
          initialState: initialState,
        );

        final _MockPendingTransactionsBloc pendingBloc =
            _MockPendingTransactionsBloc();
        const InfiniteListState<AccountBlock> emptyPending =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[],
              hasReachedMax: true,
            );
        when(() => pendingBloc.state).thenReturn(emptyPending);
        whenListen<InfiniteListState<AccountBlock>>(
          pendingBloc,
          const Stream<InfiniteListState<AccountBlock>>.empty(),
          initialState: emptyPending,
        );

        final MultipleBalanceBloc balanceBloc = MultipleBalanceBloc(
          zenon: mockZenon,
        )..add(const MultipleBalanceFetch(addresses: <String>[selfAddress]));
        addTearDown(balanceBloc.close);

        final _DelayedSeedUiPreferencesNotifier uiPrefs =
            _DelayedSeedUiPreferencesNotifier();
        final Completer<void> seedStarted = Completer<void>();
        final Completer<void> seedGate = Completer<void>();
        uiPrefs
          ..seedStarted = seedStarted
          ..seedGate = seedGate;
        await uiPrefs.saveContact(aliceAddress, 'Alice');
        final SelectedAddressNotifier addrNotifier = SelectedAddressNotifier();
        addTearDown(() {
          if (!seedGate.isCompleted) {
            seedGate.complete();
          }
          uiPrefs.dispose();
          addrNotifier.dispose();
        });

        await tester.pumpWidget(
          MultiProvider(
            providers: <SingleChildWidget>[
              ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
                value: uiPrefs,
              ),
              ChangeNotifierProvider<SelectedAddressNotifier>.value(
                value: addrNotifier,
              ),
              BlocProvider<MultipleBalanceBloc>.value(value: balanceBloc),
              BlocProvider<LatestTransactionsBloc>.value(value: latestBloc),
              BlocProvider<PendingTransactionsBloc>.value(value: pendingBloc),
            ],
            child: _wrapApp(const DashboardTabChild()),
          ),
        );
        // Pump the first frame so baseline seeding starts and blocks on
        // seedGate while keeping selfAddress in _seedingZapAddresses.
        await tester.pump();
        await seedStarted.future;
        expect(uiPrefs.hasInitializedSeenZapsFor(selfAddress), isFalse);

        // Live Zap arrives while historical seeding is STILL in flight ->
        // must be deferred, NOT folded into the baseline seed!
        final InfiniteListState<AccountBlock> midSeedState =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[midSeedLiveZap, historicalZap],
              hasReachedMax: true,
            );
        when(() => latestBloc.state).thenReturn(midSeedState);
        txStream.add(midSeedState);
        await tester.pump();
        expect(find.text('Live zap during seed'), findsNothing);

        // Complete the baseline seed -> historicalZap stays silent, and
        // deferred midSeedLiveZap opens automatically on the scheduled frame!
        seedGate.complete();
        await tester.pumpAndSettle();
        expect(find.text('Seeded baseline zap'), findsNothing);
        expect(find.text('Live zap during seed'), findsOneWidget);
        expect(uiPrefs.zapBaselineHeightFor(selfAddress), 10);

        await tester.tap(find.text('Nice'));
        await tester.pumpAndSettle();

        // Thread PRRT_kwDOGcNZys69OFvK: switching A -> B while A's post-frame
        // callback is pending and B receives a Zap hands off B's deferred Zap
        // from inside A's post-frame callback AND schedules the next frame via
        // ensureVisualUpdate() so B's dialog opens without extra UI triggers.
        uiPrefs
          ..seedStarted = null
          ..seedGate = null;
        await uiPrefs.seedSeenZapHashes(
          otherAddress,
          const <String>[],
          baselineHeight: 5,
          baselineTimestampMs: (nowSec - 600) * 1000,
        );
        final AccountBlock zapForA = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '000000000000000000000000000000e3',
          fromAddress: aliceAddress,
          toAddress: selfAddress,
          message: 'Cancelled zap for A',
          height: 12,
          momentumHeight: 3281915,
          momentumTimestampSec: nowSec + 180,
        );
        final AccountBlock zapForB = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '000000000000000000000000000000e4',
          fromAddress: aliceAddress,
          toAddress: otherAddress,
          message: 'Handed off zap for B',
          height: 6,
          momentumHeight: 3281916,
          momentumTimestampSec: nowSec + 190,
        );
        final InfiniteListState<AccountBlock> stateA =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[zapForA, midSeedLiveZap, historicalZap],
              hasReachedMax: true,
            );
        final InfiniteListState<AccountBlock> stateB =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[zapForB],
              hasReachedMax: true,
            );

        when(() => latestBloc.state).thenReturn(stateA);
        txStream.add(stateA);
        await Future<void>.microtask(() {});

        // Switch to B and emit B's Zap BEFORE A's post-frame callback runs.
        kSelectedAddress = otherAddress;
        when(() => latestBloc.state).thenReturn(stateB);
        txStream.add(stateB);
        await Future<void>.microtask(() {});

        // Pump frame 1: runs A's post-frame callback, which cancels A, hands
        // off B's deferred Zap, and calls ensureVisualUpdate() for frame 2!
        await tester.pump();
        expect(find.text('Cancelled zap for A'), findsNothing);
        expect(
          uiPrefs.hasSeenZapHash(selfAddress, zapForA.hash.toString()),
          isFalse,
        );
        expect(tester.binding.hasScheduledFrame, isTrue);

        // Pump frame 2 -> B's handed-off Zap dialog opens cleanly.
        await tester.pumpAndSettle();
        expect(find.text('Handed off zap for B'), findsOneWidget);
        await tester.tap(find.text('Nice'));
        await tester.pumpAndSettle();

        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'DashboardTabChild pairs unconfirmed and split dual-coin Zap blocks, '
      'updates open modals live, suppresses stray marker-only legs, and hides '
      'the sender disclaimer when no message is present',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1400, 950);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const String selfAddress = 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d';
        const String sender = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';

        final Zenon? prevZenon = app.zenon;
        final String? prevSelected = kSelectedAddress;
        final List<String?> prevList = List<String?>.from(kDefaultAddressList);
        final Map<String, String> prevLabels = Map<String, String>.from(
          kAddressLabelMap,
        );
        addTearDown(() {
          app.zenon = prevZenon;
          kSelectedAddress = prevSelected;
          kDefaultAddressList = prevList;
          kAddressLabelMap = prevLabels;
        });

        final _MockZenon mockZenon = _MockZenon();
        final _MockWsClient mockWs = _MockWsClient();
        final _MockLedgerApi mockLedger = _MockLedgerApi();
        final _MockEmbeddedApi mockEmbedded = _MockEmbeddedApi();
        final _MockPillarApi mockPillar = _MockPillarApi();
        final _MockSentinelApi mockSentinel = _MockSentinelApi();
        final _MockStakeApi mockStake = _MockStakeApi();
        when(() => mockZenon.wsClient).thenReturn(mockWs);
        when(() => mockZenon.ledger).thenReturn(mockLedger);
        when(() => mockZenon.embedded).thenReturn(mockEmbedded);
        when(() => mockEmbedded.pillar).thenReturn(mockPillar);
        when(() => mockEmbedded.sentinel).thenReturn(mockSentinel);
        when(() => mockEmbedded.stake).thenReturn(mockStake);
        when(
          () => mockWs.restartedStream,
        ).thenAnswer((_) => const Stream<bool>.empty());
        when(() => mockLedger.getAccountInfoByAddress(any())).thenAnswer(
          (_) async => AccountInfo(
            address: selfAddress,
            blockCount: 1,
            balanceInfoList: <BalanceInfoListItem>[
              BalanceInfoListItem(
                token: kZnnCoin,
                balance: BigInt.from(10) * BigInt.from(10).pow(coinDecimals),
              ),
            ],
          ),
        );
        final UncollectedReward zero = UncollectedReward.fromJson(
          const <String, dynamic>{
            'address': selfAddress,
            'znnAmount': '0',
            'qsrAmount': '0',
          },
        );
        when(
          () => mockPillar.getUncollectedReward(any()),
        ).thenAnswer((_) async => zero);
        when(
          () => mockSentinel.getUncollectedReward(any()),
        ).thenAnswer((_) async => zero);
        when(
          () => mockStake.getUncollectedReward(any()),
        ).thenAnswer((_) async => zero);

        app.zenon = mockZenon;
        kSelectedAddress = selfAddress;
        kDefaultAddressList = <String?>[selfAddress];
        kAddressLabelMap = <String, String>{selfAddress: 'Address 1'};

        final int nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final AccountBlock baselineZap = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '000000000000000000000000000000f0',
          fromAddress: sender,
          toAddress: selfAddress,
          message: 'Baseline zap',
          height: 10,
          momentumTimestampSec: nowSec - 600,
        );

        final StreamController<InfiniteListState<AccountBlock>> txStream =
            StreamController<InfiniteListState<AccountBlock>>.broadcast();
        addTearDown(txStream.close);
        final InfiniteListState<AccountBlock> initialState =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[baselineZap],
              hasReachedMax: true,
            );
        final _MockLatestTransactionsBloc latestBloc =
            _MockLatestTransactionsBloc();
        when(() => latestBloc.state).thenReturn(initialState);
        when(
          () => latestBloc.isLoadingMoreListenable,
        ).thenReturn(ValueNotifier<bool>(false));
        whenListen<InfiniteListState<AccountBlock>>(
          latestBloc,
          txStream.stream,
          initialState: initialState,
        );

        final _MockPendingTransactionsBloc pendingBloc =
            _MockPendingTransactionsBloc();
        const InfiniteListState<AccountBlock> emptyPending =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[],
              hasReachedMax: true,
            );
        when(() => pendingBloc.state).thenReturn(emptyPending);
        whenListen<InfiniteListState<AccountBlock>>(
          pendingBloc,
          const Stream<InfiniteListState<AccountBlock>>.empty(),
          initialState: emptyPending,
        );

        final MultipleBalanceBloc balanceBloc = MultipleBalanceBloc(
          zenon: mockZenon,
        )..add(const MultipleBalanceFetch(addresses: <String>[selfAddress]));
        addTearDown(balanceBloc.close);

        final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
        await uiPrefs.saveContact(sender, 'No Plasma');
        final SelectedAddressNotifier addrNotifier = SelectedAddressNotifier();
        addTearDown(() {
          uiPrefs.dispose();
          addrNotifier.dispose();
        });

        await tester.pumpWidget(
          MultiProvider(
            providers: <SingleChildWidget>[
              ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
                value: uiPrefs,
              ),
              ChangeNotifierProvider<SelectedAddressNotifier>.value(
                value: addrNotifier,
              ),
              BlocProvider<MultipleBalanceBloc>.value(value: balanceBloc),
              BlocProvider<LatestTransactionsBloc>.value(value: latestBloc),
              BlocProvider<PendingTransactionsBloc>.value(value: pendingBloc),
            ],
            child: _wrapApp(const DashboardTabChild()),
          ),
        );
        await tester.pumpAndSettle();

        void emitBlocks(List<AccountBlock> data) {
          final InfiniteListState<AccountBlock> next =
              InfiniteListState<AccountBlock>(
                status: InfiniteListStatus.success,
                data: data,
                hasReachedMax: true,
              );
          when(() => latestBloc.state).thenReturn(next);
          txStream.add(next);
        }

        // 1. Unconfirmed marker-only QSR (newest) + confirmed ZNN with message
        //    in the same snapshot MUST pair into a single modal showing
        //    "1 ZNN + 10 QSR", the message, and the sender disclaimer.
        final AccountBlock znn1 = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '000000000000000000000000000000f1',
          fromAddress: sender,
          toAddress: selfAddress,
          message: 'test zap back',
          height: 11,
          momentumTimestampSec: nowSec - 10,
        );
        final AccountBlock qsr1 = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '000000000000000000000000000000f2',
          fromAddress: sender,
          toAddress: selfAddress,
          message: '',
          height: 12,
          token: kQsrCoin,
          amountRaw: '1000000000',
          confirmed: false,
        );
        emitBlocks(<AccountBlock>[qsr1, znn1, baselineZap]);
        await tester.pumpAndSettle();

        expect(find.text('1 ZNN + 10 QSR'), findsOneWidget);
        expect(find.text('test zap back'), findsOneWidget);
        expect(
          find.text('Written by the sender, not by Syrius.'),
          findsOneWidget,
        );
        await tester.tap(find.text('Nice'));
        await tester.pumpAndSettle();
        // No second modal opens after dismissing the paired Zap.
        expect(find.text('Nice'), findsNothing);
        expect(
          uiPrefs.hasSeenZapHash(selfAddress, qsr1.hash.toString()),
          isTrue,
        );
        expect(
          uiPrefs.hasSeenZapHash(selfAddress, znn1.hash.toString()),
          isTrue,
        );

        // 2. Split arrival while modal is open: ZNN arrives first, then QSR
        //    marker-only arrives while the modal is open -> updates modal in
        //    place to "1 ZNN + 10 QSR" with no second modal on close.
        final AccountBlock znn2 = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '000000000000000000000000000000f3',
          fromAddress: sender,
          toAddress: selfAddress,
          message: 'live modal merge',
          height: 13,
          momentumTimestampSec: nowSec - 5,
        );
        final AccountBlock qsr2 = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '000000000000000000000000000000f4',
          fromAddress: sender,
          toAddress: selfAddress,
          message: '',
          height: 14,
          token: kQsrCoin,
          amountRaw: '1000000000',
          confirmed: false,
        );
        emitBlocks(<AccountBlock>[znn2, qsr1, znn1, baselineZap]);
        await tester.pumpAndSettle();
        expect(find.text('1 ZNN'), findsOneWidget);
        expect(find.text('live modal merge'), findsOneWidget);

        emitBlocks(<AccountBlock>[qsr2, znn2, qsr1, znn1, baselineZap]);
        await tester.pumpAndSettle();
        expect(find.text('1 ZNN + 10 QSR'), findsOneWidget);
        expect(find.text('live modal merge'), findsOneWidget);

        await tester.tap(find.text('Nice'));
        await tester.pumpAndSettle();
        expect(find.text('Nice'), findsNothing);
        expect(
          uiPrefs.hasSeenZapHash(selfAddress, qsr2.hash.toString()),
          isTrue,
        );

        // 3. Split arrival AFTER modal is dismissed: ZNN celebrated and closed,
        //    then its marker-only QSR leg arrives -> suppressed silently.
        final AccountBlock znn3 = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '000000000000000000000000000000f5',
          fromAddress: sender,
          toAddress: selfAddress,
          message: 'dismissed before qsr',
          height: 15,
          momentumTimestampSec: nowSec - 2,
        );
        final AccountBlock qsr3 = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '000000000000000000000000000000f6',
          fromAddress: sender,
          toAddress: selfAddress,
          message: '',
          height: 16,
          token: kQsrCoin,
          amountRaw: '1000000000',
          confirmed: false,
        );
        emitBlocks(<AccountBlock>[znn3, qsr2, znn2, qsr1, znn1, baselineZap]);
        await tester.pumpAndSettle();
        expect(find.text('dismissed before qsr'), findsOneWidget);
        await tester.tap(find.text('Nice'));
        await tester.pumpAndSettle();

        emitBlocks(<AccountBlock>[
          qsr3,
          znn3,
          qsr2,
          znn2,
          qsr1,
          znn1,
          baselineZap,
        ]);
        await tester.pumpAndSettle();
        expect(find.text('Nice'), findsNothing);
        expect(
          uiPrefs.hasSeenZapHash(selfAddress, qsr3.hash.toString()),
          isTrue,
        );

        // 4. QSR arrives alone first (empty message -> hides disclaimer), then
        //    ZNN with message arrives while modal is open -> live-updates to
        //    show "1 ZNN + 10 QSR", the message, and the disclaimer.
        final AccountBlock qsr4 = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '000000000000000000000000000000f7',
          fromAddress: sender,
          toAddress: selfAddress,
          message: '',
          height: 17,
          token: kQsrCoin,
          amountRaw: '1000000000',
          momentumTimestampSec: nowSec + 200,
        );
        final AccountBlock znn4 = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '000000000000000000000000000000f8',
          fromAddress: sender,
          toAddress: selfAddress,
          message: 'arrived right after qsr',
          height: 18,
          momentumTimestampSec: nowSec + 202,
        );
        emitBlocks(<AccountBlock>[qsr4, baselineZap]);
        await tester.pumpAndSettle();
        expect(find.text('10 QSR'), findsOneWidget);
        expect(
          find.text('Written by the sender, not by Syrius.'),
          findsNothing,
        );

        emitBlocks(<AccountBlock>[znn4, qsr4, baselineZap]);
        await tester.pumpAndSettle();
        expect(find.text('1 ZNN + 10 QSR'), findsOneWidget);
        expect(find.text('arrived right after qsr'), findsOneWidget);
        expect(
          find.text('Written by the sender, not by Syrius.'),
          findsOneWidget,
        );
        await tester.tap(find.text('Nice'));
        await tester.pumpAndSettle();
        expect(find.text('Nice'), findsNothing);

        // 5. Two distinct ZNN Zaps from the same sender within 2 minutes MUST
        //    NOT merge or drop either message.
        final AccountBlock distinctA = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '000000000000000000000000000000f9',
          fromAddress: sender,
          toAddress: selfAddress,
          message: 'First distinct note',
          height: 19,
          momentumTimestampSec: nowSec + 400,
        );
        final AccountBlock distinctB = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '000000000000000000000000000000fa',
          fromAddress: sender,
          toAddress: selfAddress,
          message: 'Second distinct note',
          height: 20,
          momentumTimestampSec: nowSec + 410,
        );
        emitBlocks(<AccountBlock>[distinctB, distinctA, baselineZap]);
        await tester.pumpAndSettle();
        expect(find.text('Second distinct note'), findsOneWidget);
        expect(find.text('First distinct note'), findsNothing);
        await tester.tap(find.text('Nice'));
        await tester.pumpAndSettle();
        expect(find.text('First distinct note'), findsOneWidget);
        await tester.tap(find.text('Nice'));
        await tester.pumpAndSettle();
        expect(find.text('Nice'), findsNothing);

        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'DashboardTabChild Zap pairing handles CodeRabbit edge cases: baseline '
      'separation, off-page unmatched leg consumption, confirmed-leg ref '
      'updates, waiting pairs, and pre-frame dismissal',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1400, 950);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const String selfAddress = 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d';
        const String sender = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';

        final Zenon? prevZenon = app.zenon;
        final String? prevSelected = kSelectedAddress;
        final List<String?> prevList = List<String?>.from(kDefaultAddressList);
        final Map<String, String> prevLabels = Map<String, String>.from(
          kAddressLabelMap,
        );
        addTearDown(() {
          app.zenon = prevZenon;
          kSelectedAddress = prevSelected;
          kDefaultAddressList = prevList;
          kAddressLabelMap = prevLabels;
        });

        final _MockZenon mockZenon = _MockZenon();
        final _MockWsClient mockWs = _MockWsClient();
        final _MockLedgerApi mockLedger = _MockLedgerApi();
        final _MockEmbeddedApi mockEmbedded = _MockEmbeddedApi();
        final _MockPillarApi mockPillar = _MockPillarApi();
        final _MockSentinelApi mockSentinel = _MockSentinelApi();
        final _MockStakeApi mockStake = _MockStakeApi();
        when(() => mockZenon.wsClient).thenReturn(mockWs);
        when(() => mockZenon.ledger).thenReturn(mockLedger);
        when(() => mockZenon.embedded).thenReturn(mockEmbedded);
        when(() => mockEmbedded.pillar).thenReturn(mockPillar);
        when(() => mockEmbedded.sentinel).thenReturn(mockSentinel);
        when(() => mockEmbedded.stake).thenReturn(mockStake);
        when(
          () => mockWs.restartedStream,
        ).thenAnswer((_) => const Stream<bool>.empty());
        when(() => mockLedger.getAccountInfoByAddress(any())).thenAnswer(
          (_) async => AccountInfo(
            address: selfAddress,
            blockCount: 1,
            balanceInfoList: <BalanceInfoListItem>[
              BalanceInfoListItem(
                token: kZnnCoin,
                balance: BigInt.from(10) * BigInt.from(10).pow(coinDecimals),
              ),
            ],
          ),
        );
        final UncollectedReward zero = UncollectedReward.fromJson(
          const <String, dynamic>{
            'address': selfAddress,
            'znnAmount': '0',
            'qsrAmount': '0',
          },
        );
        when(
          () => mockPillar.getUncollectedReward(any()),
        ).thenAnswer((_) async => zero);
        when(
          () => mockSentinel.getUncollectedReward(any()),
        ).thenAnswer((_) async => zero);
        when(
          () => mockStake.getUncollectedReward(any()),
        ).thenAnswer((_) async => zero);

        app.zenon = mockZenon;
        kSelectedAddress = selfAddress;
        kDefaultAddressList = <String?>[selfAddress];
        kAddressLabelMap = <String, String>{selfAddress: 'Address 1'};

        final int nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        // Baseline contains a recent ZNN-only Zap (30s ago) that is seeded
        // silently and NEVER displayed.
        final AccountBlock baselineRecentZnn = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '00000000000000000000000000000100',
          fromAddress: sender,
          toAddress: selfAddress,
          message: 'Seeded recent baseline znn',
          height: 10,
          momentumTimestampSec: nowSec - 30,
        );

        final StreamController<InfiniteListState<AccountBlock>> txStream =
            StreamController<InfiniteListState<AccountBlock>>.broadcast();
        addTearDown(txStream.close);
        final InfiniteListState<AccountBlock> initialState =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[baselineRecentZnn],
              hasReachedMax: true,
            );
        final _MockLatestTransactionsBloc latestBloc =
            _MockLatestTransactionsBloc();
        when(() => latestBloc.state).thenReturn(initialState);
        when(
          () => latestBloc.isLoadingMoreListenable,
        ).thenReturn(ValueNotifier<bool>(false));
        whenListen<InfiniteListState<AccountBlock>>(
          latestBloc,
          txStream.stream,
          initialState: initialState,
        );

        final _MockPendingTransactionsBloc pendingBloc =
            _MockPendingTransactionsBloc();
        const InfiniteListState<AccountBlock> emptyPending =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[],
              hasReachedMax: true,
            );
        when(() => pendingBloc.state).thenReturn(emptyPending);
        whenListen<InfiniteListState<AccountBlock>>(
          pendingBloc,
          const Stream<InfiniteListState<AccountBlock>>.empty(),
          initialState: emptyPending,
        );

        final MultipleBalanceBloc balanceBloc = MultipleBalanceBloc(
          zenon: mockZenon,
        )..add(const MultipleBalanceFetch(addresses: <String>[selfAddress]));
        addTearDown(balanceBloc.close);

        final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
        await uiPrefs.saveContact(sender, 'Alice');
        final SelectedAddressNotifier addrNotifier = SelectedAddressNotifier();
        addTearDown(() {
          uiPrefs.dispose();
          addrNotifier.dispose();
        });

        await tester.pumpWidget(
          MultiProvider(
            providers: <SingleChildWidget>[
              ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
                value: uiPrefs,
              ),
              ChangeNotifierProvider<SelectedAddressNotifier>.value(
                value: addrNotifier,
              ),
              BlocProvider<MultipleBalanceBloc>.value(value: balanceBloc),
              BlocProvider<LatestTransactionsBloc>.value(value: latestBloc),
              BlocProvider<PendingTransactionsBloc>.value(value: pendingBloc),
            ],
            child: _wrapApp(const DashboardTabChild()),
          ),
        );
        await tester.pumpAndSettle();

        void emitBlocks(List<AccountBlock> data) {
          final InfiniteListState<AccountBlock> next =
              InfiniteListState<AccountBlock>(
                status: InfiniteListStatus.success,
                data: data,
                hasReachedMax: true,
              );
          when(() => latestBloc.state).thenReturn(next);
          txStream.add(next);
        }

        // 1. Finding 2: A standalone empty-message QSR Zap 30s after a
        //    baseline-seeded ZNN MUST still open its modal (baseline history
        //    was never displayed).
        final AccountBlock standaloneQsr = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '00000000000000000000000000000101',
          fromAddress: sender,
          toAddress: selfAddress,
          message: '',
          height: 11,
          token: kQsrCoin,
          amountRaw: '1000000000',
          momentumTimestampSec: nowSec,
        );
        emitBlocks(<AccountBlock>[standaloneQsr, baselineRecentZnn]);
        await tester.pumpAndSettle();
        expect(find.text('10 QSR'), findsOneWidget);
        expect(
          find.text('Written by the sender, not by Syrius.'),
          findsNothing,
        );
        await tester.tap(find.text('Nice'));
        await tester.pumpAndSettle();

        // 2. Findings 1 & 3: Dismissed single-leg ZNN retains unmatched-leg
        //    metadata off-page -> late marker-only QSR is suppressed even when
        //    the ZNN is no longer in `blocks`, and consuming the entry allows
        //    a subsequent standalone QSR marker to open normally.
        final AccountBlock offPageZnn = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '00000000000000000000000000000102',
          fromAddress: sender,
          toAddress: selfAddress,
          message: 'Off-page ZNN leg',
          height: 12,
          momentumTimestampSec: nowSec + 300,
        );
        emitBlocks(<AccountBlock>[offPageZnn]);
        await tester.pumpAndSettle();
        expect(find.text('Off-page ZNN leg'), findsOneWidget);
        await tester.tap(find.text('Nice'));
        await tester.pumpAndSettle();

        final AccountBlock lateMarkerQsr = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '00000000000000000000000000000103',
          fromAddress: sender,
          toAddress: selfAddress,
          message: '',
          height: 13,
          token: kQsrCoin,
          amountRaw: '1000000000',
          momentumTimestampSec: nowSec + 310,
        );
        // Note: offPageZnn is intentionally absent from this refreshed page!
        emitBlocks(<AccountBlock>[lateMarkerQsr]);
        await tester.pumpAndSettle();
        expect(find.text('Nice'), findsNothing);
        expect(
          uiPrefs.hasSeenZapHash(selfAddress, lateMarkerQsr.hash.toString()),
          isTrue,
        );

        // Consumed entry must NOT suppress a second marker-only QSR.
        final AccountBlock secondStandaloneQsr = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '00000000000000000000000000000104',
          fromAddress: sender,
          toAddress: selfAddress,
          message: '',
          height: 14,
          token: kQsrCoin,
          amountRaw: '500000000',
          momentumTimestampSec: nowSec + 320,
        );
        emitBlocks(<AccountBlock>[secondStandaloneQsr]);
        await tester.pumpAndSettle();
        expect(find.text('5 QSR'), findsOneWidget);
        await tester.tap(find.text('Nice'));
        await tester.pumpAndSettle();

        // 3. Finding 4: Open modal for an unconfirmed ZNN updates its pairing
        //    reference when that ZNN refreshes with a confirmed timestamp, so
        //    a QSR confirmed >2 min after ZNN's confirmation time is NOT
        //    absorbed into the open modal.
        final AccountBlock unconfirmedZnn = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '00000000000000000000000000000105',
          fromAddress: sender,
          toAddress: selfAddress,
          message: 'Confirming ZNN',
          height: 15,
          confirmed: false,
        );
        emitBlocks(<AccountBlock>[unconfirmedZnn]);
        await tester.pumpAndSettle();
        expect(find.text('Confirming ZNN'), findsOneWidget);

        final AccountBlock confirmedZnn = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '00000000000000000000000000000105',
          fromAddress: sender,
          toAddress: selfAddress,
          message: 'Confirming ZNN',
          height: 15,
          momentumTimestampSec: nowSec - 180,
        );
        final AccountBlock laterQsr = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '00000000000000000000000000000106',
          fromAddress: sender,
          toAddress: selfAddress,
          message: '',
          height: 16,
          token: kQsrCoin,
          amountRaw: '700000000',
          momentumTimestampSec: nowSec - 10,
        );
        emitBlocks(<AccountBlock>[laterQsr, confirmedZnn]);
        await tester.pumpAndSettle();
        // Open modal stays '1 ZNN' (did NOT merge >2-min-later 7 QSR).
        expect(find.text('1 ZNN'), findsOneWidget);
        expect(find.text('1 ZNN + 7 QSR'), findsNothing);
        await tester.tap(find.text('Nice'));
        await tester.pumpAndSettle();
        // 7 QSR opens in its own modal because it was >2 min after ZNN.
        expect(find.text('7 QSR'), findsOneWidget);
        await tester.tap(find.text('Nice'));
        await tester.pumpAndSettle();

        // 4. Finding 5: While ZNN #1 modal is open, a complete dual-coin
        //    Zap #2 (ZNN #2 + QSR #2) arriving in the waiting snapshot MUST
        //    stay paired together rather than stealing QSR #2 into Modal #1.
        final AccountBlock soloZnn1 = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '00000000000000000000000000000107',
          fromAddress: sender,
          toAddress: selfAddress,
          message: 'Solo ZNN 1',
          height: 17,
          momentumTimestampSec: nowSec + 600,
        );
        emitBlocks(<AccountBlock>[soloZnn1]);
        await tester.pumpAndSettle();
        expect(find.text('Solo ZNN 1'), findsOneWidget);

        final AccountBlock pairZnn2 = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '00000000000000000000000000000108',
          fromAddress: sender,
          toAddress: selfAddress,
          message: 'Dual Zap 2',
          height: 18,
          momentumTimestampSec: nowSec + 620,
        );
        final AccountBlock pairQsr2 = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '00000000000000000000000000000109',
          fromAddress: sender,
          toAddress: selfAddress,
          message: '',
          height: 19,
          token: kQsrCoin,
          amountRaw: '900000000',
          momentumTimestampSec: nowSec + 622,
        );
        emitBlocks(<AccountBlock>[pairQsr2, pairZnn2, soloZnn1]);
        await tester.pumpAndSettle();
        // Modal #1 must remain 1 ZNN without stealing 9 QSR from Dual Zap 2.
        expect(find.text('1 ZNN'), findsOneWidget);
        expect(find.text('1 ZNN + 9 QSR'), findsNothing);
        await tester.tap(find.text('Nice'));
        await tester.pumpAndSettle();
        // Modal #2 opens with both legs intact!
        expect(find.text('1 ZNN + 9 QSR'), findsOneWidget);
        expect(find.text('Dual Zap 2'), findsOneWidget);
        await tester.tap(find.text('Nice'));
        await tester.pumpAndSettle();

        // 5. Finding 6: Dismissing an open QSR modal BEFORE the post-frame
        //    live-absorption callback runs MUST NOT mark a message-bearing ZNN
        //    leg seen without showing its message.
        final AccountBlock openQsr = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '0000000000000000000000000000010a',
          fromAddress: sender,
          toAddress: selfAddress,
          message: '',
          height: 20,
          token: kQsrCoin,
          amountRaw: '400000000',
          momentumTimestampSec: nowSec + 900,
        );
        emitBlocks(<AccountBlock>[openQsr]);
        await tester.pumpAndSettle();
        expect(find.text('4 QSR'), findsOneWidget);

        final AccountBlock racingZnn = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '0000000000000000000000000000010b',
          fromAddress: sender,
          toAddress: selfAddress,
          message: 'Never drop racing message',
          height: 21,
          momentumTimestampSec: nowSec + 902,
        );
        emitBlocks(<AccountBlock>[racingZnn, openQsr]);
        // Flush only microtasks so the post-frame absorption callback is
        // queued but has NOT executed yet, then dismiss the open modal.
        await Future<void>.microtask(() {});
        await tester.tap(find.text('Nice'));
        await tester.pumpAndSettle();

        // The message-bearing ZNN leg MUST still open in its own modal!
        expect(find.text('Never drop racing message'), findsOneWidget);
        await tester.tap(find.text('Nice'));
        await tester.pumpAndSettle();
        expect(find.text('Nice'), findsNothing);

        // 6. Follow-up: Dismissed unconfirmed ZNN (ts == 0) confirms in a
        //    subsequent snapshot while already seen, then leaves the activity
        //    page. A QSR confirmed 3 minutes later (near nowMs) MUST NOT match
        //    the stale zero reference and MUST open its own modal.
        final AccountBlock unconfirmedDismissedZnn = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '0000000000000000000000000000010c',
          fromAddress: sender,
          toAddress: selfAddress,
          message: 'Dismissed unconfirmed leg',
          height: 22,
          momentumTimestampSec: 0,
        );
        emitBlocks(<AccountBlock>[unconfirmedDismissedZnn]);
        await tester.pumpAndSettle();
        expect(find.text('Dismissed unconfirmed leg'), findsOneWidget);
        await tester.tap(find.text('Nice'));
        await tester.pumpAndSettle();

        // Snapshot confirms that already-seen ZNN at nowSec - 180 (3m ago).
        final AccountBlock confirmedDismissedZnn = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '0000000000000000000000000000010c',
          fromAddress: sender,
          toAddress: selfAddress,
          message: 'Dismissed unconfirmed leg',
          height: 22,
          momentumTimestampSec: nowSec - 180,
        );
        emitBlocks(<AccountBlock>[confirmedDismissedZnn]);
        await tester.pumpAndSettle();
        expect(find.text('Nice'), findsNothing);

        // ZNN leaves the activity page; 3 minutes later (at nowSec), an
        // unrelated QSR arrives and MUST open its own modal.
        final AccountBlock laterSeparateQsr = _buildIncomingZapBlock(
          hashHex:
              '00000000000000000000000000000000'
              '0000000000000000000000000000010d',
          fromAddress: sender,
          toAddress: selfAddress,
          message: '',
          height: 23,
          token: kQsrCoin,
          amountRaw: '700000000',
          momentumTimestampSec: nowSec,
        );
        emitBlocks(<AccountBlock>[laterSeparateQsr]);
        await tester.pumpAndSettle();
        expect(find.text('7 QSR'), findsOneWidget);
        await tester.tap(find.text('Nice'));
        await tester.pumpAndSettle();

        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'TransferTabChild gates fiat polling on showFiatValues and warns on '
      'look-alike of an unlabeled recent recipient',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 920);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const String selfAddress = 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d';
        final Zenon? prevZenon = app.zenon;
        final String? prevSelected = kSelectedAddress;
        final List<String?> prevList = List<String?>.from(kDefaultAddressList);
        final Map<String, String> prevLabels = Map<String, String>.from(
          kAddressLabelMap,
        );
        addTearDown(() {
          app.zenon = prevZenon;
          kSelectedAddress = prevSelected;
          kDefaultAddressList = prevList;
          kAddressLabelMap = prevLabels;
        });

        final _MockZenon mockZenon = _MockZenon();
        final _MockWsClient mockWs = _MockWsClient();
        final _MockLedgerApi mockLedger = _MockLedgerApi();
        when(() => mockZenon.wsClient).thenReturn(mockWs);
        when(() => mockZenon.ledger).thenReturn(mockLedger);
        when(
          () => mockWs.restartedStream,
        ).thenAnswer((_) => const Stream<bool>.empty());
        when(() => mockLedger.getAccountInfoByAddress(any())).thenAnswer(
          (_) async => AccountInfo(
            address: selfAddress,
            blockCount: 1,
            balanceInfoList: <BalanceInfoListItem>[
              BalanceInfoListItem(
                token: kZnnCoin,
                balance: BigInt.from(100) * BigInt.from(10).pow(coinDecimals),
              ),
            ],
          ),
        );

        app.zenon = mockZenon;
        kSelectedAddress = selfAddress;
        kDefaultAddressList = <String?>[selfAddress];
        kAddressLabelMap = <String, String>{selfAddress: 'Address 1'};

        final MultipleBalanceBloc balanceBloc = MultipleBalanceBloc(
          zenon: mockZenon,
        )..add(const MultipleBalanceFetch(addresses: <String>[selfAddress]));
        addTearDown(balanceBloc.close);

        final _MockSendTransactionBloc sendBloc = _MockSendTransactionBloc();
        when(() => sendBloc.state).thenReturn(const SendTransactionState());
        whenListen<SendTransactionState>(
          sendBloc,
          const Stream<SendTransactionState>.empty(),
          initialState: const SendTransactionState(),
        );

        final _MockPendingTransactionsBloc pendingBloc =
            _MockPendingTransactionsBloc();
        const InfiniteListState<AccountBlock> emptyPending =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[],
              hasReachedMax: true,
            );
        when(() => pendingBloc.state).thenReturn(emptyPending);
        whenListen<InfiniteListState<AccountBlock>>(
          pendingBloc,
          const Stream<InfiniteListState<AccountBlock>>.empty(),
          initialState: emptyPending,
        );

        final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
        // Record an unlabeled recent recipient sharing prefix (6) & suffix (4)
        // with a valid Zenon address.
        const String typedLookalike =
            'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        const String recentAddr = 'z1qqjn000000000000000000000000000000sww7';
        await uiPrefs.recordRecipientUsed(recentAddr, timestampMs: 1700000000);

        final FiatPriceService fiatService = FiatPriceService(
          fetcher: () async => FiatPriceSnapshot(
            znnUsd: 1,
            updatedAt: DateTime(2026, 11, 28, 12),
          ),
        );
        addTearDown(uiPrefs.dispose);

        await tester.pumpWidget(
          MultiProvider(
            providers: <SingleChildWidget>[
              ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
                value: uiPrefs,
              ),
              ChangeNotifierProvider<FiatPriceService>.value(
                value: fiatService,
              ),
              BlocProvider<MultipleBalanceBloc>.value(value: balanceBloc),
              BlocProvider<SendTransactionBloc>.value(value: sendBloc),
              BlocProvider<PendingTransactionsBloc>.value(value: pendingBloc),
            ],
            child: _wrapApp(const TransferTabChild()),
          ),
        );
        await tester.pumpAndSettle();

        // Edge Thread 7 / M8: opt-in default is OFF, dynamic gating works.
        expect(fiatService.activeConsumerCount, 0);
        expect(fiatService.isPolling, isFalse);
        uiPrefs.showFiatValues = true;
        await tester.pumpAndSettle();
        expect(fiatService.activeConsumerCount, 1);
        expect(fiatService.isPolling, isTrue);
        uiPrefs.showFiatValues = false;
        await tester.pumpAndSettle();
        expect(fiatService.activeConsumerCount, 0);
        expect(fiatService.isPolling, isFalse);

        // Look-alike against unlabeled recent recipient triggers warning!
        await tester.enterText(
          find.byKey(const Key('send_recipient_field')),
          typedLookalike,
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Same first and last characters'),
          findsOneWidget,
        );

        await tester.pumpWidget(const SizedBox.shrink());
        fiatService.dispose();
      },
    );

    testWidgets(
      'TransferTabChild Edge Thread 2: Zap stays empty on load, enforces '
      'look-alike warning, requires confirmation dialog, and retries offline '
      'discovery',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 920);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const String selfAddress = 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d';
        const String legitimateL = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        const String attackerP = 'z1qqjn9cc6qqqqqqqqqqqqqqqqqqqqqqqqjvsww7';

        final Zenon? prevZenon = app.zenon;
        final String? prevSelected = kSelectedAddress;
        final List<String?> prevList = List<String?>.from(kDefaultAddressList);
        final Map<String, String> prevLabels = Map<String, String>.from(
          kAddressLabelMap,
        );
        addTearDown(() {
          app.zenon = prevZenon;
          kSelectedAddress = prevSelected;
          kDefaultAddressList = prevList;
          kAddressLabelMap = prevLabels;
        });

        final _MockZenon mockZenon = _MockZenon();
        final _MockWsClient mockWs = _MockWsClient();
        final _MockLedgerApi mockLedger = _MockLedgerApi();
        when(() => mockZenon.wsClient).thenReturn(mockWs);
        when(() => mockZenon.ledger).thenReturn(mockLedger);
        when(
          () => mockWs.restartedStream,
        ).thenAnswer((_) => const Stream<bool>.empty());
        when(() => mockLedger.getAccountInfoByAddress(any())).thenAnswer(
          (_) async => AccountInfo(
            address: selfAddress,
            blockCount: 1,
            balanceInfoList: <BalanceInfoListItem>[
              BalanceInfoListItem(
                token: kZnnCoin,
                balance: BigInt.from(100) * BigInt.from(10).pow(coinDecimals),
              ),
              BalanceInfoListItem(
                token: kQsrCoin,
                balance: BigInt.from(500) * BigInt.from(10).pow(coinDecimals),
              ),
            ],
          ),
        );
        // Simulate offline node on initial Zap tab open -> must NOT permanently
        // mark candidates loaded!
        int frontierCalls = 0;
        when(mockLedger.getFrontierMomentum).thenAnswer((_) async {
          frontierCalls += 1;
          throw Exception('offline');
        });

        app.zenon = mockZenon;
        kSelectedAddress = selfAddress;
        kDefaultAddressList = <String?>[selfAddress];
        kAddressLabelMap = <String, String>{selfAddress: 'Address 1'};

        final MultipleBalanceBloc balanceBloc = MultipleBalanceBloc(
          zenon: mockZenon,
        )..add(const MultipleBalanceFetch(addresses: <String>[selfAddress]));
        addTearDown(balanceBloc.close);

        final _MockSendTransactionBloc sendBloc = _MockSendTransactionBloc();
        when(() => sendBloc.state).thenReturn(const SendTransactionState());
        whenListen<SendTransactionState>(
          sendBloc,
          const Stream<SendTransactionState>.empty(),
          initialState: const SendTransactionState(),
        );

        final _MockPendingTransactionsBloc pendingBloc =
            _MockPendingTransactionsBloc();
        const InfiniteListState<AccountBlock> emptyPending =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[],
              hasReachedMax: true,
            );
        when(() => pendingBloc.state).thenReturn(emptyPending);
        whenListen<InfiniteListState<AccountBlock>>(
          pendingBloc,
          const Stream<InfiniteListState<AccountBlock>>.empty(),
          initialState: emptyPending,
        );

        final AccountBlock localHistoryBlock = _buildTransferBlock(
          hashHex:
              '00000000000000000000000000000000'
              '000000000000000000000000000000d1',
          blockType: 2,
          address: selfAddress,
          toAddress: legitimateL,
          amountRaw: '100000000',
        );
        final _MockLatestTransactionsBloc latestBloc =
            _MockLatestTransactionsBloc();
        final InfiniteListState<AccountBlock> historyState =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[localHistoryBlock],
              hasReachedMax: true,
            );
        when(() => latestBloc.state).thenReturn(historyState);
        whenListen<InfiniteListState<AccountBlock>>(
          latestBloc,
          const Stream<InfiniteListState<AccountBlock>>.empty(),
          initialState: historyState,
        );

        final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
        await uiPrefs.saveContact(legitimateL, 'Alice');
        addTearDown(uiPrefs.dispose);

        await tester.pumpWidget(
          MultiProvider(
            providers: <SingleChildWidget>[
              ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
                value: uiPrefs,
              ),
              BlocProvider<MultipleBalanceBloc>.value(value: balanceBloc),
              BlocProvider<SendTransactionBloc>.value(value: sendBloc),
              BlocProvider<PendingTransactionsBloc>.value(value: pendingBloc),
              BlocProvider<LatestTransactionsBloc>.value(value: latestBloc),
            ],
            child: _wrapApp(const TransferTabChild()),
          ),
        );
        await tester.pumpAndSettle();

        // Switch to Zap mode.
        await tester.tap(
          find.descendant(
            of: find.byType(SyriusSegmentedControl<TransferMode>),
            matching: find.text('Zap'),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Zap recipient MUST stay EMPTY on open (never auto-fills stranger).
        final TextField zapField = tester.widget(
          find.byKey(const Key('zap_recipient_field')),
        );
        expect(zapField.controller!.text, isEmpty);
        expect(frontierCalls, 1);

        // 2. Typing look-alike attacker P flags P with Alice's warning and
        //    disables Zap CTA.
        await tester.enterText(
          find.byKey(const Key('zap_recipient_field')),
          attackerP,
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Same first and last characters'),
          findsOneWidget,
        );
        expect(find.text('Use Alice'), findsOneWidget);
        final SyriusGradientButton disabledZapBtn = tester.widget(
          find.byKey(const Key('zap_submit_button')),
        );
        expect(disabledZapBtn.onPressed, isNull);

        // 3. Clicking 'Use Alice' switches to L and enables Zap CTA; tapping
        //    Zap opens a confirmation dialog before sending!
        await tester.tap(find.text('Use Alice'));
        await tester.pumpAndSettle();
        expect(zapField.controller!.text, legitimateL);
        await tester.tap(find.byKey(const Key('zap_submit_button')));
        await tester.pumpAndSettle();
        expect(find.text('Zap 1 ZNN + 10 QSR?'), findsOneWidget);
        expect(
          find.byKey(const Key('zap_confirm_dialog_button')),
          findsOneWidget,
        );
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(find.text('Zap 1 ZNN + 10 QSR?'), findsNothing);

        // 4. Clicking 'Pick another' retries network discovery after offline
        //    failure and explicitly populates a candidate.
        await tester.enterText(
          find.byKey(const Key('zap_recipient_field')),
          '',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Pick another'));
        await tester.pumpAndSettle();
        expect(frontierCalls, 2);
        expect(zapField.controller!.text, legitimateL);

        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'TransferTabChild Major 1: incoming 0.011 ZNN attacker never poisons '
      'trusted known set, while typing attacker when legitimate recipient is '
      'trusted flags attacker and suggests legitimate recipient',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 920);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const String selfAddress = 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d';
        // Legitimate recipient L and attacker look-alike P are both valid
        // Zenon Bech32 addresses sharing first 6 (z1qqjn) & last 4 (sww7).
        const String legitimateL = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        const String attackerP = 'z1qqjn9cc6qqqqqqqqqqqqqqqqqqqqqqqqjvsww7';

        expect(Address.isValid(legitimateL), isTrue);
        expect(Address.isValid(attackerP), isTrue);

        final Zenon? prevZenon = app.zenon;
        final String? prevSelected = kSelectedAddress;
        final List<String?> prevList = List<String?>.from(kDefaultAddressList);
        final Map<String, String> prevLabels = Map<String, String>.from(
          kAddressLabelMap,
        );
        addTearDown(() {
          app.zenon = prevZenon;
          kSelectedAddress = prevSelected;
          kDefaultAddressList = prevList;
          kAddressLabelMap = prevLabels;
        });

        final _MockZenon mockZenon = _MockZenon();
        final _MockWsClient mockWs = _MockWsClient();
        final _MockLedgerApi mockLedger = _MockLedgerApi();
        when(() => mockZenon.wsClient).thenReturn(mockWs);
        when(() => mockZenon.ledger).thenReturn(mockLedger);
        when(
          () => mockWs.restartedStream,
        ).thenAnswer((_) => const Stream<bool>.empty());
        when(() => mockLedger.getAccountInfoByAddress(any())).thenAnswer(
          (_) async => AccountInfo(
            address: selfAddress,
            blockCount: 1,
            balanceInfoList: <BalanceInfoListItem>[
              BalanceInfoListItem(
                token: kZnnCoin,
                balance: BigInt.from(100) * BigInt.from(10).pow(coinDecimals),
              ),
            ],
          ),
        );

        app.zenon = mockZenon;
        kSelectedAddress = selfAddress;
        kDefaultAddressList = <String?>[selfAddress];
        kAddressLabelMap = <String, String>{selfAddress: 'Address 1'};

        final MultipleBalanceBloc balanceBloc = MultipleBalanceBloc(
          zenon: mockZenon,
        )..add(const MultipleBalanceFetch(addresses: <String>[selfAddress]));
        addTearDown(balanceBloc.close);

        final _MockSendTransactionBloc sendBloc = _MockSendTransactionBloc();
        when(() => sendBloc.state).thenReturn(const SendTransactionState());
        whenListen<SendTransactionState>(
          sendBloc,
          const Stream<SendTransactionState>.empty(),
          initialState: const SendTransactionState(),
        );

        final _MockPendingTransactionsBloc pendingBloc =
            _MockPendingTransactionsBloc();
        const InfiniteListState<AccountBlock> emptyPending =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[],
              hasReachedMax: true,
            );
        when(() => pendingBloc.state).thenReturn(emptyPending);
        whenListen<InfiniteListState<AccountBlock>>(
          pendingBloc,
          const Stream<InfiniteListState<AccountBlock>>.empty(),
          initialState: emptyPending,
        );

        // Attacker P sends 0.011 ZNN (1,100,000 raw, above 0.01 ZNN dust
        // ceiling) to selfAddress.
        final AccountBlock attackerSend = _buildTransferBlock(
          hashHex:
              '00000000000000000000000000000000'
              '000000000000000000000000000000c1',
          blockType: 2,
          address: attackerP,
          toAddress: selfAddress,
          amountRaw: '1100000',
        );
        final AccountBlock attackerReceive = _buildTransferBlock(
          hashHex:
              '00000000000000000000000000000000'
              '000000000000000000000000000000c2',
          blockType: 3,
          address: selfAddress,
          toAddress: emptyAddress.toString(),
          amountRaw: '1100000',
          pairedBlock: attackerSend,
        );

        final StreamController<InfiniteListState<AccountBlock>> txController =
            StreamController<InfiniteListState<AccountBlock>>.broadcast();
        addTearDown(txController.close);
        final InfiniteListState<AccountBlock> incomingOnlyState =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[attackerReceive],
              hasReachedMax: true,
            );
        final _MockLatestTransactionsBloc latestBloc =
            _MockLatestTransactionsBloc();
        when(() => latestBloc.state).thenReturn(incomingOnlyState);
        whenListen<InfiniteListState<AccountBlock>>(
          latestBloc,
          txController.stream,
          initialState: incomingOnlyState,
        );

        final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
        addTearDown(uiPrefs.dispose);

        await tester.pumpWidget(
          MultiProvider(
            providers: <SingleChildWidget>[
              ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
                value: uiPrefs,
              ),
              BlocProvider<MultipleBalanceBloc>.value(value: balanceBloc),
              BlocProvider<SendTransactionBloc>.value(value: sendBloc),
              BlocProvider<PendingTransactionsBloc>.value(value: pendingBloc),
              BlocProvider<LatestTransactionsBloc>.value(value: latestBloc),
            ],
            child: _wrapApp(const TransferTabChild()),
          ),
        );
        await tester.pumpAndSettle();

        // 1. User types legitimate recipient L + valid amount: MUST have ZERO
        //    look-alike warning suggesting attacker P, and Send stays enabled!
        await tester.enterText(
          find.byKey(const Key('send_recipient_field')),
          legitimateL,
        );
        await tester.enterText(find.byKey(const Key('send_amount_field')), '1');
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Same first and last characters'),
          findsNothing,
        );
        expect(find.textContaining('Use '), findsNothing);
        final SyriusGradientButton enabledSendButton = tester.widget(
          find.descendant(
            of: find.byKey(const Key('send_submit_button')),
            matching: find.byType(SyriusGradientButton),
          ),
        );
        expect(enabledSendButton.onPressed, isNotNull);

        // 2. Now L is saved as a trusted contact ('Alice'). Typing attacker P
        //    DOES flag P and suggests L ('Use Alice'), disabling Send.
        await uiPrefs.saveContact(legitimateL, 'Alice');
        await tester.enterText(
          find.byKey(const Key('send_recipient_field')),
          attackerP,
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Same first and last characters'),
          findsOneWidget,
        );
        expect(find.text('Use Alice'), findsOneWidget);
        final SyriusGradientButton blockedSendButton = tester.widget(
          find.descendant(
            of: find.byKey(const Key('send_submit_button')),
            matching: find.byType(SyriusGradientButton),
          ),
        );
        expect(blockedSendButton.onPressed, isNull);

        // 3. Even if P were also somehow saved, typing trusted L itself NEVER
        //    triggers a look-alike warning.
        await uiPrefs.saveContact(attackerP, 'Other');
        await tester.enterText(
          find.byKey(const Key('send_recipient_field')),
          legitimateL,
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Same first and last characters'),
          findsNothing,
        );

        // 4. Remove contacts and test outgoing send-block history to L: typing
        //    attacker P STILL flags P and suggests L!
        await uiPrefs.removeContact(legitimateL);
        await uiPrefs.removeContact(attackerP);
        final AccountBlock outgoingToL = _buildTransferBlock(
          hashHex:
              '00000000000000000000000000000000'
              '000000000000000000000000000000c3',
          blockType: 2,
          address: selfAddress,
          toAddress: legitimateL,
          amountRaw: '500000000',
        );
        final InfiniteListState<AccountBlock> withOutgoingState =
            InfiniteListState<AccountBlock>(
              status: InfiniteListStatus.success,
              data: <AccountBlock>[outgoingToL, attackerReceive],
              hasReachedMax: true,
            );
        when(() => latestBloc.state).thenReturn(withOutgoingState);
        txController.add(withOutgoingState);
        await tester.enterText(
          find.byKey(const Key('send_recipient_field')),
          attackerP,
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Same first and last characters'),
          findsOneWidget,
        );
        expect(find.text('Use z1qqjn…sww7'), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'SyriusNotificationDrawer keeps pending approval visible if unanswered '
      'and removes it only when resolved',
      (WidgetTester tester) async {
        bool allowResolve = false;
        final PendingApprovalItem item = PendingApprovalItem(
          id: 'req_1',
          source: 'bridge.zenon.foo',
          description: 'znn_send',
          onApprove: () async => allowResolve,
          onDecline: () async => true,
        );

        await tester.pumpWidget(
          _wrapApp(
            SyriusNotificationDrawer(
              onClose: () {},
              repository: _EmptyNotificationsRepository(),
              pendingApprovals: <PendingApprovalItem>[item],
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('bridge.zenon.foo'), findsOneWidget);

        // First Approve returns false -> row MUST stay visible!
        await tester.tap(find.text('Approve'));
        await tester.pumpAndSettle();
        expect(find.text('bridge.zenon.foo'), findsOneWidget);

        // Once Approve returns true -> row is removed.
        allowResolve = true;
        await tester.tap(find.text('Approve'));
        await tester.pumpAndSettle();
        expect(find.text('bridge.zenon.foo'), findsNothing);
      },
    );

    testWidgets(
      'SyriusNavigationRail and QuickNav use Cmd hints on macOS and Ctrl on '
      'Windows/Linux',
      (WidgetTester tester) async {
        try {
          debugDefaultTargetPlatformOverride = TargetPlatform.macOS;

          List<QuickNavCommand> macCommands = <QuickNavCommand>[];
          await tester.pumpWidget(
            _wrapApp(
              Builder(
                builder: (BuildContext context) {
                  macCommands = buildDefaultQuickNavCommands(
                    context: context,
                    contacts: const <String, String>{},
                  );
                  return SyriusNavigationRail(
                    activeTab: Tabs.dashboard,
                    isExpanded: false,
                    hasUnreadNotifications: false,
                    isNotificationsOpen: false,
                    onToggleExpanded: () {},
                    onTabSelected: (_) {},
                    onNotificationsPressed: () {},
                    onLockPressed: () {},
                  );
                },
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(macCommands.first.shortcutHint, 'Cmd 1');
          expect(
            macCommands
                .firstWhere((QuickNavCommand c) => c.id == 'action_lock')
                .shortcutHint,
            'Cmd L',
          );
          expect(
            macCommands
                .firstWhere(
                  (QuickNavCommand c) => c.id == 'action_toggle_privacy',
                )
                .shortcutHint,
            'Cmd Shift H',
          );
          final SingleActivator macHide = hideBalancesShortcutActivator();
          expect(macHide.trigger, LogicalKeyboardKey.keyH);
          expect(macHide.meta, isTrue);
          expect(macHide.shift, isTrue);
          expect(macHide.control, isFalse);

          debugDefaultTargetPlatformOverride = TargetPlatform.linux;
          List<QuickNavCommand> linuxCommands = <QuickNavCommand>[];
          await tester.pumpWidget(
            _wrapApp(
              Builder(
                builder: (BuildContext context) {
                  linuxCommands = buildDefaultQuickNavCommands(
                    context: context,
                    contacts: const <String, String>{},
                  );
                  return const SizedBox.shrink();
                },
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(linuxCommands.first.shortcutHint, 'Ctrl 1');
          expect(
            linuxCommands
                .firstWhere(
                  (QuickNavCommand c) => c.id == 'action_toggle_privacy',
                )
                .shortcutHint,
            'Ctrl H',
          );
          final SingleActivator linuxHide = hideBalancesShortcutActivator();
          expect(linuxHide.trigger, LogicalKeyboardKey.keyH);
          expect(linuxHide.control, isTrue);
          expect(linuxHide.meta, isFalse);
          expect(linuxHide.shift, isFalse);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );

    testWidgets(
      'SyriusNavigationRail renders collapsed hover tooltips strictly to the '
      'right of rail icons in dark & light themes and dismisses on exit/expand',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        for (final ThemeData theme in <ThemeData>[
          AppTheme.darkTheme,
          AppTheme.lightTheme,
        ]) {
          bool isExpanded = false;
          late StateSetter rebuildRail;

          await tester.pumpWidget(
            _wrapApp(
              Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  StatefulBuilder(
                    builder: (BuildContext context, StateSetter setState) {
                      rebuildRail = setState;
                      return SyriusNavigationRail(
                        activeTab: Tabs.dashboard,
                        isExpanded: isExpanded,
                        hasUnreadNotifications: true,
                        isNotificationsOpen: false,
                        onToggleExpanded: () =>
                            setState(() => isExpanded = !isExpanded),
                        onTabSelected: (_) {},
                        onNotificationsPressed: () {},
                        onLockPressed: () {},
                      );
                    },
                  ),
                  const Expanded(child: SizedBox.expand()),
                ],
              ),
              theme: theme,
            ),
          );
          await tester.pumpAndSettle();

          final TestGesture gesture = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await gesture.addPointer(location: const Offset(400, 400));
          await tester.pump();
          expect(find.byKey(const Key('rail_hover_tooltip')), findsNothing);

          final Rect railRect = tester.getRect(
            find.byType(SyriusNavigationRail),
          );

          // 1. Hover collapsed Home icon -> tooltip sits strictly to the right.
          final Finder homeIcon = find.byIcon(Icons.home_rounded);
          final Rect homeRect = tester.getRect(homeIcon);
          await gesture.moveTo(homeRect.center);
          await tester.pumpAndSettle();

          final Finder tooltipFinder = find.byKey(
            const Key('rail_hover_tooltip'),
          );
          expect(tooltipFinder, findsOneWidget);
          expect(find.text('Home'), findsOneWidget);
          final Rect homeTooltipRect = tester.getRect(tooltipFinder);
          expect(homeTooltipRect.left, greaterThanOrEqualTo(homeRect.right));
          expect(homeTooltipRect.left, greaterThanOrEqualTo(railRect.right));
          expect(
            (homeTooltipRect.center.dy - homeRect.center.dy).abs(),
            lessThan(2.0),
          );

          // 2. Hover collapsed bottom Lock icon -> tooltip to the right.
          final Finder lockIcon = find.byIcon(Icons.lock_outline_rounded);
          final Rect lockRect = tester.getRect(lockIcon);
          await gesture.moveTo(lockRect.center);
          await tester.pumpAndSettle();

          expect(tooltipFinder, findsOneWidget);
          expect(find.text('Lock'), findsOneWidget);
          final Rect lockTooltipRect = tester.getRect(tooltipFinder);
          expect(lockTooltipRect.left, greaterThanOrEqualTo(lockRect.right));
          expect(lockTooltipRect.left, greaterThanOrEqualTo(railRect.right));

          // 3. Hover collapsed expand button -> 'Labels' tooltip to the right.
          final Finder expandIcon = find.byIcon(Icons.chevron_right);
          final Rect expandRect = tester.getRect(expandIcon);
          await gesture.moveTo(expandRect.center);
          await tester.pumpAndSettle();

          expect(tooltipFinder, findsOneWidget);
          expect(find.text('Labels'), findsOneWidget);
          final Rect expandTooltipRect = tester.getRect(tooltipFinder);
          expect(
            expandTooltipRect.left,
            greaterThanOrEqualTo(expandRect.right),
          );
          expect(expandTooltipRect.left, greaterThanOrEqualTo(railRect.right));

          // 4. Expanding the rail while hovered immediately dismisses tooltip.
          rebuildRail(() => isExpanded = true);
          await tester.pumpAndSettle();
          expect(tooltipFinder, findsNothing);

          // 5. Hovering an item while expanded never shows a hover tooltip.
          await gesture.moveTo(tester.getRect(homeIcon).center);
          await tester.pumpAndSettle();
          expect(tooltipFinder, findsNothing);

          // 6. Collapse back, hover, then exit -> dismisses cleanly.
          await gesture.moveTo(const Offset(400, 400));
          rebuildRail(() => isExpanded = false);
          await tester.pumpAndSettle();
          await gesture.moveTo(tester.getRect(homeIcon).center);
          await tester.pumpAndSettle();
          expect(tooltipFinder, findsOneWidget);
          await gesture.moveTo(const Offset(400, 400));
          await tester.pumpAndSettle();
          expect(tooltipFinder, findsNothing);

          await gesture.removePointer();
        }
      },
    );

    testWidgets(
      'handleRootSendStateChanged ignores stale pre-lock send results and '
      'never corrupts a newer post-unlock send',
      (WidgetTester tester) async {
        const String sender = 'z1qq6eg8n43g032hanpsfp02qcdmv7zfj3y2lt5d';
        const String recipientA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        const String recipientB = 'z1qqjn9cc6qqqqqqqqqqqqqqqqqqqqqqqqjvsww7';
        final Hash hashA = Hash.parse(
          '00000000000000000000000000000000000000000000000000000000000000aa',
        );
        final Hash hashB = Hash.parse(
          '00000000000000000000000000000000000000000000000000000000000000bb',
        );
        final AccountBlockTemplate blockA = AccountBlockTemplate.send(
          Address.parse(recipientA),
          kZnnCoin.tokenStandard,
          BigInt.from(100000000),
        )..hash = hashA;
        final AccountBlockTemplate blockB = AccountBlockTemplate.send(
          Address.parse(recipientB),
          kZnnCoin.tokenStandard,
          BigInt.from(200000000),
        )..hash = hashB;

        late BuildContext capturedContext;
        await tester.pumpWidget(
          _wrapApp(
            Builder(
              builder: (BuildContext context) {
                capturedContext = context;
                return const SizedBox.shrink();
              },
            ),
          ),
        );

        final ShellNavigationController nav = ShellNavigationController();
        final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
        final InFlightTxTracker tracker = InFlightTxTracker(
          pollInterval: const Duration(hours: 1),
          blockFetcher: (_) async => null,
        );
        final _RecordingNotificationsRepository notifRepo =
            _RecordingNotificationsRepository();
        final NotificationsBloc notificationsBloc = NotificationsBloc(
          repository: notifRepo,
          isDesktopPlatformCheck: () => false,
          isDesktopNotificationsEnabled: () => false,
        );
        addTearDown(notificationsBloc.close);

        try {
          final List<String> errorTitles = <String>[];

          // 1. Pre-lock Send A starts, then wallet locks (clearing tracker &
          //    pendingSend), unlocks, and user starts Send B.
          final String idA = tracker.trackSending(
            fromAddress: sender,
            label: 'Sending 1 ZNN',
            recipientAddress: recipientA,
          );
          tracker.clear();
          nav.clearPendingSend();

          final String idB = tracker.trackSending(
            fromAddress: sender,
            label: 'Sending 2 ZNN',
            recipientAddress: recipientB,
          );
          nav.pendingSend = PendingSendRecord(
            amount: '2',
            recipient: recipientB,
            sender: sender,
            symbol: 'ZNN',
            trackerId: idB,
            requestId: idB,
          );

          // 2. Stale Send A finishes with success -> MUST NOT consume Send B's
          //    pendingSend, attach hashA to idB, record recipientA, or notify!
          handleRootSendStateChanged(
            context: capturedContext,
            shellNavigation: nav,
            uiPrefs: uiPrefs,
            state: SendTransactionState(
              status: SendTransactionStatus.success,
              data: blockA,
              requestId: idA,
            ),
            tracker: tracker,
            notificationsBloc: notificationsBloc,
            onErrorNotification: (Object _, String title) async =>
                errorTitles.add(title),
          );
          await tester.pump();
          expect(nav.pendingSend?.requestId, idB);
          expect(tracker.findById(idB)?.status, InFlightTxStatus.sending);
          expect(tracker.findById(idB)?.hash, isNull);
          expect(uiPrefs.recentRecipientAddresses(), isEmpty);
          expect(notifRepo.added, isEmpty);

          // 3. Stale Send A finishes with failure -> MUST NOT fail idB or
          //    notify!
          handleRootSendStateChanged(
            context: capturedContext,
            shellNavigation: nav,
            uiPrefs: uiPrefs,
            state: SendTransactionState(
              status: SendTransactionStatus.failure,
              error: SyriusException('Stale failure'),
              requestId: idA,
            ),
            tracker: tracker,
            notificationsBloc: notificationsBloc,
            onErrorNotification: (Object _, String title) async =>
                errorTitles.add(title),
          );
          await tester.pump();
          expect(nav.pendingSend?.requestId, idB);
          expect(tracker.findById(idB)?.status, InFlightTxStatus.sending);
          expect(errorTitles, isEmpty);

          // 4. Send B finishes with its own matching requestId -> consumes
          //    pendingSend, marks idB broadcast with hashB, records recipientB,
          //    and posts Send B's notification!
          handleRootSendStateChanged(
            context: capturedContext,
            shellNavigation: nav,
            uiPrefs: uiPrefs,
            state: SendTransactionState(
              status: SendTransactionStatus.success,
              data: blockB,
              requestId: idB,
            ),
            tracker: tracker,
            notificationsBloc: notificationsBloc,
            onErrorNotification: (Object _, String title) async =>
                errorTitles.add(title),
          );
          await tester.pumpAndSettle();
          expect(nav.pendingSend, isNull);
          expect(
            tracker.findById(idB)?.status,
            InFlightTxStatus.waitingMomentum,
          );
          expect(tracker.findById(idB)?.hash, hashB);
          expect(uiPrefs.recentRecipientAddresses(), <String>[recipientB]);
          expect(notifRepo.added, hasLength(1));
          expect(notifRepo.added.single.details, contains(hashB.toString()));
        } finally {
          nav.dispose();
          uiPrefs.dispose();
          tracker.dispose();
        }
      },
    );

    test(
      'handleWalletConnectUriNavigation aborts navigation if wallet auto-locks '
      'during async notification delivery',
      () async {
        final String? prevWcUri = kLastWalletConnectUriNotifier.value;
        addTearDown(() => kLastWalletConnectUriNotifier.value = prevWcUri);

        final ShellNavigationController nav = ShellNavigationController();
        addTearDown(nav.dispose);

        bool locked = false;
        final List<Tabs> navigatedTabs = <Tabs>[];

        final bool navigatedWhenAutoLocked =
            await handleWalletConnectUriNavigation(
              uri: 'wc:locked-mid-await@2?relay-protocol=irn&symKey=abc',
              isMounted: () => true,
              isWalletLocked: () => locked,
              addNotification: () async {
                // Auto-lock fires while notification persistence is awaiting.
                locked = true;
              },
              shellNavigation: nav,
              navigateTo: navigatedTabs.add,
            );
        expect(navigatedWhenAutoLocked, isFalse);
        expect(navigatedTabs, isEmpty);
        expect(nav.settingsSection.value, SettingsSection.addresses);

        // When wallet stays unlocked, navigation proceeds to Settings -> Apps.
        locked = false;
        final bool navigatedWhenUnlocked =
            await handleWalletConnectUriNavigation(
              uri: 'wc:unlocked@2?relay-protocol=irn&symKey=def',
              isMounted: () => true,
              isWalletLocked: () => locked,
              addNotification: () async {},
              shellNavigation: nav,
              navigateTo: navigatedTabs.add,
            );
        expect(navigatedWhenUnlocked, isTrue);
        expect(navigatedTabs, <Tabs>[Tabs.settings]);
        expect(nav.settingsSection.value, SettingsSection.apps);
      },
    );
  });

  group('Foundation design kit widgets & dialogs', () {
    testWidgets('showWarningDialog Cancel does not invoke confirm callback', (
      WidgetTester tester,
    ) async {
      bool actionCalled = false;
      bool? result;

      await tester.pumpWidget(
        _wrapApp(
          Builder(
            builder: (BuildContext context) => ElevatedButton(
              onPressed: () async {
                result = await showWarningDialog(
                  context: context,
                  title: 'Danger',
                  description: 'Proceed carefully.',
                  buttonText: 'Delete',
                  onActionButtonPressed: () {
                    actionCalled = true;
                    Navigator.of(context).pop();
                  },
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('dialog_cancel_button')));
      await tester.pumpAndSettle();

      expect(actionCalled, isFalse);
      expect(result, isFalse);
    });

    testWidgets('showSyriusPasswordConfirmDialog validates & double-confirms', (
      WidgetTester tester,
    ) async {
      bool? outcome;
      await tester.pumpWidget(
        _wrapApp(
          Builder(
            builder: (BuildContext context) => ElevatedButton(
              onPressed: () async {
                outcome = await showSyriusPasswordConfirmDialog(
                  context: context,
                  title: 'Disassemble pillar',
                  requireDoubleConfirm: true,
                  secondStepTitle: 'Confirm disassemble',
                  secondStepConfirmLabel: 'Disassemble',
                  verifyPassword: (String pw) async => pw == 'secret',
                );
              },
              child: const Text('Launch'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Launch'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'wrong');
      await tester.pump();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Incorrect password'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'secret');
      await tester.pump();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Confirm disassemble'), findsOneWidget);

      await tester.tap(find.text('Disassemble'));
      await tester.pumpAndSettle();
      expect(outcome, isTrue);
    });

    testWidgets('vote bar draws each vote at full height and by its share', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        _wrapApp(
          const Center(
            child: SyriusVoteBreakdownBar(
              yesCount: 6,
              noCount: 3,
              abstainCount: 1,
              width: 100,
            ),
          ),
        ),
      );

      final Finder segments = find.descendant(
        of: find.byType(SyriusVoteBreakdownBar),
        matching: find.byWidgetPredicate(
          (Widget w) => w is ColoredBox && w.child == null,
        ),
      );
      expect(
        List<Size>.generate(3, (int i) => tester.getSize(segments.at(i))),
        const <Size>[Size(60, 6), Size(30, 6), Size(10, 6)],
      );
    });

    testWidgets('new design kit controls render cleanly in dark and light', (
      WidgetTester tester,
    ) async {
      bool checked = false;
      for (final ThemeData theme in <ThemeData>[
        AppTheme.darkTheme,
        AppTheme.lightTheme,
      ]) {
        await tester.pumpWidget(
          _wrapApp(
            StatefulBuilder(
              builder: (BuildContext context, StateSetter setState) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const SyriusHeroBanner(child: Text('Hero')),
                  const SizedBox(height: 8),
                  const SyriusGlassCard(
                    padding: EdgeInsets.all(12),
                    child: Text('Glass'),
                  ),
                  const SizedBox(height: 8),
                  const SyriusVoteBreakdownBar(
                    yesCount: 12,
                    noCount: 3,
                    abstainCount: 2,
                    showCounts: true,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: <Widget>[
                      const SyriusRadioDot(selected: true),
                      const SizedBox(width: 8),
                      SyriusCheckControl(
                        value: checked,
                        label: 'Select row',
                        onChanged: (bool v) => setState(() => checked = v),
                      ),
                    ],
                  ),
                  const SyriusInlineEmptyStrip(
                    leadingTitle: 'Rewards',
                    message: 'None yet',
                  ),
                  const Expanded(
                    child: SyriusSplitStepperScaffold(
                      steps: <String>['Details', 'Review'],
                      currentStep: 0,
                      stepContent: Text('Step body'),
                    ),
                  ),
                ],
              ),
            ),
            theme: theme,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Hero'), findsOneWidget);
        expect(find.text('Glass'), findsOneWidget);
        expect(find.text('Step body'), findsOneWidget);
      }
    });
  });
}
