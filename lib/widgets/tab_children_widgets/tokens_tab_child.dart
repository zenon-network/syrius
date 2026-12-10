import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/screens/screens.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

enum _TokenFilter { held, favorites, all }

enum _OwnerActionTab { mint, burn, transfer, flags }

/// Redesigned Tokens screen matching mockups Screens 23–24.
class TokensTabChild extends StatelessWidget {
  /// Creates a [TokensTabChild].
  const TokensTabChild({
    required this._onStepperNotificationSeeMorePressed,
    @visibleForTesting this.flagsBlocBuilder,
    super.key,
  });

  final VoidCallback _onStepperNotificationSeeMorePressed;

  /// Optional test hook to override [TransferTokenBloc] creation for flag
  /// updates.
  @visibleForTesting
  final TransferTokenBloc Function()? flagsBlocBuilder;

  @override
  Widget build(BuildContext context) {
    return MultiBlocProvider(
      providers: <SingleChildWidget>[
        BlocProvider<TokensBloc>(
          create: (_) =>
              TokensBloc(zenon: zenon!)..add(const InfiniteListRequested()),
        ),
        BlocProvider<SearchTokenBloc>(
          create: (_) => SearchTokenBloc(zenon: zenon!),
        ),
      ],
      child: _TokensWorkspaceView(
        onStepperNotificationSeeMorePressed:
            _onStepperNotificationSeeMorePressed,
        flagsBlocBuilder: flagsBlocBuilder,
      ),
    );
  }
}

class _TokensWorkspaceView extends StatefulWidget {
  const _TokensWorkspaceView({
    required this.onStepperNotificationSeeMorePressed,
    this.flagsBlocBuilder,
  });

  final VoidCallback onStepperNotificationSeeMorePressed;
  final TransferTokenBloc Function()? flagsBlocBuilder;

  @override
  State<_TokensWorkspaceView> createState() => _TokensWorkspaceViewState();
}

class _TokensWorkspaceViewState extends State<_TokensWorkspaceView> {
  final TextEditingController _searchController = TextEditingController();
  final ValueNotifier<String> _searchQueryNotifier = ValueNotifier<String>('');
  final ValueNotifier<bool> _isSearchingNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<_TokenFilter> _filterNotifier =
      ValueNotifier<_TokenFilter>(_TokenFilter.held);
  final ValueNotifier<String?> _expandedZtsNotifier = ValueNotifier<String?>(
    null,
  );
  final ValueNotifier<int> _favoritesVersionNotifier = ValueNotifier<int>(0);
  final ValueNotifier<int> _actionStateVersionNotifier = ValueNotifier<int>(0);

  final Map<String, BurnTokenBloc> _burnBlocs = <String, BurnTokenBloc>{};
  final Map<String, StreamSubscription<BurnTokenState>> _burnSubscriptions =
      <String, StreamSubscription<BurnTokenState>>{};
  final Map<String, int> _burnSuccessNonces = <String, int>{};
  final Map<String, MintTokenBloc> _mintBlocs = <String, MintTokenBloc>{};
  final Map<String, StreamSubscription<MintTokenState>> _mintSubscriptions =
      <String, StreamSubscription<MintTokenState>>{};
  final Map<String, int> _mintSuccessNonces = <String, int>{};
  final Map<String, TransferTokenBloc> _transferBlocs =
      <String, TransferTokenBloc>{};
  final Map<String, StreamSubscription<TransferTokenState>>
  _transferSubscriptions = <String, StreamSubscription<TransferTokenState>>{};
  final Map<String, int> _transferSuccessNonces = <String, int>{};
  final Map<String, TransferTokenBloc> _flagsBlocs =
      <String, TransferTokenBloc>{};
  final Map<String, StreamSubscription<TransferTokenState>>
  _flagsSubscriptions = <String, StreamSubscription<TransferTokenState>>{};
  final Map<String, int> _flagsSuccessNonces = <String, int>{};

  // Cached per-ZTS TokenFavoriteBlocs created lazily on user interaction so
  // scrolling/searching across hundreds of tokens allocates zero BLoCs.
  final Map<String, TokenFavoriteBloc> _favoriteBlocs =
      <String, TokenFavoriteBloc>{};
  final Map<String, StreamSubscription<TokenFavoriteState>>
  _favoriteSubscriptions = <String, StreamSubscription<TokenFavoriteState>>{};

  // Cached favorites set invalidated automatically via Hive box watch events
  // and local toggle completions.
  Set<String>? _cachedFavoriteStandards;
  Box<dynamic>? _watchedFavoriteBox;
  StreamSubscription<BoxEvent>? _favoriteBoxSubscription;

  // Memoized balance map per AccountInfo snapshot for O(1) row lookups.
  AccountInfo? _cachedBalanceAccount;
  Map<TokenStandard, BigInt> _cachedBalanceMap =
      const <TokenStandard, BigInt>{};

  // Memoized filtered token list for the paginated All/Held/Favorites table.
  List<Token>? _cachedFilterSource;
  int _cachedFilterSourceLength = -1;
  _TokenFilter? _cachedFilterMode;
  AccountInfo? _cachedFilterAccount;
  int _cachedFilterFavoritesVersion = -1;
  List<Token> _cachedFilteredTokens = const <Token>[];

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onSearchControllerChanged);
    _maybeFetchBalances();
  }

  void _maybeFetchBalances() {
    if (!sl.isRegistered<MultipleBalanceBloc>()) {
      return;
    }
    final MultipleBalanceBloc balanceBloc = sl<MultipleBalanceBloc>();
    final List<String> addresses = kDefaultAddressList
        .whereType<String>()
        .toList();
    if (addresses.isEmpty) {
      return;
    }
    final MultipleBalanceState current = balanceBloc.state;
    if (current.status == MultipleBalanceStatus.loading) {
      return;
    }
    final Map<String, AccountInfo>? existingData = current.data;
    final bool hasAllAddresses =
        current.status == MultipleBalanceStatus.success &&
        existingData != null &&
        addresses.every(existingData.containsKey);
    if (!hasAllAddresses) {
      balanceBloc.add(MultipleBalanceFetch(addresses: addresses));
    }
  }

  void _onSearchControllerChanged() {
    final String trimmed = _searchController.text.trim();
    if (_searchQueryNotifier.value != trimmed) {
      _searchQueryNotifier.value = trimmed;
    }
    final bool isSearching = trimmed.isNotEmpty;
    if (_isSearchingNotifier.value != isSearching) {
      _isSearchingNotifier.value = isSearching;
    }
  }

  @override
  void dispose() {
    _searchController
      ..removeListener(_onSearchControllerChanged)
      ..dispose();
    _searchQueryNotifier.dispose();
    _isSearchingNotifier.dispose();
    _filterNotifier.dispose();
    _expandedZtsNotifier.dispose();
    _favoritesVersionNotifier.dispose();
    _actionStateVersionNotifier.dispose();
    if (_favoriteBoxSubscription != null) {
      unawaited(_favoriteBoxSubscription!.cancel());
    }
    _burnBlocs.keys.toList().forEach(_disposeBurnBloc);
    _mintBlocs.keys.toList().forEach(_disposeMintBloc);
    _transferBlocs.keys.toList().forEach(_disposeTransferBloc);
    _flagsBlocs.keys.toList().forEach(_disposeFlagsBloc);
    _favoriteBlocs.keys.toList().forEach(_disposeFavoriteBloc);
    super.dispose();
  }

  void _disposeBurnBloc(String zts) {
    final StreamSubscription<BurnTokenState>? sub = _burnSubscriptions.remove(
      zts,
    );
    final BurnTokenBloc? bloc = _burnBlocs.remove(zts);
    if (sub != null) {
      unawaited(sub.cancel());
    }
    if (bloc != null) {
      unawaited(bloc.close());
    }
  }

  void _disposeMintBloc(String zts) {
    final StreamSubscription<MintTokenState>? sub = _mintSubscriptions.remove(
      zts,
    );
    final MintTokenBloc? bloc = _mintBlocs.remove(zts);
    if (sub != null) {
      unawaited(sub.cancel());
    }
    if (bloc != null) {
      unawaited(bloc.close());
    }
  }

  void _disposeTransferBloc(String zts) {
    final StreamSubscription<TransferTokenState>? sub = _transferSubscriptions
        .remove(zts);
    final TransferTokenBloc? bloc = _transferBlocs.remove(zts);
    if (sub != null) {
      unawaited(sub.cancel());
    }
    if (bloc != null) {
      unawaited(bloc.close());
    }
  }

  void _disposeFlagsBloc(String zts) {
    final StreamSubscription<TransferTokenState>? sub = _flagsSubscriptions
        .remove(zts);
    final TransferTokenBloc? bloc = _flagsBlocs.remove(zts);
    if (sub != null) {
      unawaited(sub.cancel());
    }
    if (bloc != null) {
      unawaited(bloc.close());
    }
  }

  void _disposeFavoriteBloc(String zts) {
    final StreamSubscription<TokenFavoriteState>? sub = _favoriteSubscriptions
        .remove(zts);
    final TokenFavoriteBloc? bloc = _favoriteBlocs.remove(zts);
    if (sub != null) {
      unawaited(sub.cancel());
    }
    if (bloc != null) {
      unawaited(bloc.close());
    }
  }

  void _bumpActionState() {
    if (mounted) {
      _actionStateVersionNotifier.value += 1;
    }
  }

  void _submitBurn(Token token, BigInt amount) {
    final String zts = token.tokenStandard.toString();
    if (_burnBlocs.containsKey(zts)) {
      return;
    }
    final BurnTokenBloc bloc = BurnTokenBloc(
      accountBlockUtils: AccountBlockUtils(),
      zenon: zenon!,
      zenonAddressUtils: ZenonAddressUtils(),
    );
    _burnBlocs[zts] = bloc;
    _burnSubscriptions[zts] = bloc.stream.listen((BurnTokenState state) {
      if (state is! BurnTokenDone && state is! BurnTokenFailure) {
        return;
      }
      _disposeBurnBloc(zts);
      if (!mounted) {
        return;
      }
      if (state is BurnTokenDone) {
        _burnSuccessNonces[zts] = (_burnSuccessNonces[zts] ?? 0) + 1;
        _refreshTokens();
      } else if (state is BurnTokenFailure) {
        unawaited(
          NotificationUtils.sendNotificationError(
            state.exception,
            context.l10n.errorBurningZts,
          ),
        );
      }
      _bumpActionState();
    });
    bloc.add(BurnTokenRequested(amount: amount, token: token));
    _bumpActionState();
  }

  void _submitMint(Token token, BigInt amount, Address beneficiaryAddress) {
    final String zts = token.tokenStandard.toString();
    if (_mintBlocs.containsKey(zts)) {
      return;
    }
    final MintTokenBloc bloc = MintTokenBloc(
      accountBlockUtils: AccountBlockUtils(),
      zenon: zenon!,
      zenonAddressUtils: ZenonAddressUtils(),
    );
    _mintBlocs[zts] = bloc;
    _mintSubscriptions[zts] = bloc.stream.listen((MintTokenState state) {
      if (state is! MintTokenDone && state is! MintTokenFailure) {
        return;
      }
      _disposeMintBloc(zts);
      if (!mounted) {
        return;
      }
      if (state is MintTokenDone) {
        _mintSuccessNonces[zts] = (_mintSuccessNonces[zts] ?? 0) + 1;
        _refreshTokens();
        if (sl.isRegistered<NotificationsBloc>()) {
          unawaited(
            sl.get<NotificationsBloc>().addNotification(
              WalletNotification(
                title: context.l10n.successfullyMinted(
                  state.accountBlock.amount.addDecimals(token.decimals),
                  token.symbol,
                ),
                timestamp: DateTime.now().millisecondsSinceEpoch,
                details: context.l10n.hashValue(
                  state.accountBlock.hash.toString(),
                ),
                type: NotificationType.paymentSent,
              ),
            ),
          );
        }
      } else if (state is MintTokenFailure) {
        unawaited(
          NotificationUtils.sendNotificationError(
            state.exception,
            context.l10n.errorMintingToken(token.symbol),
          ),
        );
      }
      _bumpActionState();
    });
    bloc.add(
      MintTokenRequested(
        amount: amount,
        beneficiaryAddress: beneficiaryAddress,
        token: token,
      ),
    );
    _bumpActionState();
  }

  void _submitTransferOwnership(Token token, Address newOwnerAddress) {
    final String zts = token.tokenStandard.toString();
    if (_transferBlocs.containsKey(zts)) {
      return;
    }
    final TransferTokenBloc bloc = TransferTokenBloc(
      accountBlockUtils: AccountBlockUtils(),
      zenon: zenon!,
    );
    _transferBlocs[zts] = bloc;
    _transferSubscriptions[zts] = bloc.stream.listen((
      TransferTokenState state,
    ) {
      if (state is! TransferTokenDone && state is! TransferTokenFailure) {
        return;
      }
      _disposeTransferBloc(zts);
      if (!mounted) {
        return;
      }
      if (state is TransferTokenDone) {
        _transferSuccessNonces[zts] = (_transferSuccessNonces[zts] ?? 0) + 1;
        _refreshTokens();
      } else if (state is TransferTokenFailure) {
        unawaited(
          NotificationUtils.sendNotificationError(
            state.exception,
            context.l10n.errorTransferringTokenOwnership,
          ),
        );
      }
      _bumpActionState();
    });
    bloc.add(
      TransferTokenRequested(newOwnerAddress: newOwnerAddress, token: token),
    );
    _bumpActionState();
  }

  void _submitUpdateFlags(
    Token token, {
    required bool isMintable,
    required bool isBurnable,
  }) {
    final String zts = token.tokenStandard.toString();
    if (_flagsBlocs.containsKey(zts)) {
      return;
    }
    final TransferTokenBloc bloc =
        widget.flagsBlocBuilder?.call() ??
        TransferTokenBloc(
          accountBlockUtils: AccountBlockUtils(),
          zenon: zenon!,
        );
    _flagsBlocs[zts] = bloc;
    _flagsSubscriptions[zts] = bloc.stream.listen((TransferTokenState state) {
      if (state is! TransferTokenDone && state is! TransferTokenFailure) {
        return;
      }
      _disposeFlagsBloc(zts);
      if (!mounted) {
        return;
      }
      if (state is TransferTokenDone) {
        _flagsSuccessNonces[zts] = (_flagsSuccessNonces[zts] ?? 0) + 1;
        _refreshTokens();
      } else if (state is TransferTokenFailure) {
        unawaited(
          NotificationUtils.sendNotificationError(
            state.exception,
            context.l10n.errorUpdatingTokenFlags,
          ),
        );
      }
      _bumpActionState();
    });
    bloc.add(
      UpdateTokenFlagsRequested(
        token: token,
        isMintable: isMintable,
        isBurnable: isBurnable,
      ),
    );
    _bumpActionState();
  }

  Set<String> _favoriteStandards() {
    if (!Hive.isBoxOpen(kFavoriteTokensBox)) {
      if (_favoriteBoxSubscription != null) {
        unawaited(_favoriteBoxSubscription!.cancel());
        _favoriteBoxSubscription = null;
      }
      _watchedFavoriteBox = null;
      _cachedFavoriteStandards = null;
      return const <String>{};
    }

    final Box<dynamic> box = Hive.box<dynamic>(kFavoriteTokensBox);
    if (!identical(box, _watchedFavoriteBox)) {
      if (_favoriteBoxSubscription != null) {
        unawaited(_favoriteBoxSubscription!.cancel());
      }
      _watchedFavoriteBox = box;
      _cachedFavoriteStandards = null;
      _favoriteBoxSubscription = box.watch().listen((_) {
        _onExternalFavoriteBoxChanged();
      });
    }

    return _cachedFavoriteStandards ??= box.values
        .map((dynamic v) => v.toString())
        .toSet();
  }

  void _onExternalFavoriteBoxChanged() {
    _cachedFavoriteStandards = null;
    // Evict any idle cached favorite blocs whose state may now diverge from
    // an external Hive box mutation.
    <String>[
      for (final MapEntry<String, TokenFavoriteBloc> entry
          in _favoriteBlocs.entries)
        if (entry.value.state is! TokenFavoriteLoading) entry.key,
    ].forEach(_disposeFavoriteBloc);
    if (mounted) {
      _favoritesVersionNotifier.value += 1;
    }
  }

  TokenFavoriteBloc? _cachedFavoriteBlocFor(String zts) => _favoriteBlocs[zts];

  void _toggleFavorite(Token token, {required bool remove}) {
    final String zts = token.tokenStandard.toString();
    TokenFavoriteBloc? bloc = _favoriteBlocs[zts];
    if (bloc == null) {
      bloc = TokenFavoriteBloc(tokenStandard: token.tokenStandard);
      _favoriteBlocs[zts] = bloc;
      _favoriteSubscriptions[zts] = bloc.stream.listen((
        TokenFavoriteState state,
      ) {
        if (!mounted) {
          return;
        }
        if (state is TokenFavoriteFavorited) {
          _cachedFavoriteStandards = null;
          unawaited(_sendFavoriteNotification(token, added: true));
        } else if (state is TokenFavoriteNotFavorited) {
          _cachedFavoriteStandards = null;
          unawaited(_sendFavoriteNotification(token, added: false));
        } else if (state is TokenFavoriteFailure) {
          final String title = switch (state.exception) {
            AddingToFavoriteTokensException() =>
              context.l10n.errorAddingTokenToFavorites(token.name),
            RemovingFromFavoriteTokensException() =>
              context.l10n.errorRemovingTokenFromFavorites(token.name),
          };
          unawaited(
            NotificationUtils.sendNotificationError(state.exception, title),
          );
        }
      });
      _favoritesVersionNotifier.value += 1;
    }
    bloc.add(
      remove ? const TokenFavoriteRemoved() : const TokenFavoriteAdded(),
    );
  }

  Future<void> _sendFavoriteNotification(
    Token token, {
    required bool added,
  }) async {
    if (sl.isRegistered<NotificationsBloc>()) {
      await sl.get<NotificationsBloc>().addNotification(
        WalletNotification(
          title: added
              ? context.l10n.tokenAddedToFavorites(token.name)
              : context.l10n.tokenRemovedFromFavorites(token.name),
          details: context.l10n.tokenSummary(
            token.name,
            token.symbol,
            token.tokenStandard,
          ),
          timestamp: DateTime.now().millisecondsSinceEpoch,
          type: NotificationType.addedTokenFavourite,
        ),
      );
    }
    if (mounted) {
      _favoritesVersionNotifier.value += 1;
    }
  }

  Map<TokenStandard, BigInt> _balancesForAccount(AccountInfo? accountInfo) {
    if (identical(_cachedBalanceAccount, accountInfo)) {
      return _cachedBalanceMap;
    }
    _cachedBalanceAccount = accountInfo;
    final List<BalanceInfoListItem>? list = accountInfo?.balanceInfoList;
    if (list == null || list.isEmpty) {
      return _cachedBalanceMap = const <TokenStandard, BigInt>{};
    }
    final Map<TokenStandard, BigInt> map = <TokenStandard, BigInt>{};
    for (final BalanceInfoListItem item in list) {
      final Token? token = item.token;
      final BigInt? balance = item.balance;
      if (token != null && balance != null) {
        map[token.tokenStandard] = balance;
      }
    }
    _cachedBalanceMap = map;
    return map;
  }

  void _refreshTokens() {
    _searchController.clear();
    context.read<TokensBloc>().add(const InfiniteListRefreshRequested());
    context.read<SearchTokenBloc>().add(
      const SearchTokenRequested(query: '', refresh: true),
    );
    if (sl.isRegistered<MultipleBalanceBloc>()) {
      sl<MultipleBalanceBloc>().add(
        MultipleBalanceFetch(
          addresses: kDefaultAddressList.whereType<String>().toList(),
        ),
      );
    }
  }

  List<Token> _excludeNative(List<Token> input) {
    return input
        .where(
          (Token token) =>
              token.tokenStandard != kZnnCoin.tokenStandard &&
              token.tokenStandard != kQsrCoin.tokenStandard,
        )
        .toList();
  }

  List<Token> _applySegmentFilter(
    List<Token> items,
    _TokenFilter filter,
    Map<TokenStandard, BigInt> balanceMap,
    Set<String> walletAddresses,
  ) {
    return switch (filter) {
      _TokenFilter.held =>
        items
            .where(
              (Token t) =>
                  (balanceMap[t.tokenStandard] ?? BigInt.zero) > BigInt.zero ||
                  walletAddresses.contains(t.owner.toString()),
            )
            .toList(),
      _TokenFilter.favorites => () {
        final Set<String> favs = _favoriteStandards();
        return items
            .where((Token t) => favs.contains(t.tokenStandard.toString()))
            .toList();
      }(),
      _TokenFilter.all => items,
    };
  }

  List<Token> _filterTokens(
    List<Token> all,
    _TokenFilter filter,
    AccountInfo? accountInfo,
    Map<TokenStandard, BigInt> balanceMap,
    Set<String> walletAddresses,
    int favoritesVersion,
  ) {
    final int effectiveFavVersion = filter == _TokenFilter.favorites
        ? favoritesVersion
        : 0;
    if (identical(_cachedFilterSource, all) &&
        _cachedFilterSourceLength == all.length &&
        _cachedFilterMode == filter &&
        identical(_cachedFilterAccount, accountInfo) &&
        _cachedFilterFavoritesVersion == effectiveFavVersion) {
      return _cachedFilteredTokens;
    }

    final List<Token> nonNative = _excludeNative(all);
    final List<Token> result;
    if (filter == _TokenFilter.all) {
      result = nonNative;
    } else {
      final Map<String, Token> merged = <String, Token>{
        for (final Token t in nonNative) t.tokenStandard.toString(): t,
      };
      if (accountInfo?.balanceInfoList != null) {
        for (final BalanceInfoListItem item in accountInfo!.balanceInfoList!) {
          final Token? token = item.token;
          if (token != null &&
              token.tokenStandard != kZnnCoin.tokenStandard &&
              token.tokenStandard != kQsrCoin.tokenStandard) {
            merged.putIfAbsent(token.tokenStandard.toString(), () => token);
          }
        }
      }
      result = _applySegmentFilter(
        merged.values.toList(),
        filter,
        balanceMap,
        walletAddresses,
      );
    }

    _cachedFilterSource = all;
    _cachedFilterSourceLength = all.length;
    _cachedFilterMode = filter;
    _cachedFilterAccount = accountInfo;
    _cachedFilterFavoritesVersion = effectiveFavVersion;
    _cachedFilteredTokens = result;
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _TokensTopSummaryBar(
          onStepperNotificationSeeMorePressed:
              widget.onStepperNotificationSeeMorePressed,
          onRefreshTokens: _refreshTokens,
        ),
        const SizedBox(height: 16),
        Expanded(
          child: SyriusCard(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: Row(
                    children: <Widget>[
                      ValueListenableBuilder<_TokenFilter>(
                        valueListenable: _filterNotifier,
                        builder:
                            (BuildContext context, _TokenFilter filter, _) {
                              return SyriusSegmentedControl<_TokenFilter>(
                                selected: filter,
                                onChanged: (_TokenFilter next) {
                                  if (_filterNotifier.value != next) {
                                    _expandedZtsNotifier.value = null;
                                    _filterNotifier.value = next;
                                  }
                                },
                                options: <SyriusSegmentOption<_TokenFilter>>[
                                  SyriusSegmentOption<_TokenFilter>(
                                    value: _TokenFilter.held,
                                    label: context.l10n.held,
                                  ),
                                  SyriusSegmentOption<_TokenFilter>(
                                    value: _TokenFilter.favorites,
                                    label: context.l10n.favorites,
                                  ),
                                  SyriusSegmentOption<_TokenFilter>(
                                    value: _TokenFilter.all,
                                    label: context.l10n.all,
                                  ),
                                ],
                              );
                            },
                      ),
                      const Spacer(),
                      SizedBox(
                        width: 260,
                        child: SyriusSearchField(
                          controller: _searchController,
                          hintText: context.l10n.searchTokenHint,
                          onChanged: (String value) {
                            context.read<SearchTokenBloc>().add(
                              SearchTokenRequested(query: value.trim()),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: tokens.border),
                const _TokensTableHeader(),
                Divider(height: 1, color: tokens.border),
                Expanded(
                  child: Selector<SelectedAddressNotifier, String?>(
                    selector: (_, _) => kSelectedAddress,
                    builder:
                        (BuildContext context, String? selectedAddress, _) {
                          return BlocBuilder<
                            MultipleBalanceBloc,
                            MultipleBalanceState
                          >(
                            buildWhen:
                                (
                                  MultipleBalanceState previous,
                                  MultipleBalanceState current,
                                ) =>
                                    previous.data?[selectedAddress] !=
                                    current.data?[selectedAddress],
                            builder:
                                (
                                  BuildContext context,
                                  MultipleBalanceState balanceState,
                                ) {
                                  final AccountInfo? selectedAccount =
                                      balanceState.data?[selectedAddress];
                                  final Map<TokenStandard, BigInt> balanceMap =
                                      _balancesForAccount(selectedAccount);
                                  final Set<String> walletAddresses =
                                      kDefaultAddressList
                                          .whereType<String>()
                                          .toSet();
                                  return _buildTokensListBody(
                                    context,
                                    selectedAccount: selectedAccount,
                                    selectedAddress: selectedAddress,
                                    balanceMap: balanceMap,
                                    walletAddresses: walletAddresses,
                                  );
                                },
                          );
                        },
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTokensListBody(
    BuildContext context, {
    required AccountInfo? selectedAccount,
    required String? selectedAddress,
    required Map<TokenStandard, BigInt> balanceMap,
    required Set<String> walletAddresses,
  }) {
    return ValueListenableBuilder<_TokenFilter>(
      valueListenable: _filterNotifier,
      builder: (BuildContext context, _TokenFilter filter, _) {
        return ValueListenableBuilder<bool>(
          valueListenable: _isSearchingNotifier,
          builder: (BuildContext context, bool isSearching, _) {
            if (filter == _TokenFilter.favorites) {
              return ValueListenableBuilder<int>(
                valueListenable: _favoritesVersionNotifier,
                builder: (BuildContext context, int favVersion, _) {
                  return _buildFilteredOrSearchedList(
                    context,
                    isSearching: isSearching,
                    filter: filter,
                    selectedAccount: selectedAccount,
                    selectedAddress: selectedAddress,
                    balanceMap: balanceMap,
                    walletAddresses: walletAddresses,
                    favoritesVersion: favVersion,
                  );
                },
              );
            }
            return _buildFilteredOrSearchedList(
              context,
              isSearching: isSearching,
              filter: filter,
              selectedAccount: selectedAccount,
              selectedAddress: selectedAddress,
              balanceMap: balanceMap,
              walletAddresses: walletAddresses,
              favoritesVersion: 0,
            );
          },
        );
      },
    );
  }

  Widget _buildFilteredOrSearchedList(
    BuildContext context, {
    required bool isSearching,
    required _TokenFilter filter,
    required AccountInfo? selectedAccount,
    required String? selectedAddress,
    required Map<TokenStandard, BigInt> balanceMap,
    required Set<String> walletAddresses,
    required int favoritesVersion,
  }) {
    if (isSearching) {
      return _TokenSearchResults(
        searchQueryListenable: _searchQueryNotifier,
        buildPopulated: (BuildContext ctx, List<Token> tokens) =>
            _buildTokenRows(
              ctx,
              accountInfo: selectedAccount,
              selectedAddress: selectedAddress,
              balanceMap: balanceMap,
              walletAddresses: walletAddresses,
              items: _applySegmentFilter(
                _excludeNative(tokens),
                filter,
                balanceMap,
                walletAddresses,
              ),
              hasReachedMax: true,
            ),
      );
    }

    return BlocBuilder<TokensBloc, InfiniteListState<Token>>(
      builder: (BuildContext context, InfiniteListState<Token> state) {
        final List<Token>? loadedTokens = state.data;
        if (state.status == InfiniteListStatus.initial) {
          return const SyriusLoadingWidget();
        }
        if (state.status == InfiniteListStatus.failure &&
            (loadedTokens == null || loadedTokens.isEmpty)) {
          return SyriusErrorWidget(state.error!);
        }
        return _buildTokenRows(
          context,
          accountInfo: selectedAccount,
          selectedAddress: selectedAddress,
          balanceMap: balanceMap,
          walletAddresses: walletAddresses,
          items: _filterTokens(
            loadedTokens ?? const <Token>[],
            filter,
            selectedAccount,
            balanceMap,
            walletAddresses,
            favoritesVersion,
          ),
          hasReachedMax: state.hasReachedMax,
          hasLoadMoreError: state.status == InfiniteListStatus.failure,
          dataIdentity: loadedTokens,
        );
      },
    );
  }

  Widget _buildTokenRows(
    BuildContext context, {
    required AccountInfo? accountInfo,
    required String? selectedAddress,
    required Map<TokenStandard, BigInt> balanceMap,
    required Set<String> walletAddresses,
    required List<Token> items,
    required bool hasReachedMax,
    bool hasLoadMoreError = false,
    Object? dataIdentity,
  }) {
    if (items.isEmpty && hasReachedMax) {
      return SyriusEmptyState(message: context.l10n.noTokensYet);
    }

    return Selector<AppUiPreferencesNotifier, bool>(
      selector: (_, AppUiPreferencesNotifier prefs) => prefs.hideBalances,
      builder: (BuildContext context, bool hideBalances, _) {
        return ValueListenableBuilder<int>(
          valueListenable: _actionStateVersionNotifier,
          builder: (BuildContext context, _, _) {
            return SyriusPaginatedListView(
              itemCount: items.length,
              hasReachedMax: hasReachedMax,
              hasLoadMoreError: hasLoadMoreError,
              isLoadingMore: context.read<TokensBloc>().isLoadingMoreListenable,
              dataIdentity: dataIdentity ?? items,
              onLoadMore: () => context.read<TokensBloc>().add(
                const InfiniteListMoreRequested(),
              ),
              itemBuilder: (BuildContext context, int index) {
                final Token token = items[index];
                final String zts = token.tokenStandard.toString();
                final BigInt held =
                    balanceMap[token.tokenStandard] ?? BigInt.zero;
                return _TokenExpandableRow(
                  key: ValueKey<String>(zts),
                  token: token,
                  zts: zts,
                  held: held,
                  accountInfo: accountInfo,
                  selectedAddress: selectedAddress,
                  walletAddresses: walletAddresses,
                  hideBalances: hideBalances,
                  expandedZtsListenable: _expandedZtsNotifier,
                  favoritesVersionListenable: _favoritesVersionNotifier,
                  favoriteBlocLookup: _cachedFavoriteBlocFor,
                  isFavoriteLookup: (String key) =>
                      _favoriteStandards().contains(key),
                  onToggleFavorite: _toggleFavorite,
                  isBurning: _burnBlocs.containsKey(zts),
                  isMinting: _mintBlocs.containsKey(zts),
                  isTransferring: _transferBlocs.containsKey(zts),
                  isUpdatingFlags: _flagsBlocs.containsKey(zts),
                  burnSuccessNonce: _burnSuccessNonces[zts] ?? 0,
                  mintSuccessNonce: _mintSuccessNonces[zts] ?? 0,
                  transferSuccessNonce: _transferSuccessNonces[zts] ?? 0,
                  flagsSuccessNonce: _flagsSuccessNonces[zts] ?? 0,
                  onBurn: (BigInt amount) => _submitBurn(token, amount),
                  onMint: (BigInt amount, Address beneficiary) =>
                      _submitMint(token, amount, beneficiary),
                  onTransferOwnership: (Address newOwner) =>
                      _submitTransferOwnership(token, newOwner),
                  onUpdateFlags:
                      ({required bool isMintable, required bool isBurnable}) =>
                          _submitUpdateFlags(
                            token,
                            isMintable: isMintable,
                            isBurnable: isBurnable,
                          ),
                  onToggleExpand: () {
                    _expandedZtsNotifier.value =
                        _expandedZtsNotifier.value == zts ? null : zts;
                  },
                );
              },
            );
          },
        );
      },
    );
  }
}

class _TokensTopSummaryBar extends StatelessWidget {
  const _TokensTopSummaryBar({
    required this.onStepperNotificationSeeMorePressed,
    required this.onRefreshTokens,
  });

  final VoidCallback onStepperNotificationSeeMorePressed;
  final VoidCallback onRefreshTokens;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return SyriusCard(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      child: Row(
        children: <Widget>[
          SyriusHoverLottie(
            assetPath: 'assets/lottie/ic_anim_zts.lottie',
            width: 52,
            height: 52,
            fallbackIcon: Icons.toll_outlined,
            fallbackColor: tokens.znnInk,
          ),
          const SizedBox(width: 16),
          const _HeldZtsMetric(),
          const SizedBox(width: 28),
          const _IssuedByYouMetric(),
          const SizedBox(width: 28),
          SyriusMetricBlock(
            label: context.l10n.issueFee,
            value: '1',
            valueSuffix: kZnnCoin.symbol,
            suffixColor: tokens.znnGreen,
          ),
          const Spacer(),
          SyriusGradientButton(
            label: context.l10n.createToken,
            icon: Icons.add,
            height: 38,
            padding: const EdgeInsets.symmetric(horizontal: 18),
            onPressed: () {
              final AllTokensBloc allTokensBloc = context.read<AllTokensBloc>();
              unawaited(
                Navigator.push<void>(
                  context,
                  MaterialPageRoute<void>(
                    builder: (BuildContext routeContext) =>
                        BlocProvider<AllTokensBloc>.value(
                          value: allTokensBloc,
                          child: StepperScreen(
                            breadcrumbParent: routeContext.l10n.tokens,
                            title: routeContext.l10n.createToken,
                            stepper: const CreateTokenStepperPage(),
                            onStepperNotificationSeeMorePressed:
                                onStepperNotificationSeeMorePressed,
                          ),
                        ),
                  ),
                ).then((_) {
                  if (context.mounted) {
                    onRefreshTokens();
                  }
                }),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _HeldZtsMetric extends StatelessWidget {
  const _HeldZtsMetric();

  @override
  Widget build(BuildContext context) {
    return Selector<SelectedAddressNotifier, String?>(
      selector: (_, _) => kSelectedAddress,
      builder: (BuildContext context, String? selectedAddress, _) {
        return BlocSelector<MultipleBalanceBloc, MultipleBalanceState, int>(
          selector: (MultipleBalanceState state) {
            final AccountInfo? accountInfo = state.data?[selectedAddress];
            final List<BalanceInfoListItem>? list =
                accountInfo?.balanceInfoList;
            if (list == null || list.isEmpty) {
              return 0;
            }
            int count = 0;
            for (final BalanceInfoListItem item in list) {
              final Token? t = item.token;
              if (t != null &&
                  item.balance != null &&
                  item.balance! > BigInt.zero &&
                  t.tokenStandard != kZnnCoin.tokenStandard &&
                  t.tokenStandard != kQsrCoin.tokenStandard) {
                count += 1;
              }
            }
            return count;
          },
          builder: (BuildContext context, int heldCount) {
            return SyriusMetricBlock(
              label: context.l10n.youHold,
              value: '$heldCount',
              valueSuffix: context.l10n.tokens.toLowerCase(),
            );
          },
        );
      },
    );
  }
}

class _IssuedByYouMetric extends StatelessWidget {
  const _IssuedByYouMetric();

  @override
  Widget build(BuildContext context) {
    return Selector<SelectedAddressNotifier, String?>(
      selector: (_, _) => kSelectedAddress,
      builder: (BuildContext context, String? selectedAddress, _) {
        return BlocBuilder<MultipleBalanceBloc, MultipleBalanceState>(
          buildWhen:
              (MultipleBalanceState previous, MultipleBalanceState current) =>
                  previous.data?[selectedAddress] !=
                  current.data?[selectedAddress],
          builder: (BuildContext context, MultipleBalanceState balanceState) {
            final AccountInfo? accountInfo =
                balanceState.data?[selectedAddress];
            return BlocSelector<TokensBloc, InfiniteListState<Token>, int>(
              selector: (InfiniteListState<Token> tokenState) {
                final Set<String> walletAddresses = kDefaultAddressList
                    .whereType<String>()
                    .toSet();
                final Set<String> ownedStandards = <String>{};
                for (final Token t in tokenState.data ?? const <Token>[]) {
                  if (t.tokenStandard != kZnnCoin.tokenStandard &&
                      t.tokenStandard != kQsrCoin.tokenStandard &&
                      walletAddresses.contains(t.owner.toString())) {
                    ownedStandards.add(t.tokenStandard.toString());
                  }
                }
                for (final BalanceInfoListItem item
                    in accountInfo?.balanceInfoList ??
                        const <BalanceInfoListItem>[]) {
                  final Token? t = item.token;
                  if (t != null &&
                      t.tokenStandard != kZnnCoin.tokenStandard &&
                      t.tokenStandard != kQsrCoin.tokenStandard &&
                      walletAddresses.contains(t.owner.toString())) {
                    ownedStandards.add(t.tokenStandard.toString());
                  }
                }
                try {
                  final AllTokensState allState = context
                      .read<AllTokensBloc>()
                      .state;
                  if (allState is AllTokensPopulated) {
                    for (final Token t in allState.data) {
                      if (t.tokenStandard != kZnnCoin.tokenStandard &&
                          t.tokenStandard != kQsrCoin.tokenStandard &&
                          walletAddresses.contains(t.owner.toString())) {
                        ownedStandards.add(t.tokenStandard.toString());
                      }
                    }
                  }
                } on ProviderNotFoundException {
                  // Optional AllTokensBloc in standalone widget tests.
                }
                return ownedStandards.length;
              },
              builder: (BuildContext context, int issuedByYou) {
                return SyriusMetricBlock(
                  label: context.l10n.issuedByYou,
                  value: '$issuedByYou',
                );
              },
            );
          },
        );
      },
    );
  }
}

class _TokensTableHeader extends StatelessWidget {
  const _TokensTableHeader();

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
      child: Row(
        children: <Widget>[
          const SizedBox(width: 34),
          Expanded(
            flex: 4,
            child: Text(
              context.l10n.token.toUpperCase(),
              style: tokens.microLabelStyle(),
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              context.l10n.youHold.toUpperCase(),
              textAlign: TextAlign.right,
              style: tokens.microLabelStyle(),
            ),
          ),
          const SizedBox(width: 24),
          Expanded(
            flex: 3,
            child: Text(
              context.l10n.supply.toUpperCase(),
              textAlign: TextAlign.right,
              style: tokens.microLabelStyle(),
            ),
          ),
          const SizedBox(width: 24),
          Expanded(
            flex: 3,
            child: Text(
              context.l10n.owner.toUpperCase(),
              style: tokens.microLabelStyle(),
            ),
          ),
          const SizedBox(width: 24),
        ],
      ),
    );
  }
}

class _TokenSearchResults extends StatefulWidget {
  const _TokenSearchResults({
    required this.searchQueryListenable,
    required this.buildPopulated,
  });

  final ValueListenable<String> searchQueryListenable;
  final Widget Function(BuildContext context, List<Token> tokens)
  buildPopulated;

  @override
  State<_TokenSearchResults> createState() => _TokenSearchResultsState();
}

class _TokenSearchResultsState extends State<_TokenSearchResults> {
  bool _showingLoading = true;

  @override
  void initState() {
    super.initState();
    widget.searchQueryListenable.addListener(_onQueryChanged);
  }

  @override
  void didUpdateWidget(covariant _TokenSearchResults oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.searchQueryListenable != widget.searchQueryListenable) {
      oldWidget.searchQueryListenable.removeListener(_onQueryChanged);
      widget.searchQueryListenable.addListener(_onQueryChanged);
    }
  }

  @override
  void dispose() {
    widget.searchQueryListenable.removeListener(_onQueryChanged);
    super.dispose();
  }

  void _onQueryChanged() {
    if (!mounted) {
      return;
    }
    final SearchTokenState state = context.read<SearchTokenBloc>().state;
    final String query = widget.searchQueryListenable.value;
    final bool shouldShowLoading =
        state.query != query ||
        state is SearchTokenInitial ||
        state is SearchTokenLoading;
    if (shouldShowLoading && _showingLoading) {
      return;
    }
    setState(() => _showingLoading = shouldShowLoading);
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<SearchTokenBloc, SearchTokenState>(
      builder: (BuildContext context, SearchTokenState state) {
        final String query = widget.searchQueryListenable.value;
        if (state.query != query) {
          _showingLoading = true;
          return const SyriusLoadingWidget();
        }
        return switch (state) {
          SearchTokenInitial() || SearchTokenLoading() => () {
            _showingLoading = true;
            return const SyriusLoadingWidget();
          }(),
          SearchTokenFailure(:final SyriusException exception) => () {
            _showingLoading = false;
            return SyriusErrorWidget(exception);
          }(),
          SearchTokenPopulated(:final List<Token> tokens) => () {
            _showingLoading = false;
            return widget.buildPopulated(context, tokens);
          }(),
        };
      },
    );
  }
}

class _TokenFavoriteStar extends StatelessWidget {
  const _TokenFavoriteStar({
    required this.token,
    required this.cachedBloc,
    required this.isFavorited,
    required this.onToggleFavorite,
  });

  final Token token;
  final TokenFavoriteBloc? cachedBloc;
  final bool isFavorited;
  final void Function(Token token, {required bool remove}) onToggleFavorite;

  @override
  Widget build(BuildContext context) {
    final TokenFavoriteBloc? bloc = cachedBloc;
    if (bloc != null) {
      return BlocBuilder<TokenFavoriteBloc, TokenFavoriteState>(
        bloc: bloc,
        builder: (BuildContext context, TokenFavoriteState state) {
          return switch (state) {
            TokenFavoriteLoading() => const SizedBox(
              width: 28,
              height: 28,
              child: Center(child: SyriusLoadingWidget(size: 15)),
            ),
            TokenFavoriteFavorited() ||
            TokenFavoriteFailure(
              exception: RemovingFromFavoriteTokensException(),
            ) => _buildStar(context, favorited: true),
            TokenFavoriteNotFavorited() ||
            TokenFavoriteFailure(
              exception: AddingToFavoriteTokensException(),
            ) => _buildStar(context, favorited: false),
          };
        },
      );
    }
    return _buildStar(context, favorited: isFavorited);
  }

  Widget _buildStar(BuildContext context, {required bool favorited}) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return Tooltip(
      message: favorited
          ? context.l10n.clickToRemoveFromFavorites
          : context.l10n.clickToAddToFavorites,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: () => onToggleFavorite(token, remove: favorited),
        child: SizedBox(
          width: 28,
          height: 28,
          child: Icon(
            favorited ? Icons.star : Icons.star_border,
            size: 18,
            color: favorited ? tokens.ztsMagenta : tokens.textMuted,
          ),
        ),
      ),
    );
  }
}

class _TokenExpandableRow extends StatefulWidget {
  const _TokenExpandableRow({
    required this.token,
    required this.zts,
    required this.held,
    required this.accountInfo,
    required this.selectedAddress,
    required this.walletAddresses,
    required this.hideBalances,
    required this.expandedZtsListenable,
    required this.favoritesVersionListenable,
    required this.favoriteBlocLookup,
    required this.isFavoriteLookup,
    required this.onToggleFavorite,
    required this.isBurning,
    required this.isMinting,
    required this.isTransferring,
    required this.isUpdatingFlags,
    required this.burnSuccessNonce,
    required this.mintSuccessNonce,
    required this.transferSuccessNonce,
    required this.flagsSuccessNonce,
    required this.onBurn,
    required this.onMint,
    required this.onTransferOwnership,
    required this.onUpdateFlags,
    required this.onToggleExpand,
    super.key,
  });

  final Token token;
  final String zts;
  final BigInt held;
  final AccountInfo? accountInfo;
  final String? selectedAddress;
  final Set<String> walletAddresses;
  final bool hideBalances;
  final ValueListenable<String?> expandedZtsListenable;
  final ValueListenable<int> favoritesVersionListenable;
  final TokenFavoriteBloc? Function(String zts) favoriteBlocLookup;
  final bool Function(String zts) isFavoriteLookup;
  final void Function(Token token, {required bool remove}) onToggleFavorite;
  final bool isBurning;
  final bool isMinting;
  final bool isTransferring;
  final bool isUpdatingFlags;
  final int burnSuccessNonce;
  final int mintSuccessNonce;
  final int transferSuccessNonce;
  final int flagsSuccessNonce;
  final ValueChanged<BigInt> onBurn;
  final void Function(BigInt amount, Address beneficiary) onMint;
  final ValueChanged<Address> onTransferOwnership;
  final void Function({required bool isMintable, required bool isBurnable})
  onUpdateFlags;
  final VoidCallback onToggleExpand;

  @override
  State<_TokenExpandableRow> createState() => _TokenExpandableRowState();
}

class _TokenExpandableRowState extends State<_TokenExpandableRow> {
  static final NumberFormat _compactFormat = NumberFormat.compact();
  late _OwnerActionTab _ownerTab;
  late bool _expanded;
  late bool _hasExpanded;
  late bool _isFavorited;
  TokenFavoriteBloc? _cachedFavoriteBloc;
  bool _showHolderBurn = false;

  late String _shortZts;
  late String _ownerStr;
  late Color _tokenColor;
  late String _totalSupplyText;
  String? _maxSupplySuffix;

  bool get _isOwnerOnSelectedAddress =>
      (widget.selectedAddress ?? kSelectedAddress) == _ownerStr;

  bool get _isOwnedByWallet => widget.walletAddresses.contains(_ownerStr);

  TokenCapabilities get _capabilities => evaluateTokenCapabilities(
    isMintable: widget.token.isMintable,
    isBurnable: widget.token.isBurnable,
    totalSupply: widget.token.totalSupply,
    maxSupply: widget.token.maxSupply,
    isSelectedOwner: _isOwnerOnSelectedAddress,
    isWalletOwner: _isOwnedByWallet,
  );

  @override
  void initState() {
    super.initState();
    _cacheTokenDisplayFields();
    _ownerTab = _pickDefaultOwnerTab();
    _expanded = widget.expandedZtsListenable.value == widget.zts;
    _hasExpanded = _expanded;
    _isFavorited = widget.isFavoriteLookup(widget.zts);
    _cachedFavoriteBloc = widget.favoriteBlocLookup(widget.zts);
    widget.expandedZtsListenable.addListener(_onExpandedChanged);
    widget.favoritesVersionListenable.addListener(_onFavoritesChanged);
  }

  @override
  void didUpdateWidget(covariant _TokenExpandableRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.expandedZtsListenable != widget.expandedZtsListenable) {
      oldWidget.expandedZtsListenable.removeListener(_onExpandedChanged);
      widget.expandedZtsListenable.addListener(_onExpandedChanged);
    }
    if (oldWidget.favoritesVersionListenable !=
        widget.favoritesVersionListenable) {
      oldWidget.favoritesVersionListenable.removeListener(_onFavoritesChanged);
      widget.favoritesVersionListenable.addListener(_onFavoritesChanged);
    }
    if (!identical(oldWidget.token, widget.token) ||
        oldWidget.zts != widget.zts) {
      _cacheTokenDisplayFields();
      _expanded = widget.expandedZtsListenable.value == widget.zts;
      if (_expanded) {
        _hasExpanded = true;
      }
      _isFavorited = widget.isFavoriteLookup(widget.zts);
      _cachedFavoriteBloc = widget.favoriteBlocLookup(widget.zts);
    }
  }

  @override
  void dispose() {
    widget.expandedZtsListenable.removeListener(_onExpandedChanged);
    widget.favoritesVersionListenable.removeListener(_onFavoritesChanged);
    super.dispose();
  }

  void _onExpandedChanged() {
    final bool next = widget.expandedZtsListenable.value == widget.zts;
    if (next != _expanded && mounted) {
      setState(() {
        _expanded = next;
        if (next) {
          _hasExpanded = true;
        }
      });
    }
  }

  void _onFavoritesChanged() {
    final bool nextFav = widget.isFavoriteLookup(widget.zts);
    final TokenFavoriteBloc? nextBloc = widget.favoriteBlocLookup(widget.zts);
    final bool changed =
        nextFav != _isFavorited || !identical(nextBloc, _cachedFavoriteBloc);
    if (changed && mounted) {
      setState(() {
        _isFavorited = nextFav;
        _cachedFavoriteBloc = nextBloc;
      });
    }
  }

  void _cacheTokenDisplayFields() {
    final String ztsStr = widget.zts;
    _shortZts = ztsStr.length > 16
        ? '${ztsStr.substring(0, 8)}…${ztsStr.substring(ztsStr.length - 5)}'
        : ztsStr;
    _ownerStr = widget.token.owner.toString();
    _tokenColor = ColorUtils.getTokenColor(widget.token.tokenStandard);
    _totalSupplyText = widget.token.totalSupply.addDecimals(
      widget.token.decimals,
    );
    _maxSupplySuffix =
        widget.token.isMintable &&
            widget.token.maxSupply > widget.token.totalSupply
        ? ' of ${_compactBigInt(widget.token.maxSupply, widget.token.decimals)}'
        : null;
  }

  _OwnerActionTab _pickDefaultOwnerTab() {
    if (_capabilities.showMintButton) {
      return _OwnerActionTab.mint;
    }
    if (widget.held > BigInt.zero) {
      return _OwnerActionTab.burn;
    }
    return _OwnerActionTab.transfer;
  }

  String _formatBalance(BigInt amount, int decimals) {
    if (widget.hideBalances) {
      return '••••';
    }
    return amount.addDecimals(decimals);
  }

  String _compactBigInt(BigInt value, int decimals) {
    final double asDouble =
        double.tryParse(value.addDecimals(decimals).replaceAll(',', '')) ?? 0;
    return _compactFormat.format(asDouble);
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final BigInt held = widget.held;
    final TokenCapabilities capabilities = _capabilities;
    final bool ownedByWallet = capabilities.showOwnBadge;
    final String ownerLabel = ownedByWallet
        ? (kAddressLabelMap[_ownerStr] ?? widget.token.owner.toShortString())
        : widget.token.owner.toShortString();

    final Widget headerRow = InkWell(
      onTap: widget.onToggleExpand,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        child: Row(
          children: <Widget>[
            SizedBox(
              width: 34,
              child: Align(
                alignment: Alignment.centerLeft,
                child: _TokenFavoriteStar(
                  token: widget.token,
                  cachedBloc: _cachedFavoriteBloc,
                  isFavorited: _isFavorited,
                  onToggleFavorite: widget.onToggleFavorite,
                ),
              ),
            ),
            Expanded(
              flex: 4,
              child: Row(
                children: <Widget>[
                  SyriusTokenAvatar(
                    symbol: widget.token.symbol,
                    color: _tokenColor,
                    size: 28,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          widget.token.name,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                            color: tokens.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${widget.token.symbol} · $_shortZts',
                          overflow: TextOverflow.ellipsis,
                          style: tokens.monoStyle(
                            fontSize: 11,
                            color: tokens.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              flex: 2,
              child: Text(
                _formatBalance(held, widget.token.decimals),
                textAlign: TextAlign.right,
                style: tokens.monoStyle(
                  fontWeight: FontWeight.w500,
                  color: tokens.textPrimary,
                ),
              ),
            ),
            const SizedBox(width: 24),
            Expanded(
              flex: 3,
              child: RichText(
                textAlign: TextAlign.right,
                text: TextSpan(
                  text: _totalSupplyText,
                  style: tokens.monoStyle(color: tokens.textPrimary),
                  children: <InlineSpan>[
                    if (_maxSupplySuffix != null)
                      TextSpan(
                        text: _maxSupplySuffix,
                        style: tokens.monoStyle(
                          fontSize: 11.5,
                          color: tokens.textMuted,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 24),
            Expanded(
              flex: 3,
              child: Row(
                children: <Widget>[
                  Flexible(
                    child: Text(
                      ownerLabel,
                      overflow: TextOverflow.ellipsis,
                      style: tokens.monoStyle(
                        fontSize: 12.5,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
                  if (ownedByWallet) ...<Widget>[
                    const SizedBox(width: 8),
                    SyriusStatusBadge(label: context.l10n.you),
                  ],
                  if (widget.isMinting) ...<Widget>[
                    const SizedBox(width: 8),
                    SyriusStatusBadge(
                      label: context.l10n.mint,
                      tone: SyriusBadgeTone.warning,
                      leadingDot: true,
                    ),
                  ],
                  if (widget.isBurning) ...<Widget>[
                    const SizedBox(width: 8),
                    SyriusStatusBadge(
                      label: context.l10n.burn,
                      tone: SyriusBadgeTone.warning,
                      leadingDot: true,
                    ),
                  ],
                  if (widget.isTransferring) ...<Widget>[
                    const SizedBox(width: 8),
                    SyriusStatusBadge(
                      label: context.l10n.transfer,
                      tone: SyriusBadgeTone.warning,
                      leadingDot: true,
                    ),
                  ],
                  if (widget.isUpdatingFlags) ...<Widget>[
                    const SizedBox(width: 8),
                    SyriusStatusBadge(
                      label: context.l10n.flags,
                      tone: SyriusBadgeTone.warning,
                      leadingDot: true,
                    ),
                  ],
                ],
              ),
            ),
            SizedBox(
              width: 24,
              child: Icon(
                _expanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                size: 16,
                color: tokens.textMuted,
              ),
            ),
          ],
        ),
      ),
    );

    if (!_hasExpanded) {
      return headerRow;
    }

    return AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      color: _expanded ? tokens.surfaceElevated : Colors.transparent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          headerRow,
          AnimatedSize(
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: _expanded
                ? _buildExpandedDetails(context, tokens, held, capabilities)
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  Widget _buildExpandedDetails(
    BuildContext context,
    SyriusThemeTokens tokens,
    BigInt held,
    TokenCapabilities capabilities,
  ) {
    void openExplorer() {
      final String explorerBaseUrl = context
          .read<AppUiPreferencesNotifier>()
          .selectedExplorer;
      unawaited(
        NavigationUtils.openUrl(
          '${explorerBaseUrl}token/${widget.token.tokenStandard}',
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(52, 4, 24, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                flex: 5,
                child: Wrap(
                  spacing: 32,
                  runSpacing: 8,
                  children: <Widget>[
                    _buildMetaItem(
                      tokens,
                      context.l10n.decimalsLabel,
                      Text(
                        '${widget.token.decimals}',
                        style: tokens.monoStyle(
                          fontSize: 12.5,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                    _buildMetaItem(
                      tokens,
                      context.l10n.domain,
                      widget.token.domain.isEmpty
                          ? Text(
                              '—',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: tokens.textMuted,
                              ),
                            )
                          : InkWell(
                              onTap: () => unawaited(
                                NavigationUtils.openUrl(widget.token.domain),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Flexible(
                                    child: Text(
                                      widget.token.domain,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: tokens.textPrimary,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Icon(
                                    Icons.open_in_new,
                                    size: 12,
                                    color: tokens.textMuted,
                                  ),
                                ],
                              ),
                            ),
                    ),
                    _buildMetaItem(
                      tokens,
                      context.l10n.mintable,
                      Text(
                        widget.token.isMintable
                            ? context.l10n.yesByOwner
                            : context.l10n.no.capitalize(),
                        style: TextStyle(
                          fontSize: 12.5,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                    _buildMetaItem(
                      tokens,
                      context.l10n.burnable,
                      Text(
                        widget.token.isBurnable
                            ? context.l10n.byAnyHolder
                            : context.l10n.no.capitalize(),
                        style: TextStyle(
                          fontSize: 12.5,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                    if (capabilities.canTransferOwnership)
                      _buildMetaItem(
                        tokens,
                        context.l10n.utility,
                        Text(
                          widget.token.isUtility
                              ? context.l10n.yes.capitalize()
                              : context.l10n.no.capitalize(),
                          style: TextStyle(
                            fontSize: 12.5,
                            color: tokens.textPrimary,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              if (capabilities.canTransferOwnership)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: <Widget>[
                    SyriusSegmentedControl<_OwnerActionTab>(
                      selected: _ownerTab,
                      onChanged: (_OwnerActionTab tab) {
                        setState(() => _ownerTab = tab);
                      },
                      options: <SyriusSegmentOption<_OwnerActionTab>>[
                        SyriusSegmentOption<_OwnerActionTab>(
                          value: _OwnerActionTab.mint,
                          label: context.l10n.mint,
                        ),
                        SyriusSegmentOption<_OwnerActionTab>(
                          value: _OwnerActionTab.burn,
                          label: context.l10n.burn,
                        ),
                        SyriusSegmentOption<_OwnerActionTab>(
                          value: _OwnerActionTab.transfer,
                          label: context.l10n.transferOwnership,
                        ),
                        SyriusSegmentOption<_OwnerActionTab>(
                          value: _OwnerActionTab.flags,
                          label: context.l10n.flags,
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        if (held > BigInt.zero) ...<Widget>[
                          SyriusPillButton(
                            label: context.l10n.send,
                            compact: true,
                            onPressed: () => _openSendToken(context),
                          ),
                          const SizedBox(width: 8),
                        ],
                        SyriusGhostButton(
                          label: context.l10n.explorer.toLowerCase(),
                          icon: Icons.open_in_new,
                          onPressed: openExplorer,
                        ),
                      ],
                    ),
                  ],
                )
              else
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    if (capabilities.canBurn && held > BigInt.zero) ...<Widget>[
                      SyriusPillButton(
                        label: context.l10n.burn,
                        compact: true,
                        onPressed: () {
                          setState(() => _showHolderBurn = !_showHolderBurn);
                        },
                      ),
                      const SizedBox(width: 8),
                    ],
                    SyriusPillButton(
                      label: context.l10n.send,
                      compact: true,
                      onPressed: () => _openSendToken(context),
                    ),
                    const SizedBox(width: 10),
                    SyriusGhostButton(
                      label: context.l10n.explorer.toLowerCase(),
                      icon: Icons.open_in_new,
                      onPressed: openExplorer,
                    ),
                  ],
                ),
            ],
          ),
          if (capabilities.canTransferOwnership) ...<Widget>[
            const SizedBox(height: 14),
            _buildOwnerActionPanel(context, tokens, capabilities),
          ] else if ((_showHolderBurn || widget.isBurning) &&
              widget.accountInfo != null) ...<Widget>[
            const SizedBox(height: 14),
            _InlineBurnForm(
              token: widget.token,
              accountInfo: widget.accountInfo!,
              isSelectedOwner: false,
              isLoading: widget.isBurning,
              successNonce: widget.burnSuccessNonce,
              onSubmit: widget.onBurn,
            ),
          ],
        ],
      ),
    );
  }

  void _openSendToken(BuildContext context) {
    final ShellNavigationController? nav =
        Provider.of<ShellNavigationController?>(context, listen: false);
    nav?.requestTransfer(mode: TransferMode.send, token: widget.token);
  }

  Widget _buildMetaItem(SyriusThemeTokens tokens, String label, Widget value) {
    return SizedBox(
      width: 210,
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 78,
            child: Text(label.toUpperCase(), style: tokens.microLabelStyle()),
          ),
          Expanded(child: value),
        ],
      ),
    );
  }

  Widget _buildOwnerActionPanel(
    BuildContext context,
    SyriusThemeTokens tokens,
    TokenCapabilities capabilities,
  ) {
    return switch (_ownerTab) {
      _OwnerActionTab.mint => _InlineMintForm(
        token: widget.token,
        capabilities: capabilities,
        isLoading: widget.isMinting,
        successNonce: widget.mintSuccessNonce,
        onSubmit: widget.onMint,
      ),
      _OwnerActionTab.burn =>
        widget.accountInfo == null
            ? const SizedBox.shrink()
            : _InlineBurnForm(
                token: widget.token,
                accountInfo: widget.accountInfo!,
                isSelectedOwner: capabilities.canTransferOwnership,
                isLoading: widget.isBurning,
                successNonce: widget.burnSuccessNonce,
                onSubmit: widget.onBurn,
              ),
      _OwnerActionTab.transfer => _InlineTransferForm(
        token: widget.token,
        isLoading: widget.isTransferring,
        successNonce: widget.transferSuccessNonce,
        onSubmit: widget.onTransferOwnership,
      ),
      _OwnerActionTab.flags => _InlineFlagsForm(
        token: widget.token,
        isLoading: widget.isUpdatingFlags,
        successNonce: widget.flagsSuccessNonce,
        onSubmit: widget.onUpdateFlags,
      ),
    };
  }
}

class _InlineMintForm extends StatefulWidget {
  const _InlineMintForm({
    required this.token,
    required this.capabilities,
    required this.isLoading,
    required this.successNonce,
    required this.onSubmit,
  });

  final Token token;
  final TokenCapabilities capabilities;
  final bool isLoading;
  final int successNonce;
  final void Function(BigInt amount, Address beneficiary) onSubmit;

  @override
  State<_InlineMintForm> createState() => _InlineMintFormState();
}

class _InlineMintFormState extends State<_InlineMintForm> {
  static const double _maxFormWidth = 920;
  static const double _singleRowMinInnerWidth = 760;

  final GlobalKey _amountFieldKey = GlobalKey();
  final GlobalKey _addressFieldKey = GlobalKey();
  final FocusNode _amountFocusNode = FocusNode();
  final FocusNode _addressFocusNode = FocusNode();
  final TextEditingController _amountController = TextEditingController();
  final TextEditingController _addressController = TextEditingController(
    text: kSelectedAddress ?? '',
  );

  @override
  void didUpdateWidget(covariant _InlineMintForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.successNonce != oldWidget.successNonce) {
      _amountController.clear();
    }
  }

  @override
  void dispose() {
    _amountFocusNode.dispose();
    _addressFocusNode.dispose();
    _amountController.dispose();
    _addressController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final BigInt remaining = widget.token.maxSupply - widget.token.totalSupply;
    final bool mintEnabled = widget.capabilities.canMint;
    final String? amountErr = InputValidators.correctValue(
      _amountController.text,
      remaining,
      widget.token.decimals,
      BigInt.zero,
      l10n: context.l10n,
    );
    final String? addrErr = InputValidators.checkAddress(
      _addressController.text,
      l10n: context.l10n,
    );
    final bool canSubmit =
        !widget.isLoading &&
        mintEnabled &&
        _amountController.text.isNotEmpty &&
        amountErr == null &&
        addrErr == null &&
        canMintTokenAmount(
          amount: _amountController.text.extractDecimals(widget.token.decimals),
          totalSupply: widget.token.totalSupply,
          maxSupply: widget.token.maxSupply,
          isMintable: widget.token.isMintable,
          isSelectedOwner: widget.capabilities.canTransferOwnership,
        );

    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: _maxFormWidth),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Container(
              key: const Key('token_mint_form'),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: tokens.surfaceSubtle,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: tokens.border),
              ),
              child: LayoutBuilder(
                builder: (BuildContext context, BoxConstraints constraints) {
                  final double textScale =
                      (MediaQuery.textScalerOf(context).scale(12.5) / 12.5)
                          .clamp(1.0, 2.5);
                  final bool useSingleRow =
                      constraints.maxWidth >=
                      _singleRowMinInnerWidth * textScale;
                  final Widget amountField = _buildAmountField(
                    tokens,
                    mintEnabled: mintEnabled,
                    amountErr: amountErr,
                  );
                  final Widget addressField = _buildAddressField(
                    context,
                    tokens,
                    mintEnabled: mintEnabled,
                    addrErr: addrErr,
                  );
                  final Widget mintButton = _buildMintButton(
                    context,
                    canSubmit: canSubmit,
                  );

                  if (useSingleRow) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        SizedBox(width: 190, child: amountField),
                        const SizedBox(width: 10),
                        Expanded(child: addressField),
                        const SizedBox(width: 10),
                        mintButton,
                      ],
                    );
                  }

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      addressField,
                      const SizedBox(height: 10),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Expanded(child: amountField),
                          const SizedBox(width: 10),
                          mintButton,
                        ],
                      ),
                    ],
                  );
                },
              ),
            ),
            const SizedBox(height: 6),
            Text(
              !widget.token.isMintable
                  ? context.l10n.mintingDisabledForThisToken
                  : context.l10n.leftUnderMaxSupply(
                      remaining.addDecimals(widget.token.decimals),
                    ),
              style: TextStyle(fontSize: 12, color: tokens.textMuted),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAmountField(
    SyriusThemeTokens tokens, {
    required bool mintEnabled,
    required String? amountErr,
  }) {
    return KeyedSubtree(
      key: _amountFieldKey,
      child: TextField(
        key: const Key('token_mint_amount_field'),
        controller: _amountController,
        focusNode: _amountFocusNode,
        enabled: !widget.isLoading && mintEnabled,
        onChanged: (_) => setState(() {}),
        inputFormatters: FormatUtils.getAmountTextInputFormatters(
          _amountController.text,
        ),
        style: tokens.monoStyle(fontSize: 15),
        decoration: InputDecoration(
          isDense: true,
          hintText: '0',
          errorText: _amountController.text.isEmpty ? null : amountErr,
          suffixIcon: Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Center(
              widthFactor: 1,
              child: Text(
                widget.token.symbol,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: tokens.ztsMagenta,
                ),
              ),
            ),
          ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 11,
          ),
        ),
      ),
    );
  }

  Widget _buildAddressField(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required bool mintEnabled,
    required String? addrErr,
  }) {
    return KeyedSubtree(
      key: _addressFieldKey,
      child: TextField(
        key: const Key('token_mint_address_field'),
        controller: _addressController,
        focusNode: _addressFocusNode,
        enabled: !widget.isLoading && mintEnabled,
        onChanged: (_) => setState(() {}),
        inputFormatters: <TextInputFormatter>[
          FilteringTextInputFormatter.allow(RegExp('[0-9a-z]')),
        ],
        style: tokens.monoStyle(fontSize: 12.5),
        decoration: InputDecoration(
          isDense: true,
          hintText: context.l10n.beneficiaryAddress,
          errorText: _addressController.text.isEmpty ? null : addrErr,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 11,
          ),
          suffixIcon: Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Center(
              widthFactor: 1,
              child: InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: widget.isLoading || !mintEnabled
                    ? null
                    : () {
                        setState(() {
                          _addressController.text = kSelectedAddress ?? '';
                        });
                      },
                child: SyriusStatusBadge(label: context.l10n.thisAddress),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMintButton(BuildContext context, {required bool canSubmit}) {
    return SyriusGradientButton(
      key: const Key('token_mint_submit_button'),
      label: context.l10n.mint,
      height: 42,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      isLoading: widget.isLoading,
      onPressed: canSubmit
          ? () {
              widget.onSubmit(
                _amountController.text.extractDecimals(widget.token.decimals),
                Address.parse(_addressController.text),
              );
            }
          : null,
    );
  }
}

class _InlineBurnForm extends StatefulWidget {
  const _InlineBurnForm({
    required this.token,
    required this.accountInfo,
    required this.isSelectedOwner,
    required this.isLoading,
    required this.successNonce,
    required this.onSubmit,
  });

  final Token token;
  final AccountInfo accountInfo;
  final bool isSelectedOwner;
  final bool isLoading;
  final int successNonce;
  final ValueChanged<BigInt> onSubmit;

  @override
  State<_InlineBurnForm> createState() => _InlineBurnFormState();
}

class _InlineBurnFormState extends State<_InlineBurnForm> {
  final TextEditingController _amountController = TextEditingController();

  @override
  void didUpdateWidget(covariant _InlineBurnForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.successNonce != oldWidget.successNonce) {
      _amountController.clear();
    }
  }

  @override
  void dispose() {
    _amountController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final BigInt maxBurn = widget.accountInfo.getBalance(
      widget.token.tokenStandard,
    );
    final String? err = InputValidators.correctValue(
      _amountController.text,
      maxBurn,
      widget.token.decimals,
      BigInt.zero,
      l10n: context.l10n,
    );
    final bool isBurning = widget.isLoading;
    final bool canSubmit =
        !isBurning &&
        _amountController.text.isNotEmpty &&
        err == null &&
        canBurnTokenAmount(
          amount: _amountController.text.extractDecimals(widget.token.decimals),
          balance: maxBurn,
          totalSupply: widget.token.totalSupply,
          isBurnable: widget.token.isBurnable,
          isSelectedOwner: widget.isSelectedOwner,
        );

    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: tokens.surfaceSubtle,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: tokens.border),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: TextField(
                  controller: _amountController,
                  enabled: !isBurning,
                  onChanged: (_) => setState(() {}),
                  inputFormatters: FormatUtils.getAmountTextInputFormatters(
                    _amountController.text,
                  ),
                  style: tokens.monoStyle(fontSize: 15),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: context.l10n.amount,
                    errorText: _amountController.text.isEmpty ? null : err,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 11,
                    ),
                    suffixIcon: Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          InkWell(
                            borderRadius: BorderRadius.circular(4),
                            onTap: isBurning || maxBurn <= BigInt.zero
                                ? null
                                : () {
                                    final BigInt? currentAmount =
                                        err == null &&
                                            _amountController.text.isNotEmpty
                                        ? _amountController.text
                                              .extractDecimals(
                                                widget.token.decimals,
                                              )
                                        : null;
                                    final String? nextText =
                                        resolveMaxAmountText(
                                          maxBalance: maxBurn,
                                          decimals: widget.token.decimals,
                                          currentAmount: currentAmount,
                                        );
                                    if (nextText != null) {
                                      setState(() {
                                        _amountController.text = nextText;
                                      });
                                    }
                                  },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 2,
                              ),
                              child: Text(
                                context.l10n.max,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: tokens.znnGreen,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            widget.token.symbol,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: tokens.ztsMagenta,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SyriusPillButton(
                label: context.l10n.burn,
                height: 42,
                destructive: true,
                isLoading: isBurning,
                onPressed: canSubmit
                    ? () {
                        widget.onSubmit(
                          _amountController.text.extractDecimals(
                            widget.token.decimals,
                          ),
                        );
                      }
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InlineTransferForm extends StatefulWidget {
  const _InlineTransferForm({
    required this.token,
    required this.isLoading,
    required this.successNonce,
    required this.onSubmit,
  });

  final Token token;
  final bool isLoading;
  final int successNonce;
  final ValueChanged<Address> onSubmit;

  @override
  State<_InlineTransferForm> createState() => _InlineTransferFormState();
}

class _InlineTransferFormState extends State<_InlineTransferForm> {
  final TextEditingController _ownerController = TextEditingController();

  @override
  void didUpdateWidget(covariant _InlineTransferForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.successNonce != oldWidget.successNonce) {
      _ownerController.clear();
    }
  }

  @override
  void dispose() {
    _ownerController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final String? err = InputValidators.checkAddress(
      _ownerController.text,
      l10n: context.l10n,
    );
    final bool canSubmit =
        !widget.isLoading && _ownerController.text.isNotEmpty && err == null;

    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: tokens.surfaceSubtle,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: tokens.border),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: TextField(
                  controller: _ownerController,
                  enabled: !widget.isLoading,
                  onChanged: (_) => setState(() {}),
                  inputFormatters: <TextInputFormatter>[
                    FilteringTextInputFormatter.allow(RegExp('[0-9a-z]')),
                  ],
                  style: tokens.monoStyle(fontSize: 12.5),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: context.l10n.newOwnerAddress,
                    errorText: _ownerController.text.isEmpty ? null : err,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 11,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SyriusGradientButton(
                label: context.l10n.transfer,
                height: 42,
                padding: const EdgeInsets.symmetric(horizontal: 18),
                isLoading: widget.isLoading,
                onPressed: canSubmit
                    ? () {
                        widget.onSubmit(Address.parse(_ownerController.text));
                      }
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InlineFlagsForm extends StatefulWidget {
  const _InlineFlagsForm({
    required this.token,
    required this.isLoading,
    required this.successNonce,
    required this.onSubmit,
  });

  final Token token;
  final bool isLoading;
  final int successNonce;
  final void Function({required bool isMintable, required bool isBurnable})
  onSubmit;

  @override
  State<_InlineFlagsForm> createState() => _InlineFlagsFormState();
}

class _InlineFlagsFormState extends State<_InlineFlagsForm> {
  late bool _isMintable;
  late bool _isBurnable;

  @override
  void initState() {
    super.initState();
    _isMintable = widget.token.isMintable;
    _isBurnable = widget.token.isBurnable;
  }

  @override
  void didUpdateWidget(covariant _InlineFlagsForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.token.isMintable != widget.token.isMintable ||
        oldWidget.token.isBurnable != widget.token.isBurnable ||
        oldWidget.successNonce != widget.successNonce) {
      _isMintable = widget.token.isMintable;
      _isBurnable = widget.token.isBurnable;
    }
  }

  Future<void> _handleUpdatePressed() async {
    if (widget.token.isMintable && !_isMintable) {
      final bool? confirmed = await showSyriusConfirmDialog(
        context: context,
        title: context.l10n.disableMintingPermanently,
        description: context.l10n.disableMintingForSymbolPermanent(
          widget.token.symbol,
        ),
        confirmLabel: context.l10n.disableMinting,
        destructive: true,
        barrierDismissible: false,
        leadingIcon: Icons.warning_amber_rounded,
        confirmKey: const Key('confirm_disable_minting_button'),
      );
      if (confirmed != true || !mounted) {
        return;
      }
    }
    widget.onSubmit(isMintable: _isMintable, isBurnable: _isBurnable);
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool canToggleMintable = widget.token.isMintable;
    final bool effectiveMintable = canToggleMintable && _isMintable;
    final bool hasChanges =
        effectiveMintable != widget.token.isMintable ||
        _isBurnable != widget.token.isBurnable;

    final String utilityValue = widget.token.isUtility
        ? context.l10n.yes.capitalize()
        : context.l10n.no.capitalize();

    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: tokens.surfaceSubtle,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: tokens.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                children: <Widget>[
                  _buildFlagToggle(
                    switchKey: const Key('token_flags_mintable_switch'),
                    tokens: tokens,
                    label: context.l10n.mintable,
                    value: effectiveMintable,
                    enabled: !widget.isLoading && canToggleMintable,
                    onChanged: (bool next) =>
                        setState(() => _isMintable = next),
                  ),
                  const SizedBox(width: 24),
                  _buildFlagToggle(
                    switchKey: const Key('token_flags_burnable_switch'),
                    tokens: tokens,
                    label: context.l10n.burnable,
                    value: _isBurnable,
                    enabled: !widget.isLoading,
                    onChanged: (bool next) =>
                        setState(() => _isBurnable = next),
                  ),
                  const SizedBox(width: 20),
                  SyriusStatusBadge(
                    label: '${context.l10n.utility}: $utilityValue',
                    tone: widget.token.isUtility
                        ? SyriusBadgeTone.warning
                        : SyriusBadgeTone.neutral,
                  ),
                  const Spacer(),
                  SyriusGradientButton(
                    key: const Key('token_flags_update_button'),
                    label: context.l10n.update,
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    isLoading: widget.isLoading,
                    onPressed: hasChanges && !widget.isLoading
                        ? () => unawaited(_handleUpdatePressed())
                        : null,
                  ),
                ],
              ),
              if (!canToggleMintable) ...<Widget>[
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    Icon(
                      Icons.lock_outline_rounded,
                      size: 13,
                      color: tokens.textMuted,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        context.l10n.mintingDisabledCannotBeReEnabled,
                        style: TextStyle(fontSize: 12, color: tokens.textMuted),
                      ),
                    ),
                  ],
                ),
              ] else if (!effectiveMintable) ...<Widget>[
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    Icon(
                      Icons.warning_amber_rounded,
                      size: 13,
                      color: tokens.warning,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        context.l10n.disablingMintingCannotBeUndone,
                        style: TextStyle(fontSize: 12, color: tokens.warning),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFlagToggle({
    required SyriusThemeTokens tokens,
    required String label,
    required bool value,
    required bool enabled,
    required ValueChanged<bool> onChanged,
    Key? switchKey,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Switch.adaptive(
          key: switchKey,
          value: value,
          activeTrackColor: tokens.znnGreen,
          onChanged: enabled ? onChanged : null,
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: TextStyle(
            fontSize: 13,
            color: enabled ? tokens.textPrimary : tokens.textMuted,
          ),
        ),
      ],
    );
  }
}
