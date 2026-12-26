// What a person arranged, the same on every device of the account (lib/account/shared_choices.dart): devices that each
// keep their own copy and meet only in one record, as they do on the relay.
import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/own_things.dart';
import 'package:ghost_messaging/account/shared_choices.dart';
import 'package:ghost_messaging/account/standings.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/me/me.dart' show AppMeStore, Me;
import 'package:ghost_messaging/plugins/portable_sync.dart' show PortableTopic;
import 'package:uplink_core/uplink_core.dart' as core;

import '../support/shared_record.dart';

/// The most that is kept in a record, and in one line of it (native/core/src/account/record.rs).
const _mostKept = 88000, _mostLine = 24000;

class _Device extends SharingDevice {
  _Device(super.relay, {super.account, super.had, Set<String> listed = const {}}) {
    list.addAll(listed);
    open();
  }
  final list = <String>{};

  /// The list as it was kept can't be read.
  bool damaged = false;

  @override
  List<SharedPart> parts() => [
    SharedValues('look', app, {'theme': (v) => const {'dark', 'light'}.contains(v), 'sounds': (v) => v == 'on' || v == 'off'}),
    SharedNames('followed', names: () => list, put: (n, on) => on ? list.add(n) : list.remove(n), isDamaged: () => damaged),
    SharedPrefixed('channels', app, const {'note:'}, allowed: (_, _) => true),
  ];
}

/// Things with a value each, which a person can take away, or by their name ones that say themselves when they were.
class _Lines extends SharedPart {
  _Lines(this.id, this.lines);
  @override
  final String id;
  final Map<String, Object?> lines;
  @override
  Map<String, Object?> read() => {...lines};
  @override
  void apply(Map<String, Object?> now) => lines
    ..clear()
    ..addAll(now);
}

/// Why the account's record could not be read now, if it couldn't.
core.KeptNot? _problem(FakeAsync async, SharingDevice device) {
  core.KeptNot? not = core.KeptNot.away;
  unawaited(device.shared.sync().then((it) => not = it));
  async.elapse(const Duration(seconds: 1));
  return not;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null));

  recordTest('two devices that never met join their lists, and neither loses anything', (async, relay) {
        final phone = _Device(relay, listed: {'a', 'b'}), laptop = _Device(relay, listed: {'b', 'c'});
        passRecord(async, [phone, laptop]);
        expect(phone.list, {'a', 'b', 'c'});
        expect(laptop.list, {'a', 'b', 'c'});
      });

  recordTest('what is taken away goes on every device, and can be put back', (async, relay) {
        final phone = _Device(relay, listed: {'a'}), laptop = _Device(relay);
        passRecord(async, [phone, laptop]);
        expect(laptop.list, {'a'});
        laptop.change(() => laptop.list.remove('a'));
        passRecord(async, [phone, laptop]);
        expect(phone.list, isEmpty);
        phone.change(() => phone.list.add('a'));
        passRecord(async, [phone, laptop]);
        expect(phone.list, {'a'});
        expect(laptop.list, {'a'});
      });

  recordTest('a device that was away does not undo what was done since', (async, relay) {
        final phone = _Device(relay, listed: {'a'}), laptop = _Device(relay, had: {'theme': 'dark'});
        passRecord(async, [phone, laptop]);
        unawaited(phone.close());
        laptop.change(() {
          laptop.list
            ..remove('a')
            ..add('new');
          laptop.app.set('theme', 'light');
        });
        passRecord(async, [laptop]);
        phone.open();
        passRecord(async, [phone, laptop]);
        for (final d in [phone, laptop]) {
          expect(d.list, {'new'});
          expect(d.app.choice('theme', ''), 'light');
        }
      });

  recordTest('what was changed with no relay goes once there is one, from both', (async, relay) {
        final phone = _Device(relay), laptop = _Device(relay);
        passRecord(async, [phone, laptop]);
        relay.up = false;
        phone.change(() => phone.list.add('on the train'));
        laptop.change(() => laptop.list.add('at home'));
        passRecord(async, [phone, laptop]);
        phone.reopen();
        relay.up = true;
        passRecord(async, [phone, laptop]);
        expect(phone.list, {'on the train', 'at home'});
        expect(laptop.list, {'on the train', 'at home'});
      });

  recordTest('a device keeps its own look as it joins, takes what it had no word on, and a choice made later is on both', (async, relay) {
        final laptop = _Device(relay, had: {'theme': 'dark'});
        passRecord(async, [laptop]);
        final phone = _Device(relay, had: {'theme': 'light', 'sounds': 'off'});
        passRecord(async, [phone, laptop]);
        expect(phone.app.choice('theme', ''), 'light', reason: 'nothing changes by itself the day they begin to share');
        expect(laptop.app.choice('theme', ''), 'dark');
        expect(laptop.app.choice('sounds', ''), 'off', reason: 'what the account had no word on is added');
        laptop.app.set('sounds', 'on');
        laptop.app.set('theme', 'light');
        phone.app.set('theme', 'dark');
        passRecord(async, [phone]);
        passRecord(async, [phone, laptop]);
        expect(phone.app.choice('theme', ''), laptop.app.choice('theme', ''));
        phone.app.set('theme', 'light');
        passRecord(async, [phone, laptop]);
        expect(laptop.app.choice('theme', ''), 'light');
        // A third, signed in to for the first time, has the account's.
        final tablet = _Device(relay);
        passRecord(async, [tablet]);
        expect(tablet.app.choice('theme', ''), 'light');
        expect(tablet.app.choice('sounds', ''), 'on');
      });

  recordTest('two writing at once both get in', (async, relay) {
        final phone = _Device(relay), laptop = _Device(relay);
        passRecord(async, [phone, laptop]);
        laptop.change(() => laptop.list.add('laptop'));
        phone.change(() => phone.list.add('phone'));
        relay.between = laptop.shared.sync;
        passRecord(async, [phone, laptop]);
        expect(phone.list, {'laptop', 'phone'});
        expect(laptop.list, {'laptop', 'phone'});
        expect(_problem(async, phone), isNull);
      });

  recordTest('once they agree nothing more is written', (async, relay) {
        final phone = _Device(relay, listed: {'a'}), laptop = _Device(relay, listed: {'b'}, had: {'theme': 'dark'});
        passRecord(async, [phone, laptop]);
        passRecord(async, [phone, laptop]);
        final before = relay.writes;
        async.elapse(const Duration(hours: 3));
        expect(relay.writes, before);
      });

  recordTest('the plugin preferences in the same record are left as they were', (async, relay) {
        relay.value = {'v': 1, 'items': {'plugin_quiet_hours': {'n': 4, 'd': 'x', 'value': 'on'}}, 'later': true};
        final phone = _Device(relay, listed: {'a'});
        passRecord(async, [phone]);
        expect((relay.value['items'] as Map)['plugin_quiet_hours'], {'n': 4, 'd': 'x', 'value': 'on'});
        expect(relay.value['later'], true);
        expect(phone.app.choice('plugin_quiet_hours', ''), isEmpty);
        // And an Uplink from before, with the preferences switched on, writes these lines back as it found them.
        final before = relay.value;
        (before['items'] as Map)['plugin_quiet_hours'] = {'n': 5, 'd': 'x', 'value': 'off'};
        relay.value = before;
        final laptop = _Device(relay);
        passRecord(async, [phone, laptop]);
        expect(laptop.list, {'a'});
      });

  recordTest('another account signed in to here neither gets the first one\'s lists nor counts as taking them away', (async, relay) {
        final other = FakeRecord();
        final phone = _Device(relay, listed: {'a', 'b'}, had: {'theme': 'dark'}), laptop = _Device(relay);
        passRecord(async, [phone, laptop]);
        // Signed out, one thing let go of with it and one left behind, and another account signed in.
        phone.app.set('acct_address', '');
        async.elapse(const Duration(seconds: 1));
        phone.list.remove('a');
        unawaited(phone.close());
        phone.app.set('acct_address', 'someone');
        phone
          ..relay = other
          ..open();
        passRecord(async, [laptop]);
        expect(laptop.list, {'a', 'b'});
        expect((other.value['items'] as Map?)?.keys ?? const [], ['own:look:theme'], reason: 'how the app looks is this device\'s to give; whom they talk to is not');
      });

  recordTest('signed out and in again, with its lists emptied between, a device takes nothing away from the others', (async, relay) {
        final phone = _Device(relay, listed: {'a', 'b'}), laptop = _Device(relay);
        passRecord(async, [phone, laptop]);
        phone.app.set('acct_address', '');
        phone.list.clear();
        async.elapse(const Duration(seconds: 1));
        phone.app.set('acct_address', 'me');
        passRecord(async, [phone, laptop]);
        expect(laptop.list, {'a', 'b'});
        expect(phone.list, {'a', 'b'});
        // And where the app was closed as it was signed out.
        unawaited(phone.close());
        phone.app.set('acct_address', '');
        phone.list.clear();
        phone.open();
        async.elapse(const Duration(seconds: 1));
        unawaited(phone.close());
        phone.app.set('acct_address', 'me');
        phone.open();
        passRecord(async, [phone, laptop]);
        expect(laptop.list, {'a', 'b'});
      });

  recordTest('a value nobody could have chosen is not taken', (async, relay) {
        relay.value = {'v': 1, 'items': {'own:look:theme': {'n': 9, 'd': 'x', 'value': 'mauve'}, 'own:look:acct_address': {'n': 9, 'd': 'x', 'value': 'evil'}, 'own:look:sounds': {'n': 'no'}}};
        final phone = _Device(relay, had: {'theme': 'dark'});
        passRecord(async, [phone]);
        expect(phone.app.choice('theme', ''), 'dark');
        expect(phone.app.choice('acct_address', ''), 'me');
      });

  recordTest('a record that grows too big lets go of the oldest it remembers as taken away', (async, relay) {
        final phone = _Device(relay);
        passRecord(async, [phone]);
        final many = {for (var i = 0; i < 900; i++) 'a-chat-with-quite-a-long-name-of-its-own-$i'};
        phone.change(() => phone.list.addAll(many.take(450)));
        passRecord(async, [phone]);
        phone.change(() => phone.list.clear());
        passRecord(async, [phone]);
        phone.change(() => phone.list.addAll(many.skip(450)));
        passRecord(async, [phone]);
        expect(_problem(async, phone), isNull);
        final laptop = _Device(relay);
        passRecord(async, [phone, laptop]);
        expect(laptop.list, many.skip(450).toSet());
        expect(utf8.encode(jsonEncode(relay.value)).length, lessThanOrEqualTo(_mostKept));
      });

  recordTest('a change made months ago on a device closed before it was sent gives way to one made since, however often it was changed', (async, relay) {
        final phone = _Device(relay), laptop = _Device(relay, listed: {'x'}, had: {'theme': 'dark'});
        passRecord(async, [phone, laptop]);
        relay.up = false;
        for (final (theme, on) in [('light', false), ('dark', true), ('light', false)]) {
          laptop.change(() {
            laptop.app.set('theme', theme);
            on ? laptop.list.add('x') : laptop.list.remove('x');
          });
          async.elapse(const Duration(seconds: 3));
        }
        unawaited(laptop.close());
        relay.up = true;
        phone.app.set('theme', 'light');
        passRecord(async, [phone]);
        phone.change(() {
          phone.app.set('theme', 'dark');
          phone.list
            ..remove('x')
            ..add('y');
        });
        passRecord(async, [phone]);
        phone.change(() => phone.list.add('x'));
        passRecord(async, [phone]);
        laptop.open();
        passRecord(async, [laptop, phone]);
        for (final d in [phone, laptop]) {
          expect(d.app.choice('theme', ''), 'dark');
          expect(d.list, {'x', 'y'});
        }
      });

  recordTest('one made with no network after the others\' stands over them, however many those were', (async, relay) {
        final phone = _Device(relay, had: {'theme': 'dark'}), laptop = _Device(relay);
        passRecord(async, [phone, laptop]);
        unawaited(laptop.close());
        for (final theme in ['light', 'dark', 'light', 'dark']) {
          phone.app.set('theme', theme);
          passRecord(async, [phone]);
        }
        relay.up = false;
        laptop.open();
        async.elapse(const Duration(seconds: 1));
        laptop.app.set('theme', 'light');
        async.elapse(const Duration(seconds: 1));
        laptop.reopen();
        relay.up = true;
        passRecord(async, [laptop, phone]);
        expect(phone.app.choice('theme', ''), 'light');
        expect(laptop.app.choice('theme', ''), 'light');
        // And one made knowing of the other stands over it, though this device's clock were behind.
        final ahead = relay.value;
        (ahead['items'] as Map)['own:look:theme']['at'] = DateTime(2028).millisecondsSinceEpoch;
        relay.value = ahead;
        passRecord(async, [phone, laptop]);
        phone.app.set('theme', 'dark');
        passRecord(async, [phone, laptop]);
        expect(laptop.app.choice('theme', ''), 'dark');
      });

  recordTest('the second account on a device is not given the first one\'s things by signing out and in again', (async, relay) {
        final other = FakeRecord();
        final phone = _Device(relay, listed: {'a'});
        passRecord(async, [phone]);
        void account(String to, FakeRecord record) {
          phone.app.set('acct_address', '');
          async.elapse(const Duration(seconds: 1));
          unawaited(phone.close());
          phone.app.set('acct_address', to);
          phone
            ..relay = record
            ..open();
          passRecord(async, [phone]);
        }

        account('someone', other);
        account('someone', other);
        expect(other.lines, isEmpty);
        phone.change(() => phone.list.add('theirs'));
        passRecord(async, [phone]);
        expect(other.lines.keys, ['own:followed:theirs']);
      });

  recordTest('nor where an Uplink from before this signed the first one out', (async, relay) {
        final phone = _Device(relay, account: '', listed: {'a'});
        phone.app.keep(Me.keptNotFor, 'who it was');
        expect(OwnThings.turnTo(AppMeStore(phone.app), 'me', identity: 'who it is'), isTrue);
        phone.app.set('acct_address', 'me');
        passRecord(async, [phone]);
        expect(relay.lines, isEmpty);
        // The same person back in the same account: theirs.
        final back = _Device(relay, account: '', listed: {'b'});
        back.app.keep(Me.keptNotFor, 'me');
        expect(OwnThings.turnTo(AppMeStore(back.app), 'me', identity: 'me'), isFalse);
        back.app.set('acct_address', 'me');
        passRecord(async, [back]);
        expect(relay.lines.keys, ['own:followed:b']);
      });

  recordTest('started over with new keys, a device takes what is here into the new account\'s record', (async, relay) {
        final next = FakeRecord();
        final phone = _Device(relay, listed: {'a'}, had: {'theme': 'dark'});
        passRecord(async, [phone]);
        unawaited(phone.close());
        OwnThings.moved(AppMeStore(phone.app), 'someone else', 'nobody');
        OwnThings.moved(AppMeStore(phone.app), 'me', 'me again');
        phone.app.set('acct_address', 'me again');
        phone
          ..relay = next
          ..open();
        passRecord(async, [phone]);
        expect(next.lines, {'own:look:theme': 'dark', 'own:followed:a': true});
      });

  recordTest('a list that can\'t be read back takes nothing away from the others, and has the account\'s again', (async, relay) {
        final phone = _Device(relay, listed: {'a', 'b'}), laptop = _Device(relay);
        passRecord(async, [phone, laptop]);
        unawaited(phone.close());
        phone.list.clear();
        phone.damaged = true;
        relay.up = false;
        phone.open();
        // Something new put in it before the relay is heard.
        phone.change(() => phone.list.add('c'));
        async.elapse(const Duration(seconds: 3));
        relay.up = true;
        passRecord(async, [phone, laptop]);
        expect(phone.list, {'a', 'b', 'c'});
        expect(laptop.list, {'a', 'b', 'c'});
        phone.change(() => phone.list.remove('a'));
        passRecord(async, [phone, laptop]);
        expect(laptop.list, {'b', 'c'}, reason: 'and from then on as any other');
      });

  recordTest('with more than there is room for, what is in the record stays, what fits goes, and the devices don\'t take turns', (async, relay) {
        String name(String of, int i) => '$of-chat-with-quite-a-long-name-of-its-own-$i';
        final phone = _Device(relay, listed: {for (var i = 0; i < 700; i++) name('p', i)}), laptop = _Device(relay, listed: {for (var i = 0; i < 700; i++) name('l', i)});
        passRecord(async, [phone, laptop]);
        expect([_problem(async, phone), _problem(async, laptop)], [null, null]);
        expect(relay.lines, hasLength(lessThan(1400)));
        expect(utf8.encode(jsonEncode(relay.value)).length, lessThanOrEqualTo(_mostKept));
        final before = relay.writes;
        async.elapse(const Duration(hours: 1));
        expect(relay.writes, before);
        expect(laptop.list, containsAll([for (var i = 0; i < 700; i++) name('p', i)]), reason: 'what was in it stays');
        expect(laptop.list, contains(name('l', 699)), reason: 'and what doesn\'t fit is still on its own device');
        // The rest goes on being shared, and what was left out goes once there is room.
        phone.app.set('theme', 'light');
        passRecord(async, [phone, laptop]);
        expect(laptop.app.choice('theme', ''), 'light');
        phone.change(() => phone.list.removeWhere((n) => n.startsWith('p-')));
        passRecord(async, [phone, laptop]);
        passRecord(async, [phone, laptop]);
        expect(phone.list, containsAll([for (var i = 0; i < 700; i++) name('l', i)]));
        expect(relay.lines.keys, containsAll([for (var i = 0; i < 700; i++) 'own:followed:${name('l', i)}']));
      });

  recordTest('what says only that something is gone goes first', (async, relay) {
        final spaces = _Lines('spaces_own', {
          for (var i = 0; i < 1500; i++) 'somebody-with-quite-a-long-name-$i': {i.isEven ? 'at' : 'gone': i + 1},
        });
        final phone = SharingDevice(relay, parts: (_) => [spaces])..open();
        passRecord(async, [phone]);
        expect(_problem(async, phone), isNull);
        expect(relay.lines.values.where((v) => (v as Map).containsKey('at')), hasLength(750));
      });

  recordTest('a text that grows too long to share stays as it is here, and is shared again once it is shorter', (async, relay) {
        final phone = _Device(relay, had: {'note:a': 'short'}), laptop = _Device(relay);
        passRecord(async, [phone, laptop]);
        final long = 'x' * (_mostLine + 1);
        phone.app.set('note:a', long);
        passRecord(async, [phone, laptop]);
        async.elapse(const Duration(minutes: 11));
        expect(phone.app.choice('note:a', ''), long);
        expect(laptop.app.choice('note:a', ''), 'short');
        phone.app.set('note:a', 'shorter');
        passRecord(async, [phone, laptop]);
        expect(laptop.app.choice('note:a', ''), 'shorter');
      });

  recordTest('nor is one of a list taken for removed as it grows too long', (async, relay) {
        final groups = _Lines('space_groups', {'a': 'one', 'b': 'two'}), phone = SharingDevice(relay, parts: (_) => [groups])..open();
        passRecord(async, [phone]);
        phone.change(() => groups.lines
          ..['a'] = 'x' * (_mostLine + 1)
          ..remove('b'));
        passRecord(async, [phone]);
        expect(relay.lines, {'own:space_groups:a': 'one', 'own:space_groups:b': null});
        expect(groups.lines['a'], hasLength(_mostLine + 1));
      });

  recordTest('a line of a later version is written back as it was found', (async, relay) {
        const later = {'own:followed:z': {'was': 1}, 'own:next:thing': {'n': 'two', 'd': 'x', 'value': 1}};
        relay.value = {'v': 1, 'items': {...later}};
        final phone = _Device(relay, listed: {'a'});
        passRecord(async, [phone]);
        final items = relay.value['items'] as Map;
        expect({for (final k in later.keys) k: items[k]}, later);
        expect(items.keys, contains('own:followed:a'));
      });

  test('from another account signed in to until the app has started again, nothing is looked at or sent', () => fakeAsync((async) {
        addTearDown(SharedChoices.stopApp);
        final app = AppState()..keep('acct_address', 'me');
        final list = {'a friend from before'};
        SharedChoices.startApp(app, {PortableTopic.preferences: [SharedNames('followed', names: () => list, put: (_, _) {})]});
        async.elapse(const Duration(seconds: 1));
        expect(app.choice('shared_preferences', ''), contains('a friend from before'));
        unawaited(SharedChoices.rest());
        async.flushMicrotasks();
        app.set('acct_address', 'someone');
        async.elapse(const Duration(hours: 1));
        expect(jsonDecode(app.choice('shared_preferences', '{}')), containsPair('who', 'me'));
        bool? read;
        Me.instance.readShared!().then((r) => read = r);
        async.flushMicrotasks();
        expect(read, isFalse, reason: 'and the relay is told nothing of how this account is listed');
      }));

  test('what the app did by itself is known here and told to no other device', () {
    final app = AppState();
    final left = Standings('left')..load(app, const []);
    left
      ..left('mine', at: 5)
      ..left('put out', at: 6, mine: false);
    expect(left.said, {'mine': 5});
    expect(left.leftSince('put out', 6), isTrue);
    expect((Standings('left')..load(app, const ['before'])).said, {'mine': 5}, reason: 'nor one left before times were kept');
  });
}
