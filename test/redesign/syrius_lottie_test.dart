import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';

class _ExpectedLottieMetadata {
  const _ExpectedLottieMetadata({
    required this.width,
    required this.height,
    required this.frameRate,
    required this.durationMs,
    this.expectedImageCount = 0,
    this.expectedImageDimension,
    this.verifyTransparentCorner = false,
  });

  final int width;
  final int height;
  final double frameRate;
  final int durationMs;
  final int expectedImageCount;
  final int? expectedImageDimension;
  final bool verifyTransparentCorner;
}

const Map<String, _ExpectedLottieMetadata> _kCompressedDotLottieAssets =
    <String, _ExpectedLottieMetadata>{
      'assets/lottie/ic_anim_splash.lottie': _ExpectedLottieMetadata(
        width: 2560,
        height: 1440,
        frameRate: 30,
        durationMs: 1866,
        expectedImageCount: 51,
      ),
      'assets/lottie/ic_anim_welcome.lottie': _ExpectedLottieMetadata(
        width: 1920,
        height: 1080,
        frameRate: 60,
        durationMs: 30000,
      ),
      'assets/lottie/ic_anim_map.lottie': _ExpectedLottieMetadata(
        width: 1920,
        height: 1080,
        frameRate: 29.9700012207031,
        durationMs: 6373,
      ),
      'assets/lottie/ic_anim_eye.lottie': _ExpectedLottieMetadata(
        width: 800,
        height: 800,
        frameRate: 60,
        durationMs: 3867,
      ),
      'assets/lottie/ic_anim_pillar.lottie': _ExpectedLottieMetadata(
        width: 800,
        height: 800,
        frameRate: 30,
        durationMs: 2766,
        expectedImageCount: 78,
        expectedImageDimension: 680,
        verifyTransparentCorner: true,
      ),
      'assets/lottie/ic_anim_sentinel.lottie': _ExpectedLottieMetadata(
        width: 800,
        height: 800,
        frameRate: 30,
        durationMs: 2300,
        expectedImageCount: 67,
        expectedImageDimension: 680,
        verifyTransparentCorner: true,
      ),
      'assets/lottie/ic_anim_zts.lottie': _ExpectedLottieMetadata(
        width: 800,
        height: 800,
        frameRate: 30,
        durationMs: 1533,
        expectedImageCount: 42,
        expectedImageDimension: 680,
        verifyTransparentCorner: true,
      ),
    };

const List<String> _kJsonLottieAssets = <String>[
  'assets/lottie/ic_anim_no_data.json',
  'assets/lottie/ic_anim_plasma_generation.json',
];

void _evictCaches(String assetPath) {
  Lottie.cache.clear();
  PaintingBinding.instance.imageCache.clear();
  PaintingBinding.instance.imageCache.clearLiveImages();
  rootBundle.evict(assetPath);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('syriusDotLottieDecoder', () {
    test('returns null for empty, 1-byte, and plain JSON payloads', () async {
      expect(await syriusDotLottieDecoder(const <int>[]), isNull);
      expect(await syriusDotLottieDecoder(const <int>[0x50]), isNull);
      expect(
        await syriusDotLottieDecoder(utf8.encode('{"v":"5.0.0"}')),
        isNull,
      );
    });

    for (final MapEntry<String, _ExpectedLottieMetadata> entry
        in _kCompressedDotLottieAssets.entries) {
      final String assetPath = entry.key;
      final _ExpectedLottieMetadata expected = entry.value;

      test('decodes $assetPath with exact bounds, frame rate, duration, and '
          '100% embedded images', () async {
        _evictCaches(assetPath);
        final LottieComposition composition = await AssetLottie(
          assetPath,
          decoder: syriusDotLottieDecoder,
        ).load();

        expect(composition.bounds.width, expected.width);
        expect(composition.bounds.height, expected.height);
        expect(composition.frameRate, closeTo(expected.frameRate, 1e-4));
        expect(composition.duration.inMilliseconds, expected.durationMs);
        expect(composition.images.length, expected.expectedImageCount);

        for (final LottieImageAsset image in composition.images.values) {
          expect(
            image.loadedImage,
            isNotNull,
            reason: 'Embedded image ${image.id} in $assetPath failed to decode',
          );
          if (expected.expectedImageDimension != null) {
            expect(image.loadedImage!.width, expected.expectedImageDimension);
            expect(image.loadedImage!.height, expected.expectedImageDimension);
          } else {
            expect(image.loadedImage!.width, greaterThan(0));
            expect(image.loadedImage!.height, greaterThan(0));
          }
        }

        if (expected.verifyTransparentCorner) {
          // Verify RGBA alpha transparency is preserved in decoded frames.
          final List<LottieImageAsset> images = composition.images.values
              .toList();
          final ui.Image sample = images[images.length ~/ 2].loadedImage!;
          final ByteData? rgba = await sample.toByteData();
          expect(rgba, isNotNull);
          final Uint8List pixels = rgba!.buffer.asUint8List();
          // Top-left corner (0, 0) lies in transparent padding.
          expect(pixels[3], 0);
          bool hasOpaquePixel = false;
          for (int i = 3; i < pixels.length; i += 4) {
            if (pixels[i] == 255) {
              hasOpaquePixel = true;
              break;
            }
          }
          expect(hasOpaquePixel, isTrue);
        }

        if (assetPath == 'assets/lottie/ic_anim_splash.lottie') {
          // Resting Lock/Splash wordmark frame (image_50) stays native 1.0x.
          final LottieImageAsset? restingFrame = composition.images['image_50'];
          expect(restingFrame?.loadedImage, isNotNull);
          expect(restingFrame!.loadedImage!.width, 1040);
          expect(restingFrame.loadedImage!.height, 112);
        }

        _evictCaches(assetPath);
      });

      test('loads $assetPath cleanly with backgroundLoading: true', () async {
        _evictCaches(assetPath);
        final LottieComposition composition = await syriusAssetLottie(
          assetPath,
        ).load();

        expect(composition.bounds.width, expected.width);
        expect(composition.bounds.height, expected.height);
        expect(composition.duration.inMilliseconds, expected.durationMs);
        expect(composition.images.length, expected.expectedImageCount);
        for (final LottieImageAsset image in composition.images.values) {
          expect(
            image.loadedImage,
            isNotNull,
            reason: 'Background-loaded image ${image.id} in $assetPath is null',
          );
          if (expected.expectedImageDimension != null) {
            expect(image.loadedImage!.width, expected.expectedImageDimension);
            expect(image.loadedImage!.height, expected.expectedImageDimension);
          } else {
            expect(image.loadedImage!.width, greaterThan(0));
            expect(image.loadedImage!.height, greaterThan(0));
          }
        }
        _evictCaches(assetPath);
      });
    }

    for (final String assetPath in _kJsonLottieAssets) {
      test('falls back cleanly for plain JSON $assetPath', () async {
        _evictCaches(assetPath);
        final LottieComposition composition = await syriusAssetLottie(
          assetPath,
        ).load();
        expect(composition.duration, greaterThan(Duration.zero));
        _evictCaches(assetPath);
      });
    }
  });

  group('syriusLottieAsset and SyriusHoverLottie widget wiring', () {
    testWidgets(
      'syriusLottieAsset attaches syriusDotLottieDecoder and backgroundLoading',
      (WidgetTester tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: syriusLottieAsset(
                'assets/lottie/ic_anim_eye.lottie',
                width: 48,
                height: 48,
                animate: false,
              ),
            ),
          ),
        );

        final LottieBuilder widget = tester.widget<LottieBuilder>(
          find.byType(LottieBuilder),
        );
        final AssetLottie provider = widget.lottie as AssetLottie;
        expect(provider.assetName, 'assets/lottie/ic_anim_eye.lottie');
        expect(provider.decoder, same(syriusDotLottieDecoder));
        expect(provider.backgroundLoading, isTrue);
      },
    );

    testWidgets(
      'SyriusHoverLottie uses syriusDotLottieDecoder for .lottie assets',
      (WidgetTester tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            home: const Scaffold(
              body: SyriusHoverLottie(
                assetPath: 'assets/lottie/ic_anim_pillar.lottie',
                width: 48,
                height: 48,
              ),
            ),
          ),
        );

        final LottieBuilder widget = tester.widget<LottieBuilder>(
          find.byType(LottieBuilder),
        );
        final AssetLottie provider = widget.lottie as AssetLottie;
        expect(provider.assetName, 'assets/lottie/ic_anim_pillar.lottie');
        expect(provider.decoder, same(syriusDotLottieDecoder));
        expect(provider.backgroundLoading, isTrue);

        // Drain background load without pending animation timers.
        await tester.runAsync(() async {
          final ByteData data = await rootBundle.load(
            'assets/lottie/ic_anim_pillar.lottie',
          );
          final LottieComposition? comp = await syriusDotLottieDecoder(
            data.buffer.asUint8List(),
          );
          expect(comp, isNotNull);
          expect(comp!.duration, greaterThan(Duration.zero));
        });
      },
    );
  });
}
