// Plugin sync across an Uplink account's devices (GMFB-9, lib/plugins/plugin_sync.dart): devices that each have their own
// plugins and meet only in the account's sealed blob on the relay. How two lists are joined is tested with the core
// (native/core/src/sign_ins).
import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/plugins/plugin_sync.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/plugins/translate.dart';

import '../support/plugin_device.dart';
import '../support/shared_record.dart';

/// The lines of the account's list.
Map<String, Object?> _lines(FakeRecord relay) => ((relay.blob['plugins'] as Map?)?['list'] as Map? ?? const {}).cast();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  void sync(FakeAsync async, List<PluginDevice> devices) {
    for (final d in devices) {
      unawaited(d.sync());
      async.elapse(const Duration(seconds: 1));
    }
  }

  /// Two devices that begin alike.
  List<PluginDevice> two(FakeRecord relay, void Function(PluginDevice it) set) => List.generate(2, (_) {
    final it = PluginDevice(relay);
    set(it);
    return it..open();
  });

  recordTest('the profiler, which older apps told of, stays as it is on each device', (async, relay) {
    relay.blob = {
      'v': 1,
      'plugins': {
        'v': 1,
        'list': {'performance': {'on': true, 'at': 100}},
      },
    };
    final a = PluginDevice(relay)
      ..plugins.addAll({'performance': false, 'translate': false})
      ..explicit.addAll(['performance', 'translate'])
      ..open();
    sync(async, [a]);
    expect(a.plugins['performance'], isFalse);
    a.press('performance', true);
    sync(async, [a]);
    expect(_lines(relay).keys, ['performance', 'translate']);
    expect(_lines(relay)['performance'], {'on': true, 'at': 100});
  });

  recordTest('on: built-ins switched on, a network started to offer its sign-in, a pack fetched from the Marketplace', (async, relay) {
    final a = PluginDevice(relay)
      ..plugins.addAll({'translate': false, 'netwhatsapp': false})
      ..networks.add('netwhatsapp')
      ..open();
    sync(async, [a]);
    a
      ..press('translate', true)
      ..press('netwhatsapp', true)
      ..has('xweather', '1.2.0')
      ..press('xweather', true, version: '1.2.0');
    sync(async, [a]);
    final told = _lines(relay);

    final b = PluginDevice(relay)
      ..plugins.addAll({'translate': false, 'netwhatsapp': false})
      ..networks.add('netwhatsapp')
      ..listings['weather'] = '1.3.0'
      ..open();
    sync(async, [b]);
    expect(b.plugins, {'translate': true, 'netwhatsapp': true, 'xweather': true});
    expect(b.signedIn, isEmpty, reason: 'never a session: only switched on, to offer its sign-in');
    expect(b.fetched, ['weather@1.3.0'], reason: 'the listing\'s version, as new as the one synced or newer');
    expect(b.saidOn('translate'), isTrue);

    // What B applied isn't a change of B's own: the list stands as A wrote it, nothing newer.
    sync(async, [b]);
    expect(_lines(relay), told);
  });

  recordTest('a pack whose listing isn\'t here yet waits, and is added once it is', (async, relay) {
    sync(async, [PluginDevice(relay)..has('xweather', '1.2.0')..open()]);
    final b = PluginDevice(relay)..open();
    sync(async, [b]);
    expect(b.fetched, isEmpty);
    b.listings['weather'] = '1.1.0';
    async.elapse(const Duration(minutes: 3));
    expect(b.fetched, isEmpty, reason: 'an older listing than the version synced is not taken');
    b.listings['weather'] = '1.2.0';
    async.elapse(const Duration(minutes: 10));
    expect(b.fetched, ['weather@1.2.0'], reason: 'and once');
  });

  recordTest('an iPhone (no packs) gives up on a pack quietly', (async, relay) {
    sync(async, [PluginDevice(relay)..has('xweather', '1.2.0')..open()]);
    final phone = PluginDevice(relay, packsAllowed: false)..open();
    sync(async, [phone]);
    expect(phone.fetched, isEmpty);
    expect((jsonDecode(phone.app.choice(PluginSync.stateKey, '')) as Map)['applied'], contains('xweather'));
  });

  recordTest('off: switched off where the person switched it off, but a network signed in here stays signed in', (async, relay) {
    final [a, b] = two(relay, (it) => it
      ..plugins.addAll({'translate': true, 'netmatrix': true, 'netteams': true})
      ..networks.addAll({'netmatrix', 'netteams'})
      ..explicit.add('translate'));
    b.signedIn.add('netmatrix');
    sync(async, [a, b]);
    expect(b.turns, isEmpty, reason: 'both devices had the same: nothing to do');
    a
      ..press('translate', false)
      ..press('netmatrix', false)
      ..press('netteams', false);
    sync(async, [a, b]);
    expect(b.plugins['translate'], isFalse);
    expect(b.plugins['netteams'], isFalse, reason: 'not signed in here: switched off');
    expect(b.plugins['netmatrix'], isTrue, reason: 'signed in here: sync never ends a session');
  });

  recordTest('a plugin no line names is left alone; a default is never pushed onto another device', (async, relay) {
    final a = PluginDevice(relay)..plugins['spam'] = true; // on by default, never switched
    sync(async, [a..open()]);
    final b = PluginDevice(relay)
      ..plugins['spam'] = false
      ..explicit.add('spam') // switched off by hand on B
      ..open();
    sync(async, [b]);
    expect(b.plugins['spam'], isFalse, reason: 'A\'s default isn\'t a choice');
    sync(async, [a]);
    expect(a.plugins['spam'], isFalse, reason: 'B\'s explicit off is the person\'s choice, and syncs as off');
  });

  recordTest('first syncs join what each device had: on beats off when both were chosen before syncing', (async, relay) {
    final [a, b] = two(relay, (it) => it.explicit.add('translate'));
    a.plugins['translate'] = false;
    b.plugins['translate'] = true;
    sync(async, [a, b, a]);
    expect((a.plugins['translate'], b.plugins['translate']), (true, true));
  });

  recordTest('switching back afterwards is not undone, though the clock of the device it was done on is behind', (async, relay) {
    final [a, b] = two(relay, (it) => it.plugins['translate'] = false);
    sync(async, [a, b]);
    a.press('translate', true);
    sync(async, [a]);
    // As one whose clock is a day ahead would have written it.
    final whole = relay.blob, line = ((whole['plugins'] as Map)['list'] as Map)['translate'] as Map;
    line['at'] = (line['at'] as int) + const Duration(days: 1).inMilliseconds;
    relay.blob = whole;
    sync(async, [b]);
    expect(b.plugins['translate'], isTrue);
    b.press('translate', false);
    sync(async, [b, a, b]);
    expect((a.plugins['translate'], b.plugins['translate']), (false, false));
  });

  recordTest('switched while sync was off: told once it is on again, whatever the list said before', (async, relay) {
    final [a, b] = two(relay, (it) => it.plugins['spam'] = true);
    a.press('spam', true);
    sync(async, [a, b]);
    a.setEnabled(false);
    async.flushMicrotasks();
    expect(a.enabled, isFalse);
    a.press('spam', false);
    async.elapse(const Duration(seconds: 1));
    a.setEnabled(true);
    async.flushMicrotasks();
    sync(async, [a, b]);
    expect((a.plugins['spam'], b.plugins['spam']), (false, false));
  });

  recordTest('nothing happens without an account, or with sync switched off', (async, relay) {
    final a = PluginDevice(relay, account: '')
      ..plugins['translate'] = true
      ..explicit.add('translate')
      ..open();
    final b = PluginDevice(relay, had: {PluginSync.onKey: 'off'})..open();
    b.press('translate', true);
    sync(async, [a, b]);
    expect(relay.writes, 0);
    expect(b.app.choice(PluginSync.stateKey, ''), '', reason: 'switched off, nothing is even noted');
  });

  recordTest('a blob that can\'t be read is never written over', (async, relay) {
    relay.put('blob', 'bm90IHNlYWxlZCB3aXRoIHRoZSBhY2NvdW50J3Mga2V5IGF0IGFsbCwgYnV0IGxvbmcgZW5vdWdo');
    final a = PluginDevice(relay)..open();
    a.press('translate', true);
    sync(async, [a]);
    expect(relay.writes, 0);
  });

  recordTest('a list kept for another account is not carried into this one', (async, relay) {
    final a = PluginDevice(relay)..plugins['translate'] = true;
    a
      ..open()
      ..press('translate', true);
    sync(async, [a]);
    expect(_lines(relay), contains('translate'));

    final other = FakeRecord();
    final moved = PluginDevice(other, account: 'acct-2', had: {PluginSync.stateKey: a.app.choice(PluginSync.stateKey, '')})
      ..plugins['translate'] = false
      ..open();
    sync(async, [moved]);
    expect(_lines(other), isEmpty, reason: 'acct-1\'s line stays acct-1\'s');
  });

  recordTest('a sync writes only where the list changed, and leaves the sign-ins beside it as they are', (async, relay) {
    const signIns = {'messenger': {'cookies': {'c_user': '1'}, 'at': 3}};
    relay.blob = {'v': 1, 'entries': signIns, 'later': 2};
    final a = PluginDevice(relay)..plugins['translate'] = true;
    a
      ..open()
      ..press('translate', true);
    sync(async, [a]);
    expect(relay.writes, 1);
    expect(relay.blob, allOf(containsPair('entries', signIns), containsPair('later', 2)));
    sync(async, [a]);
    expect(relay.writes, 1, reason: 'nothing new: nothing written');
  });

  test('a switch moved through the registry is the person\'s', () async {
    final sync = PluginSync()..start(AppState()..keep('acct_address', 'acct-1'));
    addTearDown(() => PluginRegistry.switched = null);
    PluginRegistry([const TranslatePlugin()]).setOn(const TranslatePlugin(), MemoryStore(), true);
    await pumpEventQueue();
    expect((sync.saidOn('translate'), sync.saidOn('spam')), (true, false));
  });
}
