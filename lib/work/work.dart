/// Work accounts are kept in this device's vault. Other devices of the
/// same Uplink account receive only sealed copies (work_sync.dart).
/// A link in a chat contains neither the token nor a reader's results.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:uplink_core/uplink_core.dart' as core;

import '../app_core.dart';
import '../net/net.dart';
import '../sms.dart';
import 'readers/expo.dart';
import 'readers/figma.dart';
import 'readers/linear.dart';
import 'readers/notion.dart';
import 'readers/sentry.dart';
import 'readers/vercel.dart';
import 'work_item.dart';
import 'work_link.dart';
import 'work_net.dart';
import 'work_reader.dart';

/// Every app read here, in the order they are listed. GitHub is read by its plugin (lib/github/github.dart).
const _readers = <WorkService, WorkReader>{
  WorkService.notion: NotionReader(),
  WorkService.sentry: SentryReader(),
  WorkService.vercel: VercelReader(),
  WorkService.expo: ExpoReader(),
  WorkService.linear: LinearReader(),
  WorkService.figma: FigmaReader(),
};
final workReaders = List<WorkReader>.unmodifiable(core.workNetwork().services.map((name) => _readers[WorkService.values.byName(name)]!));

WorkReader? workReader(WorkService service) => _readers[service];

class _Read {
  _Read(this.ticket);
  final int ticket;
  WorkItem? shown;
  late Future<WorkItem> result;
}

class Work extends ChangeNotifier {
  Work({required Future<String?> Function() read, required Future<void> Function(String) write, WorkSend? send}) : _read = read, _write = write, _send = send ?? workHttp;

  final Future<String?> Function() _read;
  final Future<void> Function(String) _write;
  final WorkSend _send;

  static String _scope = '';
  static Work? _current;

  /// Given by a test, in the network's place.
  @visibleForTesting
  static WorkSend? sendOverride;

  static String vaultKey(String address) => core.workVaultKey(address);

  /// The accounts of the Uplink account [address]; the ones before it are let go of.
  static Work forUser(String address) {
    final name = vaultKey(address);
    if (_scope != name || _current == null) {
      _current?._reset();
      _scope = name;
      _current = Work(read: () => Sms.instance.secretRead(name), write: (v) => Sms.instance.secretKeep(name, v), send: sendOverride);
    }
    return _current!;
  }

  /// Forgets what is in memory of [address], once what is being written of it has been.
  static Future<void> leave(String address) async {
    if (_scope != vaultKey(address)) return;
    final old = _current;
    _scope = '';
    _current = null;
    old?._reset();
    try {
      await old?._saving;
    } catch (_) {
      // Whoever asked still has the vault to empty.
    }
  }

  /// Something under way is asked after this often while it is on the screen.
  static final again = Duration(milliseconds: core.workNetwork().refresh);

  @visibleForTesting
  DateTime Function() now = DateTime.now;

  final _accounts = <WorkAccount>[];
  final _expired = <String>{};
  final _reads = <String, _Read>{};
  final _turns = <WorkService, WorkTurns>{};
  final _memos = <String, Map<String, ({DateTime until, Future<Map<String, Object?>> answer})>>{};

  static int _next = 0;
  final _seat = ++_next;
  AppCore? _own;
  core.Core? _core;
  core.CorePart? _part;
  late Future<core.WorkVault?> _opening;
  String _kept = '';
  String _copies = '';
  VoidCallback? onAccountsSaved;
  VoidCallback? onLeave;

  // The last row has no service or token, so 0.17.0's reader skips it.
  // Writing revision history and credentials together keeps a crash between
  // a disconnect and network delivery from restoring the old token.
  static const _metadata = '_uplinkWorkV1';
  String _vault(String kept, String lines) {
    if (lines.isEmpty || lines == '{}') return kept;
    final tail = jsonEncode({_metadata: lines});
    return kept.isEmpty ? '[$tail]' : '${kept.substring(0, kept.length - 1)},$tail]';
  }
  bool _closed = false;
  bool get active => !_closed;

  /// Counted up whenever the accounts change, so nothing read as someone else is drawn again.
  int get version => _version;
  int _version = 0;
  Future<void>? _loading, _saving;
  bool _loaded = false;

  /// Whether the vault has been read, so what is connected is known.
  bool get loaded => _loaded;

  List<WorkAccount> get accounts => List.unmodifiable(_accounts);
  List<WorkAccount> of(WorkService service) => [for (final i in core.workServiceAccounts([for (final a in _accounts) a.service.name], service.name)) _accounts[i]];
  bool expired(WorkAccount a) => _expired.contains(a.key);

  @override
  void dispose() {
    if (!_closed) _reset(notify: false);
    super.dispose();
  }

  void _reset({bool notify = true}) {
    _closed = true;
    onLeave?.call();
    onLeave = null;
    _copies = '';
    if (_core case final running?) {
      running.remove(_part!);
      running.workClose(_seat).whenComplete(() async => _own?.running.end()).ignore();
    }
    _kept = '';
    _accounts.clear();
    _reads.clear();
    _memos.clear();
    _version++;
    if (notify) scheduleMicrotask(notifyListeners);
  }

  void _show(core.WorkVault state) {
    _version = state.version;
    _kept = state.kept;
    _accounts.clear();
    if (_kept.isNotEmpty) _accounts.addAll((jsonDecode(_kept) as List).cast<Map>().map(WorkAccount.fromVault));
    _expired
      ..clear()
      ..addAll(state.expired);
    _reads.clear();
    _memos.clear();
    _loaded = true;
    notifyListeners();
  }

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final kept = await _read() ?? '';
      if (_closed) return;
      int? expected;
      if (kept.contains(_metadata)) {
        final rows = jsonDecode(kept) as List;
        if (rows.lastOrNull case {_metadata: final String lines}) {
          _copies = lines;
          expected = rows.length - 1;
        }
      }
      _kept = kept;
      if (_part == null) {
        final app = Net.instance.app;
        final host = app == null ? (_own = AppCore()) : AppCore.of(app);
        final running = _core = host.running;
        running.add(_part = core.CorePart(begin: (it) {
          _opening = it.workOpen(seat: _seat, kept: _kept, version: _version);
          if (_loaded) {
            _opening.then((v) {
              if (v != null && !_closed) _show(v);
            }).ignore();
          }
        }));
      } else {
        _opening = _core!.workOpen(seat: _seat, kept: _kept, version: _version);
      }
      final state = await _opening;
      if (state == null) throw const WorkError(WorkTrouble.storage);
      // A row dropped by the tolerant legacy reader is not a deletion.
      // A partial vault must never publish disconnects to other devices.
      if (expected != null && expected != (state.kept.isEmpty ? 0 : (jsonDecode(state.kept) as List).length)) {
        throw const WorkError(WorkTrouble.storage);
      }
      if (!_closed) _show(state);
    } catch (_) {
      _loading = null;
      throw const WorkError(WorkTrouble.storage);
    }
  }

  /// A vault write is the only part of a change that touches the device. Publish after it succeeds.
  Future<void> _save(WorkAccount account, {required bool remove, required bool Function() current}) async {
    await load();
    while (_saving != null) {
      await _saving;
    }
    if (_closed || !current()) throw const WorkError(WorkTrouble.cancelled);
    final finished = Completer<void>();
    _saving = finished.future;
    try {
      final add = remove ? null : account.encode();
      final next = await _core!.workPrepare(seat: _seat, key: account.key, add: add);
      if (next == null) throw const WorkError(WorkTrouble.storage);
      if (_closed || !current()) throw const WorkError(WorkTrouble.cancelled);
      await _write(_vault(next, _copies));
      if (_closed) throw const WorkError(WorkTrouble.cancelled);
      final state = await _core!.workSaved(seat: _seat, key: account.key, add: add);
      if (_closed || state == null) throw const WorkError(WorkTrouble.cancelled);
      _show(state);
      onAccountsSaved?.call();
    } on WorkError {
      rethrow;
    } catch (_) {
      throw const WorkError(WorkTrouble.storage);
    } finally {
      _saving = null;
      finished.complete();
    }
  }

  /// Serialize remote changes with connects and disconnects. A failed
  /// vault write never changes the visible accounts or acknowledges a copy.
  Future<String?> exchange(String owner, Uint8List key, String incoming, {required bool Function() current}) async {
    await load();
    while (_saving != null) {
      await _saving;
    }
    if (_closed || !current()) return null;
    final finished = Completer<void>();
    _saving = finished.future;
    try {
      final next = core.workShare(mine: key, owner: owner, previous: _copies, kept: _kept, incoming: incoming);
      if (next == null) return null;
      if (next.lines == _copies && next.kept == _kept) return _copies;
      if (next.lines == '{}' && _copies.isEmpty && next.kept == _kept) return '{}';
      await _write(_vault(next.kept, next.lines));
      if (_closed || !current()) return null;
      if (_kept != next.kept) {
        final state = await _core!.workOpen(seat: _seat, kept: next.kept, version: _version);
        if (_closed || !current() || state == null) return null;
        _copies = next.lines;
        _show(state);
      } else {
        _copies = next.lines;
      }
      return _copies;
    } finally {
      _saving = null;
      finished.complete();
    }
  }

  /// Adds the account [token] is of, or gives an account that is here already its new token.
  Future<WorkAccount> connect(WorkService service, String token, {required bool Function() current}) async {
    final reader = workReader(service);
    final value = core.workConnectValue(service.name, token);
    if (reader == null || value == null) throw const WorkError(WorkTrouble.signedOut);
    final account = await reader.who(reader.ask(_send, value), value);
    await _save(account, remove: false, current: current);
    return account;
  }

  Future<void> disconnect(WorkAccount account) => _save(account, remove: true, current: () => true);

  /// What [link] last came to, for a card's first frame.
  WorkItem? shown(WorkLink link) => _reads[link.key]?.shown;

  void forget(WorkLink link) {
    _reads.remove(link.key);
    _core?.workForget(_seat, link.key).ignore();
  }

  /// The core chooses when to refresh, which request to share and which account to ask next.
  Future<WorkItem> item(WorkLink link, {bool fresh = false}) async {
    if (!_loaded) await load();
    if (_closed) throw const WorkError(WorkTrouble.cancelled);
    final request = await _core!.workRead(seat: _seat, url: link.source, fresh: fresh, at: now().millisecondsSinceEpoch);
    if (_closed || request == null || request.version != _version) throw const WorkError(WorkTrouble.cancelled);
    final had = _reads[link.key];
    if (request.reuse) {
      if (had == null || had.ticket != request.ticket) throw const WorkError(WorkTrouble.cancelled);
      return had.result;
    }
    if (request.evicted case final key?) _reads.remove(key);
    final read = _reads[link.key] = _Read(request.ticket)..shown = request.shown == null ? null : had?.shown;
    read.result = _find(link, request).then((item) async {
      await _finish(request, item.moving, null);
      read.shown = item;
      return item;
    }, onError: (Object e) async {
      read.shown = null;
      await _finish(request, false, e is WorkError ? e.trouble : WorkTrouble.odd);
      throw e;
    });
    return read.result;
  }

  Future<void> _finish(core.WorkRead request, bool moving, WorkTrouble? error) async {
    final current = await _core!.workFinish(
      seat: _seat, ticket: request.ticket, version: request.version, at: now().millisecondsSinceEpoch, moving: moving, error: error?.name,
    );
    if (!current || _closed) throw const WorkError(WorkTrouble.cancelled);
  }

  Future<core.WorkAttempt> _answer(WorkLink link, int version, int i, WorkTrouble? failure, {List<int> remaining = const []}) async {
    final next = await _core!.workAnswered(
      seat: _seat, url: link.source, version: version, index: i, error: failure?.name, remaining: remaining,
    );
    if (next == null || _closed || version != _version) throw const WorkError(WorkTrouble.cancelled);
    if (next.expired case final key?) {
      _expired.add(key);
      scheduleMicrotask(notifyListeners);
    }
    return next;
  }

  Future<WorkItem> _find(WorkLink link, core.WorkRead request) async {
    final reader = workReader(link.service);
    if (reader == null) throw const WorkError(WorkTrouble.hidden);
    var step = request.attempt;
    while (step.index != null) {
      final i = step.index!;
      if (_closed || request.version != _version) throw const WorkError(WorkTrouble.cancelled);
      final account = _accounts[i];
      WorkItem? item;
      WorkTrouble? trouble;
      try {
        item = await _turnsOf(link.service).run(() => reader.read(_askAs(reader, account), account, link));
      } on WorkError catch (e) {
        trouble = e.trouble;
      } catch (_) {
        trouble = WorkTrouble.odd;
      }
      step = await _answer(link, request.version, i, trouble, remaining: step.remaining);
      if (item != null) return item.of(account.id, account.name);
    }
    throw WorkError(WorkTrouble.values.byName(step.error!));
  }

  WorkAsk _askAs(WorkReader reader, WorkAccount account) => reader.ask(_send, account.token)..memo = _memos.putIfAbsent(account.key, () => {});

  WorkTurns _turnsOf(WorkService s) => _turns[s] ??= WorkTurns(core.workTurns(s.name));

  Future<void> _as(WorkItem item, Future<void> Function(WorkReader, WorkAsk, WorkAccount) what) async {
    final version = _version;
    final i = await _core?.workEditor(seat: _seat, url: item.link.source, id: item.account);
    final reader = workReader(item.link.service);
    if (i == null || reader == null || _closed || version != _version) throw const WorkError(WorkTrouble.cancelled);
    final account = _accounts[i];
    try {
      await _turnsOf(item.link.service).run(() => what(reader, _askAs(reader, account), account));
    } on WorkError catch (e) {
      await _answer(item.link, version, i, e.trouble);
      rethrow;
    }
    if (_closed) throw const WorkError(WorkTrouble.cancelled);
    // Asked again, so every place it is drawn shows what it now is; what it was stays up until that comes.
    unawaited(this.item(item.link, fresh: true).then((_) {}, onError: (_) {}).whenComplete(() {
      if (!_closed) notifyListeners();
    }));
  }

  /// Does what [act] says, with the account that opened [item].
  Future<void> act(WorkItem item, WorkAct act, {String words = ''}) => _as(item, (r, ask, a) => r.act(ask, a, item, act, words));

  /// Changes [field] of [item] to [to].
  Future<void> change(WorkItem item, WorkField field, WorkState to) => _as(item, (r, ask, a) => r.change(ask, a, item, field, to));
}
