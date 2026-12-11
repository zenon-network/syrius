import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/create_phase_stepper/view/create_phase_stepper_view.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/update_phase_stepper/update_phase_stepper.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Guides the project owner through updating an active voting phase.
class UpdatePhaseStepperView extends StatelessWidget {
  /// Creates an [UpdatePhaseStepperView].
  const UpdatePhaseStepperView({
    required this._phase,
    required this._project,
    this._onPhaseUpdated,
    super.key,
  });

  final Phase _phase;
  final Project _project;
  final VoidCallback? _onPhaseUpdated;

  @override
  Widget build(BuildContext context) {
    return AcceleratorPhaseStepperView<UpdatePhaseBloc, UpdatePhaseState>(
      project: _project,
      initialPhase: _phase,
      onCompleted: _onPhaseUpdated,
      isLoading: (UpdatePhaseState state) => state is UpdatePhaseLoading,
      isDone: (UpdatePhaseState state) => state is UpdatePhaseDone,
      failureException: (UpdatePhaseState state) =>
          state is UpdatePhaseFailure ? state.exception : null,
      secondStepLabel: context.l10n.updatePhase,
      submitButtonLabel: context.l10n.update,
      errorTitle: context.l10n.errorUpdatingPhase,
      warningText: context.l10n.updatingPhaseResetsVotes,
      onSubmit: (BuildContext context, AcceleratorPhaseFormSubmission data) {
        context.read<UpdatePhaseBloc>().add(
          UpdatePhaseRequested(
            address: data.address,
            projectId: data.projectId,
            name: data.name,
            description: data.description,
            url: data.url,
            znnFundsNeeded: data.znnFundsNeeded,
            qsrFundsNeeded: data.qsrFundsNeeded,
          ),
        );
      },
    );
  }
}
