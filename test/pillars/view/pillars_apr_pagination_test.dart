import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart' as app;
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

import '../../helpers/hydrated_bloc.dart';

class _MockZenon extends Mock implements Zenon {}

class _MockEmbeddedApi extends Mock implements EmbeddedApi {}

class _MockLedgerApi extends Mock implements LedgerApi {}

class _MockPillarApi extends Mock implements PillarApi {}

class _MockSentinelApi extends Mock implements SentinelApi {}

class _MockWsClient extends Mock implements WsClient {}

class _FakeAddress extends Fake implements Address {}

PillarInfo _buildPillar({
  required String name,
  required int rank,
  required BigInt weight,
  int producedMomentums = 100,
  int expectedMomentums = 100,
  int giveDelegateRewardPercentage = 100,
}) {
  return PillarInfo.fromJson(<String, dynamic>{
    'name': name,
    'rank': rank,
    'type': 1,
    'ownerAddress': emptyAddress.toString(),
    'producerAddress': emptyAddress.toString(),
    'withdrawAddress': emptyAddress.toString(),
    'isRevocable': false,
    'revokeCooldown': 0,
    'revokeTimestamp': 0,
    'currentStats': <String, dynamic>{
      'producedMomentums': producedMomentums,
      'expectedMomentums': expectedMomentums,
    },
    'weight': weight.toString(),
    'giveMomentumRewardPercentage': 0,
    'giveDelegateRewardPercentage': giveDelegateRewardPercentage,
  });
}

void main() {
  initHydratedStorage();

  setUpAll(() {
    registerFallbackValue(_FakeAddress());
  });

  testWidgets(
    'NodesWorkspaceView withholds APR estimate until all Pillar pages load',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final String selfAddress = emptyAddress.toString();
      final Zenon? prevZenon = app.zenon;
      final String? prevSelected = kSelectedAddress;
      final List<String?> prevAddresses = List<String?>.from(
        kDefaultAddressList,
      );
      addTearDown(() {
        app.zenon = prevZenon;
        kSelectedAddress = prevSelected;
        kDefaultAddressList
          ..clear()
          ..addAll(prevAddresses);
      });

      final _MockZenon mockZenon = _MockZenon();
      final _MockEmbeddedApi mockEmbedded = _MockEmbeddedApi();
      final _MockLedgerApi mockLedger = _MockLedgerApi();
      final _MockPillarApi mockPillarApi = _MockPillarApi();
      final _MockSentinelApi mockSentinelApi = _MockSentinelApi();
      final _MockWsClient mockWsClient = _MockWsClient();

      app.zenon = mockZenon;
      kSelectedAddress = selfAddress;
      kDefaultAddressList
        ..clear()
        ..add(selfAddress);

      when(() => mockZenon.embedded).thenReturn(mockEmbedded);
      when(() => mockZenon.ledger).thenReturn(mockLedger);
      when(() => mockZenon.wsClient).thenReturn(mockWsClient);
      when(
        () => mockWsClient.restartedStream,
      ).thenAnswer((_) => const Stream<bool>.empty());
      when(() => mockEmbedded.pillar).thenReturn(mockPillarApi);
      when(() => mockEmbedded.sentinel).thenReturn(mockSentinelApi);

      final BigInt weightPerPillar =
          BigInt.from(100000) * BigInt.from(100000000);
      final List<PillarInfo> page0 = List<PillarInfo>.generate(
        kPageSize,
        (int i) => _buildPillar(
          name: 'Pillar$i',
          rank: i + 1,
          weight: weightPerPillar,
        ),
      );
      final List<PillarInfo> page1 = <PillarInfo>[
        _buildPillar(
          name: 'PillarExtra1',
          rank: kPageSize + 1,
          weight: weightPerPillar,
        ),
        _buildPillar(
          name: 'PillarExtra2',
          rank: kPageSize + 2,
          weight: weightPerPillar,
        ),
      ];
      final List<PillarInfo> allPillars = <PillarInfo>[...page0, ...page1];
      final int totalCount = allPillars.length;

      final Completer<PillarInfoList> page1Completer =
          Completer<PillarInfoList>();
      when(
        () => mockPillarApi.getAll(
          pageIndex: any(named: 'pageIndex'),
          pageSize: any(named: 'pageSize'),
        ),
      ).thenAnswer((Invocation invocation) {
        final int pageIndex = invocation.namedArguments[#pageIndex]! as int;
        if (pageIndex == 0) {
          return Future<PillarInfoList>.value(
            PillarInfoList.fromJson(<String, dynamic>{
              'count': totalCount,
              'list': page0.map((PillarInfo p) => p.toJson()).toList(),
            }),
          );
        }
        return page1Completer.future;
      });
      when(
        () => mockPillarApi.getByOwner(any()),
      ).thenAnswer((_) async => <PillarInfo>[]);
      when(
        () => mockPillarApi.getDelegatedPillar(any()),
      ).thenAnswer((_) async => null);
      when(() => mockPillarApi.getUncollectedReward(any())).thenAnswer(
        (_) async => UncollectedReward.fromJson(<String, dynamic>{
          'address': selfAddress,
          'znnAmount': '0',
          'qsrAmount': '0',
        }),
      );
      when(
        () => mockSentinelApi.getAllActive(
          pageIndex: any(named: 'pageIndex'),
          pageSize: any(named: 'pageSize'),
        ),
      ).thenAnswer(
        (_) async => SentinelInfoList(count: 0, list: const <SentinelInfo>[]),
      );
      when(
        () => mockSentinelApi.getByOwner(any()),
      ).thenAnswer((_) async => null);
      when(() => mockSentinelApi.getUncollectedReward(any())).thenAnswer(
        (_) async => UncollectedReward.fromJson(<String, dynamic>{
          'address': selfAddress,
          'znnAmount': '0',
          'qsrAmount': '0',
        }),
      );
      when(() => mockLedger.getAccountInfoByAddress(any())).thenAnswer(
        (_) async => AccountInfo.fromJson(<String, dynamic>{
          'address': selfAddress,
          'accountHeight': 1,
          'balanceInfoMap': const <String, dynamic>{},
        }),
      );

      final MultipleBalanceBloc balanceBloc = MultipleBalanceBloc(
        zenon: mockZenon,
      );
      final PillarsByOwnerBloc pillarsByOwnerBloc = PillarsByOwnerBloc(
        zenon: mockZenon,
      )..add(FetchRequestData(address: emptyAddress));
      final DelegationStatsBloc delegationStatsBloc = DelegationStatsBloc(
        zenon: mockZenon,
      )..add(FetchRequestData(address: emptyAddress));
      final AppUiPreferencesNotifier uiPrefs = AppUiPreferencesNotifier();
      addTearDown(balanceBloc.close);
      addTearDown(pillarsByOwnerBloc.close);
      addTearDown(delegationStatsBloc.close);
      addTearDown(uiPrefs.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: <SingleChildWidget>[
            ChangeNotifierProvider<AppUiPreferencesNotifier>.value(
              value: uiPrefs,
            ),
            BlocProvider<MultipleBalanceBloc>.value(value: balanceBloc),
            BlocProvider<PillarsByOwnerBloc>.value(value: pillarsByOwnerBloc),
            BlocProvider<DelegationStatsBloc>.value(value: delegationStatsBloc),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: NodesWorkspaceView(
                initialTab: NodesSubTab.pillars,
                onStepperNotificationSeeMorePressed: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // While page 1 is still loading, partial APR must be withheld as '—'.
      final double partialApr = estimatePillarDelegationApr(
        pillar: page0.first,
        totalWeight: weightPerPillar * BigInt.from(page0.length),
        totalProducedMomentums: page0.length * 100,
      );
      final double fullApr = estimatePillarDelegationApr(
        pillar: page0.first,
        totalWeight: weightPerPillar * BigInt.from(allPillars.length),
        totalProducedMomentums: allPillars.length * 100,
      );
      expect(find.text('Pillar0'), findsOneWidget);
      expect(find.text('—'), findsWidgets);
      expect(find.text('${partialApr.toStringAsFixed(1)}%'), findsNothing);
      expect(find.text('${fullApr.toStringAsFixed(1)}%'), findsNothing);

      // Complete page 1: now all Pillars are loaded and exact APR renders.
      page1Completer.complete(
        PillarInfoList.fromJson(<String, dynamic>{
          'count': totalCount,
          'list': page1.map((PillarInfo p) => p.toJson()).toList(),
        }),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('${fullApr.toStringAsFixed(1)}%'), findsWidgets);
      expect(find.text('${partialApr.toStringAsFixed(1)}%'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
