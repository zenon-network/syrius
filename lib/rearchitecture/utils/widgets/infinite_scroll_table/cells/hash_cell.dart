import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/widgets/infinite_scroll_table/infinite_scroll_table.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Table cell displaying a copyable shortened [Hash].
class HashCell extends StatelessWidget {
  /// Creates a [HashCell].
  const HashCell({required this.hash, super.key});

  /// The hash to render and copy.
  final Hash hash;

  @override
  Widget build(BuildContext context) {
    return InfiniteScrollTableCell.withText(
      content: hash.toShortString(),
      flex: 2,
      tooltipMessage: hash.toString(),
      textToBeCopied: hash.toString(),
    );
  }
}
