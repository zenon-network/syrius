import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:provider/single_child_widget.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/reusable_widgets/error_widget.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/reusable_widgets/loading_widget.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Displays the current status and details of a peer-to-peer swap.
class P2pSwapModal extends StatelessWidget {
  /// Creates a modal for the swap identified by [_swapId].
  const P2pSwapModal({required this._swapId, super.key});

  final String _swapId;

  @override
  Widget build(BuildContext context) {
    return MultiBlocProvider(
      providers: <SingleChildWidget>[
        BlocProvider<P2pSwapBloc>(
          create: (_) => P2pSwapBloc(
            swapRepository: sl<HtlcSwapRepository>(),
            swapId: _swapId,
          )..add(const P2pSwapRequested()),
        ),
        BlocProvider<CompleteSwapBloc>(
          create: (_) => CompleteSwapBloc(
            htlcSwapUnlockService: sl<HtlcSwapUnlockService>(),
            swapRepository: sl<HtlcSwapRepository>(),
            zenonAddressUtils: ZenonAddressUtils(),
          ),
        ),
      ],
      child: const _View(),
    );
  }
}

class _View extends StatelessWidget {
  const _View();

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 500),
      child: BlocListener<CompleteSwapBloc, CompleteSwapState>(
        listener: _onCompleteSwapStateChanged,
        child: BlocBuilder<P2pSwapBloc, P2pSwapBlocState>(
          builder: (BuildContext context, P2pSwapBlocState state) {
            return switch (state) {
              P2pSwapPopulated(:final HtlcSwap swap) => SyriusModalShell(
                title: swap.state.statusText(context),
                child: _buildContent(swap),
              ),
              P2pSwapFailure(:final SyriusException exception) =>
                SyriusModalShell(
                  title: context.l10n.error,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: SyriusErrorWidget(exception),
                  ),
                ),
              P2pSwapInitial() || P2pSwapLoading() => SyriusModalShell(
                title: context.l10n.swap,
                child: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: SyriusLoadingWidget(),
                ),
              ),
            };
          },
        ),
      ),
    );
  }

  Widget _buildContent(HtlcSwap swap) {
    return switch (swap.state) {
      P2pSwapState.pending => const _Pending(),
      P2pSwapState.active => ActiveSwapView(swap: swap),
      P2pSwapState.completed => CompletedSwapView(swap: swap),
      P2pSwapState.reclaimable => ReclaimableSwapView(swap: swap),
      P2pSwapState.unsuccessful => UnsuccessfulSwapView(swap: swap),
      P2pSwapState.error => SyriusErrorWidget(FailureException()),
    };
  }

  void _onCompleteSwapStateChanged(
    BuildContext context,
    CompleteSwapState state,
  ) {
    if (state case CompleteSwapDone(:final AccountBlockTemplate block)) {
      context.read<P2pSwapBloc>().add(const P2pSwapRequested());
      unawaited(
        NotificationUtils.showForegroundNotification(
          context,
          WalletNotification(
            title: context.l10n.swapCompleted,
            timestamp: DateTime.now().millisecondsSinceEpoch,
            details: context.l10n.hashValue(block.hash.toString()),
            type: NotificationType.paymentSent,
          ),
          toastMessage: context.l10n.swapCompletedFundsSoon,
        ),
      );
    } else if (state case CompleteSwapFailure(
      :final SyriusException exception,
    )) {
      unawaited(
        NotificationUtils.showForegroundError(
          context,
          exception,
          context.l10n.errorCompletingSwap,
        ),
      );
    }
  }
}

class _Pending extends StatelessWidget {
  const _Pending();

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            context.l10n.startingSwapPleaseWait,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, color: tokens.textPrimary),
          ),
          const SizedBox(height: 20),
          const SyriusLoadingWidget(),
        ],
      ),
    );
  }
}
