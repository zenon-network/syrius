import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/settings_display/model/display_settings_enums.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';

part 'settings_display_state.dart';

/// Manages persisting display preferences (theme mode, text scaling, locale).
class SettingsDisplayCubit extends Cubit<SettingsDisplayState> {
  /// Creates a [SettingsDisplayCubit].
  SettingsDisplayCubit({this._prefsService, this._reportError})
    : super(const SettingsDisplayState());

  final SharedPrefsService? _prefsService;
  final Future<void> Function(Object error, String title)? _reportError;

  SharedPrefsService get _prefs => _prefsService ?? sharedPrefsService!;

  /// Updates the selected [locale] in state.
  void selectLocale(LocaleType locale) {
    emit(state.copyWith(selectedLocale: locale));
  }

  /// Persists [themeMode] quietly when chosen (reporting persistence errors).
  Future<void> confirmThemeMode({
    required ThemeMode? themeMode,
    required String errorTitle,
    String? notificationTitle,
    String? notificationDetails,
  }) async {
    emit(state.copyWith(isSavingTheme: true));
    try {
      await _prefs.put(kThemeModeKey, themeMode.toString());
    } on Object catch (error, stackTrace) {
      if (isClosed) {
        return;
      }
      addError(error, stackTrace);
      await _sendError(error, errorTitle);
    } finally {
      if (!isClosed) {
        emit(state.copyWith(isSavingTheme: false));
      }
    }
  }

  /// Persists [textScaling] quietly when chosen (reporting persistence errors).
  Future<void> confirmTextScaling({
    required TextScaling? textScaling,
    required String errorTitle,
    String? notificationTitle,
    String? notificationDetails,
  }) async {
    emit(state.copyWith(isSavingTextScaling: true));
    try {
      await _prefs.put(kTextScalingKey, textScaling.toString());
    } on Object catch (error, stackTrace) {
      if (isClosed) {
        return;
      }
      addError(error, stackTrace);
      await _sendError(error, errorTitle);
    } finally {
      if (!isClosed) {
        emit(state.copyWith(isSavingTextScaling: false));
      }
    }
  }

  Future<void> _sendError(Object error, String title) async {
    if (_reportError != null) {
      await _reportError(error, title);
      return;
    }
    await NotificationUtils.sendNotificationError(error, title);
  }
}
