import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Final step that reviews options and issues the token (Screen 25).
class IssueTokenStep extends StatefulWidget {
  /// Creates an [IssueTokenStep].
  const IssueTokenStep({
    required this.onBackPressed,
    required this.onIssueDone,
    required this.onIssuePressed,
    required this.tokenData,
    super.key,
  });

  /// Called when the user wants to go back.
  final VoidCallback onBackPressed;

  /// Called after the issue operation succeeds.
  final VoidCallback onIssueDone;

  /// Called when the user presses create.
  final VoidCallback onIssuePressed;

  /// Token data draft updated by this step.
  final ValueNotifier<NewTokenData> tokenData;

  @override
  State<IssueTokenStep> createState() => _IssueTokenStepState();
}

class _IssueTokenStepState extends State<IssueTokenStep> {
  bool _isCompleting = false;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;

    return BlocConsumer<IssueTokenBloc, IssueTokenState>(
      listener: (_, IssueTokenState state) => _onIssueTokenStateChanged(state),
      builder: (BuildContext context, IssueTokenState state) {
        final bool isIssuing = state is IssueTokenLoading || _isCompleting;
        final NewTokenData data = widget.tokenData.value;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: tokens.surfaceSubtle,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: tokens.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  SyriusKeyValueRow(
                    label: context.l10n.token,
                    labelWidth: 96,
                    value: Text(
                      '${data.tokenName} (${data.tokenSymbol})',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                  SyriusKeyValueRow(
                    label: context.l10n.domain,
                    labelWidth: 96,
                    value: Text(
                      data.tokenDomain.isEmpty ? '—' : data.tokenDomain,
                      style: tokens.monoStyle(
                        fontSize: 12.5,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
                  SyriusKeyValueRow(
                    label: context.l10n.supply,
                    labelWidth: 96,
                    value: Text(
                      data.isMintable
                          ? '${data.totalSupply.addDecimals(data.decimals)} / '
                                '${data.maxSupply.addDecimals(data.decimals)}'
                          : data.totalSupply.addDecimals(data.decimals),
                      style: tokens.monoStyle(
                        fontSize: 12.5,
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                  SyriusKeyValueRow(
                    label: context.l10n.decimalsLabel,
                    labelWidth: 96,
                    value: Text(
                      '${data.decimals}',
                      style: tokens.monoStyle(
                        fontSize: 12.5,
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: tokens.surfaceSubtle,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: tokens.border),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Checkbox(
                    key: const Key('token_utility_checkbox'),
                    activeColor: tokens.znnGreen,
                    checkColor: tokens.gradientButtonForeground,
                    side: BorderSide(color: tokens.textMuted, width: 1.5),
                    value: data.isUtility,
                    onChanged: isIssuing
                        ? null
                        : (bool? value) {
                            if (value != null) {
                              widget.tokenData.value = data.copyWith(
                                isUtility: value,
                              );
                            }
                          },
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            context.l10n.utilityToken,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: tokens.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            context.l10n.tokenStatusUtilityTooltip,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: tokens.textSecondary,
                              height: 1.4,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            Row(
              children: <Widget>[
                if (!isIssuing) ...<Widget>[
                  SyriusPillButton(
                    label: context.l10n.goBack,
                    onPressed: widget.onBackPressed,
                  ),
                  const SizedBox(width: 10),
                ],
                SyriusGradientButton(
                  key: const Key('token_create_button'),
                  label: context.l10n.create,
                  isLoading: isIssuing,
                  onPressed: isIssuing ? null : widget.onIssuePressed,
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  void _onIssueTokenStateChanged(IssueTokenState state) {
    if (state is IssueTokenLoading) {
      if (!_isCompleting) {
        setState(() => _isCompleting = true);
      }
    } else if (state is IssueTokenDone) {
      if (!_isCompleting) {
        setState(() => _isCompleting = true);
      }
      unawaited(
        _onIssueTokenDone(
          context: context,
          tokenStandard: state.newTokenStandard,
        ),
      );
    } else if (state is IssueTokenFailure) {
      if (_isCompleting) {
        setState(() => _isCompleting = false);
      }
      unawaited(
        NotificationUtils.sendNotificationError(
          state.exception,
          context.l10n.errorCreatingToken,
        ),
      );
    }
  }

  Future<void> _onIssueTokenDone({
    required BuildContext context,
    required TokenStandard tokenStandard,
  }) async {
    try {
      await context.read<FavoriteTokensRepository>().add(tokenStandard);
    } on Object catch (error) {
      if (context.mounted) {
        await NotificationUtils.sendNotificationError(
          error,
          context.l10n.errorAddingTokenToFavorites(
            widget.tokenData.value.tokenName,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isCompleting = false);
        widget.onIssueDone();
      }
    }
  }
}
