import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/settings_security/settings_security.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/wallet_backup/wallet_backup.dart';
import 'package:zenon_syrius_wallet_flutter/services/nom_service.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/functions.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/init_utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

class MockSharedPrefsService extends Mock implements SharedPrefsService {}

void main() {
  group('SettingsSecurityBloc', () {
    late MockSharedPrefsService prefs;
    late List<WalletNotification> notifications;
    late List<String> errorTitles;
    late int? previousAutoLock;
    late double? previousAutoErase;
    late bool? previousAutoEraseEnabled;

    setUp(() {
      previousAutoLock = kAutoLockWalletMinutes;
      previousAutoErase = kAutoEraseWalletLimit;
      previousAutoEraseEnabled = kAutoEraseWalletEnabled;
      prefs = MockSharedPrefsService();
      notifications = <WalletNotification>[];
      errorTitles = <String>[];
      when(() => prefs.put(any(), any<dynamic>())).thenAnswer((_) async {});
    });

    tearDown(() {
      kAutoLockWalletMinutes = previousAutoLock;
      kAutoEraseWalletLimit = previousAutoErase;
      kAutoEraseWalletEnabled = previousAutoEraseEnabled;
    });

    SettingsSecurityBloc buildBloc({
      Future<Signature> Function(List<int> message)? signBytes,
      Future<bool> Function(
        List<int> signature,
        List<int> message,
        List<int> publicKey,
      )?
      verifySignature,
      Future<Uint8List> Function(String filePath)? readFileBytes,
      double initialAutoEraseAttempts = 3,
    }) => SettingsSecurityBloc(
      initialAutoLockMinutes: 15,
      initialAutoEraseAttempts: initialAutoEraseAttempts,
      prefsService: prefs,
      signBytes:
          signBytes ?? (List<int> _) async => Signature('aabbcc', 'ddeeff'),
      verifySignature: verifySignature ?? (_, _, _) async => true,
      readFileBytes:
          readFileBytes ?? (_) async => Uint8List.fromList(<int>[1, 2, 3]),
      addNotification: (WalletNotification notification) async {
        notifications.add(notification);
      },
      reportError: (Object error, String title) async {
        errorTitles.add(title);
      },
    );

    test('starts with auto-erase off for a wallet that is not backed up', () {
      final SharedPrefsService? previousPrefs = sharedPrefsService;
      addTearDown(() => sharedPrefsService = previousPrefs);
      sharedPrefsService = prefs;
      final String? previousPath = kWalletPath;
      addTearDown(() => kWalletPath = previousPath);
      kWalletPath = '/tmp/unbacked_wallet';
      kAutoEraseWalletEnabled = null;
      when(
        () => prefs.get(walletBackupStatusStorageKey(kWalletPath)!),
      ).thenReturn('{"isBackedUp":false}');

      final SettingsSecurityBloc bloc = SettingsSecurityBloc(
        prefsService: prefs,
      );
      addTearDown(bloc.close);
      expect(bloc.state.autoEraseAttempts, 0);
    });

    blocTest<SettingsSecurityBloc, SettingsSecurityState>(
      'updates and persists auto-lock interval',
      build: buildBloc,
      act: (SettingsSecurityBloc bloc) {
        bloc
          ..add(const SettingsSecurityAutoLockChanged(minutes: 25))
          ..add(
            const SettingsSecurityAutoLockConfirmed(
              errorTitle: 'Auto-lock error',
            ),
          );
      },
      expect: () => <Matcher>[
        isA<SettingsSecurityState>().having(
          (SettingsSecurityState s) => s.autoLockMinutes,
          'autoLockMinutes',
          25,
        ),
        isA<SettingsSecurityState>().having(
          (SettingsSecurityState s) => s.isConfirmingAutoLock,
          'isConfirmingAutoLock',
          true,
        ),
        isA<SettingsSecurityState>()
            .having(
              (SettingsSecurityState s) => s.isConfirmingAutoLock,
              'isConfirmingAutoLock',
              false,
            )
            .having(
              (SettingsSecurityState s) => s.autoLockConfirmedNonce,
              'nonce',
              1,
            ),
      ],
      verify: (_) {
        verify(() => prefs.put(kAutoLockWalletMinutesKey, 25)).called(1);
        expect(kAutoLockWalletMinutes, 25);
      },
    );

    blocTest<SettingsSecurityBloc, SettingsSecurityState>(
      'updates and persists auto-erase limit with notification',
      build: buildBloc,
      act: (SettingsSecurityBloc bloc) {
        bloc
          ..add(const SettingsSecurityAutoEraseChanged(attempts: 7))
          ..add(
            const SettingsSecurityAutoEraseConfirmed(
              notificationTitle: 'Changed',
              notificationDetails: 'Now 7',
              errorTitle: 'Error',
            ),
          );
      },
      verify: (_) {
        verify(() => prefs.put(kAutoEraseNumAttemptsKey, 7.0)).called(1);
        expect(kAutoEraseWalletLimit, 7.0);
        expect(notifications, hasLength(1));
      },
    );

    test(
      'activates captured auto-lock value when slider moves during write',
      () async {
        final Completer<void> writeCompleter = Completer<void>();
        when(
          () => prefs.put(kAutoLockWalletMinutesKey, any<dynamic>()),
        ).thenAnswer((_) => writeCompleter.future);

        final SettingsSecurityBloc bloc = buildBloc();
        addTearDown(bloc.close);

        bloc
          ..add(const SettingsSecurityAutoLockChanged(minutes: 10))
          ..add(
            const SettingsSecurityAutoLockConfirmed(
              errorTitle: 'Auto-lock error',
            ),
          );
        await Future<void>.delayed(Duration.zero);

        // User moves slider to 30 while persistence of 10 is still in flight.
        bloc.add(const SettingsSecurityAutoLockChanged(minutes: 30));
        await Future<void>.delayed(Duration.zero);

        writeCompleter.complete();
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<SettingsSecurityState>().having(
              (SettingsSecurityState s) => s.autoLockConfirmedNonce,
              'nonce',
              1,
            ),
          ),
        );

        verify(() => prefs.put(kAutoLockWalletMinutesKey, 10)).called(1);
        expect(kAutoLockWalletMinutes, 10);
        expect(bloc.state.autoLockMinutes, 30);
      },
    );

    test(
      'activates captured auto-erase value when slider moves during write',
      () async {
        final Completer<void> writeCompleter = Completer<void>();
        when(
          () => prefs.put(kAutoEraseNumAttemptsKey, any<dynamic>()),
        ).thenAnswer((_) => writeCompleter.future);

        final SettingsSecurityBloc bloc = buildBloc();
        addTearDown(bloc.close);

        bloc
          ..add(const SettingsSecurityAutoEraseChanged(attempts: 4))
          ..add(
            const SettingsSecurityAutoEraseConfirmed(
              notificationTitle: 'Changed',
              notificationDetails: 'Now 4',
              errorTitle: 'Error',
            ),
          );
        await Future<void>.delayed(Duration.zero);

        // User moves slider to 10 while persistence of 4 is still in flight.
        bloc.add(const SettingsSecurityAutoEraseChanged(attempts: 10));
        await Future<void>.delayed(Duration.zero);

        writeCompleter.complete();
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<SettingsSecurityState>().having(
              (SettingsSecurityState s) => s.isConfirmingAutoErase,
              'isConfirmingAutoErase',
              false,
            ),
          ),
        );

        verify(() => prefs.put(kAutoEraseNumAttemptsKey, 4.0)).called(1);
        expect(kAutoEraseWalletLimit, 4.0);
        expect(bloc.state.autoEraseAttempts, 10.0);
      },
    );

    blocTest<SettingsSecurityBloc, SettingsSecurityState>(
      'signs message with unified domain-separated UTF-8 payload and stores '
      'signature and public key',
      build: () {
        final List<List<int>> signedPayloads = <List<int>>[];
        return buildBloc(
          signBytes: (List<int> message) async {
            signedPayloads.add(List<int>.from(message));
            expect(
              message,
              NoMService.encodeSignedMessagePayload('hello zenon 🚀'),
            );
            return Signature('aabbcc', 'ddeeff');
          },
        );
      },
      act: (SettingsSecurityBloc bloc) => bloc.add(
        const SettingsSecuritySignMessageRequested(
          message: 'hello zenon 🚀',
          errorTitle: 'Sign error',
        ),
      ),
      expect: () => <Matcher>[
        isA<SettingsSecurityState>().having(
          (SettingsSecurityState s) => s.isSigningMessage,
          'isSigningMessage',
          true,
        ),
        isA<SettingsSecurityState>()
            .having(
              (SettingsSecurityState s) => s.signedMessageSignature,
              'signature',
              'aabbcc',
            )
            .having(
              (SettingsSecurityState s) => s.signedMessagePublicKey,
              'publicKey',
              'ddeeff',
            ),
      ],
    );

    blocTest<SettingsSecurityBloc, SettingsSecurityState>(
      'verifies valid domain-separated message, notifies, and increments nonce',
      build: () => buildBloc(
        verifySignature:
            (List<int> sig, List<int> msg, List<int> pubKey) async {
              return listEquals(
                msg,
                NoMService.encodeSignedMessagePayload('hello 🚀'),
              );
            },
      ),
      act: (SettingsSecurityBloc bloc) => bloc.add(
        const SettingsSecurityVerifyMessageRequested(
          message: 'hello 🚀',
          signature: 'aabb',
          publicKey: 'ccdd',
          successTitle: 'Verified',
          successDetails: 'OK',
          invalidMessage: 'Invalid',
          errorTitle: 'Verify error',
        ),
      ),
      expect: () => <Matcher>[
        isA<SettingsSecurityState>().having(
          (SettingsSecurityState s) => s.isVerifyingMessage,
          'isVerifyingMessage',
          true,
        ),
        isA<SettingsSecurityState>()
            .having(
              (SettingsSecurityState s) => s.isVerifyingMessage,
              'isVerifyingMessage',
              false,
            )
            .having(
              (SettingsSecurityState s) => s.messageVerifiedNonce,
              'nonce',
              1,
            ),
      ],
      verify: (_) {
        expect(notifications, hasLength(1));
        expect(errorTitles, isEmpty);
      },
    );

    blocTest<SettingsSecurityBloc, SettingsSecurityState>(
      'falls back to verifying legacy unprefixed UTF-8 message signatures',
      build: () => buildBloc(
        verifySignature:
            (List<int> sig, List<int> msg, List<int> pubKey) async {
              return listEquals(msg, utf8.encode('legacy hello'));
            },
      ),
      act: (SettingsSecurityBloc bloc) => bloc.add(
        const SettingsSecurityVerifyMessageRequested(
          message: 'legacy hello',
          signature: 'aabb',
          publicKey: 'ccdd',
          successTitle: 'Verified',
          successDetails: 'OK',
          invalidMessage: 'Invalid',
          errorTitle: 'Verify error',
        ),
      ),
      expect: () => <Matcher>[
        isA<SettingsSecurityState>().having(
          (SettingsSecurityState s) => s.isVerifyingMessage,
          'isVerifyingMessage',
          true,
        ),
        isA<SettingsSecurityState>()
            .having(
              (SettingsSecurityState s) => s.isVerifyingMessage,
              'isVerifyingMessage',
              false,
            )
            .having(
              (SettingsSecurityState s) => s.messageVerifiedNonce,
              'nonce',
              1,
            ),
      ],
      verify: (_) {
        expect(notifications, hasLength(1));
        expect(errorTitles, isEmpty);
      },
    );

    blocTest<SettingsSecurityBloc, SettingsSecurityState>(
      'falls back to verifying legacy UTF-16 codeUnits for non-ASCII messages',
      build: () => buildBloc(
        verifySignature:
            (List<int> sig, List<int> msg, List<int> pubKey) async {
              return listEquals(msg, Uint8List.fromList('café 🚀'.codeUnits));
            },
      ),
      act: (SettingsSecurityBloc bloc) => bloc.add(
        const SettingsSecurityVerifyMessageRequested(
          message: 'café 🚀',
          signature: 'aabb',
          publicKey: 'ccdd',
          successTitle: 'Verified',
          successDetails: 'OK',
          invalidMessage: 'Invalid',
          errorTitle: 'Verify error',
        ),
      ),
      expect: () => <Matcher>[
        isA<SettingsSecurityState>().having(
          (SettingsSecurityState s) => s.isVerifyingMessage,
          'isVerifyingMessage',
          true,
        ),
        isA<SettingsSecurityState>()
            .having(
              (SettingsSecurityState s) => s.isVerifyingMessage,
              'isVerifyingMessage',
              false,
            )
            .having(
              (SettingsSecurityState s) => s.messageVerifiedNonce,
              'nonce',
              1,
            ),
      ],
      verify: (_) {
        expect(notifications, hasLength(1));
        expect(errorTitles, isEmpty);
      },
    );

    blocTest<SettingsSecurityBloc, SettingsSecurityState>(
      'reports error when message verification returns false',
      build: () => buildBloc(verifySignature: (_, _, _) async => false),
      act: (SettingsSecurityBloc bloc) => bloc.add(
        const SettingsSecurityVerifyMessageRequested(
          message: 'hello',
          signature: 'aabb',
          publicKey: 'ccdd',
          successTitle: 'Verified',
          successDetails: 'OK',
          invalidMessage: 'Invalid',
          errorTitle: 'Verify error',
        ),
      ),
      verify: (_) {
        expect(errorTitles, <String>['Verify error']);
        expect(notifications, isEmpty);
      },
    );

    blocTest<SettingsSecurityBloc, SettingsSecurityState>(
      'signs domain-separated file digest payload (never bare 32-byte digest) '
      'and increments fileSignedNonce',
      build: () {
        final List<int> expectedDigest = Crypto.digest(<int>[1, 2, 3]);
        final Uint8List expectedPayload =
            SettingsSecurityBloc.encodeSignedFilePayload(expectedDigest);
        expect(expectedDigest.length, 32);
        expect(expectedPayload.length, isNot(32));
        expect(
          utf8.decode(expectedPayload),
          startsWith(SettingsSecurityBloc.signedFilePrefix),
        );
        return buildBloc(
          signBytes: (List<int> message) async {
            expect(message, expectedPayload);
            expect(listEquals(message, expectedDigest), isFalse);
            return Signature('aabbcc', 'ddeeff');
          },
        );
      },
      act: (SettingsSecurityBloc bloc) => bloc.add(
        const SettingsSecuritySignFileRequested(
          filePath: '/tmp/sample.bin',
          errorTitle: 'Sign file error',
        ),
      ),
      expect: () => <Matcher>[
        isA<SettingsSecurityState>().having(
          (SettingsSecurityState s) => s.isSigningFile,
          'isSigningFile',
          true,
        ),
        isA<SettingsSecurityState>()
            .having(
              (SettingsSecurityState s) => s.signedFileHash,
              'signedFileHash',
              'aabbcc',
            )
            .having(
              (SettingsSecurityState s) => s.signedFilePublicKey,
              'signedFilePublicKey',
              'ddeeff',
            )
            .having(
              (SettingsSecurityState s) => s.fileSignedNonce,
              'fileSignedNonce',
              1,
            ),
      ],
    );

    blocTest<SettingsSecurityBloc, SettingsSecurityState>(
      'verifies domain-separated file payload and increments fileVerifiedNonce',
      build: () {
        final Uint8List expectedPayload =
            SettingsSecurityBloc.encodeSignedFilePayload(
              Crypto.digest(<int>[1, 2, 3]),
            );
        return buildBloc(
          verifySignature:
              (List<int> sig, List<int> msg, List<int> pubKey) async {
                return listEquals(msg, expectedPayload);
              },
        );
      },
      act: (SettingsSecurityBloc bloc) => bloc.add(
        const SettingsSecurityVerifyFileRequested(
          filePath: '/tmp/sample.bin',
          signedHash: 'aabb',
          publicKey: 'ccdd',
          successTitle: 'File verified',
          successDetails: 'OK',
          invalidMessage: 'Invalid hash',
          errorTitle: 'Verify file error',
        ),
      ),
      expect: () => <Matcher>[
        isA<SettingsSecurityState>().having(
          (SettingsSecurityState s) => s.isVerifyingFile,
          'isVerifyingFile',
          true,
        ),
        isA<SettingsSecurityState>()
            .having(
              (SettingsSecurityState s) => s.isVerifyingFile,
              'isVerifyingFile',
              false,
            )
            .having(
              (SettingsSecurityState s) => s.fileVerifiedNonce,
              'fileVerifiedNonce',
              1,
            ),
      ],
      verify: (_) {
        expect(notifications, hasLength(1));
        expect(errorTitles, isEmpty);
      },
    );

    blocTest<SettingsSecurityBloc, SettingsSecurityState>(
      'rejects bare 32-byte digest signature during file verification',
      build: () {
        final List<int> bareDigest = Crypto.digest(<int>[1, 2, 3]);
        return buildBloc(
          verifySignature:
              (List<int> sig, List<int> msg, List<int> pubKey) async {
                // Simulates a signature valid only over the bare 32-byte digest
                // (e.g. a transaction block hash). Must NOT verify as a file.
                return listEquals(msg, bareDigest);
              },
        );
      },
      act: (SettingsSecurityBloc bloc) => bloc.add(
        const SettingsSecurityVerifyFileRequested(
          filePath: '/tmp/sample.bin',
          signedHash: 'aabb',
          publicKey: 'ccdd',
          successTitle: 'File verified',
          successDetails: 'OK',
          invalidMessage: 'Invalid hash',
          errorTitle: 'Verify file error',
        ),
      ),
      verify: (_) {
        expect(notifications, isEmpty);
        expect(errorTitles, <String>['Verify file error']);
      },
    );

    blocTest<SettingsSecurityBloc, SettingsSecurityState>(
      'persists auto-lock On close via separate enabled flag while keeping a '
      'positive legacy interval for downgrade safety',
      setUp: () {
        kAutoLockWalletMinutes = 25;
      },
      build: buildBloc,
      act: (SettingsSecurityBloc bloc) {
        bloc
          ..add(const SettingsSecurityAutoLockChanged(minutes: 0))
          ..add(
            const SettingsSecurityAutoLockConfirmed(
              errorTitle: 'Auto-lock error',
            ),
          );
      },
      verify: (_) {
        verify(() => prefs.put(kAutoLockEnabledKey, false)).called(1);
        verify(() => prefs.put(kAutoLockWalletMinutesKey, 25)).called(1);
        verifyNever(() => prefs.put(kAutoLockWalletMinutesKey, 0));
        expect(kAutoLockWalletMinutes, 0);
      },
    );

    blocTest<SettingsSecurityBloc, SettingsSecurityState>(
      'restores committed auto-lock policy when enabled-flag persistence fails',
      setUp: () {
        kAutoLockWalletMinutes = 15;
        when(
          () => prefs.put(kAutoLockEnabledKey, any<dynamic>()),
        ).thenThrow(Exception('disk full'));
      },
      build: buildBloc,
      act: (SettingsSecurityBloc bloc) {
        bloc
          ..add(const SettingsSecurityAutoLockChanged(minutes: 30))
          ..add(
            const SettingsSecurityAutoLockConfirmed(
              errorTitle: 'Auto-lock save failed',
            ),
          );
      },
      verify: (SettingsSecurityBloc bloc) {
        verify(() => prefs.put(kAutoLockWalletMinutesKey, 30)).called(1);
        verify(() => prefs.put(kAutoLockWalletMinutesKey, 15)).called(1);
        expect(bloc.state.autoLockMinutes, 15);
        expect(bloc.state.isConfirmingAutoLock, isFalse);
        expect(kAutoLockWalletMinutes, 15);
        expect(errorTitles, <String>['Auto-lock save failed']);
      },
    );

    blocTest<SettingsSecurityBloc, SettingsSecurityState>(
      'persists auto-erase Off via separate enabled flag while keeping a '
      'positive legacy threshold for downgrade safety',
      setUp: () {
        kAutoEraseWalletLimit = 5.0;
        kAutoEraseWalletEnabled = true;
      },
      build: buildBloc,
      act: (SettingsSecurityBloc bloc) {
        bloc
          ..add(const SettingsSecurityAutoEraseChanged(attempts: 0))
          ..add(
            const SettingsSecurityAutoEraseConfirmed(
              notificationTitle: 'Changed',
              notificationDetails: 'Off',
              errorTitle: 'Error',
            ),
          );
      },
      verify: (_) {
        verify(() => prefs.put(kAutoEraseEnabledKey, false)).called(1);
        verify(() => prefs.put(kAutoEraseNumAttemptsKey, 5.0)).called(1);
        expect(kAutoEraseWalletEnabled, isFalse);
        expect(kAutoEraseWalletLimit, 5.0);
      },
    );

    blocTest<SettingsSecurityBloc, SettingsSecurityState>(
      'restores committed auto-erase policy when persistence fails',
      setUp: () {
        when(
          () => prefs.put(kAutoEraseNumAttemptsKey, any<dynamic>()),
        ).thenThrow(Exception('disk full'));
      },
      build: buildBloc,
      act: (SettingsSecurityBloc bloc) {
        bloc
          ..add(const SettingsSecurityAutoEraseChanged(attempts: 10))
          ..add(
            const SettingsSecurityAutoEraseConfirmed(
              notificationTitle: 'Changed',
              notificationDetails: 'Now 10',
              errorTitle: 'Save failed',
            ),
          );
      },
      verify: (SettingsSecurityBloc bloc) {
        expect(bloc.state.autoEraseAttempts, 3.0);
        expect(bloc.state.isConfirmingAutoErase, isFalse);
        expect(errorTitles, <String>['Save failed']);
      },
    );

    test(
      'threshold-only update while enabled skips redundant enabled-flag write',
      () async {
        final Map<String, dynamic> stored = <String, dynamic>{
          kAutoEraseNumAttemptsKey: 3.0,
          kAutoEraseEnabledKey: true,
        };
        kAutoEraseWalletLimit = 3.0;
        kAutoEraseWalletEnabled = true;

        when(
          () => prefs.get(
            any(),
            defaultValue: any<dynamic>(named: 'defaultValue'),
          ),
        ).thenAnswer((Invocation inv) {
          final String key = inv.positionalArguments.first as String;
          return stored.containsKey(key)
              ? stored[key]
              : inv.namedArguments[#defaultValue];
        });
        when(
          () => prefs.put(kAutoEraseNumAttemptsKey, any<dynamic>()),
        ).thenAnswer((Invocation inv) async {
          stored[kAutoEraseNumAttemptsKey] = inv.positionalArguments[1];
        });
        when(
          () => prefs.put(kAutoEraseEnabledKey, any<dynamic>()),
        ).thenThrow(Exception('should not rewrite unchanged enabled flag'));

        final SettingsSecurityBloc bloc = buildBloc();
        addTearDown(bloc.close);

        bloc
          ..add(const SettingsSecurityAutoEraseChanged(attempts: 10))
          ..add(
            const SettingsSecurityAutoEraseConfirmed(
              attempts: 10,
              notificationTitle: 'Changed',
              notificationDetails: 'Now 10',
              errorTitle: 'Save failed',
            ),
          );
        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<SettingsSecurityState>()
                .having(
                  (SettingsSecurityState s) => s.isConfirmingAutoErase,
                  'isConfirmingAutoErase',
                  false,
                )
                .having(
                  (SettingsSecurityState s) => s.autoEraseAttempts,
                  'autoEraseAttempts',
                  10.0,
                ),
          ),
        );
        await Future<void>.delayed(Duration.zero);

        expect(stored[kAutoEraseNumAttemptsKey], 10.0);
        expect(kAutoEraseWalletLimit, 10.0);
        expect(kAutoEraseWalletEnabled, isTrue);
        expect(errorTitles, isEmpty);
        verifyNever(() => prefs.put(kAutoEraseEnabledKey, any<dynamic>()));
      },
    );

    test(
      'binds queued auto-erase confirmations to each event selected attempts',
      () async {
        final Map<String, dynamic> stored = <String, dynamic>{
          kAutoEraseNumAttemptsKey: 3.0,
          kAutoEraseEnabledKey: true,
        };
        final List<String> writeLog = <String>[];
        kAutoEraseWalletLimit = 3.0;
        kAutoEraseWalletEnabled = true;

        when(
          () => prefs.get(
            any(),
            defaultValue: any<dynamic>(named: 'defaultValue'),
          ),
        ).thenAnswer((Invocation inv) {
          final String key = inv.positionalArguments.first as String;
          return stored.containsKey(key)
              ? stored[key]
              : inv.namedArguments[#defaultValue];
        });
        when(() => prefs.put(any(), any<dynamic>())).thenAnswer((
          Invocation inv,
        ) async {
          final String key = inv.positionalArguments[0] as String;
          final dynamic value = inv.positionalArguments[1];
          stored[key] = value;
          writeLog.add('$key=$value');
        });

        final SettingsSecurityBloc bloc = buildBloc();
        addTearDown(bloc.close);

        bloc
          ..add(const SettingsSecurityAutoEraseChanged(attempts: 0))
          ..add(
            const SettingsSecurityAutoEraseConfirmed(
              attempts: 0,
              notificationTitle: 'Auto-erase changed',
              notificationDetails: 'Off',
              errorTitle: 'Save failed',
            ),
          )
          ..add(const SettingsSecurityAutoEraseChanged(attempts: 5))
          ..add(
            const SettingsSecurityAutoEraseConfirmed(
              attempts: 5,
              notificationTitle: 'Auto-erase changed',
              notificationDetails: 'Now 5',
              errorTitle: 'Save failed',
            ),
          );

        await expectLater(
          bloc.stream,
          emitsThrough(
            isA<SettingsSecurityState>()
                .having(
                  (SettingsSecurityState s) => s.isConfirmingAutoErase,
                  'isConfirmingAutoErase',
                  false,
                )
                .having(
                  (SettingsSecurityState s) => s.autoEraseAttempts,
                  'autoEraseAttempts',
                  5.0,
                ),
          ),
        );
        await Future<void>.delayed(Duration.zero);

        expect(writeLog, <String>[
          '$kAutoEraseEnabledKey=false',
          '$kAutoEraseNumAttemptsKey=5.0',
          '$kAutoEraseEnabledKey=true',
        ]);
        expect(kAutoEraseWalletEnabled, isTrue);
        expect(kAutoEraseWalletLimit, 5.0);
        expect(errorTitles, isEmpty);
      },
    );

    group('first auto-erase choice for a wallet that is not backed up', () {
      late Map<String, dynamic> stored;
      late Set<Object?> failingWrites;

      setUp(() {
        final SharedPrefsService? previousPrefs = sharedPrefsService;
        addTearDown(() => sharedPrefsService = previousPrefs);
        sharedPrefsService = prefs;
        stored = <String, dynamic>{};
        failingWrites = <Object?>{};
        kAutoEraseWalletLimit = null;
        kAutoEraseWalletEnabled = null;
        when(
          () => prefs.get(
            any(),
            defaultValue: any<dynamic>(named: 'defaultValue'),
          ),
        ).thenAnswer(
          (Invocation inv) => stored.containsKey(inv.positionalArguments.first)
              ? stored[inv.positionalArguments.first]
              : inv.namedArguments[#defaultValue],
        );
        when(() => prefs.put(any(), any<dynamic>())).thenAnswer((
          Invocation inv,
        ) async {
          final String key = inv.positionalArguments[0] as String;
          final dynamic value = inv.positionalArguments[1];
          if (failingWrites.contains((key, value))) {
            throw Exception('disk full');
          }
          stored[key] = value;
        });
      });

      Future<SettingsSecurityBloc> choose(double attempts) async {
        final SettingsSecurityBloc bloc = buildBloc(
          initialAutoEraseAttempts: 0,
        );
        addTearDown(bloc.close);
        bloc.add(
          SettingsSecurityAutoEraseConfirmed(
            attempts: attempts,
            notificationTitle: 'Changed',
            notificationDetails: 'Now $attempts',
            errorTitle: 'Save failed',
          ),
        );
        await bloc.stream.firstWhere(
          (SettingsSecurityState s) => !s.isConfirmingAutoErase,
        );
        await Future<void>.delayed(Duration.zero);
        return bloc;
      }

      for (final double attempts in <double>[3, 5]) {
        test('of $attempts stays unset after a restart when saving the choice '
            'fails', () async {
          failingWrites.add((kAutoEraseEnabledKey, true));
          final SettingsSecurityBloc bloc = await choose(attempts);
          expect(bloc.state.autoEraseAttempts, 0);
          expect(errorTitles, <String>['Save failed']);

          InitUtils.setAutoEraseWalletNumAttemptsForTesting();
          expect(kAutoEraseWalletEnabled, isNull);
        });

        test('of $attempts stays unset after a restart when saving the limit '
            'fails', () async {
          failingWrites.add((kAutoEraseNumAttemptsKey, attempts));
          final SettingsSecurityBloc bloc = await choose(attempts);
          expect(bloc.state.autoEraseAttempts, 0);
          expect(errorTitles, <String>['Save failed']);

          InitUtils.setAutoEraseWalletNumAttemptsForTesting();
          expect(kAutoEraseWalletEnabled, isNull);
        });
      }

      test('shows what is stored when undoing a failed save fails '
          'too', () async {
        failingWrites
          ..add((kAutoEraseNumAttemptsKey, 5.0))
          ..add((kAutoEraseEnabledKey, null));
        final SettingsSecurityBloc bloc = await choose(5);
        expect(bloc.state.autoEraseAttempts, 3);
        expect(kAutoEraseWalletEnabled, isTrue);

        InitUtils.setAutoEraseWalletNumAttemptsForTesting();
        expect(kAutoEraseWalletEnabled, isTrue);
        expect(kAutoEraseWalletLimit, 3);
      });
    });

    test('rolls back persisted auto-erase threshold when enabling fails '
        'so startup restores committed policy', () async {
      final Map<String, dynamic> stored = <String, dynamic>{
        kAutoEraseNumAttemptsKey: 3.0,
        kAutoEraseEnabledKey: false,
      };
      kAutoEraseWalletLimit = 3.0;
      kAutoEraseWalletEnabled = false;

      when(
        () =>
            prefs.get(any(), defaultValue: any<dynamic>(named: 'defaultValue')),
      ).thenAnswer((Invocation inv) {
        final String key = inv.positionalArguments.first as String;
        return stored.containsKey(key)
            ? stored[key]
            : inv.namedArguments[#defaultValue];
      });
      when(
        () => prefs.put(kAutoEraseNumAttemptsKey, any<dynamic>()),
      ).thenAnswer((Invocation inv) async {
        stored[kAutoEraseNumAttemptsKey] = inv.positionalArguments[1];
      });
      when(
        () => prefs.put(kAutoEraseEnabledKey, any<dynamic>()),
      ).thenThrow(Exception('disk full on enabled flag'));

      final SettingsSecurityBloc bloc = buildBloc(initialAutoEraseAttempts: 0);
      addTearDown(bloc.close);

      bloc
        ..add(const SettingsSecurityAutoEraseChanged(attempts: 10))
        ..add(
          const SettingsSecurityAutoEraseConfirmed(
            attempts: 10,
            notificationTitle: 'Changed',
            notificationDetails: 'Now 10',
            errorTitle: 'Save failed',
          ),
        );
      await expectLater(
        bloc.stream,
        emitsThrough(
          isA<SettingsSecurityState>()
              .having(
                (SettingsSecurityState s) => s.isConfirmingAutoErase,
                'isConfirmingAutoErase',
                false,
              )
              .having(
                (SettingsSecurityState s) => s.autoEraseAttempts,
                'autoEraseAttempts',
                0.0,
              ),
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(kAutoEraseWalletLimit, 3.0);
      expect(kAutoEraseWalletEnabled, isFalse);
      expect(errorTitles, <String>['Save failed']);

      // Simulate startup policy restoration from persisted preferences.
      final double restoredLimit =
          prefs.get(
                kAutoEraseNumAttemptsKey,
                defaultValue: kAutoEraseNumAttemptsDefault,
              )
              as double;
      final bool restoredEnabled =
          prefs.get(kAutoEraseEnabledKey, defaultValue: restoredLimit > 0)
              as bool;
      expect(restoredLimit, 3.0);
      expect(restoredEnabled, isFalse);
    });

    test('reflects persisted threshold and unlocks control when rollback write '
        'also fails', () async {
      final Map<String, dynamic> stored = <String, dynamic>{
        kAutoEraseNumAttemptsKey: 3.0,
        kAutoEraseEnabledKey: false,
      };
      kAutoEraseWalletLimit = 3.0;
      kAutoEraseWalletEnabled = false;
      int thresholdWrites = 0;

      when(
        () =>
            prefs.get(any(), defaultValue: any<dynamic>(named: 'defaultValue')),
      ).thenAnswer((Invocation inv) {
        final String key = inv.positionalArguments.first as String;
        return stored.containsKey(key)
            ? stored[key]
            : inv.namedArguments[#defaultValue];
      });
      when(
        () => prefs.put(kAutoEraseNumAttemptsKey, any<dynamic>()),
      ).thenAnswer((Invocation inv) async {
        thresholdWrites += 1;
        if (thresholdWrites == 1) {
          stored[kAutoEraseNumAttemptsKey] = inv.positionalArguments[1];
          return;
        }
        throw Exception('rollback failed');
      });
      when(
        () => prefs.put(kAutoEraseEnabledKey, any<dynamic>()),
      ).thenThrow(Exception('disk full on enabled flag'));

      final SettingsSecurityBloc bloc = buildBloc(initialAutoEraseAttempts: 0);
      addTearDown(bloc.close);

      bloc
        ..add(const SettingsSecurityAutoEraseChanged(attempts: 10))
        ..add(
          const SettingsSecurityAutoEraseConfirmed(
            attempts: 10,
            notificationTitle: 'Changed',
            notificationDetails: 'Now 10',
            errorTitle: 'Save failed',
          ),
        );
      await expectLater(
        bloc.stream,
        emitsThrough(
          isA<SettingsSecurityState>()
              .having(
                (SettingsSecurityState s) => s.isConfirmingAutoErase,
                'isConfirmingAutoErase',
                false,
              )
              .having(
                (SettingsSecurityState s) => s.autoEraseAttempts,
                'autoEraseAttempts',
                0.0,
              ),
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(bloc.state.isConfirmingAutoErase, isFalse);
      expect(stored[kAutoEraseNumAttemptsKey], 10.0);
      expect(kAutoEraseWalletLimit, 10.0);
      expect(kAutoEraseWalletEnabled, isFalse);
      expect(errorTitles, <String>['Save failed']);
    });
  });
}
