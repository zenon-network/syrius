import 'package:flutter_test/flutter_test.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/pillars/utils/pillar_rules_utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

PillarInfo _makePillar({
  required BigInt weight,
  required int producedMomentums,
  required int expectedMomentums,
  required int giveMomentumRewardPercentage,
  required int giveDelegateRewardPercentage,
}) {
  return PillarInfo.fromJson(<String, dynamic>{
    'name': 'TestPillar',
    'rank': 0,
    'type': 1,
    'ownerAddress': emptyAddress.toString(),
    'producerAddress': emptyAddress.toString(),
    'withdrawAddress': emptyAddress.toString(),
    'isRevocable': true,
    'revokeCooldown': 0,
    'revokeTimestamp': 0,
    'currentStats': <String, dynamic>{
      'producedMomentums': producedMomentums,
      'expectedMomentums': expectedMomentums,
    },
    'weight': weight.toString(),
    'giveMomentumRewardPercentage': giveMomentumRewardPercentage,
    'giveDelegateRewardPercentage': giveDelegateRewardPercentage,
  });
}

void main() {
  group('estimatePillarDelegationApr', () {
    final BigInt oneMillionZnn = BigInt.from(1000000) * BigInt.from(100000000);
    final BigInt tenThousandZnn = BigInt.from(10000) * BigInt.from(100000000);

    test('returns 0 when pillar weight or total weight is zero', () {
      final PillarInfo zeroWeight = _makePillar(
        weight: BigInt.zero,
        producedMomentums: 100,
        expectedMomentums: 100,
        giveMomentumRewardPercentage: 50,
        giveDelegateRewardPercentage: 100,
      );
      expect(
        estimatePillarDelegationApr(
          pillar: zeroWeight,
          totalWeight: oneMillionZnn,
          totalProducedMomentums: 1000,
        ),
        0,
      );
      final PillarInfo nonZero = _makePillar(
        weight: tenThousandZnn,
        producedMomentums: 100,
        expectedMomentums: 100,
        giveMomentumRewardPercentage: 50,
        giveDelegateRewardPercentage: 100,
      );
      expect(
        estimatePillarDelegationApr(
          pillar: nonZero,
          totalWeight: BigInt.zero,
          totalProducedMomentums: 1000,
        ),
        0,
      );
    });

    test('computes delegation share weighted by uptime', () {
      final PillarInfo fullUptime = _makePillar(
        weight: tenThousandZnn,
        producedMomentums: 100,
        expectedMomentums: 100,
        giveMomentumRewardPercentage: 0,
        giveDelegateRewardPercentage: 100,
      );
      final PillarInfo halfUptime = _makePillar(
        weight: tenThousandZnn,
        producedMomentums: 50,
        expectedMomentums: 100,
        giveMomentumRewardPercentage: 0,
        giveDelegateRewardPercentage: 100,
      );

      const double expectedFull =
          ((kDailyPillarDelegationPoolZnn * 365.0) / 1000000.0) * 100.0;
      expect(
        estimatePillarDelegationApr(
          pillar: fullUptime,
          totalWeight: oneMillionZnn,
          totalProducedMomentums: 1000,
        ),
        closeTo(expectedFull, 1e-6),
      );
      expect(
        estimatePillarDelegationApr(
          pillar: halfUptime,
          totalWeight: oneMillionZnn,
          totalProducedMomentums: 1000,
        ),
        closeTo(expectedFull / 2, 1e-6),
      );
    });

    test('adds momentum reward share when shared with delegators', () {
      final PillarInfo sharedMomentum = _makePillar(
        weight: tenThousandZnn,
        producedMomentums: 100,
        expectedMomentums: 100,
        giveMomentumRewardPercentage: 50,
        giveDelegateRewardPercentage: 0,
      );

      const double annualMomentum =
          kDailyPillarMomentumPoolZnn * 365.0 * (100 / 1000) * 0.5;
      const double expectedApr = (annualMomentum / 10000.0) * 100.0;
      expect(
        estimatePillarDelegationApr(
          pillar: sharedMomentum,
          totalWeight: oneMillionZnn,
          totalProducedMomentums: 1000,
        ),
        closeTo(expectedApr, 1e-6),
      );
    });

    test('returns 0 when both shares are 0%', () {
      final PillarInfo zeroShare = _makePillar(
        weight: tenThousandZnn,
        producedMomentums: 100,
        expectedMomentums: 100,
        giveMomentumRewardPercentage: 0,
        giveDelegateRewardPercentage: 0,
      );
      expect(
        estimatePillarDelegationApr(
          pillar: zeroShare,
          totalWeight: oneMillionZnn,
          totalProducedMomentums: 1000,
        ),
        0,
      );
    });
  });
}
