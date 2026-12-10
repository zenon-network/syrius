import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Table cell displaying a formatted Zenon [Address].
class AddressCell extends StatelessWidget {
  /// Creates an [AddressCell].
  const AddressCell({required this.address, super.key});

  /// The Zenon address to display.
  final Address address;

  @override
  Widget build(BuildContext context) {
    return InfiniteScrollTableCell.textFromAddress(address: address);
  }
}
