import 'package:zenon_syrius_wallet_flutter/services/wakelock_coordinator.dart';

/// Creates a [WakelockCoordinator] that never reaches the wakelock plugin and
/// records its `enable` and `disable` calls in [calls].
WakelockCoordinator fakeWakelock([List<String>? calls]) => WakelockCoordinator(
  enable: () async => calls?.add('enable'),
  disable: () async => calls?.add('disable'),
);
