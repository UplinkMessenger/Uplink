import '../chat/hidden_chats.dart';
import '../topics/chat_map_warmup.dart';
import '../ui/people/username_prompt.dart' show usernamePromptLive;
import 'links.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../ai/qwen.dart';
import '../ai/summary_pacer.dart';
import 'summary_cpu.dart';
import 'mac_quit.dart';
import '../inbox/sign_in_page.dart';
import '../inbox/td_json.dart' show TdJson;
import '../platform_info.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../games/game_activity.dart';
import '../appearance/accent.dart';
import '../account/account.dart';
import '../api/methods.dart' show startAgentsGateway;
import '../app_lock/app_lock.dart';
import '../app/app_seen.dart';
import '../app_core.dart';
import '../app_state.dart';
import '../kit/settings_css.dart';
import '../appearance/looks.dart';
import '../packs/resource_pack.dart';
import '../ui/common/app_scale.dart';
import '../ui/common/text_scale.dart';
import '../main.dart' show InkOverrides, ghostTypography, startAppInbox;
import '../app/sounds.dart';
import '../app/keys.dart';
import '../net/net.dart';
import '../net/p2p/node_factory.dart';
import '../sms.dart';
import '../ai/summaries.dart';
import '../ui/account/app_lock_ui.dart' show AppLockGate;
import '../ui/calls/call_mini.dart' show CallMiniFrame;
import '../ui/calls/call_moved_note.dart';
import '../ui/calls/whispers.dart';
import '../ui/calls/remote_call_ui.dart';
import '../files/files.dart' show FilesShareIn;
import '../ui/inbox/phone_code_window.dart';
import '../ui/inbox/sign_in_asks.dart';
import '../ui/settings/performance_row.dart';
import '../ui/chat/composer_effects.dart';
import '../ui/shell/window_chrome.dart';
import 'ui/desk_title_bar.dart';
import 'ui/launch_splash.dart';
import 'window_size.dart';
import '../app_version.dart' show appVersion;
import '../analytics/analytics.dart';
import 'desk.dart';
import 'link/link.dart';
import 'notices.dart';
import 'platform.dart';
import 'remote.dart';
import '../voice/channels.dart';
import '../voice/recorder.dart' show CallRecorder;
import 'store.dart';
import 'ui/shell.dart';
import '../ui/inbox/connect_apps.dart' show connectNetwork;
import '../ui/account/desk_setup.dart' show DeskSetup;
import '../ui/shell/update_banner.dart';
import '../ui/shell/required_version_gate.dart';
import 'ui/wizard.dart';
import '../inbox/chat_links.dart';
import '../inbox/curl_sync.dart';
import '../inbox/inbox.dart';
import '../chat/kept_lists.dart';
import '../circles/circles.dart';
import '../files/files_store.dart' show FilesStore;
import '../files/folder_sync.dart';
import 'gm_web.dart';
import 'updates.dart';
import 'wake_watch.dart';
import '../friends/people.dart';
import '../perf/pictures_away.dart';
import '../plugins/pack/pack.dart' show InstalledPlugins;
import '../plugins/live/host.dart';
import '../plugins/progress/host.dart';
import '../plugins/plugin_sync.dart' show PluginSync;
import '../plugins/human_check.dart' show startHumanCheck;
import 'desk_texts.dart';
import 'own_calls.dart';
import '../friends/buddies.dart';
import '../friends/friends.dart';
import '../me/me.dart';
import '../standalone/standalone.dart';
import '../standalone/unreadable.dart';
import '../friends/handover.dart' show DeskHandover;
import '../work/work_sync.dart';
import '../standalone/welcome.dart';
import '../ui/account/account_screens.dart' show RestartScreen, SignInScreen;
import '../ui/common/common.dart' show RightClick, push, toast, Choice, showChoices;
import '../ui/settings/sync_watch.dart' show ColdSyncWatch;
import '../art/app_icon.dart';
import '../inbox/workspaces.dart' show InboxWorkspaces;
import '../net/kept_files.dart' show keptBase, keptDir;
import 'review_sync.dart';
import 'ui/link_offer.dart';
import '../l10n/words.dart';
import '../net/tunnel/tunnel.dart' show Tunnel, TunnelHttpOverrides;
import '../stardust/stardust_v2.dart';
import '../store_build.dart';
import '../ui/motion/motion.dart' show ThemeWash;

/// How long a window's size stands still before the theme is worked out for it. Null in a test that sizes a window
/// and looks at once.
Duration? deskResizeSettle = const Duration(milliseconds: 120);

/// The profile and window are ready when the desktop services start. Their
/// return value starts the optional work deferred until after the first frame.
typedef DesktopLaunch = ({
  DesktopApp desktop,
  bool alone,
  DeskOwnCalls? own,
  Directory ownDir,
  ValueNotifier<SplashStep> step,
  double inset,
});

/// The native window supplies its transparent margin and can reserve the full
/// window behind the splash. Declining expansion uses the ordinary handoff.
typedef DesktopSplashWindow = ({Future<double> Function() inset, Future<bool> Function() expand});

/// Uplink on a computer (docs/app/desktop.md). The phone's screens,
/// with the link to the phone where the phone has Android: paired by a QR code, sealed between the two, over the
/// local network first and a relay when that fails.
///
/// Started with `GHOST_DESK_PEERS=host:port[,host:port]` it tries those addresses for the phone before any it finds
/// (an emulator's forwarded port; a network that hides the two from each other), `GHOST_DESK_DIR` keeps what it
/// keeps in another folder, and `GHOST_DESK_BONJOUR=off` leaves the local network unsearched.
///
/// [peers], [folder] and [bonjour] are the same three, for a test that starts the app itself
/// (integration_test/desk_live_test.dart). The app looks for a newer version of itself (updates.dart) unless
/// `GHOST_DESK_UPDATES=off` or [updates] is false, as it is for a test.
/// [startServices] can supply offline services while testing real profile loading
/// and the handoff from the splash to the main window.
Future<void> desktopMain({
  List<Peer>? peers,
  String? folder,
  bool? bonjour,
  bool updates = true,
  Widget? home,
  Future<VoidCallback> Function(DesktopLaunch) startServices = startDesktopServices,
  DesktopSplashWindow splashWindow = const (inset: DeskWindow.splashInset, expand: DeskWindow.expandSplash),
}) async {
  WidgetsFlutterBinding.ensureInitialized();
  PicturesAway.start();
  try {
    await _startDesktop(home: home, peers: peers, folder: folder, bonjour: bonjour, updates: updates, startServices: startServices, splashWindow: splashWindow);
  } on KeychainUnavailable {
    runApp(StoreUnreadableNotice(device: PlatformInfo.isMacOS ? 'Mac' : 'computer', keychain: true));
  } on DeskProfileUnavailable catch (error) {
    debugPrint('Desktop profile unavailable at ${error.path}: ${error.reason}');
    runApp(StoreUnreadableNotice(
      device: PlatformInfo.isMacOS ? 'Mac' : 'computer',
      title: 'Uplink couldn\'t open the selected profile folder.',
      detail: 'The profile path "${error.path}" is not accessible (${error.reason}). Nothing in the default profile was opened or changed.',
    ));
  }
}

String? _isolatedKeptBase;

Future<void> _startDesktop({
  Widget? home,
  List<Peer>? peers,
  String? folder,
  bool? bonjour,
  required bool updates,
  required Future<VoidCallback> Function(DesktopLaunch) startServices,
  required DesktopSplashWindow splashWindow,
}) async {
  // A right click remembered, so the menu it asks for opens beside the pointer (GMFB-140).
  RightClick.watch();
  // The stylesheets wait on nothing that is read below: asked for now, and waited for beside the person's choices,
  // where what went wrong with them is said.
  final accentsReady = AccentSheets.load()..ignore();
  // Every connection the app makes asks the tunnel first (lib/net/tunnel/tunnel.dart): through Tor or another relay
  // where the person chose one, straight otherwise. Installed before anything connects; what was chosen is read below.
  HttpOverrides.global = TunnelHttpOverrides();
  // The direct network's core, where this platform's builds carry it (the Mac's, Windows', Linux's; not an iPhone
  // paired as a computer): Direct is offered in Settings › Routes where this computer runs its own routes, and nothing
  // of the core is opened until it is switched on.
  if (p2pCoreHere) Net.p2pNode = makeP2pNode;
  final env = PlatformInfo.environment;
  final store = await DeskStore.forLaunch(macOS: PlatformInfo.isMacOS, folder: folder ?? env['GHOST_DESK_DIR']);
  final profile = store.profile;
  FilesStore.instance = FilesStore.forProfile(profile);
  FolderSync.useProfile(profile);
  final cache = core.deskCacheBase(
    profile: profile.isolated ? profile.keptCacheDir.path : null, current: keptBase, previous: _isolatedKeptBase,
  );
  keptBase = cache.base;
  _isolatedKeptBase = cache.previous;
  if (PlatformInfo.isMacOS) {
    MacQuit([TdJson.shutdown, store.flushPrefs]).attach();
  }
  // Closed to every other account on the computer before anything is written in it (DeskStore.closeFolder).
  await store.closeFolder();
  CallRecorder.reconcileWork();
  // What a computer of its own deletes everything of the person's under, when it does (lib/account/account.dart).
  AppAccountProfiles.appFolder = profile.dataDir.path;
  // The device's own model is kept beside everything else (lib/ai/qwen.dart).
  Qwen.folder = profile.dataDir.path;
  final envPeers = peers ?? [for (final p in core.deskGivenPeers(env['GHOST_DESK_PEERS'])) Peer(p.host, p.port)];
  final Map<String, String> prefs;
  try {
    prefs = await store.prefs();
  } catch (_) {
    return runApp(const StoreUnreadableNotice(device: 'computer'));
  }
  final link = PhoneLink(
    store: store,
    name: await MacPlatform.computerName(),
    app: appVersion,
    // Bonjour is the Mac's and the iPhone's (DeskChannels.swift); on Windows the phone is found by its address or the relay.
    finder: core.deskDiscovery(
      enabled: bonjour, preference: env['GHOST_DESK_BONJOUR'], mac: PlatformInfo.isMacOS, ios: PlatformInfo.isIOS,
    ) ? BonjourFinder() : null,
    given: [...envPeers, ?Peer.parse(prefs['peer'] ?? '')],
  );
  final calls = LinkCalls(link, store);
  await calls.init(deferMirror: true);
  // With no phone linked, the computer is Uplink of its own, as an iPhone is (lib/standalone): friends by username,
  // circles, Telegram and Signal, answered here. Linking a
  // phone later is a step of its own, and the app opens again on its link (restartApp).
  //
  // Linked or not, a computer with an account of its own stays itself: the phone's texts are laid beside its own
  // conversations (DeskTexts), and nothing of the phone's takes its place. Only a computer linked before this, the
  // old way, is the phone's: one that
  // has taken on the phone's identity keeps it as its own (DeskOwnCalls, below), and one linked before it had a
  // username of its own takes the phone's identity once, as it always did.
  final paired = await store.load() != null;
  final ownDir = Directory('${store.dir.path}/own');
  final core.DeskProfileOrigin origin = (
    adoption: paired ? DeskOwnCalls.adoptedIn(ownDir) : null,
    review: const bool.fromEnvironment('UPLINK_REVIEW'),
    mac: PlatformInfo.isMacOS,
    vault: store.keychain,
    defaultDir: store.dir.path == DeskStore.defaultDir().path,
  );
  var opening = core.deskOpening(origin, null);
  ReviewSync? review;
  if (opening.prepareReview) {
    review = ReviewSync(store.dir);
    await review.prepare(() => keptDir('spaces'));
  }
  if (opening.source == core.DeskProfileSource.inspect) {
    final mine = StandaloneCalls(Directory('${store.dir.path}/standalone'), keychain: store.keychain, updates: calls);
    try {
      await mine.loadAgain();
    } on KeychainUnavailable {
      rethrow;
    } catch (why) {
      // What it keeps couldn't be read: said, and nothing started, so nothing is written over it.
      return runApp(StoreUnreadableNotice.of(why, device: 'computer'));
    }
    // A worker makes a long record ([StandaloneCalls]), and a quit asked for meanwhile would leave it unwritten.
    MacQuit.also(mine.flushed);
    final username = '${(await mine.invokeMethod<Map>('prefs'))?['me_username'] ?? ''}';
    opening = core.deskOpening(origin, username);
    if (opening.source == core.DeskProfileSource.local) {
      Sms.calls = opening.phoneTexts ? DeskTexts(mine, calls) : mine;
      Sms.standalone = true;
      Sms.phoneTexts = opening.phoneTexts;
    }
  }
  // Where a voice message the Mac is playing has got to, told to the screens as the phone tells its own.
  MacPlatform.listenToVoice((m) => Sms.instance.voice.add(VoicePlayback.from(m)));
  // Paired, and the phone has handed over its identity (lib/desktop/own_calls.dart):
  // friends by username and the routes are this computer's own, texts the phone's.
  DeskOwnCalls? own;
  if (opening.source == core.DeskProfileSource.adopted) {
    own = DeskOwnCalls(calls, ownDir, keychain: store.keychain);
    if (!await own.load()) return runApp(StoreUnreadableNotice.of(own.shut, device: 'computer'));
    MacQuit.also(own.chats.settled);
  }
  final alone = opening.source == core.DeskProfileSource.local;
  if (!alone) Sms.calls = own ?? calls;
  if (!alone && own == null) MacQuit.also(AppCore.beforeExit);
  // The look, for the launch splash (lib/desktop/ui/launch_splash.dart): it shows while the app looks for an update
  // and loads, in the window the Mac's and Windows' halves have
  // made small for it. Read only now that what answers the screens is chosen (Sms.calls, above): read before, as 0.10.0
  // did, the choices came from nowhere and every launch started with none, a computer of its own back at the welcome.
  final state = AppState();
  final loaded = await Future.wait<Object?>([accentsReady, state.load()]);
  // The language chosen, loaded before the first page is drawn (lib/l10n/words.dart, GMFB-32).
  final lock = AppLock.start(state, folder: store.dir, keychain: store.keychain);
  // Asked for beside the language, and waited for below, where what went wrong with it is said.
  lock.ignore();
  await Words.instance.follow(state);
  // How the app's connections leave this device, where the person chose a way (Settings › Privacy): started before
  // anything connects to the relay. Connections asked for before this wait for it.
  await Tunnel.instance.useForApp(state, install: false);
  final accents = loaded[0]! as AccentSheets;
  final sheet = accents.base;
  installSettingsStyles(sheet);
  // The app's lock (GMFB-46, lib/app_lock), read before the app is drawn: with a PIN set it opens locked, once the
  // splash is done. Its record uses the same storage as the pairing's key.
  await lock;
  await HiddenChats.start();
  final step = ValueNotifier<SplashStep>((words: 'Starting Uplink', progress: null));
  final inset = await splashWindow.inset();
  final splashSheet = accents.of(state);
  Widget splash(Animation<double> signal) =>
      DesktopSplashApp(sheet: splashSheet, state: state, step: step, inset: inset, signal: signal);
  runApp(LaunchHandoff(splash: splash));
  // The app's own updates, looked for before anything else, as Discord does: a version found is brought down and
  // restarted into from the splash. Offline, or with nothing new, the app opens as it is and goes on looking every few
  // hours. A Mac swaps in the Mac's zip; Windows runs the new installer from satellite.im, silently; Linux swaps in the
  // folder's new archive, or for the .deb says the command that installs it (GMFB-32).
  final machine = core.deskMachine(PlatformInfo.operatingSystem, updates);
  final macUpdates = machine.updates ? MacUpdates.fromEnvironment(env, windows: PlatformInfo.isWindows, linux: PlatformInfo.isLinux) : null;
  // Made ready beside the rest of the start, for the list's first texts.
  unawaited(core.readyTextRules());
  InstalledPlugins.instance = InstalledPlugins(root: profile.subdirNative('plugins'));
  if (macUpdates != null) {
    InstalledPlugins.instance.prepare(appVersion);
    await checkAtLaunch(macUpdates, step);
  }
  step.value = (words: 'Starting Uplink', progress: null);
  final desktop = DesktopApp(home: home, review: alone ? review : null, sheet: sheet, state: state, link: link, calls: calls, store: store, envPeers: envPeers, updates: macUpdates, accents: accents);
  final afterLaunch = await startServices((desktop: desktop, alone: alone, own: own, ownDir: ownDir, step: step, inset: inset));
  // Loaded: the window its own size again, and the app in it; on its own with no username yet, the small window for
  // signing up or in (lib/desktop/window_size.dart).
  // As soon as it is loaded, however little of the logo's film has played. On a Mac the small window stands until the
  // app is laid out behind it, then its logo sends the signal the app comes up on (LaunchHandoff).
  final reveal = core.deskReveal(alone: alone, username: state.choice('me_username', ''), inset: inset);
  DeskWindow.orbitWelcome.value = DeskWindow.supportsOrbit && reveal.welcome;
  final expand = reveal.expand && await splashWindow.expand();
  if (!expand) await leaveSplashWindow(compact: reveal.welcome);
  usernamePromptLive = true;
  // Setting up a new computer signs in to the other apps as Connect does, each in the one sign-in window.
  DeskSetup.signIn = connectNetwork;
  // The service's own page in that window, where there is a view to show it in (macos/Runner/SignInPage.swift).
  SignInPage.here = machine.signIn;
  // The title strip bare from the first frame where the app opens on signing up, or on linking a phone again (DeskHome
  // says so for itself after each frame).
  DeskTitleBar.setup.value = reveal.setup ?? (link.phone == null);
  runApp(expand ? LaunchHandoff(splash: splash, app: desktop, still: state.motion == 'off', onRevealed: leaveSplashWindow) : desktop);
  Analytics.instance.measureFirstFrame();
  WidgetsBinding.instance.addPostFrameCallback((_) => afterLaunch());
}

/// Bring up the desktop session after storage, keeping optional integrations
/// independent of the inbox. Hosts can supply their own service adapters.
Future<VoidCallback> startDesktopServices(
  DesktopLaunch launch, {
  Future<void> Function(Directory)? startMessages,
  Future<void> Function(AppState)? connectPeople,
  Future<void> Function(AppState)? connectPairedSpaces,
  void Function(AppState)? syncPlugins,
  Future<void> Function()? pullSignIns,
  VoidCallback? syncFolders,
}) async {
  final (:desktop, :alone, :own, :ownDir, :step, :inset) = launch;
  final store = desktop.store, calls = desktop.calls, state = desktop.state, link = desktop.link;
  final macUpdates = desktop.updates;
  final machine = core.deskMachine(PlatformInfo.operatingSystem, macUpdates != null);
  for (final service in machine.boot) {
    switch (service) {
      case core.DeskBoot.messages:
        GmWeb.instance.changed.stream.listen(Sms.instance.changes.add);
        unawaited(Future<void>.sync(() => (startMessages ?? GmWeb.instance.start)(store.dir)).catchError((Object error) {
          debugPrint('Google Messages startup failed: ${error.runtimeType}');
        }));
      case core.DeskBoot.attach:
        link.attach(AppCore.of(state));
      case core.DeskBoot.mirror:
        await calls.openMirror();
      case core.DeskBoot.link:
        await link.start();
      case core.DeskBoot.sounds:
        Sounds.instance.start(state);
      case core.DeskBoot.summaries:
        if (machine.cpu case final seconds?) {
          SummaryPacer.instance.cpuDelay = SummaryCpu(startup: Duration(seconds: seconds)).delay;
        }
        unawaited(Summaries.instance.start(state));
      case core.DeskBoot.mapWarmup:
        ChatMapWarmup.instance.start(state);
      case core.DeskBoot.notices:
        DeskNotices.start(state);
      case core.DeskBoot.keys:
        Keys.instance.start(state);
      case core.DeskBoot.lists:
        ChatLinks.instance.app = state;
        KeptLists.instance.shares = (key) => core.deskShareList(
          key: key, links: ChatLinks.key, account: state.choice('acct_address', ''),
        );
        KeptLists.instance.app = state;
    }
  }
  final schedule = core.deskSchedule((
    alone: alone, own: own != null, phone: Sms.phoneTexts, initial: state.choice(Account.desktopSyncKey, ''),
    mac: PlatformInfo.isMacOS, ios: PlatformInfo.isIOS, splash: inset > 0, motion: state.motion, username: state.choice('me_username', ''),
  ));
  if (schedule.first) step.value = (words: 'Syncing your account…', progress: null);
  final local = <Future<void>>[];
  for (final service in schedule.services) {
    switch (service) {
      case core.DeskLocalService.people:
        local.add(Future<void>.sync(() => (connectPeople ?? startPeople)(state)));
      case core.DeskLocalService.phoneAccount:
        DeskPhoneAccount.watch(link, calls);
      case core.DeskLocalService.pairedSpaces:
        local.add(Future<void>.sync(() => connectPairedSpaces?.call(state) ??
            Voice.instance.start(state).then((_) => Circles.instance.start(state))));
      case core.DeskLocalService.ownFriends:
        local.add(Future<void>.sync(() => (connectPeople ?? startOwnFriends)(state)));
      case core.DeskLocalService.phoneFriends:
        local.add(Buddies.instance.start());
        startLater(state);
      case core.DeskLocalService.handover:
        calls.attachHandover(watchDeskHandover(link, calls, own, ownDir, store.keychain, state));
      case core.DeskLocalService.wake:
        final woken = WakeWatch(resume: Net.instance.resume, hub: () => Net.instance.hub?.state.value);
        Timer.periodic(woken.every, (_) => woken.look());
        AppSeen.follow();
        AppSeen.now.addListener(woken.look);
    }
  }
  final peopleUp = Future.wait<void>(local).then<void>((_) {}, onError: (Object error) {
    debugPrint('Desktop conversation startup failed: $error');
  });
  if (!StoreBuild.on && (alone || own != null)) {
    // Stardust on chain (lib/stardust/stardust_v2.dart): the Uplink wallet links itself once the relay says the chain is
    // the only ledger, and spends by signature are followed to the end.
    StardustV2.instance.watch();
  }
  late final Future<void> networksUp, inboxUp;
  for (final service in schedule.connect) {
    switch (service) {
      case core.DeskConnect.inbox:
        networksUp = startAppInbox(state,
            launchDelay: schedule.pace ? LaunchHandoff.settle + LaunchHandoff.signal : Duration.zero,
            launchSpacing: Duration(milliseconds: schedule.spacing));
        // Preserve any failure until syncDesktopInbox can observe it.
        networksUp.ignore();
      case core.DeskConnect.humanCheck:
        startHumanCheck(state);
      case core.DeskConnect.watchInbox:
        DeskNotices.instance?.watchInbox();
      case core.DeskConnect.updates:
        if (macUpdates != null) calls.attachUpdates(macUpdates);
      case core.DeskConnect.plugins:
        await InstalledPlugins.instance.load(state, appVersion: appVersion);
      case core.DeskConnect.analytics:
        Analytics.instance.start(state, appVersion: appVersion);
      case core.DeskConnect.links:
        unawaited(DeskLinks.start());
      case core.DeskConnect.pluginSync:
        (syncPlugins ?? PluginSync.instance.start)(state);
      case core.DeskConnect.gateway:
        await startAgentsGateway(state);
        ProgressHost.start(state);
        LiveHost.start(state);
      case core.DeskConnect.signIns:
        CurlSync.instance.begin(state);
      case core.DeskConnect.pull:
        inboxUp = syncDesktopInbox(link, networksUp, pullSignIns ?? CurlSync.instance.pull);
      case core.DeskConnect.initial:
        await waitForDesktopSync(state, step, local: Future.wait<void>([peopleUp, inboxUp]), account: Me.instance.firstSync);
    }
  }
  // Keep optional disk scans and process enumeration out of the first frame.
  return () {
    Timer(Duration(seconds: schedule.games), () => GamePresence.instance.start(state));
    Timer(Duration(seconds: schedule.folders), syncFolders ?? FolderSync.instance.start);
    Timer(Duration(seconds: schedule.packs), () => unawaited(ResourcePacks.instance.start(state)));
  };
}

/// Let the first sync cover connections while adapters are still starting.
/// Later, pull once per offline-to-online transition. A failed sync must not
/// prevent the next connection from trying again.
Future<void> syncDesktopInbox(PhoneLink link, Future<void> networksUp, Future<void> Function() pull) async {
  Future<void> sync() async {
    try {
      await pull();
    } catch (error) {
      debugPrint('Inbox sync failed: $error');
    }
  }

  var status = core.deskInboxLink(online: link.online);
  link.addListener(() {
    status = core.deskInboxLink(prior: status, online: link.online);
    if (status.pull) unawaited(sync());
  });
  try {
    await networksUp;
    status = core.deskInboxLink(prior: status, online: link.online, started: true);
  } catch (error) {
    status = core.deskInboxLink(prior: status, online: link.online, started: false);
    debugPrint('Inbox startup failed: $error');
  }
  if (status.pull) await sync();
}

/// While linked: the phone's identity asked for once (then the app opens again on it, with friends of its own), and
/// after that each side's friends by username taken in by the other each time the two connect (lib/friends/
/// handover.dart). A phone from before handovers is left as it is: the computer asks it for friends as before.
/// Returns a callback to stop monitoring this phone.
VoidCallback watchDeskHandover(PhoneLink link, LinkCalls calls, DeskOwnCalls? own, Directory ownDir, bool keychain, AppState state, {Future<void> Function()? relaunch}) {
  core.DeskExchange? exchange;
  // Keep the large immutable buffer here. The core owns its settlement
  // and decides whether a later exchange can use the phone's stamp.
  String? snapshot;
  void event(core.DeskExchangeEvent event, {String? stamp, bool? unchanged}) {
    final next = core.deskExchange(
      prior: exchange!, event: event, stamp: stamp, now: DateTime.now().microsecondsSinceEpoch, unchanged: unchanged,
    );
    exchange = next;
    if (!next.settled) snapshot = null;
  }

  // The account's key as last kept here in this run ('' where it was let go of).
  String? keptKey;
  // Where the handover stands, for Settings › Me: waiting, old, asking, failed (with why), done.
  void say(String phase, [String? problem]) => DeskHandover.state.value = (phase: phase, problem: problem);
  Future<void> go({bool asked = false, bool changed = false}) async {
    final turn = core.deskMeet((
      prior: exchange, online: link.online, changed: changed, supported: calls.caps.contains('handover'),
      adopted: own != null, asked: asked, now: DateTime.now().microsecondsSinceEpoch,
      same: snapshot == own?.buddyJson,
    ));
    exchange = turn.state;
    final step = turn.step;
    switch (step) {
      case core.HandoverStep.idle: return;
      case core.HandoverStep.waiting: return say('waiting');
      case core.HandoverStep.old: return say('old');
      default: break;
    }
    var completed = false;
    try {
      if (own == null) {
        say('asking');
        final h = await Sms.instance.handover(const {});
        final acceptance = core.deskAcceptIdentity('${h['scalar'] ?? ''}');
        if (acceptance == null) {
          say('failed', 'Your phone didn\'t hand over who you are.');
          return;
        }
        for (final action in acceptance.steps) {
          switch (action) {
            case core.DeskHandoverAction.identity:
              await DeskOwnCalls.adopt(ownDir, h, keychain: keychain);
            case core.DeskHandoverAction.profile:
              _takeMe(state, h['me']);
            case core.DeskHandoverAction.sync:
              state.set(acceptance.sync.name, acceptance.sync.value);
            case core.DeskHandoverAction.done:
              say('done');
            case core.DeskHandoverAction.flush:
              await Sms.instance.prefsWritten();
            case core.DeskHandoverAction.restart:
              await restartApp(relaunch: relaunch);
          }
        }
        return;
      }
      // What this computer stood at before: the friends it knew, and whether it held the account's key for copies.
      final had = own.buddyJson, keyed = _holdsMine();
      // With this computer's name on the hub, so the phone doesn't take it for a device using the account that isn't on its
      // list (lib/account/strangers.dart): it sends the account copies as any device of it does.
      List<core.DeskRemoved> removed() => [for (final e in Buddies.instance.gone.entries) (id: e.key, at: e.value)];
      Future<Map<String, dynamic>> ask({String? have, String? buddies}) {
        final request = core.deskBuddyRequest(
          mark: have, buddies: buddies, gone: buddies == null ? const [] : removed(), mine: Net.instance.id, device: Net.instance.deviceName,
        );
        return Sms.instance.handover((jsonDecode(request) as Map).cast<String, Object?>());
      }
      var r = step == core.HandoverStep.check ? await ask(have: turn.state.stamp) : const <String, dynamic>{};
      // Whole, both ways, unless the phone's list is the one it gave last and this computer's the one the phone took in:
      // the two are put together by each side, so one changed on either is put to the other's.
      if (!core.deskRoster(jsonEncode(r), const []).same) {
        event(core.DeskExchangeEvent.flush);
        final sent = snapshot = own.buddyJson;
        r = await ask(buddies: sent);
        final roster = core.deskRoster(jsonEncode(r), removed());
        if (roster.buddies case final theirs?) {
          await Buddies.instance.join(theirs, gone: {for (final e in roster.gone) e.id: e.at});
        }
        // Where it is another now, by what the phone said or by a friend made here meanwhile, it goes to the phone once more.
        event(core.DeskExchangeEvent.joined, stamp: roster.stamp, unchanged: own.buddyJson == sent);
      }
      // The phone's account, as it is now (a phone from before says nothing, and what was known stays).
      final copy = core.deskPhoneCopy(
        reply: jsonEncode({'account': r['account'], 'me': r['me']}),
        mine: Net.instance.id, signedIn: state.choice('acct_address', '').isNotEmpty,
      );
      if (copy.account) {
        own.takePhoneAccount(r['account']);
        if (copy.lists case final key?) unawaited(Me.instance.takeListsKey(key));
        final action = core.handoverKey(
          sameAccount: copy.same, hasKey: copy.valid, hasAddress: copy.address,
          held: _holdsMine(), unchanged: keptKey == copy.key, cleared: keptKey == '',
        );
        if (action != core.CopyKey.keep) {
          final value = action == core.CopyKey.replace ? copy.key : '';
          await Sms.instance.secretKeep(Me.mineSecret, value);
          await Net.instance.rereadMine();
          keptKey = value;
        }
        await WorkSync.phoneChanged(state, same: copy.same, cleared: !copy.address, keyed: copy.valid);
      }
      // And who this is, as the phone says it, where this computer has none: one lost here comes back, and a username
      // taken on the phone after the handover is this computer's too. One changed here is left as it is.
      // Only while this computer is still the phone's identity (not one signed in to another account here).
      final me = r['me'];
      if (copy.same) _takeMe(state, me, onlyMissing: true);
      // What was said while this computer could keep none of it is asked for now (lib/friends/friends.dart): with the
      // account's key newly here it is one of the account's devices from this moment, and asks for what they hold and
      // what it missed; with friends it had not heard of, what they said was passed over while they were nobody here.
      switch (core.handoverCatchUp(keyed: keyed, held: _holdsMine(), before: had, after: own.buddyJson)) {
        case core.CatchUpWith.account: Friends.instance.nowOfAccount();
        case core.CatchUpWith.friends: Friends.instance.catchUpAgain();
        case core.CatchUpWith.nobody: break;
      }
      completed = true;
    } catch (e) {
      // Asked again as the link comes and goes, and every little while; why it failed is shown in Settings › Me
      // (DartAsk's words: most often "Open Uplink on your phone, then try again.").
      if (own == null) say('failed', core.deskHandoverProblem('$e'));
    } finally {
      event(completed ? core.DeskExchangeEvent.synced : core.DeskExchangeEvent.finish);
    }
  }

  if (own != null) say('done');
  void retry() => unawaited(go(asked: true));
  var supported = calls.caps.contains('handover');
  void changed() {
    supported = calls.caps.contains('handover');
    // Another phone, or another Uplink on the same one, may be at the other end when the link comes back.
    unawaited(go(changed: true));
  }

  DeskHandover.retry = retry;
  link.addListener(changed);
  // The link may be up before this watcher starts. Capabilities also arrive
  // after connection and LinkCalls announces them with a full refresh.
  final capabilities = Sms.instance.changes.stream.listen((thread) {
    if (core.deskHandoverChanged(thread: thread, supported: supported, available: calls.caps.contains('handover'))) changed();
  });
  if (link.online) changed();
  final timer = Timer.periodic(Duration(seconds: core.deskHandoverPoll()), (_) => changed());
  return () {
    timer.cancel();
    unawaited(capabilities.cancel());
    link.removeListener(changed);
    if (DeskHandover.retry == retry) DeskHandover.retry = null;
  };
}

/// Whether the key the account's devices seal copies to each other with is held here (Net.mine).
bool _holdsMine() {
  final id = Net.instance.id;
  return id != null && Net.instance.byId(id) != null;
}

/// The phone's username, name and line ([answerHandover]'s `me`) taken on here: each the phone has and this computer has
/// not the same, or with [onlyMissing] each this computer has none of.
///
/// What was taken is kept (`me_from_phone`): a field emptied here on purpose (a username given up) is not filled again
/// with the same the phone still says, only with something new from it.
void _takeMe(AppState state, Object? me, {bool onlyMissing = false}) {
  if (me is! Map) return;
  final changes = core.handoverProfile(
    kept: state.choice('me_from_phone', '{}'),
    current: [for (final key in const ['me_username', 'me_display', 'me_bio']) (name: key, value: state.choice(key, ''))],
    phone: jsonEncode(me),
    onlyMissing: onlyMissing,
  );
  for (final change in changes) {
    state.set(change.name, change.value);
  }
}

/// The computer's app, once the splash is done: the phone's own screens over the link to the phone, with the
/// pairing wizard, the welcome or the frame as things stand ([DeskHome]).
class DesktopApp extends StatefulWidget {
  final ReviewSync? review;
  /// An isolated development entry point can exercise a page before account setup.
  final Widget? home;
  const DesktopApp({super.key, this.home, this.review, required this.sheet, required this.state, required this.link, required this.calls, required this.store, this.envPeers = const [], this.updates, this.accents, this.relaunch});
  final TokenSheet sheet;

  /// The stylesheets with the bubble colour chosen everywhere as the accent (lib/appearance/accent.dart); [sheet] alone where
  /// not given.
  final AccentSheets? accents;
  final AppState state;
  final PhoneLink link;
  final LinkCalls calls;
  final DeskStore store;

  /// Addresses of the phone given in the environment as the app was started, kept apart from those typed in Settings.
  final List<Peer> envPeers;
  final MacUpdates? updates;

  /// In place of opening the app again (restartApp), for a test.
  final Future<void> Function()? relaunch;

  @override
  State<DesktopApp> createState() => _DesktopAppState();
}

class _DesktopAppState extends State<DesktopApp> {
  /// This copy's navigator, its own: files dropped on the window are asked about on it (FilesShareIn). A key shared by
  /// every copy (a static one) carried one copy's pages, with the link they were made with, into the next mounted.
  final _navigator = GlobalKey<NavigatorState>(debugLabel: 'desk');

  /// Tells the title strip when a page comes to or goes from this navigator: its Back arrow closes it.
  final _rootWatch = DeskTitleBar.watch();

  /// Told of the pages opened and closed on the app's navigator: the same ones for as long as the app is drawn. Made
  /// anew in a build, as they were at every changed choice, they know nothing of the pages already open.
  /// Each page that opens asks for a look for a newer version, as on the phone.
  late final _observers = <NavigatorObserver>[UpdateWatch(), AnalyticsWatch(), _rootWatch];

  /// [pages] as they are: a call being recorded shows in its banner over the call, whose Mixer opens the tracks full
  /// screen (lib/ui/calls/recording_float.dart); nothing floats over the pages but the note that a call moved to another
  /// of the person's devices (lib/ui/calls/call_moved_note.dart, GMFB-50).
  Widget _recorded(Widget pages) {
    final body = CallMovedNote(child: RemoteCallNote(navigator: _navigator, child: WhisperLayer(child: ComposerEffects(child: pages))));
    final review = widget.review;
    if (review == null) return body;
    return ColdSyncWatch(
      visible: review.watching,
      progress: _syncProgress,
      onDismiss: () {
        setState(() => review.watching = false);
        unawaited(review.dismissMonitor());
      },
      child: body,
    );
  }

  @override
  void initState() {
    super.initState();
    LiveHost.navigator = _navigator;
    FilesShareIn.navigateWith(_navigator);
    SignInAsks.navigateWith(_navigator);
    PhoneCodeWindow.navigateWith(_navigator);
    final review = widget.review;
    if (review?.error != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final overlay = _navigator.currentState?.overlay;
        if (overlay == null) return;
        toast(overlay.context, review!.error!);
      });
    }
  }

  bool _savedMemberships = false;

  core.DeskAccountView get _memberships => core.deskAccountView(
    rooms: widget.review?.roomsOnly == true, saved: _savedMemberships, circles: Circles.instance.all.isNotEmpty,
    taken: widget.state.choice('acct_taken', '').isNotEmpty, loading: Circles.instance.loadingList, error: Account.instance.lastListError?.message,
  );

  String get _accountStatus => switch (_memberships.status) {
    core.DeskMemberships.rooms => 'Rooms only',
    core.DeskMemberships.saved => 'Using saved memberships',
    core.DeskMemberships.ready => '',
    core.DeskMemberships.fetching => 'Fetching circles…',
    core.DeskMemberships.limited => 'Account request limit reached',
    core.DeskMemberships.unavailable => 'Account list unavailable',
  };

  String _syncProgress() {
    final calls = Sms.calls;
    final own = calls is DeskTexts ? calls.own : calls;
    final chats = own is StandaloneCalls ? own.chats.all.length : 0;
    final discord = Inbox.instance.named('discord');
    final servers = discord is InboxWorkspaces ? (discord as InboxWorkspaces).everyWorkspace.length : 0;
    final count = Circles.instance.all.length;
    final status = _accountStatus;
    return '$chats ${chats == 1 ? 'DM' : 'DMs'} · $count ${count == 1 ? 'circle' : 'circles'} · $servers Discord servers${status.isEmpty ? '' : ' · $status'}';
  }

  Future<void> _loadMemberships(ReviewSync review) async {
    final app = widget.state;
    final account = app.choice('acct_address', '');
    final device = app.choice('acct_device', '');
    final circles = Circles.instance;
    try {
      final saved = await review.savedMemberships(account, device);
      if (!mounted || app.choice('acct_address', '') != account || app.choice('acct_device', '') != device) return;
      if (!_memberships.restore) return;
      if (await circles.fromAccount(saved) > 0) {
        setState(() {
          review.watching = true;
          _savedMemberships = true;
        });
        return;
      }
    } catch (_) {
      // Leave the recovery folder intact if it can't be read.
    }
    final context = _navigator.currentState?.overlay?.context;
    if (context != null && context.mounted) toast(context, 'No saved circle memberships available for this account.');
  }

  void _reviewSync() {
    final context = _navigator.currentState?.overlay?.context;
    final review = widget.review;
    if (context == null || review == null) return;
    final plan = core.deskReviewChoices(
      signedIn: widget.state.choice('acct_address', '').isNotEmpty, calling: Voice.instance.session != null,
      circles: Circles.instance.all.isNotEmpty, hangout: Voice.instance.channels.any((c) => c.hangout),
    );
    if (plan.gate == core.DeskReviewGate.signIn) {
      toast(context, 'Sign in to an Uplink account to restore your circles and chats.');
      return;
    }
    if (plan.gate == core.DeskReviewGate.leaveCall) {
      toast(context, 'Leave the call on this device before restarting Review.');
      return;
    }
    final recover = _memberships.recover;
    Future<void> restart({bool roomsOnly = false}) async {
      try {
        await AppCore.of(widget.state).keepOldSpaces(after: Duration.zero);
        await review.request(Sms.instance.restartApp, roomsOnly: roomsOnly);
      } catch (_) {
        if (context.mounted) toast(context, 'Could not restart Review. Try again.');
      }
    }
    showChoices(
      context,
      title: recover
          ? '$_accountStatus. Use circle memberships from the last reset to fetch room history from the relay, or clear the caches and start again.'
          : 'Clear all caches to restart with empty chat, circle and server lists. Replaying only rooms keeps memberships, DMs and servers. Both options keep sign-ins, drafts and a recovery copy.',
      choices: [
        if (recover) Choice('Use saved circle memberships', Lucide.circleDot, () => _loadMemberships(review)),
        if (plan.replay)
          Choice('Replay circles and spaces only', Lucide.circleDot, () => restart(roomsOnly: true)),
        Choice('Clear cache and restart', Lucide.refreshCw, () => restart()),
        Choice('Cancel', Lucide.x, () {}),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final DesktopApp(:relaunch, :link, :calls, :store, :envPeers, :updates, :state, :accents, :sheet) = widget;
    return DeskScope(
      relaunch: relaunch,
      link: link,
      calls: calls,
      store: store,
      envPeers: envPeers,
      updates: updates,
      child: AppScale(child: AppScope(
        state: state,
        child: ListenableBuilder(
          listenable: state,
          builder: (context, _) => WidgetsApp(
            title: 'Uplink',
            color: const Color(0xFF4F5BD5),
            debugShowCheckedModeBanner: false,
            navigatorKey: _navigator,
            pageRouteBuilder: <T>(RouteSettings settings, WidgetBuilder builder) => PageRouteBuilder<T>(settings: settings, pageBuilder: (context, _, _) => builder(context)),
            navigatorObservers: _observers,
            builder: (context, child) => Directionality(textDirection: Words.instance.direction, child: GlacierTheme(
              sheet: accents?.of(state) ?? sheet,
              attrs: ghostAttrs(state, 'desktop'),
              typography: ghostTypography(state.emoji),
              // A window being dragged larger or smaller keeps its tokens until it has stood still a moment: they,
              // and all that is drawn from them, were made anew at every frame of the drag
              // (docs/reports/performance-audit.md, finding 8).
              resizeSettle: deskResizeSettle,
              // A newer version says so in a banner across the window, under the title strip (lib/ui/shell/update_banner.dart).
              // On the Mac, the window's own title strip over everything (lib/desktop/ui/desk_title_bar.dart).
              // Over all of it, the title strip and toasts too, the lock screen while the app is locked
              // (lib/ui/account/app_lock_ui.dart, GMFB-46), with a strip of its own to move the window by.
              // The text size chosen in Settings, over every page, sheet and toast (GMFB-41, lib/ui/common/text_scale.dart).
              // Over all of that, while this copy is older than the least version let on, the cover that asks for the
              // update (lib/ui/shell/required_version_gate.dart).
              child: AppTextScale(child: InkOverrides(
                // Another theme spreads from where it was chosen (lib/ui/motion/light.dart).
                child: ThemeWash(child: RequiredVersionGate(desk: updates, dragStrip: true, child: AppLockGate(
                  dragStrip: true,
                  child: GlacierToastProvider(
                    // Under the title bar (the app's own strip on a Mac, the system's elsewhere), the Performance
                    // plugin's row while it is on (lib/ui/settings/performance_row.dart). All of it gives way to the call's mini
                    // window while the window is that (GMFB-41, lib/ui/calls/call_mini.dart), and is kept under it.
                    child: CallMiniFrame(
                      child: MacChrome.stripEnabled
                          // An overlay of the window's own over the strip and the pages, so what the strip's
                          // buttons open under themselves (the relay pill's map, lib/ui/network/relay_pill.dart) is drawn
                          // over the pages: the strip stands above the app's navigator and its overlay.
                          ? Overlay.wrap(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [DeskTitleBar(navigator: _navigator, onReviewSync: widget.review == null ? null : _reviewSync), Expanded(child: UnderStrip(child: UpdateUnder(child: PerformanceUnder(navigator: _navigator, child: _recorded(child!)))))]))
                          : UpdateUnder(child: PerformanceUnder(navigator: _navigator, child: _recorded(child!))),
                    ),
                  ),
                ),
              )))),
            )),
            home: widget.home ?? const DeskHome(),
          ),
        ),
      )),
    );
  }
}

/// What a computer opens on. With a phone linked as it started: the conversations, or the wizard once it has been
/// unpaired. On its own (Sms.standalone): a username first, then linking a phone offered once and passed by as
/// easily, then the conversations; a phone linked later, from here or Settings › Your phone, opens the app again on
/// it.
class DeskHome extends StatefulWidget {
  const DeskHome({super.key});

  @override
  State<DeskHome> createState() => _DeskHomeState();
}

class _DeskHomeState extends State<DeskHome> {
  /// The app is about to open again: asked for once, however often the page is built meanwhile.
  bool _restarting = false;

  /// Whether signing in to an account has been offered on this paired computer (AccountOffer); null until read.
  bool? _accountOffered;

  core.DeskAccountOffer get _offer => core.deskAccountOffer(paired: Sms.paired, own: Sms.ownNetwork, prior: _accountOffered);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final offer = _offer;
    if (offer.read) {
      DeskScope.of(context).store.prefs().then((p) {
        if (mounted) setState(() => _accountOffered = p[offer.key] == offer.value);
      });
    }
  }

  /// Signing in passed by, or taken up: not offered again (Settings › Me has it).
  void _accountPassedBy() {
    final store = DeskScope.of(context).store;
    final offer = _offer;
    setState(() => _accountOffered = true);
    unawaited(store.prefs().then((p) => store.savePrefs({...p, offer.key: offer.value})));
  }

  /// Opens the app again on its new footing, once.
  void _restart(int delay) {
    if (_restarting) return;
    _restarting = true;
    final relaunch = DeskScope.of(context).relaunch;
    Future.delayed(Duration(milliseconds: delay), () async {
      await Sms.instance.prefsWritten();
      await restartApp(relaunch: relaunch);
    });
  }

  /// The pairing wizard filling the window, with a strip along its top that the window can be dragged by.
  Widget _wizard({String? skipLabel, VoidCallback? onSkip}) => Stack(children: [
        Positioned.fill(child: PairWizard(skipLabel: skipLabel, onSkip: onSkip)),
        PositionedDirectional(start: 0, end: 0, top: 0, height: 56, child: const WindowDragArea(child: SizedBox.expand())),
      ]);

  /// The window small for signing up or in and the offers around it, its own size for the app and the pairing
  /// wizard (lib/desktop/window_size.dart). Anything but the app itself is [setup]: the title strip holds none of the
  /// app's buttons over it (DeskTitleBar.setup), told after the frame, since the strip is built before this page.
  Widget _sized(bool compact, Widget child, {bool setup = true}) {
    final welcome = DeskWindow.supportsOrbit && child is StandaloneWelcome;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      DeskWindow.orbitWelcome.value = welcome;
      DeskTitleBar.setup.value = setup;
      unawaited(DeskWindow.compact(compact));
    });
    return child;
  }

  @override
  Widget build(BuildContext context) {
    final link = DeskScope.of(context).link;
    return ListenableBuilder(
      listenable: Listenable.merge([link, Me.instance, Account.instance]),
      builder: (context, _) {
        final choice = core.deskDestination((
          phase: link.attempt?.phase, phone: link.phone != null, standalone: Sms.standalone, paired: Sms.paired,
          own: Sms.ownNetwork, signedIn: Account.instance.signedIn, offered: _accountOffered, ended: Account.instance.stopped,
          texts: Sms.phoneTexts, named: Me.instance.username != null,
        ));
        if (choice.dismiss) WidgetsBinding.instance.addPostFrameCallback((_) => link.pairingShown());
        switch (choice.destination) {
          case core.DeskDestination.wizard:
            return _sized(false, _wizard(skipLabel: 'Use without a phone', onSkip: () => _restart(choice.restartMs)));
          case core.DeskDestination.wait:
            return const SizedBox.shrink();
          case core.DeskDestination.offer:
            final calls = Sms.calls;
            return _sized(true, Stack(children: [
              Positioned.fill(
                child: AccountOffer(
                  phoneUsername: calls is DeskOwnCalls ? calls.phoneAccount?.username : null,
                  onSignIn: () {
                    _accountPassedBy();
                    final name = calls is DeskOwnCalls ? calls.phoneAccount?.username ?? '' : '';
                    push(context, (_) => SignInScreen(username: name));
                  },
                  onSkip: _accountPassedBy,
                ),
              ),
              PositionedDirectional(start: 0, end: 0, top: 0, height: 56, child: const WindowDragArea(child: SizedBox.expand())),
            ]));
          case core.DeskDestination.paired:
            return _sized(false, DeskShell(key: ValueKey(link.phone!.id)), setup: false);
          case core.DeskDestination.restart:
            return _sized(true, const RestartScreen());
          case core.DeskDestination.added:
          case core.DeskDestination.removed:
            _restart(choice.restartMs);
            WidgetsBinding.instance.addPostFrameCallback((_) => DeskTitleBar.setup.value = true);
            return LinkRestarting(phone: link.phone?.name);
          case core.DeskDestination.welcome:
            return _sized(true, StandaloneWelcome(onDone: () => setState(() {})));
          case core.DeskDestination.alone:
            return _sized(false, const DeskShell(key: ValueKey('alone')), setup: false);
        }
      },
    );
  }
}

/// The launch splash in the app's look, before the app itself is there (lib/desktop/ui/launch_splash.dart).
class DesktopSplashApp extends StatelessWidget {
  const DesktopSplashApp({super.key, required this.sheet, required this.state, required this.step, required this.inset, this.signal = kAlwaysDismissedAnimation});

  final TokenSheet sheet;
  final AppState state;
  final ValueListenable<SplashStep> step;
  final double inset;
  final Animation<double> signal;

  @override
  Widget build(BuildContext context) {
    final splash = WidgetsApp(
        title: 'Uplink',
        color: const Color(0xFF4F5BD5),
        debugShowCheckedModeBanner: false,
        builder: (context, _) => Directionality(textDirection: Words.instance.direction, child: GlacierTheme(
          sheet: sheet,
          attrs: ghostAttrs(state, 'desktop'),
          typography: ghostTypography(state.emoji),
          child: LaunchSplash(step: step, inset: inset, signal: signal),
        )),
      );
    return inset > 0 ? splash : AppScale(child: splash);
  }
}
