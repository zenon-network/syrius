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

/// Result of fetching paginated GitHub release metadata for a repository.
@immutable
class ReleaseFetchResult {
  /// Creates a [ReleaseFetchResult].
  const ReleaseFetchResult({
    required this.candidates,
    required this.incomplete,
    this.hasNextPage = false,
  });

  /// All valid non-draft releases parsed across the fetched pages (including
  /// unstable pre-releases so later channel updates can re-select locally).
  final List<ReleaseInfo> candidates;

  /// True when pagination hit its page limit while `rel="next"` remained and
  /// no eligible release for the requested channel was found (or when an HTTP
  /// or payload error prevented completing the check).
  final bool incomplete;

  /// True when the last fetched page advertised an unvisited `rel="next"` page
  /// that was not fetched (either because an eligible release for the initial
  /// channel was found early or because the page limit was reached).
  final bool hasNextPage;
}

/// Injectable release fetcher callback for unit tests.
typedef ReleaseFetcher = Future<ReleaseInfo?> Function(String repo);

/// Periodically checks GitHub releases for Syrius and `go-zenon` embedded node
/// updates with a 6-hour cache TTL and graceful offline fallback.
class ReleaseUpdateService extends ChangeNotifier {
  /// Creates a [ReleaseUpdateService].
  ///
  /// Pass [isLockedProvider] to defer automatic periodic checks while the
  /// wallet is on the Lock screen; when omitted, checks default to unlocked
  /// (`() => false`).
  ReleaseUpdateService({
    ReleaseFetcher? fetcher,
    this._currentSyriusVersion = kWalletVersion,
    this._currentEmbeddedNodeVersion,
    this._cacheTtl = const Duration(hours: 6),
    DateTime Function()? now,
    bool Function()? isLockedProvider,
    this._deferredCheckDelay = const Duration(seconds: 5),
    @visibleForTesting Uri Function(String repo)? releasesUriBuilder,
    @visibleForTesting int maxPages = _kDefaultMaxPages,
    @visibleForTesting this._requestTimeout = _kDefaultRequestTimeout,
  }) : _customFetcher = fetcher,
       _now = now ?? DateTime.now,
       _isLockedProvider = isLockedProvider ?? _defaultIsLocked,
       _releasesUriBuilder = releasesUriBuilder ?? releasesUriForRepo,
       _maxPages = maxPages < 1 ? 1 : maxPages;

  /// Upstream GitHub repository for the Syrius desktop wallet.
  static const String kSyriusRepo = 'zenon-network/syrius';

  /// Upstream GitHub repository for the `go-zenon` embedded node.
  static const String kGoZenonRepo = 'zenon-network/go-zenon';

  /// GitHub releases endpoint for Syrius (paginated array so `-alphanet` tags
  /// marked as GitHub pre-releases are discovered reliably).
  static final Uri syriusReleasesUri = releasesUriForRepo(kSyriusRepo);

  /// GitHub releases endpoint for `go-zenon`.
  static final Uri goZenonReleasesUri = releasesUriForRepo(kGoZenonRepo);

  /// Builds the `/releases?per_page=20` GitHub API endpoint for [repo].
  static Uri releasesUriForRepo(String repo) =>
      Uri.parse('https://api.github.com/repos/$repo/releases?per_page=20');

  static const Duration _kDefaultRequestTimeout = Duration(seconds: 10);
  static const int _kDefaultMaxPages = 5;

  final ReleaseFetcher? _customFetcher;
  final String _currentSyriusVersion;
  String? _currentEmbeddedNodeVersion;
  final Duration _cacheTtl;
  final DateTime Function() _now;
  final bool Function() _isLockedProvider;
  final Duration _deferredCheckDelay;
  final Uri Function(String repo) _releasesUriBuilder;
  final int _maxPages;
  final Duration _requestTimeout;

  Timer? _periodicTimer;
  Timer? _deferredCheckTimer;
  bool _pendingDeferredCheck = false;
  List<ReleaseInfo> _syriusCandidates = const <ReleaseInfo>[];
  List<ReleaseInfo> _embeddedNodeCandidates = const <ReleaseInfo>[];
  ReleaseInfo? _syriusRelease;
  ReleaseInfo? _embeddedNodeRelease;
  DateTime? _lastCheckedAt;
  bool _lastCheckIncomplete = false;
  bool _isChecking = false;
  bool _disposed = false;

  static bool _defaultIsLocked() => false;

  /// Whether an automatic update check was deferred while on the Lock screen
  /// and is waiting for the wallet to unlock.
  @visibleForTesting
  bool get hasPendingDeferredCheck => _pendingDeferredCheck;

  /// Running Syrius version string.
  String get currentSyriusVersion => _currentSyriusVersion;

  /// Running embedded node version string, when known.
  String? get currentEmbeddedNodeVersion => _currentEmbeddedNodeVersion;

  /// Latest fetched Syrius release metadata, if available.
  ReleaseInfo? get syriusRelease => _syriusRelease;

  /// Latest fetched `go-zenon` embedded node release metadata, if available.
  ReleaseInfo? get embeddedNodeRelease => _embeddedNodeRelease;

  /// Retained non-draft Syrius candidates from the last complete fetch.
  @visibleForTesting
  List<ReleaseInfo> get syriusCandidates => _syriusCandidates;

  /// Retained non-draft `go-zenon` candidates from the last complete fetch.
  @visibleForTesting
  List<ReleaseInfo> get embeddedNodeCandidates => _embeddedNodeCandidates;

  /// Timestamp of the last completed update check.
  DateTime? get lastCheckedAt => _lastCheckedAt;

  /// Whether the most recent update check stopped before finding an eligible
  /// release within the pagination limit (or encountered an incomplete fetch).
  bool get lastCheckIncomplete => _lastCheckIncomplete;

  /// Whether a release check request is currently in progress.
  bool get isChecking => _isChecking;

  /// Whether a newer Syrius release is available.
  bool get hasSyriusUpdate => _syriusRelease?.isNewer ?? false;

  /// Whether a newer embedded node (`go-zenon`) release is available.
  bool get hasEmbeddedNodeUpdate => _embeddedNodeRelease?.isNewer ?? false;

  /// Updates the locally detected embedded node version (e.g. from
  /// `processInfo` or manifest), re-selecting the best eligible release from
  /// retained candidates without another HTTP fetch and recomputing
  /// [hasEmbeddedNodeUpdate].
  void setCurrentEmbeddedNodeVersion(String? version) {
    if (_currentEmbeddedNodeVersion == version) {
      return;
    }
    _currentEmbeddedNodeVersion = version;
    if (_embeddedNodeCandidates.isNotEmpty) {
      final ReleaseInfo? best = selectBestRelease(
        _embeddedNodeCandidates,
        localVersion: _currentEmbeddedNodeVersion,
      );
      _embeddedNodeRelease = best?.copyWith(
        isNewer: isRemoteVersionNewer(
          remoteVersion: best.version,
          localVersion: _currentEmbeddedNodeVersion,
        ),
      );
      notifyListeners();
    } else if (_embeddedNodeRelease != null) {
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
  ///
  /// When invoked pre-unlock on the Lock screen (`isLockedProvider() == true`),
  /// the initial periodic GitHub REST check is deferred until the wallet
  /// unlocks (via [onWalletUnlocked] or a subsequent [startPeriodicChecks]
  /// call once unlocked). When invoked after unlock, the initial check runs
  /// after a short idle delay (`_deferredCheckDelay`) regardless of WebSocket
  /// connectivity.
  void startPeriodicChecks() {
    if (_disposed) {
      return;
    }
    if (_periodicTimer != null) {
      if (_pendingDeferredCheck && !_isLockedProvider()) {
        onWalletUnlocked();
      }
      return;
    }
    _pendingDeferredCheck = true;
    if (!_isLockedProvider()) {
      _scheduleDeferredCheck();
    }
    _periodicTimer = Timer.periodic(_cacheTtl, (_) {
      if (_isLockedProvider()) {
        _pendingDeferredCheck = true;
        return;
      }
      unawaited(checkNow(force: true));
    });
  }

  /// Schedules any deferred automatic release check once the wallet unlocks.
  ///
  /// Safe to invoke during the unlock transition (even if `isLockedProvider`
  /// flips from locked to unlocked on the next UI frame or the node WebSocket
  /// is unreachable): the delayed timer verifies `!_isLockedProvider()` when it
  /// fires.
  void onWalletUnlocked() {
    if (_disposed || !_pendingDeferredCheck) {
      return;
    }
    _scheduleDeferredCheck();
  }

  void _scheduleDeferredCheck() {
    if (_disposed || !_pendingDeferredCheck) {
      return;
    }
    if (_deferredCheckDelay <= Duration.zero) {
      if (_isLockedProvider()) {
        return;
      }
      _deferredCheckTimer?.cancel();
      _deferredCheckTimer = null;
      _pendingDeferredCheck = false;
      unawaited(checkNow());
      return;
    }
    if (_deferredCheckTimer?.isActive ?? false) {
      return;
    }
    _deferredCheckTimer = Timer(_deferredCheckDelay, () {
      _deferredCheckTimer = null;
      if (_disposed || !_pendingDeferredCheck || _isLockedProvider()) {
        return;
      }
      _pendingDeferredCheck = false;
      unawaited(checkNow());
    });
  }

  /// Stops the background release check timer and clears any deferred check.
  void stopPeriodicChecks() {
    _periodicTimer?.cancel();
    _periodicTimer = null;
    _deferredCheckTimer?.cancel();
    _deferredCheckTimer = null;
    _pendingDeferredCheck = false;
  }

  /// Checks both Syrius and `go-zenon` latest releases if the cache TTL has
  /// elapsed or [force] is true. Never throws on offline/network failures.
  ///
  /// Explicit calls to [checkNow] are never blocked by the Lock screen so
  /// user-initiated or opted-in Lock-screen update checks always work cleanly.
  Future<void> checkNow({bool force = false}) async {
    if (_disposed || _isChecking) {
      return;
    }
    _deferredCheckTimer?.cancel();
    _deferredCheckTimer = null;
    _pendingDeferredCheck = false;
    if (!force && _lastCheckedAt != null) {
      if (_now().difference(_lastCheckedAt!) < _cacheTtl) {
        return;
      }
    }
    _isChecking = true;
    notifyListeners();

    try {
      final (_RepoFetchOutcome syrius, _RepoFetchOutcome node) = await (
        _safeFetchCandidates(kSyriusRepo),
        _safeFetchCandidates(kGoZenonRepo),
      ).wait;

      if (_disposed) {
        return;
      }

      final ReleaseInfo? syriusBest = syrius.completed
          ? selectBestRelease(
              syrius.candidates,
              localVersion: _currentSyriusVersion,
            )
          : null;
      final bool syriusComplete =
          syrius.completed && !(syriusBest == null && syrius.hasNextPage);
      final bool syriusIncomplete = syrius.incomplete || !syriusComplete;

      final ReleaseInfo? nodeBest = node.completed
          ? selectBestRelease(
              node.candidates,
              localVersion: _currentEmbeddedNodeVersion,
            )
          : null;
      final bool nodeComplete =
          node.completed && !(nodeBest == null && node.hasNextPage);
      final bool nodeIncomplete = node.incomplete || !nodeComplete;

      _lastCheckIncomplete = syriusIncomplete || nodeIncomplete;

      if (syriusComplete) {
        _syriusCandidates = List<ReleaseInfo>.unmodifiable(syrius.candidates);
        _syriusRelease = syriusBest?.copyWith(
          isNewer: isRemoteVersionNewer(
            remoteVersion: syriusBest.version,
            localVersion: _currentSyriusVersion,
          ),
        );
      }

      if (nodeComplete) {
        _embeddedNodeCandidates = List<ReleaseInfo>.unmodifiable(
          node.candidates,
        );
        _embeddedNodeRelease = nodeBest?.copyWith(
          isNewer: isRemoteVersionNewer(
            remoteVersion: nodeBest.version,
            localVersion: _currentEmbeddedNodeVersion,
          ),
        );
      }

      if (!_lastCheckIncomplete && syriusComplete && nodeComplete) {
        _lastCheckedAt = _now();
      }
    } finally {
      _isChecking = false;
      if (!_disposed) {
        notifyListeners();
      }
    }
  }

  Future<_RepoFetchOutcome> _safeFetchCandidates(String repo) async {
    try {
      if (_customFetcher != null) {
        final ReleaseInfo? info = await _customFetcher(repo);
        if (info == null) {
          return const _RepoFetchOutcome(
            candidates: <ReleaseInfo>[],
            completed: false,
            incomplete: true,
            hasNextPage: false,
          );
        }
        return _RepoFetchOutcome(
          candidates: <ReleaseInfo>[info],
          completed: true,
          incomplete: false,
          hasNextPage: false,
        );
      }
      final String? localVersion = repo == kSyriusRepo
          ? _currentSyriusVersion
          : _currentEmbeddedNodeVersion;
      final ReleaseFetchResult result = await fetchCandidatesFromUri(
        _releasesUriBuilder(repo),
        repo: repo,
        localVersion: localVersion,
        timeout: _requestTimeout,
        maxPages: _maxPages,
      );
      return _RepoFetchOutcome(
        candidates: result.candidates,
        completed: !result.incomplete,
        incomplete: result.incomplete,
        hasNextPage: result.hasNextPage,
      );
    } on Object catch (error, stackTrace) {
      Logger(
        'ReleaseUpdateService',
      ).log(Level.FINE, 'Release check failed for $repo', error, stackTrace);
      return const _RepoFetchOutcome(
        candidates: <ReleaseInfo>[],
        completed: false,
        incomplete: true,
        hasNextPage: false,
      );
    }
  }

  /// Compares [remoteVersion] against [localVersion] using Zenon-aware SemVer
  /// 2.0.0 rules where `-alphanet` is treated as the stable release channel
  /// (`0.3.0-rc.1 < 0.3.0-rc.2 < 0.3.0-alphanet <= 0.3.0`), ignoring
  /// `-rc`/`-beta`/`-alpha` pre-releases when running a stable/`-alphanet`
  /// build.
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
    if (remote.isUnstablePreRelease && !local.isUnstablePreRelease) {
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

  /// Fetches paginated GitHub `/releases?per_page=20` JSON arrays (or a single
  /// release JSON object) starting at [uri], following
  /// `Link: <...>; rel="next"` up to [maxPages] until an eligible release for
  /// [localVersion]'s channel is found. Retains all non-draft parsed candidates
  /// across fetched pages and reports [ReleaseFetchResult.incomplete] when
  /// [maxPages] is exhausted while `rel="next"` remains and no eligible release
  /// was found (or on HTTP/payload error).
  @visibleForTesting
  static Future<ReleaseFetchResult> fetchCandidatesFromUri(
    Uri uri, {
    required String repo,
    String? localVersion,
    Duration timeout = _kDefaultRequestTimeout,
    int maxPages = _kDefaultMaxPages,
  }) async {
    final int pageLimit = maxPages < 1 ? 1 : maxPages;
    final HttpClient client = HttpClient()..connectionTimeout = timeout;
    final List<ReleaseInfo> candidates = <ReleaseInfo>[];
    final Set<Uri> visited = <Uri>{};
    Uri? nextUri = uri;
    Uri? unvisitedNextLink;
    int pagesFetched = 0;
    bool foundEligible = false;

    try {
      while (nextUri != null && pagesFetched < pageLimit) {
        if (!visited.add(nextUri)) {
          unvisitedNextLink = null;
          break;
        }
        final Uri currentUri = nextUri;
        final HttpClientRequest request = await client
            .getUrl(currentUri)
            .timeout(timeout);
        request.headers
          ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
          ..set(HttpHeaders.userAgentHeader, 'syrius-wallet/$kWalletVersion');
        final HttpClientResponse response = await request.close().timeout(
          timeout,
        );
        if (response.statusCode != HttpStatus.ok) {
          return ReleaseFetchResult(
            candidates: List<ReleaseInfo>.unmodifiable(candidates),
            incomplete: true,
            hasNextPage: true,
          );
        }
        final String body = await response
            .transform(utf8.decoder)
            .join()
            .timeout(timeout);
        final dynamic decoded = jsonDecode(body);
        final List<ReleaseInfo>? pageCandidates = _tryParseReleasesFromJson(
          decoded,
          repo: repo,
        );
        if (pageCandidates == null) {
          return ReleaseFetchResult(
            candidates: List<ReleaseInfo>.unmodifiable(candidates),
            incomplete: true,
            hasNextPage: true,
          );
        }
        candidates.addAll(pageCandidates);
        pagesFetched += 1;

        final Uri? parsedNext = _parseNextLink(
          currentUri,
          response.headers['link'],
        );
        unvisitedNextLink = parsedNext != null && !visited.contains(parsedNext)
            ? parsedNext
            : null;

        if (selectBestRelease(candidates, localVersion: localVersion) != null) {
          foundEligible = true;
          nextUri = null;
          break;
        }
        nextUri = unvisitedNextLink;
      }

      final bool hasNextPage = unvisitedNextLink != null;
      final bool incomplete = !foundEligible && hasNextPage;
      return ReleaseFetchResult(
        candidates: List<ReleaseInfo>.unmodifiable(candidates),
        incomplete: incomplete,
        hasNextPage: hasNextPage,
      );
    } finally {
      client.close(force: true);
    }
  }

  /// Fetches and parses a GitHub `/releases?per_page=20` JSON array (or a
  /// single release JSON object) from [uri] with bounded pagination and
  /// connect/header/body-read timeouts, skipping drafts and selecting the
  /// highest eligible release for [localVersion]'s channel. Returns `null` when
  /// no eligible release exists or pagination is incomplete.
  @visibleForTesting
  static Future<ReleaseInfo?> fetchFromUri(
    Uri uri, {
    required String repo,
    String? localVersion,
    Duration timeout = _kDefaultRequestTimeout,
    int maxPages = _kDefaultMaxPages,
  }) async {
    final ReleaseFetchResult result = await fetchCandidatesFromUri(
      uri,
      repo: repo,
      localVersion: localVersion,
      timeout: timeout,
      maxPages: maxPages,
    );
    if (result.incomplete) {
      return null;
    }
    return selectBestRelease(result.candidates, localVersion: localVersion);
  }

  /// Parses all valid non-draft [ReleaseInfo] entries (including unstable
  /// pre-releases) from a GitHub releases JSON array or single release map.
  @visibleForTesting
  static List<ReleaseInfo> parseReleasesFromJson(
    dynamic decoded, {
    required String repo,
  }) => _tryParseReleasesFromJson(decoded, repo: repo) ?? const <ReleaseInfo>[];

  static List<ReleaseInfo>? _tryParseReleasesFromJson(
    dynamic decoded, {
    required String repo,
  }) {
    final List<Map<String, dynamic>> items = <Map<String, dynamic>>[];
    if (decoded is Map<String, dynamic>) {
      items.add(decoded);
    } else if (decoded is List<dynamic>) {
      for (final dynamic entry in decoded) {
        if (entry is Map<String, dynamic>) {
          items.add(entry);
        }
      }
    } else {
      return null;
    }

    final List<ReleaseInfo> parsedReleases = <ReleaseInfo>[];
    for (final Map<String, dynamic> item in items) {
      if (item['draft'] == true) {
        continue;
      }
      final String tagName = (item['tag_name'] as String? ?? '').trim();
      final _ParsedSemVer? parsed = _ParsedSemVer.tryParse(tagName);
      if (parsed == null) {
        continue;
      }
      final String htmlUrl =
          (item['html_url'] as String? ?? 'https://github.com/$repo/releases')
              .trim();
      final String? notes = item['body'] as String?;
      final String? publishedRaw = item['published_at'] as String?;
      final DateTime? publishedAt = publishedRaw != null
          ? DateTime.tryParse(publishedRaw)
          : null;
      parsedReleases.add(
        ReleaseInfo(
          repo: repo,
          tagName: tagName,
          version: parsed.normalized,
          htmlUrl: htmlUrl,
          releaseNotes: notes,
          publishedAt: publishedAt,
          isNewer: false,
        ),
      );
    }
    return parsedReleases;
  }

  /// Selects the highest eligible release from [candidates] for
  /// [localVersion]'s channel (excluding `-rc`/`-beta`/`-alpha` pre-releases
  /// when [localVersion] is stable, `-alphanet`, or unknown).
  @visibleForTesting
  static ReleaseInfo? selectBestRelease(
    Iterable<ReleaseInfo> candidates, {
    String? localVersion,
  }) {
    final _ParsedSemVer? localParsed = localVersion != null
        ? _ParsedSemVer.tryParse(localVersion)
        : null;
    final bool allowUnstablePreReleases =
        localParsed != null && localParsed.isUnstablePreRelease;

    ReleaseInfo? bestInfo;
    _ParsedSemVer? bestSemVer;
    for (final ReleaseInfo candidate in candidates) {
      final _ParsedSemVer? parsed =
          _ParsedSemVer.tryParse(candidate.version) ??
          _ParsedSemVer.tryParse(candidate.tagName);
      if (parsed == null) {
        continue;
      }
      if (parsed.isUnstablePreRelease && !allowUnstablePreReleases) {
        continue;
      }
      if (bestSemVer != null && parsed.compareTo(bestSemVer) <= 0) {
        continue;
      }
      bestSemVer = parsed;
      bestInfo = candidate;
    }
    return bestInfo;
  }

  /// Parses a GitHub releases JSON array or single release map and selects the
  /// highest eligible non-draft release for [localVersion]'s channel.
  @visibleForTesting
  static ReleaseInfo? selectBestReleaseFromJson(
    dynamic decoded, {
    required String repo,
    String? localVersion,
  }) => selectBestRelease(
    parseReleasesFromJson(decoded, repo: repo),
    localVersion: localVersion,
  );

  static Uri? _parseNextLink(Uri baseUri, List<String>? linkHeaders) {
    if (linkHeaders == null || linkHeaders.isEmpty) {
      return null;
    }
    final RegExp linkEntry = RegExp(r'<([^>]+)>\s*;\s*([^,]*)');
    final RegExp nextRel = RegExp(
      r'''(?:^|;)\s*rel\s*=\s*(?:"[^"]*\bnext\b[^"]*"|next(?:\s|$|;))''',
      caseSensitive: false,
    );
    for (final String header in linkHeaders) {
      for (final RegExpMatch match in linkEntry.allMatches(header)) {
        final String rawUrl = match.group(1)!.trim();
        final String params = match.group(2) ?? '';
        if (rawUrl.isNotEmpty && nextRel.hasMatch(params)) {
          return baseUri.resolve(rawUrl);
        }
      }
    }
    return null;
  }
}

@immutable
class _RepoFetchOutcome {
  const _RepoFetchOutcome({
    required this.candidates,
    required this.completed,
    required this.incomplete,
    required this.hasNextPage,
  });

  final List<ReleaseInfo> candidates;
  final bool completed;
  final bool incomplete;
  final bool hasNextPage;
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

  static final RegExp _alphanetChannelPattern = RegExp(
    r'^alphanet(?:\.\d+|\d+)?$',
  );

  /// True for Zenon's stable `-alphanet` release channel (e.g.
  /// `0.2.5-alphanet`).
  bool get isAlphanetChannel {
    final String? raw = preReleaseRaw?.toLowerCase();
    return raw != null && _alphanetChannelPattern.hasMatch(raw);
  }

  /// True for pre-release channels such as `-rc`, `-beta`, or `-alpha`
  /// (excluding `-alphanet`, which is Zenon's main release channel).
  bool get isUnstablePreRelease =>
      preReleaseTokens.isNotEmpty && !isAlphanetChannel;

  /// Precedence tier for identical `(major, minor, patch)`:
  /// `0 = unstable pre-release (-rc/-beta/-alpha)`,
  /// `1 = Zenon -alphanet release`,
  /// `2 = un-suffixed GA release`.
  int get _channelRank {
    if (preReleaseTokens.isEmpty) {
      return 2;
    }
    if (isAlphanetChannel) {
      return 1;
    }
    return 0;
  }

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
    if (_channelRank != other._channelRank) {
      return _channelRank.compareTo(other._channelRank);
    }
    if (preReleaseTokens.isEmpty && other.preReleaseTokens.isEmpty) {
      return 0;
    }
    final int minLen = preReleaseTokens.length < other.preReleaseTokens.length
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
