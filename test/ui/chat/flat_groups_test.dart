import 'dart:io';

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/pixel_emoji.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/kit/settings_css.dart';
import 'package:ghost_messaging/appearance/looks.dart';
import 'package:ghost_messaging/main.dart' show InkOverrides, ghostTypography;
import 'package:ghost_messaging/plugins/embeds.dart' show EmbedCard;
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/plugins/shown_store.dart';
import 'package:ghost_messaging/plugins/translate.dart';
import 'package:ghost_messaging/ui/chat/chat_rail.dart';
import 'package:ghost_messaging/ui/common/common.dart' show Avatar, messageWhen;
import 'package:ghost_messaging/ui/chat/day_chapter.dart' show DayChapter;
import 'package:ghost_messaging/ui/chat/flat_line.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/people/photo_stack.dart';
import 'package:ghost_messaging/ui/chat/reaction_stickers.dart';
import 'package:ghost_messaging/ui/chat/skeleton.dart';
import 'package:ghost_messaging/ui/chat/thread.dart' show LinkedText;
import 'package:ghost_messaging/ui/chat/translated_card.dart';
import 'package:glacier/glacier.dart';

import '../../plugins/translate_test.dart' show FakeHost;
import '../../support/space_call_harness.dart';

/// A group on another network is drawn as a circle's chat is: everyone on the left,
/// yourself too, no bubbles, a run's face, name and time once (lib/ui/chat/flat_line.dart); only phone texts keep bubbles. Pictures: build/flat-groups/*.png (--update-goldens).
class _Net extends InboxNetwork {
  _Net(this.id, this.name, this._chats, this._messages, {this.ready = true});
  @override
  final String id;
  @override
  final String name;
  final List<InboxChat> _chats;
  final Map<String, List<InboxMessage>> _messages;

  /// Whether it has answered for a chat's messages.
  final bool ready;
  final faces = <String, String>{};
  final reacted = <(String, String, bool)>[];
  final replied = <(String, String)>[];
  final deleted = <(String, bool)>[];
  bool profiles = false;

  @override
  InboxState get state => InboxState.ready;
  @override
  String? get error => null;
  @override
  String? get account => '@matt';
  @override
  List<InboxChat> get chats => _chats;
  @override
  List<InboxMessage> messagesOf(String chatId) => _messages[chatId] ?? const [];
  @override
  Future<void> load(String chatId, {bool older = false}) => ready ? Future.value() : Future.delayed(const Duration(days: 1));
  @override
  Future<void> send(String chatId, String text) async {}
  @override
  bool get canSendFiles => true;
  @override
  bool get canReact => true;
  @override
  Future<void> react(String chatId, String messageId, String emoji, {bool remove = false}) async => reacted.add((messageId, emoji, remove));
  @override
  bool get canReply => true;
  @override
  Future<void> reply(String chatId, String messageId, String text) async => replied.add((messageId, text));
  @override
  bool canDeleteForEveryone(String chatId, InboxMessage message) => message.mine;
  @override
  Future<void> deleteMessage(String chatId, String messageId, {bool forEveryone = false}) async => deleted.add((messageId, forEveryone));
  @override
  String? faceOf(String user) => faces[user];
  @override
  bool get hasProfiles => profiles;
  @override
  Future<InboxProfile?> profileOf({String user = '', String username = ''}) async => InboxProfile(network: id, id: user, name: 'Maya Chen', bio: 'Design lead');
  @override
  Future<void> markRead(String chatId) async {}
  @override
  set watching(String? chatId) {}
  @override
  Future<void> start(AppState app) async {}
  @override
  Future<void> signOut() async {}
}

final _day = DateTime(2026, 11, 24, 9);
DateTime _at(int min) => _day.add(Duration(minutes: min));
String get _picture => File('assets/stickers/mischief/14.png').absolute.path;

/// A channel with one of everything in it.
List<InboxMessage> _mixed() => [
      InboxMessage(id: '1', text: 'Morning all! Standup in ten?', date: _at(0), mine: false, sender: 'Maya Chen', senderId: 'U1', reactions: const [InboxReaction(emoji: '👍', count: 2, mine: true), InboxReaction(emoji: '🎉')]),
      InboxMessage(id: '2', text: 'I put the agenda in the channel files.', date: _at(1), mine: false, sender: 'Maya Chen', senderId: 'U1', edited: true, versions: const ['I put the agenda in Files.']),
      InboxMessage(id: '3', text: 'On my way, grabbing coffee first', date: _at(2), mine: false, sender: 'Kevin Moss', senderId: 'U2', replyTo: '1', replySender: 'Maya Chen', replyText: 'Morning all! Standup in ten?'),
      InboxMessage(id: '4', text: 'Same here. Five minutes.', date: _at(3), mine: true, senderId: 'U9'),
      InboxMessage(id: '5', text: 'Can someone share the notes?', date: _at(4), mine: true, senderId: 'U9'),
      InboxMessage(id: '6', text: '@matt they are pinned to the top of this channel, under the second heading from the end', date: _at(5), mine: false, sender: 'Kevin Moss', senderId: 'U2', mentions: const [InboxMention(start: 0, length: 5, user: 'U9')]),
      InboxMessage(id: 'e', text: 'Priya Shah joined #general', date: _at(6), mine: false, event: true),
      InboxMessage(id: '7', text: 'The new artwork', date: _at(60), mine: false, sender: 'Priya Shah', senderId: 'U3', media: [InboxMedia(kind: 'photo', fileId: 1, path: _picture, width: 800, height: 600)]),
      InboxMessage(id: '8', text: '', date: _at(61), mine: false, sender: 'Priya Shah', senderId: 'U3', media: const [InboxMedia(kind: 'file', fileId: 2, name: 'agenda.pdf', size: 245760)]),
      InboxMessage(id: '9', text: '', date: _at(62), mine: false, sender: 'Maya Chen', senderId: 'U1', media: const [InboxMedia(kind: 'audio', fileId: 3, name: 'Voice message', duration: 14)]),
      InboxMessage(id: '10', text: '', date: _at(63), mine: true, senderId: 'U9', media: [InboxMedia(kind: 'sticker', fileId: 4, path: _picture, width: 512, height: 512)]),
      InboxMessage(id: '11', text: 'Nice work everyone.', date: _at(90), mine: false, sender: 'Maya Chen', senderId: 'U1'),
      InboxMessage(id: '12', text: 'Shipping it now', date: _at(91), mine: true, senderId: 'U9', state: 'failed'),
      InboxMessage(id: '13', text: 'Trying that again', date: _at(92), mine: true, state: 'sending'),
    ];

_Net _slack({List<InboxMessage>? said, bool group = true}) => _Net('slack', 'Slack', [
      InboxChat(network: 'slack', id: 'c', title: group ? '#general' : 'Maya Chen', date: _at(92), group: group),
    ], {'c': said ?? _mixed()});

late TokenSheet _sheet;

Future<void> _show(WidgetTester tester, Widget page, {Size size = const Size(412, 900), bool dark = false, Look? look, Map<String, String> prefs = const {}}) async {
  final state = AppState();
  prefs.forEach(state.set);
  if (look != null) state.setLook(look);
  state.setTheme(dark ? 'dark' : 'light');
  tester.view.physicalSize = size * 2;
  tester.view.devicePixelRatio = 2;
  tester.view.padding = const FakeViewPadding(top: 48, bottom: 32);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(AppScope(
    state: state,
    child: WidgetsApp(
      color: const Color(0xFF4F5BD5),
      debugShowCheckedModeBanner: false,
      pageRouteBuilder: <T>(RouteSettings s, WidgetBuilder b) => PageRouteBuilder<T>(settings: s, pageBuilder: (c, _, _) => b(c)),
      builder: (context, child) => GlacierTheme(
        sheet: _sheet,
        attrs: ghostAttrs(state, 'mobile'),
        typography: ghostTypography('noto'),
        child: InkOverrides(child: GlacierToastProvider(child: child!)),
      ),
      home: KeyedSubtree(key: UniqueKey(), child: page),
    ),
  ));
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  // Pictures read and decoded for real, a step of it a turn.
  for (var i = 0; i < (autoUpdateGoldenFiles ? 10 : 3); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _keep(String name) async {
  if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/flat-groups/$name.png'));
}

/// Anything with a ground of its own behind [of], inside the chat's list: a bubble, or a card.
Finder _ground(Finder of) => find.ancestor(of: of, matching: find.byWidgetPredicate((w) => w is Container && w.decoration is BoxDecoration && (w.decoration! as BoxDecoration).color != null));

Rect _rect(Element e) {
  final box = e.renderObject! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

void main() {
  Future<void> load(WidgetTester tester) async {
    await SpaceHarness.load(tester);
    _sheet = (await tester.runAsync(() => loadTokenSheet(more: const ['assets/css/ink.css', 'assets/css/app.css'])))!;
    installSettingsStyles(_sheet);
  }

  testWidgets('a Slack channel draws no bubble: everyone on the left, yourself too, under your own name and face', (tester) async {
    await load(tester);
    await _show(tester, InboxChatScreen(network: _slack(said: _mixed().take(5).toList()), chatId: 'c'));
    expect(find.byType(FlatLine), findsNWidgets(5));
    final theirs = tester.getRect(find.text('On my way, grabbing coffee first'));
    final mine = tester.getRect(find.text('Same here. Five minutes.'));
    expect(mine.left, theirs.left, reason: 'one column, no sides');
    for (final words in ['On my way, grabbing coffee first', 'Same here. Five minutes.', 'Can someone share the notes?']) {
      expect(_ground(find.text(words)), findsNothing, reason: 'no bubble behind "$words"');
    }
    expect(find.text('You'), findsOneWidget);
    expect(find.byType(InboxFace), findsNWidgets(3), reason: 'a face a run, yours among them');
    expect(find.byWidgetPredicate((w) => w is InboxFace && w.mine), findsOneWidget);
    // The name and the time share a line, the time after it.
    expect(tester.getRect(find.text(messageWhen(_at(2)))).left, greaterThan(tester.getRect(find.text('Kevin Moss')).right));
    // Its reactions as pills under the words, not stickers as with one person.
    expect(find.byType(ReactionChips), findsOneWidget);
    expect(find.byType(ReactionStickers), findsNothing);
  });

  for (final id in ['slack', 'discord', 'telegram', 'signal', 'sms']) {
    testWidgets('$id direct messages use the network layout', (tester) async {
      await load(tester);
      final said = [
        InboxMessage(id: '1', text: 'are you coming tonight?', date: _at(0), mine: false, senderId: 'U1', reactions: const [InboxReaction(emoji: '❤️')]),
        InboxMessage(id: '2', text: 'Yes, at eight', date: _at(1), mine: true, senderId: 'U9'),
        InboxMessage(id: '3', text: 'see you there', date: _at(2), mine: false, sender: 'Maya Chen', senderId: 'U1'),
      ];
      for (final dark in [false, true]) {
        for (final size in [const Size(1280, 800), const Size(412, 900)]) {
          final net = _Net(id, id, [InboxChat(network: id, id: 'c', title: 'Maya Chen', date: _at(2))], {'c': said});
          await _show(tester, InboxChatScreen(network: net, chatId: 'c'), size: size, dark: dark);
          final mine = find.text('Yes, at eight');
          final theirs = find.text('are you coming tonight?');
          if (id == 'sms') {
            expect(find.byType(FlatLine), findsNothing);
            expect(find.text('You'), findsNothing);
            expect(tester.getRect(mine).left, greaterThan(tester.getRect(theirs).left + 40));
            expect(_ground(mine), findsWidgets);
            expect(find.byType(ReactionStickers), findsOneWidget);
          } else {
            expect(find.byType(FlatLine), findsNWidgets(3));
            final incoming = find.ancestor(of: theirs, matching: find.byType(FlatLine));
            expect(tester.widget<FlatLine>(incoming).name, 'Maya Chen');
            expect(find.text('You'), findsOneWidget);
            expect(tester.getRect(mine).left, tester.getRect(theirs).left);
            expect(_ground(mine), findsNothing);
            expect(_ground(theirs), findsNothing);
            expect(find.byType(ReactionChips), findsOneWidget);
            expect(find.byKey(const ValueKey('group-members')), findsNothing);
          }
          await _keep('$id-dm-${size.width.toInt()}-${dark ? 'dark' : 'light'}');
        }
      }
    });
  }

  testWidgets('runs: the face, name and time once, until someone else, five minutes, a day, an event or the New messages line', (tester) async {
    await load(tester);
    InboxMessage m(String id, int min, {String by = 'Maya Chen', String who = 'U1', bool event = false}) => InboxMessage(id: id, text: 'words $id', date: _at(min), mine: false, sender: event ? '' : by, senderId: event ? '' : who, event: event);
    final net = _Net('telegram', 'Telegram', [InboxChat(network: 'telegram', id: 'c', title: 'Crew', date: _at(30), group: true, unread: 1)], {
      'c': [
        m('a', -1440), // the day before
        m('b', 0), m('c', 4), // a run: four minutes
        m('d', 10), // six minutes after
        m('e', 11, event: true),
        m('f', 12), // after something that happened
        m('g', 13, who: 'U7'), // another person of the same name
        m('h', 14, who: 'U7'), // the New messages line stands above it
      ],
    });
    await _show(tester, InboxChatScreen(network: net, chatId: 'c'), size: const Size(412, 1400));
    final firsts = {for (final l in tester.widgetList<FlatLine>(find.byType(FlatLine))) if (l.first) l.at};
    expect(firsts, {_at(-1440), _at(0), _at(10), _at(12), _at(13), _at(14)});
    // One said a single thing and has its small line; the other was talked in, and opens as a chapter.
    expect(find.byType(DayTurn), findsOneWidget);
    expect(find.byType(DayChapter), findsOneWidget);
    expect(find.byKey(const ValueKey('new-messages')), findsOneWidget);
    expect(find.byKey(const ValueKey('event-e')), findsOneWidget);
    // A line of something that happened is in the middle, with no name over it.
    expect(find.text('Someone'), findsNothing);
  });

  testWidgets('a quote at the head of a reply, as in a circle', (tester) async {
    await load(tester);
    await _show(tester, InboxChatScreen(network: _slack(said: _mixed().take(5).toList()), chatId: 'c'));
    final quote = find.byKey(const ValueKey('inbox-quote-3'));
    expect(quote, findsOneWidget);
    expect(tester.widget(quote), isA<FlatQuote>());
    expect(find.descendant(of: quote, matching: find.text('Maya Chen')), findsOneWidget);
    expect(find.descendant(of: quote, matching: find.text('Morning all! Standup in ten?')), findsOneWidget);
    expect(tester.getRect(quote).bottom, lessThan(tester.getRect(find.text('On my way, grabbing coffee first')).top));
  });

  // Matt, 2026-12-03: "emoji reactions when not in DMs to be back in pill shape" (stickers for a while, GMFB-91).
  testWidgets('reactions are pills under it: one pressed gives it, the plus opens the menu\'s row', (tester) async {
    await load(tester);
    final net = _slack(said: _mixed().take(5).toList());
    await _show(tester, InboxChatScreen(network: net, chatId: 'c'));
    final pills = find.byKey(const ValueKey('reactions-1'));
    expect(tester.widget(pills), isA<ReactionChips>());
    expect(find.byType(ReactionStickers), findsNothing);
    expect(find.descendant(of: pills, matching: find.text('👍')), findsOneWidget, reason: 'one pill a kind, with its count');
    await tester.tap(find.descendant(of: pills, matching: find.text('🎉')));
    await _settle(tester);
    expect(net.reacted.last.$1, '1');
    expect(net.reacted.last.$2, '🎉');
    await tester.tap(find.descendant(of: pills, matching: find.byKey(const ValueKey('reaction-chip-add'))));
    await _settle(tester);
    expect(find.byType(InboxReactionRow), findsOneWidget);
  });

  testWidgets('the menu, from a long press and from a mouse\'s other button; a reply, what an edit first said, and a delete', (tester) async {
    await load(tester);
    final net = _slack(said: _mixed().take(5).toList());
    await _show(tester, InboxChatScreen(network: net, chatId: 'c'));
    await tester.longPress(find.text('Same here. Five minutes.'));
    await _settle(tester);
    for (final c in ['Reply', 'Copy', 'Delete for everyone', 'Delete for me']) {
      expect(find.text(c), findsOneWidget, reason: c);
    }
    await tester.tap(find.text('Reply'));
    await _settle(tester);
    expect(find.text('Replying to yourself'), findsOneWidget);
    // "(edited)" pressed shows what it first said.
    await tester.tap(find.byKey(const ValueKey('edited-2')));
    await _settle(tester);
    expect(find.text('First sent as:\nI put the agenda in Files.'), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator).first).maybePop();
    await _settle(tester);
    // The other button, off the words: anywhere on the line.
    await tester.tapAt(tester.getRect(find.text('Can someone share the notes?')).centerRight + const Offset(30, 0), buttons: kSecondaryButton);
    await _settle(tester);
    await tester.tap(find.text('Delete for everyone'));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(net.deleted.single, ('5', true));
  });

  testWidgets('media on the page: a picture and a sticker with nothing behind them, a file and a sound on a card', (tester) async {
    await load(tester);
    await _show(tester, InboxChatScreen(network: _slack(said: _mixed().sublist(7, 11)), chatId: 'c'), size: const Size(412, 1200));
    expect(find.byType(InboxMediaView), findsNWidgets(4));
    expect(_ground(find.byType(InboxSticker)), findsNothing);
    expect(_ground(find.text('The new artwork')), findsNothing);
    expect(_ground(find.text('agenda.pdf')), findsWidgets, reason: 'a card, as a circle\'s files have');
    expect(_ground(find.text('Voice message')), findsWidgets);
    final left = tester.getRect(find.text('The new artwork')).left;
    // The photo sits inside PhotoStack's border and padding. Compare the
    // four outer attachment edges, then check the image within its frame.
    final attachments = find.byWidgetPredicate((w) => w is PhotoStack || (w is InboxMediaView && w.media.kind != 'photo'));
    expect(attachments, findsNWidgets(4));
    for (final e in attachments.evaluate()) {
      expect(_rect(e).left, left, reason: 'all in the one column');
    }
    final frame = tester.getRect(find.byType(PhotoStack));
    final image = tester.getRect(find.descendant(of: find.byType(PhotoStack), matching: find.byType(InboxMediaView)));
    expect(image.left, greaterThan(frame.left));
    expect(image.center.dx, closeTo(frame.center.dx, 0.01));
  });

  testWidgets('Large emoji uses one scale across flat, group and bubble chats', (tester) async {
    await load(tester);
    double? single;
    for (final (id, group) in [('slack', false), ('signal', false), ('telegram', true), ('discord', false), ('sms', false)]) {
      final said = [
        InboxMessage(id: 'one', text: '👩🏽‍🚀', date: _at(1), mine: true),
        InboxMessage(id: 'three', text: '👍🏽 🎉 😃', date: _at(2), mine: false),
        InboxMessage(id: 'four', text: '🎉🎉🎉🎉', date: _at(3), mine: false),
        InboxMessage(id: 'mixed', text: 'Go 🎉', date: _at(4), mine: true),
      ];
      final net = _Net(id, id, [InboxChat(network: id, id: 'c', title: 'Maya', date: _at(4), group: group)], {'c': said});
      await _show(tester, InboxChatScreen(network: net, chatId: 'c'));
      double height(String s) => tester.getSize(find.text(s)).height;
      single ??= height('👩🏽‍🚀');
      expect(height('👩🏽‍🚀'), single, reason: id);
      expect(height('👍🏽 🎉 😃'), lessThan(single), reason: id);
      expect(height('👍🏽 🎉 😃'), greaterThan(height('Go 🎉') * 2), reason: id);
      expect(height('🎉🎉🎉🎉'), closeTo(height('Go 🎉'), 1), reason: id);
      expect(_ground(find.text('👩🏽‍🚀')), findsNothing, reason: id);
    }
  });

  for (final transcript in [false, true]) {
    testWidgets('tapping the reaction on a text opens the original message menu (transcript: $transcript)', (tester) async {
      await load(tester);
      if (transcript) {
        final original = _sheet;
        addTearDown(() => _sheet = original);
        _sheet = TokenSheet.kept([...original.rules, ...TokenSheet.parse(':root { --app-chrome-style: bevel; }').rules]);
      }
      final sms = _Net('sms', 'Texts', [InboxChat(network: 'sms', id: 'c', title: 'Maya', date: _at(1))], {
        'c': [
          InboxMessage(id: 'one', text: 'Are we meeting?', date: _at(0), mine: false, reactions: const [InboxReaction(emoji: '😂')]),
          InboxMessage(id: 'two', text: 'Later today', date: _at(1), mine: true),
        ],
      });
      await _show(tester, InboxChatScreen(network: sms, chatId: 'c'));
      await tester.tap(find.text('😂'));
      await _settle(tester);
      await tester.tap(find.text('Reply'));
      await _settle(tester);
      expect(find.text('Are we meeting?'), findsNWidgets(transcript ? 1 : 2));
      expect(find.text('Later today'), findsNWidgets(transcript ? 0 : 1));
    });
  }

  testWidgets('a pixel theme keeps the large emoji treatment in a group chat', (tester) async {
    await load(tester);
    final original = _sheet;
    addTearDown(() {
      _sheet = original;
      PixelEmoji.forget();
    });
    final pixels = TokenSheet.parse(':root { --app-emoji: pixel; }');
    _sheet = TokenSheet.kept([..._sheet.rules, ...pixels.rules]);
    final net = _slack(said: [InboxMessage(id: 'one', text: '🎉', date: _at(1), mine: false, edited: true)]);
    await _show(tester, InboxChatScreen(network: net, chatId: 'c'));
    expect(find.byType(PixelEmoji), findsOneWidget);
    expect(tester.getSize(find.byType(PixelEmoji)).height, greaterThan(40));
    expect(find.byKey(const ValueKey('edited-one')), findsOneWidget);
  });

  testWidgets('Slack DMs follow Large emoji and count composed emoji as one', (tester) async {
    await load(tester);
    for (final enabled in [true, false]) {
      final net = _slack(group: false, said: [
        InboxMessage(id: '1', text: 'Nice 👋🏽', date: _at(1), mine: false),
        InboxMessage(id: '2', text: '👋🏽', date: _at(2), mine: true),
      ]);
      await _show(tester, InboxChatScreen(network: net, chatId: 'c'), prefs: {'big_emoji': enabled ? 'on' : 'off'});
      final normal = tester.getSize(find.text('Nice 👋🏽')).height;
      expect(tester.getSize(find.text('👋🏽')).height, enabled ? greaterThan(normal * 2) : closeTo(normal, 1));
    }
  });

  testWidgets('sending fades the message without moving it or its neighbours in groups and direct chats', (tester) async {
    await load(tester);
    for (final (network, group) in [('slack', true), ('slack', false), ('sms', false)]) {
      final said = _mixed().sublist(11);
      final net = _Net(network, network, [
        InboxChat(network: network, id: 'c', title: group ? '#general' : 'Maya Chen', date: said.last.date, group: group),
      ], {'c': said});
      await _show(tester, InboxChatScreen(network: net, chatId: 'c'));
      final pending = find.text('Trying that again');
      final previous = find.text('Shipping it now');
      final faint = find.ancestor(of: pending, matching: find.byWidgetPredicate((w) => w is Opacity && w.opacity == 0.6));
      final announcement = find.ancestor(of: pending, matching: find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'Sending…'));
      expect(faint, findsOneWidget);
      expect(announcement, findsOneWidget);
      expect(find.text('Sending…'), findsNothing);
      if (network == 'sms') expect(find.text(messageWhen(said.last.date)), findsOneWidget);
      final before = [tester.getRect(previous), tester.getRect(pending)];

      final m = said.last;
      final row = find.ancestor(of: pending, matching: find.byType(InboxLine));
      final beforeRow = network == 'slack' ? tester.element(row) : null;
      said.last = InboxMessage(id: 'confirmed-${m.id}', localId: m.id, text: m.text, date: m.date, mine: true);
      net.notifyChat('c');
      await _settle(tester);
      expect(faint, findsNothing);
      expect(announcement, findsNothing);
      expect([tester.getRect(previous), tester.getRect(pending)], before);
      if (beforeRow != null) expect(tester.element(row), same(beforeRow));
    }
  });

  testWidgets('a message that failed keeps its warning and reactions', (tester) async {
    await load(tester);
    await _show(tester, InboxChatScreen(network: _slack(said: _mixed().sublist(11)), chatId: 'c'));
    expect(find.text('Not sent'), findsOneWidget);
    expect(tester.getRect(find.text('Not sent')).left, tester.getRect(find.text('Shipping it now')).left);
    await _show(tester, InboxChatScreen(network: _slack(said: [InboxMessage(id: 'x', text: 'no', date: _at(0), mine: true, state: 'failed', reactions: const [InboxReaction(emoji: '👍')])]), chatId: 'c'));
    expect(find.byKey(const ValueKey('reactions-x')), findsOneWidget, reason: 'its reactions still drawn');
  });

  testWidgets('a message that mentions you is marked, by your id or your username; another\'s is not', (tester) async {
    await load(tester);
    final said = [
      InboxMessage(id: '1', text: 'mine', date: _at(0), mine: true, senderId: 'U9'),
      InboxMessage(id: '2', text: '@Matthew here', date: _at(1), mine: false, sender: 'Maya', senderId: 'U1', mentions: const [InboxMention(start: 0, length: 8, user: 'U9')]),
      InboxMessage(id: '3', text: 'ask @Matt about it', date: _at(2), mine: false, sender: 'Maya', senderId: 'U1'),
      InboxMessage(id: '4', text: 'ask @matthias about it', date: _at(3), mine: false, sender: 'Maya', senderId: 'U1'),
      InboxMessage(id: '5', text: 'I am @matt', date: _at(4), mine: true, senderId: 'U9'),
    ];
    await _show(tester, InboxChatScreen(network: _slack(said: said), chatId: 'c'));
    expect([for (final l in tester.widgetList<FlatLine>(find.byType(FlatLine))) if (l.mentionsMe) l.at], unorderedEquals([_at(1), _at(2)]));
  });

  testWidgets('a face is the network\'s own picture of them; a name pressed opens their card where the network has one', (tester) async {
    await load(tester);
    final net = _slack(said: _mixed().take(5).toList())
      ..faces['U1'] = _picture
      ..faces['U9'] = _picture
      ..profiles = true;
    await _show(tester, InboxChatScreen(network: net, chatId: 'c'));
    String? photo(String id) => tester.widgetList<Avatar>(find.byType(Avatar)).map((a) => a.people.single).where((p) => p.address == 'slack:$id').firstOrNull?.photo;
    expect(photo('U1'), _picture);
    expect(photo('U9'), _picture, reason: 'your own, as the network has you');
    expect(photo('U2'), isNull);
    final name = find.descendant(of: find.byWidgetPredicate((w) => w is FlatLine && w.at == _at(0)), matching: find.text('Maya Chen'));
    await tester.tap(name);
    await _settle(tester);
    expect(find.text('Design lead'), findsOneWidget);
    expect(find.text('Message on Slack'), findsNWidgets(2), reason: 'the card\'s, and the box\'s hint');
    // The same navigator survives a change of home. Close the card first
    // so the next press reaches the message instead of its modal barrier.
    Navigator.of(tester.element(find.text('Design lead'))).pop();
    await _settle(tester);
    expect(find.text('Design lead'), findsNothing);
    net.profiles = false;
    await _show(tester, InboxChatScreen(network: net, chatId: 'c'));
    expect(name.hitTestable(), findsOneWidget);
    await tester.tap(name);
    await _settle(tester);
    expect(find.text('Design lead'), findsNothing);
    expect(find.text('Message on Slack'), findsOneWidget, reason: 'the box\'s hint alone');
  });

  testWidgets('a translation in place of the words, with an inline toggle; a link\'s card under them', (tester) async {
    await load(tester);
    final host = PluginRegistry.textHost, registry = PluginRegistry.instance;
    addTearDown(() {
      PluginRegistry.textHost = host;
      PluginRegistry.instance = registry;
      ShownStore.instance = ShownStore();
    });
    TranslatePlugin.asked.clear();
    ShownStore.instance = ShownStore();
    await _show(tester, InboxChatScreen(network: _slack(said: [InboxMessage(id: '1', text: 'look at https://example.com/menu tonight', date: _at(0), mine: false, sender: 'Maya', senderId: 'U1')]), chatId: 'c'));
    expect(find.byType(EmbedCard), findsOneWidget, reason: 'Link previews is on as the app ships');
    expect(_rect(find.byType(EmbedCard).evaluate().single).top, greaterThan(_rect(find.byType(LinkedText).evaluate().single).top));

    const hola = 'Hola, ¿cómo estás? ¿Vienes a la fiesta esta noche?', hello = 'Hi, how are you? Are you coming to the party tonight?';
    PluginRegistry.textHost = FakeHost({hola: const DeviceTranslation('done', text: hello, from: 'es')});
    PluginRegistry.instance = PluginRegistry([const TranslatePlugin()]);
    for (final dark in [false, true]) {
      await _show(tester, InboxChatScreen(network: _slack(group: !dark, said: [InboxMessage(id: dark ? '3' : '2', text: hola, date: _at(0), mine: false, sender: 'Maya', senderId: 'U1')]), chatId: 'c'), size: dark ? const Size(1180, 800) : const Size(412, 900), dark: dark, prefs: {'plugin_translate': 'on'});
      expect(find.descendant(of: find.byType(LinkedText), matching: find.byType(TranslationMark)), findsOneWidget);
      expect(find.textContaining(hello), findsOneWidget);
      expect(find.textContaining(hola), findsNothing);
      await _keep(dark ? 'dm-translated-1180-dark' : 'slack-translated-412-light');
      await tester.tap(find.byType(TranslationMark));
      await tester.pumpAndSettle();
      expect(find.textContaining(hola), findsOneWidget);
      expect(find.textContaining(hello), findsNothing);
    }
  });

  testWidgets('loading shapes match the chat layout', (tester) async {
    await load(tester);
    for (final (id, group, flat) in [('slack', true, true), ('slack', false, true), ('discord', false, true), ('telegram', false, true), ('sms', false, false)]) {
      final net = _Net(id, id, [InboxChat(network: id, id: 'c', title: 'x', date: _at(0), group: group)], {}, ready: false);
      await _show(tester, InboxChatScreen(network: net, chatId: 'c'));
      expect(tester.widget<SkeletonChat>(find.byType(SkeletonChat)).group, flat);
      final bones = [for (final e in find.byType(Bone).evaluate()) _rect(e)];
      if (flat) expect(bones.every((r) => r.right < 412 - 8), isTrue);
      await _keep('loading-$id-${group ? 'group' : 'one-to-one'}-412-light');
    }
    await tester.pump(const Duration(days: 2));
  });

  testWidgets('the chat\'s map stands at the right, with everyone\'s faces', (tester) async {
    await load(tester);
    await _show(tester, InboxChatScreen(network: _slack(), chatId: 'c'));
    expect(tester.widget<ChatRail>(find.byType(ChatRail)).face, isNotNull);
    await _show(tester, InboxChatScreen(network: _slack(group: false), chatId: 'c'));
    expect(tester.widget<ChatRail>(find.byType(ChatRail)).face, isNotNull);
  });

  testWidgets('narrow: nothing runs over', (tester) async {
    await load(tester);
    for (final width in [280.0, 320.0, 360.0]) {
      final net = _slack(said: [
        ..._mixed(),
        InboxMessage(id: 'l', text: 'a-very-long-word-that-has-nowhere-to-break-' * 3, date: _at(95), mine: false, sender: 'Someone With A Really Very Long Display Name Indeed', senderId: 'U5', replyTo: '1', replySender: 'Someone Else With A Really Very Long Display Name', replyText: 'x' * 200, reactions: [for (final e in ['❤️', '👍', '👎', '😂', '😮', '😢', '🙏', '🔥', '🎉']) InboxReaction(emoji: e, count: 12)]),
      ]);
      await _show(tester, InboxChatScreen(network: net, chatId: 'c'), size: Size(width, 2400));
      expect(tester.takeException(), isNull);
      for (final e in find.byType(FlatLine).evaluate()) {
        expect(_rect(e).right, lessThanOrEqualTo(width));
      }
      if (width == 320) await _keep('slack-320-light');
    }
  });

  testWidgets('pictures: a Slack channel and a Telegram group, light and dark, on a computer and a phone', (tester) async {
    await load(tester);
    final telegram = _Net('telegram', 'Telegram', [InboxChat(network: 'telegram', id: 'c', title: 'Weekend crew', date: _at(30), group: true, unread: 2)], {
      'c': [
        InboxMessage(id: '1', text: 'who is driving on Saturday?', date: _at(0), mine: false, sender: 'Priya Shah', senderId: '71'),
        InboxMessage(id: '2', text: 'I can. Room for three', date: _at(2), mine: true, senderId: '9', reactions: const [InboxReaction(emoji: '🔥', count: 3), InboxReaction(emoji: '❤️', mine: true)]),
        InboxMessage(id: '3', text: 'Esther joined the group', date: _at(3), mine: false, event: true),
        InboxMessage(id: '4', text: 'tent is packed, and the stove', date: _at(20), mine: false, sender: 'Priya Shah', senderId: '71'),
        InboxMessage(id: '5', text: '', date: _at(21), mine: false, sender: 'Priya Shah', senderId: '71', media: [InboxMedia(kind: 'video', fileId: 8, thumbId: 9, thumbPath: _picture, width: 1280, height: 720, duration: 34)]),
        InboxMessage(id: '6', text: 'leaving at 8 then', date: _at(25), mine: false, sender: 'Dev Rao', senderId: '72', replyTo: '2', replySender: 'You', replyText: 'I can. Room for three'),
        InboxMessage(id: '7', text: 'see https://example.com/trail for the way in', date: _at(26), mine: false, sender: 'Dev Rao', senderId: '72'),
      ],
    });
    for (final dark in [false, true]) {
      for (final (size, label) in [(const Size(1280, 800), '1280'), (const Size(412, 900), '412')]) {
        await _show(tester, InboxChatScreen(network: _slack()..faces['U2'] = _picture, chatId: 'c'), size: size, dark: dark);
        await _keep('slack-$label-${dark ? 'dark' : 'light'}');
        // And its beginning.
        await tester.drag(find.bySubtype<ListView>().first, const Offset(0, 2000));
        await _settle(tester);
        await _keep('slack-$label-top-${dark ? 'dark' : 'light'}');
        await _show(tester, InboxChatScreen(network: telegram, chatId: 'c'), size: size, dark: dark);
        await _keep('telegram-$label-${dark ? 'dark' : 'light'}');
      }
    }
    await _show(tester, InboxChatScreen(network: _slack()..faces['U2'] = _picture, chatId: 'c'), size: const Size(412, 1900));
    await _keep('slack-tall-light');
  });
}
