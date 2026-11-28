import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/chains/chains.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/views/mobile_node_management_screen.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/views/mobile_wallet_connect_screen.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Mobile adaptation of the Syrius Settings screen (Screens 30–38) grouping
/// Connections, Security, Wallet & Display, and About into crisp hairline
/// [SyriusCard] panels while omitting desktop-only items.
class MobileSettingsTab extends StatefulWidget {
  /// Creates a [MobileSettingsTab].
  const MobileSettingsTab({
    required this.network,
    required this.onChangeAutoLockTime,
    this.mobileAuthService,
    this.mobilePrivacyScreenService,
    super.key,
  });

  /// Active network context shown in Node & About rows.
  final WalletNetwork network;

  /// Invoked after the auto-lock interval is updated.
  final Future<void> Function() onChangeAutoLockTime;

  /// Optional auth service override for testing.
  final MobileAuthService? mobileAuthService;

  /// Optional privacy screen service override for testing.
  final MobilePrivacyScreenService? mobilePrivacyScreenService;

  @override
  State<MobileSettingsTab> createState() => _MobileSettingsTabState();
}

class _MobileSettingsTabState extends State<MobileSettingsTab> {
  late final MobileAuthService _authService =
      widget.mobileAuthService ?? resolveMobileAuthService();
  late final MobilePrivacyScreenService _privacyService =
      widget.mobilePrivacyScreenService ?? resolveMobilePrivacyScreenService();

  bool _biometricAvailable = false;
  bool _biometricEnabled = false;
  bool _biometricBusy = false;
  bool _privacyEnabled = kMobilePrivacyScreenDefaultValue;
  bool _autoReceiveEnabled = kAutoReceiveDefaultValue;
  int _autoLockMinutes = kMobileAutoLockWalletDefaultIntervalMinutes;

  static const List<int> _kAutoLockOptions = <int>[1, 2, 5, 15, 30];

  @override
  void initState() {
    super.initState();
    _privacyEnabled = _privacyService.isEnabled;
    _autoLockMinutes =
        kAutoLockWalletMinutes ?? kMobileAutoLockWalletDefaultIntervalMinutes;
    _autoReceiveEnabled =
        sharedPrefsService?.get(
              kAutoReceiveKey,
              defaultValue: kAutoReceiveDefaultValue,
            )
            as bool? ??
        kAutoReceiveDefaultValue;
    unawaited(_loadBiometricState());
  }

  Future<void> _loadBiometricState() async {
    final bool available = await _authService.isBiometricAvailable();
    final bool enabled =
        available && await _authService.isBiometricUnlockEnabled();
    if (!mounted) {
      return;
    }
    setState(() {
      _biometricAvailable = available;
      _biometricEnabled = enabled;
    });
  }

  Future<void> _toggleBiometrics(bool nextValue) async {
    if (_biometricBusy) {
      return;
    }
    if (!nextValue) {
      setState(() => _biometricBusy = true);
      try {
        await _authService.disableBiometricUnlock();
        if (mounted) {
          setState(() => _biometricEnabled = false);
        }
      } finally {
        if (mounted) {
          setState(() => _biometricBusy = false);
        }
      }
      return;
    }

    final String? password = await _promptForWalletPassword(context);
    if (!mounted || password == null || password.isEmpty) {
      return;
    }

    setState(() => _biometricBusy = true);
    try {
      final String? walletPath = kWalletPath;
      if (walletPath != null && walletPath.isNotEmpty) {
        final WalletFile verified = await WalletUtils.decryptWalletFile(
          walletPath,
          password,
        );
        await verified.close();
      }
      if (!mounted) {
        return;
      }
      final bool enabled = await _authService.enableBiometricUnlock(
        password: password,
        localizedReason: context.l10n.unlockYourSyriusWallet,
      );
      if (mounted) {
        setState(() => _biometricEnabled = enabled);
      }
    } on Object catch (error) {
      if (mounted) {
        unawaited(
          NotificationUtils.sendNotificationError(
            error,
            context.l10n.biometricAuthenticationFailed,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _biometricBusy = false);
      }
    }
  }

  Future<String?> _promptForWalletPassword(BuildContext context) async {
    final TextEditingController controller = TextEditingController();
    final SyriusThemeTokens tokens = context.syriusTheme;
    try {
      return await showDialog<String>(
        context: context,
        builder: (BuildContext dialogContext) {
          return AlertDialog(
            backgroundColor: tokens.surface,
            title: Text(
              context.l10n.biometricUnlock,
              style: TextStyle(color: tokens.textPrimary, fontSize: 16),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  context.l10n.enterPasswordToEnableBiometrics,
                  style: TextStyle(fontSize: 12.5, color: tokens.textSecondary),
                ),
                const SizedBox(height: 12),
                PasswordInputField(
                  controller: controller,
                  hintText: context.l10n.password,
                  onSubmitted: (_) =>
                      Navigator.of(dialogContext).pop(controller.text),
                ),
              ],
            ),
            actions: <Widget>[
              SyriusGhostButton(
                label: context.l10n.cancel,
                onPressed: () => Navigator.of(dialogContext).pop(),
              ),
              SyriusGradientButton(
                label: context.l10n.confirm,
                height: 36,
                onPressed: () =>
                    Navigator.of(dialogContext).pop(controller.text),
              ),
            ],
          );
        },
      );
    } finally {
      controller.dispose();
    }
  }

  Future<void> _togglePrivacyScreen(bool enabled) async {
    setState(() => _privacyEnabled = enabled);
    await _privacyService.setEnabled(enabled: enabled);
  }

  Future<void> _updateAutoLockMinutes(int minutes) async {
    setState(() => _autoLockMinutes = minutes);
    kAutoLockWalletMinutes = minutes;
    await sharedPrefsService?.put(kAutoLockWalletMinutesKey, minutes);
    await widget.onChangeAutoLockTime();
  }

  Future<void> _toggleAutoReceive(bool enabled) async {
    setState(() => _autoReceiveEnabled = enabled);
    await sharedPrefsService?.put(kAutoReceiveKey, enabled);
    if (sl.isRegistered<AutoReceiveTxWorker>()) {
      if (enabled) {
        unawaited(sl<AutoReceiveTxWorker>().autoReceive());
      } else {
        sl<AutoReceiveTxWorker>().clearPool();
      }
    }
  }

  Future<void> _openExportSeedVault(BuildContext context) async {
    final WalletFile? walletFile = kWalletFile;
    if (walletFile == null || walletFile.isHardwareWallet) {
      return;
    }
    try {
      final String? mnemonic = await walletFile.access<String?>((
        Wallet wallet,
      ) async {
        if (wallet is KeyStore) {
          return wallet.mnemonic;
        }
        return null;
      });
      if (!context.mounted || mnemonic == null || mnemonic.isEmpty) {
        return;
      }
      NavigationUtils.push(
        context,
        ExportWalletInfoScreen(mnemonic, backupWalletFlow: true),
      );
    } on Object catch (error) {
      if (context.mounted) {
        unawaited(
          NotificationUtils.sendNotificationError(
            error,
            context.l10n.errorAccessingWalletForBackup,
          ),
        );
      }
    }
  }

  Future<void> _openAddressesSheet(BuildContext context) async {
    final SyriusThemeTokens tokens = context.syriusTheme;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: tokens.surface,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
        side: BorderSide(color: tokens.border),
      ),
      builder: (_) => BlocProvider<SettingsAddressesBloc>(
        create: (_) => SettingsAddressesBloc(),
        child: const _MobileAddressesSheet(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final AppUiPreferencesNotifier uiPrefs = context
        .watch<AppUiPreferencesNotifier>();
    final AppThemeNotifier themeNotifier = context.watch<AppThemeNotifier>();
    final ThemeMode currentTheme =
        themeNotifier.currentThemeMode ?? kDefaultThemeMode;

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
      children: <Widget>[
        _buildSectionTitle(tokens, context.l10n.network),
        const SizedBox(height: 6),
        _buildCardGroup(<Widget>[
          _buildNavTile(
            tokens,
            key: const Key('mobile_settings_wallet_connect_tile'),
            icon: Icons.link_rounded,
            title: context.l10n.walletConnect,
            subtitle: context.l10n.apps,
            onTap: () => NavigationUtils.push(
              context,
              const MobileWalletConnectScreen(),
            ),
          ),
          const SyriusDivider(),
          _buildNavTile(
            tokens,
            key: const Key('mobile_settings_node_tile'),
            icon: Icons.language_rounded,
            title: context.l10n.nodeManagement,
            subtitle: widget.network.rpcUrl.isNotEmpty
                ? widget.network.rpcUrl
                : widget.network.name,
            onTap: () => NavigationUtils.push(
              context,
              const MobileNodeManagementScreen(),
            ),
          ),
        ]),
        const SizedBox(height: 16),
        _buildSectionTitle(tokens, context.l10n.security),
        const SizedBox(height: 6),
        _buildCardGroup(<Widget>[
          if (_biometricAvailable) ...<Widget>[
            SwitchListTile(
              key: const Key('mobile_settings_biometric_switch'),
              value: _biometricEnabled,
              activeThumbColor: tokens.znnGreen,
              title: Text(
                context.l10n.biometricUnlock,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  color: tokens.textPrimary,
                ),
              ),
              subtitle: Text(
                context.l10n.biometricUnlockDescription,
                style: TextStyle(fontSize: 11.5, color: tokens.textMuted),
              ),
              onChanged: _biometricBusy
                  ? null
                  : (bool val) => unawaited(_toggleBiometrics(val)),
            ),
            const SyriusDivider(),
          ],
          SwitchListTile(
            key: const Key('mobile_settings_privacy_switch'),
            value: _privacyEnabled,
            activeThumbColor: tokens.znnGreen,
            title: Text(
              context.l10n.privacyScreen,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
                color: tokens.textPrimary,
              ),
            ),
            subtitle: Text(
              context.l10n.privacyScreenDescription,
              style: TextStyle(fontSize: 11.5, color: tokens.textMuted),
            ),
            onChanged: (bool val) => unawaited(_togglePrivacyScreen(val)),
          ),
          const SyriusDivider(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  context.l10n.autoLockWallet,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SyriusSegmentedControl<int>(
                    compact: true,
                    selected: _kAutoLockOptions.contains(_autoLockMinutes)
                        ? _autoLockMinutes
                        : _kAutoLockOptions[1],
                    onChanged: (int minutes) =>
                        unawaited(_updateAutoLockMinutes(minutes)),
                    options: _kAutoLockOptions
                        .map(
                          (int m) => SyriusSegmentOption<int>(
                            value: m,
                            label: context.l10n.minutesCount(m),
                          ),
                        )
                        .toList(growable: false),
                  ),
                ),
              ],
            ),
          ),
          const SyriusDivider(),
          _buildNavTile(
            tokens,
            icon: Icons.password_rounded,
            title: context.l10n.changePassword,
            onTap: () => NavigationUtils.push(
              context,
              ChangeWalletPasswordScreen(
                onStepperNotificationSeeMorePressed: () {},
              ),
            ),
          ),
          const SyriusDivider(),
          _buildNavTile(
            tokens,
            icon: Icons.key_rounded,
            title: context.l10n.dumpMnemonic,
            onTap: () =>
                NavigationUtils.push(context, const DumpMnemonicScreen()),
          ),
          const SyriusDivider(),
          _buildNavTile(
            tokens,
            icon: Icons.upload_file_rounded,
            title: context.l10n.exportSeedVault,
            onTap: () => unawaited(_openExportSeedVault(context)),
          ),
          const SyriusDivider(),
          _buildNavTile(
            tokens,
            icon: Icons.delete_forever_outlined,
            title: context.l10n.resetWallet,
            destructive: true,
            onTap: () =>
                NavigationUtils.push(context, const ResetWalletScreen()),
          ),
        ]),
        const SizedBox(height: 16),
        _buildSectionTitle(tokens, context.l10n.wallet),
        const SizedBox(height: 6),
        _buildCardGroup(<Widget>[
          _buildNavTile(
            tokens,
            icon: Icons.bookmark_border_rounded,
            title: context.l10n.addresses,
            subtitle: '${kDefaultAddressList.length}',
            onTap: () => unawaited(_openAddressesSheet(context)),
          ),
          const SyriusDivider(),
          SwitchListTile(
            value: _autoReceiveEnabled,
            activeThumbColor: tokens.znnGreen,
            title: Text(
              context.l10n.autoReceiver,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
                color: tokens.textPrimary,
              ),
            ),
            subtitle: Text(
              context.l10n.automaticallyReceiveTransactions,
              style: TextStyle(fontSize: 11.5, color: tokens.textMuted),
            ),
            onChanged: (bool val) => unawaited(_toggleAutoReceive(val)),
          ),
          const SyriusDivider(),
          SwitchListTile(
            value: uiPrefs.hideBalances,
            activeThumbColor: tokens.znnGreen,
            title: Text(
              context.l10n.hideBalances,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
                color: tokens.textPrimary,
              ),
            ),
            onChanged: (bool val) => uiPrefs.hideBalances = val,
          ),
          const SyriusDivider(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  context.l10n.theme,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SyriusSegmentedControl<ThemeMode>(
                    compact: true,
                    selected: currentTheme,
                    onChanged: (ThemeMode mode) {
                      themeNotifier.changeThemeMode(mode);
                      unawaited(
                        sharedPrefsService?.put(kThemeModeKey, mode.name),
                      );
                    },
                    options: <SyriusSegmentOption<ThemeMode>>[
                      SyriusSegmentOption<ThemeMode>(
                        value: ThemeMode.system,
                        label: context.l10n.system,
                      ),
                      SyriusSegmentOption<ThemeMode>(
                        value: ThemeMode.dark,
                        label: context.l10n.dark,
                      ),
                      SyriusSegmentOption<ThemeMode>(
                        value: ThemeMode.light,
                        label: context.l10n.light,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ]),
        const SizedBox(height: 16),
        _buildSectionTitle(tokens, context.l10n.about),
        const SizedBox(height: 6),
        SyriusCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                widget.network.name,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: tokens.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                widget.network.chainId,
                style: tokens.monoStyle(fontSize: 12, color: tokens.textMuted),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCardGroup(List<Widget> children) {
    return SyriusCard(
      child: Material(
        type: MaterialType.transparency,
        child: Column(children: children),
      ),
    );
  }

  Widget _buildSectionTitle(SyriusThemeTokens tokens, String title) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Text(title.toUpperCase(), style: tokens.microLabelStyle()),
    );
  }

  Widget _buildNavTile(
    SyriusThemeTokens tokens, {
    required IconData icon,
    required String title,
    required VoidCallback onTap,
    Key? key,
    String? subtitle,
    bool destructive = false,
  }) {
    final Color fg = destructive ? tokens.error : tokens.textPrimary;
    return ListTile(
      key: key,
      leading: Icon(
        icon,
        size: 20,
        color: destructive ? tokens.error : tokens.textSecondary,
      ),
      title: Text(
        title,
        style: TextStyle(
          fontSize: 13.5,
          fontWeight: FontWeight.w500,
          color: fg,
        ),
      ),
      subtitle: subtitle != null
          ? Text(
              subtitle,
              overflow: TextOverflow.ellipsis,
              style: tokens.monoStyle(fontSize: 11.5, color: tokens.textMuted),
            )
          : null,
      trailing: Icon(
        Icons.chevron_right_rounded,
        size: 18,
        color: tokens.textMuted,
      ),
      onTap: onTap,
    );
  }
}

class _MobileAddressesSheet extends StatelessWidget {
  const _MobileAddressesSheet();

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;

    return SafeArea(
      child: BlocBuilder<SettingsAddressesBloc, SettingsAddressesState>(
        builder: (BuildContext context, SettingsAddressesState state) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: tokens.borderStrong,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: <Widget>[
                    Text(
                      context.l10n.yourAddresses,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: tokens.textPrimary,
                      ),
                    ),
                    const Spacer(),
                    SyriusPillButton(
                      label: context.l10n.addAddress,
                      icon: Icons.add_rounded,
                      compact: true,
                      isLoading:
                          state.status == SettingsAddressesStatus.loading,
                      onPressed: state.status == SettingsAddressesStatus.loading
                          ? null
                          : () {
                              context.read<SettingsAddressesBloc>().add(
                                const SettingsAddressesGenerateRequested(
                                  count: 1,
                                ),
                              );
                            },
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const SyriusDivider(),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: state.addresses.length,
                    separatorBuilder: (_, _) => const SyriusDivider(),
                    itemBuilder: (_, int index) {
                      final String addr = state.addresses[index];
                      final bool selected = addr == state.selectedAddress;
                      return ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 4,
                        ),
                        leading: Icon(
                          selected
                              ? Icons.check_circle_rounded
                              : Icons.radio_button_unchecked_rounded,
                          size: 18,
                          color: selected ? tokens.znnGreen : tokens.textMuted,
                        ),
                        title: Text(
                          state.addressLabels[addr] ??
                              context.l10n.addressNumber(index + 1),
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                            color: tokens.textPrimary,
                          ),
                        ),
                        subtitle: Text(
                          addr,
                          overflow: TextOverflow.ellipsis,
                          style: tokens.monoStyle(
                            fontSize: 11.5,
                            color: tokens.textMuted,
                          ),
                        ),
                        onTap: () {
                          context.read<SettingsAddressesBloc>().add(
                            SettingsAddressesDefaultChanged(address: addr),
                          );
                          context
                              .read<SelectedAddressNotifier>()
                              .changeSelectedAddress(addr);
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
