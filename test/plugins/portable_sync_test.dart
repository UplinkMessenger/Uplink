// Drafts, reminders, connected accounts and plugin settings carried between a person's devices
// (lib/plugins/portable_sync.dart). Two devices that changed things apart must end up the same, in either order.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:ghost_messaging/ui/chat/synced_draft.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/plugins/portable_sync.dart';
import 'package:ghost_messaging/chat/snooze.dart';
import 'package:uplink_core/uplink_core.dart' show RecordHere, RecordLines;

import '../support/list_harness.dart';
import '../support/shared_record.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'draft composer debounces text, skips message edits and offers a separate copy after send',
    (tester) async {
      final app = AppState()..set('acct_address', 'a');
      final sync = carrying(app)..setEnabled(PortableTopic.drafts, true);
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
      await sync.saveDraft('first', 'second copy');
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

  recordTest('what one device carries is on the other, where both were told to, and goes on after it was closed', (async, relay) {
    final phone = AppState()..set('acct_address', 'me'), desk = AppState()..set('acct_address', 'me');
    final one = carrying(phone, relay: relay), seat = RecordSeat(relay, desk);
    final two = PortableSync.forTest([])..start(desk, seat: seat);
    for (final topic in [PortableTopic.preferences, PortableTopic.drafts]) {
      one.setEnabled(topic, true);
    }
    two.setEnabled(PortableTopic.drafts, true);
    phone
      ..set('plugin_quiet_hours', 'on')
      ..set('plugin_translate_wifi', 'on');
    DraftCopy? kept;
    unawaited(one.saveDraft('@maya', 'see you at').then((it) => kept = it));
    async.elapse(const Duration(seconds: 5));
    expect(kept!.text, 'see you at');
    seat.keeper!.onPortableSync!();
    async.elapse(const Duration(seconds: 5));
    expect(two.draftsFor('@maya').single.text, 'see you at');
    expect(desk.choice('plugin_quiet_hours', ''), '', reason: 'this one carries no choices');
    two.setEnabled(PortableTopic.preferences, true);
    async.elapse(const Duration(seconds: 5));
    expect((desk.choice('plugin_quiet_hours', ''), desk.choice('plugin_translate_wifi', '')), ('on', ''));
    // Sent from the other: the copy is gone here, though this device was closed meanwhile.
    one.dispose();
    unawaited(two.saveDraft('@maya', '', previous: two.draftsFor('@maya').single));
    async.elapse(const Duration(seconds: 5));
    final again = carrying(phone, relay: relay);
    async.elapse(const Duration(seconds: 5));
    expect(again.enabled(PortableTopic.drafts), isTrue);
    expect(again.draftsFor('@maya'), isEmpty);
    expect((again.pending, again.problem), (false, null));
    // Signed out, nothing is shown of it.
    phone.set('acct_address', '');
    async.elapse(const Duration(seconds: 1));
    expect(again.enabled(PortableTopic.drafts), isFalse);
  });

  test(
    'space reminders transfer only ids and deadlines, and only the origin alerts',
    () async {
      const sms = MethodChannel('ghost_messaging/sms');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(sms, (_) async => null);
      final clock = DateTime.utc(2026);
      final snoozed = Snoozed.instance;
      final woke = Snoozed.wokeMessage;
      var alerts = 0;
      Snoozed.wokeMessage = (_, _, _, _) => alerts++;
      AppCore.clock = () => clock;
      addTearDown(() {
        AppCore.clock = DateTime.now;
        Snoozed.wokeMessage = woke;
        snoozed.reset();
        messenger.setMockMethodCallHandler(sms, null);
      });
      final at = clock.add(const Duration(hours: 1));
      snoozed.start(AppState());
      await snoozed.snoozeMessage(
        'space:abc',
        '123',
        at,
        title: 'Private',
        words: 'Local words',
      );
      await snoozed.snooze('text:7', at);
      final download = snoozed.spaceTimers;
      expect(download, {'space:abc#123': at.millisecondsSinceEpoch});
      snoozed.reset();
      final app = AppState();
      snoozed.start(app);
      await snoozed.mirror(download);
      await snoozed.snoozeMessage('space:abc', '456', at);
      AppCore.clock = () => at;
      await AppCore.of(app).running.settled;
      expect(alerts, 1);
      expect(snoozed.remindersIn('space:abc'), hasLength(2));
    },
  );

  testWidgets('a reminder set as another device\'s are taken over goes to the others too', (tester) async {
    final at = DateTime.now().add(const Duration(hours: 1)), snoozed = Snoozed.instance;
    final app = AppState()..set('acct_address', 'a'), relay = FakeRecord();
    snoozed.start(app);
    relay.keep(PortableTopic.reminders, {
      'v': 1,
      'items': {
        'space:theirs': {'n': 1, 'd': 'other', 'value': at.millisecondsSinceEpoch},
      },
    });
    final sync = PortableSync.forTest(const [])
      ..start(app, seat: _Meanwhile(relay, app, () => snoozed.snooze('space:mine', at)))
      ..setEnabled(PortableTopic.reminders, true);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final both = unorderedEquals(['space:theirs', 'space:mine']);
    expect([(relay.of(PortableTopic.reminders)['items'] as Map).keys, snoozed.spaceTimers.keys], [both, both]);
    sync.dispose();
    snoozed.reset();
  });
}

/// A device whose person does something as what another device has is being put there.
class _Meanwhile extends RecordSeat {
  _Meanwhile(super.relay, super.app, this.does);
  Future<void> Function()? does;

  @override
  Future<RecordHere> recordPut({required int slot, required bool carried, required int look, required List<RecordLines> parts}) {
    final put = super.recordPut(slot: slot, carried: carried, look: look, parts: parts);
    does?.call().ignore();
    does = null;
    return put;
  }
}
