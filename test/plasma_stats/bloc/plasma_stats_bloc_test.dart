import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/main_app_container.dart'
    show Tabs;
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

import '../../helpers/hydrated_bloc.dart';

class _MockZenon extends Mock implements Zenon {}

class _MockEmbeddedApi extends Mock implements EmbeddedApi {}

class _MockPlasmaApi extends Mock implements PlasmaApi {}

void main() {
  initHydratedStorage();

  setUpAll(() {
    registerFallbackValue(emptyAddress);
  });

  group('PlasmaStatsBloc', () {
    test('fetches full first page across all wallet addresses using injected '
        'zenon client even on Dashboard tab', () async {
      final List<String?> previousAddresses = List<String?>.from(
        kDefaultAddressList,
      );
      final String? previousSelected = kSelectedAddress;
      final Tabs? previousPage = kCurrentPage;
      addTearDown(() {
        kDefaultAddressList = previousAddresses;
        kSelectedAddress = previousSelected;
        kCurrentPage = previousPage;
      });

      final Address addr1 = Address.fromPublicKey(List<int>.filled(32, 1));
      final Address addr2 = Address.fromPublicKey(List<int>.filled(32, 2));
      final Address addr3 = Address.fromPublicKey(List<int>.filled(32, 3));
      kDefaultAddressList = <String?>[
        addr1.toString(),
        addr2.toString(),
        addr3.toString(),
      ];
      kSelectedAddress = addr1.toString();
      kCurrentPage = Tabs.dashboard;

      final _MockZenon mockZenon = _MockZenon();
      final _MockEmbeddedApi mockEmbedded = _MockEmbeddedApi();
      final _MockPlasmaApi mockPlasma = _MockPlasmaApi();
      when(() => mockZenon.embedded).thenReturn(mockEmbedded);
      when(() => mockEmbedded.plasma).thenReturn(mockPlasma);
      when(() => mockPlasma.get(any())).thenAnswer(
        (_) async => PlasmaInfo.fromJson(<String, dynamic>{
          'currentPlasma': 21000,
          'maxPlasma': 21000,
          'qsrAmount': '1000000000',
        }),
      );

      final PlasmaStatsBloc bloc = PlasmaStatsBloc(zenon: mockZenon);
      addTearDown(bloc.close);

      final List<PlasmaInfoWrapper> results = await bloc.paginationFetch(
        address: addr1,
        pageIndex: 0,
        pageSize: 10,
      );

      expect(results.map((PlasmaInfoWrapper w) => w.address).toList(), <String>[
        addr1.toString(),
        addr2.toString(),
        addr3.toString(),
      ]);
      verify(() => mockPlasma.get(addr1)).called(1);
      verify(() => mockPlasma.get(addr2)).called(1);
      verify(() => mockPlasma.get(addr3)).called(1);
    });
  });
}
