import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../art/app_icon.dart';
import '../art/lucide.g.dart';
import '../kit/settings_type.dart';
import '../l10n/words.dart';
import 'signal_wave.dart';
import 'window_chrome.dart';

/// Common frame for first launch and signing in. The callers own the fields,
/// navigation and account state, including any follow-up verification steps.
class SignalEntry extends StatelessWidget {
  const SignalEntry({super.key, required this.username, required this.signIn, required this.action, required this.children, this.compact = false});

  final TextEditingController username;
  final bool signIn;
  final bool compact;
  final Widget? action;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final ink = t.color('app-ink');
    final side = t.space(6);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final header = WindowDragArea(
      child: Padding(
        padding: EdgeInsetsDirectional.fromSTEB(side + TopBarLights.roomOf(context), t.space(3), side, t.space(3)),
        child: Row(
          children: [
            Image.asset('assets/art/ghost-mark.png', width: 36, height: 36, color: ink, excludeFromSemantics: true),
            SizedBox(width: t.space(2)),
            Expanded(
              child: Text(
                'Uplink',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: pageText(t, t.fontSize('lg'), weight: 'bold', color: ink),
              ),
            ),
            if (action != null)
              Flexible(
                flex: 2,
                fit: FlexFit.loose,
                child: Align(alignment: AlignmentDirectional.centerEnd, child: action),
              ),
          ],
        ),
      ),
    );
    final form = Padding(
      padding: EdgeInsetsDirectional.fromSTEB(side, t.space(4), side, t.space(6)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              signIn ? 'Sign in'.t : 'Choose a username'.t,
              style: pageText(t, t.fontSize('2xl'), weight: 'bold', height: 1.2, color: ink),
            ),
          ),
          ...children,
        ],
      ),
    );
    final maxWidth = t.lenOf('34rem');
    return ColoredBox(
      color: t.color('app-paper'),
      child: SafeArea(
        child: Padding(
          padding: EdgeInsets.only(bottom: keyboard),
          child: LayoutBuilder(
            builder: (context, box) {
              final wave = SignalWave(username: username, signIn: signIn, fadeEdges: box.maxWidth > maxWidth);
              // Let the artwork take the space left by the real controls. A short
              // window or a tall form scrolls from the header down as one page.
              final content = Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  header,
                  if (compact)
                    SizedBox(height: 112, child: wave)
                  else
                    Flexible(
                      child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 112, maxHeight: 464), child: wave),
                    ),
                  form,
                ],
              );
              return SingleChildScrollView(
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: maxWidth, minHeight: box.maxHeight),
                    // Verification and handover panels do their own responsive layout.
                    child: compact ? content : IntrinsicHeight(child: content),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Inline navigation and the optional invite disclosure share the app's press
/// feedback, keyboard activation and a full-height touch target.
class SignalLink extends StatelessWidget {
  const SignalLink({super.key, required this.label, required this.onPressed, this.add = false, this.back = false});

  final String label;
  final VoidCallback? onPressed;
  final bool add;
  final bool back;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return GlacierPressable(
      onPressed: onPressed,
      semanticLabel: label,
      builder: (context, state) {
        final ink = t.color(state.disabled ? 'app-ink-3' : 'app-ink');
        return ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (add || back) ...[AppIcon(add ? Lucide.plus : Lucide.arrowLeft, size: 16, color: ink, wash: false), SizedBox(width: t.space(2))],
              Flexible(
                child: Text(
                  label,
                  style: pageText(
                    t,
                    t.fontSize('sm'),
                    weight: 'semibold',
                    color: ink,
                  ).copyWith(decoration: state.focused || state.hovered ? TextDecoration.underline : null),
                ),
              ),
              if (!add && !back) ...[
                SizedBox(width: t.space(1)),
                Transform.rotate(
                  angle: rtl ? math.pi / 4 : -math.pi / 4,
                  child: AppIcon(Lucide.arrowRight, size: 17, color: ink, wash: false),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
