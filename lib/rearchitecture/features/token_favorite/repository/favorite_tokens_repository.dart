import 'package:hive_ce/hive_ce.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/token_favorite/exceptions/favorite_tokens_exception.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Stores the token standards marked as favorites by the wallet.
abstract interface class FavoriteTokensRepository {
  /// Whether [tokenStandard] is currently a favorite.
  bool contains(TokenStandard tokenStandard);

  /// Adds [tokenStandard] to favorites if it is not already present.
  Future<void> add(TokenStandard tokenStandard);

  /// Removes [tokenStandard] from favorites if it is present.
  Future<void> remove(TokenStandard tokenStandard);
}

/// A Hive-backed [FavoriteTokensRepository] that lazily opens
/// [kFavoriteTokensBox] on demand.
final class HiveFavoriteTokensRepository implements FavoriteTokensRepository {
  /// Creates a repository using `favoriteTokensBox` or lazily opening
  /// [kFavoriteTokensBox] when needed.
  HiveFavoriteTokensRepository({Box<dynamic>? favoriteTokensBox})
    : this._(favoriteTokensBox);

  HiveFavoriteTokensRepository._(this._favoriteTokensBox);

  Box<dynamic>? _favoriteTokensBox;

  Box<dynamic>? _openBoxIfAvailable() {
    if (_favoriteTokensBox != null) {
      return _favoriteTokensBox;
    }
    if (Hive.isBoxOpen(kFavoriteTokensBox)) {
      return _favoriteTokensBox = Hive.box<dynamic>(kFavoriteTokensBox);
    }
    return null;
  }

  Future<Box<dynamic>> _ensureBoxOpen() async {
    final Box<dynamic>? existing = _openBoxIfAvailable();
    if (existing != null) {
      return existing;
    }
    return _favoriteTokensBox = await Hive.openBox<dynamic>(kFavoriteTokensBox);
  }

  @override
  bool contains(TokenStandard tokenStandard) {
    final Box<dynamic>? box = _openBoxIfAvailable();
    if (box == null) {
      return false;
    }
    return box.values.contains(tokenStandard.toString());
  }

  @override
  Future<void> add(TokenStandard tokenStandard) async {
    try {
      final Box<dynamic> box = await _ensureBoxOpen();
      if (box.values.contains(tokenStandard.toString())) {
        return;
      }

      await box.add(tokenStandard.toString());
    } on AddingToFavoriteTokensException {
      rethrow;
    } on Object catch (error, stackTrace) {
      Error.throwWithStackTrace(
        AddingToFavoriteTokensException(cause: error),
        stackTrace,
      );
    }
  }

  @override
  Future<void> remove(TokenStandard tokenStandard) async {
    try {
      final Box<dynamic> box = await _ensureBoxOpen();
      final int index = box.values.toList().indexOf(tokenStandard.toString());
      if (index == -1) {
        return;
      }

      await box.deleteAt(index);
    } on RemovingFromFavoriteTokensException {
      rethrow;
    } on Object catch (error, stackTrace) {
      Error.throwWithStackTrace(
        RemovingFromFavoriteTokensException(cause: error),
        stackTrace,
      );
    }
  }
}
