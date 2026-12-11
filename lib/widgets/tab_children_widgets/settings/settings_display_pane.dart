part of '../settings_tab_child.dart';

// =============================================================================
// 4. DISPLAY (Screen 32)
// =============================================================================

class _DisplaySettingsPane extends StatelessWidget {
  const _DisplaySettingsPane();

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final AppThemeNotifier themeNotifier = context.watch<AppThemeNotifier>();
    final TextScalingNotifier scaleNotifier = context
        .watch<TextScalingNotifier>();
    final AppUiPreferencesNotifier uiPrefs = context
        .watch<AppUiPreferencesNotifier>();
    final SettingsDisplayCubit displayCubit = context
        .read<SettingsDisplayCubit>();
    final int clientChainId = context.select(
      (NodeManagementBloc b) => b.state.clientChainId,
    );

    final ThemeMode currentTheme =
        themeNotifier.currentThemeMode ?? ThemeMode.dark;
    final TextScaling rawScale =
        scaleNotifier.currentTextScaling ?? TextScaling.normal;
    final TextScaling normalizedScale = switch (rawScale) {
      TextScaling.small => TextScaling.small,
      TextScaling.large || TextScaling.huge => TextScaling.large,
      TextScaling.normal || TextScaling.system => TextScaling.normal,
    };

    const List<MapEntry<String, String>> explorers = <MapEntry<String, String>>[
      MapEntry<String, String>('explorer.zenon.network', kExplorer),
      MapEntry<String, String>('zenonhub.io/explorer', kHubCommunityExplorer),
    ];

    final String activeExplorerLabel =
        explorers
            .where(
              (MapEntry<String, String> e) =>
                  e.value == uiPrefs.selectedExplorer,
            )
            .firstOrNull
            ?.key ??
        explorers.first.key;
    final bool onMainnet = clientChainId == kChainIdDefaultValue;

    return SyriusCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: <Widget>[
          _SettingsRow(
            title: context.l10n.theme,
            trailing: SyriusSegmentedControl<ThemeMode>(
              selected: currentTheme,
              onChanged: (ThemeMode mode) {
                themeNotifier.changeThemeMode(mode);
                unawaited(
                  displayCubit.confirmThemeMode(
                    themeMode: mode,
                    errorTitle: context.l10n.themeModeChangeFailed,
                  ),
                );
              },
              options: <SyriusSegmentOption<ThemeMode>>[
                SyriusSegmentOption<ThemeMode>(
                  value: ThemeMode.system,
                  label: context.l10n.system,
                ),
                SyriusSegmentOption<ThemeMode>(
                  value: ThemeMode.dark,
                  label: context.l10n.dark,
                ),
                SyriusSegmentOption<ThemeMode>(
                  value: ThemeMode.light,
                  label: context.l10n.light,
                ),
              ],
            ),
          ),
          Divider(height: 1, color: tokens.border),
          _SettingsRow(
            title: context.l10n.textSize,
            trailing: SyriusSegmentedControl<TextScaling>(
              selected: normalizedScale,
              onChanged: (TextScaling scale) {
                scaleNotifier.changeTextScaling(scale);
                unawaited(
                  displayCubit.confirmTextScaling(
                    textScaling: scale,
                    errorTitle: context.l10n.textScaleChangeFailed,
                  ),
                );
              },
              options: <SyriusSegmentOption<TextScaling>>[
                SyriusSegmentOption<TextScaling>(
                  value: TextScaling.small,
                  label: context.l10n.small,
                ),
                SyriusSegmentOption<TextScaling>(
                  value: TextScaling.normal,
                  label: context.l10n.defaultLabel,
                ),
                SyriusSegmentOption<TextScaling>(
                  value: TextScaling.large,
                  label: context.l10n.large,
                ),
              ],
            ),
          ),
          Divider(height: 1, color: tokens.border),
          _SettingsRow(
            title: context.l10n.language,
            trailing: Tooltip(
              message: context.l10n.englishOnlyLanguageAvailable,
              child: Container(
                height: 30,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: tokens.surfaceSubtle,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: tokens.border),
                ),
                child: Text(
                  context.l10n.english,
                  style: TextStyle(fontSize: 12.5, color: tokens.textSecondary),
                ),
              ),
            ),
          ),
          Divider(height: 1, color: tokens.border),
          _SettingsRow(
            title: context.l10n.menu,
            subtitle: context.l10n.iconsOnlyLabelsOnHover,
            trailing: SyriusSegmentedControl<bool>(
              selected: uiPrefs.sidebarExpanded,
              onChanged: (bool expanded) {
                uiPrefs.sidebarExpanded = expanded;
              },
              options: <SyriusSegmentOption<bool>>[
                SyriusSegmentOption<bool>(
                  value: false,
                  label: context.l10n.icons,
                ),
                SyriusSegmentOption<bool>(
                  value: true,
                  label: context.l10n.labels,
                ),
              ],
            ),
          ),
          Divider(height: 1, color: tokens.border),
          _SettingsRow(
            title: context.l10n.hideBalances,
            subtitle: context.l10n.alsoTheEyeOnHome,
            trailing: Switch(
              value: uiPrefs.hideBalances,
              onChanged: (bool v) => uiPrefs.hideBalances = v,
            ),
          ),
          Divider(height: 1, color: tokens.border),
          _SettingsRow(
            title: context.l10n.dollarValues,
            subtitle: context.l10n.znnAndQsrAtCoingeckoPrice,
            trailing: Switch(
              value: uiPrefs.showFiatValues,
              onChanged: (bool v) => uiPrefs.showFiatValues = v,
            ),
          ),
          Divider(height: 1, color: tokens.border),
          _SettingsRow(
            title: context.l10n.explorer,
            subtitle: context.l10n.linksFollowChainNoneOffChainOne,
            trailing: onMainnet
                ? SyriusPopupMenuButton<String>(
                    onSelected: uiPrefs.setSelectedExplorer,
                    options: explorers
                        .map(
                          (MapEntry<String, String> e) =>
                              SyriusPopupMenuOption<String>(
                                value: e.value,
                                label: e.key,
                                selected: e.value == uiPrefs.selectedExplorer,
                              ),
                        )
                        .toList(),
                    child: Container(
                      height: 30,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: tokens.surfaceSubtle,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: tokens.border),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            activeExplorerLabel,
                            style: tokens.monoStyle(
                              fontSize: 12,
                              color: tokens.textPrimary,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Icon(
                            Icons.keyboard_arrow_down,
                            size: 14,
                            color: tokens.textMuted,
                          ),
                        ],
                      ),
                    ),
                  )
                : Container(
                    height: 30,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: tokens.surfaceSubtle,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: tokens.border),
                    ),
                    child: Text(
                      context.l10n.noneOffChainOne,
                      style: TextStyle(fontSize: 12, color: tokens.textMuted),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
