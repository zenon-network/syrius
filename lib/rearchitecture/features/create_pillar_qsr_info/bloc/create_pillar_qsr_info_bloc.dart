import 'dart:async';

import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// A bloc that fetches QSR deposit and registration cost for pillar creation.
class CreatePillarQsrInfoBloc extends FetchBloc<CreatePillarQsrInfoData> {
  /// Creates a new [CreatePillarQsrInfoBloc].
  CreatePillarQsrInfoBloc({
    required super.zenon,
    this._requestTimeout = const Duration(seconds: 15),
  }) : super(
         fromJsonT: CreatePillarQsrInfoData.fromJson,
         toJsonT: (CreatePillarQsrInfoData data) => data.toJson(),
       );

  final Duration _requestTimeout;

  @override
  Future<CreatePillarQsrInfoData> getData({required Address address}) {
    bool timedOut = false;
    return _fetchData(address: address, isTimedOut: () => timedOut).timeout(
      _requestTimeout,
      onTimeout: () {
        timedOut = true;
        throw TimeoutException(
          'Timed out fetching pillar QSR info',
          _requestTimeout,
        );
      },
    );
  }

  Future<CreatePillarQsrInfoData> _fetchData({
    required Address address,
    required bool Function() isTimedOut,
  }) async {
    final BigInt deposit = await zenon.embedded.pillar.getDepositedQsr(address);
    if (isTimedOut()) {
      throw TimeoutException(
        'Timed out fetching pillar QSR info',
        _requestTimeout,
      );
    }
    final BigInt cost = await zenon.embedded.pillar.getQsrRegistrationCost();

    return CreatePillarQsrInfoData(deposit: deposit, cost: cost);
  }
}
