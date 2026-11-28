import 'package:zenon_syrius_wallet_flutter/chains/chain_kind.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Base signer contract for a single [ChainKind].
abstract interface class ChainSigner {
  /// Chain family serviced by this signer.
  ChainKind get chainKind;

  /// Whether the backing wallet handle is currently unlocked.
  bool get isUnlocked;
}

/// Zenon-specific signer boundary delegating through the unlocked [WalletFile].
abstract interface class ZenonSigner implements ChainSigner {
  /// Whether the active wallet uses a hardware signer.
  bool get isHardwareWallet;

  /// Derives the Zenon Bech32 address at [accountIndex].
  Future<String> getAddress(int accountIndex);

  /// Signs [message] using the key at [accountIndex].
  Future<List<int>> sign(List<int> message, {int accountIndex = 0});
}

/// [ZenonSigner] backed by the active decrypted [WalletFile].
final class ActiveWalletFileZenonSigner implements ZenonSigner {
  /// Creates an [ActiveWalletFileZenonSigner].
  ActiveWalletFileZenonSigner({WalletFile? Function()? walletFileProvider})
    : _walletFileProvider = walletFileProvider ?? _defaultWalletFileProvider;

  final WalletFile? Function() _walletFileProvider;

  static WalletFile? _defaultWalletFileProvider() => kWalletFile;

  @override
  ChainKind get chainKind => ChainKind.zenon;

  @override
  bool get isUnlocked => _walletFileProvider() != null;

  @override
  bool get isHardwareWallet => _walletFileProvider()?.isHardwareWallet ?? false;

  WalletFile _requireUnlockedWallet() {
    final WalletFile? walletFile = _walletFileProvider();
    if (walletFile == null) {
      throw StateError('Wallet is not unlocked.');
    }
    return walletFile;
  }

  @override
  Future<String> getAddress(int accountIndex) async {
    final WalletFile walletFile = _requireUnlockedWallet();
    final Address address = await walletFile.access<Address>((
      Wallet wallet,
    ) async {
      final WalletAccount account = await wallet.getAccount(accountIndex);
      return await account.getAddress();
    });
    return address.toString();
  }

  @override
  Future<List<int>> sign(List<int> message, {int accountIndex = 0}) {
    final WalletFile walletFile = _requireUnlockedWallet();
    return walletFile.access<List<int>>((Wallet wallet) async {
      final WalletAccount account = await wallet.getAccount(accountIndex);
      return await account.sign(message);
    });
  }
}

/// Multi-chain vault boundary centralizing access to per-chain signers derived
/// from the same BIP-39 wallet handle.
abstract interface class WalletVault {
  /// Whether the underlying wallet is currently unlocked.
  bool get isUnlocked;

  /// Chain families currently registered in this vault.
  Set<ChainKind> get supportedChains;

  /// Zenon Network signer bound to this vault.
  ZenonSigner get zenonSigner;

  /// Resolves the signer registered for [chainKind], or `null` if unavailable.
  ChainSigner? signerFor(ChainKind chainKind);
}

/// Default [WalletVault] registering Zenon signing for v1.0 while allowing
/// additive EVM/BTC signers without migrating the BIP-39 keystore.
final class DefaultWalletVault implements WalletVault {
  /// Creates a [DefaultWalletVault].
  DefaultWalletVault({
    ZenonSigner? zenonSigner,
    Map<ChainKind, ChainSigner>? extraSigners,
  }) : zenonSigner = zenonSigner ?? ActiveWalletFileZenonSigner(),
       _signers = <ChainKind, ChainSigner>{...?extraSigners} {
    _signers[ChainKind.zenon] = this.zenonSigner;
  }

  @override
  final ZenonSigner zenonSigner;

  final Map<ChainKind, ChainSigner> _signers;

  @override
  bool get isUnlocked => zenonSigner.isUnlocked;

  @override
  Set<ChainKind> get supportedChains =>
      Set<ChainKind>.unmodifiable(_signers.keys);

  @override
  ChainSigner? signerFor(ChainKind chainKind) => _signers[chainKind];
}

/// Resolves [WalletVault] from [sl] when registered, falling back to a
/// [DefaultWalletVault].
WalletVault resolveWalletVault() {
  if (sl.isRegistered<WalletVault>()) {
    return sl<WalletVault>();
  }
  return DefaultWalletVault();
}
