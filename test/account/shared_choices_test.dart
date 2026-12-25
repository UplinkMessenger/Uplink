// What a person arranged, the same on every device of the account (lib/account/shared_choices.dart): devices that each
// keep their own copy and meet only in one record, as they do on the relay.
import 'dart:convert';
import 'dart:io' show sleep;

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/own_things.dart';
import 'package:ghost_messaging/account/shared_choices.dart';
import 'package:ghost_messaging/account/standings.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/me/me.dart' show AppMeStore, Me;
import 'package:ghost_messaging/plugins/portable_sync.dart' show PortableDocument, PortableTopic;

import '../support/shared_record.dart';

class _Device {
  _Device(this.relay, this.name, {String account = 'me', Map<String, String> had = const {}, Set<String> listed = const {}}) {
    app.keep('acct_address', account);
    had.forEach(app.keep);
    list.addAll(listed);
    open();
  }
  final FakeRecord relay;
  final String name;
  final app = AppState();
  final list = <String>{};
  late SharedChoices shared;

  /// The list as it was kept can't be read.
  bool damaged = false;

  List<SharedPart> get parts => [
        SharedValues('look', app, {'theme': (v) => const {'dark', 'light'}.contains(v), 'sounds': (v) => v == 'on' || v == 'off'}),
        SharedNames('followed', names: () => list, put: (n, on) => on ? list.add(n) : list.remove(n), isDamaged: () => damaged),
        SharedPrefixed('long', app, const {'note:'}, allowed: (_, _) => true),
      ];

  void open() => shared = SharedChoices(app, parts, port: FakeRecordPort(relay), device: name)..start();

  /// Closed and opened again: what the app kept is all there is.
  void reopen() {
    shared.dispose();
    open();
  }

  void change(void Function() what) {
    what();
    shared.touched();
  }
}

/// The clock the devices go by is the real one: a moment on.
void _later() => sleep(const Duration(milliseconds: 3));

/// Marks on conversations, as lib/account/shared_parts.dart has them: on or off, each with when.
class _Marks extends SharedStanding {
  _Marks(this.said);
  final Map<String, int> said;
  @override
  String get id => 'marks';
  @override
  Map<String, Object?> read() => {for (final e in said.entries) e.key: {'at': e.value.abs(), 'on': e.value > 0}};
  @override
  void apply(Map<String, Object?> lines) {
    for (final e in lines.entries) {
      if (e.value case {'at': final int at, 'on': final bool on}) said[e.key] = on ? at : -at;
    }
  }
}

/// Things with a value each, which a person can take away.
class _Groups extends SharedPart {
  _Groups(this.lines);
  final Map<String, Object?> lines;
  @override
  String get id => 'groups';
  @override
  Map<String, Object?> read() => {...lines};
  @override
  void apply(Map<String, Object?> now) => lines
    ..clear()
    ..addAll(now);
}

void _pass(FakeAsync async, List<_Device> devices) => passRecord(async, [for (final d in devices) d.shared]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null));

  void run(void Function(FakeAsync async, FakeRecord relay) body) => fakeAsync((async) => body(async, FakeRecord()));

  test('two devices that never met join their lists, and neither loses anything', () => run((async, relay) {
        final phone = _Device(relay, 'p', listed: {'a', 'b'}), laptop = _Device(relay, 'l', listed: {'b', 'c'});
        _pass(async, [phone, laptop]);
        expect(phone.list, {'a', 'b', 'c'});
        expect(laptop.list, {'a', 'b', 'c'});
      }));

  test('what is taken away goes on every device, and can be put back', () => run((async, relay) {
        final phone = _Device(relay, 'p', listed: {'a'}), laptop = _Device(relay, 'l');
        _pass(async, [phone, laptop]);
        expect(laptop.list, {'a'});
        laptop.change(() => laptop.list.remove('a'));
        _pass(async, [phone, laptop]);
        expect(phone.list, isEmpty);
        phone.change(() => phone.list.add('a'));
        _pass(async, [phone, laptop]);
        expect(phone.list, {'a'});
        expect(laptop.list, {'a'});
      }));

  test('a device that was away does not undo what was done since', () => run((async, relay) {
        final phone = _Device(relay, 'p', listed: {'a'}), laptop = _Device(relay, 'l', had: {'theme': 'dark'});
        _pass(async, [phone, laptop]);
        phone.shared.dispose();
        laptop.change(() {
          laptop.list
            ..remove('a')
            ..add('new');
          laptop.app.set('theme', 'light');
        });
        _pass(async, [laptop]);
        phone.open();
        _pass(async, [phone, laptop]);
        for (final d in [phone, laptop]) {
          expect(d.list, {'new'});
          expect(d.app.choice('theme', ''), 'light');
        }
      }));

  test('what was changed with no relay goes once there is one, from both', () => run((async, relay) {
        final phone = _Device(relay, 'p'), laptop = _Device(relay, 'l');
        _pass(async, [phone, laptop]);
        relay.up = false;
        phone.change(() => phone.list.add('on the train'));
        laptop.change(() => laptop.list.add('at home'));
        _pass(async, [phone, laptop]);
        phone.reopen();
        relay.up = true;
        _pass(async, [phone, laptop]);
        expect(phone.list, {'on the train', 'at home'});
        expect(laptop.list, {'on the train', 'at home'});
      }));

  test('a device keeps its own look as it joins, takes what it had no word on, and a choice made later is on both', () => run((async, relay) {
        final laptop = _Device(relay, 'l', had: {'theme': 'dark'});
        _pass(async, [laptop]);
        final phone = _Device(relay, 'p', had: {'theme': 'light', 'sounds': 'off'});
        _pass(async, [phone, laptop]);
        expect(phone.app.choice('theme', ''), 'light', reason: 'nothing changes by itself the day they begin to share');
        expect(laptop.app.choice('theme', ''), 'dark');
        expect(laptop.app.choice('sounds', ''), 'off', reason: 'what the account had no word on is added');
        laptop.app.set('sounds', 'on');
        laptop.app.set('theme', 'light');
        phone.app.set('theme', 'dark');
        _pass(async, [phone]);
        _pass(async, [phone, laptop]);
        expect(phone.app.choice('theme', ''), laptop.app.choice('theme', ''));
        phone.app.set('theme', 'light');
        _pass(async, [phone, laptop]);
        expect(laptop.app.choice('theme', ''), 'light');
        // A third, signed in to for the first time, has the account's.
        final tablet = _Device(relay, 't');
        _pass(async, [tablet]);
        expect(tablet.app.choice('theme', ''), 'light');
        expect(tablet.app.choice('sounds', ''), 'on');
      }));

  test('two writing at once both get in', () => run((async, relay) {
        final phone = _Device(relay, 'p'), laptop = _Device(relay, 'l');
        _pass(async, [phone, laptop]);
        laptop.change(() => laptop.list.add('laptop'));
        phone.change(() => phone.list.add('phone'));
        relay.between = () => laptop.shared.sync();
        _pass(async, [phone, laptop]);
        expect(phone.list, {'laptop', 'phone'});
        expect(laptop.list, {'laptop', 'phone'});
        expect(phone.shared.problem, isNull);
      }));

  test('once they agree nothing more is written', () => run((async, relay) {
        final phone = _Device(relay, 'p', listed: {'a'}), laptop = _Device(relay, 'l', listed: {'b'}, had: {'theme': 'dark'});
        _pass(async, [phone, laptop]);
        _pass(async, [phone, laptop]);
        final before = relay.writes;
        async.elapse(const Duration(hours: 3));
        expect(relay.writes, before);
      }));

  test('the plugin preferences in the same record are left as they were', () => run((async, relay) {
        relay.value = {'v': 1, 'items': {'plugin_quiet_hours': {'n': 4, 'd': 'x', 'value': 'on'}}, 'later': true};
        final phone = _Device(relay, 'p', listed: {'a'});
        _pass(async, [phone]);
        expect((relay.value['items'] as Map)['plugin_quiet_hours'], {'n': 4, 'd': 'x', 'value': 'on'});
        expect(relay.value['later'], true);
        expect(phone.app.choice('plugin_quiet_hours', ''), isEmpty);
        // And an Uplink from before, with the preferences switched on, writes these lines back as it found them.
        final before = PortableDocument.restore('')..merge(relay.value);
        before.edit('plugin_quiet_hours', 'off', 'x');
        relay.value = before.merge(relay.value);
        relay.revision++;
        final laptop = _Device(relay, 'l');
        _pass(async, [phone, laptop]);
        expect(laptop.list, {'a'});
      }));

  test('another account signed in to here neither gets the first one\'s lists nor counts as taking them away', () => run((async, relay) {
        final other = FakeRecord();
        final phone = _Device(relay, 'p', listed: {'a', 'b'}, had: {'theme': 'dark'}), laptop = _Device(relay, 'l');
        _pass(async, [phone, laptop]);
        // Signed out, one thing let go of with it and one left behind, and another account signed in.
        phone.app.set('acct_address', '');
        async.elapse(const Duration(seconds: 1));
        phone.list.remove('a');
        phone.shared.dispose();
        phone.app.set('acct_address', 'someone');
        final second = SharedChoices(phone.app, phone.parts, port: FakeRecordPort(other), device: 'p')..start();
        _pass(async, [laptop]);
        expect(laptop.list, {'a', 'b'});
        expect((other.value['items'] as Map?)?.keys ?? const [], ['own:look:theme'], reason: 'how the app looks is this device\'s to give; whom they talk to is not');
        second.dispose();
      }));

  test('signed out and in again, with its lists emptied between, a device takes nothing away from the others', () => run((async, relay) {
        final phone = _Device(relay, 'p', listed: {'a', 'b'}), laptop = _Device(relay, 'l');
        _pass(async, [phone, laptop]);
        phone.app.set('acct_address', '');
        phone.list.clear();
        async.elapse(const Duration(seconds: 1));
        phone.app.set('acct_address', 'me');
        _pass(async, [phone, laptop]);
        expect(laptop.list, {'a', 'b'});
        expect(phone.list, {'a', 'b'});
        // And where the app was closed as it was signed out.
        phone.shared.dispose();
        phone.app.set('acct_address', '');
        phone.list.clear();
        phone.open();
        async.elapse(const Duration(seconds: 1));
        phone.shared.dispose();
        phone.app.set('acct_address', 'me');
        phone.open();
        _pass(async, [phone, laptop]);
        expect(laptop.list, {'a', 'b'});
      }));

  test('a value nobody could have chosen is not taken', () => run((async, relay) {
        relay.value = {'v': 1, 'items': {'own:look:theme': {'n': 9, 'd': 'x', 'value': 'mauve'}, 'own:look:acct_address': {'n': 9, 'd': 'x', 'value': 'evil'}, 'own:look:sounds': {'n': 'no'}}};
        final phone = _Device(relay, 'p', had: {'theme': 'dark'});
        _pass(async, [phone]);
        expect(phone.app.choice('theme', ''), 'dark');
        expect(phone.app.choice('acct_address', ''), 'me');
      }));

  test('a record that grows too big lets go of the oldest it remembers as taken away', () => run((async, relay) {
        final phone = _Device(relay, 'p');
        _pass(async, [phone]);
        final many = {for (var i = 0; i < 900; i++) 'a-chat-with-quite-a-long-name-of-its-own-$i'};
        phone.change(() => phone.list.addAll(many.take(450)));
        _pass(async, [phone]);
        phone.change(() => phone.list.clear());
        _pass(async, [phone]);
        phone.change(() => phone.list.addAll(many.skip(450)));
        _pass(async, [phone]);
        expect(phone.shared.problem, isNull);
        final laptop = _Device(relay, 'l');
        _pass(async, [phone, laptop]);
        expect(laptop.list, many.skip(450).toSet());
        expect(utf8.encode(jsonEncode(relay.value)).length, lessThanOrEqualTo(SharedChoices.mostKept));
      }));

  test('a change made months ago on a device closed before it was sent gives way to one made since, however often it was changed', () => run((async, relay) {
        final phone = _Device(relay, 'a'), laptop = _Device(relay, 'z', listed: {'x'}, had: {'theme': 'dark'});
        _pass(async, [phone, laptop]);
        relay.up = false;
        for (final (theme, on) in [('light', false), ('dark', true), ('light', false)]) {
          laptop.change(() {
            laptop.app.set('theme', theme);
            on ? laptop.list.add('x') : laptop.list.remove('x');
          });
          async.elapse(const Duration(seconds: 3));
        }
        laptop.shared.dispose();
        _later();
        relay.up = true;
        phone.app.set('theme', 'light');
        _pass(async, [phone]);
        phone.change(() {
          phone.app.set('theme', 'dark');
          phone.list
            ..remove('x')
            ..add('y');
        });
        _pass(async, [phone]);
        phone.change(() => phone.list.add('x'));
        _pass(async, [phone]);
        laptop.open();
        _pass(async, [laptop, phone]);
        for (final d in [phone, laptop]) {
          expect(d.app.choice('theme', ''), 'dark');
          expect(d.list, {'x', 'y'});
        }
      }));

  test('one made with no network after the others\' stands over them, however many those were', () => run((async, relay) {
        final phone = _Device(relay, 'z', had: {'theme': 'dark'}), laptop = _Device(relay, 'a');
        _pass(async, [phone, laptop]);
        laptop.shared.dispose();
        for (final theme in ['light', 'dark', 'light', 'dark']) {
          phone.app.set('theme', theme);
          _pass(async, [phone]);
        }
        _later();
        relay.up = false;
        laptop.open();
        async.elapse(const Duration(seconds: 1));
        laptop.app.set('theme', 'light');
        async.elapse(const Duration(seconds: 1));
        laptop.reopen();
        relay.up = true;
        _pass(async, [laptop, phone]);
        expect(phone.app.choice('theme', ''), 'light');
        expect(laptop.app.choice('theme', ''), 'light');
        // And one made knowing of the other stands over it, though this device's clock were behind.
        (relay.value['items'] as Map)['own:look:theme']['at'] = DateTime.now().add(const Duration(days: 400)).millisecondsSinceEpoch;
        relay.revision++;
        _pass(async, [phone, laptop]);
        phone.app.set('theme', 'dark');
        _pass(async, [phone, laptop]);
        expect(laptop.app.choice('theme', ''), 'dark');
      }));

  test('the second account on a device is not given the first one\'s things by signing out and in again', () => run((async, relay) {
        final other = FakeRecord();
        final phone = _Device(relay, 'p', listed: {'a'});
        _pass(async, [phone]);
        void account(String to, FakeRecord record) {
          phone.app.set('acct_address', '');
          async.elapse(const Duration(seconds: 1));
          phone.shared.dispose();
          phone.app.set('acct_address', to);
          phone.shared = SharedChoices(phone.app, phone.parts, port: FakeRecordPort(record), device: 'p')..start();
          _pass(async, [phone]);
        }

        account('someone', other);
        account('someone', other);
        expect(other.lines, isEmpty);
        phone.change(() => phone.list.add('theirs'));
        _pass(async, [phone]);
        expect(other.lines.keys, ['own:followed:theirs']);
      }));

  test('nor where an Uplink from before this signed the first one out', () => run((async, relay) {
        final phone = _Device(relay, 'p', account: '', listed: {'a'});
        phone.app.keep(Me.keptNotFor, 'who it was');
        expect(OwnThings.turnTo(AppMeStore(phone.app), 'me', identity: 'who it is'), isTrue);
        phone.app.set('acct_address', 'me');
        _pass(async, [phone]);
        expect(relay.lines, isEmpty);
        // The same person back in the same account: theirs.
        final back = _Device(relay, 'b', account: '', listed: {'b'});
        back.app.keep(Me.keptNotFor, 'me');
        expect(OwnThings.turnTo(AppMeStore(back.app), 'me', identity: 'me'), isFalse);
        back.app.set('acct_address', 'me');
        _pass(async, [back]);
        expect(relay.lines.keys, ['own:followed:b']);
      }));

  test('started over with new keys, a device takes what is here into the new account\'s record', () => run((async, relay) {
        final next = FakeRecord();
        final phone = _Device(relay, 'p', listed: {'a'}, had: {'theme': 'dark'});
        _pass(async, [phone]);
        SharedChoices.moved(AppMeStore(phone.app), 'someone else', 'nobody');
        SharedChoices.moved(AppMeStore(phone.app), 'me', 'me again');
        phone.shared.dispose();
        phone.app.set('acct_address', 'me again');
        phone.shared = SharedChoices(phone.app, phone.parts, port: FakeRecordPort(next), device: 'p')..start();
        _pass(async, [phone]);
        expect(next.lines, {'own:look:theme': 'dark', 'own:followed:a': true});
      }));

  test('a list that can\'t be read back takes nothing away from the others, and has the account\'s again', () => run((async, relay) {
        final phone = _Device(relay, 'p', listed: {'a', 'b'}), laptop = _Device(relay, 'l');
        _pass(async, [phone, laptop]);
        phone.shared.dispose();
        phone.list.clear();
        phone.damaged = true;
        relay.up = false;
        phone.open();
        // Something new put in it before the relay is heard.
        phone.change(() => phone.list.add('c'));
        async.elapse(const Duration(seconds: 3));
        relay.up = true;
        _pass(async, [phone, laptop]);
        expect(phone.list, {'a', 'b', 'c'});
        expect(laptop.list, {'a', 'b', 'c'});
        phone.change(() => phone.list.remove('a'));
        _pass(async, [phone, laptop]);
        expect(laptop.list, {'b', 'c'}, reason: 'and from then on as any other');
      }));

  test('with more than there is room for, what is in the record stays, what fits goes, and the devices don\'t take turns', () => run((async, relay) {
        String name(String of, int i) => '$of-chat-with-quite-a-long-name-of-its-own-$i';
        final phone = _Device(relay, 'p', listed: {for (var i = 0; i < 700; i++) name('p', i)}), laptop = _Device(relay, 'l', listed: {for (var i = 0; i < 700; i++) name('l', i)});
        _pass(async, [phone, laptop]);
        expect([phone.shared.problem, laptop.shared.problem], [null, null]);
        expect(phone.shared.leftOut + laptop.shared.leftOut, greaterThan(0));
        expect(utf8.encode(jsonEncode(relay.value)).length, lessThanOrEqualTo(SharedChoices.mostKept));
        final before = relay.writes;
        async.elapse(const Duration(hours: 1));
        expect(relay.writes, before);
        expect(laptop.list, containsAll([for (var i = 0; i < 700; i++) name('p', i)]), reason: 'what was in it stays');
        expect(laptop.list, contains(name('l', 699)), reason: 'and what doesn\'t fit is still on its own device');
        // The rest goes on being shared, and what was left out goes once there is room.
        phone.app.set('theme', 'light');
        _pass(async, [phone, laptop]);
        expect(laptop.app.choice('theme', ''), 'light');
        phone.change(() => phone.list.removeWhere((n) => n.startsWith('p-')));
        _pass(async, [phone, laptop]);
        _pass(async, [phone, laptop]);
        expect(phone.list, containsAll([for (var i = 0; i < 700; i++) name('l', i)]));
        expect(laptop.shared.leftOut, 0);
      }));

  test('marks that say only that nothing is on go first', () => run((async, relay) {
        final app = AppState()..keep('acct_address', 'me');
        final marks = _Marks({for (var i = 0; i < 1500; i++) 'muted:@somebody-with-a-name-$i': i.isEven ? i + 1 : -(i + 1)});
        final shared = SharedChoices(app, [marks], port: FakeRecordPort(relay), device: 'p')..start();
        _pass(async, []);
        shared.dispose();
        expect(shared.problem, isNull);
        expect(relay.lines.values.where((v) => (v as Map)['on'] == true), hasLength(750));
        expect(shared.leftOut, 0);
      }));

  test('a text that grows too long to share stays as it is here, and is shared again once it is shorter', () => run((async, relay) {
        final phone = _Device(relay, 'p', had: {'note:a': 'short'}), laptop = _Device(relay, 'l');
        _pass(async, [phone, laptop]);
        final long = 'x' * (SharedChoices.mostLine + 1);
        phone.app.set('note:a', long);
        _pass(async, [phone, laptop]);
        async.elapse(const Duration(minutes: 11));
        expect(phone.app.choice('note:a', ''), long);
        expect(laptop.app.choice('note:a', ''), 'short');
        phone.app.set('note:a', 'shorter');
        _pass(async, [phone, laptop]);
        expect(laptop.app.choice('note:a', ''), 'shorter');
      }));

  test('nor is one of a list taken for removed as it grows too long', () => run((async, relay) {
        final app = AppState()..keep('acct_address', 'me'), groups = _Groups({'a': 'one', 'b': 'two'});
        final shared = SharedChoices(app, [groups], port: FakeRecordPort(relay), device: 'p')..start();
        _pass(async, []);
        groups.lines['a'] = 'x' * (SharedChoices.mostLine + 1);
        groups.lines.remove('b');
        shared.touched();
        _pass(async, []);
        shared.dispose();
        expect(relay.lines, {'own:groups:a': 'one', 'own:groups:b': null});
        expect(groups.lines['a'], hasLength(SharedChoices.mostLine + 1));
      }));

  test('a line of a later version is written back as it was found', () => run((async, relay) {
        const later = {'own:followed:z': {'was': 1}, 'own:next:thing': {'n': 'two', 'd': 'x', 'value': 1}};
        relay.value = {'v': 1, 'items': {...later}};
        final phone = _Device(relay, 'p', listed: {'a'});
        _pass(async, [phone]);
        final items = relay.value['items'] as Map;
        expect({for (final k in later.keys) k: items[k]}, later);
        expect(items.keys, contains('own:followed:a'));
      }));

  test('the preferences\' own copy of the record keeps none of these lines', () {
    final d = PortableDocument()
      ..edit('plugin_quiet_hours', 'on', 'x')
      ..edit('own:friends:someone', {'at': 1}, 'x');
    expect(d.local(withOwn: false), isNot(contains('own:')));
    expect(PortableDocument.restore(d.local(withOwn: false)).value('plugin_quiet_hours'), 'on');
    expect(PortableDocument.restore(d.local()).value('own:friends:someone'), {'at': 1});
  });

  test('from another account signed in to until the app has started again, nothing is looked at or sent', () => fakeAsync((async) {
        addTearDown(SharedChoices.stopApp);
        final app = AppState()..keep('acct_address', 'me');
        final list = {'a friend from before'};
        SharedChoices.startApp(app, {PortableTopic.preferences: [SharedNames('followed', names: () => list, put: (_, _) {})]});
        SharedChoices.changed();
        async.elapse(const Duration(seconds: 1));
        expect(app.choice('shared_preferences', ''), contains('a friend from before'));
        SharedChoices.rest();
        app.set('acct_address', 'someone');
        SharedChoices.changed();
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
