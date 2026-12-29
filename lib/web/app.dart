import '../chat/hidden_chats.dart';
import '../ui/inbox/sign_in_asks.dart';
import '../ui/people/username_prompt.dart' show usernamePromptLive;
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../ui/common/common.dart' show RightClick, push;
import '../me/username_approval_link.dart';
import '../ui/people/username_approval_qr.dart';
import '../ui/people/collectible_names.dart';
import '../appearance/accent.dart';
import '../account/account.dart';
import '../app/app_seen.dart';
import '../app_core.dart' show AppCore;
import '../app_state.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import '../desktop/notices.dart';
import '../emoji/emoji_sets.dart';
import '../files/files_store.dart' show FilesStore;
import '../app/keys.dart';
import '../kit/settings_css.dart';
import '../appearance/looks.dart';
import '../ui/common/app_scale.dart';
import '../ui/common/text_scale.dart';
import '../main.dart' show InkOverrides, ghostTypography, connectSoundboardFiles;
import '../me/me.dart';
import 'package:uplink_routes/carrier.dart' show CarrierState;
import '../net/hub_carrier.dart' show HubCarrier;
import '../net/net.dart';
import '../friends/people.dart';
import '../perf/pictures_away.dart';
import '../app/sounds.dart';
import '../plugins/pack/pack.dart' show InstalledPlugins;
import '../plugins/registry.dart' show PluginRegistry, logPluginError;
import '../sms.dart';
import '../standalone/standalone.dart';
import '../standalone/store.dart' show StoreLost;
import '../standalone/welcome.dart';
import '../friends/add_link.dart';
import '../friends/pending_add_link.dart';
import '../ui/settings/settings.dart' show SettingsSources;
import '../ui/shell/shell.dart';
import '../voice/space_groups.dart';
import 'browser.dart';
import 'emoji.dart';
import 'settings.dart';
import 'store.dart';
import '../l10n/words.dart';
import '../analytics/analytics.dart';
import '../app_version.dart' show appVersion;
import '../ui/motion/motion.dart' show ThemeWash;

/// Uplink in a web page (Matt: "the full web client"; docs/network/open-network.md, part 6): one more device of an
/// account, running as a computer with no phone linked does ([Sms.standalone], lib/standalone), on the same calls
/// ([StandaloneCalls]) with the browser's own store under them (store.dart).
///
/// Only what a browser can do is set up. A computer's start (lib/desktop/main.dart) also makes the link to a phone,
/// Google Messages' helper, Files spaces' store, the other networks' chats, plugins and the Marketplace, the local
/// API and the app's own updates: each of those needs a folder, a helper program or a socket a page hasn't got, so
/// none is made here, and the screens leave out what would lead to them. What is shared with a computer's start is
/// the standalone calls and [startPeople]: the routes, friends, groups, spaces and circles.
///
/// One tab at a time ([Browser.holdTab]): two tabs of one browser are the same device to the hub, and each would
/// take the other's place there for ever, and both would write the one store. A browser without the lock between tabs
/// that makes sure of it is told so, and nothing is started ([Browser.unfit]).
///
/// [openCore] loads the browser runtime before reserving the tab or opening the store.
/// [startServices] lets an offline browser test exercise the real profile and
/// first frame without starting network routes, file transfers or polling.
Future<void> webMain({
  Browser? browser,
  Future<void> Function() openCore = core.open,
  void Function(AppState, Browser) startServices = startBrowserServices,
}) async {
  Analytics.launchedAt = DateTime.now();
  WidgetsFlutterBinding.ensureInitialized();
  RightClick.watch();
  // A call's media (packages/uplink_voice) reads only while the page can be seen: told how to know that.
  AppSeen.lendToCalls();
  final b = browser ?? Browser.instance;
  final unfit = b.unfit;
  if (unfit != null) return runApp(WebNotice(words: unfit));
  try {
    await openCore();
  } catch (error) {
    debugPrint('Uplink\'s core did not open: $error (node native/core/web/build.mjs web builds it)');
    return runApp(WebNotice(words: 'Part of Uplink didn\'t load.', more: 'Check your connection, then try again.', action: 'Try again', onAction: () async => b.reload()));
  }
  // Picture-cache policy asks the core for its sampling settings immediately.
  PicturesAway.start();
  final hold = await b.holdTab(onAsked: letGo, onTaken: _taken);
  if (hold == null) {
    // Open in another tab already: said, with the way to have it here instead.
    return runApp(WebNotice(
      words: 'Uplink is open in another tab.',
      more: 'It runs in one tab at a time, so each message arrives once.',
      action: 'Use it here',
      onAction: () async {
        try {
          await b.takeTab(onAsked: letGo, onTaken: _taken);
        } on StateError {
          // The browser refused even the final request. Keep the notice
          // and leave the store unopened so only its current owner writes.
          return;
        }
        await _start(b, startServices);
      },
    ));
  }
  await _start(b, startServices);
}

/// Another tab is taking over. The routes first, so nothing more comes in or goes out here once the other is to have
/// them: a message heard by this tab after it had written its last would be lost with it. Then everything asked to be
/// kept is written, and nothing is written after, so this tab's last write can't cross the other's first.
@visibleForTesting
Future<void> letGo() async {
  _stopChecking();
  final calls = Sms.calls;
  core.TabStep? step;
  while (true) {
    step = core.tabNext(step, calls is StandaloneCalls && calls.closed);
    switch (step) {
      case core.TabStep.stopRoutes:
        try {
          await Net.instance.shutdown();
        } catch (_) {}
      case core.TabStep.writePrefs:
        await Sms.instance.prefsWritten();
      case core.TabStep.flush:
        if (calls is StandaloneCalls) await calls.flushed();
      case core.TabStep.close:
        if (calls is StandaloneCalls) calls.close();
      case core.TabStep.finished: return;
    }
  }
}

/// The lock was taken from this tab without waiting for it (it said nothing in time): nothing more is written here,
/// as the page starts again.
void _taken() {
  _stopChecking();
  final calls = Sms.calls;
  if (calls is StandaloneCalls) calls.close();
}

/// The hub this build was made for (`node tool/build/build-web.mjs --hub wss://satellite.im/hub`, `--dart-define=GHOST_WEB_HUB`):
/// the build for app.satellite.im names satellite.im's; a relay's own build names none.
const builtHub = String.fromEnvironment('GHOST_WEB_HUB');

/// Whether this build has Files spaces (Sms.browserFiles; docs/network/open-network.md, part 6): on unless left out
/// (`node tool/build/build-web.mjs --no-files`, `--dart-define=GHOST_WEB_FILES=false`; GMFB-30, since 2026-11-25).
const webFiles = bool.fromEnvironment('GHOST_WEB_FILES', defaultValue: true);

/// Whether this build joins calls (Sms.browserCalls): on unless left out (`node tool/build/build-web.mjs --no-calls`,
/// `--dart-define=GHOST_WEB_CALLS=false`; GMFB-30, since 2026-11-25).
const webCalls = bool.fromEnvironment('GHOST_WEB_CALLS', defaultValue: true);

/// Where the hub is for a page at [address]: the one the build names ([built], [builtHub]: app.satellite.im's is on
/// satellite.im, an address of its own, so no page of the site's can read what the app keeps); or, for a build that names
/// none, beside the app's own folder, `/hub` where the page is `/app/`, as a relay that serves the app itself has it
/// (services/relay/lib/web_app.dart). Either way the page's policy lets it speak to that one address and its own
/// (web/index.html).
String hubFor(Uri address, {String built = builtHub}) => core.pageHub(
  built: built,
  secure: address.scheme == 'https',
  authority: Uri(host: address.host, port: address.hasPort ? address.port : null).authority,
  path: address.path,
);

bool _losing = false;

/// What this browser kept can't be opened (a sealed record under another key, or changed): it is all deleted, and the
/// page starts again saying so, for the person to sign in again. A store that can't be trusted is never quietly made
/// someone new.
Future<void> _lost(Browser b, BrowserStore kept) async {
  // Once: every record after the first that won't open says the same.
  if (_losing) return;
  _losing = true;
  final calls = Sms.calls;
  if (calls is StandaloneCalls) calls.close();
  try {
    await Net.instance.shutdown();
  } catch (_) {}
  if (core.storeFailed(problem: core.StoreProblem.lost, page: true, attempt: 1, tries: 1) == core.StoreAction.wipePage) {
    await kept.wipe();
  }
  b.reload(note: 'lost');
}

/// Starts the app in the page: opens what the browser keeps, sets up the app's parts as a browser has them, and
/// shows the first screen; a notice in their place where this browser won't serve.
Future<void> _start(Browser b, void Function(AppState, Browser) startServices) async {
  // Why the page was loaded again with nothing (signed out, removed, a store lost), said on the welcome.
  final note = b.takeNote();
  // The stylesheets wait on nothing the browser keeps: asked for now, and waited for beside the person's choices, where
  // what went wrong with them is said.
  final accentsReady = AccentSheets.load()..ignore();
  final BrowserStore kept;
  try {
    kept = await b.openStore();
  } catch (_) {
    return runApp(const WebNotice(
      words: 'This browser won\'t keep anything for this page.',
      more: 'Uplink keeps who you are and your conversations in the browser. A private window, or a browser set to keep nothing, has nowhere for them.',
    ));
  }
  // Kept through a browser running short of space, where it agrees to (each browser decides; a site visited often, or
  // added to the home screen, mostly is).
  unawaited(b.keep());
  final calls = StandaloneCalls.on(WebStandaloneStore(kept));
  // Starting again is the page loaded again, once what was asked to be kept is written (with why, where everything
  // here was just deleted); a link opens beside the page.
  calls.restart = () async {
    await calls.flushed();
    b.reload(note: calls.endNote);
    return true;
  };
  calls.openLink = (url) async => b.openTab(url);
  try {
    await calls.loadAgain();
  } on StoreLost {
    return _lost(b, kept);
  } catch (_) {
    // Couldn't be read just now (the browser's store busy, or full): said, with a way to try again, and nothing written,
    // so nothing is put over what is there.
    kept.close();
    return runApp(WebNotice(
      words: 'Uplink couldn\'t read what this browser keeps for it just now.',
      more: 'Nothing was changed. Try again in a moment; if it keeps happening, the browser may be short of space.',
      action: 'Try again',
      onAction: () async => b.reload(),
    ));
  }
  // Found while the app runs: the same.
  kept.onLost = (_) => unawaited(_lost(b, kept));
  if (note != null) await calls.invokeMethod('setPref', {'key': StandaloneCalls.noteKey, 'value': note});
  Sms.calls = calls;
  Sms.standalone = true;
  Sms.browser = true;
  Sms.browserName = b.name;
  // Calls, unless this build left them out (tool/build/build-web.mjs --no-calls): the page's own WebRTC, the app's own call code.
  Sms.browserCalls = webCalls;
  // Files spaces, unless this build left them out (tool/build/build-web.mjs --no-files): the app's own files store, keeping nothing
  // in the browser (FilesStore.browser).
  Sms.browserFiles = webFiles;
  Net.homeHub = hubFor(b.address);
  // What a page can't run is never made. Plugins: none of the app's own (they sort texts, draw cards for links
  // fetched from other sites, and add to calls: nothing a page has), and none from the Marketplace, which need a
  // folder to keep them in. The other networks' chats need helper programs, and are none in a browser
  // (lib/inbox/inbox.dart).
  PluginRegistry.instance = PluginRegistry(const [], onError: logPluginError);
  InstalledPlugins.instance = InstalledPlugins(storeAllowed: false, devAllowed: false);

  final state = AppState();
  final preferences = state.load();
  // Start the chosen font alongside the language and sheet. FontLoader
  // invalidates text layout when it arrives, including after first paint.
  ensureEmojiFont = loadEmojiFont;
  String? family() => emojiFamilyOf(state.emoji);
  final (accents, _) = await (accentsReady, preferences.then((_) {
    unawaited(loadEmojiFont(family()!));
    return Words.instance.follow(state);
  })).wait;
  installSettingsStyles(accents.base);
  await HiddenChats.start();
  // Another emoji set is fetched when it is chosen (emoji.dart).
  state.addListener(() => loadEmojiFont(family()!));
  // The app's sounds, the page's own to play (GMFB-168), from its first press on.
  Sounds.instance.start(state);
  DeskNotices.start(state);
  // The keyboard's commands (lib/app/keys.dart), and the app's own network: the routes, friends, groups, spaces and
  // circles, as a computer of its own runs them (lib/friends/people.dart).
  Keys.instance.start(state);
  // Settings › About, the page's own (settings.dart): a phone's and a computer's are theirs.
  SettingsSources.add(browserSettings);
  startServices(state, b);
  // A new device asking to sign in to this account with its password: Approve or Refuse.
  SignInAsks.attach(_webNavigator);
  // Usage events to PostHog under a pseudonym (lib/analytics), as the app's own start does (lib/main.dart).
  Analytics.instance.start(state, appVersion: appVersion);
  usernamePromptLive = true;
  final invite = b.takeInvite();
  if (invite != null && addLinkReferral(invite) != null) await PendingAddLink.hold(invite);
  runApp(WebApp(state: state, accents: accents));
  Analytics.instance.measureFirstFrame();
}

VoidCallback? _stopRemovalWatch;

void _stopChecking() {
  _stopRemovalWatch?.call();
  _stopRemovalWatch = null;
}

/// Start account checks even if one of the local adapters fails to open.
void startBrowserServices(
  AppState state,
  Browser b, {
  Future<void> Function(AppState) connectPeople = startPeople,
  Future<void> Function({required AppCore seat})? startFiles,
}) {
  _stopChecking();
  connectSoundboardFiles();
  unawaited(Future<void>.sync(() => connectPeople(state)).catchError((Object error) {
    debugPrint('Browser conversation startup failed: ${error.runtimeType}');
  }));
  if (webFiles) {
    // Circles opens the page's key store asynchronously. Files must listen on
    // that same core, including when a space opens before the keys are ready.
    final openFiles = startFiles ?? FilesStore.instance.start;
    unawaited(Future<void>.sync(() => openFiles(seat: AppCore.of(state))).catchError((Object error) {
      debugPrint('Browser files startup failed: ${error.runtimeType}');
    }));
  }
  SpaceGroups.instance.start(state);
  _stopRemovalWatch = watchForRemoval(b);
}

/// How often a page left open asks whether its browser is still on the account's list.
@visibleForTesting
Duration removalCheckEvery = Duration(milliseconds: core.pageWatchInterval());

/// A browser removed from the account while its tab stays open (a library's computer) stops being the account within
/// a few minutes, as soon as the page is looked at again, or as the hub's connection comes back, not only when it is
/// next loaded: Account.check, which deletes only on the account's own signed removal. Asked no more than every half
/// minute however often the tab is brought back.
@visibleForTesting
void Function() watchForRemoval(Browser b, {DateTime Function()? now, Net? routes}) {
  final network = routes ?? Net.instance;
  final clock = now ?? DateTime.now;
  HubCarrier? hub;
  core.PageWatch? watch;
  void check({bool? up, bool changed = false}) {
    final next = watch = core.pageWatch(previous: watch, now: clock().millisecondsSinceEpoch, up: up, changed: changed);
    if (next.check) unawaited(Account.instance.check());
  }

  final every = Timer.periodic(removalCheckEvery, (_) => check());
  final stopVisible = b.onVisible(check);
  void stateChanged() => check(up: hub?.state.value == CarrierState.up);
  void netChanged() {
    final now = network.hub;
    if (identical(now, hub)) return;
    hub?.state.removeListener(stateChanged);
    hub = now;
    now?.state.addListener(stateChanged);
    check(up: hub?.state.value == CarrierState.up, changed: true);
  }

  network.addListener(netChanged);
  netChanged();
  return () {
    every.cancel();
    stopVisible();
    network.removeListener(netChanged);
    hub?.state.removeListener(stateChanged);
  };
}

/// The app in the page: the one frame every device has (lib/ui/shell/shell.dart), which puts the list and what is open side
/// by side in a wide window and one over the other in a narrow one. A wide window is read at a computer's sizes and a
/// narrow one at a phone's ([Sms.browserWide]).
final _webNavigator = GlobalKey<NavigatorState>();

class WebApp extends StatefulWidget {
  const WebApp({super.key, required this.state, required this.accents});
  final AppState state;
  final AccentSheets accents;

  @override
  State<WebApp> createState() => _WebAppState();
}

class _WebAppState extends State<WebApp> {
  /// Told of the pages opened and closed on the app's navigator: the same ones for as long as the app is drawn. Made
  /// anew in a build, as they were at every changed choice, they know nothing of the pages already open.
  final _observers = <NavigatorObserver>[AnalyticsWatch()];

  @override
  Widget build(BuildContext context) {
    final WebApp(:state, :accents) = widget;
    return AppScale(child: AppScope(
        state: state,
        child: ListenableBuilder(
          listenable: state,
          builder: (context, _) => WidgetsApp(
            // What a new device asking to sign in is put to the person on (lib/ui/inbox/sign_in_asks.dart).
            navigatorKey: _webNavigator,
            title: 'Uplink',
            color: const Color(0xFF4F5BD5),
            debugShowCheckedModeBanner: false,
            navigatorObservers: _observers,
            pageRouteBuilder: <T>(RouteSettings settings, WidgetBuilder builder) => PageRouteBuilder<T>(settings: settings, pageBuilder: (context, _, _) => builder(context)),
            builder: (context, child) {
              final wide = MediaQuery.sizeOf(context).width >= AppShell.wideAt;
              Sms.browserWide = wide;
              return Directionality(textDirection: Words.instance.direction, child: GlacierTheme(
                sheet: accents.of(state),
                attrs: ghostAttrs(state, wide ? 'desktop' : 'mobile'),
                typography: ghostTypography(state.emoji),
                // The text size chosen in Settings, over every page, sheet and toast (GMFB-41, lib/ui/common/text_scale.dart).
                child: AppTextScale(child: InkOverrides(child: ThemeWash(child: GlacierToastProvider(child: child!)))),
              ));
            },
            routes: {Navigator.defaultRouteName: (_) => const WebHome()},
            // Whatever the address says after its # (a link, a bookmark), the app opens on its first page: no page of
            // the app is reached from the address, so nothing hidden here is (the Marketplace, calls) and no address
            // leads anywhere unexpected.
            onGenerateInitialRoutes: (_) => [PageRouteBuilder<void>(settings: const RouteSettings(name: '/'), pageBuilder: (context, _, _) => const WebHome())],
          ),
        ),
      ));
  }
}

/// What the page opens on: a username and a password first (lib/standalone/welcome.dart), then the conversations.
class WebHome extends StatefulWidget {
  const WebHome({super.key});

  @override
  State<WebHome> createState() => _WebHomeState();
}

String? reservationFromFragment(String fragment) {
  if (!fragment.startsWith('reserve=') || fragment.length > 28) return null;
  final input = fragment.substring(8);
  final name = core.collectibleName(input);
  return name != null && !name.protected && name.name == input ? input : null;
}

class _WebHomeState extends State<WebHome> {
  // Accept one prefilled name after normal sign-in. No arbitrary route,
  // lookup, approval or payment can be triggered by the URL.
  late UsernameApprovalLink? _approval = UsernameApprovalLink.fromFragment(Browser.instance.address.fragment);
  late String? _reservation = reservationFromFragment(Browser.instance.address.fragment);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([Me.instance, Account.instance]),
        builder: (context, _) {
          // The username is how anyone reaches someone here.
          if (Me.instance.username == null) return StandaloneWelcome(onDone: () => setState(() {}));
          final approval = _approval;
          if (approval != null) {
            _approval = null;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && Me.instance.username != null && !approval.expired) {
                push<void>(context, (page) => UsernameApprovalReview(link: approval, onReviewPayment: (name, expires) async {
                  if (page.mounted && DateTime.now().millisecondsSinceEpoch < expires) {
                    push<void>(page, (_) => CollectibleNamesPage(initialName: name));
                  }
                }));
              }
            });
          }
          final name = _reservation;
          if (name != null) {
            _reservation = null;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && Me.instance.username != null) {
                push<void>(context, (_) => CollectibleNamesPage(initialName: name));
              }
            });
          }
          return const AppShell(key: ValueKey('browser'));
        },
      );
}

/// A page that says one thing in place of the app: that it is open in another tab, or can't run here. Drawn with no
/// stylesheet, since it stands before anything is loaded.
class WebNotice extends StatefulWidget {
  const WebNotice({super.key, required this.words, this.more, this.action, this.onAction});
  final String words;
  final String? more;

  /// A button under the words, and what it does; while that runs the button says so and can't be pressed again.
  final String? action;
  final Future<void> Function()? onAction;

  @override
  State<WebNotice> createState() => _WebNoticeState();
}

class _WebNoticeState extends State<WebNotice> {
  bool _busy = false;

  /// Runs the button's action, once at a time.
  Future<void> _go() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.onAction!();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    const ink = Color(0xFFFFFFFF), soft = Color(0xFFB8B8B8);
    const face = TextStyle(fontFamily: 'Inter Variable', decoration: TextDecoration.none, color: ink);
    return AppScale(child: Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: const Color(0xFF000000),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Image(image: AssetImage('assets/art/ghost-mark.png'), width: 72, height: 72, excludeFromSemantics: true),
                  const SizedBox(height: 24),
                  Text(widget.words, textAlign: TextAlign.center, style: face.copyWith(fontSize: 20, height: 1.35, fontWeight: FontWeight.w600)),
                  if (widget.more != null) ...[
                    const SizedBox(height: 10),
                    Text(widget.more!, textAlign: TextAlign.center, style: face.copyWith(fontSize: 15, height: 1.45, color: soft)),
                  ],
                  if (widget.action != null) ...[
                    const SizedBox(height: 28),
                    Semantics(
                      button: true,
                      enabled: !_busy,
                      label: widget.action,
                      excludeSemantics: true,
                      child: GestureDetector(
                        key: const ValueKey('web-notice-action'),
                        behavior: HitTestBehavior.opaque,
                        onTap: _busy ? null : _go,
                        child: HoverTarget(
                          enabled: !_busy,
                          child: DecoratedBox(
                            decoration: BoxDecoration(color: _busy ? const Color(0xFF3A3A3A) : ink, borderRadius: BorderRadius.circular(999)),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
                              child: Text(_busy ? 'Opening…' : widget.action!, style: face.copyWith(fontSize: 15, fontWeight: FontWeight.w600, color: _busy ? soft : const Color(0xFF000000))),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    ));
  }
}
