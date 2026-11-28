import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';

/// Metadata describing the latest upstream GitHub release for a repository.
@immutable
class ReleaseInfo {
  /// Creates a [ReleaseInfo].
  const ReleaseInfo({
    required this.repo,
    required this.tagName,
    required this.version,
    required this.htmlUrl,
    required this.isNewer,
    this.releaseNotes,
    this.publishedAt,
  });

  /// Repository slug (`owner/repo`).
  final String repo;

  /// Raw GitHub release tag (e.g. `v0.3.0`).
  final String tagName;

  /// Cleaned semantic version string (e.g. `0.3.0` or `0.3.0-rc1`).
  final String version;

  /// Direct browser URL for the release page.
  final String htmlUrl;

  /// Optional Markdown release body / changelog.
  final String? releaseNotes;

  /// Publication timestamp when provided by GitHub.
  final DateTime? publishedAt;

  /// True when [version] is strictly newer than the locally running version.
  final bool isNewer;

  /// Returns a copy with updated [isNewer].
  ReleaseInfo copyWith({bool? isNewer}) {
    return ReleaseInfo(
      repo: repo,
      tagName: tagName,
      version: version,
      htmlUrl: htmlUrl,
      isNewer: isNewer ?? this.isNewer,
      releaseNotes: releaseNotes,
      publishedAt: publishedAt,
    );
  }
}

/// Injectable release fetcher callback for unit tests.
typedef ReleaseFetcher = Future<ReleaseInfo?> Function(String repo);

/// Periodically checks GitHub releases for Syrius and `go-zenon` embedded node
/// updates with a 6-hour cache TTL and graceful offline fallback.
class ReleaseUpdateService extends ChangeNotifier {
  /// Creates a [ReleaseUpdateService].
  ReleaseUpdateService({
    ReleaseFetcher? fetcher,
    this._currentSyriusVersion = kWalletVersion,
    this._currentEmbeddedNodeVersion,
    this._cacheTtl = const Duration(hours: 6),
    DateTime Function()? now,
  }) : _fetcher = fetcher ?? _defaultGitHubFetcher,
       _now = now ?? DateTime.now;

  /// Upstream GitHub repository for the Syrius desktop wallet.
  static const String kSyriusRepo = 'zenon-network/syrius';

  /// Upstream GitHub repository for the `go-zenon` embedded node.
  static const String kGoZenonRepo = 'zenon-network/go-zenon';

  static const Duration _kDefaultRequestTimeout = Duration(seconds: 10);

  final ReleaseFetcher _fetcher;
  final String _currentSyriusVersion;
  String? _currentEmbeddedNodeVersion;
  final Duration _cacheTtl;
  final DateTime Function() _now;

  Timer? _periodicTimer;
  ReleaseInfo? _syriusRelease;
  ReleaseInfo? _embeddedNodeRelease;
  DateTime? _lastCheckedAt;
  bool _isChecking = false;
  bool _disposed = false;

  /// Running Syrius version string.
  String get currentSyriusVersion => _currentSyriusVersion;

  /// Running embedded node version string, when known.
  String? get currentEmbeddedNodeVersion => _currentEmbeddedNodeVersion;

  /// Latest fetched Syrius release metadata, if available.
  ReleaseInfo? get syriusRelease => _syriusRelease;

  /// Latest fetched `go-zenon` embedded node release metadata, if available.
  ReleaseInfo? get embeddedNodeRelease => _embeddedNodeRelease;

  /// Timestamp of the last completed update check.
  DateTime? get lastCheckedAt => _lastCheckedAt;

  /// Whether a release check request is currently in progress.
  bool get isChecking => _isChecking;

  /// Whether a newer Syrius release is available.
  bool get hasSyriusUpdate => _syriusRelease?.isNewer ?? false;

  /// Whether a newer embedded node (`go-zenon`) release is available.
  bool get hasEmbeddedNodeUpdate => _embeddedNodeRelease?.isNewer ?? false;

  /// Updates the locally detected embedded node version (e.g. from
  /// `processInfo` or manifest) and recomputes [hasEmbeddedNodeUpdate].
  void setCurrentEmbeddedNodeVersion(String? version) {
    if (_currentEmbeddedNodeVersion == version) {
      return;
    }
    _currentEmbeddedNodeVersion = version;
    if (_embeddedNodeRelease != null) {
      _embeddedNodeRelease = _embeddedNodeRelease!.copyWith(
        isNewer: isRemoteVersionNewer(
          remoteVersion: _embeddedNodeRelease!.version,
          localVersion: _currentEmbeddedNodeVersion,
        ),
      );
      notifyListeners();
    }
  }

  /// Starts the automatic 6-hour background release check timer.
  void startPeriodicChecks() {
    if (_disposed || _periodicTimer != null) {
      return;
    }
    unawaited(checkNow());
    _periodicTimer = Timer.periodic(_cacheTtl, (_) {
      unawaited(checkNow(force: true));
    });
  }

  /// Stops the background release check timer.
  void stopPeriodicChecks() {
    _periodicTimer?.cancel();
    _periodicTimer = null;
  }

  /// Checks both Syrius and `go-zenon` latest releases if the cache TTL has
  /// elapsed or [force] is true. Never throws on offline/network failures.
  Future<void> checkNow({bool force = false}) async {
    if (_disposed || _isChecking) {
      return;
    }
    if (!force && _lastCheckedAt != null) {
      if (_now().difference(_lastCheckedAt!) < _cacheTtl) {
        return;
      }
    }
    _isChecking = true;
    notifyListeners();

    try {
      final (ReleaseInfo? syrius, ReleaseInfo? node) = await (
        _safeFetch(kSyriusRepo),
        _safeFetch(kGoZenonRepo),
      ).wait;

      if (_disposed) {
        return;
      }
      if (syrius != null) {
        _syriusRelease = syrius.copyWith(
          isNewer: isRemoteVersionNewer(
            remoteVersion: syrius.version,
            localVersion: _currentSyriusVersion,
          ),
        );
      }
      if (node != null) {
        _embeddedNodeRelease = node.copyWith(
          isNewer: isRemoteVersionNewer(
            remoteVersion: node.version,
            localVersion: _currentEmbeddedNodeVersion,
          ),
        );
      }
      if (syrius != null || node != null) {
        _lastCheckedAt = _now();
      }
    } finally {
      _isChecking = false;
      if (!_disposed) {
        notifyListeners();
      }
    }
  }

  Future<ReleaseInfo?> _safeFetch(String repo) async {
    try {
      return await _fetcher(repo);
    } on Object catch (error, stackTrace) {
      Logger('ReleaseUpdateService').log(
        Level.FINE,
        'Release check failed for $repo',
        error,
        stackTrace,
      );
      return null;
    }
  }

  /// Compares [remoteVersion] against [localVersion] using SemVer 2.0.0 rules,
  /// including pre-release ordering (`0.3.0-rc1 < 0.3.0-rc2 < 0.3.0`).
  static bool isRemoteVersionNewer({
    required String remoteVersion,
    required String? localVersion,
  }) {
    if (localVersion == null || localVersion.trim().isEmpty) {
      return false;
    }
    final _ParsedSemVer? remote = _ParsedSemVer.tryParse(remoteVersion);
    final _ParsedSemVer? local = _ParsedSemVer.tryParse(localVersion);
    if (remote == null || local == null) {
      return false;
    }
    return remote.compareTo(local) > 0;
  }

  /// Strips leading `v`/`V` and `+build` metadata while preserving any
  /// `-prerelease` identifier (e.g. `v0.3.0-rc1` -> `0.3.0-rc1`,
  /// `v0.0.10-alphanet` -> `0.0.10-alphanet`, `v1.2` -> `1.2.0`).
  static String normalizeVersionString(String raw) {
    final _ParsedSemVer? parsed = _ParsedSemVer.tryParse(raw);
    return parsed?.normalized ?? '';
  }

  @override
  void dispose() {
    _disposed = true;
    stopPeriodicChecks();
    super.dispose();
  }

  static Future<ReleaseInfo?> _defaultGitHubFetcher(String repo) {
    final Uri uri = Uri.parse(
      'https://api.github.com/repos/$repo/releases/latest',
    );
    return fetchFromUri(uri, repo: repo);
  }

  /// Fetches and parses a GitHub latest-release JSON response from [uri] with
  /// bounded connect, header, and body-read timeouts.
  @visibleForTesting
  static Future<ReleaseInfo?> fetchFromUri(
    Uri uri, {
    required String repo,
    Duration timeout = _kDefaultRequestTimeout,
  }) async {
    final HttpClient client = HttpClient()..connectionTimeout = timeout;
    try {
      final HttpClientRequest request = await client
          .getUrl(uri)
          .timeout(timeout);
      request.headers
        ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
        ..set(HttpHeaders.userAgentHeader, 'syrius-wallet/$kWalletVersion');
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
      final String tagName = (decoded['tag_name'] as String? ?? '').trim();
      final String version = normalizeVersionString(tagName);
      if (version.isEmpty) {
        return null;
      }
      final String htmlUrl =
          (decoded['html_url'] as String? ??
                  'https://github.com/$repo/releases/latest')
              .trim();
      final String? notes = decoded['body'] as String?;
      final String? publishedRaw = decoded['published_at'] as String?;
      final DateTime? publishedAt = publishedRaw != null
          ? DateTime.tryParse(publishedRaw)
          : null;
      return ReleaseInfo(
        repo: repo,
        tagName: tagName,
        version: version,
        htmlUrl: htmlUrl,
        releaseNotes: notes,
        publishedAt: publishedAt,
        isNewer: false,
      );
    } finally {
      client.close(force: true);
    }
  }
}

class _ParsedSemVer implements Comparable<_ParsedSemVer> {
  const _ParsedSemVer({
    required this.major,
    required this.minor,
    required this.patch,
    required this.preReleaseRaw,
    required this.preReleaseTokens,
  });

  final int major;
  final int minor;
  final int patch;
  final String? preReleaseRaw;
  final List<Object> preReleaseTokens;

  String get normalized => preReleaseRaw != null && preReleaseRaw!.isNotEmpty
      ? '$major.$minor.$patch-$preReleaseRaw'
      : '$major.$minor.$patch';

  static _ParsedSemVer? tryParse(String raw) {
    String s = raw.trim();
    if (s.startsWith('v') || s.startsWith('V')) {
      s = s.substring(1);
    }
    // Strip build metadata (+...) per SemVer 2.0.0.
    final int plusIndex = s.indexOf('+');
    if (plusIndex >= 0) {
      s = s.substring(0, plusIndex);
    }
    final Match? match = RegExp(
      r'^(\d+)\.(\d+)(?:\.(\d+))?(?:-([0-9A-Za-z.-]+))?$',
    ).firstMatch(s);
    if (match == null) {
      return null;
    }
    final int? major = int.tryParse(match.group(1)!);
    final int? minor = int.tryParse(match.group(2)!);
    final int? patch = match.group(3) != null
        ? int.tryParse(match.group(3)!)
        : 0;
    if (major == null || minor == null || patch == null) {
      return null;
    }
    final String? preRaw = match.group(4);
    final List<Object> tokens = <Object>[];
    if (preRaw != null && preRaw.isNotEmpty) {
      for (final String part in preRaw.split('.')) {
        // Split letter/digit boundaries (e.g. `rc10` -> `rc`, 10) so
        // `0.3.0-rc2 < 0.3.0-rc10` compares numerically.
        for (final Match tok in RegExp(r'\d+|[A-Za-z-]+').allMatches(part)) {
          final String piece = tok.group(0)!;
          final int? numVal = int.tryParse(piece);
          tokens.add(numVal ?? piece.toLowerCase());
        }
      }
    }
    return _ParsedSemVer(
      major: major,
      minor: minor,
      patch: patch,
      preReleaseRaw: preRaw,
      preReleaseTokens: tokens,
    );
  }

  @override
  int compareTo(_ParsedSemVer other) {
    if (major != other.major) {
      return major.compareTo(other.major);
    }
    if (minor != other.minor) {
      return minor.compareTo(other.minor);
    }
    if (patch != other.patch) {
      return patch.compareTo(other.patch);
    }
    final bool thisPre = preReleaseTokens.isNotEmpty;
    final bool otherPre = other.preReleaseTokens.isNotEmpty;
    if (!thisPre && !otherPre) {
      return 0;
    }
    if (!thisPre && otherPre) {
      // Stable release has higher precedence than a pre-release.
      return 1;
    }
    if (thisPre && !otherPre) {
      return -1;
    }
    final int minLen =
        preReleaseTokens.length < other.preReleaseTokens.length
        ? preReleaseTokens.length
        : other.preReleaseTokens.length;
    for (int i = 0; i < minLen; i++) {
      final Object a = preReleaseTokens[i];
      final Object b = other.preReleaseTokens[i];
      if (a is int && b is int) {
        if (a != b) {
          return a.compareTo(b);
        }
      } else if (a is int && b is String) {
        return -1;
      } else if (a is String && b is int) {
        return 1;
      } else {
        final int cmp = a.toString().compareTo(b.toString());
        if (cmp != 0) {
          return cmp;
        }
      }
    }
    return preReleaseTokens.length.compareTo(other.preReleaseTokens.length);
  }
}
