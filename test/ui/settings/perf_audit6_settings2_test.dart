import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ai/qwen.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/claude/claude_dm.dart';
import 'package:ghost_messaging/claude/claude_network.dart';
import 'package:ghost_messaging/claude/claude_runner.dart' show ClaudeDeskSetup;
import 'package:ghost_messaging/desktop/cache.dart';
import 'package:ghost_messaging/desktop/desk.dart';
import 'package:ghost_messaging/desktop/gm_web.dart';
import 'package:ghost_messaging/desktop/link/link.dart';
import 'package:ghost_messaging/desktop/remote.dart';
import 'package:ghost_messaging/desktop/store.dart';
import 'package:ghost_messaging/desktop/ui/shell.dart' show DeskShell;
import 'package:ghost_messaging/files/file_kinds.dart' show fileSize;
import 'package:ghost_messaging/friends/buddies.dart' show Buddies, Buddy;
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/helper_store.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/stores.dart' show MemoryFsStore;
import 'package:ghost_messaging/net/net.dart';
import 'package:uplink_crypto/packet.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ai/summaries.dart';
import 'package:ghost_messaging/ui/common/boned.dart' show BonedText;
import 'package:ghost_messaging/ui/assistant/claude_settings.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart' show addInboxSettings, inboxSettingsSections;
import 'package:ghost_messaging/ui/settings/settings.dart';
import 'package:ghost_messaging/ui/shell/shell.dart' show AppShellState;
import 'package:ghost_messaging/wallet/wallet.dart' show Wallet, WalletVault;

import '../../inbox/inbox_account_helper_test.dart' show FakeHelper;
import '../../inbox/inbox_account_helper_test.dart' as helper show settle;
import '../../support/direct_world.dart' show PlainCarrier;
import '../../support/fake_p2p.dart';
import '../../support/ledger_snapshot.dart';
import '../../support/list_harness.dart';
import '../../support/settings_actions.dart' show drawSettings, keyed;

/// What Settings costs while it stands open beside the news (the sixth performance audit, batch "settings2"): what a
/// linked network's messages, a Claude chat, a model's download, the phone's own changes and Direct's ledger build
/// again, and that each word Settings says still changes in the frame after what it is read from. Each number is
/// printed as `PERF|<finding>|<what>|<number>|<unit>`.
void _perf(String finding, String what, num n, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$n|$unit');
}

/// How often the list of sections is put together: once for each whole drawing of Settings' list, and once for each of
/// the page beside it.
class _Probe {
  int made = 0;
  List<SettingsSection> source() {
    made++;
    return const [];
  }
}

/// A probe among Settings' sources until the test is over.
_Probe _probe() {
  final probe = _Probe();
  SettingsSources.add(probe.source);
  addTearDown(() => SettingsSources.remove(probe.source));
  return probe;
}

/// Settings as a window with room has it: the list, and the page of [id] beside it, over the one model they share.
Widget _beside(String id) => Row(children: [
      const SizedBox(width: 320, child: SettingsScreen()),
      Expanded(child: SettingsSectionScreen(id)),
    ]);

Future<void> _draw(WidgetTester tester, String page, AppState app) => drawSettings(tester, _beside(page), app: app, desktop: true, size: const Size(1200, 900));

/// The model the list and the page beside it share.
SettingsModel _model(WidgetTester tester) => tester.widget<SectionPage>(find.byType(SectionPage)).model;

/// How often [model] tells its pages to draw again while [during] runs.
Future<int> _told(SettingsModel model, Future<void> Function() during) async {
  var told = 0;
  void count() => told++;
  model.addListener(count);
  await during();
  model.removeListener(count);
  return told;
}

/// How many widgets are built while [during] runs.
Future<int> _built(Future<void> Function() during) async {
  var built = 0;
  debugOnRebuildDirtyWidget = (_, _) => built++;
  try {
    await during();
  } finally {
    debugOnRebuildDirtyWidget = null;
  }
  return built;
}

/// The frame after whatever has just been said: what was said is heard first, as it is before a frame of the app's.
Future<void> _frame(WidgetTester tester) => tester.pump(Duration.zero);

/// What the row that leads to [part]'s page says, its name and what stands beside it; nothing where there is no such row.
String _row(WidgetTester tester, String part) => [for (final t in tester.widgetList<Text>(find.descendant(of: keyed('settings-part-$part'), matching: find.byType(Text)))) t.data ?? ''].join(' | ');

/// The rows the search shows: each one's name, and the section it is in.
List<(String, String?)> _hits(WidgetTester tester) => [for (final r in tester.widgetList<SettingsSectionRow>(find.byType(SettingsSectionRow))) (r.label, r.summary)];

/// The phone as Settings asks it, by its channel: what each question is answered, and each one asked.
class _Phone {
  final answers = <String, Object?>{
    'status': {'isDefault': true, 'contacts': true, 'notifications': true, 'phone': true, 'battery': false},
    'ownNumber': '+15551230001',
    'update': {'phase': 'idle', 'current': '0.15.15'},
    'e2eList': [
      {'address': '+15551230002', 'state': 'on', 'person': {'address': '+15551230002', 'name': 'Maya'}},
    ],
    'e2eMine': 'ABCD EFGH',
    'blockedNumbers': [
      {'address': '+15551230003'},
    ],
    'keyboardHere': false,
    'arriving': {'old': 'com.example.texts', 'oldLabel': 'Texts', 'texts': 1200, 'lastReceived': 1767200000000, 'android': 35},
    'deskList': [
      {'id': 'mac', 'name': 'Studio Mac', 'since': 1767100000000, 'seen': 1767200000000},
    ],
    'deskUnrestricted': false,
    'deskAddresses': ['192.168.1.20:7777'],
    'mmsStatus': {'dataOn': true, 'carrier': 'Example', 'sim': true, 'allowed': true, 'lastSend': {'at': 1767200000000, 'ok': true, 'detail': 'sent'}},
    'devLogRead': {'lines': ['A picture was sent', 'A picture came'], 'report': 'A picture was sent\nA picture came'},
    'archivedCount': 3,
  };

  /// Settings' questions, in the order asked.
  final asked = <String>[];
  int times(String question) => asked.where((q) => q == question).length;

  void install() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (!answers.containsKey(call.method)) return null;
      asked.add(call.method);
      return answers[call.method];
    });
  }
}

class _Store extends DeskStore {
  _Store() : super(Directory('unused'), keychain: false);
  Map<String, String> _prefs = {};
  @override
  Future<Map<String, String>> prefs() async => _prefs;
  @override
  Future<void> savePrefs(Map<String, String> prefs, {String? changedKey}) async => _prefs = prefs;
}

/// A paired phone within reach: what it says it can do, and each thing asked of it over the link.
class _Link extends PhoneLink {
  _Link() : super(store: _Store(), name: 'Office', app: '0.15.15') {
    phone = PairedPhone(id: 'phone', name: 'Pixel', key: Uint8List(32), mode: 'both', relay: 'wss://relay.invalid', since: DateTime(2026));
    shownVia = 'local';
  }
  final asked = <String>[];
  List<String> caps = const ['ownNumber', 'e2eList', 'blockedNumbers', 'mmsStatus'];

  @override
  Future<void> look() async {}

  @override
  Future<dynamic> request(String method, [Map<String, dynamic>? args, Duration timeout = const Duration(seconds: 20)]) async {
    asked.add(method);
    return switch (method) {
      'caps' => caps,
      'ownNumber' => '+15551230001',
      'e2eList' || 'blockedNumbers' => const [],
      'mmsStatus' => {'dataOn': true, 'carrier': 'Example'},
      'conversationsPage' => {'items': _Cache.kept, 'next': null},
      _ => null,
    };
  }
}

/// What a computer keeps of its phone, with nothing of a disk.
class _Cache extends Fake implements DeskCache {
  static final kept = [
    for (var i = 1; i < 6; i++) ListPhone.conversation(i, '+1555123000$i', 'See you at $i', name: 'Friend $i', archived: i < 4),
  ];
  @override
  Future<List<dynamic>?> conversations() async => kept;
  @override
  Future<void> saveConversations(List<dynamic> items) async {}
  @override
  Future<KeptMessages?> messages(int thread) async => null;
  @override
  Future<({int conversations, int bytes})> size() async => (conversations: 5, bytes: 1572864);
  @override
  void dispose() {}
}

/// What a computer asks of its phone, with its texts waiting to go counted by the test.
class _Calls extends LinkCalls {
  _Calls(PhoneLink link) : super(link, _Store());
  int waitingNow = 0;
  @override
  int get waiting => waitingNow;
  final DeskCache _cache = _Cache();
  @override
  DeskCache get cache => _cache;
}

/// The same, answering nothing: for the whole window, whose other screens ask for more than Settings does.
class _Quiet extends _Calls implements OwnNetworkCalls {
  _Quiet(super.link);
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async => null;
}

/// A keychain that says what it holds when the test lets it.
class _Vault implements WalletVault {
  final held = Completer<String?>();
  @override
  Future<String?> read() => held.future;
  @override
  Future<void> write(String value) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late AppState app;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('perf-settings2-');
    Qwen.folder = dir.path;
    Qwen.instance.debugReset(state: QwenState.absent);
    app = AppState();
  });
  tearDown(() {
    Qwen.folder = null;
    Qwen.instance.debugReset();
    dir.deleteSync(recursive: true);
  });

  group('settings21: a linked network, a Claude chat and a model\'s download, while Settings is open', () {
    setUp(() => ListPhone(const []).install());
    tearDown(() {
      SettingsSources.remove(inboxSettingsSections);
      SettingsSources.remove(claudeSettingsSections);
      ClaudeNetwork.debugReset();
      Inbox.instance = null;
    });

    /// Discord signed in, with the servers [names] (a channel each), and its pages in Settings as the app puts them.
    Future<(AccountHelper, FakeHelper)> discord(WidgetTester tester, Map<String, String> names) async {
      final link = FakeHelper()..linked = true;
      link.answer = (r) => switch (r['op']) {
            'workspaces' => [
                for (final MapEntry(key: id, value: name) in names.entries) {'id': id, 'name': name, 'domain': '', 'url': 'https://discord.com/channels/$id', 'me': '9', 'connected': true},
              ],
            'chats' => [
                for (final MapEntry(key: id, value: name) in names.entries) {'id': 'guild:$id:0', 'title': '$name › #room', 'group': true, 'team': id, 'kind': 'channel', 'name': 'room', 'unread': 0},
              ],
            _ => const [],
          };
      final n = AccountHelper(discordService, link: () async => link.lines, folder: dir.path)..listStore = app;
      Inbox.instance = Inbox.of([n]);
      addInboxSettings();
      await tester.runAsync(() async {
        await n.start(app);
        await helper.settle();
      });
      expect(n.state, InboxState.ready);
      return (n, link);
    }

    /// The helper says [event], and the frame after it is drawn.
    Future<void> says(WidgetTester tester, FakeHelper link, Map<String, Object?> event) async {
      await tester.runAsync(() async {
        link.event(event);
        await helper.settle();
      });
      await tester.pump();
    }

    /// Settings taken down and the network closed, its writes done.
    Future<void> down(WidgetTester tester, AccountHelper n) async {
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async {
        n.dispose();
        await helper.settle();
      });
    }

    Map<String, Object?> message(int i) =>
        {'ev': 'message', 'chat': 'guild:100:0', 'group': true, 'id': 'm-$i', 'from': 'jo-1', 'name': 'Jo', 'mine': false, 'ts': DateTime.now().millisecondsSinceEpoch + i, 'text': 'Word $i', 'media': const []};
    Map<String, Object?> typing(int i) => {'ev': 'typing', 'chat': 'guild:100:0', 'from': 'user-$i'};

    testWidgets('twenty messages and typings in a channel, with Appearance beside the list', (tester) async {
      final (n, link) = await discord(tester, {'100': 'Book Club'});
      final probe = _probe();
      await _draw(tester, 'appearance', app);
      var news = 0;
      n.addListener(() => news++);
      probe.made = 0;
      var built = 0;
      final told = await _told(_model(tester), () async {
        built = await _built(() async {
          for (var i = 0; i < 20; i++) {
            await says(tester, link, i.isEven ? message(i) : typing(i));
          }
        });
      });
      expect(news, greaterThanOrEqualTo(20), reason: 'the network told of each');
      _perf('settings21', 'times a linked Discord tells of something for 20 messages and typings', news, 'times');
      _perf('settings21', 'times Settings is told to draw again for 20 messages and typings of a linked Discord', told, 'times');
      _perf('settings21', 'times the list of sections is put together for those 20', probe.made, 'lists');
      _perf('settings21', 'widgets built for those 20, with Appearance open beside the list', built, 'widgets');
      expect((told, probe.made, built), (0, 0, 0));
      await down(tester, n);
    });

    testWidgets('a network signed out is gone from the row of connected ones in the frame after', (tester) async {
      final (n, link) = await discord(tester, {'100': 'Book Club'});
      await _draw(tester, 'devices', app);
      expect(_row(tester, 'connections'), 'Connections | Discord');
      final told = await _told(_model(tester), () => says(tester, link, {'ev': 'unlinked'}));
      expect(n.state, InboxState.signedOut);
      expect(_row(tester, 'connections'), 'Connections | Telegram, Signal and more');
      _perf('settings21', 'times Settings is told to draw again as Discord is signed out', told, 'times');
      expect(told, 1);
      await down(tester, n);
    });

    testWidgets('someone blocked on a network is counted beside Blocked in the frame after', (tester) async {
      final (n, _) = await discord(tester, {'100': 'Book Club'});
      await _draw(tester, 'security', app);
      expect(_row(tester, 'blocked'), 'Blocked | None');
      Future<void> block(String id) async {
        await tester.runAsync(() => n.block(id, name: 'Jo'));
        await tester.pump();
      }

      await block('user-1');
      expect(_row(tester, 'blocked'), 'Blocked | 1 person');
      await block('user-2');
      expect(_row(tester, 'blocked'), 'Blocked | 2 people');
      await down(tester, n);
    });

    testWidgets('with words typed, what a network now says is found without another key', (tester) async {
      app.set('inbox_on_discord', 'on');
      final names = {'100': 'Zebra Herd'};
      final (n, link) = await discord(tester, names);
      await drawSettings(tester, const SettingsScreen(), app: app);
      Future<void> type(String words) async {
        await tester.enterText(find.byType(EditableText).first, words);
        await tester.pump();
      }

      await type('quagga');
      expect(_hits(tester), isEmpty);
      names['100'] = 'Quagga Herd';
      await says(tester, link, {'ev': 'workspaces'});
      expect(_hits(tester), [('Quagga Herd', 'Discord')], reason: 'a server renamed there');
      await type('sign in');
      expect(_hits(tester), isNot(contains(('Sign in', 'Discord'))));
      await says(tester, link, {'ev': 'unlinked'});
      expect(_hits(tester), contains(('Sign in', 'Discord')), reason: 'signed out there');
      await down(tester, n);
    });

    testWidgets('a row nobody tells of is right at the next news, and the ages are after a minute', (tester) async {
      var words = 'One thing';
      List<SettingsSection> source() => [
            SettingsSection(id: 'kept', label: 'Kept here', icon: const SizedBox(), hue: 'slate', group: 'app', summary: (_) => words, page: (_, _) => const []),
          ];
      SettingsSources.add(source);
      addTearDown(() => SettingsSources.remove(source));
      final (n, link) = await discord(tester, {'100': 'Book Club'});
      await _draw(tester, 'about-app', app);
      final model = _model(tester);
      var i = 0;
      Future<int> next() => _told(model, () => says(tester, link, message(i++)));
      expect(await next(), 0);
      words = 'Two things';
      expect(await next(), 1);
      expect(_row(tester, 'kept'), 'Kept here | Two things');
      expect(await next(), 0);
      words = 'Three things';
      Summaries.instance.notifyListeners();
      await _frame(tester);
      expect(_row(tester, 'kept'), 'Kept here | Three things');
      // A minute on, an age on a page is another ("5 min ago"), though nothing it is worked out from is.
      await tester.pump(const Duration(minutes: 1));
      expect(await next(), 1);
      expect(await next(), 0);
      await down(tester, n);
    });

    testWidgets('the wallet\'s row is out of its bones at the next message once the wallet has been read', (tester) async {
      final before = Wallet.instance, vault = _Vault();
      Wallet.instance = Wallet(vault: vault);
      addTearDown(() => Wallet.instance = before);
      final (n, link) = await discord(tester, {'100': 'Book Club'});
      await _draw(tester, 'you', app);
      final bones = find.descendant(of: keyed('settings-part-wallet'), matching: find.byType(BonedText));
      expect(bones, findsOneWidget);
      vault.held.complete(null);
      await _frame(tester);
      await _frame(tester);
      expect(Wallet.instance.loaded, isTrue);
      await says(tester, link, message(1));
      expect(bones, findsNothing);
      expect(_row(tester, 'wallet'), 'Wallet | None connected yet.');
      await down(tester, n);
    });

    testWidgets('twenty words in a task\'s thread, and then a task begun, with Appearance beside the list', (tester) async {
      Inbox.instance = Inbox.of(const []);
      ClaudeNetwork.debugReset();
      app
        ..keep('claude_desk', jsonEncode(const ClaudeDeskSetup(runHere: false).toJson()))
        ..set('plugin_claude', 'on');
      ClaudeNetwork.startApp(app);
      addClaudeSettings();
      final dm = ClaudeNetwork.instance.dm;
      final at = DateTime.now().millisecondsSinceEpoch;
      Map<String, Object?> task(String id) => {'m': ClaudeMessage(id: id, by: ClaudeBy.me, text: 'Tidy the garden', at: at).toJson()};
      await dm.heard(task('t1'));
      await dm.heard({'s': ClaudeTaskState(task: 't1', status: ClaudeTaskStatus.done, at: at).toJson()});
      final probe = _probe();
      await _draw(tester, 'appearance', app);
      final model = _model(tester);
      String summary() => claudeSettingsSections().firstWhere((s) => s.id == 'claude').summary!(model);
      expect(summary(), 'Not running tasks here');
      probe.made = 0;
      var built = 0;
      final told = await _told(model, () async {
        built = await _built(() async {
          for (var i = 0; i < 20; i++) {
            await dm.heard({'m': ClaudeMessage(id: 'w$i', by: ClaudeBy.claude, text: 'Word $i', at: at + i, root: 't1', progress: true).toJson()});
            await _frame(tester);
          }
        });
      });
      expect(dm.openTasks, isEmpty);
      _perf('settings21', 'times Settings is told to draw again for 20 words in a done task of the Claude chat', told, 'times');
      _perf('settings21', 'times the list of sections is put together for those 20 words', probe.made, 'lists');
      _perf('settings21', 'widgets built for those 20 words, with Appearance open beside the list', built, 'widgets');
      expect((told, probe.made, built), (0, 0, 0));
      final begun = await _told(model, () async {
        await dm.heard(task('t2'));
        await _frame(tester);
      });
      expect(summary(), '1 task running');
      _perf('settings21', 'times Settings is told to draw again as a task begins', begun, 'times');
      expect(begun, 1);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('twenty steps of a model\'s download, with Messages beside the list', (tester) async {
      Qwen.debugInference = true;
      addTearDown(() => Qwen.debugInference = null);
      Future<void> step(int got) async {
        Qwen.instance
          ..debugReset(state: QwenState.downloading, got: got)
          ..notifyListeners();
        await _frame(tester);
      }

      final probe = _probe();
      await _draw(tester, 'conversations', app);
      expect(keyed('settings-qwen'), findsOneWidget);
      expect(find.descendant(of: keyed('qwen-qwen25'), matching: find.text('Download')), findsOneWidget);
      probe.made = 0;
      var built = 0;
      final told = await _told(_model(tester), () async {
        built = await _built(() async {
          for (var i = 1; i <= 20; i++) {
            await step(i * 50000000);
            expect(find.descendant(of: keyed('qwen-qwen25'), matching: find.text('${fileSize(i * 50000000)} of ${fileSize(QwenModel.qwen25.bytes)}')), findsOneWidget);
          }
        });
      });
      expect(find.descendant(of: keyed('qwen-qwen25'), matching: find.text('Stop')), findsOneWidget);
      _perf('settings21', 'times Settings is told to draw again for 20 steps of a model\'s download', told, 'times');
      _perf('settings21', 'times the list of sections is put together for those 20 steps', probe.made, 'lists');
      _perf('settings21', 'widgets built for those 20 steps, with Messages open beside the list', built, 'widgets');
      expect((told, probe.made), (0, 0), reason: 'the two cards alone are drawn again');
      // Here whole, and used: what summaries are made with is said on the card over it.
      Qwen.instance
        ..debugReset(state: QwenState.ready)
        ..notifyListeners();
      await _frame(tester);
      expect(find.textContaining('runs on this device for unread summaries'), findsOneWidget);
      expect(find.descendant(of: keyed('summary-quality'), matching: find.text('Lightweight')), findsOneWidget);
      expect(find.descendant(of: keyed('qwen-qwen25'), matching: find.text('Stop')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('models kept from before this device had an AI of its own have a card for as long as they are here', (tester) async {
      Qwen.debugInference = false;
      addTearDown(() => Qwen.debugInference = null);
      if (!Qwen.canManageFiles) return; // Windows and Linux run the models themselves.
      await _draw(tester, 'conversations', app);
      Future<int> now(QwenState state) => _told(_model(tester), () async {
            Qwen.instance
              ..debugReset(state: state)
              ..notifyListeners();
            await _frame(tester);
          });
      expect(keyed('qwen-qwen25'), findsNothing);
      expect(await now(QwenState.ready), 1);
      expect(keyed('qwen-delete-qwen25'), findsOneWidget);
      expect(await now(QwenState.absent), 1);
      expect(keyed('qwen-qwen25'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('what the phone\'s own model says of itself shows in the frame after', (tester) async {
      addTearDown(() => Summaries.instance.status = 'unknown');
      Summaries.instance.status = 'unknown';
      await _draw(tester, 'conversations', app);
      expect(find.text('Looking for this device\'s own model.'), findsOneWidget);
      Summaries.instance
        ..status = 'downloading'
        ..notifyListeners();
      await _frame(tester);
      expect(find.text('Looking for this device\'s own model.'), findsNothing);
      expect(find.textContaining('Android is fetching its on-phone model'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('settings22: what changes on the phone while Settings is open', () {
    late _Phone phone;
    setUp(() => phone = _Phone()..install());

    /// Twenty changes, one every 50 ms, as a lively chat's texts and their receipts say them, and a second more.
    Future<void> lively(WidgetTester tester) async {
      for (var i = 0; i < 20; i++) {
        Sms.instance.changes.add(5);
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pump(const Duration(seconds: 1));
    }

    /// One change on the phone, a second after whatever was before it; how often [model] tells its pages for it.
    Future<int> changed(WidgetTester tester, SettingsModel model) => _told(model, () async {
          await tester.pump(const Duration(seconds: 1));
          Sms.instance.changes.add(5);
          await _frame(tester);
        });

    testWidgets('twenty changes in a second, and nothing Settings shows is another', (tester) async {
      final probe = _probe();
      await _draw(tester, 'conversations', app);
      _perf('settings22', 'times the log is read as Settings opens, developer mode off', phone.times('devLogRead'), 'times');
      expect(phone.times('devLogRead'), 0);
      phone.asked.clear();
      probe.made = 0;
      var built = 0;
      final told = await _told(_model(tester), () async {
        built = await _built(() => lively(tester));
      });
      _perf('settings22', 'questions put to the phone for 20 changes in a second', phone.asked.length, 'questions');
      _perf('settings22', 'of those, times the log is read, developer mode off', phone.times('devLogRead'), 'times');
      _perf('settings22', 'times Settings is told to draw again for 20 changes in a second that change nothing it shows', told, 'times');
      _perf('settings22', 'times the list of sections is put together for those 20', probe.made, 'lists');
      _perf('settings22', 'widgets built for those 20, with Messages open beside the list', built, 'widgets');
      expect(phone.times('status'), inInclusiveRange(2, 3), reason: 'asked at the first, and again for the rest');
      expect(phone.asked.length, 13 * phone.times('status'), reason: 'everything but the log, each time');
      expect((told, probe.made, built), (0, 0, 0));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('one more archived conversation is counted in the frame after the change', (tester) async {
      await _draw(tester, 'conversations', app);
      expect(_row(tester, 'archived'), 'Archived chats | 3 conversations');
      phone.answers['archivedCount'] = 4;
      final told = await _told(_model(tester), () async {
        Sms.instance.changes.add(5);
        await _frame(tester);
      });
      expect(_row(tester, 'archived'), 'Archived chats | 4 conversations');
      expect(told, 1);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('an answer that is another is drawn once, whichever it is, and the same answers are not', (tester) async {
      app.setFlag('dev_mode', true);
      final model = SettingsModel(app)..start();
      addTearDown(model.dispose);
      await _frame(tester);
      final others = <String, Object?>{
        'status': {...phone.answers['status'] as Map, 'battery': true},
        'ownNumber': '+15551230009',
        'update': {'phase': 'available', 'current': '0.15.15', 'available': '0.15.16'},
        'e2eList': [
          {...(phone.answers['e2eList'] as List).single as Map, 'verified': true},
        ],
        'e2eMine': 'WXYZ EFGH',
        'blockedNumbers': [
          {'address': '+15551230003', 'name': 'Noor'},
        ],
        'keyboardHere': true,
        'arriving': {...phone.answers['arriving'] as Map, 'texts': 1201},
        'deskList': [
          {...(phone.answers['deskList'] as List).single as Map, 'via': 'relay'},
        ],
        'deskUnrestricted': true,
        'deskAddresses': ['192.168.1.21:7777'],
        'mmsStatus': {...phone.answers['mmsStatus'] as Map, 'lastSend': {'at': 1767200000000, 'ok': false, 'detail': 'sent'}},
        'devLogRead': {'lines': ['A picture was sent', 'A picture failed'], 'report': ''},
        'archivedCount': 4,
      };
      expect(others.keys, unorderedEquals(phone.answers.keys));
      for (final MapEntry(key: question, value: other) in others.entries) {
        phone.answers[question] = other;
        expect(await changed(tester, model), 1, reason: '$question is another');
        expect(await changed(tester, model), 0, reason: '$question is the same');
      }
      // A minute on, the ages on the pages are others ("5 min ago"), though nothing they are worked out from is.
      await tester.pump(const Duration(minutes: 1));
      expect(await changed(tester, model), 1);
      expect(await changed(tester, model), 0);
    });

    test('every field of each of the phone\'s answers is compared', () {
      final source = File('lib/sms.dart').readAsStringSync();
      for (final (name, least) in const [('MmsStatus', 8), ('MmsAttempt', 3), ('SmsStatus', 10), ('Arriving', 11), ('UpdateState', 9), ('Computer', 7)]) {
        final from = source.indexOf('class $name {');
        final body = source.substring(from, source.indexOf('\n}\n', from));
        final fields = [for (final m in RegExp(r'^  final [^;=]+ (\w+);', multiLine: true).allMatches(body)) m.group(1)!];
        expect(fields.length, greaterThanOrEqualTo(least), reason: name);
        final compared = body.substring(body.indexOf('bool same('), body.indexOf(';', body.indexOf('bool same(')));
        for (final field in fields) {
          expect(compared, contains(RegExp('other\\.$field\\b')), reason: '$name.same leaves out $field');
        }
      }
    });

    testWidgets('what is in none of the answers is looked at with them: the texts, the friends, and a row nobody tells of', (tester) async {
      var words = 'One thing';
      List<SettingsSection> source() => [
            SettingsSection(id: 'kept', label: 'Kept here', icon: const SizedBox(), hue: 'slate', group: 'app', summary: (_) => words, page: (_, _) => const []),
          ];
      SettingsSources.add(source);
      addTearDown(() {
        SettingsSources.remove(source);
        Buddies.instance = null;
        Sms.textsOff = false;
      });
      await _draw(tester, 'about-app', app);
      final model = _model(tester);
      const maya = Buddy(username: 'maya', id: 'maya-1', key: '', state: 'invited'), friend = Buddy(username: 'maya', id: 'maya-1', key: '');
      for (final (what, change) in <(String, VoidCallback)>[
        ('the row\'s own words', () => words = 'Two things'),
        ('texts switched off', () => Sms.textsOff = true),
        ('a friend request', () => Buddies.instance.all = [maya]),
        ('a friend', () => Buddies.instance.all = [friend]),
      ]) {
        change();
        expect(await changed(tester, model), 1, reason: what);
        expect(await changed(tester, model), 0, reason: what);
      }
      expect(_row(tester, 'kept'), 'Kept here | Two things');
      await tester.pumpWidget(const SizedBox());

      // The same where only the search reads it.
      await _draw(tester, 'appearance', app);
      await tester.enterText(find.byType(EditableText).first, 'quokka');
      await tester.pump();
      expect(_hits(tester), isEmpty);
      words = 'Quokka things';
      expect(await changed(tester, _model(tester)), 1);
      expect([for (final (name, _) in _hits(tester)) name], ['Kept here']);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a page is drawn again as what it says of itself changes, though its row is not there', (tester) async {
      var words = '5 conversations';
      List<SettingsSection> source() => [
            SettingsSection(id: 'counted', label: 'Counted here', icon: const SizedBox(), hue: 'slate', group: 'app', summary: (_) => words, page: (_, _) => [Text(words)]),
          ];
      SettingsSources.add(source);
      addTearDown(() => SettingsSources.remove(source));
      await _draw(tester, 'counted', app);
      expect(find.text('5 conversations'), findsOneWidget);
      words = '6 conversations';
      expect(await changed(tester, _model(tester)), 1);
      expect(find.text('6 conversations'), findsOneWidget);
      expect(await changed(tester, _model(tester)), 0);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a change just after another is asked for and drawn when half a second is over, unless Settings is left', (tester) async {
      await _draw(tester, 'conversations', app);
      Sms.instance.changes.add(5);
      await _frame(tester);
      phone.asked.clear();
      phone.answers['archivedCount'] = 4;
      Sms.instance.changes.add(5);
      await tester.pump(const Duration(milliseconds: 499));
      expect(phone.asked, isEmpty);
      expect(_row(tester, 'archived'), 'Archived chats | 3 conversations');
      await tester.pump(const Duration(milliseconds: 1));
      expect(phone.times('archivedCount'), 1);
      expect(_row(tester, 'archived'), 'Archived chats | 4 conversations');
      // By hand it is asked at once, however lately it was.
      phone.answers['archivedCount'] = 5;
      unawaited(_model(tester).refresh());
      await _frame(tester);
      expect(_row(tester, 'archived'), 'Archived chats | 5 conversations');
      Sms.instance.changes.add(5);
      await _frame(tester);
      phone.asked.clear();
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      expect(phone.asked, isEmpty);
    });

    testWidgets('asked again by hand, Settings is drawn again whatever the answers', (tester) async {
      Sms.textsOff = true;
      addTearDown(() => Sms.textsOff = false);
      await _draw(tester, 'phone', app);
      final off = find.textContaining('Uplink works without your texts');
      expect(off, findsOneWidget);
      final model = _model(tester);
      final told = await _told(model, () async {
        Sms.textsOff = false; // As the page's own step does once texts are on.
        unawaited(model.refresh());
        await _frame(tester);
      });
      expect(off, findsNothing);
      expect(told, 1);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the log is there once developer mode is switched on, and follows the phone', (tester) async {
      await _draw(tester, 'about-app', app);
      expect(_row(tester, 'developer'), isEmpty);
      phone.asked.clear();
      final read = Completer<Object?>(), log = phone.answers['devLogRead'];
      phone.answers['devLogRead'] = read.future;
      app.setFlag('dev_mode', true);
      await _frame(tester);
      expect(find.descendant(of: keyed('settings-part-developer'), matching: find.byType(BonedText)), findsOneWidget, reason: 'being read');
      phone.answers['devLogRead'] = log;
      read.complete(log);
      await _frame(tester);
      expect(phone.times('devLogRead'), 1);
      expect(_row(tester, 'developer'), 'Developer | 2 lines in the log');
      phone.answers['devLogRead'] = {'lines': ['A picture was sent', 'A picture came', 'A picture failed'], 'report': '3'};
      Sms.instance.changes.add(5);
      await _frame(tester);
      expect(_row(tester, 'developer'), 'Developer | 3 lines in the log');
      // Switched off on its own page, which stays open over this one: what it shows can still be cleared, and still
      // follows the phone. Switched on again, it is there at once.
      app.setFlag('dev_mode', false);
      await _frame(tester);
      expect(_row(tester, 'developer'), isEmpty);
      phone.answers['devLogRead'] = {'lines': const [], 'report': ''};
      final model = _model(tester);
      unawaited(model.refresh());
      await _frame(tester);
      expect(model.devLines, isEmpty);
      phone.answers['devLogRead'] = log;
      expect(await changed(tester, model), 1);
      expect(model.devLines, hasLength(2));
      app.setFlag('dev_mode', true);
      await _frame(tester);
      expect(_row(tester, 'developer'), 'Developer | 2 lines in the log');
      // Settings opened again with it off does not read it.
      app.setFlag('dev_mode', false);
      await tester.pumpWidget(const SizedBox());
      phone.asked.clear();
      await _draw(tester, 'about-app', app);
      await changed(tester, _model(tester));
      expect(phone.times('status'), greaterThan(1), reason: 'asked as it opens, and for the change');
      expect(phone.times('devLogRead'), 0);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('back in front: what was changed outside the app is asked at once and drawn', (tester) async {
      await _draw(tester, 'appearance', app);
      final model = _model(tester);
      Future<int> back() => _told(model, () async {
            tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
            tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
            await _frame(tester);
          });
      phone.asked.clear();
      final same = await back();
      expect(phone.times('status'), 1);
      _perf('settings22', 'times Settings is told to draw again as the app comes back in front, nothing changed', same, 'times');
      expect(same, 0);
      expect(find.text('Off in Android'), findsNothing);
      phone.answers['status'] = {'isDefault': true, 'contacts': true, 'notifications': false, 'phone': true, 'battery': false};
      final other = await back();
      expect(find.text('Off in Android'), findsOneWidget);
      expect(other, 1);
      await tester.pumpWidget(const SizedBox());
    });

    group('on a computer linked to its phone', () {
      late _Link link;
      late _Calls calls;
      late SmsCalls before;
      setUp(() {
        before = Sms.calls;
        link = _Link();
        calls = _Calls(link);
        Sms.calls = calls;
      });
      tearDown(() {
        Sms.calls = before;
        GmWeb.instance
          ..carried = false
          ..paired = false
          ..connected = false;
      });

      test('what is asked over the link for twenty changes in a second, and what the phone can do being another', () => fakeAsync((async) {
            unawaited(calls.init());
            async.flushMicrotasks();
            link.connected.add(null);
            async.elapse(const Duration(seconds: 1));
            expect(Sms.can('mmsStatus'), isTrue);
            final model = SettingsModel(app)..start();
            async.elapse(const Duration(seconds: 1));
            expect((model.archived, model.ownNumber), (3, '+15551230001'));
            link.asked.clear();
            var told = 0;
            model.addListener(() => told++);
            for (var i = 0; i < 20; i++) {
              Sms.instance.changes.add(5);
              async.elapse(const Duration(milliseconds: 50));
            }
            async.elapse(const Duration(seconds: 1));
            _perf('settings22', 'requests to a linked phone for 20 changes in a second', link.asked.length, 'requests');
            _perf('settings22', 'times Settings is told to draw again for them, on a linked computer', told, 'times');
            expect(link.asked.length, lessThanOrEqualTo(12), reason: 'four questions, three times');
            expect(told, 0);
            told = 0;
            link.caps = [...link.caps, 'translate'];
            link.connected.add(null);
            async.elapse(const Duration(seconds: 1));
            expect(Sms.can('translate'), isTrue);
            _perf('settings22', 'times Settings is told to draw again as the linked phone can do more', told, 'times');
            expect(told, 1);
            model.dispose();
            calls.dispose();
            link.dispose();
          }));

      testWidgets('Google Messages, and the texts that wait for the phone, are said in the frame after the change', (tester) async {
        Sms.calls = calls = _Quiet(link);
        // This copy neither carries the helper Google Messages is read with, nor can fetch it.
        HelperStore.instance = HelperStore(pins: const {});
        addTearDown(() => HelperStore.instance = HelperStore());
        final scope = DeskScope(link: link, calls: calls, store: _Store(), child: const DeskShell());
        await pumpScreen(tester, await loadSheet(tester), scope, app, size: const Size(1200, 900), platform: 'desktop');
        AppShellState.live!.settings('devices');
        await settle(tester);
        expect(_row(tester, 'phone'), 'Your phone | Pixel · local network');
        expect(_row(tester, 'gmessages'), isEmpty);
        Future<void> changed(VoidCallback change) async {
          await tester.pump(const Duration(seconds: 1));
          change();
          Sms.instance.changes.add(-1);
          await _frame(tester);
        }

        final gm = GmWeb.instance;
        await changed(() => gm.carried = true);
        expect(_row(tester, 'gmessages'), 'Google Messages | Not paired');
        await changed(() => gm.paired = true);
        expect(_row(tester, 'gmessages'), 'Google Messages | Paired');
        await changed(() => gm.connected = true);
        expect(_row(tester, 'gmessages'), 'Google Messages | Connected');
        AppShellState.live!.settings('phone');
        await settle(tester);
        expect(find.textContaining('texts waiting'), findsNothing);
        await changed(() => calls.waitingNow = 2);
        expect(find.textContaining('· 2 texts waiting ·'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 30));
        link.dispose();
      });
    });
  });

  group('settings23: messages to and from a friend with Direct on, whose ledger lists each', () {
    final me = NetKeys.generate(), sam = NetKeys.generate();
    final key = NetCrypto.netKey(NetCrypto.conversationKey(me, sam.public)!);
    late MemoryFsStore kept;

    setUp(() {
      final secrets = <String, String>{};
      kept = MemoryFsStore();
      Net.ledgerStore = () => kept;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
        final a = call.arguments is Map ? call.arguments as Map : const {};
        switch (call.method) {
          case 'netIdentity':
            return {'id': me.id, 'key': base64Encode(me.public)};
          case 'netSign':
            return NetCrypto.sign(me, (a['message'] as List).cast<int>());
          case 'netPeers':
            return [
              {'id': sam.id, 'address': '@sam', 'key': key},
            ];
          case 'buddiesKept':
            return jsonEncode([
              {'u': 'sam', 'i': sam.id, 'k': base64Encode(sam.public), 's': 'yes'},
            ]);
          case 'netSmsDrain':
            return const <Object>[];
          case 'secretKeep':
            final value = '${a['value'] ?? ''}';
            value.isEmpty ? secrets.remove('${a['name']}') : secrets['${a['name']}'] = value;
            return null;
          case 'secretRead':
            return secrets['${a['name']}'];
        }
        return null;
      });
    });
    tearDown(() async {
      await Net.instance.shutdown();
      Net.p2pNode = null;
      Net.ledgerStore = Net.defaultLedgerStore;
    });

    test('fifty texts sent, answered and come', () async {
      Net.p2pNode = FakeP2pMesh().node;
      app.set(Net.directName, 'on');
      await Net.instance.start(app, carriers: [PlainCarrier('hub')]);
      final net = Net.instance;
      for (var i = 0; i < 400 && !(net.p2p!.loaded && net.p2p!.card != null && net.ledger!.loaded); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      final ledger = net.ledger!, peer = net.byId(sam.id)!;
      Future<void> text() => net.send(peer, Envelope(kind: 'words', body: {'t': 'hello'}), only: {'hub'});
      await text();
      final model = SettingsModel(app)..start(readPhone: false);
      addTearDown(model.dispose);
      await pumpEventQueue();
      Future<int> told(FutureOr<void> Function() during) => _told(model, () async {
            await during();
            await pumpEventQueue();
          });

      final sent = await told(() async {
        for (var i = 0; i < 50; i++) {
          await text();
        }
      });
      final sentBook = await ledgerSnapshot(ledger, me.id, sam.id);
      expect(sentBook.sentTo(sam.id), hasLength(51));
      _perf('settings23', 'times Settings is told to draw again for 50 texts to a friend, with Direct on', sent, 'times');
      final answered = await told(() async {
        for (final x in sentBook.sentTo(sam.id).skip(1)) {
          net.board!.answeredBy(sam.id, x.id);
        }
        await ledger.host.running.settled;
      });
      final replies = await ledgerSnapshot(ledger, me.id, sam.id);
      expect(replies.sentTo(sam.id).where((x) => x.answered), hasLength(50));
      _perf('settings23', 'times Settings is told to draw again as those 50 are answered', answered, 'times');

      final hub = net.board!.carrier('hub')! as PlainCarrier;
      void receive(String id) {
        final words = Envelope(kind: 'words', id: id, body: {'t': 'hello'});
        hub.take(Packet.wrap(from: sam.id, sealed: true, payload: NetCrypto.seal(key, words.encode())), from: sam.id);
      }
      final came = await told(() async {
        for (var i = 0; i < 50; i++) {
          receive('came-$i');
        }
        await pumpEventQueue();
        await ledger.host.running.settled;
      });
      final before = await ledgerSnapshot(ledger, me.id, sam.id);
      expect(before.gotFrom(sam.id), hasLength(50));
      _perf('settings23', 'times Settings is told to draw again for 50 texts from a friend, with Direct on', came, 'times');
      expect((sent, answered, came), (0, 0, 0));

      // Restore a comparison from the previous version, then deliver its missing message through the running board.
      const relay = 'wss://relay.example';
      before.checked(relay, sam.id, '${sam.id}.phone', matched: 3);
      before.putMissing(sam.id, 'late-1', 'made', relay: relay);
      await before.flush();
      expect(await told(ledger.load), 1);
      final now = DateTime.now().millisecondsSinceEpoch;
      expect(ledger.relays[relay]!.matched(now), 3);
      final made = ledger.relays[relay]!.madeUp(now);
      final late = await told(() async {
        receive('late-1');
        await pumpEventQueue();
        await ledger.host.running.settled;
      });
      expect(ledger.relays[relay]!.madeUp(now), made + 1);
      expect(late, 1);

      // And every line of its books is written, told or not.
      final again = await ledgerSnapshot(ledger, me.id, sam.id);
      expect([for (final x in again.sentTo(sam.id)) (x.id, x.answered)], [for (final x in replies.sentTo(sam.id)) (x.id, x.answered)]);
      expect(again.sentTo(sam.id), hasLength(51));
      expect(again.gotFrom(sam.id), hasLength(51));
    });
  });
}
