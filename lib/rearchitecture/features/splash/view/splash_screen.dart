import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:lottie/lottie.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';

/// Shared [Hero] tag linking [SplashScreen]'s full-window black stage to the
/// 118px black brand well at the head of [LockTabChild] (Screen 39 settle).
const String kSplashBrandHeroTag = 'syrius_splash_brand_well';

/// Asset path for the optimized Syrius splash dotLottie animation shared
/// between [SplashScreen] and [LockTabChild] via `Lottie.cache`.
const String kSplashLottieAssetPath = 'assets/lottie/ic_anim_splash.lottie';

/// Animated startup screen matching mockups Screens 38–39 (`#launch` and
/// `#launch-settle`).
class SplashScreen extends StatelessWidget {
  /// Creates a [SplashScreen].
  const SplashScreen({
    this._resetWalletFlow = false,
    this._deleteCacheFlow = false,
    this._splashBloc,
    this._compositionFuture,
    this._initApp,
    super.key,
  });

  /// Named route for [SplashScreen].
  static const String route = 'splash-screen';

  final bool _resetWalletFlow;
  final bool _deleteCacheFlow;
  final SplashBloc? _splashBloc;
  final Future<LottieComposition>? _compositionFuture;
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
      compositionFuture: _compositionFuture,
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
  const _View({
    required this._flow,
    required this._initApp,
    this._compositionFuture,
  });

  final SplashFlow _flow;
  final Future<void> Function(BuildContext context) _initApp;
  final Future<LottieComposition>? _compositionFuture;

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> {
  late final Future<LottieComposition> _composition;
  final FocusNode _focusNode = FocusNode();
  Timer? _introTimer;
  PerfSpan? _introWaitSpan;
  bool _introCompleted = false;
  bool _flowStarted = false;
  bool _hasNavigated = false;
  SplashDestination? _pendingDestination;

  bool get _skipIntroForMaintenanceFlow =>
      widget._flow == SplashFlow.resetWallet ||
      widget._flow == SplashFlow.deleteCache;

  @override
  void initState() {
    super.initState();
    _composition = _loadSplashComposition();

    // Start app initialization immediately on mount in parallel with loading
    // and playing the splash Lottie so navigating at intro completion (or
    // user skip) incurs zero post-intro wait.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      _startSplashFlow();
    });

    if (_skipIntroForMaintenanceFlow) {
      // Do not delay wallet reset / auto-erase or cache deletion behind the
      // splash intro animation timer.
      _introCompleted = true;
    } else {
      unawaited(_scheduleIntroCompletion());
    }
  }

  Future<LottieComposition> _loadSplashComposition() async {
    final PerfSpan? loadSpan = PerfTrace.startAsyncSpan('splash_lottie_load');
    try {
      return await (widget._compositionFuture ??
          syriusAssetLottie(kSplashLottieAssetPath).load());
    } finally {
      loadSpan?.finish();
    }
  }

  Future<void> _scheduleIntroCompletion() async {
    try {
      final LottieComposition composition = await _composition;
      if (!mounted || _introCompleted) {
        return;
      }
      _introWaitSpan = PerfTrace.startAsyncSpan('splash_intro_wait');
      _introTimer = Timer(composition.duration, _onIntroCompleted);
    } on Object catch (_) {
      if (!mounted || _introCompleted) {
        return;
      }
      _onIntroCompleted();
    }
  }

  void _finishIntroWaitSpan() {
    final PerfSpan? span = _introWaitSpan;
    _introWaitSpan = null;
    span?.finish();
  }

  void _onIntroCompleted() {
    if (_introCompleted) {
      return;
    }
    _introTimer?.cancel();
    _introTimer = null;
    _finishIntroWaitSpan();
    _introCompleted = true;
    final SplashDestination? pending = _pendingDestination;
    if (pending != null && mounted) {
      _pendingDestination = null;
      _completeNavigation(pending);
    }
  }

  void _skipIntro() {
    _onIntroCompleted();
    if (!_flowStarted && mounted) {
      _startSplashFlow();
    }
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

  static bool _isModifierKey(LogicalKeyboardKey key) {
    return key == LogicalKeyboardKey.meta ||
        key == LogicalKeyboardKey.metaLeft ||
        key == LogicalKeyboardKey.metaRight ||
        key == LogicalKeyboardKey.control ||
        key == LogicalKeyboardKey.controlLeft ||
        key == LogicalKeyboardKey.controlRight ||
        key == LogicalKeyboardKey.alt ||
        key == LogicalKeyboardKey.altLeft ||
        key == LogicalKeyboardKey.altRight ||
        key == LogicalKeyboardKey.shift ||
        key == LogicalKeyboardKey.shiftLeft ||
        key == LogicalKeyboardKey.shiftRight;
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<SplashBloc, SplashState>(
      listener: _onSplashStateChanged,
      child: Focus(
        focusNode: _focusNode,
        autofocus: true,
        onKeyEvent: (FocusNode node, KeyEvent event) {
          if (event is KeyDownEvent &&
              !_skipIntroForMaintenanceFlow &&
              !_isModifierKey(event.logicalKey) &&
              !HardwareKeyboard.instance.isMetaPressed &&
              !HardwareKeyboard.instance.isControlPressed &&
              !HardwareKeyboard.instance.isAltPressed) {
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
                Positioned.fill(
                  child: Hero(
                    tag: kSplashBrandHeroTag,
                    child: Material(
                      color: Colors.black,
                      child: FutureBuilder<LottieComposition>(
                        future: _composition,
                        builder:
                            (
                              BuildContext context,
                              AsyncSnapshot<LottieComposition> snapshot,
                            ) {
                              final LottieComposition? composition =
                                  snapshot.data;
                              if (composition != null) {
                                return Lottie(
                                  composition: composition,
                                  repeat: false,
                                  fit: BoxFit.cover,
                                );
                              }
                              return const Center(
                                child: SizedBox.square(
                                  dimension: 24,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Color(0xFF4FD166),
                                  ),
                                ),
                              );
                            },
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
                      if (!_skipIntroForMaintenanceFlow)
                        Positioned(
                          bottom: 26,
                          left: 24,
                          right: 24,
                          child: IgnorePointer(
                            child: Center(
                              child: Text(
                                platformCapabilities.isMobile
                                    ? context.l10n.tapToSkip
                                    : context.l10n.clickOrPressAKeyToSkip,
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
        if (_introCompleted) {
          _completeNavigation(destination);
        } else {
          _pendingDestination = destination;
        }
      case SplashFailure(:final Object error, :final bool failedWhileClearing):
        _introTimer?.cancel();
        _introTimer = null;
        _finishIntroWaitSpan();
        _introCompleted = true;
        _pendingDestination = null;
        unawaited(
          _handleSplashFailure(error, failedWhileClearing: failedWhileClearing),
        );
      case SplashInitial():
      case SplashInProgress():
      case SplashCacheDeleted():
        break;
    }
  }

  void _completeNavigation(SplashDestination destination) {
    if (_hasNavigated || !mounted) {
      return;
    }
    _hasNavigated = true;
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
  }

  Future<void> _handleSplashFailure(
    Object error, {
    required bool failedWhileClearing,
  }) async {
    if (failedWhileClearing && _skipIntroForMaintenanceFlow) {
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
    _introTimer?.cancel();
    _finishIntroWaitSpan();
    _focusNode.dispose();
    super.dispose();
  }
}
