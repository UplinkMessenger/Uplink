import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show FlutterMemoryAllocations, ObjectCreated, ObjectDisposed, ObjectEvent;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_core/uplink_core.dart' show NewDevices;
import 'package:uplink_crypto/account_crypto.dart' show AccountCrypto;
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/friends/buddies.dart' show Buddy;
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/workspaces.dart' show workspaceChatsCounted;
import 'package:ghost_messaging/me/me.dart' show AppMeStore, Me;
import 'package:uplink_core/uplink_core.dart' show RelayAt;
import 'package:uplink_routes/carrier.dart' show CarrierState;
import 'package:ghost_messaging/net/circle_relay_places.dart';
import 'package:uplink_crypto/crypto.dart' show NetCrypto, NetKeys;
import 'package:ghost_messaging/net/hub_carrier.dart' show HubCarrier, KeysSigner, RoomEvent;
import 'package:ghost_messaging/net/relay_choice.dart' show RelayCheck;
import 'package:ghost_messaging/ui/shell/nav_bar.dart' show NavPill;
import 'package:ghost_messaging/ui/shell/nav_rail.dart' show NavRail;
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/network/relay_pill.dart' show RelayPill;
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/calls/voice_screen.dart' show showPerson;
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:glacier/glacier.dart' show GlacierPressable;

import '../../inbox/inbox_account_helper_test.dart' show FakeHelper;
import '../../inbox/inbox_account_helper_test.dart' as helper show settle;
import '../../support/circle_records.dart';
import '../../support/list_harness.dart';
import '../../support/packets.dart';
import '../../support/relay_net.dart';
import '../../support/space_store.dart';
import '../../support/relay_words.dart';
import '../../support/relays.dart';
import '../../support/vouch_world.dart';
import '../../inbox/map_helper.dart';

/// What the app's frame costs (the sixth performance audit, batch "shell"): the rail and the pill at every word from a
/// linked network, the choices a store keeps for itself, the frame's merged listenables, a page's slide, and a circle's
/// ring counting what is unread. Each number is printed as `PERF|<finding>|<what>|<number>|<unit>`.
void _perf(String finding, String what, num n, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$n|$unit');
}

/// A Discord whose every listener coming and going is counted.
class _Counted extends AccountHelper {
  _Counted(super.service, {super.link, super.folder});
  int adds = 0, removes = 0;

  @override
  void addListener(VoidCallback listener) {
    adds++;
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    removes++;
    super.removeListener(listener);
  }
}

/// A relay of one process: what one says, everyone else in the room hears (as test/voice/perf_rooms_test.dart has it).
class _Hub {
  final Map<String, Map<String, _Route>> rooms = {};
}

class _Route implements VoiceRoute {
  _Route(this.hub, this.me);
  final _Hub hub;
  @override
  final String me;
  final _events = StreamController<RoomEvent>.broadcast(sync: true);
  final _packets = StreamController<({String room, String from, Uint8List bytes})>.broadcast(sync: true);

  @override
  Future<List<String>> join(String room, String token) async {
    final r = hub.rooms[room] ??= {}, others = r.keys.toList();
    r[me] = this;
    for (final o in [...r.values]) {
      if (o != this) scheduleMicrotask(() => o._events.add(RoomEvent(room, came: me)));
    }
    return others;
  }

  @override
  void leave(String room) {
    if (hub.rooms[room]?.remove(me) == null) return;
    for (final o in [...hub.rooms[room]!.values]) {
      scheduleMicrotask(() => o._events.add(RoomEvent(room, went: me)));
    }
  }

  @override
  void send(String room, Uint8List bytes) {
    for (final o in [...?hub.rooms[room]?.values]) {
      if (o != this) scheduleMicrotask(() => o._packets.add((room: room, from: me, bytes: bytes)));
    }
  }

  @override
  void look(String room, String token) {}
  @override
  void unlook(String room) {}
  @override
  Stream<RoomEvent> get events => _events.stream;
  @override
  Stream<({String room, String from, Uint8List bytes})> get packets => _packets.stream;
  @override
  Stream<({String room, List<String> members})> get looks => const Stream.empty();
}

class _NoRoute implements VoiceRoute {
  @override
  String get me => 'me-id';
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

class _NoMedia implements VoiceMedia {
  @override
  final ValueNotifier<Map<String, double>> levels = ValueNotifier(const {});
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
  @override
  set muted(bool on) {}
  @override
  set deafened(bool on) {}
  @override
  Future<void> setVideo(bool on) async {}
  @override
  VoicePeer peer(String id, {required void Function(Map<String, dynamic> candidate) onCandidate}) => throw UnimplementedError();
  @override
  void setPeerVolume(String id, double volume) {}
  @override
  void setPeerMuted(String id, bool muted) {}
}

/// A circle of [spaces] text spaces, its seed made of [digit].
Circle _circle(String digit, String name, int spaces) => Circle(
      seed: digit * 64,
      owner: '',
      manifest: CircleManifest(owner: '', version: 1, name: name, hue: 'indigo', icon: 'sparkles', spaces: [
        for (var i = 0; i < spaces; i++) CircleSpace(seed: '$digit${i.toRadixString(16).padLeft(2, '0')}f' * 16, name: 'Space $i', kind: SpaceKind.text, order: i),
      ]),
    );

/// What was built while [during] ran: how many widgets, and under which part of the window (as
/// test/voice/perf_rooms_test.dart counts them).
Future<Map<String, int>> _built(WidgetTester tester, Future<void> Function() during) async {
  const parts = {'NavRail', 'NavPill', 'ConversationsScreen', 'ProfilePanel', 'TldrDashboard', 'AppShell'};
  final out = <String, int>{};
  debugOnRebuildDirtyWidget = (e, once) {
    var part = parts.contains('${e.widget.runtimeType}') ? '${e.widget.runtimeType}' : '';
    if (part.isEmpty) {
      e.visitAncestorElements((a) {
        final n = '${a.widget.runtimeType}';
        if (!parts.contains(n)) return true;
        part = n;
        return false;
      });
    }
    out[part] = (out[part] ?? 0) + 1;
  };
  try {
    await during();
  } finally {
    debugOnRebuildDirtyWidget = null;
  }
  return out;
}

/// One whose friends are kept with the app's choices.
class _KeepsInApp extends VouchPort {
  _KeepsInApp(super.world, super.name, this.app);
  final AppState app;
  @override
  String recall(String key) => app.choice(key, '');
  @override
  void remember(String key, String value) => app.keep(key, value);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final loader = FontLoader('Inter Variable')..addFont(File('assets/fonts/InterVariable-latin.ttf').readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)));
    await loader.load();
  });

  late Directory dir;
  late AppState state;
  late ListPhone phone;
  setUp(() {
    phone = ListPhone([for (var i = 1; i < 9; i++) ListPhone.conversation(i, '+1555123000$i', 'See you at $i', name: 'Friend $i')])..install();
    dir = Directory.systemTemp.createTempSync('ghost-perf-shell');
    state = AppState();
  });
  tearDown(() async {
    Inbox.instance = null;
    Voice.instance.session = null;
    Voice.instance.testApp = null;
    Voice.instance.clearHangouts();
    Voice.instance.clearRead();
    await Circles.instance.clear();
    dir.deleteSync(recursive: true);
  });

  const servers = ['100', '200'];
  const channels = 100;
  Finder face(String server) => find.byKey(ValueKey('rail-workspace-discord:$server'));
  Finder unread(String server) => find.byKey(ValueKey('rail-workspace-unread-discord:$server'));
  Finder countOn(String server, String n) => find.descendant(of: unread(server), matching: find.text(n));

  /// What Discord's helper says its servers are: said again by the test after it changes [names], or a server's
  /// [mutes].
  final names = <String, String>{}, mutes = <String, Map<String, Object?>>{};

  /// The app's frame with three circles and a Discord of two servers, a hundred channels each, the first three of each
  /// unread: 200 chats, as someone in two busy servers has.
  Future<(_Counted, FakeHelper)> shell(WidgetTester tester, {Size size = const Size(1400, 900), String platform = 'desktop', NavStyle? style}) async {
    names
      ..clear()
      ..addAll({'100': 'Book Club', '200': 'Chess'});
    mutes.clear();
    final link = FakeHelper()..linked = true;
    link.answer = (r) => switch (r['op']) {
          'workspaces' => [
              for (final id in servers) {'id': id, 'name': names[id], 'domain': '', 'url': 'https://discord.com/channels/$id', 'me': '9', 'connected': true, ...?mutes[id]},
            ],
          'chats' => [
              for (final id in servers)
                for (var i = 0; i < channels; i++)
                  {'id': 'guild:$id:$i', 'title': '${names[id]} › #room-$i', 'group': true, 'team': id, 'kind': 'channel', 'name': 'room-$i', 'unread': i < 3 ? 1 : 0},
            ],
          _ => const [],
        };
    final n = _Counted(discordService, link: () async => link.lines, folder: dir.path)..listStore = state;
    Inbox.instance = Inbox.of([n]);
    await tester.runAsync(() async {
      await n.start(state);
      await helper.settle();
    });
    for (final (digit, name) in const [('7', 'Night Owls'), ('8', 'Book Circle'), ('9', 'Runners')]) {
      await Circles.instance.join(_circle(digit, name, 3));
    }
    if (style != null) state.set(NavStyle.pref, style.name);
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const AppShell(), state, size: size, platform: platform);
    await settle(tester);
    expect(n.shownChats, hasLength(servers.length * channels));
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

  /// The frame taken down and the network closed, its writes done.
  Future<void> down(WidgetTester tester, AccountHelper n) async {
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      n.dispose();
      await helper.settle();
    });
  }

  /// What the networks tell of while [during] runs, by how often: news that is told to nobody (who is online is told
  /// apart, to whoever draws it) proves nothing of who leaves it alone.
  Future<int> toldIn(Future<void> Function() during) async {
    var told = 0;
    void hear() => told++;
    Inbox.instance.changes.addListener(hear);
    await during();
    Inbox.instance.changes.removeListener(hear);
    return told;
  }

  Map<String, Object?> message(String chat, int i) =>
      {'ev': 'message', 'chat': chat, 'group': true, 'id': 'm-$chat-$i', 'from': 'jo-1', 'name': 'Jo', 'mine': false, 'ts': DateTime.now().millisecondsSinceEpoch + i, 'text': 'Word $i', 'media': const []};

  group('shell1: a linked network\'s news and the rail', () {
    testWidgets('news that changes nothing the rail draws builds none of it, on a computer', (tester) async {
      final (n, link) = await shell(tester);
      expect(countOn('100', '3'), findsOneWidget);
      expect(countOn('200', '3'), findsOneWidget);
      const events = 10;
      final counted = workspaceChatsCounted;
      // A busy channel that is unread already: one more word in it changes no count on the rail.
      late final int told;
      final words = await _built(tester, () async {
        told = await toldIn(() async {
          for (var i = 0; i < events; i++) {
            await says(tester, link, message('guild:100:0', i));
          }
        });
      });
      final gone = workspaceChatsCounted - counted;
      expect(told, greaterThanOrEqualTo(events));
      expect(n.chatById('guild:100:0')!.unread, 1 + events);
      expect(countOn('100', '3'), findsOneWidget);
      _perf('shell1', 'rail widgets built for $events messages in an already unread channel, desktop', words['NavRail'] ?? 0, 'widget builds');
      _perf('shell1', 'chats gone through to count what waits in the 2 servers for those $events messages, desktop', gone, 'chats');
      expect(gone, lessThanOrEqualTo(events * servers.length * channels));
      expect(words['NavRail'] ?? 0, 0, reason: '$words');
      await down(tester, n);
    });

    testWidgets('and under a page that covers it on a phone', (tester) async {
      final (n, link) = await shell(tester, size: const Size(412, 892), platform: 'mobile');
      AppShellState.live!.show(const SizedBox.expand(key: ValueKey('probe-page')), showing: 'probe');
      await settle(tester);
      expect(find.byKey(const ValueKey('probe-page')), findsOneWidget);
      expect(find.byType(NavRail), findsNothing, reason: 'off the stage under the page');
      expect(find.byType(NavRail, skipOffstage: false), findsOneWidget);
      const events = 10;
      late final int told;
      final built = await _built(tester, () async {
        told = await toldIn(() async {
          for (var i = 0; i < events; i++) {
            await says(tester, link, message('guild:100:0', i));
          }
        });
      });
      expect(told, greaterThanOrEqualTo(events));
      _perf('shell1', 'rail widgets built for $events messages in an already unread channel while a page covers the rail, phone', built['NavRail'] ?? 0, 'widget builds');
      expect(built['NavRail'] ?? 0, 0, reason: '$built');
      // What came meanwhile is there when the page is left.
      await says(tester, link, message('guild:200:50', 0));
      AppShellState.live!.close();
      await settle(tester);
      expect(countOn('200', '4'), findsOneWidget);
      await down(tester, n);
    });

    testWidgets('what the rail does draw is still drawn: a count, a name, a server hidden, a mute, a sign-out', (tester) async {
      final (n, link) = await shell(tester);
      String label(String server) => tester.widget<GlacierPressable>(find.descendant(of: face(server), matching: find.byType(GlacierPressable))).semanticLabel!;
      // A read channel has something new: one more chat unread on its server's ring, in the same frame.
      final built = await _built(tester, () => says(tester, link, message('guild:100:50', 0)));
      expect(countOn('100', '4'), findsOneWidget);
      expect(countOn('200', '3'), findsOneWidget);
      expect(built['NavRail'] ?? 0, greaterThan(0));
      // Read there: the count goes back.
      await tester.runAsync(() async {
        await n.markRead('guild:100:50');
        await helper.settle();
      });
      await tester.pump();
      expect(countOn('100', '3'), findsOneWidget);
      // The server renamed in Discord.
      expect(label('200'), startsWith('Chess, Discord'));
      names['200'] = 'Chess Club';
      await says(tester, link, {'ev': 'workspaces'});
      expect(label('200'), startsWith('Chess Club, Discord'));
      // Muted there: it says so and counts nothing. Unmuted, it counts again.
      expect(label('100'), isNot(contains(', muted')));
      mutes['100'] = {'muted': true};
      await says(tester, link, {'ev': 'muted', 'team': '100'});
      expect(label('100'), contains(', muted'));
      // The mark shrinks away.
      await tester.pump(const Duration(milliseconds: 400));
      expect(unread('100'), findsNothing);
      mutes.clear();
      await says(tester, link, {'ev': 'muted', 'team': '100'});
      expect(label('100'), isNot(contains(', muted')));
      expect(countOn('100', '3'), findsOneWidget);
      // Hidden from the rail, and shown again.
      n.setHidden('200', true);
      await tester.pump();
      await tester.pump();
      expect(face('200'), findsNothing);
      expect(face('100'), findsOneWidget);
      n.setHidden('200', false);
      await tester.pump();
      await tester.pump();
      expect(face('200'), findsOneWidget);
      // Signed out by the service: its servers leave the rail.
      await says(tester, link, {'ev': 'unlinked', 'error': 'Signed out'});
      await tester.pump();
      expect(face('100'), findsNothing);
      expect(face('200'), findsNothing);
      await down(tester, n);
    });

    testWidgets('a server\'s mute that has run out counts again at the network\'s next word, whatever that is', (tester) async {
      final (n, link) = await shell(tester);
      final until = DateTime.now().add(const Duration(seconds: 3));
      mutes['100'] = {'muted': true, 'muted_until': until.millisecondsSinceEpoch};
      await says(tester, link, {'ev': 'muted', 'team': '100'});
      expect(DateTime.now().isBefore(until), isTrue, reason: 'too slow a machine for this one');
      // The mark shrinks away.
      await tester.pump(const Duration(milliseconds: 400));
      expect(unread('100'), findsNothing);
      await tester.runAsync(() => Future<void>.delayed(until.difference(DateTime.now()) + const Duration(milliseconds: 50)));
      // A word of the other server's. (Who is online is none any more: it is told apart, to whoever draws it, and the
      // helper says itself when a timed mute ends: native/bridges/discord/PROTOCOL.md, `muted`.)
      await says(tester, link, message('guild:200:50', 0));
      expect(countOn('100', '3'), findsOneWidget);
      await down(tester, n);
    });

    testWidgets('the pill\'s Archive ring still counts a network\'s archived chat that is unread', (tester) async {
      final (n, link) = await shell(tester, size: const Size(412, 892), platform: 'mobile', style: NavStyle.dock);
      expect(find.byType(NavPill), findsOneWidget);
      Finder onPill(String words) => find.descendant(of: find.byType(NavPill), matching: find.text(words));
      const events = 10;
      final counted = workspaceChatsCounted;
      late final int told;
      final built = await _built(tester, () async {
        told = await toldIn(() async {
          for (var i = 0; i < events; i++) {
            await says(tester, link, message('guild:100:0', i));
          }
        });
      });
      expect(told, greaterThanOrEqualTo(events));
      _perf('shell1', 'pill widgets built for $events messages in an already unread channel of a linked Discord, phone with the dock', built['NavPill'] ?? 0, 'widget builds');
      expect(built['NavPill'] ?? 0, 0, reason: '$built');
      expect(workspaceChatsCounted, counted, reason: 'the dock has no servers on it, so nothing is counted for them');
      // An unread channel archived here: the Archive ring counts it, and no longer once it is read.
      expect(onPill('1'), findsNothing);
      await tester.runAsync(() async {
        await n.archive('guild:100:0', true);
        await n.flush();
        await helper.settle();
      });
      await tester.pump();
      expect(onPill('1'), findsOneWidget);
      await tester.runAsync(() async {
        await n.markRead('guild:100:0');
        await helper.settle();
      });
      await tester.pump();
      expect(onPill('1'), findsNothing);
      await down(tester, n);
    });

    testWidgets('the chats of a muted server are not gone through for its numbers, which are none', (tester) async {
      final (n, link) = await shell(tester);
      for (final id in servers) {
        mutes[id] = {'muted': true};
        await says(tester, link, {'ev': 'muted', 'team': id});
      }
      // The mark shrinks away.
      await tester.pump(const Duration(milliseconds: 400));
      expect(unread('100'), findsNothing);
      expect(unread('200'), findsNothing);
      final counted = workspaceChatsCounted;
      // In a channel of theirs that was unread before.
      expect(await toldIn(() => says(tester, link, message('guild:100:0', 0))), greaterThanOrEqualTo(1));
      expect(workspaceChatsCounted, counted);
      mutes.clear();
      for (final id in servers) {
        await says(tester, link, {'ev': 'muted', 'team': id});
      }
      expect(countOn('100', '3'), findsOneWidget);
      expect(countOn('200', '3'), findsOneWidget);
      await down(tester, n);
    });

    testWidgets('the rail taken up again after the dock has what came meanwhile, and follows on', (tester) async {
      final (n, link) = await shell(tester);
      expect(countOn('200', '3'), findsOneWidget);
      state.set(NavStyle.pref, NavStyle.dock.name);
      await settle(tester);
      expect(find.byType(NavRail, skipOffstage: false), findsNothing);
      expect(find.byType(NavPill), findsOneWidget);
      await says(tester, link, message('guild:200:50', 0));
      state.set(NavStyle.pref, NavStyle.rail.name);
      await settle(tester);
      expect(countOn('200', '4'), findsOneWidget);
      await says(tester, link, message('guild:200:51', 0));
      expect(countOn('200', '5'), findsOneWidget);
      await down(tester, n);
    });

    testWidgets('another set of networks put in the app\'s place is followed from the frame\'s next build', (tester) async {
      final (n, _) = await shell(tester);
      final link = FakeHelper()..linked = true;
      link.answer = (r) => switch (r['op']) {
            'workspaces' => [
                {'id': '300', 'name': 'Gardening', 'domain': '', 'url': 'https://discord.com/channels/300', 'me': '9', 'connected': true},
              ],
            'chats' => [
                {'id': 'guild:300:1', 'title': 'Gardening › #general', 'group': true, 'team': '300', 'kind': 'channel', 'name': 'general', 'unread': 0},
              ],
            _ => const [],
          };
      final other = _Counted(discordService, link: () async => link.lines, folder: '${dir.path}/other');
      await tester.runAsync(() async {
        await other.start(state);
        await helper.settle();
      });
      Inbox.instance = Inbox.of([other]);
      // The frame built again (the window a little wider): the rail is the new networks'.
      tester.view.physicalSize = const Size(1410, 900) * 2.0;
      await tester.pump();
      await tester.pump();
      expect(face('300'), findsOneWidget);
      expect(face('100'), findsNothing);
      expect(unread('300'), findsNothing);
      await says(tester, link, message('guild:300:1', 0));
      expect(countOn('300', '1'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async {
        n.dispose();
        other.dispose();
        await helper.settle();
      });
    });
  });

  group('shell2: a person\'s loudness in a call, kept', () {
    Future<AppCore> keepVolumes() async {
      final core = AppCore.of(state);
      addTearDown(() async {
        await Voice.instance.testPersonalSpaces(null);
        await core.end();
      });
      await Voice.instance.testPersonalSpaces(state);
      return core;
    }

    test('tells Voice\'s own listeners and not the whole app', () async {
      final core = await keepVolumes();
      var app = 0, voice = 0, shape = 0;
      void heard() => voice++;
      void shaped() => shape++;
      state.addListener(() => app++);
      Voice.instance.addListener(heard);
      Voice.instance.shape.addListener(shaped);
      addTearDown(() {
        Voice.instance.removeListener(heard);
        Voice.instance.shape.removeListener(shaped);
      });
      const ticks = 20;
      for (var i = 1; i <= ticks; i++) {
        Voice.instance.setVolume('perf-person', 0.05 * i);
      }
      await core.running.settled;
      _perf('shell2', 'times the whole app was told for $ticks ticks of one person\'s volume slider', app, 'AppState notifications');
      _perf('shell2', 'times what follows a call\'s shape (the frame, its rail, the conversations, a call\'s cards) was told for those $ticks ticks', shape, 'Voice.shape notifications');
      expect(voice, ticks, reason: 'the person\'s own sheet, the one place that draws a loudness, is told each time');
      final kept = jsonDecode(state.choice('voice_people', '{}')) as Map;
      expect(((kept['v'] as Map)['perf-person'] as num).toDouble(), closeTo(1.0, 1e-9));
      expect(phone.prefs['voice_people'], state.choice('voice_people', ''), reason: 'written through as before');
      expect(app, 0);
      expect(shape, 0);
      // Someone muted for me is drawn on their picture and in a call's cards, which follow its shape: they are told.
      shape = 0;
      Voice.instance.setSilenced('perf-person', true);
      expect(shape, greaterThan(0));
      expect(voice, greaterThan(ticks));
      await core.running.settled;
      expect((jsonDecode(state.choice('voice_people', '{}')) as Map)['m'], ['perf-person']);
      Voice.instance.setSilenced('perf-person', false);
      Voice.instance.setVolume('perf-person', 1.0);
    });

    testWidgets('builds none of the frame for it', (tester) async {
      Inbox.instance = Inbox.of(const []);
      for (final (digit, name) in const [('7', 'Night Owls'), ('8', 'Book Circle'), ('9', 'Runners')]) {
        await Circles.instance.join(_circle(digit, name, 3));
      }
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, const AppShell(), state, size: const Size(1400, 900), platform: 'desktop');
      await settle(tester);
      Voice.instance.testApp = state;
      const ticks = 20;
      final built = await _built(tester, () async {
        for (var i = 1; i <= ticks; i++) {
          Voice.instance.setVolume('perf-person', 0.05 * i);
          await tester.pump();
        }
      });
      // The frame's own widgets (its stack, the list's and the pane's places), then all of the window's.
      _perf('shell2', 'widgets of the frame itself built for $ticks ticks of one person\'s volume slider, desktop', built['AppShell'] ?? 0, 'widget builds');
      _perf('shell2', 'widgets built in all for those $ticks ticks (frame, rail, conversations, profile panel)', built.values.fold<int>(0, (a, b) => a + b), 'widget builds');
      // What is left is one small widget a tick over the list, which hears Voice itself and builds nothing under it
      // (LiveChats, lib/ui/circles/live_chat_card.dart).
      expect({...built}..remove('ConversationsScreen'), isEmpty);
      expect(built['ConversationsScreen'] ?? 0, lessThanOrEqualTo(ticks));
      Voice.instance.setVolume('perf-person', 1.0);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('and the slider\'s own sheet still shows the loudness set, and who is muted for me', (tester) async {
      final sheet = await loadSheet(tester);
      final s = VoiceSession(channel: VoiceChannel.make('Friday hang'), route: _NoRoute(), media: _NoMedia(), name: 'Me')..members['c'] = const VoiceMember('c', name: 'Riley');
      final core = await keepVolumes();
      Voice.instance.session = s;
      late BuildContext page;
      await pumpScreen(tester, sheet, Builder(builder: (context) {
        page = context;
        return const SizedBox.expand();
      }), state);
      showPerson(page, s, 'c', 'Riley');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('100%'), findsOneWidget);
      Voice.instance.setVolume('c', 0.5);
      await tester.pump();
      expect(find.text('50%'), findsOneWidget);
      expect(find.text('100%'), findsNothing);
      expect(find.bySemanticsLabel('Mute Riley for me'), findsOneWidget);
      Voice.instance.setSilenced('c', true);
      await core.running.settled;
      await tester.pump();
      expect(Voice.instance.silenced('c'), isTrue);
      expect((jsonDecode(state.choice('voice_people', '{}')) as Map)['m'], ['c']);
      Voice.instance.setSilenced('c', false);
      Voice.instance.setVolume('c', 1.0);
      Navigator.of(page, rootNavigator: true).pop();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('shell3: a choice written that the frame does not draw from', () {
    // Measured and left as it is (see the batch's notes): the number that stays.
    testWidgets('builds the frame and its rail again', (tester) async {
      Inbox.instance = Inbox.of(const []);
      for (final (digit, name) in const [('7', 'Night Owls'), ('8', 'Book Circle'), ('9', 'Runners')]) {
        await Circles.instance.join(_circle(digit, name, 3));
      }
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, const AppShell(), state, size: const Size(1400, 900), platform: 'desktop');
      await settle(tester);
      const writes = 10;
      final built = await _built(tester, () async {
        for (var i = 0; i < writes; i++) {
          state.set('perf_probe', '$i');
          await tester.pump();
        }
      });
      _perf('shell3', 'widgets of the frame itself built for $writes writes of an unrelated choice, desktop', built['AppShell'] ?? 0, 'widget builds');
      _perf('shell3', 'rail widgets built for those $writes writes', built['NavRail'] ?? 0, 'widget builds');
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('shell4: the frame\'s merged listenables', () {
    testWidgets('are made once, not at every build of the frame', (tester) async {
      final (n, _) = await shell(tester);
      const passes = 20;
      final merges = AppShellState.navMerges, adds = n.adds, removes = n.removes;
      for (var i = 1; i <= passes; i++) {
        tester.view.physicalSize = Size(1400.0 + i, 900) * 2.0;
        await tester.pump();
      }
      _perf('shell4', 'merged listenables made for the navigation in $passes builds of the frame (window dragged wider)', AppShellState.navMerges - merges, 'objects');
      _perf('shell4', 'times a linked network was listened to again in those $passes builds', n.adds - adds, 'addListener calls');
      _perf('shell4', 'times a linked network was left in those $passes builds', n.removes - removes, 'removeListener calls');
      expect(AppShellState.navMerges - merges, 0);
      expect(n.adds - adds, 0);
      expect(n.removes - removes, 0);
      await down(tester, n);
    });

    test('the networks\' own merged listenable is one object until the networks or the helper store change', () {
      final inbox = Inbox.of(const []);
      _perf('shell4', 'Inbox.changes asked for twice gives the same object (1 yes, 0 no)', identical(inbox.changes, inbox.changes) ? 1 : 0, 'bool');
      expect(identical(inbox.changes, inbox.changes), isTrue);
      expect(identical(inbox.changes, Inbox.of(const []).changes), isFalse);
    });
  });

  group('shell5: a page slid over the list', () {
    testWidgets('makes no curved animation at each frame of its slide', (tester) async {
      Inbox.instance = Inbox.of(const []);
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, const AppShell(), state, size: const Size(412, 892), platform: 'mobile');
      await settle(tester);
      final made = <CurvedAnimation>[], disposed = <Object>{};
      void heard(ObjectEvent e) {
        if (e is ObjectCreated && e.object is CurvedAnimation) made.add(e.object as CurvedAnimation);
        if (e is ObjectDisposed) disposed.add(e.object);
      }

      FlutterMemoryAllocations.instance.addListener(heard);
      addTearDown(() => FlutterMemoryAllocations.instance.removeListener(heard));
      const times = 10, frames = 16;
      var mine = 0, left = 0, positions = 0, slidFrames = 0;
      for (var i = 0; i < times; i++) {
        AppShellState.live!.show(SizedBox.expand(key: ValueKey('probe-page-$i')), showing: 'probe');
        await tester.pump();
        final route = ModalRoute.of(tester.element(find.byKey(ValueKey('probe-page-$i'))))!;
        final seen = <Animation<Offset>>{};
        void look() {
          final slide = find.ancestor(of: find.byKey(ValueKey('probe-page-$i')), matching: find.byType(SlideTransition));
          if (slide.evaluate().isEmpty) return;
          seen.add(tester.widget<SlideTransition>(slide.first).position);
          slidFrames++;
        }

        look();
        for (var f = 0; f < frames; f++) {
          await tester.pump(const Duration(milliseconds: 20));
          look();
        }
        AppShellState.live!.close();
        for (var f = 0; f < frames; f++) {
          await tester.pump(const Duration(milliseconds: 20));
          look();
        }
        final here = made.where((c) => identical(c.parent, route.animation)).toList();
        mine += here.length;
        left += here.where((c) => !disposed.contains(c)).length;
        positions += seen.length;
        made.clear();
      }
      _perf('shell5', 'curved animations made on a page\'s own animation, $times pages opened and closed ($frames frames each way)', mine, 'objects');
      _perf('shell5', 'of those, never disposed', left, 'objects');
      _perf('shell5', 'different position animations handed to the page\'s slide over $slidFrames frames', positions, 'objects');
      expect(mine, 0);
      expect(left, 0);
      expect(positions, lessThanOrEqualTo(times));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('and the page is where it was at every frame, coming, going, and turned back half way', (tester) async {
      Inbox.instance = Inbox.of(const []);
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, const AppShell(), state, size: const Size(412, 892), platform: 'mobile');
      await settle(tester);
      const key = ValueKey('probe-page');
      AppShellState.live!.show(const SizedBox.expand(key: key), showing: 'probe');
      await tester.pump();
      final route = ModalRoute.of(tester.element(find.byKey(key)))!;
      final a = route.animation!;
      // Where the page stands, as a share of the window's width, against the curve its animation is on now.
      void check(String when) {
        final t = a.value;
        final want = t == 0.0 || t == 1.0 ? t : (a.status == AnimationStatus.reverse ? Curves.easeInCubic : Curves.easeOutCubic).transform(t);
        final left = tester.getTopLeft(find.byKey(key, skipOffstage: false)).dx;
        expect(left / 412, closeTo(1 - want, 1e-6), reason: '$when: t=$t ${a.status}');
      }

      var checked = 0;
      for (var f = 0; f < 6; f++) {
        await tester.pump(const Duration(milliseconds: 20));
        check('coming');
        checked++;
      }
      expect(a.status, AnimationStatus.forward);
      // Turned back while it is still coming.
      AppShellState.live!.close();
      for (var f = 0; f < 30 && find.byKey(key, skipOffstage: false).evaluate().isNotEmpty; f++) {
        await tester.pump(const Duration(milliseconds: 20));
        if (find.byKey(key, skipOffstage: false).evaluate().isEmpty) break;
        check('going');
        checked++;
      }
      expect(checked, greaterThan(10));
      await settle(tester);
      expect(find.byKey(key), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('lens-state6: a circle\'s ring counting what is unread', () {
    const circles = 10, spaces = 20, said = 20;

    testWidgets('makes a circle\'s channels once, not at every message', (tester) async {
      Inbox.instance = Inbox.of(const []);
      final all = [for (var d = 0; d < circles; d++) _circle('$d', 'Circle $d', spaces)];
      for (final c in all) {
        await Circles.instance.join(c);
      }
      final hub = _Hub();
      final me = NetKeys.generate(), other = NetKeys.generate();
      Voice.instance.testRoute = _Route(hub, me.id);
      final general = all.first.channels.first;
      final person = HangoutRoom(channel: general, route: _Route(hub, other.id), name: 'Maya', signer: KeysSigner(other), store: MemoryHangoutStore());
      addTearDown(() async {
        await person.close();
        await Voice.instance.heldHangout(general)?.close();
        Voice.instance.testRoute = null;
      });
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, const AppShell(), state, size: const Size(1400, 900), platform: 'desktop');
      final room = Voice.instance.hangoutFor(general)!;
      await tester.runAsync(() async {
        await room.open();
        await person.open();
      });
      // Until the room has what was said before: while that comes, whoever follows every room is told of its start and
      // its end alone, whatever is said meanwhile (Voice.hangoutFor).
      for (var w = 0; w < 1000 && room.receivingHistory; w++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(room.receivingHistory, isFalse);
      await settle(tester);
      await settle(tester);
      final before = Circles.instance.bySeed(all.first.seed)!.channels;
      for (var i = 0; i < said; i++) {
        await tester.runAsync(() async {
          person.send('Word $i');
          // Until it is in: on a busy machine opening one takes longer than any time chosen here.
          for (var w = 0; w < 500 && room.messages.length <= i; w++) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        });
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(room.messages, hasLength(said));
      expect(Circles.instance.bySeed(all.first.seed)!.channels, same(before));
      // The ring counts them all the same.
      expect(Circles.instance.unread(all.first), said);
      await settle(tester);
      expect(find.descendant(of: find.byType(NavRail), matching: find.text('$said')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    test('the channels are the same as ever, and a changed circle\'s are its own', () {
      final c = _circle('3', 'Night Owls', spaces);
      List<String> words(Circle c) => [for (final v in c.channels) '${v.seed}|${v.name}|${v.kind}|${v.owner}|${v.circle}|${v.blend}|${v.adminsOnlyBy}'];
      expect(words(c), [for (final s in c.spaces) '${s.seed}|${s.name}|${s.kind}||${c.seed}|false|null']);
      expect(c.channels.map((v) => v.name).toList(), [for (var i = 0; i < spaces; i++) 'Space $i']);
      // Another manifest is another circle: one space renamed, one moved to the end.
      final next = c.copyWith(
        manifest: CircleManifest(owner: '', version: 2, name: c.name, hue: c.hue, icon: c.icon, spaces: [
          for (final s in c.manifest.spaces)
            if (s.order == 0) CircleSpace(seed: s.seed, name: s.name, kind: s.kind, order: 99) else if (s.order == 1) CircleSpace(seed: s.seed, name: 'Renamed', kind: s.kind, order: 1) else s,
        ]),
      );
      expect(next.channels.first.name, 'Renamed');
      expect(next.channels.last.name, 'Space 0');
      expect(c.channels.first.name, 'Space 0', reason: 'the circle as it was is as it was');
      expect(next.channels.map((v) => v.seed).toSet(), c.channels.map((v) => v.seed).toSet());
    });

    test('counting ten circles of twenty spaces, timed (a noisy number)', () {
      final all = [for (var d = 0; d < circles; d++) _circle('$d', 'Circle $d', spaces)];
      final runs = <int>[];
      var sum = 0;
      for (var r = 0; r < 21; r++) {
        final watch = Stopwatch()..start();
        for (var i = 0; i < 200; i++) {
          for (final c in all) {
            sum += c.channels.fold(0, (n, s) => n + (Voice.instance.heldHangout(s) == null ? 0 : 1));
          }
        }
        runs.add(watch.elapsedMicroseconds);
      }
      runs.sort();
      expect(sum, 0);
      _perf('lens-state6', 'median time to walk the channels of $circles circles of $spaces spaces once (noisy timing, 21 runs of 200)', double.parse((runs[10] / 200).toStringAsFixed(1)), 'microseconds');
    });
  });

  group('lens-state4: what a store keeps for itself', () {
    /// Until [done], for at most ten seconds.
    Future<void> until(bool Function() done, String why) async {
      for (var i = 0; i < 1000 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(done(), isTrue, reason: why);
    }

    testWidgets('a circle\'s relay offers heard tell whoever shows circles, and not the whole app', (tester) async {
      const offers = 10;
      final me = NetKeys.generate(), host = NetKeys.generate();
      // A screen that draws from the app's choices, as most do.
      var builds = 0;
      final sheet = await loadSheet(tester);
      await pumpScreen(
        tester,
        sheet,
        Builder(builder: (context) {
          AppState.of(context);
          builds++;
          return const SizedBox.expand();
        }),
        state,
      );
      final circles = Circles.forTest(signer: KeysSigner(me), app: state);
      final c = await circles.join(_circle('7', 'Night Owls', 3));
      String relay(int i) => i.toRadixString(16).padLeft(32, 'a');
      final said = (await tester.runAsync(() async => [
            for (var i = 0; i < offers; i++)
              await signedWord({
                't': 'relay-offer', 'v': 1, 'relay': relay(i), 'addr': 'ghost-relay://${relay(i)}?via=wss%3A%2F%2Fbox.test%2Fhub', //
                'room': roomHashOf(c), 'disk': 1000 * (i + 1), 'up': 0, 'down': 0, 'at': 1766000000000 + i,
              }, KeysSigner(host)),
          ]))!;
      await tester.pump();
      var app = 0, circlesTold = 0, relaysTold = 0;
      state.addListener(() => app++);
      circles.addListener(() => circlesTold++);
      circles.relays.addListener(() => relaysTold++);
      final before = builds;
      for (final m in said) {
        await circles.heard(c, host.id, m);
        await tester.pump();
      }
      _perf('lens-state4', 'times the whole app was told as $offers relay offers were heard in a circle', app, 'AppState notifications');
      _perf('lens-state4', 'times a screen that draws from the app\'s choices was built for those $offers offers, one a frame', builds - before, 'widget builds');
      expect((circlesTold, relaysTold), (offers, offers), reason: 'the members list and the relays\' own page are told of each');
      expect(circles.relays.waiting(c), hasLength(offers));
      expect(app, 0);
      expect(builds - before, 0);
      // Kept as before, here and on the phone, and read back by the next start, which told the app of each one again.
      final kept = state.choice('circle_relays', '');
      expect((jsonDecode(kept) as Map)[c.seed], hasLength(offers));
      expect(phone.prefs['circle_relays'], kept);
      app = 0;
      final again = Circles.forTest(signer: KeysSigner(me), app: state);
      await again.settled;
      _perf('lens-state4', 'times the whole app was told as the next start read those $offers back', app, 'AppState notifications');
      expect([for (final o in again.relays.waiting(c)) o.relay], [for (var i = 0; i < offers; i++) relay(i)]);
      expect(state.choice('circle_relays', ''), kept);
      expect(app, 0);
      await tester.pumpWidget(const SizedBox());
      await circles.clear();
      await again.clear();
    });

    /// A circle of this account's, and one relay's words in it, signed as they are said: an offer or a withdraw by its
    /// host, a grant by the circle's owner, so many seconds ago.
    Future<(Circle, Future<Map<String, Object?>> Function(String what, int ago))> withRelay(String relay) async {
      final owner = KeysSigner(NetKeys.generate()), host = KeysSigner(NetKeys.generate());
      final key = NetCrypto.hex(owner.publicKey);
      final c = await Circles.instance.join(Circle(seed: 'e' * 64, owner: key, manifest: CircleManifest(owner: key, version: 1, name: 'Book Club')));
      return (
        c,
        (what, ago) {
          final at = DateTime.now().millisecondsSinceEpoch - ago * 1000;
          return signedWord({
            't': 'relay-$what', 'v': 1, 'relay': relay, 'room': roomHashOf(c), //
            if (what != 'withdraw') ...{'addr': 'ghost-relay://$relay?via=wss%3A%2F%2Fbox.test%2Fhub', 'disk': 1000, 'up': 0, 'down': 0},
            if (what == 'grant') ...{'owner': c.manifest.ownerId, 'roster': '', 'until': at + const Duration(days: 90).inMilliseconds} else 'at': at,
          }, what == 'grant' ? owner : host);
        },
      );
    }

    const RelayAt charlotte = (city: 'Charlotte', lat: 35.2271, lon: -80.8431);

    testWidgets('a circle\'s relay taken back leaves the open map under the title strip\'s shield at once', (tester) async {
      // The strip is drawn from the app's choices, so it was the whole app being told that took it off the map.
      final relay = 'c' * 32;
      final (c, say) = await withRelay(relay);
      final said = (await tester.runAsync(() async => [await say('offer', 3), await say('grant', 2), await say('withdraw', 0)]))!;
      for (final word in said.take(2)) {
        await Circles.instance.heard(c, word['by']! as String, word);
      }
      CircleRelayPlaces.instance.debugSay(CircleRelayPlace(name: relay, circle: c.name, place: charlotte, up: true, ms: 80));
      final official = StandingRelays();
      final added = StandingAdded(const {});
      final strip = Align(
        alignment: AlignmentDirectional.topEnd,
        child: Padding(padding: const EdgeInsets.all(12), child: RelayPill(under: () => null, relays: official, added: added, app: state)),
      );
      await pumpScreen(tester, await loadSheet(tester), strip, state, size: const Size(730, 1020), platform: 'desktop');
      await tester.tap(find.byKey(const ValueKey('relay-pill')));
      // Until every relay asked as it opened has answered and is drawn, so that nothing else is about to draw the map.
      await settle(tester);
      final mark = find.byKey(ValueKey('relay-web-added-circle-$relay'));
      expect(mark, findsOneWidget);
      await Circles.instance.heard(c, said[2]['by']! as String, said[2]);
      // The map says it once the word has gone round, and is drawn again in the frame that asks for: with nothing else
      // about to be drawn, the first pump only lets the word through.
      await tester.pump();
      await tester.pump();
      expect(mark, findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      official.dispose();
      added.dispose();
    });

    test('a circle\'s relay is asked where it is as soon as it is taken in, while a map of them is shown', () async {
      final relay = 'd' * 32;
      final (c, say) = await withRelay(relay);
      Future<void> hear(String what, int ago) async {
        final word = await say(what, ago);
        await Circles.instance.heard(c, word['by']! as String, word);
      }

      final asked = <String>[];
      final places = CircleRelayPlaces(check: (addr) async {
        asked.add(addr);
        return const RelayCheck.answered(Duration(milliseconds: 80), hosted: true, place: charlotte);
      });
      var drawn = 0;
      void map() => drawn++;
      places.addListener(map);
      await hear('offer', 3);
      await Future<void>.delayed(Duration.zero);
      expect(asked, isEmpty, reason: 'only offered');
      await hear('grant', 2);
      await Future<void>.delayed(Duration.zero);
      expect(asked, ['ghost-relay://$relay?via=wss%3A%2F%2Fbox.test%2Fhub']);
      expect([for (final p in places.placed) (p.name, p.circle, p.place.city)], [(relay, 'Book Club', 'Charlotte')]);
      expect(drawn, greaterThan(0));
      // The map put away: the grant renewed asks nothing.
      places.removeListener(map);
      await hear('grant', 1);
      await Future<void>.delayed(Duration.zero);
      expect(asked, hasLength(1));
      await hear('withdraw', 0);
      expect(places.placed, isEmpty);
      places.dispose();
    });

    test('friends\' devices first heard tell nobody, and a new one still says its line', () async {
      const friends = 20;
      final world = VouchWorld(), me = _KeepsInApp(world, 'sam', state);
      final peers = [for (var i = 0; i < friends; i++) NetKeys.generate()];
      String peer(int i) => peers[i].id;
      // The switchboard receives the keys in the port's friend list at startup.
      me.list = jsonEncode([for (var i = 0; i < friends; i++) Buddy(username: 'friend$i', id: peer(i), key: base64Encode(peers[i].public), at: 1)]);
      var app = 0, told = 0;
      state.addListener(() => app++);
      final people = me.open()..addListener(() => told++);
      await people.start();
      await pumpEventQueue();
      final before = (app: app, told: told);
      void heard(int i, int device) => me.hub.adopt(peer(i), offerPacket(from: peer(i), key: me.keyWith(peers[i]), device: device.toRadixString(16).padLeft(32, 'd'), made: world.clock.now().millisecondsSinceEpoch));
      for (var i = 0; i < friends; i++) {
        heard(i, i);
      }
      await pumpEventQueue();
      _perf('lens-state4', 'times the whole app was told as $friends friends\' devices were first heard', app - before.app, 'AppState notifications');
      final lines = <List<NewDevices>>[];
      final watch = people.newDevicesOf(peer(3)).listen(lines.add);
      addTearDown(watch.cancel);
      await pumpEventQueue();
      expect(lines, [isEmpty]);
      // Kept as before, here and on the phone, and read back by the next start.
      final kept = state.choice('friend_devices', '');
      expect(jsonDecode(kept) as Map, hasLength(friends));
      expect(phone.prefs['friend_devices'], kept);
      // Another of their devices days later: its line is said, to whoever shows the conversation.
      await world.clock.jump(const Duration(days: 2));
      final due = (app: app, told: told);
      heard(3, 90);
      await pumpEventQueue();
      expect(lines.last.single.count, 1);
      expect((app: app, told: told), due);
      final said = lines.last;
      people.dispose();
      final again = me.open();
      addTearDown(again.dispose);
      expect(await again.newDevicesOf(peer(3)).first, said);
      expect((app - before.app, told - before.told), (0, 0));
    });

    test('the account\'s own record written, its counter kept, tells nobody', () async {
      const writes = 10;
      final words = AccountCrypto.wordsOf(List.filled(16, 3)), key = Me.curlKeyOf(words);
      final prefs = <String, String>{};
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
        final args = (call.arguments as Map?) ?? const {};
        if (call.method == 'secretRead' && args['name'] == 'account_words') return words.join(' ');
        if (call.method == 'setPref') prefs['${args['key']}'] = '${args['value']}';
        return null;
      });
      final box = RelayNet().relay('box.test');
      final hub = HubCarrier(url: box.url, signer: KeysSigner(NetKeys.generate()), dial: box.dial);
      addTearDown(hub.stop);
      await hub.start();
      await until(() => hub.state.value == CarrierState.up, 'never connected');
      final me = Me.forTest();
      await me.start(AppMeStore(state), ValueNotifier(0), () => hub);
      Future<void> write() => me.curlKeep({'v': 1, 'entries': const <String, Object?>{}}).timeout(const Duration(seconds: 20));
      // The first says besides, once and for all, that this device has asked the relay for something (`me_used`).
      await write();
      var app = 0;
      state.addListener(() => app++);
      for (var i = 0; i < writes; i++) {
        await write();
      }
      _perf('lens-state4', 'times the whole app was told as this device wrote the account\'s own record $writes times', app, 'AppState notifications');
      // The counter is the relay's, kept as before, here and on the phone.
      expect((await me.curlKept(strict: true))!['n'], writes + 1);
      final seen = 'curl_n_${NetCrypto.hex(NetCrypto.derive(key, 'curl counter')).substring(0, 16)}';
      expect(state.choice(seen, ''), '${writes + 1}');
      expect(prefs[seen], '${writes + 1}');
      expect(state.choice('${seen}_at', ''), isNotEmpty);
      expect(prefs['${seen}_at'], state.choice('${seen}_at', ''));
      expect(me.curlLost.value, isFalse);
      expect(app, 0);
    });
  });
}
