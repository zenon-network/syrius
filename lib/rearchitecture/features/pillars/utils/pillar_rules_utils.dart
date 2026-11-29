import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Minimum Pillar reward-sharing percentage (`0%`).
const int kMinPillarRewardPercentage = 0;

/// Maximum Pillar reward-sharing percentage (`100%`).
const int kMaxPillarRewardPercentage = 100;

/// Returns whether [znnBalance] meets [kMinDelegationAmount] (`1 ZNN`) to
/// delegate to a Pillar.
bool canDelegateWithZnnBalance(BigInt znnBalance) =>
    znnBalance >= kMinDelegationAmount;

/// Returns whether [percentage] is within the valid `[0, 100]` Pillar
/// reward-sharing range.
bool isValidPillarRewardPercentage(int percentage) =>
    percentage >= kMinPillarRewardPercentage &&
    percentage <= kMaxPillarRewardPercentage;

/// Computes the Pillar owner's retained reward percentage (`100 - delegate`)
/// for a valid [delegatePercentage], or `0` if out of bounds.
int computeOwnerRewardPercentage(int delegatePercentage) =>
    isValidPillarRewardPercentage(delegatePercentage)
    ? kMaxPillarRewardPercentage - delegatePercentage
    : 0;

/// Returns whether [reward] has positive uncollected ZNN Pillar rewards.
bool canCollectPillarRewards(UncollectedReward reward) =>
    reward.znnAmount > BigInt.zero;

/// Returns whether [reward] has positive uncollected ZNN or QSR Sentinel
/// rewards.
bool canCollectSentinelRewards(UncollectedReward reward) =>
    reward.znnAmount > BigInt.zero || reward.qsrAmount > BigInt.zero;

/// Returns whether any Pillar reward history entry contains positive ZNN.
bool hasPillarRewardHistory(List<RewardHistoryEntry> entries) =>
    entries.any((RewardHistoryEntry entry) => entry.znnAmount > BigInt.zero);

/// Returns whether any Sentinel reward history entry contains positive ZNN or
/// QSR.
bool hasSentinelRewardHistory(List<RewardHistoryEntry> entries) => entries.any(
  (RewardHistoryEntry entry) =>
      entry.znnAmount > BigInt.zero || entry.qsrAmount > BigInt.zero,
);

/// Returns whether [currentPlasma] meets [requiredPlasma] for spawning a node.
bool hasSufficientSpawnPlasma({
  required int currentPlasma,
  required int requiredPlasma,
}) => currentPlasma >= requiredPlasma;

/// Returns whether [znnBalance] meets [requiredZnn] collateral for spawning a
/// node.
bool hasSufficientSpawnZnn({
  required BigInt znnBalance,
  required BigInt requiredZnn,
}) => znnBalance >= requiredZnn;

/// Steady-state daily ZNN reward pool split equally between Pillar momentum
/// production (`1,080 ZNN/day`) and Pillar delegation weight (`1,080 ZNN/day`).
const double kDailyPillarDelegationPoolZnn = 1080;

/// Steady-state daily ZNN momentum reward pool distributed across producing
/// Pillars (`1,080 ZNN/day`).
const double kDailyPillarMomentumPoolZnn = 1080;

/// Estimates annualized delegation APR (%) for [pillar] relative to the
/// network [totalWeight] (in base ZNN units) and [totalProducedMomentums].
///
/// Follows Zenon's dual Pillar reward distribution: delegators earn their
/// share of the Pillar's delegation pool weighted by momentum uptime plus any
/// shared momentum rewards divided by the Pillar's delegated ZNN weight.
double estimatePillarDelegationApr({
  required PillarInfo pillar,
  required BigInt totalWeight,
  required int totalProducedMomentums,
}) {
  if (pillar.weight <= BigInt.zero || totalWeight <= BigInt.zero) {
    return 0;
  }
  final double weightZnn = pillar.weight.toDouble() / 1e8;
  final double totalWeightZnn = totalWeight.toDouble() / 1e8;
  if (weightZnn <= 0 || totalWeightZnn <= 0) {
    return 0;
  }

  final double uptime = pillar.expectedMomentums > 0
      ? (pillar.producedMomentums / pillar.expectedMomentums).clamp(0.0, 1.0)
      : 0.0;
  final double delegateShare =
      pillar.giveDelegateRewardPercentage.clamp(0, 100) / 100.0;
  final double momentumShare =
      pillar.giveMomentumRewardPercentage.clamp(0, 100) / 100.0;

  final double annualDelegationReward =
      kDailyPillarDelegationPoolZnn *
      365.0 *
      (weightZnn / totalWeightZnn) *
      uptime *
      delegateShare;
  final double annualMomentumReward = totalProducedMomentums > 0
      ? kDailyPillarMomentumPoolZnn *
            365.0 *
            (pillar.producedMomentums / totalProducedMomentums) *
            momentumShare
      : 0.0;

  return ((annualDelegationReward + annualMomentumReward) / weightZnn) * 100.0;
}
