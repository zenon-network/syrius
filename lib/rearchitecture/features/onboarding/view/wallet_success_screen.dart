import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/onboarding/widgets/compact_onboarding_helpers.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';

/// Final onboarding screen matching mockup Screen 46 (`#wallet-ready`).
class WalletSuccessScreen extends StatelessWidget {
  /// Creates a [WalletSuccessScreen].
  const WalletSuccessScreen({
    this._progressBarNumLevels = 5,
    this._steps,
    super.key,
  });

  final int _progressBarNumLevels;
  final List<String>? _steps;

  @override
  Widget build(BuildContext context) {
    return _View(progressBarNumLevels: _progressBarNumLevels, steps: _steps);
  }
}

class _View extends StatelessWidget {
  const _View({required this._progressBarNumLevels, this._steps});

  final int _progressBarNumLevels;
  final List<String>? _steps;

  List<String> _resolvedSteps(BuildContext context) {
    final List<String>? explicit = _steps;
    if (explicit != null && explicit.isNotEmpty) {
      return explicit;
    }
    if (_progressBarNumLevels <= 4) {
      return <String>[
        context.l10n.seedOrFile,
        context.l10n.password,
        context.l10n.ready,
      ];
    }
    return <String>[
      context.l10n.seed,
      context.l10n.confirm,
      context.l10n.password,
      context.l10n.ready,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool isCompact = isCompactOnboardingViewport(context);
    final String? firstAddress = kSelectedAddress;
    final List<String> steps = _resolvedSteps(context);

    return Scaffold(
      body: SyriusAmbientBackdrop(
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            Positioned.fill(
              child: IgnorePointer(
                child: Lottie.asset(
                  'assets/lottie/ic_anim_map.lottie',
                  decoder: syriusDotLottieDecoder,
                  backgroundLoading: true,
                  animate:
                      !MediaQuery.disableAnimationsOf(context) &&
                      WidgetsBinding.instance is WidgetsFlutterBinding,
                  fit: BoxFit.cover,
                  repeat: true,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
            ),
            SafeArea(
              child: Center(
                child: SingleChildScrollView(
                  padding: isCompact
                      ? const EdgeInsets.fromLTRB(16, 44, 16, 24)
                      : const EdgeInsets.all(24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 540),
                    child: SyriusGlassCard(
                      padding: EdgeInsets.fromLTRB(
                        isCompact ? 20 : 32,
                        isCompact ? 20 : 26,
                        isCompact ? 20 : 32,
                        isCompact ? 20 : 24,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          SyriusHorizontalStepper(
                            steps: steps,
                            currentStep: steps.length,
                          ),
                          const SizedBox(height: 22),
                          Text(
                            context.l10n.yourWalletIsReady,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w600,
                              color: tokens.textPrimary,
                            ),
                          ),
                          if (firstAddress != null &&
                              firstAddress.isNotEmpty) ...<Widget>[
                            const SizedBox(height: 16),
                            Text(
                              context.l10n.addressNumber(1).toUpperCase(),
                              textAlign: TextAlign.center,
                              style: tokens.microLabelStyle(),
                            ),
                            const SizedBox(height: 4),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: <Widget>[
                                Flexible(
                                  child: Text(
                                    firstAddress,
                                    overflow: TextOverflow.ellipsis,
                                    style: tokens.monoStyle(
                                      fontSize: 13.5,
                                      color: tokens.textPrimary,
                                    ),
                                  ),
                                ),
                                CopyToClipboardButton(firstAddress),
                              ],
                            ),
                          ],
                          const SizedBox(height: 20),
                          SyriusGradientButton(
                            key: const Key('wallet_ready_open_button'),
                            label: context.l10n.openWallet,
                            height: 46,
                            fontSize: 16,
                            expanded: true,
                            onPressed: () {
                              Navigator.of(
                                context,
                                rootNavigator: true,
                              ).pushAndRemoveUntil<void>(
                                MaterialPageRoute<void>(
                                  settings: const RouteSettings(
                                    name: MainAppContainer.route,
                                  ),
                                  builder: (_) => const MainAppContainer(
                                    redirectedFromWalletSuccess: true,
                                  ),
                                ),
                                (Route<dynamic> route) => false,
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
