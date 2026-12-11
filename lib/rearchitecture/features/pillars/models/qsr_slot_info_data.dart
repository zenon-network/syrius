/// Shared interface for Pillar and Sentinel QSR slot cost and deposit figures.
abstract interface class QsrSlotInfoData {
  /// Required QSR amount to register the node slot.
  BigInt get cost;

  /// QSR amount already deposited for the address.
  BigInt get deposit;
}
