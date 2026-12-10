import 'dart:async';

import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/blocs/blocs.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/constants/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/main_app_container.dart'
    show Tabs;
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Bloc that loads Plasma stats for wallet addresses.
class PlasmaStatsBloc extends InfiniteListBloc<PlasmaInfoWrapper> {
  /// Creates a [PlasmaStatsBloc].
  PlasmaStatsBloc({required super.zenon, super.pageSize = kPageSize})
    : super(
        fromJsonT: (Object? map) =>
            PlasmaInfoWrapper.fromJson(map! as Map<String, dynamic>),
        toJsonT: (PlasmaInfoWrapper info) => info.toJson(),
      );

  bool _didInitialDashboardScope = false;

  @override
  Future<List<PlasmaInfoWrapper>> paginationFetch({
    required Address? address,
    required int pageIndex,
    required int pageSize,
  }) {
    // When a specific address is requested, only query that address.
    if (address != null) {
      if (pageIndex > 0) {
        return Future<List<PlasmaInfoWrapper>>.value(
          const <PlasmaInfoWrapper>[],
        );
      }
      return _getPlasmas(addresses: <String?>[address.toString()]);
    }

    // On initial Dashboard unlock, scope the first fetch to `kSelectedAddress`
    // (1 RPC instead of up to 10) since Dashboard only renders the selected
    // address's Plasma summary. Subsequent refreshes / Plasma-tab fetches use
    // full clamped pagination across `kDefaultAddressList`.
    final String? selectedAddress = kSelectedAddress;
    if (!_didInitialDashboardScope &&
        pageIndex == 0 &&
        kCurrentPage == Tabs.dashboard &&
        selectedAddress != null &&
        selectedAddress.isNotEmpty) {
      _didInitialDashboardScope = true;
      return _getPlasmas(addresses: <String?>[selectedAddress]);
    }
    _didInitialDashboardScope = true;

    final int length = kDefaultAddressList.length;
    final int rawStart = pageIndex * pageSize;
    final int start = rawStart < 0
        ? 0
        : (rawStart > length ? length : rawStart);
    final int rawEnd = start + pageSize;
    final int end = rawEnd < start
        ? start
        : (rawEnd > length ? length : rawEnd);

    final List<String?> targetedAddresses = kDefaultAddressList.sublist(
      start,
      end,
    );

    return _getPlasmas(addresses: targetedAddresses);
  }

  Future<List<PlasmaInfoWrapper>> _getPlasmas({
    required List<String?> addresses,
  }) async {
    final List<String> validAddresses = addresses
        .whereType<String>()
        .where((String a) => a.isNotEmpty)
        .toList(growable: false);
    if (validAddresses.isEmpty) {
      return const <PlasmaInfoWrapper>[];
    }
    return await Future.wait<PlasmaInfoWrapper>(
      validAddresses.map(_getPlasma).toList(growable: false),
    );
  }

  Future<PlasmaInfoWrapper> _getPlasma(String address) async {
    try {
      final PlasmaInfo plasmaInfo = await zenon.embedded.plasma.get(
        Address.parse(address),
      );
      return PlasmaInfoWrapper(address: address, plasmaInfo: plasmaInfo);
    } catch (e, stackTrace) {
      addError(e, stackTrace);
      rethrow;
    }
  }
}
