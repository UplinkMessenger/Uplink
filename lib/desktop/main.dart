import '../topics/chat_map_warmup.dart';
import '../ui/people/username_prompt.dart' show usernamePromptLive;
import 'links.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show max;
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
import '../app_state.dart';
import '../kit/settings_css.dart';
import '../appearance/looks.dart';
import '../packs/resource_pack.dart';
import '../ui/common/app_scale.dart';
import '../ui/common/text_scale.dart';
import '../main.dart' show InkOverrides, ghostTypography, startAppInbox;
import '../app/sounds.dart';
import '../app/keys.dart';
import '../net/circle_fallback.dart' show CircleFallback;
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
import '../voice/space_history.dart';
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
  Future<VoidCallback> Function(DesktopLaunch) startServices = startDesktopServices,
}) async {
  WidgetsFlutterBinding.ensureInitialized();
  PicturesAway.start();
  try {
    await _startDesktop(peers: peers, folder: folder, bonjour: bonjour, updates: updates, startServices: startServices);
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
  List<Peer>? peers,
  String? folder,
  bool? bonjour,
  required bool updates,
  required Future<VoidCallback> Function(DesktopLaunch) startServices,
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
  if (profile.isolated) {
    _isolatedKeptBase = profile.keptCacheDir.path;
    keptBase = _isolatedKeptBase;
  } else if (keptBase == _isolatedKeptBase) {
    keptBase = null;
    _isolatedKeptBase = null;
  }
  if (PlatformInfo.isMacOS) {
    MacQuit([TdJson.shutdown, SpaceHistory.instance.putAway, store.flushPrefs]).attach();
  }
  // Closed to every other account on the computer before anything is written in it (DeskStore.closeFolder).
  await store.closeFolder();
  CallRecorder.reconcileWork();
  // What a computer of its own deletes everything of the person's under, when it does (lib/account/account.dart).
  AppAccountProfiles.appFolder = profile.dataDir.path;
  // The device's own model is kept beside everything else (lib/ai/qwen.dart).
  Qwen.folder = profile.dataDir.path;
  final envPeers = peers ?? [for (final p in (env['GHOST_DESK_PEERS'] ?? '').split(',')) ?Peer.parse(p)];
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
    finder: !(bonjour ?? (env['GHOST_DESK_BONJOUR'] != 'off' && (PlatformInfo.isMacOS || PlatformInfo.isIOS))) ? null : BonjourFinder(),
    given: [...envPeers, ?Peer.parse(prefs['peer'] ?? '')],
  );
  final calls = LinkCalls(link, store);
  await calls.init();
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
  final adopted = paired && DeskOwnCalls.adoptedIn(ownDir);
  ReviewSync? review;
  if (const bool.fromEnvironment('UPLINK_REVIEW') && PlatformInfo.isMacOS && !adopted && !store.keychain && store.dir.path == DeskStore.defaultDir().path) {
    review = ReviewSync(store.dir);
    await review.prepare(() => keptDir('spaces'));
  }
  var alone = !paired;
  if (!adopted) {
    final mine = StandaloneCalls(Directory('${store.dir.path}/standalone'), keychain: store.keychain, updates: calls);
    try {
      await mine.loadAgain();
    } on KeychainUnavailable {
      rethrow;
    } catch (_) {
      // What it keeps couldn't be read: said, and nothing started, so nothing is written over it.
      return runApp(const StoreUnreadableNotice(device: 'computer'));
    }
    // A worker makes a long record ([StandaloneCalls]), and a quit asked for meanwhile would leave it unwritten.
    MacQuit.also(mine.flushed);
    final named = '${(await mine.invokeMethod<Map>('prefs'))?['me_username'] ?? ''}'.isNotEmpty;
    if (!paired || named) {
      alone = true;
      Sms.calls = paired ? DeskTexts(mine, calls) : mine;
      Sms.standalone = true;
      Sms.phoneTexts = paired;
    }
  }
  // Where a voice message the Mac is playing has got to, told to the screens as the phone tells its own.
  MacPlatform.listenToVoice((m) => Sms.instance.voice.add(VoicePlayback.from(m)));
  // Paired, and the phone has handed over its identity (lib/desktop/own_calls.dart):
  // friends by username and the routes are this computer's own, texts the phone's.
  DeskOwnCalls? own;
  if (adopted) {
    own = DeskOwnCalls(calls, ownDir, keychain: store.keychain);
    if (!await own.load()) return runApp(const StoreUnreadableNotice(device: 'computer'));
  }
  if (!alone) Sms.calls = own ?? calls;
  // The look, for the launch splash (lib/desktop/ui/launch_splash.dart): it shows while the app looks for an update
  // and loads, in the window the Mac's and Windows' halves have
  // made small for it. Read only now that what answers the screens is chosen (Sms.calls, above): read before, as 0.10.0
  // did, the choices came from nowhere and every launch started with none, a computer of its own back at the welcome.
  final state = AppState();
  // Where each space's messages are kept, found before any space is read (lib/voice/space_history.dart); then what is
  // there is read ahead of the relay, aside, and nothing waits for it.
  final loaded = await Future.wait<Object?>([accentsReady, state.load(), SpaceHistory.instance.ready().then((_) => unawaited(AppHangoutStore.readAhead()))]);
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
  final step = ValueNotifier<SplashStep>((words: 'Starting Uplink', progress: null));
  final inset = await DeskWindow.splashInset();
  final splashSheet = accents.of(state);
  Widget splash(Animation<double> signal) =>
      DesktopSplashApp(sheet: splashSheet, state: state, step: step, inset: inset, signal: signal);
  runApp(LaunchHandoff(splash: splash));
  // The app's own updates, looked for before anything else, as Discord does: a version found is brought down and
  // restarted into from the splash. Offline, or with nothing new, the app opens as it is and goes on looking every few
  // hours. A Mac swaps in the Mac's zip; Windows runs the new installer from satellite.im, silently; Linux swaps in the
  // folder's new archive, or for the .deb says the command that installs it (GMFB-32).
  final macUpdates = updates && (PlatformInfo.isMacOS || PlatformInfo.isWindows || PlatformInfo.isLinux) ? MacUpdates.fromEnvironment(env, windows: PlatformInfo.isWindows, linux: PlatformInfo.isLinux) : null;
  // Made ready beside the rest of the start, for the list's first texts.
  unawaited(core.readyTextRules());
  InstalledPlugins.instance = InstalledPlugins(root: profile.subdirNative('plugins'));
  if (macUpdates != null) {
    InstalledPlugins.instance.prepare(appVersion);
    await checkAtLaunch(macUpdates, step);
  }
  step.value = (words: 'Starting Uplink', progress: null);
  final desktop = DesktopApp(review: alone ? review : null, sheet: sheet, state: state, link: link, calls: calls, store: store, envPeers: envPeers, updates: macUpdates, accents: accents);
  final afterLaunch = await startServices((desktop: desktop, alone: alone, own: own, ownDir: ownDir, step: step, inset: inset));
  // Loaded: the window its own size again, and the app in it; on its own with no username yet, the small window for
  // signing up or in (lib/desktop/window_size.dart).
  // As soon as it is loaded, however little of the logo's film has played. On a Mac the small window stands until the
  // app is laid out behind it, then its logo sends the signal the app comes up on (LaunchHandoff).
  final welcome = alone && state.choice('me_username', '').isEmpty;
  DeskWindow.orbitWelcome.value = DeskWindow.supportsOrbit && welcome;
  final expand = !welcome && inset > 0 && await DeskWindow.expandSplash();
  if (!expand) await leaveSplashWindow(compact: welcome);
  usernamePromptLive = true;
  // Setting up a new computer signs in to the other apps as Connect does, each in the one sign-in window.
  DeskSetup.signIn = connectNetwork;
  // The service's own page in that window, where there is a view to show it in (macos/Runner/SignInPage.swift).
  SignInPage.here = PlatformInfo.isMacOS;
  // The title strip bare from the first frame where the app opens on signing up, or on linking a phone again (DeskHome
  // says so for itself after each frame).
  DeskTitleBar.setup.value = alone ? welcome : link.phone == null;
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
  // Google Messages on this computer (gm_web.dart): its helper started where this copy carries it, and what changes
  // there told to the screens as the phone's changes are.
  GmWeb.instance.changed.stream.listen(Sms.instance.changes.add);
  // A failed sidecar read should leave the phone link and other inboxes usable.
  unawaited(Future<void>.sync(() => (startMessages ?? GmWeb.instance.start)(store.dir)).catchError((Object error) {
    debugPrint('Google Messages startup failed: ${error.runtimeType}');
  }));
  await link.start();
  // Voice channels (lib/voice): the computer's own connection to the hub, made once it has a channel.
  // The interface sounds (lib/app/sounds.dart) read the person's choices from here.
  Sounds.instance.start(state);
  // Read this computer's model choice and the chat map switches before the first chat opens.
  if (PlatformInfo.isMacOS || PlatformInfo.isLinux || PlatformInfo.isWindows) {
    SummaryPacer.instance.cpuDelay = SummaryCpu(startup: const Duration(seconds: 5)).delay;
  }
  unawaited(Summaries.instance.start(state));
  ChatMapWarmup.instance.start(state);
  // A Mac's own notifications (lib/desktop/notices.dart): who wrote and what, said by Notification Center while the
  // app is out of sight. Before anything that
  // brings messages in is started, below.
  DeskNotices.start(state);
  // The keyboard's commands and push to talk (lib/app/keys.dart).
  Keys.instance.start(state);
  // Register linked chats before startPeople can receive the relay hello.
  // The other inbox lists are the account's, where this computer is signed in to one.
  ChatLinks.instance.app = state;
  KeptLists.instance.shares = (key) => key == ChatLinks.key || state.choice('acct_address', '').isNotEmpty;
  KeptLists.instance.app = state;
  // And the circles, whose rooms ride Voice's connection (lib/circles/circles.dart).
  // On its own it runs the app's network itself, as the phone does: the routes, friends, groups, then voice and circles
  // (lib/friends/people.dart). Paired, those are the phone's, asked across the link.
  final firstSync = state.choice(Account.desktopSyncKey, '').isNotEmpty;
  if (firstSync) step.value = (words: 'Syncing your account…', progress: null);
  final local = <Future<void>>[];
  if (alone) {
    local.add(Future<void>.sync(() => (connectPeople ?? startPeople)(state)));
    // A phone linked for its texts: which account it is on, for Settings › Your phone to set beside this computer's.
    if (Sms.phoneTexts) DeskPhoneAccount.watch(link, calls);
  } else {
    local.add(Future<void>.sync(() => connectPairedSpaces?.call(state) ??
        Voice.instance.start(state).then((_) => Circles.instance.start(state))));
    if (own != null) {
      // Friends by username here, on this computer's own connection, phone or no phone.
      local.add(Future<void>.sync(() => (connectPeople ?? startOwnFriends)(state)));
    } else {
      // Until the phone hands over its identity: the phone's friends, listed and added through it (buddies.dart).
      local.add(Buddies.instance.start());
    }
    calls.attachHandover(watchDeskHandover(link, calls, own, ownDir, store.keychain, state));
  }
  // Woken from sleep, with routes of its own: the relay's connection is looked at at once, or as the window is shown.
  if (alone || own != null) {
    final woken = WakeWatch(resume: Net.instance.resume, hub: () => Net.instance.hub?.state.value, every: CircleFallback.instance.every);
    CircleFallback.instance.onTick = woken.look;
    AppSeen.follow();
    AppSeen.now.addListener(woken.look);
  }
  final peopleUp = Future.wait<void>(local).then<void>((_) {}, onError: (Object error) {
    debugPrint('Desktop conversation startup failed: $error');
  });
  // Register shared settings and navigation before the networks connect.
  // The returning Mac session can bring its adapters up as the signal ends.
  // Keep the first sync and launches without the animation prompt.
  // Register all switches now so a manual connection still starts at once.
  final pace = PlatformInfo.isMacOS && !firstSync && inset > 0 && state.motion != 'off' &&
      !(alone && state.choice('me_username', '').isEmpty);
  final networksUp = startAppInbox(state,
      launchDelay: pace ? LaunchHandoff.settle + LaunchHandoff.signal : Duration.zero,
      launchSpacing: PlatformInfo.isIOS ? Duration.zero : Duration(milliseconds: pace ? 500 : 300));
  // The plugin scan below can take longer than a rejected adapter launch.
  // Keep its failure for syncDesktopInbox without reporting it twice.
  networksUp.ignore();
  // First messages from someone new on the networks the Human check guards, held until they answer its question, as
  // on the phone (lib/inbox/human_check.dart; GMFB-23).
  startHumanCheck(state);
  DeskNotices.instance?.watchInbox();
  // The updates looked for at the splash, told to the phone's screens too, so its banner and its words are the
  // computer's (remote.dart).
  if (macUpdates != null) calls.attachUpdates(macUpdates);
  // Plugins from the Marketplace and in development (lib/plugins/pack), read while the splash shows, from a plugins
  // folder beside everything else this computer keeps: GHOST_DESK_DIR's when it is set, as the store's is.
  await InstalledPlugins.instance.load(state, appVersion: appVersion);
  // Usage events to PostHog under a pseudonym (lib/analytics), as the phone's start does (lib/main.dart).
  Analytics.instance.start(state, appVersion: appVersion);
  // Process held launch links once the user's usage preference and identity are loaded.
  unawaited(DeskLinks.start());
  // Which plugins are on, synced across the Uplink account's devices (GMFB-9: lib/plugins/plugin_sync.dart): the
  // person's switches heard from here on; the account's list is met once the relay is reached.
  (syncPlugins ?? PluginSync.instance.start)(state);
  // Keep the desktop and mobile startup sequences in sync.
  await startAgentsGateway(state);
  // Sign-ins synced across the account (the browser extension's, and those made on another device): never set up on a
  // computer before, so none reached one.
  CurlSync.instance.app = state;
  // And at once, as the computer starts (the relay's hello may have come before, or never, on a computer paired but
  // without the account), once its networks are up; and whenever the link to its phone comes up.
  final inboxUp = syncDesktopInbox(link, networksUp, pullSignIns ?? CurlSync.instance.pull);
  if (firstSync) {
    await waitForDesktopSync(state, step, local: Future.wait<void>([peopleUp, inboxUp]), account: Me.instance.firstSync);
  }
  // Keep optional disk scans and process enumeration out of the first frame.
  return () {
    Timer(Duration(seconds: pace ? 6 : 1), () => GamePresence.instance.start(state));
    Timer(const Duration(seconds: 3), syncFolders ?? FolderSync.instance.start);
    Timer(const Duration(seconds: 5), () => unawaited(ResourcePacks.instance.start(state)));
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

  var online = link.online;
  var starting = true;
  link.addListener(() {
    final reconnected = !online && link.online;
    online = link.online;
    if (reconnected && !starting) unawaited(sync());
  });
  try {
    await networksUp;
  } catch (error) {
    debugPrint('Inbox startup failed: $error');
    return;
  } finally {
    starting = false;
  }
  await sync();
}

/// While linked: the phone's identity asked for once (then the app opens again on it, with friends of its own), and
/// after that each side's friends by username taken in by the other each time the two connect (lib/friends/
/// handover.dart). A phone from before handovers is left as it is: the computer asks it for friends as before.
/// Returns a callback to stop monitoring this phone.
VoidCallback watchDeskHandover(PhoneLink link, LinkCalls calls, DeskOwnCalls? own, Directory ownDir, bool keychain, AppState state, {Future<void> Function()? relaunch}) {
  var busy = false;
  // When friends were last exchanged: not again within five minutes, unless the person asks.
  DateTime? synced;
  // What the last whole exchange over this link left: the mark the phone gave its list (null from a phone that gives
  // none), and this computer's list as the phone took it in. While both still stand neither list is sent again.
  String? mark, settled;
  // The account's key as last kept here in this run ('' where it was let go of).
  String? keptKey;
  // Where the handover stands, for Settings › Me: waiting, old, asking, failed (with why), done.
  void say(String phase, [String? problem]) => DeskHandover.state.value = (phase: phase, problem: problem);
  Future<void> go({bool asked = false}) async {
    if (busy) return;
    if (!link.online) {
      if (own == null) say('waiting');
      return;
    }
    // A phone from before handovers: said, so Settings › Me can ask for it to be updated rather than wait silently.
    if (!calls.caps.contains('handover')) {
      if (own == null) say('old');
      return;
    }
    if (own != null && !asked && synced != null && DateTime.now().difference(synced!) < const Duration(minutes: 5)) return;
    busy = true;
    try {
      if (own == null) {
        say('asking');
        final h = await Sms.instance.handover(const {});
        if ('${h['scalar'] ?? ''}'.length != 64) {
          say('failed', 'Your phone didn\'t hand over who you are.');
          return;
        }
        await DeskOwnCalls.adopt(ownDir, h, keychain: keychain);
        // Who this is goes with the identity: the same username, name and line as the phone.
        _takeMe(state, h['me']);
        state.set(Account.desktopSyncKey, 'account');
        say('done');
        // Written before the app closes: they were lost with it, and this computer came back with no username.
        await Sms.instance.prefsWritten();
        await restartApp(relaunch: relaunch);
        return;
      }
      // What this computer stood at before: the friends it knew, and whether it held the account's key for copies.
      final had = own.buddyJson, keyed = _holdsMine();
      // With this computer's name on the hub, so the phone doesn't take it for a device using the account that isn't on its
      // list (lib/account/strangers.dart): it sends the account copies as any device of it does.
      Future<Map<String, dynamic>> ask(Map<String, Object?> lists) => Sms.instance.handover({'only': 'buddies', ...lists, if (Net.instance.deviceName.isNotEmpty) 'hd': Net.instance.deviceName});
      var r = mark != null && settled == had ? await ask({'have': mark}) : const <String, dynamic>{};
      // Whole, both ways, unless the phone's list is the one it gave last and this computer's the one the phone took in:
      // the two are put together by each side, so one changed on either is put to the other's.
      if (r['same'] != 1) {
        mark = settled = null;
        final sent = own.buddyJson;
        r = await ask({'buddies': sent, 'gone': Buddies.instance.gone, 'id': ?Net.instance.id});
        // A friend made here while the lists crossed is not on the phone yet.
        final took = own.buddyJson == sent;
        final theirs = '${r['buddies'] ?? ''}';
        // Taken off the list on the phone, or here: a phone from before has them still, and gave them back each time.
        final gone = {...Buddies.instance.gone};
        Buddies.readGone(r['gone']).forEach((id, at) => gone.update(id, (here) => max(here, at), ifAbsent: () => at));
        if (theirs.isNotEmpty && own.takeBuddies(theirs, gone: gone)) {
          final merged = own.buddyJson;
          await Buddies.instance.takeAll(merged);
          if (took) settled = merged;
        } else if (took) {
          settled = sent;
        }
        if (r['stamp'] is String) mark = r['stamp'] as String;
      }
      // The phone's account, as it is now (a phone from before says nothing, and what was known stays).
      if (r.containsKey('account')) own.takePhoneAccount(r['account']);
      // And the key its lists are sealed with, for one person's linked chats (lib/chat/kept_lists.dart).
      if (r['account'] case {'l': final String key} when state.choice('acct_address', '').isEmpty && Me.instance.takeListsKey(key)) unawaited(KeptLists.instance.unlocked());
      // The account's key for copies, where the phone handed it and this computer is still the phone's identity: what
      // is sent on either then shows on the other. Taken back where the phone is in no account now.
      final acct = r['account'], who = r['me'];
      if (acct is Map && who is Map && who['id'] != null && who['id'] == Net.instance.id) {
        // Not again while the one kept in this run is the one held, or gone already: each was a write to the key store
        // and a read of it, every few minutes.
        final m = '${acct['m'] ?? ''}';
        if (m.length == 64) {
          if (m != keptKey || !_holdsMine()) {
            await Sms.instance.secretKeep(Me.mineSecret, m);
            await Net.instance.rereadMine();
            keptKey = m;
          }
        } else if ('${acct['a'] ?? ''}'.isEmpty && (keptKey != '' || _holdsMine())) {
          await Sms.instance.secretKeep(Me.mineSecret, '');
          await Net.instance.rereadMine();
          keptKey = '';
        }
      }
      // And who this is, as the phone says it, where this computer has none: one lost here comes back, and a username
      // taken on the phone after the handover is this computer's too. One changed here is left as it is.
      // Only while this computer is still the phone's identity (not one signed in to another account here).
      final me = r['me'];
      if (me is Map && me['id'] != null && me['id'] == Net.instance.id) _takeMe(state, me, onlyMissing: true);
      // What was said while this computer could keep none of it is asked for now (lib/friends/friends.dart): with the
      // account's key newly here it is one of the account's devices from this moment, and asks for what they hold and
      // what it missed; with friends it had not heard of, what they said was passed over while they were nobody here.
      if (_holdsMine()) {
        if (!keyed) {
          Friends.instance.nowOfAccount();
        } else if (own.buddyJson != had && _friendIds(own.buddyJson).difference(_friendIds(had)).isNotEmpty) {
          Friends.instance.catchUpAgain();
        }
      }
      synced = DateTime.now();
    } catch (e) {
      // Asked again as the link comes and goes, and every little while; why it failed is shown in Settings › Me
      // (DartAsk's words: most often "Open Uplink on your phone, then try again.").
      if (own == null) say('failed', '$e'.replaceFirst(RegExp(r'^[A-Za-z]*(Exception|Error)(\([^)]*\))?: ?'), ''));
    } finally {
      busy = false;
    }
  }

  if (own != null) say('done');
  void retry() => unawaited(go(asked: true));
  var supported = calls.caps.contains('handover');
  void changed() {
    supported = calls.caps.contains('handover');
    // Another phone, or another Uplink on the same one, may be at the other end when the link comes back.
    if (!link.online) mark = null;
    unawaited(go());
  }

  DeskHandover.retry = retry;
  link.addListener(changed);
  // The link may be up before this watcher starts. Capabilities also arrive
  // after connection and LinkCalls announces them with a full refresh.
  final capabilities = Sms.instance.changes.stream.listen((thread) {
    if (thread == -1 && supported != calls.caps.contains('handover')) changed();
  });
  if (link.online) changed();
  final timer = Timer.periodic(const Duration(minutes: 1), (_) => changed());
  return () {
    timer.cancel();
    unawaited(capabilities.cancel());
    link.removeListener(changed);
    if (DeskHandover.retry == retry) DeskHandover.retry = null;
  };
}

/// The installs named in a list of friends by username, as it is kept ([DeskOwnCalls.buddyJson]).
Set<String> _friendIds(String json) {
  try {
    return {
      for (final b in jsonDecode(json) as List)
        if (b is Map && b['i'] is String) b['i'] as String,
    };
  } catch (_) {
    return {};
  }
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
  Map<String, dynamic> taken;
  try {
    taken = (jsonDecode(state.choice('me_from_phone', '{}')) as Map).cast<String, dynamic>();
  } catch (_) {
    taken = {};
  }
  var changed = false;
  for (final (key, said) in [('me_username', me['u']), ('me_display', me['n']), ('me_bio', me['b'])]) {
    final value = '${said ?? ''}';
    final have = state.choice(key, '');
    if (value.isEmpty || have == value) continue;
    if (onlyMissing && (have.isNotEmpty || taken[key] == value)) continue;
    state.set(key, value);
    taken[key] = value;
    changed = true;
  }
  if (changed) state.set('me_from_phone', jsonEncode(taken));
}

/// The computer's app, once the splash is done: the phone's own screens over the link to the phone, with the
/// pairing wizard, the welcome or the frame as things stand ([DeskHome]).
class DesktopApp extends StatefulWidget {
  final ReviewSync? review;
  const DesktopApp({super.key, this.review, required this.sheet, required this.state, required this.link, required this.calls, required this.store, this.envPeers = const [], this.updates, this.accents, this.relaunch});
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

  String get _accountStatus {
    if (widget.review?.roomsOnly == true) return 'Rooms only';
    if (_savedMemberships) return 'Using saved memberships';
    if (Circles.instance.all.isNotEmpty || widget.state.choice('acct_taken', '').isNotEmpty) return '';
    if (Circles.instance.loadingList) return 'Fetching circles…';
    final error = Account.instance.lastListError;
    if (error != null && error.message.startsWith('Too many')) return 'Account request limit reached';
    return 'Account list unavailable';
  }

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
      if (circles.all.isNotEmpty || app.choice('acct_taken', '').isNotEmpty) return;
      if (circles.fromAccount(saved) > 0) {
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
    if (widget.state.choice('acct_address', '').isEmpty) {
      toast(context, 'Sign in to an Uplink account to restore your circles and chats.');
      return;
    }
    if (Voice.instance.session != null) {
      toast(context, 'Leave the call on this device before restarting Review.');
      return;
    }
    final recover = Circles.instance.all.isEmpty && !Circles.instance.loadingList && widget.state.choice('acct_taken', '').isEmpty;
    Future<void> restart({bool roomsOnly = false}) async {
      try {
        await SpaceHistory.instance.flush();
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
        if (Circles.instance.all.isNotEmpty || Voice.instance.channels.any((c) => c.hangout))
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
            home: const DeskHome(),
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

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_accountOffered == null && Sms.paired && Sms.ownNetwork) {
      DeskScope.of(context).store.prefs().then((p) {
        if (mounted) setState(() => _accountOffered = p['account_offered'] == '1');
      });
    }
  }

  /// Signing in passed by, or taken up: not offered again (Settings › Me has it).
  void _accountPassedBy() {
    final store = DeskScope.of(context).store;
    setState(() => _accountOffered = true);
    unawaited(store.prefs().then((p) => store.savePrefs({...p, 'account_offered': '1'})));
  }

  /// Opens the app again on its new footing, once.
  void _restart() {
    if (_restarting) return;
    _restarting = true;
    final relaunch = DeskScope.of(context).relaunch;
    Future.delayed(const Duration(milliseconds: 900), () async {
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
        final a = link.attempt;
        // Paired a moment ago: the wizard's last step is the conversations themselves.
        if (a != null && a.phase == 'done') WidgetsBinding.instance.addPostFrameCallback((_) => link.pairingShown());
        final linked = link.phone != null && (a == null || a.phase == 'done');
        if (!Sms.standalone) {
          if (linked) {
            // Become the same you as the phone a moment ago, and in no account: signing in offered once.
            // Keep conversations and their startup actions behind the account
            // offer until the saved choice has been read.
            if (Sms.paired && Sms.ownNetwork && !Account.instance.signedIn && _accountOffered != true) {
              if (_accountOffered == null) return const SizedBox.shrink();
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
            }
            return _sized(false, DeskShell(key: ValueKey(link.phone!.id)), setup: false);
          }
          // Unpaired since it opened: the wizard, or the app of its own again.
          return _sized(false, _wizard(skipLabel: 'Use without a phone', onSkip: _restart));
        }
        // Everything of its account deleted (signed out with everything, or removed from another device) on a computer
        // that can't open itself again (Windows, Linux): only that it is to be opened again, offline.
        if (Account.instance.ended) return _sized(true, const RestartScreen());
        // Its phone unpaired since it opened (Settings › Your phone): the app opens again on its own, its conversations
        // without the texts.
        if (Sms.phoneTexts && link.phone == null && a == null) {
          _restart();
          WidgetsBinding.instance.addPostFrameCallback((_) => DeskTitleBar.setup.value = true);
          return const LinkRestarting(phone: null);
        }
        // Linked from here or from Settings: the app opens again with the phone's texts beside its own.
        if (linked && !Sms.phoneTexts) {
          _restart();
          WidgetsBinding.instance.addPostFrameCallback((_) => DeskTitleBar.setup.value = true);
          return LinkRestarting(phone: link.phone!.name);
        }
        // The username is how anyone reaches someone here (lib/standalone/welcome.dart).
        if (Me.instance.username == null) {
          return _sized(true, StandaloneWelcome(onDone: () => setState(() {})));
        }
        // No offer to link a phone after the username:
        // the username and the recovery words are all a computer of its own asks; a phone is linked from Settings ›
        // Your phone whenever it is wanted.
        return _sized(false, const DeskShell(key: ValueKey('alone')), setup: false);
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
