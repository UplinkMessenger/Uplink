import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../art/app_icon.dart';
import '../art/lucide.g.dart';
import '../kit/settings_type.dart';
import 'orbit_header.dart';
import 'window_chrome.dart';

/// Shared first-launch, sign-in and verification layout. Only the artwork
/// animates. The whole page can scroll above a keyboard or on a short display.
class SignalEntry extends StatelessWidget {
  const SignalEntry({super.key, required this.title, required this.action, required this.children, this.compact = false});

  final String title;
  final bool compact;
  final SignalLink? action;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final paper = t.color('app-paper');
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final padding = MediaQuery.paddingOf(context);
    return LayoutBuilder(builder: (context, box) {
      final width = math.min(544.0, box.maxWidth);
      final wide = box.maxWidth > width;
      final side = width < 380 ? 20.0 : width < 480 ? 28.0 : 40.0;
      final available = math.max(0.0, box.maxHeight - keyboard - padding.bottom - (wide ? padding.top + 32 : 0));
      final height = compact
          ? (available * .36).clamp(width * .46, width * .64)
          : (available * .48).clamp(width * .5, width * .8);
      final header = WindowDragArea(
        child: SizedBox(
          height: height,
          child: Stack(fit: StackFit.expand, children: [
            const OrbitHeader(),
            if (action != null)
              PositionedDirectional(
                top: (wide ? 0 : padding.top) + 8,
                end: 16,
                start: 16 + TopBarLights.roomOf(context),
                child: Align(alignment: AlignmentDirectional.centerEnd, child: action),
              ),
          ]),
        ),
      );
      final form = Container(
        constraints: BoxConstraints(minHeight: wide ? 0 : math.max(0, available - height)),
        padding: EdgeInsets.fromLTRB(side, compact ? 20 : 28, side, 32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(title, style: pageText(t, t.fontSize('2xl'), weight: 'bold', height: 1.2, color: t.color('app-ink'))),
            ),
            ...children,
          ],
        ),
      );
      final content = ColoredBox(
        color: paper,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [header, form]),
      );
      return ColoredBox(
        color: wide ? t.color('app-paper-2') : paper,
        child: SafeArea(
          top: wide,
          child: Padding(
            padding: EdgeInsets.only(bottom: keyboard),
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: wide ? available + 32 : 0),
                child: Center(
                  child: SizedBox(
                    width: width,
                    child: wide
                        ? Padding(
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            child: ClipRRect(borderRadius: BorderRadius.circular(24), child: content),
                          )
                        : content,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    });
  }
}

/// Standalone fields in the entry form, without a settings group around them.
class EntryField extends StatelessWidget {
  const EntryField({
    super.key,
    required this.controller,
    required this.label,
    required this.icon,
    this.onSubmitted,
    this.placeholder,
    this.autofill,
    this.type = GlacierInputType.text,
    this.disabled = false,
    this.next = false,
    this.autofocus = false,
    this.capitalization = TextCapitalization.none,
  });

  final TextEditingController controller;
  final String label;
  final LucideIcon icon;
  final ValueChanged<String>? onSubmitted;
  final String? placeholder, autofill;
  final GlacierInputType type;
  final bool disabled, next, autofocus;
  final TextCapitalization capitalization;

  @override
  Widget build(BuildContext context) => GlacierInput(
    controller: controller,
    placeholder: placeholder ?? label,
    ariaLabel: label,
    leadingIcon: AppIcon(icon, size: 18, color: context.tokens.color('app-ink-2'), wash: false),
    type: type,
    autoComplete: autofill,
    autoCorrect: false,
    spellCheck: false,
    autoCapitalize: capitalization,
    autoFocus: autofocus,
    disabled: disabled,
    size: GlacierFieldSize.lg,
    enterKeyHint: next ? TextInputAction.next : TextInputAction.done,
    onSubmitted: onSubmitted,
  );
}

/// Links in the header use a dark backing to stay legible over the stars.
class SignalLink extends StatelessWidget {
  const SignalLink({super.key, required this.label, required this.onPressed, this.add = false, this.back = false, this.overSky = false});

  final String label;
  final VoidCallback? onPressed;
  final bool add, back, overSky;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return GlacierPressable(
      onPressed: onPressed,
      semanticLabel: label,
      builder: (context, state) {
        final ink = overSky ? const Color(0xffffffff) : t.color(state.disabled ? 'app-ink-3' : 'app-ink');
        final link = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (add || back) ...[
              AppIcon(add ? Lucide.plus : rtl ? Lucide.arrowRight : Lucide.arrowLeft, size: 16, color: ink, wash: false),
              SizedBox(width: t.space(2)),
            ],
            Flexible(
              child: Text(
                label,
                style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: ink)
                    .copyWith(decoration: state.focused || state.hovered ? TextDecoration.underline : null),
              ),
            ),
          ],
        );
        return ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: overSky
              ? Center(
                  widthFactor: 1,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                    decoration: BoxDecoration(
                      color: Color(state.hovered || state.focused ? 0xee0a1029 : 0xaa0a1029),
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: Color(state.focused ? 0xffffffff : 0x66ffffff)),
                    ),
                    child: link,
                  ),
                )
              : link,
        );
      },
    );
  }
}
