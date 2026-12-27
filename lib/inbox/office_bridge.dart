/// App-side interface to an optional, independently compiled client. No HTTP,
/// account discovery or provider code runs when browsing Connections.
library;

import 'dart:async';
import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import '../app/app_seen.dart';
import '../app_core.dart';
import '../files/received_file.dart';
import '../platform_info.dart';
import 'helper_store.dart';
import 'helper_watch.dart';
import 'office_flutter.dart';
import 'office_wire.dart';

abstract class OfficeBridge extends InboxNetwork with OfficeQueries {
  OfficeBridge(this.id, this.name, this.clientId);
  @override
  final String id;
  @override
  final String name;
  @override
  final String clientId;
  @override
  String get helperName => id;
  String get _key => plan.key;
  @override
  Future<bool> keptHere(AppState app) async => core.officeSaved(app.choice(_key, ''));
  @override
  bool get wanting => plan.available && super.wanting;
  String? _error;
  @override
  String? get error => !plan.available ? 'This build has no $name app ID.' : _error ?? view.fault ?? HelperStore.instance.error(id);

  Process? _child;
  OfficeChannel? _channel;
  AppState? _store;
  bool _disposed = false;

  /// The next start of one that stopped by itself, how many times in a row it has, and when it was last started.
  Timer? _again;
  int _ends = 0;
  DateTime? _up;

  /// The start under way, whoever asked for it: the person, the app, or its own after an end. [disconnect] is after none.
  Future<void>? _starting;
  @override
  Future<void> start(AppState app) {
    if (_starting case final going?) return going;
    late final Future<void> mine;
    return mine = _starting = _start(app).whenComplete(() {
      if (identical(_starting, mine)) _starting = null;
    });
  }

  int _run = 0;

  Future<void> _start(AppState app) async {
    if (_child != null || _disposed) return;
    _again?.cancel();
    _store = app;
    if (!plan.available) return;
    _error = null;
    final run = _run;
    // Let go of, or switched off, while the adapter was fetched and begun.
    bool dropped() => _disposed || run != _run;
    Process? begun;
    try {
      final path = await HelperStore.instance.locate(
        id,
        beside: [
          if (!kReleaseMode && !HelperStore.instance.offers(id)) '${Directory.current.path}/build/adapters/$id-sidecar${PlatformInfo.isWindows ? ".exe" : ""}',
        ],
      );
      if (dropped()) return;
      if (path == null) {
        _error = HelperStore.instance.error(id) ?? '$name is unavailable in this build.';
        notifyListeners();
        return;
      }
      final child = await Process.start(path, const []);
      if (dropped()) {
        child.kill();
        return;
      }
      _child = begun = child;
      _up = DateTime.now();
      child.stderr.drain<void>();
      void lost() {
        if (_child == child) _close(failed: true);
      }

      final channel = _channel = OfficeChannel(AppCore.of(app).running, child.stdin.writeln, _event, lost);
      child.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen(channel.input, onDone: lost, onError: (Object e) => lost());
      AppSeen.follow();
      AppSeen.now.addListener(_visible);
      final version = await request('start', {
        'version': plan.version,
        'provider': id,
        'session': app.choice(_key, ''),
        'clientId': clientId,
        if (plan.google) 'clientSecret': const String.fromEnvironment('GHOST_GCHAT_CLIENT_SECRET'),
        if (plan.folder != null) 'folder': plan.folder,
        'visible': AppSeen.now.value,
      });
      if (version != plan.version && _child == child) _close(failed: true);
    } catch (_) {
      if (!dropped() && _child == begun) _close(failed: true);
    }
  }

  void _event(Map event) {
    if (event.containsKey('session')) {
      _store?.set(_key, event['session']);
    } else {
      view.show(id, event);
      _error = null;
      notifyListeners();
    }
  }

  /// A successful reply, including a probe, ends the last request failure.
  /// The service fault is held separately in the view until the provider clears it.
  void _answered(OfficeChannel channel) {
    if (channel != _channel || _error == null) return;
    _error = null;
    notifyListeners();
  }

  /// The helper can still be running but have stopped reading the pipe.
  Future<bool> _hears() async {
    final channel = _channel;
    if (channel == null) return false;
    try {
      await channel.send('visible', {'visible': AppSeen.now.value}, timeout: hangs ?? Duration(milliseconds: plan.hangMs));
      _answered(channel);
    } on TimeoutException {
      return false;
    } catch (_) {
      // Even an error answered the probe.
    }
    return channel == _channel;
  }

  @visibleForTesting
  static Duration? hangs;

  @override
  Future<Object?> request(String op, [Map<String, Object?> args = const {}]) async {
    final channel = _channel;
    if (channel == null) {
      if (core.officeFailedWrite(op)) sendFailed();
      return null;
    }
    try {
      final value = await channel.send(op, args);
      _answered(channel);
      return value;
    } on LookupPermission {
      rethrow;
    } catch (_) {
      if (core.officeFailedWrite(op)) sendFailed();
      if (channel == _channel) {
        _error = 'Could not complete the request to $name.';
        notifyListeners();
      }
      return null;
    }
  }

  void _visible() => unawaited(request('visible', {'visible': AppSeen.now.value}));
  @override
  Future<List<InboxContact>> findPeople(String query) async => [...await super.findPeople(query), if (plan.directory) ...await people('find', query)];

  @override
  Future<String?> chatWith(InboxContact contact) async => switch (target(contact)) {
    core.OfficeTarget.existing => super.chatWith(contact),
    core.OfficeTarget.refused => null,
    core.OfficeTarget.directory => openDirectory(contact),
  };

  @override
  Future<void> signOut() async {
    await request('signOut');
    (_store ?? listStore)?.set(_key, '');
  }

  // --- whether the service still answers (lib/inbox/connection_check.dart) -------------------------------------------

  @override
  bool get canPing => true;

  /// The adapter asks the service for the chats every half minute (every three with the app put away) and says when that
  /// fails, so having said nothing it was answered. One that no longer hears is ended, and started again. Where the
  /// person asks, the newest chat is asked for.
  @override
  Future<LinkAnswer?> ping({bool now = false}) async {
    final child = _child;
    if (child == null) throw StateError('$name isn\'t running');
    if (!await _hears()) {
      if (_child == child) _close(failed: true);
      throw StateError('$name isn\'t running');
    }
    final asked = DateTime.now();
    final one = core.officeProbe(now, chats.firstOrNull?.id);
    if (one != null) await load(one);
    final well = core.officeAnswered(state == InboxState.ready, view.fault);
    // It has no connection of its own to lose: each question is one, so what may be missing is the answer.
    return LinkAnswer(
      connected: true,
      answered: well,
      heard: well ? DateTime.now() : null,
      took: well && one != null ? DateTime.now().difference(asked) : null,
    );
  }

  void disconnect() {
    _run++;
    _starting = null;
    _close();
  }

  void _close({bool failed = false}) {
    _again?.cancel();
    _again = null;
    if (failed) _startLater();
    AppSeen.now.removeListener(_visible);
    final child = _child;
    _child = null;
    child?.kill();
    _channel?.dispose();
    _channel = null;
    view = OfficeView();
    _error = failed ? 'The $name adapter stopped. Reconnect to try again.' : null;
    if (!_disposed) notifyListeners();
  }

  /// One that stopped by itself is started again, later each time, where it is switched on and was signed in to: its
  /// chats were gone until the person switched it off and on.
  void _startLater() {
    final up = _up, store = _store;
    _up = null;
    bool wanted() => core.officeWanted(disposed: _disposed, enabled: store?.choice('inbox_on_$id', '') ?? '', kept: store?.choice(_key, '') ?? '');
    final retry = core.helperRestart(ends: _ends, ran: up == null ? null : DateTime.now().difference(up).inMilliseconds, on: wanted());
    _ends = retry.ends;
    final waitMs = retry.waitMs;
    if (waitMs == null) return;
    _again = Timer(HelperWatch.waitAfter(_ends, waitMs), () {
      if (wanted()) unawaited(start(store!));
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _close();
    super.dispose();
  }
}

class TeamsBridge extends OfficeBridge implements TeamsConnection {
  TeamsBridge({String clientId = const String.fromEnvironment('GHOST_TEAMS_CLIENT_ID')}) : super('teams', 'Microsoft Teams', clientId);
  @override
  Future<TeamsCode?> begin() async {
    await request('begin');
    return code;
  }

  @override
  void cancel() => unawaited(request('cancel'));
  @override
  String get lookupHint => 'Work name or email address';
  @override
  List<String> get reactionChoices => plan.reactions;
  @override
  bool get anyReaction => false;
  @override
  void wantFile(int fileId) => unawaited(fileOf(fileId));
  @override
  Future<String?>? bring(int fileId) => fileOf(fileId);
  @override
  Future<String?> fileOf(int fileId) async {
    final result = await request('file', {'file': fileId});
    final path = core.officeFile(folder: plan.folder, id: fileId, path: result as String?);
    if (path != null) await markFromInternet(path);
    return path;
  }
}

class GoogleChatBridge extends OfficeBridge implements GoogleChatConnection {
  GoogleChatBridge({String clientId = const String.fromEnvironment('GHOST_GCHAT_CLIENT_ID')}) : super('googlechat', 'Google Chat', clientId);
  @override
  Future<String?> begin() async => await request('begin') as String?;
  @override
  Future<void> cancel() async {
    await request('cancel');
  }

  @override
  String get lookupHint => 'Google Workspace directory · name or email';
  @override
  bool get hasThreads => plan.google;
  @override
  bool threadsIn(String chatId) => core.officeThreads(plan.google, chatById(chatId)?.group ?? false);
}
