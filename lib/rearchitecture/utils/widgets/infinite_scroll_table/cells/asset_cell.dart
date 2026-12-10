import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/widgets/infinite_scroll_table/infinite_scroll_table.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Table cell displaying the token symbol and color for an [AccountBlock].
class AssetCell extends StatelessWidget {
  /// Creates an [AssetCell].
  const AssetCell({required this.block, super.key});

  /// The account block whose token asset is rendered.
  final AccountBlock block;

  @override
  Widget build(BuildContext context) {
    final String content = block.token?.symbol ?? 'UNK';

    final Color textColor = ColorUtils.getTokenColor(block.tokenStandard);

    final String tooltipMessage =
        block.token?.tokenStandard.toString() ?? 'Unknown token standard';

    return InfiniteScrollTableCell.withText(
      content: content,
      tooltipMessage: tooltipMessage,
      textStyle: TextStyle(color: textColor),
    );
  }
}
