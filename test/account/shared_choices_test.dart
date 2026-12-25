// What a person arranged, the same on every device of the account (lib/account/shared_choices.dart): devices that each
// keep their own copy and meet only in one record, as they do on the relay.
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/shared_choices.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/plugins/portable_sync.dart' show PortableDocument;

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

  List<SharedPart> get parts => [
        SharedValues('look', app, {'theme': (v) => const {'dark', 'light'}.contains(v), 'sounds': (v) => v == 'on' || v == 'off'}),
        SharedNames('followed', names: () => list, put: (n, on) => on ? list.add(n) : list.remove(n)),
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
}
