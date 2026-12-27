/// The Claude chat as Messages shows it (lib/claude/claude_dm.dart): a network's chat, pinned near the top until
/// unpinned, while the Claude plugin is on, with its tasks as threads, drawn by lib/ui/inbox/inbox_ui.dart as every network's
/// chat is, with the composer every chat has.
///
/// - **A task** is a message written in the chat itself; Claude's words about it are in its thread, as replies: its word
///   on how it is going as it works, then its answer. Only answers count as unread.
/// - **Where it stands** is a card on the task's own message: waiting, running (and what it is doing now), waiting for
///   your answer, done, failed or stopped, with what it has cost, and Stop while it runs.
/// - **Stop** is that card's button, or "stop" written in the task's thread.
/// - **Working** is said over a task's thread's box while Claude works on it, with what it is doing now, or that it
///   waits its turn, or that its computer has gone quiet ([busyIn]); over the chat's box, how many it works on.
/// - **Pictures and files** go with a task or a reply in its thread from the box's + (or pasted), and come back from
///   Claude in the thread (lib/claude/claude_files.dart).
library;

import 'dart:async';
import 'dart:io' show Directory;

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/foundation.dart';

import '../account/own_things.dart';
import '../analytics/analytics.dart';
import '../app_state.dart';
import '../app_core.dart';
import '../circles/claude.dart' show ClaudeHost;
import '../friends/buddies.dart';
import '../friends/file_card.dart';
import '../inbox/inbox_network.dart';
import '../l10n/words.dart';
import 'package:uplink_routes/carrier.dart' show CarrierState, LiveLinks;
import '../net/hub_carrier.dart';
import '../net/net.dart';
import '../net/own_room.dart';
import 'package:uplink_crypto/packet.dart' show Envelope;
import '../platform_info.dart';
import '../plugins/registry.dart';
import '../sms.dart';
import 'assistant.dart';
import 'local_models.dart';
import 'claude_agent.dart';
import 'claude_browser.dart' show ClaudeBrowsing;
import 'claude_dm.dart';
import 'claude_files.dart';
import 'claude_runner.dart';

/// The app's port for the chat: kept with the app's choices, sent to the account's own devices.
class AppClaudeDmPort implements ClaudeDmPort {
  AppClaudeDmPort(this.app, [this.assistant = Assistant.claude]);
  final Assistant assistant;
  final AppState? app;
  String get _key => assistant.keys.messages;
  String get kind => assistant.keys.kind;
  String get liveKind => assistant.keys.live;

  @override
  String read() => app?.choice(_key, '') ?? '';

  @override
  void write(String json) {
    if (core.assistantKeeps(assistant.who, OwnThings.turned)) app?.keep(_key, json);
  }

  @override
  int now() => DateTime.now().millisecondsSinceEpoch;

  @override
  Future<bool> send(String packetKind, Map<String, Object?> body, core.TaskWay way) async {
    if (!assistant.keys.sync) return true; // This chat never leaves this device.
    try {
      final routes = core.assistantRoutes(who: assistant.who, way: way, connected: app != null && !OwnThings.turned && Sms.ownNetwork);
      for (final route in routes) {
        final packet = Envelope(kind: packetKind, body: body, ack: route.relay);
        if ((await Net.instance.sendMine(packet, room: route.room, relay: route.relay)).sent) {
          if (route.straight) unawaited(_straight(packet).then((_) {}, onError: (_) {}));
          return true;
        }
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// [line] by a link open now straight to the account's other devices (Direct, the local network) as well, as what goes
  /// by the relay is given one: a device that can't reach a relay is in no room, and has that alone. And a link nothing
  /// is said on is let go (P2pPolicy.quiet), so without a task's lines its answer would not come there either.
  static Future<void> _straight(Envelope line) async {
    final me = await Net.instance.mine(), board = Net.instance.board;
    if (me == null || board == null) return;
    final open = {
      for (final c in board.routes(me, only: const {'p2p', 'lan'}))
        if (c is LiveLinks && (c as LiveLinks).linked(me)) c.id,
    };
    if (open.isNotEmpty) await board.send(me, line, only: open, linksOnly: true);
  }

  void listen(ClaudeDm dm) {
    // The connection is up again: what could not be sent goes now.
    Net.instance.addListener(() {
      if (Net.instance.hub?.state.value == CarrierState.up) unawaited(dm.retryOwed());
    });
    Net.instance.listen((r) {
      final signal = r.envelope.body['t'];
      final notice = core.assistantNotice((
        who: assistant.who, kind: r.envelope.kind, hello: OwnRoom.helloKind,
        signal: signal is String ? signal : null, sender: r.peer.id, me: Buddies.instance.me?.id,
        sealed: r.sealed, connected: !dm.closed && !OwnThings.turned && Sms.ownNetwork,
      ));
      if (notice == core.AssistantNotice.ignore) return;
      unawaited(dm.retryOwed());
      switch (notice) {
        case core.AssistantNotice.hear: unawaited(dm.heard(r.envelope.body));
        case core.AssistantNotice.ask: unawaited(dm.ask());
        case core.AssistantNotice.running: unawaited(dm.sayRunning());
        case core.AssistantNotice.ignore || core.AssistantNotice.retry: break;
      }
    });
  }
}

/// Only locally built task cards can control work in a private assistant chat.
class AssistantTaskCard extends InboxCard {
  const AssistantTaskCard(this.network, {super.color, super.title, super.text, super.footer, super.buttons});
  final ClaudeNetwork network;
}

/// The Claude chat, as a network with one chat.
class ClaudeNetwork extends InboxNetwork {
  ClaudeNetwork._(this.dm, this.assistant) {
    dm.addListener(notifyListeners);
    dm.addListener(_readyChanged);
  }

  /// Told when Claude goes online or offline (a computer ready for tasks, or none): with the networks' presence
  /// (Inbox.presenceChanges), so every face of Claude's shows it, whichever instance is the app's.
  static final presence = PresenceChanges();

  bool? _wasReady;
  void _readyChanged() {
    final now = dm.ready;
    if (now == _wasReady) return;
    _wasReady = now;
    presenceChanges.changed();
    presence.changed();
  }

  final Assistant assistant;
  static final _networks = <Assistant, ClaudeNetwork>{};
  static ClaudeNetwork of(Assistant a) => _networks.putIfAbsent(a, () => ClaudeNetwork._(ClaudeDm(AppClaudeDmPort(null, a), assistant: a), a));
  static ClaudeNetwork get instance => of(Assistant.claude);
  static ClaudeNetwork get local => of(Assistant.local);
  static ClaudeNetwork get codex => of(Assistant.codex);
  static Iterable<ClaudeNetwork> get visible => _networks.values.where((n) => on(n._app, n.assistant));
  static bool isAssistant(String id) => Assistant.values.any((a) => a.name == id);

  @visibleForTesting
  static set instance(ClaudeNetwork? n) {
    if (n == null) {
      _networks.remove(Assistant.claude);
    } else {
      _networks[Assistant.claude] = n;
    }
  }

  @visibleForTesting
  factory ClaudeNetwork.over(ClaudeDm dm, {Assistant assistant = Assistant.claude}) => ClaudeNetwork._(dm, assistant);

  final ClaudeDm dm;
  AppState? _app;
  ClaudeRunner? runner;
  LocalRunner? _local;
  late final models = ModelLibrary(localApiForTest ?? Ollama());
  @visibleForTesting
  static Ollama? localApiForTest;
  static const localFlag = 'local_ai_enabled';
  InboxPick get localPick => InboxPick(
    id: 'local-model', title: 'Local models'.t, value: pickedModel,
    options: [('', 'Choose model'.t), for (final m in localModels) (m.tag, m.name)],
    pick: (v) {
      if (!core.assistantModelInstalled(models.installed.toList(), v)) return;
      _app?.keep(_modelKey, v);
      notifyListeners();
    },
  );

  static const networkId = 'claude';
  static const chatId = 'claude';

  /// Claude's address, as a face is drawn for it: the chat's and Claude's in it (lib/ui/common/common.dart draws its mark).
  static const address = '$networkId:$chatId';

  /// Whether [url] is one of the chat's own buttons.
  static bool owns(String url) => core.assistantOwns(url);

  /// Does what one of the chat's own buttons says.
  void act(String url) {
    final link = core.assistantLink(assistant.who, url);
    if (link == null || dm.message(link.task)?.isTask != true) return;
    switch (link.action) {
      case core.AssistantControl.stop: stopTask(link.task);
      case core.AssistantControl.archive: dm.archive(link.task);
      case core.AssistantControl.unarchive: dm.archive(link.task, on: false);
    }
  }

  // --- the model and effort, chosen over the box

  String get _modelKey => assistant.keys.model;
  String get _effortKey => assistant.keys.effort;

  /// What this device's box writes with: a word of ClaudeDeskSetup.models and .efforts, or '' for the computer's own
  /// choice in Settings › Claude.
  String get pickedModel => _app?.choice(_modelKey, '') ?? '';
  String get pickedEffort => _app?.choice(_effortKey, '') ?? '';

  static String modelName(String m) => Assistant.codexModelName(m) ?? switch (m) {
        'fable' => 'Fable 5.2',
        'opus' => 'Opus 5.5',
        'sonnet' => 'Sonnet 5.5',
        'haiku' => 'Haiku 5.5',
        _ => 'Default model'.t,
      };

  static String effortName(String e) => switch (e) {
        'low' => 'Low effort'.t,
        'medium' => 'Medium effort'.t,
        'high' => 'High effort'.t,
        'xhigh' => 'Extra high effort'.t,
        'max' => 'Max effort'.t,
        _ => 'Default effort'.t,
      };

  /// The few letters Settings › Claude's effort control has room for.
  static String effortShort(String e) => switch (e) {
        'low' => 'Low'.t,
        'medium' => 'Medium'.t,
        'high' => 'High'.t,
        'xhigh' => 'Extra'.t,
        _ => 'Max'.t,
      };

  @override
  List<InboxPick> picksIn(String chatId, {String? thread}) {
    if (chatId != id) return const [];
    if (assistant.isLocal) return [localPick];
    return [
      InboxPick(
        id: 'model',
        title: 'Model'.t,
        value: pickedModel,
        options: [for (final m in ['', ...assistant.models]) (m, modelName(m))],
        pick: (v) {
          _app?.keep(_modelKey, v);
          notifyListeners();
        },
      ),
      InboxPick(
        id: 'effort',
        title: 'Effort'.t,
        value: pickedEffort,
        options: [for (final e in ['', ...assistant.efforts]) (e, effortName(e))],
        pick: (v) {
          _app?.keep(_effortKey, v);
          notifyListeners();
        },
      ),
    ];
  }

  // --- the tasks by where they stand, and those put away

  core.AssistantView get _view => core.assistantView(_app?.choice(assistant.keys.layout, 'focus') ?? 'focus', _app?.choice(_filterKey, '') ?? '');
  String get layout => _view.layout;

  set layout(String value) {
    _app?.keep(assistant.keys.layout, value);
    notifyListeners();
  }

  String get _filterKey => assistant.keys.filter;

  @override
  String filterIn(String chatId) => chatId == id ? _filter : '';
  String get _filter => _view.filter;

  @override
  void setFilterIn(String chatId, String id) {
    if (chatId != this.id) return;
    _app?.keep(_filterKey, id);
    notifyListeners();
  }

  @override
  List<InboxFilter> filtersIn(String chatId) {
    if (chatId != id) return const [];
    return [
      InboxFilter('all', 'All'.t),
      InboxFilter('you', 'Needs you'.t, count: dm.stats?.needsYou ?? 0),
      InboxFilter('working', 'Working'.t),
      InboxFilter('done', 'Done'.t),
      InboxFilter('archived', 'Archived'.t),
    ];
  }

  @override
  bool get canSendEmoji => false;

  /// Whether the Claude plugin is on here: the chat is in Messages, and Settings › Claude is there, only then.
  static bool on(AppState? app, [Assistant assistant = Assistant.claude]) {
    if (app == null) return false;
    if (assistant.isLocal) return canRun && app.flag(localFlag, fallback: false);
    final registry = PluginRegistry.instance;
    final plugin = registry.plugins.where((p) => p.id == assistant.name).firstOrNull;
    return plugin != null && registry.isOn(plugin, AppStore(app));
  }

  /// Whether the chat is in Messages now: the app's started it and the plugin is on.
  static bool get shown => on(_networks[Assistant.claude]?._app);

  /// Told when the chat changes, or whether it is shown ([shown]): the instance may be made after a list began
  /// listening.
  static final changes = ChangeNotifier();

  @override
  void notifyListeners() {
    super.notifyListeners();
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    changes.notifyListeners();
  }

  /// Whether this device can run tasks: a computer, where Claude Code may be.
  static bool get canRun => !kIsWeb && (PlatformInfo.isMacOS || PlatformInfo.isWindows || PlatformInfo.isLinux);

  String get _setupKey => assistant.keys.desk;

  String? _settings;
  late ClaudeDeskSetup _desk;

  /// This computer's Settings › Claude.
  ClaudeDeskSetup get setup {
    final text = _app?.choice(_setupKey, '') ?? '';
    if (_settings != text) {
      _desk = ClaudeDeskSetup.read(text, assistant);
      _settings = text;
    }
    return _desk;
  }
  set setup(ClaudeDeskSetup s) {
    _app?.keep(_setupKey, s.encoded);
    if (s.runHere) unawaited(runner?.sayReady());
    notifyListeners();
    _startOrStopRunner();
  }

  /// Starts the chat on the app's own: kept with its choices, carried to the account's devices, and run here where
  /// this is a computer and Settings › Claude says so.
  static void startApp(AppState app) {
    for (final a in Assistant.values) {
      _start(app, a);
    }
  }

  static void _start(AppState app, Assistant a) {
    if (_networks[a]?._app != null) return;
    final port = AppClaudeDmPort(app, a);
    final readKey = a.keys.read;
    final read = app.choice(readKey, '');
    final owner = core.assistantOwner(
      who: a.who, address: app.choice('acct_address', ''), fallback: app.choice(OwnThings.ofKey, ''), read: read,
    );
    final n = _networks[a] = ClaudeNetwork._(ClaudeDm(
      port,
      assistant: a,
      app: AppCore.of(app),
      owner: owner.owner,
      read: read,
      keepRead: (at) {
        if (core.assistantSaveMark(who: a.who, turned: OwnThings.turned, old: app.choice(readKey, ''), next: at)) {
          app.keep(readKey, at);
        }
      },
    ), a);
    n._app = app;
    n._readAt = owner.at;
    n.listStore = app;
    if (a.keys.sync) port.listen(n.dm);
    app.addListener(n._appChanged);
    n._startOrStopRunner();
    if (a.keys.sync) unawaited(n.dm.ask());
  }

  bool? _wasOn;
  int _readAt = 0;
  void _appChanged() {
    final at = core.assistantRemoteMark(who: assistant.who, old: _readAt, next: _app?.choice(assistant.keys.read, '') ?? '');
    if (at != null) {
      _readAt = at;
      unawaited(dm.readElsewhere(at));
    }
    final now = on(_app, assistant);
    if (now != _wasOn) {
      _wasOn = now;
      notifyListeners();
    }
    _startOrStopRunner();
  }

  void _startOrStopRunner() {
    final app = _app;
    final action = core.assistantDeskAction(
      who: assistant.who, settings: app?.choice(_setupKey, '') ?? '', enabled: on(app, assistant), desktop: canRun,
      local: _local != null, running: runner != null,
    );
    if (action == core.DeskAction.startLocal) {
      _local = LocalRunner(dm, Ollama())..start();
    } else if (action == core.DeskAction.stopLocal) {
      _local!.stop();
      _local = null;
    } else if (action == core.DeskAction.startDesk) {
      final t = assistant.isCodex ? codexForTest : forTest;
      runner = ClaudeRunner(
        dm,
        device: HubCarrier.device.isNotEmpty ? HubCarrier.device : PlatformInfo.localHostname,
        setup: () => setup,
        key: () => readKey(assistant),
        send: t?.send,
        log: t?.log,
        shellFor: t?.shell,
        notes: t == null ? null : (_) async => '',
        readyEvery: t == null ? ClaudeDm.readyEvery : null,
        fetchFile: (card, i) => ClaudeFiles.fetch(card, i),
        putFiles: (paths) => ClaudeFiles.put(paths),
        browserFor: t == null ? null : browserForTest,
      )..start();
      notifyListeners();
    } else if (action == core.DeskAction.stopDesk) {
      unawaited(runner!.stop());
      runner = null;
      notifyListeners();
    }
  }

  /// What a test stands in with: Anthropic, the kept conversations and the shell; nothing real is asked or run.
  @visibleForTesting
  static ({ClaudeApiSend send, ClaudeTaskLog log, ClaudeShell Function(String dir) shell, String? key})? forTest;

  @visibleForTesting
  static ({ClaudeApiSend send, ClaudeTaskLog log, ClaudeShell Function(String dir) shell, String? key})? codexForTest;

  /// The browser a test's tasks use, with [forTest].
  @visibleForTesting
  static ClaudeBrowsing Function(Directory saveDir)? browserForTest;

  /// The name the Anthropic API key is kept under in this computer's keychain (with the circles' Claude keys).
  static const keyName = 'claude_key_desk';

  /// Settings can forget a key saved in this computer's keychain. It cannot
  /// remove a key supplied by the environment. Surface read errors so a
  /// locked keychain is distinguishable from a computer without a saved key.
  static Future<String?> readStoredKey(Assistant assistant) async {
    final t = assistant.isCodex ? codexForTest : forTest;
    if (t != null) return t.key;
    final k = await ClaudeHost.of(assistant).secrets.read(assistant.keys.secret);
    return k == null || k.trim().isEmpty ? null : k.trim();
  }

  /// The Anthropic API key kept on this computer; the environment's ANTHROPIC_API_KEY where none is; null where
  /// neither is.
  static Future<String?> readKey([Assistant assistant = Assistant.claude]) async {
    try {
      final stored = await readStoredKey(assistant);
      if (stored != null || (assistant.isCodex ? codexForTest : forTest) != null) return stored;
    } catch (_) {}
    final env = PlatformInfo.environment[assistant.environmentKey];
    return env == null || env.trim().isEmpty ? null : env.trim();
  }

  /// Keeps [key] on this computer, once Anthropic has said it is good (throws [ClaudeError] where not); '' forgets it.
  Future<void> keepKey(String key) async {
    final k = key.trim();
    if (k.isNotEmpty) await ClaudeHost.of(assistant).check(k);
    await ClaudeHost.of(assistant).secrets.write(assistant.keys.secret, k);
    notifyListeners();
    // Online, or not, on the account's other devices at once, not at the next beat.
    await runner?.sayReady();
  }

  /// Forgets the app's chat, for the next test.
  @visibleForTesting
  static void debugReset() {
    for (final n in _networks.values) {
      n._app?.removeListener(n._appChanged);
      n._local?.stop();
      unawaited(n.runner?.stop());
      n.dm.dispose();
    }
    localApiForTest = null;
    _networks.clear();
  }

  /// Stops [task], wherever it runs.
  void stopTask(String task) {
    if (runner != null) {
      runner!.stopTask(task);
    } else {
      unawaited(dm.stop(task));
    }
  }

  // --- as a network ---------------------------------------------------------------------------------------------------

  @override
  String get id => assistant.name;

  @override
  String get name => assistant.label;

  @override
  InboxState get state => InboxState.ready;

  @override
  String? get error => null;

  @override
  String? get account => null;

  /// Claude's presence: online while a computer of the account's is ready for tasks, else when one last was.
  @override
  InboxPresence? presenceOf(String id) {
    if (id != this.id) return null;
    if (dm.ready) return InboxPresence(network: name, online: true);
    final seen = dm.lastReady;
    return seen == null ? null : InboxPresence(network: name, lastSeen: seen);
  }

  @override
  List<InboxChat> get chats {
    final last = dm.messages.lastOrNull;
    final asking = dm.asking, open = dm.working;
    final snippet = asking > 0
        ? (asking == 1 ? 'Waiting for your answer'.t : 'Waiting for your answers: {n}'.tf({'n': '$asking'}))
        : open > 0
            ? (open == 1 ? 'Working on 1 task'.t : 'Working on {n} tasks'.tf({'n': '$open'}))
            : dm.said ?? (assistant.isLocal ? 'Ask a local model'.t : assistant.isCodex ? 'Give Codex a task'.t : 'Give Claude a task'.t);
    return [
      InboxChat(network: id, id: id, title: name, date: DateTime.fromMillisecondsSinceEpoch(last?.at ?? 0), snippet: snippet, unread: _watched ? 0 : dm.unread, lastFromMe: last?.by == ClaudeBy.me, pinned: pinned),
    ];
  }

  String get _pinKey => assistant.keys.pinned;

  /// Whether the chat is pinned at the top of Messages: it is until unpinned, and what was chosen is kept with the
  /// app's choices (GMFB-154: "Claude DM cannot be pinned or unpinned."). Unpinned, it stands among the other chats by
  /// the date of its newest message.
  bool get pinned => core.assistantPinned(_app?.choice(_pinKey, '') ?? '');

  /// Pins the chat or unpins it, from the same menu and slide as any other chat's.
  @override
  Future<void> pin(String chatId, bool pinned) async {
    final change = core.assistantSetPin(
      who: assistant.who, chat: chatId, pinned: pinned, legacy: localList('pinned').contains(chatId),
    );
    if (change == null) return;
    _app?.keep(_pinKey, change.value);
    if (change.retire) setLocal('pinned', chatId, false);
    notifyListeners();
  }

  @override
  List<InboxMessage> messagesOf(String chatId) {
    return dm.inView(_view).map(messageOf).toList();
  }

  /// Keep the thread visible when its task leaves the current filter.
  List<InboxMessage> threadMessages(String task) => [
    if (dm.message(task) case final root?) messageOf(root),
    for (final m in dm.threadOf(task)) messageOf(m),
  ];

  /// One message as the chat draws it: a task with a card of where it stands.
  InboxMessage messageOf(ClaudeMessage m) => InboxMessage(
        id: m.id,
        text: m.text,
        date: DateTime.fromMillisecondsSinceEpoch(m.at),
        mine: m.by == ClaudeBy.me,
        sender: m.by == ClaudeBy.me ? '' : name,
        senderId: m.by == ClaudeBy.me ? '' : id,
        thread: m.root,
        cards: m.isTask ? [cardOf(dm.stateOf(m.id))] : const [],
        media: _mediaOf(m),
      );

  // --- pictures and files ---------------------------------------------------------------------------------------------

  /// Each message's files by a number of their own here, and back; where each is on this device once there.
  final Map<(String, int), int> _fileIds = {};
  final Map<int, (String, int)> _files = {};
  final Map<int, String> _paths = {};
  final Set<int> _fetching = {};
  int _nextFile = 1;
  int _fileOf(String message, int i) => _fileIds[(message, i)] ??= () {
        final n = _nextFile++;
        _files[n] = (message, i);
        return n;
      }();

  List<InboxMedia> _mediaOf(ClaudeMessage m) {
    final card = FileCard.fromJson(m.files);
    if (card == null) return const [];
    return [
      for (final (i, f) in card.files.indexed)
        InboxMedia(
          kind: InboxMedia.kindOf(f.mime),
          fileId: _fileOf(m.id, i),
          path: _paths[_fileOf(m.id, i)] ?? ClaudeFiles.cached(m.files!, i),
          name: f.name,
          size: f.size,
          width: f.width,
          height: f.height,
        ),
    ];
  }

  /// Whether pictures and files can be sent: in the app, with its account (a test says so itself).
  @visibleForTesting
  bool? filesOn;

  @override
  bool get canSendFiles => core.assistantCanAttach(who: assistant.who, started: _app != null, enabled: filesOn);

  @override
  bool get canSendFilesInThreads => canSendFiles;

  /// Words and pictures are what Claude reads: no voice messages or stickers.
  @override
  bool get canSendVoice => false;

  @override
  bool get canSendStickers => false;

  /// A task with pictures and files, [caption] its words.
  @override
  Future<void> sendFiles(String chatId, List<String> paths, {String caption = '', bool voice = false, bool sticker = false}) => _sendFiles(paths, caption);

  /// Pictures and files into a task's thread, [caption] with them.
  @override
  Future<void> sendFilesInThread(String chatId, String rootId, List<String> paths, {String caption = ''}) =>
      _sendFiles(paths, caption, root: dm.message(rootId)?.root ?? rootId);

  /// Puts the files up, then writes them: a card carries five, so more go on in the task's thread, the words with the
  /// first so Claude reads them together.
  Future<void> _sendFiles(List<String> paths, String caption, {String? root}) async {
    final upload = core.assistantUpload(paths: paths, caption: caption, root: root);
    final cards = [for (final group in upload.groups) await ClaudeFiles.put(group.paths)];
    String? task = root;
    for (final (n, card) in cards.indexed) {
      final group = upload.groups[n];
      final id = await dm.write(group.caption, root: task, files: card, model: pickedModel, effort: pickedEffort);
      task ??= id;
      for (final i in group.cache) {
        _paths[_fileOf(id, i)] = group.paths[i];
      }
    }
    if (upload.reveal) _revealNewTask();
    if (upload.unarchive) dm.archive(root!, on: false);
    if (upload.stop) stopTask(root!);
  }

  @override
  Future<String?> fileOf(int fileId) async {
    final had = _paths[fileId];
    if (had != null) return had;
    final at = _files[fileId];
    final card = at == null ? null : dm.message(at.$1)?.files;
    if (at == null || card == null) return null;
    try {
      final p = await ClaudeFiles.fetch(card, at.$2);
      _paths[fileId] = p;
      notifyListeners();
      return p;
    } catch (_) {
      return null;
    }
  }

  /// Brings [fileId] down as its bubble is first drawn: tried once a run of the app.
  @override
  void wantFile(int fileId) {
    if (_paths.containsKey(fileId) || !_fetching.add(fileId)) return;
    unawaited(fileOf(fileId));
  }

  /// Where a task stands, as a card under it.
  InboxCard cardOf(ClaudeTaskState s) {
    final cost = s.cost > 0 ? ' · \$${s.cost.toStringAsFixed(2)}' : '';
    final (title, color) = switch (s.status) {
      ClaudeTaskStatus.waiting => ('Waiting for a computer'.t, 0x8A8F98),
      ClaudeTaskStatus.running => ('Working'.t, 0x4F5BD5),
      ClaudeTaskStatus.asking => ('Waiting for your answer'.t, 0xE0A020),
      ClaudeTaskStatus.done => ('Done'.t, 0x2E9E5B),
      ClaudeTaskStatus.failed => ('Failed'.t, 0xD64545),
      ClaudeTaskStatus.stopped => ('Stopped'.t, 0x8A8F98),
    };
    final card = core.assistantCard(
      who: assistant.who, task: s.task, status: s.kind, doing: s.doing, away: dm.archived(s.task),
    );
    final action = switch (card.action) {
      core.AssistantControl.stop => 'Stop'.t,
      core.AssistantControl.archive => 'Archive'.t,
      core.AssistantControl.unarchive => 'Unarchive'.t,
    };
    return AssistantTaskCard(this,
      color: color,
      title: '$title$cost',
      text: card.text,
      footer: s.runner.isEmpty ? '' : 'On {computer}'.tf({'computer': s.runner}),
      buttons: [(text: action, url: card.url)],
    );
  }

  /// What Claude is doing on [thread]'s task, over its thread's box; over the chat's, how many tasks it works on.
  @override
  ({String words, bool live})? busyIn(String chatId, {String? thread}) {
    if (chatId != id) return null;
    final task = thread == null ? null : dm.message(thread)?.root ?? thread;
    final state = task == null ? null : dm.stateOf(task);
    final line = core.assistantLine(
      who: assistant.who, status: state?.kind, doing: state?.doing ?? '', runner: state?.runner ?? '',
      quiet: task == null ? null : dm.quietFor(task)?.inMilliseconds,
      ahead: state?.status == ClaudeTaskStatus.waiting ? dm.aheadOf(task!) : 0,
      running: dm.runningCount,
    );
    if (line == null) return null;
    final n = line.count, doing = line.words;
    final words = switch (line.activity) {
      core.AssistantActivity.tasks => n == 1 ? 'Working on 1 task'.t : 'Working on {n} tasks'.tf({'n': '$n'}),
      core.AssistantActivity.quiet => 'No word from {computer} for {n} min · reply to carry it on'.tf({'computer': doing.isEmpty ? name : doing, 'n': '$n'}),
      core.AssistantActivity.local => doing,
      core.AssistantActivity.working => assistant.isCodex ? 'Codex is working…'.t : 'Claude is working…'.t,
      core.AssistantActivity.thinking => assistant.isCodex ? 'Codex is thinking…'.t : 'Claude is thinking…'.t,
      core.AssistantActivity.doing => assistant.isCodex ? 'Codex is working · {doing}'.tf({'doing': doing}) : 'Claude is working · {doing}'.tf({'doing': doing}),
      core.AssistantActivity.waiting => n == 0
          ? 'Waiting for a computer'.t
          : n == 1 ? 'In line behind 1 other task'.t : 'In line behind {n} other tasks'.tf({'n': '$n'}),
    };
    return (words: words, live: line.live);
  }

  @override
  bool canStopIn(String chatId, {String? thread}) {
    if (chatId != id || thread == null) return false;
    return dm.stateOf(dm.message(thread)?.root ?? thread).status.open;
  }

  /// Stop, on the line over a task's thread's box.
  @override
  void stopIn(String chatId, {String? thread}) {
    if (canStopIn(chatId, thread: thread)) stopTask(dm.message(thread!)?.root ?? thread);
  }

  @override
  Future<void> load(String chatId, {bool older = false}) async {}

  @override
  Future<void> send(String chatId, String text) => _compose(text);

  Future<void> _compose(String text, {String? root}) async {
    final draft = core.assistantCompose(who: assistant.who, text: text, reply: root != null);
    if (draft == null) return;
    if (root == null) {
      await dm.write(draft.words, model: pickedModel, effort: pickedEffort);
    } else {
      await dm.reply(root, draft.words, model: pickedModel, effort: pickedEffort);
    }
    if (draft.report case final who?) {
      Analytics.instance.capture(who == core.Assistant.codex ? UsageEvent.codexTask : UsageEvent.claudeTask,
          {'model': pickedModel, 'effort': pickedEffort, 'reply': root != null});
    }
    if (draft.reveal) _revealNewTask();
  }

  void _revealNewTask() {
    // A new task is seen where it is written: not under a view that leaves it out.
    if (_view.reveal) setFilterIn(id, 'all');
  }

  @override
  bool get hasThreads => true;

  @override
  bool get canReply => true;

  @override
  Future<void> reply(String chatId, String messageId, String text) => replyInThread(chatId, messageId, text);

  @override
  Future<void> replyInThread(String chatId, String rootId, String text) => _compose(text, root: rootId);

  @override
  Future<void> markRead(String chatId) => dm.markRead();

  bool _watched = false;
  @override
  set watching(String? chatId) {
    _watched = chatId == id;
    if (_watched) unawaited(markRead(id));
  }

  @override
  Future<void> start(AppState app) async => startApp(app);

  @override
  Future<void> signOut() async {}
}
