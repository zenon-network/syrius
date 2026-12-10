part of '../embedded_node_storage.dart';

typedef _PosixOpenNative =
    ffi.Int32 Function(ffi.Pointer<pkg_ffi.Utf8>, ffi.Int32, ffi.VarArgs<()>);
typedef _PosixOpenDart = int Function(ffi.Pointer<pkg_ffi.Utf8>, int);
typedef _PosixFlockNative = ffi.Int32 Function(ffi.Int32, ffi.Int32);
typedef _PosixFlockDart = int Function(int, int);
typedef _PosixCloseNative = ffi.Int32 Function(ffi.Int32);
typedef _PosixCloseDart = int Function(int);
typedef _PosixChmodMacNative =
    ffi.Int32 Function(ffi.Pointer<pkg_ffi.Utf8>, ffi.Uint16);
typedef _PosixChmodLinuxNative =
    ffi.Int32 Function(ffi.Pointer<pkg_ffi.Utf8>, ffi.Uint32);
typedef _PosixChmodDart = int Function(ffi.Pointer<pkg_ffi.Utf8>, int);
typedef _PosixErrnoLocationNative = ffi.Pointer<ffi.Int32> Function();
typedef _PosixErrnoLocationDart = ffi.Pointer<ffi.Int32> Function();

final class _PosixFileBindings {
  _PosixFileBindings._()
    : _open = _lib.lookupFunction<_PosixOpenNative, _PosixOpenDart>('open'),
      _flock = _lib.lookupFunction<_PosixFlockNative, _PosixFlockDart>('flock'),
      _close = _lib.lookupFunction<_PosixCloseNative, _PosixCloseDart>('close'),
      _chmod = Platform.isMacOS
          ? _lib.lookupFunction<_PosixChmodMacNative, _PosixChmodDart>('chmod')
          : _lib.lookupFunction<_PosixChmodLinuxNative, _PosixChmodDart>(
              'chmod',
            ),
      _errnoLocation = _lib
          .lookupFunction<_PosixErrnoLocationNative, _PosixErrnoLocationDart>(
            Platform.isMacOS ? '__error' : '__errno_location',
          );

  static final ffi.DynamicLibrary _lib = ffi.DynamicLibrary.process();
  static final _PosixFileBindings instance = _PosixFileBindings._();

  static const int oRdonly = 0;
  static const int oRdwr = 2;
  static const int lockEx = 2;
  static const int lockNb = 4;
  static const int lockUn = 8;
  static const int enoent = 2;
  static const int eintr = 4;
  static const int mode0600 = 0x180;
  static const int permissionMask = 0x1FF;

  final _PosixOpenDart _open;
  final _PosixFlockDart _flock;
  final _PosixCloseDart _close;
  final _PosixChmodDart _chmod;
  final _PosixErrnoLocationDart _errnoLocation;

  int get errno => _errnoLocation().value;

  int open(ffi.Pointer<pkg_ffi.Utf8> cPath, int flags) => _open(cPath, flags);

  int flock(int fd, int operation) => _flock(fd, operation);

  int close(int fd) => _close(fd);

  int chmod(ffi.Pointer<pkg_ffi.Utf8> cPath, int mode) => _chmod(cPath, mode);
}

final class _ExclusiveFileLock {
  _ExclusiveFileLock._([this._posixFd = -1, this._raf]);

  int _posixFd;
  RandomAccessFile? _raf;

  void release() {
    final RandomAccessFile? raf = _raf;
    _raf = null;
    if (raf != null) {
      try {
        raf.unlockSync();
      } on Object catch (_) {}
      try {
        raf.closeSync();
      } on Object catch (_) {}
    }

    final int fd = _posixFd;
    _posixFd = -1;
    if (fd >= 0) {
      final _PosixFileBindings posix = _PosixFileBindings.instance;
      try {
        posix.flock(fd, _PosixFileBindings.lockUn);
      } on Object catch (_) {}
      try {
        posix.close(fd);
      } on Object catch (_) {}
    }
  }
}

int _atomicWriteCounter = 0;

String _canonicalizePath(String rawPath) {
  final String normalized = path.normalize(File(rawPath).absolute.path);
  try {
    return path.normalize(File(normalized).resolveSymbolicLinksSync());
  } on FileSystemException {
    final List<String> trailing = <String>[];
    String current = normalized;
    while (true) {
      final FileSystemEntityType type = FileSystemEntity.typeSync(current);
      if (type != FileSystemEntityType.notFound) {
        try {
          final String resolvedBase = File(current).resolveSymbolicLinksSync();
          return path.normalize(
            path.joinAll(<String>[resolvedBase, ...trailing.reversed]),
          );
        } on FileSystemException {
          return normalized;
        }
      }
      final String parent = path.dirname(current);
      if (parent == current) {
        return normalized;
      }
      trailing.add(path.basename(current));
      current = parent;
    }
  }
}

Future<void> _wipeChainData(
  int chainId, {
  Directory? rootDir,
  int maxLockRetries = 10,
  Duration lockRetryDelay = const Duration(milliseconds: 100),
  bool Function(String lockFilePath)? lockProbe,
  FutureOr<void> Function(String chainDirPath)? onBeforeDelete,
}) async {
  _requireValidChainId(chainId);
  final Directory rootDirectory = rootDir ?? znnDefaultPaths.main;
  if (chainId == kChainIdDefaultValue) {
    final EmbeddedNodeExternalConfigInfo externalConfig =
        _inspectExternalConfig(rootDir: rootDirectory);
    final String? customDataPath = externalConfig.customDataPath;
    if (customDataPath != null && customDataPath.isNotEmpty) {
      throw LocalizedSyriusException(
        SyriusErrorCode.embeddedNodeCustomDataPathWipeBlocked,
        arguments: <String, Object>{'path': customDataPath},
      );
    }
  }
  if (chainId != kChainIdDefaultValue) {
    _requireRegularDirectoryOrMissing(
      path.join(rootDirectory.absolute.path, 'chains'),
    );
  }
  final String chainDirPath = EmbeddedNodeStorage.dataPathForChainId(
    chainId,
    rootDir: rootDirectory,
  );
  final FileSystemEntityType chainDirType = FileSystemEntity.typeSync(
    chainDirPath,
    followLinks: false,
  );
  if (chainDirType == FileSystemEntityType.notFound) {
    return;
  }
  if (chainDirType != FileSystemEntityType.directory) {
    throw LocalizedSyriusException(
      SyriusErrorCode.embeddedNodeDataPathInvalidType,
      arguments: <String, Object>{'path': chainDirPath},
    );
  }

  _validateAllowlistedEntriesBeforeWipe(chainDirPath);

  final String dotLockPath = path.join(chainDirPath, '.lock');
  if (lockProbe != null &&
      FileSystemEntity.typeSync(dotLockPath, followLinks: false) ==
          FileSystemEntityType.file &&
      lockProbe(dotLockPath)) {
    throw LocalizedSyriusException(
      SyriusErrorCode.embeddedNodeDataInUse,
      arguments: <String, Object>{'path': chainDirPath},
    );
  }

  final _ExclusiveFileLock? dirLock = _tryAcquireDirectoryLock(dotLockPath);
  if (dirLock == null) {
    throw LocalizedSyriusException(
      SyriusErrorCode.embeddedNodeDataInUse,
      arguments: <String, Object>{'path': chainDirPath},
    );
  }

  try {
    final bool Function(String) probe = lockProbe ?? _isFileExternallyLocked;
    for (final String lockPath in _collectSecondaryLockFiles(chainDirPath)) {
      if (probe(lockPath)) {
        throw LocalizedSyriusException(
          SyriusErrorCode.embeddedNodeDataInUse,
          arguments: <String, Object>{'path': chainDirPath},
        );
      }
    }

    if (onBeforeDelete != null) {
      await onBeforeDelete(chainDirPath);
    }

    for (final String dirName in EmbeddedNodeStorage.wipeableDirectories) {
      final String entryPath = path.join(chainDirPath, dirName);
      final FileSystemEntityType entryType = FileSystemEntity.typeSync(
        entryPath,
        followLinks: false,
      );
      if (entryType == FileSystemEntityType.notFound) {
        continue;
      }
      if (entryType == FileSystemEntityType.link) {
        throw LocalizedSyriusException(
          SyriusErrorCode.embeddedNodeSymlinkBlocked,
          arguments: <String, Object>{'path': entryPath},
        );
      }
      if (entryType != FileSystemEntityType.directory) {
        throw LocalizedSyriusException(
          SyriusErrorCode.embeddedNodeDataPathInvalidType,
          arguments: <String, Object>{'path': entryPath},
        );
      }
      await _retryOnLockError(
        () => _deleteDirectorySafely(Directory(entryPath)),
        maxRetries: maxLockRetries,
        delay: lockRetryDelay,
      );
    }

    for (final String fileName in EmbeddedNodeStorage.wipeableFiles) {
      final String entryPath = path.join(chainDirPath, fileName);
      final FileSystemEntityType entryType = FileSystemEntity.typeSync(
        entryPath,
        followLinks: false,
      );
      if (entryType == FileSystemEntityType.notFound) {
        continue;
      }
      if (entryType == FileSystemEntityType.link) {
        throw LocalizedSyriusException(
          SyriusErrorCode.embeddedNodeSymlinkBlocked,
          arguments: <String, Object>{'path': entryPath},
        );
      }
      if (entryType != FileSystemEntityType.file) {
        throw LocalizedSyriusException(
          SyriusErrorCode.embeddedNodeDataPathInvalidType,
          arguments: <String, Object>{'path': entryPath},
        );
      }
      await _retryOnLockError(
        () => File(entryPath).delete(),
        maxRetries: maxLockRetries,
        delay: lockRetryDelay,
      );
    }
  } finally {
    dirLock.release();
  }
}

int _calculateChainDataSizeBytes(int chainId, {Directory? rootDir}) {
  _requireValidChainId(chainId);
  final String chainDirPath = EmbeddedNodeStorage.dataPathForChainId(
    chainId,
    rootDir: rootDir,
  );
  if (FileSystemEntity.typeSync(chainDirPath, followLinks: false) !=
      FileSystemEntityType.directory) {
    return 0;
  }
  int totalBytes = 0;
  for (final String dirName in EmbeddedNodeStorage.wipeableDirectories) {
    final String entryPath = path.join(chainDirPath, dirName);
    if (FileSystemEntity.typeSync(entryPath, followLinks: false) ==
        FileSystemEntityType.directory) {
      totalBytes += _calculateDirectorySizeSafely(Directory(entryPath));
    }
  }
  for (final String fileName in EmbeddedNodeStorage.wipeableFiles) {
    final String entryPath = path.join(chainDirPath, fileName);
    if (FileSystemEntity.typeSync(entryPath, followLinks: false) ==
        FileSystemEntityType.file) {
      totalBytes += File(entryPath).lengthSync();
    }
  }
  return totalBytes;
}

void _requireRegularDirectoryOrMissing(String dirPath) {
  final FileSystemEntityType entityType = FileSystemEntity.typeSync(
    dirPath,
    followLinks: false,
  );
  if (entityType != FileSystemEntityType.notFound &&
      entityType != FileSystemEntityType.directory) {
    throw LocalizedSyriusException(
      SyriusErrorCode.embeddedNodeDataPathInvalidType,
      arguments: <String, Object>{'path': dirPath},
    );
  }
}

void _rejectSymlinkAtPath(String targetPath) {
  if (FileSystemEntity.typeSync(targetPath, followLinks: false) ==
      FileSystemEntityType.link) {
    throw LocalizedSyriusException(
      SyriusErrorCode.embeddedNodeSymlinkBlocked,
      arguments: <String, Object>{'path': targetPath},
    );
  }
}

void _deleteFileIfExists(String targetPath) {
  final FileSystemEntityType type = FileSystemEntity.typeSync(
    targetPath,
    followLinks: false,
  );
  if (type == FileSystemEntityType.link) {
    throw LocalizedSyriusException(
      SyriusErrorCode.embeddedNodeSymlinkBlocked,
      arguments: <String, Object>{'path': targetPath},
    );
  }
  if (type == FileSystemEntityType.file) {
    File(targetPath).deleteSync();
  }
}

void _chmodPosixOrThrow(String filePath, int mode) {
  final _PosixFileBindings posix = _PosixFileBindings.instance;
  final ffi.Pointer<pkg_ffi.Utf8> cPath = filePath.toNativeUtf8();
  try {
    int rc;
    do {
      rc = posix.chmod(cPath, mode);
    } while (rc != 0 && posix.errno == _PosixFileBindings.eintr);
    if (rc != 0) {
      final int err = posix.errno;
      throw FileSystemException(
        'Failed to set file permissions 0${mode.toRadixString(8)}',
        filePath,
        OSError('chmod failed', err),
      );
    }
  } finally {
    pkg_ffi.calloc.free(cPath);
  }
}

/// Atomically writes [bytes] to [targetPath] using an exclusive temporary
/// file in the same directory.
///
/// On POSIX (macOS/Linux), the newly created empty temp file is immediately
/// `chmod`-ed to `0600` BEFORE writing any bytes (zero secret leak window),
/// and if [preserveModeFromExisting] is provided (and non-zero), updated to
/// `preserveModeFromExisting & 0x1FF` immediately prior to atomic rename.
Future<File> _writeBytesAtomically(
  String targetPath,
  List<int> bytes, {
  int? preserveModeFromExisting,
}) async {
  final String dirPath = path.dirname(targetPath);
  final String baseName = path.basename(targetPath);
  final int seq = ++_atomicWriteCounter;
  final String tempPath = path.join(
    dirPath,
    '.$baseName.$pid.${DateTime.now().microsecondsSinceEpoch}.$seq.tmp',
  );
  final File tempFile = File(tempPath);
  try {
    tempFile.createSync(exclusive: true);
    if (Platform.isMacOS || Platform.isLinux) {
      _chmodPosixOrThrow(tempPath, _PosixFileBindings.mode0600);
    }
    await tempFile.writeAsBytes(bytes, flush: true);
    if (Platform.isMacOS || Platform.isLinux) {
      int finalMode = _PosixFileBindings.mode0600;
      if (preserveModeFromExisting != null) {
        final int masked =
            preserveModeFromExisting & _PosixFileBindings.permissionMask;
        if (masked != 0) {
          finalMode = masked;
        }
      }
      if (finalMode != _PosixFileBindings.mode0600) {
        _chmodPosixOrThrow(tempPath, finalMode);
      }
    }
    return await tempFile.rename(targetPath);
  } on Object {
    try {
      if (FileSystemEntity.typeSync(tempPath, followLinks: false) ==
          FileSystemEntityType.file) {
        await tempFile.delete();
      }
    } on Object catch (_) {}
    rethrow;
  }
}

void _validateAllowlistedEntriesBeforeWipe(String chainDirPath) {
  final String dotLockPath = path.join(chainDirPath, '.lock');
  final FileSystemEntityType dotLockType = FileSystemEntity.typeSync(
    dotLockPath,
    followLinks: false,
  );
  if (dotLockType == FileSystemEntityType.link) {
    throw LocalizedSyriusException(
      SyriusErrorCode.embeddedNodeSymlinkBlocked,
      arguments: <String, Object>{'path': dotLockPath},
    );
  }
  if (dotLockType != FileSystemEntityType.notFound &&
      dotLockType != FileSystemEntityType.file) {
    throw LocalizedSyriusException(
      SyriusErrorCode.embeddedNodeDataPathInvalidType,
      arguments: <String, Object>{'path': dotLockPath},
    );
  }

  for (final String dirName in EmbeddedNodeStorage.wipeableDirectories) {
    final String entryPath = path.join(chainDirPath, dirName);
    final FileSystemEntityType entryType = FileSystemEntity.typeSync(
      entryPath,
      followLinks: false,
    );
    if (entryType == FileSystemEntityType.notFound) {
      continue;
    }
    if (entryType == FileSystemEntityType.link) {
      throw LocalizedSyriusException(
        SyriusErrorCode.embeddedNodeSymlinkBlocked,
        arguments: <String, Object>{'path': entryPath},
      );
    }
    if (entryType != FileSystemEntityType.directory) {
      throw LocalizedSyriusException(
        SyriusErrorCode.embeddedNodeDataPathInvalidType,
        arguments: <String, Object>{'path': entryPath},
      );
    }
    _rejectNestedSymlinks(Directory(entryPath));
  }

  for (final String fileName in EmbeddedNodeStorage.wipeableFiles) {
    final String entryPath = path.join(chainDirPath, fileName);
    final FileSystemEntityType entryType = FileSystemEntity.typeSync(
      entryPath,
      followLinks: false,
    );
    if (entryType == FileSystemEntityType.notFound) {
      continue;
    }
    if (entryType == FileSystemEntityType.link) {
      throw LocalizedSyriusException(
        SyriusErrorCode.embeddedNodeSymlinkBlocked,
        arguments: <String, Object>{'path': entryPath},
      );
    }
    if (entryType != FileSystemEntityType.file) {
      throw LocalizedSyriusException(
        SyriusErrorCode.embeddedNodeDataPathInvalidType,
        arguments: <String, Object>{'path': entryPath},
      );
    }
  }
}

void _rejectNestedSymlinks(Directory directory) {
  for (final FileSystemEntity child in directory.listSync(followLinks: false)) {
    final FileSystemEntityType childType = FileSystemEntity.typeSync(
      child.path,
      followLinks: false,
    );
    if (childType == FileSystemEntityType.link) {
      throw LocalizedSyriusException(
        SyriusErrorCode.embeddedNodeSymlinkBlocked,
        arguments: <String, Object>{'path': child.path},
      );
    }
    if (childType == FileSystemEntityType.directory) {
      _rejectNestedSymlinks(Directory(child.path));
    }
  }
}

Future<void> _deleteDirectorySafely(Directory directory) async {
  final List<FileSystemEntity> children = directory.listSync(
    followLinks: false,
  );
  for (final FileSystemEntity child in children) {
    final FileSystemEntityType childType = FileSystemEntity.typeSync(
      child.path,
      followLinks: false,
    );
    if (childType == FileSystemEntityType.link) {
      throw LocalizedSyriusException(
        SyriusErrorCode.embeddedNodeSymlinkBlocked,
        arguments: <String, Object>{'path': child.path},
      );
    }
    if (childType == FileSystemEntityType.directory) {
      await _deleteDirectorySafely(Directory(child.path));
    } else if (childType == FileSystemEntityType.file) {
      await File(child.path).delete();
    } else if (childType != FileSystemEntityType.notFound) {
      throw LocalizedSyriusException(
        SyriusErrorCode.embeddedNodeDataPathInvalidType,
        arguments: <String, Object>{'path': child.path},
      );
    }
  }
  if (directory.existsSync() &&
      directory.listSync(followLinks: false).isEmpty) {
    await directory.delete();
  }
}

int _calculateDirectorySizeSafely(Directory directory) {
  int total = 0;
  for (final FileSystemEntity child in directory.listSync(followLinks: false)) {
    final FileSystemEntityType childType = FileSystemEntity.typeSync(
      child.path,
      followLinks: false,
    );
    if (childType == FileSystemEntityType.link) {
      continue;
    }
    if (childType == FileSystemEntityType.file) {
      total += File(child.path).lengthSync();
    } else if (childType == FileSystemEntityType.directory) {
      total += _calculateDirectorySizeSafely(Directory(child.path));
    }
  }
  return total;
}

_ExclusiveFileLock? _tryAcquireDirectoryLock(String dotLockPath) {
  final FileSystemEntityType initialType = FileSystemEntity.typeSync(
    dotLockPath,
    followLinks: false,
  );
  if (initialType == FileSystemEntityType.notFound) {
    try {
      File(dotLockPath).createSync(exclusive: true);
    } on FileSystemException {
      // Another process may have created `.lock` concurrently; re-verify
      // its entity type below before opening.
    }
  }

  final FileSystemEntityType currentType = FileSystemEntity.typeSync(
    dotLockPath,
    followLinks: false,
  );
  if (currentType == FileSystemEntityType.link) {
    throw LocalizedSyriusException(
      SyriusErrorCode.embeddedNodeSymlinkBlocked,
      arguments: <String, Object>{'path': dotLockPath},
    );
  }
  if (currentType != FileSystemEntityType.file) {
    throw LocalizedSyriusException(
      SyriusErrorCode.embeddedNodeDataPathInvalidType,
      arguments: <String, Object>{'path': dotLockPath},
    );
  }

  if (Platform.isMacOS || Platform.isLinux) {
    final _PosixFileBindings posix = _PosixFileBindings.instance;
    final ffi.Pointer<pkg_ffi.Utf8> cPath = dotLockPath.toNativeUtf8();
    int fd = -1;
    try {
      fd = posix.open(cPath, _PosixFileBindings.oRdwr);
      if (fd < 0) {
        fd = posix.open(cPath, _PosixFileBindings.oRdonly);
        if (fd < 0) {
          return null;
        }
      }

      int rc;
      do {
        rc = posix.flock(
          fd,
          _PosixFileBindings.lockEx | _PosixFileBindings.lockNb,
        );
      } while (rc != 0 && posix.errno == _PosixFileBindings.eintr);

      if (rc != 0) {
        posix.close(fd);
        fd = -1;
        return null;
      }
    } finally {
      pkg_ffi.calloc.free(cPath);
    }

    // On macOS (XNU), BSD flock(2) and fcntl(2) share a single vnode lock
    // table, so holding flock(fd, LOCK_EX) already blocks both flock and
    // fcntl callers (and calling raf.lockSync() on a second fd in this
    // process would self-conflict with EAGAIN). On Linux they are separate
    // tables, so acquire fcntl too.
    if (Platform.isMacOS) {
      return _ExclusiveFileLock._(fd);
    }

    RandomAccessFile? raf;
    try {
      raf = File(dotLockPath).openSync(mode: FileMode.append)..lockSync();
      return _ExclusiveFileLock._(fd, raf);
    } on FileSystemException catch (error) {
      _embeddedNodeStorageLogger.warning(
        'wipeChainData: failed to acquire fcntl lock on $dotLockPath: $error',
      );
      try {
        raf?.closeSync();
      } on Object catch (_) {}
      try {
        posix.flock(fd, _PosixFileBindings.lockUn);
      } on Object catch (_) {}
      try {
        posix.close(fd);
      } on Object catch (_) {}
      return null;
    }
  }

  if (Platform.isWindows) {
    RandomAccessFile? raf;
    try {
      raf = File(dotLockPath).openSync(mode: FileMode.append)..lockSync();
      return _ExclusiveFileLock._(-1, raf);
    } on FileSystemException catch (error) {
      _embeddedNodeStorageLogger.warning(
        'wipeChainData: failed to acquire exclusive lock on $dotLockPath: '
        '$error',
      );
      try {
        raf?.closeSync();
      } on Object catch (_) {}
      return null;
    }
  }

  return _ExclusiveFileLock._();
}

List<String> _collectSecondaryLockFiles(String chainDirPath) {
  final List<String> lockFiles = <String>[];

  void addIfRegularFile(String candidatePath) {
    if (FileSystemEntity.typeSync(candidatePath, followLinks: false) ==
        FileSystemEntityType.file) {
      lockFiles.add(candidatePath);
    }
  }

  addIfRegularFile(path.join(chainDirPath, 'LOCK'));

  for (final String dbDir in const <String>['nom', 'consensus', 'network']) {
    final String subDirPath = path.join(chainDirPath, dbDir);
    if (FileSystemEntity.typeSync(subDirPath, followLinks: false) ==
        FileSystemEntityType.directory) {
      addIfRegularFile(path.join(subDirPath, 'LOCK'));
      addIfRegularFile(path.join(subDirPath, '.lock'));
    }
  }

  final String logDirPath = path.join(chainDirPath, 'log');
  if (FileSystemEntity.typeSync(logDirPath, followLinks: false) ==
      FileSystemEntityType.directory) {
    for (final FileSystemEntity child in Directory(
      logDirPath,
    ).listSync(followLinks: false)) {
      if (FileSystemEntity.typeSync(child.path, followLinks: false) !=
          FileSystemEntityType.file) {
        continue;
      }
      final String baseName = path.basename(child.path);
      if (baseName == '.lock' ||
          baseName == 'LOCK' ||
          baseName.endsWith('.lock')) {
        lockFiles.add(child.path);
      }
    }
  }

  return lockFiles;
}

/// Probes whether [lockFilePath] is currently locked by another process
/// (such as a standalone `znnd` instance).
///
/// On macOS/Linux, probes BOTH BSD `flock(2)` (`LOCK_EX | LOCK_NB` — used by
/// `go-zenon`'s `fileutil.Flock` and `goleveldb`) and POSIX `fcntl` record
/// locks (`RandomAccessFile.lockSync(FileLock.exclusive)`). On Windows,
/// probes `LockFileEx` via `RandomAccessFile.lockSync(FileLock.exclusive)`.
bool _isFileExternallyLocked(String lockFilePath) {
  if (FileSystemEntity.typeSync(lockFilePath, followLinks: false) !=
      FileSystemEntityType.file) {
    return false;
  }

  if (Platform.isMacOS || Platform.isLinux) {
    if (_isPosixFlockHeld(lockFilePath)) {
      return true;
    }
    return _isDartFileLockHeld(lockFilePath);
  }

  if (Platform.isWindows) {
    return _isDartFileLockHeld(lockFilePath);
  }

  return false;
}

bool _isPosixFlockHeld(String lockFilePath) {
  final _PosixFileBindings posix = _PosixFileBindings.instance;
  final ffi.Pointer<pkg_ffi.Utf8> cPath = lockFilePath.toNativeUtf8();
  int fd = -1;
  try {
    fd = posix.open(cPath, _PosixFileBindings.oRdwr);
    if (fd < 0) {
      if (posix.errno == _PosixFileBindings.enoent) {
        return false;
      }
      fd = posix.open(cPath, _PosixFileBindings.oRdonly);
      if (fd < 0) {
        if (posix.errno == _PosixFileBindings.enoent) {
          return false;
        }
        return true;
      }
    }

    int rc;
    do {
      rc = posix.flock(
        fd,
        _PosixFileBindings.lockEx | _PosixFileBindings.lockNb,
      );
    } while (rc != 0 && posix.errno == _PosixFileBindings.eintr);

    if (rc != 0) {
      return true;
    }

    posix.flock(fd, _PosixFileBindings.lockUn);
    return false;
  } finally {
    if (fd >= 0) {
      posix.close(fd);
    }
    pkg_ffi.calloc.free(cPath);
  }
}

bool _isDartFileLockHeld(String lockFilePath) {
  RandomAccessFile? raf;
  try {
    raf = File(lockFilePath).openSync(mode: FileMode.append)
      ..lockSync()
      ..unlockSync();
    return false;
  } on FileSystemException catch (error) {
    if (FileSystemEntity.typeSync(lockFilePath, followLinks: false) ==
        FileSystemEntityType.notFound) {
      return false;
    }
    _embeddedNodeStorageLogger.warning(
      'wipeChainData: external lock detected on $lockFilePath: $error',
    );
    return true;
  } finally {
    try {
      raf?.closeSync();
    } on Object catch (_) {}
  }
}

Future<void> _retryOnLockError(
  Future<void> Function() action, {
  required int maxRetries,
  required Duration delay,
}) async {
  int attempt = 0;
  while (true) {
    try {
      await action();
      return;
    } on FileSystemException {
      if (attempt >= maxRetries) {
        rethrow;
      }
      attempt += 1;
      await Future<void>.delayed(delay);
    }
  }
}
