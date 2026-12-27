// Writes a file only this person can read, whole or not at all, in the way each system allows.
// Free of Flutter, since the relay host uses it too. The app's secrets go through lib/desktop/private_files.dart.
import 'dart:convert';
import 'dart:io';

import 'package:meta/meta.dart';
import 'package:uplink_core/uplink_core.dart' as core;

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

/// Platform adapter for the private directory and atomic secret-file writer shared across Uplink, Uplink Admin, and Uplink Relay.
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
  static int _seq = 0;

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
  void ensurePrivateDirSync(Directory dir) => _applySync(dir);

  Future<void> ensurePrivateDir(Directory dir) => _applyAsync(dir);

  Future<bool> isDirOpen(Directory dir) async {
    try {
      if (await _typeAsync(dir.path) == FileSystemEntityType.directory) {
        switch (accessModel) {
          case PrivateAccessModel.iosSandbox:
            return false;
          case PrivateAccessModel.posix:
            if (core.privateMode((await _statPathAsync(dir.path)).mode, true) == null) return false;
          case PrivateAccessModel.windowsAcl:
            await _aclAsync(dir.path, await _resolveWindowsIdentityAsync(dir.path), folder: true, enforce: false);
            return false;
        }
      }
    } catch (_) {}
    return _typeSync(dir.path) != FileSystemEntityType.notFound;
  }

  void writePrivateFileSync(File file, String contents, {String? tempPath, bool secureParent = true}) =>
      _applySync(file.parent, file: file, contents: contents, tempPath: tempPath, secureParent: secureParent);

  Future<void> writePrivateFile(File file, String contents, {String? tempPath, bool secureParent = true}) =>
      _applyAsync(file.parent, file: file, contents: contents, tempPath: tempPath, secureParent: secureParent);

  List<core.PrivateFileOp> _operations(File? file, bool secureParent) => core.privateOperations(
    windows: isWindows, sandbox: accessModel == PrivateAccessModel.iosSandbox, write: file != null, secureParent: secureParent,
  );

  void _applySync(Directory dir, {File? file, String? contents, String? tempPath, bool secureParent = true}) {
    core.PrivateOwner? owner;
    File? temp;
    RandomAccessFile? handle;
    try {
      for (final op in _operations(file, secureParent)) {
        final path = temp?.path ?? file?.path ?? dir.path;
        switch (op) {
          case core.PrivateFileOp.owner:
            owner = _resolveWindowsIdentitySync(path);
          case core.PrivateFileOp.checkParent:
            _require(dir.path, _typeSync(dir.path), FileSystemEntityType.directory, allowMissing: true);
          case core.PrivateFileOp.createParent:
            dir.createSync(recursive: true);
          case core.PrivateFileOp.checkDirectory:
            _require(dir.path, _typeSync(dir.path), FileSystemEntityType.directory);
          case core.PrivateFileOp.secureDirectory:
            final before = _statPathSync(dir.path);
            if (before.type == FileSystemEntityType.directory && core.privateMode(before.mode, true) == null) break;
            _runChmodSync('700', dir.path);
            _require(dir.path, _typeSync(dir.path), FileSystemEntityType.directory);
            _verifyPosixMode(_statPathSync(dir.path), FileSystemEntityType.directory, dir.path);
          case core.PrivateFileOp.secureDirectoryAcl:
            _aclSync(dir.path, owner!, folder: true, enforce: true);
          case core.PrivateFileOp.checkTarget:
            _require(file!.path, _typeSync(file.path), FileSystemEntityType.file, allowMissing: true);
          case core.PrivateFileOp.createTemp:
            temp = _createExclusiveTempSync(file!, tempPath);
          case core.PrivateFileOp.checkFile:
            _require(path, _typeSync(path), FileSystemEntityType.file);
          case core.PrivateFileOp.chmod:
            _runChmodSync('600', path);
          case core.PrivateFileOp.checkMode:
            _verifyPosixMode(_statPathSync(path), FileSystemEntityType.file, path);
          case core.PrivateFileOp.secureAcl:
          case core.PrivateFileOp.checkAcl:
            _aclSync(path, owner!, folder: false, enforce: op == core.PrivateFileOp.secureAcl);
          case core.PrivateFileOp.writeEmpty:
            handle = temp!.openSync(mode: FileMode.writeOnlyAppend);
            if (handle.lengthSync() != 0) throw PrivateFileException('Temporary file was modified before writing secrets', path);
            final bytes = utf8.encode(contents!);
            if (bytes.isNotEmpty) handle.writeFromSync(bytes);
            handle.flushSync();
            handle.closeSync();
            handle = null;
          case core.PrivateFileOp.replace:
            temp!.renameSync(file!.path);
            temp = null;
        }
      }
    } finally {
      try {
        handle?.closeSync();
      } catch (_) {}
      if (temp != null) _deleteOwnTempQuietSync(temp);
    }
  }

  Future<void> _applyAsync(Directory dir, {File? file, String? contents, String? tempPath, bool secureParent = true}) async {
    core.PrivateOwner? owner;
    File? temp;
    RandomAccessFile? handle;
    try {
      for (final op in _operations(file, secureParent)) {
        final path = temp?.path ?? file?.path ?? dir.path;
        switch (op) {
          case core.PrivateFileOp.owner:
            owner = await _resolveWindowsIdentityAsync(path);
          case core.PrivateFileOp.checkParent:
            _require(dir.path, await _typeAsync(dir.path), FileSystemEntityType.directory, allowMissing: true);
          case core.PrivateFileOp.createParent:
            await dir.create(recursive: true);
          case core.PrivateFileOp.checkDirectory:
            _require(dir.path, await _typeAsync(dir.path), FileSystemEntityType.directory);
          case core.PrivateFileOp.secureDirectory:
            final before = await _statPathAsync(dir.path);
            if (before.type == FileSystemEntityType.directory && core.privateMode(before.mode, true) == null) break;
            await _runChmodAsync('700', dir.path);
            _require(dir.path, await _typeAsync(dir.path), FileSystemEntityType.directory);
            _verifyPosixMode(await _statPathAsync(dir.path), FileSystemEntityType.directory, dir.path);
          case core.PrivateFileOp.secureDirectoryAcl:
            await _aclAsync(dir.path, owner!, folder: true, enforce: true);
          case core.PrivateFileOp.checkTarget:
            _require(file!.path, await _typeAsync(file.path), FileSystemEntityType.file, allowMissing: true);
          case core.PrivateFileOp.createTemp:
            temp = await _createExclusiveTempAsync(file!, tempPath);
          case core.PrivateFileOp.checkFile:
            _require(path, await _typeAsync(path), FileSystemEntityType.file);
          case core.PrivateFileOp.chmod:
            await _runChmodAsync('600', path);
          case core.PrivateFileOp.checkMode:
            _verifyPosixMode(await _statPathAsync(path), FileSystemEntityType.file, path);
          case core.PrivateFileOp.secureAcl:
          case core.PrivateFileOp.checkAcl:
            await _aclAsync(path, owner!, folder: false, enforce: op == core.PrivateFileOp.secureAcl);
          case core.PrivateFileOp.writeEmpty:
            handle = await temp!.open(mode: FileMode.writeOnlyAppend);
            if (await handle.length() != 0) throw PrivateFileException('Temporary file was modified before writing secrets', path);
            final bytes = utf8.encode(contents!);
            if (bytes.isNotEmpty) await handle.writeFrom(bytes);
            await handle.flush();
            await handle.close();
            handle = null;
          case core.PrivateFileOp.replace:
            await temp!.rename(file!.path);
            temp = null;
        }
      }
    } finally {
      try {
        await handle?.close();
      } catch (_) {}
      if (temp != null) await _deleteOwnTempQuietAsync(temp);
    }
  }

  FileSystemEntityType _typeSync(String path) {
    final normalized = core.privatePath(path);
    final fn = _entityTypeSync;
    if (fn != null) return fn(normalized, followLinks: false);
    return FileSystemEntity.typeSync(normalized, followLinks: false);
  }

  Future<FileSystemEntityType> _typeAsync(String path) {
    final normalized = core.privatePath(path);
    final fn = _entityType;
    if (fn != null) return fn(normalized, followLinks: false);
    return FileSystemEntity.type(normalized, followLinks: false);
  }

  static void _require(String path, FileSystemEntityType kind, FileSystemEntityType expected, {bool allowMissing = false}) {
    final issue = core.privateType(
      actual: kind.toString(), expected: expected.toString(), allowMissing: allowMissing,
      symlink: kind == FileSystemEntityType.link, missing: kind == FileSystemEntityType.notFound,
      directory: expected == FileSystemEntityType.directory,
    );
    if (issue != null) throw PrivateFileException(issue, path);
  }

  static bool _isAlreadyExistsError(FileSystemException e) => core.privateCollision(e is PathExistsException, e.osError?.errorCode);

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
    for (var attempt = 0;; attempt++) {
      final candidatePath = core.privateTemp(path: target.path, process: pid, sequence: ++_seq, attempt: attempt);
      if (candidatePath == null) break;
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
    for (var attempt = 0;; attempt++) {
      final candidatePath = core.privateTemp(path: target.path, process: pid, sequence: ++_seq, attempt: attempt);
      if (candidatePath == null) break;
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

  static String _chmodExe({required bool hasOverride}) => hasOverride ? 'chmod' : (File('/bin/chmod').existsSync() ? '/bin/chmod' : 'chmod');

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
    final res = _runSync(exe, [modeArg, core.privateChmodArg(path)], contextPath: path, command: 'chmod $modeArg');
    if (res.exitCode != 0) {
      final err = '${res.stderr}'.trim();
      throw PrivateFileException('chmod $modeArg failed with exit code ${res.exitCode}${err.isEmpty ? '' : ': $err'}', path);
    }
  }

  Future<void> _runChmodAsync(String modeArg, String path) async {
    final exe = _chmodExe(hasOverride: _runProcess != null);
    final res = await _runAsync(exe, [modeArg, core.privateChmodArg(path)], contextPath: path, command: 'chmod $modeArg');
    if (res.exitCode != 0) {
      final err = '${res.stderr}'.trim();
      throw PrivateFileException('chmod $modeArg failed with exit code ${res.exitCode}${err.isEmpty ? '' : ': $err'}', path);
    }
  }

  static void _verifyPosixMode(FileStat stat, FileSystemEntityType expectedType, String path) {
    _require(path, stat.type, expectedType);
    final issue = core.privateMode(stat.mode, expectedType == FileSystemEntityType.directory);
    if (issue != null) throw PrivateFileException(issue, path);
  }

  /// The account the app runs as, asked of `whoami` once a run: it can't change while the app runs, and asking for
  /// every secret written was one of the programs run on the UI thread per write (PR #2003's review). Only where the
  /// real processes are run; a test's own runner is asked each time.
  static core.PrivateOwner? _identityKept;

  core.PrivateOwner _resolveWindowsIdentitySync(String contextPath) {
    final real = _runProcessSync == null;
    if (real && _identityKept != null) return _identityKept!;
    final exe = _windowsSystemExe('whoami', hasOverride: _runProcessSync != null);
    final res = _runSync(exe, const ['/user', '/fo', 'csv', '/nh'], contextPath: contextPath, command: 'whoami /user');
    final id = _decodeWindowsIdentity(res, contextPath);
    if (real) _identityKept = id;
    return id;
  }

  Future<core.PrivateOwner> _resolveWindowsIdentityAsync(String contextPath) async {
    final real = _runProcess == null;
    if (real && _identityKept != null) return _identityKept!;
    final exe = _windowsSystemExe('whoami', hasOverride: _runProcess != null);
    final res = await _runAsync(exe, const ['/user', '/fo', 'csv', '/nh'], contextPath: contextPath, command: 'whoami /user');
    final id = _decodeWindowsIdentity(res, contextPath);
    if (real) _identityKept = id;
    return id;
  }

  static core.PrivateOwner _decodeWindowsIdentity(ProcessResult res, String contextPath) {
    if (res.exitCode != 0) {
      final err = '${res.stderr}'.trim();
      throw PrivateFileException('whoami /user failed with exit code ${res.exitCode}${err.isEmpty ? '' : ': $err'}', contextPath);
    }
    final identity = core.privateOwner('${res.stdout}');
    if (identity == null) {
      throw PrivateFileException('Could not parse current Windows user SID from whoami output', contextPath);
    }
    return identity;
  }

  static core.PrivateAclReply _reply(core.PrivateAclStep step, ProcessResult result) => (
    phase: step.phase, exit: result.exitCode, output: result.stdout.toString(), error: result.stderr.toString(),
  );

  void _aclSync(String path, core.PrivateOwner owner, {required bool folder, required bool enforce}) {
    final exe = _windowsSystemExe('icacls', hasOverride: _runProcessSync != null);
    core.PrivateAclReply? reply;
    while (true) {
      final step = core.privateAcl(path: path, owner: owner, folder: folder, enforce: enforce, reply: reply);
      if (step.problem case final issue?) throw PrivateFileException(issue, path);
      if (step.phase == core.PrivateAclPhase.done) return;
      try {
        reply = _reply(step, _runSync(exe, step.args, contextPath: path, command: step.command));
      } on PrivateFileException {
        if (step.phase != core.PrivateAclPhase.probe) rethrow;
        reply = (phase: step.phase, exit: -1, output: '', error: '');
      }
    }
  }

  Future<void> _aclAsync(String path, core.PrivateOwner owner, {required bool folder, required bool enforce}) async {
    final exe = _windowsSystemExe('icacls', hasOverride: _runProcess != null);
    core.PrivateAclReply? reply;
    while (true) {
      final step = core.privateAcl(path: path, owner: owner, folder: folder, enforce: enforce, reply: reply);
      if (step.problem case final issue?) throw PrivateFileException(issue, path);
      if (step.phase == core.PrivateAclPhase.done) return;
      try {
        reply = _reply(step, await _runAsync(exe, step.args, contextPath: path, command: step.command));
      } on PrivateFileException {
        if (step.phase != core.PrivateAclPhase.probe) rethrow;
        reply = (phase: step.phase, exit: -1, output: '', error: '');
      }
    }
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
