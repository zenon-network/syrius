import 'package:equatable/equatable.dart';
import 'package:flutter/painting.dart';
import 'package:zenon_syrius_wallet_flutter/utils/address_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/input_validators.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Describes a trusted address whose 6-character prefix and 4-character suffix
/// match a different candidate recipient address (look-alike poisoning).
final class LookalikeAddressMatch extends Equatable {
  /// Creates a [LookalikeAddressMatch].
  const LookalikeAddressMatch({required this.address, required this.label});

  /// The trusted address that shares prefix/suffix characters with the typed
  /// recipient.
  final String address;

  /// Human-readable label for [address] (own address label, saved contact name,
  /// or shortened address).
  final String label;

  @override
  List<Object?> get props => <Object?>[address, label];
}

/// Detects whether [candidate] looks like a trusted known address by matching
/// its 6-character prefix and 4-character suffix against a strictly trusted
/// address set:
/// 1. Own wallet addresses ([ownAddresses]),
/// 2. Saved contacts ([contacts]),
/// 3. Addresses the user actually sent to ([recentRecipients] and outgoing
///    send-block recipients from [transactionHistory] — never incoming
///    senders).
///
/// Returns `null` when [candidate] is invalid, already in the trusted set, or
/// does not collide with any trusted address.
LookalikeAddressMatch? detectLookalikeAddress({
  required String candidate,
  required Iterable<String?> ownAddresses,
  required Map<String, String> contacts,
  required Iterable<String> recentRecipients,
  Iterable<AccountBlock> transactionHistory = const <AccountBlock>[],
  Map<String, String> addressLabels = const <String, String>{},
}) {
  final String typed = candidate.trim();
  if (typed.length < 16 || InputValidators.checkAddress(typed) != null) {
    return null;
  }

  final Set<String> ownSet = <String>{};
  final Map<String, String> known = <String, String>{};
  for (final String? own in ownAddresses) {
    if (own != null && own.length >= 16) {
      ownSet.add(own);
      known[own] = addressLabels[own] ?? ZenonAddressUtils.getLabel(own);
    }
  }
  for (final MapEntry<String, String> contact in contacts.entries) {
    if (contact.key.length >= 16) {
      known[contact.key] = contact.value;
    }
  }
  for (final String recent in recentRecipients) {
    if (recent.length >= 16) {
      known.putIfAbsent(
        recent,
        () => WalletUtils.shortenAddress(
          recent,
          prefixLength: 6,
          suffixLength: 4,
        ),
      );
    }
  }
  for (final AccountBlock block in transactionHistory) {
    if (!BlockUtils.isSendBlock(block.blockType)) {
      continue;
    }
    if (ownSet.isNotEmpty && !ownSet.contains(block.address.toString())) {
      continue;
    }
    final Address recipient = block.toAddress;
    if (recipient == emptyAddress ||
        recipient.isEmbedded() ||
        embeddedContractAddresses.contains(recipient)) {
      continue;
    }
    final String recipientStr = recipient.toString();
    if (recipientStr.length >= 16) {
      known.putIfAbsent(
        recipientStr,
        () => WalletUtils.shortenAddress(
          recipientStr,
          prefixLength: 6,
          suffixLength: 4,
        ),
      );
    }
  }

  // Never flag an address that is itself already in the trusted known set.
  if (known.containsKey(typed)) {
    return null;
  }

  final String prefix = typed.substring(0, 6);
  final String suffix = typed.substring(typed.length - 4);
  for (final MapEntry<String, String> entry in known.entries) {
    final String addr = entry.key;
    if (addr == typed || addr.length < 16) {
      continue;
    }
    if (addr.startsWith(prefix) && addr.endsWith(suffix)) {
      return LookalikeAddressMatch(address: addr, label: entry.value);
    }
  }
  return null;
}

/// Splits [address] into dimmed 6-character prefix and 4-character suffix spans
/// flanking a highlighted middle span so address-poisoning character
/// differences stand out clearly.
List<InlineSpan> buildDiffHighlightedAddressSpans({
  required String address,
  required TextStyle dimStyle,
  required TextStyle middleStyle,
}) {
  if (address.length <= 12) {
    return <InlineSpan>[TextSpan(text: address, style: middleStyle)];
  }
  final String prefix = address.substring(0, 6);
  final String middle = address.substring(6, address.length - 4);
  final String suffix = address.substring(address.length - 4);
  return <InlineSpan>[
    TextSpan(text: prefix, style: dimStyle),
    TextSpan(text: middle, style: middleStyle),
    TextSpan(text: suffix, style: dimStyle),
  ];
}
