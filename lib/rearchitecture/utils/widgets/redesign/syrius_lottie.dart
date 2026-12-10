import 'package:flutter/widgets.dart';
import 'package:lottie/lottie.dart';

/// Top-level dotLottie (`.lottie` ZIP archive) decoder for Syrius.
///
/// Safe to pass into [AssetLottie] and [Lottie.asset] with
/// `backgroundLoading: true` because it is a top-level function (sendable
/// across `compute` isolates). Delegates ZIP payloads (`PK` magic bytes) to
/// [LottieComposition.decodeZip], which resolves `animations/*.json` first and
/// falls back to any non-`manifest.json` `.json` entry. Returns `null` for
/// non-ZIP payloads so plain `.json` Lottie files fall through to
/// [LottieComposition.parseJsonBytes].
Future<LottieComposition?> syriusDotLottieDecoder(List<int> bytes) {
  if (bytes.length < 2 || bytes[0] != 0x50 || bytes[1] != 0x4B) {
    return Future<LottieComposition?>.value();
  }
  return LottieComposition.decodeZip(bytes);
}

/// Creates an [AssetLottie] configured with [syriusDotLottieDecoder] and
/// background isolate decoding enabled by default.
AssetLottie syriusAssetLottie(
  String assetPath, {
  AssetBundle? bundle,
  String? package,
  LottieImageProviderFactory? imageProviderFactory,
  bool backgroundLoading = true,
}) {
  return AssetLottie(
    assetPath,
    bundle: bundle,
    package: package,
    imageProviderFactory: imageProviderFactory,
    decoder: syriusDotLottieDecoder,
    backgroundLoading: backgroundLoading,
  );
}

/// Thin [Lottie.asset] wrapper enforcing [syriusDotLottieDecoder] and
/// `backgroundLoading: true` by default for Syrius `.lottie` and `.json`
/// animations.
LottieBuilder syriusLottieAsset(
  String assetPath, {
  Key? key,
  Animation<double>? controller,
  bool? animate,
  FrameRate? frameRate,
  bool? repeat,
  bool? reverse,
  LottieDelegates? delegates,
  LottieOptions? options,
  void Function(LottieComposition)? onLoaded,
  LottieImageProviderFactory? imageProviderFactory,
  AssetBundle? bundle,
  Widget Function(BuildContext, Widget, LottieComposition?)? frameBuilder,
  ImageErrorWidgetBuilder? errorBuilder,
  double? width,
  double? height,
  BoxFit? fit,
  AlignmentGeometry? alignment,
  String? package,
  bool? addRepaintBoundary,
  FilterQuality? filterQuality,
  void Function(String)? onWarning,
  RenderCache? renderCache,
  bool backgroundLoading = true,
}) {
  return Lottie.asset(
    assetPath,
    key: key,
    controller: controller,
    animate: animate,
    frameRate: frameRate,
    repeat: repeat,
    reverse: reverse,
    delegates: delegates,
    options: options,
    onLoaded: onLoaded,
    imageProviderFactory: imageProviderFactory,
    bundle: bundle,
    frameBuilder: frameBuilder,
    errorBuilder: errorBuilder,
    width: width,
    height: height,
    fit: fit,
    alignment: alignment,
    package: package,
    addRepaintBoundary: addRepaintBoundary,
    filterQuality: filterQuality,
    onWarning: onWarning,
    decoder: syriusDotLottieDecoder,
    renderCache: renderCache,
    backgroundLoading: backgroundLoading,
  );
}
