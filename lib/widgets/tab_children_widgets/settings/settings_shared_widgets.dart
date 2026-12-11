part of '../settings_tab_child.dart';

/// Optional filesystem identity override used by tests to simulate a
/// case-sensitive filesystem when verifying case-only wallet rename collisions.
@visibleForTesting
bool Function(String pathA, String pathB)? debugWalletRenameIdenticalCheck;

/// Optional folder-open override used by tests to verify [OpenResult]
/// fallback and error reporting in `_openEmbeddedDataPath`.
@visibleForTesting
Future<OpenResult> Function(String path)? debugOpenEmbeddedDataPath;

String _formatRelativeAge(BuildContext context, int timestampMs) {
  final Duration diff = DateTime.now().difference(
    DateTime.fromMillisecondsSinceEpoch(timestampMs),
  );
  if (diff.isNegative || diff.inMinutes < 1) {
    return context.l10n.minutesCount(1);
  }
  if (diff.inMinutes < 60) {
    return context.l10n.minutesCount(diff.inMinutes);
  }
  if (diff.inHours < 24) {
    return context.l10n.hoursCount(diff.inHours);
  }
  return context.l10n.daysShortCount(diff.inDays);
}

/// Shared collapsible card section used across Settings panes.
class _SettingsCollapsibleCard extends StatefulWidget {
  const _SettingsCollapsibleCard({
    required this.title,
    required this.child,
    this.count,
    this.trailingSummary,
    this.trailingSummaryColor,
    this.expanded,
    this.onToggle,
  });

  final String title;
  final int? count;
  final String? trailingSummary;
  final Color? trailingSummaryColor;
  final Widget child;
  final bool? expanded;
  final VoidCallback? onToggle;

  @override
  State<_SettingsCollapsibleCard> createState() =>
      _SettingsCollapsibleCardState();
}

class _SettingsCollapsibleCardState extends State<_SettingsCollapsibleCard> {
  bool _internalExpanded = false;
  bool _hasExpanded = false;

  bool get _isExpanded => widget.expanded ?? _internalExpanded;

  void _handleToggle() {
    if (widget.onToggle != null) {
      widget.onToggle!();
    } else {
      setState(() => _internalExpanded = !_internalExpanded);
    }
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool expanded = _isExpanded;
    if (expanded) {
      _hasExpanded = true;
    }
    return SyriusCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          InkWell(
            onTap: _handleToggle,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              child: Row(
                children: <Widget>[
                  Flexible(
                    flex: 3,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Flexible(
                          child: Text(
                            widget.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: tokens.textPrimary,
                            ),
                          ),
                        ),
                        if (widget.count != null) ...<Widget>[
                          const SizedBox(width: 8),
                          Text(
                            '${widget.count}',
                            style: tokens.monoStyle(
                              fontSize: 12.5,
                              color: tokens.textMuted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (widget.trailingSummary != null) ...<Widget>[
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: Text(
                          widget.trailingSummary!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            color:
                                widget.trailingSummaryColor ?? tokens.textMuted,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ] else
                    const Spacer(),
                  Icon(
                    expanded
                        ? Icons.keyboard_arrow_down
                        : Icons.chevron_right_rounded,
                    size: 16,
                    color: tokens.textMuted,
                  ),
                ],
              ),
            ),
          ),
          if (_hasExpanded)
            Visibility(
              visible: expanded,
              maintainState: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Divider(height: 1, color: tokens.border),
                  Padding(
                    padding: const EdgeInsets.all(18),
                    child: widget.child,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    required this.title,
    required this.trailing,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    color: tokens.textPrimary,
                  ),
                ),
                if (subtitle != null) ...<Widget>[
                  const SizedBox(height: 3),
                  Text(
                    subtitle!,
                    style: TextStyle(
                      fontSize: 12,
                      color: tokens.textMuted,
                      height: 1.35,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 16),
          trailing,
        ],
      ),
    );
  }
}
