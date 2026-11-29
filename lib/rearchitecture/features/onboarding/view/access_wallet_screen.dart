import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';

/// Welcome screen letting the user create, import, or connect a hardware
/// wallet (Screen 43 `#welcome`).
class AccessWalletScreen extends StatelessWidget {
  /// Creates an [AccessWalletScreen].
  const AccessWalletScreen({super.key});

  /// Named route for [AccessWalletScreen].
  static const String route = 'access-wallet-screen';

  @override
  Widget build(BuildContext context) {
    return const _View();
  }
}

class _View extends StatefulWidget {
  const _View();

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> with SingleTickerProviderStateMixin {
  late final AnimationController _staggerController;

  @override
  void initState() {
    super.initState();
    _staggerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    )..forward();
  }

  @override
  void dispose() {
    _staggerController.dispose();
    super.dispose();
  }

  Widget _buildStaggeredRow(int index, Widget child) {
    final double start = (index * 0.1).clamp(0.0, 0.5);
    final double end = (start + 0.55).clamp(0.0, 1.0);
    final Animation<double> fade = CurvedAnimation(
      parent: _staggerController,
      curve: Interval(start, end, curve: Curves.easeOutCubic),
    );
    final Animation<Offset> slide = Tween<Offset>(
      begin: const Offset(0, 0.08),
      end: Offset.zero,
    ).animate(fade);

    return FadeTransition(
      opacity: fade,
      child: SlideTransition(position: slide, child: child),
    );
  }

  void _openHardwareWallet() {
    NavigationUtils.push(context, const HardwareWalletDeviceChoiceScreen());
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool canPop = Navigator.of(context).canPop();

    return Scaffold(
      body: SyriusAmbientBackdrop(
        child: Stack(
          children: <Widget>[
            if (canPop)
              Positioned(
                top: 40,
                left: 16,
                child: SyriusGhostButton(
                  key: const Key('welcome_back_button'),
                  label: context.l10n.back,
                  icon: Icons.chevron_left,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
            Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(32),
                child: LayoutBuilder(
                  builder: (BuildContext context, BoxConstraints constraints) {
                    final double globeSize = constraints.maxWidth >= 960
                        ? 470
                        : 360;
                    return ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 940),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: <Widget>[
                          ClipRect(
                            child: SizedBox.square(
                              dimension: globeSize,
                              child: OverflowBox(
                                minWidth: 0,
                                minHeight: 0,
                                maxWidth: globeSize * (836 / 470),
                                maxHeight: globeSize,
                                child: SizedBox(
                                  width: globeSize * (836 / 470),
                                  height: globeSize,
                                  child: Lottie.asset(
                                    'assets/lottie/ic_anim_welcome.json',
                                    animate:
                                        !MediaQuery.disableAnimationsOf(
                                          context,
                                        ) &&
                                        WidgetsBinding.instance
                                            is WidgetsFlutterBinding,
                                    repeat: true,
                                    fit: BoxFit.contain,
                                    errorBuilder: (_, _, _) => Icon(
                                      Icons.public,
                                      size: 160,
                                      color: tokens.znnGreen.withValues(
                                        alpha: 0.4,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 36),
                          Expanded(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 400),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Text(
                                    context.l10n.welcome,
                                    style: TextStyle(
                                      fontSize: 28,
                                      fontWeight: FontWeight.w600,
                                      color: tokens.textPrimary,
                                      letterSpacing: -0.4,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    context.l10n.oneWalletEveryAddress,
                                    style: TextStyle(
                                      fontSize: 14,
                                      color: tokens.textSecondary,
                                    ),
                                  ),
                                  const SizedBox(height: 20),
                                  _buildStaggeredRow(
                                    0,
                                    _WelcomeOptionTile(
                                      title: context.l10n.createWallet,
                                      subtitle: context
                                          .l10n
                                          .newSeedOfTwelveOrTwentyFourWords,
                                      icon: Icons.add,
                                      highlight: true,
                                      onTap: () => NavigationUtils.push(
                                        context,
                                        const NewWalletSeedChoiceScreen(
                                          export: false,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  _buildStaggeredRow(
                                    1,
                                    _WelcomeOptionTile(
                                      title: context.l10n.importWallet,
                                      subtitle: context
                                          .l10n
                                          .seedOrWalletFileDroppedHere,
                                      icon: Icons.description_outlined,
                                      onTap: () => NavigationUtils.push(
                                        context,
                                        const ImportWalletSeedChoiceScreen(),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  _buildStaggeredRow(
                                    2,
                                    _WelcomeOptionTile(
                                      title: context.l10n.hardwareWallet,
                                      subtitle:
                                          context.l10n.ledgerWithZenonAppOpen,
                                      icon: Icons.usb_rounded,
                                      onTap: _openHardwareWallet,
                                    ),
                                  ),
                                  const SizedBox(height: 18),
                                  Text(
                                    context
                                        .l10n
                                        .nodeAndChainChangedLaterInSettings,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: tokens.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WelcomeOptionTile extends StatefulWidget {
  const _WelcomeOptionTile({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onTap,
    this.highlight = false,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onTap;
  final bool highlight;

  @override
  State<_WelcomeOptionTile> createState() => _WelcomeOptionTileState();
}

class _WelcomeOptionTileState extends State<_WelcomeOptionTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: widget.onTap,
          borderRadius: BorderRadius.circular(12),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: _hovered ? tokens.surfaceElevated : tokens.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _hovered ? tokens.borderStrong : tokens.border,
              ),
            ),
            child: Row(
              children: <Widget>[
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: widget.highlight ? tokens.primaryGradient : null,
                    color: widget.highlight ? null : tokens.surfaceElevated,
                    border: widget.highlight
                        ? null
                        : Border.all(color: tokens.border),
                  ),
                  child: Icon(
                    widget.icon,
                    size: 19,
                    color: widget.highlight
                        ? tokens.gradientButtonForeground
                        : tokens.textSecondary,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        widget.title,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: tokens.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        widget.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: tokens.textMuted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
