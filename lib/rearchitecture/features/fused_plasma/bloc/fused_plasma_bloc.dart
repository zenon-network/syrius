import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/fused_plasma/model/fusion_entry_wrapper.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/fused_plasma/utils/fusion_expiration_utils.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// A bloc that fetches Plasma fusion entries for a wallet address.
class FusedPlasmaBloc extends InfiniteListBloc<FusionEntryWrapper> {
  /// Creates a new [FusedPlasmaBloc].
  FusedPlasmaBloc({required super.zenon, super.pageSize = kPageSize})
    : super(
        fromJsonT: (Object? map) =>
            FusionEntryWrapper.fromJson(map! as Map<String, dynamic>),
        toJsonT: (FusionEntryWrapper fusionEntryWrapper) =>
            fusionEntryWrapper.toJson(),
      );

  int? _lastMomentumHeight;
  BigInt? _totalFusedQsr;
  int? _totalEntryCount;

  /// The latest known momentum height, used for cancellation countdowns.
  int? get lastMomentumHeight => _lastMomentumHeight;

  /// The authoritative total fused QSR across all pages from the last fetch.
  BigInt? get totalFusedQsr => _totalFusedQsr;

  /// The authoritative total count of fusion entries across all pages.
  int? get totalEntryCount => _totalEntryCount;

  @override
  Future<List<FusionEntryWrapper>> paginationFetch({
    required Address? address,
    required int pageIndex,
    required int pageSize,
  }) async {
    final List<Object> results = await Future.wait<Object>(<Future<Object>>[
      zenon.embedded.plasma.getEntriesByAddress(
        address!,
        pageIndex: pageIndex,
        pageSize: pageSize,
      ),
      zenon.ledger.getFrontierMomentum(),
    ]);
    final FusionEntryList fusionEntryList = results[0] as FusionEntryList;
    final Momentum lastMomentum = results[1] as Momentum;
    final List<FusionEntryWrapper> items = fusionEntryList.list
        .map(
          (FusionEntry fusionEntry) => FusionEntryWrapper(
            fusionEntry: fusionEntry,
            isRevocable: isFusionRevocable(
              lastMomentumHeight: lastMomentum.height,
              expirationHeight: fusionEntry.expirationHeight,
            ),
          ),
        )
        .toList();
    registerPageCommit(items, () {
      _lastMomentumHeight = lastMomentum.height;
      _totalFusedQsr = fusionEntryList.qsrAmount;
      _totalEntryCount = fusionEntryList.count;
    });

    return items;
  }
}
