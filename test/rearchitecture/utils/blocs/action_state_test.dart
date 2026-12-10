import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/blocs/action_state.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/exceptions/exceptions.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

final class _TagA {}

final class _TagB {}

class _MockAccountBlockUtils extends Mock implements AccountBlockUtils {}

class _MockZenonAddressUtils extends Mock implements ZenonAddressUtils {}

class _FakeEmitter<S> implements Emitter<S> {
  final List<S> emitted = <S>[];

  @override
  bool get isDone => false;

  @override
  void call(S state) {
    emitted.add(state);
  }

  @override
  Future<void> forEach<T>(
    Stream<T> stream, {
    required S Function(T data) onData,
    S Function(Object error, StackTrace stackTrace)? onError,
  }) => throw UnimplementedError();

  @override
  Future<void> onEach<T>(
    Stream<T> stream, {
    required void Function(T data) onData,
    void Function(Object error, StackTrace stackTrace)? onError,
  }) => throw UnimplementedError();
}

void main() {
  setUpAll(() {
    registerFallbackValue(AccountBlockTemplate(blockType: 1));
    registerFallbackValue(emptyAddress);
  });

  group('ActionState', () {
    test('phantom type parameter keeps states distinct across BLoCs', () {
      const ActionState<_TagA> initialA = ActionInitial<_TagA>();
      const ActionState<_TagB> initialB = ActionInitial<_TagB>();
      const ActionState<_TagA> loadingA = ActionLoading<_TagA>();
      const ActionState<_TagB> loadingB = ActionLoading<_TagB>();
      const ActionState<_TagA> doneA = ActionDone<_TagA>();
      const ActionState<_TagB> doneB = ActionDone<_TagB>();
      final ActionState<_TagA> failureA = ActionFailure<_TagA>(
        exception: FailureException(),
      );
      final ActionState<_TagB> failureB = ActionFailure<_TagB>(
        exception: FailureException(),
      );

      expect(initialA, isNot(equals(initialB)));
      expect(initialA, isNot(isA<ActionState<_TagB>>()));
      expect(loadingA, isNot(equals(loadingB)));
      expect(doneA, isNot(equals(doneB)));
      expect(failureA, isNot(equals(failureB)));
    });

    test('supports value equality via Equatable props', () {
      expect(const ActionInitial<_TagA>(), const ActionInitial<_TagA>());
      expect(const ActionLoading<_TagA>(), const ActionLoading<_TagA>());
      expect(const ActionDone<_TagA>(), const ActionDone<_TagA>());

      final SyriusException err1 = SyriusException('one');
      final SyriusException err2 = SyriusException('two');
      expect(
        ActionFailure<_TagA>(exception: err1),
        ActionFailure<_TagA>(exception: err1),
      );
      expect(
        ActionFailure<_TagA>(exception: err1),
        isNot(ActionFailure<_TagA>(exception: err2)),
      );
    });
  });

  group('AccountBlockActionState', () {
    test('phantom type parameter keeps states distinct across BLoCs', () {
      final AccountBlockTemplate block = AccountBlockTemplate(blockType: 1);
      const AccountBlockActionState<_TagA> initialA =
          AccountBlockActionInitial<_TagA>();
      const AccountBlockActionState<_TagB> initialB =
          AccountBlockActionInitial<_TagB>();
      final AccountBlockActionState<_TagA> doneA =
          AccountBlockActionDone<_TagA>(accountBlock: block);
      final AccountBlockActionState<_TagB> doneB =
          AccountBlockActionDone<_TagB>(accountBlock: block);
      final AccountBlockActionState<_TagA> failureA =
          AccountBlockActionFailure<_TagA>(exception: FailureException());
      final AccountBlockActionState<_TagB> failureB =
          AccountBlockActionFailure<_TagB>(exception: FailureException());

      expect(initialA, isNot(equals(initialB)));
      expect(doneA, isNot(equals(doneB)));
      expect(doneA, isNot(isA<AccountBlockActionState<_TagB>>()));
      expect(failureA, isNot(equals(failureB)));
    });

    test('supports value equality via Equatable props', () {
      final AccountBlockTemplate block1 = AccountBlockTemplate(blockType: 1);
      final AccountBlockTemplate block2 = AccountBlockTemplate(blockType: 2);
      final SyriusException err1 = SyriusException('a');
      final SyriusException err2 = SyriusException('b');

      expect(
        const AccountBlockActionInitial<_TagA>(),
        const AccountBlockActionInitial<_TagA>(),
      );
      expect(
        const AccountBlockActionLoading<_TagA>(),
        const AccountBlockActionLoading<_TagA>(),
      );
      expect(
        AccountBlockActionDone<_TagA>(accountBlock: block1),
        AccountBlockActionDone<_TagA>(accountBlock: block1),
      );
      expect(
        AccountBlockActionDone<_TagA>(accountBlock: block1),
        isNot(AccountBlockActionDone<_TagA>(accountBlock: block2)),
      );
      expect(
        AccountBlockActionFailure<_TagA>(exception: err1),
        AccountBlockActionFailure<_TagA>(exception: err1),
      );
      expect(
        AccountBlockActionFailure<_TagA>(exception: err1),
        isNot(AccountBlockActionFailure<_TagA>(exception: err2)),
      );
    });
  });

  group('runAction', () {
    test('emits Loading then Done on success', () async {
      final _FakeEmitter<ActionState<_TagA>> emit =
          _FakeEmitter<ActionState<_TagA>>();
      final List<Object> reported = <Object>[];

      await runAction<_TagA>(
        emit: emit,
        onError: (Object error, StackTrace _) => reported.add(error),
        action: () async {},
      );

      expect(emit.emitted, <ActionState<_TagA>>[
        const ActionLoading<_TagA>(),
        const ActionDone<_TagA>(),
      ]);
      expect(reported, isEmpty);
    });

    test(
      'emits Failure with original SyriusException and calls onError',
      () async {
        final _FakeEmitter<ActionState<_TagA>> emit =
            _FakeEmitter<ActionState<_TagA>>();
        final List<Object> reported = <Object>[];
        final SyriusException exception = SyriusException('domain error');

        await runAction<_TagA>(
          emit: emit,
          onError: (Object error, StackTrace _) => reported.add(error),
          action: () async => throw exception,
        );

        expect(emit.emitted, <ActionState<_TagA>>[
          const ActionLoading<_TagA>(),
          ActionFailure<_TagA>(exception: exception),
        ]);
        expect(reported, <Object>[exception]);
      },
    );

    test(
      'wraps unexpected Exception in FailureException and sanitizes when set',
      () async {
        final _FakeEmitter<ActionState<_TagA>> emit =
            _FakeEmitter<ActionState<_TagA>>();
        final List<Object> reported = <Object>[];

        await runAction<_TagA>(
          emit: emit,
          onError: (Object error, StackTrace _) => reported.add(error),
          sanitizeUnexpectedError: (Object error) => 'sanitized:$error',
          action: () async => throw Exception('secret'),
        );

        expect(emit.emitted, <ActionState<_TagA>>[
          const ActionLoading<_TagA>(),
          ActionFailure<_TagA>(exception: FailureException()),
        ]);
        expect(reported, <Object>['sanitized:Exception: secret']);
      },
    );

    test(
      'rethrows non-Exception Error when catchAllObjects is false',
      () async {
        final _FakeEmitter<ActionState<_TagA>> emit =
            _FakeEmitter<ActionState<_TagA>>();
        final List<Object> reported = <Object>[];

        await expectLater(
          () => runAction<_TagA>(
            emit: emit,
            onError: (Object error, StackTrace _) => reported.add(error),
            action: () async => throw StateError('boom'),
          ),
          throwsStateError,
        );
        expect(emit.emitted, <ActionState<_TagA>>[
          const ActionLoading<_TagA>(),
        ]);
        expect(reported, isEmpty);
      },
    );

    test('catches non-Exception Error when catchAllObjects is true', () async {
      final _FakeEmitter<ActionState<_TagA>> emit =
          _FakeEmitter<ActionState<_TagA>>();
      final List<Object> reported = <Object>[];

      await runAction<_TagA>(
        emit: emit,
        onError: (Object error, StackTrace _) => reported.add(error),
        sanitizeUnexpectedError: (_) => 'redacted',
        catchAllObjects: true,
        action: () async => throw StateError('boom'),
      );

      expect(emit.emitted, <ActionState<_TagA>>[
        const ActionLoading<_TagA>(),
        ActionFailure<_TagA>(exception: FailureException()),
      ]);
      expect(reported, <Object>['redacted']);
    });
  });

  group('runAccountBlockAction', () {
    test('emits Loading then Done with published block on success', () async {
      final _FakeEmitter<AccountBlockActionState<_TagA>> emit =
          _FakeEmitter<AccountBlockActionState<_TagA>>();
      final AccountBlockTemplate block = AccountBlockTemplate(blockType: 2);
      final List<Object> reported = <Object>[];

      await runAccountBlockAction<_TagA>(
        emit: emit,
        onError: (Object error, StackTrace _) => reported.add(error),
        action: () async => block,
      );

      expect(emit.emitted, <AccountBlockActionState<_TagA>>[
        const AccountBlockActionLoading<_TagA>(),
        AccountBlockActionDone<_TagA>(accountBlock: block),
      ]);
      expect(reported, isEmpty);
    });

    test('emits Failure on SyriusException and unexpected Exception', () async {
      final _FakeEmitter<AccountBlockActionState<_TagA>> emit =
          _FakeEmitter<AccountBlockActionState<_TagA>>();
      final List<Object> reported = <Object>[];
      final SyriusException domainError = SyriusException('rejected');

      await runAccountBlockAction<_TagA>(
        emit: emit,
        onError: (Object error, StackTrace _) => reported.add(error),
        action: () async => throw domainError,
      );
      await runAccountBlockAction<_TagA>(
        emit: emit,
        onError: (Object error, StackTrace _) => reported.add(error),
        action: () async => throw Exception('rpc timeout'),
      );

      expect(emit.emitted, <AccountBlockActionState<_TagA>>[
        const AccountBlockActionLoading<_TagA>(),
        AccountBlockActionFailure<_TagA>(exception: domainError),
        const AccountBlockActionLoading<_TagA>(),
        AccountBlockActionFailure<_TagA>(exception: FailureException()),
      ]);
      expect(reported, hasLength(2));
    });

    test('respects catchAllObjects for non-Exception Error', () async {
      final _FakeEmitter<AccountBlockActionState<_TagA>> emit =
          _FakeEmitter<AccountBlockActionState<_TagA>>();
      final List<Object> reported = <Object>[];

      await expectLater(
        () => runAccountBlockAction<_TagA>(
          emit: emit,
          onError: (Object error, StackTrace _) => reported.add(error),
          action: () async => throw StateError('bad state'),
        ),
        throwsStateError,
      );
      expect(reported, isEmpty);

      await runAccountBlockAction<_TagA>(
        emit: emit,
        onError: (Object error, StackTrace _) => reported.add(error),
        catchAllObjects: true,
        action: () async => throw StateError('bad state'),
      );

      expect(
        emit.emitted.last,
        AccountBlockActionFailure<_TagA>(exception: FailureException()),
      );
      expect(reported, hasLength(1));
    });
  });

  group('runNodeWithdrawQsr', () {
    late _MockAccountBlockUtils accountBlockUtils;
    late _MockZenonAddressUtils zenonAddressUtils;
    late AccountBlockTemplate template;

    setUp(() {
      accountBlockUtils = _MockAccountBlockUtils();
      zenonAddressUtils = _MockZenonAddressUtils();
      template = AccountBlockTemplate(blockType: 2);

      when(
        () => accountBlockUtils.createAccountBlock(
          any(),
          any(),
          address: any(named: 'address'),
          waitForRequiredPlasma: any(named: 'waitForRequiredPlasma'),
        ),
      ).thenAnswer((_) async => template);
      when(() => zenonAddressUtils.refreshBalance()).thenAnswer((_) {});
    });

    test(
      'polls until deposit drops, emits Done, and refreshes balance',
      () async {
        final _FakeEmitter<ActionState<_TagA>> emit =
            _FakeEmitter<ActionState<_TagA>>();
        int reads = 0;

        await runNodeWithdrawQsr<_TagA>(
          address: emptyAddress,
          accountBlockUtils: accountBlockUtils,
          zenonAddressUtils: zenonAddressUtils,
          buildWithdrawBlock: () => template,
          getDepositedQsr: (_) async {
            reads += 1;
            return reads <= 2 ? BigInt.from(100) : BigInt.zero;
          },
          plasmaReason: 'withdraw QSR',
          pollInterval: Duration.zero,
          confirmationTimeout: const Duration(seconds: 2),
          snapshotReadTimeout: const Duration(seconds: 2),
          isClosed: () => false,
          emit: emit,
          onError: (Object _, StackTrace _) => fail('unexpected error'),
        );

        expect(reads, 3);
        expect(emit.emitted, <ActionState<_TagA>>[
          const ActionLoading<_TagA>(),
          const ActionDone<_TagA>(),
        ]);
        verify(() => zenonAddressUtils.refreshBalance()).called(1);
      },
    );

    test(
      'stops before createAccountBlock when closed during snapshot',
      () async {
        final _FakeEmitter<ActionState<_TagA>> emit =
            _FakeEmitter<ActionState<_TagA>>();
        bool closed = false;

        await runNodeWithdrawQsr<_TagA>(
          address: emptyAddress,
          accountBlockUtils: accountBlockUtils,
          zenonAddressUtils: zenonAddressUtils,
          buildWithdrawBlock: () => template,
          getDepositedQsr: (_) async {
            closed = true;
            return BigInt.from(100);
          },
          plasmaReason: 'withdraw QSR',
          pollInterval: Duration.zero,
          confirmationTimeout: const Duration(seconds: 2),
          snapshotReadTimeout: const Duration(seconds: 2),
          isClosed: () => closed,
          emit: emit,
          onError: (Object _, StackTrace _) => fail('unexpected error'),
        );

        expect(emit.emitted, <ActionState<_TagA>>[
          const ActionLoading<_TagA>(),
        ]);
        verifyNever(
          () => accountBlockUtils.createAccountBlock(
            any(),
            any(),
            address: any(named: 'address'),
            waitForRequiredPlasma: any(named: 'waitForRequiredPlasma'),
          ),
        );
        verifyNever(() => zenonAddressUtils.refreshBalance());
      },
    );

    test(
      'stops before polling when closed during createAccountBlock',
      () async {
        final _FakeEmitter<ActionState<_TagA>> emit =
            _FakeEmitter<ActionState<_TagA>>();
        bool closed = false;
        int reads = 0;

        when(
          () => accountBlockUtils.createAccountBlock(
            any(),
            any(),
            address: any(named: 'address'),
            waitForRequiredPlasma: any(named: 'waitForRequiredPlasma'),
          ),
        ).thenAnswer((_) async {
          closed = true;
          return template;
        });

        await runNodeWithdrawQsr<_TagA>(
          address: emptyAddress,
          accountBlockUtils: accountBlockUtils,
          zenonAddressUtils: zenonAddressUtils,
          buildWithdrawBlock: () => template,
          getDepositedQsr: (_) async {
            reads += 1;
            return BigInt.from(100);
          },
          plasmaReason: 'withdraw QSR',
          pollInterval: Duration.zero,
          confirmationTimeout: const Duration(seconds: 2),
          snapshotReadTimeout: const Duration(seconds: 2),
          isClosed: () => closed,
          emit: emit,
          onError: (Object _, StackTrace _) => fail('unexpected error'),
        );

        expect(reads, 1);
        expect(emit.emitted, <ActionState<_TagA>>[
          const ActionLoading<_TagA>(),
        ]);
        verifyNever(() => zenonAddressUtils.refreshBalance());
      },
    );

    test('stops without emitting Done when closed during polling', () async {
      final _FakeEmitter<ActionState<_TagA>> emit =
          _FakeEmitter<ActionState<_TagA>>();
      bool closed = false;
      int reads = 0;

      await runNodeWithdrawQsr<_TagA>(
        address: emptyAddress,
        accountBlockUtils: accountBlockUtils,
        zenonAddressUtils: zenonAddressUtils,
        buildWithdrawBlock: () => template,
        getDepositedQsr: (_) async {
          reads += 1;
          if (reads == 2) {
            closed = true;
          }
          return BigInt.from(100);
        },
        plasmaReason: 'withdraw QSR',
        pollInterval: Duration.zero,
        confirmationTimeout: const Duration(seconds: 2),
        snapshotReadTimeout: const Duration(seconds: 2),
        isClosed: () => closed,
        emit: emit,
        onError: (Object _, StackTrace _) => fail('unexpected error'),
      );

      expect(reads, 2);
      expect(emit.emitted, <ActionState<_TagA>>[const ActionLoading<_TagA>()]);
      verifyNever(() => zenonAddressUtils.refreshBalance());
    });

    test('does not emit Failure when closed after error is thrown', () async {
      final _FakeEmitter<ActionState<_TagA>> emit =
          _FakeEmitter<ActionState<_TagA>>();
      final List<Object> reported = <Object>[];
      bool closed = false;

      when(
        () => accountBlockUtils.createAccountBlock(
          any(),
          any(),
          address: any(named: 'address'),
          waitForRequiredPlasma: any(named: 'waitForRequiredPlasma'),
        ),
      ).thenAnswer((_) async {
        closed = true;
        throw SyriusException('failed after close');
      });

      await runNodeWithdrawQsr<_TagA>(
        address: emptyAddress,
        accountBlockUtils: accountBlockUtils,
        zenonAddressUtils: zenonAddressUtils,
        buildWithdrawBlock: () => template,
        getDepositedQsr: (_) async => BigInt.from(100),
        plasmaReason: 'withdraw QSR',
        pollInterval: Duration.zero,
        confirmationTimeout: const Duration(seconds: 2),
        snapshotReadTimeout: const Duration(seconds: 2),
        isClosed: () => closed,
        emit: emit,
        onError: (Object error, StackTrace _) => reported.add(error),
      );

      expect(reported, hasLength(1));
      expect(emit.emitted, <ActionState<_TagA>>[const ActionLoading<_TagA>()]);
      verifyNever(() => zenonAddressUtils.refreshBalance());
    });
  });
}
