part of '../settings_tab_child.dart';

// =============================================================================
// 6. APPS (Screen 34)
// =============================================================================

class _AppsSettingsPane extends StatelessWidget {
  const _AppsSettingsPane({required this.hasWeb3});

  final bool hasWeb3;

  Future<void> _showConnectLinkDialog(BuildContext context) async {
    final WalletConnectPairBloc pairBloc = context
        .read<WalletConnectPairBloc>();
    await showSyriusBlurredDialog<void>(
      context: context,
      builder: (_) => _ConnectWalletLinkDialog(pairBloc: pairBloc),
    );
  }

  void _disconnectSession(BuildContext context, String topic) {
    context.read<WalletConnectSessionsBloc>().add(
      WalletConnectSessionDisconnectRequested(topic: topic),
    );
  }

  void _deactivatePairing(BuildContext context, String topic) {
    context.read<WalletConnectPairingsBloc>().add(
      WalletConnectPairingDeactivateRequested(topic: topic),
    );
  }

  void _toggleClipboardWatcher(BuildContext context, {required bool enabled}) {
    final String status = enabled
        ? context.l10n.enabled
        : context.l10n.disabled;
    context.read<SettingsWalletOptionsBloc>().add(
      SettingsWalletOptionsClipboardWatcherToggled(
        enabled: enabled,
        notificationTitle: context.l10n.clipboardWatcherStatus(status),
        notificationDetails: context.l10n.clipboardWatcherPreferenceStatus(
          status,
        ),
        errorTitle: context.l10n.errorChangingClipboardWatcher,
      ),
    );
  }

  String _resolveSessionAddressLabel(SessionData session) {
    final Namespace? zenonNs = session.namespaces['zenon'];
    final List<String> accounts = zenonNs?.accounts ?? const <String>[];
    if (accounts.isEmpty) {
      return '—';
    }
    final String account = accounts.first;
    final List<String> parts = account.split(':');
    final String addr = parts.isNotEmpty ? parts.last : account;
    return kAddressLabelMap[addr] ?? (addr.length > 14 ? addr.short : addr);
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;

    if (!hasWeb3) {
      return SyriusCard(child: SyriusEmptyState(message: context.l10n.noneYet));
    }

    return MultiBlocListener(
      listeners: <SingleChildWidget>[
        BlocListener<WalletConnectSessionsBloc, WalletConnectSessionsState>(
          listenWhen:
              (
                WalletConnectSessionsState prev,
                WalletConnectSessionsState curr,
              ) => curr.error != null && prev.errorCount != curr.errorCount,
          listener: (BuildContext context, WalletConnectSessionsState state) {
            unawaited(
              NotificationUtils.sendNotificationError(
                state.error!,
                context.l10n.errorWhileDisconnectingSession,
              ),
            );
          },
        ),
        BlocListener<WalletConnectPairingsBloc, WalletConnectPairingsState>(
          listenWhen:
              (
                WalletConnectPairingsState prev,
                WalletConnectPairingsState curr,
              ) => curr.error != null && prev.errorCount != curr.errorCount,
          listener: (BuildContext context, WalletConnectPairingsState state) {
            unawaited(
              NotificationUtils.sendNotificationError(
                state.error!,
                context.l10n.errorWhileDeactivatingPairing,
              ),
            );
          },
        ),
        BlocListener<WalletConnectPairBloc, WalletConnectPairState>(
          listenWhen:
              (WalletConnectPairState prev, WalletConnectPairState curr) =>
                  curr.status == WalletConnectPairStatus.failure &&
                  curr.error != null &&
                  prev.errorCount != curr.errorCount,
          listener: (BuildContext context, WalletConnectPairState state) {
            unawaited(
              NotificationUtils.sendNotificationError(
                state.error!,
                context.l10n.pairingFailed,
              ),
            );
          },
        ),
      ],
      child: BlocBuilder<WalletConnectSessionsBloc, WalletConnectSessionsState>(
        builder: (BuildContext context, WalletConnectSessionsState sState) {
          return BlocBuilder<
            WalletConnectPairingsBloc,
            WalletConnectPairingsState
          >(
            builder: (BuildContext context, WalletConnectPairingsState pState) {
              final String wcSummary = context.l10n.sessionsAndPairingsCount(
                sState.sessions.length,
                pState.pairings.length,
              );

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const WalletConnectFallbackBanner(),
                  _buildConnectedCard(context, tokens, sState),
                  const SizedBox(height: 14),
                  _SettingsCollapsibleCard(
                    title: context.l10n.walletConnect,
                    trailingSummary: wcSummary,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        if (platformCapabilities.supportsClipboardWatcher)
                          BlocBuilder<
                            SettingsWalletOptionsBloc,
                            SettingsWalletOptionsState
                          >(
                            builder:
                                (
                                  BuildContext context,
                                  SettingsWalletOptionsState wState,
                                ) {
                                  return Row(
                                    children: <Widget>[
                                      Expanded(
                                        child: Text(
                                          context.l10n.enableClipboardWatcher,
                                          style: TextStyle(
                                            fontSize: 13,
                                            color: tokens.textSecondary,
                                          ),
                                        ),
                                      ),
                                      Switch(
                                        value: wState.enableClipboardWatcher,
                                        onChanged: (bool enabled) =>
                                            _toggleClipboardWatcher(
                                              context,
                                              enabled: enabled,
                                            ),
                                      ),
                                    ],
                                  );
                                },
                          ),
                        if (pState.pairings.isNotEmpty) ...<Widget>[
                          Divider(height: 20, color: tokens.border),
                          for (final PairingInfo pairing in pState.pairings)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 5),
                              child: Row(
                                children: <Widget>[
                                  Expanded(
                                    child: Text(
                                      walletConnectDisplayValue(
                                        pairing.peerMetadata?.name,
                                        pairing.topic.short,
                                      ),
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: tokens.textPrimary,
                                      ),
                                    ),
                                  ),
                                  SyriusGhostButton(
                                    label:
                                        pState.deactivatingTopics.contains(
                                          pairing.topic,
                                        )
                                        ? '...'
                                        : context.l10n.delete,
                                    onPressed:
                                        pState.deactivatingTopics.contains(
                                          pairing.topic,
                                        )
                                        ? null
                                        : () => _deactivatePairing(
                                            context,
                                            pairing.topic,
                                          ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildConnectedCard(
    BuildContext context,
    SyriusThemeTokens tokens,
    WalletConnectSessionsState sState,
  ) {
    return SyriusCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 14, 12),
            child: Row(
              children: <Widget>[
                Text(
                  context.l10n.connected,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${sState.sessions.length}',
                  style: tokens.monoStyle(
                    fontSize: 12.5,
                    color: tokens.textMuted,
                  ),
                ),
                const Spacer(),
                SyriusPillButton(
                  label: context.l10n.connectByLink,
                  icon: Icons.add,
                  compact: true,
                  onPressed: () => unawaited(_showConnectLinkDialog(context)),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: tokens.border),
          if (sState.sessions.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                context.l10n.noneYet,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: tokens.textMuted),
              ),
            )
          else ...<Widget>[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
              child: Row(
                children: <Widget>[
                  Expanded(
                    flex: 3,
                    child: Text(
                      context.l10n.site.toUpperCase(),
                      style: tokens.microLabelStyle(),
                    ),
                  ),
                  Expanded(
                    flex: 2,
                    child: Text(
                      context.l10n.address.toUpperCase(),
                      style: tokens.microLabelStyle(),
                    ),
                  ),
                  Expanded(
                    flex: 2,
                    child: Text(
                      context.l10n.expires.toUpperCase(),
                      style: tokens.microLabelStyle(),
                    ),
                  ),
                  Expanded(
                    flex: 2,
                    child: Text(
                      context.l10n.via.toUpperCase(),
                      style: tokens.microLabelStyle(),
                    ),
                  ),
                  const SizedBox(width: 92),
                ],
              ),
            ),
            Divider(height: 1, color: tokens.border),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                for (
                  int index = 0;
                  index < sState.sessions.length;
                  index++
                ) ...<Widget>[
                  if (index > 0) Divider(height: 1, color: tokens.border),
                  _buildSessionRow(
                    context,
                    tokens,
                    sState,
                    sState.sessions[index],
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSessionRow(
    BuildContext context,
    SyriusThemeTokens tokens,
    WalletConnectSessionsState sState,
    SessionData session,
  ) {
    final String site = walletConnectDisplayValue(
      session.peer.metadata.name,
      session.peer.metadata.url,
    );
    final String addressLabel = _resolveSessionAddressLabel(session);
    final bool disconnecting = sState.disconnectingTopics.contains(
      session.topic,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
      child: Row(
        children: <Widget>[
          Expanded(
            flex: 3,
            child: Row(
              children: <Widget>[
                SyriusTokenAvatar(symbol: site, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    site,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      color: tokens.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              addressLabel,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, color: tokens.textPrimary),
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              formatWalletConnectExpiry(session.expiry),
              overflow: TextOverflow.ellipsis,
              style: tokens.monoStyle(
                fontSize: 12,
                color: tokens.textSecondary,
              ),
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              context.l10n.walletConnect,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12.5, color: tokens.textMuted),
            ),
          ),
          SizedBox(
            width: 92,
            child: Align(
              alignment: Alignment.centerRight,
              child: SyriusGhostButton(
                label: disconnecting ? '...' : context.l10n.disconnect,
                onPressed: disconnecting
                    ? null
                    : () => _disconnectSession(context, session.topic),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Decodes a QR code from the PNG image at [imagePath] on a worker isolate so
/// PNG decoding and zxing scanning do not block the UI isolate.
///
/// Kept as a top-level function so the `Isolate.run` closure cannot capture a
/// widget `State` (`this`).
@visibleForTesting
Future<String?> decodeQrCodeFromPngFileInIsolate(String imagePath) {
  return Isolate.run<String?>(() => _decodeQrCodeFromPngFile(imagePath));
}

String? _decodeQrCodeFromPngFile(String imagePath) {
  final Uint8List bytes = File(imagePath).readAsBytesSync();
  final img.Image? image = img.decodePng(bytes);
  if (image == null) {
    return null;
  }
  final Int32List pixels = Int32List(image.width * image.height);
  int offset = 0;
  for (final img.Pixel pixel in image) {
    pixels[offset++] =
        (pixel.r.toInt() << 16) | (pixel.g.toInt() << 8) | pixel.b.toInt();
  }
  final LuminanceSource source = RGBLuminanceSource(
    image.width,
    image.height,
    pixels,
  );
  final BinaryBitmap bitmap = BinaryBitmap(HybridBinarizer(source));
  final Result result = QRCodeReader().decode(bitmap);
  return result.text;
}
