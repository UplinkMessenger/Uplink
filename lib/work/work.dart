/// The apps a team works in, as one person has them connected: several accounts of each, kept on this device, and what
/// was read with them of the links in their chats.
///
/// An account is a token its owner made in the app and pasted here. It is kept in the device's vault under the Uplink
/// account's name, goes to that app and nowhere else, and is neither synced nor written in any message. What it opens is
/// drawn for this person alone: whoever else is in the chat sees what their own accounts can open.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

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
const workReaders = <WorkReader>[NotionReader(), SentryReader(), VercelReader(), ExpoReader(), LinearReader(), FigmaReader()];

WorkReader? workReader(WorkService service) => workReaders.where((r) => r.service == service).firstOrNull;

class _Read {
  _Read(this.until);
  DateTime until;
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

  static String vaultKey(String address) => 'work_accounts_${address.isEmpty ? 'local' : address.toLowerCase()}';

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

  static const keep = Duration(minutes: 3);

  /// Something under way is asked after this often while it is on the screen.
  static const again = Duration(seconds: 20);

  @visibleForTesting
  DateTime Function() now = DateTime.now;

  final _accounts = <WorkAccount>[];
  final _expired = <String>{};
  final _reads = <String, _Read>{};
  final _turns = <WorkService, WorkTurns>{};
  final _memos = <String, Map<String, ({DateTime until, Future<Map<String, Object?>> answer})>>{};

  /// Which account opened a place last, so the next link into it asks that one first.
  final _opened = <String, String>{};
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
  List<WorkAccount> of(WorkService service) => [for (final a in _accounts) if (a.service == service) a];
  bool expired(WorkAccount a) => _expired.contains(a.key);

  void _reset() {
    _closed = true;
    _accounts.clear();
    _reads.clear();
    _memos.clear();
    _version++;
    scheduleMicrotask(notifyListeners);
  }

  void _changed() {
    _version++;
    _reads.clear();
    _memos.clear();
    notifyListeners();
  }

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final kept = await _read();
      if (_closed) return;
      if (kept != null && kept.isNotEmpty) {
        for (final a in jsonDecode(kept) as List) {
          final account = WorkAccount.of(a);
          if (account != null) _accounts.add(account);
        }
      }
      _loaded = true;
      // Told even where there are none: only now may an app be offered.
      _changed();
    } catch (_) {
      _loading = null;
      throw const WorkError(WorkTrouble.storage);
    }
  }

  /// One change after another, so two open pages can't write over each other.
  Future<void> _save(List<WorkAccount> Function(List<WorkAccount>) next, bool Function() current) async {
    await load();
    while (_saving != null) {
      try {
        await _saving;
      } catch (_) {}
    }
    if (_closed || !current()) throw const WorkError(WorkTrouble.cancelled);
    final list = next(_accounts);
    try {
      await (_saving = _write(list.isEmpty ? '' : jsonEncode([for (final a in list) a.toJson()])));
    } catch (_) {
      throw const WorkError(WorkTrouble.storage);
    } finally {
      _saving = null;
    }
    if (_closed) throw const WorkError(WorkTrouble.cancelled);
    final settled = [...list];
    _accounts
      ..clear()
      ..addAll(settled);
  }

  /// Adds the account [token] is of, or gives an account that is here already its new token.
  Future<WorkAccount> connect(WorkService service, String token, {required bool Function() current}) async {
    final reader = workReader(service);
    final value = token.trim();
    if (reader == null || !reader.looksLikeToken(value)) throw const WorkError(WorkTrouble.signedOut);
    final account = await reader.who(reader.ask(_send, value), value);
    // The place of one it takes over from is kept, so a new token doesn't put the list in another order.
    await _save((had) => had.any((a) => a.key == account.key) ? [for (final a in had) a.key == account.key ? account : a] : [...had, account], current);
    _expired.remove(account.key);
    _changed();
    return account;
  }

  Future<void> disconnect(WorkAccount account) async {
    await _save((had) => [for (final a in had) if (a.key != account.key) a], () => true);
    _expired.remove(account.key);
    _opened.removeWhere((_, key) => key == account.key);
    _changed();
  }

  /// What [link] last came to, for a card's first frame.
  WorkItem? shown(WorkLink link) => _reads[link.key]?.shown;

  void forget(WorkLink link) => _reads.remove(link.key);

  /// What [link] names, read with the first account that can open it. Throws a [WorkError] where none can.
  Future<WorkItem> item(WorkLink link, {bool fresh = false}) {
    final had = _reads[link.key];
    if (!fresh && had != null && now().isBefore(had.until)) return had.result;
    final read = _Read(now().add(keep))..shown = had?.shown;
    read.result = _find(link, _version).then((item) {
      read.shown = item;
      // Under way: worth asking after again as soon as whoever draws it does.
      if (item.moving) read.until = now().add(again - const Duration(seconds: 1));
      return item;
    }, onError: (Object e) {
      read.shown = null;
      // Busy or out of reach is no answer to keep.
      if (e is WorkError && const {WorkTrouble.busy, WorkTrouble.offline, WorkTrouble.cancelled}.contains(e.trouble)) read.until = now().add(const Duration(seconds: 15));
      throw e;
    });
    // Whoever asked may be gone from the screen by the time it fails.
    read.result.ignore();
    _reads.remove(link.key);
    if (_reads.length >= 160) _reads.remove(_reads.keys.first);
    return (_reads[link.key] = read).result;
  }

  Future<WorkItem> _find(WorkLink link, int version) async {
    void check() {
      if (_closed || version != _version) throw const WorkError(WorkTrouble.cancelled);
    }

    if (!_loaded) {
      await load();
      // Reading the vault for the first time counts the version up; what was asked before that is still wanted.
      version = _version;
    }
    check();
    final reader = workReader(link.service);
    if (reader == null) throw const WorkError(WorkTrouble.hidden);
    final placed = '${link.service.name}/${link.place}';
    int likely(WorkAccount a) => link.place.isNotEmpty && a.places.containsKey(link.place) ? 0 : _opened[placed] == a.key ? 1 : 2;
    final mine = of(link.service);
    final order = [for (var n = 0; n < 3; n++) for (final a in mine) if (likely(a) == n) a];
    var trouble = mine.isEmpty ? WorkTrouble.hidden : WorkTrouble.signedOut;
    for (final account in order) {
      if (_expired.contains(account.key)) continue;
      try {
        final item = await _turnsOf(link.service).run(() => reader.read(_askAs(reader, account), account, link));
        check();
        if (link.place.isNotEmpty) _opened[placed] = account.key;
        return item.of(account.id, account.name);
      } on WorkError catch (e) {
        check();
        trouble = e.trouble;
        if (e.trouble == WorkTrouble.signedOut && _expired.add(account.key)) scheduleMicrotask(notifyListeners);
      } on Object {
        // An answer in a shape this reader doesn't know is the app's to have changed, not a reason to fall over.
        check();
        trouble = WorkTrouble.odd;
      }
    }
    throw WorkError(trouble);
  }

  WorkAsk _askAs(WorkReader reader, WorkAccount account) => reader.ask(_send, account.token)..memo = _memos.putIfAbsent(account.key, () => {});

  WorkTurns _turnsOf(WorkService s) => _turns[s] ??= WorkTurns(s == WorkService.notion ? 2 : 3);

  Future<void> _as(WorkItem item, Future<void> Function(WorkReader, WorkAsk, WorkAccount) what) async {
    final account = of(item.link.service).where((a) => a.id == item.account).firstOrNull;
    final reader = workReader(item.link.service);
    if (account == null || reader == null || _closed) throw const WorkError(WorkTrouble.cancelled);
    try {
      await _turnsOf(item.link.service).run(() => what(reader, _askAs(reader, account), account));
    } on WorkError catch (e) {
      if (e.trouble == WorkTrouble.signedOut && _expired.add(account.key)) notifyListeners();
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
