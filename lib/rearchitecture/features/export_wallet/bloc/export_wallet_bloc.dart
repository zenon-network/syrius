import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:ui' show Rect;

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:file_selector/file_selector.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/notifications/notifications.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

part 'export_wallet_event.dart';
part 'export_wallet_state.dart';

/// Exports an encrypted Seed Vault JSON file to a user-selected location on
/// desktop or via the OS share sheet (`share_plus`) on mobile.
class ExportWalletBloc extends Bloc<ExportWalletEvent, ExportWalletState> {
  /// Creates an [ExportWalletBloc].
  ExportWalletBloc({
    PlatformCapabilities? capabilities,
    Future<String?> Function({required String suggestedName})? pickSavePath,
    Future<void> Function({
      required String seed,
      required String password,
      required String filePath,
    })?
    saveKeyStore,
    Future<ShareResult> Function({
      required String filePath,
      required String suggestedName,
      Rect? sharePositionOrigin,
    })?
    shareKeyStore,
    Future<Directory> Function()? getTempDirectory,
    this._addNotification,
    this._reportError,
    DateTime Function()? now,
  }) : _capabilities = capabilities ?? platformCapabilities,
       _pickSavePath = pickSavePath ?? _defaultPickSavePath,
       _saveKeyStore = saveKeyStore ?? _defaultSaveKeyStore,
       _shareKeyStore = shareKeyStore ?? _defaultShareKeyStore,
       _getTempDirectory = getTempDirectory ?? getTemporaryDirectory,
       _now = now ?? DateTime.now,
       super(const ExportWalletInitial()) {
    on<ExportWalletRequested>(_onRequested);
  }

  static int _exportNonceCounter = 0;
  static final Random _nonceRandom = Random.secure();

  final PlatformCapabilities _capabilities;
  final Future<String?> Function({required String suggestedName}) _pickSavePath;
  final Future<void> Function({
    required String seed,
    required String password,
    required String filePath,
  })
  _saveKeyStore;
  final Future<ShareResult> Function({
    required String filePath,
    required String suggestedName,
    Rect? sharePositionOrigin,
  })
  _shareKeyStore;
  final Future<Directory> Function() _getTempDirectory;
  final Future<void> Function(WalletNotification notification)?
  _addNotification;
  final Future<void> Function(Object error, String title)? _reportError;
  final DateTime Function() _now;

  static Future<String?> _defaultPickSavePath({
    required String suggestedName,
  }) async {
    String? initialDirectory;
    if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
      initialDirectory = (await getApplicationDocumentsDirectory()).path;
    }
    final FileSaveLocation? location = await getSaveLocation(
      acceptedTypeGroups: <XTypeGroup>[
        const XTypeGroup(label: 'file', extensions: <String>['json']),
      ],
      initialDirectory: initialDirectory,
      suggestedName: suggestedName,
    );
    return location?.path;
  }

  static Future<void> _defaultSaveKeyStore({
    required String seed,
    required String password,
    required String filePath,
  }) async {
    final String dirPath = path.dirname(filePath);
    final String fileName = path.basename(filePath);
    await Isolate.run<void>(() async {
      final KeyStoreManager keyStoreManager = KeyStoreManager(
        walletPath: Directory(dirPath),
      );
      final KeyStore keyStore = KeyStore.fromMnemonic(seed);
      await keyStoreManager.saveKeyStore(keyStore, password, name: fileName);
    });
  }

  static Future<ShareResult> _defaultShareKeyStore({
    required String filePath,
    required String suggestedName,
    Rect? sharePositionOrigin,
  }) async {
    return await SharePlus.instance.share(
      ShareParams(
        files: <XFile>[
          XFile(filePath, mimeType: 'application/json', name: suggestedName),
        ],
        subject: suggestedName,
        sharePositionOrigin: sharePositionOrigin,
      ),
    );
  }

  FutureOr<void> _onRequested(
    ExportWalletRequested event,
    Emitter<ExportWalletState> emit,
  ) async {
    emit(const ExportWalletLoading());
    try {
      final String formattedTimestamp = FormatUtils.formatDate(
        _now().millisecondsSinceEpoch,
        dateFormat: 'yyyy-MM-dd-HHmm',
      );
      final String suggestedName =
          'zenon-syrius-wallet-backup-$formattedTimestamp.json';

      if (!_capabilities.supportsDesktopSaveDialog) {
        await _exportViaMobileShare(
          event: event,
          suggestedName: suggestedName,
          emit: emit,
        );
        return;
      }

      final String? selectedPath = await _pickSavePath(
        suggestedName: suggestedName,
      );
      if (selectedPath == null) {
        emit(const ExportWalletInitial());
        return;
      }

      await _saveKeyStore(
        seed: event.seed,
        password: event.password,
        filePath: selectedPath,
      );

      if (event.backupWalletFlow) {
        await _sendNotification(
          WalletNotification(
            title: event.successTitle,
            timestamp: _now().millisecondsSinceEpoch,
            details: event.successDetailsBuilder(selectedPath),
            type: NotificationType.paymentSent,
          ),
        );
      }

      emit(
        ExportWalletSuccess(
          savedPath: selectedPath,
          backupWalletFlow: event.backupWalletFlow,
        ),
      );
    } on Object catch (error, stackTrace) {
      addError(error, stackTrace);
      await _sendError(error, event.errorTitle);
      emit(ExportWalletFailure(error: error));
    }
  }

  Future<void> _exportViaMobileShare({
    required ExportWalletRequested event,
    required String suggestedName,
    required Emitter<ExportWalletState> emit,
  }) async {
    final Directory tempRoot = await _getTempDirectory();
    final Directory exportDir = Directory(
      path.join(tempRoot.path, 'syrius_export'),
    );
    cleanupStaleTempExports(exportDir: exportDir, now: _now());
    if (!exportDir.existsSync()) {
      exportDir.createSync(recursive: true);
    }
    final String tempFileName = _buildUniqueTempFileName(suggestedName);
    final File tempFile = File(path.join(exportDir.path, tempFileName));
    final Rect? shareOrigin =
        event.sharePositionOrigin ??
        (_capabilities.isIOS ? const Rect.fromLTWH(0, 0, 1, 1) : null);

    try {
      await _saveKeyStore(
        seed: event.seed,
        password: event.password,
        filePath: tempFile.path,
      );

      final ShareResult shareResult = await _shareKeyStore(
        filePath: tempFile.path,
        suggestedName: suggestedName,
        sharePositionOrigin: shareOrigin,
      );
      switch (shareResult.status) {
        case ShareResultStatus.dismissed:
          emit(const ExportWalletInitial());
          return;
        case ShareResultStatus.unavailable:
          throw StateError(
            'Unable to confirm wallet export: OS share sheet is unavailable.',
          );
        case ShareResultStatus.success:
          break;
      }

      if (event.backupWalletFlow) {
        await _sendNotification(
          WalletNotification(
            title: event.successTitle,
            timestamp: _now().millisecondsSinceEpoch,
            details: event.successDetailsBuilder(suggestedName),
            type: NotificationType.paymentSent,
          ),
        );
      }

      emit(
        ExportWalletSuccess(
          savedPath: suggestedName,
          backupWalletFlow: event.backupWalletFlow,
        ),
      );
    } finally {
      _cleanupTempFile(tempFile, exportDir: exportDir);
    }
  }

  String _buildUniqueTempFileName(String suggestedName) {
    final String baseName = path.basenameWithoutExtension(suggestedName);
    final String extension = path.extension(suggestedName);
    final int timestampMicros = _now().microsecondsSinceEpoch;
    final int counter = _exportNonceCounter++;
    final String randomHex = _nonceRandom
        .nextInt(1 << 32)
        .toRadixString(16)
        .padLeft(8, '0');
    return '$baseName-$timestampMicros-$counter-$randomHex$extension';
  }

  /// Best-effort sweep removing orphaned temporary seed vault files left in
  /// [exportDir] (for example, if the OS terminated the app mid-share).
  static int cleanupStaleTempExports({
    required Directory exportDir,
    DateTime? now,
    Duration maxAge = const Duration(hours: 1),
  }) {
    if (!exportDir.existsSync()) {
      return 0;
    }
    final DateTime reference = now ?? DateTime.now();
    int removed = 0;
    try {
      for (final FileSystemEntity entity in exportDir.listSync()) {
        if (entity is! File) {
          continue;
        }
        try {
          final DateTime modified = entity.lastModifiedSync();
          if (reference.difference(modified) >= maxAge) {
            entity.deleteSync();
            removed++;
          }
        } on Object {
          // Ignore races/permission issues on individual stale entries.
        }
      }
      if (exportDir.listSync().isEmpty) {
        exportDir.deleteSync();
      }
    } on Object {
      // Best-effort cleanup only.
    }
    return removed;
  }

  static void _cleanupTempFile(File tempFile, {required Directory exportDir}) {
    try {
      if (tempFile.existsSync()) {
        tempFile.deleteSync();
      }
    } on Object {
      // Best-effort cleanup of this export's temporary keystore file.
    }
    try {
      if (exportDir.existsSync() && exportDir.listSync().isEmpty) {
        exportDir.deleteSync();
      }
    } on Object {
      // Best-effort removal of empty temporary export directory.
    }
  }

  Future<void> _sendNotification(WalletNotification notification) async {
    if (_addNotification != null) {
      await _addNotification(notification);
      return;
    }
    await sl.get<NotificationsBloc>().addNotification(notification);
  }

  Future<void> _sendError(Object error, String title) async {
    if (_reportError != null) {
      await _reportError(error, title);
      return;
    }
    await NotificationUtils.sendNotificationError(error, title);
  }
}
