import 'dart:async';
import 'dart:io';

import 'package:app_links/app_links.dart';
import 'package:clipboard_watcher/clipboard_watcher.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:logging/logging.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:window_manager/window_manager.dart';
import 'package:zenon_syrius_wallet_flutter/chains/chains.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/mobile.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/blocs/blocs.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/extensions/buildcontext_extension.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/syrius_theme_tokens.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/widgets/redesign/redesign.dart';
import 'package:zenon_syrius_wallet_flutter/services/i_web3wallet_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/account_block_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/address_lookalike_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/address_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/clipboard_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/extensions.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/in_flight_tx_tracker.dart';
import 'package:zenon_syrius_wallet_flutter/utils/init_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/node_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notification_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/app_ui_preferences_notifier.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/default_address_notifier.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notifiers/text_scaling_notifier.dart';
import 'package:zenon_syrius_wallet_flutter/utils/release_update_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_connect_uri_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/zts_utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Top-level navigation tabs available in [MainAppContainer].
enum Tabs {
  /// Overview dashboard tab.
  dashboard,

  /// Token transfer tab.
  transfer,

  /// Help and support information tab.
  help,

  /// Wallet notifications history tab (legacy slot routed to drawer).
  notifications,

  /// Application settings tab.
  settings,

  /// Wallet lock screen tab.
  lock,

  /// Sentinels management tab.
  sentinels,

  /// Pillars management tab.
  pillars,

  /// Staking management tab.
  staking,

  /// Plasma fusion management tab.
  plasma,

  /// ZTS tokens management tab.
  tokens,

  /// Peer-to-peer swap tab.
  p2pSwap,

  /// Proof-of-work plasma generation status indicator slot.
  generation,

  /// Node synchronization status indicator slot.
  sync,

  /// Accelerator-Z proposals tab.
  accelerator,

  /// WalletConnect sessions and pairings tab (routed to Settings -> Apps).
  walletConnect,
}

/// Dispatches the initial [InfiniteListRequested] (or
/// [InfiniteListRefreshRequested] after switching, creating, or resetting a
/// wallet) event to the singleton transaction BLoCs when an address is
/// selected.
@visibleForTesting
void requestInitialTransactionsForAddress(
  String? selectedAddress, {
  bool reset = false,
}) {
  if (selectedAddress == null || selectedAddress.isEmpty) {
    return;
  }
  final Address address = Address.parse(selectedAddress);
  InfiniteListEvent eventFor(InfiniteListBloc<AccountBlock> bloc) {
    return reset || bloc.isWalletResetDormant
        ? InfiniteListRefreshRequested(address: address)
        : InfiniteListRequested(address: address);
  }

  if (sl.isRegistered<LatestTransactionsBloc>()) {
    final LatestTransactionsBloc latestTransactionsBloc = sl
        .get<LatestTransactionsBloc>();
    if (!latestTransactionsBloc.isClosed) {
      latestTransactionsBloc.add(eventFor(latestTransactionsBloc));
    }
  }
  if (sl.isRegistered<PendingTransactionsBloc>()) {
    final PendingTransactionsBloc pendingTransactionsBloc = sl
        .get<PendingTransactionsBloc>();
    if (!pendingTransactionsBloc.isClosed) {
      pendingTransactionsBloc.add(eventFor(pendingTransactionsBloc));
    }
  }
  if (sl.isRegistered<PlasmaStatsBloc>()) {
    final PlasmaStatsBloc plasmaStatsBloc = sl.get<PlasmaStatsBloc>();
    if (!plasmaStatsBloc.isClosed) {
      plasmaStatsBloc.add(
        reset || plasmaStatsBloc.isWalletResetDormant
            ? const InfiniteListRefreshRequested()
            : const InfiniteListRequested(),
      );
    }
  }
}

/// Returns the platform-appropriate shortcut activator for toggling balance
/// privacy (`Cmd+Shift+H` on macOS to avoid colliding with system `Cmd+H`
/// Hide App in `MainMenu.xib`, and `Ctrl+H` on Windows/Linux).
@visibleForTesting
SingleActivator hideBalancesShortcutActivator() {
  if (defaultTargetPlatform == TargetPlatform.macOS) {
    return const SingleActivator(
      LogicalKeyboardKey.keyH,
      meta: true,
      shift: true,
    );
  }
  return const SingleActivator(LogicalKeyboardKey.keyH, control: true);
}

/// Handles terminal [SendTransactionBloc] states at the root shell level,
/// matching each outcome strictly to the originating [PendingSendRecord] so
/// stale pre-lock sends finishing after unlock cannot hijack or corrupt a
/// newer send.
@visibleForTesting
void handleRootSendStateChanged({
  required BuildContext context,
  required ShellNavigationController shellNavigation,
  required AppUiPreferencesNotifier uiPrefs,
  required SendTransactionState state,
  InFlightTxTracker? tracker,
  NotificationsBloc? notificationsBloc,
  Future<void> Function(Object error, String title)? onErrorNotification,
  bool isWalletLocked = false,
}) {
  if (isWalletLocked) {
    return;
  }
  if (state.status == SendTransactionStatus.success) {
    final PendingSendRecord? summary = shellNavigation
        .takePendingSendForRequest(state.requestId);
    final AccountBlockTemplate? block = state.data;
    if (summary == null) {
      return;
    }
    if (summary.recipient.isNotEmpty) {
      unawaited(uiPrefs.recordRecipientUsed(summary.recipient));
    }
    if (block != null && tracker != null) {
      final String? trackerId = summary.trackerId;
      if (trackerId != null) {
        tracker.markBroadcast(trackerId, hash: block.hash);
      }
    }
    if (block != null && notificationsBloc != null) {
      unawaited(
        notificationsBloc.addNotification(
          WalletNotification(
            title: context.l10n.sentDetails(
              summary.amount,
              ZenonAddressUtils.getLabel(summary.recipient),
              ZenonAddressUtils.getLabel(summary.sender),
              summary.symbol,
            ),
            timestamp: DateTime.now().millisecondsSinceEpoch,
            details: context.l10n.hashValue(block.hash.toString()),
            type: NotificationType.paymentSent,
          ),
        ),
      );
    }
  } else if (state.status == SendTransactionStatus.failure) {
    final PendingSendRecord? summary = shellNavigation
        .takePendingSendForRequest(state.requestId);
    if (summary == null) {
      return;
    }
    if (tracker != null) {
      final String? trackerId = summary.trackerId;
      if (trackerId != null) {
        tracker.markFailed(trackerId, error: state.error);
      }
    }
    if (state.error != null) {
      final String title = context.l10n.couldNotSend(
        summary.amount,
        ZenonAddressUtils.getLabel(summary.recipient),
        summary.symbol,
      );
      unawaited(
        (onErrorNotification ?? NotificationUtils.sendNotificationError)(
          state.error!,
          title,
        ),
      );
    }
  }
}

/// Returns a redacted display/log representation of an incoming deep-link [uri]
/// that strips query parameters (including WalletConnect `symKey` secrets and
/// transfer parameters).
@visibleForTesting
String redactDeepLinkUriForDisplay(Uri uri) {
  final String scheme = uri.scheme.toLowerCase();
  if (scheme == 'wc') {
    return 'wc:[REDACTED]';
  }
  if (uri.host.isNotEmpty) {
    return '${uri.scheme}://${uri.host}';
  }
  return '${uri.scheme}:[REDACTED]';
}

/// Returns a redacted display representation of a raw WalletConnect URI string
/// so pairing secrets such as `symKey` are never stored in notification
/// history.
@visibleForTesting
String redactRawWalletConnectUriForDisplay(String rawUri) {
  final Uri? parsed = Uri.tryParse(rawUri.trim());
  if (parsed != null && parsed.scheme.isNotEmpty) {
    return redactDeepLinkUriForDisplay(parsed);
  }
  return 'wc:[REDACTED]';
}

/// Strictly parses a positive decimal [rawAmount] with at most [decimals]
/// fractional digits for deep-link transaction prompts, returning `null` for
/// negative, zero, malformed, or over-precision values.
@visibleForTesting
BigInt? parsePositiveDeepLinkAmount(String rawAmount, int decimals) {
  final String trimmed = rawAmount.trim();
  if (!RegExp(r'^\d+(?:\.\d+)?$').hasMatch(trimmed)) {
    return null;
  }
  final List<String> parts = trimmed.split('.');
  if (parts.length == 2 && parts[1].length > decimals) {
    return null;
  }
  try {
    final BigInt value = trimmed.extractDecimals(decimals);
    return value > BigInt.zero ? value : null;
  } on Object {
    return null;
  }
}

/// Parses and canonicalizes a Zenon Bech32 destination address from a deep
/// link, accepting valid all-lowercase or all-uppercase Bech32 encodings while
/// rejecting mixed-case, wrong-HRP, wrong-length, or invalid-checksum inputs.
@visibleForTesting
String? parseDeepLinkAddress(String rawAddress) {
  final String trimmed = rawAddress.trim();
  if (trimmed.isEmpty) {
    return null;
  }
  try {
    final Address parsed = Address.parse(trimmed);
    if (parsed.hrp != Address.prefix ||
        parsed.core?.length != Address.coreSize) {
      return null;
    }
    final String canonical = parsed.toString();
    if (canonical != trimmed.toLowerCase()) {
      return null;
    }
    return canonical;
  } on Object {
    return null;
  }
}

/// Linear-time pattern for Pillar names coming from untrusted deep links or
/// RPC responses. Deliberately avoids `znn_sdk_dart`'s `pillarNameRegExp`,
/// whose nested quantifiers backtrack exponentially on long non-matching
/// strings.
final RegExp _deepLinkPillarNamePattern = RegExp(r'^[A-Za-z0-9._-]{1,40}$');

/// Validates a Pillar name from a deep link or RPC response in linear time,
/// rejecting empty, overlong (>40 chars), whitespace, newline, or
/// control-character inputs.
@visibleForTesting
String? parseDeepLinkPillarName(String rawPillarName) {
  final String trimmed = rawPillarName.trim();
  if (trimmed.isEmpty || trimmed.length > 40) {
    return null;
  }
  if (!_deepLinkPillarNamePattern.hasMatch(trimmed)) {
    return null;
  }
  return trimmed;
}

/// Returns whether an incoming deep link [uri] is permitted on the active
/// platform.
///
/// On mobile platforms, only `wc:` (WalletConnect v2) URIs are accepted so
/// external links can never trigger desktop `syrius://` one-tap transaction
/// dialogs. Desktop platforms retain full `syrius://` handling.
@visibleForTesting
bool isAllowedIncomingDeepLinkUri(
  Uri uri, {
  required PlatformCapabilities capabilities,
}) {
  if (!capabilities.isMobile) {
    return true;
  }
  return uri.scheme.toLowerCase() == 'wc';
}

/// Records a detected WalletConnect URI and navigates to Settings -> Apps only
/// if the shell stays mounted and unlocked across [addNotification].
@visibleForTesting
Future<bool> handleWalletConnectUriNavigation({
  required String uri,
  required bool Function() isMounted,
  required bool Function() isWalletLocked,
  required Future<void> Function() addNotification,
  required ShellNavigationController shellNavigation,
  required void Function(Tabs tab) navigateTo,
}) async {
  kLastWalletConnectUriNotifier.value = uri;
  if (isWalletLocked() || !isMounted()) {
    return false;
  }
  await addNotification();
  if (!isMounted() || isWalletLocked()) {
    return false;
  }
  shellNavigation.requestSettingsSection(SettingsSection.apps);
  navigateTo(Tabs.settings);
  return true;
}

LookalikeAddressMatch? _detectDeepLinkLookalikeAddress(
  String candidate, {
  AppUiPreferencesNotifier? uiPrefs,
  LatestTransactionsBloc? latestTransactionsBloc,
}) {
  final AppUiPreferencesNotifier? resolvedPrefs =
      uiPrefs ??
      (sl.isRegistered<AppUiPreferencesNotifier>()
          ? sl<AppUiPreferencesNotifier>()
          : null);
  final LatestTransactionsBloc? resolvedTxBloc =
      latestTransactionsBloc ??
      (sl.isRegistered<LatestTransactionsBloc>()
          ? sl<LatestTransactionsBloc>()
          : null);
  return detectLookalikeAddress(
    candidate: candidate,
    ownAddresses: kDefaultAddressList,
    contacts: resolvedPrefs?.contacts ?? const <String, String>{},
    recentRecipients:
        resolvedPrefs?.recentRecipientAddresses(limit: 50) ?? const <String>[],
    transactionHistory: resolvedTxBloc?.state.data ?? const <AccountBlock>[],
    addressLabels: kAddressLabelMap,
  );
}

Widget _buildDeepLinkLookalikeAddressLine(
  SyriusThemeTokens tokens, {
  required String label,
  required String address,
  required Color middleColor,
  bool boldMiddle = false,
}) {
  final TextStyle dimStyle = tokens.monoStyle(
    fontSize: 12,
    color: tokens.textMuted,
  );
  final TextStyle midStyle = tokens.monoStyle(
    fontSize: 12,
    color: middleColor,
    fontWeight: boldMiddle ? FontWeight.w600 : FontWeight.w500,
  );
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: <Widget>[
      Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: tokens.textMuted,
        ),
      ),
      const SizedBox(height: 2),
      SelectableText.rich(
        TextSpan(
          children: buildDiffHighlightedAddressSpans(
            address: address,
            dimStyle: dimStyle,
            middleStyle: midStyle,
          ),
        ),
      ),
    ],
  );
}

Widget _buildDeepLinkLookalikeWarning({
  required LookalikeAddressMatch match,
  required String candidateAddress,
  required String candidateLabel,
}) {
  return Builder(
    builder: (BuildContext dialogContext) {
      final SyriusThemeTokens tokens = dialogContext.syriusTheme;
      return Container(
        key: const Key('deep_link_lookalike_warning'),
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: tokens.warningSurface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: tokens.warningBorder),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  Icons.warning_amber_rounded,
                  size: 16,
                  color: tokens.warning,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    dialogContext.l10n.looksLikeContactButIsNot(match.label),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: tokens.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              dialogContext.l10n.sameFirstAndLastDifferentMiddle,
              style: TextStyle(fontSize: 12.5, color: tokens.textSecondary),
            ),
            const SizedBox(height: 10),
            _buildDeepLinkLookalikeAddressLine(
              tokens,
              label: match.label,
              address: match.address,
              middleColor: tokens.textPrimary,
            ),
            const SizedBox(height: 8),
            _buildDeepLinkLookalikeAddressLine(
              tokens,
              label: candidateLabel,
              address: candidateAddress,
              middleColor: tokens.warning,
              boldMiddle: true,
            ),
          ],
        ),
      );
    },
  );
}

/// Parses, confirms, and dispatches a desktop `syrius://` deep-link action.
///
/// Validates query arguments strictly, pins the active source address across
/// asynchronous steps, checks destination/beneficiary addresses for look-alike
/// poisoning before confirmation, and aborts if the wallet locks or switches
/// active address before dispatch.
@visibleForTesting
Future<void> handleDesktopDeepLinkAction({
  required BuildContext context,
  required Uri uri,
  required String redactedSummary,
  required bool Function() isMounted,
  required void Function(Tabs tab) navigateTo,
  required void Function(BlocBase<dynamic> bloc) trackTransientBloc,
  int Function()? getSessionEpoch,
  AppUiPreferencesNotifier? uiPrefs,
  LatestTransactionsBloc? latestTransactionsBloc,
  NotificationsBloc? notificationsBloc,
  Future<Token?> Function(TokenStandard zts)? fetchTokenByZts,
  Future<PillarInfo?> Function(String pillarName)? fetchPillarByName,
  SendTransactionBloc Function()? createSendTransactionBloc,
  AccountBlockTemplate Function(int durationInSec, BigInt amount)?
  createStakeBlock,
  DelegationBloc Function()? createDelegationBloc,
  FusePlasmaBloc Function()? createFusePlasmaBloc,
}) async {
  // Do not parse query params, issue RPC calls, or prompt actions while the
  // wallet is locked or has no active address.
  if (kCurrentPage == Tabs.lock || kSelectedAddress == null) {
    return;
  }

  final NotificationsBloc? resolvedNotifications =
      notificationsBloc ??
      (sl.isRegistered<NotificationsBloc>() ? sl<NotificationsBloc>() : null);

  Future<void> notify(WalletNotification notification) async {
    if (resolvedNotifications != null) {
      await resolvedNotifications.addNotification(notification);
    }
  }

  // Deep link query parameters (parsed synchronously without throwing)
  final Map<String, String> params = uri.queryParameters;
  final String queryAddress = (params['address'] ?? '').trim();
  final String queryAmount = (params['amount'] ?? '').trim();
  final int? queryDuration = int.tryParse((params['duration'] ?? '').trim());
  final String queryZTS = (params['zts'] ?? '').trim();
  final String queryPillarName = (params['pillar'] ?? '').trim();
  final String sourceAddress = kSelectedAddress!;
  final int initialSessionEpoch = (getSessionEpoch ?? () => 0)();

  bool isSessionInvalid() =>
      !isMounted() ||
      kCurrentPage == Tabs.lock ||
      kSelectedAddress != sourceAddress ||
      (getSessionEpoch != null && getSessionEpoch() != initialSessionEpoch);

  switch (uri.host) {
    case 'transfer':
      await notify(
        WalletNotification(
          title: 'Transfer action detected',
          timestamp: DateTime.now().millisecondsSinceEpoch,
          details: 'Deep link: $redactedSummary',
          type: NotificationType.paymentReceived,
        ),
      );
      if (!context.mounted || isSessionInvalid()) {
        return;
      }

      Token? token;
      if (queryZTS.isNotEmpty) {
        if (queryZTS.toLowerCase() == 'znn') {
          token = kZnnCoin;
        } else if (queryZTS.toLowerCase() == 'qsr') {
          token = kQsrCoin;
        } else {
          try {
            final TokenStandard parsedZts = TokenStandard.parse(queryZTS);
            token = await (fetchTokenByZts ?? zenon!.embedded.token.getByZts)(
              parsedZts,
            );
          } on Object catch (e) {
            // Omit the exception object/message because Bech32 MixedCase
            // embeds the raw rejected query value in its message (CWE-532).
            Logger('MainAppContainer').warning(
              'Invalid token standard in transfer deep link '
              '(${e.runtimeType})',
            );
            return;
          }
        }
      }
      if (!context.mounted || isSessionInvalid() || token == null) {
        return;
      }
      final String? destinationAddress = parseDeepLinkAddress(queryAddress);
      if (destinationAddress == null) {
        Logger('MainAppContainer').warning(
          'Ignoring transfer deep link with invalid destination address',
        );
        return;
      }
      final BigInt? transferAmount = parsePositiveDeepLinkAmount(
        queryAmount,
        token.decimals,
      );
      if (transferAmount == null) {
        Logger(
          'MainAppContainer',
        ).warning('Ignoring transfer deep link with invalid amount');
        return;
      }

      final LookalikeAddressMatch? lookalike = _detectDeepLinkLookalikeAddress(
        destinationAddress,
        uiPrefs: uiPrefs,
        latestTransactionsBloc: latestTransactionsBloc,
      );

      navigateTo(Tabs.transfer);
      final String displayAmount = transferAmount.addDecimals(token.decimals);
      final String recipientLabel = context.l10n.recipient;
      final bool? actionAccepted = await showDialogWithNoAndYesOptions(
        context: context,
        title: 'Transfer action',
        isBarrierDismissible: false,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Are you sure you want to transfer $displayAmount '
              '${token.symbol} (${token.tokenStandard}) from '
              '$sourceAddress to $destinationAddress?',
            ),
            if (lookalike != null)
              _buildDeepLinkLookalikeWarning(
                match: lookalike,
                candidateAddress: destinationAddress,
                candidateLabel: recipientLabel,
              ),
          ],
        ),
      );
      if (!context.mounted || isSessionInvalid()) {
        return;
      }

      if (actionAccepted ?? false) {
        final SendTransactionBloc sendBloc =
            (createSendTransactionBloc ?? SendTransactionBloc.new)();
        trackTransientBloc(sendBloc);
        sendBloc.add(
          SendTransactionInitiate(
            fromAddress: sourceAddress,
            toAddress: destinationAddress,
            amount: transferAmount,
            token: token,
          ),
        );
      }
    case 'stake':
      await notify(
        WalletNotification(
          title: 'Stake action detected',
          timestamp: DateTime.now().millisecondsSinceEpoch,
          details: 'Deep link: $redactedSummary',
          type: NotificationType.paymentReceived,
        ),
      );
      if (!context.mounted || isSessionInvalid()) {
        return;
      }

      final BigInt? stakeAmount = parsePositiveDeepLinkAmount(
        queryAmount,
        kZnnCoin.decimals,
      );
      if (stakeAmount == null ||
          stakeAmount < stakeMinZnnAmount ||
          queryDuration == null ||
          queryDuration < 1 ||
          queryDuration > 12) {
        Logger(
          'MainAppContainer',
        ).warning('Ignoring stake deep link with invalid amount or duration');
        return;
      }

      navigateTo(Tabs.staking);
      final String displayStakeAmount = stakeAmount.addDecimals(
        kZnnCoin.decimals,
      );
      final bool? actionAccepted = await showDialogWithNoAndYesOptions(
        context: context,
        title: 'Stake ${kZnnCoin.symbol} action',
        isBarrierDismissible: false,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Are you sure you want to stake $displayStakeAmount '
              '${kZnnCoin.symbol} from $sourceAddress for $queryDuration '
              'month(s)?',
            ),
          ],
        ),
      );
      if (!context.mounted || isSessionInvalid()) {
        return;
      }

      if (actionAccepted ?? false) {
        final AccountBlockTemplate block =
            (createStakeBlock ??
            (int durationSec, BigInt amount) => zenon!.embedded.stake.stake(
              durationSec,
              amount,
            ))(queryDuration * stakeTimeUnitSec, stakeAmount);
        final SendTransactionBloc sendBloc =
            (createSendTransactionBloc ?? SendTransactionBloc.new)();
        trackTransientBloc(sendBloc);
        sendBloc.add(
          SendTransactionInitiateFromBlock(
            block: block,
            fromAddress: sourceAddress,
            reasonForGeneratingPlasma: context.l10n.createStake,
          ),
        );
      }

    case 'delegate':
      await notify(
        WalletNotification(
          title: 'Delegate action detected',
          timestamp: DateTime.now().millisecondsSinceEpoch,
          details: 'Deep link: $redactedSummary',
          type: NotificationType.paymentReceived,
        ),
      );
      if (!context.mounted || isSessionInvalid()) {
        return;
      }
      final String? requestedPillarName = parseDeepLinkPillarName(
        queryPillarName,
      );
      if (requestedPillarName == null) {
        Logger(
          'MainAppContainer',
        ).warning('Ignoring delegate deep link with invalid pillar name');
        return;
      }

      PillarInfo? pillar;
      try {
        final Future<PillarInfo?> Function(String name) lookupPillar =
            fetchPillarByName ??
            (String name) async {
              final Zenon? client = zenon;
              if (client == null) {
                return null;
              }
              return await client.embedded.pillar.getByName(name);
            };
        pillar = await lookupPillar(requestedPillarName);
      } on Object catch (e) {
        // Omit the exception object/message so untrusted query input cannot
        // leak into logs (CWE-532).
        Logger('MainAppContainer').warning(
          'Failed to verify pillar for delegate deep link '
          '(${e.runtimeType})',
        );
        return;
      }
      if (!context.mounted || isSessionInvalid()) {
        return;
      }
      if (pillar == null) {
        Logger(
          'MainAppContainer',
        ).warning('Ignoring delegate deep link for unknown pillar');
        return;
      }
      final String? canonicalPillarName = parseDeepLinkPillarName(pillar.name);
      if (canonicalPillarName == null ||
          canonicalPillarName.toLowerCase() !=
              requestedPillarName.toLowerCase()) {
        Logger('MainAppContainer').warning(
          'Ignoring delegate deep link with mismatched or invalid on-chain '
          'pillar name',
        );
        return;
      }

      navigateTo(Tabs.pillars);

      final bool? actionAccepted = await showDialogWithNoAndYesOptions(
        context: context,
        title: 'Delegate ${kZnnCoin.symbol} action',
        isBarrierDismissible: false,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Are you sure you want to delegate the ${kZnnCoin.symbol} '
              'from $sourceAddress to Pillar $canonicalPillarName?',
            ),
          ],
        ),
      );
      if (!context.mounted || isSessionInvalid()) {
        return;
      }

      if (actionAccepted ?? false) {
        final DelegationBloc delegationBloc =
            (createDelegationBloc ??
            () => DelegationBloc(
              accountBlockUtils: AccountBlockUtils(),
              zenon: zenon!,
            ))();
        trackTransientBloc(delegationBloc);
        delegationBloc.add(
          DelegationRequested(
            address: Address.parse(sourceAddress),
            pillarName: canonicalPillarName,
          ),
        );
      }

    case 'fuse':
      await notify(
        WalletNotification(
          title: 'Fuse ${kQsrCoin.symbol} action detected',
          timestamp: DateTime.now().millisecondsSinceEpoch,
          details: 'Deep link: $redactedSummary',
          type: NotificationType.paymentReceived,
        ),
      );
      if (!context.mounted || isSessionInvalid()) {
        return;
      }

      final BigInt? fuseAmount = parsePositiveDeepLinkAmount(
        queryAmount,
        kQsrCoin.decimals,
      );
      final String? beneficiaryAddress = parseDeepLinkAddress(queryAddress);
      if (beneficiaryAddress == null ||
          fuseAmount == null ||
          fuseAmount < fuseMinQsrAmount) {
        Logger(
          'MainAppContainer',
        ).warning('Ignoring fuse deep link with invalid address or amount');
        return;
      }

      final LookalikeAddressMatch? lookalike = _detectDeepLinkLookalikeAddress(
        beneficiaryAddress,
        uiPrefs: uiPrefs,
        latestTransactionsBloc: latestTransactionsBloc,
      );

      navigateTo(Tabs.plasma);
      final String displayFuseAmount = fuseAmount.addDecimals(
        kQsrCoin.decimals,
      );
      final String beneficiaryLabel = context.l10n.beneficiary;
      final bool? actionAccepted = await showDialogWithNoAndYesOptions(
        context: context,
        title: 'Fuse ${kQsrCoin.symbol} action',
        isBarrierDismissible: false,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Are you sure you want to fuse $displayFuseAmount '
              '${kQsrCoin.symbol} from $sourceAddress for address '
              '$beneficiaryAddress?',
            ),
            if (lookalike != null)
              _buildDeepLinkLookalikeWarning(
                match: lookalike,
                candidateAddress: beneficiaryAddress,
                candidateLabel: beneficiaryLabel,
              ),
          ],
        ),
      );
      if (!context.mounted || isSessionInvalid()) {
        return;
      }

      if (actionAccepted ?? false) {
        final FusePlasmaBloc fusePlasmaBloc =
            (createFusePlasmaBloc ??
            () => FusePlasmaBloc(
              accountBlockUtils: AccountBlockUtils(),
              zenon: zenon!,
              zenonAddressUtils: ZenonAddressUtils(),
            ))();
        trackTransientBloc(fusePlasmaBloc);
        fusePlasmaBloc.add(
          FusePlasmaRequested(
            beneficiaryAddress: beneficiaryAddress,
            amount: fuseAmount,
            fromAddress: Address.parse(sourceAddress),
          ),
        );
      }

    case 'sentinel':
      await notify(
        WalletNotification(
          title: 'Deploy Sentinel action detected',
          timestamp: DateTime.now().millisecondsSinceEpoch,
          details: 'Deep link: $redactedSummary',
          type: NotificationType.paymentReceived,
        ),
      );
      if (isSessionInvalid()) return;

      navigateTo(Tabs.sentinels);

    case 'pillar':
      await notify(
        WalletNotification(
          title: 'Deploy Pillar action detected',
          timestamp: DateTime.now().millisecondsSinceEpoch,
          details: 'Deep link: $redactedSummary',
          type: NotificationType.paymentReceived,
        ),
      );
      if (isSessionInvalid()) return;

      navigateTo(Tabs.pillars);

    default:
      await notify(
        WalletNotification(
          title: 'Incoming link detected',
          timestamp: DateTime.now().millisecondsSinceEpoch,
          details: 'Deep link: $redactedSummary',
          type: NotificationType.paymentReceived,
        ),
      );
  }
}

/// Builds the [MultiBlocProvider] list for [MainAppContainer].
@visibleForTesting
List<SingleChildWidget> buildMainAppContainerBlocProviders() =>
    <SingleChildWidget>[
      BlocProvider<LatestTransactionsBloc>.value(
        value: sl.get<LatestTransactionsBloc>(),
      ),
      BlocProvider<SendTransactionBloc>(create: (_) => SendTransactionBloc()),
      BlocProvider<MultipleBalanceBloc>.value(
        value: sl.get<MultipleBalanceBloc>(),
      ),
      BlocProvider<PendingTransactionsBloc>.value(
        value: sl.get<PendingTransactionsBloc>(),
      ),
      BlocProvider<PillarRewardsHistoryBloc>(
        create: (_) => PillarRewardsHistoryBloc(zenon: zenon!)
          ..add(FetchRequestData(address: Address.parse(kSelectedAddress!))),
      ),
      BlocProvider<SentinelRewardsHistoryBloc>(
        create: (_) => SentinelRewardsHistoryBloc(zenon: zenon!)
          ..add(FetchRequestData(address: Address.parse(kSelectedAddress!))),
      ),
      BlocProvider<StakingRewardsHistoryBloc>(
        create: (_) => StakingRewardsHistoryBloc(zenon: zenon!)
          ..add(FetchRequestData(address: Address.parse(kSelectedAddress!))),
      ),
      BlocProvider<PillarsByOwnerBloc>(
        create: (_) => PillarsByOwnerBloc(zenon: zenon!)
          ..add(FetchRequestData(address: Address.parse(kSelectedAddress!))),
      ),
      BlocProvider<AllTokensBloc>(
        create: (_) =>
            AllTokensBloc(zenon: zenon!)..add(const AllTokensRequested()),
      ),
      BlocProvider<DelegationStatsBloc>(
        create: (_) => DelegationStatsBloc(zenon: zenon!)
          ..add(FetchRequestData(address: Address.parse(kSelectedAddress!))),
      ),
    ];

/// Primary application shell hosting desktop tab navigation and global BLoCs.
class MainAppContainer extends StatefulWidget {
  /// Creates a [MainAppContainer].
  const MainAppContainer({
    super.key,
    this.redirectedFromWalletSuccess = false,
    @visibleForTesting this.autoLockElapsed,
    @visibleForTesting this.htlcCheckTimeout,
    @visibleForTesting this.mobileResumeNow,
  });

  /// Whether navigation arrived immediately after wallet onboarding succeeded.
  final bool redirectedFromWalletSuccess;

  /// Optional monotonic elapsed-time override for deterministic auto-lock
  /// deadline testing.
  @visibleForTesting
  final Duration Function()? autoLockElapsed;

  /// Optional timeout override for the auto-lock HTLC swap check.
  @visibleForTesting
  final Duration? htlcCheckTimeout;

  /// Optional wall-clock override for deterministic mobile background-resume
  /// auto-lock testing.
  @visibleForTesting
  final DateTime Function()? mobileResumeNow;

  /// Named route identifier for [MainAppContainer].
  static const String route = 'main-app-container';

  @override
  State<MainAppContainer> createState() => _MainAppContainerState();
}

class _MainAppContainerState extends State<MainAppContainer>
    with
        TickerProviderStateMixin,
        ClipboardListener,
        WindowListener,
        WidgetsBindingObserver {
  static final NumberFormat _momentumFormat = NumberFormat.decimalPattern();
  late StreamSubscription<WalletLockState> _lockBlockStreamSubscription;
  StreamSubscription<Uri>? _incomingLinkSubscription;
  late LockBloc _lockBloc;
  late final PlatformCapabilities _capabilities = platformCapabilities;
  late final HostWindowService _hostWindowService = resolveHostWindowService(
    capabilities: _capabilities,
  );
  late final MobilePrivacyScreenService _privacyScreenService =
      resolveMobilePrivacyScreenService(capabilities: _capabilities);

  static const Duration _defaultHtlcCheckTimeout = Duration(seconds: 8);

  Timer? _navigateToLockTimer;
  final Stopwatch _autoLockStopwatch = Stopwatch()..start();
  Duration? _lastActivityElapsed;
  Duration? _autoLockInterval;
  bool _hadActivitySinceSchedule = false;
  DateTime? _backgroundedAt;
  bool _hasBackgroundResumeHold = false;
  TabController? _tabController;
  AppUiPreferencesNotifier? _uiPrefsNotifier;
  bool _initialUriIsHandled = false;
  final ValueNotifier<bool> _notificationsDrawerOpen = ValueNotifier<bool>(
    false,
  );
  final ValueNotifier<bool> _hasUnreadNotifications = ValueNotifier<bool>(
    false,
  );
  late final ValueNotifier<Tabs> _currentTabNotifier;
  late final ValueNotifier<bool> _isOnLockScreenNotifier;
  late final Listenable _railListenable;
  Map<ShortcutActivator, VoidCallback>? _cachedUnlockedShortcuts;
  String? _lastHandledDeepLinkUri;
  DateTime? _lastHandledDeepLinkAt;
  String? _lastInitializedWalletPath;
  int _walletSessionVersion = 0;
  int _deepLinkSessionEpoch = 0;
  final List<BlocBase<dynamic>> _transientDeepLinkBlocs = <BlocBase<dynamic>>[];
  int _lastReadNotificationRevision = 0;

  final AppLinks _appLinks = AppLinks();
  final ShellNavigationController _shellNavigation =
      ShellNavigationController();
  final NodeSyncStatusCubit _nodeSyncStatusCubit = NodeSyncStatusCubit(
    syncMonitor: sl<NodeSyncMonitor>(),
    zenon: zenon!,
  );

  @override
  void initState() {
    WidgetsBinding.instance.addObserver(this);
    if (_capabilities.supportsClipboardWatcher) {
      clipboardWatcher.addListener(this);
    }
    _hostWindowService.addWindowListener(this);

    ClipboardUtils.toggleClipboardWatcherStatus(capabilities: _capabilities);

    _initTabController();
    _shellNavigation.rootHandlesSendCompletion = true;
    _shellNavigation.transferRequest.addListener(
      _onTransferNavigationRequested,
    );
    kCurrentPage = kWalletInitCompleted ? Tabs.dashboard : Tabs.lock;
    if (kWalletInitCompleted) {
      _lastInitializedWalletPath = kWalletPath;
      // After onboarding the shell opens without going through the lock
      // screen, so `_afterAppInitCallback` does not start the sync polling.
      unawaited(_nodeSyncStatusCubit.fetchDataPeriodically());
      requestInitialTransactionsForAddress(
        kSelectedAddress,
        reset: widget.redirectedFromWalletSuccess,
      );
      if (widget.redirectedFromWalletSuccess) {
        _requestInitialBalancesForActiveWallet();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            _notifySelectedAddressChanged(kSelectedAddress);
          }
        });
      }
    }
    _initLockBlock();
    _handleIncomingLinks();
    // On mobile, app_links' uriLinkStream already emits the initial cold-start
    // link, so calling getInitialLink() as well would handle the URI twice.
    if (kIsWeb || _capabilities.isLinux) {
      unawaited(_handleInitialUri());
    }
    if (sl.isRegistered<InFlightTxTracker>()) {
      sl<InFlightTxTracker>().onAnyConfirmed = _onInFlightTxConfirmed;
    }

    super.initState();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_capabilities.isMobile) {
      return;
    }
    final DateTime now = (widget.mobileResumeNow ?? DateTime.now)();
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _backgroundedAt ??= now;
      if (!_hasBackgroundResumeHold && !_isWalletLocked()) {
        _hasBackgroundResumeHold = true;
        _privacyScreenService.markResumeEvaluationPending();
      }
    } else if (state == AppLifecycleState.resumed) {
      final DateTime? backgroundedAt = _backgroundedAt;
      final DateTime resumedAt = now;
      _backgroundedAt = null;
      bool acquiredHold = _hasBackgroundResumeHold;
      _hasBackgroundResumeHold = false;
      if (!acquiredHold && backgroundedAt != null && !_isWalletLocked()) {
        acquiredHold = true;
        _privacyScreenService.markResumeEvaluationPending();
      }
      unawaited(
        _handleMobileResume(
          backgroundedAt: backgroundedAt,
          resumedAt: resumedAt,
          acquiredHold: acquiredHold,
        ),
      );
    }
  }

  Future<void> _handleMobileResume({
    required DateTime? backgroundedAt,
    required DateTime resumedAt,
    required bool acquiredHold,
  }) async {
    bool holdReleased = !acquiredHold;
    void releaseHoldOnce() {
      if (!holdReleased) {
        holdReleased = true;
        _privacyScreenService.completeResumeEvaluation();
      }
    }

    bool deferredCurtainRelease = false;
    try {
      if (!mounted) {
        return;
      }
      final int autoLockMinutes = effectiveMobileAutoLockMinutes(
        kAutoLockWalletMinutes,
      );
      bool hasActiveIncomingSwaps = false;
      if (sl.isRegistered<HtlcSwapSyncService>()) {
        try {
          hasActiveIncomingSwaps = await sl<HtlcSwapSyncService>()
              .hasActiveIncomingSwaps()
              .timeout(widget.htlcCheckTimeout ?? _defaultHtlcCheckTimeout);
        } on Object catch (error, stackTrace) {
          Logger('MainAppContainer').log(
            Level.WARNING,
            'Mobile resume HTLC swap check failed or timed out; '
            'failing closed to lock',
            error,
            stackTrace,
          );
        }
      }
      if (!mounted) {
        return;
      }
      final bool shouldLock = shouldAutoLockOnAppResume(
        backgroundedAt: backgroundedAt,
        resumedAt: resumedAt,
        autoLockMinutes: autoLockMinutes,
        isWalletLocked: _isWalletLocked(),
        hasActiveIncomingSwaps: hasActiveIncomingSwaps,
      );
      if (shouldLock) {
        _lockBloc.add(const LockNavigateToLockRequested());
        if (!holdReleased) {
          deferredCurtainRelease = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            releaseHoldOnce();
          });
        }
        return;
      }
      releaseHoldOnce();
      if (!_isWalletLocked()) {
        await NodeUtils.reconnectWebSocketIfNeeded();
        if (mounted && !_isWalletLocked()) {
          _refreshCurrentData();
        }
      }
    } finally {
      if (!deferredCurtainRelease) {
        releaseHoldOnce();
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    AppUiPreferencesNotifier? uiPrefs;
    try {
      uiPrefs = Provider.of<AppUiPreferencesNotifier>(context, listen: false);
    } on Object {
      uiPrefs = null;
    }
    if (!identical(uiPrefs, _uiPrefsNotifier)) {
      _uiPrefsNotifier?.removeListener(_syncAutoUpdateChecks);
      _uiPrefsNotifier = uiPrefs;
      _uiPrefsNotifier?.addListener(_syncAutoUpdateChecks);
    }
    _syncAutoUpdateChecks();
  }

  void _syncAutoUpdateChecks() {
    if (!sl.isRegistered<ReleaseUpdateService>()) {
      return;
    }
    final ReleaseUpdateService updates = sl<ReleaseUpdateService>();
    if (_uiPrefsNotifier?.autoCheckUpdates ?? false) {
      updates.startPeriodicChecks();
    } else {
      updates.stopPeriodicChecks();
    }
  }

  void _onInFlightTxConfirmed(InFlightTx confirmed) {
    if (!mounted || _isWalletLocked()) {
      return;
    }
    _refreshCurrentData();
    if (sl.isRegistered<NotificationsBloc>() &&
        confirmed.momentumHeight != null &&
        context.mounted) {
      final String heightStr = _momentumFormat.format(confirmed.momentumHeight);
      final String recipientLabel = (confirmed.recipientLabel ?? '').isNotEmpty
          ? confirmed.recipientLabel!
          : (confirmed.recipientAddress != null &&
                    confirmed.recipientAddress!.isNotEmpty
                ? ZenonAddressUtils.getLabel(confirmed.recipientAddress!)
                : '');
      final String headline =
          confirmed.amountDisplay != null &&
              confirmed.symbol != null &&
              recipientLabel.isNotEmpty
          ? context.l10n.sentDetails(
              confirmed.amountDisplay!,
              recipientLabel,
              ZenonAddressUtils.getLabel(confirmed.fromAddress),
              confirmed.symbol!,
            )
          : confirmed.label;
      unawaited(
        sl<NotificationsBloc>().addNotification(
          WalletNotification(
            title: headline,
            details: context.l10n.confirmedInMomentum(heightStr),
            timestamp: DateTime.now().millisecondsSinceEpoch,
            type: NotificationType.paymentSent,
          ),
        ),
      );
    }
  }

  void _onRootSendStateChanged(
    BuildContext context,
    AppUiPreferencesNotifier uiPrefs,
    SendTransactionState state,
  ) {
    handleRootSendStateChanged(
      context: context,
      shellNavigation: _shellNavigation,
      uiPrefs: uiPrefs,
      state: state,
      tracker: sl.isRegistered<InFlightTxTracker>()
          ? sl<InFlightTxTracker>()
          : null,
      notificationsBloc: sl.isRegistered<NotificationsBloc>()
          ? sl<NotificationsBloc>()
          : null,
      isWalletLocked: _isWalletLocked(),
    );
  }

  bool _hasPendingApprovals() {
    if (!sl.isRegistered<IWeb3WalletService>()) {
      return false;
    }
    try {
      final IWeb3WalletService wc = sl<IWeb3WalletService>();
      return wc.getPendingSessionRequests().isNotEmpty ||
          wc.getPendingSessionProposals().isNotEmpty;
    } on Object {
      return false;
    }
  }

  void _openNotificationsDrawer() {
    if (!mounted) {
      return;
    }
    final int currentRev = sl.isRegistered<NotificationsBloc>()
        ? sl<NotificationsBloc>().state.revision
        : _lastReadNotificationRevision;
    _lastReadNotificationRevision = currentRev;
    _hasUnreadNotifications.value = false;
    _notificationsDrawerOpen.value = true;
  }

  void _closeNotificationsDrawer() {
    if (!mounted || !_notificationsDrawerOpen.value) {
      return;
    }
    _notificationsDrawerOpen.value = false;
  }

  @override
  Widget build(BuildContext context) {
    final Widget shellTree = ValueListenableBuilder<bool>(
      valueListenable: _isOnLockScreenNotifier,
      builder: (BuildContext innerContext, bool isOnLockScreen, _) {
        if (isOnLockScreen) {
          // Render Lock screen full-window without the navigation rail or an
          // eager SendTransactionBloc listener (Screens 40–42).
          return Scaffold(
            backgroundColor: innerContext.syriusTheme.shellBackground,
            body: LockTabChild(_mainLockCallback, _afterAppInitCallback),
          );
        }
        return BlocListener<SendTransactionBloc, SendTransactionState>(
          listenWhen: (SendTransactionState prev, SendTransactionState curr) =>
              prev.status != curr.status ||
              prev.requestId != curr.requestId ||
              prev.data?.hash != curr.data?.hash,
          listener: (BuildContext ctx, SendTransactionState sendState) =>
              _onRootSendStateChanged(
                ctx,
                ctx.read<AppUiPreferencesNotifier>(),
                sendState,
              ),
          child: CallbackShortcuts(
            bindings: _getUnlockedKeyboardShortcuts(),
            child: Focus(
              autofocus: true,
              child: Scaffold(
                backgroundColor: innerContext.syriusTheme.shellBackground,
                body: _buildUnlockedShellBody(innerContext),
              ),
            ),
          ),
        );
      },
    );

    return MultiBlocProvider(
      key: ValueKey<int>(_walletSessionVersion),
      providers: <SingleChildWidget>[
        ...buildMainAppContainerBlocProviders(),
        BlocProvider<NodeSyncStatusCubit>.value(value: _nodeSyncStatusCubit),
        Provider<ShellNavigationController>.value(value: _shellNavigation),
      ],
      child: Selector<TextScalingNotifier, double>(
        selector: (BuildContext ctx, TextScalingNotifier notifier) =>
            notifier.getTextScaleFactor(ctx),
        child: shellTree,
        builder: (BuildContext ctx, double textScaleFactor, Widget? child) =>
            MediaQuery(
              data: MediaQuery.of(
                ctx,
              ).copyWith(textScaler: TextScaler.linear(textScaleFactor)),
              child: child!,
            ),
      ),
    );
  }

  void _toggleHideBalancesFromShortcut() {
    if (!mounted || _isWalletLocked()) {
      return;
    }
    context.read<AppUiPreferencesNotifier>().toggleHideBalances();
  }

  Map<ShortcutActivator, VoidCallback> _getUnlockedKeyboardShortcuts() {
    final Map<ShortcutActivator, VoidCallback>? cached =
        _cachedUnlockedShortcuts;
    if (cached != null) {
      return cached;
    }
    final Map<ShortcutActivator, VoidCallback> bindings =
        <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.escape):
              _closeNotificationsDrawer,
        };

    void bindCtrlAndCmd(LogicalKeyboardKey key, VoidCallback action) {
      bindings[SingleActivator(key, control: true)] = action;
      bindings[SingleActivator(key, meta: true)] = action;
    }

    bindCtrlAndCmd(LogicalKeyboardKey.keyK, () {
      if (mounted) {
        unawaited(_openQuickNav(context));
      }
    });
    bindCtrlAndCmd(
      LogicalKeyboardKey.digit1,
      () => _navigateFromShortcut(Tabs.dashboard),
    );
    bindCtrlAndCmd(
      LogicalKeyboardKey.digit2,
      () => _navigateFromShortcut(Tabs.transfer),
    );
    bindCtrlAndCmd(
      LogicalKeyboardKey.digit3,
      () => _navigateFromShortcut(Tabs.staking),
    );
    bindCtrlAndCmd(
      LogicalKeyboardKey.digit4,
      () => _navigateFromShortcut(Tabs.pillars),
    );
    bindCtrlAndCmd(
      LogicalKeyboardKey.digit5,
      () => _navigateFromShortcut(Tabs.plasma),
    );
    bindCtrlAndCmd(
      LogicalKeyboardKey.digit6,
      () => _navigateFromShortcut(Tabs.tokens),
    );
    bindCtrlAndCmd(
      LogicalKeyboardKey.digit7,
      () => _navigateFromShortcut(Tabs.p2pSwap),
    );
    bindCtrlAndCmd(
      LogicalKeyboardKey.digit8,
      () => _navigateFromShortcut(Tabs.accelerator),
    );
    bindCtrlAndCmd(
      LogicalKeyboardKey.comma,
      () => _navigateFromShortcut(Tabs.settings),
    );
    bindings[hideBalancesShortcutActivator()] = _toggleHideBalancesFromShortcut;
    bindCtrlAndCmd(LogicalKeyboardKey.keyL, _lockNow);
    bindCtrlAndCmd(LogicalKeyboardKey.keyR, _refreshCurrentData);

    _cachedUnlockedShortcuts = bindings;
    return bindings;
  }

  void _navigateFromShortcut(Tabs target) {
    if (!mounted || _isWalletLocked()) {
      return;
    }
    _closeNotificationsDrawer();
    _navigateTo(target);
  }

  bool _isOnLockScreen() {
    if (_tabController == null) {
      return !kWalletInitCompleted;
    }
    return kTabs[_tabController!.index] == Tabs.lock;
  }

  Widget _buildUnlockedShellBody(BuildContext context) {
    if (_capabilities.isMobile) {
      return Selector<AppUiPreferencesNotifier, String>(
        selector: (_, AppUiPreferencesNotifier prefs) => prefs.selectedExplorer,
        builder: (_, String selectedExplorer, _) =>
            ValueListenableBuilder<NodeConnectionSnapshot>(
              valueListenable: NodeUtils.connectionStateListenable,
              builder: (_, NodeConnectionSnapshot snapshot, _) =>
                  MobileAppShell(
                    network: WalletNetwork.zenon(
                      rpcUrl: snapshot.currentNode ?? kCurrentNode ?? '',
                      chainIdentifier:
                          snapshot.connectedNodeChainId ??
                          kNodeChainId ??
                          snapshot.clientChainId,
                      explorerUrl: selectedExplorer,
                    ),
                    onLockPressed: _lockNow,
                    onRefreshRequested: _refreshCurrentDataAsync,
                    onScopedRefreshRequested: (String? activityAddress) =>
                        _refreshCurrentDataAsync(
                          activityAddressOverride: activityAddress,
                        ),
                    onNodeChanged: () =>
                        unawaited(_nodeSyncStatusCubit.resetForNodeSwitch()),
                    onChangeAutoLockTime: _onChangeAutoLockTime,
                    mobilePrivacyScreenService: _privacyScreenService,
                  ),
            ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          BlocConsumer<NotificationsBloc, NotificationsState>(
            listenWhen: (NotificationsState prev, NotificationsState curr) =>
                curr.revision > prev.revision && curr.hasActiveNotification,
            listener: (_, NotificationsState state) {
              if (!_notificationsDrawerOpen.value &&
                  state.revision > _lastReadNotificationRevision &&
                  !_hasUnreadNotifications.value) {
                _hasUnreadNotifications.value = true;
              }
            },
            builder: (_, NotificationsState nState) {
              return Selector<AppUiPreferencesNotifier, bool>(
                selector: (_, AppUiPreferencesNotifier prefs) =>
                    prefs.sidebarExpanded,
                builder: (BuildContext ctx, bool sidebarExpanded, _) {
                  return AnimatedBuilder(
                    animation: _railListenable,
                    builder: (_, _) {
                      final bool drawerOpen = _notificationsDrawerOpen.value;
                      final bool showDot =
                          !drawerOpen &&
                          (_hasUnreadNotifications.value ||
                              nState.revision > _lastReadNotificationRevision ||
                              _hasPendingApprovals());
                      return SyriusNavigationRail(
                        activeTab: _currentTabNotifier.value,
                        isExpanded: sidebarExpanded,
                        hasUnreadNotifications: showDot,
                        isNotificationsOpen: drawerOpen,
                        onToggleExpanded: ctx
                            .read<AppUiPreferencesNotifier>()
                            .toggleSidebarExpanded,
                        onTabSelected: (Tabs target) {
                          _closeNotificationsDrawer();
                          _navigateTo(target);
                        },
                        onNotificationsPressed: () {
                          if (_notificationsDrawerOpen.value) {
                            _closeNotificationsDrawer();
                          } else {
                            _openNotificationsDrawer();
                          }
                        },
                        onLockPressed: _lockNow,
                      );
                    },
                  );
                },
              );
            },
          ),
          Expanded(
            child: Stack(
              children: <Widget>[
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(4, 0, 16, 12),
                        child: _getCurrentPageContainer(),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 0, 16, 14),
                      child: SyriusStatusStrip(
                        onNodePressed: () {
                          _closeNotificationsDrawer();
                          _shellNavigation.requestSettingsSection(
                            SettingsSection.node,
                          );
                          _navigateTo(Tabs.settings);
                        },
                        onQuickNavPressed: () =>
                            unawaited(_openQuickNav(context)),
                        onUpdatePressed: () {
                          _closeNotificationsDrawer();
                          _shellNavigation.requestSettingsSection(
                            SettingsSection.about,
                          );
                          _navigateTo(Tabs.settings);
                        },
                      ),
                    ),
                  ],
                ),
                Positioned.fill(
                  child: ValueListenableBuilder<bool>(
                    valueListenable: _notificationsDrawerOpen,
                    child: NotificationWidget(
                      floating: true,
                      onSeeMorePressed: _openNotificationsDrawer,
                      popBeforeSeeMoreIsPressed: false,
                    ),
                    builder: (_, bool drawerOpen, Widget? floatingNotif) =>
                        Stack(
                          children: <Widget>[
                            if (drawerOpen) ...<Widget>[
                              Positioned.fill(
                                child: GestureDetector(
                                  onTap: _closeNotificationsDrawer,
                                  child: ColoredBox(
                                    color: Colors.black.withValues(alpha: 0.25),
                                  ),
                                ),
                              ),
                              Positioned(
                                top: 0,
                                bottom: 0,
                                right: 0,
                                child: SyriusNotificationDrawer(
                                  onClose: _closeNotificationsDrawer,
                                  onOpenAppsSettings: () {
                                    _shellNavigation.requestSettingsSection(
                                      SettingsSection.apps,
                                    );
                                    _navigateTo(Tabs.settings);
                                  },
                                ),
                              ),
                            ],
                            AnimatedPositioned(
                              duration: const Duration(milliseconds: 220),
                              curve: const Cubic(0.2, 0.8, 0.2, 1),
                              top: 12,
                              right: drawerOpen ? 404 : 24,
                              child: floatingNotif!,
                            ),
                          ],
                        ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _lockNow() {
    _closeNotificationsDrawer();
    unawaited(_onNavigateToLock());
    _navigateTo(Tabs.lock);
  }

  Future<void> _refreshCurrentDataAsync({
    String? activityAddressOverride,
  }) async {
    await NodeUtils.reconnectWebSocketIfNeeded();
    _refreshCurrentData(activityAddressOverride: activityAddressOverride);
  }

  void _onDesktopNodeChanged() {
    _refreshCurrentData();
    _navigateTo(Tabs.dashboard);
  }

  void _refreshCurrentData({String? activityAddressOverride}) {
    if (_isWalletLocked()) {
      return;
    }
    if (_shellNavigation.dashboardAllAddressesFilter.value) {
      if (sl.isRegistered<LatestTransactionsBloc>()) {
        final LatestTransactionsBloc latestTransactionsBloc = sl
            .get<LatestTransactionsBloc>();
        if (!latestTransactionsBloc.isClosed) {
          latestTransactionsBloc.add(const InfiniteListRefreshRequested());
        }
      }
      if (kSelectedAddress != null &&
          kSelectedAddress!.isNotEmpty &&
          sl.isRegistered<PendingTransactionsBloc>()) {
        final PendingTransactionsBloc pendingTransactionsBloc = sl
            .get<PendingTransactionsBloc>();
        if (!pendingTransactionsBloc.isClosed) {
          pendingTransactionsBloc.add(
            InfiniteListRequested(address: Address.parse(kSelectedAddress!)),
          );
        }
      }
      if (sl.isRegistered<PlasmaStatsBloc>() &&
          kDefaultAddressList.isNotEmpty) {
        final PlasmaStatsBloc plasmaBloc = sl<PlasmaStatsBloc>();
        if (!plasmaBloc.isClosed) {
          plasmaBloc.add(const InfiniteListRefreshRequested());
        }
      }
    } else {
      final String? targetAddress =
          (activityAddressOverride != null &&
              activityAddressOverride.isNotEmpty)
          ? activityAddressOverride
          : kSelectedAddress;
      if (targetAddress != null && targetAddress.isNotEmpty) {
        requestInitialTransactionsForAddress(targetAddress);
      }
    }
    if (sl.isRegistered<MultipleBalanceBloc>() &&
        kDefaultAddressList.isNotEmpty) {
      sl<MultipleBalanceBloc>().add(
        MultipleBalanceFetch(
          addresses: kDefaultAddressList.whereType<String>().toList(),
        ),
      );
    }
  }

  Future<void> _openQuickNav(BuildContext context) async {
    if (_isWalletLocked()) {
      return;
    }
    final AppUiPreferencesNotifier uiPrefs = context
        .read<AppUiPreferencesNotifier>();
    final List<QuickNavCommand> commands = buildDefaultQuickNavCommands(
      context: context,
      contacts: uiPrefs.contacts,
    );
    final QuickNavCommand? selected = await showSyriusQuickNavDialog(
      context: context,
      commands: commands,
    );
    if (!mounted ||
        selected == null ||
        _isOnLockScreen() ||
        _isWalletLocked()) {
      return;
    }
    if (selected.id == 'action_toggle_privacy') {
      uiPrefs.toggleHideBalances();
      return;
    }
    if (selected.id == 'action_delete_cache') {
      _shellNavigation.requestSettingsSection(SettingsSection.wallet);
      _navigateTo(Tabs.settings);
      return;
    }
    if (selected.address != null) {
      _shellNavigation.requestTransfer(
        mode: TransferMode.send,
        recipientAddress: selected.address,
      );
      _navigateTo(Tabs.transfer);
      return;
    }
    if (selected.tab == Tabs.lock) {
      _lockNow();
      return;
    }
    if (selected.tab != null) {
      _navigateTo(selected.tab!);
    }
  }

  Future<void> _onNavigateToLock() async {
    InitUtils.invalidateWalletSessionGeneration();
    _deepLinkSessionEpoch += 1;
    _shellNavigation
      ..clearTransferRequest()
      ..clearPendingSend();
    _shellNavigation.dashboardAllAddressesFilter.value = false;
    if (sl.isRegistered<InFlightTxTracker>()) {
      sl<InFlightTxTracker>().clear();
    }
    final WalletFile? walletFile = kWalletFile;
    kWalletFile = null;
    _cancelAutoLockTimer();
    if (sl.isRegistered<IWeb3WalletService>()) {
      try {
        await sl<IWeb3WalletService>().lockWalletSession();
      } on Object {
        // Best-effort WalletConnect lock teardown.
      }
    }
    if (walletFile != null) {
      await walletFile.close();
    }
  }

  bool _isWalletLocked() {
    return _isOnLockScreen() || kWalletFile == null;
  }

  Widget _getCurrentPageContainer() {
    return TabBarView(
      physics: const NeverScrollableScrollPhysics(),
      controller: _tabController,
      children: <Widget>[
        DashboardTabChild(changePage: _navigateTo),
        const TransferTabChild(),
        PillarsTabChild(
          onStepperNotificationSeeMorePressed: _openNotificationsDrawer,
        ),
        SentinelsTabChild(
          onStepperNotificationSeeMorePressed: _openNotificationsDrawer,
        ),
        const StakingTabChild(),
        const PlasmaTabChild(),
        TokensTabChild(
          onStepperNotificationSeeMorePressed: _openNotificationsDrawer,
        ),
        const P2pSwapTabChild(),
        if (kWcProjectId.isNotEmpty) const SizedBox(),
        AcceleratorTabChild(
          onStepperNotificationSeeMorePressed: _openNotificationsDrawer,
        ),
        const SizedBox(),
        const SizedBox(),
        SettingsTabChild(
          _onChangeAutoLockTime,
          onStepperNotificationSeeMorePressed: _openNotificationsDrawer,
          onNodeChangedCallback: _onDesktopNodeChanged,
        ),
        const SizedBox(),
        const SizedBox(),
        LockTabChild(_mainLockCallback, _afterAppInitCallback),
      ],
    );
  }

  Future<void> _mainLockCallback(String password) async {
    _startAutoLockTimer(forceActive: true);
    if (kLastWalletConnectUriNotifier.value != null) {
      _navigateTo(Tabs.walletConnect);
    } else {
      _lockBloc.add(const LockNavigateToPreviousTabRequested());
    }
  }

  @override
  void dispose() {
    if (_hasBackgroundResumeHold) {
      _hasBackgroundResumeHold = false;
      _privacyScreenService.completeResumeEvaluation();
    }
    WidgetsBinding.instance.removeObserver(this);
    if (_capabilities.supportsClipboardWatcher) {
      clipboardWatcher.removeListener(this);
    }
    _uiPrefsNotifier?.removeListener(_syncAutoUpdateChecks);
    _hostWindowService.removeWindowListener(this);
    _shellNavigation.transferRequest.removeListener(
      _onTransferNavigationRequested,
    );
    if (sl.isRegistered<InFlightTxTracker>() &&
        sl<InFlightTxTracker>().onAnyConfirmed == _onInFlightTxConfirmed) {
      sl<InFlightTxTracker>().onAnyConfirmed = null;
    }
    unawaited(_nodeSyncStatusCubit.close());
    for (final BlocBase<dynamic> bloc in _transientDeepLinkBlocs) {
      unawaited(bloc.close());
    }
    _transientDeepLinkBlocs.clear();
    _shellNavigation.dispose();
    _cancelAutoLockTimer();
    unawaited(_lockBlockStreamSubscription.cancel());
    unawaited(_incomingLinkSubscription?.cancel());
    _notificationsDrawerOpen.dispose();
    _hasUnreadNotifications.dispose();
    _currentTabNotifier.dispose();
    _isOnLockScreenNotifier.dispose();
    _tabController?.dispose();
    super.dispose();
  }

  Future<void> _onChangeAutoLockTime() async {
    final int minutes = _capabilities.isMobile
        ? effectiveMobileAutoLockMinutes(kAutoLockWalletMinutes)
        : (kAutoLockWalletMinutes ?? kAutoLockWalletDefaultIntervalMinutes);
    await sl.get<NotificationsBloc>().addNotification(
      WalletNotification(
        title: 'Auto-lock interval changed successfully',
        details: minutes <= 0
            ? 'Auto-lock timer disabled (locks on close).'
            : 'Auto-lock interval changed successfully to $minutes minutes.',
        timestamp: DateTime.now().millisecondsSinceEpoch,
        type: NotificationType.autoLockIntervalChanged,
      ),
    );
    _lockBloc.add(const LockTimerResetRequested());
  }

  void _requestInitialBalancesForActiveWallet() {
    if (sl.isRegistered<MultipleBalanceBloc>() &&
        kDefaultAddressList.isNotEmpty) {
      final MultipleBalanceBloc balanceBloc = sl<MultipleBalanceBloc>();
      if (!balanceBloc.isClosed) {
        balanceBloc.add(
          MultipleBalanceFetch(
            addresses: kDefaultAddressList.whereType<String>().toList(),
          ),
        );
      }
    }
  }

  void _notifySelectedAddressChanged(String? address) {
    if (!mounted || address == null || address.isEmpty) {
      return;
    }
    try {
      context.read<SelectedAddressNotifier>().changeSelectedAddress(address);
    } on Object {
      // SelectedAddressNotifier or WalletConnect service may be absent in
      // tests.
    }
  }

  void _afterAppInitCallback() {
    unawaited(_nodeSyncStatusCubit.fetchDataPeriodically());
    final bool walletChanged =
        _lastInitializedWalletPath != null &&
        !WalletUtils.isSameWalletPath(
          _lastInitializedWalletPath,
          kWalletPath,
          capabilities: _capabilities,
        );
    _lastInitializedWalletPath = kWalletPath;
    _deepLinkSessionEpoch += 1;
    if (walletChanged && mounted) {
      setState(() {
        _walletSessionVersion += 1;
      });
    }
    _notifySelectedAddressChanged(kSelectedAddress);
    requestInitialTransactionsForAddress(
      kSelectedAddress,
      reset: walletChanged,
    );
    _startAutoLockTimer(forceActive: true);
    if (kLastWalletConnectUriNotifier.value != null) {
      _navigateTo(Tabs.walletConnect);
    } else {
      _lockBloc.add(const LockNavigateToDashboardRequested());
    }
  }

  void _onTransferNavigationRequested() {
    if (_shellNavigation.transferRequest.value.nonce <= 0 ||
        !mounted ||
        _isWalletLocked()) {
      return;
    }
    _navigateTo(Tabs.transfer);
  }

  int _getTabChildIndex(Tabs page) => kTabs.indexOf(page);

  void _syncTabNotifiers(Tabs tab) {
    if (kCurrentPage != tab) {
      kCurrentPage = tab;
    }
    if (_currentTabNotifier.value != tab) {
      _currentTabNotifier.value = tab;
    }
    final bool isLock = tab == Tabs.lock;
    if (_isOnLockScreenNotifier.value != isLock) {
      _isOnLockScreenNotifier.value = isLock;
    }
  }

  void _navigateTo(Tabs page) {
    if (page == Tabs.notifications) {
      _openNotificationsDrawer();
      return;
    }
    Tabs target = page;
    if (target == Tabs.walletConnect) {
      _shellNavigation.requestSettingsSection(SettingsSection.apps);
      target = Tabs.settings;
    } else if (target == Tabs.help) {
      _shellNavigation.requestSettingsSection(SettingsSection.about);
      target = Tabs.settings;
    }
    if (kCurrentPage != target) {
      _syncTabNotifiers(target);
      _tabController!.animateTo(kTabs.indexOf(target));
    }
  }

  void _initTabController() {
    final int initialIndex = kWalletInitCompleted ? 0 : kTabs.length - 1;
    _tabController = TabController(
      initialIndex: initialIndex,
      length: kTabs.length,
      vsync: this,
    );
    final Tabs initialTab = kTabs[initialIndex];
    _currentTabNotifier = ValueNotifier<Tabs>(initialTab);
    _isOnLockScreenNotifier = ValueNotifier<bool>(initialTab == Tabs.lock);
    _railListenable = Listenable.merge(<Listenable>[
      _currentTabNotifier,
      _notificationsDrawerOpen,
      _hasUnreadNotifications,
    ]);

    _tabController!.addListener(() {
      if (kDisabledTabs.contains(kTabs[_tabController!.index])) {
        final int index = _tabController!.previousIndex;
        _tabController!.index = index;
        _syncTabNotifiers(kTabs[index]);
      } else {
        _syncTabNotifiers(kTabs[_tabController!.index]);
      }
    });
  }

  void _initLockBlock() {
    _lockBloc = context.read<LockBloc>();
    _lockBlockStreamSubscription = _lockBloc.stream.listen((
      WalletLockState state,
    ) {
      switch (state.action) {
        case LockAction.initial:
          break;
        case LockAction.countDown:
          if (kCurrentPage != Tabs.lock) {
            _startAutoLockTimer();
          }
        case LockAction.navigateToDashboard:
          _tabController!.animateTo(_getTabChildIndex(Tabs.dashboard));
        case LockAction.navigateToLock:
          if (mounted && Navigator.of(context).canPop()) {
            Navigator.popUntil(
              context,
              ModalRoute.withName(MainAppContainer.route),
            );
          }
          unawaited(_onNavigateToLock());
          _tabController!.animateTo(_getTabChildIndex(Tabs.lock));
        case LockAction.resetTimer:
          _resetAutoLockTimerOnActivity();
        case LockAction.navigateToPreviousTab:
          _tabController!.animateTo(_tabController!.previousIndex);
      }
    });
    if (widget.redirectedFromWalletSuccess) {
      _lockBloc.add(const LockCountDownRequested());
    }
  }

  Duration? _resolveAutoLockDuration() {
    final int minutes = _capabilities.isMobile
        ? effectiveMobileAutoLockMinutes(kAutoLockWalletMinutes)
        : (kAutoLockWalletMinutes ?? kAutoLockWalletDefaultIntervalMinutes);
    if (minutes <= 0) {
      return null;
    }
    return Duration(minutes: minutes);
  }

  void _cancelAutoLockTimer() {
    _navigateToLockTimer?.cancel();
    _navigateToLockTimer = null;
    _autoLockInterval = null;
    _lastActivityElapsed = null;
    _hadActivitySinceSchedule = false;
  }

  Duration _elapsedMonotonic() =>
      widget.autoLockElapsed?.call() ?? _autoLockStopwatch.elapsed;

  void _startAutoLockTimer({bool forceActive = false}) {
    _cancelAutoLockTimer();
    if (!forceActive && _isOnLockScreen()) {
      return;
    }
    final Duration? interval = _resolveAutoLockDuration();
    if (interval == null) {
      return;
    }
    _lastActivityElapsed = _elapsedMonotonic();
    _hadActivitySinceSchedule = false;
    _scheduleAutoLockOneShot(interval, interval: interval);
  }

  void _resetAutoLockTimerOnActivity() {
    if (_isOnLockScreen()) {
      _cancelAutoLockTimer();
      return;
    }
    final Duration? interval = _resolveAutoLockDuration();
    if (interval == null) {
      _cancelAutoLockTimer();
      return;
    }
    _lastActivityElapsed = _elapsedMonotonic();
    final Timer? existing = _navigateToLockTimer;
    if (existing != null &&
        existing.isActive &&
        _autoLockInterval == interval) {
      _hadActivitySinceSchedule = true;
      return;
    }
    existing?.cancel();
    _hadActivitySinceSchedule = false;
    _scheduleAutoLockOneShot(interval, interval: interval);
  }

  void _scheduleAutoLockOneShot(Duration delay, {required Duration interval}) {
    _autoLockInterval = interval;
    _hadActivitySinceSchedule = false;
    late final Timer timer;
    timer = Timer(delay, () {
      unawaited(_onAutoLockDeadlineReached(timer));
    });
    _navigateToLockTimer = timer;
  }

  Future<void> _onAutoLockDeadlineReached(Timer firedTimer) async {
    if (!mounted || !identical(_navigateToLockTimer, firedTimer)) {
      return;
    }
    if (kCurrentPage == Tabs.lock) {
      _cancelAutoLockTimer();
      return;
    }
    final Duration? interval = _resolveAutoLockDuration();
    if (interval == null) {
      _cancelAutoLockTimer();
      return;
    }
    if (_hadActivitySinceSchedule) {
      final Duration nowElapsed = _elapsedMonotonic();
      final Duration lastActivity = _lastActivityElapsed ?? nowElapsed;
      final Duration elapsed = nowElapsed - lastActivity;
      if (elapsed < interval) {
        final Duration remaining = elapsed.isNegative
            ? interval
            : interval - elapsed;
        _scheduleAutoLockOneShot(remaining, interval: interval);
        return;
      }
    }
    bool hasActiveIncomingSwaps = false;
    if (sl.isRegistered<HtlcSwapSyncService>()) {
      try {
        hasActiveIncomingSwaps = await sl<HtlcSwapSyncService>()
            .hasActiveIncomingSwaps()
            .timeout(widget.htlcCheckTimeout ?? _defaultHtlcCheckTimeout);
      } on Object catch (error, stackTrace) {
        Logger('MainAppContainer').log(
          Level.WARNING,
          'Auto-lock HTLC swap check failed or timed out; '
          'failing closed to lock',
          error,
          stackTrace,
        );
      }
    }
    final bool timerStillCurrent =
        mounted && identical(_navigateToLockTimer, firedTimer);
    if (!timerStillCurrent) {
      return;
    }
    final Duration? latestInterval = _resolveAutoLockDuration();
    if (latestInterval == null) {
      _cancelAutoLockTimer();
      return;
    }
    if (_hadActivitySinceSchedule) {
      final Duration postAwaitNow = _elapsedMonotonic();
      final Duration postAwaitElapsed =
          postAwaitNow - (_lastActivityElapsed ?? postAwaitNow);
      if (postAwaitElapsed < latestInterval) {
        final Duration remaining = postAwaitElapsed.isNegative
            ? latestInterval
            : latestInterval - postAwaitElapsed;
        _scheduleAutoLockOneShot(remaining, interval: latestInterval);
        return;
      }
    }
    if (shouldAutoLockOnTimer(
      hasActiveIncomingSwaps: hasActiveIncomingSwaps,
      isLocked: kCurrentPage == Tabs.lock,
      timerActive: timerStillCurrent,
    )) {
      _cancelAutoLockTimer();
      _lockBloc.add(const LockNavigateToLockRequested());
    } else if (hasActiveIncomingSwaps && kCurrentPage != Tabs.lock) {
      _scheduleAutoLockOneShot(latestInterval, interval: latestInterval);
    }
  }

  void _handleIncomingLinks() {
    if (!kIsWeb && !Platform.isLinux) {
      _incomingLinkSubscription = _appLinks.uriLinkStream.listen(
        (Uri? uri) async {
          if (uri != null) {
            await _handleIncomingUri(uri);
          }
        },
        onDone: () {
          Logger(
            'MainAppContainer',
          ).log(Level.INFO, '_handleIncomingLinks', 'done');
        },
        onError: (Object err) async {
          await NotificationUtils.sendNotificationError(
            err,
            'Handle incoming link failed',
          );
          Logger(
            'MainAppContainer',
          ).log(Level.WARNING, '_handleIncomingLinks', err);
          if (!mounted) return;
        },
      );
    }
  }

  Future<void> _handleIncomingUri(Uri uri) async {
    if (!isAllowedIncomingDeepLinkUri(uri, capabilities: _capabilities)) {
      Logger('MainAppContainer').log(
        Level.WARNING,
        'Ignoring disallowed incoming URI scheme on mobile: ${uri.scheme}',
      );
      return;
    }

    final String uriRaw = uri.toString();
    final String redactedSummary = redactDeepLinkUriForDisplay(uri);
    final DateTime now = DateTime.now();
    if (_lastHandledDeepLinkUri == uriRaw &&
        _lastHandledDeepLinkAt != null &&
        now.difference(_lastHandledDeepLinkAt!) < const Duration(seconds: 2)) {
      return;
    }
    _lastHandledDeepLinkUri = uriRaw;
    _lastHandledDeepLinkAt = now;

    await _hostWindowService.showAndFocus();

    Logger(
      'MainAppContainer',
    ).log(Level.INFO, '_handleIncomingUri $redactedSummary');

    if (!mounted) {
      return;
    }

    final String? wcUri = extractWalletConnectUri(
      uriRaw,
      isWindows: Platform.isWindows,
    );
    if (wcUri != null) {
      await _updateWalletConnectUri(wcUri);
      return;
    }

    // Defense-in-depth: mobile builds only accept WalletConnect (`wc:`) links
    // and never fall through to desktop `syrius://` action confirmation dialogs.
    if (_capabilities.isMobile) {
      return;
    }

    await handleDesktopDeepLinkAction(
      context: context,
      uri: uri,
      redactedSummary: redactedSummary,
      isMounted: () => mounted,
      navigateTo: _navigateTo,
      trackTransientBloc: _trackTransientDeepLinkBloc,
      getSessionEpoch: () => _deepLinkSessionEpoch,
      uiPrefs: _uiPrefsNotifier,
    );
  }

  void _trackTransientDeepLinkBloc(BlocBase<dynamic> bloc) {
    _transientDeepLinkBlocs.add(bloc);
    StreamSubscription<dynamic>? sub;
    sub = bloc.stream.listen((dynamic state) {
      if (state is SendTransactionState) {
        if (state.status == SendTransactionStatus.failure &&
            state.error != null) {
          unawaited(
            NotificationUtils.sendNotificationError(
              state.error!,
              'Deep-link transaction failed',
            ),
          );
        }
      } else if (state is DelegationFailure) {
        unawaited(
          NotificationUtils.sendNotificationError(
            state.exception,
            'Deep-link delegation failed',
          ),
        );
      } else if (state is FusePlasmaFailure) {
        unawaited(
          NotificationUtils.sendNotificationError(
            state.exception,
            'Deep-link plasma fusion failed',
          ),
        );
      }
      final bool isTerminal =
          (state is SendTransactionState &&
              (state.status == SendTransactionStatus.success ||
                  state.status == SendTransactionStatus.failure)) ||
          state is DelegationDone ||
          state is DelegationFailure ||
          state is FusePlasmaDone ||
          state is FusePlasmaFailure;
      if (isTerminal) {
        unawaited(sub?.cancel());
        _transientDeepLinkBlocs.remove(bloc);
        unawaited(bloc.close());
      }
    });
  }

  Future<void> _handleInitialUri() async {
    if (!_initialUriIsHandled) {
      _initialUriIsHandled = true;
      try {
        final Uri? uri = await _appLinks.getInitialLink();
        if (!mounted) return;
        if (uri != null) {
          Logger('MainAppContainer').log(
            Level.INFO,
            '_handleInitialUri ${redactDeepLinkUriForDisplay(uri)}',
          );
          await _handleIncomingUri(uri);
        }
      } on PlatformException catch (e, stackTrace) {
        Logger('MainAppContainer').log(
          Level.WARNING,
          '_handleInitialUri PlatformException',
          e,
          stackTrace,
        );
      } on FormatException catch (e, stackTrace) {
        Logger('MainAppContainer').log(
          Level.WARNING,
          '_handleInitialUri FormatException',
          e,
          stackTrace,
        );
        if (!mounted) return;
      }
    }
  }

  @override
  Future<void> onClipboardChanged() async {
    final ClipboardData? newClipboardData = await Clipboard.getData(
      Clipboard.kTextPlain,
    );
    final String text = newClipboardData?.text ?? '';
    final String? wcUri = extractWalletConnectUri(
      text,
      isWindows: Platform.isWindows,
    );
    if (wcUri != null) {
      // This check is needed because onClipboardChanged is sometimes called
      // twice.
      if (kLastWalletConnectUriNotifier.value != wcUri) {
        await _updateWalletConnectUri(wcUri);
      }
    }
  }

  Future<void> _updateWalletConnectUri(String text) async {
    await handleWalletConnectUriNavigation(
      uri: text,
      isMounted: () => mounted,
      isWalletLocked: _isWalletLocked,
      addNotification: () {
        final String title = context.l10n.walletConnectLinkDetected;
        final String details = context.l10n.openSettingsAppsToConnect(
          redactRawWalletConnectUriForDisplay(text),
        );
        return sl<NotificationsBloc>().addNotification(
          WalletNotification(
            title: title,
            timestamp: DateTime.now().millisecondsSinceEpoch,
            details: details,
            type: NotificationType.copiedToClipboard,
          ),
        );
      },
      shellNavigation: _shellNavigation,
      navigateTo: _navigateTo,
    );
  }
}
