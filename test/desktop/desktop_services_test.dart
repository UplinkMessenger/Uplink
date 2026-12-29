// What a computer brings up once its storage is read (startDesktopServices in lib/desktop/main.dart): a service that
// fails must not stop the others, and optional work waits. Runs once for each kind of profile.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/analytics/analytics.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart' show Circle, CircleManifest, Circles;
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
import 'package:ghost_messaging/chat/kept_lists.dart';
import 'package:ghost_messaging/app/keys.dart';
import 'package:ghost_messaging/ai/local_ai.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/packs/resource_pack.dart';
import 'package:ghost_messaging/plugins/live/host.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart' show InstalledPlugins;
import 'package:ghost_messaging/plugins/progress/host.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/topics/chat_map_warmup.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/remote_call.dart';
import 'package:ghost_messaging/voice/space_groups.dart';

import '../support/list_harness.dart';
import '../support/listed_friends.dart';

class _LocalLink extends PhoneLink {
  _LocalLink(DeskStore store, this.started) : super(store: store, name: 'Offline desktop');
  final List<String> started;
  @override
  Future<void> start() async => started.add('link');
}

// Keep the real change notifications and empty store used by both plugin hosts.
// Only replace the disk load in these offline sessions.
class _PluginLoader extends InstalledPlugins {
  _PluginLoader(this.events);
  final List<String> events;
  @override
  bool loaded = false;
  @override
  Future<void> load(AppState app, {required String appVersion, Duration? within}) async {
    events.add('plugins');
    loaded = true;
    notifyListeners();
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

class _CallPresence extends Fake implements RemoteCall {
  int watches = 0;
  @override
  void watch() => watches++;
}

class _PhoneFriends extends Buddies {
  _PhoneFriends(this.events) : super(ListedFriends());
  final List<String> events;
  @override
  Future<void> start() async => events.add('phone friends');
}

enum _Profile { firstSync, paired, adopted, returning, localSpaces }

void main() {
  for (final profile in _Profile.values) {
    _session(profile);
  }
}

void _session(_Profile profile) {
  testWidgets('desktop isolates unavailable services, binds inbox settings and defers optional work (${profile.name})', (t) async {
    final local = profile == _Profile.localSpaces;
    final paired = profile == _Profile.paired || profile == _Profile.adopted || local;
    final returning = profile != _Profile.firstSync;
    final events = <String>[], seed = 'c' * 64;
    final dir = Directory.systemTemp.createTempSync('uplink-offline-session-');
    final store = DeskStore(dir, keychain: false);
    final link = _LocalLink(store, events);
    final calls = LinkCalls(link, store);
    final update = MacUpdates.standing(
      phase: MacUpdatePhase.idle,
      installed: const InstalledMac(version: '0.0.1', build: 1, dir: 'unused'),
    );
    final previousPresence = RemoteCall.instance;
    final callPresence = _CallPresence();
    RemoteCall.instance = callPresence;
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
      ..set(Account.desktopSyncKey, returning ? '' : 'history')
      ..set('me_username', profile == _Profile.returning ? 'robin' : '')
      ..setFlag(Analytics.shareKey, false)
      ..setFlag('chat_map_summaries', false)
      ..setFlag('push_to_talk', true)
      ..set('circles', jsonEncode([if (local) Circle(seed: seed, owner: '', manifest: CircleManifest(owner: '', version: 1, name: 'Past')).toJson()]))
      ..set('circles_joined', '{"$seed":1740000000000}')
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
    final plugins = _PluginLoader(events);
    InstalledPlugins.instance = plugins;
    GamePresence.instance = _Games(events);
    ResourcePacks.instance = _Packs(events);
    var closed = false;
    addTearDown(() {
      LiveHost.shutdown();
      ProgressHost.shutdown();
      plugins.dispose();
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
      RemoteCall.instance = previousPresence;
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
    Future<VoidCallback> start() => startDesktopServices(
      (
        desktop: desktop,
        alone: !paired,
        own: profile == _Profile.adopted ? DeskOwnCalls(calls, dir, keychain: false) : null,
        ownDir: dir,
        step: step,
        inset: returning ? 12 : 0,
      ),
      startMessages: (root) async {
        events.add('messages');
        messagesRoot = root;
        throw const FileSystemException('unavailable');
      },
      connectPairedSpaces: local ? null : (state) {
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
    // What looks whether the computer slept, and the local spaces services, live for the life of the process. This
    // isolated session has no joined channels or hub. Retire its periodic maintenance with the session instead of
    // leaving it on the test clock.
    final periodic = <Timer>[];
    final starting = runZoned(start, zoneSpecification: ZoneSpecification(
      createPeriodicTimer: (_, parent, zone, duration, callback) {
        final timer = parent.createPeriodicTimer(zone, duration, callback);
        periodic.add(timer);
        return timer;
      },
    ));
    await t.pump();
    if (returning) {
      expect(step.value.words, 'Starting Uplink');
      expect(DeskHandover.retry, paired ? isNotNull : isNull);
      // AgentsManager.start cancels the previous session's stream subscription. The completed
      // cancellation future resumes in the root zone. Let that turn finish before pumping the
      // new session's work, without advancing the clock that measures the optional services.
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      await t.pump();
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
      if (paired && !local) 'paired spaces',
      profile == _Profile.paired || local ? 'phone friends' : 'people',
      'plugins',
      'sync plugins',
      'pull sign-ins',
    ]);
    expect(KeptLists.instance.shares(ChatLinks.key), isTrue);
    expect(KeptLists.instance.shares('inbox_slack_pinned'), app.choice('acct_address', '').isNotEmpty);
    final shares = KeptLists.instance.shares;
    final previousAccount = app.choice('acct_address', '');
    app.keep('acct_address', 'local-fixture');
    expect(shares('inbox_slack_pinned'), isTrue);
    app.keep('acct_address', '');
    expect(shares('inbox_slack_pinned'), isFalse);
    expect(shares(ChatLinks.key), isTrue);
    expect(shares('${ChatLinks.key} '), isFalse);
    app.keep('acct_address', previousAccount);
    expect(AppCore.of(app).signIns, same(CurlSync.instance));
    expect(HumanCheck.instance, isNotNull);
    expect(InboxNetwork.holding, HumanCheck.instance!.held);
    expect(Keys.instance.pushToTalk, isTrue);
    expect(SpaceGroups.instance.byId('work')?.name, 'Work');
    expect(calls.updateState()['phase'], 'idle');
    expect(DeskNotices.instance, isNotNull);
    after();
    await t.pump(const Duration(seconds: 1));
    final paced = returning && Platform.isMacOS;
    expect(events.contains('games'), !paced);
    await t.pump(const Duration(seconds: 2));
    expect(events.last, 'folders');
    await t.pump(const Duration(seconds: 2));
    expect(events.last, 'packs');
    if (paced) {
      await t.pump(const Duration(seconds: 1));
      expect(events.last, 'games');
    }
    if (local) {
      expect(callPresence.watches, 1);
      expect(Voice.instance.app, same(app));
      expect(Voice.instance.channels, isEmpty);
      expect(Circles.instance.joinedAt(seed), 1740000000000);
      expect(Circles.instance.all.single.name, 'Past');
    }
    for (final timer in periodic) {
      timer.cancel();
    }
    calls.dispose();
    closed = true;
    expect(DeskHandover.retry, isNull);
    expect(t.takeException(), isNull);
    // What the core wakes for ends before the test's clock does.
    await AppCore.of(app).running.end();
  });
}
