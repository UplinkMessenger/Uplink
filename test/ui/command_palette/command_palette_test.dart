import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/compute/native_search.dart' as native;
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/files/files_store.dart' show FilesStore, SpaceFile;
import 'package:uplink_crypto/crypto.dart' show NetKeys;
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/friends/file_card.dart' show FileCard;
import 'package:ghost_messaging/app/keys.dart';
import 'package:ghost_messaging/l10n/words.dart';
import 'package:uplink_crypto/packet.dart' show Envelope;
import 'package:ghost_messaging/net/tunnel/tunnel.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/store_build.dart';
import 'package:ghost_messaging/ui/circles/circle_screen.dart';
import 'package:ghost_messaging/ui/circles/members_drawer.dart';
import 'package:ghost_messaging/ui/command_palette/command_palette.dart';
import 'package:ghost_messaging/ui/chat/compose.dart';
import 'package:ghost_messaging/ui/people/contacts.dart';
import 'package:ghost_messaging/ui/chat/conversations.dart';
import 'package:ghost_messaging/ui/settings/feedback_screen.dart';
import 'package:ghost_messaging/files/ui/files_screen.dart';
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/chat/thread.dart';
import 'package:ghost_messaging/ui/network/tor_chip.dart';
import 'package:ghost_messaging/voice/friend_calls.dart';
import 'package:ghost_messaging/voice/voice.dart' show SpaceKind, VoiceChannel;
import 'package:ghost_messaging/vpn/vpn.dart';
import 'package:glacier/glacier.dart';

import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart' show SpaceHarness;

// The command palette (lib/ui/command_palette/command_palette.dart): the quick switcher's field, grown to go anywhere
// in the app and run what the app can do. What it
// lists with nothing typed and with something typed, that each kind of row does what the app's own row, button or key
// for it does, and that the rows a device or a moment has no use for are not there.

final _circle = Circle(
  seed: '7' * 64,
  owner: '',
  manifest: CircleManifest(owner: '', version: 1, name: 'OnlyGhosts', hue: 'indigo', icon: 'sparkles', spaces: [
    CircleSpace(seed: '7a' * 32, name: 'General', kind: SpaceKind.text),
    CircleSpace(seed: '7b' * 32, name: 'Plans', kind: SpaceKind.text),
  ]),
);

/// Nine conversations, the newest first: a number unread, a friend by username, two names with "an" in them, a group.
List<Map<String, Object?>> _phone() => [
      ListPhone.conversation(1, '+15550100', 'Call me when you land', name: 'Dad', minutes: 1),
      ListPhone.conversation(2, '+15550101', 'See you at eight', name: 'Mina', minutes: 2, unread: true),
      ListPhone.conversation(3, '@maya', 'Lunch tomorrow?', name: 'Maya Chen', minutes: 3),
      ListPhone.conversation(4, '+15550104', 'The keys are under the mat', name: 'Joanna Reyes', minutes: 4),
      ListPhone.conversation(5, '+15550105', 'ok', name: 'Anna Park', minutes: 5),
      {
        ...ListPhone.conversation(6, '+15550106', 'Who is bringing the tent?', minutes: 6),
        'people': [ListPhone.person('+15550106', 'Sam Hill'), ListPhone.person('+15550107', 'Riley Fox')],
      },
      ListPhone.conversation(7, '+15550108', 'Thanks!', name: 'Priya Shah', minutes: 7),
      ListPhone.conversation(8, '+15550109', 'Happy birthday', name: 'Jo Park', minutes: 8),
      ListPhone.conversation(9, '+15550110', 'Your parcel is at the depot, don’t forget it', name: 'Parcel Desk', minutes: 9),
    ];

/// Friends by username as the app keeps them.
class _Kept implements BuddiesPort {
  _Kept(this.list);
  final List<Buddy> list;
  @override
  Future<({String id, String key})> me() async => (id: 'me', key: 'k');
  @override
  String? get username => 'matt';
  @override
  String get displayName => 'Matt';
  @override
  String get bio => '';
  @override
  Future<({String id, String key})?> whois(String username) async => null;
  @override
  Future<void> keep(String json) async {}
  @override
  Future<String> kept() async => jsonEncode([for (final b in list) b.toJson()]);
  @override
  Future<bool> send(String id, Envelope envelope, {bool sealed = true}) async => true;
  @override
  Stream<({String from, Envelope envelope})> get received => const Stream.empty();
  @override
  Stream<({String from, Envelope envelope})> get greetings => const Stream.empty();
}

/// Calls that write down who was rung and reach nobody.
class _Calls extends FriendCalls {
  final rang = <String>[];
  @override
  Future<bool> call(Buddy buddy, {bool video = false, Future<void> Function(VoiceChannel c, bool video)? join}) async {
    rang.add('${buddy.username} ${video ? 'video' : 'voice'}');
    return false;
  }
}

/// A VPN that is only its switch.
class _Vpn extends Vpn {
  _Vpn({required bool offered}) : super(offered: offered);
  final asked = <String>[];
  bool _on = false;
  @override
  bool get on => _on;
  @override
  bool get wanted => _on;
  @override
  Future<void> turnOn() async {
    asked.add('on');
    _on = true;
  }

  @override
  Future<void> turnOff({VpnError? problem}) async {
    asked.add('off');
    _on = false;
  }
}

final _primary = Platform.isMacOS ? LogicalKeyboardKey.metaLeft : LogicalKeyboardKey.controlLeft;

Finder _inPalette(Finder what) => find.descendant(of: find.byKey(const ValueKey('quick-switcher')), matching: what);

/// The palette's row that reads [words].
Finder _row(String words) => find.ancestor(of: _inPalette(find.text(words, findRichText: true)), matching: find.byType(GlacierPressable));

CommandPaletteState get _palette => CommandPalette.live!;

/// Tor's row, where this machine's test run found a core with Tor in it (as test/ui/network/hide_from_relay_test.dart allows for).
List<String> get _tor => [if (TorChip.offered()) 'Turn Tor on'];
List<String> _labels(String group) => [for (final r in _palette.rows) if (r.command.group == group) r.command.label];
PaletteRow? _one(String id) => _palette.rows.where((r) => r.id == id).firstOrNull;

void main() {
  late PluginRegistry shipped;
  late ListPhone phone;
  late Vpn vpnWas;
  late _Calls calls;

  setUp(() {
    shipped = PluginRegistry.instance;
    PluginRegistry.instance = PluginRegistry(const []);
    vpnWas = Vpn.instance;
    Vpn.instance = _Vpn(offered: false);
    calls = _Calls();
    FriendCalls.instance = calls;
  });

  tearDown(() async {
    PluginRegistry.instance = shipped;
    Vpn.instance = vpnWas;
    FriendCalls.instance = FriendCalls();
    Buddies.instance = null;
    StoreBuild.testAs(null);
    Words.instance.setForTest('en', const {});
    await Circles.instance.clear();
    openCircleSpaceSeed.value = null;
  });

  /// The app's frame on a computer's window, with the phone's nine conversations, a circle of two spaces, and two
  /// friends by username: Maya, written to already, and Kevin, not yet.
  Future<AppShellState> open(WidgetTester tester, {TextDirection? direction, TokenSheet? sheet, Size size = const Size(1100, 760), bool graphite = false,
      List<Map<String, Object?>>? conversations}) async {
    phone = ListPhone(conversations ?? _phone())
      ..contacts.addAll([
        {'address': '+15550100', 'name': 'Dad', 'photo': null, 'label': 'Mobile'},
        {'address': '+15550199', 'name': 'Danielle Moss', 'photo': null, 'label': 'Mobile'},
      ])
      ..install();
    final buddies = Buddies(_Kept(const [
      Buddy(username: 'maya', id: 'a', key: 'k', name: 'Maya Chen'),
      Buddy(username: 'kev', id: 'b', key: 'k', name: 'Kevin Wu'),
    ]));
    await tester.runAsync(buddies.start);
    Buddies.instance = buddies;
    Circles.instance.join(_circle);
    final state = AppState()..setTheme(graphite ? 'dark' : 'light');
    if (graphite) {
      state.set(NavStyle.pref, NavStyle.rail.name);
    }
    await pumpScreen(tester, sheet ?? await loadSheet(tester), const AppShell(), state, size: size, platform: 'desktop', direction: direction, theme: graphite ? 'dark' : 'light');
    await settle(tester);
    return AppShellState.live!;
  }

  Future<void> type(WidgetTester tester, String words) async {
    await tester.enterText(_inPalette(find.byType(EditableText)), words);
    // The phone's contacts are asked a moment after the typing stops.
    await settle(tester);
  }

  Future<void> choose(WidgetTester tester, String id) async {
    expect(_one(id), isNotNull, reason: 'no row $id among ${[for (final r in _palette.rows) r.id]}');
    _palette.choose(id);
    await settle(tester);
  }

  Finder key(String name) => find.byKey(ValueKey(name));
  testWidgets('Search Plugins from All or the Plugins filter and open the result', (tester) async {
    PluginRegistry.instance = PluginRegistry(shippedPlugins.where((p) => p.id == 'soundboard').toList());
    await open(tester, graphite: true);
    await tester.tap(key('messages-open-palette'));
    await settle(tester);
    await type(tester, 'soundboard');
    expect(_one('plugin:soundboard'), isNotNull);
    await tester.tap(key('command-filter-plugins'));
    await settle(tester);
    expect(_palette.rows.single.id, 'plugin:soundboard');
    await tester.tap(key('command-hit-plugin:soundboard'));
    await settle(tester);
    expect(key('command-preview'), findsNothing);
    expect(key('plugins-add-soundboard'), findsOneWidget);
  });

  testWidgets('Graphite Preview opens from Messages, filters real results and runs the selection', (tester) async {
    final h = await SpaceHarness.load(tester);
    final shell = await open(tester, graphite: true, sheet: h.sheet, size: const Size(1230, 780));
    await tester.tap(key('messages-open-palette'));
    await settle(tester);
    expect(key('command-preview'), findsOneWidget);
    expect(tester.getRect(key('command-detail')).left, greaterThan(tester.getCenter(key('command-preview')).dx));
    if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('shots/command-palette-preview-dark.png'));
    await type(tester, '#plans');
    expect(_palette.rows.single.command.label, 'Plans');
    await type(tester, '@maya');
    expect(_palette.rows.single.id, 'c:3');
    expect(find.descendant(of: key('command-detail'), matching: find.text('Lunch tomorrow?')), findsOneWidget);
    await type(tester, '>new message');
    expect(_palette.rows.first.id, 'do:new-message');
    await type(tester, 'not-a-match-in-this-list');
    expect(_palette.rows, isEmpty);
    await type(tester, 'parcel');
    await tester.tap(key('command-filter-messages'));
    await settle(tester);
    expect(_palette.rows.single.command.label, contains('depot'));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(shell.paletteOpen, isFalse);
    await tester.sendKeyDownEvent(_primary);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(_primary);
    await settle(tester);
    expect(tester.widget<EditableText>(_inPalette(find.byType(EditableText))).controller.text, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await settle(tester);
    expect(find.descendant(of: key('command-detail'), matching: find.text('Mina')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(shell.thread, 2);
    expect(shell.paletteOpen, isFalse);
    shell.quickSwitch();
    await settle(tester);
    await type(tester, '>search this chat');
    expect(_palette.rows.single.id, 'do:search-current');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(key('command-scope'), findsOneWidget);
  });

  testWidgets('The classic menu opens quick filters with the keyboard', (tester) async {
    final shell = await open(tester);
    shell.quickSwitch();
    await settle(tester);
    await type(tester, 'Quick filters');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(key('command-preview'), findsOneWidget);
    await type(tester, 'is:unread');
    expect(_palette.rows.single.id, 'msg:c:2:latest');
  });

  testWidgets('From offers a scoped search for an unknown sender and ignores outgoing texts', (tester) async {
    final shell = await open(tester, graphite: true);
    phone.messages[1] = [
      {'id': 8, 'kind': 'sms', 'body': 'Landing at noon', 'outgoing': true,'date':1700000000001},
      {'id': 7, 'kind': 'sms', 'body': 'Will pick you up', 'date':1700000000000},
    ];
    shell.quickSwitch();
    await settle(tester);
    await type(tester, 'from:dad');
    expect(_palette.rows.single.id, 'quick:check:c:1');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(_palette.rows.single.command.label, 'Will pick you up');
  });

  testWidgets('A picker counts the entire matching set and refreshes when a message arrives', (tester) async {
    final chats = List.generate(85, (i) => ListPhone.conversation(i+1, '+155505$i', 'Project update $i', unread: true));
    final shell = await open(tester, graphite: true, conversations: chats);
    shell.quickSwitch();
    await settle(tester);
    await type(tester, 'project is:');
    PaletteRow unread() => _palette.rows.firstWhere((row) => row.command.label == 'Unread');
    expect(unread().command.shortcut, '85');
    chats.first['snippet'] = 'Another topic';
    Sms.instance.changes.add(1);
    await settle(tester);
    await settle(tester);
    expect(unread().command.shortcut, '84');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(_palette.rows, hasLength(CommandPalette.peopleMost));
    expect(find.text('84 results'), findsOneWidget);
  });

  testWidgets('Quick filters show counts before selection, tag a result and restore a saved query', (tester) async {
    final h = await SpaceHarness.load(tester);
    final shell = await open(tester, graphite: true, sheet: h.sheet, size: const Size(1230, 780));
    shell.quickSwitch();
    await settle(tester);
    await type(tester, 'is:');
    expect(_palette.rows.firstWhere((r) => r.command.label == 'Unread').command.shortcut, '1');
    if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('shots/command-palette-counts-dark.png'));
    await type(tester, 'is:unread');
    expect(_palette.rows.single.id, 'msg:c:2:latest');
    await tester.tap(key('command-tags'));
    await settle(tester);
    await type(tester, 'Planning');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    await type(tester, 'tag:pla');
    expect(_palette.rows.single.command.label, 'Planning');
    expect(_palette.rows.single.command.shortcut, '1');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(_palette.rows.single.id, 'msg:c:2:latest');
    if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('shots/command-palette-tags-dark.png'));
    await tester.tap(key('command-save'));
    await settle(tester);
    await type(tester, 'Follow-ups');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(shell.paletteOpen, isFalse);
    shell.quickSwitch();
    await settle(tester);
    await type(tester, '>follow-ups');
    expect(_palette.rows.single.command.label, 'Follow-ups');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(_palette.rows.single.id, 'msg:c:2:latest');
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await settle(tester);
    expect(_palette.rows.single.id, 'msg:c:2:latest');
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await settle(tester);
    expect(_one('c:1'), isNotNull);
    expect(phone.prefs.keys.where((k) => k.startsWith('local_search_v1_')), hasLength(1));
  });

  testWidgets('Saved command previews a rule before applying and undoing it', (tester) async {
    final shell = await open(tester, graphite: true, size: const Size(720, 635));
    shell.quickSwitch();
    await settle(tester);
    Future<void> tap(String id) async {
      final row = key('command-hit-quick:$id');
      await tester.ensureVisible(row);
      await tester.tap(row);
      await settle(tester);
    }
    await type(tester, 'parcel');
    await tester.tap(key('command-save'));
    await settle(tester);
    await type(tester, 'Deliveries');
    await tap('automate');
    await tap('effect');
    await tap('then:review');
    await tap('test');
    expect(_palette.rows.singleWhere((r) => r.id.startsWith('quick:sample:')).command.label, contains('depot'));
    expect(_one('quick:apply')!.command.label, contains('1'));
    await tap('apply');
    expect(_one('quick:undo'), isNotNull);
    await tap('test');
    expect(_one('quick:apply')!.command.disabled, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    await tap('undo');
    await tap('test');
    expect(_one('quick:apply')!.command.disabled, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    await tap('trigger');
    await tap('when:arrival');
    await tap('switch');
    await tap('apply');
    expect(_one('quick:switch')!.command.label, 'Pause automation');
    await tester.sendKeyDownEvent(_primary);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(_primary);
    await settle(tester);
    expect(shell.paletteOpen, isFalse);
    phone.conversations.first
      ..['date'] = DateTime.now().add(const Duration(seconds: 1)).millisecondsSinceEpoch
      ..['snippet'] = 'A parcel has arrived';
    Sms.instance.changes.add(1);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    shell.quickSwitch();
    await settle(tester);
    await type(tester, 'tag:review');
    expect(_palette.rows.single.command.label, 'A parcel has arrived');
    await type(tester, '>deliveries');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    await tap('switch');
    await tap('delete');
    await tap('confirm-delete');
    expect(_one('quick:empty'), isNotNull);
  });

  testWidgets('Reminder and TL;DR commands return to the source without marking it read', (tester) async {
    final shell = await open(tester, graphite: true);
    shell.quickSwitch();
    await settle(tester);
    Future<void> tap(String id) async {
      final button = key('command-$id');
      await tester.ensureVisible(button);
      await tester.tap(button);
      await settle(tester);
    }

    await type(tester, 'is:unread');
    await tap('remind');
    await tap('saved');
    await tap('hit-quick:reminders');
    expect(_palette.rows.single.id, 'msg:c:2:latest');
    await tap('remind');
    expect(_palette.rows, isEmpty);
    await tap('collection');
    await type(tester, 'is:unread');
    await tap('save');
    await type(tester, 'My catch-up');
    await tap('hit-quick:automate');
    await tap('hit-quick:effect');
    await tap('hit-quick:then:digest');
    await tap('hit-quick:test');
    await tap('hit-quick:apply');
    await tap('back');
    await tap('hit-quick:digest');
    expect(_palette.rows.single.id, 'msg:c:2:latest');
    await tap('remove-digest');
    expect(_palette.rows, isEmpty);
    expect(phone.asked, isNot(contains('markRead 2')));
  });

  testWidgets('Members search keeps names and roles in the circle until the scope tag is removed', (tester) async {
    final shell = await open(tester, graphite: true, size: const Size(700, 720));
    Circles.instance.noteSeen(_circle, {'robin': 'Robin Lane', 'sam': 'Sam Park'});
    shell.show(CircleMembersAside(seed: _circle.seed, onClose: () {}, onAddPeople: () {}), showing: 'members');
    await settle(tester);
    await tester.tap(key('members-search'));
    await settle(tester);
    expect(key('command-filter-members'), findsOneWidget);
    expect(find.descendant(of: key('command-scope'), matching: find.text(_circle.name)), findsOneWidget);
    await type(tester, 'offline robin');
    expect(_palette.rows.single.command.label, 'Robin Lane');
    await type(tester, '@maya');
    expect(_palette.rows, isEmpty);
    await type(tester, 'Maya');
    await tester.tap(key('command-scope'));
    await settle(tester);
    expect(key('command-scope'), findsNothing);
    expect(tester.widget<EditableText>(_inPalette(find.byType(EditableText))).controller.text, 'Maya');
    expect(_palette.rows.map((r) => r.command.label), contains('Maya Chen'));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
  });

  testWidgets('Files search opens the palette with just this space and keeps folder navigation', (tester) async {
    final shell = await open(tester, graphite: true);
    final dir = Directory.systemTemp.createTempSync('uplink-search');
    final store = FilesStore.forTest(base: null, signer: KeysSigner(NetKeys.generate()), data: dir);
    addTearDown(() async {
      await store.clear();
      dir.deleteSync(recursive: true);
    });
    final channel = VoiceChannel(seed: '83' * 32, name: 'Design', kind: SpaceKind.files, circle: _circle.seed);
    SpaceFile file(int n, String name, {String? folder}) => SpaceFile(id: '$n' * 32, name: name, size: 100,
        mime: 'image/png', sha: '', key: Uint8List(32), prefix: Uint8List(8), by: 'a', byName: 'Maya', at: n, folder: folder);
    store.put(channel, [file(1, 'Cover.png', folder: 'Drafts'), file(2, 'Photo.png')], folders: {'Drafts'});
    shell.show(FilesSpaceScreen(channel: channel, store: store), showing: 'files:design');
    await settle(tester);
    await tester.tap(key('files-search-open'));
    await settle(tester);
    expect(key('command-filter-files'), findsOneWidget);
    expect(key('command-scope'), findsOneWidget);
    expect(_palette.rows.map((r) => r.command.label), unorderedEquals(['Photo.png', 'Cover.png', 'Drafts']));
    await type(tester, 'drafts');
    await tester.tap(_inPalette(find.text('Drafts', findRichText: true)).first);
    await settle(tester);
    expect(shell.paletteOpen, isFalse);
    await tester.tap(key('files-search-open'));
    await settle(tester);
    expect(_palette.rows.single.command.label, 'Cover.png');
    await tester.tap(key('command-filter-members'));
    await settle(tester);
    expect(_palette.rows.where((r) => r.id.startsWith('file:')), isEmpty);
    await tester.tap(key('command-filter-files'));
    await settle(tester);
    expect(_palette.rows.single.command.label, 'Cover.png', reason: 'switching tags preserves the folder');
    await type(tester, 'photo');
    expect(_palette.rows, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(shell.paletteOpen, isFalse);
  });

  testWidgets('Graphite Preview opens from Find and toggles with the palette shortcut while typing', (tester) async {
    final shell = await open(tester, graphite: true);
    Future<void> shortcut(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(_primary);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(_primary);
      await settle(tester);
    }

    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await settle(tester);
    expect(shell.paletteOpen, isFalse);
    await shortcut(LogicalKeyboardKey.keyF);
    expect(key('command-preview'), findsOneWidget);
    await type(tester, 'Maya');
    await shortcut(LogicalKeyboardKey.keyK);
    expect(shell.paletteOpen, isFalse);
    await shortcut(LogicalKeyboardKey.keyK);
    expect(key('command-preview'), findsOneWidget);
    final field = tester.widget<EditableText>(_inPalette(find.byType(EditableText)));
    expect(field.focusNode.hasFocus, isTrue);
    expect(field.controller.text, isEmpty);
  });

  testWidgets('Graphite Preview scopes a search to one chat, supports quick actions and fits a narrow window', (tester) async {
    final shell = await open(tester, graphite: true, size: const Size(512, 680), direction: TextDirection.rtl);
    final card = FileCard(seed: 'e1' * 32, files: [
      SpaceFile(id: 'ab' * 16, name: 'Launch cover.png', size: 1258291, mime: 'image/png', sha: 'cd' * 32,
          key: Uint8List(32), prefix: Uint8List(8), by: 'me', byName: 'Matt', at: 1795000000000),
    ]);
    phone.messages[3] = [
      {'id': 12, 'kind': 'sms', 'body': 'That earlier project', 'date': 1700000000000},
      {'id': 13, 'kind': 'sms', 'body': card.words, 'date': 1700000000001},
    ];
    shell.quickSwitch();
    await settle(tester);
    await type(tester, '@maya');
    await tester.tap(key('command-related'));
    await settle(tester);
    expect(key('command-scope'), findsOneWidget);
    await tester.tap(key('command-filter-files'));
    await settle(tester);
    expect(_palette.rows.single.command.label, 'Launch cover.png');
    await tester.tap(key('command-filter-messages'));
    await settle(tester);
    await type(tester, 'earlier');
    expect(_palette.rows.single.command.label, 'That earlier project');
    await tester.ensureVisible(key('command-tags'));
    await tester.tap(key('command-tags'));
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    await tester.tap(key('command-scope'));
    await settle(tester);
    expect(key('command-scope'), findsNothing);
    await type(tester, 'tag:review');
    expect(_palette.rows.single.command.label, 'That earlier project');
    await type(tester, '>new message');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(shell.paletteOpen, isFalse);
    expect(find.byType(ComposeScreen), findsOneWidget);
  });

  testWidgets('its keys open it; with nothing typed: the newest conversations, what can be done, then the places', (tester) async {
    final shell = await open(tester);
    expect(shell.paletteOpen, isFalse);
    expect(_palette.rows, isEmpty, reason: 'nothing is listed while it is put away');
    await tester.sendKeyDownEvent(_primary);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(_primary);
    await settle(tester);
    expect(shell.paletteOpen, isTrue);
    // The headings as the kit draws them; the list builds only the rows in its window, so the lower ones are read
    // from the rows.
    expect(_inPalette(find.text('RECENT')), findsOneWidget);

    expect(_labels('Recent'), ['Dad', 'Mina', 'Maya Chen', 'Joanna Reyes', 'Anna Park', 'Sam, Riley', 'Priya Shah'], reason: 'the newest ${CommandPalette.recentMost}');
    expect(_one('c:2')!.command.detail, 'Unread');
    expect(_one('c:1')!.command.detail, isNull);
    expect(_one('c:6')!.icon, Lucide.users, reason: 'a group');

    // What can be done: nothing of a conversation's (none is open), no call's, and only what this device has.
    expect(_labels('Do'), ['New message', 'Mark all read', 'Share feedback', ..._tor]);
    final read = _one('do:mark-read')!.command;
    expect([read.detail, read.shortcut, read.disabled], ['1 unread', Keys.instance.of(KeyCommand.markRead)!.label, false]);

    expect(_labels('Go to'), ['Start something new', 'Messages', 'Contacts', 'Archive', 'Spaces', 'Wallet', 'Settings', 'Plugins', 'Keyboard shortcuts']);
    expect(_one('go:contacts')!.command.shortcut, Keys.instance.of(KeyCommand.contacts)!.label);
    expect(_one('go:wallet')!.command.shortcut, isNull);
    // The groups in that order, each whole.
    final groups = <String?>[];
    for (final m in matchCommands([for (final r in _palette.rows) r.command], '')) {
      if (groups.isEmpty || groups.last != m.item.group) groups.add(m.item.group);
    }
    expect(groups, ['Recent', 'Do', 'Go to']);

    // Escape puts it away, and nothing is listed again.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(shell.paletteOpen, isFalse);
    expect(_palette.rows, isEmpty);
  });

  testWidgets('classic results disappear on native failure and recover on the next edit', (tester) async {
    final shell = await open(tester);
    shell.quickSwitch();
    await settle(tester);
    await type(tester, 'Mina');
    expect(_one('c:2'), isNotNull);
    native.debugRejectPalette = true;
    addTearDown(() => native.debugRejectPalette = false);
    await type(tester, 'Min');
    expect(_palette.rows, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(shell.paletteOpen, isTrue);
    native.debugRejectPalette = false;
    await type(tester, 'Mina');
    expect(_one('c:2'), isNotNull);
  });

  testWidgets('typed: people, circles, spaces, friends and contacts by name, a name that starts with it first; then what answers among the rest', (tester) async {
    final shell = await open(tester);
    shell.quickSwitch();
    await settle(tester);

    // "an": Anna starts with it, Joanna and Danielle hold it; nobody is listed for the heading's own "and".
    await type(tester, 'an');
    final drawn = [for (final m in matchCommands([for (final r in _palette.rows) r.command], 'an')) if (m.item.group == 'People and circles') m.item.label];
    expect(drawn, ['Anna Park', 'Joanna Reyes', 'Plans', 'Danielle Moss']);
    expect(_inPalette(find.text('PEOPLE AND CIRCLES')), findsOneWidget);
    expect(_one('c:1'), isNull, reason: 'Dad has no "an" in him');
    expect(_one('space:${'7b' * 32}')!.command.detail, 'OnlyGhosts', reason: 'a circle\'s space says where it is');
    expect(_one('person:+15550199')!.command.detail, 'Contacts');

    // A circle by its name, and its spaces with it; a friend not yet written to by their name or username.
    await type(tester, 'only');
    expect(_labels('People and circles'), ['OnlyGhosts', 'General', 'Plans']);
    expect(_one('circle:${_circle.seed}')!.command.detail, 'Circle');
    await type(tester, 'kev');
    expect(_labels('People and circles'), ['Kevin Wu']);
    expect(_one('person:@kev')!.command.detail, '@kev');
    // Someone written to already is their conversation, once: not the friend or the contact again.
    await type(tester, 'maya');
    expect([for (final r in _palette.rows) r.id], ['c:3']);
    await type(tester, 'dad');
    expect([for (final r in _palette.rows) if (r.command.group == 'People and circles') r.id], ['c:1']);
    // A group by one of its people; anyone by their number.
    await type(tester, 'riley');
    expect([for (final r in _palette.rows) r.id], ['c:6']);
    await type(tester, '0108');
    expect([for (final r in _palette.rows) r.id], ['c:7']);

    // Settings' pages by name, each under Go to and said to be Settings'; the places keep their own rows.
    await type(tester, 'secur');
    expect(_one('settings:security')!.command.label, 'Privacy & security');
    expect(_one('settings:security')!.command.detail, 'Settings');
    await type(tester, 'shortcuts');
    expect([for (final r in _palette.rows) r.id], ['go:shortcuts'], reason: 'the place, with its keys, not Settings\' page for it again');
    // The commands that are a key's alone, once asked for by name, with the keys each is on.
    await type(tester, 'conversation');
    expect(_labels('Do'), ['Next conversation', 'Previous conversation']);
    expect(_one('key:nextChat')!.command.shortcut, Keys.instance.of(KeyCommand.nextChat)!.label);
    await type(tester, 'zzzz');
    expect(_palette.rows, isEmpty);
    expect(_inPalette(find.text('Nothing found')), findsOneWidget);
  });

  testWidgets('typed: in messages, the conversations whose newest message says it, as the list\'s own search finds them', (tester) async {
    final shell = await open(tester);
    shell.quickSwitch();
    await settle(tester);
    await type(tester, 'eight');
    final hit = _one('m:2')!.command;
    expect([hit.label, hit.detail, hit.group], ['See you at eight', 'Mina', 'In messages']);
    expect(_inPalette(find.text('IN MESSAGES')), findsOneWidget);
    // A straight apostrophe finds a curly one, as the list's search does, and the kit keeps the row.
    await type(tester, "don't");
    expect(_one('m:9')!.command.label, 'Your parcel is at the depot, don’t forget it');
    expect(matchCommands([for (final r in _palette.rows) r.command], "don't").map((m) => m.item.id), ['m:9']);
    // One letter looks through no messages.
    await type(tester, 'o');
    expect(_palette.rows.where((r) => r.id.startsWith('m:')), isEmpty);
    // Chosen, it opens its conversation.
    await type(tester, 'tent');
    await choose(tester, 'm:6');
    expect(shell.thread, 6);
    expect(shell.paletteOpen, isFalse);

    expect(ConversationsScreen.live!.saying('  PARCEL '), hasLength(1));
    expect(ConversationsScreen.live!.saying('priya'), isEmpty, reason: 'a name is not a message');
    // A hit far into a long message is brought into sight.
    const long = 'We landed an hour late and the bags took forever, so we will be at yours closer to nine than eight';
    expect(CommandPaletteState.around(long, 'nine'), '…yours closer to nine than eight');
    expect(CommandPaletteState.around('Short\nand  sweet', 'sweet'), 'Short and sweet');
  });

  testWidgets('Enter runs the row the cursor is on, and a press runs the row pressed', (tester) async {
    final shell = await open(tester);
    shell.quickSwitch();
    await settle(tester);
    await type(tester, 'mina');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(shell.paletteOpen, isFalse);
    expect(shell.thread, 2);
    expect(find.byType(ThreadScreen), findsOneWidget);

    shell.quickSwitch();
    await settle(tester);
    expect(_inPalette(find.byType(EditableText)), findsOneWidget);
    expect(tester.widget<EditableText>(_inPalette(find.byType(EditableText))).controller.text, '', reason: 'opened again, nothing is typed');
    await type(tester, 'contacts');
    await tester.tap(_row('Contacts'));
    await settle(tester);
    expect(shell.paletteOpen, isFalse);
    expect(find.byType(ContactsScreen), findsOneWidget);
  });

  testWidgets('each kind of row does what the app does for it', (tester) async {
    final shell = await open(tester);
    Future<void> up([String? typed]) async {
      shell.quickSwitch();
      await settle(tester);
      if (typed != null) await type(tester, typed);
    }

    // A conversation, a circle, a circle's space.
    await up();
    await choose(tester, 'c:4');
    expect(shell.thread, 4);
    await up('only');
    await choose(tester, 'circle:${_circle.seed}');
    expect(shell.openCircleSeed, _circle.seed);
    await up('plans');
    await choose(tester, 'space:${'7b' * 32}');
    expect(openCircleSpaceSeed.value, '7b' * 32);
    shell.leaveCircle();
    await settle(tester);

    // A friend and a contact with no conversation yet: the conversation with them is asked for and opened.
    await up('kevin');
    await choose(tester, 'person:@kev');
    expect(phone.threads, ['@kev']);
    expect(shell.thread, 901);
    await up('danielle');
    await choose(tester, 'person:+15550199');
    expect(phone.threads, ['@kev', '+15550199']);
    expect(shell.thread, 902);

    // The places, and Settings' pages by the ids `settings` takes.
    await up();
    await choose(tester, 'go:contacts');
    expect(find.byType(ContactsScreen), findsOneWidget);
    await up();
    await choose(tester, 'go:archive');
    expect(find.byWidgetPredicate((w) => w is ConversationsScreen && w.archived), findsOneWidget);
    await up('priv');
    await choose(tester, 'settings:privacy');
    expect(shell.settingsOpen, isTrue);
    expect(shell.settingsSection.value, 'privacy');
    await up();
    await choose(tester, 'go:shortcuts');
    expect(shell.settingsSection.value, 'shortcuts');
    // A command by its row is its keys' command: Close the page closes Settings.
    await up('close');
    await choose(tester, 'key:closePage');
    expect(shell.settingsOpen, isFalse);
    await up();
    await choose(tester, 'go:messages');

    // What can be done.
    await up();
    await choose(tester, 'do:new-message');
    expect(find.byType(ComposeScreen), findsOneWidget);
    await up();
    await choose(tester, 'do:mark-read');
    expect(phone.asked, contains('markRead 2'));
    await up();
    final read = _one('do:mark-read')!.command;
    expect([read.detail, read.disabled], [null, true], reason: 'with nothing unread it is listed, and not run');
    await choose(tester, 'do:feedback');
    expect(find.byType(FeedbackScreen), findsOneWidget);
  });

  testWidgets('the conversation open: its friend rung, and it archived or muted; none of it with nothing open', (tester) async {
    final shell = await open(tester);
    shell.quickSwitch();
    await settle(tester);
    expect(_palette.rows.map((r) => r.id).where((id) => const {'do:call', 'do:video-call', 'do:archive', 'do:mute'}.contains(id)), isEmpty);
    await choose(tester, 'c:3');

    // Maya, a friend by username: a voice and a video call, as her conversation's own buttons ring her.
    shell.quickSwitch();
    await settle(tester);
    expect(_labels('Do'), ['New message', 'Mark all read', 'Share feedback', 'Call Maya Chen', 'Video call Maya Chen', 'Archive Maya Chen', 'Mute Maya Chen', ..._tor]);
    await choose(tester, 'do:call');
    shell.quickSwitch();
    await settle(tester);
    await choose(tester, 'do:video-call');
    expect(calls.rang, ['maya voice', 'maya video']);

    // Muted, then its row says Unmute; archived, it is asked of the phone.
    shell.quickSwitch();
    await settle(tester);
    await choose(tester, 'do:mute');
    expect(phone.asked, contains('muted 3 true'));
    shell.quickSwitch();
    await settle(tester);
    expect(_one('do:mute')!.command.label, 'Unmute Maya Chen');
    await choose(tester, 'do:archive');
    expect(phone.asked, contains('archive 3 true'));

    // A number, on the phone itself: its dialler, and no video call. A group: no call at all.
    shell.openThread(1, const [Person(address: '+15550100', name: 'Dad')]);
    await settle(tester);
    shell.quickSwitch();
    await settle(tester);
    expect([_one('do:call')!.command.label, _one('do:call')!.icon, _one('do:video-call')], ['Call Dad', Lucide.phone, null]);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    shell.openThread(6, const []);
    await settle(tester);
    shell.quickSwitch();
    await settle(tester);
    expect([_one('do:call'), _one('do:video-call')], [null, null]);
    expect(_one('do:archive')!.command.label, 'Archive Sam, Riley');
  });

  testWidgets('Tor and the VPN are listed only where this device has them, each naming what it changes to', (tester) async {
    addTearDown(() async {
      await Tunnel.instance.resetForTest();
      Tunnel.torStarter = null;
      Tunnel.relayHostForTest = null;
    });
    final shell = await open(tester);
    shell.quickSwitch();
    await settle(tester);
    expect(_one('do:vpn'), isNull, reason: 'no VPN on this device');
    // Tor is in the build where the core has it: this machine's test run may have found one that does.
    expect(_one('do:tor') != null, TorChip.offered(), reason: 'Tor only in a build with Tor in it');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);

    // A build with Tor in it, and a device with the VPN.
    final proxy = await tester.runAsync(() => ServerSocket.bind(InternetAddress.loopbackIPv4, 0));
    addTearDown(() => proxy!.close());
    Tunnel.torStarter = () async => (port: proxy!.port, core: null);
    Tunnel.relayHostForTest = () => 'gogho.st';
    final vpn = _Vpn(offered: true);
    Vpn.instance = vpn;
    shell.quickSwitch();
    await settle(tester);
    expect([_one('do:tor')!.command.label, _one('do:vpn')!.command.label], ['Turn Tor on', 'Turn the VPN on']);
    expect(_one('do:tor')!.icon, Lucide.onion);

    await tester.runAsync(() async {
      _palette.choose('do:tor');
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await settle(tester);
    expect(Tunnel.instance.way, TunnelWay.tor);
    shell.quickSwitch();
    await settle(tester);
    expect(_one('do:tor')!.command.label, 'Turn Tor off');
    await choose(tester, 'do:vpn');
    expect(vpn.asked, ['on']);
    shell.quickSwitch();
    await settle(tester);
    expect(_one('do:vpn')!.command.label, 'Turn the VPN off');
    await choose(tester, 'do:vpn');
    expect(vpn.asked, ['on', 'off']);
    shell.quickSwitch();
    await settle(tester);
    await tester.runAsync(() async {
      _palette.choose('do:tor');
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await settle(tester);
    expect(Tunnel.instance.way, TunnelWay.off);
  });

  testWidgets('the App Store build has no Wallet row; a call\'s commands are there only in a call', (tester) async {
    StoreBuild.testAs(true);
    final shell = await open(tester);
    shell.quickSwitch();
    await settle(tester);
    expect(_one('go:wallet'), isNull);
    expect(_one('go:contacts'), isNotNull);
    expect(_palette.rows.where((r) => const {'key:toggleMute', 'key:toggleDeafen', 'key:leaveCall', 'key:miniWindow'}.contains(r.id)), isEmpty, reason: 'not in a call');
  });

  test('a command\'s row is named as Settings › Keyboard shortcuts names it', () {
    for (final c in KeyCommand.values) {
      expect(keyCommandLabel(c), c.label, reason: c.name);
    }
    expect(KeyCommand.quickSwitch.label, 'Command palette');
    expect(KeyCommand.quickSwitch.hint, contains('run a command'));
  });

  for (final direction in TextDirection.values) {
    testWidgets('drawn ${direction.name}: a row\'s icon at the line\'s start, its keys at the line\'s end', (tester) async {
      final shell = await open(tester, direction: direction);
      shell.quickSwitch();
      await settle(tester);
      // Typed, so the row is in the list's window.
      await type(tester, 'mark all');
      final row = _row('Mark all read');
      expect(row, findsOneWidget);
      final icon = tester.getCenter(find.descendant(of: row, matching: find.byType(AppIcon))).dx;
      final words = tester.getCenter(find.descendant(of: row, matching: find.text('Mark all read', findRichText: true))).dx;
      final keys = tester.getCenter(find.descendant(of: row, matching: find.byType(GlacierKbd))).dx;
      final detail = tester.getCenter(find.descendant(of: row, matching: find.text('1 unread'))).dx;
      if (direction == TextDirection.ltr) {
        expect([icon < words, words < detail, detail < keys], [true, true, true], reason: 'icon $icon, words $words, detail $detail, keys $keys');
      } else {
        expect([icon > words, words > detail, detail > keys], [true, true, true], reason: 'icon $icon, words $words, detail $detail, keys $keys');
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('pictures with real fonts: nothing typed, a name typed, dark, and right to left (build/shots/command-palette-*)', (tester) async {
    final h = await SpaceHarness.load(tester);
    Future<void> shot(String name, {String? typed, bool dark = false, TextDirection? direction}) async {
      phone = ListPhone(_phone())..install();
      Circles.instance.join(_circle);
      final app = AppState()..setTheme(dark ? 'dark' : 'light');
      await pumpScreen(tester, h.sheet, KeyedSubtree(key: ValueKey(name), child: const AppShell()), app, size: const Size(1280, 800), platform: 'desktop', direction: direction);
      await settle(tester);
      AppShellState.live!.openThread(3, const [Person(address: '@maya', name: 'Maya Chen')]);
      await settle(tester);
      AppShellState.live!.quickSwitch();
      await settle(tester);
      if (typed != null) await type(tester, typed);
      await tester.pump(const Duration(milliseconds: 500));
      if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('shots/command-palette-$name.png'));
      await Circles.instance.clear();
    }

    final buddies = Buddies(_Kept(const [Buddy(username: 'maya', id: 'a', key: 'k', name: 'Maya Chen'), Buddy(username: 'kev', id: 'b', key: 'k', name: 'Kevin Wu')]));
    await tester.runAsync(buddies.start);
    Buddies.instance = buddies;
    await shot('empty-light');
    await shot('typed-light', typed: 'ma');
    await shot('typed-dark', typed: 'an', dark: true);
    await shot('empty-rtl-light', direction: TextDirection.rtl);
  });
}
