import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/circles/claude.dart';
import 'package:ghost_messaging/circles/claude_fix.dart';
import 'package:ghost_messaging/ui/assistant/claude_ui.dart' show ClaudeFixScreen;
import 'package:ghost_messaging/chat/mentions.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/stores.dart' show MemoryFsStore;
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/ui/circles/circle_settings.dart';
import 'package:ghost_messaging/ui/common/common.dart' show GhostPage;
import 'package:ghost_messaging/ui/calls/hangout_screen.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../support/circle_records.dart';
import '../support/space_call_harness.dart';
import '../support/space_store.dart';

/// Claude in a circle, on the screen (lib/ui/assistant/claude_ui.dart): its answer in a chat, with its face and AI tag, and its
/// section in Circle settings › Plugins. Pictures: build/shots/claude-*.png.

class _Route implements VoiceRoute {
  _Route(this.me);
  @override
  final String me;
  @override
  Future<List<String>> join(String room, String token) async => const [];
  @override
  void leave(String room) {}
  @override
  void send(String room, Uint8List bytes) {}
  @override
  void look(String room, String token) {}
  @override
  void unlook(String room) {}
  @override
  Stream<RoomEvent> get events => const Stream.empty();
  @override
  Stream<({String room, String from, Uint8List bytes})> get packets => const Stream.empty();
  @override
  Stream<({String room, List<String> members})> get looks => const Stream.empty();
}

class _DelayedSettings extends MemoryFsStore {
  final ready = Completer<void>();

  @override
  Future<String?> read(String name) async {
    await ready.future;
    return super.read(name);
  }
}

void main() {
  final general = CircleSpace(seed: 'e1' * 32, name: 'general', kind: SpaceKind.text, section: 'Chat');
  const key = 'sk-ant-api03-abcdefghijklmnopqrstuvwxyz0123';
  final owner = NetKeys.generate(), member = NetKeys.generate();

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null);
  });
  tearDown(() async {
    Circles.instance.signerOverride = null;
    ClaudeHost.instance = ClaudeHost.forTest(secrets: MemoryFsStore(), send: (_, _, _, _) async => (status: 500, body: ''));
    await Circles.instance.clear();
  });

  Future<Circle> join(WidgetTester tester, NetKeys as) async {
    final m = (await tester.runAsync(() async {
      var m = CircleManifest(owner: NetCrypto.hex(owner.public), version: 1, name: 'Night Owls', hue: 'indigo', spaces: [general]);
      m = m.next(extra: m.withPlugin(ClaudeCircle.pluginId, on: true, choices: {'h': owner.id, 'hn': 'Ava\'s Mac', 'm': 'claude-opus-5-5'}));
      return m.signedBy(owner.id, owner.public, (b) async => NetCrypto.sign(owner, b));
    }))!;
    Circles.instance.signerOverride = KeysSigner(as);
    await Circles.instance.join(Circle(seed: 'c8' * 32, owner: m.owner, manifest: m));
    return Circles.instance.bySeed('c8' * 32)!;
  }

  testWidgets('Claude\'s answer in a circle\'s chat: its face and an AI tag, a reply to the question; and @Claude offered to mention', (tester) async {
    final h = await SpaceHarness.load(tester);
    final c = await join(tester, member);
    final channel = c.channelOf(general);
    final at = DateTime(2026, 12, 1, 10).millisecondsSinceEpoch;
    const min = 60000;
    final q = HangoutMessage(id: 'q', from: member.id, name: 'Maya Chen', text: '@Claude what did we decide about the launch?', at: at + 2 * min, mentions: const [Mention(0, 7, ClaudeCircle.pluginId)]);
    final store = MemoryHangoutStore()
      ..keepMessages(channel.chatRoom, [
        HangoutMessage(id: '1', from: 'kevin', name: 'Kevin Moss', text: 'Launch moves to Thursday, the store review is slow.', at: at),
        HangoutMessage(id: '2', from: 'kevin', name: 'Kevin Moss', text: 'Beta testers get it Tuesday.', at: at + min),
        q,
        HangoutMessage(
          id: 'a',
          from: owner.id,
          name: claudeName,
          text: 'Two things were decided:\n- The launch moves to **Thursday**, since the store review is slow.\n- Beta testers get it on **Tuesday**.',
          at: at + 2 * min + 9000,
          note: const PluginChatNote('claude', 'answer', {'q': 'q'}),
          reply: SpaceReply.of(q),
        ),
      ]);
    final room = HangoutRoom(channel: channel, route: _Route(member.id), name: 'Maya Chen', signer: KeysSigner(member), store: store);
    for (final dark in [false, true]) {
      await h.shoot(tester, GhostPage(title: '# general', body: HangoutChat(room: room)), 'claude-chat', dark: dark);
      expect(find.byKey(const ValueKey('claude-face')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('claude-face')), matching: find.byKey(const ValueKey('claude-mark'))), findsOneWidget, reason: 'its own spark, not a sparkle (Matt, 2026-12-01: "make Claude use the right icon")');
      expect(find.byKey(const ValueKey('claude-tag')), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Circle settings › Plugins: Claude answering from this device, its key\'s end, the model and who may ask', (tester) async {
    final h = await SpaceHarness.load(tester);
    ClaudeHost.instance = ClaudeHost.forTest(secrets: MemoryFsStore()..kept['claude_key_${'c8' * 32}'] = key, send: (_, _, _, _) async => (status: 200, body: '{}'));
    final c = await join(tester, owner);
    for (final dark in [false, true]) {
      await h.shoot(tester, CircleSettingsPage(seed: c.seed, section: CircleSettingsSection.plugins), 'claude-settings', size: const Size(1180, 1100), dark: dark);
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.ensureVisible(find.byKey(const ValueKey('circle-claude-key')));
      await tester.pump();
      if (autoUpdateGoldenFiles) await h.again(tester, 'claude-settings', dark: dark);
      expect(find.text('Ends in 0123'), findsOneWidget);
      expect(find.byKey(const ValueKey('circle-claude-everyone')), findsOneWidget);
      expect(find.text('Claude Opus 5.5'), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the fixes form keeps its callout, controls and folder in place while reading', (tester) async {
    final h = await SpaceHarness.load(tester);
    final settings = _DelayedSettings();
    ClaudeHost.instance = ClaudeHost.forTest(secrets: settings, send: (_, _, _, _) async => (status: 200, body: '{}'));
    ClaudeFixer.instance.reset();
    addTearDown(ClaudeFixer.instance.reset);
    final circle = await join(tester, owner);
    await h.shoot(tester, ClaudeFixScreen(seed: circle.seed), 'fixes-bones', dir: '../build/bones');
    expect(find.bySemanticsLabel('Loading settings…'), findsOneWidget);
    Rect control(String key) => tester.getRect(find.byKey(ValueKey('claude-fix-$key')));
    final before = {for (final key in ['on', 'space', 'budget', 'repo', 'repo-save']) key: control(key)};
    settings.ready.complete();
    await h.again(tester, 'fixes-real', dir: '../build/bones');
    expect(find.bySemanticsLabel('Loading settings…'), findsNothing);
    for (final key in before.keys) {
      expect(control(key), rectMoreOrLessEquals(before[key]!, epsilon: .01), reason: key);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Fixes from chat: on, the space asked in, what a fix may spend, and the code\'s folder', (tester) async {
    final h = await SpaceHarness.load(tester);
    ClaudeHost.instance = ClaudeHost.forTest(
      secrets: MemoryFsStore()..kept['claude_fix_${'c8' * 32}'] = jsonEncode(ClaudeFixSetup(on: true, repo: '/Users/ava/Development/Uplink', space: general.seed, budget: 10).toJson()),
      send: (_, _, _, _) async => (status: 200, body: '{}'),
    );
    ClaudeFixer.instance.reset();
    final c = await join(tester, owner);
    for (final dark in [false, true]) {
      await h.shoot(tester, ClaudeFixScreen(seed: c.seed), 'claude-fixes', dark: dark);
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      if (autoUpdateGoldenFiles) await h.again(tester, 'claude-fixes', dark: dark);
      expect(find.text('#general'), findsOneWidget);
      expect(find.text('\$10'), findsOneWidget);
    }
    ClaudeFixer.instance.reset();
    await tester.pumpWidget(const SizedBox());
  });
}
