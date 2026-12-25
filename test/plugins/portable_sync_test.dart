// Drafts, reminders, connected accounts and plugin settings carried between a person's devices
// (lib/plugins/portable_sync.dart). Two devices that changed things apart must end up the same, in either order.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/ui/chat/synced_draft.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/plugins/portable_sync.dart';
import 'package:ghost_messaging/chat/snooze.dart';

import '../support/list_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'draft composer debounces text, skips message edits and offers a separate copy after send',
    (tester) async {
      final app = AppState()..set('acct_address', 'a');
      final sync = PortableSync.forTest(Me.forTest(), [])
        ..start(app)
        ..setEnabled(PortableTopic.drafts, true);
      final text = TextEditingController();
      var editing = false;
      await pumpScreen(
        tester,
        await loadSheet(tester),
        Align(
          alignment: Alignment.bottomCenter,
          child: SyncedDraft(
            chat: 'first',
            controller: text,
            sync: sync,
            editing: () => editing,
            restore: (s) => text.text = s,
          ),
        ),
        app,
        platform: 'desktop',
        size: const Size(850, 650),
      );
      text.text = 'unfinished';
      await tester.pump(const Duration(milliseconds: 500));
      expect(sync.draftsFor('first').single.text, 'unfinished');
      editing = true;
      text.text = 'existing message';
      await tester.pump(const Duration(milliseconds: 500));
      expect(sync.draftsFor('first').single.text, 'unfinished');
      editing = false;
      text.text = 'unfinished';
      sync.saveDraft('first', 'second copy');
      text.clear();
      await tester.pump(const Duration(milliseconds: 50));
      expect(sync.draftsFor('first').single.text, 'second copy');
      final resume = find.text('Resume a synced draft');
      expect(resume, findsOneWidget);
      final button = tester.getRect(find.byType(SyncedDraft));
      await tester.tap(resume);
      await settle(tester);
      final menu = find.byKey(const ValueKey('choice-menu'));
      expect(tester.getRect(menu).bottom, closeTo(button.top - 5, 1));
      await tester.tap(find.byKey(const ValueKey('choice-second copy')));
      await settle(tester);
      expect(text.text, 'second copy');
      expect(menu, findsNothing);
      await tester.pumpWidget(const SizedBox());
      sync.dispose();
      text.dispose();
    },
  );

  test(
    'two workspaces and two accounts have stable, scoped, opaque identities',
    () {
      String id(String account, String me, String workspace) =>
          PortableSync.opaque(account, 'slack', me, workspace);
      final one = id('a', 'user1', 'teamA'), two = id('a', 'user1', 'teamB');
      expect({
        one,
        two,
        id('a', 'user2', 'teamA'),
        id('b', 'user1', 'teamA'),
      }, hasLength(4));
      expect(one, matches(RegExp(r'^[0-9a-f]{32}$')));
      final phone = PortableDocument()
        ..edit(one, {'label': 'Alpha', 'hidden': true}, 'phone')
        ..edit(two, {'label': 'Beta'}, 'phone');
      final desk = PortableDocument.restore(phone.local());
      phone.edit(two, {'label': 'New name'}, 'phone');
      desk.edit(one, null, 'desk');
      desk.merge(phone.wire());
      phone.merge(desk.wire());
      expect(phone.wire(), desk.wire());
      expect(desk.value(one), isNull);
      expect(desk.value(two), {'label': 'New name'});
      // Temporary disappearance never removes a workspace. Rediscovery cannot
      // resurrect an explicit deletion. A manual re-add can.
      desk.edit(one, {'label': 'Alpha'}, 'desk', seed: true);
      expect(desk.value(one), isNull);
      phone.edit(one, {'label': 'Alpha'}, 'phone');
      desk.merge(phone.wire());
      expect(desk.value(one), {'label': 'Alpha'});
    },
  );

  test('a new device defaults never override an existing workspace choice', () {
    final saved = PortableDocument()
      ..edit('workspace', {'hidden': true}, 'a', seed: true);
    final blank = PortableDocument()
      ..edit('workspace', {'hidden': false}, 'z', seed: true);
    blank.merge(saved.wire());
    expect(blank.value('workspace'), {'hidden': true});
  });

  test(
    'logical clocks converge in either order and survive an offline restart',
    () {
      final a = PortableDocument()..edit('x', 'old', 'a');
      final b = PortableDocument.restore(a.local());
      a.edit('x', 'one', 'a');
      b.edit('x', 'two', 'b');
      final left = PortableDocument.restore(a.local())..merge(b.wire());
      final right = PortableDocument.restore(b.local())..merge(a.wire());
      expect(left.wire(), right.wire());
      expect(left.pending, isTrue);
      expect(left.value('x'), 'two');
      expect(PortableDocument.same({'x': 1, 'y': 2}, {'y': 2, 'x': 1}), isTrue);
      expect(() => left.merge({'v': 2, 'items': {}}), throwsFormatException);
      expect(
        () => left.merge({
          'v': 1,
          'items': {
            'x': {'n': 2},
          },
        }),
        throwsFormatException,
      );
      expect(left.value('x'), 'two');
      expect(left.merge({'v': 1, 'extra': true, 'items': {}})['extra'], true);
      expect(jsonEncode(left.wire()), isNot(contains('pending')));
    },
  );

  test('only portable plugin preferences and valid values can be applied', () {
    expect(PortableSync.allowed('plugin_translate_to', 'en-US'), isTrue);
    expect(PortableSync.allowed('plugin_translate_known', 'en\nfr'), isTrue);
    expect(PortableSync.allowed('plugin_quiet_hours', 'on'), isTrue);
    expect(PortableSync.allowed('plugin_replies_smart', 'off'), isTrue);
    for (final key in [
      'plugin_translate_wifi',
      'plugin_translate_model',
      'plugin_xfoo_setting',
      'plugin_quiet_key',
      'inbox_on',
      'acct_address',
    ]) {
      expect(PortableSync.allowed(key, 'on'), isFalse);
    }
    expect(PortableSync.allowed('plugin_translate_to', '/tmp/file'), isFalse);
    expect(PortableSync.allowed('plugin_quiet_hours', 'yes'), isFalse);
  });

  test(
    'space reminders transfer only ids and deadlines, and only the origin alerts',
    () {
      const sms = MethodChannel('ghost_messaging/sms');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(sms, (_) async => null);
      final clock = DateTime.utc(2026);
      final snoozed = Snoozed.instance;
      final woke = Snoozed.wokeMessage;
      var alerts = 0;
      Snoozed.wokeMessage = (_, _, _, _) => alerts++;
      Snoozed.now = () => clock;
      addTearDown(() {
        Snoozed.now = DateTime.now;
        Snoozed.wokeMessage = woke;
        snoozed.reset();
        messenger.setMockMethodCallHandler(sms, null);
      });
      final at = clock.add(const Duration(hours: 1));
      snoozed.start(AppState());
      snoozed.snoozeMessage(
        'space:abc',
        '123',
        at,
        title: 'Private',
        words: 'Local words',
      );
      snoozed.snooze('text:7', at);
      final download = snoozed.spaceTimers;
      expect(download, {'space:abc#123': at.millisecondsSinceEpoch});
      snoozed.reset();
      snoozed.start(AppState());
      snoozed.mirror(download);
      snoozed.snoozeMessage('space:abc', '456', at);
      Snoozed.now = () => at;
      snoozed.wakeDue();
      expect(alerts, 1);
      expect(snoozed.remindersIn('space:abc'), hasLength(2));
    },
  );
}
