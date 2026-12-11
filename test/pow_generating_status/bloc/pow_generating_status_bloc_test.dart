import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

void main() {
  group('PowGeneratingStatusBloc', () {
    test('initial state is idle (PowStatus.done)', () {
      final PowGeneratingStatusBloc bloc = PowGeneratingStatusBloc();
      addTearDown(bloc.close);

      expect(bloc.state, const PowGeneratingStatusState());
      expect(bloc.state.isGenerating, isFalse);
    });

    blocTest<PowGeneratingStatusBloc, PowGeneratingStatusState>(
      'emits generating and done states on status changes',
      build: PowGeneratingStatusBloc.new,
      act: (PowGeneratingStatusBloc bloc) => bloc
        ..add(const PowGeneratingStatusChanged(PowStatus.generating))
        ..add(const PowGeneratingStatusChanged(PowStatus.done)),
      expect: () => const <PowGeneratingStatusState>[
        PowGeneratingStatusState(status: PowStatus.generating),
        PowGeneratingStatusState(),
      ],
    );

    blocTest<PowGeneratingStatusBloc, PowGeneratingStatusState>(
      'keeps status generating while overlapping PoW jobs are still in flight',
      build: PowGeneratingStatusBloc.new,
      act: (PowGeneratingStatusBloc bloc) => bloc
        ..add(const PowGeneratingStatusChanged(PowStatus.generating))
        ..add(const PowGeneratingStatusChanged(PowStatus.generating))
        ..add(const PowGeneratingStatusChanged(PowStatus.done)),
      expect: () => const <PowGeneratingStatusState>[
        PowGeneratingStatusState(status: PowStatus.generating),
      ],
      verify: (PowGeneratingStatusBloc bloc) {
        expect(bloc.state.isGenerating, isTrue);
      },
    );

    blocTest<PowGeneratingStatusBloc, PowGeneratingStatusState>(
      'emits done only after all overlapping PoW jobs finish',
      build: PowGeneratingStatusBloc.new,
      act: (PowGeneratingStatusBloc bloc) => bloc
        ..add(const PowGeneratingStatusChanged(PowStatus.generating))
        ..add(const PowGeneratingStatusChanged(PowStatus.generating))
        ..add(const PowGeneratingStatusChanged(PowStatus.done))
        ..add(const PowGeneratingStatusChanged(PowStatus.generating))
        ..add(const PowGeneratingStatusChanged(PowStatus.done))
        ..add(const PowGeneratingStatusChanged(PowStatus.done)),
      expect: () => const <PowGeneratingStatusState>[
        PowGeneratingStatusState(status: PowStatus.generating),
        PowGeneratingStatusState(),
      ],
    );

    blocTest<PowGeneratingStatusBloc, PowGeneratingStatusState>(
      'clamps active count at zero on mismatched initial done events',
      build: PowGeneratingStatusBloc.new,
      act: (PowGeneratingStatusBloc bloc) => bloc
        ..add(const PowGeneratingStatusChanged(PowStatus.done))
        ..add(const PowGeneratingStatusChanged(PowStatus.done))
        ..add(const PowGeneratingStatusChanged(PowStatus.generating))
        ..add(const PowGeneratingStatusChanged(PowStatus.done)),
      expect: () => const <PowGeneratingStatusState>[
        PowGeneratingStatusState(status: PowStatus.generating),
        PowGeneratingStatusState(),
      ],
    );

    blocTest<PowGeneratingStatusBloc, PowGeneratingStatusState>(
      'clamps active count at zero on extra done events after completion',
      build: PowGeneratingStatusBloc.new,
      act: (PowGeneratingStatusBloc bloc) => bloc
        ..add(const PowGeneratingStatusChanged(PowStatus.generating))
        ..add(const PowGeneratingStatusChanged(PowStatus.done))
        ..add(const PowGeneratingStatusChanged(PowStatus.done))
        ..add(const PowGeneratingStatusChanged(PowStatus.generating))
        ..add(const PowGeneratingStatusChanged(PowStatus.done)),
      expect: () => const <PowGeneratingStatusState>[
        PowGeneratingStatusState(status: PowStatus.generating),
        PowGeneratingStatusState(),
        PowGeneratingStatusState(status: PowStatus.generating),
        PowGeneratingStatusState(),
      ],
    );
  });
}
