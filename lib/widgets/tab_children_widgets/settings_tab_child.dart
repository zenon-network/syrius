import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:ai_barcode_scanner/ai_barcode_scanner.dart' hide Address;
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:image/image.dart' as img;
import 'package:intl/intl.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:reown_walletkit/reown_walletkit.dart' hide Address, Wallet;
import 'package:screen_capturer/screen_capturer.dart';
import 'package:window_manager/window_manager.dart';
import 'package:zenon_syrius_wallet_flutter/embedded_node/embedded_node_storage.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/services/i_web3wallet_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/metadata.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';
import 'package:zxing2/qrcode.dart';

part 'settings/settings_about_pane.dart';
part 'settings/settings_addresses_pane.dart';
part 'settings/settings_apps_pane.dart';
part 'settings/settings_display_pane.dart';
part 'settings/settings_modals.dart';
part 'settings/settings_node_cards.dart';
part 'settings/settings_node_dialogs.dart';
part 'settings/settings_node_pane.dart';
part 'settings/settings_security_pane.dart';
part 'settings/settings_shared_widgets.dart';
part 'settings/settings_wallet_pane.dart';

/// Builds the live WalletConnect link pairing dialog directly for widget tests.
@visibleForTesting
Widget buildConnectWalletLinkDialogForTest({
  required WalletConnectPairBloc pairBloc,
}) => _ConnectWalletLinkDialog(pairBloc: pairBloc);

/// Redesigned split-pane Settings screen matching mockups Screens 30–37.
class SettingsTabChild extends StatelessWidget {
  /// Creates a [SettingsTabChild].
  const SettingsTabChild(
    this._onChangeAutoLockTime, {
    required this._onStepperNotificationSeeMorePressed,
    required this._onNodeChangedCallback,
    @visibleForTesting this.nodeManagementBloc,
    @visibleForTesting this.peersBloc,
    @visibleForTesting this.aboutBloc,
    @visibleForTesting this.settingsSecurityBloc,
    @visibleForTesting this.settingsBackupCubit,
    super.key,
  });

  final VoidCallback _onChangeAutoLockTime;
  final VoidCallback _onStepperNotificationSeeMorePressed;
  final VoidCallback _onNodeChangedCallback;

  /// Optional injected [NodeManagementBloc] for widget tests.
  @visibleForTesting
  final NodeManagementBloc? nodeManagementBloc;

  /// Optional injected [PeersBloc] for widget tests.
  @visibleForTesting
  final PeersBloc? peersBloc;

  /// Optional injected [AboutBloc] for widget tests.
  @visibleForTesting
  final AboutBloc? aboutBloc;

  /// Optional injected [SettingsSecurityBloc] for widget tests.
  @visibleForTesting
  final SettingsSecurityBloc? settingsSecurityBloc;

  /// Optional injected [SettingsBackupCubit] for widget tests.
  @visibleForTesting
  final SettingsBackupCubit? settingsBackupCubit;

  @override
  Widget build(BuildContext context) {
    final bool hasWeb3 = sl.isRegistered<IWeb3WalletService>();
    return MultiBlocProvider(
      providers: <SingleChildWidget>[
        BlocProvider<AccountChainStatsBloc>(
          create: (_) {
            final AccountChainStatsBloc bloc = AccountChainStatsBloc(
              zenon: zenon!,
              wsRestartedStream: zenon!.wsClient.restartedStream,
            );
            final String? selectedAddress = kSelectedAddress;
            if (selectedAddress != null) {
              bloc.add(
                FetchRequestData(address: Address.parse(selectedAddress)),
              );
            }
            return bloc;
          },
        ),
        BlocProvider<SettingsAddressesBloc>(
          create: (_) => SettingsAddressesBloc(),
        ),
        if (nodeManagementBloc != null)
          BlocProvider<NodeManagementBloc>.value(value: nodeManagementBloc!)
        else
          BlocProvider<NodeManagementBloc>(
            create: (_) => NodeManagementBloc(
              checkChainIdMismatch: true,
              resetHtlcBlockHeightOnChange: true,
            ),
          ),
        if (settingsSecurityBloc != null)
          BlocProvider<SettingsSecurityBloc>.value(value: settingsSecurityBloc!)
        else
          BlocProvider<SettingsSecurityBloc>(
            create: (_) => SettingsSecurityBloc(),
          ),
        BlocProvider<SettingsDisplayCubit>(
          create: (_) => SettingsDisplayCubit(),
        ),
        BlocProvider<SettingsWalletOptionsBloc>(
          create: (_) => SettingsWalletOptionsBloc(),
        ),
        if (settingsBackupCubit != null)
          BlocProvider<SettingsBackupCubit>.value(value: settingsBackupCubit!)
        else
          BlocProvider<SettingsBackupCubit>(
            create: (_) => SettingsBackupCubit(),
          ),
        if (peersBloc != null)
          BlocProvider<PeersBloc>.value(value: peersBloc!)
        else
          BlocProvider<PeersBloc>(
            create: (_) => PeersBloc(
              zenon: zenon!,
              wsRestartedStream: zenon!.wsClient.restartedStream,
            )..add(const PeersRequested()),
          ),
        if (aboutBloc != null)
          BlocProvider<AboutBloc>.value(value: aboutBloc!)
        else
          BlocProvider<AboutBloc>(
            create: (_) =>
                AboutBloc(zenon: zenon!)..add(const AboutRequested()),
          ),
        if (hasWeb3) ...<SingleChildWidget>[
          BlocProvider<WalletConnectSessionsBloc>(
            create: (_) => WalletConnectSessionsBloc(
              web3WalletService: sl<IWeb3WalletService>(),
            ),
          ),
          BlocProvider<WalletConnectPairingsBloc>(
            create: (_) => WalletConnectPairingsBloc(
              web3WalletService: sl<IWeb3WalletService>(),
            ),
          ),
          BlocProvider<WalletConnectPairBloc>(
            create: (_) => WalletConnectPairBloc(
              web3WalletService: sl<IWeb3WalletService>(),
            ),
          ),
        ],
      ],
      child: _SettingsWorkspaceView(
        onChangeAutoLockTime: _onChangeAutoLockTime,
        onStepperNotificationSeeMorePressed:
            _onStepperNotificationSeeMorePressed,
        onNodeChangedCallback: _onNodeChangedCallback,
        hasWeb3: hasWeb3,
        loadChainIdOnMount: nodeManagementBloc == null,
      ),
    );
  }
}

class _SettingsWorkspaceView extends StatefulWidget {
  const _SettingsWorkspaceView({
    required this.onChangeAutoLockTime,
    required this.onStepperNotificationSeeMorePressed,
    required this.onNodeChangedCallback,
    required this.hasWeb3,
    required this.loadChainIdOnMount,
  });

  final VoidCallback onChangeAutoLockTime;
  final VoidCallback onStepperNotificationSeeMorePressed;
  final VoidCallback onNodeChangedCallback;
  final bool hasWeb3;
  final bool loadChainIdOnMount;

  @override
  State<_SettingsWorkspaceView> createState() => _SettingsWorkspaceViewState();
}

class _SettingsWorkspaceViewState extends State<_SettingsWorkspaceView> {
  ShellNavigationController? _nav;
  SettingsSection _section = SettingsSection.addresses;
  final Set<SettingsSection> _visitedSections = <SettingsSection>{};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ShellNavigationController? nav =
        Provider.of<ShellNavigationController?>(context, listen: false);
    if (!identical(nav, _nav)) {
      _nav?.settingsSection.removeListener(_onNavSectionChanged);
      _nav = nav;
      if (_nav != null) {
        _section = _nav!.settingsSection.value;
        _nav!.settingsSection.addListener(_onNavSectionChanged);
      }
    }
    _visitedSections.add(_section);
  }

  void _onNavSectionChanged() {
    final SettingsSection next = _nav!.settingsSection.value;
    if (next != _section && mounted) {
      setState(() {
        _section = next;
        _visitedSections.add(next);
      });
    }
  }

  void _selectSection(SettingsSection section) {
    if (section != _section || !_visitedSections.contains(section)) {
      setState(() {
        _section = section;
        _visitedSections.add(section);
      });
    }
    _nav?.requestSettingsSection(section);
  }

  @override
  void dispose() {
    _nav?.settingsSection.removeListener(_onNavSectionChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SizedBox(
          width: 200,
          child: SyriusCard(
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _buildNavItem(
                  tokens,
                  section: SettingsSection.addresses,
                  icon: Icons.menu_book_outlined,
                  label: context.l10n.addresses,
                ),
                _buildNavItem(
                  tokens,
                  section: SettingsSection.node,
                  icon: Icons.language_rounded,
                  label: context.l10n.node,
                ),
                _buildNavItem(
                  tokens,
                  section: SettingsSection.security,
                  icon: Icons.shield_outlined,
                  label: context.l10n.security,
                ),
                _buildNavItem(
                  tokens,
                  section: SettingsSection.display,
                  icon: Icons.visibility_outlined,
                  label: context.l10n.display,
                ),
                _buildNavItem(
                  tokens,
                  section: SettingsSection.wallet,
                  icon: Icons.settings_outlined,
                  label: context.l10n.wallet,
                ),
                _buildNavItem(
                  tokens,
                  section: SettingsSection.apps,
                  icon: Icons.link_rounded,
                  label: context.l10n.apps,
                ),
                _buildNavItem(
                  tokens,
                  section: SettingsSection.about,
                  icon: Icons.info_outline_rounded,
                  label: context.l10n.about,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: IndexedStack(
            index: _section.index,
            children: <Widget>[
              if (_visitedSections.contains(SettingsSection.addresses))
                const _AddressesSettingsPane()
              else
                const SizedBox.shrink(),
              if (_visitedSections.contains(SettingsSection.node))
                SingleChildScrollView(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: _NodeSettingsPane(
                    onNodeChangedCallback: widget.onNodeChangedCallback,
                    loadChainIdOnMount: widget.loadChainIdOnMount,
                  ),
                )
              else
                const SizedBox.shrink(),
              if (_visitedSections.contains(SettingsSection.security))
                SingleChildScrollView(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: _SecuritySettingsPane(
                    onChangeAutoLockTime: widget.onChangeAutoLockTime,
                    onStepperNotificationSeeMorePressed:
                        widget.onStepperNotificationSeeMorePressed,
                  ),
                )
              else
                const SizedBox.shrink(),
              if (_visitedSections.contains(SettingsSection.display))
                const SingleChildScrollView(
                  padding: EdgeInsets.only(bottom: 16),
                  child: _DisplaySettingsPane(),
                )
              else
                const SizedBox.shrink(),
              if (_visitedSections.contains(SettingsSection.wallet))
                const SingleChildScrollView(
                  padding: EdgeInsets.only(bottom: 16),
                  child: _WalletSettingsPane(),
                )
              else
                const SizedBox.shrink(),
              if (_visitedSections.contains(SettingsSection.apps))
                SingleChildScrollView(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: _AppsSettingsPane(hasWeb3: widget.hasWeb3),
                )
              else
                const SizedBox.shrink(),
              if (_visitedSections.contains(SettingsSection.about))
                const _AboutSettingsPane()
              else
                const SizedBox.shrink(),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildNavItem(
    SyriusThemeTokens tokens, {
    required SettingsSection section,
    required IconData icon,
    required String label,
  }) {
    final bool selected = _section == section;
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: InkWell(
        onTap: () => _selectSection(section),
        borderRadius: BorderRadius.circular(6),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            color: selected ? tokens.surfaceElevated : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            children: <Widget>[
              Icon(
                icon,
                size: 16,
                color: selected ? tokens.znnGreen : tokens.textMuted,
              ),
              const SizedBox(width: 10),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
                  color: selected ? tokens.textPrimary : tokens.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
