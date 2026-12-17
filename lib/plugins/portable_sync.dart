import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../app_state.dart';
import '../inbox/account_helper.dart';
import '../inbox/inbox.dart';
import '../inbox/matrix.dart';
import '../inbox/signal.dart';
import '../inbox/office_flutter.dart'
    show GoogleChatConnection, TeamsConnection;
import '../inbox/telegram.dart';
import '../inbox/whatsapp.dart';
import '../inbox/workspaces.dart';
import '../me/me.dart';
import '../net/crypto.dart';
import '../snooze.dart';

typedef Fields = Map<String, Object?>;

/// Independent logical clocks, so a change to one workspace cannot replace a
/// second workspace. An absent item is unknown. Only a null value is a delete.
class PortableDocument {
  final items = <String, Fields>{};
  final observed = <String, Object?>{};
  bool pending = false;
  String? accepted;

  PortableDocument();

  PortableDocument.restore(String raw) {
    if (raw.isEmpty) return;
    final j = jsonDecode(raw) as Fields;
    merge(j);
    observed.addAll(j['observed'] as Fields);
    pending = j['pending'] == true;
    accepted = j['accepted'] as String?;
  }

  String local() => jsonEncode({
    ...wire(),
    'observed': observed,
    'pending': pending,
    'accepted': accepted,
  });
  Fields wire() => {'v': 1, 'items': items};
  Object? value(String id) => items[id]?['value'];

  void edit(String id, Object? value, String device, {bool seed = false}) {
    final old = items[id];
    if (seed && old != null) return;
    if (old != null && same(old['value'], value)) return;
    items[id] = {
      ...?old,
      'n': seed ? 0 : (old?['n'] as int? ?? 0) + 1,
      'd': device,
      'value': value,
    };
    pending = true;
  }

  static bool same(Object? a, Object? b) {
    if (a is Map && b is Map) {
      return a.length == b.length &&
          a.keys.every((k) => b.containsKey(k) && same(a[k], b[k]));
    }
    return jsonEncode(a) == jsonEncode(b);
  }

  /// Returns the merged snapshot, retaining fields introduced by other writers.
  Fields merge(Fields remote) {
    if (remote.isEmpty) {
      return {
        ...wire(),
        'items': {...items},
      };
    }
    if (remote['v'] != 1 || remote['items'] is! Map) {
      throw const FormatException('Unsupported sync data');
    }
    final rows = (remote['items'] as Map).cast<String, Fields>();
    for (final row in rows.values) {
      if (row['n'] is! int ||
          (row['n'] as int) < 0 ||
          row['d'] is! String ||
          !row.containsKey('value')) {
        throw const FormatException('Invalid revision');
      }
    }
    for (final entry in rows.entries) {
      final before = items[entry.key], next = entry.value;
      // A first observation is a seed, never an instruction to replace what
      // another device already committed (for example a hidden workspace).
      if (before == null || before['n'] == 0 || _order(next, before) > 0) {
        items[entry.key] = next;
      }
    }
    return {
      ...remote,
      ...wire(),
      'items': {...items},
    };
  }

  static int _order(Fields a, Fields b) {
    final n = (a['n'] as int).compareTo(b['n'] as int);
    if (n != 0) return n;
    final device = (a['d'] as String).compareTo(b['d'] as String);
    return device == 0 ? jsonEncode(a).compareTo(jsonEncode(b)) : device;
  }
}

enum PortableTopic { connections, preferences, reminders, filters }

typedef _Match = ({
  InboxNetwork network,
  InboxWorkspaces? spaces,
  String? workspace,
  bool connected,
});
typedef ConnectionListing = ({
  String id,
  String label,
  String status,
  InboxNetwork? network,
  bool hidden,
  bool forgotten,
});

/// Opt in separately per account and device. These are the only settings
/// interpreted on receipt. Plugin storage and provider sessions are never read.
class PortableSync extends ChangeNotifier {
  PortableSync._() : _injected = null, _providers = null;

  @visibleForTesting
  PortableSync.forTest(this._injected, this._providers);

  final Me? _injected;
  final List<InboxNetwork>? _providers;
  Me get _me => _injected ?? Me.instance;
  List<InboxNetwork> get _networks => _providers ?? Inbox.instance.networks;
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _epoch++;
    _repair?.cancel();
    _scheduled?.cancel();
    _scanTimer?.cancel();
    _app?.removeListener(_changed);
    Snoozed.instance.removeListener(_timerChanged);
    for (final n in _networks) {
      n.removeListener(_changed);
    }
    _me.onPortableSync = null;
    super.dispose();
  }

  @visibleForTesting
  Future<void> exchange() async {
    _scheduled?.cancel();
    while (_busy) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await _sync();
  }

  static final instance = PortableSync._();
  static const filters = {
    'filter_spam',
    'filter_codes',
    'filter_other',
    'plugin_spam_level',
    'plugin_spam_mute',
    'plugin_spam_groups',
    'plugin_spam_networks',
    'plugin_spam_codes_lenient',
    'plugin_spam_short_lenient',
    'plugin_spam_strong_double',
  };
  static const keys = {
    'plugin_translate_to',
    'plugin_translate_known',
    'plugin_translate_auto',
    'plugin_replies_suggest',
    'plugin_replies_smart',
    'plugin_replies_nudge',
    'plugin_quiet_hours',
    'plugin_quiet_everyone',
    'plugin_quiet_kinds',
  };
  static bool allowed(String key, Object? value) {
    if (!(keys.contains(key) || filters.contains(key)) ||
        value is! String ||
        value.length > 2048) {
      return false;
    }
    if (key == 'plugin_spam_level') {
      return const {
        'relaxed',
        'balanced',
        'strict',
        'strictest',
      }.contains(value);
    }
    if (key == 'plugin_translate_to' || key == 'plugin_translate_known') {
      return value.isEmpty ||
          (key.endsWith('_known') || !value.contains('\n')) &&
              value
                  .split('\n')
                  .every((v) => RegExp(r'^[a-zA-Z0-9_-]{1,32}$').hasMatch(v));
    }
    return value == 'on' || value == 'off';
  }

  static String opaque(
    String account,
    String service,
    String user, [
    String? workspace,
  ]) => NetCrypto.idOf(
    utf8.encode(jsonEncode([account, service, user, workspace])),
  );

  AppState? _app;
  final _docs = <PortableTopic, PortableDocument>{};
  final _matches = <String, _Match>{};
  final _local = <String, Fields>{};
  final _hidden = <String>{};
  String _account = '', _device = '';
  int _epoch = 0, _failures = 0;
  bool _busy = false, _again = false, _applying = false;
  Timer? _scheduled, _scanTimer, _repair;
  String? problem;
  bool get pending => _docs.values.any((doc) => doc.pending);
  String _key(PortableTopic t) => 'portable_${_account}_${t.index}';
  bool enabled(PortableTopic t) =>
      _account.isNotEmpty && _app?.choice(_key(t), '') == 'on';
  String get _hiddenKey => 'portable_hidden_$_account';

  void start(AppState app) {
    if (_app != null) return;
    _app = app;
    app.addListener(_changed);
    Snoozed.instance.addListener(_timerChanged);
    for (final network in _networks) {
      network.addListener(_changed);
    }
    _me.onPortableSync = () => _schedule(Duration.zero);
    _reset();
  }

  void setEnabled(PortableTopic topic, bool on) {
    if (_account.isEmpty) return;
    _app!.keep(_key(topic), on ? 'on' : 'off');
    _reset();
  }

  void _reset() {
    _epoch++;
    _scheduled?.cancel();
    _repair?.cancel();
    _docs.clear();
    _matches.clear();
    _local.clear();
    problem = null;
    _failures = 0;
    final account = _app!.choice('acct_address', '');
    final switched = _account.isNotEmpty && account != _account;
    _account = account;
    if (switched) Snoozed.instance.mirror({});
    _hidden
      ..clear()
      ..addAll(
        _app!.choice(_hiddenKey, '').split(',').where((e) => e.isNotEmpty),
      );
    _device = _app!.choice('portable_device', '');
    for (final t in PortableTopic.values.where(enabled)) {
      try {
        _docs[t] = PortableDocument.restore(
          _app!.choice('${_key(t)}_state', ''),
        );
      } catch (_) {
        problem = 'Saved sync data needs review.';
      }
    }
    if (!_docs.containsKey(PortableTopic.reminders)) {
      Snoozed.instance.mirror({});
    }
    if (_docs.isNotEmpty) {
      if (_device.isEmpty) {
        _device = NetCrypto.hex(NetCrypto.randomBytes(16));
        _app!.keep('portable_device', _device);
      }
      _me.wake();
      _collect();
      _schedule(Duration.zero);
      _repair = Timer.periodic(
        const Duration(minutes: 10),
        (_) => _schedule(Duration.zero),
      );
    }
    notifyListeners();
  }

  void _timerChanged() {
    if (_applying || !_docs.containsKey(PortableTopic.reminders)) return;
    _changed();
    _schedule(const Duration(seconds: 2));
  }

  void _changed() {
    if (_app!.choice('acct_address', '') != _account) return _reset();
    if (_applying || _docs.isEmpty) return;
    _scanTimer ??= Timer(const Duration(milliseconds: 350), () {
      _scanTimer = null;
      if (_collect()) _schedule(const Duration(seconds: 2));
    });
  }

  void _save(PortableTopic t) =>
      _app!.keep('${_key(t)}_state', _docs[t]!.local());

  static String? _identity(InboxNetwork n) => switch (n) {
    AccountHelper h => h.myServiceId,
    Matrix m => m.userId,
    Signal s => s.portableAccountId,
    WhatsApp w => w.portableAccountId,
    TeamsConnection s => s.portableAccountId,
    GoogleChatConnection g => g.portableAccountId,
    Telegram t => t.portableAccountId,
    _ => null,
  };

  void _connections() {
    _local.clear();
    _matches.clear();
    for (final n in _networks) {
      if (n.soon || n.state != InboxState.ready) continue;
      final user = _identity(n);
      final spaces = workspacesOf(n);
      if (user != null && user.isNotEmpty && n.id != 'slack') {
        final key = opaque(_account, n.id, user);
        _local[key] = {'network': n.id};
        _matches[key] = (
          network: n,
          spaces: null,
          workspace: null,
          connected: !n.troubled,
        );
      }
      if (spaces == null) continue;
      for (final w in spaces.everyWorkspace) {
        final who = n.id == 'slack' ? w.me : user ?? w.me;
        if (who.isEmpty || w.id.isEmpty) continue;
        final key = opaque(_account, n.id, who, w.id);
        _local[key] = {
          'network': n.id,
          'parent': opaque(_account, n.id, who),
          'label': String.fromCharCodes(w.name.trim().runes.take(96)),
          if (spaces.offers(WorkspaceFeature.chooseSynced)) ...{
            'enabled': spaces.synced(w.id),
            'hidden': spaces.hidden(w.id),
          },
        };
        _matches[key] = (
          network: n,
          spaces: spaces,
          workspace: w.id,
          connected: w.connected && !n.troubled,
        );
      }
    }
  }

  Fields _snapshot(PortableTopic t) => switch (t) {
    PortableTopic.connections => {..._local},
    PortableTopic.preferences || PortableTopic.filters => {
      for (final key in t == PortableTopic.filters ? filters : keys)
        if (allowed(key, _app!.choice(key, '!'))) key: _app!.choice(key, ''),
    },
    PortableTopic.reminders => {...Snoozed.instance.spaceTimers},
  };

  bool _collect() {
    var changed = false;
    if (_docs.containsKey(PortableTopic.connections)) {
      final old = {for (final e in _matches.entries) e.key: e.value.connected};
      _connections();
      if (!mapEquals(old, {
        for (final e in _matches.entries) e.key: e.value.connected,
      })) {
        changed = true;
        notifyListeners();
      }
    }
    for (final t in _docs.keys) {
      if (t == PortableTopic.reminders && !Snoozed.instance.loaded) continue;
      final d = _docs[t]!;
      final current = _snapshot(t);
      var dirty = false;
      for (final e in current.entries) {
        final prior = d.observed[e.key];
        if (PortableDocument.same(prior, e.value)) continue;
        if (t == PortableTopic.reminders &&
            Snoozed.instance.mirrored(e.key) &&
            prior == null) {
          continue;
        }
        dirty = true;
        d.observed[e.key] = e.value;
        if (t == PortableTopic.connections &&
            d.items.containsKey(e.key) &&
            d.value(e.key) == null) {
          continue;
        }
        final existing = d.value(e.key);
        final value = e.value;
        d.edit(
          e.key,
          value is Fields && existing is Fields
              ? {...existing, ...value}
              : value,
          _device,
          seed: prior == null && t != PortableTopic.reminders,
        );
      }
      // Losing a network or workspace never means forget it.
      if (t == PortableTopic.reminders) {
        for (final id in d.observed.keys.toList()) {
          if (current.containsKey(id)) continue;
          d.observed.remove(id);
          d.edit(id, null, _device);
          dirty = true;
        }
      }
      if (dirty) {
        changed = true;
        _save(t);
        notifyListeners();
      }
    }
    return changed;
  }

  void _apply(PortableTopic t) {
    final d = _docs[t]!;
    final timers = Snoozed.instance;
    if (t == PortableTopic.reminders && !timers.loaded) return;
    final incoming = <String, int>{};
    _applying = true;
    try {
      for (final e in d.items.entries) {
        final value = e.value['value'];
        switch (t) {
          case PortableTopic.connections:
            final match = _matches[e.key];
            final w = match?.spaces;
            if (w == null ||
                value is! Fields ||
                !w.offers(WorkspaceFeature.chooseSynced)) {
              continue;
            }
            if (value['network'] != match!.network.id ||
                value['parent'] != _local[e.key]?['parent']) {
              continue;
            }
            final id = match.workspace!;
            if (value['enabled'] case final bool on) w.setSynced(id, on);
            if (value['hidden'] case final bool hide) w.setHidden(id, hide);
          case PortableTopic.filters:
          case PortableTopic.preferences:
            if ((t == PortableTopic.filters ? filters : keys).contains(e.key) &&
                allowed(e.key, value)) {
              _app!.set(e.key, value as String);
            }
          case PortableTopic.reminders:
            if (!e.key.startsWith('space:') || e.key.length > 512) continue;
            if (value == null) {
              timers.cancelSynced(e.key);
            } else if (value is int && e.value['d'] != _device) {
              if (value <= Snoozed.now().millisecondsSinceEpoch) {
                timers.cancelSynced(e.key);
              } else {
                incoming[e.key] = value;
              }
            }
        }
      }
      if (t == PortableTopic.reminders) timers.mirror(incoming);
      if (t == PortableTopic.connections) _connections();
      d.observed.addAll(_snapshot(t));
      _save(t);
    } finally {
      _applying = false;
    }
  }

  void _schedule(Duration delay) {
    if (_disposed || _docs.isEmpty) return;
    if (_busy) {
      _again = true;
      return;
    }
    if (_scheduled?.isActive == true && delay != Duration.zero) return;
    _scheduled?.cancel();
    _scheduled = Timer(delay, _sync);
  }

  Future<void> _sync() async {
    final me = _me;
    final epoch = _epoch, gen = me.syncGeneration;
    bool valid() =>
        _epoch == epoch &&
        me.syncGeneration == gen &&
        _account == _app!.choice('acct_address', '');
    if (_disposed || _busy || _docs.isEmpty) return;
    _busy = true;
    problem = null;
    try {
      _collect();
      for (final t in _docs.keys.toList()) {
        if (t == PortableTopic.reminders && !Snoozed.instance.loaded) continue;
        for (var attempt = 0; attempt < 3; attempt++) {
          if (!valid()) return;
          try {
            final remote = await me.portableRead(t.index);
            if (!valid()) return;
            _collect();
            final d = _docs[t]!;
            if (d.accepted != null &&
                (remote.revision == '0' || d.accepted != remote.epoch)) {
              throw const FormatException(
                'Relay lost a previously committed document',
              );
            }
            final next = d.merge(remote.value);
            d.pending =
                d.items.isNotEmpty &&
                !PortableDocument.same(next['items'], remote.value['items']);
            if (remote.revision != '0') d.accepted = remote.epoch;
            _apply(t);
            if (d.pending) {
              final sent = jsonEncode(d.items);
              await me.portableWrite(t.index, remote.revision, next);
              if (!valid()) return;
              d.accepted = remote.epoch;
              d.pending = sent != jsonEncode(d.items);
              _save(t);
            }
            break;
          } catch (e) {
            if (!valid()) return;
            if (e is MeError && e.code == 'conflict' && attempt < 2) continue;
            problem = me.ready && !me.syncV2
                ? 'Update your relay to sync these choices.'
                : e is FormatException
                ? 'Sync data needs review. No changes were sent for this list.'
                : e is MeError && e.code == 'volatile'
                ? 'This relay only has temporary storage.'
                : e is MeError && e.code == 'quota'
                ? 'Sync storage is full.'
                : 'Waiting for sync. Changes are saved here.';
            break;
          }
        }
      }
    } finally {
      _busy = false;
      if (_again || !valid()) {
        _again = false;
        _schedule(const Duration(seconds: 1));
      } else if (problem != null) {
        final delay = 2 << min(8, _failures++);
        _schedule(Duration(seconds: delay + Random().nextInt(delay)));
      } else {
        _failures = 0;
      }
      if (!_disposed) notifyListeners();
    }
  }

  List<ConnectionListing> get listings {
    final doc = _docs[PortableTopic.connections];
    if (doc == null) return [];
    final result = <ConnectionListing>[];
    for (final key in doc.items.keys) {
      final row = doc.value(key) ?? _local[key];
      if (row is! Fields || row['network'] is! String) continue;
      final id = row['network'] as String;
      final n = _networks.where((n) => n.id == id).firstOrNull;
      final match = _matches[key];
      final absent =
          n == null ||
          n.soon ||
          (n.state == InboxState.unavailable &&
              !n.wanting &&
              n.fetching == null);
      final status = absent
          ? 'Unavailable in this build'
          : match != null
          ? (match.connected ? 'Ready here' : 'Needs review')
          : n.state == InboxState.ready
          ? 'Available on another device'
          : 'Sign in here';
      final label = row['alias'] ?? row['label'];
      result.add((
        id: key,
        label:
            '${n?.name ?? id} · ${label is String && label.isNotEmpty ? label : key.substring(0, min(6, key.length))}',
        network: absent ? null : n,
        status: status,
        hidden: _hidden.contains(key),
        forgotten: doc.value(key) == null,
      ));
    }
    final order = _order(doc);
    final rank = {for (final (index, id) in order.indexed) id: index};
    result.sort((a, b) {
      final where = (rank[a.id] ?? rank.length).compareTo(
        rank[b.id] ?? rank.length,
      );
      if (where != 0) return where;
      final name = a.label.compareTo(b.label);
      return name != 0 ? name : a.id.compareTo(b.id);
    });
    return result;
  }

  // Ordering has its own revision, independent of renames and visibility.
  List<String> _order(PortableDocument doc) {
    final value = doc.value('order');
    if (value is! List) return [];
    return value
        .whereType<String>()
        .where((id) => doc.value(id) is Fields)
        .toSet()
        .toList();
  }

  void moveFirst(String id) {
    const t = PortableTopic.connections;
    final doc = _docs[t];
    if (doc == null || doc.value(id) is! Fields) return;
    doc.edit('order', [id, ..._order(doc).where((key) => key != id)], _device);
    _save(t);
    _schedule(Duration.zero);
    notifyListeners();
  }

  void rename(String id, String name) {
    const t = PortableTopic.connections;
    final doc = _docs[t];
    final row = doc?.value(id);
    if (doc == null || row is! Fields) return;
    final label = String.fromCharCodes(name.trim().runes.take(96));
    doc.edit(id, {...row, 'alias': label.isEmpty ? null : label}, _device);
    _save(t);
    _schedule(Duration.zero);
    notifyListeners();
  }

  void hide(String id, bool yes) {
    yes ? _hidden.add(id) : _hidden.remove(id);
    _app!.keep(_hiddenKey, _hidden.join(','));
    notifyListeners();
  }

  void list(String id, bool include) {
    const t = PortableTopic.connections;
    final doc = _docs[t];
    if (doc == null ||
        !doc.items.containsKey(id) ||
        (include && !_local.containsKey(id))) {
      return;
    }
    if (!include && _order(doc).contains(id)) {
      doc.edit('order', _order(doc)..remove(id), _device);
    }
    doc.edit(id, include ? _local[id] : null, _device);
    _save(t);
    _schedule(Duration.zero);
    notifyListeners();
  }
}
