import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/accelerator_pillar/accelerator_pillar.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/accelerator_project_details/accelerator_project_details.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/accelerator_projects/accelerator_projects.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/create_phase_stepper/create_phase_stepper.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/update_phase_stepper/update_phase_stepper.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/screens/screens.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Displays detailed funding stats, phase management, and Pillar voting for an
/// Accelerator-Z project (Screen 29).
class ProjectDetailsScreen extends StatelessWidget {
  /// Creates a [ProjectDetailsScreen].
  const ProjectDetailsScreen({
    required this._project,
    required this._pillarInfo,
    required this._onStepperNotificationSeeMorePressed,
    this._activePillarCount,
    this._refreshProjectBloc,
    this._voteProjectBloc,
    this._voteBreakdownBloc,
    super.key,
  });

  final VoidCallback _onStepperNotificationSeeMorePressed;
  final AcceleratorProject _project;
  final PillarInfo? _pillarInfo;
  final int? _activePillarCount;
  final RefreshProjectBloc? _refreshProjectBloc;
  final VoteProjectBloc? _voteProjectBloc;
  final ProjectVoteBreakdownBloc? _voteBreakdownBloc;

  @override
  Widget build(BuildContext context) {
    final RefreshProjectBloc? providedBloc = _refreshProjectBloc;
    final VoteProjectBloc? providedVoteBloc = _voteProjectBloc;
    final Zenon? znn = zenon;
    final bool hasVoteBloc = providedVoteBloc != null || znn != null;
    final Widget view = _View(
      projectId: _project.id,
      pillarInfo: _pillarInfo,
      activePillarCount: _activePillarCount,
      onStepperNotificationSeeMorePressed: _onStepperNotificationSeeMorePressed,
      voteBreakdownBloc: _voteBreakdownBloc,
      hasVoteBloc: hasVoteBloc,
    );

    final List<SingleChildWidget> providers = <SingleChildWidget>[
      if (providedBloc != null)
        BlocProvider<RefreshProjectBloc>.value(value: providedBloc)
      else
        BlocProvider<RefreshProjectBloc>(
          create: (_) =>
              RefreshProjectBloc(zenon: znn!)
                ..add(RefreshProjectRequested(projectId: _project.id)),
        ),
      if (providedVoteBloc != null)
        BlocProvider<VoteProjectBloc>.value(value: providedVoteBloc)
      else if (znn != null)
        BlocProvider<VoteProjectBloc>(
          create: (_) => VoteProjectBloc(
            accountBlockUtils: AccountBlockUtils(),
            zenon: znn,
          ),
        ),
    ];

    return MultiBlocProvider(providers: providers, child: view);
  }
}

class _View extends StatefulWidget {
  const _View({
    required this._projectId,
    required this._pillarInfo,
    required this._onStepperNotificationSeeMorePressed,
    required this._hasVoteBloc,
    this._activePillarCount,
    this._voteBreakdownBloc,
  });

  final Hash _projectId;
  final VoidCallback _onStepperNotificationSeeMorePressed;
  final bool _hasVoteBloc;
  final PillarInfo? _pillarInfo;
  final int? _activePillarCount;
  final ProjectVoteBreakdownBloc? _voteBreakdownBloc;

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> {
  static final DateFormat _dateFormat = DateFormat('d MMM yyyy');
  static final NumberFormat _amountFormat = NumberFormat('#,##0.####');

  Project? _lastProject;
  int _refreshGeneration = 0;
  Hash? _selectedPhaseId;

  static String _formatAmount(BigInt raw) {
    final String plain = raw.addDecimals(coinDecimals);
    final double? parsed = double.tryParse(plain);
    return parsed != null ? _amountFormat.format(parsed) : plain;
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;

    final Widget scaffold = Scaffold(
      backgroundColor: tokens.shellBackground,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: BlocConsumer<RefreshProjectBloc, RefreshProjectState>(
            listener: (BuildContext context, RefreshProjectState state) {
              if (state is RefreshProjectPopulated && _lastProject != null) {
                setState(() {
                  _refreshGeneration++;
                });
              } else if (state is RefreshProjectFailure) {
                _lastProject = null;
              }
            },
            builder: (BuildContext context, RefreshProjectState state) {
              if (state is RefreshProjectPopulated) {
                _lastProject = state.project;
                return _buildScreenLayout(
                  context,
                  tokens,
                  state.project,
                  isRefreshing: false,
                );
              }
              if (state is RefreshProjectLoading && _lastProject != null) {
                return _buildScreenLayout(
                  context,
                  tokens,
                  _lastProject!,
                  isRefreshing: true,
                );
              }
              return switch (state) {
                RefreshProjectInitial() ||
                RefreshProjectLoading() => _buildStatusShell(
                  context,
                  tokens,
                  child: const Center(child: SyriusLoadingWidget()),
                ),
                RefreshProjectFailure(:final SyriusException exception) =>
                  _buildStatusShell(
                    context,
                    tokens,
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          SyriusErrorWidget(exception),
                          const SizedBox(height: 16),
                          SyriusPillButton(
                            label: context.l10n.retry,
                            onPressed: () {
                              context.read<RefreshProjectBloc>().add(
                                RefreshProjectRequested(
                                  projectId: widget._projectId,
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                RefreshProjectPopulated(:final Project project) =>
                  _buildScreenLayout(
                    context,
                    tokens,
                    project,
                    isRefreshing: false,
                  ),
              };
            },
          ),
        ),
      ),
    );

    if (!widget._hasVoteBloc) {
      return scaffold;
    }

    return BlocListener<VoteProjectBloc, VoteProjectState>(
      listener: (BuildContext context, VoteProjectState state) {
        if (state is VoteProjectDone) {
          final Project? current = _lastProject;
          if (current != null) {
            context.read<RefreshProjectBloc>().add(
              RefreshProjectRequested(projectId: current.id),
            );
          }
          setState(() {
            _refreshGeneration++;
          });
        } else if (state is VoteProjectFailure) {
          unawaited(
            NotificationUtils.sendNotificationError(
              state.exception is NoPillarForAddressException
                  ? context.l10n.addressOwnsOrProducesNoPillar
                  : state.exception,
              context.l10n.errorVotingProject,
            ),
          );
        }
      },
      child: scaffold,
    );
  }

  Widget _buildStatusShell(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required Widget child,
  }) {
    return SyriusCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            child: Row(
              children: <Widget>[
                SyriusGhostButton(
                  label: context.l10n.projects,
                  icon: Icons.chevron_left,
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
              ],
            ),
          ),
          const SyriusDivider(),
          Expanded(child: child),
        ],
      ),
    );
  }

  Widget _buildScreenLayout(
    BuildContext context,
    SyriusThemeTokens tokens,
    Project project, {
    required bool isRefreshing,
  }) {
    final AppUiPreferencesNotifier? uiPrefs =
        Provider.of<AppUiPreferencesNotifier?>(context);
    final bool showPillarMode =
        widget._pillarInfo != null &&
        (uiPrefs?.pillarMode ?? FeatureDisplayMode.auto) !=
            FeatureDisplayMode.off;

    final bool isProjectOwner = project.owner.toString() == kSelectedAddress;
    final bool canCreatePhase = canCreateAcceleratorPhase(
      project,
      kSelectedAddress,
    );
    final int totalPillars = widget._activePillarCount ?? kNumOfPillars ?? 0;

    Phase? activePhase;
    if (project.phases.isNotEmpty) {
      if (_selectedPhaseId != null) {
        for (final Phase p in project.phases) {
          if (p.id == _selectedPhaseId) {
            activePhase = p;
            break;
          }
        }
      }
      activePhase ??= project.phases.last;
    }

    final AcceleratorProject voteTarget =
        (activePhase != null &&
            (activePhase.status == AcceleratorProjectStatus.voting ||
                activePhase.status == AcceleratorProjectStatus.active))
        ? activePhase
        : project;

    void refreshProject() {
      if (context.mounted) {
        context.read<RefreshProjectBloc>().add(
          RefreshProjectRequested(projectId: project.id),
        );
      }
    }

    final bool hasVotingTarget =
        voteTarget.status == AcceleratorProjectStatus.voting ||
        (voteTarget is Phase &&
            voteTarget.status == AcceleratorProjectStatus.active);

    return SyriusCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _buildHeaderBar(
            context,
            tokens,
            project: project,
            uiPrefs: uiPrefs,
            showYourVoteBadge: showPillarMode && hasVotingTarget,
            isRefreshing: isRefreshing,
            refreshProject: refreshProject,
          ),
          const SyriusDivider(),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        _buildProjectMetadata(
                          context,
                          tokens,
                          project,
                          uiPrefs: uiPrefs,
                        ),
                        const SizedBox(height: 16),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 640),
                          child: Text(
                            project.description,
                            style: TextStyle(
                              fontSize: 14,
                              height: 1.55,
                              color: tokens.textSecondary,
                            ),
                          ),
                        ),
                        const SizedBox(height: 22),
                        _buildPhasesCard(
                          context,
                          tokens,
                          project: project,
                          isProjectOwner: isProjectOwner,
                          canCreatePhase: canCreatePhase,
                          selectedPhase: activePhase,
                          refreshProject: refreshProject,
                        ),
                      ],
                    ),
                  ),
                ),
                VerticalDivider(width: 1, color: tokens.border),
                SizedBox(
                  width: 320,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    child: _ProjectVotingSidebar(
                      key: ValueKey<String>(
                        '${voteTarget.id}_$_refreshGeneration',
                      ),
                      target: voteTarget,
                      phaseNumber: activePhase != null
                          ? project.phases.indexOf(activePhase) + 1
                          : null,
                      pillarInfo: showPillarMode ? widget._pillarInfo : null,
                      totalPillars: totalPillars,
                      onVoted: refreshProject,
                      voteBreakdownBloc: widget._voteBreakdownBloc,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeaderBar(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required Project project,
    required AppUiPreferencesNotifier? uiPrefs,
    required bool showYourVoteBadge,
    required bool isRefreshing,
    required VoidCallback refreshProject,
  }) {
    final String explorerBase = uiPrefs?.selectedExplorer ?? kExplorer;
    final String explorerUrl = '${explorerBase}project/${project.id}';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      child: Row(
        children: <Widget>[
          SyriusGhostButton(
            label: context.l10n.projects,
            icon: Icons.chevron_left,
            onPressed: () => Navigator.of(context).pop(),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Row(
              children: <Widget>[
                Flexible(
                  child: Text(
                    project.name,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: tokens.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                if (showYourVoteBadge)
                  SyriusStatusBadge(
                    label: context.l10n.yourVote,
                    tone: SyriusBadgeTone.warning,
                    icon: Icons.how_to_vote_outlined,
                  )
                else
                  _buildStatusBadge(context, project.status),
              ],
            ),
          ),
          const SizedBox(width: 10),
          if (project.url.isNotEmpty) ...<Widget>[
            SyriusGhostButton(
              label: context.l10n.article,
              icon: Icons.open_in_new,
              onPressed: () => unawaited(NavigationUtils.openUrl(project.url)),
            ),
            const SizedBox(width: 6),
          ],
          SyriusGhostButton(
            label: context.l10n.explorer,
            icon: Icons.open_in_new,
            onPressed: () => unawaited(NavigationUtils.openUrl(explorerUrl)),
          ),
          const SizedBox(width: 4),
          SizedBox.square(
            key: const Key('project_details_refresh_button'),
            dimension: 30,
            child: isRefreshing
                ? Center(
                    child: SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          tokens.textSecondary,
                        ),
                      ),
                    ),
                  )
                : IconButton(
                    tooltip: context.l10n.refresh,
                    padding: EdgeInsets.zero,
                    iconSize: 16,
                    color: tokens.textMuted,
                    onPressed: refreshProject,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildProjectMetadata(
    BuildContext context,
    SyriusThemeTokens tokens,
    Project project, {
    required AppUiPreferencesNotifier? uiPrefs,
  }) {
    final DateTime created = DateTime.fromMillisecondsSinceEpoch(
      project.creationTimestamp * 1000,
    );
    final String ownerStr = project.owner.toString();
    final String ownerLabel =
        uiPrefs?.contactLabelFor(ownerStr) ??
        kAddressLabelMap[ownerStr] ??
        project.owner.toShortString();

    return Wrap(
      spacing: 32,
      runSpacing: 12,
      children: <Widget>[
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              context.l10n.budget.toUpperCase(),
              style: tokens.microLabelStyle(),
            ),
            const SizedBox(height: 4),
            RichText(
              text: TextSpan(
                style: tokens.monoStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w500,
                  color: tokens.textPrimary,
                ),
                children: <InlineSpan>[
                  TextSpan(
                    text:
                        '${_formatAmount(project.znnFundsNeeded)} '
                        '${kZnnCoin.symbol}',
                  ),
                  TextSpan(
                    text:
                        ' · ${_formatAmount(project.qsrFundsNeeded)} '
                        '${kQsrCoin.symbol}',
                    style: tokens.monoStyle(
                      fontSize: 13.5,
                      color: tokens.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              context.l10n.owner.toUpperCase(),
              style: tokens.microLabelStyle(),
            ),
            const SizedBox(height: 6),
            Text(
              ownerLabel,
              style: tokens.monoStyle(
                fontSize: 13.5,
                color: tokens.textPrimary,
              ),
            ),
          ],
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              context.l10n.created.toUpperCase(),
              style: tokens.microLabelStyle(),
            ),
            const SizedBox(height: 6),
            Text(
              _dateFormat.format(created),
              style: tokens.monoStyle(
                fontSize: 13.5,
                color: tokens.textPrimary,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildPhasesCard(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required Project project,
    required bool isProjectOwner,
    required bool canCreatePhase,
    required Phase? selectedPhase,
    required VoidCallback refreshProject,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: tokens.surfaceElevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: tokens.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
            child: Row(
              children: <Widget>[
                Text(
                  context.l10n.phases,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${project.phases.length}',
                  style: tokens.monoStyle(
                    fontSize: 12.5,
                    color: tokens.textMuted,
                  ),
                ),
                const Spacer(),
                if (isProjectOwner)
                  SyriusPillButton(
                    label: context.l10n.createPhase,
                    compact: true,
                    onPressed: canCreatePhase
                        ? () =>
                              _openCreatePhase(context, project, refreshProject)
                        : null,
                  ),
              ],
            ),
          ),
          const SyriusDivider(),
          if (project.phases.isEmpty)
            Padding(
              padding: const EdgeInsets.all(20),
              child: Text(
                context.l10n.projectHasNoPhases,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: tokens.textMuted),
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: project.phases.length,
              separatorBuilder: (_, _) => const SyriusDivider(),
              itemBuilder: (BuildContext context, int index) {
                final Phase phase = project.phases[index];
                final bool isSelected = selectedPhase?.id == phase.id;
                final VoteBreakdown v = phase.voteBreakdown;
                final int abstain = (v.total - v.yes - v.no).clamp(0, 1 << 20);
                return InkWell(
                  onTap: () => setState(() => _selectedPhaseId = phase.id),
                  child: Container(
                    color: isSelected
                        ? tokens.surfaceLevel3.withValues(alpha: 0.55)
                        : Colors.transparent,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          flex: 4,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                '${index + 1} · ${phase.name}',
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w500,
                                  color: tokens.textPrimary,
                                ),
                              ),
                              if (phase.url.isNotEmpty) ...<Widget>[
                                const SizedBox(height: 2),
                                InkWell(
                                  onTap: () => unawaited(
                                    NavigationUtils.openUrl(phase.url),
                                  ),
                                  child: Text(
                                    phase.url,
                                    overflow: TextOverflow.ellipsis,
                                    style: tokens
                                        .monoStyle(
                                          fontSize: 11.5,
                                          color: tokens.znnInk,
                                        )
                                        .copyWith(
                                          decoration: TextDecoration.underline,
                                          decorationColor: tokens.znnInk,
                                        ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        Expanded(
                          flex: 2,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: <Widget>[
                              Text(
                                '${_formatAmount(phase.znnFundsNeeded)} '
                                '${kZnnCoin.symbol}',
                                style: tokens.monoStyle(
                                  fontSize: 12.5,
                                  color: tokens.textPrimary,
                                ),
                              ),
                              Text(
                                '${_formatAmount(phase.qsrFundsNeeded)} '
                                '${kQsrCoin.symbol}',
                                style: tokens.monoStyle(
                                  fontSize: 11.5,
                                  color: tokens.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 16),
                        SizedBox(
                          width: 148,
                          child: Row(
                            children: <Widget>[
                              SyriusVoteBreakdownBar(
                                yesCount: v.yes,
                                noCount: v.no,
                                abstainCount: abstain,
                                width: 72,
                                height: 5,
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  '${v.yes} · ${v.no} · $abstain',
                                  overflow: TextOverflow.ellipsis,
                                  style: tokens.monoStyle(
                                    fontSize: 11.5,
                                    color: tokens.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        _buildStatusBadge(context, phase.status),
                        if (canUpdateAcceleratorPhase(
                          project: project,
                          phase: phase,
                          selectedAddress: kSelectedAddress,
                        ))
                          IconButton(
                            tooltip: context.l10n.updatePhase,
                            iconSize: 15,
                            splashRadius: 16,
                            color: tokens.textMuted,
                            onPressed: () => _openUpdatePhase(
                              context,
                              project,
                              phase,
                              refreshProject,
                            ),
                            icon: const Icon(Icons.edit_outlined),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  void _openCreatePhase(
    BuildContext context,
    Project project,
    VoidCallback refreshProject,
  ) {
    Navigator.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (BuildContext ctx) => StepperScreen(
          breadcrumbParent: project.name,
          title: ctx.l10n.createPhase,
          stepper: CreatePhaseStepperPage(
            project: project,
            onPhaseCreated: refreshProject,
          ),
          onStepperNotificationSeeMorePressed:
              widget._onStepperNotificationSeeMorePressed,
        ),
      ),
    );
  }

  void _openUpdatePhase(
    BuildContext context,
    Project project,
    Phase phase,
    VoidCallback refreshProject,
  ) {
    Navigator.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (BuildContext ctx) => StepperScreen(
          breadcrumbParent: project.name,
          title: ctx.l10n.updatePhase,
          stepper: UpdatePhaseStepperPage(
            phase: phase,
            project: project,
            onPhaseUpdated: refreshProject,
          ),
          onStepperNotificationSeeMorePressed:
              widget._onStepperNotificationSeeMorePressed,
        ),
      ),
    );
  }

  SyriusStatusBadge _buildStatusBadge(
    BuildContext context,
    AcceleratorProjectStatus status,
  ) {
    return switch (status) {
      AcceleratorProjectStatus.paid => SyriusStatusBadge(
        label: context.l10n.paid,
        tone: SyriusBadgeTone.success,
        icon: Icons.check,
      ),
      AcceleratorProjectStatus.active => SyriusStatusBadge(
        label: context.l10n.accepted,
        tone: SyriusBadgeTone.success,
        icon: Icons.check,
      ),
      AcceleratorProjectStatus.voting => SyriusStatusBadge(
        label: context.l10n.votingLabel,
        tone: SyriusBadgeTone.info,
        icon: Icons.schedule,
      ),
      AcceleratorProjectStatus.completed => SyriusStatusBadge(
        label: context.l10n.completed,
        tone: SyriusBadgeTone.info,
      ),
      AcceleratorProjectStatus.closed => SyriusStatusBadge(
        label: context.l10n.rejected,
        tone: SyriusBadgeTone.error,
      ),
    };
  }
}

class _ProjectVotingSidebar extends StatelessWidget {
  const _ProjectVotingSidebar({
    required this.target,
    required this.phaseNumber,
    required this.pillarInfo,
    required this.totalPillars,
    required this.onVoted,
    this.voteBreakdownBloc,
    super.key,
  });

  static const int _kVotingPeriodSeconds = 14 * 24 * 3600;

  final AcceleratorProject target;
  final int? phaseNumber;
  final PillarInfo? pillarInfo;
  final int totalPillars;
  final VoidCallback onVoted;
  final ProjectVoteBreakdownBloc? voteBreakdownBloc;

  static String? _votingCountdownText(
    BuildContext context,
    AcceleratorProject target,
  ) {
    if (target.status != AcceleratorProjectStatus.voting) {
      return null;
    }
    final int nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final int closesAt = target.creationTimestamp + _kVotingPeriodSeconds;
    final int remaining = closesAt - nowSec;
    if (remaining <= 0) {
      return null;
    }
    final int days = remaining ~/ 86400;
    final int hours = (remaining % 86400) ~/ 3600;
    if (days > 0) {
      return context.l10n.votingClosesInDaysHours(days, hours);
    }
    final int mins = ((remaining % 3600) ~/ 60).clamp(1, 59);
    return context.l10n.votingClosesInHoursMinutes(hours, mins);
  }

  @override
  Widget build(BuildContext context) {
    final ProjectVoteBreakdownBloc? providedBreakdownBloc = voteBreakdownBloc;
    final Widget sidebarView = _ProjectVotingSidebarView(
      target: target,
      phaseNumber: phaseNumber,
      pillarInfo: pillarInfo,
      totalPillars: totalPillars,
      onVoted: onVoted,
    );
    if (providedBreakdownBloc != null) {
      return BlocProvider<ProjectVoteBreakdownBloc>.value(
        value: providedBreakdownBloc,
        child: sidebarView,
      );
    }

    final Zenon? znn = zenon;
    if (znn == null) {
      return _buildTallyCard(
        context,
        context.syriusTheme,
        target.voteBreakdown,
      );
    }

    return BlocProvider<ProjectVoteBreakdownBloc>(
      create: (_) => ProjectVoteBreakdownBloc(zenon: znn)
        ..add(
          ProjectVoteBreakdownRequested(
            pillarName: pillarInfo?.name,
            projectId: target.id,
          ),
        ),
      child: sidebarView,
    );
  }

  Widget _buildTallyCard(
    BuildContext context,
    SyriusThemeTokens tokens,
    VoteBreakdown votes,
  ) {
    final AcceleratorVoteSummary summary = computeAcceleratorVoteSummary(
      yes: votes.yes,
      no: votes.no,
      total: votes.total,
      totalPillars: totalPillars,
    );
    final int abstain = (summary.totalVotes - summary.decisiveVotes).clamp(
      0,
      1 << 20,
    );
    final double progress = summary.quorumNeeded > 0
        ? (summary.totalVotes / summary.quorumNeeded).clamp(0.0, 1.0)
        : 0.0;
    final String? countdown = _votingCountdownText(context, target);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: tokens.surfaceElevated,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: tokens.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _tallyRow(
                tokens,
                context.l10n.yes.capitalize(),
                '${summary.yesVotes}',
              ),
              const SizedBox(height: 8),
              _tallyRow(
                tokens,
                context.l10n.no.capitalize(),
                '${summary.noVotes}',
              ),
              const SizedBox(height: 8),
              _tallyRow(tokens, context.l10n.abstain, '$abstain'),
              const SizedBox(height: 12),
              const SyriusDivider(),
              const SizedBox(height: 12),
              _tallyRow(
                tokens,
                context.l10n.quorum,
                summary.quorumNeeded > 0
                    ? '${summary.totalVotes} of ${summary.quorumNeeded}'
                    : '${summary.totalVotes}',
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 5,
                  backgroundColor: tokens.border,
                  valueColor: AlwaysStoppedAnimation<Color>(tokens.znnBrand),
                ),
              ),
              if (summary.quorumNeeded > 0) ...<Widget>[
                const SizedBox(height: 10),
                Text(
                  context.l10n.needsQuorumAndMoreYes(summary.quorumNeeded),
                  style: TextStyle(fontSize: 11.5, color: tokens.textMuted),
                ),
              ],
            ],
          ),
        ),
        if (countdown != null) ...<Widget>[
          const SizedBox(height: 10),
          Text(
            countdown,
            style: TextStyle(fontSize: 12, color: tokens.textMuted),
          ),
        ],
      ],
    );
  }

  Widget _tallyRow(SyriusThemeTokens tokens, String label, String value) {
    return Row(
      children: <Widget>[
        Text(
          label,
          style: TextStyle(fontSize: 12.5, color: tokens.textSecondary),
        ),
        const Spacer(),
        Text(
          value,
          style: tokens.monoStyle(
            fontWeight: FontWeight.w500,
            color: tokens.textPrimary,
          ),
        ),
      ],
    );
  }
}

class _ProjectVotingSidebarView extends StatelessWidget {
  const _ProjectVotingSidebarView({
    required this.target,
    required this.phaseNumber,
    required this.pillarInfo,
    required this.totalPillars,
    required this.onVoted,
  });

  final AcceleratorProject target;
  final int? phaseNumber;
  final PillarInfo? pillarInfo;
  final int totalPillars;
  final VoidCallback onVoted;

  void _castVote(BuildContext context, AcceleratorProjectVote vote) {
    final String? address = kSelectedAddress;
    if (address == null) {
      return;
    }
    context.read<VoteProjectBloc>().add(
      VoteProjectRequested(
        address: Address.parse(address),
        id: target.id,
        vote: vote,
      ),
    );
  }

  AcceleratorProjectVote? _extractExistingVote(
    ProjectVoteBreakdownState state,
  ) {
    if (state is! ProjectVoteBreakdownPopulated) {
      return null;
    }
    final List<PillarVote?>? votes = state.pillarVotes;
    if (votes == null) {
      return null;
    }
    for (final PillarVote? pv in votes) {
      if (pv != null && pv.id == target.id) {
        if (pv.vote >= 0 && pv.vote < AcceleratorProjectVote.values.length) {
          return AcceleratorProjectVote.values[pv.vote];
        }
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool isPhaseTarget = target is Phase;
    final bool canVote =
        pillarInfo != null &&
        (target.status == AcceleratorProjectStatus.voting ||
            (isPhaseTarget &&
                target.status == AcceleratorProjectStatus.active));
    final String? countdown = _ProjectVotingSidebar._votingCountdownText(
      context,
      target,
    );

    return BlocBuilder<VoteProjectBloc, VoteProjectState>(
      builder: (BuildContext context, VoteProjectState voteState) {
        return BlocBuilder<ProjectVoteBreakdownBloc, ProjectVoteBreakdownState>(
          builder: (BuildContext context, ProjectVoteBreakdownState state) {
            final VoteBreakdown votes = switch (state) {
              ProjectVoteBreakdownPopulated(
                :final VoteBreakdown voteBreakdown,
              ) =>
                voteBreakdown,
              _ => target.voteBreakdown,
            };
            final AcceleratorProjectVote? existingVote = _extractExistingVote(
              state,
            );
            final AcceleratorVoteSummary summary =
                computeAcceleratorVoteSummary(
                  yes: votes.yes,
                  no: votes.no,
                  total: votes.total,
                  totalPillars: totalPillars,
                );
            final int abstain = (summary.totalVotes - summary.decisiveVotes)
                .clamp(0, 1 << 20);
            final double progress = summary.quorumNeeded > 0
                ? (summary.totalVotes / summary.quorumNeeded).clamp(0.0, 1.0)
                : 0.0;
            final bool votingBusy = voteState is VoteProjectLoading;

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (isPhaseTarget &&
                    (target.description.isNotEmpty ||
                        target.url.isNotEmpty)) ...<Widget>[
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: tokens.surfaceElevated,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: tokens.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          context.l10n.phaseDetails.toUpperCase(),
                          style: tokens.microLabelStyle(),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          target.name,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: tokens.textPrimary,
                          ),
                        ),
                        if (target.description.isNotEmpty) ...<Widget>[
                          const SizedBox(height: 6),
                          Text(
                            target.description,
                            style: TextStyle(
                              fontSize: 12.5,
                              height: 1.45,
                              color: tokens.textSecondary,
                            ),
                          ),
                        ],
                        if (target.url.isNotEmpty) ...<Widget>[
                          const SizedBox(height: 8),
                          InkWell(
                            key: const Key('selected_phase_url_link'),
                            onTap: () => unawaited(
                              NavigationUtils.openUrl(target.url),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Icon(
                                  Icons.open_in_new_rounded,
                                  size: 13,
                                  color: tokens.znnInk,
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    target.url,
                                    overflow: TextOverflow.ellipsis,
                                    style: tokens
                                        .monoStyle(
                                          fontSize: 11.5,
                                          color: tokens.znnInk,
                                        )
                                        .copyWith(
                                          decoration: TextDecoration.underline,
                                          decorationColor: tokens.znnInk,
                                        ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                if (canVote) ...<Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          phaseNumber != null && target is Phase
                              ? '${context.l10n.voteAsPillar(pillarInfo!.name)}'
                                        ', PHASE $phaseNumber'
                                    .toUpperCase()
                              : context.l10n
                                    .voteAsPillar(pillarInfo!.name)
                                    .toUpperCase(),
                          style: tokens.microLabelStyle(),
                        ),
                      ),
                      if (existingVote != null)
                        SyriusStatusBadge(
                          label: switch (existingVote) {
                            AcceleratorProjectVote.yes =>
                              context.l10n.yes.capitalize(),
                            AcceleratorProjectVote.no =>
                              context.l10n.no.capitalize(),
                            AcceleratorProjectVote.abstain =>
                              context.l10n.abstain,
                          },
                          tone: switch (existingVote) {
                            AcceleratorProjectVote.yes =>
                              SyriusBadgeTone.success,
                            AcceleratorProjectVote.no => SyriusBadgeTone.error,
                            AcceleratorProjectVote.abstain =>
                              SyriusBadgeTone.neutral,
                          },
                          icon: Icons.check,
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: SyriusGradientButton(
                          key: const Key('accelerator_vote_yes_button'),
                          label: context.l10n.yes.capitalize(),
                          height: 36,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          isLoading: votingBusy,
                          onPressed: votingBusy
                              ? null
                              : () => _castVote(
                                  context,
                                  AcceleratorProjectVote.yes,
                                ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: SyriusPillButton(
                          key: const Key('accelerator_vote_no_button'),
                          label: context.l10n.no.capitalize(),
                          height: 36,
                          highlighted:
                              existingVote == AcceleratorProjectVote.no,
                          onPressed: votingBusy
                              ? null
                              : () => _castVote(
                                  context,
                                  AcceleratorProjectVote.no,
                                ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      SyriusGhostButton(
                        key: const Key('accelerator_vote_abstain_button'),
                        label: context.l10n.abstain,
                        color: existingVote == AcceleratorProjectVote.abstain
                            ? tokens.textPrimary
                            : null,
                        onPressed: votingBusy
                            ? null
                            : () => _castVote(
                                context,
                                AcceleratorProjectVote.abstain,
                              ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                ],
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: tokens.surfaceElevated,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: tokens.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      _row(
                        tokens,
                        context.l10n.yes.capitalize(),
                        '${summary.yesVotes}',
                      ),
                      const SizedBox(height: 8),
                      _row(
                        tokens,
                        context.l10n.no.capitalize(),
                        '${summary.noVotes}',
                      ),
                      const SizedBox(height: 8),
                      _row(tokens, context.l10n.abstain, '$abstain'),
                      const SizedBox(height: 12),
                      const SyriusDivider(),
                      const SizedBox(height: 12),
                      _row(
                        tokens,
                        context.l10n.quorum,
                        summary.quorumNeeded > 0
                            ? '${summary.totalVotes} of ${summary.quorumNeeded}'
                            : '${summary.totalVotes}',
                      ),
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 5,
                          backgroundColor: tokens.border,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            tokens.znnBrand,
                          ),
                        ),
                      ),
                      if (summary.quorumNeeded > 0) ...<Widget>[
                        const SizedBox(height: 10),
                        Text(
                          context.l10n.needsQuorumAndMoreYes(
                            summary.quorumNeeded,
                          ),
                          style: TextStyle(
                            fontSize: 11.5,
                            color: tokens.textMuted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (countdown != null) ...<Widget>[
                  const SizedBox(height: 12),
                  Text(
                    countdown,
                    style: TextStyle(fontSize: 12, color: tokens.textMuted),
                  ),
                ],
              ],
            );
          },
        );
      },
    );
  }

  Widget _row(SyriusThemeTokens tokens, String label, String value) {
    return Row(
      children: <Widget>[
        Text(
          label,
          style: TextStyle(fontSize: 12.5, color: tokens.textSecondary),
        ),
        const Spacer(),
        Text(
          value,
          style: tokens.monoStyle(
            fontWeight: FontWeight.w500,
            color: tokens.textPrimary,
          ),
        ),
      ],
    );
  }
}
