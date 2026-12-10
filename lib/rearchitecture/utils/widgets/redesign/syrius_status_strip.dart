import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:lottie/lottie.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Persistent bottom telemetry strip displaying node sync status, momentum
/// height, node URL, chain ID, peer count, active PoW plasma generation,
/// in-flight momentum confirmation, and available app updates (Screens 01, 12,
/// 21).
class SyriusStatusStrip extends StatefulWidget {
  /// Creates a [SyriusStatusStrip].
  const SyriusStatusStrip({
    required this.onNodePressed,
    this.onQuickNavPressed,
    this.onUpdatePressed,
    @visibleForTesting this.peerRefreshTimeout = _kDefaultPeerRefreshTimeout,
    super.key,
  });

  static const Duration _kDefaultPeerRefreshTimeout = Duration(seconds: 5);

  /// Navigates to Settings -> Node when the node telemetry cluster is clicked.
  final VoidCallback onNodePressed;

  /// Optional legacy callback for Ctrl+K quick navigation.
  final VoidCallback? onQuickNavPressed;

  /// Optional callback when an available update action is tapped.
  final VoidCallback? onUpdatePressed;

  /// Timeout applied to `stats.networkInfo()` peer-count RPC requests so a
  /// hung RPC cannot wedge subsequent refreshes indefinitely.
  @visibleForTesting
  final Duration peerRefreshTimeout;

  @override
  State<SyriusStatusStrip> createState() => _SyriusStatusStripState();
}

class _SyriusStatusStripState extends State<SyriusStatusStrip> {
  static final NumberFormat _intFormat = NumberFormat.decimalPattern();
  static const int _kTypicalPowSeconds = 25;

  Timer? _powTicker;
  DateTime? _powStartedAt;
  int _powElapsedSeconds = 0;

  Timer? _peersTimer;
  int? _peerCount;
  String? _observedNode;
  int? _observedNodeChainId;
  bool _refreshingPeerCount = false;
  bool _pendingPeerRefresh = false;
  String? _inFlightPeerRefreshNode;

  @override
  void initState() {
    super.initState();
    final NodeConnectionSnapshot snapshot =
        NodeUtils.connectionStateListenable.value;
    _observedNode = snapshot.currentNode ?? kCurrentNode;
    _observedNodeChainId = snapshot.connectedNodeChainId;
    NodeUtils.connectionStateListenable.addListener(_onNodeConnectionChanged);
    unawaited(_refreshPeerCount());
    _peersTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => unawaited(_refreshPeerCount()),
    );
  }

  @override
  void dispose() {
    NodeUtils.connectionStateListenable.removeListener(
      _onNodeConnectionChanged,
    );
    _powTicker?.cancel();
    _peersTimer?.cancel();
    super.dispose();
  }

  void _onNodeConnectionChanged() {
    if (!mounted) {
      return;
    }
    final NodeConnectionSnapshot snapshot =
        NodeUtils.connectionStateListenable.value;
    final String? nextNode = snapshot.currentNode;
    final int? nextNodeChainId = snapshot.connectedNodeChainId;
    if (nextNode != _observedNode) {
      _observedNode = nextNode;
      _observedNodeChainId = nextNodeChainId;
      setState(() => _peerCount = null);
      unawaited(_refreshPeerCount());
      return;
    }
    final bool chainIdChanged = nextNodeChainId != _observedNodeChainId;
    _observedNodeChainId = nextNodeChainId;
    setState(() {});
    if (_peerCount == null ||
        (chainIdChanged && NodeUtils.isWebSocketConnectedToCurrentNode())) {
      unawaited(_refreshPeerCount());
    }
  }

  Future<void> _refreshPeerCount() async {
    final String? nodeAtStart = kCurrentNode;
    if (_refreshingPeerCount) {
      if (_inFlightPeerRefreshNode != nodeAtStart) {
        _pendingPeerRefresh = true;
      }
      return;
    }
    final Zenon? client = zenon;
    if (client == null) {
      return;
    }
    final String expectedUrl = NodeUtils.resolveWebSocketUrl(nodeAtStart);
    _refreshingPeerCount = true;
    _inFlightPeerRefreshNode = nodeAtStart;
    try {
      if (client.wsClient.status() != WebsocketStatus.running ||
          client.wsClient.isClosed()) {
        return;
      }
      final String? activeUrl = client.wsClient.url;
      if (expectedUrl.isNotEmpty &&
          activeUrl != null &&
          activeUrl.isNotEmpty &&
          activeUrl != expectedUrl) {
        return;
      }
      final NetworkInfo info = await client.stats.networkInfo().timeout(
        widget.peerRefreshTimeout,
      );
      if (!mounted || kCurrentNode != nodeAtStart) {
        return;
      }
      if (_peerCount != info.peers.length) {
        setState(() => _peerCount = info.peers.length);
      }
    } on Object {
      // Ignore transient RPC errors and timeouts; keep last known peer count.
    } finally {
      _refreshingPeerCount = false;
      _inFlightPeerRefreshNode = null;
      if (_pendingPeerRefresh && mounted) {
        _pendingPeerRefresh = false;
        unawaited(_refreshPeerCount());
      }
    }
  }

  void _syncPowTimer(bool isGenerating) {
    if (isGenerating) {
      if (_powStartedAt == null) {
        _powStartedAt = DateTime.now();
        _powElapsedSeconds = 0;
        _powTicker?.cancel();
        _powTicker = Timer.periodic(const Duration(seconds: 1), (_) {
          if (!mounted || _powStartedAt == null) {
            return;
          }
          setState(() {
            _powElapsedSeconds = DateTime.now()
                .difference(_powStartedAt!)
                .inSeconds;
          });
        });
      }
    } else if (_powStartedAt != null) {
      _powStartedAt = null;
      _powElapsedSeconds = 0;
      _powTicker?.cancel();
      _powTicker = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final PowGeneratingStatusBloc? powBloc =
        sl.isRegistered<PowGeneratingStatusBloc>()
        ? sl<PowGeneratingStatusBloc>()
        : null;

    return SyriusCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
      child: Row(
        children: <Widget>[
          _buildNodeTelemetry(context, tokens),
          const SizedBox(width: 22),
          Expanded(child: _buildLiveActivityStatus(context, tokens, powBloc)),
          const SizedBox(width: 14),
          _buildUpdateBanner(context, tokens),
        ],
      ),
    );
  }

  Widget _buildNodeTelemetry(BuildContext context, SyriusThemeTokens tokens) {
    return BlocBuilder<NodeSyncStatusCubit, NodeSyncStatusState>(
      builder: (BuildContext context, NodeSyncStatusState state) {
        final SyncInfo? info = state.data?.second;
        final SyncState syncState = info?.state ?? SyncState.unknown;
        final int height = info?.currentHeight ?? 0;

        final bool isLive =
            state.status == TimerStatus.success &&
            (syncState == SyncState.syncDone || height > 0);
        final Color dotColor = switch (state.status) {
          TimerStatus.failure => tokens.error,
          TimerStatus.success when syncState == SyncState.syncDone =>
            tokens.znnBrand,
          TimerStatus.success when syncState == SyncState.syncing =>
            tokens.warning,
          TimerStatus.success when height > 0 => tokens.znnBrand,
          _ => tokens.textMuted,
        };

        final String nodeDisplay =
            kCurrentNode == kEmbeddedNode || kCurrentNode == null
            ? kLocalhostDefaultNodeUrl
            : kCurrentNode!;
        final int clientChainId = getChainIdentifier();
        final int nodeChainId = kNodeChainId ?? clientChainId;
        final bool chainMismatch =
            kNodeChainId != null && kNodeChainId != clientChainId;

        return MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: widget.onNodePressed,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                _PulsingStatusDot(color: dotColor, pulse: isLive),
                const SizedBox(width: 8),
                Text(
                  height > 0 ? '#${_intFormat.format(height)}' : '—',
                  style: tokens.monoStyle(color: tokens.textSecondary),
                ),
                const SizedBox(width: 20),
                Text.rich(
                  TextSpan(
                    style: TextStyle(fontSize: 13, color: tokens.textSecondary),
                    children: <InlineSpan>[
                      TextSpan(text: '${context.l10n.node} '),
                      TextSpan(
                        text: nodeDisplay,
                        style: tokens.monoStyle(color: tokens.textSecondary),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 20),
                if (chainMismatch)
                  Tooltip(
                    message: context.l10n.clientChainDiffersFromNode(
                      clientChainId,
                      nodeChainId,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(
                          Icons.warning_amber_rounded,
                          size: 13,
                          color: tokens.warning,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          context.l10n.chainAndClientNumber(
                            nodeChainId,
                            clientChainId,
                          ),
                          style: tokens.monoStyle(color: tokens.warning),
                        ),
                      ],
                    ),
                  )
                else
                  Text(
                    context.l10n.chainNumber(nodeChainId),
                    style: tokens.monoStyle(color: tokens.textSecondary),
                  ),
                if (_peerCount != null) ...<Widget>[
                  const SizedBox(width: 20),
                  Text.rich(
                    TextSpan(
                      style: TextStyle(
                        fontSize: 13,
                        color: tokens.textSecondary,
                      ),
                      children: <InlineSpan>[
                        TextSpan(text: '${context.l10n.peers} '),
                        TextSpan(
                          text: '$_peerCount',
                          style: tokens.monoStyle(color: tokens.textSecondary),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildLiveActivityStatus(
    BuildContext context,
    SyriusThemeTokens tokens,
    PowGeneratingStatusBloc? powBloc,
  ) {
    final InFlightTxTracker? txTracker = _tryWatch<InFlightTxTracker>(context);

    Widget buildInFlightStatus() {
      final InFlightTx? active = txTracker?.primaryActive;
      if (active == null) {
        return const SizedBox.shrink();
      }
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _PulsingStatusDot(color: tokens.qsrBlue, pulse: true),
          const SizedBox(width: 8),
          Flexible(
            child: Text.rich(
              overflow: TextOverflow.ellipsis,
              TextSpan(
                style: TextStyle(fontSize: 13, color: tokens.textSecondary),
                children: <InlineSpan>[
                  TextSpan(text: active.label),
                  TextSpan(
                    text: ' · ${context.l10n.waitingForMomentum}',
                    style: TextStyle(color: tokens.textMuted),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    }

    if (powBloc == null) {
      return buildInFlightStatus();
    }

    return BlocConsumer<PowGeneratingStatusBloc, PowGeneratingStatusState>(
      bloc: powBloc,
      listener: (_, PowGeneratingStatusState state) =>
          _syncPowTimer(state.isGenerating),
      builder: (BuildContext context, PowGeneratingStatusState powState) {
        if (powState.isGenerating) {
          final String typicalText = context.l10n.usuallyAboutSeconds(
            _kTypicalPowSeconds,
          );
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              SizedBox.square(
                dimension: 18,
                child: RepaintBoundary(
                  child: Lottie.asset(
                    'assets/lottie/ic_anim_plasma_generation.json',
                    backgroundLoading: true,
                    animate:
                        !MediaQuery.disableAnimationsOf(context) &&
                        WidgetsBinding.instance is WidgetsFlutterBinding,
                    errorBuilder: (_, _, _) =>
                        Icon(Icons.bolt, size: 15, color: tokens.znnInk),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text.rich(
                  overflow: TextOverflow.ellipsis,
                  TextSpan(
                    style: TextStyle(fontSize: 13, color: tokens.textSecondary),
                    children: <InlineSpan>[
                      TextSpan(text: '${context.l10n.generatingPlasma} '),
                      TextSpan(
                        text: '$_powElapsedSeconds s',
                        style: tokens.monoStyle(color: tokens.textSecondary),
                      ),
                      TextSpan(
                        text: ' · $typicalText',
                        style: TextStyle(color: tokens.textMuted),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        }

        return buildInFlightStatus();
      },
    );
  }

  Widget _buildUpdateBanner(BuildContext context, SyriusThemeTokens tokens) {
    final ReleaseUpdateService? updates = _tryWatch<ReleaseUpdateService>(
      context,
    );
    if (updates == null ||
        !updates.hasSyriusUpdate ||
        updates.syriusRelease == null ||
        widget.onUpdatePressed == null) {
      return const SizedBox.shrink();
    }
    final ReleaseInfo release = updates.syriusRelease!;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Icon(Icons.download_rounded, size: 14, color: tokens.warning),
        const SizedBox(width: 6),
        Text(
          context.l10n.syriusVersionIsOut(release.version),
          style: TextStyle(fontSize: 13, color: tokens.warning),
        ),
        const SizedBox(width: 8),
        SyriusPillButton(
          label: context.l10n.update,
          compact: true,
          height: 26,
          onPressed: widget.onUpdatePressed,
        ),
      ],
    );
  }

  T? _tryWatch<T>(BuildContext context) {
    try {
      return context.watch<T>();
    } on ProviderNotFoundException {
      return null;
    } on Object {
      return null;
    }
  }
}

class _PulsingStatusDot extends StatefulWidget {
  const _PulsingStatusDot({required this.color, required this.pulse});

  final Color color;
  final bool pulse;

  @override
  State<_PulsingStatusDot> createState() => _PulsingStatusDotState();
}

class _PulsingStatusDotState extends State<_PulsingStatusDot>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;

  bool _shouldAnimate(BuildContext context) {
    if (!widget.pulse || MediaQuery.disableAnimationsOf(context)) {
      return false;
    }
    return WidgetsBinding.instance is WidgetsFlutterBinding;
  }

  void _syncController() {
    final bool animate = _shouldAnimate(context);
    if (animate && _controller == null) {
      _controller = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 2400),
      )..repeat();
    } else if (!animate && _controller != null) {
      _controller!.dispose();
      _controller = null;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncController();
  }

  @override
  void didUpdateWidget(covariant _PulsingStatusDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pulse != widget.pulse) {
      _syncController();
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_controller == null) {
      return Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle),
      );
    }

    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _controller!,
        builder: (_, _) {
          final double t = Curves.easeOut.transform(
            (_controller!.value / 0.7).clamp(0.0, 1.0),
          );
          final double spread = 6 * t;
          final double alpha = (1 - t) * 0.55;
          return Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: widget.color,
              shape: BoxShape.circle,
              boxShadow: alpha > 0.01
                  ? <BoxShadow>[
                      BoxShadow(
                        color: widget.color.withValues(alpha: alpha),
                        spreadRadius: spread,
                      ),
                    ]
                  : null,
            ),
          );
        },
      ),
    );
  }
}
