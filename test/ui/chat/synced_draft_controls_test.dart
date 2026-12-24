// The offer to bring back a draft begun on another device (lib/ui/chat/synced_draft.dart).
// Turning the sync off keeps the text. When the store behind it is replaced, unsaved words still go to the old one.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/plugins/portable_sync.dart';
import 'package:ghost_messaging/ui/chat/synced_draft.dart';

import '../../support/list_harness.dart';

void main() {
  late AppState app;
  late PortableSync first, second;
  late TextEditingController text;
  late ValueNotifier<PortableSync> store;
  late bool closed;
  const key = 'group:trip';

  setUp(() {
    app = AppState()..set('acct_address', 'first');
    first = PortableSync.forTest(Me.forTest(), [])
      ..start(app)
      ..setEnabled(PortableTopic.drafts, true);
    second = PortableSync.forTest(Me.forTest(), [])
      ..start(AppState()..set('acct_address', 'first'))
      ..setEnabled(PortableTopic.drafts, true);
    text = TextEditingController();
    store = ValueNotifier(first);
    closed = false;
    addTearDown(() {
      store.dispose();
      text.dispose();
      if (!closed) {
        first.dispose();
        second.dispose();
      }
    });
  });

  Future<void> open(WidgetTester t) async {
    await pumpScreen(
      t,
      await loadSheet(t),
      Align(
        alignment: Alignment.bottomCenter,
        child: ValueListenableBuilder<PortableSync>(
          valueListenable: store,
          builder: (context, sync, _) =>
              SyncedDraft(chat: key, sync: sync, editing: () => false, controller: text, restore: (s) => text.text = s),
        ),
      ),
      app,
      size: const Size(780, 680),
      platform: 'desktop',
    );
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    first.dispose();
    second.dispose();
    closed = true;
    await t.pump(const Duration(seconds: 8));
  }

  testWidgets('Disabling draft sync cancels its pending change without clearing the text', (t) async {
    await open(t);
    text.text = 'Stay local';
    await t.pump(const Duration(milliseconds: 100));
    first.setEnabled(PortableTopic.drafts, false);
    first.setEnabled(PortableTopic.drafts, true);
    await settle(t);
    expect(first.draftsFor(key), isEmpty);
    expect(text.text, 'Stay local');
    text.text = 'Share this revision';
    await settle(t);
    expect(first.draftsFor(key).single.text, 'Share this revision');
    await close(t);
  });

  testWidgets('Replacing a sync store flushes into the original store and moves the listener', (t) async {
    await open(t);
    text.text = 'Old editor';
    await t.pump(const Duration(milliseconds: 100));
    store.value = second;
    await settle(t);
    expect(first.draftsFor(key).single.text, 'Old editor');
    expect(second.draftsFor(key), isEmpty);
    text.clear();
    await settle(t);
    first.saveDraft(key, 'Not this device');
    await settle(t);
    expect(find.text('Resume a synced draft'), findsNothing);
    second.saveDraft(key, 'New device');
    await settle(t);
    await t.tap(find.text('Resume a synced draft'));
    await settle(t);
    await t.tap(find.text('New device'));
    await settle(t);
    expect(text.text, 'New device');
    await close(t);
  });

  for (final replaced in [false, true]) {
    testWidgets('Discard removes only the selected revision (changed while menu open $replaced)', (t) async {
      final original = first.saveDraft(key, 'Saturday');
      first.saveDraft('group:other', 'Unrelated');
      await open(t);
      await t.tap(find.text('Resume a synced draft'));
      await settle(t);
      if (replaced) {
        first.saveDraft(key, 'Sunday', previous: original);
        await t.pump();
      }
      await t.tap(find.text('Discard draft'));
      await settle(t);
      expect(first.draftsFor(key).map((d) => d.text).toList(), [if (replaced) 'Sunday']);
      expect(first.draftsFor('group:other').single.text, 'Unrelated');
      expect(text.text, isEmpty);
      await close(t);
    });
  }
}
