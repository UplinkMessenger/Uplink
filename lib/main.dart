import 'topics/chat_map_warmup.dart';
import 'ui/people/username_prompt.dart' show usernamePromptLive;
import 'api/api.dart';
import 'api/methods.dart';
import 'api/remote.dart';
import 'api/server.dart';
import 'dart:async';
import 'dart:io' show Directory, File, HttpOverrides;
import 'app/native_client.dart';
import 'platform_info.dart';
import 'dart:ui' show FramePhase, FrameTiming, PlatformDispatcher;

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/services.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import 'account/account.dart' show Account, AppAccountProfiles;
import 'circles/circles.dart';
import 'circles/pending_link.dart';
import 'circles/sms_space.dart';
import 'voice/voice.dart' show SpaceKind;
import 'friends/buddies.dart';
import 'friends/handover.dart';
import 'me/me.dart';
import 'appearance/accent.dart';
import 'app_lock/app_lock.dart';
import 'ai/summaries.dart';
import 'app/app_seen.dart';
import 'app_state.dart';
import 'inbox/curl_sync.dart';
import 'chat/kept_lists.dart';
import 'appearance/looks.dart';
import 'packs/resource_pack.dart';
import 'ui/assistant/claude_settings.dart';
import 'ui/shell/launch_gate.dart';
import 'ui/common/app_scale.dart';
import 'ui/common/text_scale.dart';
import 'appearance/backgrounds.dart';
import 'app/bubble.dart';
import 'desktop/links.dart' show DeskLinks;
import 'friends/pending_add_link.dart';
import 'desktop/main.dart';
import 'desktop/notices.dart';
import 'desktop/store.dart' show DeskStore;
import 'standalone/overlay.dart';
import 'standalone/standalone.dart';
import 'standalone/unreadable.dart';
import 'desktop/platform.dart' show KeychainUnavailable;
import 'standalone/wake.dart';
import 'standalone/welcome.dart';
import 'emoji/emoji_sets.dart';
import 'kit/settings_css.dart';
import 'net/net.dart';
import 'net/p2p/node_factory.dart';
import 'friends/people.dart';
import 'perf/pictures_away.dart';
import 'plugins/notify_hush.dart' show NotifyHush;
import 'plugins/pack/pack.dart' show InstalledPlugins;
import 'plugins/plugin.dart' show SmsFacts;
import 'plugins/plugin_sync.dart' show PluginSync;
import 'voice/channels.dart';
import 'voice/recorder.dart' show CallRecorder;
import 'voice/mention_alerts.dart';
import 'voice/space_groups.dart';
import 'chat/snooze.dart';
import 'app/sounds.dart';
import 'app/keys.dart';
import 'gm/rcs_share.dart';
import 'sms.dart';
import 'ui/settings/performance_row.dart';
import 'ui/chat/composer_effects.dart';
import 'ui/circles/circle_invite_card.dart' show openCircleLink;
import 'ui/common/common.dart' show GhostPage, RightClick, toast;
import 'ui/look/interaction_motion.dart';
import 'ui/inbox/rcs_setup.dart' show RcsSteps;
import 'ui/dialup/dialup.dart' show RetroSegment, isBevelChrome;
import 'ui/account/account_screens.dart' show DevicesScreen, RestartScreen;
import 'ui/people/add_me.dart' show askToAdd;
import 'ui/account/app_lock_ui.dart' show AppLockGate;
import 'ui/calls/call_moved_note.dart';
import 'ui/calls/whispers.dart';
import 'ui/calls/remote_call_ui.dart';
import 'ui/calls/call_pip.dart' show CallPip, CallPipFrame;
import 'relay_host/hosting.dart' show hostAwayIn;
import 'ui/network/relay_host_section.dart' show askToUseRelay;
import 'ui/account/computers.dart';
import 'files/files.dart' show FilesShareIn;
import 'ui/inbox/sign_in_asks.dart';
import 'app/first_start.dart';
import 'inbox/alerts.dart';
import 'inbox/connection_check.dart';
import 'plugins/workspace_collections.dart';
import 'app/keep_running.dart';
import 'plugins/human_check.dart' show startHumanCheck;
import 'files/chat_uploads.dart' show OutgoingFile;
import 'files/files_store.dart';
import 'voice/soundboard.dart' show Soundboard;
import 'inbox/inbox.dart';
import 'inbox/telegram.dart';
import 'inbox/telegram_approval.dart';
import 'ui/inbox/inbox_ui.dart';
import 'app_version.dart' show appVersion;
import 'analytics/analytics.dart';
import 'ui/shell/shell.dart';
import 'ui/tldr/tldr_dashboard.dart' show HomeWidgets;
import 'ui/shell/update_banner.dart';
import 'ui/shell/required_version_gate.dart';
import 'l10n/words.dart';
import 'store_build.dart';
import 'net/tunnel/tunnel.dart' show Tunnel, TunnelHttpOverrides;
import 'voice/space_history.dart';
import 'stardust/stardust_v2.dart';
import 'stardust/pay_to_dm.dart';
import 'vpn/vpn.dart' show Vpn;
import 'ui/motion/motion.dart' show ThemeWash;

/// What goes wrong on the screens' side goes in the app's own log (Settings › Developer): what it was and where,
/// never what a message said.
void _logErrors() {
  String where(StackTrace? stack) {
    final all = (stack?.toString() ?? '').split('\n').where((l) => l.trim().isNotEmpty).toList();
    // The app's own lines where the error passed through any; else wherever it was thrown, so the report still
    // says where (Matt's report, 2026-11-14, held "Null check operator used on a null value" and nothing more).
    final ours = all.where((l) => l.contains('package:ghost_messaging')).take(2).toList();
    final lines = (ours.isNotEmpty ? ours : all.take(3)).map((l) => l.replaceAll(RegExp(r'^#\d+\s+'), '').replaceAll(RegExp(r'\s+'), ' ').trim());
    return lines.isEmpty ? '' : ' at ${lines.join(' < ')}';
  }

  final shown = FlutterError.onError;
  FlutterError.onError = (details) {
    Sms.instance.devLog('dart', '${details.exceptionAsString().split('\n').first}${where(details.stack)}');
    shown?.call(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    Sms.instance.devLog('dart', '${error.runtimeType}: ${'$error'.split('\n').first}${where(stack)}');
    return false;
  };
}

/// Uplink: an SMS/MMS app drawn with Glacier and Ghost.md's stylesheets, as Ghost Keyboard's settings are.
/// The messages themselves are Android's (android/.../Store.kt); this is the screen over them.
///
/// Where the app starts on every platform. A computer goes off to lib/desktop; a phone reads what must be read
/// before the first frame (the stylesheets, the choices, the plugins) and draws [GhostMessagingApp]. What needs the
/// app to be usable (its network, friends, the inbox) starts later, in [_HomeState._check].
Future<void> main() async {
  Analytics.launchedAt = DateTime.now();
  // A call's media (packages/uplink_voice) reads only while the app can be seen: told how to know that.
  AppSeen.lendToCalls();
  // The app itself: someone with no username may be asked to pick one (lib/ui/people/username_prompt.dart).
  usernamePromptLive = true;
  // Every connection the app makes asks the tunnel first (lib/net/tunnel/tunnel.dart): through Tor or another relay
  // where the person chose one, straight otherwise. Installed before anything connects; what was chosen is read below.
  HttpOverrides.global = TunnelHttpOverrides();
  // On a computer this is the companion to the phone's app (lib/desktop): the same screens, asking the phone.
  if (NativeClient.current == NativeClient.desktop) return desktopMain();
  return phoneMain();
}

/// Open an independent phone profile before any service can write to it.
/// A blocked keychain must leave the stored identity and conversations intact.
Future<bool> openStandalonePhone(Directory folder, {bool? keychain}) async {
  AppAccountProfiles.appFolder = folder.path;
  try {
    await standaloneSetup(dir: folder, keychain: keychain);
    return true;
  } on KeychainUnavailable {
    runApp(const StoreUnreadableNotice(device: 'iPhone', keychain: true));
  } catch (_) {
    runApp(const StoreUnreadableNotice(device: 'iPhone'));
  }
  return false;
}

/// Resolve the active profile on each transfer. A board may outlive
/// the store selected when the app started.
void connectSoundboardFiles() {
  final board = Soundboard.instance;
  board.upload = (circle, file, name) => FilesStore.instance.uploadForChat(
    circle.bannerChannel,
    OutgoingFile(path: file.path, name: name, size: file.lengthSync(), mime: FileKind.mimeOf(name)),
    byName: circle.name,
    thumbMost: 0,
    moved: () {},
  );
  board.fetch = (channel, file) => FilesStore.instance.fetch(channel, file);
}

/// Register the settings and navigation handlers shared by phone and desktop
/// before inbox adapters can publish a sign-in or receive a new message.
/// File transfers resume independently of the staggered adapter launch.
Future<void> startAppInbox(
  AppState app, {
  GlobalKey<NavigatorState>? navigator,
  Duration launchDelay = Duration.zero,
  Duration launchSpacing = Duration.zero,
}) {
  connectSoundboardFiles();
  unawaited(FilesStore.instance.start());
  FilesShareIn.attach(navigator);
  SignInAsks.attach(navigator);
  SpaceGroups.instance.start(app);
  addInboxSettings();
  addClaudeSettings();
  // Asked every few minutes whether each still answers, and begun afresh where one stays away.
  ConnectionCheck.instance.follow(() => Inbox.instance.networks, changes: Inbox.instance.changes);
  return Inbox.instance.start(app, launchDelay: launchDelay, launchSpacing: launchSpacing);
}

/// Starts the phone UI and its local services. An offline launch can supply
/// the same service boundary as [GhostMessagingApp] once permissions are ready.
Future<void> phoneMain({void Function(AppState)? startServices}) async {
  WidgetsFlutterBinding.ensureInitialized();
  PicturesAway.start();
  // Started with no screen (android MainActivity.startScreenless): a closed phone found something held for it at the
  // relay, and the app runs to take it and say who wrote and what. Known before anything below counts an opening.
  Sms.noScreen = !await Sms.instance.hasScreen();
  // A right click remembered, so the menu it asks for opens beside the pointer (GMFB-140).
  RightClick.watch();
  // The direct network's core, where this platform's builds carry it (an Android phone's; an iPhone's carries none
  // yet): Direct is offered in Settings › Routes, and nothing of the core is opened until it is switched on.
  if (p2pCoreHere) Net.p2pNode = makeP2pNode;
  // Each frame's times in the log, for a performance pass on an emulator (built with --dart-define=GHOST_FRAME_LOG=true;
  // left out of every other build): how long the frame took to build, to draw, and in all, and when it was done (in
  // thousandths of a second on the engine's clock, to lay a stretch of frames out in time).
  if (const bool.fromEnvironment('GHOST_FRAME_LOG')) {
    SchedulerBinding.instance.addTimingsCallback((timings) {
      for (final f in timings) {
        debugPrint('GFRAME build=${f.buildDuration.inMicroseconds} raster=${f.rasterDuration.inMicroseconds} total=${f.totalSpan.inMicroseconds} at=${f.timestampInMicroseconds(FramePhase.rasterFinish) ~/ 1000}');
      }
    });
  }
  // An iPhone has no texts for an app to read (Apple allows it only in the EU, to the default messaging app), so it is
  // Uplink of its own: friends by username, groups and calls over the internet (lib/standalone). One already paired
  // with an Android phone as a computer is (lib/desktop) stays that phone's companion.
  // Never in the App Store build (lib/store_build.dart), which is Uplink of its own and pairs with no phone: App Review
  // turns down an app that needs another phone platform (2.3.10), and couldn't try it.
  final iphone = NativeClient.current == NativeClient.iphone;
  if (iphone && !StoreBuild.on && File('${DeskStore.defaultDir().path}/pairing.json').existsSync()) return desktopMain();
  // The loading splash (lib/ui/shell/launch_gate.dart): the logo turning, up as the first frame and before anything below
  // is read; the app goes under it at the end of this, and the splash comes off as soon as the app has drawn under
  // it.
  final launch = LaunchGate.show();
  // The stylesheets wait on nothing that is read below: asked for now, and waited for beside the person's choices,
  // where what went wrong with them is said.
  final accentsReady = AccentSheets.load()..ignore();
  CallRecorder.reconcileWork();
  if (iphone) {
    if (!await openStandalonePhone(StandaloneCalls.defaultDir())) return;
  } else {
    // The phone's friends by username are kept in Dart, beside its texts (lib/standalone/overlay.dart): an iPhone
    // writes to them by username.
    await overlaySetup();
  }
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  final state = AppState();
  KeptLists.instance.app = state;
  CurlSync.instance.app = state;
  // The person's choices and the wallpaper's colours (for a chat background and bubbles that follow the phone) are
  // asked for together, and waited for with the stylesheets: none waits on another.
  final loaded = await Future.wait<Object?>([
    accentsReady,
    state.load(),
    PhonePalette.load(),
    // Where each space's messages are kept, found before any space is read (lib/voice/space_history.dart); then what is
    // there is read ahead of the relay, aside, and nothing waits for it.
    SpaceHistory.instance.ready().then((_) => unawaited(AppHangoutStore.readAhead())),
  ]);
  // Asked for together, none waiting on another:
  //  - the language chosen, loaded before the first page is drawn (lib/l10n/words.dart, GMFB-32);
  //  - the app's lock, read before the first page is drawn (more on it below).
  final words = Words.instance.follow(state);
  final lock = AppLock.start(state, folder: PlatformInfo.isIOS ? StandaloneCalls.defaultDir() : null, keychain: kReleaseMode);
  // Each is waited for below, where what went wrong with it is said: not before, as an error nobody heard.
  lock.ignore();
  await words;
  // How the app's connections leave this device, where the person chose a way (Settings › Privacy): started before
  // anything connects to the relay. Connections asked for before this wait for it.
  await Tunnel.instance.useForApp(state, install: false);
  final accents = loaded[0]! as AccentSheets;
  final sheet = accents.base;
  installSettingsStyles(sheet);
  // The resource packs (lib/packs/resource_pack.dart): no look draws with one since Runestone went; read as the app
  // goes on, for what is kept of them.
  unawaited(ResourcePacks.instance.start(state));
  // The VPN (lib/vpn/vpn.dart), where it was left on with a lease still good: brought back without asking the wallet.
  if (Vpn.instance.offered) unawaited(Vpn.instance.resume());
  if (!StoreBuild.on) {
    // Stardust on chain (lib/stardust/stardust_v2.dart): the Uplink wallet links itself once the relay says the chain is
    // the only ledger, and spends by signature are followed to the end.
    // Friends are told which wallet is this account's own, so what they send can't be sent elsewhere by the relay.
    StardustV2.instance.onLinkedHere = (chain, address) => unawaited(Buddies.instance.sayWallet(chain, address));
    StardustV2.instance.watch();
    // Pay to DM me (GMFB-161): a paid request answered gives its Stardust back, or keeps it where it was blocked.
    Buddies.onPaidAnswer = (id, pay, keep) => unawaited(keep ? PayToDm.instance.kept(id, pay) : PayToDm.instance.answered(id, pay));
  }
  // The app's lock (GMFB-46, lib/app_lock), read before the first page is drawn: with a PIN set the app opens locked.
  // An iPhone keeps the lock's record as a computer does (the Keychain, and a file that says it is set).
  // Asked for above, beside the language.
  await lock;
  // Made ready beside the rest of the start, for the list's first texts.
  unawaited(core.readyTextRules());
  Sms.instance.listen();
  _logErrors();
  unawaited(watchPhoneFrames());
  Sms.instance.prefsChanged.stream.listen((_) => state.reload());
  // Plugins from the Marketplace and in development (lib/plugins/pack): read from this phone's folder and each checked
  // again before any screen or the API asks the registry. At most three seconds; a slower disk finishes after.
  await InstalledPlugins.instance.load(state, appVersion: appVersion);
  // Someone opened the app while it was still reading, started with no screen: an ordinary start from here.
  if (_screenIsHere) _nowOnScreen();
  // Usage events to PostHog, under a random analytics ID (lib/analytics), opt-in on the App Store, and only in a build with a key.
  // A start with no screen is nobody opening the app: that is said once someone does.
  Analytics.instance.start(state, appVersion: appVersion, opened: !Sms.noScreen);
  // Which plugins are on, synced across the Uplink account's devices (GMFB-9: lib/plugins/plugin_sync.dart): the
  // person's switches heard from here on; the account's list is met once the relay is reached.
  PluginSync.instance.start(state);
  // What the phone's side needs to keep a hidden kind's texts from notifying with the app closed (GMFB-18, Matt, Android
  // 0.12.3: "If we dont have a specific kind of message enabled like political messages we shouldn't get notified via
  // sms for those messages"): written now, and again as the choices it comes from change.
  NotifyHush.start(state);
  // The app's API (lib/api) and delegated agent gateway (lib/agents), shared with desktop bootstrap.
  Api.instance.registerAll(appMethods(state));
  await startAgentsGateway(state, applyServer: false);
  unawaited(ApiServer.instance.apply(state));
  unawaited(ApiRemote.instance.apply(state));
  // Android's picture in picture for a call with a picture (GMFB-64, lib/ui/calls/call_pip.dart): what there is to show is
  // told to MainActivity as it changes.
  if (PlatformInfo.isAndroid) CallPip.instance.follow();
  // An iPhone's links (ghostmsg:…: someone's add-me link, a circle's invite, a relay's; GMFB-34) come as a computer's
  // do, from its scene (ios/Runner/SceneDelegate.swift) on "ghost_desktop/links": held until the frame is up where
  // they come before it (lib/desktop/links.dart). Android's come with what the app was opened to show (OpenRequest).
  if (PlatformInfo.isIOS) unawaited(DeskLinks.start());
  launch.open(GhostMessagingApp(sheet: sheet, state: state, accents: accents, startServices: startServices));
  Analytics.instance.measureFirstFrame(splashGone: launch.left);
  // With no screen Android has the app detached, and nothing is drawn while it is (the scheduler asks for no frame):
  // the app put under the splash would never be built, and it is the app's first page that starts its network and
  // friends ([_HomeState._check]). Seen on the emulator, 2026-12-07: started with none, everything above read in a
  // fifth of a second, and the relay never reached. So the app is built now, in a frame asked for here as the very
  // first one is ([runApp]), which waits on no screen; nothing more is drawn until there is one.
  if (Sms.noScreen) WidgetsBinding.instance.scheduleWarmUpFrame();
  // How the start went, in the log beside each frame's times for a performance pass (GHOST_FRAME_LOG, above): how
  // long the reading took, when the logo was first seen and when the splash was gone, each from when it went up.
  if (const bool.fromEnvironment('GHOST_FRAME_LOG')) {
    unawaited(launch.left.then((_) => debugPrint('GLAUNCH read=${launch.took?.inMilliseconds} left=${launch.leftAt?.inMilliseconds}')));
  }
}

/// Whether a screen has come to an app started with none ([Sms.noScreen]): Android says the app is in front.
bool get _screenIsHere => Sms.noScreen && WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

/// A screen came to an app started with none: from here it is an app someone opened. What only a screen can be asked
/// is asked of it now, since the start's own asking went to no one (android Screenless.answerPlatform): Android's bars
/// drawn over the app's own page, as [main] asks of a screen it starts under.
void _nowOnScreen() {
  Sms.noScreen = false;
  unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
}

/// A conversation's bubble on the side of the screen (android BubbleActivity.kt; GMFB-8): an engine of its own, started
/// here with the conversation's thread, showing that conversation and nothing around it (lib/app/bubble.dart).
@pragma('vm:entry-point')
Future<void> bubbleMain(List<String> args) => runBubble(args);

final _navigator = GlobalKey<NavigatorState>();

/// Joins in circles, notified (once for the app's life).
StreamSubscription<CircleJoin>? _circleJoins;

/// The phone's look waking an app Android held back (Sms.wakes), heard once for the app's life.
StreamSubscription<void>? _wakes;

/// Start the local phone services even when a network is unavailable.
void startPhoneServices(
  AppState app, {
  Future<void> Function(AppState) connectPeople = startPeople,
  Future<void> Function()? pullSignIns,
}) {
  // The app's routes to other phones with it (lib/net/net.dart): set up once, as the app opens.
  // And friends, who are reached by them (lib/friends/friends.dart).
  // The interface sounds (lib/app/sounds.dart) read the person's choices from here.
  Sounds.instance.start(app);
  if (PlatformInfo.isIOS) DeskNotices.start(app);
  // The keyboard's commands and push to talk (lib/app/keys.dart).
  Keys.instance.start(app);
  // With no screen (Sms.noScreen) the app is put away from its first word to the relay: friends watching see
  // nobody come back, only their message arrive. And an app Android held back, still running, is told when the
  // phone's look finds something held for it: its connection to the relay, long dead, is made again at once.
  if (Sms.noScreen) Net.instance.setAway(true);
  _wakes ??= Sms.instance.wakes.stream.listen((_) => Net.instance.resume(const Duration(hours: 1)));
  // The app's own network, friends, groups, voice and circles, and friends by username (lib/friends/people.dart).
  unawaited(Future<void>.sync(() => connectPeople(app)).catchError((Object error) {
    debugPrint('Phone conversation startup failed: ${error.runtimeType}');
  }));
  // Once the networks are up, bring sign-ins into step. The helpers were
  // still starting at relay hello and would otherwise wait for the timer.
  unawaited(startAppInbox(app, navigator: _navigator).then((_) => (pullSignIns ?? CurlSync.instance.pull)()).catchError((Object error) {
    debugPrint('Phone inbox startup failed: ${error.runtimeType}');
  }));
  _circleJoins ??= watchPhoneAlerts(app, Sms.instance, Circles.instance.joined);
  // Summaries of unread conversations by the phone's own model (lib/ai/summaries.dart): where it stands, and asked
  // for where it can be had.
  Summaries.instance.start(app);
  ChatMapWarmup.instance.start(app);
  // SMS spaces this phone texts for (lib/circles/sms_space.dart): their messages out by text, and the replies in.
  SmsSpaces.instance.start(app);
  registerPhoneAnswers(app);
}

/// With `adb shell setprop log.tag.GhostPerf VERBOSE` set before the app starts, how long frames take is written to
/// Android's log every two seconds there are any: how many, and the slowest and the middle one's build and raster
/// times in milliseconds. Nothing is measured otherwise. (The Android side logs each of its calls the same way.)
/// Returns a stop function for a bounded performance recording, or null
/// when the device has not opted into logging.
Future<VoidCallback?> watchPhoneFrames({void Function(String) report = print}) async {
  try {
    if (!await Sms.instance.perfOn()) return null;
  } catch (_) {
    return null;
  }
  final build = <int>[];
  final raster = <int>[];
  final interval = Timer.periodic(const Duration(seconds: 2), (_) {
    if (build.isEmpty) return;
    build.sort();
    raster.sort();
    double ms(int micros) => micros / 1000;
    final slow = build.where((b) => b > 16000).length;
    report('GhostPerf frames=${build.length} build mid=${ms(build[build.length ~/ 2]).toStringAsFixed(1)} max=${ms(build.last).toStringAsFixed(1)} over16ms=$slow raster mid=${ms(raster[raster.length ~/ 2]).toStringAsFixed(1)} max=${ms(raster.last).toStringAsFixed(1)}');
    build.clear();
    raster.clear();
  });
  void record(List<FrameTiming> timings) {
    for (final t in timings) {
      build.add(t.buildDuration.inMicroseconds);
      raster.add(t.rasterDuration.inMicroseconds);
    }
  }
  final binding = WidgetsBinding.instance;
  binding.addTimingsCallback(record);
  return () {
    if (!interval.isActive) return;
    interval.cancel();
    binding.removeTimingsCallback(record);
  };
}

/// The page's faces, with the emoji set chosen first among their fallbacks: Inter draws no emoji, so every one is
/// the set's. The phone's own set adds no fallback, and Android's emoji font is what is left.
/// The same object for the same emoji set: the theme is keyed on it (GlacierTheme), and a new one each build made new
/// tokens, and so the whole app rebuilt, on every change of any choice (docs/reports/performance-audit.md).
final Map<String, GlacierTypography> _typographies = {};

GlacierTypography ghostTypography(String emoji) => _typographies[emoji] ??= _typography(emoji);

GlacierTypography _typography(String emoji) {
  final family = emojiFamilyOf(emoji);
  return GlacierTypography(
    features: const [FontFeature('cv11'), FontFeature('ss01')],
    fallbacks: family == null ? const {} : {'Inter Variable': [family], 'JetBrains Mono Variable': [family], 'Arimo': [family], 'Atkinson Hyperlegible Next Variable': [family]},
  );
}

/// The phone's app: the choices over everything ([AppScope]), then the theme made from them (stylesheet, look,
/// emoji set), then [_Home]. Built again whenever a choice changes.
class GhostMessagingApp extends StatefulWidget {
  const GhostMessagingApp({super.key, required this.sheet, required this.state, this.accents, this.home, this.startServices});
  final TokenSheet sheet;
  final AppState state;

  /// What the app shows: the username where it is due, then the conversations ([_Home]), where not given. A conversation's bubble
  /// gives its one conversation (lib/app/bubble.dart), in the same look and choices.
  final Widget? home;

  /// Defaults to starting the phone's services. Widget tests can run the real
  /// permission and notification flows without connecting to a relay.
  final void Function(AppState)? startServices;

  /// The stylesheets with the bubble colour chosen everywhere as the accent (lib/appearance/accent.dart); [sheet] alone where
  /// not given.
  final AccentSheets? accents;

  @override
  State<GhostMessagingApp> createState() => _GhostMessagingAppState();
}

class _GhostMessagingAppState extends State<GhostMessagingApp> {
  /// Told of the pages opened and closed on the app's navigator: the same ones for as long as the app is drawn. Made
  /// anew in a build, as they were at every changed choice, they know nothing of the pages already open.
  /// Each page that opens asks for a look for a newer version (lib/ui/shell/update_banner.dart); never in the App Store build,
  /// which the App Store updates.
  final _observers = <NavigatorObserver>[if (!StoreBuild.on) UpdateWatch(), AnalyticsWatch()];

  @override
  Widget build(BuildContext context) {
    final GhostMessagingApp(:sheet, :state, :accents, :home, :startServices) = widget;
    return AppScale(child: AppScope(
      state: state,
      child: ListenableBuilder(
        listenable: state,
        builder: (context, _) => WidgetsApp(
          title: 'Uplink',
          navigatorKey: _navigator,
          navigatorObservers: _observers,
          color: const Color(0xFF4F5BD5),
          debugShowCheckedModeBanner: false,
          pageRouteBuilder: <T>(RouteSettings settings, WidgetBuilder builder) =>
              PageRouteBuilder<T>(settings: settings, pageBuilder: (context, _, _) => builder(context)),
          builder: (context, child) => Directionality(textDirection: Words.instance.direction, child: GlacierTheme(
            sheet: accents?.of(state) ?? sheet,
            attrs: ghostAttrs(state, 'mobile'),
            typography: ghostTypography(state.emoji),
            child: HapticsProvider(
              enabled: true,
              // A call being recorded shows in its banner over the call, whose Mixer opens the tracks full screen
              // (lib/ui/calls/recording_float.dart); nothing floats over the pages but the note that a call moved to
              // another of the person's devices (lib/ui/calls/call_moved_note.dart, GMFB-50). Over all of it, toasts too, the
              // lock screen while the app is locked (lib/ui/account/app_lock_ui.dart, GMFB-46). In Android's picture in picture, the
              // call's picture alone (lib/ui/calls/call_pip.dart, GMFB-64).
              // Under the status bar, the Performance plugin's row while it is on (lib/ui/settings/performance_row.dart).
              // The text size chosen in Settings, over every page, sheet and toast (GMFB-41, lib/ui/common/text_scale.dart).
              child: AppTextScale(child: InkOverrides(child: ThemeWash(child: _SystemBars(child: RequiredVersionGate(child: AppLockGate(child: GlacierToastProvider(child: PerformanceUnder(navigator: _navigator, statusBar: true, child: CallMovedNote(child: RemoteCallNote(navigator: _navigator, child: CallPipFrame(child: WhisperLayer(child: ComposerEffects(child: child!))))))))))))),
            ),
          )),
          home: home ?? _Home(startServices: startServices),
        ),
      ),
    ));
  }
}

/// Setup until Uplink is the default SMS app, then the conversations. A notification or another app's "text this
/// number" opens what it asks for over them.
class _Home extends StatefulWidget {
  const _Home({this.startServices});
  final void Function(AppState)? startServices;

  @override
  State<_Home> createState() => _HomeState();
}

class _HomeState extends State<_Home> with WidgetsBindingObserver {
  /// The frame (the list and the pane beside it), for opening what a notification asks for in it.
  final _shell = GlobalKey<AppShellState>();

  /// Each page that opens in the pane asks for a look for a newer version, as each page of the app does.
  final _paneWatch = <NavigatorObserver>[if (!StoreBuild.on) UpdateWatch()];

  /// The default SMS app, or beside Google Messages (SmsStatus.usable); null until asked.
  bool? _isDefault;
  bool _started = false;
  int _checkVersion = 0;
  int _openVersion = 0;
  StreamSubscription<OpenRequest>? _opens;
  HomeWidgets? _widgets;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Opened before this page was first built, started with no screen: nothing here heard the screen come.
    if (_screenIsHere) _nowOnScreen();
    _check(first: true);
    _opens = Sms.instance.opens.stream.listen(_open);
    // An iPhone of its own that deleted everything of its account (signed out with everything, or removed from another
    // device) and can't start again by itself: only that it is to be opened again.
    if (Sms.standalone) Account.instance.addListener(_accountChanged);
  }

  /// The account changed: drawn again only where it has ended on this device.
  void _accountChanged() {
    if (mounted && Account.instance.ended) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    Account.instance.removeListener(_accountChanged);
    _widgets?.dispose();
    _opens?.cancel();
    super.dispose();
  }

  /// When the app last left the screen: how long it was away decides whether the relay connection is trusted.
  DateTime? _left;

  /// The person is owed Android's questions (contacts, notifications): the app started with no screen to ask them on.
  bool _owedQuestions = false;

  /// A screen at last, over an app started with none (Sms.noScreen): opened now, as far as anything that counts
  /// openings goes, and what the start left for a screen is done, the look for an update and Android's questions.
  void _screenCame() {
    _nowOnScreen();
    if (!StoreBuild.on) Sms.instance.updateBackground();
    if (_owedQuestions) {
      _owedQuestions = false;
      unawaited(Sms.instance.requestPermissions(from: 'foreground').then<void>((_) {}).catchError((_) {}));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) _left ??= DateTime.now();
    if (state == AppLifecycleState.resumed && Sms.noScreen) _screenCame();
    // Friends watching on our own system see the app put away, or back in use (lib/friends/presence.dart).
    Net.instance.setAway(state != AppLifecycleState.resumed, hostAway: hostAwayIn(state));
    if (state != AppLifecycleState.resumed) return;
    // Back on the screen: a relay connection that died while away is made again now (lib/net/hub_carrier.dart).
    Net.instance.resume(_left == null ? Duration.zero : DateTime.now().difference(_left!));
    _left = null;
    _check();
    // A sign-in made on another device or synced by the browser extension while the app was away: read on the relay's
    // hello alone, a connection that stayed up never saw it.
    unawaited(CurlSync.instance.pull());
    unawaited(TelegramApproval.instance?.say());
    // The wallpaper may have changed while the app was away: what is drawn from its palette is drawn again.
    PhonePalette.load().then((changed) {
      if (changed && mounted) AppState.of(context).changed();
    });
  }

  /// Conversations with friends that could not be opened are tried again, and said to be missing where they still can't.
  Future<void> _openChats(OverlayCalls calls) async {
    if (!await calls.load() && mounted) toast(context, 'Couldn\'t open your chats with friends. Free up some storage and open Uplink again.'.t, tone: GlacierToastTone.danger);
  }

  /// Asks whether the app can run (the texting app, beside Google Messages, or texts passed by), as it opens and
  /// each time it comes back to the screen. As soon as the app can open, everything that runs behind the screens
  /// is started, once: sounds, keys, the app's network and friends, files, the inbox, alerts, a paired computer's
  /// answers; and what the app was opened to show is opened.
  Future<void> _check({bool first = false}) async {
    final version = ++_checkVersion;
    final s = await Sms.instance.status();
    if (!mounted || version != _checkVersion) return;
    Analytics.instance.permissions(s.notifications, s.contacts, first ? 'startup' : 'foreground', requested: false);
    // Whether the phone's contacts can be read, before the list is drawn: without them plugins from other developers
    // see nothing, since a contact can't be told from a stranger (lib/plugins/pack/format.dart packSees).
    SmsFacts.heardStatus(s);
    // Texts may be passed by: the app opens without them, and asks Android for none (Sms.textsOff).
    final app = AppState.of(context);
    if (Sms.calls case final OverlayCalls calls when !calls.chats.isOpen) unawaited(_openChats(calls));
    // The page that asked to be the phone's texting app is no longer shown as the app starts, and there is no
    // walkthrough since 2026-12-12: a phone that can't send texts has
    // passed them by, and goes on to its username (lib/app/first_start.dart).
    final allowed = appOpens(app, usable: s.usable);
    Sms.textsOff = !s.usable;
    setState(() => _isDefault = allowed);
    // Android can restore the default SMS app while the RCS page is open.
    // A resume can be our first usable status, or race the page's own check.
    // Only the local Android phone owns a launcher. Detach its listeners
    // during setup so that a placement change cannot restore old previews.
    if (!Sms.remote && !Sms.standalone) _widgets ??= HomeWidgets(app);
    if (!allowed) {
      _widgets?.dispose();
      _widgets = null;
      return;
    }
    if (!_started) {
      _started = true;
      // The app's own updates: a look at most twice a day, as it opens. Never in the App Store build, nor as the app
      // is started with no screen, which is nobody opening it ([_screenCame] looks once someone does).
      if (!StoreBuild.on && !Sms.noScreen) Sms.instance.updateBackground();
      (widget.startServices ?? startPhoneServices)(app);
      // Android's questions need a screen to be asked on: owed until there is one.
      if (!s.contacts || !s.notifications) {
        if (Sms.noScreen) {
          _owedQuestions = true;
        } else {
          await Sms.instance.requestPermissions(from: 'startup');
        }
      }
      await _widgets?.refresh();
      final req = await Sms.instance.openRequest();
      // A notification tapped while permissions were being requested takes precedence.
      if (mounted && req != null && _openVersion == 0) _open(req);
    } else {
      await _widgets?.refresh();
    }
  }


  /// Opens what was asked for from outside the app, in the frame: a circle, a space, a network's chat, a pairing,
  /// a conversation by its thread or its people, or a new message.
  Future<void> _open(OpenRequest req) async {
    final kind = req.inbox == strangerKey ? 'device' : req.kind;
    final notification = req.inbox != null || req.thread != null || req.computers;
    Analytics.instance.capture(notification ? UsageEvent.notificationOpened : UsageEvent.externalOpened, {'kind': kind});
    if (req.add != null && _shell.currentState == null) {
      await PendingAddLink.hold(req.add!);
      return;
    }
    // A circle's link opened before the app is set up: held, and the circle opened once it is (lib/circles/pending_link.dart).
    if (req.circle != null && (_isDefault != true || usernameDue(AppState.of(context), named: Me.instance.username != null) || (Sms.standalone && Me.instance.username == null))) {
      if (!await PendingCircleLink.hold(req.circle!) && mounted) toast(context, 'That circle link isn\'t complete. Ask for it again.');
      return;
    }
    final nav = _navigator.currentState;
    if (nav == null || _isDefault != true) return;
    // Resolving a phone number or a thread can outlive a newer request.
    final version = ++_openVersion;
    nav.popUntil((r) => r.isFirst);
    // What is asked for opens in the frame's pane (lib/ui/shell/shell.dart): over the list on a narrow screen, beside it
    // on a wide one. The frame is on the screen a frame after the app is found to be the default.
    if (_shell.currentState == null) await WidgetsBinding.instance.endOfFrame;
    final shell = _shell.currentState;
    if (shell == null || version != _openVersion) return;
    shell.home();
    if (req.homeWidget case final target?) {
      await _widgets?.open(target, () => mounted && version == _openVersion && shell.mounted ? shell.messageContext : null);
      return;
    }
    if (req.inbox != null && req.inbox!.startsWith('circle:')) {
      // Someone joined a circle (above): the circle.
      final c = Circles.instance.bySeed(req.inbox!.substring('circle:'.length));
      if (c != null) shell.openCircle(c);
    } else if (req.inbox != null && req.inbox!.startsWith('snooze:')) {
      // A snooze's notification (lib/chat/snooze.dart, GMFB-36): its conversation, or its space's chat, and a message's
      // shown in it as it opens.
      final key = req.inbox!.substring('snooze:'.length);
      final chat = Snoozed.chatOf(key);
      if (key != chat) Snoozed.instance.showOnOpen(chat, key.substring(chat.length + 1));
      if (chat.startsWith('text:')) {
        final thread = int.tryParse(chat.substring('text:'.length));
        if (thread != null) {
          final people = await Sms.instance.people(thread);
          if (shell.mounted && version == _openVersion) shell.openThread(thread, people);
        }
      } else if (chat.startsWith('space:')) {
        final room = chat.substring('space:'.length);
        final c = Voice.instance.channels.where((x) => x.room == room).firstOrNull;
        if (c != null) shell.openSpace(c);
      }
    } else if (req.inbox == strangerKey) {
      // A device using the account that isn't on its list (lib/account/strangers.dart): the account's devices.
      shell.show(const DevicesScreen());
    } else if (req.inbox != null && req.inbox!.startsWith('space:')) {
      // A mention's notification (lib/voice/mention_alerts.dart): the space it was in, where it is listed.
      // Older Android notifications used the seed as the destination.
      final id = req.inbox!.substring('space:'.length);
      final c = Voice.instance.channels.where((x) => x.room == id || x.seed == id).firstOrNull;
      if (c != null) shell.openSpace(c);
    } else if (req.inbox != null) {
      // A Signal or Telegram message's notification: its chat.
      final at = req.inbox!.indexOf(':');
      final network = at < 0 ? null : Inbox.instance.named(req.inbox!.substring(0, at));
      if (network != null) {
        final (id, target, root) = InboxAlerts.destination(req.inbox!.substring(at + 1));
        final chat = network.chats.where((c) => c.id == id).firstOrNull;
        shell.show(InboxChatScreen(network: network, chatId: id, fallback: chat, showMessage: target, showRoot: root), showing: 'inbox:${network.id}:$id');
      }
    } else if (req.circle != null) {
      // A circle's invite link opened from outside the app: the circle where it is held, else its invite to answer.
      // A link cut short or bent says so, rather than opening a new message with the link in it.
      if (!openCircleLink(shell, req.circle!) && shell.mounted) toast(shell.context, 'That circle link isn\'t complete. Ask for it again.');
    } else if (req.add != null) {
      // Someone's add-me link (GMFB-34): asked first, then the friend request (lib/friends/add_link.dart).
      if (shell.mounted) askToAdd(shell.context, req.add!);
    } else if (req.relay != null) {
      // A relay's link, from the QR code of one hosted from someone's app (lib/relay_host): asked first, then used.
      if (shell.mounted) unawaited(askToUseRelay(shell.context, req.relay!));
    } else if (req.pairing != null) {
      // A computer's pairing link, opened by the camera: the pairing page, which asks first.
      shell.show(PairComputerScreen(offered: req.pairing));
    } else if (req.computers) {
      // The "Paired with …" notification.
      shell.settings('computers');
    } else if (req.thread != null) {
      final people = await Sms.instance.people(req.thread!);
      if (shell.mounted && version == _openVersion) shell.openThread(req.thread!, people);
    } else if (req.addresses.isNotEmpty) {
      final thread = await Sms.instance.threadFor(req.addresses);
      if (!shell.mounted || version != _openVersion) return;
      final people = <Person>[for (final a in req.addresses) await Sms.instance.contact(a)];
      if (shell.mounted && version == _openVersion) shell.openThread(thread, people, draft: req.body);
    } else {
      shell.compose(body: req.body);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isDefault == null) return ColoredBox(color: context.tokens.color('glacier-bg'));
    // Part way through setting up RCS from Settings (lib/ui/inbox/rcs_setup.dart `rcs_setup`): Google Messages was made the
    // default, so Uplink can't send texts until it is beside it, and the same steps carry on here. Back passes texts by
    // for now: the app opens, and Settings › Texts carries the steps on.
    if (!_isDefault!) {
      return GhostPage(
        title: 'Set up RCS',
        onBack: () {
          passTextsBy(AppState.of(context));
          setState(() => _isDefault = true);
          _check(first: true);
        },
        body: ListView(
          padding: EdgeInsetsDirectional.fromSTEB(context.tokens.space(4), 0, context.tokens.space(4), context.tokens.space(10)),
          children: [RcsSteps(onDone: () => _check(first: true))],
        ),
      );
    }
    // An iPhone of its own starts with a username (lib/standalone/welcome.dart); it is never asked to be the
    // default for texts.
    if (Sms.standalone && Account.instance.ended) return const RestartScreen();
    if (Sms.standalone && Me.instance.username == null) return StandaloneWelcome(onDone: () => setState(() {}));
    // A new Android install (lib/app/first_start.dart startedFresh): the username next. Once _check has run, since the
    // relay server is dialled only once the app has started.
    final app = AppState.of(context);
    if (usernameDue(app, named: Me.instance.username != null)) {
      return StandaloneWelcome(onDone: () {
        app.setFlag(accountDueKey, false);
        setState(() {});
      });
    }
    // Past the welcome: an iPhone may be woken while closed (lib/standalone/wake.dart).
    if (Sms.standalone) IosWake.start();
    // The list, and what is opened from it beside it where the screen is wide enough (a folding phone opened out).
    return AppShell(key: _shell, paneObservers: _paneWatch);
  }
}

/// Keep Flutter's scroll controller and gestures, with a small inset from pane dividers.
class _DesktopScrollBehavior extends ScrollBehavior {
  const _DesktopScrollBehavior();

  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) {
    return RawScrollbar(
      controller: details.controller,
      thickness: 5,
      radius: const Radius.circular(5),
      crossAxisMargin: 3,
      mainAxisMargin: 4,
      thumbColor: context.tokens.color('app-ink-3').withValues(alpha: 0.52),
      child: child,
    );
  }
}

/// Ghost.md's ink.css on the kit's parts no token reaches (as Ghost Keyboard's main.dart does).
class InkOverrides extends StatelessWidget {
  const InkOverrides({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => GlacierOverrides(
        liquid: switch (UiMotion.of(context)) {
          UiMotion.off => LiquidMotion.off,
          UiMotion.subtle => LiquidMotion.subtle,
          UiMotion.playful => LiquidMotion.playful,
        },
        switchThumbColor: _paper,
        segmentedSelectedLabelColor: _onAccent,
        segmentedThumbShadow: _none,
        // Under Dial-Up every segmented toggle is a row of push buttons, the chosen one held in (RetroSegment); every
        // other look keeps the kit's track and sliding thumb.
        segmentedSegment: isBevelChrome(context.tokens) ? _retroSegment : null,
        child: context.tokens.attrs['platform'] == 'desktop'
            ? ScrollConfiguration(behavior: const _DesktopScrollBehavior(), child: child)
            : child,
      );

  static Widget _retroSegment(BuildContext context, GlacierSegmentLook look) => RetroSegment(look: look);

  static Color _paper(Tokens t) => t.color('app-paper');

  /// The words on a toggle's chosen tab (`--app-on-segment`, ink.css): on the accent it wears (lib/appearance/accent.dart), or
  /// the ink where the tab is a tone, as under Uplink's own look.
  static Color _onAccent(Tokens t) => t.color('app-on-segment');
  static List<BoxShadow> _none(Tokens t) => const [];
}

/// The status and navigation bars' icons, dark on the light theme and light on the dark.
class _SystemBars extends StatelessWidget {
  const _SystemBars({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final dark = context.tokens.isDark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(
        statusBarColor: const Color(0x00000000),
        systemNavigationBarColor: const Color(0x00000000),
      ),
      child: child,
    );
  }
}

/// Connect a paired computer's requests to the services running on this phone.
void registerPhoneAnswers(AppState app) {
  // And the number's verification, done here for a paired computer that asks (Sms.me on the computer).
  Sms.answer('me', Me.instance.forComputer);
  // And friends by username, added and answered from a paired computer (lib/friends/buddies.dart).
  Sms.answer('buddies', Buddies.instance.forComputer);
  // And what a paired computer is handed to have friends and circles of its own (lib/friends/handover.dart).
  Sms.answer('handover', answerHandover);
  // A paired computer's voice channels are the phone's (lib/voice/channels.dart).
  Sms.answer('voice', Voice.instance.answerDesk);
  // And how RCS stands here, for a paired computer to say so (lib/gm/rcs_share.dart, GMFB-11).
  Sms.answer('rcs', (_) => RcsShare.answer(app));
  // And the networks' sign-ins, for a paired computer that can't read the account's itself (lib/inbox/curl_sync.dart).
  Sms.answer('signins', CurlSync.instance.forComputer);
  // And its Telegram approves a paired computer's sign-in (lib/inbox/telegram.dart).
  Sms.answer('telegram', (args) async {
    final tg = Inbox.instance.named('telegram');
    if (tg is! Telegram) throw StateError('Telegram isn\'t in this build of the app.');
    return tg.answerComputer(args);
  });
}

/// Route notifications to the phone once its networks have been started.
/// The app retains one subscription to circle joins for its lifetime.
StreamSubscription<CircleJoin> watchPhoneAlerts(AppState app, Sms phone, Stream<CircleJoin> joins) {
  // Their new messages notified, and the phone kept connected to them while Uplink is out of sight
  // (lib/inbox/alerts.dart).
  // Why Android keeps the app running after its screen is closed: networks signed in, and a friend's call to ring
  // where the person chose that (lib/app/keep_running.dart, GMFB-28).
  final running = KeepRunning.instance ??= (KeepRunning(keep: (names, {required calls}) => unawaited(phone.keepNetworks(names, calls: calls)))..follow(app));
  if (PlatformInfo.isIOS) DeskNotices.instance?.watchInbox();
  InboxAlerts.instance ??= InboxAlerts(
    quiet: (network, chat) => spaceQuiet(app, network, chat),
    notify: (a) => phone.notifyInbox(a.key, network: a.network, title: a.title, body: a.body, group: a.group, count: a.count),
    cancel: phone.cancelInbox,
    keepAlive: running.networks,
    inFront: () => WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
  )..watch(Inbox.instance);
  // First messages from someone new on the networks the Human check guards, held until they answer its question
  // (lib/inbox/human_check.dart; GMFB-23, Matt, Mac 0.12.6: "have new messages from that platform stay hidden from
  // notificatoins and my messages until they solve a small challenge").
  startHumanCheck(app);
  // Mentions of this device in spaces' chats, notified (lib/voice/mention_alerts.dart).
  MentionAlerts.instance ??= MentionAlerts(
    notify: (a) => phone.notifyInbox(a.key, network: a.where, title: a.title, body: a.body, group: true),
    cancel: phone.cancelInbox,
    inFront: () => WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
    on: () => app.flag('notif_mentions'),
  );
  // Someone new in one of this phone's circles, notified while Uplink is in the background (in front, the list says
  // it: lib/ui/shell/shell.dart).
  return joins.listen((j) {
    if (!app.flag('notif_joins') || WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) return;
    final firstChat = j.circle.channels.where((c) => c.kind != SpaceKind.files).firstOrNull;
    unawaited(phone.notifyInbox(
      'circle:${j.circle.seed}',
      network: j.circle.name,
      title: j.line,
      body: firstChat != null ? 'Say hello in #${firstChat.name}' : 'Say hello',
      group: true,
    ));
  });
}
