import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/extensions/buildcontext_extension.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/syrius_theme_tokens.dart';

/// Separated [ListView] with scroll-bottom and unfilled-viewport pagination
/// for paginated tables and activity feeds.
class SyriusPaginatedListView extends StatefulWidget {
  /// Creates a [SyriusPaginatedListView].
  const SyriusPaginatedListView({
    required this.itemCount,
    required this.itemBuilder,
    required this.hasReachedMax,
    required this.onLoadMore,
    this.isLoadingMore,
    this.dataIdentity,
    this.hasLoadMoreError = false,
    this.separatorBuilder,
    this.padding = EdgeInsets.zero,
    super.key,
  });

  /// Number of loaded data rows (excluding any bottom loading indicator).
  final int itemCount;

  /// Builds each data row at `index` in `[0, itemCount)`.
  final IndexedWidgetBuilder itemBuilder;

  /// Whether all pages have been fetched.
  final bool hasReachedMax;

  /// Dispatches the next page request when reaching the end of the list.
  final VoidCallback onLoadMore;

  /// Optional in-flight signal from the backing paginated BLoC so failed,
  /// filtered-empty, or discarded page requests reliably release the request
  /// guard when they settle.
  final ValueListenable<bool>? isLoadingMore;

  /// Optional backing data snapshot reference (e.g., `state.data`). Changes in
  /// identity release the request guard even when filtered [itemCount] and
  /// [hasReachedMax] stay unchanged.
  final Object? dataIdentity;

  /// Whether the most recent load-more request failed while keeping already
  /// loaded rows visible. When true, renders an inline retry footer instead of
  /// auto-looping retries.
  final bool hasLoadMoreError;

  /// Optional separator between rows. Defaults to a hairline [Divider].
  final IndexedWidgetBuilder? separatorBuilder;

  /// List padding.
  final EdgeInsetsGeometry padding;

  @override
  State<SyriusPaginatedListView> createState() =>
      _SyriusPaginatedListViewState();
}

class _SyriusPaginatedListViewState extends State<SyriusPaginatedListView> {
  final ScrollController _controller = ScrollController();
  bool _isRequesting = false;
  bool _wasLoadingMore = false;
  bool _dataChangedSinceRequest = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onScroll);
    _wasLoadingMore = widget.isLoadingMore?.value ?? false;
    widget.isLoadingMore?.addListener(_onLoadingMoreChanged);
    _requestIfViewportUnfilled();
  }

  @override
  void didUpdateWidget(covariant SyriusPaginatedListView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isLoadingMore != widget.isLoadingMore) {
      oldWidget.isLoadingMore?.removeListener(_onLoadingMoreChanged);
      _wasLoadingMore = widget.isLoadingMore?.value ?? false;
      widget.isLoadingMore?.addListener(_onLoadingMoreChanged);
    }
    if (widget.hasLoadMoreError && !oldWidget.hasLoadMoreError) {
      _isRequesting = false;
    }
    final bool dataReplaced =
        widget.dataIdentity != null &&
        !identical(oldWidget.dataIdentity, widget.dataIdentity);
    final bool metricsChanged =
        oldWidget.itemCount != widget.itemCount ||
        oldWidget.hasReachedMax != widget.hasReachedMax;
    if (dataReplaced || metricsChanged) {
      _dataChangedSinceRequest = true;
      if (!(widget.isLoadingMore?.value ?? false)) {
        _isRequesting = false;
        _requestIfViewportUnfilled();
      }
    }
  }

  @override
  void dispose() {
    widget.isLoadingMore?.removeListener(_onLoadingMoreChanged);
    _controller.dispose();
    super.dispose();
  }

  void _onLoadingMoreChanged() {
    final bool loading = widget.isLoadingMore?.value ?? false;
    if (_wasLoadingMore && !loading) {
      // Request settled (success, failure, filtered-empty, or discarded).
      _isRequesting = false;
      final bool hadDataProgress = _dataChangedSinceRequest;
      _dataChangedSinceRequest = false;
      if (hadDataProgress) {
        _requestIfViewportUnfilled();
      }
    }
    _wasLoadingMore = loading;
  }

  void _onScroll() {
    if (!_controller.hasClients || widget.hasLoadMoreError) {
      return;
    }
    final ScrollPosition pos = _controller.position;
    if (pos.pixels >= pos.maxScrollExtent - 160) {
      _triggerLoadMore();
    }
  }

  void _requestIfViewportUnfilled() {
    if (widget.hasReachedMax || widget.hasLoadMoreError) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_controller.hasClients || widget.hasLoadMoreError) {
        return;
      }
      if (_controller.position.maxScrollExtent <= 0) {
        _triggerLoadMore();
      }
    });
  }

  void _triggerLoadMore() {
    if (_isRequesting ||
        (widget.isLoadingMore?.value ?? false) ||
        widget.hasReachedMax) {
      return;
    }
    _isRequesting = true;
    _dataChangedSinceRequest = false;
    try {
      widget.onLoadMore();
    } on Object {
      _isRequesting = false;
      rethrow;
    }
  }

  Widget _buildLoadMoreErrorFooter(
    BuildContext context,
    SyriusThemeTokens tokens,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Icon(Icons.error_outline_rounded, size: 15, color: tokens.error),
          const SizedBox(width: 8),
          Text(
            context.l10n.somethingWentWrong,
            style: TextStyle(fontSize: 12.5, color: tokens.textSecondary),
          ),
          const SizedBox(width: 12),
          OutlinedButton.icon(
            onPressed: _triggerLoadMore,
            icon: const Icon(Icons.refresh_rounded, size: 14),
            label: Text(context.l10n.retry),
            style: OutlinedButton.styleFrom(
              foregroundColor: tokens.textPrimary,
              side: BorderSide(color: tokens.borderStrong),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              minimumSize: const Size(0, 30),
              textStyle: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final int totalCount = widget.itemCount + (widget.hasReachedMax ? 0 : 1);

    return ListView.separated(
      controller: _controller,
      padding: widget.padding,
      itemCount: totalCount,
      separatorBuilder:
          widget.separatorBuilder ??
          (_, _) => Divider(height: 1, color: tokens.border),
      itemBuilder: (BuildContext context, int index) {
        if (index >= widget.itemCount) {
          if (widget.isLoadingMore != null) {
            return ValueListenableBuilder<bool>(
              valueListenable: widget.isLoadingMore!,
              builder: (_, bool loading, _) {
                if (loading) {
                  return const Padding(
                    padding: EdgeInsets.symmetric(vertical: 14),
                    child: Center(
                      child: SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  );
                }
                if (widget.hasLoadMoreError) {
                  return _buildLoadMoreErrorFooter(context, tokens);
                }
                return const SizedBox(height: 16);
              },
            );
          }
          if (widget.hasLoadMoreError) {
            return _buildLoadMoreErrorFooter(context, tokens);
          }
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 14),
            child: Center(
              child: SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          );
        }
        return widget.itemBuilder(context, index);
      },
    );
  }
}
