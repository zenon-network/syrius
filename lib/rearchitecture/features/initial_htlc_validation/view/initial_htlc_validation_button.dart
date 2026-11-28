import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/initial_htlc_validation/bloc/initial_htlc_validation_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Button that fetches and validates an initial HTLC.
class InitialHtlcValidationButton extends StatelessWidget {
  /// Creates an [InitialHtlcValidationButton].
  const InitialHtlcValidationButton({
    required this._depositId,
    required this._isEnabled,
    super.key,
  });

  final String _depositId;
  final bool _isEnabled;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<InitialHtlcValidationBloc, InitialHtlcValidationState>(
      builder: (BuildContext context, InitialHtlcValidationState state) {
        final bool isLoading = state is InitialHtlcValidationLoading;
        return SyriusGradientButton(
          key: const Key('join_p2p_swap_validate_button'),
          label: context.l10n.continueText,
          height: 36,
          isLoading: isLoading,
          onPressed: _isEnabled && !isLoading
              ? () => context.read<InitialHtlcValidationBloc>().add(
                  InitialHtlcValidationRequested(id: Hash.parse(_depositId)),
                )
              : null,
        );
      },
    );
  }
}
