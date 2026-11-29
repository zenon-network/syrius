import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_vector_icons/flutter_vector_icons.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/extensions/buildcontext_extension.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/syrius_theme_tokens.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/main_app_container.dart';

/// Collapsible left navigation rail matching Screens 01 and 02 (`56 px` icon
/// rail springing to `200 px` with labels, borderless `8 px` `--card` active
/// item, `<kbd>` shortcut tooltips, and pink bell dot with `--bg` cutout).
class SyriusNavigationRail extends StatelessWidget {
  /// Creates a [SyriusNavigationRail].
  const SyriusNavigationRail({
    required this.activeTab,
    required this.isExpanded,
    required this.hasUnreadNotifications,
    required this.isNotificationsOpen,
    required this.onToggleExpanded,
    required this.onTabSelected,
    required this.onNotificationsPressed,
    required this.onLockPressed,
    super.key,
  });

  /// Currently active navigation tab.
  final Tabs activeTab;

  /// Whether labels are shown alongside icons (`200px` vs `56px`).
  final bool isExpanded;

  /// Displays a pink badge dot on the Notifications bell when true.
  final bool hasUnreadNotifications;

  /// Highlights the Notifications item when the slide-over drawer is open.
  final bool isNotificationsOpen;

  /// Toggles collapsed/expanded rail state.
  final VoidCallback onToggleExpanded;

  /// Called when the user selects a navigation destination.
  final ValueChanged<Tabs> onTabSelected;

  /// Called when the user clicks the Notifications bell.
  final VoidCallback onNotificationsPressed;

  /// Called when the user clicks the Lock action.
  final VoidCallback onLockPressed;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final String mod = defaultTargetPlatform == TargetPlatform.macOS
        ? 'Cmd'
        : 'Ctrl';
    final bool isNodesSelected =
        activeTab == Tabs.pillars || activeTab == Tabs.sentinels;
    final bool isSettingsSelected =
        activeTab == Tabs.settings ||
        activeTab == Tabs.help ||
        activeTab == Tabs.walletConnect;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      curve: const Cubic(0.2, 0.8, 0.2, 1),
      width: isExpanded ? 200 : 56,
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _RailExpandButton(isExpanded: isExpanded, onTap: onToggleExpanded),
          const SizedBox(height: 4),
          _RailItem(
            icon: Icons.home_outlined,
            activeIcon: Icons.home_rounded,
            label: context.l10n.home,
            shortcutHint: '$mod 1',
            selected: activeTab == Tabs.dashboard && !isNotificationsOpen,
            expanded: isExpanded,
            onTap: () => onTabSelected(Tabs.dashboard),
          ),
          _RailItem(
            icon: Icons.send_outlined,
            activeIcon: Icons.send_rounded,
            label: context.l10n.transfer,
            shortcutHint: '$mod 2',
            selected: activeTab == Tabs.transfer && !isNotificationsOpen,
            expanded: isExpanded,
            onTap: () => onTabSelected(Tabs.transfer),
          ),
          _RailItem(
            icon: MaterialCommunityIcons.chart_donut,
            activeIcon: MaterialCommunityIcons.chart_donut,
            label: context.l10n.staking,
            shortcutHint: '$mod 3',
            selected: activeTab == Tabs.staking && !isNotificationsOpen,
            expanded: isExpanded,
            onTap: () => onTabSelected(Tabs.staking),
          ),
          _RailItem(
            icon: Icons.layers_outlined,
            activeIcon: Icons.layers_rounded,
            label: context.l10n.nodes,
            shortcutHint: '$mod 4',
            selected: isNodesSelected && !isNotificationsOpen,
            expanded: isExpanded,
            onTap: () => onTabSelected(Tabs.pillars),
          ),
          _RailItem(
            icon: Icons.bolt_outlined,
            activeIcon: Icons.bolt_rounded,
            label: context.l10n.plasma,
            shortcutHint: '$mod 5',
            selected: activeTab == Tabs.plasma && !isNotificationsOpen,
            expanded: isExpanded,
            onTap: () => onTabSelected(Tabs.plasma),
          ),
          _RailItem(
            icon: Icons.adjust_outlined,
            activeIcon: Icons.adjust_rounded,
            label: context.l10n.tokens,
            shortcutHint: '$mod 6',
            selected: activeTab == Tabs.tokens && !isNotificationsOpen,
            expanded: isExpanded,
            onTap: () => onTabSelected(Tabs.tokens),
          ),
          _RailItem(
            icon: Icons.swap_horiz_rounded,
            activeIcon: Icons.swap_horiz_rounded,
            label: context.l10n.swap,
            shortcutHint: '$mod 7',
            selected: activeTab == Tabs.p2pSwap && !isNotificationsOpen,
            expanded: isExpanded,
            onTap: () => onTabSelected(Tabs.p2pSwap),
          ),
          _RailItem(
            icon: MaterialCommunityIcons.rocket_outline,
            activeIcon: MaterialCommunityIcons.rocket,
            label: context.l10n.accelerator,
            shortcutHint: '$mod 8',
            selected: activeTab == Tabs.accelerator && !isNotificationsOpen,
            expanded: isExpanded,
            onTap: () => onTabSelected(Tabs.accelerator),
          ),
          const Spacer(),
          _RailItem(
            icon: Icons.notifications_none_outlined,
            activeIcon: Icons.notifications_rounded,
            label: context.l10n.notifications,
            selected: isNotificationsOpen || activeTab == Tabs.notifications,
            expanded: isExpanded,
            showBadgeDot: hasUnreadNotifications,
            badgeColor: tokens.pinkBrand,
            onTap: onNotificationsPressed,
          ),
          _RailItem(
            icon: Icons.settings_outlined,
            activeIcon: Icons.settings_rounded,
            label: context.l10n.settings,
            shortcutHint: '$mod ,',
            selected: isSettingsSelected && !isNotificationsOpen,
            expanded: isExpanded,
            onTap: () => onTabSelected(Tabs.settings),
          ),
          _RailItem(
            icon: Icons.lock_outline_rounded,
            activeIcon: Icons.lock_rounded,
            label: context.l10n.lock,
            shortcutHint: '$mod L',
            selected: activeTab == Tabs.lock,
            expanded: isExpanded,
            onTap: onLockPressed,
          ),
        ],
      ),
    );
  }
}

class _RailExpandButton extends StatelessWidget {
  const _RailExpandButton({required this.isExpanded, required this.onTap});

  final bool isExpanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final String label = isExpanded ? context.l10n.icons : context.l10n.labels;
    return Align(
      alignment: Alignment.centerLeft,
      child: Semantics(
        label: label,
        button: true,
        child: _RailHoverTooltip(
          enabled: !isExpanded,
          label: label,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              width: 40,
              height: 32,
              child: Icon(
                isExpanded ? Icons.chevron_left : Icons.chevron_right,
                size: 18,
                color: tokens.textMuted,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RailItem extends StatefulWidget {
  const _RailItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.selected,
    required this.expanded,
    required this.onTap,
    this.shortcutHint,
    this.showBadgeDot = false,
    this.badgeColor,
  });

  final IconData icon;
  final IconData activeIcon;
  final String label;
  final String? shortcutHint;
  final bool selected;
  final bool expanded;
  final VoidCallback onTap;
  final bool showBadgeDot;
  final Color? badgeColor;

  @override
  State<_RailItem> createState() => _RailItemState();
}

class _RailItemState extends State<_RailItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final Color iconColor = widget.selected
        ? tokens.znnInk
        : _hovered
        ? tokens.textPrimary
        : tokens.textSecondary;
    final Color bgColor = widget.selected
        ? tokens.railActiveSurface
        : Colors.transparent;

    final Widget iconWidget = SizedBox(
      width: 20,
      height: 20,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: <Widget>[
          Icon(
            widget.selected ? widget.activeIcon : widget.icon,
            size: 18,
            color: iconColor,
          ),
          if (widget.showBadgeDot)
            Positioned(
              right: -3,
              top: -3,
              child: Container(
                width: 11,
                height: 11,
                decoration: BoxDecoration(
                  color: widget.badgeColor ?? tokens.pinkBrand,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: tokens.shellBackground,
                    width: 2,
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    return _RailHoverTooltip(
      enabled: !widget.expanded,
      label: widget.label,
      shortcutHint: widget.shortcutHint,
      onHoverChanged: (bool hovered) {
        if (_hovered != hovered) {
          setState(() => _hovered = hovered);
        }
      },
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 40,
          margin: const EdgeInsets.symmetric(vertical: 1),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(8),
          ),
          child: ClipRect(
            child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                final bool showLabel =
                    widget.expanded && constraints.maxWidth >= 44;
                return Row(
                  children: <Widget>[
                    iconWidget,
                    if (showLabel) ...<Widget>[
                      const SizedBox(width: 12),
                      Expanded(
                        child: AnimatedOpacity(
                          duration: const Duration(milliseconds: 150),
                          opacity: showLabel ? 1 : 0,
                          child: Text(
                            widget.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: widget.selected
                                  ? FontWeight.w500
                                  : FontWeight.w400,
                              color: widget.selected
                                  ? tokens.textPrimary
                                  : _hovered
                                  ? tokens.textPrimary
                                  : tokens.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _RailHoverTooltip extends StatefulWidget {
  const _RailHoverTooltip({
    required this.enabled,
    required this.label,
    required this.child,
    this.shortcutHint,
    this.onHoverChanged,
  });

  final bool enabled;
  final String label;
  final String? shortcutHint;
  final ValueChanged<bool>? onHoverChanged;
  final Widget child;

  @override
  State<_RailHoverTooltip> createState() => _RailHoverTooltipState();
}

class _RailHoverTooltipState extends State<_RailHoverTooltip> {
  final LayerLink _layerLink = LayerLink();
  final OverlayPortalController _overlayController = OverlayPortalController();
  bool _hovered = false;

  void _showTooltip() {
    if (!widget.enabled || !mounted) {
      return;
    }
    if (!_overlayController.isShowing) {
      _overlayController.show();
    }
  }

  void _hideTooltip() {
    if (_overlayController.isShowing) {
      _overlayController.hide();
    }
  }

  @override
  void didUpdateWidget(covariant _RailHoverTooltip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && _overlayController.isShowing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !widget.enabled && _overlayController.isShowing) {
          _overlayController.hide();
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool isDark = context.isDarkMode;

    return OverlayPortal(
      controller: _overlayController,
      overlayChildBuilder: (_) {
        if (!widget.enabled || !_hovered) {
          return const SizedBox.shrink();
        }
        return Positioned(
          top: 0,
          left: 0,
          child: CompositedTransformFollower(
            link: _layerLink,
            showWhenUnlinked: false,
            targetAnchor: Alignment.centerRight,
            followerAnchor: Alignment.centerLeft,
            offset: const Offset(10, 0),
            child: IgnorePointer(
              child: Material(
                type: MaterialType.transparency,
                child: _RailTooltipBubble(
                  tokens: tokens,
                  isDark: isDark,
                  label: widget.label,
                  shortcutHint: widget.shortcutHint,
                ),
              ),
            ),
          ),
        );
      },
      child: CompositedTransformTarget(
        link: _layerLink,
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (_) => _hideTooltip(),
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            onEnter: (_) {
              if (!_hovered) {
                setState(() => _hovered = true);
                widget.onHoverChanged?.call(true);
              }
              _showTooltip();
            },
            onExit: (_) {
              if (_hovered) {
                setState(() => _hovered = false);
                widget.onHoverChanged?.call(false);
              }
              _hideTooltip();
            },
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

class _RailTooltipBubble extends StatelessWidget {
  const _RailTooltipBubble({
    required this.tokens,
    required this.isDark,
    required this.label,
    this.shortcutHint,
  });

  final SyriusThemeTokens tokens;
  final bool isDark;
  final String label;
  final String? shortcutHint;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('rail_hover_tooltip'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: tokens.surfaceLevel3,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: tokens.border),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.14),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            label,
            style: TextStyle(fontSize: 12.5, color: tokens.textPrimary),
          ),
          if (shortcutHint != null) ...<Widget>[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: tokens.border),
              ),
              child: Text(
                shortcutHint!,
                style: tokens.monoStyle(
                  fontSize: 11,
                  color: tokens.textSecondary,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
