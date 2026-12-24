// Writes a file only this person can read, whole or not at all, in the way each system allows.
// Free of Flutter, since the relay host uses it too. The app's secrets go through lib/desktop/private_files.dart.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:meta/meta.dart';

import '../platform_info.dart';

typedef PrivateProcessSyncRunner = ProcessResult Function(String executable, List<String> arguments);
typedef PrivateProcessRunner = Future<ProcessResult> Function(String executable, List<String> arguments);
typedef PrivateFileStatSync = FileStat Function(String path);
typedef PrivateFileStat = Future<FileStat> Function(String path);
typedef PrivateEntityTypeSync = FileSystemEntityType Function(String path, {bool followLinks});
typedef PrivateEntityType = Future<FileSystemEntityType> Function(String path, {bool followLinks});

/// How this operating system restricts access to files holding local secrets.
enum PrivateAccessModel {
  /// Linux, macOS, and other POSIX systems: owner-only mode bits (`0700` directories, `0600` files) enforced and
  /// verified before secret content is written, after writing, and after atomic replacement.
  posix,

  /// Windows: NTFS ACLs (`icacls`, scoped to the current user's SID from `whoami /user`) enforced with inheritance
  /// disabled and verified before secret content is written, after writing, and after atomic replacement.
  windowsAcl,

  /// iOS: the per-app sandbox container governs access rather than POSIX `chmod` or Windows `icacls`; symlink
  /// rejection, exclusive temp files, type verification, and atomic replacement still apply.
  iosSandbox,
}

/// Thrown when private directory or file permissions or file types cannot be enforced and verified before writing or
/// committing secrets.
class PrivateFileException extends FileSystemException {
  const PrivateFileException(super.message, [super.path, super.osError]);
}

class _WindowsIdentity {
  const _WindowsIdentity({required this.account, required this.sid});

  final String account;
  final String sid;

  bool matchesPrincipal(String principal) {
    final normalized = principal.trim().toLowerCase();
    return normalized == account.toLowerCase() || normalized == sid.toLowerCase() || normalized == '*${sid.toLowerCase()}';
  }
}

class _WindowsAce {
  const _WindowsAce({required this.principal, required this.tokens});

  final String principal;
  final Set<String> tokens;
}

/// Pure-Dart private directory and atomic secret-file writer shared across Uplink, Uplink Admin, and Uplink Relay.
///
/// Guarantees:
/// - Rejects symlinks on target files, temporary paths, and secured directories (never follows links).
/// - Uses exclusively created sibling temporary files (`exclusive: true`) and never truncates or deletes a pre-existing
///   path that was not created by this operation.
/// - Enforces and verifies effective permissions (`0700`/`0600` on POSIX, owner-only non-inherited NTFS ACLs on
///   Windows) on the empty temporary file before writing any secret bytes, re-verifies type and permissions after
///   writing and after atomic rename, and preserves the previous target untouched on any failure.
/// - Preserves the iOS app-sandbox model (no `chmod`/`icacls`) while keeping exclusive temp files, symlink rejection,
///   type verification, and atomic replacement.
class PrivateFileWriter {
  const PrivateFileWriter({
    bool? isWindows,
    PrivateAccessModel? accessModel,
    PrivateProcessRunner? runProcess,
    PrivateProcessSyncRunner? runProcessSync,
    PrivateFileStat? stat,
    PrivateFileStatSync? statSync,
    PrivateEntityType? entityType,
    PrivateEntityTypeSync? entityTypeSync,
  }) : _isWindows = isWindows,
       _accessModel = accessModel,
       _runProcess = runProcess,
       _runProcessSync = runProcessSync,
       _stat = stat,
       _statSync = statSync,
       _entityType = entityType,
       _entityTypeSync = entityTypeSync;

  static const int dirMode = 0x1c0; // 0700 (rwx------)
  static const int fileMode = 0x180; // 0600 (rw-------)
  static const int _permMask = 0x1ff;
  static const int _maxTempAttempts = 16;

  static int _seq = 0;
  static final Random _rng = Random.secure();
  static final RegExp _whoamiCsvPattern = RegExp(r'^"([^"]+)","(S-\d+(?:-\d+)+)"$');
  static final RegExp _aceLinePattern = RegExp(r'^(.+?):((?:\([A-Za-z0-9,_]+\))+)$');
  static final RegExp _aceTokenGroupPattern = RegExp(r'\(([^)]+)\)');

  final bool? _isWindows;
  final PrivateAccessModel? _accessModel;
  final PrivateProcessRunner? _runProcess;
  final PrivateProcessSyncRunner? _runProcessSync;
  final PrivateFileStat? _stat;
  final PrivateFileStatSync? _statSync;
  final PrivateEntityType? _entityType;
  final PrivateEntityTypeSync? _entityTypeSync;

  PrivateAccessModel get accessModel {
    final explicit = _accessModel;
    if (explicit != null) return explicit;
    final win = _isWindows;
    if (win != null) return win ? PrivateAccessModel.windowsAcl : PrivateAccessModel.posix;
    return PrivateFiles.defaultAccessModel;
  }

  bool get isWindows => accessModel == PrivateAccessModel.windowsAcl;

  /// Ensures [dir] exists (and is not a symlink) and enforces and verifies owner-only access (`0700` on POSIX,
  /// owner-only non-inherited NTFS ACL on Windows).
  void ensurePrivateDirSync(Directory dir) {
    final identity = accessModel == PrivateAccessModel.windowsAcl ? _resolveWindowsIdentitySync(dir.path) : null;
    _ensurePrivateDirSync(dir, windowsIdentity: identity);
  }

  /// Asynchronous counterpart to [ensurePrivateDirSync].
  Future<void> ensurePrivateDir(Directory dir) async {
    final identity = accessModel == PrivateAccessModel.windowsAcl ? await _resolveWindowsIdentityAsync(dir.path) : null;
    await _ensurePrivateDirAsync(dir, windowsIdentity: identity);
  }

  /// Whether [dir] is there and not as [ensurePrivateDir] leaves it, or can't be told to be: looked at, never changed.
  Future<bool> isDirOpen(Directory dir) async {
    try {
      if (await _typeAsync(dir.path) == FileSystemEntityType.directory) {
        switch (accessModel) {
          case PrivateAccessModel.iosSandbox:
            return false;
          case PrivateAccessModel.posix:
            if (((await _statPathAsync(dir.path)).mode & _permMask) == dirMode) return false;
          case PrivateAccessModel.windowsAcl:
            await _verifyWindowsAclAsync(dir.path, await _resolveWindowsIdentityAsync(dir.path), isDirectory: true);
            return false;
        }
      }
    } catch (_) {}
    return _typeSync(dir.path) != FileSystemEntityType.notFound;
  }

  /// Writes [contents] to [file] atomically through an exclusively created sibling temporary file whose type and
  /// permissions are enforced and verified before secret bytes are written, after writing, and after replacement.
  void writePrivateFileSync(File file, String contents, {String? tempPath, bool secureParent = true}) {
    final model = accessModel;
    final identity = model == PrivateAccessModel.windowsAcl ? _resolveWindowsIdentitySync(file.path) : null;
    if (secureParent) {
      _ensurePrivateDirSync(file.parent, windowsIdentity: identity);
    } else {
      _ensureNonSymlinkDirSync(file.parent);
    }
    _requireTargetFileOrMissingSync(file.path);

    File? temp;
    var createdTemp = false;
    RandomAccessFile? raf;
    try {
      temp = _createExclusiveTempSync(file, tempPath);
      createdTemp = true;

      _enforceAndVerifyFileSync(temp.path, windowsIdentity: identity);

      _requireActualTypeSync(temp.path, FileSystemEntityType.file);
      raf = temp.openSync(mode: FileMode.writeOnlyAppend);
      if (raf.lengthSync() != 0) {
        throw PrivateFileException('Temporary file was modified before writing secrets', temp.path);
      }
      final bytes = utf8.encode(contents);
      if (bytes.isNotEmpty) raf.writeFromSync(bytes);
      raf.flushSync();
      raf.closeSync();
      raf = null;

      _verifyFileSync(temp.path, windowsIdentity: identity);
      _requireTargetFileOrMissingSync(file.path);

      temp.renameSync(file.path);
      createdTemp = false;

      _verifyFileSync(file.path, windowsIdentity: identity);
    } catch (_) {
      try {
        raf?.closeSync();
      } catch (_) {}
      if (createdTemp && temp != null) {
        _deleteOwnTempQuietSync(temp);
      }
      rethrow;
    }
  }

  /// Asynchronous counterpart to [writePrivateFileSync].
  Future<void> writePrivateFile(File file, String contents, {String? tempPath, bool secureParent = true}) async {
    final model = accessModel;
    final identity = model == PrivateAccessModel.windowsAcl ? await _resolveWindowsIdentityAsync(file.path) : null;
    if (secureParent) {
      await _ensurePrivateDirAsync(file.parent, windowsIdentity: identity);
    } else {
      await _ensureNonSymlinkDirAsync(file.parent);
    }
    await _requireTargetFileOrMissingAsync(file.path);

    File? temp;
    var createdTemp = false;
    RandomAccessFile? raf;
    try {
      temp = await _createExclusiveTempAsync(file, tempPath);
      createdTemp = true;

      await _enforceAndVerifyFileAsync(temp.path, windowsIdentity: identity);

      await _requireActualTypeAsync(temp.path, FileSystemEntityType.file);
      raf = await temp.open(mode: FileMode.writeOnlyAppend);
      if (await raf.length() != 0) {
        throw PrivateFileException('Temporary file was modified before writing secrets', temp.path);
      }
      final bytes = utf8.encode(contents);
      if (bytes.isNotEmpty) await raf.writeFrom(bytes);
      await raf.flush();
      await raf.close();
      raf = null;

      await _verifyFileAsync(temp.path, windowsIdentity: identity);
      await _requireTargetFileOrMissingAsync(file.path);

      await temp.rename(file.path);
      createdTemp = false;

      await _verifyFileAsync(file.path, windowsIdentity: identity);
    } catch (_) {
      try {
        await raf?.close();
      } catch (_) {}
      if (createdTemp && temp != null) {
        await _deleteOwnTempQuietAsync(temp);
      }
      rethrow;
    }
  }

  void _ensureNonSymlinkDirSync(Directory dir) {
    _requireDirOrMissingSync(dir.path);
    dir.createSync(recursive: true);
    _requireActualTypeSync(dir.path, FileSystemEntityType.directory);
  }

  Future<void> _ensureNonSymlinkDirAsync(Directory dir) async {
    await _requireDirOrMissingAsync(dir.path);
    await dir.create(recursive: true);
    await _requireActualTypeAsync(dir.path, FileSystemEntityType.directory);
  }

  void _ensurePrivateDirSync(Directory dir, {required _WindowsIdentity? windowsIdentity}) {
    _ensureNonSymlinkDirSync(dir);
    switch (accessModel) {
      case PrivateAccessModel.iosSandbox:
        return;
      case PrivateAccessModel.posix:
        final before = _statPathSync(dir.path);
        if (before.type == FileSystemEntityType.directory && (before.mode & _permMask) == dirMode) return;
        _runChmodSync('700', dir.path);
        _requireActualTypeSync(dir.path, FileSystemEntityType.directory);
        _verifyPosixMode(_statPathSync(dir.path), FileSystemEntityType.directory, dirMode, dir.path);
      case PrivateAccessModel.windowsAcl:
        _enforceWindowsAclSync(dir.path, windowsIdentity!, isDirectory: true, allowSkipIfValid: true);
        _requireActualTypeSync(dir.path, FileSystemEntityType.directory);
    }
  }

  Future<void> _ensurePrivateDirAsync(Directory dir, {required _WindowsIdentity? windowsIdentity}) async {
    await _ensureNonSymlinkDirAsync(dir);
    switch (accessModel) {
      case PrivateAccessModel.iosSandbox:
        return;
      case PrivateAccessModel.posix:
        final before = await _statPathAsync(dir.path);
        if (before.type == FileSystemEntityType.directory && (before.mode & _permMask) == dirMode) return;
        await _runChmodAsync('700', dir.path);
        await _requireActualTypeAsync(dir.path, FileSystemEntityType.directory);
        _verifyPosixMode(await _statPathAsync(dir.path), FileSystemEntityType.directory, dirMode, dir.path);
      case PrivateAccessModel.windowsAcl:
        await _enforceWindowsAclAsync(dir.path, windowsIdentity!, isDirectory: true, allowSkipIfValid: true);
        await _requireActualTypeAsync(dir.path, FileSystemEntityType.directory);
    }
  }

  void _enforceAndVerifyFileSync(String path, {required _WindowsIdentity? windowsIdentity}) {
    _requireActualTypeSync(path, FileSystemEntityType.file);
    switch (accessModel) {
      case PrivateAccessModel.iosSandbox:
        return;
      case PrivateAccessModel.posix:
        _runChmodSync('600', path);
        _verifyFileSync(path, windowsIdentity: null);
      case PrivateAccessModel.windowsAcl:
        _enforceWindowsAclSync(path, windowsIdentity!, isDirectory: false, allowSkipIfValid: false);
        _requireActualTypeSync(path, FileSystemEntityType.file);
    }
  }

  Future<void> _enforceAndVerifyFileAsync(String path, {required _WindowsIdentity? windowsIdentity}) async {
    await _requireActualTypeAsync(path, FileSystemEntityType.file);
    switch (accessModel) {
      case PrivateAccessModel.iosSandbox:
        return;
      case PrivateAccessModel.posix:
        await _runChmodAsync('600', path);
        await _verifyFileAsync(path, windowsIdentity: null);
      case PrivateAccessModel.windowsAcl:
        await _enforceWindowsAclAsync(path, windowsIdentity!, isDirectory: false, allowSkipIfValid: false);
        await _requireActualTypeAsync(path, FileSystemEntityType.file);
    }
  }

  void _verifyFileSync(String path, {required _WindowsIdentity? windowsIdentity}) {
    _requireActualTypeSync(path, FileSystemEntityType.file);
    switch (accessModel) {
      case PrivateAccessModel.iosSandbox:
        return;
      case PrivateAccessModel.posix:
        _verifyPosixMode(_statPathSync(path), FileSystemEntityType.file, fileMode, path);
      case PrivateAccessModel.windowsAcl:
        _verifyWindowsAclSync(path, windowsIdentity!, isDirectory: false);
    }
  }

  Future<void> _verifyFileAsync(String path, {required _WindowsIdentity? windowsIdentity}) async {
    await _requireActualTypeAsync(path, FileSystemEntityType.file);
    switch (accessModel) {
      case PrivateAccessModel.iosSandbox:
        return;
      case PrivateAccessModel.posix:
        _verifyPosixMode(await _statPathAsync(path), FileSystemEntityType.file, fileMode, path);
      case PrivateAccessModel.windowsAcl:
        await _verifyWindowsAclAsync(path, windowsIdentity!, isDirectory: false);
    }
  }

  static String _stripTrailingSeparators(String path) {
    var end = path.length;
    while (end > 1) {
      final last = path.codeUnitAt(end - 1);
      if (last != 0x2f && last != 0x5c) break;
      if (end == 3 && path.codeUnitAt(1) == 0x3a) break;
      end--;
    }
    return end == path.length ? path : path.substring(0, end);
  }

  FileSystemEntityType _typeSync(String path) {
    final normalized = _stripTrailingSeparators(path);
    final fn = _entityTypeSync;
    if (fn != null) return fn(normalized, followLinks: false);
    return FileSystemEntity.typeSync(normalized, followLinks: false);
  }

  Future<FileSystemEntityType> _typeAsync(String path) {
    final normalized = _stripTrailingSeparators(path);
    final fn = _entityType;
    if (fn != null) return fn(normalized, followLinks: false);
    return FileSystemEntity.type(normalized, followLinks: false);
  }

  void _requireDirOrMissingSync(String path) {
    final kind = _typeSync(path);
    if (kind == FileSystemEntityType.link) {
      throw PrivateFileException('Refusing symlink directory', path);
    }
    if (kind != FileSystemEntityType.notFound && kind != FileSystemEntityType.directory) {
      throw PrivateFileException('Expected directory but found $kind', path);
    }
  }

  Future<void> _requireDirOrMissingAsync(String path) async {
    final kind = await _typeAsync(path);
    if (kind == FileSystemEntityType.link) {
      throw PrivateFileException('Refusing symlink directory', path);
    }
    if (kind != FileSystemEntityType.notFound && kind != FileSystemEntityType.directory) {
      throw PrivateFileException('Expected directory but found $kind', path);
    }
  }

  void _requireTargetFileOrMissingSync(String path) {
    final kind = _typeSync(path);
    if (kind == FileSystemEntityType.link) {
      throw PrivateFileException('Refusing to overwrite symlink', path);
    }
    if (kind != FileSystemEntityType.notFound && kind != FileSystemEntityType.file) {
      throw PrivateFileException('Target is not a regular file ($kind)', path);
    }
  }

  Future<void> _requireTargetFileOrMissingAsync(String path) async {
    final kind = await _typeAsync(path);
    if (kind == FileSystemEntityType.link) {
      throw PrivateFileException('Refusing to overwrite symlink', path);
    }
    if (kind != FileSystemEntityType.notFound && kind != FileSystemEntityType.file) {
      throw PrivateFileException('Target is not a regular file ($kind)', path);
    }
  }

  void _requireActualTypeSync(String path, FileSystemEntityType expected) {
    final kind = _typeSync(path);
    if (kind == FileSystemEntityType.link) {
      throw PrivateFileException('Refusing symlink (expected $expected)', path);
    }
    if (kind != expected) {
      throw PrivateFileException('Expected $expected but found $kind', path);
    }
  }

  Future<void> _requireActualTypeAsync(String path, FileSystemEntityType expected) async {
    final kind = await _typeAsync(path);
    if (kind == FileSystemEntityType.link) {
      throw PrivateFileException('Refusing symlink (expected $expected)', path);
    }
    if (kind != expected) {
      throw PrivateFileException('Expected $expected but found $kind', path);
    }
  }

  static String _randomSuffix() {
    final a = _rng.nextInt(0x100000000).toRadixString(16).padLeft(8, '0');
    final b = _rng.nextInt(0x100000000).toRadixString(16).padLeft(8, '0');
    return '$a$b';
  }

  static bool _isAlreadyExistsError(FileSystemException e) {
    if (e is PathExistsException) return true;
    final code = e.osError?.errorCode;
    return code == 17 || code == 80 || code == 183;
  }

  File _createExclusiveTempSync(File target, String? explicitTempPath) {
    if (explicitTempPath != null) {
      if (_typeSync(explicitTempPath) != FileSystemEntityType.notFound) {
        throw PrivateFileException('Refusing to use pre-existing temporary path', explicitTempPath);
      }
      final candidate = File(explicitTempPath);
      try {
        candidate.createSync(exclusive: true);
      } on FileSystemException catch (e) {
        throw PrivateFileException('Failed to exclusively create temporary file: ${e.message}', explicitTempPath, e.osError);
      }
      return candidate;
    }
    for (var attempt = 0; attempt < _maxTempAttempts; attempt++) {
      final candidatePath = '${target.path}.$pid.${++_seq}.${_randomSuffix()}.tmp';
      if (_typeSync(candidatePath) != FileSystemEntityType.notFound) continue;
      final candidate = File(candidatePath);
      try {
        candidate.createSync(exclusive: true);
        return candidate;
      } on FileSystemException catch (e) {
        if (_isAlreadyExistsError(e) || _typeSync(candidatePath) != FileSystemEntityType.notFound) {
          continue;
        }
        throw PrivateFileException('Failed to exclusively create temporary file: ${e.message}', candidatePath, e.osError);
      }
    }
    throw PrivateFileException('Could not allocate an exclusive temporary file', target.path);
  }

  Future<File> _createExclusiveTempAsync(File target, String? explicitTempPath) async {
    if (explicitTempPath != null) {
      if (await _typeAsync(explicitTempPath) != FileSystemEntityType.notFound) {
        throw PrivateFileException('Refusing to use pre-existing temporary path', explicitTempPath);
      }
      final candidate = File(explicitTempPath);
      try {
        await candidate.create(exclusive: true);
      } on FileSystemException catch (e) {
        throw PrivateFileException('Failed to exclusively create temporary file: ${e.message}', explicitTempPath, e.osError);
      }
      return candidate;
    }
    for (var attempt = 0; attempt < _maxTempAttempts; attempt++) {
      final candidatePath = '${target.path}.$pid.${++_seq}.${_randomSuffix()}.tmp';
      if (await _typeAsync(candidatePath) != FileSystemEntityType.notFound) continue;
      final candidate = File(candidatePath);
      try {
        await candidate.create(exclusive: true);
        return candidate;
      } on FileSystemException catch (e) {
        if (_isAlreadyExistsError(e) || await _typeAsync(candidatePath) != FileSystemEntityType.notFound) {
          continue;
        }
        throw PrivateFileException('Failed to exclusively create temporary file: ${e.message}', candidatePath, e.osError);
      }
    }
    throw PrivateFileException('Could not allocate an exclusive temporary file', target.path);
  }

  void _deleteOwnTempQuietSync(File temp) {
    try {
      if (_typeSync(temp.path) == FileSystemEntityType.file) {
        temp.deleteSync();
      }
    } catch (_) {}
  }

  Future<void> _deleteOwnTempQuietAsync(File temp) async {
    try {
      if (await _typeAsync(temp.path) == FileSystemEntityType.file) {
        await temp.delete();
      }
    } catch (_) {}
  }

  FileStat _statPathSync(String path) => (_statSync ?? FileStat.statSync)(path);

  Future<FileStat> _statPathAsync(String path) => (_stat ?? FileStat.stat)(path);

  static String _octal(int mode) => '0${(mode & _permMask).toRadixString(8).padLeft(3, '0')}';

  static String _chmodExe({required bool hasOverride}) => hasOverride ? 'chmod' : (File('/bin/chmod').existsSync() ? '/bin/chmod' : 'chmod');

  static String _chmodPathArg(String path) => path.startsWith('-') ? './$path' : path;

  static String _windowsSystemExe(String name, {required bool hasOverride}) {
    if (hasOverride) return name;
    final root = PlatformInfo.environment['SystemRoot'] ?? PlatformInfo.environment['WINDIR'];
    if (root != null && root.isNotEmpty) {
      final sep = root.endsWith('\\') || root.endsWith('/') ? '' : '\\';
      final candidate = '$root${sep}System32\\$name.exe';
      if (File(candidate).existsSync()) return candidate;
    }
    return name;
  }

  ProcessResult _runSync(String executable, List<String> arguments, {required String contextPath, required String command}) {
    try {
      return (_runProcessSync ?? Process.runSync)(executable, arguments);
    } catch (e) {
      throw PrivateFileException('Failed to run $command: $e', contextPath);
    }
  }

  Future<ProcessResult> _runAsync(String executable, List<String> arguments, {required String contextPath, required String command}) async {
    try {
      return await (_runProcess ?? Process.run)(executable, arguments);
    } catch (e) {
      throw PrivateFileException('Failed to run $command: $e', contextPath);
    }
  }

  void _runChmodSync(String modeArg, String path) {
    final exe = _chmodExe(hasOverride: _runProcessSync != null);
    final res = _runSync(exe, [modeArg, _chmodPathArg(path)], contextPath: path, command: 'chmod $modeArg');
    if (res.exitCode != 0) {
      final err = '${res.stderr}'.trim();
      throw PrivateFileException('chmod $modeArg failed with exit code ${res.exitCode}${err.isEmpty ? '' : ': $err'}', path);
    }
  }

  Future<void> _runChmodAsync(String modeArg, String path) async {
    final exe = _chmodExe(hasOverride: _runProcess != null);
    final res = await _runAsync(exe, [modeArg, _chmodPathArg(path)], contextPath: path, command: 'chmod $modeArg');
    if (res.exitCode != 0) {
      final err = '${res.stderr}'.trim();
      throw PrivateFileException('chmod $modeArg failed with exit code ${res.exitCode}${err.isEmpty ? '' : ': $err'}', path);
    }
  }

  static void _verifyPosixMode(FileStat stat, FileSystemEntityType expectedType, int expectedMode, String path) {
    if (stat.type != expectedType) {
      throw PrivateFileException('Expected $expectedType but found ${stat.type}', path);
    }
    final actual = stat.mode & _permMask;
    if (actual != expectedMode) {
      throw PrivateFileException('Permissions verification failed: got ${_octal(actual)}, expected ${_octal(expectedMode)}', path);
    }
  }

  /// The account the app runs as, asked of `whoami` once a run: it can't change while the app runs, and asking for
  /// every secret written was one of the programs run on the UI thread per write (PR #2003's review). Only where the
  /// real processes are run; a test's own runner is asked each time.
  static _WindowsIdentity? _identityKept;

  _WindowsIdentity _resolveWindowsIdentitySync(String contextPath) {
    final real = _runProcessSync == null;
    if (real && _identityKept != null) return _identityKept!;
    final exe = _windowsSystemExe('whoami', hasOverride: _runProcessSync != null);
    final res = _runSync(exe, const ['/user', '/fo', 'csv', '/nh'], contextPath: contextPath, command: 'whoami /user');
    final id = _decodeWindowsIdentity(res, contextPath);
    if (real) _identityKept = id;
    return id;
  }

  Future<_WindowsIdentity> _resolveWindowsIdentityAsync(String contextPath) async {
    final real = _runProcess == null;
    if (real && _identityKept != null) return _identityKept!;
    final exe = _windowsSystemExe('whoami', hasOverride: _runProcess != null);
    final res = await _runAsync(exe, const ['/user', '/fo', 'csv', '/nh'], contextPath: contextPath, command: 'whoami /user');
    final id = _decodeWindowsIdentity(res, contextPath);
    if (real) _identityKept = id;
    return id;
  }

  static _WindowsIdentity _decodeWindowsIdentity(ProcessResult res, String contextPath) {
    if (res.exitCode != 0) {
      final err = '${res.stderr}'.trim();
      throw PrivateFileException('whoami /user failed with exit code ${res.exitCode}${err.isEmpty ? '' : ': $err'}', contextPath);
    }
    final identity = _parseWhoamiCsv('${res.stdout}');
    if (identity == null) {
      throw PrivateFileException('Could not parse current Windows user SID from whoami output', contextPath);
    }
    return identity;
  }

  static _WindowsIdentity? _parseWhoamiCsv(String stdout) {
    for (final raw in stdout.split(RegExp(r'\r?\n'))) {
      final line = raw.replaceFirst('\uFEFF', '').trim();
      if (line.isEmpty) continue;
      final match = _whoamiCsvPattern.firstMatch(line);
      if (match != null) {
        final account = match.group(1)!.trim();
        final sid = match.group(2)!.trim();
        if (account.isNotEmpty) return _WindowsIdentity(account: account, sid: sid);
      }
    }
    return null;
  }

  void _enforceWindowsAclSync(String path, _WindowsIdentity identity, {required bool isDirectory, required bool allowSkipIfValid}) {
    final exe = _windowsSystemExe('icacls', hasOverride: _runProcessSync != null);
    if (allowSkipIfValid) {
      try {
        final pre = _runSync(exe, [path], contextPath: path, command: 'icacls');
        if (pre.exitCode == 0 && _validateWindowsAces(_parseWindowsAclOutput('${pre.stdout}', path), identity, isDirectory: isDirectory) == null) {
          return;
        }
      } catch (_) {}
    }

    final grant = isDirectory ? '*${identity.sid}:(OI)(CI)(F)' : '*${identity.sid}:(F)';
    final setRes = _runSync(exe, [path, '/inheritance:r', '/grant:r', grant], contextPath: path, command: 'icacls /grant:r');
    if (setRes.exitCode != 0) {
      final err = '${setRes.stderr}'.trim();
      throw PrivateFileException('icacls ACL enforcement failed with exit code ${setRes.exitCode}${err.isEmpty ? '' : ': $err'}', path);
    }

    var queryRes = _runSync(exe, [path], contextPath: path, command: 'icacls');
    if (queryRes.exitCode != 0) {
      final err = '${queryRes.stderr}'.trim();
      throw PrivateFileException('icacls ACL query failed with exit code ${queryRes.exitCode}${err.isEmpty ? '' : ': $err'}', path);
    }

    var aces = _parseWindowsAclOutput('${queryRes.stdout}', path);
    final extraPrincipals = _extraPrincipals(aces, identity);
    if (extraPrincipals.isNotEmpty) {
      final removeArgs = <String>[
        path,
        for (final p in extraPrincipals) ...['/remove', p.startsWith('S-') ? '*$p' : p],
      ];
      final removeRes = _runSync(exe, removeArgs, contextPath: path, command: 'icacls /remove');
      if (removeRes.exitCode != 0) {
        final err = '${removeRes.stderr}'.trim();
        throw PrivateFileException('icacls /remove failed with exit code ${removeRes.exitCode}${err.isEmpty ? '' : ': $err'}', path);
      }
      queryRes = _runSync(exe, [path], contextPath: path, command: 'icacls');
      if (queryRes.exitCode != 0) {
        final err = '${queryRes.stderr}'.trim();
        throw PrivateFileException('icacls ACL verification query failed with exit code ${queryRes.exitCode}${err.isEmpty ? '' : ': $err'}', path);
      }
      aces = _parseWindowsAclOutput('${queryRes.stdout}', path);
    }

    final problem = _validateWindowsAces(aces, identity, isDirectory: isDirectory);
    if (problem != null) {
      throw PrivateFileException('Windows ACL verification failed: $problem', path);
    }
  }

  Future<void> _enforceWindowsAclAsync(String path, _WindowsIdentity identity, {required bool isDirectory, required bool allowSkipIfValid}) async {
    final exe = _windowsSystemExe('icacls', hasOverride: _runProcess != null);
    if (allowSkipIfValid) {
      try {
        final pre = await _runAsync(exe, [path], contextPath: path, command: 'icacls');
        if (pre.exitCode == 0 && _validateWindowsAces(_parseWindowsAclOutput('${pre.stdout}', path), identity, isDirectory: isDirectory) == null) {
          return;
        }
      } catch (_) {}
    }

    final grant = isDirectory ? '*${identity.sid}:(OI)(CI)(F)' : '*${identity.sid}:(F)';
    final setRes = await _runAsync(exe, [path, '/inheritance:r', '/grant:r', grant], contextPath: path, command: 'icacls /grant:r');
    if (setRes.exitCode != 0) {
      final err = '${setRes.stderr}'.trim();
      throw PrivateFileException('icacls ACL enforcement failed with exit code ${setRes.exitCode}${err.isEmpty ? '' : ': $err'}', path);
    }

    var queryRes = await _runAsync(exe, [path], contextPath: path, command: 'icacls');
    if (queryRes.exitCode != 0) {
      final err = '${queryRes.stderr}'.trim();
      throw PrivateFileException('icacls ACL query failed with exit code ${queryRes.exitCode}${err.isEmpty ? '' : ': $err'}', path);
    }

    var aces = _parseWindowsAclOutput('${queryRes.stdout}', path);
    final extraPrincipals = _extraPrincipals(aces, identity);
    if (extraPrincipals.isNotEmpty) {
      final removeArgs = <String>[
        path,
        for (final p in extraPrincipals) ...['/remove', p.startsWith('S-') ? '*$p' : p],
      ];
      final removeRes = await _runAsync(exe, removeArgs, contextPath: path, command: 'icacls /remove');
      if (removeRes.exitCode != 0) {
        final err = '${removeRes.stderr}'.trim();
        throw PrivateFileException('icacls /remove failed with exit code ${removeRes.exitCode}${err.isEmpty ? '' : ': $err'}', path);
      }
      queryRes = await _runAsync(exe, [path], contextPath: path, command: 'icacls');
      if (queryRes.exitCode != 0) {
        final err = '${queryRes.stderr}'.trim();
        throw PrivateFileException('icacls ACL verification query failed with exit code ${queryRes.exitCode}${err.isEmpty ? '' : ': $err'}', path);
      }
      aces = _parseWindowsAclOutput('${queryRes.stdout}', path);
    }

    final problem = _validateWindowsAces(aces, identity, isDirectory: isDirectory);
    if (problem != null) {
      throw PrivateFileException('Windows ACL verification failed: $problem', path);
    }
  }

  void _verifyWindowsAclSync(String path, _WindowsIdentity identity, {required bool isDirectory}) {
    final exe = _windowsSystemExe('icacls', hasOverride: _runProcessSync != null);
    final res = _runSync(exe, [path], contextPath: path, command: 'icacls');
    if (res.exitCode != 0) {
      final err = '${res.stderr}'.trim();
      throw PrivateFileException('icacls ACL verification failed with exit code ${res.exitCode}${err.isEmpty ? '' : ': $err'}', path);
    }
    final problem = _validateWindowsAces(_parseWindowsAclOutput('${res.stdout}', path), identity, isDirectory: isDirectory);
    if (problem != null) {
      throw PrivateFileException('Windows ACL verification failed: $problem', path);
    }
  }

  Future<void> _verifyWindowsAclAsync(String path, _WindowsIdentity identity, {required bool isDirectory}) async {
    final exe = _windowsSystemExe('icacls', hasOverride: _runProcess != null);
    final res = await _runAsync(exe, [path], contextPath: path, command: 'icacls');
    if (res.exitCode != 0) {
      final err = '${res.stderr}'.trim();
      throw PrivateFileException('icacls ACL verification failed with exit code ${res.exitCode}${err.isEmpty ? '' : ': $err'}', path);
    }
    final problem = _validateWindowsAces(_parseWindowsAclOutput('${res.stdout}', path), identity, isDirectory: isDirectory);
    if (problem != null) {
      throw PrivateFileException('Windows ACL verification failed: $problem', path);
    }
  }

  static List<String> _extraPrincipals(List<_WindowsAce>? aces, _WindowsIdentity identity) {
    if (aces == null || aces.isEmpty) return const [];
    final seen = <String>{};
    final out = <String>[];
    for (final ace in aces) {
      if (identity.matchesPrincipal(ace.principal)) continue;
      final key = ace.principal.toLowerCase();
      if (seen.add(key)) out.add(ace.principal);
    }
    return out;
  }

  /// Whether icacls' echo of a path is [path]: the same, or the same wherever [path] is ASCII. icacls writes in the
  /// console's OEM code page and its output is read in the ANSI one, so a profile like `C:\\Users\\José` comes back
  /// with other characters where the non-ASCII ones were, one for one in both single-byte pages (PR #2003's review).
  static bool _samePathText(String echoed, String path) {
    if (echoed == path) return true;
    if (echoed.length != path.length) return false;
    for (var i = 0; i < path.length; i++) {
      final c = path.codeUnitAt(i), e = echoed.codeUnitAt(i);
      if (c > 0x7f || e > 0x7f) continue;
      if (c != e) return false;
    }
    return true;
  }

  static String? _stripIcaclsPathPrefix(String line, String path) {
    final trimmedPath = _stripTrailingSeparators(path);
    for (final candidate in [path, if (trimmedPath != path) trimmedPath]) {
      if (line.length <= candidate.length) continue;
      final normLine = line.substring(0, candidate.length).replaceAll('/', '\\').toLowerCase();
      final normCand = candidate.replaceAll('/', '\\').toLowerCase();
      if (!_samePathText(normLine, normCand)) continue;
      final next = line[candidate.length];
      if (next != ' ' && next != '\t') continue;
      return line.substring(candidate.length).trim();
    }
    return null;
  }

  static List<_WindowsAce>? _parseWindowsAclOutput(String stdout, String targetPath) {
    final lines = stdout.split(RegExp(r'\r?\n'));
    var index = 0;
    while (index < lines.length && lines[index].trim().isEmpty) {
      index++;
    }
    if (index >= lines.length) return null;

    final firstEntry = _stripIcaclsPathPrefix(lines[index], targetPath);
    if (firstEntry == null || firstEntry.isEmpty) return null;

    final rawEntries = <String>[firstEntry];
    for (index++; index < lines.length; index++) {
      final trimmed = lines[index].trim();
      if (trimmed.isEmpty) break;
      rawEntries.add(trimmed);
    }

    final aces = <_WindowsAce>[];
    for (final entry in rawEntries) {
      final match = _aceLinePattern.firstMatch(entry);
      if (match == null) return null;
      final principal = match.group(1)!.trim();
      if (principal.isEmpty) return null;
      final flagsRaw = match.group(2)!;
      final tokens = <String>{};
      for (final group in _aceTokenGroupPattern.allMatches(flagsRaw)) {
        for (final part in group.group(1)!.split(',')) {
          final token = part.trim().toUpperCase();
          if (token.isNotEmpty) tokens.add(token);
        }
      }
      if (tokens.isEmpty) return null;
      aces.add(_WindowsAce(principal: principal, tokens: tokens));
    }
    return aces;
  }

  static String? _validateWindowsAces(List<_WindowsAce>? aces, _WindowsIdentity identity, {required bool isDirectory}) {
    if (aces == null || aces.isEmpty) {
      return 'ACL output could not be parsed or contained no ACEs';
    }
    var hasDirectOwnerFull = false;
    var hasOi = false;
    var hasCi = false;
    for (final ace in aces) {
      if (ace.tokens.contains('I')) {
        return 'inherited ACE present for ${ace.principal}';
      }
      if (ace.tokens.contains('DENY') || ace.tokens.contains('N')) {
        return 'deny or no-access ACE present for ${ace.principal}';
      }
      if (!identity.matchesPrincipal(ace.principal)) {
        return 'unauthorized principal ${ace.principal}';
      }
      if (ace.tokens.contains('F')) {
        if (!ace.tokens.contains('IO')) hasDirectOwnerFull = true;
        if (ace.tokens.contains('OI')) hasOi = true;
        if (ace.tokens.contains('CI')) hasCi = true;
      }
    }
    if (!hasDirectOwnerFull) {
      return 'owner full-control ACE missing';
    }
    if (isDirectory && (!hasOi || !hasCi)) {
      return 'directory owner ACE missing (OI)(CI) inheritance flags';
    }
    return null;
  }
}

/// Static facade over [PrivateFileWriter] for secrets written where only this account on the computer may read them:
/// an identity's key, an account's words or password key, the pairing's key, the app lock's record, wherever the
/// Keychain doesn't hold them (Windows, Linux, a build signed for one Mac alone).
class PrivateFiles {
  static const int dirMode = PrivateFileWriter.dirMode;
  static const int fileMode = PrivateFileWriter.fileMode;

  static PrivateAccessModel get defaultAccessModel {
    if (PlatformInfo.isWindows) return PrivateAccessModel.windowsAcl;
    if (PlatformInfo.isIOS) return PrivateAccessModel.iosSandbox;
    return PrivateAccessModel.posix;
  }

  static PrivateAccessModel get accessModel => accessModelOverride ?? defaultAccessModel;

  @visibleForTesting
  static PrivateAccessModel? accessModelOverride;

  @visibleForTesting
  static PrivateProcessSyncRunner? chmodSyncOverride;

  @visibleForTesting
  static PrivateProcessRunner? chmodAsyncOverride;

  @visibleForTesting
  static PrivateProcessSyncRunner? processSyncOverride;

  @visibleForTesting
  static PrivateProcessRunner? processAsyncOverride;

  @visibleForTesting
  static PrivateFileStatSync? statSyncOverride;

  @visibleForTesting
  static PrivateFileStat? statAsyncOverride;

  @visibleForTesting
  static PrivateEntityTypeSync? entityTypeSyncOverride;

  @visibleForTesting
  static PrivateEntityType? entityTypeAsyncOverride;

  @visibleForTesting
  static void resetOverrides() {
    accessModelOverride = null;
    chmodSyncOverride = null;
    chmodAsyncOverride = null;
    processSyncOverride = null;
    processAsyncOverride = null;
    statSyncOverride = null;
    statAsyncOverride = null;
    entityTypeSyncOverride = null;
    entityTypeAsyncOverride = null;
  }

  static PrivateFileWriter _writer() {
    final model = accessModel;
    return PrivateFileWriter(
      accessModel: model,
      runProcessSync: model == PrivateAccessModel.posix ? (chmodSyncOverride ?? processSyncOverride) : processSyncOverride,
      runProcess: model == PrivateAccessModel.posix ? (chmodAsyncOverride ?? processAsyncOverride) : processAsyncOverride,
      statSync: statSyncOverride,
      stat: statAsyncOverride,
      entityTypeSync: entityTypeSyncOverride,
      entityType: entityTypeAsyncOverride,
    );
  }

  /// Ensures [dir] exists (and is not a symlink) and enforces and verifies owner-only access.
  static void closeDirSync(Directory dir) => _writer().ensurePrivateDirSync(dir);

  /// Asynchronous counterpart to [closeDirSync].
  static Future<void> closeDir(Directory dir) => _writer().ensurePrivateDir(dir);

  /// Whether [dir] is there and not closed to others, or can't be told to be: looked at, never changed.
  static Future<bool> dirOpen(Directory dir) => _writer().isDirOpen(dir);

  /// Writes [text] to [file] atomically through an exclusively created temporary file whose type and permissions are
  /// enforced and verified before secret bytes are written, after writing, and after replacement.
  static void writeSync(File file, String text, {String? tempPath, bool closeParent = true}) =>
      _writer().writePrivateFileSync(file, text, tempPath: tempPath, secureParent: closeParent);

  /// Asynchronous counterpart to [writeSync].
  static Future<void> write(File file, String text, {String? tempPath, bool closeParent = true}) =>
      _writer().writePrivateFile(file, text, tempPath: tempPath, secureParent: closeParent);
}
