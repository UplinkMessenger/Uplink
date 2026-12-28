import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app/searches.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/plugins/catalog.dart';
import 'package:ghost_messaging/plugins/networks.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/store_build.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../inbox/inbox_screens_test.dart' show FakeNetwork;
import '../support/list_harness.dart';
import '../support/startup_choices.dart';

class _Network extends FakeNetwork {
  _Network(String name, {super.official}) : super(name, name, const [], const {});
  @override
  InboxState state = InboxState.unavailable;
  @override
  bool soon = false;
  @override
  double? fetching;
}

class _Card extends GhostPlugin {
  @override
  String get id => 'sample';
  @override
  String get name => 'Sample';
  @override
  String get description => 'Test plugin';
  @override
  final scopes = {PluginScope.circle};
}

void main() {
  testWidgets('a saved local search survives attaching the account and relay later', (tester) async {
    ListPhone(const []).install();
    final app = StartupChoices();
    final searches = Searches.of(app);
    void listen() {}
    searches.addListener(listen);
    try {
      final device = AppCore.beforeStart(app);
      await device.running.settled;
      expect(app.starts, 0);
      expect(searches.seat, same(device));
      const spec = (text: 'ticket', filters: <core.SearchFilter>[], kind: core.SearchKind.all, deep: false, scope: null);
      expect(await searches.core.searchSave('Follow up', spec), core.SearchNamed.saved);
      await device.running.settled;
      expect(searches.named('Follow up')?.spec.text, 'ticket');
      expect(AppCore.of(app), same(device));
      await device.running.settled;
      expect(app.starts, 1);
      expect(Searches.of(app), same(searches));
      expect(searches.named('Follow up')?.spec.text, 'ticket');
      expect(app.withPrefix('local_search_v1_'), isNotEmpty);
    } finally {
      searches.removeListener(listen);
      await searches.core.settled;
      await searches.seat.end();
    }
  });

  testWidgets('flags follow silent writes, fallbacks and device policies', (tester) async {
    ListPhone(const []).install();
    final app = AppState();
    addTearDown(() => StoreBuild.testAs(null));
    expect(app.flag('sample'), isTrue);
    expect(app.flag('sample', fallback: false), isFalse);
    app.keep('sample', 'on');
    expect(app.flag('sample', fallback: false), isTrue);
    app.setFlag('sample', false);
    expect(app.flag('sample'), isFalse);
    StoreBuild.testAs(false);
    app.setFlag('dev_mode', true);
    expect(app.flag('dev_mode'), isTrue);
    StoreBuild.testAs(true);
    expect(app.flag('dev_mode'), isFalse);
    for (var i = 0; i < 150; i++) {
      expect(app.flag('dynamic_$i', fallback: i.isEven), i.isEven);
    }
    expect(app.flag('sample'), isFalse);
  });

  testWidgets('network selections follow membership, readiness, switches and helper progress', (tester) async {
    ListPhone(const []).install();
    final app = AppState();
    final first = _Network('sample')..listStore = app;
    final second = _Network('official', official: true)..state = InboxState.ready;
    final list = <InboxNetwork>[first, second];
    final inbox = Inbox.of(list);
    Inbox.instance = inbox;
    addTearDown(() => Inbox.instance = null);
    const plugin = NetworkPlugin('sample', 'Sample', hue: 'red');
    expect(inbox.ready, [second]);
    expect(inbox.official, [second]);
    expect(inbox.plugins, [first]);
    inbox.available.clear();
    expect(inbox.available, [first, second]);
    expect(first.enabled, isFalse);
    expect(plugin.availableHere, isFalse);
    first.fetching = 0;
    expect(plugin.addLabel, 'Connect');
    first.fetching = null;
    expect(plugin.addLabel, 'Unavailable');
    final key = core.linkedSwitch(first.id, true).key;
    app.keep(key, 'on');
    expect(first.enabled, isTrue);
    expect(plugin.availableHere, isTrue);
    app.keep(key, 'off');
    expect(plugin.availableHere, isFalse);
    first.state = InboxState.ready;
    expect(inbox.ready, [first, second]);
    expect(plugin.availableHere, isTrue);
    first.soon = true;
    expect(inbox.available, [second]);
    expect(plugin.availableHere, isFalse);
    final other = _Network('other', official: true)..state = InboxState.ready;
    list[1] = other;
    expect(inbox.official, [other]);
    list.clear();
    expect(inbox.ready, isEmpty);
    expect(inbox.plugins, isEmpty);
  });

  test('a plugin that changes scope keeps the current placement', () {
    final card = _Card();
    expect(card.circleOnly, isTrue);
    expect(card.addLabel, 'Choose circle');
    card.scopes.add(PluginScope.device);
    expect(card.circleOnly, isFalse);
    expect(card.addLabel, 'Add');
    card.scopes.remove(PluginScope.device);
    expect(card.circleOnly, isTrue);
    expect(card.addLabel, 'Choose circle');
  });
}
