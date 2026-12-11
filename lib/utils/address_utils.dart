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
  static const String walletAddressesKeyPrefix = 'wallet_addresses_';

  /// Shared preferences key prefix storing per-wallet selected default address.
  static const String walletDefaultAddressKeyPrefix = 'wallet_default_address_';

  /// Shared preferences key prefix storing per-wallet address labels.
  static const String walletAddressLabelsKeyPrefix = 'wallet_address_labels_';

  /// Returns the per-wallet persisted address list key for [baseAddress].
  static String walletAddressesStorageKey(String baseAddress) =>
      '$walletAddressesKeyPrefix$baseAddress';

  /// Returns the per-wallet persisted default address key for [baseAddress].
  static String walletDefaultAddressStorageKey(String baseAddress) =>
      '$walletDefaultAddressKeyPrefix$baseAddress';

  /// Returns the per-wallet persisted address labels key for [baseAddress].
  static String walletAddressLabelsStorageKey(String baseAddress) =>
      '$walletAddressLabelsKeyPrefix$baseAddress';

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

        final Box<dynamic> addressLabelsBox = Hive.box<dynamic>(
          kAddressLabelsBox,
        );
        await addressLabelsBox.put(
          listAddr.elementAt(i).toString(),
          'Address ${kDefaultAddressList.length}',
        );
        _initAddressLabels(addressLabelsBox);
        await snapshotActiveWalletAddresses();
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

  /// Snapshots the currently loaded wallet's addresses, selected default
  /// address, and address labels under that wallet's base address so switching
  /// between wallets preserves every wallet's derived addresses and labels.
  static Future<void> snapshotActiveWalletAddresses() async {
    if (sharedPrefsService == null) {
      return;
    }
    List<String> addresses = kDefaultAddressList
        .whereType<String>()
        .where((String a) => a.isNotEmpty)
        .toList();
    if (addresses.isEmpty) {
      try {
        if (Hive.isBoxOpen(kAddressesBox) ||
            await Hive.boxExists(kAddressesBox)) {
          final Box<dynamic> box = Hive.isBoxOpen(kAddressesBox)
              ? Hive.box<dynamic>(kAddressesBox)
              : await Hive.openBox<dynamic>(kAddressesBox);
          addresses = box.values
              .whereType<String>()
              .where((String a) => a.isNotEmpty)
              .toList();
        }
      } on Object catch (_) {}
    }
    if (addresses.isEmpty) {
      return;
    }
    final String baseAddress = addresses.first;
    await sharedPrefsService!.put(
      walletAddressesStorageKey(baseAddress),
      addresses,
    );

    final String? selected =
        kSelectedAddress ??
        sharedPrefsService!.get(kDefaultAddressKey) as String?;
    if (selected != null && addresses.contains(selected)) {
      await sharedPrefsService!.put(
        walletDefaultAddressStorageKey(baseAddress),
        selected,
      );
    }

    final Map<String, String> labels = <String, String>{};
    try {
      Box<dynamic>? labelsBox;
      if (Hive.isBoxOpen(kAddressLabelsBox)) {
        labelsBox = Hive.box<dynamic>(kAddressLabelsBox);
      } else if (await Hive.boxExists(kAddressLabelsBox)) {
        labelsBox = await Hive.openBox<dynamic>(kAddressLabelsBox);
      }
      for (final String address in addresses) {
        final Object? raw =
            labelsBox?.get(address) ?? kAddressLabelMap[address];
        if (raw is String && raw.isNotEmpty) {
          labels[address] = raw;
        }
      }
    } on Object catch (_) {
      for (final String address in addresses) {
        final String? label = kAddressLabelMap[address];
        if (label != null && label.isNotEmpty) {
          labels[address] = label;
        }
      }
    }
    if (labels.isNotEmpty) {
      await sharedPrefsService!.put(
        walletAddressLabelsStorageKey(baseAddress),
        jsonEncode(labels),
      );
    }
  }

  /// Deletes the persisted per-wallet address list, default address, and
  /// address labels associated with [baseAddress] without affecting other
  /// wallets on disk.
  static Future<void> deletePerWalletAddressData(String baseAddress) async {
    final String normalizedBase = baseAddress.trim();
    if (normalizedBase.isEmpty) {
      return;
    }
    final Set<String> ownedAddresses = <String>{normalizedBase};
    if (sharedPrefsService != null) {
      final List<String>? saved = _readPersistedAddresses(normalizedBase);
      if (saved != null) {
        ownedAddresses.addAll(saved);
      }
      await sharedPrefsService!.put(
        walletAddressesStorageKey(normalizedBase),
        null,
      );
      await sharedPrefsService!.put(
        walletDefaultAddressStorageKey(normalizedBase),
        null,
      );
      await sharedPrefsService!.put(
        walletAddressLabelsStorageKey(normalizedBase),
        null,
      );
    }

    try {
      if (Hive.isBoxOpen(kAddressesBox) ||
          await Hive.boxExists(kAddressesBox)) {
        final Box<dynamic> addressesBox = Hive.isBoxOpen(kAddressesBox)
            ? Hive.box<dynamic>(kAddressesBox)
            : await Hive.openBox<dynamic>(kAddressesBox);
        final List<String> current = addressesBox.values
            .whereType<String>()
            .toList();
        if (current.isNotEmpty && current.first == normalizedBase) {
          ownedAddresses.addAll(current);
          await addressesBox.clear();
          kDefaultAddressList = <String?>[];
          kSelectedAddress = null;
          await sharedPrefsService?.put(kDefaultAddressKey, null);
        }
      }
    } on Object catch (_) {}

    try {
      if (Hive.isBoxOpen(kAddressLabelsBox) ||
          await Hive.boxExists(kAddressLabelsBox)) {
        final Box<dynamic> labelsBox = Hive.isBoxOpen(kAddressLabelsBox)
            ? Hive.box<dynamic>(kAddressLabelsBox)
            : await Hive.openBox<dynamic>(kAddressLabelsBox);
        for (final String address in ownedAddresses) {
          if (labelsBox.containsKey(address)) {
            await labelsBox.delete(address);
          }
          kAddressLabelMap.remove(address);
        }
      }
    } on Object catch (_) {}
  }

  /// Opens the address labels box, restores per-wallet labels, seeds defaults
  /// for every address missing a label, and loads [kAddressLabelMap].
  static Future<void> setAddressLabels({bool snapshot = true}) async {
    final Box<dynamic> addressLabelsBox = Hive.isBoxOpen(kAddressLabelsBox)
        ? Hive.box<dynamic>(kAddressLabelsBox)
        : await Hive.openBox<dynamic>(kAddressLabelsBox);

    final String? baseAddress = kDefaultAddressList.isNotEmpty
        ? kDefaultAddressList.first
        : null;
    if (baseAddress != null && sharedPrefsService != null) {
      final Object? rawSaved = sharedPrefsService!.get(
        walletAddressLabelsStorageKey(baseAddress),
      );
      if (rawSaved is String && rawSaved.isNotEmpty) {
        try {
          final Object? decoded = jsonDecode(rawSaved);
          if (decoded is Map<String, dynamic>) {
            for (final MapEntry<String, dynamic> entry in decoded.entries) {
              if (entry.value is String &&
                  !addressLabelsBox.containsKey(entry.key)) {
                await addressLabelsBox.put(entry.key, entry.value);
              }
            }
          }
        } on Object catch (_) {}
      }
    }

    for (int i = 0; i < kDefaultAddressList.length; i++) {
      final String? address = kDefaultAddressList[i];
      if (address != null &&
          address.isNotEmpty &&
          !addressLabelsBox.containsKey(address)) {
        await addressLabelsBox.put(address, 'Address ${i + 1}');
      }
    }
    _initAddressLabels(addressLabelsBox);
    if (snapshot) {
      await snapshotActiveWalletAddresses();
    }
  }

  /// Initializes [kSelectedAddress] from per-wallet or persisted preferences,
  /// ensuring it belongs to [kDefaultAddressList] and defaulting to index 0.
  static Future<void> setDefaultAddress() async {
    final List<String> activeAddresses = kDefaultAddressList
        .whereType<String>()
        .where((String a) => a.isNotEmpty)
        .toList();
    if (activeAddresses.isEmpty) {
      kSelectedAddress = null;
      return;
    }
    final String baseAddress = activeAddresses.first;
    final String? perWalletSaved =
        sharedPrefsService?.get(walletDefaultAddressStorageKey(baseAddress))
            as String?;
    final String? globalSaved =
        sharedPrefsService?.get(kDefaultAddressKey) as String?;

    final String resolved;
    if (perWalletSaved != null && activeAddresses.contains(perWalletSaved)) {
      resolved = perWalletSaved;
    } else if (globalSaved != null && activeAddresses.contains(globalSaved)) {
      resolved = globalSaved;
    } else {
      resolved = activeAddresses.first;
    }

    await sharedPrefsService?.put(kDefaultAddressKey, resolved);
    await sharedPrefsService?.put(
      walletDefaultAddressStorageKey(baseAddress),
      resolved,
    );
    kSelectedAddress = resolved;
  }

  /// Opens the addresses box, snapshots/restores per-wallet derived addresses
  /// for [walletFile] (deriving initial addresses only when no snapshot
  /// exists), and loads [kDefaultAddressList].
  static Future<void> setAddresses(
    WalletFile? walletFile, {
    bool snapshot = true,
  }) async {
    final Box<dynamic> addressesBox = Hive.isBoxOpen(kAddressesBox)
        ? Hive.box<dynamic>(kAddressesBox)
        : await Hive.openBox<dynamic>(kAddressesBox);

    String? baseAddress;
    if (walletFile != null) {
      final WalletFileMetadata? meta = await WalletFile.peekMetadata(
        walletFile.walletPath,
      );
      baseAddress = meta?.baseAddress;
      if (baseAddress == null || baseAddress.isEmpty) {
        baseAddress = await walletFile.access<String>(
          (Wallet wallet) async =>
              (await (await wallet.getAccount()).getAddress()).toString(),
        );
      }
    }

    final List<String> existing = addressesBox.values
        .whereType<String>()
        .where((String a) => a.isNotEmpty)
        .toList();

    if (baseAddress != null &&
        existing.isNotEmpty &&
        existing.first != baseAddress) {
      // Snapshot previous wallet's addresses/labels before swapping.
      await snapshotActiveWalletAddresses();
      await addressesBox.clear();
    }

    if (addressesBox.isEmpty) {
      List<String>? restored;
      if (baseAddress != null) {
        final List<String>? candidate = _readPersistedAddresses(baseAddress);
        if (candidate != null &&
            candidate.isNotEmpty &&
            candidate.first == baseAddress) {
          restored = candidate;
        }
      }

      if (restored != null) {
        for (final String element in restored) {
          await addressesBox.add(element);
        }
      } else if (walletFile != null) {
        await walletFile.access<void>((Wallet wallet) async {
          final List<String> addresses = await Future.wait<String>(
            List<Future<String>>.generate(
              kNumOfInitialAddresses,
              (int index) async => (await (await wallet.getAccount(
                index,
              )).getAddress()).toString(),
            ),
          );
          for (final String element in addresses) {
            await addressesBox.add(element);
          }
        });
      }
    }

    _initAddresses(addressesBox);
    if (snapshot) {
      await snapshotActiveWalletAddresses();
    }
  }

  static List<String>? _readPersistedAddresses(String baseAddress) {
    final Object? raw = sharedPrefsService?.get(
      walletAddressesStorageKey(baseAddress),
    );
    if (raw is List<dynamic>) {
      final List<String> parsed = raw
          .whereType<String>()
          .where((String a) => a.isNotEmpty)
          .toList(growable: false);
      return parsed.isEmpty ? null : parsed;
    }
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
    return null;
  }

  static void _initAddresses(Box<dynamic> addressesBox) =>
      kDefaultAddressList = List<String?>.from(addressesBox.values);

  static void _initAddressLabels(Box<dynamic> box) {
    final Set<String> activeAddresses = kDefaultAddressList
        .whereType<String>()
        .where((String a) => a.isNotEmpty)
        .toSet();
    final bool filterToActive = activeAddresses.isNotEmpty;
    kAddressLabelMap = box.keys.toList().fold<Map<String, String>>(
      <String, String>{},
      (Map<String, String> previousValue, dynamic key) {
        final Object? value = box.get(key);
        if (key is String &&
            value is String &&
            (!filterToActive || activeAddresses.contains(key))) {
          previousValue[key] = value;
        }
        return previousValue;
      },
    );
  }
}
