import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/chains/chains.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _MockWalletFile extends Mock implements WalletFile {}

class _MockWallet extends Mock implements Wallet {}

class _MockWalletAccount extends Mock implements WalletAccount {}

void main() {
  group('ChainKind & WalletNetwork', () {
    test('WalletNetwork.zenon constructs mainnet and testnet descriptors', () {
      final WalletNetwork mainnet = WalletNetwork.zenon(
        rpcUrl: 'wss://my.hc1node.com:35998',
      );
      expect(mainnet.chainKind, ChainKind.zenon);
      expect(mainnet.chainId, 'zenon:1');
      expect(mainnet.name, 'Zenon Alphanet');
      expect(mainnet.isTestnet, isFalse);

      final WalletNetwork testnet = WalletNetwork.zenon(
        rpcUrl: 'wss://testnet.zenon.network:35998',
        chainIdentifier: 3,
      );
      expect(testnet.chainId, 'zenon:3');
      expect(testnet.isTestnet, isTrue);
      expect(
        testnet.copyWith(rpcUrl: 'wss://other:35998').rpcUrl,
        'wss://other:35998',
      );
    });
  });

  group('DefaultWalletVault & ActiveWalletFileZenonSigner', () {
    test('reports locked state and throws StateError when locked', () async {
      final DefaultWalletVault vault = DefaultWalletVault(
        zenonSigner: ActiveWalletFileZenonSigner(
          walletFileProvider: () => null,
        ),
      );

      expect(vault.isUnlocked, isFalse);
      expect(vault.supportedChains, <ChainKind>{ChainKind.zenon});
      expect(vault.signerFor(ChainKind.zenon), same(vault.zenonSigner));
      await expectLater(
        () => vault.zenonSigner.getAddress(0),
        throwsStateError,
      );
      await expectLater(
        () => vault.zenonSigner.sign(<int>[1, 2, 3]),
        throwsStateError,
      );
    });

    test('derives address and signs through unlocked WalletFile', () async {
      final _MockWalletFile walletFile = _MockWalletFile();
      final _MockWallet wallet = _MockWallet();
      final _MockWalletAccount account = _MockWalletAccount();
      final Address expectedAddress = Address.parse(
        'z1qxemdeddedxt0kenxxxxxxxxxxxxxxxxh9amk0',
      );

      when(() => walletFile.isHardwareWallet).thenReturn(false);
      when(() => walletFile.access<Address>(any())).thenAnswer((
        Invocation invocation,
      ) {
        final Future<Address> Function(Wallet) cb =
            invocation.positionalArguments.first
                as Future<Address> Function(Wallet);
        return cb(wallet);
      });
      when(() => walletFile.access<List<int>>(any())).thenAnswer((
        Invocation invocation,
      ) {
        final Future<List<int>> Function(Wallet) cb =
            invocation.positionalArguments.first
                as Future<List<int>> Function(Wallet);
        return cb(wallet);
      });
      when(wallet.getAccount).thenAnswer((_) async => account);
      when(account.getAddress).thenAnswer((_) async => expectedAddress);
      when(
        () => account.sign(<int>[9, 8, 7]),
      ).thenAnswer((_) async => <int>[4, 5, 6]);

      final DefaultWalletVault vault = DefaultWalletVault(
        zenonSigner: ActiveWalletFileZenonSigner(
          walletFileProvider: () => walletFile,
        ),
      );

      expect(vault.isUnlocked, isTrue);
      expect(vault.zenonSigner.isHardwareWallet, isFalse);
      expect(await vault.zenonSigner.getAddress(0), expectedAddress.toString());
      expect(await vault.zenonSigner.sign(<int>[9, 8, 7]), <int>[4, 5, 6]);
    });
  });
}
