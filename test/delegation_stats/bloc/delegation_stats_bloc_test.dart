import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class MockZenon extends Mock implements Zenon {}

class MockWsClient extends Mock implements WsClient {}

class MockEmbedded extends Mock implements EmbeddedApi {}

class MockPillar extends Mock implements PillarApi {}

class FakeAddress extends Fake implements Address {}

void main() {
  setUpAll(() {
    registerFallbackValue(FakeAddress());
  });

  group('DelegationCubit', () {
    late MockZenon mockZenon;
    late MockWsClient mockWsClient;
    late DelegationStatsBloc delegationStatsBloc;
    late MockEmbedded mockEmbedded;
    late MockPillar mockPillar;
    final DelegationInfo delegationInfo = DelegationInfo.fromJson(
      <String, dynamic>{'name': 'Test-Name', 'status': 1, 'weight': '1000'},
    );
    late NoDelegationStatsException delegationException;

    setUp(() async {
      mockZenon = MockZenon();
      mockWsClient = MockWsClient();
      mockEmbedded = MockEmbedded();
      mockPillar = MockPillar();
      delegationException = NoDelegationStatsException();

      when(() => mockZenon.wsClient).thenReturn(mockWsClient);
      when(() => mockWsClient.isClosed()).thenReturn(false);
      when(() => mockZenon.embedded).thenReturn(mockEmbedded);
      when(() => mockEmbedded.pillar).thenReturn(mockPillar);
      when(
        () => mockPillar.getDelegatedPillar(any()),
      ).thenAnswer((_) async => delegationInfo);

      delegationStatsBloc = DelegationStatsBloc(
        zenon: mockZenon,
      );
    });

    test('initial status is correct', () {
      expect(delegationStatsBloc.state, const FetchInitial<DelegationInfo>());
    });

    group('FetchRequestData event', () {
      blocTest<DelegationStatsBloc, FetchState<DelegationInfo>>(
        'sending FetchRequestData event calls getDelegatedPillar once',
        build: () => delegationStatsBloc,
        act: (DelegationStatsBloc bloc) =>
            bloc.add(FetchRequestData(address: emptyAddress)),
        verify: (_) {
          verify(
            () => mockZenon.embedded.pillar.getDelegatedPillar(
              emptyAddress,
            ),
          ).called(1);
        },
      );

      blocTest<DelegationStatsBloc, FetchState<DelegationInfo>>(
        'emits [failure] when getDelegatedPillar throws',
        setUp: () {
          when(
            () => mockPillar.getDelegatedPillar(
              any(),
            ),
          ).thenThrow(delegationException);
        },
        build: () => delegationStatsBloc,
        act: (DelegationStatsBloc bloc) =>
            bloc.add(FetchRequestData(address: emptyAddress)),
        expect: () => <FetchState<DelegationInfo>>[
          FetchFailure<DelegationInfo>(
            exception: delegationException,
          ),
        ],
      );

      blocTest<DelegationStatsBloc, FetchState<DelegationInfo>>(
        'emits [success] when getDelegatedPillar '
        'returns a DelegationInfo instance',
        build: () => delegationStatsBloc,
        act: (DelegationStatsBloc bloc) =>
            bloc.add(FetchRequestData(address: emptyAddress)),
        expect: () => <dynamic>[
          FetchPopulated<DelegationInfo>(
            data: delegationInfo,
          ),
        ],
      );
    });
  });
}
