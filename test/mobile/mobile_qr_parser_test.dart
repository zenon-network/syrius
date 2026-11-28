import 'package:flutter_test/flutter_test.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/mobile_qr_parser.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

void main() {
  group('parseMobileQrPayload', () {
    const String validAddress = 'z1qxemdeddedxt0kenxxxxxxxxxxxxxxxxh9amk0';
    const String validWcUri =
        'wc:00e46b692d07958b353272276a613426940933349f16c3e2f565107474627392@2'
        '?relay-protocol=irn&symKey=abcdef1234567890';

    test('recognizes WalletConnect v2 pairing URIs', () {
      final MobileQrScanResult? result = parseMobileQrPayload(validWcUri);
      expect(result, isA<MobileQrWalletConnect>());
      expect((result! as MobileQrWalletConnect).uri, validWcUri);
    });

    test('recognizes bare Zenon Bech32 addresses', () {
      final MobileQrScanResult? result = parseMobileQrPayload(
        '  $validAddress  ',
      );
      expect(result, isA<MobileQrPayment>());
      final MobileQrPayment payment = result! as MobileQrPayment;
      expect(payment.address, validAddress);
      expect(payment.tokenStandard, isNull);
      expect(payment.amount, isNull);
    });

    test('recognizes Zenon payment request URIs with token and amount', () {
      final MobileQrScanResult? result = parseMobileQrPayload(
        'znn:$validAddress?zts=$znnTokenStandard&amount=250000000',
      );
      expect(result, isA<MobileQrPayment>());
      final MobileQrPayment payment = result! as MobileQrPayment;
      expect(payment.address, validAddress);
      expect(payment.tokenStandard, znnTokenStandard);
      expect(payment.amount, BigInt.from(250000000));
    });

    test('returns null for empty or unrecognized QR payloads', () {
      expect(parseMobileQrPayload(null), isNull);
      expect(parseMobileQrPayload('   '), isNull);
      expect(parseMobileQrPayload('https://example.com'), isNull);
      expect(parseMobileQrPayload('not-a-zenon-address'), isNull);
    });
  });
}
