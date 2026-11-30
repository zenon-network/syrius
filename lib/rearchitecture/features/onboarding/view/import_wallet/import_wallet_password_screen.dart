import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/widgets/onboarding_password_view.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';

/// Password creation screen for importing a wallet from a seed or keyfile
/// (Step 2 of 3).
class ImportWalletPasswordScreen extends StatelessWidget {
  /// Creates an [ImportWalletPasswordScreen].
  const ImportWalletPasswordScreen(
    this._seed, {
    this._progressBarNumLevels = 4,
    this._backupStatusWriter,
    this._keyStoreFileBloc,
    this._keyStoreFileBlocFactory,
    this._nodeManagementBuilder,
    this._autoNodeConnector,
    this._homeBuilder,
    this._capabilities,
    super.key,
  });

  final String _seed;
  final int _progressBarNumLevels;
  final OnboardingBackupStatusWriter? _backupStatusWriter;
  final KeyStoreFileBloc? _keyStoreFileBloc;
  final KeyStoreFileBloc Function(
    Future<void> Function(KeyStoreWalletFile walletFile)? onWalletCreated,
  )?
  _keyStoreFileBlocFactory;
  final Widget Function(VoidCallback onConfirmed)? _nodeManagementBuilder;
  final MobileAutoNodeConnector? _autoNodeConnector;
  final WidgetBuilder? _homeBuilder;
  final PlatformCapabilities? _capabilities;

  @override
  Widget build(BuildContext context) {
    final List<String> steps = <String>[
      context.l10n.seedOrFile,
      context.l10n.password,
      context.l10n.ready,
    ];
    return OnboardingPasswordView(
      currentLevel: 2,
      numLevels: _progressBarNumLevels,
      steps: steps,
      currentStep: 1,
      showWalletNameField: true,
      onConfirmed: (_) {},
      onConfirmedWithName: (String password, String? walletName) {
        NavigationUtils.push(
          context,
          CreateKeyStoreScreen(
            _seed,
            password,
            walletName: walletName,
            progressBarNumLevels: _progressBarNumLevels,
            steps: steps,
            keyStoreFileBloc: _keyStoreFileBloc,
            keyStoreFileBlocFactory: _keyStoreFileBlocFactory,
            nodeManagementBuilder: _nodeManagementBuilder,
            onWalletCreated: _markImportedWalletBackedUp,
            markBackedUp: true,
            autoNodeConnector: _autoNodeConnector,
            homeBuilder: _homeBuilder,
            capabilities: _capabilities,
          ),
        );
      },
    );
  }

  Future<void> _markImportedWalletBackedUp(
    KeyStoreWalletFile walletFile,
  ) async {
    final String? walletPath = resolveWalletFilePath(walletFile);
    if (walletPath == null) {
      return;
    }
    final OnboardingBackupStatusWriter writer =
        _backupStatusWriter ?? const SharedPrefsOnboardingBackupStatusWriter();
    await writer.markBackedUp(walletPath: walletPath);
  }
}
