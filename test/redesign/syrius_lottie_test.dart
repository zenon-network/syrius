import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/app_theme.dart';

const List<String> _kCompressedDotLottieAssets = <String>[
  'assets/lottie/ic_anim_welcome.lottie',
  'assets/lottie/ic_anim_map.lottie',
  'assets/lottie/ic_anim_eye.lottie',
  'assets/lottie/ic_anim_pillar.lottie',
  'assets/lottie/ic_anim_sentinel.lottie',
  'assets/lottie/ic_anim_zts.lottie',
];

const Map<String, int> _kExpectedRasterImageCounts = <String, int>{
  'assets/lottie/ic_anim_pillar.lottie': 78,
  'assets/lottie/ic_anim_sentinel.lottie': 67,
  'assets/lottie/ic_anim_zts.lottie': 42,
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

    for (final String assetPath in _kCompressedDotLottieAssets) {
      test(
        'decodes $assetPath with valid duration and 100% embedded images',
        () async {
          _evictCaches(assetPath);
          final LottieComposition composition = await AssetLottie(
            assetPath,
            decoder: syriusDotLottieDecoder,
          ).load();

          expect(composition.duration, greaterThan(Duration.zero));
          expect(composition.bounds.width, greaterThan(0));
          expect(composition.bounds.height, greaterThan(0));

          final int? expectedRasterCount =
              _kExpectedRasterImageCounts[assetPath];
          if (expectedRasterCount != null) {
            expect(composition.images.length, expectedRasterCount);
          }

          for (final LottieImageAsset image in composition.images.values) {
            expect(
              image.loadedImage,
              isNotNull,
              reason:
                  'Embedded image ${image.id} in $assetPath failed to decode',
            );
            expect(image.loadedImage!.width, 320);
            expect(image.loadedImage!.height, 320);
          }
          _evictCaches(assetPath);
        },
      );

      test('loads $assetPath cleanly with backgroundLoading: true', () async {
        _evictCaches(assetPath);
        final LottieComposition composition = await syriusAssetLottie(
          assetPath,
        ).load();

        expect(composition.duration, greaterThan(Duration.zero));
        for (final LottieImageAsset image in composition.images.values) {
          expect(
            image.loadedImage,
            isNotNull,
            reason: 'Background-loaded image ${image.id} in $assetPath is null',
          );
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
