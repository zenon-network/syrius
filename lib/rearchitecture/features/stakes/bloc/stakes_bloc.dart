import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// A bloc that fetches stake entries for a wallet address.
class StakesBloc extends InfiniteListBloc<StakeEntry> {
  /// Creates a new [StakesBloc].
  StakesBloc({required super.zenon, super.pageSize = kPageSize})
    : super(
        fromJsonT: (Object? map) => StakeEntry.fromJson(
          map! as Map<String, dynamic>,
        ),
        toJsonT: (StakeEntry stakeEntry) => stakeEntry.toJson(),
      );

  BigInt? _totalStakedAmount;

  /// The authoritative total staked ZNN across all pages from the last fetch.
  BigInt? get totalStakedAmount => _totalStakedAmount;

  @override
  Future<List<StakeEntry>> paginationFetch({
    required Address? address,
    required int pageIndex,
    required int pageSize,
  }) async {
    final StakeList stakeList = await zenon.embedded.stake.getEntriesByAddress(
      address!,
      pageIndex: pageIndex,
      pageSize: pageSize,
    );
    final List<StakeEntry> items = List<StakeEntry>.of(stakeList.list);
    registerPageCommit(items, () {
      _totalStakedAmount = stakeList.totalAmount;
    });

    return items;
  }
}
