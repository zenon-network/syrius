import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notification_utils.dart';

class _InMemoryNotificationsRepository extends Fake
    implements NotificationsRepository {
  @override
  Future<void> addNotification(
    WalletNotification notification, {
    int maxEntries = 0,
  }) async {}
}

void main() {
  late NotificationsBloc bloc;

  setUp(() {
    bloc = NotificationsBloc(
      repository: _InMemoryNotificationsRepository(),
      isDesktopPlatformCheck: () => false,
    );
    sl.registerSingleton<NotificationsBloc>(bloc);
    addTearDown(() async {
      await sl.unregister<NotificationsBloc>();
      await bloc.close();
    });
  });

  test('dismissErrorNotification dismisses a matching error', () async {
    await bloc.addErrorNotification('wrong', 'Incorrect password');
    await NotificationUtils.dismissErrorNotification(<String>{
      'Incorrect password',
    });
    expect(bloc.state.activeNotification, isNull);
  });

  test('dismissErrorNotification keeps a newer banner that is still '
      'queued', () async {
    await bloc.addErrorNotification('wrong', 'Incorrect password');
    unawaited(bloc.addErrorNotification('offline', 'Node error'));
    await NotificationUtils.dismissErrorNotification(<String>{
      'Incorrect password',
    });
    expect(bloc.state.activeNotification?.title, 'Node error');
  });
}
