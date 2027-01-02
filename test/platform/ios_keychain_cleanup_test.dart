import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as path;
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';

class _MockSecureStorage extends Mock implements FlutterSecureStorage {}

void main() {
  late Directory walletDirectory;
  late _MockSecureStorage storage;

  setUp(() {
    walletDirectory = Directory.systemTemp.createTempSync('syrius_keychain_');
    storage = _MockSecureStorage();
    when(storage.deleteAll).thenAnswer((_) async {});
  });

  tearDown(() {
    if (walletDirectory.existsSync()) {
      walletDirectory.deleteSync(recursive: true);
    }
  });

  Future<bool> clear([
    PlatformCapabilities capabilities = const RuntimePlatformCapabilities.ios(),
  ]) => clearLeftoverIosKeychainItems(
    capabilities: capabilities,
    walletDirectory: walletDirectory,
    storage: storage,
  );

  test('deletes leftover items on iOS when there is no wallet', () async {
    expect(await clear(), isTrue);
    verify(storage.deleteAll).called(1);
  });

  test('keeps the items when a wallet file exists', () async {
    File(path.join(walletDirectory.path, 'wallet')).writeAsStringSync('{}');

    expect(await clear(), isFalse);
    verifyNever(storage.deleteAll);
  });

  test('keeps the items when the wallet directory cannot be read', () async {
    walletDirectory.deleteSync();

    expect(await clear(), isFalse);
    verifyNever(storage.deleteAll);
  });

  test('does nothing on Android and desktop', () async {
    expect(await clear(const RuntimePlatformCapabilities.android()), isFalse);
    expect(await clear(const RuntimePlatformCapabilities.linux()), isFalse);
    verifyNever(storage.deleteAll);
  });

  test('startup continues when the Keychain reports an error', () async {
    when(storage.deleteAll).thenThrow(Exception('errSecInteractionNotAllowed'));

    expect(await clear(), isFalse);
  });
}
