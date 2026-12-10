import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/auto_receive_tx/auto_receive_tx.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/transfer/receive_transaction/cubit/receive_transaction_cubit.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/exceptions/failure_exception.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

import '../../helpers/hydrated_bloc.dart';


class MockAutoReceiveTxWorker extends Mock implements AutoReceiveTxWorker {}

class MockContext extends Mock implements BuildContext {}

class MockHash extends Fake implements Hash {}

void main() {
  initHydratedStorage();

  registerFallbackValue(MockHash());

  group('ReceiveTransactionCubit', () {
    late MockAutoReceiveTxWorker mockAutoReceiveTxWorker;
    late ReceiveTransactionCubit receiveTransactionCubit;
    late AccountBlockTemplate testAccBlockTemplate;
    late FailureException exception;

    setUp(() {
      mockAutoReceiveTxWorker = MockAutoReceiveTxWorker();
      testAccBlockTemplate = AccountBlockTemplate(blockType: 1);
      exception = FailureException();

      receiveTransactionCubit = ReceiveTransactionCubit(
        mockAutoReceiveTxWorker,
      );

      when(
        () => mockAutoReceiveTxWorker.autoReceiveTransactionHash(any()),
      ).thenAnswer((_) async => testAccBlockTemplate);
    });

    tearDown(() {
      unawaited(receiveTransactionCubit.close());
    });

    test(
      'initial state is correct and non-hydrated across instances',
      () async {
      expect(
        receiveTransactionCubit.state.status,
        ReceiveTransactionStatus.initial,
      );
      await receiveTransactionCubit.receiveTransaction(
        emptyHash.toString(),
        MockContext(),
      );
      final ReceiveTransactionCubit second = ReceiveTransactionCubit(
        mockAutoReceiveTxWorker,
      );
      addTearDown(second.close);
      expect(second.state, const ReceiveTransactionState());
    });

    blocTest<ReceiveTransactionCubit, ReceiveTransactionState>(
      'emits [loading, success] on successful transaction receipt',
      build: () => receiveTransactionCubit,
      act: (ReceiveTransactionCubit cubit) => cubit.receiveTransaction(
        emptyHash.toString(),
        MockContext(),
      ),
      expect: () => <ReceiveTransactionState>[
        const ReceiveTransactionState(status: ReceiveTransactionStatus.loading),
        ReceiveTransactionState(
          status: ReceiveTransactionStatus.success,
          data: testAccBlockTemplate,
        ),
      ],
    );

    blocTest<ReceiveTransactionCubit, ReceiveTransactionState>(
      'emits [loading, failure] on transaction receipt failure',
      setUp: () {
        when(
          () => mockAutoReceiveTxWorker.autoReceiveTransactionHash(any()),
        ).thenThrow(exception);
      },
      build: () => receiveTransactionCubit,
      act: (ReceiveTransactionCubit cubit) => cubit.receiveTransaction(
        emptyHash.toString(),
        MockContext(),
      ),
      expect: () => <ReceiveTransactionState>[
        const ReceiveTransactionState(status: ReceiveTransactionStatus.loading),
        ReceiveTransactionState(
          status: ReceiveTransactionStatus.failure,
          error: exception,
        ),
      ],
    );
  });
}
