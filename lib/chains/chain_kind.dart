import 'package:flutter/foundation.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';

/// Supported blockchain families in Syrius.
///
/// Mobile v1.0 ships with [ChainKind.zenon] while keeping shell and signing
/// boundaries ready for future EVM (`ethereum`) and Bitcoin (`bitcoin`)
/// integrations without seed migration.
enum ChainKind {
  /// Zenon Network of Momentum (SLIP-0010 Ed25519 `m/44'/73404'/0'`).
  zenon;

  /// Human-readable chain family name.
  String get displayName => switch (this) {
    ChainKind.zenon => 'Zenon',
  };

  /// Native primary asset ticker for this chain family.
  String get nativeSymbol => switch (this) {
    ChainKind.zenon => 'ZNN',
  };

  /// CAIP-2 namespace prefix for WalletConnect / chain identification.
  String get caip2Namespace => switch (this) {
    ChainKind.zenon => 'zenon',
  };
}

/// Active network descriptor passed through the mobile shell and chain-aware
/// screens so multi-chain networks can be switched without rewriting UI layers.
@immutable
class WalletNetwork {
  /// Creates a [WalletNetwork].
  const WalletNetwork({
    required this.chainKind,
    required this.chainId,
    required this.name,
    required this.rpcUrl,
    required this.explorerUrl,
    required this.isTestnet,
  });

  /// Creates a [WalletNetwork] for the Zenon Network of Momentum.
  factory WalletNetwork.zenon({
    required String rpcUrl,
    int chainIdentifier = kChainIdDefaultValue,
    String explorerUrl = kExplorer,
  }) {
    final bool isTestnet = chainIdentifier != kChainIdDefaultValue;
    return WalletNetwork(
      chainKind: ChainKind.zenon,
      chainId: '${ChainKind.zenon.caip2Namespace}:$chainIdentifier',
      name: isTestnet
          ? 'Zenon Network (Chain $chainIdentifier)'
          : 'Zenon Alphanet',
      rpcUrl: rpcUrl,
      explorerUrl: explorerUrl,
      isTestnet: isTestnet,
    );
  }

  /// Chain family for this network.
  final ChainKind chainKind;

  /// CAIP-2 chain identifier (for example `zenon:1`).
  final String chainId;

  /// Display name of the network.
  final String name;

  /// Active RPC / WebSocket endpoint URL.
  final String rpcUrl;

  /// Block explorer base URL for transaction and address inspection.
  final String explorerUrl;

  /// Whether this network is a non-mainnet / test chain.
  final bool isTestnet;

  /// Returns a copy of this descriptor with selectively replaced fields.
  WalletNetwork copyWith({
    ChainKind? chainKind,
    String? chainId,
    String? name,
    String? rpcUrl,
    String? explorerUrl,
    bool? isTestnet,
  }) {
    return WalletNetwork(
      chainKind: chainKind ?? this.chainKind,
      chainId: chainId ?? this.chainId,
      name: name ?? this.name,
      rpcUrl: rpcUrl ?? this.rpcUrl,
      explorerUrl: explorerUrl ?? this.explorerUrl,
      isTestnet: isTestnet ?? this.isTestnet,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is WalletNetwork &&
            runtimeType == other.runtimeType &&
            chainKind == other.chainKind &&
            chainId == other.chainId &&
            name == other.name &&
            rpcUrl == other.rpcUrl &&
            explorerUrl == other.explorerUrl &&
            isTestnet == other.isTestnet;
  }

  @override
  int get hashCode =>
      Object.hash(chainKind, chainId, name, rpcUrl, explorerUrl, isTestnet);
}
