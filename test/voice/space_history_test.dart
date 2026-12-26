import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:ghost_messaging/agents/agent.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/chat/mentions.dart';
import 'package:ghost_messaging/circles/blend.dart';
import 'package:ghost_messaging/files/files_model.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/voice/channels.dart' show AppHangoutStore;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/message_card.dart';
import 'package:ghost_messaging/voice/space_history.dart';
import 'package:ghost_messaging/voice/space_seals.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../support/open_space_fakes.dart';

// The relay
// keeps a month of a space, and a device holds it too: in a file a space (lib/voice/space_history.dart), where it held its
// newest 300 in the app's choices, all written again on every message.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const room = 'abcdef0123456789abcdef0123456789';
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('space-history');
    SpaceHistory.instance.dirForTest = dir;
  });
  tearDown(() {
    SpaceHistory.instance.dirForTest = null;
    dir.deleteSync(recursive: true);
  });

  HangoutMessage m(int i, int at) => HangoutMessage(id: 'id${i.toString().padLeft(6, '0')}', from: 'aa', name: 'Ann', text: 'message $i', at: at);

  test('what the choices held is moved into the space\'s file once, and kept there after', () async {
    final app = AppState();
    final old = [m(1, 1000), m(2, 2000)];
    app.keep('hangout_${room}_m', jsonEncode([for (final x in old) x.toStored()]));
    final store = AppHangoutStore(app);
    expect(store.messages(room).map((x) => x.text), ['message 1', 'message 2'], reason: 'read from the choices');
    expect(app.choice('hangout_${room}_m', ''), '', reason: 'the choice emptied, not read again');
    await SpaceHistory.instance.flush();
    expect(File('${dir.path}/$room.json').existsSync(), isTrue);
    expect(store.messages(room).map((x) => x.text), ['message 1', 'message 2'], reason: 'now from the file');
    store.keepMessages(room, [...old, m(3, 3000)]);
    expect(store.messages(room).length, 3, reason: 'what waits to be written is read as it is');
    await SpaceHistory.instance.flush();
    expect(AppHangoutStore(AppState()).messages(room).map((x) => x.text), ['message 1', 'message 2', 'message 3'], reason: 'read back after a restart');
    expect(app.choice('hangout_${room}_m', ''), '');
  });

  test('a failed encoding or rename prevents a replay checkpoint until retry', () async {
    final history = SpaceHistory.instance;
    var failed = true;
    history.writeLater(room, () {
      if (failed) throw const FormatException();
      return 'saved';
    });
    await expectLater(history.checkpoint(room), throwsStateError);
    failed = false;
    final occupied = Directory('${dir.path}/$room.json.new')..createSync();
    await expectLater(history.checkpoint(room), throwsStateError);
    occupied.deleteSync();
    await history.checkpoint(room);
    expect(File('${dir.path}/$room.json').readAsStringSync(), 'saved');
  });

  test('a burst of messages is made into JSON once, when it is written or read, and the newest of it is what is kept', () async {
    var made = 0;
    for (var i = 1; i <= 50; i++) {
      SpaceHistory.instance.writeLater(room, () {
        made++;
        return jsonEncode([for (var j = 0; j < i; j++) m(j, 1000 + j).toStored()]);
      });
    }
    expect(made, 0, reason: 'nothing is made while messages are still coming');
    expect((jsonDecode(SpaceHistory.instance.read(room)!) as List).length, 50, reason: 'read before it is written, it is the newest');
    expect(made, 1);
    await SpaceHistory.instance.flush();
    expect(made, 1);
    expect((jsonDecode(File('${dir.path}/$room.json').readAsStringSync()) as List).length, 50);

    // The store keeps the list as it stood, whatever becomes of the room's own after.
    final app = AppState();
    final store = AppHangoutStore(app);
    final held = [m(1, 1000), m(2, 2000)];
    store.keepMessages(room, held);
    held.clear();
    await SpaceHistory.instance.flush();
    expect(store.messages(room).map((x) => x.id), ['id000001', 'id000002']);
  });

  test('a month kept where there are files: up to 5,000, none older than 30 days but the newest 300; 300 without files', () {
    final now = DateTime.utc(2026, 12, 5);
    final day = const Duration(days: 1).inMilliseconds;
    final start = now.millisecondsSinceEpoch;
    // 6,000 over the last 20 days: the newest 5,000.
    final busy = [for (var i = 0; i < 6000; i++) m(i, start - 20 * day + i * 200000)];
    final kept = HangoutRoom.kept(busy, now: now);
    expect(kept.length, HangoutRoom.keepMost);
    expect(kept.last.id, busy.last.id);
    // 1,000 from 40 days ago, then 500 this week: the week's, the old ones gone.
    final mixed = [for (var i = 0; i < 1000; i++) m(i, start - 40 * day + i), for (var i = 1000; i < 1500; i++) m(i, start - 5 * day + i)];
    expect(HangoutRoom.kept(mixed, now: now).length, 500);
    // A quiet space, 50 messages two months ago: all still there.
    final quiet = [for (var i = 0; i < 50; i++) m(i, start - 60 * day + i)];
    expect(HangoutRoom.kept(quiet, now: now).length, 50);
    // 400 old ones and nothing newer: the newest 300 stay.
    final old = [for (var i = 0; i < 400; i++) m(i, start - 60 * day + i)];
    expect(HangoutRoom.kept(old, now: now).length, HangoutRoom.keepFew);
    // Without files (a browser): the newest 300, as before.
    SpaceHistory.instance.dirForTest = null;
    expect(HangoutRoom.keep, HangoutRoom.keepFew);
    expect(HangoutRoom.kept(busy, now: now).length, HangoutRoom.keepFew);
  });

  // What changed alone is written, at the end of a tail beside the file (test/voice/perf_audit6_history_test.dart has what
  // that saves). What follows is that nothing is lost by it, nor kept that shouldn't be.
  group('the tail', () {
    final history = SpaceHistory.instance;
    late AppHangoutStore store;
    setUp(() => store = AppHangoutStore(AppState()));

    File file([String of = room]) => File('${dir.path}/$of.json');
    File tail([String of = room]) => File('${dir.path}/$of.tail');
    List<String> rows(List<HangoutMessage> all) => [for (final x in all) jsonEncode(x.toStored())];
    String json(List<HangoutMessage> all) => jsonEncode([for (final x in all) x.toStored()]);

    /// What a start of the app finds of [of]: the files alone, nothing waiting.
    List<String> found([String of = room]) {
      history.dirForTest = dir;
      return rows(AppHangoutStore(AppState()).messages(of));
    }

    /// Has [all] in the file.
    Future<void> kept(List<HangoutMessage> all) async {
      store.keepMessages(room, all);
      await history.flush();
      expect(file().readAsStringSync(), json(all));
      expect(tail().existsSync(), isFalse);
    }

    test('one more message leaves the file as it was, and the two are read as one; the relay is told with all of it in the file', () async {
      var all = [m(1, 1000), m(2, 2000)];
      await kept(all);
      final was = file().readAsStringSync();
      // The next, one that came late, and two written in the same millisecond, the later name first.
      for (final more in [[m(3, 3000)], [m(4, 1500)], [m(6, 4000), m(5, 4000)]]) {
        all = [...all, ...more]..sort((a, b) => a.at != b.at ? a.at.compareTo(b.at) : a.id.compareTo(b.id));
        store.keepChanges(room, all, changed: more);
        expect(rows(store.messages(room)), rows(all), reason: 'read before it is written');
        await history.flush();
        expect(file().readAsStringSync(), was);
        expect(found(), rows(all));
      }
      expect([for (final x in all) x.id], ['id000001', 'id000004', 'id000002', 'id000003', 'id000005', 'id000006']);
      // One signed since, in the file, and one in the tail; and the oldest past what is kept.
      all = [for (final x in all.skip(1)) x.id == 'id000002' || x.id == 'id000005' ? x.copyWith(seal: 'its seal') : x];
      store.keepChanges(room, all, changed: [all[1], all[3]], gone: ['id000001']);
      await history.flush();
      expect(file().readAsStringSync(), was);
      expect(found(), rows(all));

      await history.checkpoint(room);
      expect(file().readAsStringSync(), json(all), reason: 'as a build from before reads it');
      expect(tail().existsSync(), isFalse);
      expect(found(), rows(all));
    });

    test('whatever is said, the disk has what the space holds, and not the words taken back', () async {
      const day = 24 * 60 * 60 * 1000;
      final hub = FakeHub(), mine = NetKeys.generate(), hers = NetKeys.generate();
      final channel = VoiceChannel(seed: NetCrypto.hex(NetCrypto.randomBytes(32)), name: 'general', kind: SpaceKind.text, owner: NetCrypto.hex(NetKeys.generate().public));
      final there = channel.chatRoom, now = DateTime.now().millisecondsSinceEpoch, random = Random(6);
      var n = 0;
      HangoutMessage said(int at) => HangoutMessage(id: (++n).toRadixString(16).padLeft(16, '0'), from: hers.id, name: 'Ann', text: 'words $n.', at: at);
      // Quiet for longer than a space is kept: with each that comes, the oldest of all but the newest 300 goes.
      file(there).writeAsStringSync(json([for (var i = 0; i < 320; i++) said(now - 40 * day + i * 1000)]));
      final space = HangoutRoom(channel: channel, route: FakeRoute(hub, mine.id), name: 'Matt', signer: KeysSigner(mine), store: AppHangoutStore(AppState()));
      await space.open();
      final ann = FakeRoute(hub, hers.id);
      await ann.join(there, channel.chatToken);
      void say(Map<String, Object?> what) => ann.send(there, NetCrypto.seal(channel.key, utf8.encode(jsonEncode(what))));
      void write(HangoutMessage x) => say({'t': 'msg', ...x.toJson()});

      final takenBack = <String>[];
      var at = now - day, tails = 0;
      for (var step = 0; step < 250; step++) {
        final x = space.messages[space.messages.length - 1 - random.nextInt(40)];
        switch (random.nextInt(20)) {
          case < 10:
            write(said(at += 1000));
          case 10 || 11:
            write(said(now - 20 * day + random.nextInt(10 * day)));
          case 12 || 13:
            final one = said(at += 1000), other = said(at);
            write(other);
            write(one);
          case < 18:
            expect(space.send('mine $step.'), isTrue);
          case 18:
            takenBack.add(x.text);
            x.from == mine.id ? expect(space.edit(x, 'changed $step.'), isTrue) : say({'t': 'edit', 'id': x.id, 'x': 'changed $step.', 'ed': now + step});
          case 19:
            takenBack.add(x.text);
            x.from == mine.id ? space.delete(x) : say({'t': 'del', 'id': x.id});
        }
        for (var i = 0; i < 4; i++) {
          await Future<void>.delayed(Duration.zero);
        }
        switch (random.nextInt(10)) {
          case < 3:
            // More comes before it is written.
            continue;
          case < 8:
            await history.flush();
          case 8:
            await history.checkpoint(there);
            expect(file(there).readAsStringSync() == json(space.messages), isTrue);
          case 9:
            await history.putAway();
            expect(tail(there).existsSync(), isFalse);
        }
        if (tail(there).existsSync()) tails++;
        expect(rows(AppHangoutStore(AppState()).messages(there)), rows(space.messages), reason: 'after step $step');
        final disk = file(there).readAsStringSync() + (tail(there).existsSync() ? tail(there).readAsStringSync() : '');
        for (final words in takenBack) {
          expect(disk.contains('"$words"'), isFalse, reason: '"$words" was taken back before step $step');
        }
      }
      expect(tails, greaterThan(60), reason: 'most of it without the file being written');
      expect(takenBack.length, greaterThan(10));
      space.dispose();
    });

    test('a write cut short, wherever it is, loses the line it was in and no more', () async {
      HangoutMessage accents(int i) => HangoutMessage(id: 'id$i', from: 'aa', name: 'Zoë', text: 'ça va – 👍 $i', at: i * 1000);
      final all = [for (var i = 1; i <= 5; i++) accents(i)];
      await kept(all.sublist(0, 2));
      store.keepChanges(room, all.sublist(0, 4), changed: all.sublist(2, 4));
      await history.flush();
      final written = tail().readAsBytesSync(), last = utf8.encode(jsonEncode(all[3].toStored())).length + 1;
      for (var cut = 0; cut <= written.length; cut++) {
        tail().writeAsBytesSync(written.sublist(0, cut));
        // A line is whole without its end.
        final there = all.sublist(0, cut >= written.length - 1 ? 4 : cut >= written.length - last - 1 ? 3 : 2);
        expect(found(), rows(there), reason: 'cut at $cut of ${written.length}');
        // What is added after it stands by itself.
        store.keepChanges(room, [...there, all[4]], changed: [all[4]]);
        await history.flush();
        expect(found(), rows([...there, all[4]]), reason: 'cut at $cut of ${written.length}, and added to');
      }
      expect(file().readAsStringSync(), json(all.sublist(0, 2)));
    });

    test('a tail whose file the system has cleared away is nothing kept', () async {
      final all = [m(1, 1000), m(2, 2000), m(3, 3000)];
      await kept(all.sublist(0, 2));
      store.keepChanges(room, all, changed: [all[2]]);
      await history.flush();
      file().deleteSync();
      expect(history.read(room), isNull);
      expect(found(), isEmpty, reason: 'so the relay is asked for all it keeps');
      await history.checkpoint(room);
      expect(found(), isEmpty);
      // What it hands over is written whole, and the old tail is gone.
      store.keepChanges(room, [m(4, 4000)], changed: [m(4, 4000)]);
      await history.flush();
      expect(tail().existsSync(), isFalse);
      expect(found(), rows([m(4, 4000)]));
    });

    test('what a build from before wrote, which knows no tail, stands', () async {
      final all = [m(1, 1000), m(2, 2000), m(3, 3000)];
      await kept(all.sublist(0, 2));
      store.keepChanges(room, all, changed: [all[2]]);
      await history.flush();
      // It is handed the third again and hears it changed, and the second deleted.
      final theirs = [all[0], all[2].withEdit('changed', const [], 5000), m(4, 6000)];
      file().writeAsStringSync(json(theirs));
      expect(found(), rows(theirs));
      // And back in this one, which adds to it.
      final more = [...theirs, m(5, 7000)];
      store.keepChanges(room, more, changed: [more.last]);
      await history.flush();
      expect(tail().existsSync(), isTrue);
      expect(found(), rows(more));
      await history.checkpoint(room);
      expect(file().readAsStringSync(), json(more));
    });

    test('stopped with the tail in the file and not yet deleted, nothing comes twice, nor back', () async {
      // The tail as it stands when it is to be deleted, put back once it is.
      final before = File('${dir.path}/before');
      void watch() {
        tail().renameSync(before.path);
        Link(tail().path).createSync(before.path);
      }

      void stopped() {
        expect(tail().existsSync(), isFalse);
        before.renameSync(tail().path);
      }

      final all = [m(1, 1000), m(2, 2000), m(3, 3000)], less = all.sublist(0, 2);
      await kept(less);
      store.keepChanges(room, all, changed: [all[2]]);
      await history.flush();
      watch();
      await history.checkpoint(room);
      stopped();
      expect(file().readAsStringSync(), json(all));
      expect(found(), rows(all));

      // That message taken back: the file is again as long as when it was added to the tail.
      store.keepChanges(room, less, gone: ['id000003'], now: true);
      watch();
      await history.flush();
      stopped();
      expect(file().readAsStringSync(), '${json(less)} ', reason: 'a blank longer than that, so the tail says nothing of it');
      expect(found(), rows(less));

      // And taken back before it was ever in the file.
      tail().deleteSync();
      await kept(less);
      store.keepChanges(room, all, changed: [all[2]]);
      await history.flush();
      store.keepChanges(room, less, gone: ['id000003'], now: true);
      watch();
      await history.flush();
      stopped();
      expect(file().readAsStringSync(), '${json(less)} ');
      expect(found(), rows(less));
    });

    test('what could not be written is written with what came after, and no relay is told before', () async {
      var all = [m(1, 1000), m(2, 2000)];
      await kept(all);
      // The tail can't be added to: the next time the file is written.
      final inTheWay = Directory(tail().path)..createSync();
      all = [...all, m(3, 3000)];
      store.keepChanges(room, all, changed: [all.last]);
      await history.flush();
      expect(rows(store.messages(room)), rows(all), reason: 'still read, from here');
      all = [...all, m(4, 4000)];
      store.keepChanges(room, all, changed: [all.last]);
      await history.flush();
      expect(file().readAsStringSync(), json(all));
      inTheWay.deleteSync();

      // Nor the file written, whatever else is about to be.
      final occupied = Directory('${file().path}.new')..createSync();
      all = [for (final x in all) x.copyWith(seal: 'its seal')];
      store.keepMessages(room, all);
      final told = history.checkpoint(room), behind = history.flush();
      await expectLater(told, throwsStateError);
      await behind;
      occupied.deleteSync();
      await kept(all);
      occupied.createSync();
      all = [...all, m(5, 5000)];
      store.keepChanges(room, all, changed: [all.last]);
      await history.flush();
      expect(found(), rows(all), reason: 'the tail has it');
      await expectLater(history.checkpoint(room), throwsA(anything), reason: 'the file has not');
      all = [...all.sublist(0, 4), all.last.withEdit('changed', const [], 6000)];
      store.keepChanges(room, all, changed: [all.last], now: true);
      await expectLater(history.checkpoint(room), throwsStateError);
      expect(rows(store.messages(room)), rows(all));
      occupied.deleteSync();
      await history.checkpoint(room);
      expect(file().readAsStringSync(), json(all));
      expect(tail().existsSync(), isFalse);
    });

    test('long, or with many at once, it goes into the file', () async {
      HangoutMessage long(int i) => HangoutMessage(id: 'id$i', from: 'aa', name: 'Ann', text: 'x' * 4000, at: 1000 + i);
      var all = [long(0)];
      await kept(all);
      final sizes = <int>[];
      for (var i = 1; i <= 40; i++) {
        all = [...all, long(i)];
        store.keepChanges(room, all, changed: [all.last]);
        await history.flush();
        sizes.add(tail().existsSync() ? tail().lengthSync() : 0);
      }
      expect(sizes.where((n) => n == 0).length, 2, reason: 'twice in 160 KB');
      expect(sizes.reduce(max), lessThan(SpaceHistory.tailMost + 5000));
      expect(found(), rows(all));

      final many = [for (var i = 0; i <= SpaceHistory.lotMost; i++) m(i, 100000 + i)];
      all = [...all, ...many];
      store.keepChanges(room, all, changed: many);
      await history.flush();
      expect(tail().existsSync(), isFalse);
      expect(file().readAsStringSync(), json(all));
    });

    test('as the app is put away every tail goes into its file', () async {
      const other = 'fedcba9876543210';
      for (final r in [room, other]) {
        store.keepMessages(r, [m(1, 1000)]);
        await history.flush();
        store.keepChanges(r, [m(1, 1000), m(2, 2000)], changed: [m(2, 2000)]);
        await history.flush();
        expect(tail(r).existsSync(), isTrue);
      }
      // And what waits is written.
      store.keepChanges(other, [m(1, 1000), m(2, 2000), m(3, 3000)], changed: [m(3, 3000)]);
      await history.putAway();
      expect(dir.listSync().map((f) => f.path.split('/').last).toSet(), {'$room.json', '$other.json'});
      expect(file().readAsStringSync(), json([m(1, 1000), m(2, 2000)]));
      expect(file(other).readAsStringSync(), json([m(1, 1000), m(2, 2000), m(3, 3000)]));
    });

    test('a file that can\'t be made out is nothing kept, and is mended with what the relay hands over', () async {
      await kept([m(1, 1000)]);
      store.keepChanges(room, [m(1, 1000), m(2, 2000)], changed: [m(2, 2000)]);
      await history.flush();
      file().writeAsStringSync(file().readAsStringSync().replaceFirst('[', '{'));
      expect(found(), isEmpty, reason: 'so the relay is asked for all it keeps, not only what came since');
      final again = [m(1, 1000), m(2, 2000), m(3, 3000)];
      store.keepChanges(room, again, changed: again);
      await history.flush();
      await history.checkpoint(room);
      expect(file().readAsStringSync(), json(again));
    });

    test('a full space is made into JSON aside, each kind of message as it would be here, and is read meanwhile', () async {
      final agent = NetKeys.generate(), person = NetKeys.generate();
      final delegation = await AgentDelegation.issue(signer: KeysSigner(person), agentPublicKey: agent.public, agentName: 'Claude', principalName: 'Matt', kind: 'claude');
      final attribution = await AgentAttribution(delegation: delegation).bind(signer: KeysSigner(agent), chatRoom: room, messageId: 'agent', at: 1000);
      SpaceFile picture(int i) => SpaceFile(id: 'f' * 32, name: 'photo $i.png', size: 12345, mime: 'image/png', sha: '0' * 64, key: Uint8List(32), prefix: Uint8List(8), by: 'aa', byName: 'Ann', at: 1000, thumb: Uint8List.fromList(List.filled(5000, i % 256)), width: 640, height: 480);
      HangoutMessage kind(int i) {
        HangoutMessage of({String text = 'words', List<SpaceFile> files = const [], String? sticker, bool voice = false, List<Mention> mentions = const [], PollSpec? poll, PluginChatNote? note, SpaceReply? reply, String? thread, BlendTag? circle, Map<String, Object?>? paid, List<MessageCard> cards = const [], AgentAttribution? agent}) =>
            HangoutMessage(id: 'id$i', from: 'aa', name: 'Zoë', text: text, at: 1000 + i, files: files, sticker: sticker, voice: voice, mentions: mentions, poll: poll, note: note, reply: reply, thread: thread, circle: circle, paid: paid, cards: cards, agent: agent);
        return switch (i % 15) {
          0 => of(files: [picture(i), picture(i + 1)]),
          1 => of(text: '', sticker: 'ghost-1'),
          2 => of(text: '', files: [picture(i).withoutThumb()], voice: true),
          3 => of(text: 'hi @Matt 👻', mentions: const [Mention(3, 5, 'bb')]),
          4 => of(poll: const PollSpec(options: ['Sushi', 'Pasta'], multi: true)),
          5 => of(note: const PluginChatNote('recordcall', 'started', {'by': 'Ann'})),
          6 => of(reply: const SpaceReply(id: 'id1', from: 'bb', name: 'Matt', text: 'what it answers')),
          7 => of(thread: 'id1'),
          8 => of(circle: const BlendTag(id: 'c1', name: 'Friday')),
          9 => of(paid: {'n': 1, 'sig': 'x', 'deep': {'a': [1, 2.5, true]}}),
          10 => of(cards: const [MessageCard('trade', title: 'Sold', fields: [(name: 'Price', value: '3')], actions: [(label: 'Open', link: 'https://example.com', id: null)], data: {'x': [1]})]),
          11 => of(agent: attribution),
          12 => of().copyWith(seal: 'a seal').withEdit('changed', const [], 5000 + i, sealedWords: 'a hash', editSeal: 'another'),
          13 => of(text: 'a lone \uD83D half, "quotes" and\nlines'),
          _ => of(),
        };
      }

      final all = [for (var i = 0; i < SpaceHistory.asideRows; i++) kind(i)];
      final text = json(all);
      expect(rows(AppHangoutStore(AppState()..keep('hangout_abc_m', text)).messages('abc')), rows(all), reason: 'each a message as it would be read');
      await history.flush();
      HangoutMessage.storedMade = 0;
      store.keepMessages(room, all);
      await history.flush();
      expect(HangoutMessage.storedMade, 0);
      expect(file().readAsStringSync() == text, isTrue, reason: 'byte for byte');
      expect(file().lengthSync(), greaterThan(SpaceHistory.asideBytes));

      // Read and made aside as the app starts, before it is asked for: each is what it would be made into here.
      await AppHangoutStore.readAhead();
      final asked = SpaceHistory.reads, made = HangoutMessage.parsed;
      final ahead = store.messages(room);
      expect((SpaceHistory.reads, HangoutMessage.parsed), (asked, made));
      expect(rows(ahead), rows(all));
      expect(ahead[11].agent!.delegation.agentName, 'Claude');

      // Read while it is written, and what is said meanwhile is written after it.
      store.keepMessages(room, all);
      final writing = history.flush();
      await Future<void>.delayed(Duration.zero);
      expect(history.read(room) == text, isTrue);
      final more = [...all, m(1, 9000)];
      store.keepChanges(room, more, changed: [more.last]);
      expect(rows(store.messages(room)).length, more.length, reason: 'the newest of it');
      await writing;
      expect(file().readAsStringSync() == text, isTrue);
      await history.checkpoint(room);
      expect(file().readAsStringSync() == json(more), isTrue);
      expect(tail().existsSync(), isFalse);

      // The tail put into it aside too, and at no moment is what was in it not to be read.
      final last = [...more, m(2, 9001)];
      HangoutMessage.storedMade = 0;
      store.keepChanges(room, last, changed: [last.last]);
      await history.flush();
      expect(tail().existsSync(), isTrue);
      var put = false;
      final putting = history.checkpoint(room).whenComplete(() => put = true);
      var reads = 0;
      while (!put) {
        expect(store.messages(room).last.id, 'id000002', reason: 'read ${++reads}');
        await Future<void>.delayed(Duration.zero);
      }
      await putting;
      expect(HangoutMessage.storedMade, 1, reason: 'the one that was added');
      expect(tail().existsSync(), isFalse);
      expect(file().readAsStringSync() == json(last), isTrue);
    });

    test('whatever the disk refuses, and wherever it is stopped, a start has each message as it was kept or has been said since', () async {
      /// Has [said] said of a space, one after another (each the messages new or other than they were, null for one taken
      /// back, and what is done once they are), and looks at every state its files were in. Refused is the [no]th thing
      /// asked of the disk, or all that is asked of the tail while the [locked]th is said, or else every deletion of a
      /// file. How many things were asked of the disk.
      Future<int> lived(List<(Map<String, String?>, String)> said, {int? no, int? locked}) async {
        // The space after each thing said, and as of which of them it is kept: not where a write was refused.
        final was = <Map<String, String>>[{}];
        var kept = 0, asked = 0, unwritten = false;
        final states = <(Map<String, List<int>>, int kept, int said)>[];
        final disk = _Disk({});
        disk
          ..refuses = ((what) {
            final refused = locked == null
                ? (no == null ? what == 'delete' : asked++ == no)
                : was.length - 2 == locked && (what == 'delete' || what == 'add' || what == 'read ${tail().path}');
            if (refused && what != 'delete') unwritten = true;
            return refused;
          })
          ..told = () => states.add((disk.files, kept, was.length - 1));
        await IOOverrides.runWithIOOverrides(() async {
          history.dirForTest = dir;
          for (final (changed, then) in said) {
            was.add({...was.last, for (final e in changed.entries) e.key: ?e.value}..removeWhere((id, _) => changed.containsKey(id) && changed[id] == null));
            Map<String, Object> row(String id, String words) => {'id': id, 'at': int.parse(id), 'x': words};
            final all = [for (final id in was.last.keys.toList()..sort()) row(id, was.last[id]!)];
            history.writeChanges(room, {for (final e in changed.entries) e.key: e.value == null ? null : () => row(e.key, e.value!)}, () => jsonEncode(all), now: then.startsWith('now'));
            unwritten = false;
            await switch (then.split(' ').last) {
              'told' => history.checkpoint(room).then<void>((_) => unwritten = false, onError: (Object _) => expect(unwritten, isTrue)),
              'away' => history.putAway(),
              _ => history.flush(),
            };
            if (!unwritten) kept = was.length - 1;
          }
          disk
            ..refuses = ((_) => false)
            ..told();
          await history.checkpoint(room);
        }, disk);
        for (final (files, from, to) in states) {
          final now = IOOverrides.runWithIOOverrides(() {
            history.dirForTest = dir;
            return {for (final x in history.rows(room) ?? const []) '${(x as Map)['id']}': x['x']};
          }, _Disk(files));
          for (final id in {...now.keys, ...was[from].keys}) {
            if (!{for (var i = from; i <= to; i++) was[i][id]}.contains(now[id])) fail('with ${locked == null ? '${no ?? 'every deletion'} refused' : 'the tail locked at $locked'}, $to said and $from kept, $id is ${now[id]}, and was ${was[from][id]}');
          }
        }
        return asked;
      }

      final held = {for (var i = 1000; i < 1201; i++) '$i': 'a'}, come = {for (var i = 5000; i < 5250; i++) '$i': 'b'};
      for (final said in [
        // More taken back in one go than go in a lot, all that came since the file was written: it is as it was before.
        [
          ({'1000': 'a', '1001': 'a'}, 'told'),
          ({for (final id in come.keys.take(125)) id: 'b'}, ''),
          ({for (final id in come.keys.skip(125)) id: 'b'}, ''),
          ({for (final id in come.keys) id: null}, 'now'),
          ({'9000': 'c'}, ''),
          ({'9000': null}, 'now away'),
          ({'9001': 'd'}, 'told'),
        ],
        // Messages other than they were and then as they were again, as long at each.
        [
          (held, 'told'),
          ({'1000': 'b'}, ''),
          (held, ''),
          ({'1001': 'b'}, ''),
          ({'1001': 'c'}, 'now'),
          ({'1002': 'b'}, 'away'),
          ({'1002': 'c'}, 'now told'),
        ],
      ]) {
        await lived(said);
        for (var i = 0; i < said.length; i++) {
          await lived(said, locked: i);
        }
        for (var no = -1, asked = 0; no < asked; no++) {
          asked = max(asked, await lived(said, no: no));
        }
      }
    });

    test('a tail that can\'t be deleted is deleted as the app is put away', () async {
      final all = [m(1, 1000), m(2, 2000)], disk = _Disk({});
      await IOOverrides.runWithIOOverrides(() async {
        history.dirForTest = dir;
        store.keepMessages(room, all);
        await history.flush();
        store.keepChanges(room, [...all, m(3, 3000)], changed: [m(3, 3000)]);
        await history.flush();
        // The app started anew, and that message taken back.
        history.dirForTest = dir;
        disk.refuses = (what) => what == 'delete' || what == 'add';
        store.keepChanges(room, all, gone: ['id000003'], now: true);
        await history.flush();
        expect(rows(store.messages(room)), rows(all));
        disk.refuses = (_) => false;
        await history.putAway();
      }, disk);
      expect(disk.files.keys, [file().path], reason: 'the words with it');
    });

    test('a tail that can\'t be read takes nothing of the file\'s with it', () async {
      final all = [m(1, 1000), m(2, 2000)], disk = _Disk({});
      await IOOverrides.runWithIOOverrides(() async {
        history.dirForTest = dir;
        store.keepMessages(room, all);
        await history.flush();
        store.keepChanges(room, [...all, m(3, 3000)], changed: [m(3, 3000)]);
        await history.flush();
        disk.refuses = (what) => what == 'read ${tail().path}';
        expect(found(), rows(all));
        // The relay, told of nothing since the file was written, hands the third over again, and a fourth.
        final more = [...all, m(3, 3000), m(4, 4000)];
        store.keepChanges(room, more, changed: more.sublist(2));
        await history.checkpoint(room);
        expect(utf8.decode(disk.files[file().path]!), json(more));
      }, disk);
    });

    group('one taken back is not in the space again', () {
      late FakeHub hub;
      late NetKeys mine, hers;
      late VoiceChannel channel;
      late AppState app;
      late FakeRoute ann;
      late String there;
      late int now;

      setUp(() async {
        SpaceSeals.checker = (jobs) async => List.filled(jobs.length, true);
        hub = FakeHub();
        mine = NetKeys.generate();
        hers = NetKeys.generate();
        channel = VoiceChannel(seed: NetCrypto.hex(NetCrypto.randomBytes(32)), name: 'general', kind: SpaceKind.text, owner: NetCrypto.hex(NetKeys.generate().public));
        there = channel.chatRoom;
        now = DateTime.now().millisecondsSinceEpoch;
        app = AppState();
        ann = FakeRoute(hub, hers.id);
        await ann.join(there, channel.chatToken);
      });
      tearDown(() => SpaceSeals.checker = core.verifyAll);

      Future<void> say(Map<String, Object?> what) async {
        ann.send(there, NetCrypto.seal(channel.key, utf8.encode(jsonEncode(what))));
        for (var i = 0; i < 8; i++) {
          await Future<void>.delayed(Duration.zero);
        }
      }

      HangoutMessage said(int i) => HangoutMessage(id: '$i' * 16, from: hers.id, name: 'Ann', text: 'words $i.', at: now + i);
      Map<String, Object?> msg(int i) => {'t': 'msg', ...said(i).toJson()};
      Map<String, Object?> del(int i) => {'t': 'del', 'id': said(i).id, 'sl': SpaceSeals.pack(hers.public, Uint8List(64))};

      /// The space as the app starts with it, in this build or the one [before], whatever had still to be written gone.
      Future<HangoutRoom> started({bool before = false}) async {
        history.dirForTest = dir;
        final space = HangoutRoom(channel: channel, route: FakeRoute(hub, mine.id), name: 'Matt', signer: KeysSigner(mine), store: before ? _Before(app, file(there)) : AppHangoutStore(app));
        await space.open();
        return space;
      }

      test('stopped once its deletion is kept, and its file not written yet', () async {
        var space = await started();
        await say(msg(1));
        await say(msg(2));
        await history.checkpoint(there);
        await say(del(2));
        expect(rows(space.messages), rows([said(1)]));
        await space.close();

        space = await started();
        // The relay hands over again what it kept.
        await say(msg(2));
        await say(del(2));
        expect(rows(space.messages), rows([said(1)]));
        await history.flush();
        expect(found(there), rows([said(1)]), reason: 'nor on the disk');
        await space.close();
      });

      test('by a build from before, and in the tail since before that', () async {
        var space = await started();
        await say(msg(1));
        await say(msg(2));
        await history.checkpoint(there);
        final was = file(there).readAsStringSync();
        await say(msg(3));
        await history.flush();
        expect(tail(there).existsSync(), isTrue);
        await space.close();

        // Killed, and the build before started: the relay hands it the third again, and Ann takes that back.
        space = await started(before: true);
        expect(rows(space.messages), rows([said(1), said(2)]));
        await say(msg(3));
        expect(space.messages.length, 3);
        await say(del(3));
        await space.close();
        expect(file(there).readAsStringSync(), was, reason: 'as it was before either, and the tail with it');
        expect(found(there).length, 3);

        space = await started();
        expect(rows(space.messages), rows([said(1), said(2)]));
        await history.flush();
        expect(found(there), rows([said(1), said(2)]), reason: 'nor on the disk');
        expect(tail(there).existsSync(), isFalse);
        await space.close();
      });
    });
  });
}

/// A build from before keeping a space: it reads the file alone, and has all of it written for each change.
class _Before extends AppHangoutStore {
  _Before(super.app, this.file);
  final File file;

  @override
  List<HangoutMessage> messages(String room) => [for (final j in jsonDecode(file.readAsStringSync()) as List) HangoutMessage.fromJson((j as Map).cast(), j['f'] as String)!];

  @override
  void keepChanges(String room, List<HangoutMessage> messages, {Iterable<HangoutMessage> changed = const [], Iterable<String> gone = const [], bool now = false}) =>
      file.writeAsStringSync(jsonEncode([for (final x in messages) x.toStored()]));
}

/// A disk in memory, as the space history uses one: [told] of every state the files are in, some of a write among them,
/// and failing at what it [refuses].
final class _Disk extends IOOverrides {
  _Disk(this.files);
  Map<String, List<int>> files;
  bool Function(String what) refuses = (_) => false;
  void Function() told = () {};

  @override
  File createFile(String path) => _DiskFile(this, path);

  void _ask(String what, String path) => refuses(what) ? throw FileSystemException(what, path) : null;

  void _put(String path, List<int>? bytes, {String? gone}) {
    files = {for (final e in files.entries) if (e.key != path && e.key != gone) e.key: e.value, path: ?bytes};
    told();
  }
}

class _DiskFile implements File {
  _DiskFile(this._disk, this.path);
  final _Disk _disk;
  @override
  final String path;

  List<int> get _bytes => _disk.files[path] ?? (throw PathNotFoundException(path, const OSError()));

  @override
  bool existsSync() => _disk.files.containsKey(path);

  @override
  Future<int> length() async => _bytes.length;

  @override
  Uint8List readAsBytesSync() {
    _disk._ask('read $path', path);
    return Uint8List.fromList(_bytes);
  }

  @override
  String readAsStringSync({Encoding encoding = utf8}) => encoding.decode(readAsBytesSync());

  @override
  Future<File> writeAsBytes(List<int> bytes, {FileMode mode = FileMode.write, bool flush = false}) async {
    final adds = mode == FileMode.append, had = adds && existsSync() ? _bytes : const <int>[];
    _disk._put(path, [...had, ...bytes.take(bytes.length ~/ 2)]);
    await Future<void>.delayed(Duration.zero);
    _disk._ask(adds ? 'add' : 'write', path);
    _disk._put(path, [...had, ...bytes]);
    return this;
  }

  @override
  Future<File> rename(String to) async {
    await Future<void>.delayed(Duration.zero);
    _disk
      .._ask('rename', path)
      .._put(to, _bytes, gone: path);
    return _DiskFile(_disk, to);
  }

  @override
  Future<File> delete({bool recursive = false}) async {
    await Future<void>.delayed(Duration.zero);
    _disk
      .._ask('delete', path)
      .._put(path, null);
    return this;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
