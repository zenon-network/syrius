import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/model/database/notification_type.dart';
import 'package:zenon_syrius_wallet_flutter/model/database/wallet_notification.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/exceptions/exceptions.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/node_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:znn_ledger_dart/znn_ledger_dart.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Utilities for managing wallet addresses, labels, and address balances.
class ZenonAddressUtils {
  /// Shared preferences key prefix storing per-wallet derived addresses.
  static const String walletAddressesKeyPrefix = 'wallet_addresses_v1_';

  /// Shared preferences key prefix storing per-wallet selected default address.
  static const String walletDefaultAddressKeyPrefix = 'default_address_v1_';

  /// Returns the per-wallet persisted address list key for [baseAddress].
  static String walletAddressesStorageKey(String baseAddress) =>
      '$walletAddressesKeyPrefix$baseAddress';

  /// Returns the per-wallet persisted default address key for [baseAddress].
  static String walletDefaultAddressStorageKey(String baseAddress) =>
      '$walletDefaultAddressKeyPrefix$baseAddress';

  /// Triggers a balance refresh for all derived wallet addresses.
  void refreshBalance() {
    sl.get<MultipleBalanceBloc>().add(
      MultipleBalanceFetch(
        addresses: kDefaultAddressList.map((String? e) => e!).toList(),
      ),
    );
  }

  /// Returns the user-assigned label for [address], or [address] itself when
  /// no label is set.
  static String getLabel(String address) =>
      kAddressLabelMap[address] ?? address;

  /// Persists [address] as the selected default address both globally and
  /// scoped to the active wallet's base address.
  static Future<void> persistDefaultAddress(
    String address, {
    String? baseAddress,
  }) async {
    if (sharedPrefsService == null || address.isEmpty) {
      return;
    }
    await sharedPrefsService!.put(kDefaultAddressKey, address);
    final String? effectiveBase =
        baseAddress ??
        kDefaultAddressList
            .whereType<String>()
            .where((String a) => a.isNotEmpty)
            .firstOrNull;
    if (effectiveBase != null && effectiveBase.isNotEmpty) {
      await sharedPrefsService!.put(
        walletDefaultAddressStorageKey(effectiveBase),
        address,
      );
    }
  }

  /// Derives and persists [numAddr] new wallet addresses, invoking [callback]
  /// after each address is added.
  static Future<void> generateNewAddress({
    int numAddr = 1,
    VoidCallback? callback,
  }) async {
    final WalletFile? walletFile = kWalletFile;
    if (walletFile == null) {
      throw LocalizedSyriusException(SyriusErrorCode.walletNotUnlocked);
    }
    await walletFile.access<void>((Wallet wallet) async {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final List<Address?> listAddr = <Address?>[];
      final int addrListLength = kDefaultAddressList.length;
      for (int i = 0; i < numAddr; i++) {
        final int addrListCounter = addrListLength + i;
        final WalletAccount walletAccount = await wallet.getAccount(
          addrListCounter,
        );
        Address? address;
        if (walletAccount is LedgerWalletAccount) {
          await sl.get<NotificationsBloc>().addNotification(
            WalletNotification(
              title:
                  'Adding address, please confirm the address on your '
                  'hardware device',
              timestamp: DateTime.now().millisecondsSinceEpoch,
              details: 'Confirm address for account index: $addrListCounter',
              type: NotificationType.confirm,
            ),
          );
          address = await walletAccount.getAddress(true);
        } else {
          address = await walletAccount.getAddress();
        }
        listAddr.add(address);
        final Box<dynamic> addressesBox = Hive.box<dynamic>(kAddressesBox);
        final List<String> existingInMemory = kDefaultAddressList
            .whereType<String>()
            .where((String a) => a.isNotEmpty)
            .toList(growable: false);
        if (addressesBox.length < existingInMemory.length) {
          await addressesBox.clear();
          for (final String existing in existingInMemory) {
            await addressesBox.add(existing);
          }
        }
        await addressesBox.add(listAddr.elementAt(i).toString());
        _initAddresses(addressesBox);
        await _persistCurrentWalletAddresses();

        final Box<dynamic> addressLabelsBox = Hive.box<dynamic>(
          kAddressLabelsBox,
        );
        await addressLabelsBox.put(
          listAddr.elementAt(i).toString(),
          'Address ${kDefaultAddressList.length}',
        );
        _initAddressLabels(addressLabelsBox);
        unawaited(NodeUtils.getUnreceivedTransactionsByAddress(listAddr[i]!));
        callback?.call();
      }
      sl.get<MultipleBalanceBloc>().add(
        MultipleBalanceFetch(
          addresses: kDefaultAddressList.map((String? e) => e!).toList(),
        ),
      );
      listAddr.clear();
    });
  }

  /// Opens the address labels box, populates defaults for any unlabeled
  /// address in [kDefaultAddressList] while preserving custom labels, and loads
  /// [kAddressLabelMap].
  static Future<void> setAddressLabels() async {
    final Box<dynamic> addressLabelsBox = await Hive.openBox<dynamic>(
      kAddressLabelsBox,
    );

    for (int index = 0; index < kDefaultAddressList.length; index++) {
      final String? address = kDefaultAddressList[index];
      if (address == null || address.isEmpty) {
        continue;
      }
      if (!addressLabelsBox.containsKey(address)) {
        await addressLabelsBox.put(address, 'Address ${index + 1}');
      }
    }
    _initAddressLabels(addressLabelsBox);
  }

  /// Initializes [kSelectedAddress] from persisted preferences scoped to the
  /// active wallet's base address, falling back to `kDefaultAddressList[0]`
  /// whenever the persisted address does not belong to the active wallet.
  static Future<void> setDefaultAddress() async {
    final List<String> addresses = kDefaultAddressList
        .whereType<String>()
        .where((String a) => a.isNotEmpty)
        .toList(growable: false);
    if (addresses.isEmpty) {
      kSelectedAddress = null;
      return;
    }

    final String baseAddress = addresses.first;
    final String scopedKey = walletDefaultAddressStorageKey(baseAddress);

    final Object? rawGlobal = sharedPrefsService?.get(kDefaultAddressKey);
    final String? globalAddress = rawGlobal is String ? rawGlobal : null;
    final Object? rawScoped = sharedPrefsService?.get(scopedKey);
    final String? scopedAddress = rawScoped is String ? rawScoped : null;

    final String resolvedAddress;
    if (globalAddress != null && addresses.contains(globalAddress)) {
      resolvedAddress = globalAddress;
    } else if (scopedAddress != null && addresses.contains(scopedAddress)) {
      resolvedAddress = scopedAddress;
    } else {
      resolvedAddress = addresses.first;
    }

    if (sharedPrefsService != null) {
      await sharedPrefsService!.put(scopedKey, resolvedAddress);
      await sharedPrefsService!.put(kDefaultAddressKey, resolvedAddress);
    }
    kSelectedAddress = resolvedAddress;
  }

  /// Opens the addresses box, verifies the active wallet's base address,
  /// restores or derives per-wallet addresses so addresses never leak across
  /// wallets, and loads [kDefaultAddressList].
  static Future<void> setAddresses(WalletFile? walletFile) async {
    final Box<dynamic> addressesBox = await Hive.openBox<dynamic>(
      kAddressesBox,
    );
    await walletFile!.access<void>((Wallet wallet) async {
      final String baseAddress =
          (await (await wallet.getAccount()).getAddress()).toString();
      final List<String> boxAddresses = addressesBox.values
          .whereType<String>()
          .where((String a) => a.isNotEmpty)
          .toList(growable: false);
      final List<String>? persistedAddresses = _readPersistedAddresses(
        baseAddress,
      );

      final List<String> targetAddresses;
      if (persistedAddresses != null &&
          persistedAddresses.isNotEmpty &&
          persistedAddresses.first == baseAddress) {
        targetAddresses = persistedAddresses;
      } else if (boxAddresses.isNotEmpty && boxAddresses.first == baseAddress) {
        // Migrate existing single-wallet addresses box into per-wallet prefs.
        targetAddresses = boxAddresses;
      } else {
        final List<String> derived = <String>[baseAddress];
        if (kNumOfInitialAddresses > 1) {
          final List<String> additional = await Future.wait<String>(
            List<Future<String>>.generate(
              kNumOfInitialAddresses - 1,
              (int offset) async => (await (await wallet.getAccount(
                offset + 1,
              )).getAddress()).toString(),
            ),
          );
          derived.addAll(additional);
        }
        targetAddresses = derived;
      }

      await _writePersistedAddresses(baseAddress, targetAddresses);

      if (!_listsEqual(boxAddresses, targetAddresses)) {
        await addressesBox.clear();
        for (final String element in targetAddresses) {
          await addressesBox.add(element);
        }
      }
    });
    _initAddresses(addressesBox);
  }

  static List<String>? _readPersistedAddresses(String baseAddress) {
    final Object? raw = sharedPrefsService?.get(
      walletAddressesStorageKey(baseAddress),
    );
    if (raw is String && raw.isNotEmpty) {
      try {
        final Object? decoded = jsonDecode(raw);
        if (decoded is List<dynamic>) {
          final List<String> parsed = decoded
              .whereType<String>()
              .where((String a) => a.isNotEmpty)
              .toList(growable: false);
          return parsed.isEmpty ? null : parsed;
        }
      } on Object {
        return null;
      }
    }
    if (raw is List<dynamic>) {
      final List<String> parsed = raw
          .whereType<String>()
          .where((String a) => a.isNotEmpty)
          .toList(growable: false);
      return parsed.isEmpty ? null : parsed;
    }
    return null;
  }

  static Future<void> _writePersistedAddresses(
    String baseAddress,
    List<String> addresses,
  ) async {
    if (sharedPrefsService == null ||
        baseAddress.isEmpty ||
        addresses.isEmpty) {
      return;
    }
    await sharedPrefsService!.put(
      walletAddressesStorageKey(baseAddress),
      jsonEncode(addresses),
    );
  }

  static Future<void> _persistCurrentWalletAddresses() async {
    final List<String> addresses = kDefaultAddressList
        .whereType<String>()
        .where((String a) => a.isNotEmpty)
        .toList(growable: false);
    if (addresses.isEmpty) {
      return;
    }
    await _writePersistedAddresses(addresses.first, addresses);
  }

  static bool _listsEqual(List<String> a, List<String> b) {
    if (a.length != b.length) {
      return false;
    }
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) {
        return false;
      }
    }
    return true;
  }

  static void _initAddresses(Box<dynamic> addressesBox) =>
      kDefaultAddressList = List<String?>.from(addressesBox.values);

  static void _initAddressLabels(Box<dynamic> box) =>
      kAddressLabelMap = box.keys.toList().fold<Map<String, String>>(
        <String, String>{},
        (Map<String, String> previousValue, dynamic key) {
          final dynamic value = box.get(key);
          if (key is String && value is String) {
            previousValue[key] = value;
          }
          return previousValue;
        },
      );
}
