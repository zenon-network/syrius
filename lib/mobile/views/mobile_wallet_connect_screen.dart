import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:provider/single_child_widget.dart';
import 'package:reown_walletkit/reown_walletkit.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/mobile_qr_parser.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/views/mobile_notification_overlay.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/views/mobile_qr_scanner_screen.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/services/i_web3wallet_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';

/// Touch-first mobile WalletConnect screen adapting the Syrius Apps/dApp
/// design language for QR scanning, `wc:` pairing, and session management.
class MobileWalletConnectScreen extends StatelessWidget {
  /// Creates a [MobileWalletConnectScreen].
  const MobileWalletConnectScreen({
    this.initialUri,
    this.web3WalletService,
    super.key,
  });

  /// Optional WalletConnect URI to pre-fill or pair immediately (from QR or
  /// `wc:` deep link).
  final String? initialUri;

  /// Optional override for testing.
  final IWeb3WalletService? web3WalletService;

  @override
  Widget build(BuildContext context) {
    final IWeb3WalletService? service =
        web3WalletService ??
        (sl.isRegistered<IWeb3WalletService>()
            ? sl<IWeb3WalletService>()
            : null);

    if (service == null) {
      return Scaffold(
        backgroundColor: context.syriusTheme.shellBackground,
        appBar: AppBar(
          backgroundColor: context.syriusTheme.shellBackground,
          title: Text(context.l10n.walletConnect),
        ),
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                context.l10n.unavailable,
                textAlign: TextAlign.center,
                style: TextStyle(color: context.syriusTheme.textMuted),
              ),
            ),
          ),
        ),
      );
    }

    return MultiBlocProvider(
      providers: <SingleChildWidget>[
        BlocProvider<WalletConnectPairBloc>(
          create: (_) => WalletConnectPairBloc(web3WalletService: service),
        ),
        BlocProvider<WalletConnectSessionsBloc>(
          create: (_) => WalletConnectSessionsBloc(web3WalletService: service),
        ),
        BlocProvider<WalletConnectPairingsBloc>(
          create: (_) => WalletConnectPairingsBloc(web3WalletService: service),
        ),
      ],
      child: _MobileWalletConnectView(initialUri: initialUri, service: service),
    );
  }
}

class _MobileWalletConnectView extends StatefulWidget {
  const _MobileWalletConnectView({required this.service, this.initialUri});

  final IWeb3WalletService service;
  final String? initialUri;

  @override
  State<_MobileWalletConnectView> createState() =>
      _MobileWalletConnectViewState();
}

class _MobileWalletConnectViewState extends State<_MobileWalletConnectView> {
  static final DateFormat _expiryDateFormat = DateFormat('d MMM yyyy');
  final TextEditingController _uriController = TextEditingController();

  String? _sessionAddressLabel(SessionData session) {
    for (final Namespace ns in session.namespaces.values) {
      for (final String account in ns.accounts) {
        final List<String> parts = account.split(':');
        final String candidate = parts.isNotEmpty ? parts.last : '';
        if (candidate.startsWith('z1')) {
          return ZenonAddressUtils.getLabel(candidate);
        }
      }
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    final String? initial = widget.initialUri;
    if (initial != null && initial.isNotEmpty) {
      _uriController.text = initial;
    }
  }

  @override
  void dispose() {
    _uriController.dispose();
    super.dispose();
  }

  void _pairUri(BuildContext context, String rawUri) {
    final String trimmed = rawUri.trim();
    if (trimmed.isEmpty) {
      return;
    }
    context.read<WalletConnectPairBloc>().add(
      WalletConnectPairRequested(
        rawUri: trimmed,
        isWindows: Platform.isWindows,
      ),
    );
  }

  Future<void> _pasteUri() async {
    final ClipboardData? data = await Clipboard.getData(Clipboard.kTextPlain);
    final String? text = data?.text?.trim();
    if (text == null || text.isEmpty || !mounted) {
      return;
    }
    setState(() {
      _uriController.text = text;
    });
  }

  Future<void> _scanQr(BuildContext context) async {
    final MobileQrScanResult? result = await Navigator.of(context)
        .push<MobileQrScanResult>(
          MaterialPageRoute<MobileQrScanResult>(
            builder: (_) => const MobileQrScannerScreen(
              allowedTypes: <MobileQrPayloadType>{
                MobileQrPayloadType.walletConnect,
              },
            ),
          ),
        );
    if (!context.mounted || result == null) {
      return;
    }
    if (result is MobileQrWalletConnect) {
      setState(() {
        _uriController.text = result.uri;
      });
      _pairUri(context, result.uri);
    }
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;

    return Scaffold(
      backgroundColor: tokens.shellBackground,
      appBar: AppBar(
        backgroundColor: tokens.shellBackground,
        elevation: 0,
        title: Text(
          context.l10n.walletConnect,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: tokens.textPrimary,
          ),
        ),
      ),
      body: SafeArea(
        child: MobileNotificationOverlay(
          child: MultiBlocListener(
            listeners: <SingleChildWidget>[
              BlocListener<
                WalletConnectSessionsBloc,
                WalletConnectSessionsState
              >(
                listenWhen:
                    (
                      WalletConnectSessionsState prev,
                      WalletConnectSessionsState curr,
                    ) =>
                        prev.errorCount != curr.errorCount &&
                        curr.error != null,
                listener:
                    (BuildContext context, WalletConnectSessionsState state) {
                      unawaited(
                        NotificationUtils.sendNotificationError(
                          state.error!,
                          context.l10n.disconnect,
                        ),
                      );
                    },
              ),
              BlocListener<
                WalletConnectPairingsBloc,
                WalletConnectPairingsState
              >(
                listenWhen:
                    (
                      WalletConnectPairingsState prev,
                      WalletConnectPairingsState curr,
                    ) =>
                        prev.errorCount != curr.errorCount &&
                        curr.error != null,
                listener:
                    (BuildContext context, WalletConnectPairingsState state) {
                      unawaited(
                        NotificationUtils.sendNotificationError(
                          state.error!,
                          context.l10n.walletConnectPairingList,
                        ),
                      );
                    },
              ),
            ],
            child: BlocConsumer<WalletConnectPairBloc, WalletConnectPairState>(
              listener: (BuildContext context, WalletConnectPairState state) {
                if (state.status == WalletConnectPairStatus.success) {
                  _uriController.clear();
                } else if (state.status == WalletConnectPairStatus.failure &&
                    state.error != null) {
                  unawaited(
                    NotificationUtils.sendNotificationError(
                      state.error!,
                      context.l10n.pairingFailed,
                    ),
                  );
                }
              },
              builder:
                  (BuildContext context, WalletConnectPairState pairState) {
                final bool isPairing =
                    pairState.status == WalletConnectPairStatus.loading;
                return ListView(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                  children: <Widget>[
                    WalletConnectFallbackBanner(service: widget.service),
                    _buildPairCard(context, tokens, isPairing: isPairing),
                    const SizedBox(height: 12),
                    _buildSessionsCard(context, tokens),
                    const SizedBox(height: 12),
                    _buildPairingsCard(context, tokens),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPairCard(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required bool isPairing,
  }) {
    return SyriusCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            context.l10n.pairWithDapp,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w600,
              color: tokens.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            context.l10n.scanWalletConnectQrFromDapp,
            style: TextStyle(fontSize: 12, color: tokens.textSecondary),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('mobile_wc_uri_field'),
            controller: _uriController,
            style: tokens.monoStyle(fontSize: 12.5, color: tokens.textPrimary),
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              filled: true,
              fillColor: tokens.surfaceElevated,
              hintText: context.l10n.pasteWalletConnectLinkHere,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 12,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: tokens.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: tokens.borderStrong),
              ),
              suffixIcon: IconButton(
                tooltip: context.l10n.paste,
                color: tokens.textSecondary,
                onPressed: () => unawaited(_pasteUri()),
                icon: const Icon(Icons.content_paste_rounded, size: 19),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              if (platformCapabilities.supportsCameraQrScanner) ...<Widget>[
                Expanded(
                  child: SyriusPillButton(
                    label: context.l10n.scanQr,
                    icon: Icons.qr_code_scanner_rounded,
                    height: 42,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    onPressed: isPairing
                        ? null
                        : () => unawaited(_scanQr(context)),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: SyriusGradientButton(
                  key: const Key('mobile_wc_pair_button'),
                  label: context.l10n.pair,
                  icon: Icons.link_rounded,
                  height: 42,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  expanded: true,
                  isLoading: isPairing,
                  onPressed: _uriController.text.trim().isEmpty || isPairing
                      ? null
                      : () => _pairUri(context, _uriController.text),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSessionsCard(BuildContext context, SyriusThemeTokens tokens) {
    return BlocBuilder<WalletConnectSessionsBloc, WalletConnectSessionsState>(
      builder: (BuildContext context, WalletConnectSessionsState state) {
        return SyriusCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        context.l10n.walletConnectSessionsList,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SyriusStatusBadge(
                      label: '${state.sessions.length}',
                      tone: state.sessions.isEmpty
                          ? SyriusBadgeTone.neutral
                          : SyriusBadgeTone.success,
                    ),
                  ],
                ),
              ),
              const SyriusDivider(),
              if (state.sessions.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    context.l10n.noActiveSessions,
                    style: TextStyle(fontSize: 12.5, color: tokens.textMuted),
                  ),
                )
              else
                for (int i = 0; i < state.sessions.length; i++) ...<Widget>[
                  if (i > 0) const SyriusDivider(),
                  _buildSessionRow(
                    context,
                    tokens,
                    state.sessions[i],
                    disconnecting: state.disconnectingTopics.contains(
                      state.sessions[i].topic,
                    ),
                  ),
                ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildSessionRow(
    BuildContext context,
    SyriusThemeTokens tokens,
    SessionData session, {
    required bool disconnecting,
  }) {
    final String name = walletConnectDisplayValue(
      session.peer.metadata.name,
      session.topic,
    );
    final String url = walletConnectDisplayValue(session.peer.metadata.url, '');
    final String? addressLabel = _sessionAddressLabel(session);
    final String? expiryText = session.expiry > 0
        ? '${context.l10n.expires} '
              '${_expiryDateFormat.format(
                DateTime.fromMillisecondsSinceEpoch(session.expiry * 1000),
              )}'
        : null;
    final List<String> metaParts = <String>[
      if (addressLabel != null && addressLabel.isNotEmpty) addressLabel,
      ?expiryText,
    ];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
                if (url.isNotEmpty)
                  Text(
                    url,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: tokens.textMuted),
                  ),
                if (metaParts.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      metaParts.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tokens.monoStyle(
                        fontSize: 11,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          SyriusPillButton(
            label: context.l10n.disconnect,
            compact: true,
            destructive: true,
            isLoading: disconnecting,
            onPressed: disconnecting
                ? null
                : () {
                    context.read<WalletConnectSessionsBloc>().add(
                      WalletConnectSessionDisconnectRequested(
                        topic: session.topic,
                      ),
                    );
                  },
          ),
        ],
      ),
    );
  }

  Widget _buildPairingsCard(BuildContext context, SyriusThemeTokens tokens) {
    return BlocBuilder<WalletConnectPairingsBloc, WalletConnectPairingsState>(
      builder: (BuildContext context, WalletConnectPairingsState state) {
        return SyriusCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        context.l10n.walletConnectPairingList,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SyriusStatusBadge(label: '${state.pairings.length}'),
                  ],
                ),
              ),
              const SyriusDivider(),
              if (state.pairings.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    context.l10n.noActivePairings,
                    style: TextStyle(fontSize: 12.5, color: tokens.textMuted),
                  ),
                )
              else
                for (int i = 0; i < state.pairings.length; i++) ...<Widget>[
                  if (i > 0) const SyriusDivider(),
                  _buildPairingRow(
                    context,
                    tokens,
                    state.pairings[i],
                    deactivating: state.deactivatingTopics.contains(
                      state.pairings[i].topic,
                    ),
                  ),
                ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildPairingRow(
    BuildContext context,
    SyriusThemeTokens tokens,
    PairingInfo pairing, {
    required bool deactivating,
  }) {
    final String name = walletConnectDisplayValue(
      pairing.peerMetadata?.name,
      pairing.topic,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              name,
              overflow: TextOverflow.ellipsis,
              style: tokens.monoStyle(
                fontSize: 12.5,
                color: tokens.textPrimary,
              ),
            ),
          ),
          const SizedBox(width: 8),
          SyriusPillButton(
            label: context.l10n.delete,
            compact: true,
            destructive: true,
            isLoading: deactivating,
            onPressed: deactivating
                ? null
                : () {
                    context.read<WalletConnectPairingsBloc>().add(
                      WalletConnectPairingDeactivateRequested(
                        topic: pairing.topic,
                      ),
                    );
                  },
          ),
        ],
      ),
    );
  }
}
