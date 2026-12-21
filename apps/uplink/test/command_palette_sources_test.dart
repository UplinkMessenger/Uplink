import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/command_search.dart';
import 'package:ghost_messaging/files/drive.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/net/crypto.dart' show NetKeys;
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/net/net.dart' show Net;
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/command_palette/command_palette.dart';
import 'package:ghost_messaging/ui/nav_style.dart';
import 'package:ghost_messaging/ui/shell.dart';
import 'package:ghost_messaging/voice/channels.dart' show AppHangoutStore, Voice;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:glacier/glacier.dart';

import 'inbox_screens_test.dart' show FakeNetwork;
import 'support/list_harness.dart';

class _TestAccount extends Account {
  _TestAccount()
    : super(relay: HubAccountRelay(), port: SmsAccountPort(), store: MemoryMeStore(), profiles: AppAccountProfiles());
  void change(String address) {
    store = MemoryMeStore()..kept['acct_address'] = address;
    notifyListeners();
  }
}

class _SearchPhone implements SmsCalls, PhoneSide {
  final original = Sms.calls;
  bool failLoad = false;
  bool failWrite = false;
  int loads = 0;
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (method == 'secretRead') return (arguments['name'] == Me.mineSecret ? '1a' * 32 : null) as T?;
    if (method == 'threadFor' && failWrite) throw StateError('not connected');
    if (method == 'messages') {
      loads++;
      if (failLoad) throw StateError('unavailable');
    }
    return original.invokeMethod<T>(method, arguments);
  }
}

void main() {
  final shipped = PluginRegistry.instance;
  final oldStore = FilesStore.instance;
  late Directory data;
  late FilesStore store;
  late AppState app;
  late ListPhone phone;
  late Circle circle;
  late VoiceChannel chat, files;
  late FakeNetwork network;
  late AppShellState shell;

  Finder by(String id) => find.byKey(ValueKey('command-$id'));
  Finder button(String label) => find.descendant(
    of: by('preview'),
    matching: find.byWidgetPredicate((w) => w is GlacierPressable && w.semanticLabel == label),
  );
  Finder getInput() => find.descendant(of: by('preview'), matching: find.byType(EditableText));
  List<PaletteRow> rows() => CommandPalette.live!.rows.toList();
  List<String> labels() => rows().map((r) => r.command.label).toList();
  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pump();
    await t.tap(f);
    await settle(t);
  }

  Future<void> hit(WidgetTester t, String id) => tap(t, by('hit-quick:$id'));
  Future<void> key(WidgetTester t, LogicalKeyboardKey k) async {
    await t.sendKeyEvent(k);
    await settle(t);
  }

  Future<void> type(WidgetTester t, String text) async {
    await t.enterText(getInput(), text);
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  }

  SpaceFile file(int n, String name, {bool image = true}) => SpaceFile(
    id: '$n' * 32,
    name: name,
    size: 80,
    mime: image ? 'image/png' : 'text/plain',
    sha: '',
    key: Uint8List(32),
    prefix: Uint8List(8),
    by: 'ava',
    byName: 'Ava',
    at: n,
    thumb: image
        ? base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
          )
        : null,
  );

  setUp(() {
    app = AppState()
      ..setTheme('dark')
      ..set(NavStyle.pref, NavStyle.rail.name);
    phone =
        ListPhone([
            ListPhone.conversation(1, '+15550101', 'Afternoon at the park', name: 'Mina', unread: true, minutes: 2),
            {...ListPhone.conversation(2, '+15550102', 'Sunset', name: 'Karl', minutes: 1), 'draft': 'Draft proposal'},
          ])
          ..contacts.addAll([
            {'address': '+15550101', 'name': 'Mina', 'label': 'Mobile'},
            {'address': '+15550107', 'name': 'Alicia Snow', 'label': 'Mobile'},
          ])
          ..install();
    phone.messages[1] = [
      {'id': 8, 'kind': 'sms', 'body': 'Afternoon at the park', 'date': 1700000000000},
    ];
    PluginRegistry.instance = PluginRegistry(const []);
    final now = DateTime.now();
    network = FakeNetwork(
      'telegram',
      'Telegram',
      [
        InboxChat(
          network: 'telegram',
          id: 'c1',
          title: 'Travel club',
          date: now,
          group: true,
          unread: 1,
          snippet: 'The itinerary',
        ),
        InboxChat(network: 'telegram', id: 'c2', title: 'Tess', date: now, snippet: 'Airports are busy', unread: 1),
        InboxChat(network: 'telegram', id: 'c3', title: 'Max', date: now, snippet: 'Outbox preview', lastFromMe: true),
      ],
      {
        'c1': [
          InboxMessage(id: 't1', text: 'Parking garage', date: now, mine: true),
          InboxMessage(
            id: 't2',
            text: 'The itinerary',
            date: now,
            mine: false,
            sender: 'Kara',
            senderId: 'kara',
            media: [const InboxMedia(kind: 'photo', fileId: 18, name: 'tickets.png')],
          ),
        ],
      },
    );
    Inbox.instance = Inbox.of([network]);
    data = Directory.systemTemp.createTempSync('palette-sources');
    store = FilesStore.forTest(base: null, signer: KeysSigner(NetKeys.generate()), data: data);
    FilesStore.instance = store;
    circle = Circle(
      seed: 'ab' * 32,
      owner: '',
      manifest: CircleManifest(
        owner: '',
        version: 1,
        name: 'Orchid',
        hue: 'indigo',
        spaces: [
          CircleSpace(seed: 'ae' * 32, name: 'Field notes', kind: SpaceKind.text),
          CircleSpace(seed: 'ad' * 32, name: 'Botany', kind: SpaceKind.files),
        ],
      ),
    );
    Circles.instance.join(circle);
    Circles.instance.noteSeen(circle, {'robin': 'Robin Lane', 'sam': 'Sam Park'});
    chat = circle.channels.firstWhere((c) => c.kind == SpaceKind.text);
    files = circle.channels.firstWhere((c) => c.kind == SpaceKind.files);
    store.put(files, [file(1, 'Lavender.png'), file(2, 'Species.txt', image: false)]);
    Voice.instance.testApp = app;
    AppHangoutStore(app).keepMessages(chat.chatRoom, [
      HangoutMessage(
        id: 'post',
        from: 'ava',
        name: 'Ava',
        text: 'Greenhouse photos',
        at: now.millisecondsSinceEpoch,
        files: [file(3, 'Fern.png')],
      ),
    ]);
  });
  tearDown(() async {
    PluginRegistry.instance = shipped;
    Voice.instance.testApp = null;
    Inbox.instance = null;
    FilesStore.instance = oldStore;
    await store.clear();
    data.deleteSync(recursive: true);
    await Circles.instance.clear();
  });
  Future<void> open(WidgetTester t, {bool search = true, bool legacy = false}) async {
    if (legacy) {
      app
        ..setTheme('light')
        ..set(NavStyle.pref, NavStyle.classic.name);
    }
    await pumpScreen(
      t,
      await loadSheet(t),
      const AppShell(),
      app,
      theme: legacy ? 'light' : 'dark',
      platform: 'desktop',
      size: const Size(1240, 850),
    );
    await settle(t);
    shell = AppShellState.live!;
    if (search) {
      shell.quickSwitch();
      await settle(t);
    }
  }

  testWidgets('Message search uses inbox history, empty-history snippets and drafts without marking chats read', (
    t,
  ) async {
    await open(t);
    await tap(t, by('filter-messages'));
    for (final term in ['itinerary', 'Airports', 'Parking garage', 'Outbox preview', 'Draft proposal', 'Greenhouse']) {
      await type(t, term);
      expect(labels().single, contains(term));
    }
    await type(t, 'tickets.png');
    expect(labels(), ['The itinerary']);
    await type(t, 'is:unread');
    expect(labels(), containsAll(['The itinerary', 'Airports are busy', 'Afternoon at the park']));
    expect(labels(), isNot(contains('Parking garage')));
    expect(network.read, isEmpty);
    expect(network.wanted, isEmpty);
    await type(t, 'itinerary');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await settle(t);
    expect(shell.paletteOpen, isFalse);
    expect(network.watched, 'c1');
    await close(t);
  });

  testWidgets('Scoped inbox and space searches jump to the selected original message', (t) async {
    await open(t, search: false);
    final jumps = <String>[];
    final context = t.element(find.byType(CommandPalette));
    ChatSearch.inbox(context, network, network.chats.first, jump: jumps.add)!.onPress();
    await settle(t);
    await type(t, 'Parking');
    expect(labels(), ['Parking garage']);
    await key(t, LogicalKeyboardKey.enter);
    expect(jumps, ['t1']);
    expect(network.read, isEmpty);
    ChatSearch.space(context, chat, jumps.add)!.onPress();
    await settle(t);
    await type(t, 'Greenhouse');
    expect(labels().single, contains('Greenhouse'));
    await key(t, LogicalKeyboardKey.enter);
    expect(jumps, ['t1', 'post']);
    await close(t);
  });

  testWidgets('Circle search switches between local members and file listings, retaining the selected circle', (
    t,
  ) async {
    await open(t);
    await type(t, 'Orchid');
    await tap(t, by('related'));
    expect(by('filter-members'), findsOneWidget);
    expect(labels(), contains('Robin Lane'));
    await tap(t, by('filter-files'));
    expect(labels(), unorderedEquals(['Lavender.png', 'Species.txt']));
    await type(t, 'Lavender');
    expect(find.descendant(of: by('detail'), matching: find.byType(Image)), findsWidgets);
    await tap(t, by('filter-members'));
    await type(t, 'Robin');
    expect(labels(), ['Robin Lane']);
    await key(t, LogicalKeyboardKey.enter);
    expect(shell.paletteOpen, isFalse);
    expect(find.textContaining('Robin'), findsWidgets);
    await close(t);
  });

  testWidgets('A file-kind scope excludes documents and offers only local images', (t) async {
    await open(t, search: false);
    final context = t.element(find.byType(CommandPalette));
    shell.quickSwitch(
      search: ChatSearch.files(
        context,
        files,
        store,
        kind: FileKind.image,
        openFolder: (_) => fail('no folders in an image search'),
      ),
    );
    await settle(t);
    expect(labels(), ['Lavender.png']);
    await key(t, LogicalKeyboardKey.enter);
    expect(shell.paletteOpen, isFalse);
    await close(t);
  });

  testWidgets('Broader file search includes space attachments and stored files with local thumbnails', (t) async {
    await open(t);
    await tap(t, by('filter-files'));
    await type(t, '.png');
    expect(labels(), unorderedEquals(['Lavender.png', 'Fern.png']));
    await tap(t, by('coverage'));
    expect(find.text('Extended cache'), findsOneWidget);
    await tap(t, by('coverage'));
    expect(find.text('Recent only'), findsOneWidget);
    await tap(t, button('Clear search'));
    expect(labels(), contains('Species.txt'));
    await key(t, LogicalKeyboardKey.backspace);
    expect(by('scope'), findsNothing);
    await close(t);
  });

  testWidgets('Keyboard and pointer navigation select real contacts and expose copy actions', (t) async {
    await open(t);
    await type(t, 'Alicia');
    expect(labels(), ['Alicia Snow']);
    await key(t, LogicalKeyboardKey.contextMenu);
    expect(find.text('Copy address'), findsOneWidget);
    await key(t, LogicalKeyboardKey.escape);
    await type(t, '');
    await key(t, LogicalKeyboardKey.end);
    await key(t, LogicalKeyboardKey.home);
    final second = rows()[1];
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    await mouse.moveTo(t.getCenter(by('hit-${second.id}')));
    await settle(t);
    expect(find.descendant(of: by('detail'), matching: find.text(second.command.label)), findsOneWidget);
    await mouse.removePointer();
    await close(t);
  });

  testWidgets('Filter menus recover from unavailable values and can be cleared independently', (t) async {
    await open(t);
    await tap(t, by('pick-tag'));
    expect(labels(), contains('No tags yet'));
    await key(t, LogicalKeyboardKey.backspace);
    await tap(t, by('more'));
    expect(labels(), contains('From'));
    await hit(t, 'filter:from');
    expect(labels(), contains('Kara'));
    await type(t, 'unknown-user');
    expect(rows(), isEmpty);
    expect(find.text('No matching options'), findsOneWidget);
    await key(t, LogicalKeyboardKey.escape);
    await type(t, 'is:unread from:');
    await key(t, LogicalKeyboardKey.escape);
    expect(labels(), contains('The itinerary'));
    await tap(t, by('remove-0'));
    expect(by('remove-0'), findsNothing);
    await tap(t, by('pick-place'));
    expect(labels(), contains('Travel club'));
    await key(t, LogicalKeyboardKey.backspace);
    await close(t);
  });

  testWidgets('Saved search validation rejects empty, oversized and duplicate names and supports deletion', (t) async {
    await open(t);
    await type(t, 'Afternoon');
    await tap(t, by('save'));
    await hit(t, 'save-only');
    expect(find.text('Enter a name'), findsOneWidget);
    await type(t, 'a' * 81);
    await hit(t, 'save-only');
    expect(find.text('Use 80 characters or fewer'), findsOneWidget);
    await type(t, 'At the park');
    await hit(t, 'save-only');
    expect(labels(), contains('Afternoon at the park'));
    await tap(t, by('save'));
    await type(t, 'At the park');
    await hit(t, 'save-only');
    expect(find.text('Choose a different name'), findsOneWidget);
    await key(t, LogicalKeyboardKey.escape);
    await tap(t, by('saved'));
    await hit(t, 'manage:0');
    await hit(t, 'delete');
    await hit(t, 'confirm-delete');
    expect(labels(), contains('No saved searches yet'));
    await close(t);
  });

  testWidgets('A personal tag filters results and is removable without losing the original query', (t) async {
    await open(t);
    await type(t, 'Afternoon');
    await tap(t, by('tags'));
    await type(t, 'Planning');
    await key(t, LogicalKeyboardKey.enter);
    await tap(t, by('item-tag-0'));
    expect(labels(), ['Afternoon at the park']);
    expect(by('remove-0'), findsOneWidget);
    await tap(t, by('remove-0'));
    expect(t.widget<EditableText>(getInput()).controller.text, 'Afternoon');
    await close(t);
  });

  testWidgets('A saved scoped inbox search reopens the chat history, then responds to fresh messages', (t) async {
    await open(t);
    await type(t, 'Travel club');
    await tap(t, by('related'));
    await type(t, 'Parking');
    await tap(t, by('save'));
    await type(t, 'Garage');
    await hit(t, 'save-only');
    await key(t, LogicalKeyboardKey.backspace);
    await tap(t, by('saved'));
    await hit(t, 'load:0');
    expect(by('scope'), findsOneWidget);
    expect(labels(), ['Parking garage']);
    await network.send('c1', 'Parking lot');
    await settle(t);
    expect(labels(), unorderedEquals(['Parking lot', 'Parking garage']));
    await tap(t, button('Clear search'));
    await key(t, LogicalKeyboardKey.backspace);
    expect(by('scope'), findsNothing);
    await close(t);
  });

  testWidgets('Scoped text search updates its cached messages and closes when the SMS thread disappears', (t) async {
    await open(t);
    await type(t, 'Mina');
    await tap(t, by('related'));
    expect(labels(), contains('Afternoon at the park'));
    store.put(files, [file(4, 'Basil.png')]);
    await settle(t);
    expect(by('scope'), findsOneWidget);
    phone.messages[1]!.insert(0, {
      'id': 9,
      'kind': 'sms',
      'body': 'Meet later',
      'date': DateTime.now().millisecondsSinceEpoch,
    });
    phone.conversations.first['date'] = DateTime.now().millisecondsSinceEpoch;
    phone.conversations.first['snippet'] = 'Meet later';
    Sms.instance.changes.add(1);
    await settle(t);
    await settle(t);
    expect(labels(), contains('Meet later'));
    phone.conversations.removeAt(0);
    Sms.instance.changes.add(1);
    await settle(t);
    await settle(t);
    expect(shell.paletteOpen, isFalse);
    await close(t);
  });

  testWidgets('Missing SMS history reports a loading error without leaving scoped search', (t) async {
    final calls = _SearchPhone();
    addTearDown(() => Sms.calls = calls.original);
    Sms.calls = calls;
    await open(t);
    await type(t, 'Mina');
    calls.failLoad = true;
    await tap(t, by('related'));
    await type(t, 'voucher');
    expect(find.text('Couldn’t load recent messages'), findsOneWidget);
    final failedLoads = calls.loads;
    calls.failLoad = false;
    phone.conversations.first['date'] = DateTime.now().millisecondsSinceEpoch;
    phone.conversations.first['snippet'] = 'Updated';
    Sms.instance.changes.add(1);
    await settle(t);
    await settle(t);
    expect(calls.loads, greaterThan(failedLoads));
    expect(find.text('Couldn’t load recent messages'), findsNothing);
    expect(find.text('Nothing found'), findsOneWidget);
    expect(by('scope'), findsOneWidget);
    await close(t);
  });

  testWidgets('Switching away from a prefix preserves the search words and opens the selected text thread', (t) async {
    await open(t);
    await type(t, '@Mina');
    await tap(t, by('filter-all'));
    expect(t.widget<EditableText>(getInput()).controller.text, 'Mina');
    await tap(t, by('related'));
    await type(t, 'Afternoon');
    expect(labels().first, 'Afternoon at the park');
    await tap(t, button('Jump to message'));
    expect(shell.thread, 1);
    await close(t);
  });

  testWidgets('An unavailable saved chat reports the loss but still permits deleting the search', (t) async {
    final library = SearchLibrary((raw) => app.keep('local_search_v1_${paletteId(['|'])}', raw));
    library.searches.add(SavedSearch('Old texts', SearchSpec('proposal', const [], scope: 'missing')));
    library.commit();
    await open(t);
    await type(t, '>Old texts');
    await key(t, LogicalKeyboardKey.enter);
    expect(find.text('This chat is unavailable'), findsOneWidget);
    await hit(t, 'manage:0');
    await hit(t, 'confirm-delete');
    expect(labels(), ['No saved searches yet']);
    await close(t);
  });

  testWidgets('A malformed saved-search preference survives reopening the unavailable list', (t) async {
    final pref = 'local_search_v1_${paletteId(['|'])}';
    app.keep(pref, 'broken');
    await open(t);
    await tap(t, by('saved'));
    expect(labels(), ['Saved searches could not be read']);
    await key(t, LogicalKeyboardKey.enter);
    expect(app.choice(pref, ''), 'broken');
    await close(t);
  });

  testWidgets('Due reminders are acknowledged once when a weekday rule is scheduled', (t) async {
    final pref = 'local_search_v1_${paletteId(['|'])}';
    final library = SearchLibrary((raw) => app.keep(pref, raw));
    final now = DateTime.now().millisecondsSinceEpoch;
    library.reminders['missing'] = now - 86400000;
    library.searches.add(
      SavedSearch('Travel', SearchSpec('Parking', const [], kind: 'messages'))
        ..configure(SearchTrigger.weekday, SearchEffect.digest)
        ..enabledAt = now,
    );
    library.commit();
    await open(t);
    final saved = SearchLibrary((_) {}, raw: app.choice(pref, ''));
    expect(saved.reminders['missing'], isNegative);
    expect(saved.searches.single.enabled, isTrue);
    await close(t);
  });

  testWidgets('A personal space opens from the command palette without needing circle membership', (t) async {
    final channel = VoiceChannel(seed: 'bc' * 32, name: 'Coffee table', kind: SpaceKind.text);
    final original = Voice.instance.own;
    Voice.instance.own = [channel];
    addTearDown(() => Voice.instance.own = original);
    await open(t);
    await type(t, 'Coffee table');
    expect(rows().single.channel, same(channel));
    await key(t, LogicalKeyboardKey.enter);
    expect(shell.paletteOpen, isFalse);
    expect(find.text('Coffee table'), findsWidgets);
    await close(t);
  });

  testWidgets('A refused conversation for an unlisted contact reports the error without opening a thread', (t) async {
    final calls = _SearchPhone()..failWrite = true;
    Sms.calls = calls;
    addTearDown(() => Sms.calls = calls.original);
    await open(t);
    await type(t, 'Alicia');
    expect(labels(), ['Alicia Snow']);
    await key(t, LogicalKeyboardKey.enter);
    expect(shell.paletteOpen, isFalse);
    expect(find.textContaining('not connected'), findsOneWidget);
    expect(phone.threads, isEmpty);
    await close(t);
  });

  testWidgets('The classic palette promotes names beginning with the search word before applying the limit', (t) async {
    for (var i = 0; i < 75; i++) {
      phone.conversations.add(
        ListPhone.conversation(
          i + 100,
          '+155504$i',
          'Coffee',
          name: i == 74 ? 'River walks' : 'Studio River $i',
          minutes: i + 4,
        ),
      );
    }
    await open(t, legacy: true);
    await t.enterText(find.descendant(of: find.byType(CommandPalette), matching: find.byType(EditableText)), 'River');
    await settle(t);
    expect(labels().first, 'River walks');
    expect(labels(), hasLength(CommandPalette.peopleMost));
    await close(t);
  });

  testWidgets('A scoped saved search shows manual as the only available trigger', (t) async {
    await open(t);
    await type(t, 'Travel club');
    await tap(t, by('related'));
    await type(t, 'Parking');
    await tap(t, by('save'));
    await type(t, 'Scoped garage');
    await hit(t, 'automate');
    await hit(t, 'trigger');
    final triggers = rows().where((row) => row.id.startsWith('quick:when:'));
    expect(triggers.where((row) => !row.command.disabled).map((r) => r.id), ['quick:when:manual']);
    expect(triggers.length, greaterThan(1));
    await close(t);
  });

  testWidgets('The reminder collection narrows the available places and overdue items can be dismissed', (t) async {
    final pref = 'local_search_v1_${paletteId(['|'])}';
    await open(t);
    await type(t, 'Afternoon at the park');
    await tap(t, by('remind'));
    final saved = SearchLibrary((raw) => app.keep(pref, raw), raw: app.choice(pref, ''));
    final ref = saved.reminders.keys.single;
    await close(t);
    // A new app state reloads persisted reminders on the next launch.
    app = AppState()
      ..setTheme('dark')
      ..set(NavStyle.pref, NavStyle.rail.name);
    saved.reminders[ref] = -DateTime.now().millisecondsSinceEpoch;
    saved.commit();
    await open(t);
    await tap(t, by('saved'));
    await hit(t, 'reminders');
    expect(labels(), ['Afternoon at the park']);
    await tap(t, by('pick-place'));
    expect(labels(), contains('Mina'));
    await key(t, LogicalKeyboardKey.escape);
    expect(button('Dismiss reminder'), findsOneWidget);
    await tap(t, by('remind'));
    expect(rows(), isEmpty);
    expect(SearchLibrary((_) {}, raw: app.choice(pref, '')).reminders, isEmpty);
    await close(t);
  });

  testWidgets('The local followed-topics action opens the topics page for the signed-in device', (t) async {
    final previous = Net.instance.id;
    Net.instance.id = 'test-device';
    addTearDown(() => Net.instance.id = previous);
    await open(t);
    await type(t, 'Followed topics');
    expect(rows().single.id, 'do:topics');
    await key(t, LogicalKeyboardKey.enter);
    expect(shell.paletteOpen, isFalse);
    expect(find.text('Followed topics'), findsWidgets);
    await close(t);
  });

  testWidgets('Personal file search uses the current account and closes before switching profiles', (t) async {
    final original = Account.instance;
    final account = _TestAccount()..change('account-a');
    Account.instance = account;
    final calls = _SearchPhone();
    Sms.calls = calls;
    addTearDown(() {
      Sms.calls = calls.original;
      Account.instance = original;
    });
    final channel = Drive.channelOf(List.filled(32, 0x1a));
    store.put(channel, [file(5, 'Petals.png')]);
    await open(t);
    await type(t, 'Petals');
    expect(labels(), ['Petals.png']);
    account.change('account-b');
    await settle(t);
    expect(shell.paletteOpen, isFalse);
    await close(t);
  });

  testWidgets('Opening the TLDR collection directly shows an empty digest, then returns to all search', (t) async {
    await open(t, search: false);
    shell.quickSwitch(search: ChatSearch.digest());
    await settle(t);
    expect(by('collection'), findsOneWidget);
    expect(rows(), isEmpty);
    await tap(t, by('collection'));
    expect(labels(), contains('Travel club'));
    expect(by('collection'), findsNothing);
    await close(t);
  });
}
