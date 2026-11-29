import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/initial_htlc_validation/bloc/initial_htlc_validation_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/initial_htlc_validation/view/initial_htlc_validation_button.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/input_validators.dart';

/// Form for finding and validating an initial HTLC deposit.
class InitialHtlcValidationForm extends StatefulWidget {
  /// Creates an [InitialHtlcValidationForm].
  const InitialHtlcValidationForm({super.key});

  @override
  State<InitialHtlcValidationForm> createState() =>
      _InitialHtlcValidationFormState();
}

class _InitialHtlcValidationFormState extends State<InitialHtlcValidationForm> {
  final TextEditingController _depositIdController = TextEditingController();

  @override
  void dispose() {
    _depositIdController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;

    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: _depositIdController,
      builder: (_, TextEditingValue value, _) {
        final String? depositIdError = InputValidators.checkHash(
          value.text,
          l10n: context.l10n,
        );
        final bool isDepositIdValid =
            value.text.isNotEmpty && depositIdError == null;

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              context.l10n.depositId.toUpperCase(),
              style: tokens.microLabelStyle(),
            ),
            const SizedBox(height: 6),
            TextField(
              key: const Key('join_p2p_swap_deposit_id_field'),
              controller: _depositIdController,
              style: tokens.monoStyle(
                fontSize: 12.5,
                color: tokens.textPrimary,
              ),
              decoration: InputDecoration(
                filled: true,
                fillColor: tokens.surfaceElevated,
                errorText: value.text.isNotEmpty ? depositIdError : null,
                hintText: context.l10n.depositIdProvidedByCounterparty,
                suffixIcon: FieldSuffixButtons(
                  controller: _depositIdController,
                  onClear: () {
                    context.read<InitialHtlcValidationBloc>().add(
                      const InitialHtlcValidationRefreshed(),
                    );
                  },
                ),
              ),
            ),
            _buildValidationError(tokens),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Icon(
                  Icons.warning_amber_rounded,
                  size: 15,
                  color: tokens.warning,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    context.l10n.experimentalSwapWarning,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: tokens.textSecondary,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                SyriusPillButton(
                  label: context.l10n.cancel,
                  onPressed: () => Navigator.of(context).pop(),
                ),
                const SizedBox(width: 10),
                InitialHtlcValidationButton(
                  depositId: value.text,
                  isEnabled: isDepositIdValid,
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _buildValidationError(SyriusThemeTokens tokens) {
    return BlocSelector<
      InitialHtlcValidationBloc,
      InitialHtlcValidationState,
      SyriusException?
    >(
      selector: (InitialHtlcValidationState state) => switch (state) {
        InitialHtlcValidationFailure(:final SyriusException exception) =>
          exception,
        _ => null,
      },
      builder: (_, SyriusException? exception) {
        if (exception == null) {
          return const SizedBox.shrink();
        }

        return Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: tokens.errorSurface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: tokens.error.withValues(alpha: 0.35)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Icon(Icons.error_outline, size: 16, color: tokens.error),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    exception.localizedMessage(context.l10n),
                    style: TextStyle(
                      fontSize: 12.5,
                      color: tokens.textPrimary,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
