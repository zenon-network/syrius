import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/send/send.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/exceptions/exceptions.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

import '../../helpers/hydrated_bloc.dart';

class MockZenonAddressUtils extends Mock implements ZenonAddressUtils {}

class MockAccountBlockUtils extends Mock implements AccountBlockUtils {}

class FakeAddress extends Fake implements Address {}

void main() {
  initHydratedStorage();

  setUpAll(() {
    final BigInt testAmount = BigInt.from(1000);
    final TokenStandard tokenStandard = znnZts;
    final AccountBlockTemplate accountBlockTemplate = AccountBlockTemplate(
      blockType: 1,
    );
    registerFallbackValue(testAmount);
    registerFallbackValue(accountBlockTemplate);
    registerFallbackValue(tokenStandard);
    registerFallbackValue(FakeAddress());
  });

  late SendTransactionBloc sendTransactionBloc;
  late AccountBlockTemplate testAccBlockTemplate;
  late MockAccountBlockUtils mockAccountBlockUtils;
  late MockZenonAddressUtils mockZenonAddressUtils;
  late String testToAddress;
  late String testFromAddress;
  late int testAmount;
  late List<int> testData;
  late SyriusException exception;

  setUp(() {
    mockAccountBlockUtils = MockAccountBlockUtils();
    mockZenonAddressUtils = MockZenonAddressUtils();
    sendTransactionBloc = SendTransactionBloc(
      accountBlockUtilsHelper: mockAccountBlockUtils,
      zenonAddressUtils: mockZenonAddressUtils,
    );
    testToAddress = emptyAddress.toString();
    testFromAddress = emptyAddress.toString();
    testAmount = 1000;
    testData = <int>[1, 2, 3];
    testAccBlockTemplate = AccountBlockTemplate(blockType: 1);
    exception = FailureException();

    when(
      () => mockAccountBlockUtils.createAccountBlock(
        any(),
        any(),
        address: any(named: 'address'),
        waitForRequiredPlasma: any(named: 'waitForRequiredPlasma'),
      ),
    ).thenAnswer((_) async => testAccBlockTemplate);

    when(() => mockZenonAddressUtils.refreshBalance()).thenAnswer((_) {});
  });

  tearDown(() {
    unawaited(sendTransactionBloc.close());
  });

  group('non-hydrated isolation', () {
    test(
      'separate instances start fresh without hydrating prior state or '
      'writing to HydratedBloc.storage',
      () async {
        final SendTransactionBloc first = SendTransactionBloc(
          accountBlockUtilsHelper: mockAccountBlockUtils,
          zenonAddressUtils: mockZenonAddressUtils,
        );
        addTearDown(first.close);

        first.add(
          SendTransactionInitiateFromBlock(
            block: testAccBlockTemplate,
            fromAddress: testFromAddress,
            reasonForGeneratingPlasma: 'send transaction',
          ),
        );
        await first.stream.firstWhere(
          (SendTransactionState s) => s.status == SendTransactionStatus.success,
        );

        final SendTransactionBloc second = SendTransactionBloc(
          accountBlockUtilsHelper: mockAccountBlockUtils,
          zenonAddressUtils: mockZenonAddressUtils,
        );
        addTearDown(second.close);

        expect(second.state, const SendTransactionState());
        expect(second.state.data, isNull);
      },
    );
  });

  group('SendTransactionBloc', () {
    blocTest<SendTransactionBloc, SendTransactionState>(
      'emits [loading, success] when SendTransfer is successful',
      build: () => sendTransactionBloc,
      act: (SendTransactionBloc bloc) => bloc.add(
        SendTransactionInitiate(
          toAddress: testToAddress,
          fromAddress: testFromAddress,
          token: kZnnCoin,
          amount: BigInt.from(testAmount),
          data: testData,
        ),
      ),
      expect: () => <SendTransactionState>[
        const SendTransactionState(status: SendTransactionStatus.loading),
        SendTransactionState(
          status: SendTransactionStatus.success,
          data: testAccBlockTemplate,
        ),
      ],
    );

    blocTest<SendTransactionBloc, SendTransactionState>(
      'emits [loading, failure] when SendTransfer fails',
      setUp: () {
        when(
          () => mockAccountBlockUtils.createAccountBlock(
            any(),
            any(),
            address: any(named: 'address'),
            waitForRequiredPlasma: any(named: 'waitForRequiredPlasma'),
          ),
        ).thenThrow(exception);
      },
      build: () => sendTransactionBloc,
      act: (SendTransactionBloc bloc) => bloc.add(
        SendTransactionInitiate(
          toAddress: testToAddress,
          fromAddress: testFromAddress,
          token: kZnnCoin,
          amount: BigInt.from(testAmount),
          data: testData,
        ),
      ),
      expect: () => <SendTransactionState>[
        const SendTransactionState(status: SendTransactionStatus.loading),
        SendTransactionState(
          status: SendTransactionStatus.failure,
          error: exception,
        ),
      ],
    );

    blocTest<SendTransactionBloc, SendTransactionState>(
      'emits [loading, success] when SendTransferWithBlock is successful',
      build: () => sendTransactionBloc,
      act: (SendTransactionBloc bloc) => bloc.add(
        SendTransactionInitiateFromBlock(
          block: testAccBlockTemplate,
          fromAddress: testFromAddress,
          reasonForGeneratingPlasma: 'send transaction',
        ),
      ),
      expect: () => <SendTransactionState>[
        const SendTransactionState(status: SendTransactionStatus.loading),
        SendTransactionState(
          status: SendTransactionStatus.success,
          data: testAccBlockTemplate,
        ),
      ],
    );

    blocTest<SendTransactionBloc, SendTransactionState>(
      'emits [loading, failure] when SendTransferWithBlock fails',
      setUp: () {
        when(
          () => mockAccountBlockUtils.createAccountBlock(
            any(),
            any(),
            address: any(named: 'address'),
            waitForRequiredPlasma: any(named: 'waitForRequiredPlasma'),
          ),
        ).thenThrow(exception);
      },
      build: () => sendTransactionBloc,
      act: (SendTransactionBloc bloc) => bloc.add(
        SendTransactionInitiateFromBlock(
          block: testAccBlockTemplate,
          fromAddress: testFromAddress,
          reasonForGeneratingPlasma: 'send transaction',
        ),
      ),
      expect: () => <SendTransactionState>[
        const SendTransactionState(status: SendTransactionStatus.loading),
        SendTransactionState(
          status: SendTransactionStatus.failure,
          error: exception,
        ),
      ],
    );

    blocTest<SendTransactionBloc, SendTransactionState>(
      'carries requestId (or inFlightTrackerId fallback) on states and clears '
      'it on subsequent untagged sends',
      build: () => sendTransactionBloc,
      act: (SendTransactionBloc bloc) async {
        bloc.add(
          SendTransactionInitiate(
            toAddress: testToAddress,
            fromAddress: testFromAddress,
            token: kZnnCoin,
            amount: BigInt.from(testAmount),
            requestId: 'req_explicit',
          ),
        );
        await bloc.stream.firstWhere(
          (SendTransactionState s) =>
              s.status == SendTransactionStatus.success &&
              s.requestId == 'req_explicit',
        );
        bloc.add(
          SendTransactionInitiateFromBlock(
            block: testAccBlockTemplate,
            fromAddress: testFromAddress,
            reasonForGeneratingPlasma: 'send transaction',
            inFlightTrackerId: 'tx_fallback',
          ),
        );
        await bloc.stream.firstWhere(
          (SendTransactionState s) =>
              s.status == SendTransactionStatus.success &&
              s.requestId == 'tx_fallback',
        );
        bloc.add(
          SendTransactionInitiate(
            toAddress: testToAddress,
            fromAddress: testFromAddress,
            token: kZnnCoin,
            amount: BigInt.from(testAmount),
          ),
        );
      },
      expect: () => <SendTransactionState>[
        const SendTransactionState(
          status: SendTransactionStatus.loading,
          requestId: 'req_explicit',
        ),
        SendTransactionState(
          status: SendTransactionStatus.success,
          data: testAccBlockTemplate,
          requestId: 'req_explicit',
        ),
        SendTransactionState(
          status: SendTransactionStatus.loading,
          data: testAccBlockTemplate,
          requestId: 'tx_fallback',
        ),
        SendTransactionState(
          status: SendTransactionStatus.success,
          data: testAccBlockTemplate,
          requestId: 'tx_fallback',
        ),
        SendTransactionState(
          status: SendTransactionStatus.loading,
          data: testAccBlockTemplate,
        ),
        SendTransactionState(
          status: SendTransactionStatus.success,
          data: testAccBlockTemplate,
        ),
      ],
    );
  });
}
