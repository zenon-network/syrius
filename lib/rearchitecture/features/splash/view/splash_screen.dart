import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';

/// Shared [Hero] tag linking [SplashScreen]'s full-window black stage to the
/// 118px black brand well at the head of [LockTabChild] (Screen 39 settle).
const String kSplashBrandHeroTag = 'syrius_splash_brand_well';

/// Animated startup screen matching mockups Screens 38–39 (`#launch` and
/// `#launch-settle`).
class SplashScreen extends StatelessWidget {
  /// Creates a [SplashScreen].
  const SplashScreen({
    this._resetWalletFlow = false,
    this._deleteCacheFlow = false,
    this._splashBloc,
    this._initApp,
    super.key,
  });

  /// Named route for [SplashScreen].
  static const String route = 'splash-screen';

  final bool _resetWalletFlow;
  final bool _deleteCacheFlow;
  final SplashBloc? _splashBloc;
  final Future<void> Function(BuildContext context)? _initApp;

  @override
  Widget build(BuildContext context) {
    final SplashFlow flow = _resetWalletFlow
        ? SplashFlow.resetWallet
        : _deleteCacheFlow
        ? SplashFlow.deleteCache
        : SplashFlow.normal;

    final Widget view = _View(
      flow: flow,
      initApp: _initApp ?? InitUtils.initApp,
    );

    final SplashBloc? injectedBloc = _splashBloc;
    if (injectedBloc != null) {
      return BlocProvider<SplashBloc>.value(value: injectedBloc, child: view);
    }

    return BlocProvider<SplashBloc>(create: (_) => SplashBloc(), child: view);
  }
}

class _View extends StatefulWidget {
  const _View({required this._flow, required this._initApp});

  final SplashFlow _flow;
  final Future<void> Function(BuildContext context) _initApp;

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> {
  final FocusNode _focusNode = FocusNode();
  bool _flowStarted = false;

  @override
  void initState() {
    super.initState();
    // Start initialization immediately on mount (zero artificial sleep) while
    // rendering the lightweight pure-Flutter vector splash animation.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      _startSplashFlow();
    });
  }

  void _skipIntro() {
    if (_flowStarted) {
      return;
    }
    _startSplashFlow();
  }

  void _startSplashFlow({bool force = false}) {
    if (_flowStarted && !force) {
      return;
    }
    _flowStarted = true;
    context.read<SplashBloc>().add(
      SplashStarted(
        flow: widget._flow,
        initApp: () async {
          if (mounted) {
            final PerfSpan? initAppSpan = PerfTrace.startAsyncSpan(
              'splash_init_app',
            );
            try {
              await widget._initApp(context);
            } finally {
              initAppSpan?.finish();
            }
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<SplashBloc, SplashState>(
      listener: _onSplashStateChanged,
      child: Focus(
        focusNode: _focusNode,
        autofocus: true,
        onKeyEvent: (FocusNode node, KeyEvent event) {
          if (event is KeyDownEvent) {
            _skipIntro();
          }
          return KeyEventResult.ignored;
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _skipIntro,
          child: ColoredBox(
            color: Colors.black,
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                const Positioned.fill(
                  child: Hero(
                    tag: kSplashBrandHeroTag,
                    child: Material(
                      color: Colors.black,
                      child: SyriusSplashAnimation(
                        brightness: Brightness.dark,
                        backgroundColor: Colors.black,
                      ),
                    ),
                  ),
                ),
                SafeArea(
                  child: Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      const Positioned(
                        top: 12,
                        left: 16,
                        child: IgnorePointer(
                          child: Text(
                            'S Y R I U S',
                            style: TextStyle(
                              fontSize: 11,
                              letterSpacing: 3.2,
                              color: Color(0xFF555555),
                              fontWeight: FontWeight.w500,
                              decoration: TextDecoration.none,
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        bottom: 26,
                        left: 24,
                        right: 24,
                        child: IgnorePointer(
                          child: Center(
                            child: Text(
                              context.l10n.clickOrPressAKeyToSkip,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 12,
                                letterSpacing: 0.48,
                                color: Color(0xFF5A5F5A),
                                fontWeight: FontWeight.w400,
                                decoration: TextDecoration.none,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _onSplashStateChanged(BuildContext context, SplashState state) {
    switch (state) {
      case SplashNavigateTo(:final SplashDestination destination):
        if (kPerfTraceEnabled) {
          PerfTrace.milestone(
            'splash_done',
            args: <String, Object?>{'destination': destination.name},
          );
          if (PerfTrace.maybeExitAfter('splash_done')) {
            return;
          }
        }
        _navigateTo(context, destination);
      case SplashFailure(:final Object error, :final bool failedWhileClearing):
        unawaited(
          _handleSplashFailure(error, failedWhileClearing: failedWhileClearing),
        );
      case SplashInitial():
      case SplashInProgress():
      case SplashCacheDeleted():
        break;
    }
  }

  Future<void> _handleSplashFailure(
    Object error, {
    required bool failedWhileClearing,
  }) async {
    if (failedWhileClearing &&
        (widget._flow == SplashFlow.resetWallet ||
            widget._flow == SplashFlow.deleteCache)) {
      final bool retry =
          await showDialogWithNoAndYesOptions(
            context: context,
            isBarrierDismissible: false,
            title: widget._flow == SplashFlow.resetWallet
                ? context.l10n.walletResetFailed
                : context.l10n.cacheDeletionFailed,
            content: Text(
              context.l10n.failedToClearLocalWalletData(error.toString()),
            ),
          ) ??
          false;
      if (!mounted) {
        return;
      }
      if (retry) {
        _startSplashFlow(force: true);
        return;
      }
    }

    if (!mounted) {
      return;
    }
    await Navigator.pushReplacementNamed(
      context,
      SyriusErrorWidget.route,
      arguments: CustomSyriusErrorWidgetArguments(error.toString()),
    );
  }

  void _navigateTo(BuildContext context, SplashDestination destination) {
    switch (destination) {
      case SplashDestination.accessWallet:
        Navigator.pushReplacementNamed(context, AccessWalletScreen.route);
      case SplashDestination.home:
        Navigator.of(
          context,
          rootNavigator: true,
        ).pushReplacementNamed(MainAppContainer.route);
      case SplashDestination.nodeManagement:
        Navigator.of(
          context,
          rootNavigator: true,
        ).pushReplacementNamed(NodeManagementScreen.route);
    }
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }
}
