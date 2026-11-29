import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// A bloc that fetchers the list of pillars.
class PillarsBloc extends InfiniteListBloc<PillarInfo> {
  /// {@macro default_constructor}
  PillarsBloc({required super.zenon, super.pageSize = kPageSize})
    : super(
        fromJsonT: (Object? map) => PillarInfo.fromJson(
          map! as Map<String, dynamic>,
        ),
        toJsonT: (PillarInfo pillarInfo) => pillarInfo.toJson(),
      );

  int? _totalCount;

  /// The authoritative total Pillar count across all pages from the last fetch.
  int? get totalCount => _totalCount;

  @override
  Future<List<PillarInfo>> paginationFetch({
    required int pageIndex,
    required int pageSize,
    Address? address,
  }) async {
    final PillarInfoList pillarInfoList = await zenon.embedded.pillar.getAll(
      pageIndex: pageIndex,
      pageSize: pageSize,
    );
    final List<PillarInfo> items = List<PillarInfo>.of(pillarInfoList.list);
    int? count;
    try {
      count = pillarInfoList.count;
    } on Object {
      count = null;
    }
    registerPageCommit(items, () {
      _totalCount = count;
    });

    return items;
  }
}
