import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/blocs/fetch_bloc/fetch_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/exceptions/exceptions.dart';
import 'package:zenon_syrius_wallet_flutter/utils/node_utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class MockZenon extends Mock implements Zenon {}

class FakeAddress extends Fake implements Address {}

@immutable
class TestData {
  const TestData({required this.value});

  final String value;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is TestData && value == other.value;

  @override
  int get hashCode => value.hashCode;
}

class TestFetchBloc extends FetchBloc<TestData> {
  TestFetchBloc({
    required super.zenon,
    required this.getDataCallback,
  });

  final Future<TestData> Function(Address address) getDataCallback;

  @override
  Future<TestData> getData({required Address address}) =>
      getDataCallback(address);
}

void main() {
  setUpAll(() {
    registerFallbackValue(FakeAddress());
  });

  group('FetchBloc', () {
    late MockZenon mockZenon;
    late TestData testData;
    late SyriusException syriusException;

    setUp(() {
      mockZenon = MockZenon();
      testData = const TestData(value: 'ok');
      syriusException = FailureException();
    });

    test('initial state is FetchInitial', () {
      final TestFetchBloc bloc = TestFetchBloc(
        zenon: mockZenon,
        getDataCallback: (Address address) async => testData,
      );
      expect(bloc.state, const FetchInitial<TestData>());
    });

    blocTest<TestFetchBloc, FetchState<TestData>>(
      'emits FetchPopulated when getData succeeds',
      build: () => TestFetchBloc(
        zenon: mockZenon,
        getDataCallback: (Address address) async => testData,
      ),
      act: (TestFetchBloc bloc) =>
          bloc.add(FetchRequestData(address: emptyAddress)),
      expect: () => <FetchState<TestData>>[
        FetchPopulated<TestData>(data: testData),
      ],
    );

    blocTest<TestFetchBloc, FetchState<TestData>>(
      'emits FetchFailure with same SyriusException when getData throws it',
      build: () => TestFetchBloc(
        zenon: mockZenon,
        getDataCallback: (Address address) async => throw syriusException,
      ),
      act: (TestFetchBloc bloc) =>
          bloc.add(FetchRequestData(address: emptyAddress)),
      expect: () => <FetchState<TestData>>[
        FetchFailure<TestData>(exception: syriusException),
      ],
    );

    blocTest<TestFetchBloc, FetchState<TestData>>(
      'emits FetchFailure(FailureException) when getData throws Exception',
      build: () => TestFetchBloc(
        zenon: mockZenon,
        getDataCallback: (Address address) async => throw Exception('boom'),
      ),
      act: (TestFetchBloc bloc) =>
          bloc.add(FetchRequestData(address: emptyAddress)),
      expect: () => <Matcher>[
        isA<FetchFailure<TestData>>().having(
          (FetchFailure<TestData> state) => state.exception,
          'exception',
          isA<FailureException>(),
        ),
      ],
    );

    group('when a node connects', () {
      Future<int> fetchCountAfterConnecting(
        Future<TestData> Function() firstResponse,
      ) async {
        int fetchCount = 0;
        final TestFetchBloc bloc = TestFetchBloc(
          zenon: mockZenon,
          getDataCallback: (Address address) {
            expect(address, emptyAddress);
            fetchCount++;
            return fetchCount == 1
                ? firstResponse()
                : Future<TestData>.value(testData);
          },
        );
        addTearDown(bloc.close);
        bloc.add(FetchRequestData(address: emptyAddress));
        await bloc.stream.first;

        NodeUtils.notifyNodeConnectedForTesting();
        await pumpEventQueue();
        if (fetchCount == 2) {
          expect(bloc.state, FetchPopulated<TestData>(data: testData));
        }
        return fetchCount;
      }

      test('retries a request that failed without a connection', () async {
        expect(
          await fetchCountAfterConnecting(
            () async => throw Exception('No connection to the full node'),
          ),
          2,
        );
      });

      test('does not repeat a request that succeeded', () async {
        expect(await fetchCountAfterConnecting(() async => testData), 1);
      });

      test('does not repeat a request answered without data', () async {
        expect(
          await fetchCountAfterConnecting(
            () async => throw NoRewardsLastWeekException(),
          ),
          1,
        );
      });

      test('does nothing before the first request or after close', () async {
        int fetchCount = 0;
        final TestFetchBloc bloc = TestFetchBloc(
          zenon: mockZenon,
          getDataCallback: (_) async {
            fetchCount++;
            throw Exception('No connection to the full node');
          },
        );
        NodeUtils.notifyNodeConnectedForTesting();
        await pumpEventQueue();
        expect(fetchCount, 0);

        bloc.add(FetchRequestData(address: emptyAddress));
        await bloc.stream.first;
        await bloc.close();
        NodeUtils.notifyNodeConnectedForTesting();
        await pumpEventQueue();
        expect(fetchCount, 1);
      });
    });
  });
}
