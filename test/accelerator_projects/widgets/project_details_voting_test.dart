import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/accelerator_project_details/accelerator_project_details.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/accelerator_projects/accelerator_projects.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/notifications/notifications.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/new_app_themes.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class _MockRefreshProjectBloc
    extends MockBloc<RefreshProjectEvent, RefreshProjectState>
    implements RefreshProjectBloc {}

class _MockVoteBreakdownBloc
    extends MockBloc<ProjectVoteBreakdownEvent, ProjectVoteBreakdownState>
    implements ProjectVoteBreakdownBloc {}

class _MockVoteProjectBloc extends MockBloc<VoteProjectEvent, VoteProjectState>
    implements VoteProjectBloc {}

class _MockSharedPrefsService extends Mock implements SharedPrefsService {}

class _MockNotificationsBloc
    extends MockBloc<NotificationsEvent, NotificationsState>
    implements NotificationsBloc {}

Address _address(int seed) => Address.fromPublicKey(List<int>.filled(32, seed));

Hash _hash(int seed) => Hash.digest(List<int>.filled(32, seed));

PillarInfo _pillar(String name, Address owner, Address producer) =>
    PillarInfo.fromJson(<String, dynamic>{
      'name': name,
      'rank': 1,
      'type': PillarInfo.regularPillarType,
      'ownerAddress': owner.toString(),
      'producerAddress': producer.toString(),
      'withdrawAddress': owner.toString(),
      'giveMomentumRewardPercentage': 0,
      'giveDelegateRewardPercentage': 100,
      'isRevocable': false,
      'revokeCooldown': 0,
      'revokeTimestamp': 0,
      'currentStats': const <String, dynamic>{
        'producedMomentums': 0,
        'expectedMomentums': 0,
      },
      'weight': '0',
    });

Project _votingProject(Hash id, Address owner) => Project(
  id: id,
  name: 'Accelerator Upgrade',
  owner: owner,
  description: 'Enable producer voting',
  url: 'https://zenon.network',
  znnFundsNeeded: BigInt.from(100 * oneZnn),
  qsrFundsNeeded: BigInt.from(1000 * oneQsr),
  creationTimestamp: DateTime.now().millisecondsSinceEpoch ~/ 1000,
  lastUpdateTimestamp: DateTime.now().millisecondsSinceEpoch ~/ 1000,
  status: AcceleratorProjectStatus.voting.index,
  phaseIds: <Hash>[],
  voteBreakdown: VoteBreakdown.fromJson(<String, dynamic>{
    'id': id.toString(),
    'yes': 0,
    'no': 0,
    'total': 1,
  }),
  phases: <Phase>[],
);

void main() {
  final Address owner = _address(1);
  final Address producer = _address(2);
  final Hash projectId = _hash(5);

  setUpAll(() {
    registerFallbackValue(
      VoteProjectRequested(
        address: emptyAddress,
        id: projectId,
        vote: AcceleratorProjectVote.yes,
      ),
    );
    registerFallbackValue(ProjectVoteBreakdownRequested(projectId: projectId));
    registerFallbackValue(RefreshProjectRequested(projectId: projectId));
  });

  group('ProjectDetailsScreen voting & quorum sidebar', () {
    late _MockRefreshProjectBloc refreshProjectBloc;
    late _MockVoteBreakdownBloc breakdownBloc;
    late _MockVoteProjectBloc voteBloc;
    late _MockSharedPrefsService mockSharedPrefs;
    late _MockNotificationsBloc mockNotificationsBloc;
    late SharedPrefsService? previousSharedPrefs;
    late String? previousSelectedAddress;

    setUp(() async {
      previousSharedPrefs = sharedPrefsService;
      previousSelectedAddress = kSelectedAddress;

      mockSharedPrefs = _MockSharedPrefsService();
      when(
        () => mockSharedPrefs.get(
          any(),
          defaultValue: any(named: 'defaultValue'),
        ),
      ).thenReturn(false);
      sharedPrefsService = mockSharedPrefs;
      kSelectedAddress = producer.toString();

      mockNotificationsBloc = _MockNotificationsBloc();
      when(
        () => mockNotificationsBloc.state,
      ).thenReturn(const NotificationsState());
      if (sl.isRegistered<NotificationsBloc>()) {
        await sl.unregister<NotificationsBloc>();
      }
      sl.registerSingleton<NotificationsBloc>(mockNotificationsBloc);

      refreshProjectBloc = _MockRefreshProjectBloc();
      breakdownBloc = _MockVoteBreakdownBloc();
      voteBloc = _MockVoteProjectBloc();
      when(() => voteBloc.state).thenReturn(const VoteProjectInitial());
    });

    tearDown(() async {
      sharedPrefsService = previousSharedPrefs;
      kSelectedAddress = previousSelectedAddress;
      if (sl.isRegistered<NotificationsBloc>()) {
        await sl.unregister<NotificationsBloc>();
      }
      await refreshProjectBloc.close();
      await breakdownBloc.close();
      await voteBloc.close();
      await mockNotificationsBloc.close();
    });

    Future<void> pumpDetails(
      WidgetTester tester, {
      required PillarInfo? pillarInfo,
      int? activePillarCount = 10,
    }) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final Project project = _votingProject(projectId, owner);
      when(
        () => refreshProjectBloc.state,
      ).thenReturn(RefreshProjectPopulated(project: project));

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: ProjectDetailsScreen(
            project: project,
            pillarInfo: pillarInfo,
            activePillarCount: activePillarCount,
            onStepperNotificationSeeMorePressed: () {},
            refreshProjectBloc: refreshProjectBloc,
            voteProjectBloc: voteBloc,
            voteBreakdownBloc: breakdownBloc,
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('shows voting controls for producer pillar and dispatches '
        'VoteProjectRequested with pinned address', (
      WidgetTester tester,
    ) async {
      final PillarInfo pillar = _pillar('alpha', owner, producer);
      when(() => breakdownBloc.state).thenReturn(
        ProjectVoteBreakdownPopulated(
          voteBreakdown: VoteBreakdown.fromJson(<String, dynamic>{
            'id': projectId.toString(),
            'yes': 2,
            'no': 1,
            'total': 3,
          }),
          pillarVotes: const <PillarVote?>[null],
        ),
      );

      await pumpDetails(tester, pillarInfo: pillar);

      expect(
        find.byKey(const Key('accelerator_vote_yes_button')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('accelerator_vote_no_button')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('accelerator_vote_abstain_button')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('accelerator_vote_yes_button')));
      await tester.pump();

      verify(
        () => voteBloc.add(
          VoteProjectRequested(
            address: producer,
            id: projectId,
            vote: AcceleratorProjectVote.yes,
          ),
        ),
      ).called(1);
    });

    testWidgets(
      'hides voting controls for non-pillar account (pillarInfo == null)',
      (WidgetTester tester) async {
        when(() => breakdownBloc.state).thenReturn(
          ProjectVoteBreakdownPopulated(
            voteBreakdown: VoteBreakdown.fromJson(<String, dynamic>{
              'id': projectId.toString(),
              'yes': 2,
              'no': 1,
              'total': 3,
            }),
            pillarVotes: null,
          ),
        );

        await pumpDetails(tester, pillarInfo: null);

        expect(
          find.byKey(const Key('accelerator_vote_yes_button')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('accelerator_vote_no_button')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('accelerator_vote_abstain_button')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'renders safely when quorum exceeds activePillarCount and only abstain '
      'votes exist',
      (WidgetTester tester) async {
        when(() => breakdownBloc.state).thenReturn(
          ProjectVoteBreakdownPopulated(
            voteBreakdown: VoteBreakdown.fromJson(<String, dynamic>{
              'id': projectId.toString(),
              'yes': 0,
              'no': 0,
              'total': 15,
            }),
            pillarVotes: null,
          ),
        );

        await pumpDetails(tester, pillarInfo: null);

        expect(find.text('Abstain'), findsOneWidget);
        expect(find.text('15'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'requires 34 votes (strictly > 33%) for quorum when 100 Pillars are '
      'active',
      (WidgetTester tester) async {
        final StreamController<ProjectVoteBreakdownState> states =
            StreamController<ProjectVoteBreakdownState>.broadcast();
        addTearDown(states.close);

        whenListen<ProjectVoteBreakdownState>(
          breakdownBloc,
          states.stream,
          initialState: ProjectVoteBreakdownPopulated(
            voteBreakdown: VoteBreakdown.fromJson(<String, dynamic>{
              'id': projectId.toString(),
              'yes': 33,
              'no': 0,
              'total': 33,
            }),
            pillarVotes: null,
          ),
        );

        await pumpDetails(tester, pillarInfo: null, activePillarCount: 100);

        expect(find.text('33 of 34'), findsOneWidget);
        expect(
          find.textContaining('Needs 34 votes and more yes than no'),
          findsOneWidget,
        );

        states.add(
          ProjectVoteBreakdownPopulated(
            voteBreakdown: VoteBreakdown.fromJson(<String, dynamic>{
              'id': projectId.toString(),
              'yes': 34,
              'no': 0,
              'total': 34,
            }),
            pillarVotes: null,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('34 of 34'), findsOneWidget);
      },
    );

    testWidgets(
      'waits for VoteProjectDone before refreshing RefreshProjectBloc',
      (WidgetTester tester) async {
        final PillarInfo pillar = _pillar('alpha', owner, producer);
        final StreamController<VoteProjectState> voteStates =
            StreamController<VoteProjectState>.broadcast();
        addTearDown(voteStates.close);

        when(() => breakdownBloc.state).thenReturn(
          ProjectVoteBreakdownPopulated(
            voteBreakdown: VoteBreakdown.fromJson(<String, dynamic>{
              'id': projectId.toString(),
              'yes': 2,
              'no': 1,
              'total': 3,
            }),
            pillarVotes: const <PillarVote?>[null],
          ),
        );
        whenListen<VoteProjectState>(
          voteBloc,
          voteStates.stream,
          initialState: const VoteProjectInitial(),
        );

        await pumpDetails(tester, pillarInfo: pillar);

        voteStates.add(const VoteProjectLoading());
        await tester.pump();
        verifyNever(() => refreshProjectBloc.add(any()));

        voteStates.add(
          VoteProjectDone(accountBlock: AccountBlockTemplate(blockType: 2)),
        );
        await tester.pump();

        verify(
          () => refreshProjectBloc.add(
            RefreshProjectRequested(projectId: projectId),
          ),
        ).called(1);
      },
    );

    testWidgets(
      're-requests RefreshProjectBloc when header refresh button is tapped',
      (WidgetTester tester) async {
        final PillarInfo pillar = _pillar('alpha', owner, producer);
        when(() => breakdownBloc.state).thenReturn(
          ProjectVoteBreakdownPopulated(
            voteBreakdown: VoteBreakdown.fromJson(<String, dynamic>{
              'id': projectId.toString(),
              'yes': 2,
              'no': 1,
              'total': 3,
            }),
            pillarVotes: const <PillarVote?>[null],
          ),
        );

        await pumpDetails(tester, pillarInfo: pillar);
        verifyNever(() => refreshProjectBloc.add(any()));

        await tester.tap(
          find.byKey(const Key('project_details_refresh_button')),
        );
        await tester.pump();

        verify(
          () => refreshProjectBloc.add(
            RefreshProjectRequested(projectId: projectId),
          ),
        ).called(1);
      },
    );
  });
}
