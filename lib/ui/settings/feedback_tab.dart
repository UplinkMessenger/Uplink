import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import '../../analytics/analytics.dart' show Analytics, UsageEvent;
import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../l10n/words.dart';
import '../../kit/gradient_fill.dart';
import '../../kit/settings_type.dart';
import '../common/common.dart' show IconTap;
import 'feedback_screen.dart' show FeedbackButton;
import '../shell/update_banner.dart' show updateGradient;

// Share feedback over the compose box: once someone has sent a few messages, a strip tucked behind the top of the box a
// message is written in, the whole of it Share feedback's button but for a cross at its end. Pressed either way it goes
// for good.

/// Counts the messages sent from here and says when the strip is due.
class FeedbackNudge extends ChangeNotifier {
  FeedbackNudge._() {
    // Every message sent is told to the usage counts, shared or not (Analytics.heard).
    Analytics.heard = (event) {
      if (event == UsageEvent.messageSent) sent();
    };
  }
  static final FeedbackNudge instance = FeedbackNudge._();

  /// How many messages are sent before it shows.
  static int get after => instance._next().after;

  static const _countKey = 'feedback_nudge_sent', _doneKey = 'feedback_nudge_done';

  /// The app's choices, where the count is kept: the first strip drawn hands them over.
  AppState? _app;
  void attach(AppState app) => _app = app;

  core.FeedbackNudge _next({bool sent = false}) =>
      core.feedbackNudge(kept: _app?.choice(_countKey, '0') ?? '0', done: _app == null || _app!.choice(_doneKey, '') == 'on', sent: sent);
  int get count => _next().count;
  bool get due => _next().due;
  void sent() {
    final next = _next(sent: true);
    if (next.keep) _app?.keep(_countKey, '${next.count}');
    if (next.changed) notifyListeners();
  }

  /// Put away, by its cross or by Share feedback: not shown again.
  void done() {
    _app?.keep(_doneKey, 'on');
    notifyListeners();
  }

  /// A test's: counted from nothing again.
  @visibleForTesting
  void debugReset() {
    _app?.keep(_countKey, '0');
    _app?.keep(_doneKey, '');
    _app = null;
  }
}

/// The strip itself round [child], the compose box; [child] alone until a few messages have been sent.
class FeedbackTab extends StatefulWidget {
  const FeedbackTab({super.key, required this.child});
  final Widget child;

  @override
  State<FeedbackTab> createState() => _FeedbackTabState();
}

class _FeedbackTabState extends State<FeedbackTab> {
  @override
  void initState() {
    super.initState();
    FeedbackNudge.instance.addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    FeedbackNudge.instance.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppState.of(context);
    final nudge = FeedbackNudge.instance..attach(app);
    final t = context.tokens;
    final show = nudge.due;
    // How far the box lies over the tab's foot.
    final overlap = t.lenOf('1.375rem');
    final strip = t.lenOf('2.75rem');
    final radius = BorderRadius.vertical(top: Radius.circular(t.lenOf('1.375rem')));
    // A light wash of the update's indigo, violet and pink over the page: Uplink's own colours, quieter than the update.
    final paper = t.color('app-paper');
    final dark = paper.computeLuminance() < 0.3;
    final wash = [for (final c in updateGradient.colors) Color.alphaBlend(c.withValues(alpha: dark ? 0.26 : 0.16), paper)];
    final accent = dark ? const Color(0xFFC4B5FD) : const Color(0xFF6D4AE0);
    final ink = t.color('app-ink');
    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: Alignment.bottomCenter,
      child: !show
          ? widget.child
          : Stack(children: [
              // The tab, under the box: its top line is all that shows.
              PositionedDirectional(
                start: t.space(1),
                end: t.space(1),
                top: 0,
                height: strip + overlap,
                child: DecoratedBox(
                  key: const ValueKey('feedback-tab'),
                  decoration: GradientBox(
                    gradient: LinearGradient(begin: AlignmentDirectional.centerStart, end: AlignmentDirectional.centerEnd, colors: wash),
                    border: Border.all(color: accent.withValues(alpha: 0.35)),
                    borderRadius: radius,
                  ),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: SizedBox(
                      height: strip,
                      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Expanded(
                          child: GlacierPressable(
                            key: const ValueKey('feedback-tab-open'),
                            onPressed: () {
                              nudge.done();
                              FeedbackButton.open(context);
                            },
                            // Its ground stays inside the strip's round corners.
                            builder: (context, state) => HoverShape(
                              radius: t.radius('md'),
                              inset: EdgeInsets.symmetric(horizontal: t.space(2), vertical: t.space(1)),
                              child: Opacity(
                                opacity: state.pressed ? 0.7 : 1,
                                child: Padding(
                                  padding: EdgeInsetsDirectional.only(start: t.space(3), end: t.space(2)),
                                  child: Row(children: [
                                    AppIcon(LucideMore.messageSquareWarning, size: 15, color: accent, wash: false),
                                    SizedBox(width: t.space(2)),
                                    Expanded(
                                      child: Text('Share feedback'.t, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), weight: 'medium', color: ink)),
                                    ),
                                  ]),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Center(child: IconTap(key: const ValueKey('feedback-tab-close'), icon: Lucide.x, label: 'Not now', size: 16, box: t.lenOf('2rem'), color: t.color('app-ink-2'), onPressed: nudge.done)),
                        SizedBox(width: t.space(1)),
                      ]),
                    ),
                  ),
                ),
              ),
              // The box itself, over the tab's foot.
              Padding(padding: EdgeInsets.only(top: strip), child: widget.child),
            ]),
    );
  }
}
