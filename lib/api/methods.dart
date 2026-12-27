/// The API's methods (lib/api/api.dart): the app's texts and conversations, its settings and plugins, the other
/// networks (Telegram, Signal), friends on our own system and the relay server's hub, and what is on the screen.
library;

import 'dart:convert';
import 'package:uplink_core/uplink_core.dart' as core;
import '../platform_info.dart';

import '../agents/agents.dart';
import '../app_state.dart';
import '../friends/buddies.dart';
import '../inbox/inbox.dart';
import '../me/me.dart';
import '../net/net.dart';
import '../plugins/pack/pack.dart' show DevSource, InstalledPlugins, PackIssue, packAppStoreBuild, parsePack, registryIdOf;
import '../plugins/plugin.dart';
import '../plugins/registry.dart';
import '../friends/presence.dart';
import '../sms.dart';
import '../ui/common/common.dart' show toast;
import '../ui/inbox/inbox_ui.dart' show InboxChatScreen;
import '../app_version.dart' show appVersion;
import '../ui/shell/shell.dart';
import '../voice/channels.dart' show Voice;
import '../voice/hangout.dart' show HangoutMessage;
import 'api.dart';
import 'server.dart' show ApiServer;

// --- what the methods answer with ------------------------------------------------------------------------------------

// A person, a conversation of texts and one of its messages, another network's chat and one of its messages, and
// someone's presence, each as JSON. The field names are the API's, so changing one changes what clients read.
Map<String, Object?> personJson(Person p) => {'address': p.address, 'name': p.name};

Map<String, Object?> conversationJson(Conversation c) => {
      'thread': c.id,
      'date': c.date,
      'people': [for (final p in c.people) personJson(p)],
      'snippet': c.snippet,
      'unread': c.unread,
      'archived': c.archived,
      'pinned': c.pinned,
      'muted': c.muted,
      'error': c.error,
      'group': c.group,
    };

Map<String, Object?> messageJson(Message m) => {
      'id': m.id,
      'kind': m.kind,
      'address': m.address,
      'body': m.body,
      'date': m.date,
      'outgoing': m.outgoing,
      'state': m.state,
      'read': m.read,
      'attachments': [for (final a in m.attachments) {'id': a.id, 'type': a.type, 'name': a.name}],
      if (m.why != null) 'why': m.why,
      if (m.via != null) 'via': m.via,
      if (m.reactions.isNotEmpty) 'reactions': m.reactions,
    };

Map<String, Object?> chatJson(InboxChat c) => {
      'network': c.network,
      'chat': c.id,
      'title': c.title,
      'date': c.date,
      'snippet': c.snippet,
      'unread': c.unread,
      'group': c.group,
      'muted': c.muted,
      'lastFromMe': c.lastFromMe,
      'stranger': c.stranger,
    };

Map<String, Object?> inboxMessageJson(InboxMessage m) => {
      'id': m.id,
      'text': m.text,
      'date': m.date,
      'mine': m.mine,
      'sender': m.sender,
      'state': m.state,
      'media': [for (final x in m.media) {'kind': x.kind, 'fileId': x.fileId, 'name': x.name}],
      'reactions': [for (final r in m.reactions) {'emoji': r.emoji, 'count': r.count, 'mine': r.mine}],
      if (m.replyTo != null) 'replyTo': m.replyTo,
    };

Map<String, Object?>? presenceJson(InboxPresence? p) => p == null ? null : {'network': p.network, 'online': p.online, 'lastSeen': p.lastSeen, 'words': p.words()};

// --- small helpers ---------------------------------------------------------------------------------------------------

// A parameter read as a whole number or as words; one missing, with no fallback, is a bad_params error.
int _int(Map<String, Object?> p, String k, [int? fallback]) => (p[k] as num?)?.toInt() ?? fallback ?? (throw ApiError('bad_params', '"$k" is needed'));
String _str(Map<String, Object?> p, String k) => (p[k] as String?) ?? (throw ApiError('bad_params', '"$k" is needed'));

/// The network a call names in "network", which must be signed in: an [ApiError] where it isn't one or isn't.
InboxNetwork _network(Map<String, Object?> p) {
  final id = _str(p, 'network');
  final n = Inbox.instance.named(id);
  final refusal = core.apiCheckNetwork(id: id, name: n?.name, ready: n?.state == InboxState.ready);
  if (refusal != null) _refused(refusal);
  return n!;
}

Never _refused(core.ApiRoute response) {
  final error = jsonDecodeObject(response.answer!)['error'] as Map;
  throw ApiError(error['code'] as String, error['message'] as String);
}

/// The app's shell, for the methods that change what is on the screen; fails while no screen is open.
AppShellState _shell() => AppShellState.live ?? (throw const ApiError('failed', 'The app\'s screens are not open.'));

/// Every method, for the app [app].
List<ApiMethod> appMethods(AppState app) {
  final store = AppStore(app);
  final plugins = PluginRegistry.instance;
  GhostPlugin plugin(String id) => plugins.plugins.where((x) => x.id == id).firstOrNull ?? (throw ApiError('not_found', 'No plugin called "$id". plugins.list gives them.'));

  return [
    // --- the app -----------------------------------------------------------------------------------------------------
    apiMethod(
      'app.info',
      run: (_) async {
        final status = await Sms.instance.status();
        return {
          'version': appVersion,
          'platform': PlatformInfo.operatingSystem,
          'osVersion': PlatformInfo.operatingSystemVersion,
          'defaultSms': status.usable,
          'username': Me.instance.username,
          'networks': [for (final n in Inbox.instance.networks) if (!n.soon) {'id': n.id, 'name': n.name, 'state': n.state.name, 'account': n.account}],
        };
      },
    ),
    apiMethod(
      'app.prefs.get',
      run: (p) async {
        final key = p['key'] as String?;
        if (key != null) return {key: app.choice(key, '')};
        return app.withPrefix((p['prefix'] as String?) ?? '');
      },
    ),
    apiMethod(
      'app.prefs.set',
      run: (p) async {
        app.set(_str(p, 'key'), _str(p, 'value'));
        return null;
      },
    ),
    apiMethod(
      'app.log',
      run: (p) async {
        final (lines, _) = await Sms.instance.devLogRead(appVersion);
        return lines;
      },
    ),
    apiMethod(
      'app.update',
      run: (_) async {
        final u = await Sms.instance.update();
        return {'phase': u.phase, 'current': u.current, 'available': u.available, 'progress': u.progress, 'error': u.error, 'auto': u.auto, 'source': u.source};
      },
    ),

    // --- conversations of texts --------------------------------------------------------------------------------------
    apiMethod(
      'conversations.list',
      run: (p) async {
        final page = await Sms.instance.conversationsPage(limit: _int(p, 'limit', 50), offset: _int(p, 'offset', 0), archived: p['archived'] == true);
        return {'items': [for (final c in page.items) conversationJson(c)], 'next': page.next};
      },
    ),
    apiMethod(
      'conversations.get',
      run: (p) async {
        final c = await Sms.instance.conversation(_int(p, 'thread'));
        return c == null ? null : conversationJson(c);
      },
    ),
    apiMethod('conversations.messages', run: (p) async => [for (final m in await Sms.instance.messages(_int(p, 'thread'), limit: _int(p, 'limit', 100))) messageJson(m)]),
    apiMethod('conversations.threadFor', run: (p) async => Sms.instance.threadFor([for (final a in p['addresses'] as List) '$a'])),
    apiMethod(
      'conversations.markRead',
      run: (p) async {
        await Sms.instance.markRead(_int(p, 'thread'));
        return null;
      },
    ),
    apiMethod(
      'conversations.archive',
      run: (p) async {
        await Sms.instance.archive(_int(p, 'thread'), p['archived'] == true);
        return null;
      },
    ),
    for (final flag in const ['pinned', 'muted'])
      apiMethod(
        'conversations.${flag == 'pinned' ? 'pin' : 'mute'}',
        run: (p) async {
          await Sms.instance.threadFlag(flag, _int(p, 'thread'), p['on'] == true);
          return null;
        },
      ),
    apiMethod(
      'conversations.rename',
      run: (p) async {
        await Sms.instance.setThreadName(_int(p, 'thread'), _str(p, 'name'));
        return null;
      },
    ),
    apiMethod(
      'conversations.draft',
      run: (p) async {
        final thread = _int(p, 'thread');
        if (p['text'] is String) await Sms.instance.setDraft(thread, p['text'] as String);
        return Sms.instance.draft(thread);
      },
    ),
    apiMethod(
      'conversations.delete',
      run: (p) async {
        await Sms.instance.deleteThread(_int(p, 'thread'));
        return null;
      },
    ),

    // --- sending -----------------------------------------------------------------------------------------------------
    apiMethod('messages.send', run: (p) async => Sms.instance.send([for (final a in p['addresses'] as List) '$a'], _str(p, 'body'))),
    apiMethod(
      'messages.delete',
      run: (p) async {
        await Sms.instance.deleteMessage(Message(id: _int(p, 'id'), kind: _str(p, 'kind'), address: '', body: '', date: DateTime.now(), outgoing: false, state: 'sent'));
        return null;
      },
    ),

    // --- contacts ----------------------------------------------------------------------------------------------------
    apiMethod('contacts.get', run: (p) async => personJson(await Sms.instance.contact(_str(p, 'address')))),
    apiMethod('presence.get', run: (p) async => presenceJson(Presence.of(_str(p, 'address')))),

    // --- plugins and the filters -------------------------------------------------------------------------------------
    apiMethod(
      'plugins.list',
      run: (_) async => [
        for (final x in plugins.plugins) {'id': x.id, 'name': x.name, 'description': x.description, 'on': plugins.isOn(x, store), 'prefs': app.withPrefix('plugin_${x.id}_'), 'source': x.source.name, 'version': x.version},
      ],
    ),
    apiMethod(
      'plugins.set',
      run: (p) async {
        plugins.setOn(plugin(_str(p, 'id')), store, p['on'] == true);
        return null;
      },
    ),
    apiMethod(
      'plugins.pref',
      run: (p) async {
        final prefs = plugins.prefsOf(plugin(_str(p, 'id')), store);
        if (p['value'] is String) prefs.set(_str(p, 'key'), p['value'] as String);
        return prefs.get(_str(p, 'key'));
      },
    ),
    apiMethod(
      'filters.classify',
      run: (p) async {
        // A text someone sent (outgoing: false), so plugins from other developers see it as they would theirs.
        final facts = MessageFacts(thread: 0, senders: [(p['from'] as String?) ?? '+15555550100'], text: _str(p, 'text'), contact: p['contact'] == true, outgoing: false);
        final tags = plugins.classify(facts, store);
        return {'tags': {for (final n in tags.names) n: tags.detail(n)}, 'section': plugins.sectionOf(facts, tags, store)?.id};
      },
    ),
    // Loading a plugin being made, as Settings › Developer › Plugins in development does. Never in an App
    // Store build, which has no plugins in development.
    if (!packAppStoreBuild) ...[
      apiMethod(
        'plugins.devInstall',
        run: (p) async {
          final plan = core.apiDevPack(
            developer: app.flag('dev_mode', fallback: false),
            remove: false,
            pack: p['pack'] == null ? null : jsonEncode(p['pack']),
            text: p['text'] as String?,
          );
          if (plan.status != 200) _refused(plan);
          final input = jsonDecodeObject(plan.answer!)['result'] as Map;
          final bytes = utf8.encode(input['text'] as String);
          List<Map<String, Object?>> issues(List<PackIssue> all) => [for (final i in all) i.toJson()];
          if (p['dryRun'] == true) {
            final parse = parsePack(bytes, appVersion: appVersion);
            final id = parse.pack?.id;
            return {'ok': parse.ok, 'id': id, 'plugin': id == null ? null : registryIdOf(id), 'on': false, 'issues': issues(parse.issues)};
          }
          final wanted = p['on'] == true;
          final installed = InstalledPlugins.instance;
          final outcome = await installed.loadDev(bytes, const DevSource('api'), on: wanted);
          // An invalid pack is not an error: what is wrong with it is the answer. Refused outright (developer mode,
          // the caps), it is.
          if (!outcome.ok && outcome.code != 'invalid') throw ApiError('failed', outcome.message);
          final plugin = outcome.plugin;
          final on = plugin != null && plugins.isOn(plugin, store);
          final id = plugin?.id.substring(1) ?? input['id'] as String?;
          return {
            'ok': outcome.ok,
            'id': id,
            'plugin': id == null ? null : registryIdOf(id),
            'on': on,
            if (wanted && plugin != null && !on) 'needs': 'consent on the phone',
            'issues': issues(outcome.issues),
          };
        },
      ),
      apiMethod(
        'plugins.devRemove',
        run: (p) async {
          final plan = core.apiDevPack(developer: app.flag('dev_mode', fallback: false), remove: true);
          if (plan.status != 200) _refused(plan);
          final id = _str(p, 'id');
          final installed = InstalledPlugins.instance;
          if (installed.devOf(id) == null) throw ApiError('not_found', 'No plugin in development called "$id". plugins.list gives them, without their x.');
          final outcome = await installed.removeDev(id);
          if (!outcome.ok) throw ApiError('failed', outcome.message);
          return null;
        },
      ),
    ],

    // --- Telegram, Signal and the rest -------------------------------------------------------------------------------
    apiMethod(
      'networks.list',
      run: (_) async => [
        for (final n in Inbox.instance.networks)
          if (!n.soon) {'id': n.id, 'name': n.name, 'state': n.state.name, 'account': n.account, 'chats': n.state == InboxState.ready ? n.chats.length : 0},
      ],
    ),
    apiMethod(
      'networks.chats',
      run: (p) async {
        final n = _network(p);
        return [for (final c in n.shownChats) chatJson(c)];
      },
    ),
    apiMethod(
      'networks.messages',
      run: (p) async {
        final n = _network(p);
        final chat = _str(p, 'chat');
        await n.load(chat);
        return [for (final m in await n.heldMessages(chat)) inboxMessageJson(m)];
      },
    ),
    apiMethod(
      'networks.send',
      run: (p) async {
        await _network(p).send(_str(p, 'chat'), _str(p, 'text'));
        return null;
      },
    ),
    apiMethod(
      'networks.reply',
      run: (p) async {
        await _network(p).reply(_str(p, 'chat'), _str(p, 'message'), _str(p, 'text'));
        return null;
      },
    ),
    apiMethod(
      'networks.react',
      run: (p) async {
        await _network(p).react(_str(p, 'chat'), _str(p, 'message'), _str(p, 'emoji'), remove: p['remove'] == true);
        return null;
      },
    ),
    apiMethod(
      'networks.markRead',
      run: (p) async {
        await _network(p).markRead(_str(p, 'chat'));
        return null;
      },
    ),
    apiMethod(
      'networks.group',
      run: (p) async {
        final g = await _network(p).groupDetails(_str(p, 'chat'));
        if (g == null) return null;
        return {
          'title': g.title,
          'description': g.description,
          'timer': g.timer,
          'people': [
            for (final x in g.people) {'id': x.id, 'name': x.name, 'number': x.number, 'admin': x.admin, 'owner': x.owner, 'me': x.me},
          ],
          'admin': g.admin,
          'announcementsOnly': g.announcementsOnly,
          'editInfoAdminsOnly': g.editInfoAdminsOnly,
          'addPeopleAdminsOnly': g.addPeopleAdminsOnly,
          'inviteLink': g.inviteLink,
          'can': {'editInfo': g.canEditInfo, 'addPeople': g.canAddPeople, 'removePeople': g.canRemovePeople, 'setAdmins': g.canSetAdmins, 'changeRules': g.canChangeRules},
        };
      },
    ),
    apiMethod(
      'networks.changeGroup',
      run: (p) async {
        final c = (p['change'] as Map).cast<String, Object?>();
        List<String> ids(String k) => [for (final x in (c[k] as List?) ?? const []) '$x'];
        await _network(p).changeGroup(
          _str(p, 'chat'),
          GroupChange(
            title: c['title'] as String?,
            description: c['description'] as String?,
            timer: (c['timer'] as num?)?.toInt(),
            add: ids('add'),
            remove: ids('remove'),
            admin: ids('admin'),
            unadmin: ids('unadmin'),
            announcementsOnly: c['announcementsOnly'] as bool?,
          ),
        );
        return null;
      },
    ),

    // --- our own system: friends and the relay server's hub ----------------------------------------------------------
    apiMethod(
      'friends.list',
      run: (_) async => [
        // Each by its own install's name: never another entry under the same username (found in review, 2026-11-23).
        for (final b in Buddies.instance.all) {'username': b.username, 'name': b.name, 'state': b.state, 'presence': presenceJson(Presence.ofId(b.id))},
      ],
    ),
    apiMethod(
      'net.status',
      run: (_) async {
        final net = Net.instance;
        return {
          'id': net.id,
          'hub': net.hubUrl,
          'hubState': net.hub?.state.value.name,
          'routes': [for (final c in net.board?.carriers ?? const []) {'id': c.id, 'state': c.state.value.name}],
          // Each one's presence by its own install's name, not by the address the routes hold it under, which may be a
          // group's word for it (found in review, 2026-11-23).
          'peers': [for (final x in net.people) {'id': x.id, 'name': x.name, 'address': x.address, 'presence': presenceJson(Presence.ofId(x.id))}],
          'error': net.error,
        };
      },
    ),

    // --- what is on the screen ---------------------------------------------------------------------------------------
    apiMethod(
      'ui.openConversation',
      run: (p) async {
        final thread = _int(p, 'thread');
        final c = await Sms.instance.conversation(thread);
        _shell().openThread(thread, c?.people ?? const []);
        return null;
      },
    ),
    apiMethod(
      'ui.openChat',
      run: (p) async {
        final n = _network(p);
        final chat = _str(p, 'chat');
        _shell().show(
          InboxChatScreen(network: n, chatId: chat),
          showing: 'inbox:${n.id}:$chat',
        );
        return null;
      },
    ),
    apiMethod(
      'ui.openSettings',
      run: (p) async {
        _shell().settings(p['section'] as String?);
        return null;
      },
    ),
    apiMethod(
      'ui.compose',
      run: (p) async {
        _shell().compose(body: p['body'] as String?);
        return null;
      },
    ),
    apiMethod(
      'ui.home',
      run: (_) async {
        final s = _shell();
        s.close();
        s.go('messages');
        return null;
      },
    ),
    apiMethod(
      'ui.toast',
      run: (p) async {
        final s = _shell();
        if (!s.mounted) throw const ApiError('failed', 'The app\'s screens are not open.');
        toast(s.context, _str(p, 'text'));
        return null;
      },
    ),

    // --- delegated agents & Circle space sync (core) -----------------------------------------------------------------
    ...agentApiMethods(),
  ];
}

/// Shared bootstrap for mobile and desktop (lib/main.dart & lib/desktop/main.dart):
/// loads persisted delegated agents & tokens from secure storage, ensures
/// `agent.*` / `agents.*` / `circles.*` API methods are registered, and applies
/// the local HTTP gateway state.
Future<void> startAgentsGateway(AppState state, {bool applyServer = true}) async {
  await AgentsManager.instance.start(state);
  for (final m in agentApiMethods()) {
    if (Api.instance.method(m.name) == null) Api.instance.register(m);
  }
  if (applyServer) await ApiServer.instance.apply(state);
}

Map<String, Object?> _agentRecordJson(LocalAgentRecord r, {bool includeToken = false}) => {
      'id': r.id,
      'name': r.name,
      'kind': r.kind,
      'hue': r.hue,
      'principalId': r.delegation.principalId,
      'principalName': r.delegation.principalName,
      'allCircles': r.delegation.allCircles,
      'circles': r.delegation.circles,
      'spaces': r.delegation.spaces,
      'issuedAt': r.delegation.issuedAt,
      if (r.delegation.expiresAt != null) 'expiresAt': r.delegation.expiresAt,
      'revoked': r.revoked,
      if (r.revokedAt != null) 'revokedAt': r.revokedAt,
      if (r.lastUsedAt != null) 'lastUsedAt': r.lastUsedAt,
      if (includeToken) 'token': r.token,
    };

Map<String, Object?> _spaceMessageJson(HangoutMessage m, {required String circleSeed, required String spaceSeed, required String chatRoom}) => {
      'id': m.id,
      'from': m.from,
      'name': m.name,
      'text': m.text,
      'at': m.at,
      if (m.thread != null) 'thread': m.thread,
      if (m.reply != null) 'replyTo': m.reply!.id,
      if (m.edited != null) 'edited': m.edited,
      if (m.agent != null)
        'agent': {
          'agentId': m.agent!.agentId,
          'agentName': m.agent!.agentName,
          'kind': m.agent!.kind,
          'hue': m.agent!.hue,
          'principalId': m.agent!.principalId,
          'principalName': m.agent!.principalName,
          'verified': m.agent!.verifiedFor(m.from, circleSeed: circleSeed, spaceSeed: spaceSeed, at: m.at, chatRoom: chatRoom, messageId: m.id),
        },
    };

/// Resolves the active [LocalAgentRecord] for an `agent.*` API call: uses the
/// server-authenticated agent when called with an agent token, or looks up
/// `agentId` when called with the master API token.
LocalAgentRecord _resolveAgent(Map<String, Object?> p, AgentsManager mgr) {
  final authed = p[Api.authenticatedAgentParam];
  if (authed is LocalAgentRecord) return authed;
  final id = p['agentId'] as String?;
  if (id == null || id.isEmpty) {
    throw const ApiError('bad_params', 'Authenticate with an agent token or pass "agentId".');
  }
  final rec = mgr.byId(id);
  if (rec == null || !rec.activeAt()) {
    throw ApiError('unauthorized', 'No active delegated agent with id "$id".');
  }
  return rec;
}

/// Core API methods for delegated agents (`agent.*`) and Circle agent management (`agents.*`, `circles.*`).
///
/// Agent-facing endpoints (`agent.*`) expose and accept ONLY opaque 32-hex
/// `circleId` and `spaceId` handles, never secret Circle or Space seeds.
List<ApiMethod> agentApiMethods({AgentsManager? manager}) {
  AgentsManager mgr() => manager ?? AgentsManager.instance;
  return [
    apiMethod(
      'agent.me',
      run: (p) async {
        final rec = _resolveAgent(p, mgr());
        final spaces = mgr().accessibleSpaces(rec);
        return {..._agentRecordJson(rec), 'accessibleSpaces': spaces.length};
      },
    ),
    apiMethod(
      'agent.spaces.list',
      run: (p) async {
        final rec = _resolveAgent(p, mgr());
        return [
          for (final entry in mgr().accessibleSpaces(rec))
            {
              'circleId': AgentDelegation.circleHandle(entry.circle.seed),
              'circleName': entry.circle.name,
              'spaceId': AgentDelegation.spaceHandle(entry.space.seed),
              'spaceName': entry.space.name,
              'kind': entry.space.kind.name,
              'mode': entry.space.agentMode.name,
              if (entry.space.section != null) 'section': entry.space.section,
            },
        ];
      },
    ),
    apiMethod(
      'agent.spaces.messages',
      run: (p) async {
        final rec = _resolveAgent(p, mgr());
        final spaceId = _str(p, 'spaceId');
        final circleId = p['circleId'] as String?;
        final resolved = mgr().resolveSpace(rec, spaceId: spaceId, circleId: circleId);
        if (resolved == null) {
          throw const ApiError('unauthorized', 'Space is not accessible to this agent (it may be human-only, read-only, paid, or outside delegation scope).');
        }
        final msgs = mgr().readMessages(
          rec,
          resolved,
          limit: _int(p, 'limit', 50),
          after: (p['after'] as num?)?.toInt(),
          afterId: p['afterId'] as String?,
          thread: p['thread'] as String?,
        );
        final chatRoom = resolved.circle.channelOf(resolved.space).chatRoom;
        return [
          for (final m in msgs)
            _spaceMessageJson(m, circleSeed: resolved.circle.seed, spaceSeed: resolved.space.seed, chatRoom: chatRoom),
        ];
      },
    ),
    apiMethod(
      'agent.spaces.poll',
      run: (p) async {
        final rec = _resolveAgent(p, mgr());
        final after = (p['after'] as num?)?.toInt() ?? 0;
        final afterId = p['afterId'] as String?;
        final cap = _int(p, 'limit', 50);
        final excludeSelf = p['excludeSelf'] != false;
        final onlySpace = p['spaceId'] as String?;
        final targets = onlySpace != null && onlySpace.isNotEmpty
            ? [?mgr().resolveSpace(rec, spaceId: onlySpace)]
            : mgr().accessibleSpaces(rec);
        if (onlySpace != null && onlySpace.isNotEmpty && targets.isEmpty) {
          throw const ApiError('unauthorized', 'Space is not accessible to this agent.');
        }
        final combined = <Map<String, Object?>>[];
        // Nothing may be awaited from here to the last read: that [targets] may be read was settled just now.
        for (final entry in targets) {
          final sId = AgentDelegation.spaceHandle(entry.space.seed);
          final cId = AgentDelegation.circleHandle(entry.circle.seed);
          final chatRoom = entry.circle.channelOf(entry.space).chatRoom;
          // Fetch cap + 1 per space oldest-first so we can detect hasMore accurately.
          final msgs = mgr().readMessages(
            rec,
            entry,
            limit: cap,
            after: after,
            afterId: afterId,
            excludeSelf: excludeSelf,
            lookAhead: true,
          );
          for (final m in msgs) {
            combined.add({
              'circleId': cId,
              'circleName': entry.circle.name,
              'spaceId': sId,
              'spaceName': entry.space.name,
              'mode': entry.space.agentMode.name,
              ..._spaceMessageJson(m, circleSeed: entry.circle.seed, spaceSeed: entry.space.seed, chatRoom: chatRoom),
            });
          }
        }
        return combined;
      },
    ),
    apiMethod(
      'agent.spaces.send',
      run: (p) async {
        final rec = _resolveAgent(p, mgr());
        final spaceId = _str(p, 'spaceId');
        final circleId = p['circleId'] as String?;
        final cards = p['cards'] is List ? p['cards'] as List<Object?> : const <Object?>[];
        final outcome = await mgr().sendAsAgent(
          rec,
          spaceId: spaceId,
          circleId: circleId,
          text: _str(p, 'text'),
          replyTo: p['replyTo'] as String?,
          thread: p['thread'] as String?,
          cards: cards,
        );
        if (outcome.error != null || outcome.message == null) {
          throw ApiError(core.apiAgentError(outcome.error ?? ''), outcome.error ?? 'Failed to send agent message.');
        }
        final resolved = mgr().resolveSpace(rec, spaceId: spaceId, circleId: circleId);
        final cSeed = resolved?.circle.seed ?? '';
        final sSeed = resolved?.space.seed ?? '';
        final chatRoom = resolved == null ? '' : resolved.circle.channelOf(resolved.space).chatRoom;
        return _spaceMessageJson(outcome.message!, circleSeed: cSeed, spaceSeed: sSeed, chatRoom: chatRoom);
      },
    ),

    // --- master-only management methods ------------------------------------------------------------------------------
    apiMethod('agents.list', run: (_) async => [for (final r in mgr().all) _agentRecordJson(r)]),
    apiMethod(
      'agents.create',
      run: (p) async {
        final ttlHours = p['ttlHours'] as int?;
        final circlesScope = (p['circles'] as List?)?.cast<String>() ?? const <String>[];
        final spacesScope = (p['spaces'] as List?)?.cast<String>() ?? const <String>[];
        final allCircles = p['allCircles'] as bool?;
        try {
          final rec = await mgr().create(
            name: _str(p, 'name'),
            kind: (p['kind'] as String?) ?? 'custom',
            hue: (p['hue'] as String?) ?? 'purple',
            allCircles: allCircles,
            circlesScope: circlesScope,
            spacesScope: spacesScope,
            ttl: ttlHours != null ? Duration(hours: ttlHours) : null,
          );
          return _agentRecordJson(rec, includeToken: true);
        } on ArgumentError catch (e) {
          throw ApiError('bad_params', '${e.message ?? e}');
        }
      },
    ),
    apiMethod('agents.revoke', run: (p) async => {'revoked': await mgr().revoke(_str(p, 'agentId'))}),
    apiMethod(
      'circles.list',
      run: (_) async => [
        for (final c in mgr().circles.all)
          {
            'seed': c.seed,
            'circleId': AgentDelegation.circleHandle(c.seed),
            'name': c.name,
            'spaces': [
              for (final s in c.spaces)
                {
                  'seed': s.seed,
                  'spaceId': AgentDelegation.spaceHandle(s.seed),
                  'name': s.name,
                  'kind': s.kind.name,
                  'mode': s.agentMode.name,
                  if (s.section != null) 'section': s.section,
                  'roomOpen': Voice.instance.hangoutFor(c.channelOf(s)) != null,
                },
            ],
          },
      ],
    ),
    apiMethod(
      'circles.setAgentMode',
      run: (p) async {
        final c = mgr().circles.bySeed(_str(p, 'circleSeed'));
        if (c == null) throw const ApiError('not_found', 'Circle not found.');
        final mode = SpaceAgentMode.of(_str(p, 'mode'));
        final ok = await mgr().circles.setAgentMode(c, _str(p, 'spaceSeed'), mode);
        if (!ok) throw const ApiError('failed', 'Could not update space participation mode.');
        return {'ok': true, 'mode': mode.name};
      },
    ),
  ];
}
