import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/widgets/compact_onboarding_helpers.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_ledger_dart/znn_ledger_dart.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Onboarding screen for discovering and verifying a hardware wallet device
/// (Step 1 of 3).
class HardwareWalletDeviceChoiceScreen extends StatelessWidget {
  /// Creates a [HardwareWalletDeviceChoiceScreen].
  const HardwareWalletDeviceChoiceScreen({
    this._deviceBloc,
    this._showNotificationBanner = true,
    super.key,
  });

  final HardwareWalletDeviceBloc? _deviceBloc;
  final bool _showNotificationBanner;

  @override
  Widget build(BuildContext context) {
    final Widget view = _View(showNotificationBanner: _showNotificationBanner);
    final HardwareWalletDeviceBloc? injectedBloc = _deviceBloc;
    if (injectedBloc != null) {
      return BlocProvider<HardwareWalletDeviceBloc>.value(
        value: injectedBloc,
        child: view,
      );
    }

    return BlocProvider<HardwareWalletDeviceBloc>(
      create: (_) =>
          HardwareWalletDeviceBloc()
            ..add(const HardwareWalletDeviceInitialized()),
      child: view,
    );
  }
}

class _View extends StatelessWidget {
  const _View({required this._showNotificationBanner});

  final bool _showNotificationBanner;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool isCompact = isCompactOnboardingViewport(context);

    return Scaffold(
      body: SyriusAmbientBackdrop(
        child: SafeArea(
          child:
              BlocBuilder<HardwareWalletDeviceBloc, HardwareWalletDeviceState>(
                builder:
                    (BuildContext context, HardwareWalletDeviceState state) {
                      final WalletDefinition? selectedDevice =
                          state.selectedDevice;
                      final bool canContinue =
                          selectedDevice != null && !state.isConnecting;

                      return Center(
                        child: SingleChildScrollView(
                          padding: EdgeInsets.all(isCompact ? 16 : 24),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 620),
                            child: SyriusCard(
                              bordered: true,
                              borderRadius: 12,
                              padding: EdgeInsets.fromLTRB(
                                isCompact ? 18 : 28,
                                isCompact ? 20 : 24,
                                isCompact ? 18 : 28,
                                isCompact ? 20 : 26,
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: <Widget>[
                                  Row(
                                    children: <Widget>[
                                      SyriusGhostButton(
                                        label: context.l10n.back,
                                        icon: Icons.chevron_left,
                                        onPressed: () =>
                                            Navigator.of(context).pop(),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          context.l10n.chooseYourDevice,
                                          style: TextStyle(
                                            fontSize: 18,
                                            fontWeight: FontWeight.w600,
                                            color: tokens.textPrimary,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 16),
                                  SyriusHorizontalStepper(
                                    steps: <String>[
                                      context.l10n.device,
                                      context.l10n.password,
                                      context.l10n.ready,
                                    ],
                                    currentStep: 0,
                                  ),
                                  if (_showNotificationBanner) ...<Widget>[
                                    const SizedBox(height: 12),
                                    const NotificationWidget(),
                                  ],
                                  const SizedBox(height: 18),
                                  Wrap(
                                    spacing: 12,
                                    runSpacing: 10,
                                    alignment: WrapAlignment.spaceBetween,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: <Widget>[
                                      Text(
                                        context.l10n.connectAndUnlockYourDevice,
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          color: tokens.textSecondary,
                                        ),
                                      ),
                                      SyriusPillButton(
                                        label: context.l10n.scanDevices,
                                        icon: Icons.usb_rounded,
                                        isLoading: state.isScanning,
                                        onPressed: state.isScanning
                                            ? null
                                            : () => _onScanPressed(context),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 16),
                                  if (state.devices.isEmpty)
                                    _buildEmptyDevicesHint(context, tokens)
                                  else
                                    _buildDevicesList(context, tokens, state),
                                  const SizedBox(height: 22),
                                  Row(
                                    children: <Widget>[
                                      SyriusPillButton(
                                        label: context.l10n.goBack,
                                        onPressed: () =>
                                            Navigator.of(context).pop(),
                                      ),
                                      const Spacer(),
                                      SyriusGradientButton(
                                        key: const Key(
                                          'hardware_device_continue_button',
                                        ),
                                        label: context.l10n.continueText,
                                        isLoading: state.isConnecting,
                                        onPressed: canContinue
                                            ? () {
                                                NavigationUtils.push(
                                                  context,
                                                  HardwareWalletPasswordScreen(
                                                    selectedDevice,
                                                  ),
                                                );
                                              }
                                            : null,
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
              ),
        ),
      ),
    );
  }

  Widget _buildEmptyDevicesHint(
    BuildContext context,
    SyriusThemeTokens tokens,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
      decoration: BoxDecoration(
        color: tokens.surfaceSubtle,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: tokens.border),
      ),
      child: Column(
        children: <Widget>[
          Icon(Icons.usb_rounded, size: 26, color: tokens.textMuted),
          const SizedBox(height: 8),
          Text(
            context.l10n.ledgerWithZenonAppOpen,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
              color: tokens.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            context.l10n.connectDeviceOverUsbAndScan,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: tokens.textMuted),
          ),
        ],
      ),
    );
  }

  Widget _buildDevicesList(
    BuildContext context,
    SyriusThemeTokens tokens,
    HardwareWalletDeviceState state,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (int i = 0; i < state.devices.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(height: 8),
          _buildDeviceTile(
            context,
            tokens,
            device: state.devices[i],
            selected:
                state.selectedDevice?.walletId == state.devices[i].walletId,
            isConnecting: state.isConnecting,
            statusMessage: state.deviceMessages[state.devices[i].walletId],
          ),
        ],
      ],
    );
  }

  Widget _buildDeviceTile(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required WalletDefinition device,
    required bool selected,
    required bool isConnecting,
    required String? statusMessage,
  }) {
    final bool isResolvedAddress =
        statusMessage != null && statusMessage.startsWith('z1');

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: isConnecting ? null : () => _onDeviceSelected(context, device),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: selected ? tokens.surfaceElevated : tokens.surfaceSubtle,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? tokens.znnGreen : tokens.border,
            ),
          ),
          child: Row(
            children: <Widget>[
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected ? tokens.successSurface : tokens.surface,
                  border: Border.all(
                    color: selected ? tokens.znnGreen : tokens.border,
                  ),
                ),
                child: Icon(
                  selected ? Icons.check_rounded : Icons.usb_rounded,
                  size: 17,
                  color: selected
                      ? tokens.successForeground
                      : tokens.textSecondary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      _getWalletName(context, device),
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: tokens.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      statusMessage ?? context.l10n.selectToConnectDevice,
                      style: isResolvedAddress
                          ? tokens.monoStyle(
                              fontSize: 12,
                              color: tokens.znnGreen,
                            )
                          : TextStyle(
                              fontSize: 12.5,
                              color: statusMessage == null
                                  ? tokens.textMuted
                                  : tokens.error,
                            ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _onScanPressed(BuildContext context) {
    context.read<HardwareWalletDeviceBloc>().add(
      const HardwareWalletDevicesScanRequested(),
    );
  }

  void _onDeviceSelected(BuildContext context, WalletDefinition device) {
    context.read<HardwareWalletDeviceBloc>().add(
      HardwareWalletDeviceSelected(
        device: device,
        confirmAddressTitle: context.l10n.resolvingAddressConfirmOnDevice,
        confirmAddressDetails: context.l10n.confirmAddressAccountIndex(0),
        notConnectedMessage: context.l10n.deviceNotConnectedTryAgain,
        errorMessageBuilder: context.l10n.errorWithMessage,
        duplicateWalletMessageBuilder: context.l10n.walletAlreadyOnThisComputer,
      ),
    );
  }

  String _getWalletName(
    BuildContext context,
    WalletDefinition walletDefinition,
  ) {
    if (walletDefinition is LedgerWalletDefinition) {
      return context.l10n.ledgerWithName(walletDefinition.walletName);
    }
    return walletDefinition.walletName;
  }
}
