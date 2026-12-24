import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart' show KeyDownEvent, LogicalKeyboardKey;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../analytics/analytics.dart';
import '../../art/app_icon.dart';
import '../../desktop/ui/qr.dart';
import '../../inbox/inbox.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../common/common.dart';
import '../dialup/bevel.dart' show Bevel, isBevelChrome;
import 'inbox_ui.dart' show inboxMark;
import '../motion/motion.dart';

/// The window a network is signed in to in, over the app: in the middle on a computer, up from the foot on a phone. The
/// network's mark, a title and a cross at its top; under them the step in hand, and as tall as that step is.
///
/// A press beside it doesn't close it. Half of a sign-in happens elsewhere, on a phone or in a browser, and the press that
/// brings Uplink back to the front must not end one that is nearly done.
class SignInWindow extends StatelessWidget implements UsagePage {
  const SignInWindow({super.key, this.network, this.mark, required this.title, this.children = const [], this.page}) : assert(network != null || mark != null);

  /// Whose sign-in it is; [mark] for what is no network of the inbox (Google Messages).
  final InboxNetwork? network;
  final Widget? mark;
  final String title;
  final List<Widget> children;

  /// In place of [children]: the service's own sign-in page (lib/ui/inbox/sign_in_page.dart), edge to edge. The window is then
  /// as wide and as tall as such a page wants, as far as the app's own window lets it.
  final Widget? page;

  /// Opens [screen], a network's sign-in, whose own frame is this window.
  static Future<void> open(BuildContext context, Widget screen) => showPanel<void>(context, (_) => screen, dismissible: false, slideMs: 240);

  /// Closes the window [context] is in, and nothing but it: asked again while it goes, a second pop would take the app's
  /// own page back.
  static void leave(BuildContext context) {
    final route = ModalRoute.of(context);
    if (route == null || !route.isActive) return;
    final navigator = Navigator.of(context);
    // Something may have been opened over it meanwhile: a call that rings.
    route.isCurrent ? unawaited(navigator.maybePop()) : navigator.removeRoute(route);
  }

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => Analytics.instance.named('page', title, bare: false);

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final title = this.title.t;
    final pad = MediaQuery.paddingOf(context);
    // Above the keyboard while one is up.
    final foot = math.max(pad.bottom, MediaQuery.viewInsetsOf(context).bottom);
    final gap = t.space(3);
    void close() => leave(context);
    return Align(
      alignment: panelAlignment(context),
      child: Padding(
        padding: EdgeInsetsDirectional.fromSTEB(gap, pad.top + gap, gap, foot + gap),
        child: AnimatedContainer(
          duration: Pace.time(context, Pace.small),
          curve: Pace.arrive,
          constraints: BoxConstraints(maxWidth: t.lenOf(page == null ? '30rem' : '58rem')),
          child: Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: (_, e) {
              if (e is! KeyDownEvent || e.logicalKey != LogicalKeyboardKey.escape) return KeyEventResult.ignored;
              close();
              return KeyEventResult.handled;
            },
            // The keyboard is in the window from the start, so Escape is heard before anything in it is pressed.
            child: FocusScope(
              autofocus: true,
              child: Semantics(
                scopesRoute: true,
                namesRoute: true,
                explicitChildNodes: true,
                label: title,
                child: _Frame(
                  child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Padding(
                      padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(2), t.space(2), t.space(2)),
                      child: Row(children: [
                        if (mark case final mark?) IconTheme.merge(data: IconThemeData(color: t.color('app-ink')), child: mark) else inboxMark(network!, size: 24),
                        SizedBox(width: t.space(3)),
                        Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('lg'), weight: 'semibold', color: t.color('app-ink')))),
                        IconTap(key: const ValueKey('sign-in-close'), icon: Lucide.x, label: 'Close', size: 18, onPressed: close),
                      ]),
                    ),
                    Container(height: t.len('glacier-hairline'), color: t.color('app-rule')),
                    Flexible(
                      child: AnimatedSize(
                        duration: Pace.time(context, Pace.small),
                        curve: Pace.arrive,
                        alignment: Alignment.topCenter,
                        child: page != null ? SizedBox(height: t.lenOf('46rem'), child: page) : SettingsPaneScope(
                          finder: SettingsFinder(),
                          // A handful of rows, all of them made at once: the keyboard and a screen reader reach every one.
                          child: SingleChildScrollView(
                            padding: EdgeInsets.all(t.space(4)),
                            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
                          ),
                        ),
                      ),
                    ),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The window's own edge: the page's ground, rounded, with a line and a shadow round it. Dial-Up's raised panel.
class _Frame extends StatelessWidget {
  const _Frame({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    if (isBevelChrome(t)) return Bevel(child: child);
    final radius = BorderRadius.circular(t.radius('xl'));
    return DecoratedBox(
      key: const ValueKey('sign-in-window'),
      decoration: BoxDecoration(
        color: t.color('glacier-bg'),
        borderRadius: radius,
        border: Border.all(color: t.color('glacier-border-subtle'), width: t.len('glacier-hairline'), strokeAlign: BorderSide.strokeAlignOutside),
        boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 40, offset: Offset(0, 16))],
      ),
      child: ClipRRect(borderRadius: radius, child: child),
    );
  }
}

/// A code for a phone to scan, on white with rounded corners whatever the look. With no [data] yet, its place is held under
/// [waiting].
class SignInCode extends StatelessWidget {
  const SignInCode({super.key, required this.data, required this.waiting, this.label});
  final String? data;
  final String waiting;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    Widget paper(Widget code) => DecoratedBox(
      decoration: BoxDecoration(color: const Color(0xFFFFFFFF), borderRadius: BorderRadius.circular(isBevelChrome(t) ? 0 : t.radius('lg'))),
      child: Padding(padding: EdgeInsets.all(t.space(1)), child: code),
    );
    return SettingRowBox(
      child: Padding(
        padding: EdgeInsets.all(t.space(3)),
        child: Center(
          child: switch (data) {
            // Said on the paper itself: bones are as white as it is, and the first code of all may wait for a download.
            null => paper(
              SizedBox.square(
                dimension: 224,
                child: Center(
                  child: Padding(
                    padding: EdgeInsets.all(t.space(4)),
                    child: Text(waiting.t, key: const ValueKey('sign-in-code-waiting'), textAlign: TextAlign.center, style: pageText(t, t.fontSize('sm'), color: const Color(0xFF5F6368), height: 1.45)),
                  ),
                ),
              ),
            ),
            final code when label == null => paper(QrView(data: code, size: 224)),
            final code => paper(QrView(data: code, size: 224, label: label!)),
          },
        ),
      ),
    );
  }
}
