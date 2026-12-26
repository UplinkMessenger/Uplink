// What follows a person between devices, on one screen: the sync switches, the list of connected accounts, and unsent
// drafts offered on the TL;DR page. Uses the real local stores, with nothing connected.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/chat/composer_handoff.dart';
import 'package:ghost_messaging/chat/typing.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/telegram.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/plugins/plugin_sync.dart';
import 'package:ghost_messaging/plugins/portable_sync.dart';
import 'package:ghost_messaging/tldr/tldr_layout.dart';
import 'package:ghost_messaging/tldr/tldr.dart';
import 'package:ghost_messaging/ui/common/common.dart' show IconTap;
import 'package:ghost_messaging/ui/plugins_page/plugin_sync_row.dart';
import 'package:ghost_messaging/ui/tldr/tldr_dashboard.dart';
import 'package:ghost_messaging/ui/settings/settings.dart' show SettingsSectionScreen;
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:glacier/glacier.dart';

import '../support/list_harness.dart';
import '../support/space_store.dart';

class _LocalTelegram extends Telegram {
  @override
  InboxState get state => InboxState.ready;
  @override
  String? get portableAccountId => 'local-device';
  @override
  Future<void> start(AppState app) async {}
}

void main() {
  // The real local stores share a lifecycle here. Me has no connected transport.
  testWidgets('Connection aliases, device visibility and synced drafts stay independent of sign-in', (t) async {
    final now = DateTime.now();
    final phone = ListPhone([
      ListPhone.conversation(1, '@ava', 'Coffee?', name: 'Ava', minutes: 1),
      {...ListPhone.conversation(2, '@max', 'Packing list', name: 'Hikers', minutes: 3), 'group': 'hikers'},
    ])..install();
    for (final (index, c) in phone.conversations.indexed) {
      phone.messages[index + 1] = [
        {
          'id': index + 2,
          'kind': 'sms',
          'body': c['snippet'],
          'date': c['date'],
          'address': index == 0 ? '@ava' : '@max',
        },
      ];
    }
    final original = Account.instance;
    Account.instance = Account(
      relay: HubAccountRelay(),
      port: SmsAccountPort(),
      store: MemoryMeStore()..kept['acct_address'] = 'offline',
      profiles: AppAccountProfiles(),
    );
    final telegram = _LocalTelegram();
    Inbox.instance = Inbox.of([telegram]);
    final app = AppState()
      ..set('acct_address', 'offline')
      ..setFlag('summaries', false)
      ..set(TldrLayout.preference, '[["drafts",0,0,12,7]]');
    final room = VoiceChannel(seed: 'e7' * 32, name: 'Garden', kind: SpaceKind.text);
    Voice.instance.testApp = app;
    Voice.instance.own = [room];
    AppHangoutStore(app).keepMessages(room.chatRoom, [
      HangoutMessage(id: 'post', from: 'ava', name: 'Ava', text: 'New seeds?', at: now.millisecondsSinceEpoch),
    ]);
    expect(Me.instance.reachable, isFalse);
    expect(Me.instance.syncV2, isFalse);
    final sync = PortableSync.instance..start(app);
    addTearDown(() {
      sync.dispose();
      Account.instance = original;
      Me.instance.curlLost.value = false;
      Voice.instance.own = [];
      Voice.instance.testApp = null;
      Inbox.instance = null;
    });
    final sheet = await loadSheet(t);
    await pumpScreen(
      t,
      sheet,
      Builder(builder: (ctx) => SingleChildScrollView(child: pluginSyncSection(ctx, app))),
      app,
      size: const Size(640, 1510),
    );
    Finder key(String id) => find.byKey(ValueKey(id));
    Future<void> tap(Finder f) async {
      await t.ensureVisible(f);
      await t.pump();
      await t.tap(f);
      await settle(t);
    }

    Future<void> choose(String words) => tap(find.text(words).last);
    Future<void> enable(String topic) =>
        tap(find.descendant(of: key('portable-$topic'), matching: find.byType(GlacierSwitch)));
    await tap(find.byType(GlacierSwitch).first);
    expect(app.choice(PluginSync.onKey, ''), 'off');
    Me.instance.curlLost.value = true;
    await settle(t);
    expect(key('plugin-sync-lost'), findsOneWidget);
    Me.instance.curlLost.value = false;
    await settle(t);
    await choose('Recover synced data');
    expect(find.text('Merge my data'), findsOneWidget);
    Navigator.of(t.element(find.text('Merge my data'))).pop();
    await settle(t);
    await enable('connections');
    expect(sync.enabled(PortableTopic.connections), isTrue);
    await choose('My connections');
    final id = sync.listings.single.id;
    await tap(key(id));
    await choose('Manage or sign out here');
    final section = find.byType(SettingsSectionScreen);
    expect(t.widget<SettingsSectionScreen>(section).id, 'inbox-telegram');
    Navigator.of(t.element(section)).pop();
    await settle(t);
    await tap(key(id));
    await choose('Rename in my list');
    await t.enterText(find.byType(EditableText), 'Weekend plans');
    await choose('Save label');
    expect(sync.listings.single.label, contains('Weekend plans'));
    await tap(key(id));
    await choose('Move to top');
    expect(sync.listings.first.id, id);
    await tap(key(id));
    await choose('Hide on this device');
    expect(sync.listings.single.hidden, isTrue);
    expect(key(id), findsNothing);
    await choose('Show removed and hidden listings');
    await tap(key(id));
    await choose('Show on this device');
    expect(sync.listings.single.hidden, isFalse);
    await tap(key(id));
    await choose('Rename in my list');
    await choose('Use original name');
    expect(sync.listings.single.label, isNot(contains('Weekend plans')));
    await tap(key(id));
    expect(find.text('It leaves the list on all your devices. You stay signed in.'), findsOneWidget);
    await choose('Forget from my account');
    expect(sync.listings.single.forgotten, isTrue);
    await tap(key(id));
    await choose('Add to my connection list');
    expect(sync.listings.single.forgotten, isFalse);
    expect(telegram.state, InboxState.ready);

    await enable('drafts');
    final space = 'space:${room.chatRoom}:';
    final friend = Typing.friendChat('@ava');
    expect(sync.saveDraft(friend, 'My reply'), isNotNull);
    expect(sync.saveDraft(space, 'Garden reply'), isNotNull);
    final group = Typing.groupChat('hikers');
    expect(sync.saveDraft(group, 'Bring a tent'), isNotNull);
    await pumpScreen(t, sheet, const TldrDashboard(), app, size: const Size(1000, 880));
    await settle(t);
    expect(find.text('My reply'), findsOneWidget);
    final day = TldrDay(app: app, cacheOnly: true)..start();
    try {
      await settle(t);
      final actions = <String, ValueChanged<BuildContext>>{};
      final snapshot = await HomeWidgets.snapshot(day, {'drafts'}, actions: actions);
      final drafts = (snapshot['drafts'] as List).cast<Map>();
      expect(drafts.map((r) => r['text']), containsAll(['Garden reply', 'Bring a tent']));
      for (final (words, key) in [('Garden reply', 'space:${room.seed}'), ('Bring a tent', 'text:2')]) {
        final tap = drafts.firstWhere((r) => r['text'] == words)['tap'];
        actions[tap]!(t.element(find.byType(TldrDashboard)));
        expect(ComposerHandoff.take(key), words);
      }
    } finally {
      day.dispose();
    }
    await choose('Bring a tent');
    expect(ComposerHandoff.take('text:2'), 'Bring a tent');
    expect(sync.draftsFor(group).single.text, 'Bring a tent');
    await choose('Garden reply');
    expect(ComposerHandoff.take('space:${room.seed}'), 'Garden reply');
    expect(sync.draftsFor(space).single.text, 'Garden reply');
    final entry = find.ancestor(of: find.text('My reply'), matching: find.byType(GlacierPressable)).first;
    final row = find.ancestor(of: entry, matching: find.byType(Row)).first;
    final discard = find.byWidgetPredicate((w) => w is IconTap && w.label == 'Discard draft');
    await tap(find.descendant(of: row, matching: discard));
    await choose('Discard draft');
    expect(sync.draftsFor(friend), isEmpty);
    expect(sync.draftsFor(space).single.text, 'Garden reply');
    await t.pumpWidget(const SizedBox());
    sync.setEnabled(PortableTopic.drafts, false);
    sync.setEnabled(PortableTopic.connections, false);
    await t.pump(const Duration(seconds: 15));
  });
}
