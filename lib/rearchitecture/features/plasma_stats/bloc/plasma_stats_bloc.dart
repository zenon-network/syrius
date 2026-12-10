import 'dart:async';

import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/blocs/blocs.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/constants/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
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

  @override
  Future<List<PlasmaInfoWrapper>> paginationFetch({
    required Address? address,
    required int pageIndex,
    required int pageSize,
  }) {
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
