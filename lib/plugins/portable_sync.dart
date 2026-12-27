// Carries drafts, reminders, filters and plugin choices between the devices of one account, for those who turn it on.
// lib/plugins/plugin_sync.dart is the simpler list beside it: which plugins are on. Sign-ins are never carried.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../account/records_host.dart';
import '../app_core.dart';
import '../app_state.dart';
import '../chat/snooze.dart';
import '../inbox/account_helper.dart';
import '../inbox/inbox.dart';
import '../inbox/matrix.dart';
import '../inbox/office_flutter.dart' show GoogleChatConnection, TeamsConnection;
import '../inbox/signal.dart';
import '../inbox/telegram.dart';
import '../inbox/whatsapp.dart';
import '../inbox/workspaces.dart';
import '../me/me.dart';
import 'pack/pack_plugin.dart';
import 'plugin.dart';
import 'registry.dart';

// Slot numbers are part of the wire protocol. Append only.
enum PortableTopic { connections, preferences, reminders, filters, drafts, packs }

/// An unfinished message, as one of the devices left it.
typedef DraftCopy = core.CarriedDraft;
typedef _Setting = ({PluginPrefs prefs, String key, List<String> values});

typedef _Match = ({InboxNetwork network, InboxWorkspaces? spaces, String? workspace, bool connected});
typedef ConnectionListing = ({String id, String label, String status, InboxNetwork? network, bool hidden, bool forgotten});

/// What is carried, as the core has it (native/core/src/account/carried.rs), and how it stands on this device, for the core
/// to read and write. Each topic is switched on by itself, on each device and for each account. Plugin storage and provider
/// sessions are never read.
class PortableSync extends ChangeNotifier implements RecordParts {
  PortableSync._() : _providers = null;

  @visibleForTesting
  PortableSync.forTest(this._providers);

  static final instance = PortableSync._();

  final List<InboxNetwork>? _providers;
  List<InboxNetwork> get _networks => _providers ?? Inbox.instance.networks;

  AppState? _app;
  late final AppCore _seat;
  core.Core get _core => _seat.running;
  final _heard = <StreamSubscription<void>>[];
  late final _part = core.CorePart(begin: (_) => _begin());
  StreamSubscription<List<core.SharedPackChoice>>? _packs;
  Map<String, core.SharedPackChoice>? _shared;

  void _begin() {
    unawaited(_packs?.cancel());
    _shared = null;
    final owner = _account;
    if (owner.isNotEmpty) {
      _packs = _core.settingsPacks(owner).listen((choices) {
        if (owner != _account) return;
        _shared = {for (final choice in choices) choice.name: choice};
        _core.carryTouched().ignore();
      });
    }
    _core.carryBegin(owner).ignore();
  }

  String _account = '';
  core.CarriedNow? _now;
  var _connections = const <core.CarriedConnection>[], _drafts = const <DraftCopy>[];
  final _matches = <String, _Match>{};

  void start(AppState app, {AppCore? seat}) {
    if (_app != null) return;
    _app = app;
    _account = account;
    // On a running core add() starts this part synchronously, including its feeds.
    _seat = seat ?? AppCore.of(app);
    _seat.carries = this;
    _core.add(_part);
    _heard
      ..add(_core.carriedNow().listen(_goes))
      ..add(_core.carriedConnections().listen((all) {
        _connections = all;
        notifyListeners();
      }))
      ..add(_core.carriedDrafts().listen((all) {
        _drafts = all;
        notifyListeners();
      }));
    app.addListener(_changed);
    Snoozed.instance.addListener(_changed);
    for (final network in _networks) {
      network.addListener(_changed);
    }
    _me.onPortableSync = () => _core.carrySoon().ignore();
  }

  Me get _me => _seat.keeper ?? Me.instance;

  @override
  void dispose() {
    if (_app case final app?) {
      unawaited(_packs?.cancel());
      for (final it in _heard) {
        unawaited(it.cancel());
      }
      app.removeListener(_changed);
      Snoozed.instance.removeListener(_changed);
      for (final n in _networks) {
        n.removeListener(_changed);
      }
      _me.onPortableSync = null;
      _seat.carries = null;
      _core
        ..remove(_part)
        ..carryBegin('').ignore();
    }
    super.dispose();
  }

  void _goes(core.CarriedNow now) {
    final feed = core.pluginPortableFeed(owner: _account, previous: _now, current: now);
    _now = now;
    if (feed.wake) _me.wake();
    // Other devices' reminders are here only while they are carried.
    if (feed.clear) Snoozed.instance.mirror({}).ignore();
    notifyListeners();
  }

  void _changed() {
    final next = account;
    final change = core.pluginPortableAccount(_account, next);
    if (change.touch) return _core.carryTouched().ignore();
    if (change.clear) Snoozed.instance.mirror({}).ignore();
    _account = next;
    _begin();
  }

  bool enabled(PortableTopic t) => core.pluginPortableOn(owner: _account, current: _now, slot: t.index);
  void setEnabled(PortableTopic topic, bool on) => _core.carry(topic.index, on).ignore();

  bool get pending => _now?.pending ?? false;

  /// Why something is not carried now, in a person's words.
  String? get problem => switch (_now?.not) {
        null => null,
        core.CarryNot.damaged => 'Saved sync data needs review.',
        core.CarryNot.review => 'Sync data needs review. No changes were sent for this list.',
        core.CarryNot.oldRelay => 'Update your relay to sync these choices.',
        core.CarryNot.passing => 'This relay only has temporary storage.',
        core.CarryNot.full => 'Sync storage is full.',
        core.CarryNot.longDraft => 'Draft exceeds 8 KiB. Only the local composer has the complete text.',
        core.CarryNot.waiting => 'Waiting for sync. Changes are saved here.',
      };

  bool get recovering => _now?.mending ?? false;
  String? get recoveryStatus => switch (_now?.mended) {
        null => null,
        (:final went, :final failed) when failed > 0 => 'Recovered $went groups. $failed could not be merged. Keep the original data and retry.',
        (:final went, failed: _) when went > 0 => 'Reconciled $went groups with the home relay.',
        _ => 'No additional data found on this route.',
      };

  /// Merges what the relay in use has left with the home relay, only as the person asks for it.
  void reconcile() => _core.carryMend().ignore();

  // --- how things stand on this device, for the core

  @override
  String get account => _app?.choice('acct_address', '') ?? '';
  @override
  String get after => '';

  @override
  List<core.RecordPart> read(int slot) {
    final app = _app!, timers = Snoozed.instance;
    final (lines, others) = switch (PortableTopic.values[slot]) {
      PortableTopic.connections => (_look(), const <String>[]),
      PortableTopic.preferences || PortableTopic.filters => (
          {
            for (final key in _choices[slot] ??= core.choicesCarried(slot))
              if (app.choice(key, '!') case final value when core.choiceCarried(key, value)) key: value,
          },
          const <String>[],
        ),
      PortableTopic.reminders => (timers.spaceTimers, [for (final key in timers.spaceTimers.keys) if (timers.mirrored(key)) key]),
      PortableTopic.packs => (
          {
            for (final e in _settings().entries)
              e.key: ?core.pluginSettingValue(e.value.prefs.get(e.value.key), e.value.values),
          },
          const <String>[],
        ),
      PortableTopic.drafts => (const <String, Object?>{}, const <String>[]),
    };
    final ready = switch (PortableTopic.values[slot]) {
      PortableTopic.reminders => timers.loaded,
      PortableTopic.packs => _shared != null,
      _ => true,
    };
    return [(id: '', ready: ready, damaged: false, covers: const [], lines: jsonEncode(lines), others: others)];
  }

  static final _choices = <int, List<String>>{};

  @override
  FutureOr<void> put(int slot, Map<String, Map<String, Object?>> parts) {
    final lines = parts['']!, timers = Snoozed.instance;
    switch (PortableTopic.values[slot]) {
      case PortableTopic.connections:
        for (final MapEntry(:key, :value as Map<String, Object?>) in lines.entries) {
          if (_matches[key] case (network: _, spaces: final spaces?, workspace: final id?, connected: _)) {
            if (value['enabled'] case final bool on) spaces.setSynced(id, on);
            if (value['hidden'] case final bool hide) spaces.setHidden(id, hide);
          }
        }
      case PortableTopic.preferences || PortableTopic.filters:
        for (final MapEntry(:key, :value as String) in lines.entries) {
          _app!.set(key, value);
        }
      case PortableTopic.packs:
        final settings = _settings();
        for (final MapEntry(:key, :value as String) in lines.entries) {
          final it = settings[key];
          if (it == null) continue;
          if (core.pluginSettingValue(value, it.values) case final accepted?) it.prefs.set(it.key, accepted);
        }
      case PortableTopic.reminders:
        for (final MapEntry(:key, :value) in lines.entries) {
          if (value == null) timers.unsnooze(key).ignore();
        }
        return timers.mirror({for (final MapEntry(:key, :value) in lines.entries) if (value is int) key: value});
      case PortableTopic.drafts:
    }
  }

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

  /// The accounts signed in to on this device, and their workspaces, each by a name that says nothing of it.
  Map<String, Object?> _look() {
    final was = {for (final e in _matches.entries) e.key: e.value.connected}, lines = <String, Object?>{};
    _matches.clear();
    final providers = <(InboxNetwork, InboxWorkspaces?)>[];
    final networks = <core.PortableNetwork>[];
    final available = _networks;
    for (final i in core.pluginPortableProviders([for (final n in available) (soon: n.soon, state: n.state.name)])) {
      final n = available[i];
      final spaces = workspacesOf(n);
      providers.add((n, spaces));
      final offers = spaces?.offers(WorkspaceFeature.chooseSynced) ?? false;
      networks.add((
        network: n.id, user: _identity(n), troubled: n.troubled,
        workspaces: [
          if (spaces != null)
            for (final w in spaces.everyWorkspace)
              (id: w.id, me: w.me, label: w.name, connected: w.connected,
                synced: offers ? spaces.synced(w.id) : null, hidden: offers ? spaces.hidden(w.id) : null),
        ],
      ));
    }
    for (final match in core.pluginConnections(account, networks)) {
      final (n, spaces) = providers[match.index];
      lines[match.name] = jsonDecode(match.record);
      _matches[match.name] = (network: n, spaces: match.workspace == null ? null : spaces, workspace: match.workspace, connected: match.connected);
    }
    if (!mapEquals(was, {for (final e in _matches.entries) e.key: e.value.connected})) notifyListeners();
    return lines;
  }

  /// The switches and menus of the reviewed packs, each by a name that says nothing of it.
  Map<String, _Setting> _settings() {
    final registry = PluginRegistry.instance;
    final settings = <String, _Setting>{};
    for (final p in registry.plugins.whereType<PackPlugin>()) {
      final approval = p.approval;
      if (approval == null) continue;
      final keys = core.pluginSettings(account, (
        plugin: p.id, pack: p.pack.id, version: p.pack.version, reviewed: p.source == PluginSource.reviewed,
        paused: p.paused, incoming: p.pack.rules.incoming.isNotEmpty, signedId: approval.plugin,
        signedVersion: approval.version, hash: approval.sha256, keys: [for (final s in p.pack.settings) ?s.key],
      ));
      final prefs = registry.prefsOf(p, AppStore(_app!));
      for (final (:name, :key) in keys) {
        final choice = _shared?[name];
        if (choice != null) settings[name] = (prefs: prefs, key: key, values: choice.values);
      }
    }
    return settings;
  }

  // --- unfinished messages

  /// Those left in [chat], the last changed first. None is shown once its time is over.
  List<DraftCopy> draftsFor(String chat, {DateTime? now}) {
    final rows = core.pluginDrafts(account: _account, chat: chat, drafts: _drafts, at: (now ?? DateTime.now()).millisecondsSinceEpoch);
    return [for (final i in rows) _drafts[i]];
  }

  /// Keeps what is being written in [chat], or, where it is empty, that it was sent. Two devices that wrote on make two
  /// copies: only [previous], the one that was loaded here, is replaced. None where drafts are not carried.
  Future<DraftCopy?> saveDraft(String chat, String text, {DraftCopy? previous}) async =>
      chat.isNotEmpty ? _core.draftWrite(chat: chat, text: text, from: previous) : null;

  // --- the list of connections

  List<ConnectionListing> get listings {
    final networks = _networks;
    final rows = core.pluginConnectionRows(
      links: _connections,
      services: [
        for (final n in networks)
          (id: n.id, label: n.name, soon: n.soon, state: n.state.name, wanting: n.wanting, fetching: n.fetching != null),
      ],
      known: [for (final e in _matches.entries) (id: e.key, connected: e.value.connected)],
    );
    return rows.map((row) {
      final it = _connections[row.index];
      final status = switch (row.status) {
        'ready' => 'Ready here',
        'review' => 'Needs review',
        'away' => 'Available on another device',
        'sign_in' => 'Sign in here',
        _ => 'Unavailable in this build',
      };
      return (id: it.name, label: row.label, network: row.service == null ? null : networks[row.service!],
        status: status, hidden: it.hidden, forgotten: it.forgotten);
    }).toList();
  }

  void moveFirst(String id) => _core.connectionFirst(id).ignore();
  void rename(String id, String name) => _core.connectionRename(id, name).ignore();
  void hide(String id, bool yes) => _core.connectionHide(id, yes).ignore();

  /// Puts one that is here in the list again, or has it forgotten on every device.
  void list(String id, bool include) => _core.connectionList(id, include).ignore();
}
