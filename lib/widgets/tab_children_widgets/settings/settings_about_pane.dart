part of '../settings_tab_child.dart';

// =============================================================================
// 7. ABOUT + LICENCES (Screens 36–37)
// =============================================================================

class _PackageLicenseInfo {
  const _PackageLicenseInfo({
    required this.name,
    required this.spdxLabel,
    required this.text,
  });

  final String name;
  final String spdxLabel;
  final String text;
}

String _detectSpdxLicense(String text) {
  final String lower = text.toLowerCase();
  if (lower.contains('apache license') ||
      lower.contains('apache-2.0') ||
      lower.contains('version 2.0, january 2004')) {
    return 'Apache-2.0';
  }
  if (lower.contains('neither the name of') ||
      lower.contains('specific prior written permission')) {
    return 'BSD-3-Clause';
  }
  if (lower.contains('redistribution and use in source and binary forms')) {
    return 'BSD-2-Clause';
  }
  if (lower.contains('permission is hereby granted, free of charge') ||
      lower.contains('mit license')) {
    return 'MIT';
  }
  if (lower.contains('mozilla public license')) {
    return 'MPL-2.0';
  }
  if (lower.contains('isc license') ||
      lower.contains('permission to use, copy, modify, and/or distribute')) {
    return 'ISC';
  }
  if (lower.contains('lesser general public license')) {
    return 'LGPL';
  }
  if (lower.contains('gnu general public license')) {
    return 'GPL';
  }
  if (lower.contains('zlib')) {
    return 'Zlib';
  }
  if (lower.contains('unlicense')) {
    return 'Unlicense';
  }
  return 'Custom';
}

List<_PackageLicenseInfo> _processPackageLicenses(
  List<(List<String>, List<String>)> rawEntries,
) {
  final Map<String, Set<String>> grouped = <String, Set<String>>{};
  for (final (List<String> packages, List<String> paragraphs) in rawEntries) {
    final String text = paragraphs.join('\n\n');
    for (final String pkg in packages) {
      grouped.putIfAbsent(pkg, () => <String>{}).add(text);
    }
  }
  final List<_PackageLicenseInfo> list =
      grouped.entries.map((MapEntry<String, Set<String>> e) {
        final String body = e.value.join('\n').trim();
        return _PackageLicenseInfo(
          name: e.key,
          spdxLabel: _detectSpdxLicense(body),
          text: body,
        );
      }).toList()..sort(
        (_PackageLicenseInfo a, _PackageLicenseInfo b) =>
            a.name.compareTo(b.name),
      );
  return list;
}

class _AboutSettingsPane extends StatefulWidget {
  const _AboutSettingsPane();

  @override
  State<_AboutSettingsPane> createState() => _AboutSettingsPaneState();
}

class _AboutSettingsPaneState extends State<_AboutSettingsPane> {
  Future<List<_PackageLicenseInfo>>? _licensesFuture;
  final ScrollController _licensesScrollController = ScrollController();
  bool _linksExpanded = false;
  bool _computerExpanded = false;
  bool _licencesExpanded = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      final AppUiPreferencesNotifier prefs = context
          .read<AppUiPreferencesNotifier>();
      final ReleaseUpdateService? releaseUpdates =
          Provider.of<ReleaseUpdateService?>(context, listen: false);
      if (prefs.autoCheckUpdates && releaseUpdates != null) {
        unawaited(releaseUpdates.checkNow());
      }
    });
  }

  @override
  void dispose() {
    _licensesScrollController.dispose();
    super.dispose();
  }

  static Future<List<_PackageLicenseInfo>> _loadPackageLicenses() async {
    final List<(List<String>, List<String>)> rawEntries =
        <(List<String>, List<String>)>[];
    await for (final LicenseEntry entry in LicenseRegistry.licenses) {
      rawEntries.add((
        entry.packages.toList(growable: false),
        <String>[
          for (final LicenseParagraph paragraph in entry.paragraphs)
            paragraph.text,
        ],
      ));
    }
    return await Isolate.run<List<_PackageLicenseInfo>>(
      () => _processPackageLicenses(rawEntries),
    );
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final AppUiPreferencesNotifier uiPrefs = context
        .watch<AppUiPreferencesNotifier>();
    final ReleaseUpdateService? releaseUpdates =
        Provider.of<ReleaseUpdateService?>(context);
    final List<MapEntry<String, String>> communityLinks =
        <MapEntry<String, String>>[
          MapEntry<String, String>(context.l10n.zenonNetwork, kWebsite),
          MapEntry<String, String>(
            context.l10n.zenonOrgCommunityForum,
            kOrgCommunityForum,
          ),
          MapEntry<String, String>(context.l10n.zenonTools, kTools),
          MapEntry<String, String>(
            context.l10n.zenonOrgCommunity,
            kOrgCommunityWebsite,
          ),
          MapEntry<String, String>(context.l10n.zenonHub, kHubCommunityWebsite),
          MapEntry<String, String>(context.l10n.zenonExplorer, kExplorer),
          MapEntry<String, String>(
            context.l10n.zenonHubExplorer,
            kHubCommunityExplorer,
          ),
          MapEntry<String, String>(context.l10n.zenonTwitter, kTwitter),
          MapEntry<String, String>(context.l10n.zenonDiscord, kDiscord),
          MapEntry<String, String>(context.l10n.zenonTelegram, kTelegram),
          MapEntry<String, String>(context.l10n.zenonMedium, kMedium),
          MapEntry<String, String>(context.l10n.zenonGithub, kGithub),
          MapEntry<String, String>(context.l10n.zenonBitcoinTalk, kBitcoinTalk),
          MapEntry<String, String>(context.l10n.zenonReddit, kReddit),
          MapEntry<String, String>(context.l10n.zenonYoutube, kYoutube),
          MapEntry<String, String>(context.l10n.zenonWiki, kWiki),
          MapEntry<String, String>(
            context.l10n.zenonOrgCommunityWiki,
            kOrgCommunityWiki,
          ),
          MapEntry<String, String>(context.l10n.zenonWhitepaper, kWhitepaper),
        ];

    return BlocBuilder<AboutBloc, AboutState>(
      builder: (BuildContext context, AboutState aboutState) {
        final bool isUsingEmbeddedNode = context.select(
          (NodeManagementBloc b) =>
              b.state.confirmedNode == kEmbeddedNode && !b.state.isDisconnected,
        );
        final AboutNodeInfo nodeInfo = aboutState is AboutPopulated
            ? aboutState.nodeInfo
            : const AboutNodeInfo();
        final String? detectedVer = isUsingEmbeddedNode
            ? nodeInfo.processInfo?.version
            : null;
        if (detectedVer != null &&
            releaseUpdates != null &&
            releaseUpdates.currentEmbeddedNodeVersion != detectedVer) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            releaseUpdates.setCurrentEmbeddedNodeVersion(detectedVer);
          });
        }
        final String shortCommit = gitCommitHash.length > 8
            ? gitCommitHash.substring(0, 8)
            : gitCommitHash;

        final Widget summaryCard = _buildSummaryCard(
          context,
          tokens,
          embeddedNodeVersion: detectedVer,
          shortCommit: shortCommit,
          releaseUpdates: releaseUpdates,
        );
        final Widget autoUpdatesCard = SyriusCard(
          padding: EdgeInsets.zero,
          child: _SettingsRow(
            title: context.l10n.automaticUpdateChecks,
            subtitle: context.l10n.checkGithubReleasesPeriodically,
            trailing: Switch(
              value: uiPrefs.autoCheckUpdates,
              onChanged: (bool enabled) {
                unawaited(uiPrefs.setAutoCheckUpdates(enabled));
                if (releaseUpdates != null) {
                  if (enabled) {
                    releaseUpdates.startPeriodicChecks();
                  } else {
                    releaseUpdates.stopPeriodicChecks();
                  }
                }
              },
            ),
          ),
        );
        final Widget linksCard = _buildLinksCard(
          context,
          tokens,
          communityLinks,
        );
        final Widget computerCard = _buildThisComputerCard(context, tokens);

        if (_licencesExpanded) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              summaryCard,
              const SizedBox(height: 12),
              autoUpdatesCard,
              const SizedBox(height: 12),
              linksCard,
              const SizedBox(height: 12),
              computerCard,
              const SizedBox(height: 12),
              Expanded(child: _buildExpandedLicencesCard(context, tokens)),
            ],
          );
        }

        return SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              summaryCard,
              const SizedBox(height: 12),
              autoUpdatesCard,
              const SizedBox(height: 12),
              linksCard,
              const SizedBox(height: 12),
              computerCard,
              const SizedBox(height: 12),
              _SettingsCollapsibleCard(
                title: context.l10n.licences,
                expanded: false,
                onToggle: () => setState(() {
                  _linksExpanded = false;
                  _computerExpanded = false;
                  _licencesExpanded = true;
                  _licensesFuture ??= _loadPackageLicenses();
                }),
                child: const SizedBox.shrink(),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildSummaryCard(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required String? embeddedNodeVersion,
    required String shortCommit,
    required ReleaseUpdateService? releaseUpdates,
  }) {
    final ReleaseInfo? syriusRel = releaseUpdates?.syriusRelease;
    final bool hasUpdate =
        (releaseUpdates?.hasSyriusUpdate ?? false) && syriusRel != null;
    final bool isChecking = releaseUpdates?.isChecking ?? false;

    return SyriusCard(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      child: SizedBox(
        width: double.infinity,
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 16,
          runSpacing: 12,
          children: <Widget>[
            Wrap(
              spacing: 24,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                const SyriusMetricBlock(label: 'Syrius', value: kWalletVersion),
                SyriusMetricBlock(
                  label: context.l10n.embeddedNode,
                  value: embeddedNodeVersion ?? '—',
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      context.l10n.build.toUpperCase(),
                      style: tokens.microLabelStyle(),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '$shortCommit · $gitCommitDate',
                      style: tokens.monoStyle(
                        fontSize: 12.5,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                if (hasUpdate)
                  SyriusStatusBadge(
                    label: context.l10n.versionIsOut(syriusRel.version),
                    tone: SyriusBadgeTone.release,
                  ),
                SyriusPillButton(
                  label: context.l10n.whatChanged,
                  compact: true,
                  onPressed: () => unawaited(
                    NavigationUtils.openUrl(
                      syriusRel?.htmlUrl ?? kGithubReleasesLink,
                    ),
                  ),
                ),
                if (hasUpdate)
                  SyriusGradientButton(
                    label: context.l10n.downloadAndVerify,
                    icon: Icons.download_outlined,
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    onPressed: () =>
                        unawaited(NavigationUtils.openUrl(syriusRel.htmlUrl)),
                  )
                else
                  SyriusGradientButton(
                    label: context.l10n.checkUpdate,
                    icon: Icons.refresh_rounded,
                    height: 36,
                    isLoading: isChecking,
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    onPressed: releaseUpdates != null
                        ? () => unawaited(releaseUpdates.checkNow(force: true))
                        : () => unawaited(
                            NavigationUtils.openUrl(kGithubReleasesLink),
                          ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLinksCard(
    BuildContext context,
    SyriusThemeTokens tokens,
    List<MapEntry<String, String>> communityLinks,
  ) {
    return _SettingsCollapsibleCard(
      title: context.l10n.links,
      count: communityLinks.length,
      trailingSummary: context.l10n.docsExplorersCommunity,
      expanded: _linksExpanded,
      onToggle: () => setState(() {
        _linksExpanded = !_linksExpanded;
        if (_linksExpanded) {
          _licencesExpanded = false;
        }
      }),
      child: Wrap(
        spacing: 12,
        runSpacing: 10,
        children: communityLinks
            .map(
              (MapEntry<String, String> item) => SizedBox(
                width: 240,
                child: InkWell(
                  onTap: () => unawaited(NavigationUtils.openUrl(item.value)),
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            item.key,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: tokens.textPrimary,
                            ),
                          ),
                        ),
                        Icon(
                          Icons.open_in_new,
                          size: 13,
                          color: tokens.textMuted,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            )
            .toList(),
      ),
    );
  }

  Widget _buildThisComputerCard(
    BuildContext context,
    SyriusThemeTokens tokens,
  ) {
    return _SettingsCollapsibleCard(
      title: context.l10n.thisComputer,
      trailingSummary: context.l10n.pathsPlatformWalletType,
      expanded: _computerExpanded,
      onToggle: () => setState(() {
        _computerExpanded = !_computerExpanded;
        if (_computerExpanded) {
          _licencesExpanded = false;
        }
      }),
      child: Column(
        children: <Widget>[
          _buildComputerPathRow(
            tokens,
            context.l10n.zenonMainDataPath,
            znnDefaultPaths.main.absolute.path,
          ),
          _buildComputerPathRow(
            tokens,
            context.l10n.syriusCachePath,
            znnDefaultPaths.cache.absolute.path,
          ),
          _buildComputerPathRow(
            tokens,
            context.l10n.syriusWalletPath,
            znnDefaultPaths.wallet.absolute.path,
          ),
          SyriusKeyValueRow(
            label: context.l10n.syriusWalletType,
            labelWidth: 165,
            value: Text(
              kWalletFile?.walletType ?? '-',
              style: tokens.monoStyle(fontSize: 12.5),
            ),
          ),
          SyriusKeyValueRow(
            label: context.l10n.zenonSdkVersion,
            labelWidth: 165,
            value: Text(znnSdkVersion, style: tokens.monoStyle(fontSize: 12.5)),
          ),
          SyriusKeyValueRow(
            label: context.l10n.clientHostname,
            labelWidth: 165,
            value: Text(
              Platform.localHostname,
              style: tokens.monoStyle(fontSize: 12.5),
            ),
          ),
          SyriusKeyValueRow(
            label: context.l10n.clientOperatingSystem,
            labelWidth: 165,
            value: Text(
              '${Platform.operatingSystem} '
              '(${Platform.numberOfProcessors} CPU)',
              style: tokens.monoStyle(fontSize: 12.5),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildExpandedLicencesCard(
    BuildContext context,
    SyriusThemeTokens tokens,
  ) {
    return SyriusCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          InkWell(
            onTap: () => setState(() => _licencesExpanded = false),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(8)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              child: Row(
                children: <Widget>[
                  Text(
                    context.l10n.licences,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: tokens.textPrimary,
                    ),
                  ),
                  const Spacer(),
                  Icon(
                    Icons.keyboard_arrow_down,
                    size: 16,
                    color: tokens.textMuted,
                  ),
                ],
              ),
            ),
          ),
          Divider(height: 1, color: tokens.border),
          Expanded(
            child: FutureBuilder<List<_PackageLicenseInfo>>(
              future: _licensesFuture,
              builder:
                  (
                    BuildContext context,
                    AsyncSnapshot<List<_PackageLicenseInfo>> snap,
                  ) {
                    if (snap.connectionState == ConnectionState.waiting) {
                      return const Center(child: SyriusLoadingWidget());
                    }
                    final List<_PackageLicenseInfo> packages =
                        snap.data ?? const <_PackageLicenseInfo>[];
                    return Scrollbar(
                      controller: _licensesScrollController,
                      thumbVisibility: true,
                      child: ListView.separated(
                        controller: _licensesScrollController,
                        itemCount: packages.length,
                        separatorBuilder: (_, _) =>
                            Divider(height: 1, color: tokens.border),
                        itemBuilder: (BuildContext context, int index) {
                          final _PackageLicenseInfo pkg = packages[index];
                          return InkWell(
                            onTap: () {
                              unawaited(
                                showSyriusBlurredDialog<void>(
                                  context: context,
                                  maxWidth: 580,
                                  builder: (_) => SyriusModalShell(
                                    title: '${pkg.name} (${pkg.spdxLabel})',
                                    child: SelectableText(
                                      pkg.text,
                                      style: tokens.monoStyle(
                                        fontSize: 11.5,
                                        color: tokens.textSecondary,
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 10,
                              ),
                              child: Row(
                                children: <Widget>[
                                  Expanded(
                                    flex: 3,
                                    child: Text(
                                      pkg.name,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: tokens.textPrimary,
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    flex: 2,
                                    child: Text(
                                      pkg.spdxLabel,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: tokens.textSecondary,
                                      ),
                                    ),
                                  ),
                                  Icon(
                                    Icons.chevron_right_rounded,
                                    size: 15,
                                    color: tokens.textMuted,
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    );
                  },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildComputerPathRow(
    SyriusThemeTokens tokens,
    String label,
    String path,
  ) {
    return SyriusKeyValueRow(
      label: label,
      labelWidth: 165,
      value: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              path,
              overflow: TextOverflow.ellipsis,
              style: tokens.monoStyle(
                fontSize: 12,
                color: tokens.textSecondary,
              ),
            ),
          ),
          CopyToClipboardButton(path),
          IconButton(
            iconSize: 15,
            splashRadius: 15,
            color: tokens.textMuted,
            onPressed: () => unawaited(OpenFilex.open(path)),
            icon: const Icon(Icons.open_in_new),
          ),
        ],
      ),
    );
  }
}
