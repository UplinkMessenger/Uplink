// What a person arranged, the same on every device of the account (lib/account/shared_choices.dart): devices that each
// keep their own copy and meet only in one record, as they do on the relay.
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/shared_choices.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/me/me.dart' show MeError;
import 'package:ghost_messaging/plugins/portable_sync.dart' show Fields, PortableDocument;

/// The account's record on the relay, which takes a write only over the copy the writer read.
class _Relay {
  Fields value = {};
  int revision = 0, writes = 0;
  bool up = true;

  /// Told between a device's read and its write, once: another device getting in first.
  void Function()? between;
}

class _Port implements SharedChoicesPort {
  _Port(this.relay);
  final _Relay relay;
  @override
  Future<bool> ready() async => relay.up;
  @override
  Future<({String revision, String epoch, Fields value})> read() async {
    final said = (revision: '${relay.revision}', epoch: 'e', value: (jsonDecode(jsonEncode(relay.value)) as Map).cast<String, Object?>());
    final first = relay.between;
    relay.between = null;
    first?.call();
    return said;
  }

  @override
  Future<void> write(String revision, Fields value) async {
    if (!relay.up) throw MeError('away');
    if (revision != '${relay.revision}') throw MeError('changed', code: 'conflict');
    relay.value = (jsonDecode(jsonEncode(value)) as Map).cast<String, Object?>();
    relay.revision++;
    relay.writes++;
  }
}

class _Device {
  _Device(this.relay, this.name, {String account = 'me', Map<String, String> had = const {}, Set<String> listed = const {}}) {
    app.keep('acct_address', account);
    had.forEach(app.keep);
    list.addAll(listed);
    open();
  }
  final _Relay relay;
  final String name;
  final app = AppState();
  final list = <String>{};
  late SharedChoices shared;

  List<SharedPart> get parts => [
        SharedValues('look', app, {'theme': (v) => const {'dark', 'light'}.contains(v), 'sounds': (v) => v == 'on' || v == 'off'}),
        SharedNames('followed', names: () => list, put: (n, on) => on ? list.add(n) : list.remove(n)),
      ];

  void open() => shared = SharedChoices(app, parts, port: _Port(relay), device: name)..start();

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

/// Long enough for a change to go, and for every device to look once after it.
void _pass(FakeAsync async, List<_Device> devices) {
  async.elapse(const Duration(seconds: 5));
  for (var i = 0; i < 2; i++) {
    for (final d in devices) {
      d.shared.soon();
      async.elapse(const Duration(seconds: 1));
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null));

  void run(void Function(FakeAsync async, _Relay relay) body) => fakeAsync((async) => body(async, _Relay()));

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

  test('the account\'s choice is taken by a device that joins it, and a choice made later wins', () => run((async, relay) {
        final laptop = _Device(relay, 'l', had: {'theme': 'dark'});
        _pass(async, [laptop]);
        final phone = _Device(relay, 'p', had: {'theme': 'light', 'sounds': 'off'});
        _pass(async, [phone, laptop]);
        expect(phone.app.choice('theme', ''), 'dark');
        expect(laptop.app.choice('sounds', ''), 'off', reason: 'what the account had no word on is added');
        phone.app.set('theme', 'light');
        _pass(async, [phone, laptop]);
        expect(laptop.app.choice('theme', ''), 'light');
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

  test('another account signed in to here neither gets the first one\'s changes nor counts as taking them away', () => run((async, relay) {
        final other = _Relay();
        final phone = _Device(relay, 'p', listed: {'a'}), laptop = _Device(relay, 'l');
        _pass(async, [phone, laptop]);
        phone.shared.dispose();
        // Signed out, the list let go of, and another account signed in.
        phone.list.clear();
        phone.app.keep('acct_address', 'someone');
        final second = SharedChoices(phone.app, phone.parts, port: _Port(other), device: 'p')..start();
        _pass(async, [laptop]);
        expect(laptop.list, {'a'});
        expect((other.value['items'] as Map?)?.keys ?? const [], isEmpty);
        second.dispose();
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
