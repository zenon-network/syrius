import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:reown_core/crypto/crypto.dart';
import 'package:reown_core/reown_core.dart';
import 'package:reown_core/store/generic_store.dart';
import 'package:reown_core/store/i_store.dart';
import 'package:reown_core/store/shared_prefs_store.dart';
import 'package:zenon_syrius_wallet_flutter/services/encrypted_wallet_connect_store.dart';
import 'package:zenon_syrius_wallet_flutter/services/sticky_fallback_secure_store.dart';

/// In-memory stand-in for SharedPrefsStores: keys are stored with the core
/// storage prefix internally, public API takes unprefixed keys.
class _MemoryStore implements IStore<Map<String, dynamic>> {
  final Map<String, Map<String, dynamic>> _data =
      <String, Map<String, dynamic>>{};
  final List<String> deletedKeys = <String>[];
  bool Function(String key)? shouldFailOnSet;
  bool Function(String key)? shouldFailOnGet;
  bool Function(String key)? shouldFailOnDelete;
  Future<void> Function(String key)? onBeforeSet;

  @override
  Map<String, Map<String, dynamic>> get map => _data;

  @override
  List<String> get keys => _data.keys.toList();

  @override
  List<Map<String, dynamic>> get values => _data.values.toList();

  @override
  String get storagePrefix => ReownConstants.CORE_STORAGE_PREFIX;

  String _addPrefix(String key) => '$storagePrefix$key';

  @override
  Future<void> init() async {}

  @override
  Future<void> set(String key, Map<String, dynamic> value) async {
    if (onBeforeSet != null) {
      await onBeforeSet!(key);
    }
    if (shouldFailOnSet?.call(key) ?? false) {
      throw StateError('fallback set failed for $key');
    }
    _data[_addPrefix(key)] = value;
  }

  @override
  Map<String, dynamic>? get(String key) {
    if (shouldFailOnGet?.call(key) ?? false) {
      throw StateError('fallback get failed for $key');
    }
    return _data[_addPrefix(key)];
  }

  @override
  bool has(String key) => _data.containsKey(_addPrefix(key));

  @override
  List<dynamic> getAll() => values;

  @override
  Future<void> update(String key, Map<String, dynamic> value) async {
    _data[_addPrefix(key)] = value;
  }

  @override
  Future<void> delete(String key) async {
    if (shouldFailOnDelete?.call(key) ?? false) {
      throw StateError('fallback delete failed for $key');
    }
    deletedKeys.add(key);
    _data.remove(_addPrefix(key));
  }

  @override
  Future<void> deleteAll() async {
    _data.clear();
  }
}

/// Models SharedPrefsStores across a cold app relaunch: [_disk] persists data
/// across launches, while the in-memory [_cache] (and therefore [keys]) starts
/// empty on each new instance until [get] lazily loads an entry.
class _ColdStartSharedPrefsStandIn implements IStore<Map<String, dynamic>> {
  _ColdStartSharedPrefsStandIn(this._disk);

  final Map<String, Map<String, dynamic>> _disk;
  final Map<String, Map<String, dynamic>> _cache =
      <String, Map<String, dynamic>>{};
  final List<String> deletedKeys = <String>[];
  bool Function(String key)? shouldFailOnDelete;

  @override
  Map<String, Map<String, dynamic>> get map => _cache;

  @override
  List<String> get keys => _cache.keys.toList();

  @override
  List<Map<String, dynamic>> get values => _cache.values.toList();

  @override
  String get storagePrefix => ReownConstants.CORE_STORAGE_PREFIX;

  String _addPrefix(String key) => '$storagePrefix$key';

  @override
  Future<void> init() async {}

  @override
  Future<void> set(String key, Map<String, dynamic> value) async {
    final String prefixed = _addPrefix(key);
    _cache[prefixed] = value;
    _disk[prefixed] = Map<String, dynamic>.from(value);
  }

  @override
  Map<String, dynamic>? get(String key) {
    final String prefixed = _addPrefix(key);
    if (_cache.containsKey(prefixed)) {
      return _cache[prefixed];
    }
    final Map<String, dynamic>? persisted = _disk[prefixed];
    if (persisted != null) {
      final Map<String, dynamic> copy = Map<String, dynamic>.from(persisted);
      _cache[prefixed] = copy;
      return copy;
    }
    // ReownCoreError does not implement Error/Exception upstream.
    // ignore: only_throw_errors
    throw Errors.getInternalError(Errors.NO_MATCHING_KEY);
  }

  @override
  bool has(String key) => _disk.containsKey(_addPrefix(key));

  @override
  List<dynamic> getAll() => values;

  @override
  Future<void> update(String key, Map<String, dynamic> value) async {
    final String prefixed = _addPrefix(key);
    if (!_cache.containsKey(prefixed)) {
      // ReownCoreError does not implement Error/Exception upstream.
      // ignore: only_throw_errors
      throw Errors.getInternalError(Errors.NO_MATCHING_KEY);
    }
    _cache[prefixed] = value;
    _disk[prefixed] = Map<String, dynamic>.from(value);
  }

  @override
  Future<void> delete(String key) async {
    if (shouldFailOnDelete?.call(key) ?? false) {
      throw StateError('fallback delete failed for $key');
    }
    deletedKeys.add(key);
    final String prefixed = _addPrefix(key);
    _cache.remove(prefixed);
    _disk.remove(prefixed);
  }

  @override
  Future<void> deleteAll() async {
    _cache.clear();
    _disk.clear();
  }
}

/// Fake keychain whose reads and writes can be made to fail independently,
/// mirroring the macOS failure mode where reads succeed but writes fail.
class _FakeSecureStorage extends FlutterSecureStorage {
  _FakeSecureStorage({
    this.failWrites = false,
    this.failReads = false,
    Map<String, String>? initialData,
  }) : data = initialData ?? <String, String>{};

  final Map<String, String> data;
  bool failWrites;
  bool failReads;
  bool Function(String key)? shouldFailOnWrite;
  bool Function(String key)? shouldFailOnDelete;
  bool Function(String key)? shouldSilentlyIgnoreDelete;
  bool Function(String key)? shouldSilentlyIgnoreWrite;
  Future<void> Function(String key)? onBeforeWrite;
  Future<void> Function(String key)? onBeforeRead;
  Future<void> Function(String key)? onAfterDelete;

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (onBeforeWrite != null) {
      await onBeforeWrite!(key);
    }
    if (failWrites || (shouldFailOnWrite?.call(key) ?? false)) {
      throw Exception('keychain write denied');
    }
    if (shouldSilentlyIgnoreWrite?.call(key) ?? false) {
      return;
    }
    if (value == null) {
      data.remove(key);
    } else {
      data[key] = value;
    }
  }

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (onBeforeRead != null) {
      await onBeforeRead!(key);
    }
    if (failReads) {
      throw Exception('keychain read denied');
    }
    return data[key];
  }

  @override
  Future<Map<String, String>> readAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (failReads) {
      throw Exception('keychain read denied');
    }
    return Map<String, String>.from(data);
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (failWrites || (shouldFailOnDelete?.call(key) ?? false)) {
      throw Exception('keychain delete denied');
    }
    if (shouldSilentlyIgnoreDelete?.call(key) ?? false) {
      return;
    }
    data.remove(key);
    if (onAfterDelete != null) {
      await onAfterDelete!(key);
    }
  }
}

void main() {
  group('StickyFallbackSecureStore', () {
    test('stays on secure storage when keychain works', () async {
      final _MemoryStore fallback = _MemoryStore();
      final _FakeSecureStorage keychain = _FakeSecureStorage();

      final StickyFallbackSecureStore store = StickyFallbackSecureStore(
        fallbackStorage: fallback,
        secureStorage: keychain,
      );
      await store.init();
      await store.set('wc_sessions', <String, dynamic>{'topic': 'abc'});

      expect(store.isUsingFallback, isFalse);
      expect(
        store.get('wc_sessions'),
        equals(<String, dynamic>{'topic': 'abc'}),
      );
      expect(keychain.data, isNotEmpty);
      expect(fallback.map, isEmpty);
    });

    test(
      'fallback survives relaunch when keychain reads work but writes fail',
      () async {
        final _MemoryStore fallback = _MemoryStore();

        // Launch 1: reads succeed (empty keychain), writes fail.
        final StickyFallbackSecureStore firstLaunch = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: _FakeSecureStorage(failWrites: true),
        );
        await firstLaunch.init();
        await firstLaunch.set('wc_sessions', <String, dynamic>{'topic': 'abc'});

        expect(firstLaunch.isUsingFallback, isTrue);
        expect(
          firstLaunch.get('wc_sessions'),
          equals(<String, dynamic>{'topic': 'abc'}),
        );

        // Launch 2: keychain reads still succeed and return nothing, because
        // the writes never landed. The store must keep using the fallback
        // instead of treating the empty keychain as authoritative.
        final StickyFallbackSecureStore secondLaunch =
            StickyFallbackSecureStore(
              fallbackStorage: fallback,
              secureStorage: _FakeSecureStorage(),
            );
        await secondLaunch.init();

        expect(secondLaunch.isUsingFallback, isTrue);
        expect(
          secondLaunch.get('wc_sessions'),
          equals(<String, dynamic>{'topic': 'abc'}),
        );
      },
    );

    test(
      'fallback survives relaunch after an initial restore failure',
      () async {
        final _MemoryStore fallback = _MemoryStore();

        // Launch 1: keychain reads fail entirely; data goes to the fallback.
        final StickyFallbackSecureStore firstLaunch = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: _FakeSecureStorage(failReads: true),
        );
        await firstLaunch.init();
        await firstLaunch.set('wc_sessions', <String, dynamic>{'topic': 'abc'});

        // Launch 2: keychain recovered but is empty; the fallback still holds
        // the authoritative state and must keep being used.
        final StickyFallbackSecureStore secondLaunch =
            StickyFallbackSecureStore(
              fallbackStorage: fallback,
              secureStorage: _FakeSecureStorage(),
            );
        await secondLaunch.init();

        expect(secondLaunch.isUsingFallback, isTrue);
        expect(
          secondLaunch.get('wc_sessions'),
          equals(<String, dynamic>{'topic': 'abc'}),
        );
      },
    );

    test(
      'cold relaunch with lazy SharedPrefsStores still restores fallback data',
      () async {
        final Map<String, Map<String, dynamic>> disk =
            <String, Map<String, dynamic>>{};

        // Launch 1: write fails -> persisted to disk via fallback.
        final _ColdStartSharedPrefsStandIn fallback1 =
            _ColdStartSharedPrefsStandIn(disk);
        final StickyFallbackSecureStore firstLaunch = StickyFallbackSecureStore(
          fallbackStorage: fallback1,
          secureStorage: _FakeSecureStorage(failWrites: true),
        );
        await firstLaunch.init();
        await firstLaunch.set('keychain', <String, dynamic>{'k1': 'secret'});

        // Launch 2: brand-new SharedPrefsStores instance whose in-memory keys
        // start empty until get() is called.
        final _ColdStartSharedPrefsStandIn fallback2 =
            _ColdStartSharedPrefsStandIn(disk);
        expect(fallback2.keys, isEmpty);

        final StickyFallbackSecureStore secondLaunch =
            StickyFallbackSecureStore(
              fallbackStorage: fallback2,
              secureStorage: _FakeSecureStorage(),
            );
        await secondLaunch.init();

        expect(secondLaunch.isUsingFallback, isTrue);
        expect(secondLaunch.has('keychain'), isTrue);
        expect(
          secondLaunch.get('keychain'),
          equals(<String, dynamic>{'k1': 'secret'}),
        );
        expect(
          secondLaunch.has(StickyFallbackSecureStore.fallbackFlagKey),
          isFalse,
        );

        // Updating a lazily restored key works without throwing
        // NO_MATCHING_KEY.
        await secondLaunch.update('keychain', <String, dynamic>{
          'k1': 'rotated',
        });
        expect(
          secondLaunch.get('keychain'),
          equals(<String, dynamic>{'k1': 'rotated'}),
        );
      },
    );

    test('delete and deleteAll preserve fallback stickiness without wiping '
        'unrelated fallback keys', () async {
      final _MemoryStore fallback = _MemoryStore();
      await fallback.set('unrelated_pairings', <String, dynamic>{'count': 1});

      final _FakeSecureStorage keychain = _FakeSecureStorage(failWrites: true);
      final StickyFallbackSecureStore store = StickyFallbackSecureStore(
        fallbackStorage: fallback,
        secureStorage: keychain,
      );
      await store.init();
      await store.set('k1', <String, dynamic>{'v': 1});
      await store.set('k2', <String, dynamic>{'v': 2});

      await store.delete('k1');
      expect(store.has('k1'), isFalse);
      expect(store.has('k2'), isTrue);

      await store.deleteAll();
      expect(store.has('k2'), isFalse);
      expect(fallback.has(StickyFallbackSecureStore.fallbackFlagKey), isTrue);
      expect(
        fallback.get('unrelated_pairings'),
        equals(<String, dynamic>{'count': 1}),
      );
    });

    test(
      'createDesktopReownCore wires StickyFallbackSecureStore into crypto',
      () async {
        final _FakeSecureStorage keychain = _FakeSecureStorage(
          failWrites: true,
        );
        final ReownCore core = createDesktopReownCore(
          projectId: 'synthetic-project-id',
          memoryStore: true,
          secureStorage: keychain,
        );

        expect(core.secureStorage, isA<StickyFallbackSecureStore>());
        await core.storage.init();
        await core.secureStorage.init();
        await core.crypto.init();

        final String publicKey = await core.crypto.generateKeyPair();
        expect(publicKey, isNotEmpty);
        expect(
          (core.secureStorage as StickyFallbackSecureStore).isUsingFallback,
          isTrue,
        );
        expect(
          core.storage.has(StickyFallbackSecureStore.fallbackFlagKey),
          isTrue,
        );
      },
    );

    test('migrates pre-existing keychain entries alongside triggering write '
        'when keychain later fails', () async {
      final _MemoryStore fallback = _MemoryStore();
      final _FakeSecureStorage keychain = _FakeSecureStorage(
        initialData: <String, String>{
          '${ReownConstants.CORE_STORAGE_PREFIX}existing_key':
              '{"secret":"old"}',
        },
      );

      final StickyFallbackSecureStore store = StickyFallbackSecureStore(
        fallbackStorage: fallback,
        secureStorage: keychain,
      );
      await store.init();
      expect(store.isUsingFallback, isFalse);
      expect(
        store.get('existing_key'),
        equals(<String, dynamic>{'secret': 'old'}),
      );

      keychain.failWrites = true;
      await store.set('new_key', <String, dynamic>{'secret': 'new'});

      expect(store.isUsingFallback, isTrue);
      expect(fallback.has(StickyFallbackSecureStore.fallbackFlagKey), isTrue);
      expect(
        fallback.get('existing_key'),
        equals(<String, dynamic>{'secret': 'old'}),
      );
      expect(
        fallback.get('new_key'),
        equals(<String, dynamic>{'secret': 'new'}),
      );
    });

    test('transient initial readAll failure does not permanently lock out '
        'keychain when no writes occur', () async {
      final _MemoryStore fallback = _MemoryStore();
      final _FakeSecureStorage keychain = _FakeSecureStorage(
        failReads: true,
        initialData: <String, String>{
          '${ReownConstants.CORE_STORAGE_PREFIX}keychain': '{"k":"v1"}',
        },
      );

      final StickyFallbackSecureStore firstLaunch = StickyFallbackSecureStore(
        fallbackStorage: fallback,
        secureStorage: keychain,
      );
      await firstLaunch.init();
      expect(firstLaunch.isUsingFallback, isTrue);
      expect(fallback.has(StickyFallbackSecureStore.fallbackFlagKey), isFalse);

      // Next launch: keychain recovered and no mutations landed in fallback.
      keychain.failReads = false;
      final StickyFallbackSecureStore secondLaunch = StickyFallbackSecureStore(
        fallbackStorage: fallback,
        secureStorage: keychain,
      );
      await secondLaunch.init();

      expect(secondLaunch.isUsingFallback, isFalse);
      expect(
        secondLaunch.get('keychain'),
        equals(<String, dynamic>{'k': 'v1'}),
      );
    });

    test(
      'transient initial readAll failure through GenericStore still recovers '
      'OS keychain entries on relaunch',
      () async {
        final Map<String, Map<String, dynamic>> disk =
            <String, Map<String, dynamic>>{};
        final _FakeSecureStorage keychain = _FakeSecureStorage();

        // Launch 0: healthy OS keychain stores a real WalletConnect key via
        // ReownCore's GenericStore<String>.
        final _ColdStartSharedPrefsStandIn storage0 =
            _ColdStartSharedPrefsStandIn(disk);
        final StickyFallbackSecureStore secure0 = StickyFallbackSecureStore(
          fallbackStorage: storage0,
          secureStorage: keychain,
        );
        final ReownCore core0 =
            ReownCore(projectId: 'synthetic-project-id', memoryStore: true)
              ..storage = storage0
              ..secureStorage = secure0;
        final GenericStore<String> keyChain0 = GenericStore<String>(
          storage: secure0,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        core0.crypto = Crypto(core: core0, keyChain: keyChain0);
        await core0.storage.init();
        await core0.secureStorage.init();
        await core0.crypto.init();
        await keyChain0.set('topicA', 'secret-sym-key');
        expect(secure0.isUsingFallback, isFalse);

        // Launch 1: OS keychain transiently fails readAll(). GenericStore.init
        // writes its empty version/data bootstrap and generateKeyPair writes a
        // seed into fallback storage; both must stay non-authoritative so
        // Launch 2 retries the OS keychain.
        keychain.failReads = true;
        final _ColdStartSharedPrefsStandIn storage1 =
            _ColdStartSharedPrefsStandIn(disk);
        final StickyFallbackSecureStore secure1 = StickyFallbackSecureStore(
          fallbackStorage: storage1,
          secureStorage: keychain,
        );
        final ReownCore core1 =
            ReownCore(projectId: 'synthetic-project-id', memoryStore: true)
              ..storage = storage1
              ..secureStorage = secure1;
        core1.crypto = Crypto(
          core: core1,
          keyChain: GenericStore<String>(
            storage: secure1,
            context: StoreVersions.CONTEXT_KEYCHAIN,
            version: StoreVersions.VERSION_KEYCHAIN,
            fromJson: (dynamic value) => value as String,
          ),
        );
        await core1.storage.init();
        await core1.secureStorage.init();
        await core1.crypto.init();
        await core1.crypto.generateKeyPair();
        expect(secure1.isUsingFallback, isTrue);

        // Launch 2: OS keychain recovers. Existing key `topicA` must be
        // restored from secure storage and transient fallback copies cleaned.
        keychain.failReads = false;
        final _ColdStartSharedPrefsStandIn storage2 =
            _ColdStartSharedPrefsStandIn(disk);
        final StickyFallbackSecureStore secure2 = StickyFallbackSecureStore(
          fallbackStorage: storage2,
          secureStorage: keychain,
        );
        final ReownCore core2 =
            ReownCore(projectId: 'synthetic-project-id', memoryStore: true)
              ..storage = storage2
              ..secureStorage = secure2;
        final GenericStore<String> keyChain2 = GenericStore<String>(
          storage: secure2,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        core2.crypto = Crypto(core: core2, keyChain: keyChain2);
        await core2.storage.init();
        await core2.secureStorage.init();
        await core2.crypto.init();

        expect(secure2.isUsingFallback, isFalse);
        expect(keyChain2.get('topicA'), 'secret-sym-key');
        expect(
          storage2.has(StickyFallbackSecureStore.fallbackFlagKey),
          isFalse,
        );
      },
    );

    test('fallback init ignores unrelated core entries and deleteAll preserves '
        'them even after a cold relaunch', () async {
      final Map<String, Map<String, dynamic>> disk =
          <String, Map<String, dynamic>>{};

      // Launch 1: populate both unrelated core data and secure-store data in
      // fallback storage.
      final _ColdStartSharedPrefsStandIn fallback1 =
          _ColdStartSharedPrefsStandIn(disk);
      await fallback1.set('unrelated_pairings', <String, dynamic>{'count': 2});
      final StickyFallbackSecureStore firstLaunch = StickyFallbackSecureStore(
        fallbackStorage: fallback1,
        secureStorage: _FakeSecureStorage(failWrites: true),
      );
      await firstLaunch.init();
      await firstLaunch.set('k1', <String, dynamic>{'v': 1});
      await firstLaunch.set('k2', <String, dynamic>{'v': 2});

      // Launch 2: cold start (empty in-memory cache). Verify unrelated core
      // entries are NOT imported, and calling deleteAll() immediately wipes
      // persisted secure-store keys without touching unrelated_pairings.
      final _ColdStartSharedPrefsStandIn fallback2 =
          _ColdStartSharedPrefsStandIn(disk);
      final StickyFallbackSecureStore secondLaunch = StickyFallbackSecureStore(
        fallbackStorage: fallback2,
        secureStorage: _FakeSecureStorage(),
      );
      await secondLaunch.init();

      expect(secondLaunch.isUsingFallback, isTrue);
      expect(secondLaunch.has('unrelated_pairings'), isFalse);
      expect(secondLaunch.get('unrelated_pairings'), isNull);

      await secondLaunch.deleteAll();

      expect(secondLaunch.has('k1'), isFalse);
      expect(secondLaunch.has('k2'), isFalse);
      expect(fallback2.has('k1'), isFalse);
      expect(fallback2.has('k2'), isFalse);
      expect(fallback2.has(StickyFallbackSecureStore.fallbackFlagKey), isTrue);
      expect(
        fallback2.get('unrelated_pairings'),
        equals(<String, dynamic>{'count': 2}),
      );

      // Launch 3 confirms deleted keys do not reappear from disk.
      final _ColdStartSharedPrefsStandIn fallback3 =
          _ColdStartSharedPrefsStandIn(disk);
      final StickyFallbackSecureStore thirdLaunch = StickyFallbackSecureStore(
        fallbackStorage: fallback3,
        secureStorage: _FakeSecureStorage(),
      );
      await thirdLaunch.init();
      expect(thirdLaunch.isUsingFallback, isTrue);
      expect(thirdLaunch.has('k1'), isFalse);
      expect(thirdLaunch.has('k2'), isFalse);
      expect(
        fallback3.get('unrelated_pairings'),
        equals(<String, dynamic>{'count': 2}),
      );
    });

    test('failed mid-migration entry copy remains resumable without persisting '
        'an incomplete fallback marker', () async {
      final _MemoryStore fallback = _MemoryStore();
      final _FakeSecureStorage keychain = _FakeSecureStorage(
        initialData: <String, String>{
          '${ReownConstants.CORE_STORAGE_PREFIX}existing_1': '{"v":1}',
          '${ReownConstants.CORE_STORAGE_PREFIX}existing_2': '{"v":2}',
        },
      );
      final StickyFallbackSecureStore store = StickyFallbackSecureStore(
        fallbackStorage: fallback,
        secureStorage: keychain,
      );
      await store.init();

      keychain.failWrites = true;
      fallback.shouldFailOnSet = (String key) => key == 'existing_2';

      await expectLater(
        store.set('new_key', <String, dynamic>{'v': 3}),
        throwsStateError,
      );
      expect(store.isUsingFallback, isFalse);
      expect(fallback.has(StickyFallbackSecureStore.fallbackFlagKey), isFalse);

      // Retry once fallback recovers: all pre-existing entries and new_key
      // are copied before the marker is committed.
      fallback.shouldFailOnSet = null;
      await store.set('new_key', <String, dynamic>{'v': 3});

      expect(store.isUsingFallback, isTrue);
      expect(fallback.has(StickyFallbackSecureStore.fallbackFlagKey), isTrue);
      expect(fallback.get('existing_1'), equals(<String, dynamic>{'v': 1}));
      expect(fallback.get('existing_2'), equals(<String, dynamic>{'v': 2}));
      expect(fallback.get('new_key'), equals(<String, dynamic>{'v': 3}));
    });

    test(
      'propagates fallback marker persistence failure and logs fallback switch '
      'through Logger',
      () async {
        final List<LogRecord> warnings = <LogRecord>[];
        final StreamSubscription<LogRecord> sub =
            Logger('StickyFallbackSecureStore').onRecord.listen((
              LogRecord record,
            ) {
              if (record.level >= Level.WARNING) {
                warnings.add(record);
              }
            });
        addTearDown(sub.cancel);

        final _MemoryStore fallback = _MemoryStore();
        final _FakeSecureStorage keychain = _FakeSecureStorage(
          failWrites: true,
        );
        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: keychain,
        );
        await store.init();

        fallback.shouldFailOnSet = (String key) =>
            key == StickyFallbackSecureStore.fallbackFlagKey;

        await expectLater(
          store.set('wc_key', <String, dynamic>{'k': 'secret'}),
          throwsStateError,
        );
        expect(store.isUsingFallback, isFalse);
        expect(
          fallback.has(StickyFallbackSecureStore.fallbackFlagKey),
          isFalse,
        );
        expect(
          warnings.any(
            (LogRecord r) => r.message.contains(
              'switching WalletConnect secure store to fallback storage',
            ),
          ),
          isTrue,
        );
        expect(
          warnings.any(
            (LogRecord r) => r.message.contains(
              'Failed to persist secure storage fallback marker',
            ),
          ),
          isTrue,
        );

        // Subsequent retry succeeds once fallback marker writes work.
        fallback.shouldFailOnSet = null;
        await store.set('wc_key', <String, dynamic>{'k': 'secret'});
        expect(store.isUsingFallback, isTrue);
        expect(fallback.has(StickyFallbackSecureStore.fallbackFlagKey), isTrue);
        expect(store.get('wc_key'), equals(<String, dynamic>{'k': 'secret'}));
      },
    );

    test('reconciles new transient pairing keys and tombstones into recovered '
        'OS keychain without losing existing OS keychain entries', () async {
      final Map<String, Map<String, dynamic>> disk =
          <String, Map<String, dynamic>>{};
      final _FakeSecureStorage keychain = _FakeSecureStorage(
        failReads: true,
        initialData: <String, String>{
          '${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain':
              '{"topicA":"os-sym-a"}',
          '${ReownConstants.CORE_STORAGE_PREFIX}obsolete_key': '{"v":0}',
        },
      );

      // Launch 1: OS keychain transiently fails readAll(); user pairs a new
      // dApp (topicB) and deletes obsolete_key.
      final _ColdStartSharedPrefsStandIn storage1 =
          _ColdStartSharedPrefsStandIn(disk);
      final StickyFallbackSecureStore launch1 = StickyFallbackSecureStore(
        fallbackStorage: storage1,
        secureStorage: keychain,
      );
      await launch1.init();
      await launch1.set('0.3//keychain', <String, dynamic>{
        'topicB': 'transient-sym-b',
      });
      await launch1.delete('obsolete_key');

      // Launch 2: OS keychain recovers. Both topicA and topicB must be
      // present in OS keychain, while obsolete_key stays deleted.
      keychain.failReads = false;
      final _ColdStartSharedPrefsStandIn storage2 =
          _ColdStartSharedPrefsStandIn(disk);
      final StickyFallbackSecureStore launch2 = StickyFallbackSecureStore(
        fallbackStorage: storage2,
        secureStorage: keychain,
      );
      await launch2.init();

      expect(launch2.isUsingFallback, isFalse);
      expect(
        launch2.get('0.3//keychain'),
        equals(<String, dynamic>{
          'topicA': 'os-sym-a',
          'topicB': 'transient-sym-b',
        }),
      );
      expect(launch2.has('obsolete_key'), isFalse);
      expect(storage2.has(StickyFallbackSecureStore.fallbackFlagKey), isFalse);
    });

    test(
      'promotes reconciled state (OS entries + transient writes - tombstones) '
      'into authoritative fallback when OS reads succeed but writes fail',
      () async {
        final Map<String, Map<String, dynamic>> disk =
            <String, Map<String, dynamic>>{};
        final _FakeSecureStorage keychain = _FakeSecureStorage(
          failReads: true,
          initialData: <String, String>{
            '${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain':
                '{"topicA":"os-sym-a"}',
            '${ReownConstants.CORE_STORAGE_PREFIX}obsolete_key': '{"v":0}',
          },
        );

        // Launch 1: OS keychain read fails; transient writes & delete occur.
        final _ColdStartSharedPrefsStandIn storage1 =
            _ColdStartSharedPrefsStandIn(disk);
        final StickyFallbackSecureStore launch1 = StickyFallbackSecureStore(
          fallbackStorage: storage1,
          secureStorage: keychain,
        );
        await launch1.init();
        await launch1.set('0.3//keychain', <String, dynamic>{
          'topicB': 'transient-sym-b',
        });
        await launch1.delete('obsolete_key');

        // Launch 2: OS keychain reads succeed, but writes/deletes are denied.
        keychain
          ..failReads = false
          ..failWrites = true;
        final _ColdStartSharedPrefsStandIn storage2 =
            _ColdStartSharedPrefsStandIn(disk);
        final StickyFallbackSecureStore launch2 = StickyFallbackSecureStore(
          fallbackStorage: storage2,
          secureStorage: keychain,
        );
        await launch2.init();

        expect(launch2.isUsingFallback, isTrue);
        expect(
          launch2.get('0.3//keychain'),
          equals(<String, dynamic>{
            'topicA': 'os-sym-a',
            'topicB': 'transient-sym-b',
          }),
        );
        expect(launch2.has('obsolete_key'), isFalse);
        expect(
          storage2.get(
            StickyFallbackSecureStore.fallbackFlagKey,
          )?['authoritative'],
          isTrue,
        );
      },
    );

    test(
      'serializes concurrent fallback set() calls so both keys remain in the '
      'persisted manifest and preserves unrelated core entries on delete()',
      () async {
        final _MemoryStore fallback = _MemoryStore();
        await fallback.set('unrelated_pairings', <String, dynamic>{'keep': 1});

        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: _FakeSecureStorage(failWrites: true),
        );
        await store.init();

        await Future.wait<void>(<Future<void>>[
          store.set('k1', <String, dynamic>{'v': 1}),
          store.set('k2', <String, dynamic>{'v': 2}),
          store.set('k3', <String, dynamic>{'v': 3}),
        ]);

        // Deleting an unowned key in manifested fallback mode must not touch
        // unrelated core entries.
        await store.delete('unrelated_pairings');
        expect(
          fallback.get('unrelated_pairings'),
          equals(<String, dynamic>{'keep': 1}),
        );

        final StickyFallbackSecureStore relaunched = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: _FakeSecureStorage(),
        );
        await relaunched.init();
        expect(relaunched.get('k1'), equals(<String, dynamic>{'v': 1}));
        expect(relaunched.get('k2'), equals(<String, dynamic>{'v': 2}));
        expect(relaunched.get('k3'), equals(<String, dynamic>{'v': 3}));
      },
    );

    test('preserves unread legacy keys across single-key writes and fails init '
        'when a present fallback marker cannot be read', () async {
      final _MemoryStore fallback = _MemoryStore();
      await fallback.set(
        StickyFallbackSecureStore.fallbackFlagKey,
        <String, dynamic>{'enabled': true},
      );
      await fallback.set('legacy_a', <String, dynamic>{'v': 'a'});
      await fallback.set('legacy_b', <String, dynamic>{'v': 'b'});

      final StickyFallbackSecureStore legacyStore = StickyFallbackSecureStore(
        fallbackStorage: fallback,
        secureStorage: _FakeSecureStorage(),
      );
      await legacyStore.init();
      expect(legacyStore.get('legacy_a'), equals(<String, dynamic>{'v': 'a'}));
      await legacyStore.set('legacy_a', <String, dynamic>{'v': 'a2'});
      // Unread legacy_b must still be readable after updating legacy_a.
      expect(legacyStore.get('legacy_b'), equals(<String, dynamic>{'v': 'b'}));

      // Present but unreadable marker must fail init instead of selecting
      // an empty OS keychain.
      fallback.shouldFailOnGet = (String key) =>
          key == StickyFallbackSecureStore.fallbackFlagKey;
      final StickyFallbackSecureStore failingInit = StickyFallbackSecureStore(
        fallbackStorage: fallback,
        secureStorage: _FakeSecureStorage(),
      );
      await expectLater(failingInit.init(), throwsStateError);
    });

    test('omits raw JSON exception payload from decode failure warning logs '
        '(CWE-532)', () async {
      final List<LogRecord> warnings = <LogRecord>[];
      final StreamSubscription<LogRecord> sub =
          Logger('StickyFallbackSecureStore').onRecord.listen((
            LogRecord record,
          ) {
            if (record.level >= Level.WARNING) {
              warnings.add(record);
            }
          });
      addTearDown(sub.cancel);

      final StickyFallbackSecureStore store = StickyFallbackSecureStore(
        fallbackStorage: _MemoryStore(),
        secureStorage: _FakeSecureStorage(
          initialData: <String, String>{
            '${ReownConstants.CORE_STORAGE_PREFIX}keychain':
                '{"secret":"SUPER_SENSITIVE_SYM_KEY_DO_NOT_LOG',
          },
        ),
      );
      await store.init();

      expect(warnings, isNotEmpty);
      for (final LogRecord record in warnings) {
        expect(record.message, isNot(contains('SUPER_SENSITIVE_SYM_KEY')));
        expect(record.error, isNull);
      }
    });

    test('same store instance retries init cleanly after transient fallback '
        'marker read failure clears', () async {
      final _MemoryStore fallback = _MemoryStore();
      await fallback.set(
        StickyFallbackSecureStore.fallbackFlagKey,
        <String, dynamic>{
          'enabled': true,
          'authoritative': true,
          'keys': <String>['wc_sessions'],
        },
      );
      await fallback.set('wc_sessions', <String, dynamic>{'topic': 't1'});

      fallback.shouldFailOnGet = (String key) =>
          key == StickyFallbackSecureStore.fallbackFlagKey;

      final StickyFallbackSecureStore store = StickyFallbackSecureStore(
        fallbackStorage: fallback,
        secureStorage: _FakeSecureStorage(),
      );

      // First attempt fails while the marker cannot be read.
      await expectLater(store.init(), throwsStateError);

      // Second attempt on the exact same store succeeds once marker is readable
      // (must not throw LateInitializationError on _secureStorage).
      fallback.shouldFailOnGet = null;
      await store.init();

      expect(store.isUsingFallback, isTrue);
      expect(
        store.get('wc_sessions'),
        equals(<String, dynamic>{'topic': 't1'}),
      );
    });

    test(
      'preserves bucket replacement intent across delete + set during '
      'keychain outage while keeping merge behavior for normal writes',
      () async {
        final Map<String, Map<String, dynamic>> disk =
            <String, Map<String, dynamic>>{};
        final _FakeSecureStorage keychain = _FakeSecureStorage(
          failReads: true,
          initialData: <String, String>{
            '${ReownConstants.CORE_STORAGE_PREFIX}bucket_replaced':
                '{"old":"A"}',
            '${ReownConstants.CORE_STORAGE_PREFIX}bucket_merged':
                '{"oldM":"1"}',
            '${ReownConstants.CORE_STORAGE_PREFIX}bucket_redeleted':
                '{"oldD":"X"}',
          },
        );

        // Launch 1: keychain reads fail.
        // - bucket_replaced: delete then recreate -> replaces {old: A}.
        // - bucket_merged: write without delete -> merges {oldM: 1, newM: 2}.
        // - bucket_redeleted: delete -> recreate -> delete -> stays deleted.
        final _ColdStartSharedPrefsStandIn storage1 =
            _ColdStartSharedPrefsStandIn(disk);
        final StickyFallbackSecureStore launch1 = StickyFallbackSecureStore(
          fallbackStorage: storage1,
          secureStorage: keychain,
        );
        await launch1.init();
        await launch1.delete('bucket_replaced');
        await launch1.set('bucket_replaced', <String, dynamic>{'new': 'B'});
        await launch1.set('bucket_merged', <String, dynamic>{'newM': '2'});
        await launch1.delete('bucket_redeleted');
        await launch1.set('bucket_redeleted', <String, dynamic>{'temp': 'T'});
        await launch1.delete('bucket_redeleted');

        // Launch 2: keychain recovers and reconciles.
        keychain.failReads = false;
        final _ColdStartSharedPrefsStandIn storage2 =
            _ColdStartSharedPrefsStandIn(disk);
        final StickyFallbackSecureStore launch2 = StickyFallbackSecureStore(
          fallbackStorage: storage2,
          secureStorage: keychain,
        );
        await launch2.init();

        expect(launch2.isUsingFallback, isFalse);
        expect(
          launch2.get('bucket_replaced'),
          equals(<String, dynamic>{'new': 'B'}),
        );
        expect(
          launch2.get('bucket_merged'),
          equals(<String, dynamic>{'oldM': '1', 'newM': '2'}),
        );
        expect(launch2.has('bucket_redeleted'), isFalse);
        expect(
          storage2.has(StickyFallbackSecureStore.fallbackFlagKey),
          isFalse,
        );
      },
    );

    test('retires clearedAll reset marker before deleting post-reset fallback '
        'copies and aborts cleanup if marker deletion fails', () async {
      final Map<String, Map<String, dynamic>> disk =
          <String, Map<String, dynamic>>{};
      final _FakeSecureStorage keychain = _FakeSecureStorage(
        failReads: true,
        initialData: <String, String>{
          '${ReownConstants.CORE_STORAGE_PREFIX}old_key': '{"v":1}',
        },
      );

      // Launch 1: keychain reads fail; user resets via deleteAll() then
      // writes a new post-reset key.
      final _ColdStartSharedPrefsStandIn storage1 =
          _ColdStartSharedPrefsStandIn(disk);
      final StickyFallbackSecureStore launch1 = StickyFallbackSecureStore(
        fallbackStorage: storage1,
        secureStorage: keychain,
      );
      await launch1.init();
      await launch1.deleteAll();
      await launch1.set('post_reset', <String, dynamic>{'v': 2});

      // Launch 2: keychain recovers, OS writes succeed, but retiring the
      // reset marker fails. Recovery must throw and leave post_reset intact
      // in fallback storage so the next launch can still replay safely.
      keychain.failReads = false;
      final _ColdStartSharedPrefsStandIn storage2 =
          _ColdStartSharedPrefsStandIn(disk)
            ..shouldFailOnDelete = (String key) =>
                key == StickyFallbackSecureStore.fallbackFlagKey;
      final StickyFallbackSecureStore launch2 = StickyFallbackSecureStore(
        fallbackStorage: storage2,
        secureStorage: keychain,
      );
      await expectLater(launch2.init(), throwsStateError);
      expect(storage2.has(StickyFallbackSecureStore.fallbackFlagKey), isTrue);
      expect(storage2.has('post_reset'), isTrue);
      expect(storage2.deletedKeys, isEmpty);

      // Launch 3: marker deletion succeeds; marker must be retired BEFORE
      // transient fallback copies are removed, and post_reset survives in OS.
      final _ColdStartSharedPrefsStandIn storage3 =
          _ColdStartSharedPrefsStandIn(disk);
      final StickyFallbackSecureStore launch3 = StickyFallbackSecureStore(
        fallbackStorage: storage3,
        secureStorage: keychain,
      );
      await launch3.init();

      expect(launch3.isUsingFallback, isFalse);
      expect(launch3.has('old_key'), isFalse);
      expect(launch3.get('post_reset'), equals(<String, dynamic>{'v': 2}));
      expect(
        jsonDecode(
          keychain.data['${ReownConstants.CORE_STORAGE_PREFIX}post_reset']!,
        ),
        equals(<String, dynamic>{'v': 2}),
      );
      expect(storage3.has(StickyFallbackSecureStore.fallbackFlagKey), isFalse);
      expect(storage3.has('post_reset'), isFalse);
      expect(
        storage3.deletedKeys.indexOf(StickyFallbackSecureStore.fallbackFlagKey),
        lessThan(storage3.deletedKeys.indexOf('post_reset')),
      );

      // Launch 4 (fresh cold instance) confirms post_reset survived in OS
      // keychain after replay and cleanup.
      final StickyFallbackSecureStore launch4 = StickyFallbackSecureStore(
        fallbackStorage: _ColdStartSharedPrefsStandIn(disk),
        secureStorage: keychain,
      );
      await launch4.init();
      expect(launch4.isUsingFallback, isFalse);
      expect(launch4.has('old_key'), isFalse);
      expect(launch4.get('post_reset'), equals(<String, dynamic>{'v': 2}));
    });

    test('retains full ownership manifest when restoring an earlier fallback '
        'entry throws', () async {
      final _MemoryStore fallback = _MemoryStore();
      await fallback.set(
        StickyFallbackSecureStore.fallbackFlagKey,
        <String, dynamic>{
          'enabled': true,
          'authoritative': true,
          'keys': <String>['key_a', 'key_b'],
        },
      );
      await fallback.set('key_a', <String, dynamic>{'v': 'a'});
      await fallback.set('key_b', <String, dynamic>{'v': 'b'});

      fallback.shouldFailOnGet = (String key) => key == 'key_a';

      final StickyFallbackSecureStore store = StickyFallbackSecureStore(
        fallbackStorage: fallback,
        secureStorage: _FakeSecureStorage(),
      );
      await store.init();

      // key_b must still be restored even though key_a threw.
      expect(store.get('key_b'), equals(<String, dynamic>{'v': 'b'}));

      // Writing key_c must preserve both key_a and key_b in the manifest.
      await store.set('key_c', <String, dynamic>{'v': 'c'});
      final Map<String, dynamic>? updatedMarker = fallback.get(
        StickyFallbackSecureStore.fallbackFlagKey,
      );
      expect(
        updatedMarker?['keys'],
        containsAll(<String>['key_a', 'key_b', 'key_c']),
      );

      // Once key_a becomes readable again, lazy read restores it.
      fallback.shouldFailOnGet = null;
      expect(store.get('key_a'), equals(<String, dynamic>{'v': 'a'}));
    });

    test(
      'does not fail init when cleaning up a harmless empty non-authoritative '
      'marker throws',
      () async {
        final _MemoryStore fallback = _MemoryStore();
        await fallback.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{
            'enabled': true,
            'authoritative': false,
            'keys': <String>[],
          },
        );
        fallback.shouldFailOnDelete = (String key) =>
            key == StickyFallbackSecureStore.fallbackFlagKey;

        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: _FakeSecureStorage(),
        );
        await store.init();
        expect(store.isUsingFallback, isFalse);
      },
    );

    test('aborts reconciliation before OS mutations or cleanup when reading a '
        'transient entry fails, and recovers the entry once the read error '
        'clears', () async {
      final List<LogRecord> warnings = <LogRecord>[];
      final StreamSubscription<LogRecord> sub =
          Logger('StickyFallbackSecureStore').onRecord.listen((
            LogRecord record,
          ) {
            if (record.level >= Level.WARNING) {
              warnings.add(record);
            }
          });
      addTearDown(sub.cancel);

      final _MemoryStore fallback = _MemoryStore();
      await fallback.set(
        StickyFallbackSecureStore.fallbackFlagKey,
        <String, dynamic>{
          'enabled': true,
          'authoritative': false,
          'keys': <String>['transient_entry', 'healthy_entry'],
        },
      );
      await fallback.set('transient_entry', <String, dynamic>{'k': 'v'});
      await fallback.set('healthy_entry', <String, dynamic>{'new': 'ok'});
      fallback.shouldFailOnGet = (String key) => key == 'transient_entry';

      final _FakeSecureStorage keychain = _FakeSecureStorage(
        initialData: <String, String>{
          '${ReownConstants.CORE_STORAGE_PREFIX}os_existing': '{"old":"1"}',
        },
      );

      final StickyFallbackSecureStore store = StickyFallbackSecureStore(
        fallbackStorage: fallback,
        secureStorage: keychain,
      );

      // Attempt 1: reading transient_entry throws -> init aborts without
      // mutating OS keychain or deleting the marker/fallback copies.
      await expectLater(store.init(), throwsStateError);
      expect(fallback.has(StickyFallbackSecureStore.fallbackFlagKey), isTrue);
      expect(fallback.has('transient_entry'), isTrue);
      expect(fallback.has('healthy_entry'), isTrue);
      expect(
        keychain.data.containsKey(
          '${ReownConstants.CORE_STORAGE_PREFIX}healthy_entry',
        ),
        isFalse,
      );
      expect(
        warnings.any(
          (LogRecord r) =>
              r.message.contains('transient_entry') && r.error == null,
        ),
        isTrue,
      );

      // Attempt 2: once the read failure clears, retrying init on the same
      // store reconciles both entries into OS keychain and cleans up.
      fallback.shouldFailOnGet = null;
      await store.init();

      expect(store.isUsingFallback, isFalse);
      expect(store.get('os_existing'), equals(<String, dynamic>{'old': '1'}));
      expect(store.get('transient_entry'), equals(<String, dynamic>{'k': 'v'}));
      expect(
        store.get('healthy_entry'),
        equals(<String, dynamic>{'new': 'ok'}),
      );
      expect(fallback.has(StickyFallbackSecureStore.fallbackFlagKey), isFalse);
    });

    test(
      'notifies isUsingFallbackListenable on fallback and migrates keys back '
      'to OS keychain on explicit retrySecureStorage (F5)',
      () async {
        final _MemoryStore fallback = _MemoryStore();
        final _FakeSecureStorage keychain = _FakeSecureStorage(
          failWrites: true,
        );
        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: keychain,
        );
        final List<bool> states = <bool>[];
        store.isUsingFallbackListenable.addListener(() {
          states.add(store.isUsingFallbackListenable.value);
        });

        await store.init();
        expect(store.isUsingFallback, isFalse);

        await store.set('0.3//keychain', <String, dynamic>{
          'topic1': 'symkey-1',
        });
        expect(store.isUsingFallback, isTrue);
        expect(states, <bool>[true]);

        // Retry fails while OS keychain writes are still broken.
        expect(await store.retrySecureStorage(), isFalse);
        expect(store.isUsingFallback, isTrue);
        expect(fallback.has(StickyFallbackSecureStore.fallbackFlagKey), isTrue);

        // Once OS keychain recovers, explicit user retry migrates keys back
        // and clears plaintext fallback entries and marker.
        keychain.failWrites = false;
        expect(await store.retrySecureStorage(), isTrue);
        expect(store.isUsingFallback, isFalse);
        expect(states, <bool>[true, false]);
        expect(
          fallback.has(StickyFallbackSecureStore.fallbackFlagKey),
          isFalse,
        );
        expect(fallback.has('0.3//keychain'), isFalse);
        expect(
          keychain.data['${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain'],
          contains('symkey-1'),
        );
        expect(
          store.get('0.3//keychain'),
          equals(<String, dynamic>{'topic1': 'symkey-1'}),
        );
      },
    );

    test(
      'non-authoritative retrySecureStorage merges OS entries with transient '
      'writes and rolls back earlier OS writes on partial failure',
      () async {
        final _MemoryStore fallback = _MemoryStore();
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _FakeSecureStorage keychain = _FakeSecureStorage(
          failReads: true,
          initialData: <String, String>{
            '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
              'topicA': 'os-key-a',
            }),
            '${prefix}extra_bucket': jsonEncode(<String, dynamic>{
              'k': 'os-extra',
            }),
            'unrelated_biometric_key': 'keep-me',
          },
        );
        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: keychain,
        );

        await store.init();
        expect(store.isUsingFallback, isTrue);

        await store.set('0.3//keychain', <String, dynamic>{
          'topicB': 'fb-key-b',
        });
        await store.set('second_bucket', <String, dynamic>{'s': 'fb-second'});

        // Keychain readAll recovers, but writing second_bucket fails mid-retry:
        // earlier OS bucket must be rolled back to its exact pre-retry value!
        keychain
          ..failReads = false
          ..shouldFailOnWrite = (String key) =>
              key == '${prefix}second_bucket';
        expect(await store.retrySecureStorage(), isFalse);
        expect(store.isUsingFallback, isTrue);
        expect(
          jsonDecode(keychain.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{'topicA': 'os-key-a'}),
        );
        expect(keychain.data['unrelated_biometric_key'], 'keep-me');

        // Once write failure clears, retry merges topicA + topicB without
        // losing topicA or extra_bucket.
        keychain.shouldFailOnWrite = null;
        expect(await store.retrySecureStorage(), isTrue);
        expect(store.isUsingFallback, isFalse);
        expect(
          jsonDecode(keychain.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{
            'topicA': 'os-key-a',
            'topicB': 'fb-key-b',
          }),
        );
        expect(
          store.get('0.3//keychain'),
          equals(<String, dynamic>{
            'topicA': 'os-key-a',
            'topicB': 'fb-key-b',
          }),
        );
        expect(
          store.get('extra_bucket'),
          equals(<String, dynamic>{'k': 'os-extra'}),
        );
        expect(keychain.data['unrelated_biometric_key'], 'keep-me');
      },
    );

    test(
      'retrySecureStorage aborts without deleting fallback copies when an '
      'owned entry failed to restore into _map and cannot be read',
      () async {
        final _MemoryStore fallback = _MemoryStore();
        await fallback.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{
            'enabled': true,
            'authoritative': true,
            'keys': <String>['key_a', 'key_b'],
          },
        );
        await fallback.set('key_a', <String, dynamic>{'secret': 'a'});
        await fallback.set('key_b', <String, dynamic>{'secret': 'b'});
        fallback.shouldFailOnGet = (String key) => key == 'key_a';

        final _FakeSecureStorage keychain = _FakeSecureStorage();
        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: keychain,
        );
        await store.init();
        expect(store.isUsingFallback, isTrue);
        expect(store.map.keys, isNot(contains('${store.storagePrefix}key_a')));

        // While key_a still cannot be read, retry MUST abort and keep key_a's
        // persisted copy and fallback marker untouched.
        expect(await store.retrySecureStorage(), isFalse);
        expect(store.isUsingFallback, isTrue);
        expect(fallback.has('key_a'), isTrue);
        expect(fallback.has('key_b'), isTrue);
        expect(fallback.has(StickyFallbackSecureStore.fallbackFlagKey), isTrue);
        expect(keychain.data, isEmpty);

        // Once key_a becomes readable, retry migrates and verifies BOTH keys
        // before cleaning up fallback storage.
        fallback.shouldFailOnGet = null;
        expect(await store.retrySecureStorage(), isTrue);
        expect(store.isUsingFallback, isFalse);
        expect(store.get('key_a'), equals(<String, dynamic>{'secret': 'a'}));
        expect(store.get('key_b'), equals(<String, dynamic>{'secret': 'b'}));
        expect(fallback.has('key_a'), isFalse);
        expect(fallback.has('key_b'), isFalse);
      },
    );

    test(
      'retrySecureStorage applies tombstones, clearedAll, and authoritative '
      'removals to OS storage before retiring fallback marker while preserving '
      'unrelated OS entries',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;

        // 1. Non-authoritative tombstone deletion.
        final _MemoryStore nonAuthFallback = _MemoryStore();
        final _FakeSecureStorage nonAuthKeychain = _FakeSecureStorage(
          failReads: true,
          initialData: <String, String>{
            '${prefix}deleted_bucket': jsonEncode(<String, dynamic>{'v': 1}),
            '${prefix}kept_bucket': jsonEncode(<String, dynamic>{'v': 2}),
            'unrelated_secret': 'must-survive',
          },
        );
        final StickyFallbackSecureStore nonAuthStore =
            StickyFallbackSecureStore(
              fallbackStorage: nonAuthFallback,
              secureStorage: nonAuthKeychain,
            );
        await nonAuthStore.init();
        await nonAuthStore.delete('deleted_bucket');
        nonAuthKeychain.failReads = false;
        expect(await nonAuthStore.retrySecureStorage(), isTrue);
        expect(
          nonAuthKeychain.data.containsKey('${prefix}deleted_bucket'),
          isFalse,
        );
        expect(
          nonAuthKeychain.data.containsKey('${prefix}kept_bucket'),
          isTrue,
        );
        expect(nonAuthKeychain.data['unrelated_secret'], 'must-survive');

        // 2. Authoritative fallback removes stale OS entries absent from the
        // authoritative view while preserving unrelated OS entries.
        final _MemoryStore authFallback = _MemoryStore();
        final _FakeSecureStorage authKeychain = _FakeSecureStorage(
          initialData: <String, String>{
            '${prefix}stale_os_bucket': jsonEncode(<String, dynamic>{'old': 1}),
            '${prefix}active_bucket': jsonEncode(<String, dynamic>{'old': 2}),
            'unrelated_secret': 'must-survive',
          },
        );
        final StickyFallbackSecureStore authStore = StickyFallbackSecureStore(
          fallbackStorage: authFallback,
          secureStorage: authKeychain,
        );
        await authStore.init();
        authKeychain.failWrites = true;
        await authStore.set('active_bucket', <String, dynamic>{'new': 3});
        await authStore.delete('stale_os_bucket');
        expect(authStore.isUsingFallback, isTrue);

        authKeychain.failWrites = false;
        expect(await authStore.retrySecureStorage(), isTrue);
        expect(
          authKeychain.data.containsKey('${prefix}stale_os_bucket'),
          isFalse,
        );
        expect(
          jsonDecode(authKeychain.data['${prefix}active_bucket']!),
          equals(<String, dynamic>{'new': 3}),
        );
        expect(authKeychain.data['unrelated_secret'], 'must-survive');

        // Relaunch restores only active_bucket from OS keychain.
        final StickyFallbackSecureStore relaunched = StickyFallbackSecureStore(
          fallbackStorage: authFallback,
          secureStorage: authKeychain,
        );
        await relaunched.init();
        expect(relaunched.isUsingFallback, isFalse);
        expect(relaunched.get('stale_os_bucket'), isNull);
        expect(
          relaunched.get('active_bucket'),
          equals(<String, dynamic>{'new': 3}),
        );
      },
    );

    test(
      'retrySecureStorage keeps cleanup pending and warning active when '
      'deleting plaintext fallback copies fails while keeping OS keychain '
      'authoritative across restart',
      () async {
        final _MemoryStore fallback = _MemoryStore();
        final _FakeSecureStorage keychain = _FakeSecureStorage(
          failWrites: true,
        );
        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: keychain,
        );
        await store.init();
        await store.set('0.3//keychain', <String, dynamic>{
          'topic1': 'symkey-1',
        });
        expect(store.isUsingFallback, isTrue);

        // OS keychain recovers, but deleting the plaintext fallback copy fails.
        keychain.failWrites = false;
        fallback.shouldFailOnDelete = (String key) => key == '0.3//keychain';

        expect(await store.retrySecureStorage(), isFalse);
        // Warning stays active because plaintext copy still exists, and
        // fallbackFlagKey is retired so OS keychain is authoritative.
        expect(store.isUsingFallback, isTrue);
        expect(store.isUsingFallbackListenable.value, isTrue);
        expect(
          fallback.has(StickyFallbackSecureStore.fallbackFlagKey),
          isFalse,
        );
        expect(
          fallback.has(StickyFallbackSecureStore.pendingFallbackCleanupKey),
          isTrue,
        );
        expect(fallback.has('0.3//keychain'), isTrue);

        // Subsequent writes go directly to authoritative OS keychain, NOT
        // fallback storage!
        await store.set('0.3//keychain', <String, dynamic>{
          'topic1': 'symkey-1',
          'topic2': 'symkey-2',
        });
        expect(
          jsonDecode(
            keychain.data['${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain']!,
          ),
          equals(<String, dynamic>{
            'topic1': 'symkey-1',
            'topic2': 'symkey-2',
          }),
        );

        // Restart while delete still fails: OS keychain stays authoritative
        // (does NOT replay stale topic1-only fallback data), and warning stays
        // active until plaintext cleanup succeeds.
        final StickyFallbackSecureStore relaunched = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: keychain,
        );
        await relaunched.init();
        expect(relaunched.isUsingFallback, isTrue);
        expect(
          relaunched.get('0.3//keychain'),
          equals(<String, dynamic>{
            'topic1': 'symkey-1',
            'topic2': 'symkey-2',
          }),
        );

        // Once fallback deletion succeeds, retrying completes cleanup and
        // clears the warning.
        fallback.shouldFailOnDelete = null;
        expect(await relaunched.retrySecureStorage(), isTrue);
        expect(relaunched.isUsingFallback, isFalse);
        expect(fallback.has('0.3//keychain'), isFalse);
        expect(
          fallback.has(StickyFallbackSecureStore.pendingFallbackCleanupKey),
          isFalse,
        );
      },
    );

    test(
      'interrupted retry that already wrote OS bucket preserves later '
      'acknowledged fallback update to the same sub-key on next retry and '
      'relaunch',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _MemoryStore fallback = _MemoryStore();
        final _FakeSecureStorage keychain = _FakeSecureStorage(
          failReads: true,
          initialData: <String, String>{
            '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
              'topicA': 'os-a1',
            }),
          },
        );

        // Launch 1: keychain unreadable -> writes topicB=fb-b1 to fallback.
        final StickyFallbackSecureStore launch1 = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: keychain,
        );
        await launch1.init();
        await launch1.set('0.3//keychain', <String, dynamic>{
          'topicB': 'fb-b1',
        });

        // Retry starts, writes write-ahead retrySubKeys and merged OS bucket,
        // then simulate crash BEFORE fallbackFlagKey is deleted (preventing
        // rollback so OS keeps the unacknowledged topicB=fb-b1).
        keychain.failReads = false;
        fallback.shouldFailOnDelete = (String key) =>
            key == StickyFallbackSecureStore.fallbackFlagKey;
        keychain.shouldFailOnWrite = (String key) {
          // Allow the initial forward write, fail rollback write to simulate
          // abrupt process exit after forward OS write.
          final String? current = keychain.data[key];
          return current != null && current.contains('fb-b1');
        };
        expect(await launch1.retrySecureStorage(), isFalse);
        expect(
          jsonDecode(keychain.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{'topicA': 'os-a1', 'topicB': 'fb-b1'}),
        );
        expect(fallback.has(StickyFallbackSecureStore.fallbackFlagKey), isTrue);

        // Launch 2: keychain still unreadable at startup -> resumes fallback
        // and updates topicB to fb-b2!
        fallback.shouldFailOnDelete = null;
        keychain
          ..shouldFailOnWrite = null
          ..failReads = true;
        final StickyFallbackSecureStore launch2 = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: keychain,
        );
        await launch2.init();
        await launch2.set('0.3//keychain', <String, dynamic>{
          'topicB': 'fb-b2',
        });

        // Next successful retry MUST keep acknowledged fb-b2 (NOT stale fb-b1)
        // while preserving os-a1!
        keychain.failReads = false;
        expect(await launch2.retrySecureStorage(), isTrue);
        expect(
          jsonDecode(keychain.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{'topicA': 'os-a1', 'topicB': 'fb-b2'}),
        );
        expect(
          launch2.get('0.3//keychain'),
          equals(<String, dynamic>{'topicA': 'os-a1', 'topicB': 'fb-b2'}),
        );
      },
    );

    test(
      'retrySecureStorage verifies OS deletions via readback and rolls back '
      'if a deleted OS key remains present',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _MemoryStore fallback = _MemoryStore();
        final _FakeSecureStorage keychain = _FakeSecureStorage(
          failReads: true,
          initialData: <String, String>{
            '${prefix}stale_key': jsonEncode(<String, dynamic>{'old': '1'}),
            '${prefix}live_key': jsonEncode(<String, dynamic>{'a': '1'}),
          },
        );
        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: keychain,
        );
        await store.init();
        await store.delete('stale_key');
        await store.set('live_key', <String, dynamic>{'b': '2'});

        keychain
          ..failReads = false
          ..shouldSilentlyIgnoreDelete = (String key) =>
              key == '${prefix}stale_key';

        expect(await store.retrySecureStorage(), isFalse);
        expect(store.isUsingFallback, isTrue);
        expect(fallback.has(StickyFallbackSecureStore.fallbackFlagKey), isTrue);
        // Provisional write to live_key was rolled back.
        expect(
          jsonDecode(keychain.data['${prefix}live_key']!),
          equals(<String, dynamic>{'a': '1'}),
        );
      },
    );

    test(
      'retrySecureStorage aborts without overwriting existing cleanup manifest '
      'when manifest read fails or manifest write fails',
      () async {
        // 1. Existing cleanup manifest cannot be read -> abort before OS write
        //    and preserve existing cleanup manifest.
        final _MemoryStore fallback = _MemoryStore();
        await fallback.set(
          StickyFallbackSecureStore.pendingFallbackCleanupKey,
          <String, dynamic>{
            'keys': <String>['leftover_a'],
          },
        );
        await fallback.set('leftover_a', <String, dynamic>{'k': 'a'});

        final _FakeSecureStorage keychain = _FakeSecureStorage(failReads: true);
        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: keychain,
        );
        await store.init();
        await store.set('bucket_b', <String, dynamic>{'k': 'b'});

        keychain.failReads = false;
        fallback.shouldFailOnGet = (String key) =>
            key == StickyFallbackSecureStore.pendingFallbackCleanupKey;
        expect(await store.retrySecureStorage(), isFalse);
        expect(keychain.data, isEmpty);
        expect(fallback.has('leftover_a'), isTrue);

        // 2. Manifest readable, but writing updated cleanup manifest throws ->
        //    abort BEFORE deleting fallbackFlagKey and roll back OS writes.
        fallback
          ..shouldFailOnGet = null
          ..shouldFailOnSet = (String key) =>
              key == StickyFallbackSecureStore.pendingFallbackCleanupKey;
        expect(await store.retrySecureStorage(), isFalse);
        expect(store.isUsingFallback, isTrue);
        expect(fallback.has(StickyFallbackSecureStore.fallbackFlagKey), isTrue);
        expect(keychain.data, isEmpty);

        // 3. Once manifest write succeeds, BOTH leftover_a and bucket_b are
        //    cleaned up.
        fallback.shouldFailOnSet = null;
        expect(await store.retrySecureStorage(), isTrue);
        expect(store.isUsingFallback, isFalse);
        expect(fallback.has('leftover_a'), isFalse);
        expect(fallback.has('bucket_b'), isFalse);
        expect(
          fallback.has(StickyFallbackSecureStore.pendingFallbackCleanupKey),
          isFalse,
        );
      },
    );

    test(
      'retrySecureStorage refreshes attached live Crypto GenericStore cache so '
      'live reads find merged OS topicA and subsequent write of topicC keeps '
      'topicA without restart',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        const String keyChainBucket =
            '${StoreVersions.VERSION_KEYCHAIN}//'
            '${StoreVersions.CONTEXT_KEYCHAIN}';
        final _MemoryStore fallback = _MemoryStore();
        final _FakeSecureStorage keychain = _FakeSecureStorage(
          failReads: true,
          initialData: <String, String>{
            '$prefix${StoreVersions.CONTEXT_KEYCHAIN}': jsonEncode(
              <String, dynamic>{'version': StoreVersions.VERSION_KEYCHAIN},
            ),
            '$prefix$keyChainBucket': jsonEncode(<String, dynamic>{
              'topicA': 'symkey-A',
            }),
          },
        );
        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: keychain,
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: store,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic v) => v as String,
        );
        store.attachedKeyChain = liveKeyChain;

        // Startup fails OS read; live GenericStore starts without topicA and
        // writes topicB in fallback.
        await liveKeyChain.init();
        expect(store.isUsingFallback, isTrue);
        expect(liveKeyChain.get('topicA'), isNull);
        await liveKeyChain.set('topicB', 'symkey-B');

        // OS recovers and retrySecureStorage runs on live instance.
        keychain.failReads = false;
        expect(await store.retrySecureStorage(), isTrue);
        expect(store.isUsingFallback, isFalse);

        // WITHOUT restart: live GenericStore reads BOTH topicA and topicB!
        expect(liveKeyChain.get('topicA'), 'symkey-A');
        expect(liveKeyChain.get('topicB'), 'symkey-B');

        // Subsequent live write of topicC MUST NOT drop topicA from OS storage!
        await liveKeyChain.set('topicC', 'symkey-C');
        expect(
          jsonDecode(keychain.data['$prefix$keyChainBucket']!),
          equals(<String, dynamic>{
            'topicA': 'symkey-A',
            'topicB': 'symkey-B',
            'topicC': 'symkey-C',
          }),
        );
      },
    );

    test(
      'treats SharedPreferences.remove returning false on SharedPrefsStores '
      'as failed cleanup and retries disk removal without relying on has()',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        const MethodChannel prefsChannel = MethodChannel(
          'plugins.flutter.io/shared_preferences',
        );
        final Map<String, Object> diskPrefs = <String, Object>{};
        bool failRemoveOnDisk = false;
        final List<String> removeCalls = <String>[];

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(prefsChannel, (MethodCall call) async {
              switch (call.method) {
                case 'getAll':
                case 'getAllWithParameters':
                  return Map<String, Object>.from(diskPrefs);
                case 'setString':
                  final Map<Object?, Object?> args =
                      call.arguments as Map<Object?, Object?>;
                  diskPrefs[args['key']! as String] = args['value']! as String;
                  return true;
                case 'remove':
                  final Map<Object?, Object?> args =
                      call.arguments as Map<Object?, Object?>;
                  final String key = args['key']! as String;
                  removeCalls.add(key);
                  if (failRemoveOnDisk && key.endsWith('0.3//keychain')) {
                    // Simulate Linux/Windows disk-write failure: returns false
                    // while leaving the plaintext value on disk.
                    return false;
                  }
                  diskPrefs.remove(key);
                  return true;
                case 'clear':
                case 'clearWithParameters':
                  diskPrefs.clear();
                  return true;
                default:
                  return null;
              }
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(prefsChannel, null);
        });

        final SharedPrefsStores sharedPrefsStore = SharedPrefsStores();
        await sharedPrefsStore.init();
        await sharedPrefsStore.prefs.reload();

        final _FakeSecureStorage keychain = _FakeSecureStorage(
          failWrites: true,
        );
        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: sharedPrefsStore,
          secureStorage: keychain,
        );
        await store.init();
        await store.set('0.3//keychain', <String, dynamic>{
          'topic1': 'symkey-1',
        });
        expect(store.isUsingFallback, isTrue);

        // OS recovers, but SharedPreferences.remove returns false for the
        // plaintext copy (does NOT throw!).
        keychain.failWrites = false;
        failRemoveOnDisk = true;
        expect(await store.retrySecureStorage(), isFalse);
        expect(store.isUsingFallback, isTrue);
        expect(
          diskPrefs.keys.any((String k) => k.endsWith('0.3//keychain')),
          isTrue,
        );

        // Once disk writes recover, retrying MUST invoke remove() again (even
        // if in-memory cache was cleared) and remove the disk copy.
        failRemoveOnDisk = false;
        final int removeCallsBeforeRetry = removeCalls.length;
        expect(await store.retrySecureStorage(), isTrue);
        expect(removeCalls.length, greaterThan(removeCallsBeforeRetry));
        expect(store.isUsingFallback, isFalse);
        expect(
          diskPrefs.keys.any((String k) => k.endsWith('0.3//keychain')),
          isFalse,
        );
      },
    );

    test(
      'preserves live GenericStore update and delete executed while '
      'retrySecureStorage awaits OS keychain I/O',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        const String keyChainBucket =
            '${StoreVersions.VERSION_KEYCHAIN}//'
            '${StoreVersions.CONTEXT_KEYCHAIN}';

        // 1. Live update during in-flight retry must NOT revert to stale value.
        final _MemoryStore fallback1 = _MemoryStore();
        final _FakeSecureStorage keychain1 = _FakeSecureStorage(
          failReads: true,
          initialData: <String, String>{
            '$prefix${StoreVersions.CONTEXT_KEYCHAIN}': jsonEncode(
              <String, dynamic>{'version': StoreVersions.VERSION_KEYCHAIN},
            ),
            '$prefix$keyChainBucket': jsonEncode(<String, dynamic>{
              'topicA': 'symkey-A',
            }),
          },
        );
        final StickyFallbackSecureStore store1 = StickyFallbackSecureStore(
          fallbackStorage: fallback1,
          secureStorage: keychain1,
        );
        final GenericStore<String> liveKeyChain1 = GenericStore<String>(
          storage: store1,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic v) => v as String,
        );
        store1.attachedKeyChain = liveKeyChain1;
        await liveKeyChain1.init();
        await liveKeyChain1.set('topicB', 'symkey-B1');

        final Completer<void> reachedOsWrite1 = Completer<void>();
        final Completer<void> releaseOsWrite1 = Completer<void>();
        keychain1
          ..failReads = false
          ..onBeforeWrite = (String key) async {
            if (key == '$prefix$keyChainBucket' &&
                !reachedOsWrite1.isCompleted) {
              reachedOsWrite1.complete();
              await releaseOsWrite1.future;
            }
          };

        final Future<bool> retryFuture1 = store1.retrySecureStorage();
        await reachedOsWrite1.future;
        // Mutate topicB live while retry is suspended on OS keychain I/O.
        final Future<void> liveUpdateFuture = liveKeyChain1.set(
          'topicB',
          'symkey-B2',
        );
        releaseOsWrite1.complete();

        expect(await retryFuture1, isTrue);
        await liveUpdateFuture;
        expect(liveKeyChain1.get('topicA'), 'symkey-A');
        expect(liveKeyChain1.get('topicB'), 'symkey-B2');
        expect(
          jsonDecode(keychain1.data['$prefix$keyChainBucket']!),
          equals(<String, dynamic>{
            'topicA': 'symkey-A',
            'topicB': 'symkey-B2',
          }),
        );

        // 2. Live delete during in-flight retry must NOT resurrect topicB.
        final _MemoryStore fallback2 = _MemoryStore();
        final _FakeSecureStorage keychain2 = _FakeSecureStorage(
          failReads: true,
          initialData: <String, String>{
            '$prefix${StoreVersions.CONTEXT_KEYCHAIN}': jsonEncode(
              <String, dynamic>{'version': StoreVersions.VERSION_KEYCHAIN},
            ),
            '$prefix$keyChainBucket': jsonEncode(<String, dynamic>{
              'topicA': 'symkey-A',
            }),
          },
        );
        final StickyFallbackSecureStore store2 = StickyFallbackSecureStore(
          fallbackStorage: fallback2,
          secureStorage: keychain2,
        );
        final GenericStore<String> liveKeyChain2 = GenericStore<String>(
          storage: store2,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic v) => v as String,
        );
        store2.attachedKeyChain = liveKeyChain2;
        await liveKeyChain2.init();
        await liveKeyChain2.set('topicB', 'symkey-B1');

        final Completer<void> reachedOsWrite2 = Completer<void>();
        final Completer<void> releaseOsWrite2 = Completer<void>();
        keychain2
          ..failReads = false
          ..onBeforeWrite = (String key) async {
            if (key == '$prefix$keyChainBucket' &&
                !reachedOsWrite2.isCompleted) {
              reachedOsWrite2.complete();
              await releaseOsWrite2.future;
            }
          };

        final Future<bool> retryFuture2 = store2.retrySecureStorage();
        await reachedOsWrite2.future;
        final Future<void> liveDeleteFuture = liveKeyChain2.delete('topicB');
        releaseOsWrite2.complete();

        expect(await retryFuture2, isTrue);
        await liveDeleteFuture;
        expect(liveKeyChain2.get('topicA'), 'symkey-A');
        expect(liveKeyChain2.get('topicB'), isNull);
        expect(
          jsonDecode(keychain2.data['$prefix$keyChainBucket']!),
          equals(<String, dynamic>{'topicA': 'symkey-A'}),
        );
      },
    );

    test(
      'startup recovery resuming interrupted retry verifies OS writes via '
      'readback and retains fallback copy on silent write drop',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _MemoryStore fallback = _MemoryStore();
        await fallback.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{
            'enabled': true,
            'authoritative': false,
            'keys': <String>['0.3//keychain'],
            'replacedKeys': <String>['0.3//keychain'],
          },
        );
        await fallback.set('0.3//keychain', <String, dynamic>{
          'topicB': 'fb-key-b',
        });

        // Simulate Windows silent write drop: write() returns without throwing,
        // but read() returns null because the write was not persisted.
        final _FakeSecureStorage keychain = _FakeSecureStorage()
          ..shouldSilentlyIgnoreWrite = (String key) =>
              key == '${prefix}0.3//keychain';

        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: keychain,
        );
        await store.init();

        // Must fail closed onto authoritative fallback instead of retiring
        // fallbackFlagKey and deleting the only copy.
        expect(store.isUsingFallback, isTrue);
        expect(fallback.has(StickyFallbackSecureStore.fallbackFlagKey), isTrue);
        expect(fallback.has('0.3//keychain'), isTrue);
        expect(
          store.get('0.3//keychain'),
          equals(<String, dynamic>{'topicB': 'fb-key-b'}),
        );

        // Relaunch still supplies the key from authoritative fallback.
        final StickyFallbackSecureStore relaunched = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: keychain,
        );
        await relaunched.init();
        expect(relaunched.isUsingFallback, isTrue);
        expect(
          relaunched.get('0.3//keychain'),
          equals(<String, dynamic>{'topicB': 'fb-key-b'}),
        );
      },
    );

    test(
      'startup recovery tracks plaintext cleanup with checked deletion and '
      'keeps warning active when SharedPreferences.remove returns false',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        const MethodChannel prefsChannel = MethodChannel(
          'plugins.flutter.io/shared_preferences',
        );
        final Map<String, Object> diskPrefs = <String, Object>{
          'flutter.$prefix${StickyFallbackSecureStore.fallbackFlagKey}':
              jsonEncode(<String, dynamic>{
                'enabled': true,
                'authoritative': false,
                'keys': <String>['0.3//keychain'],
                'replacedKeys': <String>['0.3//keychain'],
              }),
          'flutter.${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            'topicB': 'fb-key-b',
          }),
        };
        bool failPlaintextRemove = true;

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(prefsChannel, (MethodCall call) async {
              switch (call.method) {
                case 'getAll':
                case 'getAllWithParameters':
                  return Map<String, Object>.from(diskPrefs);
                case 'setString':
                  final Map<Object?, Object?> args =
                      call.arguments as Map<Object?, Object?>;
                  diskPrefs[args['key']! as String] = args['value']! as String;
                  return true;
                case 'remove':
                  final Map<Object?, Object?> args =
                      call.arguments as Map<Object?, Object?>;
                  final String key = args['key']! as String;
                  if (failPlaintextRemove && key.endsWith('0.3//keychain')) {
                    return false;
                  }
                  diskPrefs.remove(key);
                  return true;
                case 'clear':
                case 'clearWithParameters':
                  diskPrefs.clear();
                  return true;
                default:
                  return null;
              }
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(prefsChannel, null);
        });

        final SharedPrefsStores sharedPrefsStore = SharedPrefsStores();
        await sharedPrefsStore.init();
        await sharedPrefsStore.prefs.reload();

        final _FakeSecureStorage keychain = _FakeSecureStorage();
        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: sharedPrefsStore,
          secureStorage: keychain,
        );
        await store.init();

        // OS copy is verified, fallbackFlagKey is retired, but plaintext copy
        // failed removal so cleanup manifest & warning MUST stay active!
        expect(
          jsonDecode(keychain.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{'topicB': 'fb-key-b'}),
        );
        expect(store.isUsingFallback, isTrue);
        expect(
          diskPrefs.keys.any(
            (String k) =>
                k.endsWith(StickyFallbackSecureStore.pendingFallbackCleanupKey),
          ),
          isTrue,
        );
        expect(
          diskPrefs.keys.any((String k) => k.endsWith('0.3//keychain')),
          isTrue,
        );

        // Once disk removal succeeds, retrySecureStorage finishes cleanup.
        failPlaintextRemove = false;
        expect(await store.retrySecureStorage(), isTrue);
        expect(store.isUsingFallback, isFalse);
        expect(
          diskPrefs.keys.any((String k) => k.endsWith('0.3//keychain')),
          isFalse,
        );
        expect(
          diskPrefs.keys.any(
            (String k) =>
                k.endsWith(StickyFallbackSecureStore.pendingFallbackCleanupKey),
          ),
          isFalse,
        );
      },
    );

    test(
      'preserves verified OS copy and fallback marker on Linux when removing '
      'fallbackFlagKey returns false',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        const MethodChannel prefsChannel = MethodChannel(
          'plugins.flutter.io/shared_preferences',
        );
        // Simulate Linux shared_preferences_linux behavior: in-memory plugin
        // cache mutates BEFORE disk flush; a failed remove returns false
        // leaving the key removed from pluginCache, and a subsequent
        // successful write flushes the whole pluginCache to disk!
        final Map<String, Object> diskPrefs = <String, Object>{};
        final Map<String, Object> linuxPluginCache = <String, Object>{};
        bool failFlagRemove = false;
        bool failFlagSet = false;

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(prefsChannel, (MethodCall call) async {
              switch (call.method) {
                case 'getAll':
                case 'getAllWithParameters':
                  // On Linux, reload reads the plugin's in-memory cache once
                  // populated, not a fresh disk image.
                  if (linuxPluginCache.isEmpty && diskPrefs.isNotEmpty) {
                    linuxPluginCache.addAll(diskPrefs);
                  }
                  return Map<String, Object>.from(linuxPluginCache);
                case 'setString':
                  final Map<Object?, Object?> args =
                      call.arguments as Map<Object?, Object?>;
                  final String key = args['key']! as String;
                  final String value = args['value']! as String;
                  if (failFlagSet &&
                      key.endsWith(StickyFallbackSecureStore.fallbackFlagKey)) {
                    return false;
                  }
                  linuxPluginCache[key] = value;
                  // Flush whole Linux plugin cache to disk.
                  diskPrefs
                    ..clear()
                    ..addAll(linuxPluginCache);
                  return true;
                case 'remove':
                  final Map<Object?, Object?> args =
                      call.arguments as Map<Object?, Object?>;
                  final String key = args['key']! as String;
                  // Evict from Linux cache BEFORE attempting disk flush.
                  linuxPluginCache.remove(key);
                  if (failFlagRemove &&
                      key.endsWith(StickyFallbackSecureStore.fallbackFlagKey)) {
                    return false;
                  }
                  diskPrefs
                    ..clear()
                    ..addAll(linuxPluginCache);
                  return true;
                case 'clear':
                case 'clearWithParameters':
                  linuxPluginCache.clear();
                  diskPrefs.clear();
                  return true;
                default:
                  return null;
              }
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(prefsChannel, null);
        });

        // Case A: Both remove(flag) and restore setString(flag) return false ->
        // verified OS copy MUST NOT be rolled back and cleanup manifest MUST
        // NOT be rewritten (which would flush missing flag to disk!).
        final SharedPrefsStores prefsA = SharedPrefsStores();
        await prefsA.init();
        await prefsA.prefs.reload();
        final _FakeSecureStorage keychainA = _FakeSecureStorage(
          failWrites: true,
        );
        final StickyFallbackSecureStore storeA = StickyFallbackSecureStore(
          fallbackStorage: prefsA,
          secureStorage: keychainA,
        );
        await storeA.init();
        await storeA.set('0.3//keychain', <String, dynamic>{
          'topicOnlyFb': 'secret-a',
        });

        keychainA.failWrites = false;
        failFlagRemove = true;
        failFlagSet = true;
        expect(await storeA.retrySecureStorage(), isFalse);
        expect(storeA.isUsingFallback, isTrue);
        // Verified OS copy preserved (NOT rolled back) AND disk still has flag.
        expect(
          jsonDecode(keychainA.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{'topicOnlyFb': 'secret-a'}),
        );
        expect(
          diskPrefs.keys.any(
            (String k) =>
                k.endsWith(StickyFallbackSecureStore.fallbackFlagKey),
          ),
          isTrue,
        );

        // Case B: remove(flag) returns false (evicting from Linux cache), while
        // restore setString(flag) succeeds -> fallback authority is durably
        // restored in Linux cache & disk BEFORE rollback/cleanup-manifest ops.
        linuxPluginCache.clear();
        diskPrefs.clear();
        failFlagRemove = false;
        failFlagSet = false;
        final SharedPrefsStores prefsB = SharedPrefsStores();
        await prefsB.init();
        await prefsB.prefs.reload();
        final _FakeSecureStorage keychainB = _FakeSecureStorage(
          failWrites: true,
        );
        final StickyFallbackSecureStore storeB = StickyFallbackSecureStore(
          fallbackStorage: prefsB,
          secureStorage: keychainB,
        );
        await storeB.init();
        await storeB.set('0.3//keychain', <String, dynamic>{
          'topicOnlyFb': 'secret-b',
        });

        keychainB.failWrites = false;
        failFlagRemove = true;
        failFlagSet = false;
        expect(await storeB.retrySecureStorage(), isFalse);
        // Flag MUST still be present on disk even after cleanup manifest op!
        expect(
          diskPrefs.keys.any(
            (String k) =>
                k.endsWith(StickyFallbackSecureStore.fallbackFlagKey),
          ),
          isTrue,
        );

        // Cold restart reading fresh diskPrefs MUST still restore topicOnlyFb!
        linuxPluginCache.clear();
        failFlagRemove = false;
        final SharedPrefsStores prefsB2 = SharedPrefsStores();
        await prefsB2.init();
        await prefsB2.prefs.reload();
        final StickyFallbackSecureStore relaunchedB = StickyFallbackSecureStore(
          fallbackStorage: prefsB2,
          secureStorage: keychainB,
        );
        await relaunchedB.init();
        expect(
          relaunchedB.get('0.3//keychain'),
          equals(<String, dynamic>{'topicOnlyFb': 'secret-b'}),
        );
      },
    );

    test(
      'unreadable pending cleanup manifest at startup keeps store initialized, '
      'warning banner active, and Retry OS Keychain reachable',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _MemoryStore fallback = _MemoryStore();
        await fallback.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{
            'enabled': true,
            'authoritative': false,
            'keys': <String>['0.3//keychain'],
          },
        );
        await fallback.set('0.3//keychain', <String, dynamic>{
          'topicB': 'fb-b',
        });
        await fallback.set(
          StickyFallbackSecureStore.pendingFallbackCleanupKey,
          <String, dynamic>{
            'keys': <String>['leftover_key'],
          },
        );
        await fallback.set('leftover_key', <String, dynamic>{'x': 1});
        fallback.shouldFailOnGet = (String key) =>
            key == StickyFallbackSecureStore.pendingFallbackCleanupKey;

        final _FakeSecureStorage keychain = _FakeSecureStorage(
          initialData: <String, String>{
            '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
              'topicA': 'os-a',
            }),
            '${prefix}os_only_seed': jsonEncode(<String, dynamic>{
              'seed': 'keep-seed',
            }),
          },
        );

        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: keychain,
        );
        // Must NOT throw and leave store uninitialized, and MUST expose the
        // complete reconciled keychain (topicA + topicB + os_only_seed) without
        // adding OS-only entries to fallback ownership.
        await store.init();
        expect(store.isUsingFallback, isTrue);
        expect(store.isUsingFallbackListenable.value, isTrue);
        expect(
          store.get('0.3//keychain'),
          equals(<String, dynamic>{'topicA': 'os-a', 'topicB': 'fb-b'}),
        );
        expect(
          store.get('os_only_seed'),
          equals(<String, dynamic>{'seed': 'keep-seed'}),
        );
        expect(fallback.has('os_only_seed'), isFalse);
        expect(fallback.has('leftover_key'), isTrue);
        expect(
          fallback.has(StickyFallbackSecureStore.pendingFallbackCleanupKey),
          isTrue,
        );

        // Once the manifest becomes readable, Retry OS Keychain completes
        // reconciliation and cleans up both fallback copies while preserving
        // os_only_seed in OS keychain.
        fallback.shouldFailOnGet = null;
        expect(await store.retrySecureStorage(), isTrue);
        expect(store.isUsingFallback, isFalse);
        expect(
          store.get('0.3//keychain'),
          equals(<String, dynamic>{'topicA': 'os-a', 'topicB': 'fb-b'}),
        );
        expect(
          store.get('os_only_seed'),
          equals(<String, dynamic>{'seed': 'keep-seed'}),
        );
        expect(fallback.has('leftover_key'), isFalse);
        expect(fallback.has('0.3//keychain'), isFalse);
      },
    );

    test(
      'startup merge persists write-ahead subkey ownership before OS write so '
      'a later fallback update overrides provisional startup value without '
      'overwriting existing OS keys',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _MemoryStore fallback = _MemoryStore();
        final _FakeSecureStorage keychain = _FakeSecureStorage(
          failReads: true,
          initialData: <String, String>{
            '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
              'topicA': 'os-a1',
            }),
          },
        );

        // Launch 1: keychain unreadable -> fallback writes topicB=b1.
        final StickyFallbackSecureStore launch1 = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: keychain,
        );
        await launch1.init();
        await launch1.set('0.3//keychain', <String, dynamic>{'topicB': 'b1'});

        // Launch 2: keychain readable -> startup merges {topicA: os-a1,
        // topicB: b1} to OS, then persisting cleanup manifest fails BEFORE
        // fallbackFlagKey is retired.
        keychain.failReads = false;
        fallback.shouldFailOnSet = (String key) =>
            key == StickyFallbackSecureStore.pendingFallbackCleanupKey;
        final StickyFallbackSecureStore launch2 = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: keychain,
        );
        await expectLater(launch2.init(), throwsStateError);
        expect(
          jsonDecode(keychain.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{'topicA': 'os-a1', 'topicB': 'b1'}),
        );
        expect(fallback.has(StickyFallbackSecureStore.fallbackFlagKey), isTrue);

        // Launch 3: keychain unreadable again -> user updates topicB=b2 in
        // fallback storage.
        fallback.shouldFailOnSet = null;
        keychain.failReads = true;
        final StickyFallbackSecureStore launch3 = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: keychain,
        );
        await launch3.init();
        await launch3.set('0.3//keychain', <String, dynamic>{'topicB': 'b2'});

        // Next recovery MUST keep topicA=os-a1 and update topicB=b2!
        keychain.failReads = false;
        expect(await launch3.retrySecureStorage(), isTrue);
        expect(
          jsonDecode(keychain.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{'topicA': 'os-a1', 'topicB': 'b2'}),
        );
        expect(
          launch3.get('0.3//keychain'),
          equals(<String, dynamic>{'topicA': 'os-a1', 'topicB': 'b2'}),
        );
      },
    );

    test(
      'retrying init on the same instance after verified reset deletion and '
      'failed flag removal discards stale OS entries from _map',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        const MethodChannel prefsChannel = MethodChannel(
          'plugins.flutter.io/shared_preferences',
        );
        final Map<String, Object> diskPrefs = <String, Object>{
          'flutter.$prefix${StickyFallbackSecureStore.fallbackFlagKey}':
              jsonEncode(<String, dynamic>{
                'enabled': true,
                'authoritative': false,
                'keys': <String>[],
                'clearedAll': true,
              }),
        };
        final Map<String, Object> linuxPluginCache = <String, Object>{
          ...diskPrefs,
        };
        bool failFlagRemove = true;

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(prefsChannel, (MethodCall call) async {
              switch (call.method) {
                case 'getAll':
                case 'getAllWithParameters':
                  return Map<String, Object>.from(linuxPluginCache);
                case 'setString':
                  final Map<Object?, Object?> args =
                      call.arguments as Map<Object?, Object?>;
                  linuxPluginCache[args['key']! as String] =
                      args['value']! as String;
                  diskPrefs
                    ..clear()
                    ..addAll(linuxPluginCache);
                  return true;
                case 'remove':
                  final Map<Object?, Object?> args =
                      call.arguments as Map<Object?, Object?>;
                  final String key = args['key']! as String;
                  linuxPluginCache.remove(key);
                  if (failFlagRemove &&
                      key.endsWith(StickyFallbackSecureStore.fallbackFlagKey)) {
                    return false;
                  }
                  diskPrefs
                    ..clear()
                    ..addAll(linuxPluginCache);
                  return true;
                case 'clear':
                case 'clearWithParameters':
                  linuxPluginCache.clear();
                  diskPrefs.clear();
                  return true;
                default:
                  return null;
              }
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(prefsChannel, null);
        });

        final SharedPrefsStores prefs = SharedPrefsStores();
        await prefs.init();
        await prefs.prefs.reload();
        final _FakeSecureStorage keychain = _FakeSecureStorage(
          initialData: <String, String>{
            '${prefix}deleted_bucket': jsonEncode(<String, dynamic>{'v': 1}),
          },
        );

        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: prefs,
          secureStorage: keychain,
        );
        // Attempt 1: deletes deleted_bucket in OS keychain, then flag remove
        // returns false on Linux (evicting flag from Linux plugin cache while
        // leaving clearedAll on diskPrefs).
        await expectLater(store.init(), throwsStateError);
        expect(keychain.data.containsKey('${prefix}deleted_bucket'), isFalse);

        // Attempt 2 while flag removal STILL fails: must refuse to initialize
        // or accept new OS writes even though the flag is absent from cache!
        await expectLater(store.init(), throwsStateError);

        // Attempt 3 once disk removal recovers: durably retires clearedAll from
        // diskPrefs and rebuilds _map from fresh readAll() so deleted_bucket
        // cannot remain readable.
        failFlagRemove = false;
        await store.init();
        expect(store.has('deleted_bucket'), isFalse);
        expect(store.get('deleted_bucket'), isNull);
        expect(
          diskPrefs.keys.any(
            (String k) =>
                k.endsWith(StickyFallbackSecureStore.fallbackFlagKey),
          ),
          isFalse,
        );

        // Write a new OS key without touching preferences and verify it
        // survives a cold restart reading fresh diskPrefs.
        await store.set('post_recovery_key', <String, dynamic>{'v': 99});
        linuxPluginCache
          ..clear()
          ..addAll(diskPrefs);
        final SharedPrefsStores coldPrefs = SharedPrefsStores();
        await coldPrefs.init();
        await coldPrefs.prefs.reload();
        final StickyFallbackSecureStore coldStore = StickyFallbackSecureStore(
          fallbackStorage: coldPrefs,
          secureStorage: keychain,
        );
        await coldStore.init();
        expect(
          coldStore.get('post_recovery_key'),
          equals(<String, dynamic>{'v': 99}),
        );
      },
    );

    test(
      'tracks failed fallback migration copies on Linux until cleanup succeeds '
      'and avoids caching transport keys when pre-write manifest fails',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        const MethodChannel prefsChannel = MethodChannel(
          'plugins.flutter.io/shared_preferences',
        );
        final Map<String, Object> diskPrefs = <String, Object>{};
        final Map<String, Object> linuxPluginCache = <String, Object>{};
        bool failAllSets = false;
        bool failKeychainSet = false;
        bool failKeychainRemove = false;

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(prefsChannel, (MethodCall call) async {
              switch (call.method) {
                case 'getAll':
                case 'getAllWithParameters':
                  if (linuxPluginCache.isEmpty && diskPrefs.isNotEmpty) {
                    linuxPluginCache.addAll(diskPrefs);
                  }
                  return Map<String, Object>.from(linuxPluginCache);
                case 'setString':
                  final Map<Object?, Object?> args =
                      call.arguments as Map<Object?, Object?>;
                  final String key = args['key']! as String;
                  final String value = args['value']! as String;
                  // Linux caches BEFORE attempting disk flush.
                  linuxPluginCache[key] = value;
                  if (failAllSets ||
                      (failKeychainSet && key.endsWith('0.3//keychain'))) {
                    return false;
                  }
                  diskPrefs
                    ..clear()
                    ..addAll(linuxPluginCache);
                  return true;
                case 'remove':
                  final Map<Object?, Object?> args =
                      call.arguments as Map<Object?, Object?>;
                  final String key = args['key']! as String;
                  linuxPluginCache.remove(key);
                  if (failKeychainRemove && key.endsWith('0.3//keychain')) {
                    return false;
                  }
                  diskPrefs
                    ..clear()
                    ..addAll(linuxPluginCache);
                  return true;
                case 'clear':
                case 'clearWithParameters':
                  linuxPluginCache.clear();
                  diskPrefs.clear();
                  return true;
                default:
                  return null;
              }
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(prefsChannel, null);
        });

        // Case A: Disk already failing on pre-write cleanup manifest ->
        // transport key is NEVER written to SharedPreferences or plugin cache.
        final SharedPrefsStores prefsA = SharedPrefsStores();
        await prefsA.init();
        await prefsA.prefs.reload();
        final StickyFallbackSecureStore storeA = StickyFallbackSecureStore(
          fallbackStorage: prefsA,
          secureStorage: _FakeSecureStorage(failWrites: true),
        );
        await storeA.init();
        failAllSets = true;
        await expectLater(
          storeA.set('0.3//keychain', <String, dynamic>{'t': 'secret-a'}),
          throwsStateError,
        );
        expect(
          linuxPluginCache.keys.any((String k) => k.endsWith('0.3//keychain')),
          isFalse,
        );

        // Case B: Pre-write manifest succeeds, then copying 0.3//keychain
        // caches the key on Linux and fails disk write AND rollback remove
        // returns false -> store MUST keep isUsingFallback true and track the
        // key until cleanup succeeds.
        failAllSets = false;
        linuxPluginCache.clear();
        diskPrefs.clear();
        final SharedPrefsStores prefsB = SharedPrefsStores();
        await prefsB.init();
        await prefsB.prefs.reload();
        final _FakeSecureStorage keychainB = _FakeSecureStorage(
          failWrites: true,
        );
        final StickyFallbackSecureStore storeB = StickyFallbackSecureStore(
          fallbackStorage: prefsB,
          secureStorage: keychainB,
        );
        await storeB.init();
        failKeychainSet = true;
        failKeychainRemove = true;
        await expectLater(
          storeB.set('0.3//keychain', <String, dynamic>{'t': 'secret-b'}),
          throwsStateError,
        );
        expect(storeB.isUsingFallback, isTrue);
        expect(
          diskPrefs.keys.any(
            (String k) =>
                k.endsWith(StickyFallbackSecureStore.pendingFallbackCleanupKey),
          ),
          isTrue,
        );

        // Simulate an unrelated core prefs write flushing disk while remove
        // still fails: retrySecureStorage MUST return false (NOT report clean
        // secure mode!).
        keychainB.failWrites = false;
        expect(await storeB.retrySecureStorage(), isFalse);
        expect(storeB.isUsingFallback, isTrue);

        // Once disk removal succeeds, retry cleans up and reports secure mode.
        failKeychainSet = false;
        failKeychainRemove = false;
        expect(await storeB.retrySecureStorage(), isTrue);
        expect(storeB.isUsingFallback, isFalse);
        expect(
          diskPrefs.keys.any((String k) => k.endsWith('0.3//keychain')),
          isFalse,
        );
        expect(
          diskPrefs.keys.any(
            (String k) =>
                k.endsWith(StickyFallbackSecureStore.pendingFallbackCleanupKey),
          ),
          isFalse,
        );
        expect(keychainB.data.containsKey('${prefix}0.3//keychain'), isFalse);
      },
    );

    test(
      'tracks new plaintext fallback bucket in cleanup manifest before writing '
      'payload so a failed marker update still cleans up after restart',
      () async {
        final _MemoryStore fallback = _MemoryStore();
        final _FakeSecureStorage keychain = _FakeSecureStorage(failReads: true);
        final StickyFallbackSecureStore launch1 = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: keychain,
        );
        await launch1.init();
        await launch1.set('bucket_a', <String, dynamic>{'a': 1});

        // Payload write for bucket_b succeeds, then fallbackFlagKey update
        // throws: pendingFallbackCleanupKey must already track bucket_b!
        fallback.shouldFailOnSet = (String key) =>
            key == StickyFallbackSecureStore.fallbackFlagKey;
        await expectLater(
          launch1.set('bucket_b', <String, dynamic>{'b': 2}),
          throwsStateError,
        );
        expect(fallback.has('bucket_b'), isTrue);
        expect(
          fallback.has(StickyFallbackSecureStore.pendingFallbackCleanupKey),
          isTrue,
        );

        // After restart and OS recovery, retry deletes BOTH bucket_a and
        // orphaned bucket_b before clearing the warning.
        fallback.shouldFailOnSet = null;
        keychain.failReads = false;
        final StickyFallbackSecureStore launch2 = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: keychain,
        );
        await launch2.init();
        expect(await launch2.retrySecureStorage(), isTrue);
        expect(launch2.isUsingFallback, isFalse);
        expect(fallback.has('bucket_a'), isFalse);
        expect(fallback.has('bucket_b'), isFalse);
      },
    );

    test(
      'rejects malformed non-list cleanup manifests on both startup and '
      'explicit retry without discarding tracked state',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _MemoryStore fallback = _MemoryStore();
        await fallback.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{
            'enabled': true,
            'authoritative': false,
            'keys': <String>['0.3//keychain'],
          },
        );
        await fallback.set('0.3//keychain', <String, dynamic>{
          'topicB': 'fb-b',
        });
        await fallback.set(
          StickyFallbackSecureStore.pendingFallbackCleanupKey,
          <String, dynamic>{'keys': 'malformed-not-a-list'},
        );
        await fallback.set('leftover_key', <String, dynamic>{'secret': '1'});

        final _FakeSecureStorage keychain = _FakeSecureStorage(
          initialData: <String, String>{
            '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
              'topicA': 'os-a',
            }),
          },
        );

        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: keychain,
        );
        await store.init();
        expect(store.isUsingFallback, isTrue);
        expect(
          store.get('0.3//keychain'),
          equals(<String, dynamic>{'topicA': 'os-a', 'topicB': 'fb-b'}),
        );

        // Explicit retry MUST also reject the malformed manifest and preserve
        // both the manifest and leftover_key.
        expect(await store.retrySecureStorage(), isFalse);
        expect(store.isUsingFallback, isTrue);
        expect(fallback.has('leftover_key'), isTrue);
        expect(
          fallback.get(StickyFallbackSecureStore.pendingFallbackCleanupKey),
          equals(<String, dynamic>{'keys': 'malformed-not-a-list'}),
        );
      },
    );

    test(
      'keeps store initialized and Retry OS Keychain reachable when startup '
      'cannot persist write-ahead merge intent while OS keychain is writable',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _MemoryStore fallback = _MemoryStore();
        await fallback.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{
            'enabled': true,
            'authoritative': false,
            'keys': <String>['0.3//keychain'],
          },
        );
        await fallback.set('0.3//keychain', <String, dynamic>{
          'topicB': 'fb-b',
        });
        fallback.shouldFailOnSet = (String key) =>
            key == StickyFallbackSecureStore.fallbackFlagKey;

        final _FakeSecureStorage keychain = _FakeSecureStorage(
          initialData: <String, String>{
            '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
              'topicA': 'os-a',
            }),
          },
        );

        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: keychain,
        );
        // Must NOT throw or write topicB to OS keychain without write-ahead
        // barrier, and MUST keep full read view + Retry OS Keychain reachable.
        await store.init();
        expect(store.isUsingFallback, isTrue);
        expect(
          store.get('0.3//keychain'),
          equals(<String, dynamic>{'topicA': 'os-a', 'topicB': 'fb-b'}),
        );
        expect(
          jsonDecode(keychain.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{'topicA': 'os-a'}),
        );

        // Once flag writes recover, Retry OS Keychain completes migration.
        fallback.shouldFailOnSet = null;
        expect(await store.retrySecureStorage(), isTrue);
        expect(store.isUsingFallback, isFalse);
        expect(
          jsonDecode(keychain.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{'topicA': 'os-a', 'topicB': 'fb-b'}),
        );
      },
    );

    test(
      'preserves staged fallback copies during rollback if authoritative '
      'marker write and cleanup fail on Linux so a flush cannot orphan keys',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        const MethodChannel prefsChannel = MethodChannel(
          'plugins.flutter.io/shared_preferences',
        );
        final Map<String, Object> diskPrefs = <String, Object>{};
        final Map<String, Object> linuxPluginCache = <String, Object>{};
        bool failFlagSet = false;
        bool failFlagRemove = false;

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(prefsChannel, (MethodCall call) async {
              switch (call.method) {
                case 'getAll':
                case 'getAllWithParameters':
                  if (linuxPluginCache.isEmpty && diskPrefs.isNotEmpty) {
                    linuxPluginCache.addAll(diskPrefs);
                  }
                  return Map<String, Object>.from(linuxPluginCache);
                case 'setString':
                  final Map<Object?, Object?> args =
                      call.arguments as Map<Object?, Object?>;
                  final String key = args['key']! as String;
                  final String value = args['value']! as String;
                  linuxPluginCache[key] = value;
                  if (failFlagSet &&
                      key.endsWith(StickyFallbackSecureStore.fallbackFlagKey)) {
                    return false;
                  }
                  diskPrefs
                    ..clear()
                    ..addAll(linuxPluginCache);
                  return true;
                case 'remove':
                  final Map<Object?, Object?> args =
                      call.arguments as Map<Object?, Object?>;
                  final String key = args['key']! as String;
                  linuxPluginCache.remove(key);
                  if (failFlagRemove &&
                      key.endsWith(StickyFallbackSecureStore.fallbackFlagKey)) {
                    return false;
                  }
                  diskPrefs
                    ..clear()
                    ..addAll(linuxPluginCache);
                  return true;
                case 'clear':
                case 'clearWithParameters':
                  linuxPluginCache.clear();
                  diskPrefs.clear();
                  return true;
                default:
                  return null;
              }
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(prefsChannel, null);
        });

        final SharedPrefsStores prefs = SharedPrefsStores();
        await prefs.init();
        await prefs.prefs.reload();
        final _FakeSecureStorage keychain = _FakeSecureStorage(
          initialData: <String, String>{
            '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
              'topicA': 'os-a',
            }),
          },
        );
        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: prefs,
          secureStorage: keychain,
        );
        await store.init();

        // OS write fails -> migration stages 0.3//keychain, then writing
        // authoritative fallbackFlagKey adds it to linuxPluginCache and returns
        // false, AND removing fallbackFlagKey also returns false.
        keychain.failWrites = true;
        failFlagSet = true;
        failFlagRemove = true;
        await expectLater(
          store.set('0.3//keychain', <String, dynamic>{
            'topicA': 'os-a',
            'topicB': 'fb-b',
          }),
          throwsStateError,
        );

        // Rollback MUST NOT delete staged 0.3//keychain while marker authority
        // is unresolved (otherwise deleting 0.3//keychain would flush the
        // failed authoritative marker to disk pointing at a deleted bucket!).
        expect(store.isUsingFallback, isTrue);
        expect(
          diskPrefs.keys.any((String k) => k.endsWith('0.3//keychain')),
          isTrue,
        );

        // Once disk recovers, retry resolves marker authority FIRST and then
        // removes staged copies cleanly while preserving OS topicA.
        keychain.failWrites = false;
        failFlagSet = false;
        failFlagRemove = false;
        expect(await store.retrySecureStorage(), isTrue);
        expect(store.isUsingFallback, isFalse);
        expect(
          diskPrefs.keys.any(
            (String k) =>
                k.endsWith(StickyFallbackSecureStore.fallbackFlagKey),
          ),
          isFalse,
        );
        expect(
          diskPrefs.keys.any((String k) => k.endsWith('0.3//keychain')),
          isFalse,
        );
        expect(
          jsonDecode(keychain.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{'topicA': 'os-a'}),
        );
      },
    );
  });

  group('MacOsKeychainFallbackSecureStorage', () {
    test(
      'probes Data Protection Keychain once on macOS, falls back to scoped '
      'legacy login Keychain on -34018, and reloads keys across cold restarts',
      () async {
        final _MacOsTierFakeStorage darwinFake = _MacOsTierFakeStorage(
          dpkEntitled: false,
        );
        final _MemoryStore fallback = _MemoryStore();

        // Launch 1: ad-hoc macOS build hits -34018 on DPK probe, transparently
        // selects scoped legacy login Keychain without entering fallback store.
        final MacOsKeychainFallbackSecureStorage macStorage1 =
            MacOsKeychainFallbackSecureStorage(
              delegate: darwinFake,
              isMacOsOverride: true,
            );
        final StickyFallbackSecureStore launch1 = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: macStorage1,
        );

        await launch1.init();
        expect(macStorage1.isUsingLegacyLoginKeychain, isTrue);
        expect(macStorage1.isUsingDataProtectionKeychain, isFalse);
        expect(launch1.isUsingFallback, isFalse);

        await launch1.set('0.3//keychain', <String, dynamic>{
          'topic1': 'sym-key-1',
        });
        await launch1.set('keychain', <String, dynamic>{
          'pub1': 'priv-key-1',
        });

        expect(launch1.isUsingFallback, isFalse);
        expect(
          fallback.has(StickyFallbackSecureStore.fallbackFlagKey),
          isFalse,
        );
        expect(darwinFake.dataProtectionEntries, isEmpty);
        expect(
          darwinFake
              .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                  .macOsServiceName]?['${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain'],
          isNotNull,
        );
        expect(darwinFake.dpkWriteAttempts, equals(1));

        // Launch 2 (cold restart): new adapter probes DPK once -> -34018 ->
        // reads Launch 1 keys from scoped legacy login Keychain (never empty).
        final MacOsKeychainFallbackSecureStorage macStorage2 =
            MacOsKeychainFallbackSecureStorage(
              delegate: darwinFake,
              isMacOsOverride: true,
            );
        final StickyFallbackSecureStore launch2 = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: macStorage2,
        );

        await launch2.init();
        expect(macStorage2.isUsingLegacyLoginKeychain, isTrue);
        expect(launch2.isUsingFallback, isFalse);
        expect(
          launch2.get('0.3//keychain'),
          equals(<String, dynamic>{'topic1': 'sym-key-1'}),
        );
        expect(
          launch2.get('keychain'),
          equals(<String, dynamic>{'pub1': 'priv-key-1'}),
        );
      },
    );

    test(
      'uses Data Protection Keychain exclusively when signed/entitled, '
      'preserves existing default DPK service namespace on upgrade, and '
      'cleans up probe key outside CORE_STORAGE_PREFIX',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _MacOsTierFakeStorage darwinFake = _MacOsTierFakeStorage(
          dpkEntitled: true,
        );
        // Simulate pre-existing Data Protection Keychain entry written by an
        // earlier release using FlutterSecureStorage's default macOS namespace.
        darwinFake.dataProtectionEntries[AppleOptions.defaultAccountName] =
            <String, String>{
              '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
                'upgraded-topic': 'existing-dpk-secret',
              }),
            };
        final _MemoryStore fallback = _MemoryStore();
        final MacOsKeychainFallbackSecureStorage macStorage =
            MacOsKeychainFallbackSecureStorage(
              delegate: darwinFake,
              isMacOsOverride: true,
            );
        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: macStorage,
        );

        await store.init();
        expect(macStorage.isUsingDataProtectionKeychain, isTrue);
        expect(macStorage.isUsingLegacyLoginKeychain, isFalse);
        expect(store.isUsingFallback, isFalse);
        expect(
          store.get('0.3//keychain'),
          equals(<String, dynamic>{'upgraded-topic': 'existing-dpk-secret'}),
        );

        await store.set('0.3//keychain', <String, dynamic>{
          'upgraded-topic': 'existing-dpk-secret',
          'topic1': 'dpk-secret',
        });

        final Map<String, String>? dpkBucket =
            darwinFake.dataProtectionEntries[AppleOptions.defaultAccountName];
        expect(
          dpkBucket?[MacOsKeychainFallbackSecureStorage.dataProtectionProbeKey],
          isNull,
        );
        expect(dpkBucket?['${prefix}0.3//keychain'], isNotNull);
        expect(
          darwinFake.dataProtectionEntries.containsKey(
            MacOsKeychainFallbackSecureStorage.macOsServiceName,
          ),
          isFalse,
        );
        expect(darwinFake.legacyLoginEntries, isEmpty);
      },
    );

    test(
      'does not downgrade to legacy login Keychain on non-entitlement macOS '
      'keychain errors and re-probes cleanly once unlocked',
      () async {
        final _MacOsTierFakeStorage darwinFake = _MacOsTierFakeStorage(
          dpkEntitled: true,
          dpkErrorOverride: PlatformException(
            code: 'Unexpected security result code',
            message: 'Code: -25308, Message: User interaction is not allowed.',
            details: -25308,
          ),
        );
        final _MemoryStore fallback = _MemoryStore();
        final MacOsKeychainFallbackSecureStorage macStorage =
            MacOsKeychainFallbackSecureStorage(
              delegate: darwinFake,
              isMacOsOverride: true,
            );
        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: macStorage,
        );

        await store.init();
        expect(store.isUsingFallback, isTrue);
        expect(macStorage.isUsingLegacyLoginKeychain, isFalse);
        expect(macStorage.isUsingDataProtectionKeychain, isFalse);

        // Keychain unlocks -> retry re-probes and lands on Data Protection
        // tier.
        darwinFake.dpkErrorOverride = null;
        expect(await store.retrySecureStorage(), isTrue);
        expect(store.isUsingFallback, isFalse);
        expect(macStorage.isUsingDataProtectionKeychain, isTrue);
        expect(macStorage.isUsingLegacyLoginKeychain, isFalse);
      },
    );

    test(
      'handles flutter_secure_storage_darwin legacy absent-key delete -34018 '
      'idempotently while failing closed if the entry still exists, and '
      'recovers duplicate-item (-25299) overwrites and containsKey -34018',
      () async {
        final _MacOsTierFakeStorage darwinFake = _MacOsTierFakeStorage(
          dpkEntitled: false,
          simulateLegacyContainsKeyMinus34018: true,
          simulateLegacyDuplicateOnOverwrite: true,
        );
        final MacOsKeychainFallbackSecureStorage macStorage =
            MacOsKeychainFallbackSecureStorage(
              delegate: darwinFake,
              isMacOsOverride: true,
            );

        // Deleting a non-existent key succeeds idempotently despite -34018.
        await macStorage.delete(key: 'wc@2:core:absent_key');
        expect(macStorage.isUsingLegacyLoginKeychain, isTrue);

        // Write + overwrite (triggers -25299 -> delete & re-add) + containsKey.
        await macStorage.write(key: 'wc@2:core:k1', value: '{"v":1}');
        expect(await macStorage.containsKey(key: 'wc@2:core:k1'), isTrue);
        expect(await macStorage.containsKey(key: 'wc@2:core:missing'), isFalse);

        await macStorage.write(key: 'wc@2:core:k1', value: '{"v":2}');
        expect(await macStorage.read(key: 'wc@2:core:k1'), equals('{"v":2}'));

        // If delete throws -34018 while the key STILL exists, it MUST rethrow.
        darwinFake.failLegacyDeleteEvenWhenPresentWithMinus34018 = true;
        await expectLater(
          macStorage.delete(key: 'wc@2:core:k1'),
          throwsA(isA<PlatformException>()),
        );
        expect(await macStorage.read(key: 'wc@2:core:k1'), equals('{"v":2}'));

        // Writing null delegates through delete() and removes cleanly once
        // delete succeeds.
        darwinFake.failLegacyDeleteEvenWhenPresentWithMinus34018 = false;
        await macStorage.write(key: 'wc@2:core:k1', value: null);
        expect(await macStorage.read(key: 'wc@2:core:k1'), isNull);
      },
    );

    test(
      'migrates pre-existing authoritative:true macOS fallback marker into '
      'scoped legacy login Keychain on retrySecureStorage while keeping init '
      'sticky-forever',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _MemoryStore fallback = _MemoryStore();
        await fallback.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{
            'enabled': true,
            'authoritative': true,
            'keys': <String>['0.3//keychain', 'keychain'],
          },
        );
        await fallback.set('0.3//keychain', <String, dynamic>{
          'session-topic': 'secret-session-sym-key',
        });
        await fallback.set('keychain', <String, dynamic>{
          'version': StoreVersions.VERSION_KEYCHAIN,
        });

        final _MacOsTierFakeStorage darwinFake = _MacOsTierFakeStorage(
          dpkEntitled: false,
        );
        final MacOsKeychainFallbackSecureStorage macStorage =
            MacOsKeychainFallbackSecureStorage(
              delegate: darwinFake,
              isMacOsOverride: true,
            );
        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: macStorage,
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: store,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        store.attachedKeyChain = liveKeyChain;

        // init() MUST stay strictly sticky-forever on authoritative markers
        // (preserving Bend wc_crash_safety laws).
        await store.init();
        await liveKeyChain.init();
        expect(store.isUsingFallback, isTrue);
        expect(
          liveKeyChain.get('session-topic'),
          equals('secret-session-sym-key'),
        );

        // retrySecureStorage() probes DPK -> -34018 -> binds legacy login
        // Keychain, migrates all entries, deletes plaintext copies & marker,
        // and preserves liveKeyChain entries.
        expect(await store.retrySecureStorage(), isTrue);
        expect(store.isUsingFallback, isFalse);
        expect(macStorage.isUsingLegacyLoginKeychain, isTrue);
        expect(
          fallback.has(StickyFallbackSecureStore.fallbackFlagKey),
          isFalse,
        );
        expect(
          fallback.has(StickyFallbackSecureStore.pendingFallbackCleanupKey),
          isFalse,
        );
        expect(fallback.has('0.3//keychain'), isFalse);
        expect(fallback.has('keychain'), isFalse);
        expect(
          liveKeyChain.get('session-topic'),
          equals('secret-session-sym-key'),
        );
        expect(
          jsonDecode(
            darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                .macOsServiceName]!['${prefix}0.3//keychain']!,
          ),
          equals(<String, dynamic>{'session-topic': 'secret-session-sym-key'}),
        );

        // Cold restart boots straight into OS keychain with zero fallback.
        final StickyFallbackSecureStore relaunched = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
        );
        await relaunched.init();
        expect(relaunched.isUsingFallback, isFalse);
        expect(
          relaunched.get('0.3//keychain'),
          equals(<String, dynamic>{'session-topic': 'secret-session-sym-key'}),
        );
        expect(
          relaunched.get('keychain'),
          equals(<String, dynamic>{'version': StoreVersions.VERSION_KEYCHAIN}),
        );
      },
    );

    test(
      'passes calls straight through with zero macOS probes on non-macOS '
      'platforms',
      () async {
        final _MacOsTierFakeStorage darwinFake = _MacOsTierFakeStorage(
          dpkEntitled: false,
        );
        final MacOsKeychainFallbackSecureStorage storage =
            MacOsKeychainFallbackSecureStorage(
              delegate: darwinFake,
              isMacOsOverride: false,
            );

        expect(await storage.readAll(), isEmpty);
        expect(darwinFake.dpkWriteAttempts, equals(0));
        expect(storage.isUsingDataProtectionKeychain, isFalse);
        expect(storage.isUsingLegacyLoginKeychain, isFalse);
      },
    );

    test(
      'fails closed when legacy macOS key index is malformed instead of '
      'pretending keychain is empty, and strips internal index keys from '
      'readAll()',
      () async {
        final _MacOsTierFakeStorage darwinFake = _MacOsTierFakeStorage(
          dpkEntitled: false,
        );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey:
              '{"not":"a-list"}',
        };
        final MacOsKeychainFallbackSecureStorage macStorage =
            MacOsKeychainFallbackSecureStorage(
              delegate: darwinFake,
              isMacOsOverride: true,
            );

        await expectLater(macStorage.readAll(), throwsFormatException);

        // When a future plugin version succeeds on legacy readAll(), internal
        // index/probe keys are still stripped from returned entries.
        final _MacOsTierFakeStorage futurePluginFake = _MacOsTierFakeStorage(
          dpkEntitled: false,
          simulateLegacyReadAllMinus50: false,
        );
        final MacOsKeychainFallbackSecureStorage futureStorage =
            MacOsKeychainFallbackSecureStorage(
              delegate: futurePluginFake,
              isMacOsOverride: true,
            );
        await futureStorage.write(key: 'wc@2:core:k1', value: '{"ok":true}');
        final Map<String, String> all = await futureStorage.readAll();
        expect(all, equals(<String, String>{'wc@2:core:k1': '{"ok":true}'}));
        expect(
          all.containsKey(MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey),
          isFalse,
        );
        await futureStorage.deleteAll();
        expect(await futureStorage.readAll(), isEmpty);
      },
    );

    test(
      'preserves committed legacy index and payload across a fresh adapter '
      'when -25299 overwrite delete succeeds and re-add + restore both fail',
      () async {
        final _MacOsTierFakeStorage darwinFake = _MacOsTierFakeStorage(
          dpkEntitled: false,
          simulateLegacyDuplicateOnOverwrite: true,
        );
        final MacOsKeychainFallbackSecureStorage writer =
            MacOsKeychainFallbackSecureStorage(
              delegate: darwinFake,
              isMacOsOverride: true,
            );

        await writer.write(key: 'wc@2:core:k1', value: '{"v":1}');
        await writer.write(key: 'wc@2:core:k2', value: '{"v":2}');

        // 1. Fail both re-add and restore when updating legacyKeyIndexKey
        //    after -25299 delete succeeds.
        int indexWriteFailures = 0;
        darwinFake.onLegacyWrite = (String key, String value, AppleOptions? _) {
          if (key == MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey &&
              !darwinFake
                  .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                      .macOsServiceName]!
                  .containsKey(key)) {
            indexWriteFailures++;
            throw PlatformException(
              code: 'Unexpected security result code',
              message: 'Code: -25308, Message: Keychain write failed.',
              details: -25308,
            );
          }
        };

        await expectLater(
          writer.write(key: 'wc@2:core:k3', value: '{"v":3}'),
          throwsA(isA<PlatformException>()),
        );
        expect(indexWriteFailures, equals(2));
        expect(
          darwinFake
              .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                  .macOsServiceName]!
              .containsKey(
                MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey,
              ),
          isFalse,
        );

        // Fresh adapter recovers the prior index via durable backup on -50.
        darwinFake.onLegacyWrite = null;
        final MacOsKeychainFallbackSecureStorage freshAfterIndexFail =
            MacOsKeychainFallbackSecureStorage(
              delegate: darwinFake,
              isMacOsOverride: true,
            );
        expect(
          await freshAfterIndexFail.readAll(),
          equals(<String, String>{
            'wc@2:core:k1': '{"v":1}',
            'wc@2:core:k2': '{"v":2}',
          }),
        );

        // 2. Fail both re-add and restore when overwriting payload key k1
        //    after -25299 delete succeeds.
        int payloadWriteFailures = 0;
        darwinFake.onLegacyWrite = (String key, String value, AppleOptions? _) {
          if (key == 'wc@2:core:k1' &&
              !darwinFake
                  .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                      .macOsServiceName]!
                  .containsKey(key)) {
            payloadWriteFailures++;
            throw PlatformException(
              code: 'Unexpected security result code',
              message: 'Code: -25308, Message: Keychain write failed.',
              details: -25308,
            );
          }
        };

        await expectLater(
          freshAfterIndexFail.write(key: 'wc@2:core:k1', value: '{"v":999}'),
          throwsA(isA<PlatformException>()),
        );
        expect(payloadWriteFailures, equals(2));
        expect(
          darwinFake
              .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                  .macOsServiceName]!
              .containsKey('wc@2:core:k1'),
          isFalse,
        );

        // Fresh adapter recovers prior payload via read, containsKey, readAll
        // (both with -50 and without -50), while keeping backup keys hidden.
        final MacOsKeychainFallbackSecureStorage freshAfterPayloadFail =
            MacOsKeychainFallbackSecureStorage(
              delegate: darwinFake,
              isMacOsOverride: true,
            );
        // Even while writes stay failing (so restore cannot write primary yet),
        // reads still return the durable backup value.
        expect(
          await freshAfterPayloadFail.read(key: 'wc@2:core:k1'),
          equals('{"v":1}'),
        );
        expect(
          await freshAfterPayloadFail.containsKey(key: 'wc@2:core:k1'),
          isTrue,
        );
        darwinFake.simulateLegacyReadAllMinus50 = false;
        expect(
          await freshAfterPayloadFail.readAll(),
          equals(<String, String>{
            'wc@2:core:k1': '{"v":1}',
            'wc@2:core:k2': '{"v":2}',
          }),
        );
        // Once writes work again, deleting k1 removes backup before primary so
        // k1 never resurrects.
        darwinFake
          ..simulateLegacyReadAllMinus50 = true
          ..onLegacyWrite = null;
        await freshAfterPayloadFail.delete(key: 'wc@2:core:k1');
        expect(await freshAfterPayloadFail.read(key: 'wc@2:core:k1'), isNull);
        expect(
          await freshAfterPayloadFail.readAll(),
          equals(<String, String>{'wc@2:core:k2': '{"v":2}'}),
        );
      },
    );

    test(
      'scopes cached legacy key index per MacOsOptions service so explicit '
      'scopes never clobber or cross-pollinate each other',
      () async {
        final _MacOsTierFakeStorage darwinFake = _MacOsTierFakeStorage(
          dpkEntitled: false,
        );
        final MacOsKeychainFallbackSecureStorage macStorage =
            MacOsKeychainFallbackSecureStorage(
              delegate: darwinFake,
              isMacOsOverride: true,
            );
        const MacOsOptions scopeB = MacOsOptions(
          accountName: 'custom.scope.b',
          accessibility: KeychainAccessibility.first_unlock_this_device,
          usesDataProtectionKeychain: false,
        );

        await macStorage.write(
          key: 'wc@2:core:a',
          value: '{"scope":"default"}',
        );
        await macStorage.write(
          key: 'wc@2:core:b',
          value: '{"scope":"b"}',
          mOptions: scopeB,
        );

        // Deleting all in scopeB must delete scopeB's key without using
        // default scope's cached index or touching default scope's entry.
        await macStorage.deleteAll(mOptions: scopeB);

        expect(await macStorage.readAll(mOptions: scopeB), isEmpty);
        expect(
          await macStorage.readAll(),
          equals(<String, String>{'wc@2:core:a': '{"scope":"default"}'}),
        );

        // Verify via a fresh adapter that scopeB is truly empty (both payload
        // and index deleted) and default scope still resolves its entry via
        // its own index.
        final MacOsKeychainFallbackSecureStorage fresh =
            MacOsKeychainFallbackSecureStorage(
              delegate: darwinFake,
              isMacOsOverride: true,
            );
        expect(await fresh.read(key: 'wc@2:core:b', mOptions: scopeB), isNull);
        expect(await fresh.readAll(mOptions: scopeB), isEmpty);
        expect(
          await fresh.readAll(),
          equals(<String, String>{'wc@2:core:a': '{"scope":"default"}'}),
        );
      },
    );

    test(
      'recordTransientSubKeyDeletions prunes OS-only sub-keys during both '
      'retrySecureStorage and cold-restart startup reconciliation while '
      'allowing recreated sub-keys to overwrite stale OS copies',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;

        // Part 1: runtime retrySecureStorage() prunes OS-only deleted sub-keys.
        final _MemoryStore fallback1 = _MemoryStore();
        final _FakeSecureStorage os1 = _FakeSecureStorage(
          initialData: <String, String>{
            '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
              'doomed-topic': 'doomed-sym',
              'doomed-pub': 'doomed-priv',
              'recreated-topic': 'stale-os-sym',
              'keep-topic': 'keep-sym',
            }),
            '${prefix}keychain': jsonEncode(<String, dynamic>{
              'version': StoreVersions.VERSION_KEYCHAIN,
            }),
          },
          failReads: true,
        );
        final StickyFallbackSecureStore store1 = StickyFallbackSecureStore(
          fallbackStorage: fallback1,
          secureStorage: os1,
        );
        final GenericStore<String> liveKeyChain1 = GenericStore<String>(
          storage: store1,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        store1.attachedKeyChain = liveKeyChain1;

        await store1.init();
        await liveKeyChain1.init();
        expect(store1.isUsingNonAuthoritativeFallback, isTrue);

        await store1.recordTransientSubKeyDeletions('0.3//keychain', <String>[
          'doomed-topic',
          'doomed-pub',
          'recreated-topic',
        ]);
        // Recreate one previously deleted sub-key with a fresh value.
        await store1.set('0.3//keychain', <String, dynamic>{
          'recreated-topic': 'fresh-sym',
        });

        os1.failReads = false;
        expect(await store1.retrySecureStorage(), isTrue);
        expect(store1.isUsingFallback, isFalse);
        expect(
          jsonDecode(os1.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{
            'recreated-topic': 'fresh-sym',
            'keep-topic': 'keep-sym',
          }),
        );
        expect(
          liveKeyChain1.data,
          equals(<String, String>{
            'recreated-topic': 'fresh-sym',
            'keep-topic': 'keep-sym',
          }),
        );

        // Part 2: cold restart reconciliation prunes OS-only deleted sub-keys.
        final _MemoryStore fallback2 = _MemoryStore();
        final _FakeSecureStorage os2 = _FakeSecureStorage(
          initialData: <String, String>{
            '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
              'doomed-topic': 'doomed-sym',
              'keep-topic': 'keep-sym',
            }),
          },
          failReads: true,
        );
        final StickyFallbackSecureStore launch1 = StickyFallbackSecureStore(
          fallbackStorage: fallback2,
          secureStorage: os2,
        );
        await launch1.init();
        await launch1.recordTransientSubKeyDeletions('0.3//keychain', <String>[
          'doomed-topic',
        ]);

        // Relaunch once OS Keychain recovers.
        os2.failReads = false;
        final StickyFallbackSecureStore launch2 = StickyFallbackSecureStore(
          fallbackStorage: fallback2,
          secureStorage: os2,
        );
        await launch2.init();
        expect(launch2.isUsingFallback, isFalse);
        expect(
          fallback2.has(StickyFallbackSecureStore.fallbackFlagKey),
          isFalse,
        );
        expect(
          jsonDecode(os2.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{'keep-topic': 'keep-sym'}),
        );
        expect(
          launch2.get('0.3//keychain'),
          equals(<String, dynamic>{'keep-topic': 'keep-sym'}),
        );
      },
    );

    test(
      'preserves committed legacy index and payload across a fresh adapter '
      'when native overwrite deletes the item then fails with a non-25299 '
      'error',
      () async {
        final _MacOsTierFakeStorage darwinFake = _MacOsTierFakeStorage(
          dpkEntitled: false,
        );
        final MacOsKeychainFallbackSecureStorage writer =
            MacOsKeychainFallbackSecureStorage(
              delegate: darwinFake,
              isMacOsOverride: true,
            );

        await writer.write(key: 'wc@2:core:k1', value: '{"v":1}');
        await writer.write(key: 'wc@2:core:k2', value: '{"v":2}');

        // 1. Simulate flutter_secure_storage_darwin deleting legacyKeyIndexKey
        //    and then failing SecItemAdd with a non-duplicate error (-25308)
        //    (and failing restore as well).
        darwinFake.onLegacyWrite =
            (String key, String value, AppleOptions? _) {
              if (key == MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey) {
                darwinFake
                    .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                        .macOsServiceName]!
                    .remove(key);
                throw PlatformException(
                  code: 'Unexpected security result code',
                  message: 'Code: -25308, Message: Keychain write failed.',
                  details: -25308,
                );
              }
            };

        await expectLater(
          writer.write(key: 'wc@2:core:k3', value: '{"v":3}'),
          throwsA(isA<PlatformException>()),
        );
        expect(
          darwinFake
              .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                  .macOsServiceName]!
              .containsKey(
                MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey,
              ),
          isFalse,
        );

        // Fresh adapter recovers the prior index via durable backup even on a
        // non-25299 overwrite failure.
        darwinFake.onLegacyWrite = null;
        final MacOsKeychainFallbackSecureStorage freshAfterIndexFail =
            MacOsKeychainFallbackSecureStorage(
              delegate: darwinFake,
              isMacOsOverride: true,
            );
        expect(
          await freshAfterIndexFail.readAll(),
          equals(<String, String>{
            'wc@2:core:k1': '{"v":1}',
            'wc@2:core:k2': '{"v":2}',
          }),
        );

        // 2. Same non-25299 delete-then-fail on a payload key overwrite.
        darwinFake.onLegacyWrite =
            (String key, String value, AppleOptions? _) {
              if (key == 'wc@2:core:k1') {
                darwinFake
                    .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                        .macOsServiceName]!
                    .remove(key);
                throw PlatformException(
                  code: 'Unexpected security result code',
                  message: 'Code: -25308, Message: Keychain write failed.',
                  details: -25308,
                );
              }
            };

        await expectLater(
          freshAfterIndexFail.write(key: 'wc@2:core:k1', value: '{"v":999}'),
          throwsA(isA<PlatformException>()),
        );
        expect(
          darwinFake
              .legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                  .macOsServiceName]!
              .containsKey('wc@2:core:k1'),
          isFalse,
        );

        // Fresh adapter still recovers prior payload '{"v":1}'.
        final MacOsKeychainFallbackSecureStorage freshAfterPayloadFail =
            MacOsKeychainFallbackSecureStorage(
              delegate: darwinFake,
              isMacOsOverride: true,
            );
        expect(
          await freshAfterPayloadFail.read(key: 'wc@2:core:k1'),
          equals('{"v":1}'),
        );
        expect(
          await freshAfterPayloadFail.readAll(),
          equals(<String, String>{
            'wc@2:core:k1': '{"v":1}',
            'wc@2:core:k2': '{"v":2}',
          }),
        );
      },
    );

    test(
      'recordTransientSubKeyDeletions prunes tombstoned sub-keys from owned '
      'fallback buckets too and filters stale fallback copies in both '
      'recovery paths',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;

        // Part 1: owned fallback bucket already contains topic when
        // recordTransientSubKeyDeletions runs; retrySecureStorage must not
        // re-add topic even when replacing an empty OS bucket.
        final _MemoryStore fallback1 = _MemoryStore();
        final _FakeSecureStorage os1 = _FakeSecureStorage(failReads: true);
        final StickyFallbackSecureStore store1 = StickyFallbackSecureStore(
          fallbackStorage: fallback1,
          secureStorage: os1,
        );
        await store1.init();
        await store1.set('0.3//keychain', <String, dynamic>{
          'doomed-topic': 'doomed-sym',
          'keep-topic': 'keep-sym',
        });
        await store1.recordTransientSubKeyDeletions('0.3//keychain', <String>[
          'doomed-topic',
        ]);
        expect(
          store1.get('0.3//keychain'),
          equals(<String, dynamic>{'keep-topic': 'keep-sym'}),
        );

        os1.failReads = false;
        expect(await store1.retrySecureStorage(), isTrue);
        expect(
          jsonDecode(os1.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{'keep-topic': 'keep-sym'}),
        );

        // Part 2: simulate crash after persisting deletedSubKeys in
        // fallbackFlagKey while the fallback bucket on disk still contains
        // doomed-topic; cold-restart reconciliation must filter doomed-topic
        // out even when merging with OS entries.
        final _MemoryStore fallback2 = _MemoryStore();
        await fallback2.set('0.3//keychain', <String, dynamic>{
          'doomed-topic': 'stale-fallback-sym',
          'new-topic': 'new-sym',
        });
        await fallback2.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{
            'enabled': true,
            'authoritative': false,
            'keys': <String>['0.3//keychain'],
            'deletedSubKeys': <String, dynamic>{
              '0.3//keychain': <String>['doomed-topic'],
            },
          },
        );
        final _FakeSecureStorage os2 = _FakeSecureStorage(
          initialData: <String, String>{
            '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
              'doomed-topic': 'stale-os-sym',
              'os-keep': 'os-keep-sym',
            }),
          },
        );
        final StickyFallbackSecureStore relaunched = StickyFallbackSecureStore(
          fallbackStorage: fallback2,
          secureStorage: os2,
        );
        await relaunched.init();
        expect(relaunched.isUsingFallback, isFalse);
        expect(
          jsonDecode(os2.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{
            'os-keep': 'os-keep-sym',
            'new-topic': 'new-sym',
          }),
        );
      },
    );

    test(
      'rolled-back retry invalidates concurrent preflight snapshots so a '
      'restored tombstoned OS entry is still deleted on the next retry',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _MemoryStore fallback = _MemoryStore();
        final _FakeSecureStorage os = _FakeSecureStorage(
          initialData: <String, String>{
            '${prefix}obsolete_bucket': jsonEncode(<String, dynamic>{
              'k': 'secret',
            }),
          },
          failReads: true,
        );
        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: os,
        );
        await store.init();
        await store.delete('obsolete_bucket');
        await store.set('0.3//keychain', <String, dynamic>{'a': 'b'});

        // Re-enable OS storage, but fail cleanup manifest persistence on the
        // first retry so it deletes obsolete_bucket and then rolls back.
        os.failReads = false;
        fallback.shouldFailOnSet = (String key) =>
            key == StickyFallbackSecureStore.pendingFallbackCleanupKey;

        Future<bool>? secondRetry;
        os.onAfterDelete = (String key) async {
          if (key == '${prefix}obsolete_bucket' && secondRetry == null) {
            // While the first retry has temporarily deleted obsolete_bucket
            // (before rolling back), start a concurrent preflighted retry.
            // It captures the OS snapshot while obsolete_bucket is absent,
            // then waits on _mutationQueue until the first retry rolls back.
            secondRetry = store.retrySecureStorage(preflightOutsideQueue: true);
            await Future<void>.delayed(Duration.zero);
          }
        };

        final bool firstResult = await store.retrySecureStorage();
        expect(firstResult, isFalse);
        // Rollback restored obsolete_bucket in OS storage.
        expect(os.data.containsKey('${prefix}obsolete_bucket'), isTrue);

        // Allow cleanup manifest persistence to succeed for the second retry.
        fallback.shouldFailOnSet = null;
        os.onAfterDelete = null;
        expect(secondRetry, isNotNull);
        expect(await secondRetry, isTrue);
        expect(store.isUsingFallback, isFalse);
        // Second retry MUST have rejected the stale preflight snapshot and
        // deleted the restored obsolete_bucket from OS storage.
        expect(os.data.containsKey('${prefix}obsolete_bucket'), isFalse);
        expect(
          jsonDecode(os.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{'a': 'b'}),
        );
      },
    );

    test(
      'retrySecureStorage stops starting Keychain writes and rolls back when '
      'shouldAbort flips true mid-migration',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _MemoryStore fallback = _MemoryStore();
        await fallback.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{
            'enabled': true,
            'authoritative': true,
            'keys': <String>['bucket_a', 'bucket_b'],
          },
        );
        await fallback.set('bucket_a', <String, dynamic>{'a': 1});
        await fallback.set('bucket_b', <String, dynamic>{'b': 2});

        final List<String> writtenKeys = <String>[];
        bool aborted = false;
        final _FakeSecureStorage os = _FakeSecureStorage()
          ..onBeforeWrite = (String key) async {
            if (key != '${prefix}secure_store_probe') {
              writtenKeys.add(key);
              if (key == '${prefix}bucket_a') {
                // Simulate a reset invalidating recovery while the first OS
                // migration write is in flight.
                aborted = true;
              }
            }
          };

        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: os,
        );
        await store.init();

        final bool migrated = await store.retrySecureStorage(
          preflightOutsideQueue: true,
          shouldAbort: () => aborted,
        );
        expect(migrated, isFalse);
        expect(store.isUsingFallback, isTrue);
        expect(
          fallback.has(StickyFallbackSecureStore.fallbackFlagKey),
          isTrue,
        );
        // Must NOT have started writing bucket_b after abort fired during
        // bucket_a, and bucket_a must have been rolled back from OS storage.
        expect(writtenKeys, equals(<String>['${prefix}bucket_a']));
        expect(os.data.containsKey('${prefix}bucket_a'), isFalse);
        expect(os.data.containsKey('${prefix}bucket_b'), isFalse);
      },
    );

    test(
      'recordTransientSubKeyDeletions preserves a key recreated while the '
      'marker write is paused and still deletes a key with no recreation',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;

        // Part 1: GenericStore.set() recreates topic-a while deletion is
        // paused awaiting fallbackFlagKey persistence.
        final _MemoryStore fallback1 = _MemoryStore();
        final _FakeSecureStorage os1 = _FakeSecureStorage(
          initialData: <String, String>{
            '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
              'topic-a': 'stale-os-a',
              'keep-topic': 'keep-val',
            }),
            '${prefix}keychain': jsonEncode(<String, dynamic>{
              'version': StoreVersions.VERSION_KEYCHAIN,
            }),
          },
          failReads: true,
        );
        final StickyFallbackSecureStore store1 = StickyFallbackSecureStore(
          fallbackStorage: fallback1,
          secureStorage: os1,
        );
        final GenericStore<String> liveKeyChain1 = GenericStore<String>(
          storage: store1,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        store1.attachedKeyChain = liveKeyChain1;

        await store1.init();
        await liveKeyChain1.init();
        await liveKeyChain1.set('topic-a', 'old-a');

        final Completer<void> reachedFlagWrite1 = Completer<void>();
        final Completer<void> releaseFlagWrite1 = Completer<void>();
        fallback1.onBeforeSet = (String key) async {
          if (key == StickyFallbackSecureStore.fallbackFlagKey &&
              !reachedFlagWrite1.isCompleted) {
            reachedFlagWrite1.complete();
            await releaseFlagWrite1.future;
          }
        };

        final Future<void> deleteFuture1 = store1
            .recordTransientSubKeyDeletions('0.3//keychain', <String>[
              'topic-a',
            ]);
        await reachedFlagWrite1.future.timeout(const Duration(seconds: 2));

        // Recreate topic-a through GenericStore (which mutates its live data
        // map and queues store1.set() by reference) while deletion is paused.
        final Future<void> recreateFuture = liveKeyChain1.set(
          'topic-a',
          'recreated-a',
        );
        releaseFlagWrite1.complete();
        await deleteFuture1;
        await recreateFuture;

        expect(liveKeyChain1.get('topic-a'), equals('recreated-a'));
        expect(
          store1.get('0.3//keychain'),
          equals(<String, dynamic>{'topic-a': 'recreated-a'}),
        );

        os1.failReads = false;
        expect(await store1.retrySecureStorage(), isTrue);
        expect(liveKeyChain1.get('topic-a'), equals('recreated-a'));
        expect(
          jsonDecode(os1.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{
            'topic-a': 'recreated-a',
            'keep-topic': 'keep-val',
          }),
        );

        // Part 2: Ordinary deletion with NO recreation while the marker write
        // is paused still removes topic-b from liveKeyChain, fallback, and OS.
        final _MemoryStore fallback2 = _MemoryStore();
        final _FakeSecureStorage os2 = _FakeSecureStorage(
          initialData: <String, String>{
            '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
              'topic-b': 'stale-os-b',
              'keep-topic': 'keep-val',
            }),
            '${prefix}keychain': jsonEncode(<String, dynamic>{
              'version': StoreVersions.VERSION_KEYCHAIN,
            }),
          },
          failReads: true,
        );
        final StickyFallbackSecureStore store2 = StickyFallbackSecureStore(
          fallbackStorage: fallback2,
          secureStorage: os2,
        );
        final GenericStore<String> liveKeyChain2 = GenericStore<String>(
          storage: store2,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        store2.attachedKeyChain = liveKeyChain2;

        await store2.init();
        await liveKeyChain2.init();
        await liveKeyChain2.set('topic-b', 'old-b');

        final Completer<void> reachedFlagWrite2 = Completer<void>();
        final Completer<void> releaseFlagWrite2 = Completer<void>();
        fallback2.onBeforeSet = (String key) async {
          if (key == StickyFallbackSecureStore.fallbackFlagKey &&
              !reachedFlagWrite2.isCompleted) {
            reachedFlagWrite2.complete();
            await releaseFlagWrite2.future;
          }
        };

        final Future<void> deleteFuture2 = store2
            .recordTransientSubKeyDeletions('0.3//keychain', <String>[
              'topic-b',
            ]);
        await reachedFlagWrite2.future.timeout(const Duration(seconds: 2));
        releaseFlagWrite2.complete();
        await deleteFuture2;

        expect(liveKeyChain2.has('topic-b'), isFalse);
        expect(store2.get('0.3//keychain'), isEmpty);

        os2.failReads = false;
        expect(await store2.retrySecureStorage(), isTrue);
        expect(liveKeyChain2.has('topic-b'), isFalse);
        expect(
          jsonDecode(os2.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{'keep-topic': 'keep-val'}),
        );
      },
    );

    test(
      'steady-state init times out unanswered legacy Keychain prompt without '
      'hanging, ignores late readAll completion, and merges on retry',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final Completer<void> readGate = Completer<void>();
        final Completer<void> readBlocked = Completer<void>();
        addTearDown(() {
          if (!readGate.isCompleted) {
            readGate.complete();
          }
        });
        final _MacOsTierFakeStorage darwinFake = _MacOsTierFakeStorage(
          dpkEntitled: false,
        );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            'os-topic': 'os-secret',
          }),
        };
        darwinFake.onLegacyReadAsync = (String key) async {
          if (key == '${prefix}0.3//keychain' && !readGate.isCompleted) {
            if (!readBlocked.isCompleted) {
              readBlocked.complete();
            }
            await readGate.future;
          }
        };

        final _MemoryStore fallback = _MemoryStore();
        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
          secureStorageIoTimeout: const Duration(milliseconds: 40),
          startupReadTimeout: const Duration(milliseconds: 40),
        );

        await store.init().timeout(const Duration(seconds: 1));
        expect(readBlocked.isCompleted, isTrue);
        expect(store.isInitialized, isTrue);
        expect(store.isUsingFallback, isTrue);
        expect(store.isUsingNonAuthoritativeFallback, isTrue);

        // Live fallback write while original native prompt is still open.
        await store.set('0.3//keychain', <String, dynamic>{
          'new-topic': 'new-secret',
        });

        // User finally answers the old native prompt: the timed-out readAll
        // must NOT overwrite _map with stale OS-only data.
        readGate.complete();
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(
          store.get('0.3//keychain'),
          equals(<String, dynamic>{'new-topic': 'new-secret'}),
        );

        // Background/manual retry merges OS-only + new fallback keys cleanly.
        expect(
          await store.retrySecureStorage(preflightOutsideQueue: true),
          isTrue,
        );
        expect(store.isUsingFallback, isFalse);
        expect(
          store.get('0.3//keychain'),
          equals(<String, dynamic>{
            'os-topic': 'os-secret',
            'new-topic': 'new-secret',
          }),
        );
      },
    );

    test(
      'startup readAll uses longer startupReadTimeout independently of '
      'secureStorageIoTimeout',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final Completer<void> readGate = Completer<void>();
        final Completer<void> readBlocked = Completer<void>();
        addTearDown(() {
          if (!readGate.isCompleted) {
            readGate.complete();
          }
        });
        final _MacOsTierFakeStorage darwinFake = _MacOsTierFakeStorage(
          dpkEntitled: false,
        );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            'os-topic': 'os-secret',
          }),
        };
        darwinFake.onLegacyReadAsync = (String key) async {
          if (key == '${prefix}0.3//keychain' && !readGate.isCompleted) {
            if (!readBlocked.isCompleted) {
              readBlocked.complete();
            }
            await readGate.future;
          }
        };

        final StickyFallbackSecureStore defaultStore =
            StickyFallbackSecureStore(fallbackStorage: _MemoryStore());
        expect(
          defaultStore.secureStorageIoTimeout,
          equals(StickyFallbackSecureStore.defaultSecureStorageIoTimeout),
        );
        expect(
          defaultStore.startupReadTimeout,
          equals(StickyFallbackSecureStore.defaultStartupReadTimeout),
        );
        expect(
          defaultStore.startupReadTimeout,
          greaterThan(defaultStore.secureStorageIoTimeout),
        );

        final _MemoryStore fallback = _MemoryStore();
        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
          secureStorageIoTimeout: const Duration(milliseconds: 40),
          startupReadTimeout: const Duration(seconds: 2),
        );

        bool initFinished = false;
        final Future<void> initFuture = store.init().then((_) {
          initFinished = true;
        });
        await readBlocked.future.timeout(const Duration(seconds: 1));
        // Exceed secureStorageIoTimeout (40ms) while still well under
        // startupReadTimeout (2s): startup readAll must keep waiting for the
        // user to finish Keychain password prompts instead of falling back.
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(initFinished, isFalse);

        readGate.complete();
        await initFuture.timeout(const Duration(seconds: 1));
        expect(store.isInitialized, isTrue);
        expect(store.isUsingFallback, isFalse);
        expect(
          store.get('0.3//keychain'),
          equals(<String, dynamic>{'os-topic': 'os-secret'}),
        );

        // Guarded in-queue OS writes still obey the shorter
        // secureStorageIoTimeout (40ms) rather than startupReadTimeout (2s).
        final Completer<void> writeGate = Completer<void>();
        darwinFake.onLegacyWriteAsync =
            (String key, String value, AppleOptions? mOptions) async {
              if (key == '${prefix}0.3//keychain' && !writeGate.isCompleted) {
                await writeGate.future;
              }
            };
        addTearDown(() {
          if (!writeGate.isCompleted) {
            writeGate.complete();
          }
        });
        await expectLater(
          store
              .recordTransientSubKeyDeletions(
                '0.3//keychain',
                const <String>['os-topic'],
              )
              .timeout(const Duration(seconds: 1)),
          throwsA(
            isA<TimeoutException>().having(
              (TimeoutException e) => e.duration,
              'duration',
              const Duration(milliseconds: 40),
            ),
          ),
        );
        writeGate.complete();
      },
    );

    test(
      'init-time transient reconcile bounds hung OS write and keeps '
      'non-authoritative reconciled read view without copying OS keys to '
      'plaintext fallback',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final Completer<void> writeGate = Completer<void>();
        final _MacOsTierFakeStorage darwinFake = _MacOsTierFakeStorage(
          dpkEntitled: false,
        );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            'os-topic': 'os-secret',
          }),
        };
        darwinFake.onLegacyWriteAsync =
            (String key, String value, AppleOptions? mOptions) async {
              if (key == '${prefix}0.3//keychain' && !writeGate.isCompleted) {
                await writeGate.future;
              }
            };

        final _MemoryStore fallback = _MemoryStore();
        await fallback.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{
            'enabled': true,
            'authoritative': false,
            'keys': <String>['0.3//keychain'],
          },
        );
        await fallback.set('0.3//keychain', <String, dynamic>{
          'transient-topic': 'transient-secret',
        });

        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
          secureStorageIoTimeout: const Duration(milliseconds: 40),
        );

        await store.init().timeout(const Duration(seconds: 1));
        expect(store.isInitialized, isTrue);
        expect(store.isUsingFallback, isTrue);
        expect(store.isUsingNonAuthoritativeFallback, isTrue);
        expect(
          store.get('0.3//keychain'),
          equals(<String, dynamic>{
            'os-topic': 'os-secret',
            'transient-topic': 'transient-secret',
          }),
        );
        // Plaintext fallback store must NOT have received OS-only keys.
        expect(
          fallback.get('0.3//keychain')?.containsKey('os-topic'),
          isFalse,
        );

        // Once the hung prompt resolves, retry migrates everything cleanly.
        writeGate.complete();
        expect(
          await store.retrySecureStorage(preflightOutsideQueue: true),
          isTrue,
        );
        expect(store.isUsingFallback, isFalse);
        expect(
          jsonDecode(
            darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                .macOsServiceName]!['${prefix}0.3//keychain']!,
          ),
          equals(<String, dynamic>{
            'os-topic': 'os-secret',
            'transient-topic': 'transient-secret',
          }),
        );
      },
    );

    test(
      'in-queue Keychain prompt during retrySecureStorage times out without '
      'blocking fallback writes and recovers once unblocked',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _MacOsTierFakeStorage darwinFake = _MacOsTierFakeStorage(
          dpkEntitled: false,
        );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            'os-topic': 'os-secret',
          }),
        };

        final _MemoryStore fallback = _MemoryStore();
        await fallback.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{
            'enabled': true,
            'authoritative': false,
            'keys': <String>['0.3//keychain'],
          },
        );
        await fallback.set('0.3//keychain', <String, dynamic>{
          'fb-topic': 'fb-secret',
        });

        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
          secureStorageIoTimeout: const Duration(milliseconds: 50),
          startupReadTimeout: const Duration(milliseconds: 50),
        );
        // Boot with legacy read blocked briefly so store starts in non-auth
        // fallback.
        final Completer<void> initGate = Completer<void>();
        darwinFake.onLegacyReadAsync = (String key) async {
          if (key == '${prefix}0.3//keychain' && !initGate.isCompleted) {
            await initGate.future;
          }
        };
        await store.init();
        initGate.complete();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(store.isUsingNonAuthoritativeFallback, isTrue);

        // Simulate one-time "Allow" during preflight: 1st read of bucket
        // succeeds, 2nd read (adapter's pre-overwrite read inside
        // _mutationQueue) hangs on a second macOS prompt!
        int bucketReads = 0;
        final Completer<void> secondPromptGate = Completer<void>();
        final Completer<void> secondPromptBlocked = Completer<void>();
        darwinFake.onLegacyReadAsync = (String key) async {
          if (key == '${prefix}0.3//keychain') {
            bucketReads++;
            if (bucketReads == 2 && !secondPromptGate.isCompleted) {
              if (!secondPromptBlocked.isCompleted) {
                secondPromptBlocked.complete();
              }
              await secondPromptGate.future;
            }
          }
        };

        int bucketWriteCount = 0;
        darwinFake.onLegacyWrite =
            (String key, String value, AppleOptions? mOptions) {
              if (key == '${prefix}0.3//keychain') {
                bucketWriteCount++;
              }
            };

        final Future<bool> retryFuture = store.retrySecureStorage(
          preflightOutsideQueue: true,
        );
        await secondPromptBlocked.future.timeout(const Duration(seconds: 1));

        // Concurrent fallback write MUST complete promptly once the in-queue
        // Keychain call times out instead of hanging indefinitely.
        final Future<void> liveWriteFuture = store.set(
          '0.3//keychain',
          <String, dynamic>{
            'fb-topic': 'fb-secret',
            'live-topic': 'live-secret',
          },
        );

        expect(
          await retryFuture.timeout(const Duration(seconds: 1)),
          isFalse,
        );
        await liveWriteFuture.timeout(const Duration(seconds: 1));
        expect(store.isUsingFallback, isTrue);
        // No rollback write should have been attempted on timeout.
        expect(bucketWriteCount, equals(0));

        // Once user answers the prompt, a later retry succeeds and keeps all
        // three keys.
        secondPromptGate.complete();
        darwinFake
          ..onLegacyReadAsync = null
          ..onLegacyWrite = null;
        expect(
          await store.retrySecureStorage(preflightOutsideQueue: true),
          isTrue,
        );
        expect(store.isUsingFallback, isFalse);
        expect(
          jsonDecode(
            darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                .macOsServiceName]!['${prefix}0.3//keychain']!,
          ),
          equals(<String, dynamic>{
            'os-topic': 'os-secret',
            'fb-topic': 'fb-secret',
            'live-topic': 'live-secret',
          }),
        );
      },
    );

    test(
      'recordTransientSubKeyDeletions verifies direct OS Keychain write after '
      'cutover before mutating _map or pruning attachedKeyChain',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _MacOsTierFakeStorage darwinFake = _MacOsTierFakeStorage(
          dpkEntitled: false,
        );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain', '${prefix}keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            'doomed-topic': 'doomed-secret',
            'keep-topic': 'keep-secret',
          }),
          '${prefix}keychain': jsonEncode(<String, dynamic>{
            'version': StoreVersions.VERSION_KEYCHAIN,
          }),
        };

        final _MemoryStore fallback = _MemoryStore();
        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
        );
        final GenericStore<String> keyChain = GenericStore<String>(
          storage: store,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic v) => v as String,
        );
        store.attachedKeyChain = keyChain;
        await store.init();
        await keyChain.init();
        expect(store.isUsingFallback, isFalse);

        // Silent write drop: write() returns normally without updating bucket.
        darwinFake.dropLegacyWrite = (String key) =>
            key == '${prefix}0.3//keychain';
        await expectLater(
          store.recordTransientSubKeyDeletions('0.3//keychain', <String>[
            'doomed-topic',
          ]),
          throwsA(isA<StateError>()),
        );
        // Neither _map nor attachedKeyChain may be pruned on failed verify!
        expect(store.get('0.3//keychain')?['doomed-topic'], 'doomed-secret');
        expect(keyChain.get('doomed-topic'), 'doomed-secret');

        // Once OS writes stick, direct deletion verifies and prunes cleanly.
        darwinFake.dropLegacyWrite = null;
        await store.recordTransientSubKeyDeletions('0.3//keychain', <String>[
          'doomed-topic',
        ]);
        expect(
          store.get('0.3//keychain'),
          equals(<String, dynamic>{'keep-topic': 'keep-secret'}),
        );
        expect(keyChain.has('doomed-topic'), isFalse);
        expect(keyChain.get('keep-topic'), equals('keep-secret'));
        expect(
          jsonDecode(
            darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                .macOsServiceName]!['${prefix}0.3//keychain']!,
          ),
          equals(<String, dynamic>{'keep-topic': 'keep-secret'}),
        );

        // Direct OS deletion also bounds a hung OS write with
        // secureStorageIoTimeout and skips sub-keys recreated via
        // onCreate/onUpdate while awaiting the mutation queue.
        final Completer<void> directWriteGate = Completer<void>();
        final StickyFallbackSecureStore timedStore = StickyFallbackSecureStore(
          fallbackStorage: _MemoryStore(),
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
          secureStorageIoTimeout: const Duration(milliseconds: 40),
        );
        final GenericStore<String> timedKeyChain = GenericStore<String>(
          storage: timedStore,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic v) => v as String,
        );
        timedStore.attachedKeyChain = timedKeyChain;
        await timedStore.init();
        await timedKeyChain.init();

        darwinFake.onLegacyWriteAsync =
            (String key, String value, AppleOptions? mOptions) async {
              if (key == '${prefix}0.3//keychain' &&
                  !directWriteGate.isCompleted) {
                await directWriteGate.future;
              }
            };
        await expectLater(
          timedStore.recordTransientSubKeyDeletions('0.3//keychain', <String>[
            'keep-topic',
          ]),
          throwsA(isA<TimeoutException>()),
        );
        expect(timedKeyChain.get('keep-topic'), equals('keep-secret'));
        directWriteGate.complete();
        darwinFake.onLegacyWriteAsync = null;
      },
    );

    test(
      'retrySecureStorage rolls back OS writes and pending cleanup manifest '
      'when shouldAbort flips after OS verification and before retiring flag',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _MacOsTierFakeStorage darwinFake = _MacOsTierFakeStorage(
          dpkEntitled: false,
        );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            'original-os': 'orig-val',
          }),
        };

        final _HookedMemoryStore fallback = _HookedMemoryStore();
        await fallback.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{
            'enabled': true,
            'authoritative': true,
            'keys': <String>['0.3//keychain'],
          },
        );
        await fallback.set('0.3//keychain', <String, dynamic>{
          'migrated-topic': 'migrated-val',
        });

        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
        );
        await store.init();

        // Flip shouldAbort RIGHT when pendingFallbackCleanupKey is persisted
        // (after OS verification has already succeeded, before fallbackFlagKey
        // is deleted).
        bool abortNow = false;
        fallback.onAfterSet = (String key) {
          if (key == StickyFallbackSecureStore.pendingFallbackCleanupKey) {
            abortNow = true;
          }
        };

        expect(
          await store.retrySecureStorage(shouldAbort: () => abortNow),
          isFalse,
        );
        expect(store.isUsingFallback, isTrue);
        expect(
          fallback.has(StickyFallbackSecureStore.fallbackFlagKey),
          isTrue,
        );
        expect(
          fallback.has(StickyFallbackSecureStore.pendingFallbackCleanupKey),
          isFalse,
        );
        expect(
          jsonDecode(
            darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                .macOsServiceName]!['${prefix}0.3//keychain']!,
          ),
          equals(<String, dynamic>{'original-os': 'orig-val'}),
        );

        // Also test flipping shouldAbort right after OS write verification
        // completes (before pendingFallbackCleanupKey is even written).
        fallback.onAfterSet = null;
        bool abortAfterVerify = false;
        int verifyReads = 0;
        darwinFake.onLegacyReadAsync = (String key) async {
          if (key == '${prefix}0.3//keychain') {
            verifyReads++;
            // Read 1: readAll in preflight/probe; Read 2: pre-overwrite backup
            // read; Read 3: post-write verification read.
            if (verifyReads == 3) {
              abortAfterVerify = true;
            }
          }
        };
        int cleanupMarkerWrites = 0;
        fallback.onAfterSet = (String key) {
          if (key == StickyFallbackSecureStore.pendingFallbackCleanupKey) {
            cleanupMarkerWrites++;
          }
        };
        expect(
          await store.retrySecureStorage(shouldAbort: () => abortAfterVerify),
          isFalse,
        );
        expect(cleanupMarkerWrites, equals(0));
        expect(store.isUsingFallback, isTrue);
        expect(
          fallback.has(StickyFallbackSecureStore.fallbackFlagKey),
          isTrue,
        );
        expect(
          jsonDecode(
            darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                .macOsServiceName]!['${prefix}0.3//keychain']!,
          ),
          equals(<String, dynamic>{'original-os': 'orig-val'}),
        );
      },
    );

    test(
      'cold restart restores fallback bucket with deletedSubKeys filtered '
      'even if process crashed between flag write and bucket prune',
      () async {
        final _MemoryStore fallback = _MemoryStore();
        await fallback.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{
            'enabled': true,
            'authoritative': false,
            'keys': <String>['0.3//keychain'],
            'deletedSubKeys': <String, List<String>>{
              '0.3//keychain': <String>['crashed-deleted-topic'],
            },
          },
        );
        // Simulate crash before recordTransientSubKeyDeletions pruned the
        // fallback bucket copy itself.
        await fallback.set('0.3//keychain', <String, dynamic>{
          'crashed-deleted-topic': 'stale-secret',
          'surviving-topic': 'keep-secret',
        });

        final _FakeSecureStorage unavailableOs = _FakeSecureStorage(
          failReads: true,
        );
        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: unavailableOs,
        );
        await store.init();

        expect(store.isUsingNonAuthoritativeFallback, isTrue);
        expect(
          store.get('0.3//keychain'),
          equals(<String, dynamic>{'surviving-topic': 'keep-secret'}),
        );
      },
    );

    test(
      'legacy backup recovery retains backup when restoring primary key '
      'silently drops the write',
      () async {
        const String key = 'wc@2:core:0.3//keychain';
        const String backupKey =
            '${MacOsKeychainFallbackSecureStorage.legacyBackupKeyPrefix}$key';
        final _MacOsTierFakeStorage darwinFake = _MacOsTierFakeStorage(
          dpkEntitled: false,
        );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>[key],
          ),
          backupKey: '{"recovered":"value"}',
        };
        // Primary restore write returns normally without actually storing key.
        darwinFake.dropLegacyWrite = (String k) => k == key;

        final MacOsKeychainFallbackSecureStorage macStorage =
            MacOsKeychainFallbackSecureStorage(
              delegate: darwinFake,
              isMacOsOverride: true,
            );
        expect(
          await macStorage.read(key: key),
          equals('{"recovered":"value"}'),
        );
        // Because read-back verification saw primary != backup, backup MUST
        // NOT be deleted!
        final Map<String, String> bucket =
            darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                .macOsServiceName]!;
        expect(bucket[backupKey], equals('{"recovered":"value"}'));
      },
    );

    test(
      'in-queue retry timeout skips rollback writes and waits for unsettled '
      'OS mutation before allowing newer OS cutover',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _FakeSecureStorage os = _FakeSecureStorage(
          initialData: <String, String>{
            '${prefix}bucketA': jsonEncode(<String, dynamic>{'oldA': '1'}),
            '${prefix}bucketB': jsonEncode(<String, dynamic>{'oldB': '1'}),
          },
        );
        final _MemoryStore fallback = _MemoryStore();
        await fallback.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{
            'enabled': true,
            'authoritative': true,
            'keys': <String>['bucketA', 'bucketB'],
          },
        );
        await fallback.set('bucketA', <String, dynamic>{'newA': '2'});
        await fallback.set('bucketB', <String, dynamic>{'newB': '2'});

        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: os,
          secureStorageIoTimeout: const Duration(milliseconds: 40),
        );
        await store.init();

        final Completer<void> bucketBWriteGate = Completer<void>();
        final List<String> writtenKeys = <String>[];
        os.onBeforeWrite = (String key) async {
          writtenKeys.add(key);
          if (key == '${prefix}bucketB' && !bucketBWriteGate.isCompleted) {
            await bucketBWriteGate.future;
          }
        };

        // bucketA writes & verifies, bucketB hangs and times out -> MUST return
        // false immediately WITHOUT rolling back bucketA (which would double
        // write bucketA).
        expect(
          await store.retrySecureStorage().timeout(const Duration(seconds: 1)),
          isFalse,
        );
        expect(
          writtenKeys.where((String k) => k == '${prefix}bucketA').length,
          equals(1),
        );
        expect(
          jsonDecode(os.data['${prefix}bucketA']!),
          equals(<String, dynamic>{'newA': '2'}),
        );

        // Live fallback writes MUST stay unblocked while the timed-out OS write
        // is still pending, updating bucketB to a newer value ('3').
        await store
            .set('bucketB', <String, dynamic>{'newB': '3'})
            .timeout(const Duration(seconds: 1));

        // While bucketB's timed-out write is STILL unsettled, both preflight
        // and in-queue retries MUST defer OS cutover (returning false) so the
        // older in-flight write cannot overwrite the newer value after cutover.
        int probeWrites = 0;
        os.onBeforeWrite = (String key) async {
          if (key == '${prefix}secure_store_probe') {
            probeWrites++;
          }
        };
        expect(
          await store
              .retrySecureStorage(
                preflightOutsideQueue: true,
                preflightTimeout: store.secureStorageIoTimeout,
              )
              .timeout(const Duration(seconds: 1)),
          isFalse,
        );
        expect(
          await store.retrySecureStorage().timeout(const Duration(seconds: 1)),
          isFalse,
        );
        expect(probeWrites, equals(0));
        expect(store.isUsingFallback, isTrue);

        // Release the timed-out write (which writes its stale captured value
        // {'newB': '2'} into OS storage), then retry: the store takes a fresh
        // snapshot after settlement, cuts over cleanly, and preserves the newer
        // fallback value {'newB': '3'}!
        bucketBWriteGate.complete();
        await Future<void>.delayed(Duration.zero);

        expect(
          await store
              .retrySecureStorage(preflightOutsideQueue: true)
              .timeout(const Duration(seconds: 1)),
          isTrue,
        );
        expect(store.isUsingFallback, isFalse);
        expect(probeWrites, equals(1));
        expect(
          jsonDecode(os.data['${prefix}bucketB']!),
          equals(<String, dynamic>{'newB': '3'}),
        );
      },
    );

    test(
      'preflightTimeout bounds overlapping retries to one coalesced probe and '
      'merges OS and fallback buckets once unblocked',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _FakeSecureStorage os = _FakeSecureStorage(
          initialData: <String, String>{
            '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
              'os-keep': 'os-sym',
            }),
          },
          failReads: true,
        );
        final _MemoryStore fallback = _MemoryStore();
        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: os,
          secureStorageIoTimeout: const Duration(milliseconds: 50),
        );
        await store.init();
        await store.set('0.3//keychain', <String, dynamic>{
          'fb-keep': 'fb-sym',
        });

        os.failReads = false;
        final Completer<void> probeGate = Completer<void>();
        final Completer<void> probeEntered = Completer<void>();
        int probeWrites = 0;
        os.onBeforeWrite = (String key) async {
          if (key == '${prefix}secure_store_probe') {
            probeWrites++;
            if (!probeEntered.isCompleted) {
              probeEntered.complete();
            }
            if (!probeGate.isCompleted) {
              await probeGate.future;
            }
          }
        };

        final Future<bool> retry1 = store.retrySecureStorage(
          preflightOutsideQueue: true,
          preflightTimeout: const Duration(milliseconds: 40),
        );
        await probeEntered.future.timeout(const Duration(seconds: 1));
        final Future<bool> retry2 = store.retrySecureStorage(
          preflightOutsideQueue: true,
          preflightTimeout: const Duration(milliseconds: 40),
        );

        expect(await retry1.timeout(const Duration(seconds: 1)), isFalse);
        expect(await retry2.timeout(const Duration(seconds: 1)), isFalse);
        // Both overlapping callers coalesced onto a single outstanding probe.
        expect(probeWrites, equals(1));
        expect(store.isUsingFallback, isTrue);

        probeGate.complete();
        await Future<void>.delayed(Duration.zero);

        expect(
          await store
              .retrySecureStorage(
                preflightOutsideQueue: true,
                preflightTimeout: const Duration(milliseconds: 200),
              )
              .timeout(const Duration(seconds: 1)),
          isTrue,
        );
        expect(store.isUsingFallback, isFalse);
        expect(
          jsonDecode(os.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{'os-keep': 'os-sym', 'fb-keep': 'fb-sym'}),
        );
      },
    );

    test(
      'timed-out post-cutover OS sub-key delete blocks OS set, delete, and '
      'deleteAll without silently downgrading to plaintext fallback',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _FakeSecureStorage os = _FakeSecureStorage(
          initialData: <String, String>{
            '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
              'doomed': 'sym-doomed',
              'keep': 'sym-keep',
            }),
            '${prefix}other_bucket': jsonEncode(<String, dynamic>{'k': 'v'}),
          },
        );
        final _MemoryStore fallback = _MemoryStore();
        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: os,
          secureStorageIoTimeout: const Duration(milliseconds: 40),
        );
        await store.init();
        expect(store.isUsingFallback, isFalse);

        final Completer<void> subKeyWriteGate = Completer<void>();
        os.onBeforeWrite = (String key) async {
          if (key == '${prefix}0.3//keychain' && !subKeyWriteGate.isCompleted) {
            await subKeyWriteGate.future;
          }
        };

        await expectLater(
          store.recordTransientSubKeyDeletions('0.3//keychain', <String>[
            'doomed',
          ]),
          throwsA(isA<TimeoutException>()),
        );

        // While the timed-out OS mutation is unsettled, OS-mode set(),
        // delete(), and deleteAll() MUST throw TimeoutException instead of
        // silently migrating OS-held secrets to plaintext fallback!
        await expectLater(
          store.set('0.3//keychain', <String, dynamic>{
            'keep': 'sym-keep',
            'newer': 'sym-newer',
          }),
          throwsA(isA<TimeoutException>()),
        );
        expect(store.isUsingFallback, isFalse);
        expect(
          fallback.has(StickyFallbackSecureStore.fallbackFlagKey),
          isFalse,
        );

        await expectLater(
          store.delete('other_bucket'),
          throwsA(isA<TimeoutException>()),
        );
        expect(
          jsonDecode(os.data['${prefix}other_bucket']!),
          equals(<String, dynamic>{'k': 'v'}),
        );
        expect(
          jsonDecode(os.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{'doomed': 'sym-doomed', 'keep': 'sym-keep'}),
        );

        await expectLater(
          store.deleteAll(),
          throwsA(isA<TimeoutException>()),
        );
        expect(
          jsonDecode(os.data['${prefix}other_bucket']!),
          equals(<String, dynamic>{'k': 'v'}),
        );
        expect(
          jsonDecode(os.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{'doomed': 'sym-doomed', 'keep': 'sym-keep'}),
        );

        // Release the timed-out write; subsequent OS set() and delete() now
        // succeed cleanly after settlement and preserve the newer value.
        subKeyWriteGate.complete();
        await Future<void>.delayed(Duration.zero);

        await store.set('0.3//keychain', <String, dynamic>{
          'keep': 'sym-keep',
          'newer': 'sym-newer',
        });
        await store.delete('other_bucket');
        expect(store.isUsingFallback, isFalse);
        expect(
          jsonDecode(os.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{'keep': 'sym-keep', 'newer': 'sym-newer'}),
        );
        expect(os.data.containsKey('${prefix}other_bucket'), isFalse);
      },
    );

    test(
      'post-cutover sub-key deletion reconciles settled OS bucket after prior '
      'timed-out sub-key delete so neither settled nor failed writes corrupt '
      'subsequent deletions',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;

        // Subcase (a): prior timed-out write removing A is still in flight
        // when Call 2 removing B starts (exercising waitedForSettlement); once
        // A's write settles, Call 2 reconciles settled OS bucket (without A)
        // AND prunes A from attachedKeyChain so adding C afterwards never
        // resurrects A in OS storage!
        final _FakeSecureStorage osLanded = _FakeSecureStorage(
          initialData: <String, String>{
            '${prefix}keychain': jsonEncode(<String, dynamic>{
              'version': StoreVersions.VERSION_KEYCHAIN,
            }),
            '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
              'keyA': 'valA',
              'keyB': 'valB',
              'keep': 'valKeep',
            }),
          },
        );
        final StickyFallbackSecureStore storeLanded = StickyFallbackSecureStore(
          fallbackStorage: _MemoryStore(),
          secureStorage: osLanded,
          secureStorageIoTimeout: const Duration(milliseconds: 80),
        );
        final GenericStore<String> keyChainLanded = GenericStore<String>(
          storage: storeLanded,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic v) => v as String,
        );
        storeLanded.attachedKeyChain = keyChainLanded;
        await storeLanded.init();
        await keyChainLanded.init();

        final Completer<void> writeAGate = Completer<void>();
        osLanded.onBeforeWrite = (String key) async {
          if (key == '${prefix}0.3//keychain' && !writeAGate.isCompleted) {
            await writeAGate.future;
          }
        };
        await expectLater(
          storeLanded.recordTransientSubKeyDeletions('0.3//keychain', <String>[
            'keyA',
          ]),
          throwsA(isA<TimeoutException>()),
        );
        // Start Call 2 removing B WHILE A's write is still in flight, then
        // release A's write so Call 2 waits for settlement and reconciles!
        final Future<void> deleteBFuture = storeLanded
            .recordTransientSubKeyDeletions('0.3//keychain', <String>['keyB']);
        await Future<void>.delayed(const Duration(milliseconds: 10));
        writeAGate.complete();
        await deleteBFuture.timeout(const Duration(seconds: 1));
        expect(
          jsonDecode(osLanded.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{'keep': 'valKeep'}),
        );
        expect(
          storeLanded.get('0.3//keychain'),
          equals(<String, dynamic>{'keep': 'valKeep'}),
        );
        expect(keyChainLanded.has('keyA'), isFalse);
        expect(keyChainLanded.has('keyB'), isFalse);
        await keyChainLanded.set('keyC', 'valC');
        expect(
          jsonDecode(osLanded.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{'keep': 'valKeep', 'keyC': 'valC'}),
        );

        // Subcase (b): prior timed-out write removing A FAILS when settled ->
        // next call removing B keeps A in OS bucket, _map, and
        // attachedKeyChain so retrying A deletes A cleanly!
        final _FakeSecureStorage osFailed = _FakeSecureStorage(
          initialData: <String, String>{
            '${prefix}keychain': jsonEncode(<String, dynamic>{
              'version': StoreVersions.VERSION_KEYCHAIN,
            }),
            '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
              'keyA': 'valA',
              'keyB': 'valB',
              'keep': 'valKeep',
            }),
          },
        );
        final StickyFallbackSecureStore storeFailed = StickyFallbackSecureStore(
          fallbackStorage: _MemoryStore(),
          secureStorage: osFailed,
          secureStorageIoTimeout: const Duration(milliseconds: 40),
        );
        final GenericStore<String> keyChainFailed = GenericStore<String>(
          storage: storeFailed,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic v) => v as String,
        );
        storeFailed.attachedKeyChain = keyChainFailed;
        await storeFailed.init();
        await keyChainFailed.init();

        final Completer<void> failWriteAGate = Completer<void>();
        osFailed.onBeforeWrite = (String key) async {
          if (key == '${prefix}0.3//keychain' && !failWriteAGate.isCompleted) {
            await failWriteAGate.future;
            throw StateError('delayed OS write error for A');
          }
        };
        await expectLater(
          storeFailed.recordTransientSubKeyDeletions('0.3//keychain', <String>[
            'keyA',
          ]),
          throwsA(isA<TimeoutException>()),
        );
        failWriteAGate.complete();
        await Future<void>.delayed(Duration.zero);

        await storeFailed.recordTransientSubKeyDeletions(
          '0.3//keychain',
          <String>['keyB'],
        );
        expect(
          jsonDecode(osFailed.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{'keyA': 'valA', 'keep': 'valKeep'}),
        );
        expect(
          storeFailed.get('0.3//keychain'),
          equals(<String, dynamic>{'keyA': 'valA', 'keep': 'valKeep'}),
        );
        expect(keyChainFailed.get('keyA'), equals('valA'));

        // Retrying A now removes A cleanly.
        await storeFailed.recordTransientSubKeyDeletions(
          '0.3//keychain',
          <String>['keyA'],
        );
        expect(
          jsonDecode(osFailed.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{'keep': 'valKeep'}),
        );
        expect(
          storeFailed.get('0.3//keychain'),
          equals(<String, dynamic>{'keep': 'valKeep'}),
        );
        expect(keyChainFailed.has('keyA'), isFalse);

        // Subcase (c): write succeeds in OS storage, but read-back verification
        // throws -> marks bucket uncertain so the next sub-key deletion reads
        // the settled OS bucket (without A) AND prunes stale A from
        // attachedKeyChain so adding C via GenericStore never writes A back!
        final _FakeSecureStorage osVerifyFail = _FakeSecureStorage(
          initialData: <String, String>{
            '${prefix}keychain': jsonEncode(<String, dynamic>{
              'version': StoreVersions.VERSION_KEYCHAIN,
            }),
            '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
              'keyA': 'valA',
              'keyB': 'valB',
              'keep': 'valKeep',
            }),
          },
        );
        final StickyFallbackSecureStore storeVerifyFail =
            StickyFallbackSecureStore(
              fallbackStorage: _MemoryStore(),
              secureStorage: osVerifyFail,
              secureStorageIoTimeout: const Duration(milliseconds: 40),
            );
        final GenericStore<String> keyChainVerifyFail = GenericStore<String>(
          storage: storeVerifyFail,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic v) => v as String,
        );
        storeVerifyFail.attachedKeyChain = keyChainVerifyFail;
        await storeVerifyFail.init();
        await keyChainVerifyFail.init();

        bool failNextRead = true;
        osVerifyFail.onBeforeRead = (String key) async {
          if (key == '${prefix}0.3//keychain' && failNextRead) {
            failNextRead = false;
            throw StateError('transient read-back verification failure');
          }
        };
        await expectLater(
          storeVerifyFail.recordTransientSubKeyDeletions(
            '0.3//keychain',
            <String>['keyA'],
          ),
          throwsA(isA<StateError>()),
        );
        await storeVerifyFail.recordTransientSubKeyDeletions(
          '0.3//keychain',
          <String>['keyB'],
        );
        expect(
          jsonDecode(osVerifyFail.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{'keep': 'valKeep'}),
        );
        expect(
          storeVerifyFail.get('0.3//keychain'),
          equals(<String, dynamic>{'keep': 'valKeep'}),
        );
        expect(keyChainVerifyFail.has('keyA'), isFalse);
        await keyChainVerifyFail.set('keyC', 'valC');
        expect(
          jsonDecode(osVerifyFail.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{'keep': 'valKeep', 'keyC': 'valC'}),
        );

        // Subcase (d): after A's landed write fails verification, explicitly
        // recreating A via GenericStore.set() is preserved even when B is
        // deleted afterwards, whereas adding an unrelated key D directly
        // prunes a still-stale deleted key X without resurrecting X!
        final _FakeSecureStorage osDirectSet = _FakeSecureStorage(
          initialData: <String, String>{
            '${prefix}keychain': jsonEncode(<String, dynamic>{
              'version': StoreVersions.VERSION_KEYCHAIN,
            }),
            '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
              'keyA': 'valA',
              'keyX': 'valX',
              'keyB': 'valB',
              'keep': 'valKeep',
            }),
          },
        );
        final StickyFallbackSecureStore storeDirectSet =
            StickyFallbackSecureStore(
              fallbackStorage: _MemoryStore(),
              secureStorage: osDirectSet,
              secureStorageIoTimeout: const Duration(milliseconds: 40),
            );
        final GenericStore<String> keyChainDirectSet = GenericStore<String>(
          storage: storeDirectSet,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic v) => v as String,
        );
        storeDirectSet.attachedKeyChain = keyChainDirectSet;
        await storeDirectSet.init();
        await keyChainDirectSet.init();

        int failReadsLeft = 2;
        osDirectSet.onBeforeRead = (String key) async {
          if (key == '${prefix}0.3//keychain' && failReadsLeft > 0) {
            failReadsLeft--;
            throw StateError('transient read-back verification failure');
          }
        };
        await expectLater(
          storeDirectSet.recordTransientSubKeyDeletions(
            '0.3//keychain',
            <String>['keyA'],
          ),
          throwsA(isA<StateError>()),
        );
        // Explicitly recreate keyA with the SAME value -> MUST be preserved!
        await keyChainDirectSet.set('keyA', 'valA');
        expect(
          jsonDecode(osDirectSet.data['${prefix}0.3//keychain']!),
          containsPair('keyA', 'valA'),
        );
        // Now delete keyX with failed verification (write lands), then add
        // unrelated keyD directly without deleting keyB -> stale keyX MUST be
        // pruned from both OS storage and attachedKeyChain while recreated keyA
        // stays intact!
        await expectLater(
          storeDirectSet.recordTransientSubKeyDeletions(
            '0.3//keychain',
            <String>['keyX'],
          ),
          throwsA(isA<StateError>()),
        );
        // A transient OS read error during the reconcile inside set() MUST
        // propagate without flipping the store to sticky plaintext fallback
        // and without dropping the uncertainty marker!
        bool failOneReconcileRead = true;
        osDirectSet.onBeforeRead = (String key) async {
          if (key == '${prefix}0.3//keychain' && failOneReconcileRead) {
            failOneReconcileRead = false;
            throw StateError('transient reconcile read error');
          }
        };
        await expectLater(
          keyChainDirectSet.set('keyE', 'valE'),
          throwsA(isA<StateError>()),
        );
        expect(storeDirectSet.isUsingFallback, isFalse);

        // Next GenericStore.set() reconciles cleanly, prunes stale keyX, and
        // preserves recreated keyA!
        osDirectSet.onBeforeRead = null;
        await keyChainDirectSet.set('keyD', 'valD');
        expect(keyChainDirectSet.has('keyX'), isFalse);
        expect(keyChainDirectSet.get('keyA'), equals('valA'));
        expect(
          jsonDecode(osDirectSet.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{
            'keyA': 'valA',
            'keyB': 'valB',
            'keep': 'valKeep',
            'keyE': 'valE',
            'keyD': 'valD',
          }),
        );
      },
    );

    test(
      'uncapped background preflight waits outside queue for timed-out '
      'init-time reconcile OS write and cuts over on late approval',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _FakeSecureStorage os = _FakeSecureStorage(
          initialData: <String, String>{
            '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
              'os-keep': 'os-sym',
            }),
          },
        );
        final _MemoryStore fallback = _MemoryStore();
        await fallback.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{
            'enabled': true,
            'authoritative': false,
            'keys': <String>['0.3//keychain'],
          },
        );
        await fallback.set('0.3//keychain', <String, dynamic>{
          'fb-init': 'fb-init-sym',
        });

        final Completer<void> initWriteGate = Completer<void>();
        os.onBeforeWrite = (String key) async {
          if (key == '${prefix}0.3//keychain' && !initWriteGate.isCompleted) {
            await initWriteGate.future;
          }
        };

        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: os,
          secureStorageIoTimeout: const Duration(milliseconds: 40),
        );
        await store.init();
        expect(store.isUsingFallback, isTrue);

        // Start uncapped background recovery (matching startup recovery with
        // preflightTimeout: null) while init's OS write is still pending.
        final Future<bool> bgRecovery = store.retrySecureStorage(
          preflightOutsideQueue: true,
        );

        // Wait longer than secureStorageIoTimeout: background recovery MUST
        // stay pending (not fail early) while live fallback writes succeed
        // immediately without blocking on _mutationQueue.
        await Future<void>.delayed(const Duration(milliseconds: 80));
        await store
            .set('0.3//keychain', <String, dynamic>{'fb-late': 'fb-late-sym'})
            .timeout(const Duration(seconds: 1));
        expect(store.isUsingFallback, isTrue);

        // Approve the late Keychain prompt: background recovery automatically
        // completes cutover and preserves both os-keep and fb-late!
        initWriteGate.complete();
        expect(await bgRecovery.timeout(const Duration(seconds: 1)), isTrue);
        expect(store.isUsingFallback, isFalse);
        expect(
          jsonDecode(os.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{
            'os-keep': 'os-sym',
            'fb-late': 'fb-late-sym',
          }),
        );
      },
    );

    test(
      'recordTransientSubKeyDeletions lazily loads unread legacy authoritative '
      'fallback buckets without replacing the legacy flag and propagates read '
      'failures',
      () async {
        final _MemoryStore fallback = _MemoryStore();
        // Legacy authoritative marker with NO `keys` manifest.
        await fallback.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{'enabled': true},
        );
        await fallback.set('0.3//keychain', <String, dynamic>{
          'doomed': 'val-doomed',
          'keep': 'val-keep',
        });
        await fallback.set('0.3//other', <String, dynamic>{
          'otherKey': 'otherVal',
        });

        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: _FakeSecureStorage(),
        );
        await store.init();
        expect(store.isUsingFallback, isTrue);

        // Read error on unread bucket MUST propagate so the caller retries.
        fallback.shouldFailOnGet = (String key) => key == '0.3//keychain';
        await expectLater(
          store.recordTransientSubKeyDeletions('0.3//keychain', <String>[
            'doomed',
          ]),
          throwsA(isA<StateError>()),
        );

        // Once readable, deletion BEFORE any store.get() lazily loads and
        // prunes the bucket, preserves the legacy flag without a `keys`
        // manifest, and leaves unrelated unread legacy buckets accessible.
        fallback.shouldFailOnGet = null;
        await store.recordTransientSubKeyDeletions('0.3//keychain', <String>[
          'doomed',
        ]);
        expect(
          store.get('0.3//keychain'),
          equals(<String, dynamic>{'keep': 'val-keep'}),
        );
        expect(
          fallback.get('0.3//keychain'),
          equals(<String, dynamic>{'keep': 'val-keep'}),
        );
        expect(
          fallback.get(StickyFallbackSecureStore.fallbackFlagKey)?.containsKey(
            'keys',
          ),
          isFalse,
        );
        expect(
          store.get('0.3//other'),
          equals(<String, dynamic>{'otherKey': 'otherVal'}),
        );
      },
    );

    test(
      'startup timeout reconciled read view keeps OS-only sub-keys out of '
      'plaintext fallback during subsequent GenericStore writes and deletes',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _FakeSecureStorage os = _FakeSecureStorage(
          initialData: <String, String>{
            '${prefix}keychain': jsonEncode(<String, dynamic>{
              'version': StoreVersions.VERSION_KEYCHAIN,
            }),
            '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
              'os-secret': 'top-secret',
              'os-delete-me': 'delete-secret',
              'os-rotate-me': 'old-secret',
            }),
            '${prefix}0.3//os_only': jsonEncode(<String, dynamic>{
              'pure-os': 'pure-os-secret',
            }),
          },
        );
        final _MemoryStore fallback = _MemoryStore();
        await fallback.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{
            'enabled': true,
            'authoritative': false,
            'keys': <String>['0.3//keychain'],
          },
        );
        await fallback.set('0.3//keychain', <String, dynamic>{
          'fb-init': 'fb-init-val',
        });

        final Completer<void> initWriteGate = Completer<void>();
        os.onBeforeWrite = (String key) async {
          if (key == '${prefix}0.3//keychain' && !initWriteGate.isCompleted) {
            await initWriteGate.future;
          }
        };

        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: os,
          secureStorageIoTimeout: const Duration(milliseconds: 40),
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: store,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic v) => v as String,
        );
        store.attachedKeyChain = liveKeyChain;
        await store.init();
        await liveKeyChain.init();
        expect(store.isUsingFallback, isTrue);

        // Pre-existing OS-only keys are readable in memory by Reown.
        expect(liveKeyChain.get('os-secret'), equals('top-secret'));
        expect(liveKeyChain.get('os-delete-me'), equals('delete-secret'));
        expect(liveKeyChain.get('fb-init'), equals('fb-init-val'));

        // Adding a new key via GenericStore.set() persists the full live map
        // through StickyFallbackSecureStore.set(), but MUST NOT copy unchanged
        // OS-only keys into plaintext fallback storage!
        await liveKeyChain.set('fb-new', 'fb-new-val');
        expect(
          fallback.get('0.3//keychain'),
          equals(<String, dynamic>{
            'fb-init': 'fb-init-val',
            'fb-new': 'fb-new-val',
          }),
        );
        expect(store.get('0.3//keychain')?['os-secret'], equals('top-secret'));

        // Re-persisting an OS-only bucket with unchanged entries creates no
        // plaintext entry; adding a new sub-key writes ONLY the new sub-key.
        await store.set('0.3//os_only', <String, dynamic>{
          'pure-os': 'pure-os-secret',
        });
        expect(fallback.has('0.3//os_only'), isFalse);
        await store.set('0.3//os_only', <String, dynamic>{
          'pure-os': 'pure-os-secret',
          'new-in-os-only': 'new-val',
        });
        expect(
          fallback.get('0.3//os_only'),
          equals(<String, dynamic>{'new-in-os-only': 'new-val'}),
        );

        // Deleting an OS-only sub-key records a deletion tombstone without
        // exposing remaining OS-only keys to plaintext, and rotating an OS-only
        // sub-key persists only the newly generated replacement value.
        await store.recordTransientSubKeyDeletions('0.3//keychain', <String>[
          'os-delete-me',
        ]);
        expect(
          fallback.get('0.3//keychain')?.containsKey('os-secret'),
          isFalse,
        );
        await liveKeyChain.set('os-rotate-me', 'rotated-secret');
        expect(
          fallback.get('0.3//keychain'),
          equals(<String, dynamic>{
            'fb-init': 'fb-init-val',
            'fb-new': 'fb-new-val',
            'os-rotate-me': 'rotated-secret',
          }),
        );

        // Once the prompt settles, Retry merges cleanly back into OS Keychain
        // preserving untouched OS-only secrets, applying deletion & rotation,
        // and cleaning up all plaintext fallback entries!
        initWriteGate.complete();
        expect(await store.retrySecureStorage(), isTrue);
        expect(store.isUsingFallback, isFalse);
        expect(
          jsonDecode(os.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{
            'os-secret': 'top-secret',
            'os-rotate-me': 'rotated-secret',
            'fb-init': 'fb-init-val',
            'fb-new': 'fb-new-val',
          }),
        );
        expect(
          jsonDecode(os.data['${prefix}0.3//os_only']!),
          equals(<String, dynamic>{
            'pure-os': 'pure-os-secret',
            'new-in-os-only': 'new-val',
          }),
        );
        expect(fallback.has('0.3//keychain'), isFalse);
        expect(fallback.has('0.3//os_only'), isFalse);
      },
    );

    test(
      'retry and cold restart preserve OS-only retry-written sub-keys when an '
      'unrelated sub-key is added after startup timeout read view, while '
      'explicit tombstones still take precedence',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;

        Future<
          ({
            _FakeSecureStorage os,
            _MemoryStore fallback,
            StickyFallbackSecureStore store,
            Completer<void> otherWriteGate,
          })
        >
        setupMissingPlaintextTimeout() async {
          final _FakeSecureStorage os = _FakeSecureStorage(
            initialData: <String, String>{
              '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
                'osA': 'os-secret-a',
                'fbKey': 'retry-written-secret',
              }),
            },
          );
          final _MemoryStore fallback = _MemoryStore();
          await fallback.set(
            StickyFallbackSecureStore.fallbackFlagKey,
            <String, dynamic>{
              'enabled': true,
              'authoritative': false,
              'keys': <String>['0.3//keychain', '0.3//other'],
              'retrySubKeys': <String, List<String>>{
                '0.3//keychain': <String>['fbKey'],
              },
            },
          );
          // No plaintext 0.3//keychain; only plaintext 0.3//other exists.
          await fallback.set('0.3//other', <String, dynamic>{'k': 'v'});

          final Completer<void> otherWriteGate = Completer<void>();
          os.onBeforeWrite = (String key) async {
            if (key == '${prefix}0.3//other' && !otherWriteGate.isCompleted) {
              await otherWriteGate.future;
            }
          };

          final StickyFallbackSecureStore store = StickyFallbackSecureStore(
            fallbackStorage: fallback,
            secureStorage: os,
            secureStorageIoTimeout: const Duration(milliseconds: 40),
          );
          await store.init();
          expect(store.isUsingFallback, isTrue);
          return (
            os: os,
            fallback: fallback,
            store: store,
            otherWriteGate: otherWriteGate,
          );
        }

        // Subcase (0): in-process retry WITHOUT any set() call exercises the
        // missing-plaintext skip branch and preserves both osA and fbKey.
        final ({
          _FakeSecureStorage os,
          _MemoryStore fallback,
          StickyFallbackSecureStore store,
          Completer<void> otherWriteGate,
        })
        noSetRetry = await setupMissingPlaintextTimeout();
        noSetRetry.otherWriteGate.complete();
        expect(await noSetRetry.store.retrySecureStorage(), isTrue);
        expect(noSetRetry.store.isUsingFallback, isFalse);
        expect(
          jsonDecode(noSetRetry.os.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{
            'osA': 'os-secret-a',
            'fbKey': 'retry-written-secret',
          }),
        );

        // Subcase (a): in-process retry after adding an unrelated sub-key ->
        // plaintext contains ONLY the new sub-key (no OS-only secrets), and
        // retry preserves osA, fbKey, and newKey in OS storage!
        final ({
          _FakeSecureStorage os,
          _MemoryStore fallback,
          StickyFallbackSecureStore store,
          Completer<void> otherWriteGate,
        })
        inProc = await setupMissingPlaintextTimeout();
        await inProc.store.set('0.3//keychain', <String, dynamic>{
          'osA': 'os-secret-a',
          'fbKey': 'retry-written-secret',
          'newKey': 'new-val',
        });
        expect(
          inProc.fallback.get('0.3//keychain'),
          equals(<String, dynamic>{'newKey': 'new-val'}),
        );
        inProc.otherWriteGate.complete();
        expect(await inProc.store.retrySecureStorage(), isTrue);
        expect(inProc.store.isUsingFallback, isFalse);
        expect(
          jsonDecode(inProc.os.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{
            'osA': 'os-secret-a',
            'fbKey': 'retry-written-secret',
            'newKey': 'new-val',
          }),
        );

        // Subcase (b): cold restart after adding an unrelated sub-key ->
        // startup reconciliation MUST preserve fbKey (not treat its absence
        // from plaintext as a deletion!) alongside osA and newKey.
        final ({
          _FakeSecureStorage os,
          _MemoryStore fallback,
          StickyFallbackSecureStore store,
          Completer<void> otherWriteGate,
        })
        restartCase = await setupMissingPlaintextTimeout();
        await restartCase.store.set('0.3//keychain', <String, dynamic>{
          'osA': 'os-secret-a',
          'fbKey': 'retry-written-secret',
          'newKey': 'new-val',
        });
        expect(
          restartCase.fallback.get('0.3//keychain'),
          equals(<String, dynamic>{'newKey': 'new-val'}),
        );
        restartCase.otherWriteGate.complete();
        restartCase.os.onBeforeWrite = null;
        await Future<void>.delayed(Duration.zero);

        final StickyFallbackSecureStore restarted = StickyFallbackSecureStore(
          fallbackStorage: restartCase.fallback,
          secureStorage: restartCase.os,
        );
        await restarted.init();
        expect(restarted.isUsingFallback, isFalse);
        expect(
          jsonDecode(restartCase.os.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{
            'osA': 'os-secret-a',
            'fbKey': 'retry-written-secret',
            'newKey': 'new-val',
          }),
        );

        // Subcase (c): explicit tombstone for fbKey STILL takes precedence
        // across cold restart without leaking osA into plaintext!
        final ({
          _FakeSecureStorage os,
          _MemoryStore fallback,
          StickyFallbackSecureStore store,
          Completer<void> otherWriteGate,
        })
        tombstoneCase = await setupMissingPlaintextTimeout();
        await tombstoneCase.store.set('0.3//keychain', <String, dynamic>{
          'osA': 'os-secret-a',
          'fbKey': 'retry-written-secret',
          'newKey': 'new-val',
        });
        await tombstoneCase.store.recordTransientSubKeyDeletions(
          '0.3//keychain',
          <String>['fbKey'],
        );
        expect(
          tombstoneCase.fallback.get('0.3//keychain'),
          equals(<String, dynamic>{'newKey': 'new-val'}),
        );
        tombstoneCase.otherWriteGate.complete();
        tombstoneCase.os.onBeforeWrite = null;
        await Future<void>.delayed(Duration.zero);

        final StickyFallbackSecureStore restartedAfterTombstone =
            StickyFallbackSecureStore(
              fallbackStorage: tombstoneCase.fallback,
              secureStorage: tombstoneCase.os,
            );
        await restartedAfterTombstone.init();
        expect(restartedAfterTombstone.isUsingFallback, isFalse);
        expect(
          jsonDecode(tombstoneCase.os.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{'osA': 'os-secret-a', 'newKey': 'new-val'}),
        );
      },
    );

    test(
      'same-value recreation during fallback migration is preserved while '
      'untouched stale deleted sub-key is pruned',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;

        Future<
          ({
            _FakeSecureStorage os,
            _MemoryStore fallback,
            StickyFallbackSecureStore store,
            GenericStore<String> keyChain,
            Completer<void> migrationGateEntered,
            Completer<void> releaseMigrationGate,
            Future<void> setCFuture,
          })
        >
        startMigrationAfterUncertainDelete() async {
          final _FakeSecureStorage os = _FakeSecureStorage(
            initialData: <String, String>{
              '${prefix}keychain': jsonEncode(<String, dynamic>{
                'version': StoreVersions.VERSION_KEYCHAIN,
              }),
              '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
                'keyA': 'valA',
                'keyB': 'valB',
              }),
            },
          );
          final _MemoryStore fallback = _MemoryStore();
          final StickyFallbackSecureStore store = StickyFallbackSecureStore(
            fallbackStorage: fallback,
            secureStorage: os,
            secureStorageIoTimeout: const Duration(milliseconds: 50),
          );
          final GenericStore<String> keyChain = GenericStore<String>(
            storage: store,
            context: StoreVersions.CONTEXT_KEYCHAIN,
            version: StoreVersions.VERSION_KEYCHAIN,
            fromJson: (dynamic v) => v as String,
          );
          store.attachedKeyChain = keyChain;
          await store.init();
          await keyChain.init();

          // Delete keyA: write lands in OS, read-back verification throws so
          // keyA remains in keyChain.data and _uncertainOsSubKeyDeletions.
          bool failVerifyRead = true;
          os.onBeforeRead = (String key) async {
            if (key == '${prefix}0.3//keychain' && failVerifyRead) {
              failVerifyRead = false;
              throw StateError('verify read failed');
            }
          };
          await expectLater(
            store.recordTransientSubKeyDeletions('0.3//keychain', <String>[
              'keyA',
            ]),
            throwsA(isA<StateError>()),
          );
          // Make the next OS write fail (triggering authoritative fallback
          // migration) and pause inside migration before fallbackFlagKey
          // commits.
          os
            ..onBeforeRead = null
            ..onBeforeWrite = (String key) async {
              if (key == '${prefix}0.3//keychain') {
                throw StateError('OS keychain write broken');
              }
            };
          final Completer<void> migrationGateEntered = Completer<void>();
          final Completer<void> releaseMigrationGate = Completer<void>();
          fallback.onBeforeSet = (String key) async {
            if (key == '0.3//keychain' && !migrationGateEntered.isCompleted) {
              migrationGateEntered.complete();
              await releaseMigrationGate.future;
            }
          };

          final Future<void> setCFuture = keyChain.set('keyC', 'valC');
          await migrationGateEntered.future.timeout(const Duration(seconds: 1));
          return (
            os: os,
            fallback: fallback,
            store: store,
            keyChain: keyChain,
            migrationGateEntered: migrationGateEntered,
            releaseMigrationGate: releaseMigrationGate,
            setCFuture: setCFuture,
          );
        }

        // Subcase (a): same-value recreation keyChain.set('keyA', 'valA')
        // arrives WHILE migration is paused -> MUST NOT prune keyA from live
        // keyChain.data, so queued recreation persists keyA into fallback!
        final ({
          _FakeSecureStorage os,
          _MemoryStore fallback,
          StickyFallbackSecureStore store,
          GenericStore<String> keyChain,
          Completer<void> migrationGateEntered,
          Completer<void> releaseMigrationGate,
          Future<void> setCFuture,
        })
        recreated = await startMigrationAfterUncertainDelete();
        final Future<void> recreateAFuture = recreated.keyChain.set(
          'keyA',
          'valA',
        );
        recreated.releaseMigrationGate.complete();
        await recreated.setCFuture;
        await recreateAFuture;
        expect(recreated.store.isUsingFallback, isTrue);
        expect(recreated.keyChain.get('keyA'), equals('valA'));
        expect(
          recreated.fallback.get('0.3//keychain'),
          equals(<String, dynamic>{
            'keyA': 'valA',
            'keyB': 'valB',
            'keyC': 'valC',
          }),
        );

        // Subcase (b): no-recreation control -> stale keyA IS pruned from live
        // keyChain.data and absent from fallback storage!
        final ({
          _FakeSecureStorage os,
          _MemoryStore fallback,
          StickyFallbackSecureStore store,
          GenericStore<String> keyChain,
          Completer<void> migrationGateEntered,
          Completer<void> releaseMigrationGate,
          Future<void> setCFuture,
        })
        control = await startMigrationAfterUncertainDelete();
        control.releaseMigrationGate.complete();
        await control.setCFuture;
        expect(control.store.isUsingFallback, isTrue);
        expect(control.keyChain.has('keyA'), isFalse);
        expect(
          control.fallback.get('0.3//keychain'),
          equals(<String, dynamic>{'keyB': 'valB', 'keyC': 'valC'}),
        );
      },
    );

    test(
      'startup sub-key-deletion-only OS write failure keeps erasure pending '
      'when OS preserves survivors (even with nonempty no-op manifest), '
      'restores or migrates survivors on destructive failure, and retains '
      'tombstones for undecodable OS buckets',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;

        // Subcase (a): nonempty fallback manifest whose entries schedule NO
        // independent OS write (identical version bucket + empty keychain
        // bucket) + rejected OS write leaving OS bucket intact -> stays in
        // non-authoritative reconciled read view without copying surviving
        // OS-only keys to plaintext!
        final _FakeSecureStorage osRejected = _FakeSecureStorage(
          initialData: <String, String>{
            '${prefix}keychain': jsonEncode(<String, dynamic>{
              'version': StoreVersions.VERSION_KEYCHAIN,
            }),
            '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
              'doomed': 'del-secret',
              'surviving': 'os-only-secret',
            }),
          },
        );
        final _MemoryStore fallbackRejected = _MemoryStore();
        await fallbackRejected.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{
            'enabled': true,
            'authoritative': false,
            'keys': <String>['keychain', '0.3//keychain'],
            'deletedSubKeys': <String, List<String>>{
              '0.3//keychain': <String>['doomed'],
            },
          },
        );
        await fallbackRejected.set('keychain', <String, dynamic>{
          'version': StoreVersions.VERSION_KEYCHAIN,
        });
        await fallbackRejected.set('0.3//keychain', <String, dynamic>{});

        osRejected.onBeforeWrite = (String key) async {
          if (key == '${prefix}0.3//keychain') {
            throw StateError('OS keychain write denied');
          }
        };

        final StickyFallbackSecureStore storeRejected =
            StickyFallbackSecureStore(
              fallbackStorage: fallbackRejected,
              secureStorage: osRejected,
            );
        await storeRejected.init();

        expect(storeRejected.isUsingFallback, isTrue);
        expect(
          fallbackRejected.get('0.3//keychain'),
          equals(<String, dynamic>{}),
        );
        expect(
          fallbackRejected.get(
            StickyFallbackSecureStore.fallbackFlagKey,
          )?['authoritative'],
          isFalse,
        );
        expect(
          storeRejected.get('0.3//keychain'),
          equals(<String, dynamic>{'surviving': 'os-only-secret'}),
        );

        osRejected.onBeforeWrite = null;
        expect(await storeRejected.retrySecureStorage(), isTrue);
        expect(storeRejected.isUsingFallback, isFalse);
        expect(
          jsonDecode(osRejected.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{'surviving': 'os-only-secret'}),
        );
        expect(
          fallbackRejected.has(StickyFallbackSecureStore.fallbackFlagKey),
          isFalse,
        );

        // Subcase (b): destructive OS write failure (e.g. Windows
        // std::ios::trunc removing/corrupting the OS bucket) where restore
        // also fails -> MUST preserve surviving keys in authoritative fallback
        // so restart/retry does not permanently lose them!
        final _FakeSecureStorage osTruncated = _FakeSecureStorage(
          initialData: <String, String>{
            '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
              'doomed': 'del-secret',
              'surviving': 'os-only-secret',
            }),
          },
        );
        final _MemoryStore fallbackTruncated = _MemoryStore();
        await fallbackTruncated.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{
            'enabled': true,
            'authoritative': false,
            'keys': <String>[],
            'deletedSubKeys': <String, List<String>>{
              '0.3//keychain': <String>['doomed'],
            },
          },
        );
        osTruncated.onBeforeWrite = (String key) async {
          if (key == '${prefix}0.3//keychain') {
            osTruncated.data.remove(key);
            throw StateError('destructive trunc write error');
          }
        };

        final StickyFallbackSecureStore storeTruncated =
            StickyFallbackSecureStore(
              fallbackStorage: fallbackTruncated,
              secureStorage: osTruncated,
            );
        await storeTruncated.init();

        expect(storeTruncated.isUsingFallback, isTrue);
        expect(
          fallbackTruncated.get(
            StickyFallbackSecureStore.fallbackFlagKey,
          )?['authoritative'],
          isTrue,
        );
        expect(
          fallbackTruncated.get('0.3//keychain'),
          equals(<String, dynamic>{'surviving': 'os-only-secret'}),
        );
        // Restart + retry recovers surviving key cleanly into OS storage.
        osTruncated.onBeforeWrite = null;
        final StickyFallbackSecureStore relaunchedTruncated =
            StickyFallbackSecureStore(
              fallbackStorage: fallbackTruncated,
              secureStorage: osTruncated,
            );
        await relaunchedTruncated.init();
        expect(
          relaunchedTruncated.get('0.3//keychain'),
          equals(<String, dynamic>{'surviving': 'os-only-secret'}),
        );
        expect(await relaunchedTruncated.retrySecureStorage(), isTrue);
        expect(
          jsonDecode(osTruncated.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{'surviving': 'os-only-secret'}),
        );

        // Subcase (c): destructive write failure where restoring the original
        // OS bucket succeeds -> original OS bucket is restored intact and
        // surviving keys are NOT exposed to plaintext!
        final _FakeSecureStorage osRestored = _FakeSecureStorage(
          initialData: <String, String>{
            '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
              'doomed': 'del-secret',
              'surviving': 'os-only-secret',
            }),
          },
        );
        final _MemoryStore fallbackRestored = _MemoryStore();
        await fallbackRestored.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{
            'enabled': true,
            'authoritative': false,
            'keys': <String>[],
            'deletedSubKeys': <String, List<String>>{
              '0.3//keychain': <String>['doomed'],
            },
          },
        );
        bool failFirstWrite = true;
        osRestored.onBeforeWrite = (String key) async {
          if (key == '${prefix}0.3//keychain' && failFirstWrite) {
            failFirstWrite = false;
            osRestored.data.remove(key);
            throw StateError('transient trunc error');
          }
        };

        final StickyFallbackSecureStore storeRestored =
            StickyFallbackSecureStore(
              fallbackStorage: fallbackRestored,
              secureStorage: osRestored,
            );
        await storeRestored.init();
        expect(storeRestored.isUsingFallback, isTrue);
        expect(fallbackRestored.has('0.3//keychain'), isFalse);
        expect(
          fallbackRestored.get(
            StickyFallbackSecureStore.fallbackFlagKey,
          )?['deletedSubKeys'],
          equals(<String, dynamic>{
            '0.3//keychain': <String>['doomed'],
          }),
        );
        expect(
          storeRestored.get('0.3//keychain'),
          equals(<String, dynamic>{'surviving': 'os-only-secret'}),
        );
        expect(
          jsonDecode(osRestored.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{
            'doomed': 'del-secret',
            'surviving': 'os-only-secret',
          }),
        );
        // A follow-up retry succeeds and prunes 'doomed' from OS storage.
        expect(await storeRestored.retrySecureStorage(), isTrue);
        expect(storeRestored.isUsingFallback, isFalse);
        expect(
          jsonDecode(osRestored.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{'surviving': 'os-only-secret'}),
        );

        // Subcase (d): undecodable target OS bucket (JSON `[]` or malformed
        // JSON) alongside a decodable OS bucket MUST keep the sub-key tombstone
        // and fallback update pending on startup, expose the filtered fallback
        // entry in getAll()/keys/get(), leave sibling buckets untouched, return
        // false on retry, and retire cleanly when superseded by deletedKeys.
        final _FakeSecureStorage osUndecodable = _FakeSecureStorage(
          initialData: <String, String>{
            '${prefix}0.3//keychain': '[]',
            '${prefix}0.3//corrupt': '{not-valid-json',
            '${prefix}0.3//other': jsonEncode(<String, dynamic>{'k': 'v'}),
          },
        );
        final _MemoryStore fallbackUndecodable = _MemoryStore();
        await fallbackUndecodable.set('0.3//corrupt', <String, dynamic>{
          'doomed-corrupt': 'gone',
          'kept-corrupt': 'visible',
        });
        await fallbackUndecodable.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{
            'enabled': true,
            'authoritative': false,
            'keys': <String>['0.3//corrupt'],
            'deletedSubKeys': <String, List<String>>{
              '0.3//keychain': <String>['doomed'],
              '0.3//corrupt': <String>['doomed-corrupt'],
            },
          },
        );
        final StickyFallbackSecureStore storeUndecodable =
            StickyFallbackSecureStore(
              fallbackStorage: fallbackUndecodable,
              secureStorage: osUndecodable,
            );
        await storeUndecodable.init();
        expect(storeUndecodable.isUsingFallback, isTrue);
        expect(
          fallbackUndecodable.has(StickyFallbackSecureStore.fallbackFlagKey),
          isTrue,
        );
        expect(osUndecodable.data['${prefix}0.3//keychain'], equals('[]'));
        expect(
          osUndecodable.data['${prefix}0.3//corrupt'],
          equals('{not-valid-json'),
        );
        expect(
          jsonDecode(osUndecodable.data['${prefix}0.3//other']!),
          equals(<String, dynamic>{'k': 'v'}),
        );
        expect(storeUndecodable.keys, contains('${prefix}0.3//corrupt'));
        expect(storeUndecodable.keys, contains('${prefix}0.3//other'));
        expect(
          storeUndecodable.get('0.3//corrupt'),
          equals(<String, dynamic>{'kept-corrupt': 'visible'}),
        );
        expect(
          storeUndecodable.getAll(),
          contains(equals(<String, dynamic>{'kept-corrupt': 'visible'})),
        );
        expect(await storeUndecodable.retrySecureStorage(), isFalse);

        // Superseding whole-bucket deletes remove both undecodable OS entries
        // and retire fallbackFlagKey cleanly while keeping 0.3//other intact.
        await fallbackUndecodable.delete('0.3//corrupt');
        await fallbackUndecodable.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{
            'enabled': true,
            'authoritative': false,
            'keys': <String>[],
            'deletedKeys': <String>['0.3//keychain', '0.3//corrupt'],
            'deletedSubKeys': <String, List<String>>{
              '0.3//keychain': <String>['doomed'],
              '0.3//corrupt': <String>['doomed-corrupt'],
            },
          },
        );
        final StickyFallbackSecureStore storeSupersede =
            StickyFallbackSecureStore(
              fallbackStorage: fallbackUndecodable,
              secureStorage: osUndecodable,
            );
        await storeSupersede.init();
        expect(storeSupersede.isUsingFallback, isFalse);
        expect(
          osUndecodable.data.containsKey('${prefix}0.3//keychain'),
          isFalse,
        );
        expect(
          osUndecodable.data.containsKey('${prefix}0.3//corrupt'),
          isFalse,
        );
        expect(
          jsonDecode(osUndecodable.data['${prefix}0.3//other']!),
          equals(<String, dynamic>{'k': 'v'}),
        );
        expect(
          fallbackUndecodable.has(StickyFallbackSecureStore.fallbackFlagKey),
          isFalse,
        );

        // Subcase (e): sub-key-deletion-only startup where the write is denied
        // AND the subsequent verification read also throws or times out (e.g.
        // macOS Keychain ACL denial) MUST stay in non-authoritative read view
        // without copying OS-only keys to plaintext (CWE-312).
        for (final bool timeoutVerificationRead in <bool>[false, true]) {
          final _FakeSecureStorage osReadDenied = _FakeSecureStorage(
            initialData: <String, String>{
              '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
                'doomed': 'del-secret',
                'surviving': 'os-only-secret',
              }),
            },
          );
          final _MemoryStore fallbackReadDenied = _MemoryStore();
          await fallbackReadDenied.set(
            StickyFallbackSecureStore.fallbackFlagKey,
            <String, dynamic>{
              'enabled': true,
              'authoritative': false,
              'keys': <String>[],
              'deletedSubKeys': <String, List<String>>{
                '0.3//keychain': <String>['doomed'],
              },
            },
          );
          osReadDenied
            ..shouldFailOnWrite =
                ((String key) => key == '${prefix}0.3//keychain')
            ..onBeforeRead = ((String key) async {
              if (key == '${prefix}0.3//keychain') {
                if (timeoutVerificationRead) {
                  await Future<void>.delayed(const Duration(milliseconds: 200));
                } else {
                  throw StateError('keychain ACL read denied');
                }
              }
            });
          final StickyFallbackSecureStore storeReadDenied =
              StickyFallbackSecureStore(
                fallbackStorage: fallbackReadDenied,
                secureStorage: osReadDenied,
                secureStorageIoTimeout: const Duration(milliseconds: 40),
              );
          await storeReadDenied.init();
          expect(storeReadDenied.isUsingFallback, isTrue);
          expect(storeReadDenied.isUsingNonAuthoritativeFallback, isTrue);
          expect(fallbackReadDenied.has('0.3//keychain'), isFalse);
          expect(
            fallbackReadDenied.get(
              StickyFallbackSecureStore.fallbackFlagKey,
            )?['authoritative'],
            isFalse,
          );
          expect(
            storeReadDenied.get('0.3//keychain'),
            equals(<String, dynamic>{'surviving': 'os-only-secret'}),
          );
          osReadDenied
            ..shouldFailOnWrite = null
            ..onBeforeRead = null;
          expect(await storeReadDenied.retrySecureStorage(), isTrue);
          expect(
            jsonDecode(osReadDenied.data['${prefix}0.3//keychain']!),
            equals(<String, dynamic>{'surviving': 'os-only-secret'}),
          );
        }

        // Subcase (f): a leftover probe entry (`<prefix>secure_store_probe`) on
        // an otherwise empty OS keychain MUST NOT count as an undecodable OS
        // entry or prevent restoring an empty/non-authoritative fallback flag.
        final _FakeSecureStorage osProbeOnly = _FakeSecureStorage(
          initialData: <String, String>{'${prefix}secure_store_probe': 'ok'},
        );
        final _MemoryStore fallbackProbeOnly = _MemoryStore();
        await fallbackProbeOnly.set('0.3//keychain', <String, dynamic>{
          'fresh': 'secret',
        });
        await fallbackProbeOnly.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{
            'enabled': true,
            'authoritative': false,
            'keys': <String>['0.3//keychain'],
          },
        );
        final StickyFallbackSecureStore storeProbeOnly =
            StickyFallbackSecureStore(
              fallbackStorage: fallbackProbeOnly,
              secureStorage: osProbeOnly,
            );
        await storeProbeOnly.init();
        expect(storeProbeOnly.isUsingFallback, isTrue);
        expect(
          storeProbeOnly.get('0.3//keychain'),
          equals(<String, dynamic>{'fresh': 'secret'}),
        );
        expect(await storeProbeOnly.retrySecureStorage(), isTrue);
        expect(
          jsonDecode(osProbeOnly.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{'fresh': 'secret'}),
        );

        // Subcase (g): an unrelated undecodable OS row (`[]`) MUST NOT trigger
        // startup migration of fallback keys before Web3WalletService checks a
        // pending full-reset marker, while a targeted undecodable tombstone
        // still keeps fallback active.
        final _FakeSecureStorage osUnrelatedUndecodable = _FakeSecureStorage(
          initialData: <String, String>{'${prefix}0.3//unrelated': '[]'},
        );
        final _MemoryStore fallbackPendingReset = _MemoryStore();
        await fallbackPendingReset.set('0.3//keychain', <String, dynamic>{
          'reset-me': 'secret',
        });
        await fallbackPendingReset.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{
            'enabled': true,
            'authoritative': false,
            'keys': <String>['0.3//keychain'],
          },
        );
        final StickyFallbackSecureStore storeUnrelatedUndecodable =
            StickyFallbackSecureStore(
              fallbackStorage: fallbackPendingReset,
              secureStorage: osUnrelatedUndecodable,
            );
        await storeUnrelatedUndecodable.init();
        expect(storeUnrelatedUndecodable.isUsingFallback, isTrue);
        expect(
          osUnrelatedUndecodable.data.containsKey('${prefix}0.3//keychain'),
          isFalse,
        );
        expect(
          storeUnrelatedUndecodable.get('0.3//keychain'),
          equals(<String, dynamic>{'reset-me': 'secret'}),
        );

        // Subcase (h): destructive erasure write (removes or truncates OS
        // bucket) + unreadable verification read OR write TimeoutException on
        // a nonempty no-op manifest MUST keep zero plaintext exposure
        // (CWE-312) yet retain survivors in memory so Retry heals OS storage
        // once I/O recovers (and explicit sub-key tombstones still prevent
        // resurrecting a later-deleted survivor)!
        for (final String mode in <String>[
          'remove-and-read-error',
          'truncate-and-read-error',
          'truncate-delete-all-survivors',
          'remove-and-timeout',
        ]) {
          final _FakeSecureStorage osDestructiveUnreadable = _FakeSecureStorage(
            initialData: <String, String>{
              '${prefix}keychain': jsonEncode(<String, dynamic>{
                'version': '0.3',
              }),
              '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
                'doomed': 'del-secret',
                'surviving': 'os-only-secret',
                'deleted-later': 'later-secret',
              }),
            },
          );
          final _MemoryStore fallbackDestructiveUnreadable = _MemoryStore();
          await fallbackDestructiveUnreadable.set('keychain', <String, dynamic>{
            'version': '0.3',
          });
          await fallbackDestructiveUnreadable.set(
            '0.3//keychain',
            <String, dynamic>{},
          );
          await fallbackDestructiveUnreadable.set(
            StickyFallbackSecureStore.fallbackFlagKey,
            <String, dynamic>{
              'enabled': true,
              'authoritative': false,
              'keys': <String>['keychain', '0.3//keychain'],
              'deletedSubKeys': <String, List<String>>{
                '0.3//keychain': <String>['doomed'],
              },
            },
          );
          osDestructiveUnreadable
            ..onBeforeWrite = ((String key) async {
              if (key == '${prefix}0.3//keychain') {
                if (mode == 'truncate-and-read-error' ||
                    mode == 'truncate-delete-all-survivors') {
                  osDestructiveUnreadable.data[key] = '{truncated';
                } else {
                  osDestructiveUnreadable.data.remove(key);
                }
                if (mode == 'remove-and-timeout') {
                  throw TimeoutException('destructive write timed out');
                }
                throw StateError('destructive write failure');
              }
            })
            ..onBeforeRead = ((String key) async {
              if (key == '${prefix}0.3//keychain') {
                throw StateError('verification read also failed');
              }
            });

          final StickyFallbackSecureStore storeDestructiveUnreadable =
              StickyFallbackSecureStore(
                fallbackStorage: fallbackDestructiveUnreadable,
                secureStorage: osDestructiveUnreadable,
              );
          await storeDestructiveUnreadable.init();
          expect(storeDestructiveUnreadable.isUsingFallback, isTrue);
          expect(
            storeDestructiveUnreadable.isUsingNonAuthoritativeFallback,
            isTrue,
          );
          // Zero plaintext exposure of OS-only survivors.
          expect(
            fallbackDestructiveUnreadable.get('0.3//keychain'),
            equals(<String, dynamic>{}),
          );
          expect(
            fallbackDestructiveUnreadable.get(
              StickyFallbackSecureStore.fallbackFlagKey,
            )?['authoritative'],
            isFalse,
          );
          expect(
            storeDestructiveUnreadable.get('0.3//keychain'),
            equals(<String, dynamic>{
              'surviving': 'os-only-secret',
              'deleted-later': 'later-secret',
            }),
          );

          // Explicitly tombstoning sub-keys while in fallback MUST NOT be
          // resurrected when Retry heals OS, and deleting ALL remaining
          // survivors on a truncated bucket MUST still let Retry repair the
          // malformed OS bucket into an empty map!
          final List<String> laterDeletedSubKeys =
              mode == 'truncate-delete-all-survivors'
              ? <String>['deleted-later', 'surviving']
              : <String>['deleted-later'];
          await storeDestructiveUnreadable.recordTransientSubKeyDeletions(
            '0.3//keychain',
            laterDeletedSubKeys,
          );

          // Once OS I/O recovers, Retry MUST heal OS storage cleanly!
          osDestructiveUnreadable
            ..onBeforeWrite = null
            ..onBeforeRead = null;
          expect(await storeDestructiveUnreadable.retrySecureStorage(), isTrue);
          expect(storeDestructiveUnreadable.isUsingFallback, isFalse);
          expect(
            jsonDecode(
              osDestructiveUnreadable.data['${prefix}0.3//keychain']!,
            ),
            equals(
              mode == 'truncate-delete-all-survivors'
                  ? <String, dynamic>{}
                  : <String, dynamic>{'surviving': 'os-only-secret'},
            ),
          );
        }
      },
    );

    test(
      'failed plaintext bucket prune still invalidates attached keychain and '
      'preserves durable tombstone and explicit recreations',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final _FakeSecureStorage os = _FakeSecureStorage(
          initialData: <String, String>{
            '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
              'keep-topic': 'keep-secret',
              'deleted-topic': 'deleted-secret',
              'recreated-topic': 'old-recreated',
            }),
          },
          failReads: true,
        );
        final _MemoryStore fallback = _MemoryStore();
        await fallback.set('keychain', <String, dynamic>{
          'version': StoreVersions.VERSION_KEYCHAIN,
        });
        await fallback.set('0.3//keychain', <String, dynamic>{
          'keep-topic': 'keep-secret',
          'deleted-topic': 'deleted-secret',
          'recreated-topic': 'old-recreated',
        });
        await fallback.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{
            'enabled': true,
            'authoritative': false,
            'keys': <String>['keychain', '0.3//keychain'],
          },
        );

        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: os,
        );
        final GenericStore<String> keyChain = GenericStore<String>(
          storage: store,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        store.attachedKeyChain = keyChain;
        await store.init();
        await keyChain.init();
        expect(store.isUsingNonAuthoritativeFallback, isTrue);
        expect(keyChain.data['deleted-topic'], equals('deleted-secret'));

        // Fail ONLY the plaintext bucket rewrite (after fallbackFlagKey
        // durably commits the tombstone), while simulating an explicit
        // recreation of recreated-topic during the flag write.
        fallback
          ..onBeforeSet = ((String key) async {
            if (key == StickyFallbackSecureStore.fallbackFlagKey) {
              keyChain.data['recreated-topic'] = 'fresh-recreated';
              keyChain.onUpdate.broadcast(
                StoreUpdateEvent<String>('recreated-topic', 'fresh-recreated'),
              );
            }
          })
          ..shouldFailOnSet = ((String key) => key == '0.3//keychain');

        await expectLater(
          store.recordTransientSubKeyDeletions('0.3//keychain', const <String>[
            'deleted-topic',
            'recreated-topic',
          ]),
          throwsStateError,
        );

        // Even though the plaintext bucket prune threw, stale deleted-topic
        // MUST already be removed from keyChain.data and _map while explicit
        // recreation of recreated-topic is preserved.
        expect(keyChain.data.containsKey('deleted-topic'), isFalse);
        expect(keyChain.data['recreated-topic'], equals('fresh-recreated'));
        expect(
          store.get('0.3//keychain')?.containsKey('deleted-topic'),
          isFalse,
        );
        // Plaintext bucket on disk still has deleted-topic (cleanup remains
        // retryable once disk writes recover).
        expect(
          fallback.get('0.3//keychain')?.containsKey('deleted-topic'),
          isTrue,
        );

        // Now plaintext writes recover and the SDK persists an unrelated key
        // using its live keyChain.data map: deleted-topic MUST stay tombstoned
        // and NOT be resurrected, while unrelated-topic and fresh-recreated
        // persist cleanly!
        fallback
          ..onBeforeSet = null
          ..shouldFailOnSet = null;
        await keyChain.set('unrelated-topic', 'unrelated-secret');

        os.failReads = false;
        expect(await store.retrySecureStorage(), isTrue);
        expect(store.isUsingFallback, isFalse);
        expect(
          jsonDecode(os.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{
            'keep-topic': 'keep-secret',
            'recreated-topic': 'fresh-recreated',
            'unrelated-topic': 'unrelated-secret',
          }),
        );
      },
    );

    test(
      'saving a partial payload clears stale replacedKeys before writing so '
      'retry and restart preserve OS-only keys while explicit delete+set still '
      'replaces the bucket',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;

        Future<
          ({
            _FakeSecureStorage os,
            _MemoryStore fallback,
            StickyFallbackSecureStore store,
            Completer<void> otherWriteGate,
          })
        >
        setupReplacedMissingPlaintext() async {
          final _FakeSecureStorage os = _FakeSecureStorage(
            initialData: <String, String>{
              '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
                'osA': 'os-secret-a',
                'fbKey': 'retry-written-secret',
              }),
            },
          );
          final _MemoryStore fallback = _MemoryStore();
          await fallback.set(
            StickyFallbackSecureStore.fallbackFlagKey,
            <String, dynamic>{
              'enabled': true,
              'authoritative': false,
              'keys': <String>['0.3//keychain', '0.3//other'],
              'replacedKeys': <String>['0.3//keychain'],
              'retrySubKeys': <String, List<String>>{
                '0.3//keychain': <String>['fbKey'],
              },
            },
          );
          await fallback.set('0.3//other', <String, dynamic>{'k': 'v'});

          final Completer<void> otherWriteGate = Completer<void>();
          addTearDown(() {
            if (!otherWriteGate.isCompleted) {
              otherWriteGate.complete();
            }
          });
          os.onBeforeWrite = (String key) async {
            if (key == '${prefix}0.3//other' && !otherWriteGate.isCompleted) {
              await otherWriteGate.future;
            }
          };

          final StickyFallbackSecureStore store = StickyFallbackSecureStore(
            fallbackStorage: fallback,
            secureStorage: os,
            secureStorageIoTimeout: const Duration(milliseconds: 40),
          );
          await store.init();
          expect(store.isUsingFallback, isTrue);
          return (
            os: os,
            fallback: fallback,
            store: store,
            otherWriteGate: otherWriteGate,
          );
        }

        // Subcase (a): in-process retry after partial set preserves osA, fbKey,
        // and newKey without copying osA/fbKey to plaintext!
        final ({
          _FakeSecureStorage os,
          _MemoryStore fallback,
          StickyFallbackSecureStore store,
          Completer<void> otherWriteGate,
        })
        inProc = await setupReplacedMissingPlaintext();
        await inProc.store.set('0.3//keychain', <String, dynamic>{
          'osA': 'os-secret-a',
          'fbKey': 'retry-written-secret',
          'newKey': 'new-secret',
        });
        expect(
          inProc.fallback.get('0.3//keychain'),
          equals(<String, dynamic>{'newKey': 'new-secret'}),
        );
        final Map<String, dynamic>? updatedFlag = inProc.fallback.get(
          StickyFallbackSecureStore.fallbackFlagKey,
        );
        expect(updatedFlag?['replacedKeys'], equals(<String>['0.3//other']));

        inProc.otherWriteGate.complete();
        expect(await inProc.store.retrySecureStorage(), isTrue);
        expect(
          jsonDecode(inProc.os.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{
            'osA': 'os-secret-a',
            'fbKey': 'retry-written-secret',
            'newKey': 'new-secret',
          }),
        );

        // Subcase (b): cold restart after partial set also preserves osA,
        // fbKey, and newKey!
        final ({
          _FakeSecureStorage os,
          _MemoryStore fallback,
          StickyFallbackSecureStore store,
          Completer<void> otherWriteGate,
        })
        restart = await setupReplacedMissingPlaintext();
        await restart.store.set('0.3//keychain', <String, dynamic>{
          'osA': 'os-secret-a',
          'fbKey': 'retry-written-secret',
          'newKey': 'new-secret',
        });
        restart.otherWriteGate.complete();
        restart.os.onBeforeWrite = null;

        final StickyFallbackSecureStore coldStore = StickyFallbackSecureStore(
          fallbackStorage: restart.fallback,
          secureStorage: restart.os,
        );
        await coldStore.init();
        expect(coldStore.isUsingFallback, isFalse);
        expect(
          jsonDecode(restart.os.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{
            'osA': 'os-secret-a',
            'fbKey': 'retry-written-secret',
            'newKey': 'new-secret',
          }),
        );

        // Subcase (c): explicit delete() + set() still records replacedKeys
        // and replaces the OS bucket cleanly without merging old keys back in.
        final ({
          _FakeSecureStorage os,
          _MemoryStore fallback,
          StickyFallbackSecureStore store,
          Completer<void> otherWriteGate,
        })
        explicitReset = await setupReplacedMissingPlaintext();
        await explicitReset.store.delete('0.3//keychain');
        await explicitReset.store.set('0.3//keychain', <String, dynamic>{
          'fresh': 'fresh-secret',
        });
        explicitReset.otherWriteGate.complete();
        expect(await explicitReset.store.retrySecureStorage(), isTrue);
        expect(
          jsonDecode(explicitReset.os.data['${prefix}0.3//keychain']!),
          equals(<String, dynamic>{'fresh': 'fresh-secret'}),
        );
      },
    );

    test(
      'steady-state OS set() bounds hung Keychain write with '
      'secureStorageIoTimeout, falls back without stalling queue, and waits '
      'for settlement before retry cutover',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;
        final Completer<void> writeGate = Completer<void>();
        final Completer<void> writeEntered = Completer<void>();
        addTearDown(() {
          if (!writeGate.isCompleted) {
            writeGate.complete();
          }
        });
        final _MacOsTierFakeStorage darwinFake = _MacOsTierFakeStorage(
          dpkEntitled: false,
        );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>['${prefix}0.3//keychain'],
          ),
          '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
            'existing-topic': 'existing-secret',
          }),
        };

        final _MemoryStore fallback = _MemoryStore();
        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
          ),
          secureStorageIoTimeout: const Duration(milliseconds: 40),
        );
        await store.init();
        expect(store.isUsingFallback, isFalse);

        // Block the legacy overwrite (simulating an unanswered Keychain ACL
        // prompt on save).
        darwinFake.onLegacyWriteAsync =
            (String key, String value, AppleOptions? mOptions) async {
              if (key == '${prefix}0.3//keychain' && !writeGate.isCompleted) {
                if (!writeEntered.isCompleted) {
                  writeEntered.complete();
                }
                await writeGate.future;
              }
            };

        await store
            .set('0.3//keychain', <String, dynamic>{
              'existing-topic': 'existing-secret',
              'new-topic': 'new-secret',
            })
            .timeout(const Duration(seconds: 1));
        expect(writeEntered.isCompleted, isTrue);
        expect(store.isUsingFallback, isTrue);

        // Subsequent queued saves/deletes run immediately without stalling.
        await store
            .set('0.3//keychain', <String, dynamic>{
              'existing-topic': 'existing-secret',
              'new-topic': 'new-secret',
              'after-topic': 'after-secret',
            })
            .timeout(const Duration(seconds: 1));

        // While the original hung OS write is still unsettled, retry must NOT
        // cut over prematurely.
        expect(
          await store
              .retrySecureStorage(
                preflightOutsideQueue: true,
                preflightTimeout: store.secureStorageIoTimeout,
              )
              .timeout(const Duration(seconds: 1)),
          isFalse,
        );
        expect(store.isUsingFallback, isTrue);

        // Once the hung write settles, retry cuts over cleanly with the newest
        // fallback payload intact.
        writeGate.complete();
        darwinFake.onLegacyWriteAsync = null;
        expect(await store.retrySecureStorage(), isTrue);
        expect(store.isUsingFallback, isFalse);
        expect(
          jsonDecode(
            darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                .macOsServiceName]!['${prefix}0.3//keychain']!,
          ),
          equals(<String, dynamic>{
            'existing-topic': 'existing-secret',
            'new-topic': 'new-secret',
            'after-topic': 'after-secret',
          }),
        );
      },
    );

    test(
      'startup erasure of last sub-key in bucket tracks empty recovery '
      'snapshot across truncation, read error, and timeout while still '
      'blocking pre-existing malformed buckets',
      () async {
        const String prefix = ReownConstants.CORE_STORAGE_PREFIX;

        for (final String mode in <String>[
          'truncate-and-read-error',
          'truncate-and-repair-fails',
          'truncate-and-repair-succeeds',
          'truncate-and-timeout',
        ]) {
          final _FakeSecureStorage os = _FakeSecureStorage(
            initialData: <String, String>{
              '${prefix}0.3//keychain': jsonEncode(<String, dynamic>{
                'doomed': 'only-secret',
              }),
            },
          );
          final _MemoryStore fallback = _MemoryStore();
          await fallback.set(
            StickyFallbackSecureStore.fallbackFlagKey,
            <String, dynamic>{
              'enabled': true,
              'authoritative': false,
              'keys': <String>['0.3//keychain'],
              'deletedSubKeys': <String, List<String>>{
                '0.3//keychain': <String>['doomed'],
              },
            },
          );

          int writeCalls = 0;
          final Completer<void> timeoutGate = Completer<void>();
          addTearDown(() {
            if (!timeoutGate.isCompleted) {
              timeoutGate.complete();
            }
          });
          os
            ..onBeforeWrite = ((String key) async {
              if (key != '${prefix}0.3//keychain') {
                return;
              }
              writeCalls++;
              if (writeCalls == 1) {
                os.data[key] = '{truncated';
                if (mode == 'truncate-and-timeout') {
                  await timeoutGate.future;
                }
                throw PlatformException(
                  code: 'EIO',
                  message: 'truncated write',
                );
              }
              if (mode == 'truncate-and-repair-fails' && writeCalls == 2) {
                throw PlatformException(
                  code: 'EIO',
                  message: 'repair write failed',
                );
              }
            })
            ..onBeforeRead = ((String key) async {
              if (mode == 'truncate-and-read-error' &&
                  key == '${prefix}0.3//keychain') {
                throw PlatformException(code: 'EACCES', message: 'read denied');
              }
            });

          final StickyFallbackSecureStore store = StickyFallbackSecureStore(
            fallbackStorage: fallback,
            secureStorage: os,
            secureStorageIoTimeout: const Duration(milliseconds: 40),
          );
          await store.init();
          expect(store.isUsingNonAuthoritativeFallback, isTrue);
          expect(fallback.has('0.3//keychain'), isFalse);

          if (mode == 'truncate-and-repair-succeeds') {
            // Startup verified repair directly into '{}'.
            expect(os.data['${prefix}0.3//keychain'], equals('{}'));
          } else {
            expect(os.data['${prefix}0.3//keychain'], equals('{truncated'));
          }

          if (!timeoutGate.isCompleted) {
            timeoutGate.complete();
          }
          os
            ..onBeforeWrite = null
            ..onBeforeRead = null;

          expect(await store.retrySecureStorage(), isTrue);
          expect(store.isUsingFallback, isFalse);
          expect(
            jsonDecode(os.data['${prefix}0.3//keychain']!),
            equals(<String, dynamic>{}),
          );
        }

        // Pre-existing malformed OS bucket (never rewritten) MUST still stay
        // blocked on Retry.
        final _FakeSecureStorage osAlreadyCorrupt = _FakeSecureStorage(
          initialData: <String, String>{
            '${prefix}0.3//keychain': '{already-malformed',
          },
        );
        final _MemoryStore fallbackCorrupt = _MemoryStore();
        await fallbackCorrupt.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{
            'enabled': true,
            'authoritative': false,
            'keys': <String>['0.3//keychain'],
            'deletedSubKeys': <String, List<String>>{
              '0.3//keychain': <String>['doomed'],
            },
          },
        );
        final StickyFallbackSecureStore corruptStore =
            StickyFallbackSecureStore(
              fallbackStorage: fallbackCorrupt,
              secureStorage: osAlreadyCorrupt,
            );
        await corruptStore.init();
        expect(corruptStore.isUsingFallback, isTrue);
        expect(await corruptStore.retrySecureStorage(), isFalse);
        expect(
          osAlreadyCorrupt.data['${prefix}0.3//keychain'],
          equals('{already-malformed'),
        );
      },
    );

    test(
      'retryPreflightTimeout defaults to startupReadTimeout (2m) and '
      'MacOsKeychainFallbackSecureStorage keeps secureStoreProbeKey internal '
      'without touching legacyKeyIndexKey',
      () async {
        final _MemoryStore fallback = _MemoryStore();
        final StickyFallbackSecureStore defaultStore =
            StickyFallbackSecureStore(
              fallbackStorage: fallback,
              secureStorage: _FakeSecureStorage(),
            );
        expect(
          defaultStore.retryPreflightTimeout,
          equals(StickyFallbackSecureStore.defaultStartupReadTimeout),
        );
        expect(
          defaultStore.retryPreflightTimeout,
          equals(const Duration(minutes: 2)),
        );

        final StickyFallbackSecureStore inheritedStore =
            StickyFallbackSecureStore(
              fallbackStorage: fallback,
              secureStorage: _FakeSecureStorage(),
              secureStorageIoTimeout: const Duration(milliseconds: 40),
              startupReadTimeout: const Duration(milliseconds: 250),
            );
        expect(
          inheritedStore.retryPreflightTimeout,
          equals(const Duration(milliseconds: 250)),
        );

        final StickyFallbackSecureStore explicitStore =
            StickyFallbackSecureStore(
              fallbackStorage: fallback,
              secureStorage: _FakeSecureStorage(),
              secureStorageIoTimeout: const Duration(milliseconds: 40),
              startupReadTimeout: const Duration(milliseconds: 100),
              retryPreflightTimeout: const Duration(milliseconds: 300),
            );
        expect(
          explicitStore.retryPreflightTimeout,
          equals(const Duration(milliseconds: 300)),
        );

        // Verify MacOsKeychainFallbackSecureStorage never reads, backs up, or
        // rewrites legacyKeyIndexKey when writing/reading/deleting
        // secureStoreProbeKey — including -25299 recovery on a stale probe.
        final _MacOsTierFakeStorage darwinFake = _MacOsTierFakeStorage(
          dpkEntitled: false,
          simulateLegacyDuplicateOnOverwrite: true,
        );
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
            .macOsServiceName] = <String, String>{
          MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey: jsonEncode(
            <String>[
              '${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain',
              MacOsKeychainFallbackSecureStorage.secureStoreProbeKey,
            ],
          ),
          '${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain': jsonEncode(
            <String, dynamic>{'keep': 'secret'},
          ),
          MacOsKeychainFallbackSecureStorage.secureStoreProbeKey: 'stale',
        };

        final List<String> legacyReads = <String>[];
        final List<String> legacyWrites = <String>[];
        darwinFake
          ..onLegacyReadAsync = (String key) async {
            legacyReads.add(key);
          }
          ..onLegacyWrite = (String key, String value, AppleOptions? _) {
            legacyWrites.add(key);
          };

        final MacOsKeychainFallbackSecureStorage macStorage =
            MacOsKeychainFallbackSecureStorage(
              delegate: darwinFake,
              isMacOsOverride: true,
            );

        await macStorage.write(
          key: MacOsKeychainFallbackSecureStorage.secureStoreProbeKey,
          value: 'ok',
        );
        expect(
          await macStorage.read(
            key: MacOsKeychainFallbackSecureStorage.secureStoreProbeKey,
          ),
          equals('ok'),
        );
        await macStorage.delete(
          key: MacOsKeychainFallbackSecureStorage.secureStoreProbeKey,
        );

        expect(
          legacyReads,
          isNot(
            contains(MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey),
          ),
        );
        expect(
          legacyWrites,
          isNot(
            contains(MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey),
          ),
        );
        expect(
          legacyWrites.any(
            (String k) => k.startsWith(
              MacOsKeychainFallbackSecureStorage.legacyBackupKeyPrefix,
            ),
          ),
          isFalse,
        );

        // readAll() still strips any stale secureStoreProbeKey entry left in a
        // legacy index by an older release, and deleteAll() removes a leftover
        // probe item cleanly.
        darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
                .macOsServiceName]![
            MacOsKeychainFallbackSecureStorage.secureStoreProbeKey] = 'ok';
        final Map<String, String> all = await macStorage.readAll();
        expect(
          all,
          equals(<String, String>{
            '${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain': jsonEncode(
              <String, dynamic>{'keep': 'secret'},
            ),
          }),
        );
        await macStorage.deleteAll();
        expect(
          darwinFake.legacyLoginEntries[MacOsKeychainFallbackSecureStorage
              .macOsServiceName],
          isEmpty,
        );
      },
    );

    test(
      'unsigned macOS (-34018) with EncryptedWalletConnectStore never touches '
      'legacy login Keychain and seamlessly migrates to wallet-scoped Data '
      'Protection Keychain once signed',
      () async {
        final Directory tempDir = Directory.systemTemp.createTempSync(
          'syrius_wc_unsigned_macos_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        const String walletB = 'z1qzlytaqdahg5t02nz5096frflfv7dm3y7yxmg7';
        final List<int> keyA = List<int>.generate(32, (int i) => i + 1);
        final List<int> keyB = List<int>.generate(32, (int i) => 100 + i);

        int legacyKeychainReads = 0;
        int legacyKeychainWrites = 0;
        final _MacOsTierFakeStorage darwinFake =
            _MacOsTierFakeStorage(dpkEntitled: false)
              ..onLegacyReadAsync = (_) async {
                legacyKeychainReads += 1;
              }
              ..onLegacyWrite = (_, _, _) {
                legacyKeychainWrites += 1;
              };

        // 1. Unsigned ad-hoc macOS build (dpkEntitled: false -> -34018).
        final EncryptedWalletConnectStore encryptedStoreA =
            EncryptedWalletConnectStore(
              walletId: walletA,
              encryptionKey: keyA,
              cacheDirectory: tempDir,
            );
        await encryptedStoreA.init();

        final MacOsKeychainFallbackSecureStorage unsignedMacStorageA =
            MacOsKeychainFallbackSecureStorage(
              delegate: darwinFake,
              isMacOsOverride: true,
              allowLegacyLoginKeychain: false,
            );
        final WalletScopedSecureStorage scopedUnsignedA =
            WalletScopedSecureStorage(
              walletId: walletA,
              delegate: unsignedMacStorageA,
            );
        final StickyFallbackSecureStore stickyUnsignedA =
            StickyFallbackSecureStore(
              fallbackStorage: encryptedStoreA,
              fallbackIsEncrypted: true,
              secureStorage: scopedUnsignedA,
            );

        await stickyUnsignedA.init();
        expect(legacyKeychainReads, 0);
        expect(legacyKeychainWrites, 0);
        expect(darwinFake.legacyLoginEntries, isEmpty);
        expect(stickyUnsignedA.isUsingFallback, isTrue);
        expect(stickyUnsignedA.isUsingUnencryptedFallback, isFalse);
        expect(stickyUnsignedA.shouldSkipImmediateStartupRecovery, isTrue);

        await stickyUnsignedA.set('0.3//keychain', <String, dynamic>{
          'CLIENT_SEED': 'wallet-a-secret-seed',
          'topic-wallet-a': 'symkey-wallet-a',
        });
        expect(legacyKeychainWrites, 0);

        final Uint8List onDiskCiphertext = encryptedStoreA.storeFile
            .readAsBytesSync();
        expect(
          utf8.decode(onDiskCiphertext, allowMalformed: true),
          isNot(contains('wallet-a-secret-seed')),
        );
        await encryptedStoreA.close();

        // 2. Upgrade to a signed & entitled macOS build (dpkEntitled: true):
        // init() seamlessly migrates Wallet A's encrypted fallback entries into
        // Data Protection Keychain under Wallet A's namespace without touching
        // legacy login Keychain or leaking into Wallet B.
        darwinFake.dpkEntitled = true;

        final EncryptedWalletConnectStore reopenedStoreA =
            EncryptedWalletConnectStore(
              walletId: walletA,
              encryptionKey: keyA,
              cacheDirectory: tempDir,
            );
        await reopenedStoreA.init();
        final StickyFallbackSecureStore stickySignedA =
            StickyFallbackSecureStore(
              fallbackStorage: reopenedStoreA,
              fallbackIsEncrypted: true,
              secureStorage: WalletScopedSecureStorage(
                walletId: walletA,
                delegate: MacOsKeychainFallbackSecureStorage(
                  delegate: darwinFake,
                  isMacOsOverride: true,
                  allowLegacyLoginKeychain: false,
                ),
              ),
            );
        await stickySignedA.init();
        // Mirrors Web3WalletService's automatic post-init background recovery
        // once a macOS build becomes signed & entitled for Data Protection
        // Keychain.
        expect(
          await stickySignedA.retrySecureStorage(preflightOutsideQueue: true),
          isTrue,
        );

        expect(stickySignedA.isUsingFallback, isFalse);
        expect(stickySignedA.isUsingUnencryptedFallback, isFalse);
        expect(legacyKeychainReads, 0);
        expect(legacyKeychainWrites, 0);
        expect(
          stickySignedA.get('0.3//keychain'),
          equals(<String, dynamic>{
            'CLIENT_SEED': 'wallet-a-secret-seed',
            'topic-wallet-a': 'symkey-wallet-a',
          }),
        );
        final Map<String, String>? dpkBucket = darwinFake
            .dataProtectionEntries[AppleOptions.defaultAccountName];
        expect(dpkBucket, isNotNull);
        const String walletAScopedKey =
            'wc_wallet_$walletA:${ReownConstants.CORE_STORAGE_PREFIX}'
            '0.3//keychain';
        expect(dpkBucket!.containsKey(walletAScopedKey), isTrue);
        expect(
          dpkBucket.containsKey(
            '${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain',
          ),
          isFalse,
        );

        // Wallet B on the same signed macOS machine is isolated in DPK.
        final EncryptedWalletConnectStore storeB = EncryptedWalletConnectStore(
          walletId: walletB,
          encryptionKey: keyB,
          cacheDirectory: tempDir,
        );
        await storeB.init();
        final StickyFallbackSecureStore stickySignedB =
            StickyFallbackSecureStore(
              fallbackStorage: storeB,
              fallbackIsEncrypted: true,
              secureStorage: WalletScopedSecureStorage(
                walletId: walletB,
                delegate: MacOsKeychainFallbackSecureStorage(
                  delegate: darwinFake,
                  isMacOsOverride: true,
                  allowLegacyLoginKeychain: false,
                ),
              ),
            );
        await stickySignedB.init();
        expect(stickySignedB.has('0.3//keychain'), isFalse);

        await reopenedStoreA.close();
        await storeB.close();
      },
    );

    test(
      'user-canceled OS keychain prompt (-128) marks '
      'shouldSkipImmediateStartupRecovery to prevent duplicate startup prompt',
      () async {
        final _MemoryStore fallback = _MemoryStore();
        final _MacOsTierFakeStorage darwinFake = _MacOsTierFakeStorage(
          dpkEntitled: false,
          dpkErrorOverride: PlatformException(
            code: 'Unexpected security result code',
            message: 'Code: -128, Message: User canceled the operation.',
            details: -128,
          ),
        );
        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: MacOsKeychainFallbackSecureStorage(
            delegate: darwinFake,
            isMacOsOverride: true,
            allowLegacyLoginKeychain: false,
          ),
        );

        await store.init();
        expect(store.isUsingFallback, isTrue);
        expect(store.shouldSkipImmediateStartupRecovery, isTrue);
      },
    );

    test(
      'WalletScopedSecureStorage.readAll resumes partial legacy unscoped OS '
      'migration without overwriting newer scoped entries and removes legacy '
      'originals only after verified copy and marker write',
      () async {
        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        const String legacyVersionKey =
            '${ReownConstants.CORE_STORAGE_PREFIX}keychain';
        const String legacyBucketKey =
            '${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain';
        const String scopedPrefix = 'wc_wallet_$walletA:';

        // Simulate a crash mid-migration: `keychain` was already copied and
        // updated inside the wallet-scoped namespace while `0.3//keychain`
        // remained only in the legacy unscoped namespace (no marker).
        final _FakeSecureStorage rawOs = _FakeSecureStorage(
          initialData: <String, String>{
            '$scopedPrefix$legacyVersionKey': '{"version":"0.4-newer"}',
            legacyVersionKey: '{"version":"0.3-older"}',
            legacyBucketKey: '{"topic-a":"symkey-a"}',
          },
        )..shouldFailOnDelete = (String key) => key == legacyBucketKey;

        final WalletScopedSecureStorage scoped = WalletScopedSecureStorage(
          walletId: walletA,
          allowLegacyUnscopedMigration: true,
          delegate: rawOs,
        );

        final Map<String, String> firstPass = await scoped.readAll();
        expect(firstPass[legacyVersionKey], '{"version":"0.4-newer"}');
        expect(firstPass[legacyBucketKey], '{"topic-a":"symkey-a"}');
        expect(rawOs.data['$scopedPrefix$legacyVersionKey'],
            '{"version":"0.4-newer"}');
        expect(rawOs.data['$scopedPrefix$legacyBucketKey'],
            '{"topic-a":"symkey-a"}');
        expect(rawOs.data.containsKey(legacyBucketKey), isTrue);
        expect(
          rawOs.data.containsKey(scoped.legacyMigrationCompleteKey),
          isFalse,
        );

        // Second attempt after transient delete error clears: finishes removing
        // legacy original, writes completion marker, and preserves newer value.
        rawOs.shouldFailOnDelete = null;
        final Map<String, String> secondPass = await scoped.readAll();
        expect(secondPass[legacyVersionKey], '{"version":"0.4-newer"}');
        expect(secondPass[legacyBucketKey], '{"topic-a":"symkey-a"}');
        expect(rawOs.data.containsKey(legacyVersionKey), isFalse);
        expect(rawOs.data.containsKey(legacyBucketKey), isFalse);
        expect(rawOs.data[scoped.legacyMigrationCompleteKey], 'true');
      },
    );

    test(
      'startup reconciliation TimeoutException marks '
      'shouldSkipImmediateStartupRecovery while preserving explicit retry',
      () async {
        final _MemoryStore fallback = _MemoryStore();
        await fallback.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{
            'enabled': true,
            'authoritative': false,
            'keys': <String>['0.3//keychain'],
          },
        );
        await fallback.set('0.3//keychain', <String, dynamic>{
          'topic-timeout': 'symkey-timeout',
        });

        final Completer<void> stalledWrite = Completer<void>();
        bool blockWrites = true;
        final _FakeSecureStorage rawOs =
            _FakeSecureStorage(
              initialData: <String, String>{
                '${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain':
                    '{"existing-topic":"existing-symkey"}',
              },
            )..onBeforeWrite = (String key) async {
              if (blockWrites) {
                await stalledWrite.future;
              }
            };

        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: rawOs,
          secureStorageIoTimeout: const Duration(milliseconds: 30),
        );

        await store.init();
        expect(store.isUsingFallback, isTrue);
        expect(store.shouldSkipImmediateStartupRecovery, isTrue);

        // Unblock OS keychain writes -> explicit user retry still works.
        blockWrites = false;
        stalledWrite.complete();
        expect(await store.retrySecureStorage(), isTrue);
        expect(store.isUsingFallback, isFalse);
        expect(
          store.get('0.3//keychain'),
          equals(<String, dynamic>{
            'existing-topic': 'existing-symkey',
            'topic-timeout': 'symkey-timeout',
          }),
        );
      },
    );

    test(
      'WalletScopedSecureStorage.readAll retains legacy original when a '
      'scoped copy fails read-back verification and overwrites the unverified '
      'copy on retry instead of mistaking it for a newer value',
      () async {
        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        const String legacyBucketKey =
            '${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain';
        const String scopedPrefix = 'wc_wallet_$walletA:';
        const String scopedBucketKey = '$scopedPrefix$legacyBucketKey';

        final _CorruptingCopyFakeSecureStorage rawOs =
            _CorruptingCopyFakeSecureStorage(
              initialData: <String, String>{
                legacyBucketKey: '{"topic-a":"good-symkey-a"}',
              },
            )..corruptWriteForKey = scopedBucketKey;

        final WalletScopedSecureStorage scoped = WalletScopedSecureStorage(
          walletId: walletA,
          allowLegacyUnscopedMigration: true,
          delegate: rawOs,
        );

        // Pass 1: scoped write leaves corrupt bytes -> read-back fails,
        // unverified marker persists, and legacy original is preserved.
        final Map<String, String> firstPass = await scoped.readAll();
        expect(firstPass.containsKey(legacyBucketKey), isFalse);
        expect(rawOs.data[scopedBucketKey], 'corrupt-partial-write');
        expect(rawOs.data[legacyBucketKey], '{"topic-a":"good-symkey-a"}');
        expect(
          rawOs.data.containsKey(scoped.legacyMigrationUnverifiedKey),
          isTrue,
        );
        expect(
          rawOs.data.containsKey(scoped.legacyMigrationCompleteKey),
          isFalse,
        );

        // Pass 2: backend recovers -> sees unverified marker, overwrites the
        // corrupt scoped value with the valid legacy original, verifies
        // read-back, removes legacy original, and writes completion marker.
        rawOs.corruptWriteForKey = null;
        final Map<String, String> secondPass = await scoped.readAll();
        expect(secondPass[legacyBucketKey], '{"topic-a":"good-symkey-a"}');
        expect(rawOs.data[scopedBucketKey], '{"topic-a":"good-symkey-a"}');
        expect(rawOs.data.containsKey(legacyBucketKey), isFalse);
        expect(
          rawOs.data.containsKey(scoped.legacyMigrationUnverifiedKey),
          isFalse,
        );
        expect(rawOs.data[scoped.legacyMigrationCompleteKey], 'true');
      },
    );

    test(
      'user cancellation (-128) during startup reconciliation write marks '
      'shouldSkipImmediateStartupRecovery while preserving explicit retry',
      () async {
        final _MemoryStore fallback = _MemoryStore();
        await fallback.set(
          StickyFallbackSecureStore.fallbackFlagKey,
          <String, dynamic>{
            'enabled': true,
            'authoritative': false,
            'keys': <String>['0.3//keychain'],
          },
        );
        await fallback.set('0.3//keychain', <String, dynamic>{
          'topic-cancel': 'symkey-cancel',
        });

        bool cancelWrites = true;
        final _FakeSecureStorage rawOs =
            _FakeSecureStorage(
              initialData: <String, String>{
                '${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain':
                    '{"existing-topic":"existing-symkey"}',
              },
            )..onBeforeWrite = (String key) async {
              if (cancelWrites) {
                throw PlatformException(
                  code: 'Unexpected security result code',
                  message: 'Code: -128, Message: User canceled the operation.',
                  details: -128,
                );
              }
            };

        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: rawOs,
        );

        await store.init();
        expect(store.isUsingFallback, isTrue);
        expect(store.shouldSkipImmediateStartupRecovery, isTrue);

        // Explicit retry still recovers cleanly once user allows access.
        cancelWrites = false;
        expect(await store.retrySecureStorage(), isTrue);
        expect(store.isUsingFallback, isFalse);
      },
    );

    test(
      'WalletScopedSecureStorage.write clears unverified migration marker '
      'after a verified regular write so later readAll() preserves the newer '
      'value instead of overwriting it with legacy data',
      () async {
        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        const String legacyBucketKey =
            '${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain';
        const String scopedPrefix = 'wc_wallet_$walletA:';
        const String scopedBucketKey = '$scopedPrefix$legacyBucketKey';

        final _CorruptingCopyFakeSecureStorage rawOs =
            _CorruptingCopyFakeSecureStorage(
              initialData: <String, String>{
                legacyBucketKey: '{"topic-old":"old-symkey"}',
              },
            )..corruptWriteForKey = scopedBucketKey;

        final WalletScopedSecureStorage scoped = WalletScopedSecureStorage(
          walletId: walletA,
          allowLegacyUnscopedMigration: true,
          delegate: rawOs,
        );

        // Pass 1: legacy copy leaves corrupt bytes and marks key unverified.
        await scoped.readAll();
        expect(
          rawOs.data.containsKey(scoped.legacyMigrationUnverifiedKey),
          isTrue,
        );

        // Regular verified write supersedes the failed copy and clears marker.
        rawOs.corruptWriteForKey = null;
        await scoped.write(
          key: legacyBucketKey,
          value: '{"topic-new":"newer-symkey"}',
        );
        expect(
          rawOs.data.containsKey(scoped.legacyMigrationUnverifiedKey),
          isFalse,
        );

        // Subsequent readAll() must preserve the newer value written by write()
        // instead of overwriting it with the legacy original.
        final Map<String, String> afterRetry = await scoped.readAll();
        expect(afterRetry[legacyBucketKey], '{"topic-new":"newer-symkey"}');
        expect(rawOs.data[scopedBucketKey], '{"topic-new":"newer-symkey"}');
        expect(rawOs.data.containsKey(legacyBucketKey), isFalse);
        expect(rawOs.data[scoped.legacyMigrationCompleteKey], 'true');
      },
    );

    test(
      'WalletScopedSecureStorage serializes concurrent readAll and write so '
      'legacy migration retry cannot overwrite a newer wallet-scoped write',
      () async {
        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        const String legacyBucketKey =
            '${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain';
        const String scopedPrefix = 'wc_wallet_$walletA:';
        const String scopedBucketKey = '$scopedPrefix$legacyBucketKey';

        final _CorruptingCopyFakeSecureStorage rawOs =
            _CorruptingCopyFakeSecureStorage(
              initialData: <String, String>{
                legacyBucketKey: '{"topic-old":"old-symkey"}',
              },
            )..corruptWriteForKey = scopedBucketKey;

        final WalletScopedSecureStorage scoped = WalletScopedSecureStorage(
          walletId: walletA,
          allowLegacyUnscopedMigration: true,
          delegate: rawOs,
        );

        // Pass 1: corrupt copy leaves key listed in unverified marker.
        await scoped.readAll();
        expect(
          rawOs.data.containsKey(scoped.legacyMigrationUnverifiedKey),
          isTrue,
        );

        // Pass 2: pause readAll() right after its initial snapshot, launch a
        // concurrent write() with a newer value, then release readAll().
        final Completer<void> readAllEntered = Completer<void>();
        final Completer<void> releaseReadAll = Completer<void>();
        rawOs
          ..corruptWriteForKey = null
          ..onReadAllStarted = readAllEntered
          ..readAllGate = releaseReadAll;

        final Future<Map<String, String>> readAllFuture = scoped.readAll();
        await readAllEntered.future;

        bool writeCompleted = false;
        final Future<void> writeFuture = scoped
            .write(key: legacyBucketKey, value: '{"topic-new":"newer-symkey"}')
            .then((_) {
              writeCompleted = true;
            });

        // Serialization keeps write() queued until readAll() finishes.
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(writeCompleted, isFalse);

        releaseReadAll.complete();
        await readAllFuture;
        await writeFuture;
        expect(writeCompleted, isTrue);

        // Final persisted value MUST be the newer write, never overwritten by
        // the legacy value.
        expect(rawOs.data[scopedBucketKey], '{"topic-new":"newer-symkey"}');
        expect(rawOs.data.containsKey(legacyBucketKey), isFalse);
      },
    );

    test(
      'WalletScopedSecureStorage.write verifies marker deletion before '
      'reporting that a newer write supersedes legacy migration',
      () async {
        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        const String legacyBucketKey =
            '${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain';
        const String scopedPrefix = 'wc_wallet_$walletA:';
        const String scopedBucketKey = '$scopedPrefix$legacyBucketKey';

        final _CorruptingCopyFakeSecureStorage rawOs =
            _CorruptingCopyFakeSecureStorage(
              initialData: <String, String>{
                legacyBucketKey: '{"topic-old":"old-symkey"}',
              },
            )..corruptWriteForKey = scopedBucketKey;

        final WalletScopedSecureStorage scoped = WalletScopedSecureStorage(
          walletId: walletA,
          allowLegacyUnscopedMigration: true,
          delegate: rawOs,
        );

        // Pass 1: corrupt copy leaves key listed in unverified marker.
        await scoped.readAll();
        expect(
          rawOs.data.containsKey(scoped.legacyMigrationUnverifiedKey),
          isTrue,
        );

        // Delegate silently ignores deletion of the unverified marker: write()
        // MUST fail closed instead of caching _noUnverifiedMarker = true.
        rawOs.corruptWriteForKey = null;
        rawOs.silentlyIgnoreDeleteKeys.add(scoped.legacyMigrationUnverifiedKey);
        await expectLater(
          scoped.write(
            key: legacyBucketKey,
            value: '{"topic-new":"newer-symkey"}',
          ),
          throwsStateError,
        );
        expect(
          rawOs.data.containsKey(scoped.legacyMigrationUnverifiedKey),
          isTrue,
        );

        // Once marker deletion works again, a subsequent write clears the
        // marker and lets readAll() preserve the newer value.
        rawOs.silentlyIgnoreDeleteKeys.clear();
        await scoped.write(
          key: legacyBucketKey,
          value: '{"topic-new":"newer-symkey"}',
        );
        expect(
          rawOs.data.containsKey(scoped.legacyMigrationUnverifiedKey),
          isFalse,
        );
        final Map<String, String> afterRetry = await scoped.readAll();
        expect(afterRetry[legacyBucketKey], '{"topic-new":"newer-symkey"}');
      },
    );

    test(
      'WalletScopedSecureStorage records deletion intent on delete() and '
      'deleteAll() for the migration owner so unremoved legacy originals never '
      'resurrect while keeping non-owner deletions scoped',
      () async {
        const String walletA = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        const String walletB = 'z1qzlytaqdahg5t02nz5096frflfv7dm3y7yxmg7';
        const String legacyBucketKey =
            '${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain';
        const String scopedKeyA = 'wc_wallet_$walletA:$legacyBucketKey';
        const String scopedKeyB = 'wc_wallet_$walletB:$legacyBucketKey';

        final _CorruptingCopyFakeSecureStorage rawOs =
            _CorruptingCopyFakeSecureStorage(
              initialData: <String, String>{
                legacyBucketKey: '{"topic-old":"old-symkey"}',
                scopedKeyB: '{"topic-b":"keep-b"}',
              },
            )..silentlyIgnoreDeleteKeys.add(legacyBucketKey);

        final WalletScopedSecureStorage owner = WalletScopedSecureStorage(
          walletId: walletA,
          allowLegacyUnscopedMigration: true,
          delegate: rawOs,
        );
        final WalletScopedSecureStorage nonOwner = WalletScopedSecureStorage(
          walletId: walletB,
          delegate: rawOs,
        );

        // 1. Pass 1 copies legacy bucket to owner, but legacy delete fails.
        final Map<String, String> pass1 = await owner.readAll();
        expect(pass1[legacyBucketKey], '{"topic-old":"old-symkey"}');
        expect(rawOs.data.containsKey(legacyBucketKey), isTrue);

        // Non-owner deleteAll() stays scoped and does NOT touch legacy key.
        await nonOwner.deleteAll();
        expect(rawOs.data.containsKey(scopedKeyB), isFalse);
        expect(rawOs.data.containsKey(legacyBucketKey), isTrue);

        // 2. Owner deletes scoped copy while legacy original still cannot be
        // removed -> next readAll() MUST NOT resurrect the legacy original!
        await owner.delete(key: legacyBucketKey);
        expect(rawOs.data.containsKey(scopedKeyA), isFalse);
        final Map<String, String> afterDelete = await owner.readAll();
        expect(afterDelete.containsKey(legacyBucketKey), isFalse);
        expect(rawOs.data.containsKey(scopedKeyA), isFalse);

        // Once legacy deletion succeeds, readAll() deletes legacy original and
        // retires the deletion marker.
        rawOs.silentlyIgnoreDeleteKeys.clear();
        final Map<String, String> afterCleanup = await owner.readAll();
        expect(afterCleanup.containsKey(legacyBucketKey), isFalse);
        expect(rawOs.data.containsKey(legacyBucketKey), isFalse);
        expect(
          rawOs.data.containsKey(owner.legacyMigrationDeletedKey),
          isFalse,
        );

        // 3. Owner deleteAll() with an undeletable legacy original records
        // cleared-all intent so readAll() returns {} instead of restoring it.
        final _CorruptingCopyFakeSecureStorage rawOs2 =
            _CorruptingCopyFakeSecureStorage(
              initialData: <String, String>{
                legacyBucketKey: '{"topic-old":"must-not-resurrect"}',
              },
            )..silentlyIgnoreDeleteKeys.add(legacyBucketKey);
        final WalletScopedSecureStorage owner2 = WalletScopedSecureStorage(
          walletId: walletA,
          allowLegacyUnscopedMigration: true,
          delegate: rawOs2,
        );
        await owner2.readAll();
        await owner2.deleteAll();
        expect(
          rawOs2.data[owner2.legacyMigrationClearedAllKey],
          equals('true'),
        );
        final Map<String, String> afterClearAll = await owner2.readAll();
        expect(afterClearAll, isEmpty);
        expect(rawOs2.data.containsKey(scopedKeyA), isFalse);

        rawOs2.silentlyIgnoreDeleteKeys.clear();
        final Map<String, String> afterClearAllCleanup = await owner2.readAll();
        expect(afterClearAllCleanup, isEmpty);
        expect(rawOs2.data.containsKey(legacyBucketKey), isFalse);
        expect(
          rawOs2.data.containsKey(owner2.legacyMigrationClearedAllKey),
          isFalse,
        );
      },
    );

    test(
      'MacOsKeychainFallbackSecureStorage.purgeLegacyLoginKeychainWalletConnect'
      'Entries unions both index copies when primary is malformed and fails '
      'closed when no valid index exists',
      () async {
        const String walletKey =
            'wc_wallet_z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7:'
            '${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain';
        const String indexKey =
            MacOsKeychainFallbackSecureStorage.legacyKeyIndexKey;
        const String indexBackupKey =
            '${MacOsKeychainFallbackSecureStorage.legacyBackupKeyPrefix}'
            '$indexKey';

        // 1. Primary index malformed, backup valid -> backup-listed wallet key
        // MUST be discovered, purged, and verified absent.
        final _MacOsTierFakeStorage fakeWithBackup = _MacOsTierFakeStorage(
          dpkEntitled: false,
        );
        final Map<String, String> legacyBucket = fakeWithBackup
            .legacyLoginEntries
            .putIfAbsent(
              MacOsKeychainFallbackSecureStorage.macOsServiceName,
              () => <String, String>{},
            );
        legacyBucket[indexKey] = '{not-valid-json';
        legacyBucket[indexBackupKey] = jsonEncode(<String>[walletKey]);
        legacyBucket[walletKey] = '{"topic-hidden":"secret"}';

        final MacOsKeychainFallbackSecureStorage storageWithBackup =
            MacOsKeychainFallbackSecureStorage(
              allowLegacyLoginKeychain: false,
              delegate: fakeWithBackup,
              isMacOsOverride: true,
            );
        await storageWithBackup.purgeLegacyLoginKeychainWalletConnectEntries();
        expect(legacyBucket.containsKey(walletKey), isFalse);
        expect(legacyBucket.containsKey(indexKey), isFalse);
        expect(legacyBucket.containsKey(indexBackupKey), isFalse);

        // 2. Primary malformed and NO valid backup -> MUST throw
        // FormatException and retain the unreadable index record instead of
        // claiming erasure.
        final _MacOsTierFakeStorage fakeAllCorrupt = _MacOsTierFakeStorage(
          dpkEntitled: false,
        );
        final Map<String, String> corruptBucket = fakeAllCorrupt
            .legacyLoginEntries
            .putIfAbsent(
              MacOsKeychainFallbackSecureStorage.macOsServiceName,
              () => <String, String>{},
            );
        corruptBucket[indexKey] = '{corrupt-index';
        corruptBucket[walletKey] = '{"topic-hidden":"still-present"}';

        final MacOsKeychainFallbackSecureStorage storageCorrupt =
            MacOsKeychainFallbackSecureStorage(
              allowLegacyLoginKeychain: false,
              delegate: fakeAllCorrupt,
              isMacOsOverride: true,
            );
        await expectLater(
          storageCorrupt.purgeLegacyLoginKeychainWalletConnectEntries(),
          throwsFormatException,
        );
        expect(corruptBucket[indexKey], '{corrupt-index');
      },
    );

    test(
      'syncImportedFallbackBuckets filters pending topic deletions and '
      'preserves live GenericStore updates made during persist await',
      () async {
        final _FakeSecureStorage failingOs = _FakeSecureStorage(
          failReads: true,
          failWrites: true,
        );
        final _HookedMemoryStore fallback = _HookedMemoryStore();
        final StickyFallbackSecureStore store = StickyFallbackSecureStore(
          fallbackStorage: fallback,
          secureStorage: failingOs,
          fallbackIsEncrypted: true,
        );
        final GenericStore<String> liveKeyChain = GenericStore<String>(
          storage: store,
          context: StoreVersions.CONTEXT_KEYCHAIN,
          version: StoreVersions.VERSION_KEYCHAIN,
          fromJson: (dynamic value) => value as String,
        );
        store.attachedKeyChain = liveKeyChain;
        await liveKeyChain.init();

        // 1. Record a pending deletion for topic-x while topic-y remains.
        await store.recordTransientSubKeyDeletions('0.3//keychain', <String>[
          'topic-x',
        ]);
        await liveKeyChain.set('topic-live', 'initial-live');

        // 2. While syncImportedFallbackBuckets awaits fallback.set(), simulate
        // an SDK live mutation on topic-live.
        bool mutatedDuringPersist = false;
        fallback.onAfterSet = (String key) {
          if (key == '0.3//keychain' && !mutatedDuringPersist) {
            mutatedDuringPersist = true;
            // Synchronously mutate liveKeyChain.data + emit update event just
            // like GenericStore.set() does before queuing persist().
            liveKeyChain.data['topic-live'] = 'newer-during-await';
            liveKeyChain.onUpdate.broadcast(
              StoreUpdateEvent<String>('topic-live', 'newer-during-await'),
            );
          }
        };

        final bool synced = await store.syncImportedFallbackBuckets(
          <String, Map<String, dynamic>>{
            '0.3//keychain': <String, dynamic>{
              'topic-x': 'must-stay-deleted',
              'topic-y': 'keep-y',
              'topic-live': 'stale-legacy-live',
            },
          },
        );
        expect(synced, isTrue);
        expect(mutatedDuringPersist, isTrue);
        // Deleted topic-x MUST NOT be resurrected; topic-y IS hydrated;
        // live update to topic-live MUST NOT be overwritten!
        expect(liveKeyChain.data.containsKey('topic-x'), isFalse);
        expect(liveKeyChain.data['topic-y'], 'keep-y');
        expect(liveKeyChain.data['topic-live'], 'newer-during-await');
        expect(store.get('0.3//keychain')!.containsKey('topic-x'), isFalse);
        expect(store.get('0.3//keychain')!['topic-y'], 'keep-y');
        expect(store.get('0.3//keychain')!['topic-live'], 'newer-during-await');
      },
    );

    test(
      'WalletScopedSecureStorage delete and write(value: null) throw '
      'StateError when delegate silently ignores scoped delete, retain '
      'legacyMigrationDeletedKey, and allow later explicit writes',
      () async {
        const String walletId = 'z1qqjnwjjpnue8xmmpanz6csze6tcmtzzdtfsww7';
        const String keyChainKey =
            '${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain';
        final _CorruptingCopyFakeSecureStorage delegate =
            _CorruptingCopyFakeSecureStorage();
        final WalletScopedSecureStorage scoped = WalletScopedSecureStorage(
          walletId: walletId,
          allowLegacyUnscopedMigration: true,
          delegate: delegate,
        );
        final String scopedKey = '${scoped.keyPrefix}$keyChainKey';
        delegate.data[keyChainKey] = '{"legacy-topic":"legacy-secret"}';
        delegate.data[scopedKey] = '{"scoped-topic":"scoped-secret"}';
        delegate.silentlyIgnoreDeleteKeys.add(scopedKey);

        // Both delete() and write(value: null) MUST verify read-back == null
        // and throw StateError when the scoped entry remains on disk.
        await expectLater(scoped.delete(key: keyChainKey), throwsStateError);
        expect(delegate.data[scopedKey], '{"scoped-topic":"scoped-secret"}');
        expect(
          delegate.data[scoped.legacyMigrationDeletedKey],
          contains(keyChainKey),
        );

        await expectLater(
          scoped.write(key: keyChainKey, value: null),
          throwsStateError,
        );
        expect(delegate.data[scopedKey], '{"scoped-topic":"scoped-secret"}');
        expect(
          delegate.data[scoped.legacyMigrationDeletedKey],
          contains(keyChainKey),
        );

        // Once the delegate honors deletion, retry succeeds cleanly.
        delegate.silentlyIgnoreDeleteKeys.remove(scopedKey);
        await scoped.delete(key: keyChainKey);
        expect(delegate.data.containsKey(scopedKey), isFalse);

        // Subsequent explicit writes can still recreate the bucket and read
        // back their new value without resurrecting the deleted legacy copy.
        await scoped.write(
          key: keyChainKey,
          value: '{"fresh-topic":"fresh-secret"}',
        );
        final Map<String, String> all = await scoped.readAll();
        expect(all[keyChainKey], '{"fresh-topic":"fresh-secret"}');
      },
    );

    test(
      'readLegacyLoginKeychainWalletConnectBucketsWithStatus rejects non-map '
      'or corrupt buckets with transientFailure, accepts empty JSON objects, '
      'and distinguishes userCanceled (-128) from authFailed (-25293)',
      () async {
        const String legacyKey =
            '${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain';
        const String legacyMetaKey =
            '${ReownConstants.CORE_STORAGE_PREFIX}keychain';

        _MacOsTierFakeStorage makeDelegate() =>
            _MacOsTierFakeStorage(dpkEntitled: false);

        // 1. Non-map JSON values (`[]`, `"str"`, empty string, malformed JSON)
        // MUST return transientFailure instead of empty ok.
        for (final String badValue in <String>[
          '[]',
          '"not-an-object"',
          '123',
          '',
          '{corrupt-json',
        ]) {
          final _MacOsTierFakeStorage delegate = makeDelegate();
          final Map<String, String> bucket = delegate.legacyLoginEntries
              .putIfAbsent(
                MacOsKeychainFallbackSecureStorage.macOsServiceName,
                () => <String, String>{},
              );
          bucket[legacyKey] = badValue;
          final MacOsKeychainFallbackSecureStorage storage =
              MacOsKeychainFallbackSecureStorage(
                delegate: delegate,
                isMacOsOverride: true,
                allowLegacyLoginKeychain: false,
              );
          final ({
            LegacyLoginKeychainReadStatus status,
            Map<String, Map<String, dynamic>> buckets,
          })
          result = await storage
              .readLegacyLoginKeychainWalletConnectBucketsWithStatus();
          expect(
            result.status,
            LegacyLoginKeychainReadStatus.transientFailure,
            reason: 'Expected transientFailure for bucket payload: $badValue',
          );
          expect(result.buckets, isEmpty);
        }

        // 2. Valid empty JSON object `{}` with absent secondary bucket is ok.
        {
          final _MacOsTierFakeStorage delegate = makeDelegate();
          final Map<String, String> bucket = delegate.legacyLoginEntries
              .putIfAbsent(
                MacOsKeychainFallbackSecureStorage.macOsServiceName,
                () => <String, String>{},
              );
          bucket[legacyKey] = '{}';
          final MacOsKeychainFallbackSecureStorage storage =
              MacOsKeychainFallbackSecureStorage(
                delegate: delegate,
                isMacOsOverride: true,
                allowLegacyLoginKeychain: false,
              );
          final ({
            LegacyLoginKeychainReadStatus status,
            Map<String, Map<String, dynamic>> buckets,
          })
          result = await storage
              .readLegacyLoginKeychainWalletConnectBucketsWithStatus();
          expect(result.status, LegacyLoginKeychainReadStatus.ok);
          expect(result.buckets, isEmpty);
        }

        // 3. Valid primary + non-map secondary MUST still fail with
        // transientFailure rather than partial ok.
        {
          final _MacOsTierFakeStorage delegate = makeDelegate();
          final Map<String, String> bucket = delegate.legacyLoginEntries
              .putIfAbsent(
                MacOsKeychainFallbackSecureStorage.macOsServiceName,
                () => <String, String>{},
              );
          bucket[legacyKey] = '{"CLIENT_SEED":"seed-1"}';
          bucket[legacyMetaKey] = '[]';
          final MacOsKeychainFallbackSecureStorage storage =
              MacOsKeychainFallbackSecureStorage(
                delegate: delegate,
                isMacOsOverride: true,
                allowLegacyLoginKeychain: false,
              );
          final ({
            LegacyLoginKeychainReadStatus status,
            Map<String, Map<String, dynamic>> buckets,
          })
          result = await storage
              .readLegacyLoginKeychainWalletConnectBucketsWithStatus();
          expect(result.status, LegacyLoginKeychainReadStatus.transientFailure);
        }

        // 4. Error classification: -128 -> userCanceled, -25293 -> authFailed,
        // -25308 -> transientFailure.
        Future<LegacyLoginKeychainReadStatus> classifyError(
          PlatformException err,
        ) async {
          final _MacOsTierFakeStorage delegate = makeDelegate()
            ..onLegacyReadAsync = (_) async {
              throw err;
            };
          final MacOsKeychainFallbackSecureStorage storage =
              MacOsKeychainFallbackSecureStorage(
                delegate: delegate,
                isMacOsOverride: true,
                allowLegacyLoginKeychain: false,
              );
          final ({
            LegacyLoginKeychainReadStatus status,
            Map<String, Map<String, dynamic>> buckets,
          })
          res = await storage
              .readLegacyLoginKeychainWalletConnectBucketsWithStatus();
          return res.status;
        }

        expect(
          await classifyError(
            PlatformException(
              code: 'Unexpected security result code',
              message: 'Code: -128, Message: User canceled the operation.',
              details: -128,
            ),
          ),
          LegacyLoginKeychainReadStatus.userCanceled,
        );
        expect(
          await classifyError(
            PlatformException(
              code: 'Unexpected security result code',
              message:
                  'Code: -25293, Message: The user name or passphrase you '
                  'entered is not correct.',
              details: -25293,
            ),
          ),
          LegacyLoginKeychainReadStatus.authFailed,
        );
        expect(
          await classifyError(
            PlatformException(
              code: 'Unexpected security result code',
              message:
                  'Code: -25308, Message: User interaction is not allowed.',
              details: -25308,
            ),
          ),
          LegacyLoginKeychainReadStatus.transientFailure,
        );
      },
    );
  });
}

class _CorruptingCopyFakeSecureStorage extends _FakeSecureStorage {
  _CorruptingCopyFakeSecureStorage({super.initialData});

  String? corruptWriteForKey;
  Completer<void>? onReadAllStarted;
  Completer<void>? readAllGate;
  final Set<String> silentlyIgnoreDeleteKeys = <String>{};

  @override
  Future<Map<String, String>> readAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    final Map<String, String> snapshot = await super.readAll(
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
    if (onReadAllStarted != null && !onReadAllStarted!.isCompleted) {
      onReadAllStarted!.complete();
    }
    if (readAllGate != null) {
      await readAllGate!.future;
    }
    return snapshot;
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (silentlyIgnoreDeleteKeys.contains(key)) {
      return;
    }
    await super.delete(
      key: key,
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
  }

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (key == corruptWriteForKey && value != null) {
      data[key] = 'corrupt-partial-write';
      return;
    }
    await super.write(
      key: key,
      value: value,
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
  }
}

class _HookedMemoryStore extends _MemoryStore {
  void Function(String key)? onAfterSet;

  @override
  Future<void> set(String key, Map<String, dynamic> value) async {
    await super.set(key, value);
    onAfterSet?.call(key);
  }
}

/// Simulates macOS `flutter_secure_storage_darwin 0.3.2` behavior across the
/// Data Protection Keychain (`usesDataProtectionKeychain: true`) and legacy
/// file-based login Keychain (`usesDataProtectionKeychain: false`), scoped by
/// `accountName` (`kSecAttrService`).
class _MacOsTierFakeStorage extends FlutterSecureStorage {
  _MacOsTierFakeStorage({
    required this.dpkEntitled,
    this.dpkErrorOverride,
    this.simulateLegacyReadAllMinus50 = true,
    this.simulateLegacyContainsKeyMinus34018 = false,
    this.simulateLegacyDuplicateOnOverwrite = false,
  });

  bool dpkEntitled;
  Exception? dpkErrorOverride;
  bool simulateDarwinAbsentKeyDeleteMinus34018 = true;
  bool simulateLegacyReadAllMinus50;
  bool simulateLegacyContainsKeyMinus34018;
  bool simulateLegacyDuplicateOnOverwrite;
  bool failLegacyDeleteEvenWhenPresentWithMinus34018 = false;
  void Function(String key, String value, AppleOptions? mOptions)?
  onLegacyWrite;
  Future<void> Function(String key, String value, AppleOptions? mOptions)?
  onLegacyWriteAsync;
  Future<void> Function(String key)? onLegacyReadAsync;
  bool Function(String key)? dropLegacyWrite;
  int dpkWriteAttempts = 0;

  final Map<String, Map<String, String>> dataProtectionEntries =
      <String, Map<String, String>>{};
  final Map<String, Map<String, String>> legacyLoginEntries =
      <String, Map<String, String>>{};

  static PlatformException _minus34018() => PlatformException(
    code: 'Unexpected security result code',
    message: "Code: -34018, Message: A required entitlement isn't present.",
    details: -34018,
  );

  static PlatformException _minus25299() => PlatformException(
    code: 'Unexpected security result code',
    message:
        'Code: -25299, Message: The specified item already exists in the '
        'keychain.',
    details: -25299,
  );

  static PlatformException _minus50() => PlatformException(
    code: 'Unexpected security result code',
    message:
        'Code: -50, Message: One or more parameters passed to a function were '
        'not valid.',
    details: -50,
  );

  bool _usesDpk(AppleOptions? mOptions) =>
      mOptions is! MacOsOptions || mOptions.usesDataProtectionKeychain;

  String _service(AppleOptions? mOptions) =>
      mOptions?.accountName ?? AppleOptions.defaultAccountName;

  Map<String, String> _bucket(AppleOptions? mOptions) {
    final Map<String, Map<String, String>> tier = _usesDpk(mOptions)
        ? dataProtectionEntries
        : legacyLoginEntries;
    return tier.putIfAbsent(_service(mOptions), () => <String, String>{});
  }

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      await delete(key: key, mOptions: mOptions);
      return;
    }
    if (_usesDpk(mOptions)) {
      dpkWriteAttempts++;
      if (dpkErrorOverride != null) {
        throw dpkErrorOverride!;
      }
      if (!dpkEntitled) {
        throw _minus34018();
      }
    } else if (simulateLegacyDuplicateOnOverwrite &&
        _bucket(mOptions).containsKey(key)) {
      throw _minus25299();
    } else {
      onLegacyWrite?.call(key, value, mOptions);
      if (onLegacyWriteAsync != null) {
        await onLegacyWriteAsync!(key, value, mOptions);
      }
      if (dropLegacyWrite?.call(key) ?? false) {
        return;
      }
    }
    _bucket(mOptions)[key] = value;
  }

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (_usesDpk(mOptions)) {
      if (dpkErrorOverride != null) {
        throw dpkErrorOverride!;
      }
      // Mirrors empirical macOS behavior: unentitled SecItemCopyMatching on
      // DPK returns errSecItemNotFound (-25300 -> null), NOT -34018.
      if (!dpkEntitled) {
        return null;
      }
    } else if (onLegacyReadAsync != null) {
      await onLegacyReadAsync!(key);
    }
    return _bucket(mOptions)[key];
  }

  @override
  Future<Map<String, String>> readAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (_usesDpk(mOptions)) {
      if (dpkErrorOverride != null) {
        throw dpkErrorOverride!;
      }
      if (!dpkEntitled) {
        return <String, String>{};
      }
    } else if (simulateLegacyReadAllMinus50) {
      // Mirrors real macOS file-based Keychain behavior in
      // flutter_secure_storage_darwin 0.3.2: kSecMatchLimitAll +
      // kSecReturnData = true returns errSecParam (-50).
      throw _minus50();
    }
    return Map<String, String>.from(_bucket(mOptions));
  }

  @override
  Future<bool> containsKey({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (_usesDpk(mOptions)) {
      if (dpkErrorOverride != null) {
        throw dpkErrorOverride!;
      }
      if (!dpkEntitled) {
        return false;
      }
    } else if (simulateLegacyContainsKeyMinus34018) {
      throw _minus34018();
    }
    return _bucket(mOptions).containsKey(key);
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (_usesDpk(mOptions)) {
      if (dpkErrorOverride != null) {
        throw dpkErrorOverride!;
      }
      if (!dpkEntitled) {
        throw _minus34018();
      }
      _bucket(mOptions).remove(key);
      return;
    }
    if (failLegacyDeleteEvenWhenPresentWithMinus34018) {
      throw _minus34018();
    }
    final bool existed = _bucket(mOptions).remove(key) != null;
    if (!existed && simulateDarwinAbsentKeyDeleteMinus34018) {
      throw _minus34018();
    }
  }

  @override
  Future<void> deleteAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (_usesDpk(mOptions)) {
      if (dpkErrorOverride != null) {
        throw dpkErrorOverride!;
      }
      if (!dpkEntitled) {
        throw _minus34018();
      }
      _bucket(mOptions).clear();
      return;
    }
    final bool hadEntries = _bucket(mOptions).isNotEmpty;
    _bucket(mOptions).clear();
    if (!hadEntries && simulateDarwinAbsentKeyDeleteMinus34018) {
      throw _minus34018();
    }
  }
}
