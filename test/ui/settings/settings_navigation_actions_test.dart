// Moving around Settings (lib/ui/settings/settings.dart): search, folding rows, the account preview and recording shortcut keys.
// Slow answers from the phone arrive late on purpose, and must not undo what a newer one already said.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/app/keys.dart';
import 'package:ghost_messaging/platform_info.dart';
import 'package:ghost_messaging/plugins/settings.dart' show pluginPagesGroup;
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/common/boned.dart';
import 'package:ghost_messaging/ui/shell/nav_bar.dart';
import 'package:ghost_messaging/ui/people/profile_bubble.dart';
import 'package:ghost_messaging/ui/settings/settings.dart';
import 'package:ghost_messaging/ui/settings/settings_panes.dart';
import 'package:ghost_messaging/ui/settings/settings_profile.dart';
import 'package:ghost_messaging/ui/settings/settings_shortcuts.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;

import 'package:glacier/glacier.dart' show GlacierContext;

import '../../support/call_crowd.dart';
import '../../support/list_harness.dart';
import '../../support/settings_actions.dart';

SettingsSection _extra(int id) => SettingsSection(
  id: 'custom-$id',
  label: 'Tool $id',
  icon: const SizedBox(),
  hue: 'graphite',
  group: pluginPagesGroup,
  page: (_, _) => [Text('Options for tool $id')],
  screen: id.isOdd ? (c, m) => Center(child: Text('Full tool $id')) : null,
);
List<SettingsSection> _tools() => [for (var i = 1; i <= 6; i++) _extra(i)];

void main() {
  late AppState app;
  late SettingsModel model;
  setUp(() {
    ListPhone([]).install();
    app = AppState();
    model = SettingsModel(app);
  });
  tearDown(() {
    model.dispose();
    SettingsSources.remove(_tools);
    Voice.instance.session = null;
  });

  test('direct pages retain every matching destination, parent and search anchor on each device', () {
    for (final where in [SettingsWhere.phone, SettingsWhere.computer]) {
      final all = settingsSectionsOn(where);
      expect(settingsSectionsOn(where, page: 'not-a-section'), isEmpty);
      for (final id in {for (final section in all) section.id}) {
        final page = settingsSectionsOn(where, page: id);
        final parents = {for (final s in all) if (s.id == id && s.inside != null) s.inside!};
        final expected = all.where((s) => s.id == id || parents.contains(s.id));
        expect(page.map((s) => (s.id, s.inside, s.apart)), expected.map((s) => (s.id, s.inside, s.apart)), reason: id);
        final direct = settingsNamed(page, id, model, filtered: true);
        final full = settingsNamed(all, id, model, filtered: true);
        expect(direct?.english, full?.english, reason: id);
        if (direct != null && full != null) {
          final opened = settingsOpenedAt(direct, model, null, sections: page);
          final catalog = settingsOpenedAt(full, model, null, sections: all);
          expect((opened.$1.id, opened.$2), (catalog.$1.id, catalog.$2), reason: id);
        }
      }
    }
  });

  testWidgets('a settings change takes one fresh snapshot of compared sources', (tester) async {
    var value = 'first';
    final reads = <String>[];
    final events = ValueNotifier(0);
    List<SettingsSection> source() => const [];
    SettingsSources.add(source, watch: [events], of: (_) {
      reads.add(value);
      return [value];
    });
    addTearDown(() {
      SettingsSources.remove(source);
      events.dispose();
    });
    model.start(readPhone: false);
    await settle(tester);
    reads.clear();
    var updates = 0;
    model.addListener(() => updates++);
    value = 'second';
    app.setFlag('settings_all_plugins', true);
    expect(reads, ['second']);
    expect(updates, 1);
    events.value++;
    await tester.pump();
    expect(updates, 1, reason: 'the source still shows the same value');
    value = 'third';
    events.value++;
    await tester.pump();
    expect(updates, 2);
    expect(reads.last, 'third');
  });

  testWidgets('reopening settings reads fresh phone values and tracks out-of-order replies', (tester) async {
    for (final (visit, keyFirst) in [false, false, true].indexed) {
      final number = Completer<String>();
      final key = Completer<String>();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
        if (call.method == 'ownNumber') return number.future;
        if (call.method == 'e2eMine') return key.future;
        return null;
      });
      final page = SettingsModel(app)..start();
      try {
        await settle(tester);
        expect(page.waiting('ownNumber'), isTrue);
        expect(page.waiting('myKey'), isTrue);
        final value = '+1555010011$visit';
        if (keyFirst) {
          key.complete('key-$visit');
        } else {
          number.complete(value);
        }
        await tester.pump();
        expect(page.waiting('ownNumber'), keyFirst);
        expect(page.waiting('myKey'), !keyFirst);
        expect(page.ownNumber, keyFirst ? null : value);
        expect(page.myKey, keyFirst ? 'key-$visit' : null);
        if (keyFirst) {
          number.complete(value);
        } else {
          key.complete('key-$visit');
        }
        await tester.pump();
        expect((page.ownNumber, page.myKey), (value, 'key-$visit'));
        expect(page.waiting('ownNumber'), isFalse);
        expect(page.waiting('myKey'), isFalse);
      } finally {
        page.dispose();
      }
    }
  });

  testWidgets('phone replies that land together publish one snapshot while a slow permission stays pending', (tester) async {
    final number = Completer<String>();
    final key = Completer<String>();
    final permission = Completer<Map<String, bool>>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (call.method == 'ownNumber') return number.future;
      if (call.method == 'e2eMine') return key.future;
      if (call.method == 'status') return permission.future;
      return null;
    });
    model.start();
    await settle(tester);
    expect(model.waiting('ownNumber'), isTrue);
    expect(model.waiting('myKey'), isTrue);
    final replies = <(String?, String?, bool)>[];
    model.addListener(() => replies.add((model.ownNumber, model.myKey, model.waiting('status'))));
    number.complete('+15550100111');
    key.complete('new key');
    await tester.pump();
    expect(replies, [('+15550100111', 'new key', true)]);
    permission.complete({'isDefault': false, 'contacts': false, 'notifications': true, 'phone': false});
    await tester.pump();
    expect(replies, [('+15550100111', 'new key', true), ('+15550100111', 'new key', false)]);
    expect(model.status?.notifications, isTrue);
  });

  test('a renamed plugin moves alphabetically and a replacement with the same label takes its place', () {
    SettingsSection tool(String label) => SettingsSection(
      id: 'dial', label: label, icon: const SizedBox(), hue: 'blue', group: pluginPagesGroup, page: (_, _) => [Text(label)],
    );
    final other = _extra(1);
    final old = tool('Zed');
    expect(SettingsSources.around([old, other]), [other, old]);
    final renamed = tool('Analog');
    expect(SettingsSources.around([renamed, other]), [renamed, other]);
    final updated = tool('Analog');
    expect(SettingsSources.around([updated, other]).first, same(updated));
  });

  test('a reused destination id still opens its latest visible page after a source changes', () {
    var visible = false;
    SettingsSection part(String label, {bool Function(SettingsModel)? when, SettingsWhere where = SettingsWhere.everywhere}) =>
        SettingsSection(id: 'tools', label: label, icon: const SizedBox(), hue: 'blue', group: 'app', page: (_, _) => [Text(label)], when: when, where: where);
    final fallback = part('Default');
    final first = [part('First', when: (_) => visible), fallback];
    expect(settingsNamed(first, 'tools', model), same(fallback));
    visible = true;
    expect(settingsNamed(first, 'tools', model), same(first.first));
    final replacement = part('Replacement');
    expect(settingsNamed([replacement, fallback], 'tools', model), same(replacement));
    final desktop = part('On a computer', where: SettingsWhere.computer);
    expect(settingsNamed([desktop, fallback], 'tools', model), same(fallback));
    expect(settingsNamed([_extra(1), replacement], 'tools', model), same(replacement));

    SettingsSection folder(SettingsSection child) => settingsFolded(
      id: 'group', label: 'Group', icon: const SizedBox(), hue: 'blue', group: 'app', parts: [child],
    );
    expect(folder(fallback).when, isNull);
    visible = false;
    final conditional = folder(first.first);
    expect(settingsHere(conditional, model), isFalse);
    visible = true;
    expect(settingsHere(conditional, model), isTrue);
    expect(settingsHere(folder(desktop), model), isFalse);
    expect(folder(replacement).when, isNull);
  });

  testWidgets('a newer update event and paired-computer list survive slow initial settings reads', (tester) async {
    final update = Completer<Map<String, dynamic>>();
    final computers = Completer<List<Map<String, String>>>();
    var lists = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (call.method == 'update') return update.future;
      if (call.method == 'deskList') {
        if (lists++ == 0) return computers.future;
        return [
          {'id': '2', 'name': 'New desktop'},
        ];
      }
      return null;
    });
    model.start();
    await tester.pump();
    expect(model.waiting('update'), isTrue);
    Sms.instance.updates.add(const UpdateState(phase: 'available', available: '3.5.0'));
    Sms.instance.computersChanged.add(null);
    await settle(tester);
    expect(model.update.available, '3.5.0');
    expect(model.computers.single.name, 'New desktop');
    update.complete({'phase': 'idle'});
    computers.complete([
      {'id': '1', 'name': 'Former desktop'},
    ]);
    await settle(tester);
    expect(model.waiting('update'), isFalse);
    expect(model.waiting('computers'), isFalse);
    expect((model.update.available, model.computers.single.name), ('3.5.0', 'New desktop'));
  });

  testWidgets('a late phone refresh cannot roll back newer permission and number changes', (tester) async {
    var numbers = 0, statuses = 0;
    final original = Completer<String>();
    final originalStatus = Completer<Map<String, bool>>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (call.method == 'ownNumber') return numbers++ == 0 ? original.future : '+15550100102';
      if (call.method == 'status') {
        return statuses++ == 0 ? originalStatus.future : {'isDefault': true, 'contacts': true, 'notifications': true, 'phone': true};
      }
      return null;
    });
    model.start();
    await tester.pump();
    Sms.instance.changes.add(-1);
    await settle(tester);
    expect(model.ownNumber, '+15550100102');
    originalStatus.complete({'isDefault': false, 'contacts': false, 'notifications': false, 'phone': false});
    original.complete('+15550100101');
    await settle(tester);
    expect((model.ownNumber, model.status?.isDefault), ('+15550100102', true));
    expect(model.waiting('ownNumber'), isFalse);
  });

  testWidgets('settings search reports no matches and a plugin screen folds its sibling rows on open', (tester) async {
    SettingsSources.add(_tools, first: true);
    expect(SettingsSources.around([]).map((s) => s.id), _tools().map((s) => s.id));
    var refreshes = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (call.method == 'status') refreshes++;
      return null;
    });
    await drawSettings(tester, const SettingsScreen(), app: app);
    final first = refreshes;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(refreshes, greaterThan(first));
    await tester.enterText(find.byType(EditableText).first, 'nothing-by-this-name-123');
    await settle(tester);
    expect(find.textContaining('Nothing called'), findsOneWidget);
    await tester.enterText(find.byType(EditableText).first, '');
    await settle(tester);
    expect(find.text('Tool 5'), findsNothing);
    await press(tester, keyed('settings-plugins-expand'));
    expect(find.text('Tool 5'), findsOneWidget);
    expect(app.flag('settings_all_plugins'), isTrue);
    await selectText(tester, 'Tool 5');
    expect(find.text('Full tool 5'), findsOneWidget);
    expect(app.flag('settings_all_plugins'), isFalse);
    await popPage(tester);
    expect(find.text('Tool 5'), findsNothing);
  });

  testWidgets('a standalone settings list presents the selected page and returns to the original entries', (tester) async {
    await drawSettings(
      tester,
      SettingsList(model: model, sections: [_extra(1), _extra(2)]),
      app: app,
    );
    await selectText(tester, 'Tool 2');
    expect(find.text('Options for tool 2'), findsOneWidget);
    await popPage(tester);
    await selectText(tester, 'Tool 1');
    expect(find.text('Full tool 1'), findsOneWidget);
  });

  testWidgets('grouped settings rows distinguish a pending summary from a live one and route each tap', (tester) async {
    final taps = <int>[];
    await drawSettings(
      tester,
      Center(
        child: SettingsGroup(
          rows: [
            for (final (i, summary) in [settingsWaiting, 'Three active devices', null].indexed)
              SettingsSectionRow(
                label: 'Devices $i',
                icon: const AppIcon(Lucide.plus, size: 16),
                hue: 'blue',
                summary: summary,
                index: i,
                onPress: () => taps.add(i),
                chevron: i != 1,
              ),
          ],
        ),
      ),
    );
    expect(find.byType(BonedText), findsOneWidget);
    expect(find.text('Three active devices'), findsOneWidget);
    await selectText(tester, 'Devices 0');
    await selectText(tester, 'Devices 1');
    await selectText(tester, 'Devices 2');
    expect(taps, [0, 1, 2]);
  });

  testWidgets('navigation badges preserve the order of the unread count', (tester) async {
    await drawSettings(
      tester,
      SettingsSectionRow(
        label: 'Profile',
        icon: const AppIcon(Lucide.plus, size: 16),
        hue: 'blue',
        summary: null,
        index: 0,
        flat: true,
        badge: '12',
        onPress: () {},
      ),
    );
    expect(tester.widget<Text>(find.text('12')).textDirection, TextDirection.ltr);
  });

  testWidgets('a narrow account preview keeps the edit action in bounds', (tester) async {
    var edits = 0;
    await drawSettings(
      tester,
      Center(
        child: SizedBox(width: 280, child: SettingsProfilePreview(onEdit: () => edits++)),
      ),
    );
    await press(tester, keyed('settings-profile-edit'));
    expect(edits, 1);
  });

  testWidgets('a profile island first drawn during a call shows it immediately and leaves the popup cleanly', (tester) async {
    Voice.instance.session = crowdSession(3);
    await drawSettings(
      tester,
      Align(
        alignment: Alignment.bottomLeft,
        child: SizedBox(
          width: 400,
          child: ProfilePanel(
            onOpenProfile: () {},
            settings: const NavItem(id: 'settings', label: 'Settings', icon: Lucide.plus),
            settingsShown: false,
            onSettings: () {},
            call: const Text('In call'),
          ),
        ),
      ),
    );
    expect(find.text('In call'), findsOneWidget);
    expect(ProfilePanel.overhangOf(tester.element(find.byType(ProfilePanel)).tokens), 0);
    await press(tester, keyed('rail-profile'));
    await press(tester, keyed('profile-peek-souls'));
    expect(keyed('profile-peek-banner'), findsNothing);
    expect(find.text('In call'), findsOneWidget);
  });

  Future<void> shortcuts(WidgetTester tester) async {
    Keys.instance.start(app);
    await drawSettings(
      tester,
      ListenableBuilder(
        listenable: Keys.instance,
        builder: (context, _) => SingleChildScrollView(child: Column(children: shortcutsPane(context, model))),
      ),
      app: app,
      desktop: true,
    );
  }

  Future<void> chord(WidgetTester tester, LogicalKeyboardKey letter) async {
    final modifier = PlatformInfo.isMacOS ? LogicalKeyboardKey.metaLeft : LogicalKeyboardKey.controlLeft;
    await tester.sendKeyDownEvent(modifier);
    await tester.sendKeyEvent(letter);
    await tester.sendKeyUpEvent(modifier);
    await settle(tester);
  }

  testWidgets('key recording rejects reserved keys, reports clashes and moves a shortcut only on save', (tester) async {
    await shortcuts(tester);
    final keys = Keys.instance;
    await selectText(tester, KeyCommand.newChat.label);
    await selectText(tester, 'Change the keys');
    expect(find.byType(KeyRecorder), findsOneWidget);
    expect(KeyRecorder.listening, isTrue);
    await chord(tester, LogicalKeyboardKey.keyC);
    expect(keyed('reserved-keys'), findsOneWidget);
    expect(keys.changed(KeyCommand.newChat), isFalse);
    await chord(tester, LogicalKeyboardKey.keyF);
    expect(keyed('clashing-keys'), findsOneWidget);
    await selectText(tester, 'Save');
    expect(KeyRecorder.listening, isFalse);
    expect(keys.of(KeyCommand.newChat), Keys.defaults[KeyCommand.search]);
    expect(keys.of(KeyCommand.search), isNull);
    await selectText(tester, 'Put every shortcut back');
    expect(keys.of(KeyCommand.search), Keys.defaults[KeyCommand.search]);
    expect(keys.of(KeyCommand.newChat), Keys.defaults[KeyCommand.newChat]);
  });

  testWidgets('a shortcut can be cleared and restored while Escape discards an unsaved key', (tester) async {
    await shortcuts(tester);
    final keys = Keys.instance;
    keys.setPushToTalk(true);
    expect(shortcutsSummary(model), contains('Push to talk on'));
    await selectText(tester, KeyCommand.newChat.label);
    await selectText(tester, 'Use no key');
    expect(keys.of(KeyCommand.newChat), isNull);
    await selectText(tester, KeyCommand.newChat.label);
    await press(tester, find.textContaining('Put back on'));
    expect(keys.of(KeyCommand.newChat), Keys.defaults[KeyCommand.newChat]);
    await selectText(tester, KeyCommand.newChat.label);
    await selectText(tester, 'Change the keys');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(KeyRecorder.listening, isFalse);
    expect(keys.of(KeyCommand.newChat), Keys.defaults[KeyCommand.newChat]);
  });
}
