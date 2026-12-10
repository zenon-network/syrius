import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/rearchitecture.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/exceptions/exceptions.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class MockZenon extends Mock implements Zenon {}

class MockWsClient extends Mock implements WsClient {}

class MockSentinel extends Mock implements SentinelApi {}

class MockEmbedded extends Mock implements EmbeddedApi {}

void main() {
  group('ActiveSentinelsCubit', () {
    late MockZenon mockZenon;
    late MockWsClient mockWsClient;
    late MockEmbedded mockEmbedded;
    late MockSentinel mockSentinel;
    late ActiveSentinelsCubit activeSentinelsCubit;
    late FailureException exception;
    late SentinelInfo sentinelInfo;
    late SentinelInfoList sentinelInfoList;

    setUp(() async {
      mockZenon = MockZenon();
      mockWsClient = MockWsClient();
      mockEmbedded = MockEmbedded();
      mockSentinel = MockSentinel();
      sentinelInfo = SentinelInfo.fromJson(
        <String, dynamic>{
          'owner': emptyAddress.toString(),
          'registrationTimestamp': 1625132800,
          'isRevocable': true,
          'revokeCooldown': 1000,
          'active': true,
        },
      );
      sentinelInfoList = SentinelInfoList(
        count: 1,
        list: <SentinelInfo>[sentinelInfo],
      );
      activeSentinelsCubit = ActiveSentinelsCubit(
        zenon: mockZenon,
      );
      exception = FailureException();

      when(() => mockZenon.wsClient).thenReturn(mockWsClient);
      when(() => mockWsClient.isClosed()).thenReturn(false);
      when(
        () => mockZenon.embedded,
      ).thenReturn(mockEmbedded);
      when(
        () => mockEmbedded.sentinel,
      ).thenReturn(mockSentinel);
      when(
        () => mockSentinel.getAllActive(),
      ).thenAnswer((_) async => sentinelInfoList);
    });

    test('initial status is correct', () {
      final ActiveSentinelsCubit activeSentinelsCubit = ActiveSentinelsCubit(
        zenon: mockZenon,
      );
      expect(activeSentinelsCubit.state.status, TimerStatus.initial);
    });

    group('fetchDataPeriodically', () {
      blocTest<ActiveSentinelsCubit, ActiveSentinelsState>(
        'calls getAllActive() once',
        build: () => activeSentinelsCubit,
        act: (ActiveSentinelsCubit cubit) => cubit.fetchDataPeriodically(),
        verify: (_) {
          verify(() => mockZenon.embedded.sentinel.getAllActive()).called(1);
        },
      );

      blocTest<ActiveSentinelsCubit, ActiveSentinelsState>(
        'emits [loading, failure] when getAllActive() throws',
        setUp: () {
          when(
            () => mockSentinel.getAllActive(),
          ).thenThrow(exception);
        },
        build: () => activeSentinelsCubit,
        act: (ActiveSentinelsCubit cubit) => cubit.fetchDataPeriodically(),
        expect: () => <ActiveSentinelsState>[
          const ActiveSentinelsState(status: TimerStatus.loading),
          ActiveSentinelsState(
            status: TimerStatus.failure,
            error: exception,
          ),
        ],
      );

      blocTest<ActiveSentinelsCubit, ActiveSentinelsState>(
        'emits [loading, success] when getAllActive() returns successfully',
        build: () => activeSentinelsCubit,
        act: (ActiveSentinelsCubit cubit) => cubit.fetchDataPeriodically(),
        expect: () => <ActiveSentinelsState>[
          const ActiveSentinelsState(status: TimerStatus.loading),
          ActiveSentinelsState(
            status: TimerStatus.success,
            data: sentinelInfoList,
          ),
        ],
      );
    });
  });
}
