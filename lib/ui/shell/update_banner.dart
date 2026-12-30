import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../desktop/ui/desk_title_bar.dart' show DeskTitleBar;
import '../../kit/gradient_fill.dart';
import '../../kit/settings_type.dart';
import '../../sms.dart';
import '../common/common.dart';
import '../motion/motion.dart';
import 'window_chrome.dart' show MacChrome;
import '../../l10n/words.dart';

/// What the update card and banner say, or null where there is nothing to say: no newer version, one being looked for,
/// or one the app is fetching by itself: where automatic updates are on and this copy can put the update in place,
/// nothing shows until it is down, and then "Uplink 0.12.86 is ready" with Relaunch now. "Is out", with Update now,
/// is for a copy that won't
/// fetch it by itself (automatic updates off, or a copy that can't replace itself). [short] leaves the app's name out,
/// for a column too narrow for it.
String? updateWords(UpdateState u, {bool short = false}) {
  final kind = core.updateNotice(version: u.available, phase: u.phase, automatic: u.auto, canInstall: u.canInstall);
  final what = short ? u.available : 'Uplink ${u.available}';
  return switch (kind) {
    core.UpdateNoticeKind.available => '$what is out',
    core.UpdateNoticeKind.ready => '$what is ready',
    core.UpdateNoticeKind.getting => 'Getting $what${u.progress == null ? '' : ' · ${(u.progress! * 100).round()}%'}',
    core.UpdateNoticeKind.installing => 'Installing $what…',
    core.UpdateNoticeKind.hidden => null,
  };
}

/// Where the app's update stands, heard once for every place that shows it: the card at the top of the list
/// ([UpdateCard]) and, on a computer, the banner across the top of the window ([UpdateUnder]).
class UpdateNotice extends ChangeNotifier with WidgetsBindingObserver {
  UpdateNotice._();
  static final instance = UpdateNotice._();

  UpdateState _update = const UpdateState();
  UpdateState get update => _update;
  StreamSubscription<UpdateState>? _sub;

  Object? _from;
  bool _watching = false;

  /// The version told of so far, and whether it stood in the window when that was last asked ([shownIn]).
  String? _told;
  bool _stands = false;

  /// Begins hearing it (once for the app's updates), and asks where it stands now, as each card or banner comes.
  void listen() {
    if (!_watching) {
      _watching = true;
      WidgetsBinding.instance.addObserver(this);
    }
    final updates = Sms.instance.updates;
    if (!identical(_from, updates)) {
      unawaited(_sub?.cancel());
      _from = updates;
      _sub = updates.stream.listen(_heard);
    }
    _refresh();
  }

  void _refresh() {
    Sms.instance.update().then((u) {
      _heard(u);
      tell();
    }).catchError((_) {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    tell();
    // Android can grant permission in Settings without the downloaded update changing phase.
    if (needsInstallPermission) _refresh();
  }

  void _heard(UpdateState u) {
    // What stands there already goes on, whatever comes of it.
    if (_stands) _told = u.available ?? _told;
    _update = u;
    notifyListeners();
  }

  /// A moment for a new version to come in, which moves everything under it: the app coming to the front, or a page
  /// opened ([UpdateWatch]). One found in between waits for the next, so nothing moves under a finger.
  void tell() {
    final version = _update.available;
    if (version == null || version == _told) return;
    _told = version;
    notifyListeners();
  }

  /// Puts it away for this version ([AppState] `update_dismissed`): it comes back for the next.
  void dismiss(AppState app) => app.set('update_dismissed', _update.available ?? '');

  /// Whether there is something to say that hasn't been put away, and has come in ([tell]).
  bool shownIn(AppState app) => _stands = core.windowBanner(visible: updateWords(_update) != null, told: _told, available: _update.available, dismissed: app.choice('update_dismissed', ''));

  bool get needsInstallPermission => _update.phase == 'ready' && !_update.canInstall;

  Future<void> install() => needsInstallPermission ? Sms.instance.allowInstalls() : Sms.instance.updateInstall();

  void act() => _update.phase == 'ready' ? install() : Sms.instance.updateCheck(install: true);

  /// A test's or a picture's: as if the app had said [u].
  @visibleForTesting
  void debugSet(UpdateState u) {
    _heard(u);
    tell();
  }

  /// As [debugSet], with nobody opening a page or coming to the window just then.
  @visibleForTesting
  void debugHear(UpdateState u) => _heard(u);
}

/// The indigo to violet to pink the update is drawn in: the one thing on the page that is not the page's own colours.
const updateGradient = LinearGradient(begin: AlignmentDirectional.centerStart, end: AlignmentDirectional.centerEnd, colors: [Color(0xFF4F5BD5), Color(0xFF8B5CF6), Color(0xFFEC4899)]);

/// At the top of the list of conversations, above its title and search, while a newer Uplink is waiting: what
/// version, Update now, and a cross. It is part of the list's column, so
/// it pushes the title down rather than lying over anything, and where the list stands beside a pane (a
/// folding phone opened out) it is as wide as the list. Not on a computer, whose window says it across its top
/// ([UpdateUnder]). It used to hang over every page's content under its header.
/// The look itself is asked for as each page opens ([UpdateWatch]); this draws what it found. Put away with its
/// cross, it stays away for that version and comes back for the next.
class UpdateCard extends StatefulWidget {
  const UpdateCard({super.key});

  @override
  State<UpdateCard> createState() => _UpdateCardState();
}

class _UpdateCardState extends State<UpdateCard> {
  UpdateState get _update => UpdateNotice.instance.update;

  @override
  void initState() {
    super.initState();
    UpdateNotice.instance
      ..listen()
      ..addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    UpdateNotice.instance.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppState.of(context);
    final t = context.tokens;
    final notice = UpdateNotice.instance;
    final show = notice.shownIn(app);
    final busy = _update.phase == 'downloading' || _update.phase == 'installing';
    final action = notice.needsInstallPermission ? 'Open settings'.t : _update.phase == 'ready' ? 'Relaunch now'.t : 'Update now'.t;
    const white = Color(0xFFFFFFFF);
    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: !show
          ? const SizedBox(width: double.infinity)
          : LayoutBuilder(builder: (context, box) {
              // In a column that narrow the app's name is left out, so the words and the button still fit.
              final narrow = box.maxWidth < t.lenOf('24rem');
              final said = updateWords(_update, short: narrow);
              return Padding(
                // As wide as the search field and the cards under it.
                padding: EdgeInsetsDirectional.fromSTEB(t.space(2), t.space(2), t.space(2), 0),
                child: DecoratedBox(
                  decoration: GradientBox(
                    // Indigo to violet to pink: the one thing on the page that is not the page's own colours.
                    gradient: updateGradient,
                    borderRadius: BorderRadius.circular(t.radius('xl')),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(t.radius('xl')),
                    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Padding(
                        padding: EdgeInsetsDirectional.fromSTEB(t.space(3), t.space(2), t.space(1), t.space(2)),
                        child: Row(children: [
                          Expanded(child: GlacierPressable(
                            key: const ValueKey('update-card-act'),
                            onPressed: busy ? null : notice.act,
                            button: !busy,
                            builder: (context, state) => Row(children: [
                              Container(
                                width: t.lenOf('2rem'),
                                height: t.lenOf('2rem'),
                                decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0x33FFFFFF)),
                                alignment: Alignment.center,
                                child: IconChange(busy ? Lucide.download : Lucide.sparkles, size: 16, color: white, wash: false),
                              ),
                              SizedBox(width: t.space(2)),
                              Expanded(child: Passage(place: _update.phase, at: const ['available', 'downloading', 'installing', 'ready'].indexOf(_update.phase), axis: Axis.vertical, reach: 8, child: Text(said ?? '', maxLines: 2, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: white, height: 1.25)))),
                              if (!busy)
                                Container(
                                  margin: EdgeInsetsDirectional.only(start: t.space(2)),
                                  padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
                                  decoration: BoxDecoration(color: white.withValues(alpha: state.buttonOpacity()), borderRadius: BorderRadius.circular(t.lenOf('1rem'))),
                                  child: Text(action, style: pageText(t, t.fontSize('sm'), weight: 'bold', color: const Color(0xFF4F3FC4))),
                                ),
                            ]),
                          )),
                          // Put away at any time, a download going on behind it or not: it stays away for this
                          // version and comes back for the next.
                          IconTap(icon: Lucide.x, label: 'Not now', size: 18, box: t.lenOf('2.5rem'), color: white, onPressed: () => UpdateNotice.instance.dismiss(app)),
                        ]),
                      ),
                      if (_update.phase == 'downloading')
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          // It is told now and then, and runs on in between.
                          child: TweenAnimationBuilder<double>(
                            tween: Tween(end: (_update.progress ?? 0.04).clamp(0.04, 1.0)),
                            duration: Pace.time(context, Pace.large),
                            curve: Curves.easeOut,
                            builder: (_, v, child) => FractionallySizedBox(widthFactor: v, child: child),
                            child: Container(height: 3, color: white),
                          ),
                        ),
                    ]),
                  ),
                ),
              );
            }),
    );
  }
}

/// Asks for a look for a newer version each time a page opens or is come back to, and lets one found before in
/// ([UpdateNotice.tell]). Android answers no oftener than every five minutes (Updater.pageCheck), so walking through the
/// app is one question to the site, not one a page.
class UpdateWatch extends NavigatorObserver {
  void _look(Route<dynamic>? route) {
    if (route is! PageRoute) return;
    Sms.instance.updateOnPage().catchError((_) {});
    // A navigator can open its first page while everything is being built.
    scheduleMicrotask(UpdateNotice.instance.tell);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _look(route);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _look(previousRoute);
}

/// A computer's window under its title bar: [child], and while there is an update to tell of, a banner over it across
/// the whole window, the rail, the list and the page alike: the card's gradient and sparkles, what version and where it
/// stands, Relaunch now once it is in place (Update now before), and a cross that puts it away for that version. It
/// moves what is under it down, whichever page is open, and so comes in only at a moment for it ([UpdateNotice.tell]). It
/// is the one place in the window that says it.
class UpdateUnder extends StatefulWidget {
  const UpdateUnder({super.key, required this.child});
  final Widget child;

  /// Whether the window [context] is in says it across its top: the list then has no card ([UpdateCard]).
  static bool of(BuildContext context) => context.findAncestorWidgetOfExactType<UpdateUnder>() != null;

  @override
  State<UpdateUnder> createState() => _UpdateUnderState();
}

class _UpdateUnderState extends State<UpdateUnder> {
  /// What the window has no banner over: a video or a call at full screen, and signing up or in.
  static final _bare = Listenable.merge([MacChrome.covered, MacChrome.onboarding, DeskTitleBar.setup]);

  @override
  void initState() {
    super.initState();
    UpdateNotice.instance.listen();
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ListenableBuilder(
          listenable: Listenable.merge([UpdateNotice.instance, _bare]),
          builder: (context, _) {
            // Gone at once, not drawn away over a video's first moments.
            if (MacChrome.covered.value || MacChrome.onboarding.value > 0 || DeskTitleBar.setup.value) return const SizedBox.shrink();
            return AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: UpdateNotice.instance.shownIn(AppState.of(context)) ? LayoutBuilder(builder: _banner) : const SizedBox(width: double.infinity),
            );
          },
        ),
        Expanded(child: widget.child),
      ]);

  Widget _banner(BuildContext context, BoxConstraints box) {
    final app = AppState.of(context);
    final t = context.tokens;
    final notice = UpdateNotice.instance;
    final u = notice.update;
    final busy = u.phase == 'downloading' || u.phase == 'installing';
    final act = u.phase == 'ready' ? 'Relaunch now'.t : 'Update now'.t;
    const white = Color(0xFFFFFFFF);
    final cross = t.lenOf('2rem');
    // In a window that narrow the app's name is left out, and the words start at the edge, so they and the button fit.
    final narrow = box.maxWidth < t.lenOf('30rem');
    return DecoratedBox(
      key: const ValueKey('update-banner'),
      decoration: const GradientBox(gradient: updateGradient),
      child: Stack(children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: t.space(1)),
          child: Row(children: [
            // As wide as the cross at the other end, so the words and the button stand in the window's middle.
            if (!narrow) SizedBox(width: cross),
            Expanded(
              child: Row(mainAxisAlignment: narrow ? MainAxisAlignment.start : MainAxisAlignment.center, children: [
                AppIcon(busy ? Lucide.download : Lucide.sparkles, size: 16, color: white, wash: false),
                SizedBox(width: t.space(2)),
                Flexible(
                  child: Text(updateWords(u, short: narrow) ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: white)),
                ),
                if (!busy)
                  GlacierPressable(
                    key: const ValueKey('update-banner-act'),
                    onPressed: notice.act,
                    semanticLabel: act,
                    builder: (context, state) => Container(
                      margin: EdgeInsetsDirectional.only(start: t.space(3)),
                      padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(1)),
                      decoration: BoxDecoration(color: white.withValues(alpha: state.pressed ? 0.8 : 1), borderRadius: BorderRadius.circular(t.lenOf('1rem'))),
                      child: Text(act, style: pageText(t, t.fontSize('sm'), weight: 'bold', color: const Color(0xFF4F3FC4))),
                    ),
                  ),
              ]),
            ),
            IconTap(key: const ValueKey('update-banner-close'), icon: Lucide.x, label: 'Not now', size: 16, box: cross, color: white, onPressed: () => notice.dismiss(app)),
          ]),
        ),
        // How far the download is, along the banner's foot.
        if (u.phase == 'downloading')
          PositionedDirectional(
            start: 0,
            end: 0,
            bottom: 0,
            height: 3,
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: FractionallySizedBox(widthFactor: (u.progress ?? 0.04).clamp(0.04, 1.0), child: const ColoredBox(color: white, child: SizedBox.expand())),
            ),
          ),
      ]),
    );
  }
}
