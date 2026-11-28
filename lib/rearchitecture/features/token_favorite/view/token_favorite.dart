import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/notifications/notifications.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/token_favorite/bloc/token_favorite_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/token_favorite/exceptions/favorite_tokens_exception.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/extensions/buildcontext_extension.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/syrius_theme_tokens.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notification_utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Displays a button that adds or removes a token from favorites.
class TokenFavorite extends StatelessWidget {
  /// Creates a [TokenFavorite].
  const TokenFavorite({
    required this._token,
    this._callback,
    super.key,
  });
  final Token _token;
  final VoidCallback? _callback;

  @override
  Widget build(BuildContext context) {
    return BlocProvider<TokenFavoriteBloc>(
      create: (_) => TokenFavoriteBloc(
        tokenStandard: _token.tokenStandard,
      ),
      child: _View(callback: _callback, token: _token),
    );
  }
}

class _View extends StatelessWidget {
  const _View({required this._token, this._callback});

  final VoidCallback? _callback;
  final Token _token;

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<TokenFavoriteBloc, TokenFavoriteState>(
      listener: _onTokenFavoriteStateChanged,
      builder: (BuildContext context, TokenFavoriteState state) =>
          switch (state) {
            TokenFavoriteLoading() => const SyriusLoadingWidget(size: 15),
            TokenFavoriteFavorited() => _buildRemoveButton(context),
            TokenFavoriteNotFavorited() => _buildAddButton(context),
            TokenFavoriteFailure(
              exception: AddingToFavoriteTokensException(),
            ) =>
              _buildAddButton(context),
            TokenFavoriteFailure(
              exception: RemovingFromFavoriteTokensException(),
            ) =>
              _buildRemoveButton(context),
          },
    );
  }

  Widget _buildAddButton(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return Tooltip(
      message: context.l10n.clickToAddToFavorites,
      child: IconButton(
        onPressed: () => context.read<TokenFavoriteBloc>().add(
          const TokenFavoriteAdded(),
        ),
        icon: Icon(
          Icons.star_border,
          color: tokens.textMuted,
        ),
      ),
    );
  }

  Widget _buildRemoveButton(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return Tooltip(
      message: context.l10n.clickToRemoveFromFavorites,
      child: IconButton(
        onPressed: () => context.read<TokenFavoriteBloc>().add(
          const TokenFavoriteRemoved(),
        ),
        icon: Icon(Icons.star, color: tokens.ztsMagenta),
      ),
    );
  }

  void _onTokenFavoriteStateChanged(
    BuildContext context,
    TokenFavoriteState state,
  ) {
    if (state is TokenFavoriteFavorited) {
      unawaited(_sendAddedNotification(context));
    } else if (state is TokenFavoriteNotFavorited) {
      unawaited(_sendRemovedNotification(context));
    } else if (state is TokenFavoriteFailure) {
      final String title = switch (state.exception) {
        AddingToFavoriteTokensException() =>
          context.l10n.errorAddingTokenToFavorites(_token.name),
        RemovingFromFavoriteTokensException() =>
          context.l10n.errorRemovingTokenFromFavorites(_token.name),
      };
      unawaited(
        NotificationUtils.sendNotificationError(
          state.exception,
          title,
        ),
      );
    }
  }

  Future<void> _sendAddedNotification(BuildContext context) async {
    await sl.get<NotificationsBloc>().addNotification(
      WalletNotification(
        title: context.l10n.tokenAddedToFavorites(_token.name),
        details: context.l10n.tokenSummary(
          _token.name,
          _token.symbol,
          _token.tokenStandard,
        ),
        timestamp: DateTime.now().millisecondsSinceEpoch,
        type: NotificationType.addedTokenFavourite,
      ),
    );
    _callback?.call();
  }

  Future<void> _sendRemovedNotification(BuildContext context) async {
    await sl.get<NotificationsBloc>().addNotification(
      WalletNotification(
        title: context.l10n.tokenRemovedFromFavorites(_token.name),
        details: context.l10n.tokenSummary(
          _token.name,
          _token.symbol,
          _token.tokenStandard,
        ),
        timestamp: DateTime.now().millisecondsSinceEpoch,
        type: NotificationType.addedTokenFavourite,
      ),
    );
    _callback?.call();
  }
}
