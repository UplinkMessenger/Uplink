/// Connect, from the navigation rail (lib/ui/shell/nav_rail.dart): the other apps whose chats can come in, in a window over the
/// app. It is the second step of setting up a new computer (lib/ui/account/desk_setup.dart) by itself, with every app this
/// device can connect to. A press on one installs its plugin, where it isn't, and opens its sign-in ([connectNetwork]).
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../gm/connection.dart';
import '../../inbox/connection_check.dart';
import '../../inbox/helper_store.dart';
import '../../inbox/inbox.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../plugins/plugin_sync.dart';
import '../../sms.dart';
import '../common/common.dart' show IconTap, toast;
import '../account/desk_setup.dart' show DeskSetup, SetupFrame, SetupStep, setupRoute;
import '../account/desk_setup_steps.dart' show SetupApp, SetupApps, androidTexts, setupApps;
import '../motion/motion.dart' show Pace;
import 'inbox_ui.dart' show openInboxSignIn;
import '../shell/shell.dart' show AppShellState;

/// Whether the rail has it: on a computer. A browser has none of the networks, and a phone its own ways in.
bool get connectHere => core.loginOnDesktop(Sms.computer, Sms.browser);

const _googleMessages = (id: GoogleMessagesConnection.id, name: 'Google Messages');

/// Keep both ways to connect texts together. Direct pairing needs the desktop helper.
List<SetupApp> connectApps() => core.loginApps(
  known: const [...setupApps, _googleMessages],
  networks: [
    if (GoogleMessagesConnection.desktop case final gm? when connectHere && gm.available)
      (app: _googleMessages, available: true, ready: gm.paired),
    for (final n in Inbox.instance.networks)
      (app: (id: n.id, name: n.name), available: n.canConnect, ready: n.state == InboxState.ready),
  ],
  texts: androidTexts,
);

/// Installs [n]'s plugin where it isn't on yet, waiting for what it needs to be fetched, and opens its sign-in, in a window
/// over the one it is asked from; done once that is closed. One that kept its session is signed in by that alone. What went
/// wrong is said, and nothing is opened. Setting up a new computer signs in by it too ([DeskSetup.signIn], lib/desktop/main.dart).
Future<void> connectNetwork(BuildContext context, InboxNetwork n) async {
  var action = core.loginConnect(n.enabled, n.state.name);
  if (action.install) {
    // As its switch in Settings does it. The account's other computers keep their own
    // download decision; its phones fetch it once there is a sign-in for them (lib/inbox/curl_sync.dart).
    PluginSync.instance.switched('net${n.id}', true);
    await Inbox.instance.enable(n);
    action = core.loginConnect(n.enabled, n.state.name);
  }
  // Closed meanwhile, or another app's sign-in is up.
  if (!context.mounted || action.skip || ModalRoute.of(context)?.isCurrent == false) return;
  if (action.unavailable) return toast(context, n.error ?? 'Not in this build'.t, tone: GlacierToastTone.danger);
  await openInboxSignIn(context, n);
}

/// Opens the window over the page [context] is on, where nothing is over that already: once, however often it is asked
/// for.
Future<void> showConnect(BuildContext context) async {
  if (ModalRoute.of(context)?.isCurrent == false) return;
  await Navigator.of(context, rootNavigator: true).push(setupRoute<void>(context, 'connect', (_) => const ConnectWindow(), dismissible: true));
}

/// The window. A sign-in has a window of its own (lib/ui/inbox/sign_in_window.dart): this one is out of sight while that is
/// up, and back with the apps after.
class ConnectWindow extends StatefulWidget {
  const ConnectWindow({super.key});

  @override
  State<ConnectWindow> createState() => _ConnectWindowState();
}

class _ConnectWindowState extends State<ConnectWindow> {
  final _pages = GlobalKey<NavigatorState>();

  /// Back a page in the window, or closed where the apps are what is shown.
  Future<void> _back() async {
    if (await _pages.currentState?.maybePop() ?? false) return;
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => AnimatedOpacity(
        opacity: ModalRoute.isCurrentOf(context) == false ? 0 : 1,
        duration: Pace.time(context, Pace.small),
        child: _window(context),
      );

  Widget _window(BuildContext context) => CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): () => unawaited(_back())},
        child: SetupFrame(
          key: const ValueKey('connect-window'),
          label: 'Connect'.t,
          size: SetupFrame.fit(context, const Size(724, 624)),
          // The window's own edges, not the screen's: no room kept for a status bar or the window's buttons.
          child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            removeBottom: true,
            removeLeft: true,
            removeRight: true,
            child: PopScope(
              canPop: false,
              onPopInvokedWithResult: (popped, _) {
                if (!popped) unawaited(_back());
              },
              child: Navigator(
                key: _pages,
                onGenerateRoute: (_) => PageRouteBuilder<void>(pageBuilder: (_, _, _) => _Apps(onClose: () => Navigator.of(context).pop())),
              ),
            ),
          ),
        ),
      );
}

class _Apps extends StatefulWidget {
  const _Apps({required this.onClose});
  final VoidCallback onClose;

  @override
  State<_Apps> createState() => _AppsState();
}

class _AppsState extends State<_Apps> {
  final _busy = <String>{};

  @override
  void initState() {
    super.initState();
    // Each tile says how its network's connection stands: asked for afresh as they come on the screen, where that is
    // not known from a moment ago. After this frame, as it is told to them.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(ConnectionCheck.instance.checkAll());
    });
  }

  Future<void> _press(String id) async {
    if (id == androidTexts || id == GoogleMessagesConnection.id) {
      // These are separate native settings pages, not inbox plugins.
      widget.onClose();
      return AppShellState.live?.settings(id == androidTexts ? 'phone' : GoogleMessagesConnection.id);
    }
    final n = Inbox.instance.named(id);
    if (n == null || !_busy.add(id)) return;
    setState(() {});
    try {
      await (DeskSetup.signIn ?? connectNetwork)(context, n);
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  /// What a tile says: what a press does, or how far that is.
  String _status(String id) {
    if (!_busy.contains(id)) return 'Connect'.t;
    final part = Inbox.instance.named(id)?.fetching;
    return part == null ? 'Connecting…'.t : '${(part * 100).round()}%';
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ColoredBox(
      color: t.color('app-paper'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(36, 30, 24, 18),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Semantics(header: true, child: Text(SetupStep.chats.title, style: pageText(t, t.lenOf('1.625rem'), weight: 'bold', color: t.color('app-ink'), tracking: -.8, height: 1.2))),
                const SizedBox(height: 7),
                Text(SetupStep.chats.words, style: pageText(t, t.lenOf('0.9375rem'), color: t.color('app-ink-2'), height: 1.45)),
              ]),
            ),
            const SizedBox(width: 12),
            IconTap(key: const ValueKey('connect-close'), icon: Lucide.x, label: 'Close', size: 20, onPressed: widget.onClose),
          ]),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(36, 2, 36, 32),
            child: ListenableBuilder(
              listenable: Listenable.merge([Inbox.instance.switches, HelperStore.instance, GoogleMessagesConnection.desktop, ...Inbox.instance.networks]),
              builder: (context, _) => SetupApps(apps: connectApps(), busy: _busy, status: _status, onPressed: _press),
            ),
          ),
        ),
      ]),
    );
  }
}
