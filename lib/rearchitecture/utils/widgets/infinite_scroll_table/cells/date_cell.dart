import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';

/// Table cell displaying a formatted timestamp or pending status.
class DateCell extends StatelessWidget {
  /// Creates a [DateCell].
  const DateCell({required this.timestampMs, super.key});

  /// The Unix timestamp in milliseconds, or `0` if pending.
  final int timestampMs;

  @override
  Widget build(BuildContext context) {
    return InfiniteScrollTableCell.withText(
      content: timestampMs == 0
          ? context.l10n.pending
          : FormatUtils.formatDateForTable(timestampMs),
      tooltipMessage: timestampMs == 0
          ? ''
          : FormatUtils.formatDate(
              timestampMs,
              dateFormat: 'MMM d, y HH:mm:ss',
            ),
    );
  }
}
