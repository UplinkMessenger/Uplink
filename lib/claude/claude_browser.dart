/// A browser for the Claude chat's tasks: Anthropic's browser use tool (`browser_toolset_20260801`), whose member
/// tools (navigate, screenshot, zoom, clicks, typing, read_page, find, tabs …) Claude calls by the API's own
/// contract, and this runs, in
/// a Chrome (or Chromium, Edge, Brave) started headless on this computer and driven over its DevTools protocol.
///
/// - **One browser a task**, started at its first call with a fresh profile of its own (no cookies, no sign-ins of the
///   person's), and ended with the task's turn; its viewport always 1280×800, so every screenshot is that size and
///   Claude's coordinates are its pixels.
/// - **Element references** (`ref_N`) are given by read_page and find, kept in a world of the page's own that its
///   scripts can't see, the same for one element until the tab navigates.
/// - **Tabs** are `tab-1`, `tab-2` …, never used twice; one a page opens (a link to a new window) is reported to
///   Claude on the call that opened it, as the contract's `tab_opened`.
/// - **Only http and https** are opened; downloads are refused; a page's alert, confirm or prompt is accepted and said.
/// - Screenshots are kept in the task's own folder too, so Claude can send one to the thread (send_files).
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../platform_info.dart';

/// What one member call came to: the result's content blocks (text, image, browser_state), and whether it failed.
typedef BrowserResult = ({List<Map<String, Object?>> content, bool error});

/// What runs the browser toolset's member calls.
abstract class ClaudeBrowsing {
  /// Runs the member [name] with [input].
  Future<BrowserResult> call(String name, Map<String, Object?> input);

  /// Ends the browser, where one was started.
  Future<void> close();
}

/// A failed call, its words for Claude.
class _Fail implements Exception {
  const _Fail(this.message);
  final String message;
  @override
  String toString() => message;
}

/// HttpClient with nothing between it and the browser: the app's tunnel (Tor, the VPN) carries its own connections,
/// never one to this computer's own browser.
class _Direct extends HttpOverrides {}

class _Events {
  final Set<String> seen = {};
  final Map<String, List<Completer<void>>> waiting = {};

  void saw(String what) {
    seen.add(what);
    for (final c in waiting.remove(what) ?? const <Completer<void>>[]) {
      if (!c.isCompleted) c.complete();
    }
  }

  /// Whether [what] (`<loader>:DOMContentLoaded`) happens within [wait].
  Future<bool> until(String what, Duration wait) async {
    if (seen.contains(what)) return true;
    final c = Completer<void>();
    (waiting[what] ??= []).add(c);
    try {
      await c.future.timeout(wait);
      return true;
    } on TimeoutException {
      return false;
    }
  }
}

/// Anthropic's browser toolset run in a headless Chrome on this computer.
class ClaudeBrowser implements ClaudeBrowsing {
  ClaudeBrowser(this.saveDir, {this.executable});

  /// Where screenshots are kept: the task's own folder.
  final Directory saveDir;

  /// The browser to start; found where null ([find]).
  final String? executable;

  static const width = 1280, height = 800;

  /// The members this runs; the four optional ones stay off.
  static final members = Set<String>.unmodifiable(core.driverMembers());

  static core.BrowserSettings _settings(Map<String, String> env) => core.driverSettings(
    PlatformInfo.operatingSystem,
    jsonEncode({
      for (final key in ['CHROME_PATH', 'HOME', 'USERPROFILE', 'PATH', 'PROGRAMFILES', 'PROGRAMFILES(X86)', 'LOCALAPPDATA'])
        key: ?env[key],
    }),
  );

  /// A Chrome, Chromium, Edge or Brave on this computer: CHROME_PATH where it is set, else the usual places; null where
  /// there is none.
  static String? find([Map<String, String>? environment]) {
    final settings = _settings(environment ?? PlatformInfo.environment);
    if (settings.given case final path? when File(path).existsSync()) return path;
    for (final path in settings.places) {
      if (File(path).existsSync()) return path;
    }
    if (settings.cache case final cache?) {
      try {
        final dirs = Directory(cache).listSync().whereType<Directory>().map((d) => d.path).toList();
        for (final path in core.driverCached(dirs)) {
          if (File(path).existsSync()) return path;
        }
      } catch (_) {}
    }
    return null;
  }

  static final _limits = core.driverLimits();
  late final _config = _settings(PlatformInfo.environment);
  Process? _process;
  Directory? _profile;
  WebSocket? _ws;
  int _id = 0;
  final _pending = <int, Completer<Map<String, Object?>>>{};
  final _events = <String, _Events>{};
  core.BrowserRegistry _registry = core.driverReset(0);
  int _shots = 0;
  Future<void>? _starting;
  bool _closed = false;

  @override
  Future<BrowserResult> call(String name, Map<String, Object?> input) async {
    if (core.driverProblem(name, _closed) case final issue?) return _error(issue);
    try {
      await (_starting ??= _start());
      if (_closed) return _error('Error: The browser was closed.');
      await _sync();
      final encoded = jsonEncode(input);
      final choice = core.driverChoose(_registry, encoded);
      if (choice.error case final error?) throw _Fail(error);
      return await _run(name, encoded, choice.page ?? await _newTab());
    } on _Fail catch (e) {
      return _error(e.message.startsWith('Error') ? e.message : 'Error: ${e.message}');
    } catch (e) {
      return _error('Error: $e');
    }
  }

  @override
  Future<void> close() {
    _closed = true;
    return _end();
  }

  /// The browser ended and its profile taken away, whatever there is of either.
  Future<void> _end() async {
    final ws = _ws;
    if (ws != null) {
      try {
        await _cdp('Browser.close', const {}, null, Duration(milliseconds: _limits.close));
      } catch (_) {}
      try {
        await ws.close();
      } catch (_) {}
    }
    _ws = null;
    _process?.kill(ProcessSignal.sigkill);
    _process = null;
    for (final c in _pending.values) {
      if (!c.isCompleted) c.completeError(const _Fail('The browser was closed.'));
    }
    final p = _profile;
    _profile = null;
    if (p != null) {
      // The browser lets go of its files as it ends.
      for (var i = 0; i < _config.attempts; i++) {
        try {
          await p.delete(recursive: true);
          break;
        } catch (_) {
          await Future<void>.delayed(Duration(milliseconds: _config.retry));
        }
      }
    }
  }

  BrowserResult _error(String text) => (content: [{'type': 'text', 'text': text}], error: true);

  /// Starts the browser. One that won't start is ended, nothing of it left behind, and the next call starts it again:
  /// kept as it was, one slow start (a computer waking, Chrome updating itself) was every later answer of the task's
  /// too (seen in CI, 2026-12-11: nine calls refused in 10 ms each after one start past [startWait]).
  Future<void> _start() async {
    try {
      await _launch();
    } catch (_) {
      await _end();
      _registry = core.driverReset(_registry.count);
      _events.clear();
      _starting = null;
      rethrow;
    }
  }

  /// How long a browser has to say it listens.
  @visibleForTesting
  static Duration startWait = Duration(milliseconds: _limits.start);

  Future<void> _launch() async {
    final exe = executable ?? find();
    if (exe == null) {
      throw const _Fail('Error: There is no Chrome, Chromium, Edge or Brave on this computer for the browser. Install Google Chrome (or set CHROME_PATH), then try again.');
    }
    final profile = _profile = await Directory.systemTemp.createTemp('uplink-claude-browser');
    final args = core.driverArgs(profile: profile.path, os: PlatformInfo.operatingSystem, user: PlatformInfo.environment['USER']);
    final p = _process = await Process.start(exe, args);
    // Closed while it started: ended now ([_start]), not left running.
    if (_closed) throw const _Fail('Error: The browser was closed.');
    p.stdout.listen((_) {});
    p.stderr.listen((_) {});
    // Its port, written in the profile once it listens.
    final portFile = File('${profile.path}/DevToolsActivePort');
    final until = DateTime.now().add(startWait);
    String? url;
    while (core.driverPoll(open: !_closed, waiting: true, leftUs: until.difference(DateTime.now()).inMicroseconds)) {
      if (await portFile.exists()) {
        url = core.driverEndpoint(await portFile.readAsString());
        if (url != null) break;
      }
      await Future<void>.delayed(Duration(milliseconds: _config.interval));
    }
    if (_closed) throw const _Fail('Error: The browser was closed.');
    if (url == null) throw _Fail('Error: The browser ($exe) did not start within ${startWait.inSeconds} seconds.');
    final ws = _ws = await WebSocket.connect(url, customClient: HttpOverrides.runWithHttpOverrides(() => HttpClient(), _Direct())).timeout(Duration(milliseconds: _config.timeout));
    if (_closed) throw const _Fail('Error: The browser was closed.');
    ws.listen(_heard, onDone: () {
      _ws = null;
      for (final c in _pending.values) {
        if (!c.isCompleted) c.completeError(const _Fail('The browser ended.'));
      }
    }, onError: (_) {});
    try {
      await _cdp('Browser.setDownloadBehavior', {'behavior': 'deny'});
    } catch (_) {}
    await _sync(adoptAsOpened: false);
    if (_registry.pages.isEmpty) await _newTab();
  }

  Future<Map<String, Object?>> _cdp(String method, [Map<String, Object?> params = const {}, String? session, Duration? wait]) async {
    final timeout = wait ?? Duration(milliseconds: _limits.callValue);
    final ws = _ws;
    if (ws == null) throw const _Fail('The browser is not running.');
    final id = ++_id;
    final c = Completer<Map<String, Object?>>();
    _pending[id] = c;
    ws.add(jsonEncode({'id': id, 'method': method, 'params': params, 'sessionId': ?session}));
    try {
      return await c.future.timeout(timeout);
    } on TimeoutException {
      throw _Fail('The browser did not answer ($method) within ${timeout.inSeconds} seconds.');
    } finally {
      _pending.remove(id);
    }
  }

  void _heard(dynamic data) {
    if (data is! String) return;
    final frame = core.driverFrame(_registry, data);
    if (frame == null) return;
    final signal = frame.signal;
    if (signal == null) {
      final c = _pending[frame.id];
      if (c == null || c.isCompleted) return;
      if (frame.error case final message?) {
        c.completeError(_Fail(message));
      } else {
        c.complete(_map(frame.result));
      }
      return;
    }
    _registry = signal.registry;
    if (signal.saw case final key?) _events.putIfAbsent(signal.session, _Events.new).saw(key);
    if (signal.accept case final args?) {
      unawaited(_cdp('Page.handleJavaScriptDialog', _map(args), signal.session).then((_) {}, onError: (_) {}));
    }
  }

  static Map<String, Object?> _map(String json) => jsonDecode(json) as Map<String, Object?>;

  Future<void> _sync({bool adoptAsOpened = true}) async {
    if (_ws == null) return;
    final result = await _cdp('Target.getTargets');
    final inventory = core.driverInventory(_registry, jsonEncode(result));
    _registry = inventory.registry;
    _events.removeWhere((session, _) => _page(session) == null);
    for (final page in inventory.missing) {
      await _adopt(page, adoptAsOpened);
    }
  }

  Future<core.BrowserPage> _adopt(core.BrowserSource source, bool opened) async {
    final reply = await _cdp('Target.attachToTarget', {'targetId': source.target, 'flatten': true});
    final session = '${reply['sessionId']}';
    _registry = core.driverAttach(registry: _registry, source: source, session: session, opened: opened);
    final page = _registry.pages.last;
    for (final command in core.driverEnable()) {
      try {
        await _cdp(command.method, _map(command.params), session);
      } catch (_) {}
    }
    return page;
  }

  Future<core.BrowserPage> _newTab() async {
    final r = await _cdp('Target.createTarget', {'url': 'about:blank'});
    return _adopt((target: '${r['targetId']}', title: '', url: 'about:blank'), false);
  }

  core.BrowserPage? _page(String session) => _registry.pages.where((t) => t.session == session).firstOrNull;

  /// The core decides the tool's next operations and interprets each answer.
  Future<BrowserResult> _run(String name, String input, core.BrowserPage page) async {
    var phase = core.DriverPhase.begin;
    var carry = '';
    Object? reply;
    while (true) {
      final plan = core.driverPlan(
        request: (name: name, input: input, carry: carry, tab: page.id, target: page.target,
          url: _page(page.session)?.url ?? page.url, mac: PlatformInfo.isMacOS),
        phase: phase,
        reply: jsonEncode(reply),
      );
      for (final command in plan.commands) {
        reply = await _execute(page.session, command);
      }
      if (plan.error case final error?) throw _Fail(error);
      if (plan.next == core.DriverPhase.complete) {
        if (plan.blocks != null) {
          try {
            await _sync();
          } catch (_) {}
        }
        final result = core.driverFinish(registry: _registry, blocks: plan.blocks, opened: plan.opened, changes: plan.changes);
        _registry = result.registry;
        return (content: (jsonDecode(result.content) as List).cast<Map<String, Object?>>(), error: false);
      }
      phase = plan.next;
      carry = plan.carry;
    }
  }

  bool _poll(DateTime end, {bool waiting = true}) => core.driverPoll(
    open: _ws != null, waiting: waiting, leftUs: end.difference(DateTime.now()).inMicroseconds,
  );

  Future<Object?> _execute(String session, core.DriverCommand op) async {
    final delay = Duration(milliseconds: op.delay);
    switch (op.op) {
      case core.DriverOp.send:
        return _cdp(op.method, _map(op.data), session);
      case core.DriverOp.optional:
        try {
          return await _cdp(op.method, _map(op.data), session);
        } catch (_) {}
      case core.DriverOp.root:
        return _cdp(op.method, _map(op.data));
      case core.DriverOp.evaluate:
        return _js(session, op.data);
      case core.DriverOp.normalize:
        return Uri.tryParse(op.data)?.toString();
      case core.DriverOp.pause:
        await Future<void>.delayed(delay);
      case core.DriverOp.until:
        return _events.putIfAbsent(session, _Events.new).until(op.data, delay);
      case core.DriverOp.repeatKey:
        final end = DateTime.now().add(Duration(milliseconds: op.limit));
        await Future<void>.delayed(delay);
        while (_poll(end)) {
          await _cdp('Input.dispatchKeyEvent', _map(op.data), session);
          await Future<void>.delayed(Duration(milliseconds: op.interval));
        }
      case core.DriverOp.settle:
        await Future<void>.delayed(delay);
        final end = DateTime.now().add(Duration(milliseconds: op.limit));
        while (_poll(end, waiting: _page(session)?.loading == true)) {
          await Future<void>.delayed(Duration(milliseconds: op.interval));
        }
      case core.DriverOp.sync:
        await _sync();
      case core.DriverOp.create:
        final page = await _newTab();
        try {
          await _sync();
        } catch (_) {}
        return {'id': page.id};
      case core.DriverOp.activate:
      case core.DriverOp.forget:
        _registry = core.driverChange(registry: _registry, tab: op.data, forget: op.op == core.DriverOp.forget);
      case core.DriverOp.keep:
        return _keep(base64Decode(op.data), op.method);
    }
    return null;
  }

  /// [raw] as a URL to open: https where it says no scheme (http for this computer's own addresses, a dev server's);
  /// null for any scheme but http and https.
  static Uri? urlOf(String raw) {
    final s = core.driverAddress(raw);
    if (s == null) return null;
    final u = Uri.tryParse(s);
    if (u == null || (u.scheme != 'http' && u.scheme != 'https') || u.host.isEmpty) return null;
    return u;
  }

  /// [bytes] kept in the task's folder; its path, or null where it can't be written. Only the newest 40 are kept.
  Future<String?> _keep(List<int> bytes, String ext) async {
    try {
      await saveDir.create(recursive: true);
      final shot = core.driverShot(last: _shots, now: DateTime.now().millisecondsSinceEpoch, suffix: ext);
      _shots = shot.number;
      final f = File('${saveDir.path}${PlatformInfo.pathSeparator}${shot.name}');
      await f.writeAsBytes(bytes);
      final files = [
        for (final file in saveDir.listSync().whereType<File>())
          (path: file.path, modified: file.statSync().modified.microsecondsSinceEpoch),
      ];
      for (final old in core.driverDiscard(files, PlatformInfo.pathSeparator)) {
        File(old).deleteSync();
      }
      return f.path;
    } catch (_) {
      return null;
    }
  }

  Future<Object?> _js(String session, String expression) async {
    for (var attempt = 0; ; attempt++) {
      String? failure;
      Map<String, Object?>? answer;
      try {
        final world = _page(session)?.world ?? await _world(session);
        answer = await _cdp('Runtime.evaluate', {
          'expression': expression,
          'contextId': world,
          'returnByValue': true,
          'awaitPromise': true,
        }, session);
      } on _Fail catch (e) {
        failure = e.message;
      }
      final next = core.driverEvaluation(result: jsonEncode(answer), failure: failure, attempt: attempt);
      if (next.error case final error?) throw _Fail(error);
      if (!next.retry) return jsonDecode(next.value);
      _registry = core.driverWorld(registry: _registry, session: session);
    }
  }

  Future<int> _world(String session) async {
    final tree = await _cdp('Page.getFrameTree', const {}, session);
    final frame = ((tree['frameTree'] as Map?)?['frame'] as Map?)?['id'];
    final r = await _cdp('Page.createIsolatedWorld', {'frameId': frame, 'worldName': 'uplink'}, session);
    final id = r['executionContextId'];
    if (id is! num) throw const _Fail('Error: The page could not be read.');
    _registry = core.driverWorld(registry: _registry, session: session, world: id.toInt());
    return id.toInt();
  }
}
