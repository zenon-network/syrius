import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:logging/logging.dart';
import 'package:zenon_syrius_wallet_flutter/utils/extensions.dart';
import 'package:zenon_syrius_wallet_flutter/utils/zts_utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Immutable snapshot of ZNN and QSR USD spot prices.
@immutable
class FiatPriceSnapshot {
  /// Creates a [FiatPriceSnapshot].
  const FiatPriceSnapshot({required this.updatedAt, this.znnUsd, this.qsrUsd});

  /// Latest ZNN spot price in USD, or `null` if unavailable.
  final double? znnUsd;

  /// Latest QSR spot price in USD, or `null` if unavailable.
  final double? qsrUsd;

  /// Timestamp when this snapshot was captured.
  final DateTime updatedAt;

  /// Whether at least one price is available.
  bool get hasAnyPrice => znnUsd != null || qsrUsd != null;
}

/// Injectable fetcher callback returning the latest [FiatPriceSnapshot].
typedef FiatPriceFetcher = Future<FiatPriceSnapshot?> Function();

/// Polls CoinGecko once a minute while fiat values are visible on screen,
/// retaining the last known answer gracefully when offline or rate-limited.
class FiatPriceService extends ChangeNotifier {
  /// Creates a [FiatPriceService].
  FiatPriceService({
    FiatPriceFetcher? fetcher,
    this._pollInterval = const Duration(seconds: 60),
    DateTime Function()? now,
  }) : _fetcher = fetcher ?? _defaultCoinGeckoFetcher,
       _now = now ?? DateTime.now;

  /// Exact CoinGecko ID for Zenon Network (ZNN).
  ///
  /// Ambiguous IDs (`zenon`, `quasar`, `quasar-2`) are intentionally NOT
  /// queried because `quasar-2` maps to Cosmos Quasar rather than Zenon QSR;
  /// returning `null` for QSR is preferable to displaying an unrelated coin's
  /// price.
  static const String kCoinGeckoZnnId = 'zenon-2';

  static const String _kCoinGeckoEndpoint =
      'https://api.coingecko.com/api/v3/simple/price'
      '?ids=$kCoinGeckoZnnId&vs_currencies=usd';
  static const Duration _kDefaultRequestTimeout = Duration(seconds: 10);
  static final NumberFormat _usdStandardFormat = NumberFormat('#,##0.00');
  static final NumberFormat _usdSubDollarFormat = NumberFormat('#,##0.0000');

  final FiatPriceFetcher _fetcher;
  final Duration _pollInterval;
  final DateTime Function() _now;

  Timer? _pollTimer;
  int _activeConsumers = 0;
  bool _isFetching = false;
  bool _disposed = false;
  FiatPriceSnapshot? _snapshot;

  /// Latest cached ZNN USD spot price, if available.
  double? get znnUsd => _snapshot?.znnUsd;

  /// Latest cached QSR USD spot price, if available.
  double? get qsrUsd => _snapshot?.qsrUsd;

  /// Timestamp of the last successful price update, if any.
  DateTime? get lastUpdated => _snapshot?.updatedAt;

  /// Whether a price refresh is currently in flight.
  bool get isFetching => _isFetching;

  /// Whether at least one cached coin price is available.
  bool get hasPrices => _snapshot?.hasAnyPrice ?? false;

  /// Whether background price polling is currently active.
  bool get isPolling => _pollTimer != null;

  /// Number of mounted UI consumers requesting active price polling.
  @visibleForTesting
  int get activeConsumerCount => _activeConsumers;

  /// Increments the on-screen consumer count and starts 60 s polling when the
  /// first consumer attaches.
  void acquirePolling() {
    if (_disposed) {
      return;
    }
    _activeConsumers += 1;
    if (_activeConsumers == 1) {
      _startPolling();
    }
  }

  /// Decrements the on-screen consumer count and stops polling when no
  /// fiat-bearing screen remains active.
  void releasePolling() {
    if (_activeConsumers <= 0) {
      return;
    }
    _activeConsumers -= 1;
    if (_activeConsumers == 0) {
      _stopPolling();
    }
  }

  void _startPolling() {
    _pollTimer?.cancel();
    unawaited(refresh());
    _pollTimer = Timer.periodic(_pollInterval, (_) {
      unawaited(refresh(force: true));
    });
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  /// Refreshes prices if stale (older than [_pollInterval]) or when [force] is
  /// true. Keeps the previous snapshot intact if fetching fails.
  Future<void> refresh({bool force = false}) async {
    if (_disposed || _isFetching) {
      return;
    }
    if (!force && _snapshot != null) {
      final Duration age = _now().difference(_snapshot!.updatedAt);
      if (age < _pollInterval) {
        return;
      }
    }
    _isFetching = true;
    try {
      final FiatPriceSnapshot? next = await _fetcher();
      if (_disposed || next == null || !next.hasAnyPrice) {
        return;
      }
      _snapshot = FiatPriceSnapshot(
        znnUsd: next.znnUsd ?? _snapshot?.znnUsd,
        qsrUsd: next.qsrUsd ?? _snapshot?.qsrUsd,
        updatedAt: next.updatedAt,
      );
      notifyListeners();
    } on Object catch (error, stackTrace) {
      Logger('FiatPriceService').log(
        Level.FINE,
        'Price refresh failed; retaining cached snapshot',
        error,
        stackTrace,
      );
    } finally {
      _isFetching = false;
    }
  }

  /// Computes the USD value for [rawAmount] of [tokenStandard], or `null` if
  /// the token is not ZNN/QSR or no spot price is cached yet.
  double? usdValueForToken({
    required TokenStandard tokenStandard,
    required BigInt rawAmount,
    required int decimals,
  }) {
    final double? unitPrice = unitPriceForToken(tokenStandard);
    if (unitPrice == null) {
      return null;
    }
    final double? coinAmount = double.tryParse(rawAmount.addDecimals(decimals));
    if (coinAmount == null) {
      return null;
    }
    return coinAmount * unitPrice;
  }

  /// Computes the USD value for a decimal [coinAmount] of [tokenStandard], or
  /// `null` if not ZNN/QSR or no price is cached.
  double? usdValueForDecimal({
    required TokenStandard tokenStandard,
    required double coinAmount,
  }) {
    final double? unitPrice = unitPriceForToken(tokenStandard);
    if (unitPrice == null) {
      return null;
    }
    return coinAmount * unitPrice;
  }

  /// Returns the cached USD unit price for ZNN or QSR, or `null` for other
  /// ZTS tokens.
  double? unitPriceForToken(TokenStandard tokenStandard) {
    if (tokenStandard == kZnnCoin.tokenStandard) {
      return znnUsd;
    }
    if (tokenStandard == kQsrCoin.tokenStandard) {
      return qsrUsd;
    }
    return null;
  }

  /// Computes the combined USD total for [znnRaw] and [qsrRaw], returning
  /// `null` if either held coin lacks a verified spot price (e.g. nonzero QSR
  /// when `qsrUsd == null`) so QSR-heavy wallets never show a misleadingly low
  /// ZNN-only total.
  double? totalDualCoinUsd({required BigInt znnRaw, required BigInt qsrRaw}) {
    if (znnRaw > BigInt.zero && znnUsd == null) {
      return null;
    }
    if (qsrRaw > BigInt.zero && qsrUsd == null) {
      return null;
    }
    final double? znnVal = usdValueForToken(
      tokenStandard: kZnnCoin.tokenStandard,
      rawAmount: znnRaw,
      decimals: kZnnCoin.decimals,
    );
    final double? qsrVal = usdValueForToken(
      tokenStandard: kQsrCoin.tokenStandard,
      rawAmount: qsrRaw,
      decimals: kQsrCoin.decimals,
    );
    if (znnVal == null && qsrVal == null) {
      return null;
    }
    return (znnVal ?? 0) + (qsrVal ?? 0);
  }

  /// Formats a USD value matching Syrius redesign conventions:
  /// - masked (`≈ ••••` or `••••`) when [hidden] is true,
  /// - 4 decimal places when `0 < |usd| < 1` (`$0.0412`),
  /// - 2 decimal places with thousands grouping otherwise (`$1,146.07`).
  static String formatUsd(
    double usd, {
    bool approximate = false,
    bool hidden = false,
  }) {
    if (hidden) {
      return approximate ? '≈ ••••' : '••••';
    }
    final double absUsd = usd.abs();
    final String sign = usd < 0 ? '−' : '';
    final String formatted = absUsd > 0 && absUsd < 1
        ? _usdSubDollarFormat.format(absUsd)
        : _usdStandardFormat.format(absUsd);
    final String prefix = approximate ? '≈ ' : '';
    return '$prefix$sign\$$formatted';
  }

  /// Formats the USD estimate for [rawAmount] of [tokenStandard], or returns
  /// `null` when unavailable (or returns a masked placeholder when [hidden] is
  /// true and the token is ZNN/QSR).
  String? formatTokenUsd({
    required TokenStandard tokenStandard,
    required BigInt rawAmount,
    required int decimals,
    bool approximate = false,
    bool hidden = false,
  }) {
    final bool isPricedCoin =
        tokenStandard == kZnnCoin.tokenStandard ||
        tokenStandard == kQsrCoin.tokenStandard;
    if (!isPricedCoin) {
      return null;
    }
    if (hidden) {
      return formatUsd(0, approximate: approximate, hidden: true);
    }
    final double? value = usdValueForToken(
      tokenStandard: tokenStandard,
      rawAmount: rawAmount,
      decimals: decimals,
    );
    if (value == null) {
      return null;
    }
    return formatUsd(value, approximate: approximate);
  }

  /// Seeds prices directly (useful for tests or offline previews).
  @visibleForTesting
  void setPricesForTesting({double? znnUsd, double? qsrUsd}) {
    _snapshot = FiatPriceSnapshot(
      znnUsd: znnUsd,
      qsrUsd: qsrUsd,
      updatedAt: _now(),
    );
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _stopPolling();
    super.dispose();
  }

  static Future<FiatPriceSnapshot?> _defaultCoinGeckoFetcher() =>
      fetchFromUri(Uri.parse(_kCoinGeckoEndpoint));

  /// Fetches and parses a CoinGecko simple-price JSON response from [uri] with
  /// bounded connect, header, and body-read timeouts.
  @visibleForTesting
  static Future<FiatPriceSnapshot?> fetchFromUri(
    Uri uri, {
    Duration timeout = _kDefaultRequestTimeout,
  }) async {
    final HttpClient client = HttpClient()..connectionTimeout = timeout;
    try {
      final HttpClientRequest request = await client
          .getUrl(uri)
          .timeout(timeout);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final HttpClientResponse response = await request.close().timeout(
        timeout,
      );
      if (response.statusCode != HttpStatus.ok) {
        return null;
      }
      final String body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(timeout);
      final dynamic decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) {
        return null;
      }
      final double? znn = _extractUsd(decoded, kCoinGeckoZnnId);
      if (znn == null) {
        return null;
      }
      return FiatPriceSnapshot(znnUsd: znn, updatedAt: DateTime.now());
    } finally {
      client.close(force: true);
    }
  }

  static double? _extractUsd(Map<String, dynamic> map, String coinId) {
    final dynamic entry = map[coinId];
    if (entry is Map && entry['usd'] is num) {
      final double val = (entry['usd'] as num).toDouble();
      if (val.isFinite && val >= 0) {
        return val;
      }
    }
    return null;
  }
}
