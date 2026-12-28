// The two ways a page, an issue or a build is drawn in a chat (lib/ui/work): the Ledger, which is how it is until the
// person says otherwise, and the Working card; a run of bots' posts as one list; and connecting an app. With
// --update-goldens the screens are kept as pictures in build/work.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glacier/glacier.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/looks.dart' show ghostAttrs;
import 'package:ghost_messaging/github/github.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/main.dart' show ghostTypography;
import 'package:ghost_messaging/notion/notion.dart';
import 'package:ghost_messaging/platform_info_web.dart' as browser;
import 'package:ghost_messaging/plugins/embeds.dart';
import 'package:ghost_messaging/plugins/github.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/ui/chat/flat_line.dart';
import 'package:ghost_messaging/ui/chat/link_cards.dart';
import 'package:ghost_messaging/ui/inbox/github_settings.dart';
import 'package:ghost_messaging/ui/inbox/inbox_cards.dart' show InboxCardView;
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/work/work_card.dart';
import 'package:ghost_messaging/ui/work/work_embed.dart';
import 'package:ghost_messaging/ui/work/work_ledger.dart';
import 'package:ghost_messaging/ui/work/work_parts.dart';
import 'package:ghost_messaging/ui/work/work_prefs.dart';
import 'package:ghost_messaging/ui/work/work_settings.dart';
import 'package:ghost_messaging/ui/work/work_source.dart';
import 'package:ghost_messaging/ui/work/work_watch.dart';
import 'package:ghost_messaging/ui/settings/settings.dart' show SettingsScreen;
import 'package:ghost_messaging/work/work.dart';
import 'package:ghost_messaging/work/work_link.dart';
import 'package:ghost_messaging/work/work_net.dart';

import '../../inbox/cards.dart';
import '../../support/list_harness.dart';

const _hex = '0123456789abcdef0123456789abcdef', _id = '01234567-89ab-cdef-0123-456789abcdef';
const _page = 'https://app.notion.com/p/The-map-page-$_hex?pvs=6&n=slack';
final _hexB = 'b' * 32, _hexC = 'c' * 32;
final _token = 'ntn_${'a' * 43}';

/// Slack, holding what it is given.
class _Slack extends InboxNetwork {
  _Slack(this.list);
  final List<InboxMessage> list;
  final read = <String>[];
  @override
  String get id => 'slack';
  @override
  String get name => 'Slack';
  @override
  InboxState get state => InboxState.ready;
  @override
  String? get error => null;
  @override
  String? get account => '@matt';
  @override
  List<InboxChat> get chats => [InboxChat(network: 'slack', id: 'c', title: '#alerts', date: list.last.date, group: true)];
  @override
  List<InboxMessage> messagesOf(String chatId) => List.of(list);
  @override
  Future<void> load(String chatId, {bool older = false}) async {}
  @override
  Future<void> send(String chatId, String text) async {}
  @override
  bool get canReact => true;
  @override
  Future<void> react(String chatId, String messageId, String emoji, {bool remove = false}) async {}
  @override
  Future<void> markRead(String chatId) async => read.add(chatId);
  @override
  set watching(String? chatId) {}
  @override
  Future<void> start(AppState app) async {}
  @override
  Future<void> signOut() async {}
  void say(InboxMessage m) {
    list.add(m);
    notifyListeners();
  }

  @override
  bool canDeleteForEveryone(String chatId, InboxMessage message) => true;
  @override
  Future<void> deleteMessage(String chatId, String messageId, {bool forEveryone = false}) async {
    list.removeWhere((m) => m.id == messageId);
    notifyListeners();
  }
}

DateTime _at(int minutes) => DateTime(2026, 12, 24, 9).add(Duration(minutes: minutes));
InboxMessage _post(String id, int minutes, String from, Map<String, Object?> card, [String text = '']) =>
    InboxMessage(id: id, text: text, date: _at(minutes), mine: false, sender: from, senderId: 'B$from', cards: [cardOf(card)]);
InboxMessage _said(String id, int minutes, String text) => InboxMessage(id: id, text: text, date: _at(minutes), mine: false, sender: 'Maya Chen', senderId: 'U1');

InboxMessage _notion([String id = 'n1', int at = 1]) => _post(id, at, 'Notion', {
      'text': 'The map page ($_page)',
      'fields': [
        {'title': 'User Device Type', 'value': 'Mobile: Android', 'short': true},
        {'title': 'Priority', 'value': 'High', 'short': true},
        {'title': 'Attachments', 'value': 'Screenshot_1.jpg, Screenshot_2.jpg', 'short': true},
        {'title': 'Platform', 'value': 'Mobile app', 'short': true},
        {'title': '', 'value': 'Show 5 more edits… ($_page)', 'short': false},
      ],
      'images': [{'url': 'https://www.notion.so/images/logo-for-slack-integration.png', 'alt': 'Notion'}],
      'buttons': [{'text': 'Open in Notion', 'url': _page}],
      'footer': 'Anonymous added in :speech_balloon: User Feedback (https://app.notion.com/ds/$_hexB/$_hexC?db=$_hexC&pvs=6&n=slack) ·',
    }, 'Anonymous added in 💬 User Feedback ·');

List<InboxMessage> _alerts() => [
      _said('h1', 0, 'Morning. I will keep an eye on the build today.'),
      _notion(),
      _post('s1', 12, 'Sentry', {'title': 'TypeError: route is undefined', 'link': 'https://harbor.sentry.io/issues/4509/', 'text': 'submit(RoutePlanner)', 'footer': 'MOBILE-4KD via High priority', 'color': '#e03e2f'}),
      _post('v1', 20, 'Vercel', {'title': 'web deployed to production', 'link': 'https://vercel.com/harbor/web/7Hk2mQpXv9TzRb4LnWc8JdYf3s', 'text': 'Tighten the route planner'}),
      _post('e1', 41, 'Expo', {'title': 'iOS build finished', 'link': 'https://expo.dev/accounts/harbor/projects/mobile/builds/0a1b2c3d-0000-4000-8000-000000000001', 'text': 'preview, 2.4.0 (118)'}),
      _post('l1', 63, 'Linear', {'title': 'MOB-412 The switch closes the wrong side', 'link': 'https://linear.app/harbor/issue/MOB-412/the-switch', 'fields': [{'title': 'Status', 'value': 'In progress', 'short': true}, {'title': 'Assignee', 'value': 'Jo Park', 'short': true}]}),
      _post('g1', 91, 'GitHub', {'title': 'Pull request merged: Tighten the route planner', 'link': 'https://github.com/harbor/mobile/pull/1284'}),
    ];

/// Notion, answered here: one page, whose status can be changed.
class _NotionApi {
  var status = 'In progress';
  final sent = <(String, String, Object?)>[];
  int signedIn = 200;

  Future<({int status, String body, Duration? wait})> call(String method, Uri url, Map<String, String> headers, String? body) async {
    if (method != 'GET') sent.add((method, url.path, body == null ? null : jsonDecode(body)));
    List<Object?> words(String s) => [{'plain_text': s}];
    Object? said;
    if (method == 'PATCH') {
      status = switch ((jsonDecode(body!) as Map)['properties']) { {'Status': {'status': {'id': 's3'}}} => 'Shipped', _ => status };
      said = const {};
    } else if (url.path == '/v1/users/me') {
      said = {'id': 'b', 'bot': {'workspace_id': 'w', 'workspace_name': 'Harbor', 'owner': {'type': 'user', 'user': {'id': 'u', 'name': 'Matt'}}}};
    } else if (url.path == '/v1/pages/$_id') {
      said = {
        'url': _page, 'last_edited_time': '2026-12-24T09:10:00.000Z', 'parent': {'type': 'data_source_id', 'data_source_id': 'd' * 32},
        'properties': {
          'Name': {'type': 'title', 'title': words('The map page')},
          'Status': {'type': 'status', 'status': {'id': 's', 'name': status, 'color': 'blue'}},
          'Priority': {'type': 'select', 'select': {'id': 'p1', 'name': 'High', 'color': 'blue'}},
          'Assignee': {'type': 'people', 'people': const []},
          'Screen': {'type': 'rich_text', 'rich_text': words('Map')},
        },
      };
    } else if (url.path.startsWith('/v1/data_sources/')) {
      said = {
        'title': words('User Feedback'),
        'properties': {
          'Status': {'type': 'status', 'status': {
            'options': [{'id': 's1', 'name': 'Not started'}, {'id': 's2', 'name': 'In progress'}, {'id': 's3', 'name': 'Shipped'}],
            'groups': [{'option_ids': ['s1']}, {'option_ids': ['s2']}, {'option_ids': ['s3']}],
          }},
          'Priority': {'type': 'select', 'select': {'options': [{'id': 'p0', 'name': 'Urgent'}, {'id': 'p1', 'name': 'High'}, {'id': 'p2', 'name': 'Low'}]}},
        },
      };
    } else if (url.path.endsWith('/children')) {
      said = {'results': [{'type': 'paragraph', 'paragraph': {'rich_text': words('The form is too tight on a phone, and the list jumps as it loads.')}}]};
    }
    return (status: said == null ? 404 : signedIn, body: jsonEncode(said ?? const {}), wait: null);
  }
}

Finder _key(String k) => find.byKey(ValueKey(k));

Future<void> _fonts() async {
  for (final (name, file) in const [
    ('Inter Variable', 'assets/fonts/InterVariable-latin.ttf'), ('JetBrains Mono Variable', 'assets/fonts/JetBrainsMonoVariable-latin.ttf'), ('Arimo', 'assets/fonts/ArimoVariable.ttf'),
    ('Ghost Emoji Noto', 'assets/emoji/NotoColor.ttf'),
  ]) {
    await (FontLoader(name)..addFont(File(file).readAsBytes().then((b) => ByteData.view(b.buffer)))).load();
  }
}

void main() {
  setUpAll(_fonts);
  late List<String> opened;
  late Map<String, String> vault;
  setUp(() {
    ListPhone([]).install();
    opened = [];
    vault = {};
    final before = PluginRegistry.instance;
    PluginRegistry.instance = PluginRegistry(const [EmbedsPlugin()]);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      final a = call.arguments;
      switch (call.method) {
        case 'openLink':
          opened.add((a as Map)['url'] as String);
          return true;
        case 'secretRead':
          return vault[(a as Map)['name'] ?? a['key']];
        case 'secretKeep':
          vault[((a as Map)['name'] ?? a['key']) as String] = '${a['value']}';
          return true;
      }
      return null;
    });
    addTearDown(() async {
      PluginRegistry.instance = before;
      Work.sendOverride = null;
      await Work.leave('');
      await GitHub.leave('');
    });
  });

  Future<AppState> chat(WidgetTester t, List<InboxMessage> list, {Size size = const Size(1080, 900), String platform = 'desktop', String theme = 'dark', AppState? app, _Slack? net}) async {
    final state = app ?? AppState()..set('theme', theme);
    final sheet = await loadSheet(t);
    await pumpScreen(
      t, sheet,
      // With an emoji font after the letters, as the app has.
      GlacierTheme(sheet: sheet, attrs: {'theme': theme, ...ghostAttrs(state, platform)}, typography: ghostTypography('noto'), child: InboxChatScreen(network: net ?? _Slack(list), chatId: 'c')),
      state, size: size, platform: platform, theme: theme,
    );
    await settle(t);
    return state;
  }

  Future<void> keep(String name) async {
    if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/work/$name.png'));
  }

  Future<void> connect() async {
    await Work.forUser('').connect(WorkService.notion, _token, current: () => true);
  }

  testWidgets('a run of bots\' posts is one Ledger, and a message from a person stays one', (t) async {
    await chat(t, _alerts());
    await keep('ledger-wide');
    expect(find.byType(WorkRun), findsOneWidget);
    expect(find.byType(InboxCardView), findsNothing);
    expect(find.text('6 apps'), findsOneWidget);
    expect(find.text('9:01 AM to 10:31 AM'), findsOneWidget);
    expect(find.text('9:12 AM'), findsOneWidget, reason: 'the hour each came; the day is said over them');
    expect(find.text('The switch closes the wrong side'), findsOneWidget);
    expect(find.text('The map page'), findsOneWidget);
    expect(find.textContaining('keep an eye on the build'), findsOneWidget);
    expect(find.byType(FlatLine), findsOneWidget);

    await t.tap(find.text('The map page'));
    await settle(t);
    expect(find.text('Anonymous added in 💬 User Feedback'), findsOneWidget);
    await t.tap(_key('work-open'));
    expect(opened, [_page]);
    await keep('ledger-open');
  });

  testWidgets('on a phone a line takes two', (t) async {
    await chat(t, _alerts(), size: const Size(390, 844), platform: 'mobile');
    await keep('ledger-phone');
    expect(find.byType(WorkRun), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('a post that comes joins the list, and one deleted leaves it', (t) async {
    final net = _Slack(_alerts().take(3).toList());
    await chat(t, net.list, net: net);
    expect(find.byType(WorkMark), findsNWidgets(4));
    net.say(_alerts()[3]);
    await settle(t);
    expect(find.text('web deployed to production'), findsOneWidget);
    expect(find.byType(WorkRun), findsOneWidget);
    // Its own menu is on the line it came as.
    await t.tapAt(t.getCenter(find.text('web deployed to production')), buttons: 2);
    await settle(t);
    await t.tap(find.text('Message options'));
    await settle(t);
    await t.tap(find.textContaining('Delete for').last);
    await settle(t);
    await t.pump(const Duration(seconds: 2));
    await settle(t);
    expect(net.list.map((m) => m.id), isNot(contains('v1')));
    expect(find.text('web deployed to production'), findsNothing);
  });

  testWidgets('the switch turns the list into working cards and back, from the line itself', (t) async {
    final app = await chat(t, _alerts(), size: const Size(1080, 1500));
    expect(WorkLook.of(app), WorkLook.ledger, reason: 'how it is until the person says otherwise');
    await t.tapAt(t.getCenter(find.text('The map page')), buttons: 2);
    await settle(t);
    await t.tap(find.text('Show as working cards'));
    await settle(t);
    await keep('cards-wide');
    expect(WorkLook.of(app), WorkLook.card);
    expect(find.byType(WorkRun), findsNothing);
    expect(find.byType(WorkCard), findsNWidgets(6));
    expect(find.byType(InboxCardView), findsNothing);
    await t.longPress(find.text('The map page'));
    await settle(t);
    await t.tap(find.text('Show as a ledger'));
    await settle(t);
    expect(WorkLook.of(app), WorkLook.ledger);
    expect(find.byType(WorkRun), findsOneWidget);
  });

  testWidgets('with redrawing off, a bot\'s post is as Slack draws it', (t) async {
    await chat(t, _alerts(), app: AppState()..setFlag(WorkPrefs.posts, false));
    expect(find.byType(WorkEmbeds), findsNothing);
    expect(find.byType(InboxCardView), findsWidgets);
  });

  for (final look in WorkLook.values) {
    testWidgets('${look.name}: a connected Notion says what the page is now, and its status is changed from the chat', (t) async {
      final api = _NotionApi();
      Work.sendOverride = api.call;
      await connect();
      final app = AppState()..set(WorkLook.key, look.name);
      await chat(t, [_said('h1', 0, 'Can someone take this one?'), _notion()], app: app, size: const Size(1080, 760));
      if (look == WorkLook.ledger) {
        await t.tap(find.text('The map page'));
        await settle(t);
      }
      await keep('notion-${look.name}');
      expect(find.text('The form is too tight on a phone, and the list jumps as it loads.'), findsOneWidget);
      final now = find.descendant(of: find.byType(look == WorkLook.ledger ? WorkLedger : WorkCard), matching: find.text('In progress'));
      await t.tap(now.last);
      await settle(t);
      expect(find.text('Status in Notion, as you, in Harbor'), findsOneWidget);
      await keep('notion-${look.name}-menu');
      await t.tap(find.text('Shipped'));
      await settle(t);
      await settle(t);
      expect((api.sent.single.$1, api.sent.single.$2), ('PATCH', '/v1/pages/$_id'));
      expect(api.sent.single.$3, {'properties': {'Status': {'status': {'id': 's3'}}}});
      expect(find.text('Shipped'), findsWidgets);
      expect(find.text('In progress'), findsNothing);
      // Changing switched off, the status is only said.
      app.setFlag(WorkPrefs.edits, false);
      await settle(t);
      expect(_key('work-act-comment'), findsNothing);
      await t.pump(const Duration(seconds: 6));
    });
  }

  testWidgets('a comment is written in the card and goes to Notion', (t) async {
    final api = _NotionApi();
    Work.sendOverride = (m, u, h, b) async => u.path == '/v1/comments' ? ((await api.call(m, u, h, b)), (status: 200, body: '{}', wait: null)).$2 : api.call(m, u, h, b);
    await connect();
    await chat(t, [_notion()], app: AppState()..set(WorkLook.key, 'card'));
    await t.tap(_key('work-act-comment'));
    await settle(t);
    await t.enterText(find.descendant(of: _key('work-comment'), matching: find.byType(EditableText)), 'I will take it');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await settle(t);
    expect(api.sent.single.$2, '/v1/comments');
    expect(jsonEncode(api.sent.single.$3), contains('I will take it'));
    expect(find.text('Comment added'), findsOneWidget);
    expect(_key('work-comment'), findsNothing);
    await t.pump(const Duration(seconds: 6));
  });

  Widget under(String text) => Builder(builder: (context) => ColoredBox(color: context.tokens.color('app-paper'), child: ListView(padding: const EdgeInsets.all(20), children: [Text(text), ...linkCardsUnder(context, text)])));

  testWidgets('a link to an app that isn\'t connected offers it, until the person says not for that app', (t) async {
    final app = AppState();
    await pumpScreen(t, await loadSheet(t), under('https://harbor.sentry.io/issues/4509/'), app, size: const Size(620, 300), platform: 'desktop', theme: 'dark');
    await keep('offer');
    expect(find.text('Sentry issue'), findsOneWidget);
    expect(find.text('Connect Sentry'), findsOneWidget);
    await t.tap(_key('work-skip'));
    await settle(t);
    expect(find.byType(WorkOffer), findsNothing);
    expect(WorkPrefs.skips(app, WorkService.sentry), isTrue);
    expect(find.byType(EmbedCard), findsOneWidget, reason: 'the card of any other link');
  });

  testWidgets('at large text on a narrow phone the offer\'s button is under its words', (t) async {
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    for (final direction in TextDirection.values) {
      await pumpScreen(t, await loadSheet(t), under('https://harbor.sentry.io/issues/4509/'), AppState(), size: const Size(320, 500), direction: direction);
      expect(t.takeException(), isNull);
      expect(t.getRect(_key('work-connect')).top, greaterThanOrEqualTo(t.getRect(find.text('Sentry issue')).bottom));
      expect(_key('work-skip').hitTestable(), findsOneWidget);
    }
  });

  testWidgets('with Link previews off nothing is offered', (t) async {
    PluginRegistry.instance = PluginRegistry(const []);
    await pumpScreen(t, await loadSheet(t), under('https://harbor.sentry.io/issues/4509/ $_page'), AppState());
    expect(find.byType(WorkOffer), findsNothing);
    expect(find.byType(EmbedCard), findsNothing);
  });

  testWidgets('several links in one message are one list', (t) async {
    final api = _NotionApi();
    Work.sendOverride = api.call;
    await connect();
    await pumpScreen(t, await loadSheet(t), under('$_page and https://www.notion.so/${'f' * 32}'), AppState(), size: const Size(620, 420), platform: 'desktop', theme: 'dark');
    await settle(t);
    await keep('two-links');
    expect(find.byType(WorkLedger), findsOneWidget);
    expect(find.text('The map page'), findsOneWidget);
    expect(find.text('Notion page'), findsOneWidget);
    expect(find.text('None of your Notion accounts can open this.'), findsOneWidget);
    await t.tap(find.text('Notion page'));
    await settle(t);
    expect(_key('work-sign-in'), findsOneWidget);
    expect(_key('work-again'), findsOneWidget);
  });

  testWidgets('Settings: the look, an account added with a token that is never shown, and signed out of', (t) async {
    Work.sendOverride = _NotionApi().call;
    final app = AppState();
    await pumpScreen(t, await loadSheet(t), const WorkAppsPage(), app, size: const Size(560, 1500), platform: 'desktop', theme: 'dark');
    await keep('settings');
    expect(find.byType(WorkLedger), findsOneWidget);
    await t.tap(find.text('Working card'));
    await settle(t);
    await keep('settings-card');
    expect(WorkLook.of(app), WorkLook.card);
    expect(find.byType(WorkCard), findsOneWidget);
    await t.tap(find.text('Ledger'));
    await settle(t);
    expect(WorkLook.of(app), WorkLook.ledger);

    await t.tap(_key('work-app-notion'));
    await settle(t);
    final field = find.descendant(of: _key('work-token'), matching: find.byType(EditableText));
    expect(t.widget<EditableText>(field).obscureText, isTrue);
    expect(find.textContaining('your devices sync it with end-to-end encryption'), findsOneWidget);
    await t.enterText(field, 'not a token');
    await settle(t);
    await t.tap(_key('work-connect-token'));
    await settle(t);
    expect(find.text('Notion didn’t accept that token. Copy it again, or make a new one.'), findsOneWidget);
    await t.enterText(field, _token);
    await settle(t);
    await t.tap(_key('work-connect-token'));
    await settle(t);
    await keep('settings-account');
    expect(find.text('Harbor'), findsWidgets);
    expect(find.text('Sign in again'), findsNothing);
    expect(find.textContaining(_token), findsNothing);
    expect(vault.values.single, contains(_token));
    await t.tap(find.text('Sign out'));
    await settle(t);
    expect(find.text('Remove Harbor from this device and your other synced devices?'), findsOneWidget);
    await t.tap(find.text('Sign out of Harbor'));
    await settle(t);
    expect(find.text('Sign out'), findsNothing);
    expect(vault.values.single, isEmpty);
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('a copied working card opens its own account screen from the title bar', (t) async {
    await chat(t, [_notion()], app: AppState()..set(WorkLook.key, 'card'));
    await t.tap(_key('work-connect'));
    await settle(t);
    expect(t.widget<WorkAccountsPage>(find.byType(WorkAccountsPage)).service, WorkService.notion);
    expect(_key('work-token'), findsOneWidget);
  });

  testWidgets('an inaccessible published page falls back to its plain preview, a private page offers another account', (t) async {
    Work.sendOverride = _NotionApi().call;
    await connect();
    final public = WorkLink.parse('https://acme.notion.site/Plan-$_hexB')!;
    final private = WorkLink.parse('https://www.notion.so/$_hexC')!;
    await pumpScreen(t, await loadSheet(t), WorkEmbeds(
      entries: [WorkEntry(public), WorkEntry(private)],
      plain: (link) => Text('Preview ${link.source}'),
    ), AppState());
    expect(find.text('Preview ${public.source}'), findsOneWidget);
    expect(find.text('Preview ${private.source}'), findsNothing);
    await t.tap(find.text('Notion page'));
    await settle(t);
    await t.tap(_key('work-sign-in'));
    await settle(t);
    expect(find.text('Harbor'), findsOneWidget);
    expect(find.text('ADD ANOTHER ACCOUNT'), findsOneWidget);
  });

  testWidgets('only a successful write acknowledges assigning a Notion page', (t) async {
    final api = _NotionApi();
    var denied = true;
    Work.sendOverride = (method, url, headers, body) async {
      if (method == 'PATCH' && denied) throw const WorkError(WorkTrouble.hidden);
      return api.call(method, url, headers, body);
    };
    await connect();
    await chat(t, [_notion()], app: AppState()..set(WorkLook.key, 'card'));
    await t.tap(_key('work-act-assign'));
    await settle(t);
    expect(find.text('Notion didn’t take the change.'), findsOneWidget);
    expect(find.text('Assigned to you'), findsNothing);
    expect(api.sent, isEmpty);
    denied = false;
    await t.pump(const Duration(seconds: 6));
    await t.tap(_key('work-act-assign'));
    await settle(t);
    expect(api.sent.single.$1, 'PATCH');
    expect(api.sent.single.$2, '/v1/pages/$_id');
    expect(jsonEncode(api.sent.single.$3), contains('"id":"u"'));
    expect(find.text('Assigned to you'), findsOneWidget);
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('deploying a production build requires confirmation and reports a refused write', (t) async {
    const id = 'dpl_7Hk2mQpXv9TzRb4LnWc8JdYf3s';
    final link = WorkLink.parse('https://vercel.com/harbor/web/7Hk2mQpXv9TzRb4LnWc8JdYf3s')!;
    final sent = <Object?>[];
    Work.sendOverride = (method, url, headers, body) async {
      if (method == 'POST') {
        sent.add(jsonDecode(body!));
        throw const WorkError(WorkTrouble.readOnly);
      }
      final data = switch (url.path) {
        '/v2/user' => {'user': {'id': 'u1', 'username': 'jo', 'name': 'Jo'}},
        '/v2/teams' => {'teams': [{'id': 'team_abcdefgh12', 'slug': 'harbor', 'name': 'Harbor'}]},
        '/v13/deployments/$id' => {'id': id, 'name': 'web', 'readyState': 'ERROR', 'target': 'production', 'url': 'web-abc.vercel.app'},
        _ => throw StateError('Unknown preview request'),
      };
      return (status: 200, body: jsonEncode(data), wait: null);
    };
    final work = Work.forUser('');
    await work.connect(WorkService.vercel, 'v' * 24, current: () => true);
    await pumpScreen(t, await loadSheet(t), Center(child: WorkCard(entry: WorkEntry(link))), AppState());
    await t.tap(find.text('Deploy again'));
    await settle(t);
    expect(find.text('This deploys web to production, where everyone sees it.'), findsOneWidget);
    expect(sent, isEmpty);
    await t.tap(find.text('Deploy again').last);
    await settle(t);
    expect(sent.single, {'name': 'web', 'deploymentId': id, 'target': 'production'});
    expect(find.text('This Vercel account may read this and not change it.'), findsOneWidget);
    expect(find.text('Deploying again'), findsNothing);
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('the browser still offers both looks and post redraws but directs sign-ins to the app', (t) async {
    final app = AppState();
    await pumpScreen(t, await loadSheet(t), Builder(builder: (context) => ListView(
      children: workAppsPane(context, browser: browser.PlatformInfo.isWeb),
    )), app, size: const Size(650, 1200));
    expect(find.text('Connect them in the app'), findsOneWidget);
    expect(_key('work-app-notion'), findsNothing);
    expect(_key(WorkPrefs.edits), findsNothing);
    expect(_key(WorkPrefs.posts), findsOneWidget);
    await t.tap(find.text('Working card'));
    await settle(t);
    expect(WorkLook.of(app), WorkLook.card);
  });

  testWidgets('turning on GitHub enables public previews and takes the person to GitHub accounts', (t) async {
    final app = AppState()..setFlag(PluginRegistry.switchKey(const GitHubPlugin()), false);
    PluginRegistry.instance = PluginRegistry(const [GitHubPlugin()]);
    await pumpScreen(t, await loadSheet(t), const WorkAppsPage(), app, size: const Size(620, 1550), platform: 'desktop');
    expect(find.text('GitHub link previews are off.'), findsOneWidget);
    await t.tap(find.text('Turn on'));
    await settle(t);
    expect(WorkHere.gitHub(app), isTrue);
    expect(find.text('Public repositories only'), findsOneWidget);
    await t.tap(_key('work-app-github'));
    await settle(t);
    final page = t.widget<GitHubAccountsPage>(find.byType(GitHubAccountsPage));
    expect(page.active(), isTrue);
    expect(page.github, same(GitHub.forUser('')));
  });

  testWidgets('an expired account can be renewed in place after a failed keyboard submission', (t) async {
    final api = _NotionApi();
    Work.sendOverride = api.call;
    await connect();
    final work = Work.forUser('');
    api.signedIn = 401;
    await expectLater(work.item(WorkLink.parse(_page)!), throwsA(isA<WorkError>()));
    expect(work.expired(work.accounts.single), isTrue);
    await pumpScreen(t, await loadSheet(t), const WorkAppsPage(), AppState(), size: const Size(620, 1500), platform: 'desktop');
    expect(find.text('Sign in again'), findsOneWidget);
    await t.tap(_key('work-app-notion'));
    await settle(t);
    await t.tap(find.text('Sign in again'));
    await settle(t);
    expect(find.text('SIGN IN TO HARBOR AGAIN'), findsOneWidget);
    await t.tap(find.text('Make a token in Notion'));
    await settle(t);
    expect(opened.single, workReader(WorkService.notion)!.tokenPage);
    final field = find.descendant(of: _key('work-token'), matching: find.byType(EditableText));
    api.signedIn = 503;
    await t.enterText(field, _token);
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    expect(find.text('Asking Notion…'), findsOneWidget);
    expect(_key('work-problem'), findsNothing);
    // With no Retry-After, a busy server is asked once more after a second.
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    expect(_key('work-problem'), findsOneWidget);
    expect(find.text('Notion is busy. Try again in a moment.'), findsOneWidget);
    expect(work.expired(work.accounts.single), isTrue);
    api.signedIn = 200;
    await t.enterText(field, 'ntn_${'b' * 43}');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await settle(t);
    expect(work.accounts.single.name, 'Harbor');
    expect(work.expired(work.accounts.single), isFalse);
    expect(find.text('Sign in again'), findsNothing);
    expect(_key('work-problem'), findsNothing);
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('an app skipped in chat can offer to connect again from its account page', (t) async {
    final app = AppState();
    WorkPrefs.skip(app, WorkService.notion, true);
    await pumpScreen(t, await loadSheet(t), const WorkAccountsPage(service: WorkService.notion), app);
    expect(find.text('Under a link that Notion would open.'), findsOneWidget);
    await t.tap(find.byType(GlacierSwitch));
    await settle(t);
    expect(WorkPrefs.skips(app, WorkService.notion), isFalse);
    expect(find.text('Offer to connect in chats'), findsNothing);
  });

  testWidgets('a circle uses its Notion when my vault is unavailable or a page is unshared with me', (t) async {
    final shared = _NotionApi(), personal = _NotionApi();
    var sharedReads = 0;
    final notion = Notion('circle', send: (method, url, headers, body) async {
      sharedReads++;
      final reply = await shared.call(method, url, headers, body);
      return (status: reply.status, body: reply.body);
    });
    final link = WorkLink.parse(_page)!;
    final broken = Work(read: () async => throw StateError('Vault closed'), write: (_) async {});
    addTearDown(broken.dispose);
    final backup = CircleWork(notion, MyWork(broken));
    expect((await backup.read(link)).title, 'The map page');
    expect(sharedReads, greaterThan(0));
    Work.sendOverride = personal.call;
    await connect();
    final own = MyWork(Work.forUser(''));
    final circle = CircleWork(notion, own);
    final github = GitHubWork(GitHub.forUser(''));
    final sources = {circle, own, github};
    expect(sources.contains(MyWork(own.work)), isTrue);
    expect(sources.contains(GitHubWork(github.github)), isTrue);
    expect(sources.contains(CircleWork(notion, MyWork(own.work))), isTrue);
    await github.prepare();
    final before = sharedReads;
    expect((await circle.read(link, fresh: true)).accountName, 'Harbor');
    expect(sharedReads, before);
    personal.signedIn = 404;
    expect((await circle.read(link, fresh: true)).account, isEmpty);
    expect(sharedReads, greaterThan(before));
  });

  testWidgets('it is a section of Settings', (t) async {
    await pumpScreen(t, await loadSheet(t), const SettingsScreen(), AppState(), size: const Size(420, 1500), platform: 'desktop');
    expect(find.text('Work apps'), findsOneWidget);
  });
}
