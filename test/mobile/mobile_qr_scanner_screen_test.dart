import 'package:ai_barcode_scanner/ai_barcode_scanner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/mobile.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/new_app_themes.dart';

void main() {
  const String validZenonAddress = 'z1qxemdeddedxt0kenxxxxxxxxxxxxxxxxh9amk0';
  const String validWalletConnectUri =
      'wc:00e46b69-d0cc-4b3e-b6a2-cee442f97188@2'
      '?relay-protocol=irn'
      '&symKey=51c560d432b86c0931a45f6fe4a9290f'
      'e1cad021de6072226345d05a28c74a22';

  BarcodeCapture captureFor(String rawValue) {
    return BarcodeCapture(barcodes: <Barcode>[Barcode(rawValue: rawValue)]);
  }

  group('MobileQrScannerScreen route-safe timeout & allowedTypes filter', () {
    testWidgets(
      'camera error timeout pops scanner when it is still the current route',
      (WidgetTester tester) async {
        final GlobalKey<NavigatorState> navKey = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Builder(
              builder: (BuildContext context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () {
                    Navigator.of(context).push<MobileQrScanResult>(
                      MaterialPageRoute<MobileQrScanResult>(
                        builder: (_) => MobileQrScannerScreen(
                          errorPopTimeout: const Duration(seconds: 2),
                          scannerBuilder:
                              (
                                BuildContext ctx, {
                                required bool Function(BarcodeCapture)
                                validator,
                                required void Function(BarcodeCapture) onDetect,
                                required Widget Function(
                                  BuildContext,
                                  MobileScannerException,
                                )
                                errorBuilder,
                                required ScannerLabels labels,
                              }) => errorBuilder(
                                ctx,
                                const MobileScannerException(
                                  errorCode:
                                      MobileScannerErrorCode.permissionDenied,
                                ),
                              ),
                        ),
                      ),
                    );
                  },
                  child: const Text('Open Scanner'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Scanner'));
        await tester.pumpAndSettle();
        expect(find.byType(MobileQrScannerScreen), findsOneWidget);
        expect(find.textContaining('Camera access is off'), findsOneWidget);
        expect(find.textContaining('MobileScannerErrorCode'), findsNothing);

        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(find.byType(MobileQrScannerScreen), findsNothing);
      },
    );

    testWidgets(
      'camera error timeout does NOT pop a newer route pushed on top of '
      'scanner',
      (WidgetTester tester) async {
        final GlobalKey<NavigatorState> navKey = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Builder(
              builder: (BuildContext context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () {
                    Navigator.of(context).push<MobileQrScanResult>(
                      MaterialPageRoute<MobileQrScanResult>(
                        builder: (_) => MobileQrScannerScreen(
                          errorPopTimeout: const Duration(seconds: 2),
                          scannerBuilder:
                              (
                                BuildContext ctx, {
                                required bool Function(BarcodeCapture)
                                validator,
                                required void Function(BarcodeCapture) onDetect,
                                required Widget Function(
                                  BuildContext,
                                  MobileScannerException,
                                )
                                errorBuilder,
                                required ScannerLabels labels,
                              }) => errorBuilder(
                                ctx,
                                const MobileScannerException(
                                  errorCode:
                                      MobileScannerErrorCode.genericError,
                                ),
                              ),
                        ),
                      ),
                    );
                  },
                  child: const Text('Open Scanner'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Scanner'));
        await tester.pumpAndSettle();
        expect(find.byType(MobileQrScannerScreen), findsOneWidget);

        // Push another route on top before the 2s timeout fires.
        navKey.currentState!.push<void>(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('Overlay Route')),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Overlay Route'), findsOneWidget);

        // Timeout fires while scanner is NOT the current route -> must NOT pop
        // the Overlay Route!
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
        expect(find.text('Overlay Route'), findsOneWidget);
      },
    );

    testWidgets(
      'payment-only allowedTypes rejects WalletConnect QR with inline hint '
      'and accepts Zenon address QR',
      (WidgetTester tester) async {
        bool Function(BarcodeCapture)? capturedValidator;
        void Function(BarcodeCapture)? capturedOnDetect;
        MobileQrScanResult? scanResult;

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Builder(
              builder: (BuildContext context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () async {
                    scanResult = await Navigator.of(context)
                        .push<MobileQrScanResult>(
                          MaterialPageRoute<MobileQrScanResult>(
                            builder: (_) => MobileQrScannerScreen(
                              allowedTypes: const <MobileQrPayloadType>{
                                MobileQrPayloadType.payment,
                              },
                              scannerBuilder:
                                  (
                                    BuildContext ctx, {
                                    required bool Function(BarcodeCapture)
                                    validator,
                                    required void Function(BarcodeCapture)
                                    onDetect,
                                    required Widget Function(
                                      BuildContext,
                                      MobileScannerException,
                                    )
                                    errorBuilder,
                                    required ScannerLabels labels,
                                  }) {
                                    capturedValidator = validator;
                                    capturedOnDetect = onDetect;
                                    return const SizedBox.expand();
                                  },
                            ),
                          ),
                        );
                  },
                  child: const Text('Scan Payment'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Scan Payment'));
        await tester.pumpAndSettle();
        expect(find.byType(MobileQrScannerScreen), findsOneWidget);

        // WalletConnect QR must be rejected with an inline hint and NOT pop.
        expect(capturedValidator!(captureFor(validWalletConnectUri)), isFalse);
        capturedOnDetect!(captureFor(validWalletConnectUri));
        await tester.pump();

        expect(find.byType(MobileQrScannerScreen), findsOneWidget);
        expect(
          find.byKey(const Key('mobile_qr_unsupported_hint')),
          findsOneWidget,
        );
        expect(scanResult, isNull);

        // Valid Zenon payment QR must validate and pop with MobileQrPayment.
        expect(capturedValidator!(captureFor(validZenonAddress)), isTrue);
        capturedOnDetect!(captureFor(validZenonAddress));
        await tester.pumpAndSettle();

        expect(find.byType(MobileQrScannerScreen), findsNothing);
        expect(scanResult, isA<MobileQrPayment>());
        expect((scanResult! as MobileQrPayment).address, validZenonAddress);
      },
    );

    testWidgets(
      'walletConnect-only allowedTypes rejects Zenon address QR with inline '
      'hint and accepts WalletConnect URI',
      (WidgetTester tester) async {
        bool Function(BarcodeCapture)? capturedValidator;
        void Function(BarcodeCapture)? capturedOnDetect;
        MobileQrScanResult? scanResult;

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Builder(
              builder: (BuildContext context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () async {
                    scanResult = await Navigator.of(context)
                        .push<MobileQrScanResult>(
                          MaterialPageRoute<MobileQrScanResult>(
                            builder: (_) => MobileQrScannerScreen(
                              allowedTypes: const <MobileQrPayloadType>{
                                MobileQrPayloadType.walletConnect,
                              },
                              scannerBuilder:
                                  (
                                    BuildContext ctx, {
                                    required bool Function(BarcodeCapture)
                                    validator,
                                    required void Function(BarcodeCapture)
                                    onDetect,
                                    required Widget Function(
                                      BuildContext,
                                      MobileScannerException,
                                    )
                                    errorBuilder,
                                    required ScannerLabels labels,
                                  }) {
                                    capturedValidator = validator;
                                    capturedOnDetect = onDetect;
                                    return const SizedBox.expand();
                                  },
                            ),
                          ),
                        );
                  },
                  child: const Text('Scan WC'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Scan WC'));
        await tester.pumpAndSettle();

        // Zenon payment QR must be rejected with WalletConnect hint and not
        // pop.
        expect(capturedValidator!(captureFor(validZenonAddress)), isFalse);
        capturedOnDetect!(captureFor(validZenonAddress));
        await tester.pump();

        expect(find.byType(MobileQrScannerScreen), findsOneWidget);
        expect(
          find.byKey(const Key('mobile_qr_unsupported_hint')),
          findsOneWidget,
        );
        expect(
          find.text('Please scan a valid WalletConnect QR code'),
          findsOneWidget,
        );
        expect(scanResult, isNull);

        // WalletConnect URI must validate and pop with MobileQrWalletConnect.
        expect(capturedValidator!(captureFor(validWalletConnectUri)), isTrue);
        capturedOnDetect!(captureFor(validWalletConnectUri));
        await tester.pumpAndSettle();

        expect(find.byType(MobileQrScannerScreen), findsNothing);
        expect(scanResult, isA<MobileQrWalletConnect>());
        expect(
          (scanResult! as MobileQrWalletConnect).uri,
          validWalletConnectUri,
        );
      },
    );

    testWidgets(
      'default allowedTypes accepts both payment and WalletConnect QRs while '
      'showing inline hint for unsupported payloads',
      (WidgetTester tester) async {
        bool Function(BarcodeCapture)? capturedValidator;
        void Function(BarcodeCapture)? capturedOnDetect;
        MobileQrScanResult? scanResult;

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Builder(
              builder: (BuildContext context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () async {
                    scanResult = await Navigator.of(context)
                        .push<MobileQrScanResult>(
                          MaterialPageRoute<MobileQrScanResult>(
                            builder: (_) => MobileQrScannerScreen(
                              scannerBuilder:
                                  (
                                    BuildContext ctx, {
                                    required bool Function(BarcodeCapture)
                                    validator,
                                    required void Function(BarcodeCapture)
                                    onDetect,
                                    required Widget Function(
                                      BuildContext,
                                      MobileScannerException,
                                    )
                                    errorBuilder,
                                    required ScannerLabels labels,
                                  }) {
                                    capturedValidator = validator;
                                    capturedOnDetect = onDetect;
                                    return const SizedBox.expand();
                                  },
                            ),
                          ),
                        );
                  },
                  child: const Text('Scan Any'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Scan Any'));
        await tester.pumpAndSettle();

        // Arbitrary unsupported QR shows inline hint and does not pop.
        expect(capturedValidator!(captureFor('https://example.com')), isFalse);
        await tester.pump();
        expect(
          find.byKey(const Key('mobile_qr_unsupported_hint')),
          findsOneWidget,
        );

        // Both types validate cleanly.
        expect(capturedValidator!(captureFor(validZenonAddress)), isTrue);
        expect(capturedValidator!(captureFor(validWalletConnectUri)), isTrue);

        capturedOnDetect!(captureFor(validWalletConnectUri));
        await tester.pumpAndSettle();
        expect(scanResult, isA<MobileQrWalletConnect>());
      },
    );
  });
}
