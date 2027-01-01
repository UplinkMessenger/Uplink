import 'dart:ui' show SemanticsValidationResult;

import 'package:flutter/cupertino.dart' show CupertinoTextField;
import 'package:flutter/services.dart' show TextInputAction;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../dialup/bevel.dart' show isBevelChrome;
import '../dialup/retro_button.dart' show RetroButton;

/// The accent identifies username controls. Only an explicit lookup can turn
/// the entry green. Length and local spelling checks don't imply availability.
extension UsernameColors on Tokens {
  Color get usernameAccent => colorOf(isDark ? 'var(--app-username-accent, #c2aeff)' : 'var(--app-username-accent, #6041b4)');
  Color get usernameReady => isDark ? const Color(0xff7ee6ba) : const Color(0xff006749);
  Color get usernameAttention => isDark ? const Color(0xffffb080) : const Color(0xff924410);
}

Duration _motion(BuildContext context, int ms) =>
    context.tokens.reducedMotion || MediaQuery.disableAnimationsOf(context) ? Duration.zero : Duration(milliseconds: ms);

class UsernameField extends StatelessWidget {
  const UsernameField({
    super.key,
    required this.controller,
    required this.label,
    this.placeholder = 'maya.chen',
    this.autofocus = false,
    this.showLimit = true,
    this.readOnly = false,
    this.disabled = false,
    this.invalid = false,
    this.available = false,
    this.autofill,
    this.action = TextInputAction.done,
    this.onChanged,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String label, placeholder;
  final bool autofocus, showLimit, readOnly, disabled, invalid, available;
  final String? autofill;
  final TextInputAction action;
  final ValueChanged<String>? onChanged, onSubmitted;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        // Keep pasted and overlong input intact for the real validator.
        final raw = value.text.trim();
        final prefixed = raw.startsWith('@');
        final length = (prefixed ? raw.substring(1) : raw).characters.length;
        final error = invalid || showLimit && length > 20;
        final tint = error
            ? t.usernameAttention
            : available
            ? t.usernameReady
            : t.usernameAccent;
        final duration = _motion(context, 180);
        final muted = t.color('app-ink-2');
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showLimit)
              Row(
                children: [
                  Expanded(
                    child: ExcludeSemantics(
                      child: Text(
                        label.toUpperCase(),
                        style: pageText(t, 11, weight: 'semibold', color: muted, tracking: .85),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '$length / 20',
                    textDirection: TextDirection.ltr,
                    style: pageText(t, 12, weight: 'semibold', color: tint),
                  ),
                ],
              ),
            if (showLimit) const SizedBox(height: 4),
            Directionality(
              textDirection: TextDirection.ltr,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final base = !showLimit
                      ? 22.0
                      : constraints.maxWidth < 315
                      ? 30.0
                      : 35.0;
                  final size = ((constraints.maxWidth - 36) / ((length + 1) * .62)).clamp(17.0, base);
                  final style = bigText(t, size, 640, t.color('app-ink'), height: 1.23);
                  return ConstrainedBox(
                    constraints: BoxConstraints(minHeight: showLimit ? 51 : 44),
                    child: Row(
                      children: [
                        if (!prefixed)
                          ExcludeSemantics(
                            child: Padding(
                              padding: const EdgeInsets.only(right: 2),
                              child: Text('@', style: style.copyWith(color: t.usernameAccent)),
                            ),
                          ),
                        Expanded(
                          child: Semantics(
                            label: label,
                            validationResult: error ? SemanticsValidationResult.invalid : SemanticsValidationResult.none,
                            child: CupertinoTextField(
                              controller: controller,
                              autofocus: autofocus,
                              readOnly: readOnly,
                              enabled: !disabled,
                              textInputAction: action,
                              autocorrect: false,
                              enableSuggestions: false,
                              autofillHints: autofill == null ? null : [autofill!],
                              style: style,
                              cursorColor: t.usernameAccent,
                              placeholder: showLimit ? placeholder : label,
                              placeholderStyle: style.copyWith(color: t.color('app-ink-3')),
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              decoration: null,
                              onChanged: onChanged,
                              onSubmitted: onSubmitted,
                              selectionControls: GlacierTextSelectionControls(color: t.usernameAccent),
                              contextMenuBuilder: (_, editable) => GlacierTextSelectionToolbar(tokens: t, editable: editable),
                            ),
                          ),
                        ),
                        SizedBox.square(
                          dimension: 30,
                          child: AnimatedSwitcher(
                            duration: duration,
                            transitionBuilder: (child, animation) => ScaleTransition(scale: animation, child: child),
                            child: error || available
                                ? AppIcon(
                                    error ? Lucide.circleAlert : Lucide.circleCheck,
                                    key: ValueKey(error),
                                    size: 24,
                                    color: tint,
                                    wash: false,
                                  )
                                : null,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            if (showLimit) const SizedBox(height: 6),
            if (showLimit)
              UsernameMeter(value: length.clamp(0, 20), count: 20, color: tint)
            else
              Container(height: 1, color: tint.withValues(alpha: .42)),
          ],
        );
      },
    );
  }
}

/// The same segmented line shows character usage and checkout progress.
class UsernameMeter extends StatelessWidget {
  const UsernameMeter({super.key, required this.value, required this.count, required this.color})
    : assert(count > 0 && value >= 0 && value <= count);
  final int value, count;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final duration = _motion(context, 220);
    final idle = context.tokens.color('app-ink').withValues(alpha: .14);
    return ExcludeSemantics(
      child: Row(
        children: [
          for (int index = 0; index < count; index++) ...[
            if (index > 0) const SizedBox(width: 4),
            Expanded(
              child: AnimatedContainer(
                duration: duration,
                curve: Curves.easeOutCubic,
                height: count == 20 ? 7 : 5,
                decoration: BoxDecoration(color: index < value ? color : idle, borderRadius: BorderRadius.circular(2)),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Compact enough to sit beside a price. Wraps on small screens and at
/// larger type sizes without shrinking the touch target.
class UsernameButton extends StatelessWidget {
  const UsernameButton({super.key, required this.label, required this.onPressed, this.icon = Lucide.arrowRight, this.quiet = false});
  final String label;
  final VoidCallback? onPressed;
  final LucideIcon icon;
  final bool quiet;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    if (isBevelChrome(t)) {
      return RetroButton(onPressed: onPressed, label: label, icon: icon, faceHeight: 44, primary: !quiet, bold: !quiet);
    }
    final ink = quiet
        ? t.color('app-ink')
        : t.isDark
        ? const Color(0xff16131d)
        : const Color(0xffffffff);
    final fill = quiet ? t.color('app-paper-2') : t.usernameAccent;
    return GlacierPressable(
      onPressed: onPressed,
      semanticLabel: label,
      builder: (_, state) => GlacierFocusRing(
        visible: state.focused,
        radius: 12,
        child: AnimatedOpacity(
          duration: _motion(context, 120),
          opacity: state.disabled
              ? .46
              : state.pressed
              ? .8
              : 1,
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            decoration: BoxDecoration(color: state.hovered ? Color.lerp(fill, ink, .09) : fill, borderRadius: BorderRadius.circular(12)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: Text(
                    label,
                    style: pageText(t, 14, weight: 'semibold', color: ink),
                    textAlign: TextAlign.center,
                  ),
                ),
                const SizedBox(width: 8),
                AppIcon(
                  icon == Lucide.arrowRight && Directionality.of(context) == TextDirection.rtl ? Lucide.arrowLeft : icon,
                  size: 17,
                  color: ink,
                  wash: false,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Profile and Wallet supply their own verified state and actions. A wallet
/// holding a token is not evidence that the profile has linked that handle.
class UsernameTile extends StatelessWidget {
  const UsernameTile({
    super.key,
    required this.label,
    required this.status,
    this.linked = false,
    this.current = false,
    this.original = false,
    this.mark,
    this.action,
    this.onPressed,
    this.trailing,
  });
  final String label, status;
  final bool linked, current, original;
  final Widget? mark, trailing;
  final String? action;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final tone = current
        ? t.usernameAccent
        : linked
        ? t.usernameReady
        : original
        ? t.usernameAccent
        : t.usernameAttention;
    final icon = current && linked
        ? Lucide.crown
        : linked
        ? Lucide.audioLines
        : original
        ? Lucide.atSign
        : LucideMore.wallet;
    final duration = _motion(context, 180);
    return LayoutBuilder(
      builder: (context, constraints) {
        final stack = constraints.maxWidth < (trailing == null ? 260 : 308) || MediaQuery.textScalerOf(context).scale(14) > 17;
        final info = Row(
          children: [
            AnimatedContainer(
              duration: duration,
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: tone.withValues(alpha: .12), borderRadius: BorderRadius.circular(12)),
              child: AnimatedSwitcher(
                duration: duration,
                child: AppIcon(icon, key: ValueKey(icon), size: 19, color: tone, wash: false),
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          label,
                          style: pageText(t, 15, weight: 'semibold', tracking: -.2),
                          textDirection: label.startsWith('@') ? TextDirection.ltr : null,
                        ),
                      ),
                      if (mark != null) ...[const SizedBox(width: 4), mark!],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      if (current && trailing != null) ...[
                        AppIcon(Lucide.check, size: 13, color: tone, wash: false),
                        const SizedBox(width: 3),
                      ],
                      Flexible(
                        child: Text(
                          status,
                          style: pageText(t, 12, color: current && trailing != null ? tone : t.color('app-ink-2'), height: 1.32),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        );
        final control =
            trailing ??
            (current
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AppIcon(Lucide.check, size: 14, color: tone, wash: false),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          'Currently displayed'.t,
                          style: pageText(t, 12, weight: 'medium', color: tone),
                        ),
                      ),
                    ],
                  )
                : action == null
                ? null
                : Container(
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                    decoration: BoxDecoration(color: t.color('app-ink').withValues(alpha: .07), borderRadius: BorderRadius.circular(10)),
                    child: Text(action!, style: pageText(t, 12, weight: 'semibold')),
                  ));
        final details = control == null
            ? info
            : stack
            ? Column(crossAxisAlignment: CrossAxisAlignment.end, children: [info, const SizedBox(height: 6), control])
            : Row(
                children: [
                  Expanded(child: info),
                  const SizedBox(width: 6),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: constraints.maxWidth * .44),
                    child: control,
                  ),
                ],
              );
        return GlacierPressable(
          onPressed: onPressed,
          builder: (_, state) => GlacierFocusRing(
            visible: state.focused,
            radius: 12,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
              decoration: BoxDecoration(
                color: onPressed != null && (state.pressed || state.hovered) ? t.color('app-paper-2') : null,
                borderRadius: BorderRadius.circular(12),
              ),
              child: details,
            ),
          ),
        );
      },
    );
  }
}
