import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/complete_swap/bloc/complete_swap_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swap/model/p2p_swap.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';

/// Button that completes an HTLC swap.
class CompleteSwapButton extends StatelessWidget {
  /// Creates a [CompleteSwapButton].
  const CompleteSwapButton({required this._swap, super.key});

  final HtlcSwap _swap;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<CompleteSwapBloc, CompleteSwapState>(
      builder: (BuildContext context, CompleteSwapState state) {
        final bool isLoading = state is CompleteSwapLoading;
        return SyriusGradientButton(
          key: const Key('complete_p2p_swap_button'),
          label: context.l10n.swap,
          expanded: true,
          height: 38,
          isLoading: isLoading,
          onPressed: isLoading
              ? null
              : () => context.read<CompleteSwapBloc>().add(
                  CompleteSwapRequested(swap: _swap),
                ),
        );
      },
    );
  }
}
