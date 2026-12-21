import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/analytics/analytics.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/desktop/link/link.dart';
import 'package:ghost_messaging/desktop/main.dart';
import 'package:ghost_messaging/desktop/notices.dart';
import 'package:ghost_messaging/desktop/own_calls.dart';
import 'package:ghost_messaging/desktop/remote.dart';
import 'package:ghost_messaging/desktop/store.dart';
import 'package:ghost_messaging/desktop/ui/launch_splash.dart';
import 'package:ghost_messaging/desktop/updates.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/friends/handover.dart';
import 'package:ghost_messaging/games/game_activity.dart';
import 'package:ghost_messaging/inbox/chat_links.dart';
import 'package:ghost_messaging/inbox/curl_sync.dart';
import 'package:ghost_messaging/inbox/human_check.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/kept_lists.dart';
import 'package:ghost_messaging/keys.dart';
import 'package:ghost_messaging/local_ai.dart';
import 'package:ghost_messaging/net/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/packs/resource_pack.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart' show InstalledPlugins;
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/topics/chat_map_warmup.dart';
import 'package:ghost_messaging/voice/space_groups.dart';

import 'support/list_harness.dart';

class _LocalLink extends PhoneLink {
  _LocalLink(DeskStore store, this.started) : super(store: store, name: 'Offline desktop');
  final List<String> started;
  @override
  Future<void> start() async => started.add('link');
}

class _PluginLoader extends Fake implements InstalledPlugins {
  _PluginLoader(this.events);
  final List<String> events;
  @override
  Future<void> load(AppState app, {required String appVersion, Duration within = const Duration(seconds: 3)}) async {
    events.add('plugins');
  }
}

class _Games extends Fake implements GamePresence {
  _Games(this.events);
  final List<String> events;
  @override
  void start(AppState app) => events.add('games');
}

class _Packs extends Fake implements ResourcePacks {
  _Packs(this.events);
  final List<String> events;
  @override
  Future<void> start(AppState app) async => events.add('packs');
}

class _Port extends Fake implements BuddiesPort {}

class _PhoneFriends extends Buddies {
  _PhoneFriends(this.events) : super(_Port());
  final List<String> events;
  @override
  Future<void> start() async => events.add('phone friends');
}

enum _Profile { firstSync, paired, adopted }

void main() {
  for (final profile in _Profile.values) {
    _session(profile);
  }
}

void _session(_Profile profile) {
  testWidgets('desktop isolates unavailable services, binds inbox settings and defers optional work (${profile.name})', (t) async {
    final paired = profile != _Profile.firstSync;
    final events = <String>[];
    final dir = Directory.systemTemp.createTempSync('uplink-offline-session-');
    final store = DeskStore(dir, keychain: false);
    final link = _LocalLink(store, events);
    final calls = LinkCalls(link, store);
    final update = MacUpdates.standing(
      phase: MacUpdatePhase.idle,
      installed: const InstalledMac(version: '0.0.1', build: 1, dir: 'unused'),
    );
    final previousFiles = FilesStore.instance;
    final previousFriends = Buddies.instance;
    final friends = _PhoneFriends(events);
    Buddies.instance = friends;
    final previousGames = GamePresence.instance;
    final previousPacks = ResourcePacks.instance;
    final previousPlugins = InstalledPlugins.instance;
    final oldAi = LocalAi.debugCalls;
    ListPhone([]).install();
    final previousTexts = Sms.phoneTexts;
    Sms.phoneTexts = true;
    final app = AppState()
      ..set(Account.desktopSyncKey, paired ? '' : 'history')
      ..setFlag(Analytics.shareKey, false)
      ..setFlag('chat_map_summaries', false)
      ..setFlag('push_to_talk', true)
      ..set('space_groups', '{"groups":[{"id":"work","n":"Work"}]}');
    final step = ValueNotifier<SplashStep>((words: 'Starting Uplink', progress: null));
    for (final channel in ['ghost_desktop/links', 'ghost_desktop/system']) {
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(channel), (_) async => null);
    }
    LocalAi.debugCalls = (_, _) async => 'unavailable';
    final previousCheck = HumanCheck.instance;
    final previousHolding = InboxNetwork.holding;
    HumanCheck.instance = null;
    InboxNetwork.holding = null;
    Inbox.instance = Inbox.of([]);
    FilesStore.instance = FilesStore.forTest(base: null, signer: KeysSigner(NetKeys.generate()), data: dir);
    InstalledPlugins.instance = _PluginLoader(events);
    GamePresence.instance = _Games(events);
    ResourcePacks.instance = _Packs(events);
    var closed = false;
    addTearDown(() {
      ChatMapWarmup.instance.dispose();
      Buddies.instance = previousFriends;
      friends.dispose();
      DeskNotices.use(null);
      SpaceGroups.instance.reset();
      LocalAi.debugCalls = oldAi;
      Sms.phoneTexts = previousTexts;
      Inbox.instance = null;
      HumanCheck.instance = previousCheck;
      InboxNetwork.holding = previousHolding;
      FilesStore.instance = previousFiles;
      InstalledPlugins.instance = previousPlugins;
      GamePresence.instance = previousGames;
      ResourcePacks.instance = previousPacks;
      step.dispose();
      update.dispose();
      if (!closed) calls.dispose();
      link.dispose();
      dir.deleteSync(recursive: true);
    });
    final desktop = DesktopApp(sheet: await loadSheet(t), state: app, link: link, calls: calls, store: store, updates: update);
    Directory? messagesRoot;
    final starting = startDesktopServices(
      (
        desktop: desktop,
        alone: !paired,
        own: profile == _Profile.adopted ? DeskOwnCalls(calls, dir, keychain: false) : null,
        ownDir: dir,
        step: step,
        inset: paired ? 12 : 0,
      ),
      startMessages: (root) async {
        events.add('messages');
        messagesRoot = root;
        throw const FileSystemException('unavailable');
      },
      connectPairedSpaces: (state) {
        events.add('paired spaces');
        throw StateError('spaces unavailable');
      },
      connectPeople: (state) {
        events.add('people');
        throw StateError('offline');
      },
      syncPlugins: (_) => events.add('sync plugins'),
      pullSignIns: () async => events.add('pull sign-ins'),
      syncFolders: () => events.add('folders'),
    );
    await t.pump();
    if (paired) {
      expect(step.value.words, 'Starting Uplink');
      expect(DeskHandover.retry, isNotNull);
    } else {
      expect(step.value.words, 'Syncing your account…');
      await t.pump(const Duration(seconds: 14));
      expect(app.choice(Account.desktopSyncKey, ''), 'history');
      await t.pump(const Duration(seconds: 1));
    }
    final after = await starting;
    expect(app.choice(Account.desktopSyncKey, ''), isEmpty);
    expect(messagesRoot, dir);
    expect(events, [
      'messages',
      'link',
      if (paired) 'paired spaces',
      profile == _Profile.paired ? 'phone friends' : 'people',
      'plugins',
      'sync plugins',
      'pull sign-ins',
    ]);
    expect(KeptLists.instance.shares(ChatLinks.key), isTrue);
    expect(KeptLists.instance.shares('local-only'), isFalse);
    expect(CurlSync.instance.app, same(app));
    expect(HumanCheck.instance, isNotNull);
    expect(InboxNetwork.holding, HumanCheck.instance!.held);
    expect(Keys.instance.pushToTalk, isTrue);
    expect(SpaceGroups.instance.byId('work')?.name, 'Work');
    expect(calls.updateState()['phase'], 'idle');
    expect(DeskNotices.instance, isNotNull);
    after();
    await t.pump(const Duration(seconds: 1));
    final paced = paired && Platform.isMacOS;
    expect(events.contains('games'), !paced);
    await t.pump(const Duration(seconds: 2));
    expect(events.last, 'folders');
    await t.pump(const Duration(seconds: 2));
    expect(events.last, 'packs');
    if (paced) {
      await t.pump(const Duration(seconds: 1));
      expect(events.last, 'games');
    }
    calls.dispose();
    closed = true;
    expect(DeskHandover.retry, isNull);
    expect(t.takeException(), isNull);
    // Stop the recurring sign-in check before the test clock is torn down.
    CurlSync.instance.app = null;
  });
}
